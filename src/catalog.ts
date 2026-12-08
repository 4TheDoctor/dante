import { getJson, HttpError, type Fetch } from './http.js'
import { CINEMETA } from './title.js'
import type { MediaType } from './types.js'

const TMDB = 'https://api.themoviedb.org/3'
const TMDB_IMAGES = 'https://image.tmdb.org/t/p'
/** Debrid Media Manager's open related-titles route (Trakt's list), no key. Called, never copied: DMM is AGPL. */
const DMM = 'https://debridmediamanager.com'
/** Stremio's cover service: a poster for any IMDb id, no key. */
const METAHUB_POSTERS = 'https://images.metahub.space/poster/medium'
/** How long a shelf or a list of recommendations is reused before asking again. */
const FRESH_MS = 60 * 60 * 1000
/** TMDB serves at most this many pages of any list. */
const TMDB_MAX_PAGES = 500

/** A film or series on a shelf, with what a TV needs to show it and the IMDb id it is played by. */
export interface CatalogTitle {
  imdbId: string
  type: MediaType
  /** In the screens' language when it comes from TMDB; the IMDb name otherwise. */
  name: string
  year?: number
  poster?: string
  backdrop?: string
  plot?: string
  /** TMDB users' average, out of 10. */
  rating?: number
}

/** Where a list came from, so the screen can say it. */
export type CatalogSource = 'tmdb' | 'cinemeta' | 'dmm'

export interface Shelf {
  id: string
  name: string
}

export interface ShelfPage {
  titles: CatalogTitle[]
  page: number
  pages: number
  source: CatalogSource
  /** Why a list came from the fallback, when it did. */
  warnings: string[]
}

/** A film's or series' page on the phone: everything but its versions. */
export interface TitleDetails {
  imdbId: string
  type: MediaType
  name: string
  year?: number
  plot?: string
  poster?: string
  backdrop?: string
  /** The name drawn as a logo, in the screens' language when there is one; PNG only, phones draw no SVG. */
  logo?: string
  /** Minutes, for a film. */
  runtime?: number
  genres: string[]
  /** Out of 10: TMDB users' average, or IMDb's when the card comes from Cinemeta. */
  rating?: number
  /** How many seasons a series has, the specials left out. */
  seasons?: number
  source: 'tmdb' | 'cinemeta'
  warnings: string[]
}

/** An episode as TMDB names it in the screens' language. */
export interface EpisodeName {
  episode: number
  title?: string
  still?: string
  /** Minutes. */
  runtime?: number
}

export interface SeasonNames {
  /** Season number → its episodes; a season TMDB does not have is missing. */
  seasons: Record<number, EpisodeName[]>
  warnings: string[]
}

/** The last episode of a series that has come out. */
export interface NewEpisode {
  season: number
  episode: number
  title?: string
  released?: string
}

export interface RelatedTitles {
  titles: CatalogTitle[]
  source: CatalogSource
  warnings: string[]
}

interface ShelfSpec {
  id: string
  en: string
  es: string
  /** TMDB list path. */
  tmdb: string
  /** The list depends on the country (what is in cinemas, popular there). */
  regional?: boolean
  /** The Cinemeta catalog that stands in for it without TMDB. */
  cinemeta: [MediaType, string]
}

const SHELVES: ShelfSpec[] = [
  { id: 'trending', en: 'Trending this week', es: 'Tendencias de la semana', tmdb: 'trending/all/week', cinemeta: ['movie', 'top'] },
  { id: 'movies-cinema', en: 'In cinemas', es: 'En cines', tmdb: 'movie/now_playing', regional: true, cinemeta: ['movie', 'top'] },
  { id: 'movies-popular', en: 'Popular films', es: 'Películas populares', tmdb: 'movie/popular', regional: true, cinemeta: ['movie', 'top'] },
  { id: 'series-popular', en: 'Popular series', es: 'Series populares', tmdb: 'tv/popular', cinemeta: ['series', 'top'] },
  { id: 'movies-top', en: 'Top rated films', es: 'Películas mejor valoradas', tmdb: 'movie/top_rated', regional: true, cinemeta: ['movie', 'imdbRating'] },
  { id: 'series-top', en: 'Top rated series', es: 'Series mejor valoradas', tmdb: 'tv/top_rated', cinemeta: ['series', 'imdbRating'] },
]

interface TmdbItem {
  id: number
  media_type?: string
  title?: string
  name?: string
  release_date?: string
  first_air_date?: string
  poster_path?: string | null
  backdrop_path?: string | null
  overview?: string
  vote_average?: number
}

interface TmdbList {
  page?: number
  total_pages?: number
  results?: TmdbItem[]
}

interface CinemetaMeta {
  id: string
  type?: string
  name?: string
  releaseInfo?: string
  poster?: string
  description?: string
}

interface CinemetaFullMeta extends CinemetaMeta {
  year?: string
  background?: string
  logo?: string
  runtime?: string
  genres?: string[]
  genre?: string[]
  imdbRating?: string
  videos?: Array<{ season?: number }>
}

interface TmdbDetails {
  title?: string
  name?: string
  release_date?: string
  first_air_date?: string
  overview?: string
  runtime?: number
  genres?: Array<{ name?: string }>
  vote_average?: number
  poster_path?: string | null
  backdrop_path?: string | null
  number_of_seasons?: number
  seasons?: Array<{ season_number?: number }>
  images?: { logos?: Array<{ file_path?: string; iso_639_1?: string | null; vote_average?: number }> }
}

interface TmdbEpisode {
  episode_number?: number
  name?: string
  still_path?: string | null
  runtime?: number | null
}

/** TMDB answers at most this many appended parts in one request. */
const TMDB_APPEND_MAX = 20
/** What TMDB calls an episode it has no name for in the asked language. */
const UNNAMED_EPISODE = /^(episodio|episode|capítulo)\s*\d+$/i

export interface CatalogOptions {
  tmdbKey?: string
  /** TMDB language, like es-ES. */
  language: string
  /** Country for regional lists, like ES. */
  region: string
  fetchImpl?: Fetch
}

/**
 * Shelves and recommendations for a TV. TMDB first, in the screens' language; without a key, or
 * when TMDB fails, Cinemeta fills the shelves and Trakt (through DMM) the recommendations.
 */
export class Catalog {
  private readonly cache = new Map<string, { at: number; value: unknown }>()
  /** TMDB id → IMDb id; they never change. null: TMDB knows no IMDb id for it. */
  private readonly imdbIds = new Map<string, string | null>()
  /** IMDb id → TMDB id, the other way round. null: TMDB does not know the title. */
  private readonly tmdbIds = new Map<string, number | null>()

  constructor(private readonly opts: CatalogOptions) {}

  /** Where the shelves come from while TMDB answers. */
  get source(): CatalogSource {
    return this.opts.tmdbKey ? 'tmdb' : 'cinemeta'
  }

  shelves(): Shelf[] {
    const spanish = this.opts.language.startsWith('es')
    return SHELVES.map(s => ({ id: s.id, name: spanish ? s.es : s.en }))
  }

  /** One page of a shelf. `id` must be one of shelves(). */
  async shelf(id: string, page = 1): Promise<ShelfPage> {
    const spec = SHELVES.find(s => s.id === id)
    if (!spec) throw new Error(`no shelf ${id}`)
    return this.remember(`shelf ${id} ${page}`, async () => {
      const warnings: string[] = []
      if (this.opts.tmdbKey) {
        try {
          const list = await this.tmdb<TmdbList>(spec.tmdb, { page: String(page), ...(spec.regional ? { region: this.opts.region } : {}) })
          const kind = spec.tmdb.startsWith('tv/') ? 'tv' : 'movie'
          return {
            titles: await this.fromTmdb(list.results ?? [], kind),
            page: list.page ?? page,
            pages: Math.min(list.total_pages ?? 1, TMDB_MAX_PAGES),
            source: 'tmdb' as const,
            warnings,
          }
        } catch (err) {
          warnings.push(`TMDB did not answer, so this shelf comes from Cinemeta: ${(err as Error).message}`)
        }
      }
      const [type, catalog] = spec.cinemeta
      const body = await getJson<{ metas?: CinemetaMeta[] }>(`${CINEMETA}/catalog/${type}/${catalog}.json`, { fetchImpl: this.opts.fetchImpl })
      const titles = (body.metas ?? [])
        .filter(m => /^tt\d+$/.test(m.id) && m.name)
        .map(m => ({
          imdbId: m.id,
          type: m.type === 'series' ? ('series' as const) : ('movie' as const),
          name: m.name!,
          year: yearOf(m.releaseInfo),
          poster: m.poster,
          plot: m.description,
        }))
      // Cinemeta's catalogs are one long page.
      return { titles, page: 1, pages: 1, source: 'cinemeta' as const, warnings }
    })
  }

  /** Titles like this one: TMDB's recommendations, else Trakt's related list through DMM. */
  async related(type: MediaType, imdbId: string): Promise<RelatedTitles> {
    return this.remember(`related ${type} ${imdbId}`, async () => {
      const warnings: string[] = []
      if (this.opts.tmdbKey) {
        try {
          const kind = type === 'series' ? 'tv' : 'movie'
          const id = await this.tmdbIdOf(kind, imdbId)
          if (id !== undefined) {
            const list = await this.tmdb<TmdbList>(`${kind}/${id}/recommendations`)
            const titles = await this.fromTmdb(list.results ?? [], kind)
            if (titles.length) return { titles, source: 'tmdb' as const, warnings }
          }
        } catch (err) {
          warnings.push(`TMDB did not answer, so these come from Trakt through DMM: ${(err as Error).message}`)
        }
      }
      try {
        const body = await getJson<{ results?: Array<{ title?: string; year?: number | null; ids?: { imdb?: string } }> }>(
          `${DMM}/api/related/${type === 'series' ? 'show' : 'movie'}?imdbId=${imdbId}`,
          { fetchImpl: this.opts.fetchImpl },
        )
        const titles = (body.results ?? [])
          .filter(r => /^tt\d+$/.test(r.ids?.imdb ?? '') && r.title)
          .map(r => ({ imdbId: r.ids!.imdb!, type, name: r.title!, year: r.year ?? undefined, poster: `${METAHUB_POSTERS}/${r.ids!.imdb}/img` }))
        return { titles, source: 'dmm' as const, warnings }
      } catch (err) {
        warnings.push(`DMM did not answer either: ${(err as Error).message}`)
        return { titles: [], source: 'dmm' as const, warnings }
      }
    })
  }

  /** A title's page: TMDB in the screens' language, else Cinemeta in English. */
  async details(type: MediaType, imdbId: string): Promise<TitleDetails> {
    return this.remember(`details ${type} ${imdbId}`, async () => {
      const warnings: string[] = []
      if (this.opts.tmdbKey) {
        try {
          const kind = type === 'series' ? 'tv' : 'movie'
          const id = await this.tmdbIdOf(kind, imdbId)
          if (id === undefined) {
            warnings.push(`TMDB does not know ${imdbId}, so this card comes from Cinemeta`)
          } else {
            const lang = this.opts.language.slice(0, 2)
            const d = await this.tmdb<TmdbDetails>(`${kind}/${id}`, {
              append_to_response: 'images',
              include_image_language: [...new Set([lang, 'en'])].join(',') + ',null',
            })
            return {
              imdbId,
              type,
              name: d.title ?? d.name ?? imdbId,
              year: yearOf(d.release_date ?? d.first_air_date),
              plot: d.overview || undefined,
              poster: d.poster_path ? `${TMDB_IMAGES}/w500${d.poster_path}` : undefined,
              backdrop: d.backdrop_path ? `${TMDB_IMAGES}/w1280${d.backdrop_path}` : undefined,
              logo: bestLogo(d.images?.logos ?? [], lang),
              runtime: kind === 'movie' ? d.runtime || undefined : undefined,
              genres: (d.genres ?? []).map(g => g.name).filter((g): g is string => !!g),
              rating: d.vote_average ? Math.round(d.vote_average * 10) / 10 : undefined,
              seasons: kind === 'tv' ? (d.seasons?.filter(s => (s.season_number ?? 0) > 0).length || d.number_of_seasons) : undefined,
              source: 'tmdb' as const,
              warnings,
            }
          }
        } catch (err) {
          warnings.push(`TMDB did not answer, so this card comes from Cinemeta: ${(err as Error).message}`)
        }
      }
      const body = await getJson<{ meta?: CinemetaFullMeta }>(`${CINEMETA}/meta/${type}/${imdbId}.json`, { fetchImpl: this.opts.fetchImpl })
      const m = body.meta ?? { id: imdbId }
      const seasons = new Set((m.videos ?? []).map(v => v.season ?? 0).filter(n => n > 0)).size
      const rating = Number.parseFloat(m.imdbRating ?? '')
      return {
        imdbId,
        type,
        name: m.name ?? imdbId,
        year: yearOf(m.releaseInfo ?? m.year),
        plot: m.description || undefined,
        poster: m.poster,
        backdrop: m.background,
        logo: m.logo,
        runtime: minutesOf(m.runtime),
        genres: m.genres ?? m.genre ?? [],
        rating: Number.isFinite(rating) ? rating : undefined,
        seasons: type === 'series' && seasons ? seasons : undefined,
        source: 'cinemeta' as const,
        warnings,
      }
    })
  }

  /**
   * The episodes' names, stills and lengths in the screens' language, from TMDB. Without a TMDB key
   * there are none. TMDB may number a season differently from the engines: the caller compares.
   */
  async seasonNames(imdbId: string, seasons: number[]): Promise<SeasonNames> {
    if (!this.opts.tmdbKey || !seasons.length) return { seasons: {}, warnings: [] }
    return this.remember(`seasons ${imdbId} ${seasons.join(',')}`, async () => {
      const id = await this.tmdbIdOf('tv', imdbId)
      if (id === undefined) return { seasons: {}, warnings: [`TMDB does not know ${imdbId}, so the episodes keep Cinemeta's names`] }
      const out: Record<number, EpisodeName[]> = {}
      for (let i = 0; i < seasons.length; i += TMDB_APPEND_MAX) {
        const chunk = seasons.slice(i, i + TMDB_APPEND_MAX)
        const body = await this.tmdb<Record<string, { episodes?: TmdbEpisode[] } | undefined>>(`tv/${id}`, {
          append_to_response: chunk.map(n => `season/${n}`).join(','),
        })
        for (const n of chunk) {
          const episodes = body[`season/${n}`]?.episodes
          if (!episodes) continue
          out[n] = episodes
            .filter(e => e.episode_number !== undefined)
            .map(e => ({
              episode: e.episode_number!,
              title: e.name && !UNNAMED_EPISODE.test(e.name.trim()) ? e.name : undefined,
              still: e.still_path ? `${TMDB_IMAGES}/w300${e.still_path}` : undefined,
              runtime: e.runtime || undefined,
            }))
        }
      }
      return { seasons: out, warnings: [] }
    })
  }

  /** Films out on digital or disc in the country in the last `days` days, the most popular first. TMDB only. */
  async recentFilms(today: Date, days: number, pages = 3): Promise<CatalogTitle[]> {
    const out: CatalogTitle[] = []
    for (let page = 1; page <= pages; page++) {
      const list = await this.tmdb<TmdbList>('discover/movie', {
        region: this.opts.region,
        // 4 digital, 5 physical: out of the cinemas, so there is a copy to watch.
        with_release_type: '4|5',
        'release_date.gte': isoDay(today, -days),
        'release_date.lte': isoDay(today, 0),
        sort_by: 'popularity.desc',
        page: String(page),
      })
      out.push(...(await this.fromTmdb(list.results ?? [], 'movie')))
      if (page >= (list.total_pages ?? 1)) break
    }
    return out
  }

  /** Series with an episode out in the last `days` days, the most popular first, with that episode. TMDB only. */
  async recentEpisodes(today: Date, days: number, pages = 2): Promise<Array<CatalogTitle & { episode: NewEpisode }>> {
    const out: Array<CatalogTitle & { episode: NewEpisode }> = []
    for (let page = 1; page <= pages; page++) {
      const list = await this.tmdb<TmdbList>('discover/tv', {
        'air_date.gte': isoDay(today, -days),
        'air_date.lte': isoDay(today, 0),
        // News, reality, soaps and talk shows: daily, and not what anyone looks for here.
        without_genres: '10763|10764|10766|10767',
        sort_by: 'popularity.desc',
        page: String(page),
      })
      const found = await Promise.all(
        (list.results ?? []).map(async item => {
          const [title] = await this.fromTmdb([item], 'tv')
          if (!title) return undefined
          const d = await this.tmdb<{ last_episode_to_air?: { season_number?: number; episode_number?: number; name?: string; air_date?: string } | null }>(`tv/${item.id}`)
          const last = d.last_episode_to_air
          if (!last?.season_number || !last.episode_number) return undefined
          const name = last.name?.trim()
          const episode: NewEpisode = {
            season: last.season_number,
            episode: last.episode_number,
            title: name && !UNNAMED_EPISODE.test(name) ? name : undefined,
            released: last.air_date || undefined,
          }
          return { ...title, episode }
        }),
      )
      out.push(...found.filter((t): t is CatalogTitle & { episode: NewEpisode } => t !== undefined))
      if (page >= (list.total_pages ?? 1)) break
    }
    return out
  }

  /** A title by its TMDB or IMDb id, in the screens' language; undefined when it cannot be played. TMDB only. */
  async titleFor(kind: 'movie' | 'tv', ids: { tmdb?: number | null; imdb?: string | null }): Promise<CatalogTitle | undefined> {
    const imdbId = ids.imdb && /^tt\d+$/.test(ids.imdb) ? ids.imdb : undefined
    const tmdbId = ids.tmdb ?? (imdbId ? await this.tmdbIdOf(kind, imdbId) : undefined)
    if (!tmdbId) return undefined
    const item = await this.tmdb<TmdbItem>(`${kind}/${tmdbId}`)
    const playedBy = imdbId ?? (await this.imdbOf(kind, tmdbId))
    return playedBy ? toTitle({ ...item, id: tmdbId }, kind, playedBy) : undefined
  }

  /** An episode's name in the screens' language; undefined when TMDB has none in it. */
  async episodeName(tmdbId: number, season: number, episode: number): Promise<string | undefined> {
    const found = await this.tmdb<{ name?: string }>(`tv/${tmdbId}/season/${season}/episode/${episode}`)
    const name = found.name?.trim()
    return name && !UNNAMED_EPISODE.test(name) ? name : undefined
  }

  /** A list as it was a moment ago, or a fresh one. Lists that needed a fallback are asked again next time. */
  private async remember<T extends { warnings: string[] }>(key: string, make: () => Promise<T>): Promise<T> {
    const hit = this.cache.get(key)
    if (hit && Date.now() - hit.at < FRESH_MS) return hit.value as T
    const value = await make()
    if (!value.warnings.length) {
      // A TV opens a few hundred lists at most in a day; this keeps a long-running server small.
      if (this.cache.size > 1000) this.cache.clear()
      this.cache.set(key, { at: Date.now(), value })
    }
    return value
  }

  private async tmdb<T>(path: string, params: Record<string, string> = {}): Promise<T> {
    const query = new URLSearchParams({ api_key: this.opts.tmdbKey ?? '', language: this.opts.language, ...params })
    // getJson's errors name the host and path only: the key in the query never reaches a message.
    const body = await getJson<T & { success?: boolean; status_message?: string }>(`${TMDB}/${path}?${query}`, { fetchImpl: this.opts.fetchImpl })
    if (body.success === false) throw new HttpError(`TMDB: ${body.status_message ?? 'refused the request'}`)
    return body
  }

  /** TMDB's list items as titles; the ones TMDB knows no IMDb id for cannot be played, and are left out. */
  private async fromTmdb(items: TmdbItem[], kind: 'movie' | 'tv'): Promise<CatalogTitle[]> {
    const titles = await Promise.all(
      items.map(async item => {
        const itemKind = item.media_type ?? kind
        if (itemKind !== 'movie' && itemKind !== 'tv') return undefined
        const imdbId = await this.imdbOf(itemKind, item.id)
        return imdbId ? toTitle(item, itemKind, imdbId) : undefined
      }),
    )
    return titles.filter((t): t is CatalogTitle => t !== undefined)
  }

  /** TMDB's id for an IMDb one; undefined when TMDB does not know the title. Throws when TMDB fails. */
  private async tmdbIdOf(kind: 'movie' | 'tv', imdbId: string): Promise<number | undefined> {
    const key = `${kind} ${imdbId}`
    if (!this.tmdbIds.has(key)) {
      const found = await this.tmdb<{ movie_results?: TmdbItem[]; tv_results?: TmdbItem[] }>(`find/${imdbId}`, { external_source: 'imdb_id' })
      this.tmdbIds.set(key, (kind === 'tv' ? found.tv_results : found.movie_results)?.[0]?.id ?? null)
    }
    return this.tmdbIds.get(key) ?? undefined
  }

  private async imdbOf(kind: 'movie' | 'tv', id: number): Promise<string | undefined> {
    const key = `${kind}/${id}`
    if (this.imdbIds.has(key)) return this.imdbIds.get(key) ?? undefined
    try {
      const ids = await this.tmdb<{ imdb_id?: string | null }>(`${key}/external_ids`)
      const imdbId = ids.imdb_id && /^tt\d+$/.test(ids.imdb_id) ? ids.imdb_id : null
      this.imdbIds.set(key, imdbId)
      return imdbId ?? undefined
    } catch {
      // Not remembered: the next list asks again.
      return undefined
    }
  }
}

function toTitle(item: TmdbItem, kind: 'movie' | 'tv', imdbId: string): CatalogTitle {
  return {
    imdbId,
    type: kind === 'tv' ? 'series' : 'movie',
    name: item.title ?? item.name ?? imdbId,
    year: yearOf(item.release_date ?? item.first_air_date),
    poster: item.poster_path ? `${TMDB_IMAGES}/w500${item.poster_path}` : undefined,
    backdrop: item.backdrop_path ? `${TMDB_IMAGES}/w1280${item.backdrop_path}` : undefined,
    plot: item.overview || undefined,
    rating: item.vote_average ? Math.round(item.vote_average * 10) / 10 : undefined,
  }
}

/** The logo to show: the screens' language first, then English, then one with no words; the best voted of each. */
function bestLogo(logos: NonNullable<TmdbDetails['images']>['logos'] & object, lang: string): string | undefined {
  const order = [lang, 'en', null]
  const rank = (l: { iso_639_1?: string | null }) => {
    const i = order.indexOf(l.iso_639_1 ?? null)
    return i === -1 ? order.length : i
  }
  const best = logos
    .filter(l => l.file_path && !l.file_path.toLowerCase().endsWith('.svg'))
    .sort((a, b) => rank(a) - rank(b) || (b.vote_average ?? 0) - (a.vote_average ?? 0))[0]
  return best ? `${TMDB_IMAGES}/w500${best.file_path}` : undefined
}

/** Minutes from Cinemeta's "136 min" or "2h 16min". */
function minutesOf(text?: string): number | undefined {
  const h = /(\d+)\s*h/i.exec(text ?? '')
  const m = /(\d+)\s*min/i.exec(text ?? '')
  const total = Number(h?.[1] ?? 0) * 60 + Number(m?.[1] ?? 0)
  return total || undefined
}

/** The day `offset` days from `today`, as TMDB filters dates: 2026-12-07. */
function isoDay(today: Date, offset: number): string {
  return new Date(today.getTime() + offset * 86_400_000).toISOString().slice(0, 10)
}

function yearOf(text?: string): number | undefined {
  const m = /(\d{4})/.exec(text ?? '')
  return m ? Number(m[1]) : undefined
}
