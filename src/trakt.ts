import { HttpError, redactUrl, request, type Fetch } from './http.js'
import { resolveSecret, storeSecret } from './secrets.js'

const API = 'https://api.trakt.tv'
/** The token is renewed this long before it runs out (Trakt's last 7 days). */
const RENEW_EARLY_MS = 24 * 3600_000
/** Series whose progress is asked at once. */
const AT_ONCE = 4
/** Where the token is kept, as JSON. */
export const TOKEN_SERVICE = 'dante.trakt'
const NOT_CONNECTED = 'Trakt is not connected: run `dante trakt` on the Mac and approve the code on trakt.tv'

export interface TraktToken {
  access: string
  refresh: string
  /** Milliseconds since 1970. */
  expiresAt: number
}

/** Where the token lives between runs: the Keychain, or memory in tests. */
export interface TokenStore {
  read(): Promise<TraktToken | undefined>
  write(token: TraktToken): Promise<void>
}

export interface TraktIds {
  trakt?: number
  slug?: string
  imdb?: string | null
  tmdb?: number | null
}

export interface TraktItem {
  title?: string
  year?: number
  ids: TraktIds
}

export interface TraktEpisode {
  season: number
  number: number
  title?: string | null
  first_aired?: string | null
}

/** What the person says of a title they were offered. */
/** A title already seen may come with whether it was liked; without it, it is marked but not rated. */
export type Opinion = { say: 'not-for-me' } | { say: 'seen'; liked?: boolean } | { say: 'want' }

/** Something left halfway: a film, or an episode of a series. */
export interface Paused {
  kind: 'movie' | 'episode'
  /** Percent watched. */
  progress: number
  pausedAt: string
  movie?: TraktItem
  show?: TraktItem
  episode?: TraktEpisode
}

/** The episode to watch next in a series being watched. */
export interface NextUp {
  show: TraktItem
  episode: TraktEpisode
  lastWatchedAt: string
}

export interface DeviceCode {
  deviceCode: string
  userCode: string
  verificationUrl: string
  /** Seconds the code lasts. */
  expiresIn: number
  /** Seconds between polls. */
  interval: number
}

/** What is being played, as the TV says it. */
export interface Playing {
  type: 'movie' | 'series'
  imdb?: string
  tmdb?: number
  season?: number
  episode?: number
}

export type ScrobbleAction = 'start' | 'pause' | 'stop'

export interface TraktOptions {
  clientId: string
  /** Apps made on the new developer portal have none. */
  clientSecret?: string
  store: TokenStore
  fetchImpl?: Fetch
  now?: () => Date
  sleep?: (ms: number) => Promise<void>
}

/** The token in the Keychain, as JSON; nothing is cached, so a login from the terminal reaches a running server. */
export function keychainTokenStore(service = TOKEN_SERVICE): TokenStore {
  return {
    read: async () => {
      const raw = await resolveSecret(`keychain:${service}`)
      if (!raw) return undefined
      try {
        const t = JSON.parse(raw) as Partial<TraktToken>
        return t.access && t.refresh && t.expiresAt ? (t as TraktToken) : undefined
      } catch {
        return undefined
      }
    },
    write: token => storeSecret(service, JSON.stringify(token), 'Dante Trakt token'),
  }
}

/**
 * The person's Trakt: what they left halfway, the series they follow, what Trakt recommends from
 * their history and their watchlist. And the other way: the TV tells Trakt what is being watched.
 */
export class Trakt {
  private readonly now: () => Date
  private readonly sleep: (ms: number) => Promise<void>
  /** One renewal at a time: a renewed refresh token replaces the old one. */
  private renewing?: Promise<TraktToken>

  constructor(private readonly opts: TraktOptions) {
    this.now = opts.now ?? (() => new Date())
    this.sleep = opts.sleep ?? (ms => new Promise(r => setTimeout(r, ms)))
  }

  async connected(): Promise<boolean> {
    return (await this.opts.store.read()) !== undefined
  }

  // --- Logging in: a code the person approves on trakt.tv ----------------------------------

  async startLogin(): Promise<DeviceCode> {
    const body = await this.post<{ device_code: string; user_code: string; verification_url: string; expires_in: number; interval: number }>(
      '/oauth/device/code',
      { client_id: this.opts.clientId },
    )
    return { deviceCode: body.device_code, userCode: body.user_code, verificationUrl: body.verification_url, expiresIn: body.expires_in, interval: body.interval }
  }

  /** Waits until the code is approved, then keeps the token. */
  async finishLogin(code: DeviceCode): Promise<void> {
    let interval = code.interval * 1000
    const until = this.now().getTime() + code.expiresIn * 1000
    while (this.now().getTime() <= until) {
      await this.sleep(interval)
      const res = await request(`${API}/oauth/device/token`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ code: code.deviceCode, client_id: this.opts.clientId, client_secret: this.opts.clientSecret ?? '' }),
        fetchImpl: this.opts.fetchImpl,
      })
      if (res.status === 200) {
        await this.keep((await res.json()) as TokenAnswer)
        return
      }
      await res.body?.cancel().catch(() => {})
      if (res.status === 400) continue
      if (res.status === 429) {
        interval += 1000
        continue
      }
      throw new Error(LOGIN_FAILED[res.status] ?? `Trakt answered ${res.status} to the login`)
    }
    throw new Error(LOGIN_FAILED[410])
  }

  async user(): Promise<string> {
    const body = await this.get<{ user?: { username?: string } }>('/users/settings')
    return body.user?.username ?? '?'
  }

  // --- What to watch -------------------------------------------------------------------------

  /** Films and episodes left halfway, the last paused first. */
  async paused(limit = 20): Promise<Paused[]> {
    const items = await this.get<Array<{ type: string; progress: number; paused_at: string; movie?: TraktItem; show?: TraktItem; episode?: TraktEpisode }>>(
      '/sync/playback',
      { limit: String(limit) },
    )
    return items
      .filter(i => (i.type === 'movie' && i.movie) || (i.type === 'episode' && i.show && i.episode))
      .map(i => ({ kind: i.type as Paused['kind'], progress: i.progress, pausedAt: i.paused_at, movie: i.movie, show: i.show, episode: i.episode }))
      .sort((a, b) => b.pausedAt.localeCompare(a.pausedAt))
  }

  /**
   * The next aired episode of each series being watched, among the `limit` watched last. A series
   * with an episode out after it was last watched goes by that date, so new episodes come first.
   */
  async upNext(limit = 30): Promise<NextUp[]> {
    const [watched, hidden] = await Promise.all([
      this.get<Array<{ last_watched_at: string; show: TraktItem }>>('/sync/watched/shows', { extended: 'noseasons' }),
      this.get<Array<{ show?: TraktItem }>>('/users/hidden/progress_watched', { type: 'show', limit: '100' }).catch(() => []),
    ])
    const hiddenIds = new Set(hidden.map(h => h.show?.ids.trakt).filter(Boolean))
    const recent = watched
      .filter(w => w.show.ids.trakt !== undefined && !hiddenIds.has(w.show.ids.trakt))
      .sort((a, b) => b.last_watched_at.localeCompare(a.last_watched_at))
      .slice(0, limit)
    const now = this.now().toISOString()
    const found = await mapLimit(recent, AT_ONCE, async w => {
      const progress = await this.get<{ next_episode?: TraktEpisode | null }>(`/shows/${w.show.ids.trakt}/progress/watched`, {
        hidden: 'false',
        specials: 'false',
        extended: 'full',
      }).catch(() => undefined)
      const next = progress?.next_episode
      if (!next || !next.first_aired || next.first_aired > now) return undefined
      return { show: w.show, episode: next, lastWatchedAt: w.last_watched_at }
    })
    const latest = (n: NextUp) => (n.episode.first_aired! > n.lastWatchedAt ? n.episode.first_aired! : n.lastWatchedAt)
    return found.filter((n): n is NextUp => n !== undefined).sort((a, b) => latest(b).localeCompare(latest(a)))
  }

  /** What Trakt recommends from the person's history, without what they saw or saved. */
  async recommended(kind: 'movies' | 'shows', limit: number): Promise<TraktItem[]> {
    return this.get<TraktItem[]>(`/recommendations/${kind}`, { limit: String(limit), ignore_watched: 'true', ignore_watchlisted: 'true' })
  }

  /** The watchlist, the last added first. */
  async watchlist(kind: 'movies' | 'shows', limit: number): Promise<TraktItem[]> {
    const items = await this.get<Array<{ movie?: TraktItem; show?: TraktItem }>>(`/sync/watchlist/${kind}/added`, { limit: String(limit), page: '1' })
    return items.map(i => i.movie ?? i.show).filter((i): i is TraktItem => i !== undefined)
  }

  /**
   * What the person says of a title they were offered: not for them (hidden from the recommendations for good),
   * already seen (a film watched, without a date; rated 8 if they liked it or 3 if not, when they said), or wanted
   * (on the watchlist).
   */
  async tell(opinion: Opinion, title: { type: 'movie' | 'series'; imdb: string }): Promise<void> {
    const kind = title.type === 'series' ? 'shows' : 'movies'
    const ids = { imdb: title.imdb }
    switch (opinion.say) {
      case 'not-for-me':
        await this.call('DELETE', `/recommendations/${kind}/${encodeURIComponent(title.imdb)}`)
        return
      case 'seen':
        // A film goes to the history; a series does not, since Trakt would mark every episode of it watched and
        // "Tus series" would take it as finished. It is rated, if the person said how they liked it, and no longer
        // recommended.
        if (kind === 'movies') await this.call('POST', '/sync/history', undefined, { movies: [{ ids, watched_at: 'unknown' }] })
        if (opinion.liked !== undefined) await this.call('POST', '/sync/ratings', undefined, { [kind]: [{ ids, rating: opinion.liked ? 8 : 3 }] })
        if (kind === 'shows') await this.call('DELETE', `/recommendations/shows/${encodeURIComponent(title.imdb)}`)
        return
      case 'want':
        await this.call('POST', '/sync/watchlist', undefined, { [kind]: [{ ids }] })
        return
    }
  }

  /** IMDb ids of every film already seen. */
  async watchedFilms(): Promise<Set<string>> {
    const items = await this.get<Array<{ movie?: TraktItem }>>('/sync/watched/movies')
    return new Set(items.map(i => i.movie?.ids.imdb).filter((id): id is string => !!id))
  }

  // --- What is being watched -----------------------------------------------------------------

  /** Tells Trakt the TV started, paused or stopped. Answers Trakt's action, or "already" when it had it. */
  async scrobble(action: ScrobbleAction, playing: Playing, progress: number): Promise<string> {
    const ids: Record<string, string | number> = {}
    if (playing.imdb) ids.imdb = playing.imdb
    if (playing.tmdb) ids.tmdb = playing.tmdb
    const body =
      playing.type === 'series'
        ? { show: { ids }, episode: { season: playing.season, number: playing.episode }, progress }
        : { movie: { ids }, progress }
    try {
      const answer = await this.call<{ action?: string }>('POST', `/scrobble/${action}`, undefined, body)
      return answer.action ?? action
    } catch (err) {
      if (err instanceof HttpError && err.status === 409) return 'already'
      throw err
    }
  }

  // --- Plumbing --------------------------------------------------------------------------------

  private get<T>(path: string, query?: Record<string, string>): Promise<T> {
    return this.call<T>('GET', path, query)
  }

  /** A call as the person, renewing the token once if Trakt no longer takes it. */
  private async call<T>(method: string, path: string, query?: Record<string, string>, body?: unknown): Promise<T> {
    let token = await this.token()
    for (let attempt = 0; ; attempt++) {
      const url = `${API}${path}${query ? `?${new URLSearchParams(query)}` : ''}`
      const res = await request(url, {
        method,
        headers: {
          'content-type': 'application/json',
          'trakt-api-version': '2',
          'trakt-api-key': this.opts.clientId,
          authorization: `Bearer ${token.access}`,
        },
        body: body === undefined ? undefined : JSON.stringify(body),
        fetchImpl: this.opts.fetchImpl,
      })
      if (res.status === 401 && attempt === 0) {
        await res.body?.cancel().catch(() => {})
        token = await this.renew(token)
        continue
      }
      const text = await res.text()
      if (!res.ok) throw new HttpError(`Trakt ${redactUrl(url)}: HTTP ${res.status}`, res.status)
      return (text ? JSON.parse(text) : {}) as T
    }
  }

  /** An unsigned call, for logging in. */
  private async post<T>(path: string, body: unknown): Promise<T> {
    const res = await request(`${API}${path}`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
      fetchImpl: this.opts.fetchImpl,
    })
    if (!res.ok) throw new HttpError(`Trakt ${path}: HTTP ${res.status}`, res.status)
    return (await res.json()) as T
  }

  private async token(): Promise<TraktToken> {
    const token = await this.opts.store.read()
    if (!token) throw new Error(NOT_CONNECTED)
    return token.expiresAt - this.now().getTime() < RENEW_EARLY_MS ? this.renew(token) : token
  }

  private renew(old: TraktToken): Promise<TraktToken> {
    this.renewing ??= (async () => {
      const res = await request(`${API}/oauth/token`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          refresh_token: old.refresh,
          client_id: this.opts.clientId,
          client_secret: this.opts.clientSecret ?? '',
          redirect_uri: 'urn:ietf:wg:oauth:2.0:oob',
          grant_type: 'refresh_token',
        }),
        fetchImpl: this.opts.fetchImpl,
      })
      if (!res.ok) {
        await res.body?.cancel().catch(() => {})
        throw new Error(`Trakt did not renew the token (HTTP ${res.status}): run \`dante trakt\` on the Mac to connect again`)
      }
      return this.keep((await res.json()) as TokenAnswer)
    })().finally(() => {
      this.renewing = undefined
    })
    return this.renewing
  }

  private async keep(answer: TokenAnswer): Promise<TraktToken> {
    const token = { access: answer.access_token, refresh: answer.refresh_token, expiresAt: this.now().getTime() + answer.expires_in * 1000 }
    await this.opts.store.write(token)
    return token
  }
}

interface TokenAnswer {
  access_token: string
  refresh_token: string
  expires_in: number
}

const LOGIN_FAILED: Record<number, string> = {
  404: 'Trakt does not know that code: start again with `dante trakt`',
  409: 'That code was already used: start again with `dante trakt`',
  410: 'The code ran out before it was approved: start again with `dante trakt`',
  418: 'The code was denied on trakt.tv',
}

/** `fn` over every item, at most `limit` at a time, the answers in the items' order. */
export async function mapLimit<T, R>(items: T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length)
  let next = 0
  const worker = async () => {
    while (next < items.length) {
      const i = next++
      out[i] = await fn(items[i]!)
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker))
  return out
}
