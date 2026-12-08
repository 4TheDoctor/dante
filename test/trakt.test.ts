import { describe, expect, it } from 'vitest'
import { Trakt, type TokenStore, type TraktToken } from '../src/trakt.js'
import { mockFetch, type Call } from './helpers.js'

const NOW = new Date('2026-12-07T10:00:00Z')
const DAY = 86_400_000

function memoryStore(token?: TraktToken): TokenStore & { saved: TraktToken[] } {
  let current = token
  const saved: TraktToken[] = []
  return {
    saved,
    read: async () => current,
    write: async t => {
      current = t
      saved.push(t)
    },
  }
}

const fresh = (): TraktToken => ({ access: 'ACCESS', refresh: 'REFRESH', expiresAt: NOW.getTime() + 5 * DAY })

function trakt(fetchImpl: ReturnType<typeof mockFetch>['fetch'], store: TokenStore, sleeps: number[] = []) {
  return new Trakt({
    clientId: 'CID',
    store,
    fetchImpl,
    now: () => NOW,
    sleep: async ms => {
      sleeps.push(ms)
    },
  })
}

describe('Trakt', () => {
  it('signs every request with the app and the user', async () => {
    const { fetch, calls } = mockFetch([['GET', /\/users\/settings$/, () => ({ json: { user: { username: 'someone' } } })]])

    expect(await trakt(fetch, memoryStore(fresh())).user()).toBe('someone')

    expect(calls[0]!.headers).toMatchObject({
      'trakt-api-version': '2',
      'trakt-api-key': 'CID',
      authorization: 'Bearer ACCESS',
      'content-type': 'application/json',
    })
  })

  it('is not connected until a token is stored, and says how to connect', async () => {
    const { fetch, calls } = mockFetch([])
    const t = trakt(fetch, memoryStore())

    expect(await t.connected()).toBe(false)
    await expect(t.user()).rejects.toThrow(/dante trakt/)
    expect(calls).toHaveLength(0)
  })

  it('logs in with a code the person approves on trakt.tv, waiting while it is pending', async () => {
    let polls = 0
    const { fetch, calls } = mockFetch([
      ['POST', /\/oauth\/device\/code$/, () => ({ json: { device_code: 'DEV', user_code: 'ABCD1234', verification_url: 'https://trakt.tv/activate', expires_in: 600, interval: 5 } })],
      ['POST', /\/oauth\/device\/token$/, () => (++polls < 3 ? { status: 400, json: {} } : { json: { access_token: 'NEWA', refresh_token: 'NEWR', expires_in: 604_800, created_at: NOW.getTime() / 1000 } })],
    ])
    const store = memoryStore()
    const sleeps: number[] = []
    const t = trakt(fetch, store, sleeps)

    const code = await t.startLogin()
    expect(code).toMatchObject({ userCode: 'ABCD1234', verificationUrl: 'https://trakt.tv/activate' })
    await t.finishLogin(code)

    expect(store.saved).toEqual([{ access: 'NEWA', refresh: 'NEWR', expiresAt: NOW.getTime() + 604_800_000 }])
    expect(sleeps).toEqual([5000, 5000, 5000])
    expect(JSON.parse(calls[0]!.body)).toEqual({ client_id: 'CID' })
    expect(JSON.parse(calls[1]!.body)).toMatchObject({ code: 'DEV', client_id: 'CID' })
  })

  it('stops the login when the code is denied or runs out', async () => {
    const { fetch } = mockFetch([['POST', /\/oauth\/device\/token$/, () => ({ status: 418, json: {} })]])
    await expect(trakt(fetch, memoryStore()).finishLogin({ deviceCode: 'DEV', userCode: 'X', verificationUrl: 'u', expiresIn: 600, interval: 1 })).rejects.toThrow(/denied/)
  })

  it('renews the token a day before it runs out, and keeps the new one', async () => {
    const { fetch, calls } = mockFetch([
      ['POST', /\/oauth\/token$/, () => ({ json: { access_token: 'A2', refresh_token: 'R2', expires_in: 604_800, created_at: NOW.getTime() / 1000 } })],
      ['GET', /\/users\/settings$/, () => ({ json: { user: { username: 'someone' } } })],
    ])
    const store = memoryStore({ access: 'OLD', refresh: 'R1', expiresAt: NOW.getTime() + DAY / 2 })

    await trakt(fetch, store).user()

    expect(JSON.parse(calls[0]!.body)).toMatchObject({ refresh_token: 'R1', client_id: 'CID', grant_type: 'refresh_token' })
    expect(calls[1]!.headers.authorization).toBe('Bearer A2')
    expect(store.saved).toEqual([{ access: 'A2', refresh: 'R2', expiresAt: NOW.getTime() + 604_800_000 }])
  })

  it('renews once when Trakt says the token is no longer good', async () => {
    let first = true
    const { fetch, calls } = mockFetch([
      ['GET', /\/users\/settings$/, (call: Call) => {
        if (first && call.headers.authorization === 'Bearer ACCESS') {
          first = false
          return { status: 401, json: {} }
        }
        return { json: { user: { username: 'someone' } } }
      }],
      ['POST', /\/oauth\/token$/, () => ({ json: { access_token: 'A2', refresh_token: 'R2', expires_in: 604_800 } })],
    ])

    expect(await trakt(fetch, memoryStore(fresh())).user()).toBe('someone')
    expect(calls.map(c => c.headers.authorization ?? c.method)).toEqual(['Bearer ACCESS', 'POST', 'Bearer A2'])
  })

  it('lists what was left halfway, newest first', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/sync\/playback\?/, () => ({ json: [
        { type: 'movie', progress: 41.37, paused_at: '2026-12-01T20:00:00.000Z', movie: { title: 'Dune', year: 2021, ids: { trakt: 1, imdb: 'tt1160419', tmdb: 438631 } } },
        { type: 'episode', progress: 12, paused_at: '2026-12-06T22:00:00.000Z', show: { title: 'Severance', ids: { imdb: 'tt11280740', tmdb: 95396 } }, episode: { season: 2, number: 3, title: 'Who Is Alive?' } },
      ] })],
    ])

    const paused = await trakt(fetch, memoryStore(fresh())).paused()

    expect(paused.map(p => [p.kind, p.progress, p.movie?.ids.imdb ?? p.show?.ids.imdb, p.episode?.number])).toEqual([
      ['episode', 12, 'tt11280740', 3],
      ['movie', 41.37, 'tt1160419', undefined],
    ])
  })

  it('finds the next episode of the series being watched, the latest first, without hidden or finished ones', async () => {
    const { fetch, calls } = mockFetch([
      ['GET', /\/sync\/watched\/shows\?/, () => ({ json: [
        { last_watched_at: '2026-11-01T00:00:00.000Z', show: { title: 'Old', ids: { trakt: 1, imdb: 'tt1', tmdb: 11 } } },
        { last_watched_at: '2026-12-05T00:00:00.000Z', show: { title: 'Recent', ids: { trakt: 2, imdb: 'tt2', tmdb: 22 } } },
        { last_watched_at: '2026-12-06T00:00:00.000Z', show: { title: 'Done', ids: { trakt: 3, imdb: 'tt3', tmdb: 33 } } },
        { last_watched_at: '2026-12-07T00:00:00.000Z', show: { title: 'Hidden', ids: { trakt: 4, imdb: 'tt4', tmdb: 44 } } },
      ] })],
      ['GET', /\/users\/hidden\/progress_watched\?/, () => ({ json: [{ type: 'show', show: { ids: { trakt: 4 } } }] })],
      ['GET', /\/shows\/1\/progress\/watched/, () => ({ json: { next_episode: { season: 3, number: 1, title: 'Back', first_aired: '2026-12-06T02:00:00.000Z' } } })],
      ['GET', /\/shows\/2\/progress\/watched/, () => ({ json: { next_episode: { season: 1, number: 5, title: 'Five', first_aired: '2025-01-01T00:00:00.000Z' } } })],
      ['GET', /\/shows\/3\/progress\/watched/, () => ({ json: { next_episode: null } })],
    ])

    const next = await trakt(fetch, memoryStore(fresh())).upNext(10)

    // "Old" has a new episode out yesterday, so it comes before one watched more lately.
    expect(next.map(n => [n.show.title, n.episode.season, n.episode.number])).toEqual([['Old', 3, 1], ['Recent', 1, 5]])
    expect(calls.some(c => c.url.includes('/shows/4/'))).toBe(false)
  })

  it('leaves out an episode that has not aired yet', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/sync\/watched\/shows\?/, () => ({ json: [{ last_watched_at: '2026-12-05T00:00:00.000Z', show: { title: 'Soon', ids: { trakt: 1 } } }] })],
      ['GET', /\/users\/hidden\/progress_watched\?/, () => ({ json: [] })],
      ['GET', /\/shows\/1\/progress\/watched/, () => ({ json: { next_episode: { season: 2, number: 1, first_aired: '2026-12-20T00:00:00.000Z' } } })],
    ])
    expect(await trakt(fetch, memoryStore(fresh())).upNext(10)).toEqual([])
  })

  it('asks for recommendations without what was seen or saved', async () => {
    const { fetch, calls } = mockFetch([['GET', /\/recommendations\/movies\?/, () => ({ json: [{ title: 'Arrival', year: 2016, ids: { imdb: 'tt2543164', tmdb: 329865 } }] })]])

    const found = await trakt(fetch, memoryStore(fresh())).recommended('movies', 30)

    expect(found.map(m => m.ids.imdb)).toEqual(['tt2543164'])
    const url = new URL(calls[0]!.url)
    expect(Object.fromEntries(url.searchParams)).toEqual({ limit: '30', ignore_watched: 'true', ignore_watchlisted: 'true' })
  })

  it('reads the watchlist, the last added first', async () => {
    const { fetch, calls } = mockFetch([['GET', /\/sync\/watchlist\/shows\/added\?/, () => ({ json: [{ listed_at: '2026-12-01T00:00:00.000Z', show: { title: 'Pluribus', ids: { imdb: 'tt22202452', tmdb: 225171 } } }] })]])

    const list = await trakt(fetch, memoryStore(fresh())).watchlist('shows', 20)

    expect(list.map(s => s.title)).toEqual(['Pluribus'])
    expect(new URL(calls[0]!.url).searchParams.get('limit')).toBe('20')
  })

  it('hides a recommendation for good when it is not for the person', async () => {
    const { fetch, calls } = mockFetch([['DELETE', /\/recommendations\/shows\/tt9018736$/, () => ({ status: 204 })]])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'not-for-me' }, { type: 'series', imdb: 'tt9018736' })

    expect(calls.map(c => [c.method, new URL(c.url).pathname])).toEqual([['DELETE', '/recommendations/shows/tt9018736']])
  })

  it('marks a film already seen as watched without a date, and rates it as it was liked', async () => {
    const { fetch, calls } = mockFetch([
      ['POST', /\/sync\/history$/, () => ({ status: 201, json: { added: { movies: 1 } } })],
      ['POST', /\/sync\/ratings$/, () => ({ status: 201, json: { added: { movies: 1 } } })],
    ])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'seen', liked: true }, { type: 'movie', imdb: 'tt0137523' })

    expect(calls.map(c => [new URL(c.url).pathname, JSON.parse(c.body)])).toEqual([
      ['/sync/history', { movies: [{ ids: { imdb: 'tt0137523' }, watched_at: 'unknown' }] }],
      ['/sync/ratings', { movies: [{ ids: { imdb: 'tt0137523' }, rating: 8 }] }],
    ])
  })

  it('only rates a series already seen and stops recommending it: marking it watched would mark every episode', async () => {
    const { fetch, calls } = mockFetch([
      ['POST', /\/sync\/ratings$/, () => ({ status: 201, json: { added: { shows: 1 } } })],
      ['DELETE', /\/recommendations\/shows\/tt0285403$/, () => ({ status: 204 })],
    ])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'seen', liked: false }, { type: 'series', imdb: 'tt0285403' })

    expect(calls.map(c => [c.method, new URL(c.url).pathname])).toEqual([
      ['POST', '/sync/ratings'],
      ['DELETE', '/recommendations/shows/tt0285403'],
    ])
    expect(JSON.parse(calls[0]!.body)).toEqual({ shows: [{ ids: { imdb: 'tt0285403' }, rating: 3 }] })
    expect(calls.some(c => c.url.includes('/sync/history'))).toBe(false)
  })

  it('marks a film seen without a rating when the person gave none', async () => {
    const { fetch, calls } = mockFetch([['POST', /\/sync\/history$/, () => ({ status: 201, json: { added: { movies: 1 } } })]])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'seen' }, { type: 'movie', imdb: 'tt0137523' })

    expect(calls.map(c => new URL(c.url).pathname)).toEqual(['/sync/history'])
  })

  it('only stops recommending a series seen without a rating', async () => {
    const { fetch, calls } = mockFetch([['DELETE', /\/recommendations\/shows\/tt0285403$/, () => ({ status: 204 })]])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'seen' }, { type: 'series', imdb: 'tt0285403' })

    expect(calls.map(c => [c.method, new URL(c.url).pathname])).toEqual([['DELETE', '/recommendations/shows/tt0285403']])
  })

  it('keeps one the person fancies on their watchlist', async () => {
    const { fetch, calls } = mockFetch([['POST', /\/sync\/watchlist$/, () => ({ status: 201, json: { added: { shows: 1 } } })]])

    await trakt(fetch, memoryStore(fresh())).tell({ say: 'want' }, { type: 'series', imdb: 'tt0141842' })

    expect(JSON.parse(calls[0]!.body)).toEqual({ shows: [{ ids: { imdb: 'tt0141842' } }] })
  })

  it('knows which films were already seen', async () => {
    const { fetch } = mockFetch([['GET', /\/sync\/watched\/movies$/, () => ({ json: [{ movie: { ids: { imdb: 'tt1160419' } } }, { movie: { ids: { imdb: null } } }] })]])
    expect([...(await trakt(fetch, memoryStore(fresh())).watchedFilms())]).toEqual(['tt1160419'])
  })

  it('scrobbles an episode by its series and numbers, and a film by its ids', async () => {
    const { fetch, calls } = mockFetch([['POST', /\/scrobble\/(start|pause|stop)$/, () => ({ status: 201, json: { action: 'scrobble', progress: 95 } })]])
    const t = trakt(fetch, memoryStore(fresh()))

    expect(await t.scrobble('stop', { type: 'series', imdb: 'tt0903747', season: 5, episode: 14 }, 95)).toBe('scrobble')
    await t.scrobble('start', { type: 'movie', imdb: 'tt1160419', tmdb: 438631 }, 3.5)

    expect(calls[0]!.url).toMatch(/\/scrobble\/stop$/)
    expect(JSON.parse(calls[0]!.body)).toEqual({ show: { ids: { imdb: 'tt0903747' } }, episode: { season: 5, number: 14 }, progress: 95 })
    expect(JSON.parse(calls[1]!.body)).toEqual({ movie: { ids: { imdb: 'tt1160419', tmdb: 438631 } }, progress: 3.5 })
  })

  it('takes a scrobble Trakt already has as done', async () => {
    const { fetch } = mockFetch([['POST', /\/scrobble\/stop$/, () => ({ status: 409, json: { watched_at: '2026-12-07T09:59:00.000Z' } })]])
    expect(await trakt(fetch, memoryStore(fresh())).scrobble('stop', { type: 'movie', imdb: 'tt1' }, 99)).toBe('already')
  })
})
