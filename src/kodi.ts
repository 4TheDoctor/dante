import type { IncomingHttpHeaders } from 'node:http'
import type { SeasonNames } from './catalog.js'
import { resolvePath, type KodiTarget } from './config.js'
import { nowPlaying, press, pressOf, toSeconds, toTime, type KodiTime, type NowPlaying } from './control.js'
import { getJson, type Fetch } from './http.js'
import { ADDON_ID, atLeast, CONTINUE_FOLDER, episodeUrl, goesOn, goesOnAt, keptOf, listFrom, merge, readLists, STATE_SINCE, stateFolder, type DanteList } from './lists.js'
import { addonUrl, authorized, kodiCall } from './remote.js'
import type { Dante } from './service.js'
import { CINEMETA, findTitle, imdbName } from './title.js'
import type { Candidate, MediaRef, MediaType, Ranked } from './types.js'
import type { Listener } from './probe.js'
import { arrange, type VersionGroup } from './versions.js'

/** What a route answers: a status and a JSON body. */
export interface ApiReply {
  status: number
  body: unknown
}

/** Answers the routes under /kodi/, or undefined for any other path. */
export type ApiHandler = (method: string, path: string, query: URLSearchParams, headers?: IncomingHttpHeaders) => Promise<ApiReply | undefined>

/** How many of the best results get their AllDebrid cache checked on each list, besides every Castilian one. */
const CHECKED = 12
/** At most this many checked in all: a film can have dozens of Castilian versions. */
const CHECKED_MAX = 30
/** How many sources the TV lists: enough to choose from, few enough to scroll with a remote. */
const LISTED = 40

/** One playable version of a film or episode, as the TV lists it. */
export interface Source {
  hash: string
  fileIdx?: number
  name: string
  size?: number
  resolution?: string
  hdr: string[]
  source?: string
  /** Audio languages the release states (`spa` Castilian, `lat` Latin American). */
  languages: string[]
  /** Ready to play at once on AllDebrid; null when it was not checked. */
  cached: boolean | null
  seeders?: number
  engine: string
  /** Where the list puts it: the best picture whose language is unknown, Castilian, or the rest (versions.ts). */
  group: VersionGroup
  /** The languages come from the file's own audio tracks, not from its name. */
  heard?: true
  /** cinema-audio: the name says its sound was recorded in a cinema. */
  flags: string[]
}

const bad = (error: string): ApiReply => ({ status: 400, body: { error } })

/**
 * The API the Kodi add-on on the TV browses with: the TV only shows and plays, Dante on this
 * computer searches, ranks and talks to the debrid.
 */
/** pollMs: how often the TV is looked at while waiting for something it is starting. */
export function kodiApi(dante: Dante, fetchImpl?: Fetch, { pollMs = 1000 }: { pollMs?: number } = {}): ApiHandler {
  // IMDb names, for searching: a title's name never changes.
  const names = new Map<string, string>()
  /** What each TV was last sent through a version, by TV id: Kodi knows its name but has no picture of it. */
  const sent = new Map<string, MediaRef>()
  const searchName = async (type: MediaType, imdbId: string) => {
    const key = `${type} ${imdbId}`
    if (!names.has(key)) {
      const name = await imdbName(type, imdbId, fetchImpl)
      if (name) names.set(key, name)
    }
    return names.get(key)
  }
  return async (method, path, query, headers = {}) => {
    switch (path) {
      case '/kodi/titles':
        return { status: 200, body: { titles: await findTitle(query.get('q') ?? '', undefined, fetchImpl) } }
      case '/kodi/shelves': {
        const catalog = await dante.catalog()
        return { status: 200, body: { shelves: catalog.shelves(), source: catalog.source } }
      }
      case '/kodi/catalog':
        return shelf(dante, query)
      case '/kodi/related':
        return related(dante, query)
      case '/kodi/sources':
        return sources(dante, query, searchName)
      case '/kodi/watchable':
        return { status: 200, body: await (await dante.watchable()).current() }
      case '/kodi/details':
        return details(dante, query)
      case '/kodi/episodes':
        return episodes(dante, query, fetchImpl)
      case '/kodi/play':
        return play(dante, method, query)
      case '/kodi/scrobble':
        return scrobble(dante, method, query)
      case '/kodi/lists':
        return lists(dante, fetchImpl)
      case '/kodi/list':
        return oneList(dante, query, fetchImpl)
      case '/kodi/targets':
        return remote(dante, headers, () => targets(dante, fetchImpl))
      case '/kodi/cast':
        return remote(dante, headers, () => cast(dante, method, query, fetchImpl, pollMs, sent))
      case '/kodi/now':
        return remote(dante, headers, () => now(dante, query, fetchImpl, sent))
      case '/kodi/control':
        return remote(dante, headers, () => control(dante, method, query, fetchImpl))
      case '/kodi/opinion':
        return remote(dante, headers, () => opinion(dante, method, query))
      default:
        return undefined
    }
  }
}

function hashOf(c: Candidate): string | undefined {
  return (c.infoHash ?? /btih:([a-z0-9]+)/i.exec(c.magnet ?? '')?.[1])?.toLowerCase()
}

function count(query: URLSearchParams, key: string): number | undefined {
  const v = query.get(key)
  return v && /^\d+$/.test(v) ? Number(v) : undefined
}

async function shelf(dante: Dante, query: URLSearchParams): Promise<ApiReply> {
  const catalog = await dante.catalog()
  const ids = catalog.shelves().map(s => s.id)
  const id = query.get('shelf') ?? ''
  if (!ids.includes(id)) return bad(`shelf must be one of: ${ids.join(', ')}`)
  const page = Math.min(Math.max(count(query, 'page') ?? 1, 1), 500)
  return { status: 200, body: await catalog.shelf(id, page) }
}

async function related(dante: Dante, query: URLSearchParams): Promise<ApiReply> {
  const imdbId = query.get('imdb') ?? ''
  if (!/^tt\d+$/.test(imdbId)) return bad('imdb must be an IMDb id, like tt0133093')
  const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
  return { status: 200, body: await (await dante.catalog()).related(type, imdbId) }
}

async function sources(
  dante: Dante,
  query: URLSearchParams,
  searchName: (type: MediaType, imdbId: string) => Promise<string | undefined>,
): Promise<ApiReply> {
  const imdbId = query.get('imdb') ?? ''
  if (!/^tt\d+$/.test(imdbId)) return bad('imdb must be an IMDb id, like tt0133093')
  const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
  const media: MediaRef = {
    type,
    imdbId,
    // The TV may show the title in Spanish; the indexers that match names know the IMDb one.
    title: (await searchName(type, imdbId)) ?? query.get('title') ?? undefined,
    year: count(query, 'year'),
    season: count(query, 'season'),
    episode: count(query, 'episode'),
  }
  const result = await dante.search(media)
  // The TV plays through AllDebrid, which needs a torrent: results that are only a link are left out.
  // Engines report the same torrent with and without a file number; the best-ranked one stays.
  const seen = new Set<string>()
  const playable = result.ranked.filter(r => {
    const hash = hashOf(r.candidate)
    if (!hash || seen.has(hash)) return false
    seen.add(hash)
    return true
  })
  const warnings: string[] = []
  // The best ones, and every Castilian one: those are the ones worth knowing whether they start at once.
  const hashed = playable.filter(r => r.candidate.infoHash)
  const toCheck = [...new Set([...hashed.slice(0, CHECKED), ...hashed.filter(r => r.languages.includes('spa'))])].slice(0, CHECKED_MAX).map(r => r.candidate.id)
  if (toCheck.length) {
    try {
      warnings.push(...(await dante.checkCache(toCheck, 'alldebrid')).warnings)
    } catch (err) {
      warnings.push(`AllDebrid cache check failed: ${(err as Error).message}`)
    }
  }
  const heard = await listen(dante, playable, warnings)
  const ordered = arrange(playable)
  return {
    status: 200,
    body: { sources: ordered.slice(0, LISTED).map(({ r, group }) => toSource(r, group, heard.has(r))), total: ordered.length, errors: result.errors, warnings },
  }
}

/** How many versions whose name says no language get their audio tracks read, among the first ones listed. */
const LISTEN_MAX = 4
const LISTEN_WINDOW = 15
/** How long the list waits for them; what is read later is kept for the next time. */
const LISTEN_MS = 20_000

const earKey = (r: Ranked) => `${hashOf(r.candidate)}:${r.candidate.fileIdx ?? r.candidate.name.toLowerCase()}`

/**
 * The languages of the best versions whose name says none, read from the files themselves (probe.ts): those already
 * read come from disk; up to four more, ready on AllDebrid, are opened now. Answers the versions whose languages
 * came from their file.
 */
async function listen(dante: Dante, playable: Ranked[], warnings: string[]): Promise<Set<Ranked>> {
  const ears = dante.ears()
  const fromFile = new Set<Ranked>()
  const apply = () => {
    for (const r of playable) {
      const h = ears.heard(earKey(r))
      if (h?.languages.length && (!r.languages.length || fromFile.has(r))) {
        r.languages = h.languages
        fromFile.add(r)
      }
    }
  }
  apply()
  const wanted = arrange(playable)
    .slice(0, LISTEN_WINDOW)
    .map(x => x.r)
    .filter(r => !r.languages.length && r.candidate.cache.alldebrid === true && !ears.heard(earKey(r)))
    .slice(0, LISTEN_MAX)
  if (!wanted.length) return fromFile
  try {
    const client = await dante.debrid('alldebrid')
    if (!('held' in client)) return fromFile
    await ears.listen(client as unknown as Listener, wanted.map(r => ({ key: earKey(r), hash: hashOf(r.candidate)!, name: r.candidate.name })), LISTEN_MS)
    apply()
  } catch (err) {
    warnings.push(`The audio tracks could not be read: ${(err as Error).message}`)
  }
  return fromFile
}

function toSource(r: Ranked, group: VersionGroup, heard = false): Source {
  const c = r.candidate
  return {
    group,
    ...(heard ? { heard: true as const } : {}),
    flags: r.info.flags.filter(f => f === 'cinema-audio'),
    hash: hashOf(c)!,
    fileIdx: c.fileIdx,
    name: c.name,
    size: c.size,
    resolution: r.info.resolution,
    hdr: r.info.hdr,
    source: r.info.source,
    languages: r.languages,
    cached: c.cache.alldebrid ?? null,
    seeders: c.seeders,
    engine: c.engine,
  }
}

interface CinemetaVideo {
  season?: number
  episode?: number
  name?: string
  title?: string
  released?: string
  thumbnail?: string
}

async function details(dante: Dante, query: URLSearchParams): Promise<ApiReply> {
  const imdbId = query.get('imdb') ?? ''
  if (!/^tt\d+$/.test(imdbId)) return bad('imdb must be an IMDb id, like tt0133093')
  const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
  return { status: 200, body: await (await dante.catalog()).details(type, imdbId) }
}

interface Episode {
  episode: number
  title?: string
  released?: string
  thumbnail?: string
  runtime?: number
}

/**
 * A series' episodes by season. Cinemeta numbers them as the engines search them; TMDB, when there
 * is a key, names them in the screens' language, but only in the seasons it numbers the same way.
 */
async function episodes(dante: Dante, query: URLSearchParams, fetchImpl?: Fetch): Promise<ApiReply> {
  const imdbId = query.get('imdb') ?? ''
  if (!/^tt\d+$/.test(imdbId)) return bad('imdb must be an IMDb id, like tt0903747')
  const body = await getJson<{ meta?: { videos?: CinemetaVideo[] } }>(`${CINEMETA}/meta/series/${imdbId}.json`, { fetchImpl })
  const bySeason = new Map<number, Episode[]>()
  // Season 0 holds the specials, which no episode numbering of the engines matches.
  for (const v of body.meta?.videos ?? []) {
    if (!v.season || v.episode === undefined) continue
    const list = bySeason.get(v.season) ?? []
    list.push({ episode: v.episode, title: v.name ?? v.title, released: v.released?.slice(0, 10), thumbnail: v.thumbnail })
    bySeason.set(v.season, list)
  }
  const seasons = [...bySeason.entries()]
    .sort(([a], [b]) => a - b)
    .map(([season, list]) => ({ season, episodes: list.sort((a, b) => a.episode - b.episode) }))
  const catalog = await dante.catalog()
  const warnings: string[] = []
  let named: SeasonNames = { seasons: {}, warnings: [] }
  let asked = false
  try {
    named = await catalog.seasonNames(imdbId, seasons.map(s => s.season))
    asked = catalog.source === 'tmdb' && !named.warnings.length
  } catch (err) {
    warnings.push(`TMDB did not answer, so the episodes keep Cinemeta's names: ${(err as Error).message}`)
  }
  warnings.push(...named.warnings)
  const translated: number[] = []
  const different: number[] = []
  for (const s of seasons) {
    const names = named.seasons[s.season]
    if (!names) {
      // TMDB answered without this season: it groups the episodes another way.
      if (asked) different.push(s.season)
      continue
    }
    const byNumber = new Map(names.map(n => [n.episode, n]))
    if (names.length !== s.episodes.length || !s.episodes.every(e => byNumber.has(e.episode))) {
      different.push(s.season)
      continue
    }
    s.episodes = s.episodes.map(e => {
      const n = byNumber.get(e.episode)!
      return { ...e, title: n.title ?? e.title, thumbnail: n.still ?? e.thumbnail, runtime: n.runtime }
    })
    translated.push(s.season)
  }
  if (different.length) {
    const which = different.length === 1 ? `season ${different[0]}` : `seasons ${different.join(', ')}`
    warnings.push(`TMDB numbers ${which} differently, so ${different.length === 1 ? 'it keeps' : 'they keep'} Cinemeta's names`)
  }
  return { status: 200, body: { seasons, source: translated.length ? 'tmdb' : 'cinemeta', warnings } }
}

async function play(dante: Dante, method: string, query: URLSearchParams): Promise<ApiReply> {
  if (method !== 'POST') return { status: 405, body: { error: 'POST to add a source to the debrid' } }
  const hash = (query.get('hash') ?? '').toLowerCase()
  if (!/^[a-z0-9]{32,40}$/.test(hash)) return bad('hash must be a torrent info hash')
  const transfer = await (await dante.debrid('alldebrid')).add(hash)
  return { status: 200, body: { magnet: transfer.id, ready: transfer.ready } }
}

const SCROBBLE_ACTIONS = ['start', 'pause', 'stop'] as const

/** The TV says it started, paused or stopped something: Trakt hears it, and the phone's shelves are looked at again. */
async function scrobble(dante: Dante, method: string, query: URLSearchParams): Promise<ApiReply> {
  if (method !== 'POST') return { status: 405, body: { error: 'POST what the TV started, paused or stopped' } }
  const action = SCROBBLE_ACTIONS.find(a => a === query.get('action'))
  if (!action) return bad(`action must be one of: ${SCROBBLE_ACTIONS.join(', ')}`)
  const progress = Number(query.get('progress'))
  if (!query.get('progress') || !(progress >= 0 && progress <= 100)) return bad('progress must be the percent watched, 0 to 100')
  const imdb = query.get('imdb') ?? undefined
  const tmdb = count(query, 'tmdb')
  if (!(imdb && /^tt\d+$/.test(imdb)) && !tmdb) return bad('imdb or tmdb must say what is playing')
  const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
  const season = count(query, 'season')
  const episode = count(query, 'episode')
  if (type === 'series' && (season === undefined || !episode)) return bad('an episode needs its season and episode')
  const trakt = await dante.trakt()
  if (!trakt || !(await trakt.connected())) {
    return { status: 409, body: { error: 'Trakt is not connected: run `dante trakt` on the Mac and approve the code on trakt.tv' } }
  }
  const answer = await trakt.scrobble(action, { type, imdb: imdb && /^tt\d+$/.test(imdb) ? imdb : undefined, tmdb, season, episode }, Math.round(progress * 100) / 100)
  if (action !== 'start') (await dante.watchable()).invalidate()
  return { status: 200, body: { action: answer } }
}

/** The remote's routes: shut until a remote key is stored, and only for whoever sends it. */
async function remote(dante: Dante, headers: IncomingHttpHeaders, route: () => Promise<ApiReply>): Promise<ApiReply> {
  const key = await dante.secret(dante.config.kodi.remote_key)
  if (!key) return { status: 503, body: { error: 'no remote key is stored: run `dante remote-key`' } }
  if (!authorized(headers.authorization, key)) return { status: 401, body: { error: 'the remote key is missing or wrong' } }
  return route()
}

/** How long a TV gets to answer a ping: one that is off should not hold the list up. */
const PING_MS = 1500

async function targets(dante: Dante, fetchImpl?: Fetch): Promise<ApiReply> {
  const list = dante.config.kodi.targets
  const online = await Promise.all(
    list.map(t => kodiCall(t, 'JSONRPC.Ping', undefined, { timeoutMs: PING_MS, fetchImpl }).then(r => r === 'pong', () => false)),
  )
  // Names only: the addresses stay on this computer.
  return { status: 200, body: { targets: list.map((t, i) => ({ id: t.id, name: t.name, online: online[i] })) } }
}

async function cast(dante: Dante, method: string, query: URLSearchParams, fetchImpl?: Fetch, pollMs = 1000, sent = new Map<string, MediaRef>()): Promise<ApiReply> {
  if (method !== 'POST') return { status: 405, body: { error: 'POST to send a source to a TV' } }
  const all = dante.config.kodi.targets
  const target = all.find(t => t.id === query.get('target'))
  if (!target) return bad(`target must be one of: ${all.map(t => t.id).join(', ') || '(none in dante.toml)'}`)
  if (query.has('list')) return castList(dante, target, query, fetchImpl, pollMs)
  const hash = (query.get('hash') ?? '').toLowerCase()
  if (!/^[a-z0-9]{32,40}$/.test(hash)) return bad('hash must be a torrent info hash')
  const transfer = await (await dante.debrid('alldebrid')).add(hash)
  // The TV would only say it failed: the phone hears it first, and the TV is left alone.
  if (!transfer.ready) {
    return { status: 409, body: { sent: false, ready: false, magnet: transfer.id, error: 'not ready on AllDebrid yet: it is downloading' } }
  }
  try {
    await kodiCall(target, 'Player.Open', { item: { file: addonUrl(transfer.id, query) } }, { fetchImpl })
    const imdbId = query.get('imdb')
    if (imdbId) {
      const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
      sent.set(target.id, { type, imdbId, title: query.get('title') ?? undefined, season: count(query, 'season'), episode: count(query, 'episode') })
    }
  } catch (err) {
    return { status: 502, body: { error: `Kodi on ${target.name} did not answer, is it open? (${(err as Error).message})` } }
  }
  return { status: 200, body: { sent: true, target: target.id, magnet: transfer.id } }
}

// --- Dante's lists -------------------------------------------------------------------------------

/** How long a TV gets to say where each list goes on: its add-on reads Kodi's database to answer. */
const LISTS_ASK_MS = 6000
/** How many episodes are queued after the chosen one: Kodi then goes on by itself, as it does in the list. */
const QUEUED = 50

const listsOf = (dante: Dante) => readLists(resolvePath(dante.config.kodi.lists))

/**
 * The lists with the episode each goes on with, as the TVs' add-on works it out from Kodi's own watched
 * marks. When both TVs have watched some, the furthest episode wins, as the add-on does within one TV.
 */
async function lists(dante: Dante, fetchImpl?: Fetch): Promise<ApiReply> {
  const all = listsOf(dante)
  const tvs = dante.config.kodi.targets
  const answers = await Promise.all(
    tvs.map(t =>
      kodiCall(t, 'Files.GetDirectory', { directory: CONTINUE_FOLDER, media: 'video' }, { timeoutMs: LISTS_ASK_MS, fetchImpl }).then(
        r => goesOn((r as { files?: Array<{ file?: string }> } | null)?.files ?? []),
        () => undefined,
      ),
    ),
  )
  const body = all.map(list => {
    let next: { n: number; title: string; thumb?: string; position: number; tv: string } | null = null
    answers.forEach((answer, i) => {
      const n = answer?.get(list.id)
      const position = list.episodes.findIndex(e => e.n === n)
      if (position < 0 || (next && position + 1 <= next.position)) return
      const e = list.episodes[position]!
      next = { n: e.n, title: e.title, thumb: e.thumb, position: position + 1, tv: tvs[i]!.name }
    })
    return { id: list.id, title: list.title, show: list.show, plot: list.plot, poster: list.poster, fanart: list.fanart, count: list.episodes.length, next }
  })
  return {
    status: 200,
    body: {
      lists: body,
      asked: { answered: tvs.filter((_, i) => answers[i]).map(t => t.name), silent: tvs.filter((_, i) => !answers[i]).map(t => t.name) },
    },
  }
}

function findList(dante: Dante, id: string | null): DanteList | undefined {
  return listsOf(dante).find(l => l.id === id)
}

/** The Dante add-on's version on a TV; throws when its Kodi does not answer. */
async function addonVersion(target: KodiTarget, fetchImpl?: Fetch): Promise<string | undefined> {
  const r = await kodiCall(target, 'Addons.GetAddonDetails', { addonid: ADDON_ID, properties: ['version'] }, { timeoutMs: LISTS_ASK_MS, fetchImpl })
  return (r as { addon?: { version?: string } } | null)?.addon?.version
}

/**
 * A list's episodes, each with whether it was seen, where it was left and when it was played, from every TV whose
 * add-on can tell (an older one would open the list on its screen instead, so it is not asked), and the episode the
 * list goes on with.
 */
async function oneList(dante: Dante, query: URLSearchParams, fetchImpl?: Fetch): Promise<ApiReply> {
  const list = findList(dante, query.get('id'))
  if (!list) return bad(`id must be one of: ${listsOf(dante).map(l => l.id).join(', ') || '(no lists)'}`)
  const tvs = dante.config.kodi.targets
  const asked = await Promise.all(
    tvs.map(async t => {
      let version: string | undefined
      try {
        version = await addonVersion(t, fetchImpl)
      } catch {
        return { how: 'silent' as const }
      }
      if (!version || !atLeast(version, STATE_SINCE)) return { how: 'outdated' as const }
      try {
        const r = await kodiCall(t, 'Files.GetDirectory', { directory: stateFolder(list.id), media: 'video', properties: ['playcount', 'resume', 'lastplayed'] }, { timeoutMs: LISTS_ASK_MS, fetchImpl })
        return { how: 'answered' as const, kept: keptOf((r as { files?: [] } | null)?.files ?? []) }
      } catch {
        return { how: 'silent' as const }
      }
    }),
  )
  const state = merge(asked.map(a => ('kept' in a ? a.kept : undefined)))
  const episodes = list.episodes.map(e => {
    const k = state.get(e.n)
    return {
      ...e,
      seen: (k?.playcount ?? 0) > 0,
      ...(k && k.resume > 0 ? { resume: { seconds: Math.floor(k.resume), total: Math.floor(k.total) } } : {}),
      ...(k?.last ? { lastPlayed: k.last } : {}),
    }
  })
  const at = goesOnAt(list.episodes, state)
  const goes = at && list.episodes[at.index]!
  const names = (how: string) => tvs.filter((_, i) => asked[i]!.how === how).map(t => t.name)
  return {
    status: 200,
    body: {
      ...list,
      episodes,
      next: goes ? { n: goes.n, title: goes.title, thumb: goes.thumb, position: at.index + 1, tv: tvs[state.get(at.by)!.tv]!.name } : null,
      asked: { answered: names('answered'), silent: names('silent'), outdated: names('outdated') },
    },
  }
}

/** An episode of a list on a TV, with the rest of the list queued after it. */
async function castList(dante: Dante, target: KodiTarget, query: URLSearchParams, fetchImpl?: Fetch, pollMs = 1000): Promise<ApiReply> {
  const list = findList(dante, query.get('list'))
  if (!list) return bad(`list must be one of: ${listsOf(dante).map(l => l.id).join(', ') || '(no lists)'}`)
  const n = count(query, 'n')
  const at = list.episodes.findIndex(e => e.n === n)
  if (at < 0) return bad(`n must be an episode of ${list.title}`)
  const episode = list.episodes[at]!
  try {
    // The add-on's own folder from that episode on gives Kodi each one's name and numbers, so Kodi keeps it as an
    // episode it watched; an older add-on only has the bare addresses.
    const version = await addonVersion(target, fetchImpl)
    const queue =
      version && atLeast(version, STATE_SINCE)
        ? { directory: listFrom(list.id, episode.n), media: 'video' }
        : list.episodes.slice(at, at + QUEUED).map(e => ({ file: episodeUrl(list.id, e.n) }))
    await kodiCall(target, 'Playlist.Clear', { playlistid: 1 }, { fetchImpl })
    await kodiCall(target, 'Playlist.Add', { playlistid: 1, item: queue }, { fetchImpl })
    await kodiCall(target, 'Player.Open', { item: { playlistid: 1, position: 0 } }, { fetchImpl })
  } catch (err) {
    return { status: 502, body: { error: `Kodi on ${target.name} did not answer, is it open? (${(err as Error).message})` } }
  }
  const resume = count(query, 'resume')
  if (resume) void seekOnceItPlays(target, episodeUrl(list.id, episode.n), resume, { fetchImpl, pollMs })
  return { status: 200, body: { sent: true, target: target.id, list: list.id, n: episode.n } }
}

/** How long Dante waits for the TV to start an episode before giving up on taking it where it was left. */
const START_TRIES = 90

/**
 * Takes what the TV is starting to `seconds` once it plays: AllDebrid gives the link in a few seconds, and Kodi
 * only seeks a file it already plays. Quietly gives up when the TV plays something else or never starts.
 */
async function seekOnceItPlays(target: KodiTarget, file: string, seconds: number, { fetchImpl, pollMs }: { fetchImpl?: Fetch; pollMs: number }): Promise<void> {
  const call = (method: string, params?: unknown) => kodiCall(target, method, params, { timeoutMs: 3000, fetchImpl })
  for (let i = 0; i < START_TRIES; i++) {
    await new Promise(r => setTimeout(r, pollMs))
    try {
      const players = (await call('Player.GetActivePlayers')) as Array<{ playerid: number; type: string }>
      const video = players.find(p => p.type === 'video')
      if (!video) continue
      const { item } = (await call('Player.GetItem', { playerid: video.playerid, properties: ['file'] })) as { item: { file?: string } }
      if (item.file !== file) continue
      const props = (await call('Player.GetProperties', { playerid: video.playerid, properties: ['totaltime'] })) as { totaltime?: KodiTime }
      if (!props.totaltime || toSeconds(props.totaltime) <= 0) continue
      await call('Player.Seek', { playerid: video.playerid, value: { time: toTime(seconds) } })
      return
    } catch {
      // Kodi busy starting it: look again.
    }
  }
}



// --- The remote control ----------------------------------------------------------------------------

function targetOf(dante: Dante, query: URLSearchParams): KodiTarget | ApiReply {
  const all = dante.config.kodi.targets
  return all.find(t => t.id === query.get('target')) ?? bad(`target must be one of: ${all.map(t => t.id).join(', ') || '(none in dante.toml)'}`)
}

const offline = (target: KodiTarget, err: unknown): ApiReply => ({
  status: 502,
  body: { error: `Kodi on ${target.name} did not answer, is it open? (${(err as Error).message})` },
})

/** What a TV plays now, for the phone's remote. */
async function now(dante: Dante, query: URLSearchParams, fetchImpl: Fetch | undefined, sent: Map<string, MediaRef>): Promise<ApiReply> {
  const target = targetOf(dante, query)
  if ('status' in target) return target
  let playing: NowPlaying
  try {
    playing = await nowPlaying(target, listsOf(dante), fetchImpl)
  } catch (err) {
    return offline(target, err)
  }
  const media = sent.get(target.id)
  if (playing.playing && (!playing.thumb || !playing.fanart) && media && isPlaying(playing, media)) {
    Object.assign(playing, await artOf(dante, media, playing))
  }
  return { status: 200, body: playing }
}

/** Whether the TV still plays what it was sent: the same series and episode, or the same film. */
function isPlaying(playing: Extract<NowPlaying, { playing: true }>, media: MediaRef): boolean {
  const named = !media.title || playing.show === media.title || playing.title.startsWith(media.title)
  if (media.type === 'movie') return named && playing.episode === undefined
  return named && playing.season === media.season && playing.episode === media.episode
}

/**
 * The pictures of what was sent, from the catalog (TMDB when there is a key): the episode's still, else the
 * backdrop. The catalog keeps its answers, so asking every second costs nothing after the first time.
 */
async function artOf(dante: Dante, media: MediaRef, playing: Extract<NowPlaying, { playing: true }>): Promise<{ thumb?: string; fanart?: string }> {
  const catalog = await dante.catalog()
  const card = await catalog.details(media.type, media.imdbId).catch(() => undefined)
  let still: string | undefined
  if (media.type === 'series' && media.season !== undefined && media.episode !== undefined) {
    const names = await catalog.seasonNames(media.imdbId, [media.season]).catch(() => undefined)
    still = names?.seasons[media.season]?.find(e => e.episode === media.episode)?.still
  }
  return { thumb: playing.thumb ?? still ?? card?.backdrop, fanart: playing.fanart ?? card?.backdrop }
}

/** One press of the phone's remote on a TV. */
async function control(dante: Dante, method: string, query: URLSearchParams, fetchImpl?: Fetch): Promise<ApiReply> {
  if (method !== 'POST') return { status: 405, body: { error: 'POST a button to press' } }
  const target = targetOf(dante, query)
  if ('status' in target) return target
  const p = pressOf(query)
  if ('error' in p) return bad(p.error)
  try {
    const done = await press(target, p, fetchImpl)
    if (done === 'nothing') return { status: 409, body: { error: `Nothing is playing on ${target.name}` } }
    return { status: 200, body: { ok: true } }
  } catch (err) {
    return offline(target, err)
  }
}

// --- What the person says of a recommendation ----------------------------------------------------------

const SAYS = ['not-for-me', 'seen', 'want'] as const

/**
 * "No es para mí", "Ya la vi" or "Me apetece" from the phone: Trakt hears it (hidden for good, watched and, if the
 * person said how they liked it, rated, or on the watchlist), the shelves lose a title not for the person or already
 * seen at once, and Dante keeps it (taste.ts).
 */
async function opinion(dante: Dante, method: string, query: URLSearchParams): Promise<ApiReply> {
  if (method !== 'POST') return { status: 405, body: { error: 'POST what the person says of a title' } }
  const say = SAYS.find(s => s === query.get('say'))
  if (!say) return bad(`say must be one of: ${SAYS.join(', ')}`)
  const imdb = query.get('imdb') ?? ''
  if (!/^tt\d+$/.test(imdb)) return bad('imdb must be an IMDb id, like tt0137523')
  const type: MediaType = query.get('type') === 'series' ? 'series' : 'movie'
  const liked = query.get('liked')
  if (liked !== null && liked !== 'true' && liked !== 'false') return bad('liked must say whether a title already seen was liked: true or false, or be left out')
  const rating = say === 'seen' && liked !== null ? { liked: liked === 'true' } : {}
  const trakt = await dante.trakt()
  if (!trakt || !(await trakt.connected())) {
    return { status: 409, body: { error: 'Trakt is not connected: run `dante trakt` on the Mac and approve the code on trakt.tv' } }
  }
  try {
    await trakt.tell(say === 'seen' ? { say, ...rating } : { say }, { type, imdb })
  } catch (err) {
    return { status: 502, body: { error: `Trakt did not take it: ${(err as Error).message}` } }
  }
  const feed = await dante.watchable()
  dante.taste().record({ say, ...rating, type, imdb, name: feed.titleOf(imdb)?.name })
  if (say === 'want') feed.invalidate()
  else feed.forget(imdb)
  return { status: 200, body: { done: true } }
}
