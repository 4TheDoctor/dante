import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import type { Catalog, CatalogTitle, NewEpisode } from './catalog.js'
import type { Dante } from './service.js'
import { mapLimit, type Trakt, type TraktIds } from './trakt.js'
import type { MediaRef, Ranked } from './types.js'

/** How far back a film's digital or disc release still counts as new. */
const NEW_FILM_DAYS = 120
/** How far back an episode counts as this week's. */
const NEW_EPISODE_DAYS = 7
/** After this the lists are asked for again; the last feed is shown meanwhile. */
const STALE_MS = 30 * 60_000
/** A title's search in the engines is reused this long: what an engine has changes slowly. */
const CHECK_TTL_MS = 12 * 3600_000
/** After a check that failed, how long before trying again. */
const RETRY_MS = 15 * 60_000
/** Engine searches at once. Torrentio answers HTTP 429 to four at once for a hundred titles. */
const AT_ONCE = 2
/** Each search waits this long after the last one. */
const PAUSE_MS = 500
/** When an engine says too many requests: wait this long, then ask again; then longer. */
const BACKOFF_MS = [10_000, 30_000, 60_000]
/** TMDB cards asked at once. */
const CARDS_AT_ONCE = 6
/** How many of each list are looked at. */
const LIMITS = { paused: 20, next: 30, films: 30, series: 20, watchlistFilms: 40, watchlistSeries: 20, newFilmPages: 2 }

/** What the engines and the debrid said about a title when the feed was checked. */
export interface Availability {
  /** Versions left after the preferences (no cams, no 3D). */
  versions: number
  /** At least one says it has Castilian audio. */
  castilian: boolean
  fourK: boolean
  /** The best version is ready on AllDebrid; null when it could not be asked. */
  ready: boolean | null
}

export interface WatchableTitle extends CatalogTitle {
  available: Availability
  /** For a series: the episode it is about (the next one, or the one left halfway). */
  episode?: NewEpisode
  /** Percent watched, for what was left halfway. */
  progress?: number
}

export interface WatchableShelf {
  id: string
  name: string
  /** Where the shelf comes from, in a sentence. */
  about: string
  /** The big title on top comes from this shelf. */
  feature?: boolean
  titles: WatchableTitle[]
}

/** Where the shelves came from: the person's Trakt, or only what came out (no Trakt yet). */
export type FeedSource = 'trakt' | 'tmdb'

export interface WatchableFeed {
  shelves: WatchableShelf[]
  source: FeedSource
  /** When the lists were last built; null before the first. */
  checkedAt: string | null
  /** How far the check under way got; null when none is running. */
  building: { done: number; total: number } | null
  warnings: string[]
}

/** One search in the engines, kept so the next build does not repeat it. */
interface Check extends Availability {
  at: string
  /** The best version's info hash, to ask the debrid whether it is ready. */
  hash?: string
}

interface Snapshot {
  shelves: WatchableShelf[]
  checkedAt: string
  warnings: string[]
  source?: FeedSource
  checks?: Record<string, Check>
}

/** A title for a shelf, once the engines have it. */
interface Wanted {
  /** Which shelves may take it. */
  group: string
  title: CatalogTitle
  /** The episode shown with it. */
  episode?: NewEpisode
  /** The episode searched when it is not the one shown: a series offered whole is checked by its first. */
  probe?: { season: number; episode: number }
  progress?: number
}

interface ShelfSpec {
  id: string
  group: string
  es: [name: string, about: string]
  en: [name: string, about: string]
  feature?: boolean
  keep?: (check: Check) => boolean
}

interface Plan {
  specs: ShelfSpec[]
  items: Wanted[]
}

const castilian = (c: Check) => c.castilian

const TRAKT_SHELVES: ShelfSpec[] = [
  { id: 'continue', group: 'continue', es: ['Seguir viendo', 'Lo que dejaste a medias, según Trakt.'], en: ['Continue watching', 'What you left halfway, as Trakt has it.'] },
  {
    id: 'next-episodes',
    group: 'next',
    es: ['Tus series', 'El siguiente episodio de cada serie que estás viendo; las que tienen uno nuevo, primero.'],
    en: ['Your series', 'The next episode of each series you are watching; those with a new one first.'],
  },
  {
    id: 'movies-for-you',
    group: 'films',
    feature: true,
    es: ['Películas para ti', 'Trakt te las recomienda por lo que has visto. Ninguna está vista ni en tu lista.'],
    en: ['Films for you', 'Trakt recommends them from what you watched. None is seen or on your list.'],
  },
  {
    id: 'series-for-you',
    group: 'series',
    feature: true,
    es: ['Series para ti', 'Trakt te las recomienda por lo que has visto. Ninguna está vista ni en tu lista.'],
    en: ['Series for you', 'Trakt recommends them from what you watched. None is seen or on your list.'],
  },
  { id: 'watchlist', group: 'watchlist', es: ['Tu lista', 'Lo que guardaste en Trakt para ver, lo último primero.'], en: ['Your list', 'What you saved on Trakt to watch, the latest first.'] },
  {
    id: 'films-castilian',
    group: 'new-films',
    keep: castilian,
    es: ['Estrenos en castellano', 'Salieron en digital o en disco en España en los últimos 4 meses y no las has visto.'],
    en: ['New films in Castilian Spanish', 'Out on digital or disc in Spain in the last 4 months, and not seen yet.'],
  },
]

const TMDB_SHELVES: ShelfSpec[] = [
  {
    id: 'films-castilian',
    group: 'new-films',
    keep: castilian,
    feature: true,
    es: ['Películas nuevas en castellano', 'Salieron en digital o en disco en España en los últimos 4 meses.'],
    en: ['New films in Castilian Spanish', 'Out on digital or disc in Spain in the last 4 months.'],
  },
  {
    id: 'episodes-new',
    group: 'new-episodes',
    es: ['Episodios nuevos de la semana', 'Series con un episodio nuevo en los últimos 7 días, las más populares primero.'],
    en: ["This week's new episodes", 'Series with a new episode in the last 7 days, the most popular first.'],
  },
  {
    id: 'films-original',
    group: 'new-films',
    keep: c => !c.castilian,
    es: ['Películas nuevas, aún sin castellano', 'Salieron en los últimos 4 meses; de momento, solo en versión original.'],
    en: ['New films, no Castilian yet', 'Out in the last 4 months; for now, only in their original language.'],
  },
]

/**
 * What can be watched now. With the person's Trakt: what they left halfway, the next episode of
 * their series, what Trakt recommends from their history and their watchlist; without it, the films
 * and episodes that just came out. Each title is searched in the engines and only what has versions
 * stays. Built in the background and kept on disk, so a phone opens it at once.
 */
export class Watchable {
  /** undefined: not read from disk yet. */
  private snapshot?: Snapshot | null
  private failure?: { warnings: string[]; at: number }
  private progress: { done: number; total: number } | null = null
  private building?: Promise<void>
  /** Something was watched: the next look builds the lists again, whatever their age. */
  private outdated = false

  private readonly now: () => Date
  private readonly sleep: (ms: number) => Promise<void>

  constructor(
    private readonly dante: Dante,
    private readonly path: string,
    clock: { now: () => Date; sleep: (ms: number) => Promise<void> },
  ) {
    this.now = clock.now
    this.sleep = clock.sleep
  }

  /** The feed as it is, at once. Starts building it again when it is old or Trakt was just connected. */
  async current(): Promise<WatchableFeed> {
    const snapshot = this.read()
    const trakt = await this.dante.trakt()
    const source: FeedSource = trakt && (await trakt.connected()) ? 'trakt' : 'tmdb'
    const now = this.now().getTime()
    const stale = !snapshot || this.outdated || (snapshot.source ?? 'tmdb') !== source || now - Date.parse(snapshot.checkedAt) > STALE_MS
    const waiting = this.failure !== undefined && now - this.failure.at < RETRY_MS
    if (stale && !waiting && !this.building) {
      this.outdated = false
      this.building = this.check(source === 'trakt' ? trakt : undefined).finally(() => {
        this.building = undefined
        this.progress = null
      })
    }
    return {
      shelves: snapshot?.shelves ?? [],
      // The source of the shelves on screen: a feed saved before the Trakt shelves existed has the new releases.
      source: snapshot ? (snapshot.source ?? 'tmdb') : source,
      checkedAt: snapshot?.checkedAt ?? null,
      building: this.building ? this.progress : null,
      warnings: this.failure?.warnings ?? snapshot?.warnings ?? [],
    }
  }

  /** Resolves when the check under way, if any, has finished. */
  whenBuilt(): Promise<void> {
    return this.building ?? Promise.resolve()
  }

  /** A title on the shelves, by its IMDb id. */
  titleOf(imdbId: string): WatchableTitle | undefined {
    return this.read()?.shelves.flatMap(s => s.titles).find(t => t.imdbId === imdbId)
  }

  /** Takes a title off every shelf at once, without waiting for the next look at Trakt; a shelf left empty goes. */
  forget(imdbId: string): void {
    const snapshot = this.read()
    if (!snapshot) return
    const shelves = snapshot.shelves.map(s => ({ ...s, titles: s.titles.filter(t => t.imdbId !== imdbId) })).filter(s => s.titles.length)
    this.save({ ...snapshot, shelves })
  }

  /** Something was just watched: the next look asks Trakt again. */
  invalidate(): void {
    this.outdated = true
    this.failure = undefined
  }

  private async check(trakt: Trakt | undefined): Promise<void> {
    this.progress = { done: 0, total: 0 }
    const today = this.now()
    try {
      const catalog = await this.dante.catalog()
      if (catalog.source !== 'tmdb') {
        return this.fail(['There is no TMDB key: Dante needs TMDB to know which films and episodes came out. Store it under dante.tmdb in the Keychain, or in [catalog] tmdb in dante.toml.'])
      }
      const plan = trakt ? await traktPlan(trakt, catalog, today) : await tmdbPlan(catalog, today)
      // What the person said is not for them stays off every shelf, wherever it comes from.
      const notForMe = this.dante.taste().notForMe()
      plan.items = plan.items.filter(w => !notForMe.has(w.title.imdbId))

      const previous = this.read()?.checks ?? {}
      const checks: Record<string, Check> = {}
      const todo: Wanted[] = []
      for (const w of plan.items) {
        const key = keyOf(w)
        const old = previous[key]
        if (old && today.getTime() - Date.parse(old.at) < CHECK_TTL_MS) checks[key] = old
        else if (!todo.some(t => keyOf(t) === key)) todo.push(w)
      }

      this.progress = { done: 0, total: todo.length }
      /** Titles no engine could be asked about, with the first reason. */
      const unchecked: string[] = []
      const fresh: Check[] = []
      await mapLimit(todo, AT_ONCE, async w => {
        const found = await this.search(mediaOf(w))
        this.progress!.done++
        if (!found.ranked.length && found.errors.length) {
          unchecked.push(found.errors[0]!)
          return
        }
        const check = summarize(found.ranked, today)
        checks[keyOf(w)] = check
        fresh.push(check)
      })

      const watchable = Object.values(checks).filter(c => c.versions > 0)
      if (!watchable.length && unchecked.length) {
        return this.fail([`The engines did not answer: ${unchecked[0]}`])
      }
      const warnings: string[] = []
      if (unchecked.length) {
        warnings.push(`${unchecked.length} of ${todo.length} titles could not be checked, so they are not on the shelves: ${unchecked[0]}`)
      }
      await this.readiness(fresh.filter(c => c.versions > 0), warnings)

      const spanish = this.dante.config.ui_language === 'es'
      const shelves = plan.specs
        .map((spec): WatchableShelf => {
          const [name, about] = spanish ? spec.es : spec.en
          const titles = plan.items
            .filter(w => w.group === spec.group)
            .flatMap(w => {
              const check = checks[keyOf(w)]
              return check && check.versions > 0 && (spec.keep?.(check) ?? true) ? [toTitle(w, check)] : []
            })
          return { id: spec.id, name, about, ...(spec.feature ? { feature: true } : {}), titles }
        })
        .filter(s => s.titles.length)
      this.save({ shelves, checkedAt: today.toISOString(), warnings, source: trakt ? 'trakt' : 'tmdb', checks })
    } catch (err) {
      this.fail([`The feed could not be checked: ${(err as Error).message}`])
    }
  }

  /** One title in the engines, unhurried: a pause first, and patience when an engine is busy. */
  private async search(media: MediaRef): Promise<{ ranked: Ranked[]; errors: string[] }> {
    for (let attempt = 0; ; attempt++) {
      await this.sleep(PAUSE_MS)
      const found = await this.dante.peek(media).catch(err => ({ ranked: [] as Ranked[], errors: [(err as Error).message], limited: false }))
      if (!found.limited || attempt >= BACKOFF_MS.length) return found
      await this.sleep(BACKOFF_MS[attempt]!)
    }
  }

  /** Whether the best version of each new title is ready on AllDebrid, asked in one go. */
  private async readiness(list: Check[], warnings: string[]): Promise<void> {
    const hashes = [...new Set(list.map(c => c.hash).filter((h): h is string => !!h))]
    if (!hashes.length) return
    try {
      const client = await this.dante.debrid('alldebrid')
      const answer = await client.checkCached(hashes)
      if (client.cleanupFailures.length) {
        warnings.push(`AllDebrid: added to check the cache but could not remove: ${client.cleanupFailures.join(', ')}. Remove them by hand.`)
      }
      for (const c of list) if (c.hash) c.ready = answer[c.hash] ?? false
    } catch (err) {
      warnings.push(`AllDebrid could not be asked which are ready: ${(err as Error).message}`)
    }
  }

  private read(): Snapshot | null {
    if (this.snapshot === undefined) {
      try {
        this.snapshot = JSON.parse(readFileSync(this.path, 'utf8')) as Snapshot
      } catch {
        this.snapshot = null
      }
    }
    return this.snapshot
  }

  private save(snapshot: Snapshot): void {
    this.snapshot = snapshot
    this.failure = undefined
    try {
      mkdirSync(dirname(this.path), { recursive: true })
      const tmp = `${this.path}.tmp`
      writeFileSync(tmp, `${JSON.stringify(snapshot)}\n`)
      renameSync(tmp, this.path)
    } catch {
      // Kept in memory; the next start checks again.
    }
  }

  /** A check that found nothing keeps the last feed, and says why. */
  private fail(warnings: string[]): void {
    this.failure = { warnings, at: this.now().getTime() }
  }
}

/** The person's lists, in shelf order; a title already on a shelf is not offered again further down. */
async function traktPlan(trakt: Trakt, catalog: Catalog, today: Date): Promise<Plan> {
  const [paused, next, films, series, listFilms, listSeries, seen, newFilms] = await Promise.all([
    trakt.paused(LIMITS.paused),
    trakt.upNext(LIMITS.next),
    trakt.recommended('movies', LIMITS.films),
    trakt.recommended('shows', LIMITS.series),
    trakt.watchlist('movies', LIMITS.watchlistFilms),
    trakt.watchlist('shows', LIMITS.watchlistSeries),
    trakt.watchedFilms(),
    catalog.recentFilms(today, NEW_FILM_DAYS, LIMITS.newFilmPages),
  ])
  type Pick = Omit<Wanted, 'title'> & { kind: 'movie' | 'tv'; ids: TraktIds }
  const FIRST = { season: 1, episode: 1 }
  const picks: Pick[] = [
    ...paused.map(p =>
      p.kind === 'movie'
        ? { group: 'continue', kind: 'movie' as const, ids: p.movie!.ids, progress: Math.round(p.progress) }
        : {
            group: 'continue',
            kind: 'tv' as const,
            ids: p.show!.ids,
            episode: { season: p.episode!.season, episode: p.episode!.number, title: p.episode!.title ?? undefined },
            progress: Math.round(p.progress),
          },
    ),
    ...next.map(n => ({
      group: 'next',
      kind: 'tv' as const,
      ids: n.show.ids,
      episode: { season: n.episode.season, episode: n.episode.number, title: n.episode.title ?? undefined, released: n.episode.first_aired?.slice(0, 10) },
    })),
    ...films.map(f => ({ group: 'films', kind: 'movie' as const, ids: f.ids })),
    ...series.map(s => ({ group: 'series', kind: 'tv' as const, ids: s.ids, probe: FIRST })),
    ...listFilms.map(f => ({ group: 'watchlist', kind: 'movie' as const, ids: f.ids })),
    ...listSeries.map(s => ({ group: 'watchlist', kind: 'tv' as const, ids: s.ids, probe: FIRST })),
  ]
  const taken = new Set<string>()
  const unique = picks.filter(p => {
    const id = p.ids.imdb ?? `tmdb:${p.kind}:${p.ids.tmdb}`
    if (taken.has(id)) return false
    taken.add(id)
    return true
  })
  const cards = await mapLimit(unique, CARDS_AT_ONCE, async ({ kind, ids, ...wanted }): Promise<Wanted | undefined> => {
    const title = await catalog.titleFor(kind, ids).catch(() => undefined)
    if (!title) return undefined
    if (wanted.episode && ids.tmdb) {
      const name = await catalog.episodeName(ids.tmdb, wanted.episode.season, wanted.episode.episode).catch(() => undefined)
      if (name) wanted.episode = { ...wanted.episode, title: name }
    }
    return { ...wanted, title }
  })
  const items = cards.filter((w): w is Wanted => w !== undefined)
  for (const title of newFilms) {
    if (!seen.has(title.imdbId) && !taken.has(title.imdbId)) items.push({ group: 'new-films', title })
  }
  return { specs: TRAKT_SHELVES, items }
}

/** Without Trakt: the films out on digital or disc in the last months and the series with an episode this week. */
async function tmdbPlan(catalog: Catalog, today: Date): Promise<Plan> {
  const [films, series] = await Promise.all([catalog.recentFilms(today, NEW_FILM_DAYS), catalog.recentEpisodes(today, NEW_EPISODE_DAYS)])
  return {
    specs: TMDB_SHELVES,
    items: [
      ...films.map(title => ({ group: 'new-films', title })),
      ...series.map(({ episode, ...title }) => ({ group: 'new-episodes', title, episode })),
    ],
  }
}

function mediaOf(w: Wanted): MediaRef {
  const searched = w.probe ?? (w.episode ? { season: w.episode.season, episode: w.episode.episode } : undefined)
  return { type: w.title.type, imdbId: w.title.imdbId, title: w.title.name, year: w.title.year, season: searched?.season, episode: searched?.episode }
}

function keyOf(w: Wanted): string {
  const m = mediaOf(w)
  return [m.type, m.imdbId, m.season ?? '', m.episode ?? ''].join(':')
}

function summarize(ranked: Ranked[], today: Date): Check {
  return {
    at: today.toISOString(),
    versions: ranked.length,
    castilian: ranked.some(r => r.languages.includes('spa')),
    fourK: ranked.some(r => r.info.resolution === '2160p'),
    hash: ranked[0]?.candidate.infoHash?.toLowerCase(),
    ready: null,
  }
}

function toTitle(w: Wanted, c: Check): WatchableTitle {
  return {
    ...w.title,
    ...(w.episode ? { episode: w.episode } : {}),
    ...(w.progress !== undefined ? { progress: w.progress } : {}),
    available: { versions: c.versions, castilian: c.castilian, fourK: c.fourK, ready: c.ready },
  }
}
