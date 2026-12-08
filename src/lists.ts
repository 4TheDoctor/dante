import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

/**
 * The lists Dante prepared for the Kodi add-on (Dragon Ball without the filler, and so on), read from the
 * add-on's folder on this computer, the same files copied to the TVs. What plays each episode (its AllDebrid
 * magnet and link) never leaves this computer: the TV's add-on unlocks it when the episode starts.
 */

export interface ListEpisode {
  /** The episode's number in the series, which is how the add-on names it. */
  n: number
  title: string
  plot?: string
  thumb?: string
  season?: number
  episode?: number
}

export interface DanteList {
  id: string
  title: string
  show: string
  plot?: string
  poster?: string
  fanart?: string
  episodes: ListEpisode[]
}

/** The lists in the folder, by file name as the add-on shows them; a file that is not a list is left out. */
export function readLists(dir: string): DanteList[] {
  let names: string[]
  try {
    names = readdirSync(dir).filter(n => n.endsWith('.json')).sort()
  } catch {
    return []
  }
  return names.flatMap(name => {
    try {
      const list = toList(JSON.parse(readFileSync(join(dir, name), 'utf8')))
      return list ? [list] : []
    } catch {
      return []
    }
  })
}

const text = (v: unknown) => (typeof v === 'string' && v ? v : undefined)
const whole = (v: unknown) => (typeof v === 'number' && Number.isInteger(v) && v >= 0 ? v : undefined)

function toList(raw: Record<string, unknown>): DanteList | undefined {
  const id = text(raw.id)
  if (!id || !/^[a-z0-9_-]+$/i.test(id) || !Array.isArray(raw.episodes)) return undefined
  const episodes = (raw.episodes as Array<Record<string, unknown>>).flatMap((e): ListEpisode[] => {
    const n = whole(e.n)
    if (n === undefined) return []
    return [{ n, title: text(e.title) ?? `${n}`, plot: text(e.plot), thumb: text(e.thumb), season: whole(e.season), episode: whole(e.episode) }]
  })
  return { id, title: text(raw.title) ?? id, show: text(raw.show) ?? text(raw.title) ?? id, plot: text(raw.plot), poster: text(raw.poster), fanart: text(raw.fanart), episodes }
}

/** The add-on URL of one episode of a list, written exactly as the add-on writes it, so Kodi's watched marks apply. */
export function episodeUrl(listId: string, n: number): string {
  return `plugin://plugin.video.dante/?play=${encodeURIComponent(listId)}&n=${n}`
}

/** The add-on folder that holds, for each list, the episode to go on with. */
export const CONTINUE_FOLDER = 'plugin://plugin.video.dante/?action=continue&after=0&current=1'

/** {list id: episode n} from the files of that folder. */
export function goesOn(files: Array<{ file?: string }>): Map<string, number> {
  const found = new Map<string, number>()
  for (const f of files) {
    try {
      const url = new URL(f.file ?? '')
      const id = url.searchParams.get('play')
      const n = Number(url.searchParams.get('n'))
      if (id && Number.isInteger(n) && !found.has(id)) found.set(id, n)
    } catch {
      // Not one of the add-on's episodes.
    }
  }
  return found
}

export const ADDON_ID = 'plugin.video.dante'
/** The add-on version that lists from an episode on and tells each episode's state. */
export const STATE_SINCE = '0.4.1'

/** Whether an add-on version is `wanted` or newer. */
export function atLeast(version: string, wanted: string): boolean {
  const a = version.split('.').map(Number)
  const b = wanted.split('.').map(Number)
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    const d = (a[i] ?? 0) - (b[i] ?? 0)
    if (d) return d > 0
  }
  return true
}

/** The add-on folder that tells each episode of a list: watched, where it was left, when it was played. */
export const stateFolder = (listId: string) => `plugin://plugin.video.dante/?action=state&list=${encodeURIComponent(listId)}`

/** The add-on folder with a list's episodes from episode n on, as Kodi queues them. */
export const listFrom = (listId: string, n: number) => `plugin://plugin.video.dante/?list=${encodeURIComponent(listId)}&from=${n}`

/** What a TV's Kodi kept of an episode. */
export interface Kept {
  playcount: number
  /** When it was last played, as Kodi writes it ("2026-12-07 15:39:32"); '' when never. */
  last: string
  /** Where it was left, in seconds; 0 when it was not. */
  resume: number
  total: number
}

interface KodiFile {
  file?: string
  playcount?: number
  resume?: { position?: number; total?: number }
  lastplayed?: string
}

/** {episode n: what was kept} from the files of the state folder. */
export function keptOf(files: KodiFile[]): Map<number, Kept> {
  const kept = new Map<number, Kept>()
  for (const [n, f] of goesOnFiles(files)) {
    kept.set(n, { playcount: f.playcount ?? 0, last: f.lastplayed ?? '', resume: f.resume?.position ?? 0, total: f.resume?.total ?? 0 })
  }
  return kept
}

function goesOnFiles(files: KodiFile[]): Array<[number, KodiFile]> {
  return files.flatMap((f): Array<[number, KodiFile]> => {
    try {
      const n = Number(new URL(f.file ?? '').searchParams.get('n'))
      return Number.isInteger(n) && n > 0 ? [[n, f]] : []
    } catch {
      return []
    }
  })
}

/**
 * Several TVs' states as one: an episode watched on either is watched, and its latest play says where it was
 * left; `tv` is the index of the TV with that latest play.
 */
export function merge(states: Array<Map<number, Kept> | undefined>): Map<number, Kept & { tv: number }> {
  const all = new Map<number, Kept & { tv: number }>()
  states.forEach((state, tv) => {
    for (const [n, k] of state ?? []) {
      const old = all.get(n)
      if (!old) {
        all.set(n, { ...k, tv })
        continue
      }
      const latest = k.last > old.last ? { ...k, tv } : old
      all.set(n, { ...latest, playcount: Math.max(old.playcount, k.playcount) })
    }
  })
  return all
}

/**
 * The episode a list goes on with, as the add-on works it out: the one left halfway if that was the last thing
 * played, else the one after the furthest watched (furthest, not latest: watching an old one again does not send
 * you back). `by` is the episode whose play decided it. undefined when nothing was played or the list is done.
 */
export function goesOnAt(episodes: ListEpisode[], state: Map<number, Kept>): { index: number; by: number } | undefined {
  const watched = [...state].filter(([, k]) => k.playcount > 0).map(([n]) => n)
  const furthest = watched.length ? Math.max(...watched) : 0
  const furthestAt = furthest ? state.get(furthest)!.last : ''
  const halfway = [...state].filter(([, k]) => k.resume > 0 && k.last > furthestAt).sort(([, a], [, b]) => (a.last < b.last ? 1 : -1))
  if (halfway.length) {
    const n = halfway[0]![0]
    const index = episodes.findIndex(e => e.n === n)
    return index < 0 ? undefined : { index, by: n }
  }
  if (!furthest) return undefined
  const index = episodes.findIndex(e => e.n > furthest)
  return index < 0 ? undefined : { index, by: furthest }
}
