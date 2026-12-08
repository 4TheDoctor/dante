import type { KodiTarget } from './config.js'
import type { Fetch } from './http.js'
import type { DanteList } from './lists.js'
import { kodiCall } from './remote.js'

/**
 * The phone as a remote: what a TV's Kodi is playing, and its buttons. The phone never talks to the TV itself;
 * Dante on this computer passes each press on, so the TV's address stays here.
 */

export interface Track {
  index: number
  name: string
  language?: string
}

export type NowPlaying =
  | { playing: false; volume: number; muted: boolean }
  | {
      playing: true
      paused: boolean
      /** Seconds played and the length, whole. */
      time: number
      total: number
      title: string
      show?: string
      season?: number
      episode?: number
      /** The Dante list episode playing, when it is one. */
      list?: { id: string; n: number }
      thumb?: string
      fanart?: string
      audio: Track[]
      audioIndex: number | null
      subtitles: Track[]
      /** The subtitle on screen; null when they are off. */
      subtitleIndex: number | null
      /** Its place in Kodi's queue, from 1, and how long the queue is; null when it plays alone. */
      queue: { position: number; count: number } | null
      /** The skip button on the TV ("Saltar intro", "Saltar resumen", "Siguiente episodio"), while it shows. */
      skip?: string
      volume: number
      muted: boolean
    }

export interface KodiTime {
  hours: number
  minutes: number
  seconds: number
  milliseconds: number
}

interface KodiTrack {
  index: number
  name?: string
  language?: string
}

export const toSeconds = (t?: KodiTime) => (t ? t.hours * 3600 + t.minutes * 60 + t.seconds + t.milliseconds / 1000 : 0)

export function toTime(seconds: number): KodiTime {
  const s = Math.max(0, Math.floor(seconds))
  return { hours: Math.floor(s / 3600), minutes: Math.floor((s % 3600) / 60), seconds: s % 60, milliseconds: 0 }
}

/** A picture Kodi names "image://<the address, encoded>/", as the address the phone can load; local ones are left out. */
function picture(art?: string): string | undefined {
  if (!art?.startsWith('image://')) return undefined
  const inner = decodeURIComponent(art.slice('image://'.length).replace(/\/$/, ''))
  return /^https?:\/\//.test(inner) ? inner : undefined
}

const track = (t: KodiTrack): Track => ({ index: t.index, name: t.name || t.language || `Pista ${t.index + 1}`, ...(t.language ? { language: t.language } : {}) })

const PLAYER_PROPERTIES = ['time', 'totaltime', 'speed', 'position', 'playlistid', 'audiostreams', 'currentaudiostream', 'subtitles', 'currentsubtitle', 'subtitleenabled']

/** How long the TV gets to answer: the phone asks every second while the remote is open. */
const ASK_MS = 4000

/** Where the Dante add-on's service writes the label of its skip button while it shows (plugin.video.dante/service.py). */
const SKIP_OFFER = 'Window(Home).Property(dante.skip.offer)'

export async function nowPlaying(target: KodiTarget, lists: DanteList[], fetchImpl?: Fetch): Promise<NowPlaying> {
  const call = <T>(method: string, params?: unknown) => kodiCall(target, method, params, { timeoutMs: ASK_MS, fetchImpl }) as Promise<T>
  const [players, app] = await Promise.all([
    call<Array<{ playerid: number; type: string }>>('Player.GetActivePlayers'),
    call<{ volume: number; muted: boolean }>('Application.GetProperties', { properties: ['volume', 'muted'] }),
  ])
  const player = players.find(p => p.type === 'video') ?? players[0]
  if (!player) return { playing: false, volume: app.volume, muted: app.muted }
  const [props, { item }, labels] = await Promise.all([
    call<{
      time?: KodiTime
      totaltime?: KodiTime
      speed?: number
      position?: number
      playlistid?: number
      audiostreams?: KodiTrack[]
      currentaudiostream?: KodiTrack
      subtitles?: KodiTrack[]
      currentsubtitle?: KodiTrack
      subtitleenabled?: boolean
    }>('Player.GetProperties', { playerid: player.playerid, properties: PLAYER_PROPERTIES }),
    call<{ item: { file?: string; title?: string; label?: string; showtitle?: string; season?: number; episode?: number; art?: Record<string, string> } }>(
      'Player.GetItem',
      { playerid: player.playerid, properties: ['title', 'showtitle', 'season', 'episode', 'art', 'file'] },
    ),
    // A TV without the add-on's service, or that cannot say, simply shows no skip button.
    call<unknown>('XBMC.GetInfoLabels', { labels: [SKIP_OFFER] }).catch(() => undefined),
  ])
  const offer = labels && typeof labels === 'object' ? (labels as Record<string, unknown>)[SKIP_OFFER] : undefined
  const skip = typeof offer === 'string' && offer.trim() ? offer.trim() : undefined
  const queued = (props.playlistid ?? -1) >= 0 && (props.position ?? -1) >= 0
  const size = queued ? (await call<{ size?: number }>('Playlist.GetProperties', { playlistid: props.playlistid, properties: ['size'] })).size ?? 0 : 0

  // A list episode Kodi did not name (queued by its bare address): its name comes from the list.
  const paramsOf = (file?: string) => {
    try {
      return new URL(file ?? '').searchParams
    } catch {
      return new URLSearchParams()
    }
  }
  let params = paramsOf(item.file)
  if (!params.has('play') && queued) {
    // Once Kodi moves down the queue by itself, it names the episode by the debrid address the add-on resolved it to;
    // the queued item still has the add-on's address, which says the list and the episode.
    const { items } = await call<{ items?: Array<{ file?: string }> }>('Playlist.GetItems', {
      playlistid: props.playlistid,
      properties: ['file'],
      limits: { start: props.position, end: (props.position ?? 0) + 1 },
    }).catch(() => ({ items: undefined }))
    const queuedParams = paramsOf(items?.[0]?.file)
    if (queuedParams.has('play')) params = queuedParams
  }
  const list = lists.find(l => l.id === params.get('play'))
  const listed = list?.episodes.find(e => e.n === Number(params.get('n')))
  const known = (n?: number) => (n !== undefined && n > 0 ? n : undefined)
  const audio = (props.audiostreams ?? []).map(track)
  return {
    playing: true,
    paused: props.speed === 0,
    time: Math.floor(toSeconds(props.time)),
    total: Math.floor(toSeconds(props.totaltime)),
    title: item.title || item.label || listed?.title || params.get('title') || '',
    show: item.showtitle || list?.show || undefined,
    season: known(item.season) ?? listed?.season,
    episode: known(item.episode) ?? listed?.episode,
    list: list && listed ? { id: list.id, n: listed.n } : undefined,
    thumb: picture(item.art?.thumb) ?? listed?.thumb,
    fanart: picture(item.art?.fanart) ?? list?.fanart,
    audio,
    audioIndex: audio.length ? (props.currentaudiostream?.index ?? null) : null,
    subtitles: (props.subtitles ?? []).map(track),
    subtitleIndex: props.subtitleenabled ? (props.currentsubtitle?.index ?? null) : null,
    queue: queued ? { position: (props.position ?? 0) + 1, count: size } : null,
    ...(skip ? { skip } : {}),
    volume: app.volume,
    muted: app.muted,
  }
}

const KEYS: Record<string, string> = {
  up: 'Input.Up',
  down: 'Input.Down',
  left: 'Input.Left',
  right: 'Input.Right',
  select: 'Input.Select',
  back: 'Input.Back',
  home: 'Input.Home',
  info: 'Input.Info',
  menu: 'Input.ContextMenu',
  osd: 'Input.ShowOSD',
}

export const COMMANDS = ['playpause', 'stop', 'seek', 'jump', 'next', 'previous', 'audio', 'subtitle', 'volume', 'mute', 'key', 'skip'] as const

/** What a press does: the JSON-RPC call, and whether it needs something playing. */
type Press = { method: string; params?: Record<string, unknown>; player: boolean }

/** The call a press makes, or why it is refused. Nothing reaches the TV for a press that is refused. */
export function pressOf(query: URLSearchParams): Press | { error: string } {
  const whole = (key: string, sign = false) => {
    const v = query.get(key) ?? ''
    return (sign ? /^-?\d+$/ : /^\d+$/).test(v) ? Number(v) : undefined
  }
  switch (query.get('do')) {
    case 'playpause':
      return { method: 'Player.PlayPause', player: true }
    case 'stop':
      return { method: 'Player.Stop', player: true }
    case 'seek': {
      const to = whole('to')
      return to === undefined ? { error: 'to must be the second to go to' } : { method: 'Player.Seek', params: { value: { time: toTime(to) } }, player: true }
    }
    case 'jump': {
      const by = whole('by', true)
      return !by ? { error: 'by must be the seconds to jump, negative to go back' } : { method: 'Player.Seek', params: { value: { seconds: by } }, player: true }
    }
    case 'next':
    case 'previous':
      return { method: 'Player.GoTo', params: { to: query.get('do') }, player: true }
    case 'audio': {
      const index = whole('index')
      return index === undefined ? { error: 'index must be an audio track' } : { method: 'Player.SetAudioStream', params: { stream: index }, player: true }
    }
    case 'subtitle': {
      if (query.get('index') === 'off') return { method: 'Player.SetSubtitle', params: { subtitle: 'off' }, player: true }
      const index = whole('index')
      return index === undefined ? { error: 'index must be a subtitle, or off' } : { method: 'Player.SetSubtitle', params: { subtitle: index, enable: true }, player: true }
    }
    case 'volume': {
      const level = whole('level')
      return level === undefined || level > 100 ? { error: 'level must be 0 to 100' } : { method: 'Application.SetVolume', params: { volume: level }, player: false }
    }
    case 'mute':
      return { method: 'Application.SetMute', params: { mute: 'toggle' }, player: false }
    case 'skip':
      // The Dante add-on's service hears it and presses its skip button, if one shows; nothing happens otherwise.
      return { method: 'JSONRPC.NotifyAll', params: { sender: 'dante', message: 'skip' }, player: false }
    case 'key': {
      const method = KEYS[query.get('name') ?? '']
      return method ? { method, player: false } : { error: `name must be one of: ${Object.keys(KEYS).join(', ')}` }
    }
    default:
      return { error: `do must be one of: ${COMMANDS.join(', ')}` }
  }
}

/** Presses a button on the TV. Answers 'nothing' when it needs something playing and nothing is. */
export async function press(target: KodiTarget, p: Press, fetchImpl?: Fetch): Promise<'done' | 'nothing'> {
  const call = (method: string, params?: unknown) => kodiCall(target, method, params, { timeoutMs: ASK_MS, fetchImpl })
  if (!p.player) {
    await call(p.method, p.params)
    return 'done'
  }
  const players = (await call('Player.GetActivePlayers')) as Array<{ playerid: number; type: string }>
  const player = players.find(x => x.type === 'video') ?? players[0]
  if (!player) return 'nothing'
  await call(p.method, { playerid: player.playerid, ...p.params })
  return 'done'
}
