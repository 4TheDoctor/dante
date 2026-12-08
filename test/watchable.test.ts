import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { parseConfig } from '../src/config.js'
import type { Fetch } from '../src/http.js'
import { kodiApi } from '../src/kodi.js'
import { Dante } from '../src/service.js'
import type { TokenStore, TraktToken } from '../src/trakt.js'
import type { WatchableFeed } from '../src/watchable.js'
import { mockFetch, type Call } from './helpers.js'

const CONFIG = `ui_language = "es"

[preferences]
languages = ["spa"]

[[engines]]
name = "torrentio"
type = "stremio"
url = "https://torrentio.example"

[[engines]]
name = "jackett"
type = "torznab"
url = "https://jackett.example/api"
api_key = "JKEY"

[debrid]
alldebrid = "KEY"

[catalog]
tmdb = "TMDBKEY"
`

const TODAY = new Date('2026-12-07T10:00:00Z')
const HA = 'a'.repeat(40)
const HB = 'b'.repeat(40)
const HC = 'c'.repeat(40)
const HD = 'd'.repeat(40)

type Route = Parameters<typeof mockFetch>[0][number]

const tmdbList = (path: RegExp, results: unknown[]): Route => ['GET', path, () => ({ json: { page: 1, total_pages: 1, results } })]
const externalIds = (ids: Record<number, string>): Route =>
  ['GET', /\/3\/(movie|tv)\/(\d+)\/external_ids/, (call: Call) => ({ json: { imdb_id: ids[Number(/\/(\d+)\/external_ids/.exec(call.url)![1])] ?? null } })]
const streams = (path: RegExp, list: Array<{ hash: string; title: string }>): Route =>
  ['GET', path, () => ({ json: { streams: list.map(s => ({ name: 'Torrentio', infoHash: s.hash, title: s.title })) } })]
const allDebrid = (ready: Record<string, boolean>): Route[] => [
  ['POST', /\/v4\.1\/magnet\/status/, () => ({ json: { status: 'success', data: { magnets: [] } } })],
  ['POST', /\/v4\/magnet\/upload/, (call: Call) => {
    const hashes = [...call.body.matchAll(/([a-f0-9]{40})/g)].map(m => m[1]!)
    return { json: { status: 'success', data: { magnets: hashes.map((hash, i) => ({ id: 100 + i, hash, ready: ready[hash] ?? false })) } } }
  }],
  ['POST', /\/v4\/magnet\/delete/, () => ({ json: { status: 'success', data: { message: 'deleted' } } })],
]
const noFilms = tmdbList(/\/3\/discover\/movie\?/, [])
const noSeries = tmdbList(/\/3\/discover\/tv\?/, [])

/** Every pause the feed took, in milliseconds; none of them is really waited. */
let pauses: number[] = []

function dante(
  fetchImpl: Fetch,
  { dir = mkdtempSync(join(tmpdir(), 'dante-watch-')), now = TODAY, config = CONFIG, traktStore = undefined as TokenStore | undefined } = {},
) {
  const resolve = async (ref: string | undefined) => (ref?.startsWith('keychain:') ? undefined : ref)
  pauses = []
  const sleep = async (ms: number) => {
    pauses.push(ms)
  }
  return new Dante(parseConfig(config), { fetchImpl, resolve, statePath: join(dir, 'state.json'), now: () => now, sleep, traktStore })
}

async function feed(d: Dante): Promise<WatchableFeed> {
  const res = await kodiApi(d)('GET', '/kodi/watchable', new URLSearchParams())
  expect(res?.status).toBe(200)
  return res!.body as WatchableFeed
}

/** The feed once the check it started has finished. */
async function built(d: Dante): Promise<WatchableFeed> {
  await feed(d)
  await (await d.watchable()).whenBuilt()
  return feed(d)
}

describe('what can be watched now', () => {
  it('shelves only the new films the engines have, the Castilian ones apart, and never asks the public indexers', async () => {
    const { fetch, calls } = mockFetch([
      tmdbList(/\/3\/discover\/movie\?/, [
        { id: 1, title: 'Con castellano', release_date: '2026-11-20', poster_path: '/1.jpg', backdrop_path: '/1b.jpg' },
        { id: 2, title: 'Solo en inglés', release_date: '2026-11-10' },
        { id: 3, title: 'Sin versiones', release_date: '2026-11-01' },
        { id: 4, title: 'Solo de cine', release_date: '2026-11-02' },
      ]),
      noSeries,
      externalIds({ 1: 'tt0000001', 2: 'tt0000002', 3: 'tt0000003', 4: 'tt0000004' }),
      streams(/\/stream\/movie\/tt0000001\.json$/, [{ hash: HA, title: 'Con.Castellano.2026.2160p.WEB-DL.DV.Castellano.mkv' }]),
      streams(/\/stream\/movie\/tt0000002\.json$/, [{ hash: HB, title: 'Only.English.2026.1080p.WEB-DL.x264.mkv' }]),
      streams(/\/stream\/movie\/tt0000003\.json$/, []),
      streams(/\/stream\/movie\/tt0000004\.json$/, [{ hash: HD, title: 'Solo.De.Cine.2026.HDCAM.x264.mkv' }]),
      ...allDebrid({ [HA]: true }),
    ])

    const body = await built(dante(fetch))

    expect(body.shelves.map(s => [s.id, s.titles.map(t => t.name)])).toEqual([
      ['films-castilian', ['Con castellano']],
      ['films-original', ['Solo en inglés']],
    ])
    expect(body.shelves[0]!.name).toBe('Películas nuevas en castellano')
    expect(body.shelves[0]!.titles[0]).toMatchObject({
      imdbId: 'tt0000001', type: 'movie', backdrop: 'https://image.tmdb.org/t/p/w1280/1b.jpg',
      available: { versions: 1, castilian: true, fourK: true, ready: true },
    })
    expect(body.shelves[1]!.titles[0]!.available).toEqual({ versions: 1, castilian: false, fourK: false, ready: false })
    expect(body.checkedAt).toBe(TODAY.toISOString())
    expect(body.building).toBeNull()
    expect(calls.some(c => c.url.includes('jackett.example'))).toBe(false)
    const discover = new URL(calls.find(c => c.url.includes('/discover/movie'))!.url)
    expect(Object.fromEntries(['region', 'with_release_type', 'release_date.gte', 'release_date.lte', 'sort_by'].map(k => [k, discover.searchParams.get(k)]))).toEqual({
      region: 'ES', with_release_type: '4|5', 'release_date.gte': '2026-08-09', 'release_date.lte': '2026-12-07', sort_by: 'popularity.desc',
    })
    const uploads = calls.filter(c => c.url.includes('/magnet/upload'))
    expect(uploads).toHaveLength(1)
    expect([...uploads[0]!.body.matchAll(/([a-f0-9]{40})/g)].map(m => m[1])).toEqual([HA, HB])
  })

  it('shelves the series with an episode out this week, with that episode', async () => {
    const { fetch, calls } = mockFetch([
      noFilms,
      tmdbList(/\/3\/discover\/tv\?/, [{ id: 1396, name: 'Breaking Bad', first_air_date: '2008-01-20', poster_path: '/bb.jpg' }]),
      ['GET', /\/3\/tv\/1396\?/, () => ({ json: { id: 1396, last_episode_to_air: { season_number: 5, episode_number: 14, name: 'Ozymandias', air_date: '2026-12-05' } } })],
      externalIds({ 1396: 'tt0903747' }),
      streams(/\/stream\/series\/tt0903747%3A5%3A14\.json$/, [{ hash: HC, title: 'Breaking.Bad.S05E14.1080p.WEB-DL.Castellano.mkv' }]),
      ...allDebrid({}),
    ])

    const body = await built(dante(fetch))

    expect(body.shelves).toMatchObject([{
      id: 'episodes-new',
      name: 'Episodios nuevos de la semana',
      titles: [expect.objectContaining({
        imdbId: 'tt0903747', type: 'series', name: 'Breaking Bad',
        episode: { season: 5, episode: 14, title: 'Ozymandias', released: '2026-12-05' },
        available: { versions: 1, castilian: true, fourK: false, ready: false },
      })],
    }])
    const discover = new URL(calls.find(c => c.url.includes('/discover/tv'))!.url)
    expect(discover.searchParams.get('air_date.gte')).toBe('2026-11-30')
    expect(discover.searchParams.get('air_date.lte')).toBe('2026-12-07')
    expect(discover.searchParams.get('without_genres')).toBe('10763|10764|10766|10767')
  })

  it('answers at once while it checks, saying how far it got, and keeps what it found for the next start', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    const { fetch } = mockFetch([
      tmdbList(/\/3\/discover\/movie\?/, [{ id: 1, title: 'Con castellano', release_date: '2026-11-20' }]),
      noSeries,
      externalIds({ 1: 'tt0000001' }),
      streams(/\/stream\/movie\/tt0000001\.json$/, [{ hash: HA, title: 'Con.Castellano.2026.1080p.WEB-DL.Castellano.mkv' }]),
      ...allDebrid({}),
    ])
    const first = dante(fetch, { dir })

    const meanwhile = await feed(first)
    await (await first.watchable()).whenBuilt()

    expect(meanwhile.shelves).toEqual([])
    expect(meanwhile.building).toEqual({ done: 0, total: 0 })
    const later = mockFetch([])
    const restarted = await feed(dante(later.fetch, { dir }))
    expect(restarted.shelves.map(s => s.id)).toEqual(['films-castilian'])
    expect(restarted.building).toBeNull()
    expect(later.calls).toHaveLength(0)
  })

  it('shows the last feed while it checks again, once it is twelve hours old', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    const routes: Route[] = [
      tmdbList(/\/3\/discover\/movie\?/, [{ id: 1, title: 'Con castellano', release_date: '2026-11-20' }]),
      noSeries,
      externalIds({ 1: 'tt0000001' }),
      streams(/\/stream\/movie\/tt0000001\.json$/, [{ hash: HA, title: 'Con.Castellano.2026.1080p.WEB-DL.Castellano.mkv' }]),
      ...allDebrid({}),
    ]
    await built(dante(mockFetch(routes).fetch, { dir }))
    const later = mockFetch(routes)
    const next = dante(later.fetch, { dir, now: new Date(TODAY.getTime() + 13 * 3600_000) })

    const stale = await feed(next)
    await (await next.watchable()).whenBuilt()

    expect(stale.shelves.map(s => s.id)).toEqual(['films-castilian'])
    expect(stale.checkedAt).toBe(TODAY.toISOString())
    expect(stale.building).not.toBeNull()
    expect(later.calls.some(c => c.url.includes('/discover/movie'))).toBe(true)
  })

  it('waits and asks again when Torrentio says there were too many requests', async () => {
    let asked = 0
    const { fetch } = mockFetch([
      tmdbList(/\/3\/discover\/movie\?/, [{ id: 1, title: 'Con castellano', release_date: '2026-11-20' }]),
      noSeries,
      externalIds({ 1: 'tt0000001' }),
      ['GET', /\/stream\/movie\/tt0000001\.json$/, () => (++asked === 1
        ? { status: 429, text: 'Too Many Requests' }
        : { json: { streams: [{ name: 'Torrentio', infoHash: HA, title: 'Con.Castellano.2026.1080p.WEB-DL.Castellano.mkv' }] } })],
      ...allDebrid({}),
    ])

    const body = await built(dante(fetch))

    expect(body.shelves.map(s => s.titles.map(t => t.name))).toEqual([['Con castellano']])
    expect(asked).toBe(2)
    expect(pauses).toContain(10_000)
    expect(body.warnings).toEqual([])
  })

  it('says how many titles it could not check, instead of leaving them out without a word', async () => {
    const { fetch } = mockFetch([
      tmdbList(/\/3\/discover\/movie\?/, [{ id: 1, title: 'Con castellano', release_date: '2026-11-20' }, { id: 2, title: 'Saturada', release_date: '2026-11-21' }]),
      noSeries,
      externalIds({ 1: 'tt0000001', 2: 'tt0000002' }),
      streams(/\/stream\/movie\/tt0000001\.json$/, [{ hash: HA, title: 'Con.Castellano.2026.1080p.WEB-DL.Castellano.mkv' }]),
      ['GET', /\/stream\/movie\/tt0000002\.json$/, () => ({ status: 429, text: 'Too Many Requests' })],
      ...allDebrid({}),
    ])

    const body = await built(dante(fetch))

    expect(body.shelves.map(s => s.titles.map(t => t.name))).toEqual([['Con castellano']])
    expect(body.warnings).toEqual([expect.stringMatching(/^1 of 2 titles could not be checked.*429/)])
  })

  it('says it needs TMDB to know what came out, when there is no key', async () => {
    const d = dante(mockFetch([]).fetch, { config: CONFIG.replace('[catalog]\ntmdb = "TMDBKEY"\n', '') })

    const body = await built(d)

    expect(body.shelves).toEqual([])
    expect(body.warnings.join(' ')).toMatch(/TMDB/)
  })
})

const TRAKT_CONFIG = `${CONFIG}
[trakt]
client_id = "CID"
`
const DAY = 86_400_000

function tokenStore(): TokenStore {
  let token: TraktToken | undefined = { access: 'ACCESS', refresh: 'REFRESH', expiresAt: TODAY.getTime() + 5 * DAY }
  return {
    read: async () => token,
    write: async t => {
      token = t
    },
  }
}

const trakt = (path: RegExp, json: unknown): Route => ['GET', path, () => ({ json })]
const item = (imdb: string, tmdb: number, title = imdb) => ({ title, ids: { trakt: tmdb, imdb, tmdb } })
/** TMDB's card of each title, by its TMDB id, named after the id. */
const tmdbCards: Route = ['GET', /\/3\/(movie|tv)\/(\d+)\?/, (call: Call) => {
  const [, kind, id] = /\/3\/(movie|tv)\/(\d+)\?/.exec(call.url)!
  return { json: kind === 'tv'
    ? { id: Number(id), name: `Serie ${id}`, first_air_date: '2020-01-01', poster_path: `/${id}.jpg`, backdrop_path: `/${id}b.jpg` }
    : { id: Number(id), title: `Película ${id}`, release_date: '2021-01-01', poster_path: `/${id}.jpg`, backdrop_path: `/${id}b.jpg` } }
}]
const castellano = (hash: string, name: string) => [{ hash, title: `${name}.1080p.WEB-DL.Castellano.mkv` }]

/** A Trakt account with one of everything, and the engines' answer for each title. */
function traktRoutes(extra: Route[] = []): Route[] {
  return [
    ...extra,
    trakt(/\/sync\/playback\?/, [
      { type: 'movie', progress: 41.37, paused_at: '2026-12-01T20:00:00.000Z', movie: item('tt0000010', 10) },
      { type: 'episode', progress: 12, paused_at: '2026-12-06T22:00:00.000Z', show: item('tt0000020', 20), episode: { season: 2, number: 3, title: 'Tres' } },
    ]),
    trakt(/\/sync\/watched\/shows\?/, [
      { last_watched_at: '2026-12-06T22:30:00.000Z', show: item('tt0000020', 20) },
      { last_watched_at: '2026-12-04T00:00:00.000Z', show: item('tt0000030', 30) },
    ]),
    trakt(/\/users\/hidden\/progress_watched\?/, []),
    trakt(/\/shows\/20\/progress\/watched/, { next_episode: { season: 2, number: 3, title: 'Tres', first_aired: '2026-11-01T00:00:00.000Z' } }),
    trakt(/\/shows\/30\/progress\/watched/, { next_episode: { season: 1, number: 5, title: 'Cinco', first_aired: '2026-12-05T02:00:00.000Z' } }),
    trakt(/\/recommendations\/movies\?/, [item('tt0000040', 40), item('tt0000041', 41)]),
    trakt(/\/recommendations\/shows\?/, [item('tt0000050', 50)]),
    trakt(/\/sync\/watchlist\/movies\/added\?/, [{ movie: item('tt0000060', 60) }]),
    trakt(/\/sync\/watchlist\/shows\/added\?/, []),
    trakt(/\/sync\/watched\/movies$/, [{ movie: item('tt0000070', 70) }]),
    tmdbList(/\/3\/discover\/movie\?/, [
      { id: 70, title: 'Estreno ya visto', release_date: '2026-11-20' },
      { id: 80, title: 'Estreno en castellano', release_date: '2026-11-20' },
      { id: 81, title: 'Estreno en inglés', release_date: '2026-11-20' },
    ]),
    externalIds({ 70: 'tt0000070', 80: 'tt0000080', 81: 'tt0000081' }),
    tmdbCards,
    streams(/\/stream\/movie\/tt0000010\.json$/, castellano(HA, 'Diez')),
    streams(/\/stream\/series\/tt0000020%3A2%3A3\.json$/, castellano(HB, 'Veinte.S02E03')),
    streams(/\/stream\/series\/tt0000030%3A1%3A5\.json$/, castellano(HC, 'Treinta.S01E05')),
    streams(/\/stream\/movie\/tt0000040\.json$/, castellano(HD, 'Cuarenta')),
    streams(/\/stream\/movie\/tt0000041\.json$/, []),
    streams(/\/stream\/series\/tt0000050%3A1%3A1\.json$/, castellano('e'.repeat(40), 'Cincuenta.S01E01')),
    streams(/\/stream\/movie\/tt0000060\.json$/, castellano('f'.repeat(40), 'Sesenta')),
    streams(/\/stream\/movie\/tt0000070\.json$/, castellano('1'.repeat(40), 'Setenta')),
    streams(/\/stream\/movie\/tt0000080\.json$/, castellano('2'.repeat(40), 'Ochenta')),
    streams(/\/stream\/movie\/tt0000081\.json$/, [{ hash: '3'.repeat(40), title: 'Ochenta.Uno.1080p.WEB-DL.mkv' }]),
    ...allDebrid({ [HD]: true }),
  ]
}

describe('what can be watched, from the person\'s Trakt', () => {
  it('leaves out what the person said is not for them, on every shelf', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    writeFileSync(join(dir, 'taste.json'), JSON.stringify({ opinions: [{ say: 'not-for-me', type: 'series', imdb: 'tt0000050', at: '2026-12-08T03:00:00.000Z' }] }))
    const { fetch } = mockFetch(traktRoutes())

    const body = await built(dante(fetch, { config: TRAKT_CONFIG, traktStore: tokenStore(), dir }))

    expect(body.shelves.flatMap(s => s.titles.map(t => t.imdbId))).not.toContain('tt0000050')
    expect(body.shelves.map(s => s.id)).not.toContain('series-for-you')
  })

  it('shelves what was left halfway, the next episodes, what Trakt recommends, the watchlist and new Castilian films not seen', async () => {
    const { fetch, calls } = mockFetch(traktRoutes())

    const body = await built(dante(fetch, { config: TRAKT_CONFIG, traktStore: tokenStore() }))

    expect(body.source).toBe('trakt')
    expect(body.warnings).toEqual([])
    expect(body.shelves.map(s => [s.id, s.name, s.titles.map(t => t.imdbId)])).toEqual([
      ['continue', 'Seguir viendo', ['tt0000020', 'tt0000010']],
      ['next-episodes', 'Tus series', ['tt0000030']],
      ['movies-for-you', 'Películas para ti', ['tt0000040']],
      ['series-for-you', 'Series para ti', ['tt0000050']],
      ['watchlist', 'Tu lista', ['tt0000060']],
      ['films-castilian', 'Estrenos en castellano', ['tt0000080']],
    ])
    expect(body.shelves.every(s => s.about.length > 0)).toBe(true)
    expect(body.shelves.filter(s => s.feature).map(s => s.id)).toEqual(['movies-for-you', 'series-for-you'])
    const [halfway, next, forYou, series] = body.shelves
    expect(halfway!.titles[0]).toMatchObject({ name: 'Serie 20', progress: 12, episode: { season: 2, episode: 3, title: 'Tres' } })
    expect(halfway!.titles[1]).toMatchObject({ name: 'Película 10', progress: 41, poster: 'https://image.tmdb.org/t/p/w500/10.jpg' })
    expect(next!.titles[0]).toMatchObject({ name: 'Serie 30', episode: { season: 1, episode: 5, title: 'Cinco', released: '2026-12-05' } })
    expect(next!.titles[0]!.progress).toBeUndefined()
    expect(forYou!.titles[0]!.available).toEqual({ versions: 1, castilian: true, fourK: false, ready: true })
    // A recommended series is checked by its first episode, but it is offered as a whole.
    expect(series!.titles[0]!.episode).toBeUndefined()
    expect(calls.some(c => c.url.includes('/stream/series/tt0000050%3A1%3A1.json'))).toBe(true)
    // The series paused halfway is not offered again as the next episode.
    expect(calls.filter(c => /tt0000020%3A2%3A3/.test(c.url))).toHaveLength(1)
  })

  it('looks at Trakt again after half an hour, and searches only what it had not checked in the last twelve hours', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    const store = tokenStore()
    await built(dante(mockFetch(traktRoutes()).fetch, { dir, config: TRAKT_CONFIG, traktStore: store }))
    const later = mockFetch(traktRoutes([trakt(/\/recommendations\/movies\?/, [item('tt0000040', 40), item('tt0000090', 90)]), streams(/\/stream\/movie\/tt0000090\.json$/, castellano('9'.repeat(40), 'Noventa'))]))
    const next = dante(later.fetch, { dir, config: TRAKT_CONFIG, traktStore: store, now: new Date(TODAY.getTime() + 31 * 60_000) })

    const body = await built(next)

    expect(body.shelves.find(s => s.id === 'movies-for-you')!.titles.map(t => t.imdbId)).toEqual(['tt0000040', 'tt0000090'])
    expect(later.calls.filter(c => c.url.includes('/stream/')).map(c => /\/stream\/\w+\/([^.]+)\.json/.exec(c.url)![1])).toEqual(['tt0000090'])
    expect(body.shelves.find(s => s.id === 'movies-for-you')!.titles[0]!.available.ready).toBe(true)
  })

  it('looks again at once when Trakt has just been connected', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    await built(dante(mockFetch(traktRoutes()).fetch, { dir }))
    const later = mockFetch(traktRoutes())

    const body = await built(dante(later.fetch, { dir, config: TRAKT_CONFIG, traktStore: tokenStore(), now: new Date(TODAY.getTime() + 60_000) }))

    expect(body.source).toBe('trakt')
    expect(later.calls.some(c => c.url.includes('api.trakt.tv'))).toBe(true)
  })

  it('shows the new films, marked as not the person\'s, until Trakt is connected', async () => {
    const { fetch, calls } = mockFetch(traktRoutes())

    const body = await built(dante(fetch))

    expect(body.source).toBe('tmdb')
    expect(body.shelves.map(s => s.id)).toEqual(['films-castilian', 'films-original'])
    expect(calls.some(c => c.url.includes('api.trakt.tv'))).toBe(false)
  })

  it('says the shelves on screen are still the new releases while the first look at Trakt fails', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    // A feed saved before Trakt shelves existed: no source, no searches kept.
    writeFileSync(join(dir, 'watchable.json'), JSON.stringify({ shelves: [{ id: 'films-castilian', name: 'Películas nuevas en castellano', titles: [] }], checkedAt: TODAY.toISOString(), warnings: [] }))
    const enginesDown = mockFetch(traktRoutes([['GET', /torrentio\.example/, () => ({ status: 503, text: 'down' })]]))

    const body = await built(dante(enginesDown.fetch, { dir, config: TRAKT_CONFIG, traktStore: tokenStore(), now: new Date(TODAY.getTime() + 60_000) }))

    expect(body.source).toBe('tmdb')
    expect(body.shelves.map(s => s.id)).toEqual(['films-castilian'])
    expect(body.warnings.join(' ')).toMatch(/engines did not answer/)
  })

  it('keeps the last feed and says why when Trakt does not answer', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-watch-'))
    const store = tokenStore()
    await built(dante(mockFetch(traktRoutes()).fetch, { dir, config: TRAKT_CONFIG, traktStore: store }))
    const down = mockFetch(traktRoutes([['GET', /api\.trakt\.tv/, () => ({ status: 503, text: 'down' })]]))

    const body = await built(dante(down.fetch, { dir, config: TRAKT_CONFIG, traktStore: store, now: new Date(TODAY.getTime() + 31 * 60_000) }))

    expect(body.shelves.map(s => s.id)).toContain('continue')
    expect(body.warnings.join(' ')).toMatch(/Trakt.*503/)
  })
})
