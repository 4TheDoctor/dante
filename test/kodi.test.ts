import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import type { Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { parseConfig } from '../src/config.js'
import type { Fetch } from '../src/http.js'
import { kodiApi } from '../src/kodi.js'
import { makeAddonServer, PickRegistry } from '../src/serve.js'
import { Dante } from '../src/service.js'
import type { Prober } from '../src/probe.js'
import type { TokenStore } from '../src/trakt.js'
import { mockFetch } from './helpers.js'

const CONFIG = `
[preferences]
languages = ["spa"]

[[engines]]
name = "torrentio"
type = "stremio"
url = "https://torrentio.example"

[debrid]
alldebrid = "KEY"
`

/** No TMDB key anywhere: the Keychain has nothing under the default name. */
const NO_TMDB = { resolve: async (ref: string | undefined) => (ref?.startsWith('keychain:') ? undefined : ref) }

const servers: Server[] = []
afterEach(() => {
  for (const s of servers.splice(0)) s.close()
})

/** Dante's server on a free local port, with every outside call answered by `fetchImpl`. */
async function serve(
  fetchImpl: Fetch,
  {
    config = CONFIG,
    resolve = async (ref: string | undefined) => ref,
    traktStore,
    dir = mkdtempSync(join(tmpdir(), 'dante-kodi-')),
    // ffprobe is not run in tests unless a test says what the files hold.
    probe = async () => {
      throw new Error('no ffprobe in tests')
    },
  }: { config?: string; resolve?: (ref: string | undefined) => Promise<string | undefined>; traktStore?: TokenStore; dir?: string; probe?: Prober } = {},
): Promise<string> {
  const dante = new Dante(parseConfig(config), { fetchImpl, resolve, statePath: join(dir, 'state.json'), traktStore, probe })
  const server = makeAddonServer(new PickRegistry(join(dir, 'stremio.json')), kodiApi(dante, fetchImpl, { pollMs: 5 }))
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  servers.push(server)
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`
}

describe('the Kodi API', () => {
  it('finds titles by name, with their posters', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/catalog\/movie\/top\/search=matrix\.json$/, () => ({
        json: { metas: [{ id: 'tt0133093', type: 'movie', name: 'The Matrix', releaseInfo: '1999', poster: 'https://img.example/matrix.jpg' }] },
      })],
      ['GET', /\/catalog\/series\/top\/search=matrix\.json$/, () => ({ json: { metas: [] } })],
    ])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/titles?q=matrix`)

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({
      titles: [{ imdbId: 'tt0133093', type: 'movie', name: 'The Matrix', year: 1999, releaseInfo: '1999', poster: 'https://img.example/matrix.jpg' }],
    })
  })

  const HA = 'a'.repeat(40)
  const HB = 'b'.repeat(40)
  const HC = 'c'.repeat(40)
  const torrentio = (path: RegExp) =>
    ['GET', path, () => ({
      json: {
        streams: [
          { name: 'Torrentio\n4k DV', infoHash: HA, title: 'The.Matrix.1999.2160p.UHD.BluRay.REMUX.DV.HEVC.Castellano.TrueHD.Atmos.mkv\n👤 30 💾 60 GB ⚙️ MejorTorrent\n🇪🇸' },
          { name: 'Torrentio\n1080p', infoHash: HB, title: 'The.Matrix.1999.1080p.WEB-DL.Latino.AAC.x264.mkv\n👤 50 💾 2 GB ⚙️ 1337x\n🇲🇽' },
          { name: 'Torrentio\n4k', infoHash: HC, title: 'The.Matrix.1999.2160p.WEB-DL.DDP5.1.HEVC-GRP.mkv\n👤 90 💾 15 GB ⚙️ 1337x' },
        ],
      },
    })] as const
  const allDebrid = (ready: Record<string, boolean>) => [
    ['POST', /\/v4\.1\/magnet\/status/, () => ({ json: { status: 'success', data: { magnets: [] } } })],
    ['POST', /\/v4\/magnet\/upload/, (call: { body: string }) => {
      // The cache check sends bare hashes; adding one sends it inside a magnet link.
      const hashes = [...call.body.matchAll(/([a-f0-9]{40})/g)].map(m => m[1]!)
      return { json: { status: 'success', data: { magnets: hashes.map((hash, i) => ({ id: 100 + i, hash, ready: ready[hash] ?? false })) } } }
    }],
    ['POST', /\/v4\/magnet\/delete/, () => ({ json: { status: 'success', data: { message: 'deleted' } } })],
  ] as const

  it('lists the ranked sources of a film, the ones ready on AllDebrid first', async () => {
    const { fetch } = mockFetch([torrentio(/\/stream\/movie\/tt0133093\.json$/), ...allDebrid({ [HA]: true, [HB]: false, [HC]: true })])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt0133093&title=The+Matrix&year=1999`)
    const body = (await res.json()) as { sources: Array<Record<string, unknown>> }

    expect(res.status).toBe(200)
    expect(body.sources.map(s => [s.hash, s.cached])).toEqual([[HA, true], [HC, true], [HB, false]])
    expect(body.sources[0]).toMatchObject({ name: 'The.Matrix.1999.2160p.UHD.BluRay.REMUX.DV.HEVC.Castellano.TrueHD.Atmos.mkv', resolution: '2160p', languages: ['spa'] })
    expect(body.sources[2]).toMatchObject({ languages: ['lat'] })
    expect(body.sources.map(s => s.group)).toEqual(['castilian', 'rest', 'rest'])
  })

  it('reads the audio tracks of a ready version whose name says no language, once, and lists it by what it holds', async () => {
    const MULTI = 'Dexter.Resurrection.S02E06.MULTi.2160p.ATV.WEB-DL.DV.HDR.H.265.DDP5.1.Atmos-K83.mkv'
    const streams = [
      { name: 'Torrentio\n4k DV', infoHash: HA, title: `${MULTI}\n👤 40 💾 9 GB ⚙️ 1337x` },
      { name: 'Torrentio\n1080p', infoHash: HB, title: 'Dexter Resurreccion [HDTV 1080p][Cap.206] Castellano.mkv\n👤 3 💾 2 GB ⚙️ MejorTorrent' },
    ]
    const heard: string[] = []
    const { fetch, calls } = mockFetch([
      ['GET', /\/stream\/series\/tt33043892%3A2%3A6\.json$/, () => ({ json: { streams } })],
      ...allDebrid({ [HA]: true, [HB]: true }),
      ['POST', /\/v4\/magnet\/files/, () => ({ json: { status: 'success', data: { magnets: [{ id: 100, files: [{ n: MULTI, s: 9e9, l: 'https://alldebrid.test/f/multi' }] }] } } })],
      ['POST', /\/v4\/link\/unlock/, () => ({ json: { status: 'success', data: { link: 'https://dl.test/multi.mkv', filename: MULTI } } })],
    ])
    const base = await serve(fetch, {
      probe: async url => {
        heard.push(url)
        return [{ language: 'pol', title: 'Lektor' }, { language: 'spa', title: 'Castellano' }]
      },
    })
    const ask = async () =>
      ((await (await globalThis.fetch(`${base}/kodi/sources?type=series&imdb=tt33043892&title=Dexter&season=2&episode=6`)).json()) as {
        sources: Array<{ hash: string; languages: string[]; heard?: boolean; group: string }>
      }).sources

    const first = await ask()
    const again = await ask()

    expect(first.map(s => [s.hash, s.group, s.languages, s.heard ?? false])).toEqual([
      [HA, 'castilian', ['pol', 'spa'], true],
      [HB, 'castilian', ['spa'], false],
    ])
    expect(again[0]).toMatchObject({ languages: ['pol', 'spa'], heard: true })
    expect(heard).toEqual(['https://dl.test/multi.mkv'])
    expect(calls.some(c => c.url.includes('/magnet/delete') && c.body.includes('100'))).toBe(true)
  })

  it('marks a screener and sound recorded in a cinema', async () => {
    const streams = [{ name: 'Torrentio\n1080p', infoHash: HA, title: 'Coyote.vs.Acme.2026.1080p.DCP-Screener.ESP-Castellano.H264.AAC2.0-ArmstrongRips.mkv\n👤 9 💾 3 GB ⚙️ 1337x' }, { name: 'Torrentio\n1080p', infoHash: HB, title: 'Coyote.vs.Acme.2026.1080p.WEB-DL.Castellano.MD.mkv\n👤 9 💾 3 GB ⚙️ 1337x' }]
    const { fetch } = mockFetch([['GET', /\/stream\/movie\/tt1756855\.json$/, () => ({ json: { streams } })], ...allDebrid({})])
    const base = await serve(fetch)

    const body = (await (await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt1756855&title=Coyote`)).json()) as { sources: Array<{ hash: string; source?: string; flags: string[] }> }

    expect(body.sources.map(s => [s.hash, s.source, s.flags])).toEqual(
      expect.arrayContaining([
        [HA, 'Screener', []],
        [HB, 'WEB-DL', ['cinema-audio']],
      ]),
    )
  })

  it('keeps the Castilian versions together under the best unknown ones, and checks every Castilian one on AllDebrid', async () => {
    const hash = (i: number) => i.toString(16).padStart(40, '0')
    const streams = [
      ...Array.from({ length: 15 }, (_, i) => ({ name: 'Torrentio\n4k DV', infoHash: hash(i + 1), title: `Film.2026.2160p.WEB-DL.DV.MULTi-G${i}.mkv\n👤 ${50 - i} 💾 20 GB ⚙️ 1337x` })),
      { name: 'Torrentio\n1080p', infoHash: hash(100), title: 'Film.2026.1080p.WEB-DL.Castellano-ES1.mkv\n👤 3 💾 3 GB ⚙️ MejorTorrent' },
      { name: 'Torrentio\n720p', infoHash: hash(101), title: 'Film.2026.720p.HDTV.Castellano-ES2.mkv\n👤 2 💾 1 GB ⚙️ MejorTorrent' },
    ]
    const ready = Object.fromEntries([...Array.from({ length: 15 }, (_, i) => [hash(i + 1), true]), [hash(100), true], [hash(101), false]])
    const { fetch, calls } = mockFetch([['GET', /\/stream\/movie\/tt1756855\.json$/, () => ({ json: { streams } })], ...allDebrid(ready)])
    const base = await serve(fetch)

    const body = (await (await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt1756855&title=Film`)).json()) as { sources: Array<{ hash: string; group: string; cached: boolean | null }> }

    expect(body.sources.slice(0, 4).map(s => [s.group, s.hash])).toEqual([
      ['ceiling', hash(1)],
      ['ceiling', hash(2)],
      ['castilian', hash(100)],
      ['castilian', hash(101)],
    ])
    expect(body.sources.find(s => s.hash === hash(101))?.cached).toBe(false)
    const checked = calls.filter(c => c.url.includes('/magnet/upload')).flatMap(c => [...c.body.matchAll(/([a-f0-9]{40})/g)].map(m => m[1]))
    expect(checked).toEqual(expect.arrayContaining([hash(100), hash(101)]))
  })

  it('lists a torrent once when several engines report it, and checks it once', async () => {
    const twice = ['GET', /\/stream\/movie\/tt0133093\.json$/, () => ({
      json: {
        streams: [
          // Torrentio names the file inside the torrent; a Torznab indexer does not.
          { name: 'Torrentio\n4k', infoHash: HA, fileIdx: 0, title: 'The.Matrix.1999.2160p.REMUX.Castellano.mkv\n👤 30 💾 60 GB ⚙️ MejorTorrent' },
          { name: 'Torrentio\n4k', infoHash: HA.toUpperCase(), title: 'The Matrix 1999 2160p REMUX Castellano.mkv\n👤 12 💾 60 GB ⚙️ 1337x' },
        ],
      },
    })] as const
    const { fetch, calls } = mockFetch([twice, ...allDebrid({ [HA]: true })])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt0133093&title=The+Matrix`)
    const body = (await res.json()) as { sources: Array<{ hash: string }> }

    expect(body.sources.map(s => s.hash)).toEqual([HA])
    const upload = calls.find(c => c.url.includes('/magnet/upload'))!
    expect(upload.body.match(/a{40}/gi)).toHaveLength(1)
  })

  it('keeps the list short enough to scroll on a TV', async () => {
    const many = ['GET', /\/stream\/movie\/tt0133093\.json$/, () => ({
      json: {
        streams: Array.from({ length: 45 }, (_, i) => ({
          name: 'Torrentio\n1080p',
          infoHash: i.toString(16).padStart(40, '0'),
          title: `The.Matrix.1999.1080p.WEB-DL.Part${i}.mkv\n👤 ${i} 💾 2 GB ⚙️ 1337x`,
        })),
      },
    })] as const
    const { fetch } = mockFetch([many, ...allDebrid({})])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt0133093&title=The+Matrix`)
    const body = (await res.json()) as { sources: unknown[]; total: number }

    expect(body.sources).toHaveLength(40)
    expect(body.total).toBe(45)
  })

  it('asks the engines for the episode the TV asked for', async () => {
    const { fetch, calls } = mockFetch([torrentio(/\/stream\/series\/tt0903747%3A3%3A6\.json$/), ...allDebrid({})])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/sources?type=series&imdb=tt0903747&title=Breaking+Bad&season=3&episode=6`)

    expect(res.status).toBe(200)
    expect(calls.some(c => decodeURIComponent(c.url).endsWith('/stream/series/tt0903747:3:6.json'))).toBe(true)
  })

  it('refuses a sources request without an IMDb id', async () => {
    const base = await serve(mockFetch([]).fetch)

    const res = await globalThis.fetch(`${base}/kodi/sources?type=movie&title=The+Matrix`)

    expect(res.status).toBe(400)
    expect(((await res.json()) as { error: string }).error).toMatch(/imdb/)
  })

  it('lists the episodes of a series by season, without the specials', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/meta\/series\/tt0903747\.json$/, () => ({
        json: {
          meta: {
            id: 'tt0903747', type: 'series', name: 'Breaking Bad',
            videos: [
              { season: 2, episode: 1, name: 'Seven Thirty-Seven', released: '2009-03-08T00:00:00.000Z', thumbnail: 'https://img.example/2x1.jpg' },
              { season: 1, episode: 2, name: "Cat's in the Bag...", released: '2008-01-27T00:00:00.000Z' },
              { season: 0, episode: 1, name: 'Good Cop Bad Cop', released: '2009-02-17T00:00:00.000Z' },
              { season: 1, episode: 1, name: 'Pilot', released: '2008-01-20T00:00:00.000Z', thumbnail: 'https://img.example/1x1.jpg' },
            ],
          },
        },
      })],
    ])
    const base = await serve(fetch, NO_TMDB)

    const res = await globalThis.fetch(`${base}/kodi/episodes?imdb=tt0903747`)

    expect(await res.json()).toEqual({
      seasons: [
        {
          season: 1,
          episodes: [
            { episode: 1, title: 'Pilot', released: '2008-01-20', thumbnail: 'https://img.example/1x1.jpg' },
            { episode: 2, title: "Cat's in the Bag...", released: '2008-01-27' },
          ],
        },
        { season: 2, episodes: [{ episode: 1, title: 'Seven Thirty-Seven', released: '2009-03-08', thumbnail: 'https://img.example/2x1.jpg' }] },
      ],
      source: 'cinemeta',
      warnings: [],
    })
  })

  it('puts the chosen source on AllDebrid and says which magnet to play', async () => {
    const { fetch, calls } = mockFetch([...allDebrid({ [HA]: true })])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/play?hash=${HA}`, { method: 'POST' })

    expect(await res.json()).toEqual({ magnet: '100', ready: true })
    expect(calls.filter(c => c.url.includes('/magnet/delete'))).toHaveLength(0)
  })

  it('only adds to the debrid when the TV posts', async () => {
    const { fetch, calls } = mockFetch([...allDebrid({ [HA]: true })])
    const base = await serve(fetch)

    const res = await globalThis.fetch(`${base}/kodi/play?hash=${HA}`)

    expect(res.status).toBe(405)
    expect(calls).toHaveLength(0)
  })
})

describe('the catalog on the TV', () => {
  /** Spanish screens, with a TMDB key. */
  const WITH_TMDB = `ui_language = "es"\n${CONFIG}\n[catalog]\ntmdb = "TMDBKEY"\n`
  /** No TMDB key anywhere: the Keychain has nothing under the default name. */
  const NO_KEY = { resolve: async (ref: string | undefined) => (ref?.startsWith('keychain:') ? undefined : ref) }
  const TMDB = /^https:\/\/api\.themoviedb\.org\/3/

  const dune = { id: 693134, title: 'Dune: Parte dos', original_title: 'Dune: Part Two', release_date: '2024-02-27', poster_path: '/p.jpg', backdrop_path: '/b.jpg', overview: 'Sigue el viaje mítico de Paul Atreides.', vote_average: 8.143 }
  const externalIds = (ids: Record<string, string | null>) =>
    ['GET', /\/3\/(movie|tv)\/(\d+)\/external_ids/, (call: { url: string }) => ({ json: { imdb_id: ids[/\/(\d+)\/external_ids/.exec(call.url)![1]!] ?? null } })] as const

  it('names its shelves in the language of the screens', async () => {
    const base = await serve(mockFetch([]).fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/shelves`)).json()) as { shelves: Array<{ id: string; name: string }>; source: string }

    expect(body.shelves.map(s => s.id)).toEqual(['trending', 'movies-cinema', 'movies-popular', 'series-popular', 'movies-top', 'series-top'])
    expect(body.shelves[0]!.name).toBe('Tendencias de la semana')
    expect(body.source).toBe('tmdb')
  })

  it('fills a shelf from TMDB in Spanish, with the IMDb id every title needs to be played', async () => {
    const { fetch, calls } = mockFetch([
      ['GET', /\/3\/movie\/popular\?/, () => ({ json: { page: 1, total_pages: 37, results: [dune, { id: 999, title: 'Sin ficha en IMDb', release_date: '2024-01-01' }] } })],
      externalIds({ 693134: 'tt15239678' }),
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const res = await globalThis.fetch(`${base}/kodi/catalog?shelf=movies-popular`)
    const body = await res.json()

    expect(res.status).toBe(200)
    expect(body).toEqual({
      titles: [{
        imdbId: 'tt15239678', type: 'movie', name: 'Dune: Parte dos', year: 2024,
        poster: 'https://image.tmdb.org/t/p/w500/p.jpg', backdrop: 'https://image.tmdb.org/t/p/w1280/b.jpg',
        plot: 'Sigue el viaje mítico de Paul Atreides.', rating: 8.1,
      }],
      page: 1, pages: 37, source: 'tmdb', warnings: [],
    })
    const list = new URL(calls.find(c => c.url.includes('/movie/popular'))!.url)
    expect(list.searchParams.get('language')).toBe('es-ES')
    expect(list.searchParams.get('region')).toBe('ES')
  })

  it('leaves people out of the trends and tells series from films', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/3\/trending\/all\/week\?/, () => ({
        json: {
          page: 1, total_pages: 2, results: [
            { id: 1, media_type: 'person', name: 'Zendaya' },
            { id: 1396, media_type: 'tv', name: 'Breaking Bad', first_air_date: '2008-01-20' },
          ],
        },
      })],
      externalIds({ 1396: 'tt0903747' }),
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/catalog?shelf=trending`)).json()) as { titles: Array<Record<string, unknown>> }

    expect(body.titles).toEqual([expect.objectContaining({ imdbId: 'tt0903747', type: 'series', name: 'Breaking Bad', year: 2008 })])
  })

  it('asks TMDB once for a shelf that was just shown', async () => {
    const { fetch, calls } = mockFetch([
      ['GET', /\/3\/movie\/popular\?/, () => ({ json: { page: 1, total_pages: 1, results: [dune] } })],
      externalIds({ 693134: 'tt15239678' }),
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    await globalThis.fetch(`${base}/kodi/catalog?shelf=movies-popular`)
    await globalThis.fetch(`${base}/kodi/catalog?shelf=movies-popular`)

    expect(calls.filter(c => TMDB.test(c.url))).toHaveLength(2)
  })

  it('fills the shelves from Cinemeta when there is no TMDB key', async () => {
    const { fetch } = mockFetch([
      ['GET', /v3-cinemeta\.strem\.io\/catalog\/series\/top\.json$/, () => ({
        json: { metas: [{ id: 'tt0903747', type: 'series', name: 'Breaking Bad', releaseInfo: '2008–2013', poster: 'https://img.example/bb.jpg', description: 'A chemistry teacher.' }] },
      })],
    ])
    const base = await serve(fetch, NO_KEY)

    const body = await (await globalThis.fetch(`${base}/kodi/catalog?shelf=series-popular`)).json()

    expect(body).toEqual({
      titles: [{ imdbId: 'tt0903747', type: 'series', name: 'Breaking Bad', year: 2008, poster: 'https://img.example/bb.jpg', plot: 'A chemistry teacher.' }],
      page: 1, pages: 1, source: 'cinemeta', warnings: [],
    })
  })

  it('falls back to Cinemeta when TMDB refuses, says why, and never shows the key', async () => {
    const { fetch } = mockFetch([
      ['GET', TMDB, () => ({ status: 401, json: { success: false, status_code: 7, status_message: 'Invalid API key: You must be granted a valid key.' } })],
      ['GET', /v3-cinemeta\.strem\.io\/catalog\/movie\/top\.json$/, () => ({ json: { metas: [{ id: 'tt0133093', type: 'movie', name: 'The Matrix', releaseInfo: '1999' }] } })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/catalog?shelf=movies-popular`)).json()) as { titles: Array<{ name: string }>; source: string; warnings: string[] }

    expect(body.source).toBe('cinemeta')
    expect(body.titles.map(t => t.name)).toEqual(['The Matrix'])
    expect(body.warnings.join(' ')).toMatch(/TMDB.*Invalid API key/)
    expect(JSON.stringify(body)).not.toContain('TMDBKEY')
  })

  it('refuses a shelf it does not have, naming the ones it has', async () => {
    const base = await serve(mockFetch([]).fetch, { config: WITH_TMDB })

    const res = await globalThis.fetch(`${base}/kodi/catalog?shelf=nope`)

    expect(res.status).toBe(400)
    expect(((await res.json()) as { error: string }).error).toContain('movies-popular')
  })

  it('recommends titles like the one open, from TMDB', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/3\/find\/tt15239678\?/, () => ({ json: { movie_results: [{ id: 693134 }], tv_results: [] } })],
      ['GET', /\/3\/movie\/693134\/recommendations\?/, () => ({
        json: { page: 1, total_pages: 1, results: [{ id: 438631, media_type: 'movie', title: 'Dune', release_date: '2021-09-15', poster_path: '/d.jpg', overview: 'Paul Atreides.', vote_average: 7.78 }] },
      })],
      externalIds({ 438631: 'tt1160419' }),
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/related?type=movie&imdb=tt15239678`)).json()) as { titles: Array<Record<string, unknown>>; source: string }

    expect(body.source).toBe('tmdb')
    expect(body.titles).toEqual([expect.objectContaining({ imdbId: 'tt1160419', type: 'movie', name: 'Dune', year: 2021, rating: 7.8 })])
  })

  it('recommends from Trakt through DMM when there is no TMDB key, with posters by IMDb id', async () => {
    const { fetch, calls } = mockFetch([
      ['GET', /debridmediamanager\.com\/api\/related\/show\?imdbId=tt0903747$/, () => ({
        json: { source: 'trakt', results: [{ title: 'Narcos', year: 2015, ids: { imdb: 'tt2707408', tmdb: 63351 } }, { title: 'Sin IMDb', year: 2000, ids: { tmdb: 1 } }] },
      })],
    ])
    const base = await serve(fetch, NO_KEY)

    const body = await (await globalThis.fetch(`${base}/kodi/related?type=series&imdb=tt0903747`)).json()

    expect(body).toEqual({
      titles: [{ imdbId: 'tt2707408', type: 'series', name: 'Narcos', year: 2015, poster: 'https://images.metahub.space/poster/medium/tt2707408/img' }],
      source: 'dmm', warnings: [],
    })
    expect(calls).toHaveLength(1)
  })

  it('searches the indexers with the original name when the TV shows it in Spanish', async () => {
    const config = `${CONFIG}\n[[engines]]\nname = "jackett"\ntype = "torznab"\nurl = "https://jackett.example/api"\napi_key = "JKEY"\n`
    const { fetch, calls } = mockFetch([
      ['GET', /v3-cinemeta\.strem\.io\/meta\/movie\/tt15239678\.json$/, () => ({ json: { meta: { id: 'tt15239678', name: 'Dune: Part Two' } } })],
      ['GET', /\/stream\/movie\/tt15239678\.json$/, () => ({ json: { streams: [] } })],
      ['GET', /jackett\.example\/api\?/, () => ({ text: '<rss><channel></channel></rss>' })],
    ])
    const base = await serve(fetch, { config })

    await globalThis.fetch(`${base}/kodi/sources?type=movie&imdb=tt15239678&title=Dune%3A+Parte+dos&year=2024`)

    const jackett = new URL(calls.find(c => c.url.includes('jackett.example'))!.url)
    expect(jackett.searchParams.get('q')).toBe('Dune Part Two 2024')
  })
})

describe('a title\'s card and episodes, for the phone', () => {
  const WITH_TMDB = `ui_language = "es"\n${CONFIG}\n[catalog]\ntmdb = "TMDBKEY"\n`
  const IMG = 'https://image.tmdb.org/t/p'

  const findMatrix = ['GET', /\/3\/find\/tt0133093\?/, () => ({ json: { movie_results: [{ id: 603 }], tv_results: [] } })] as const
  const findBreakingBad = ['GET', /\/3\/find\/tt0903747\?/, () => ({ json: { movie_results: [], tv_results: [{ id: 1396 }] } })] as const
  const cinemetaBreakingBad = (videos: Array<Record<string, unknown>>) =>
    ['GET', /v3-cinemeta\.strem\.io\/meta\/series\/tt0903747\.json$/, () => ({ json: { meta: { id: 'tt0903747', type: 'series', name: 'Breaking Bad', videos } } })] as const
  const video = (season: number, episode: number, name: string) => ({ season, episode, name, released: '2008-01-20T00:00:00.000Z' })

  it('gives a film\'s card from TMDB in Spanish, with the logo in Spanish and never an SVG one', async () => {
    const { fetch, calls } = mockFetch([
      findMatrix,
      ['GET', /\/3\/movie\/603\?/, () => ({
        json: {
          id: 603, title: 'Matrix', release_date: '1999-03-30', runtime: 136, overview: 'Thomas Anderson lleva una doble vida.',
          genres: [{ id: 28, name: 'Acción' }, { id: 878, name: 'Ciencia ficción' }], vote_average: 8.218,
          poster_path: '/p.jpg', backdrop_path: '/b.jpg',
          images: {
            logos: [
              { file_path: '/es.svg', iso_639_1: 'es', vote_average: 9 },
              { file_path: '/en.png', iso_639_1: 'en', vote_average: 5.3 },
              { file_path: '/es.png', iso_639_1: 'es', vote_average: 5.1 },
            ],
          },
        },
      })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const res = await globalThis.fetch(`${base}/kodi/details?type=movie&imdb=tt0133093`)

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({
      imdbId: 'tt0133093', type: 'movie', name: 'Matrix', year: 1999, plot: 'Thomas Anderson lleva una doble vida.',
      poster: `${IMG}/w500/p.jpg`, backdrop: `${IMG}/w1280/b.jpg`, logo: `${IMG}/w500/es.png`,
      runtime: 136, genres: ['Acción', 'Ciencia ficción'], rating: 8.2, source: 'tmdb', warnings: [],
    })
    const details = new URL(calls.find(c => c.url.includes('/3/movie/603'))!.url)
    expect(details.searchParams.get('language')).toBe('es-ES')
    expect(details.searchParams.get('include_image_language')).toBe('es,en,null')
  })

  it('gives a series\' card with how many seasons it has, not counting the specials', async () => {
    const { fetch } = mockFetch([
      findBreakingBad,
      ['GET', /\/3\/tv\/1396\?/, () => ({
        json: {
          id: 1396, name: 'Breaking Bad', first_air_date: '2008-01-20', overview: 'Un profesor de química.', vote_average: 8.93,
          genres: [{ name: 'Drama' }, { name: 'Crimen' }], episode_run_time: [],
          seasons: [{ season_number: 0 }, { season_number: 1 }, { season_number: 2 }],
          images: { logos: [] },
        },
      })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = await (await globalThis.fetch(`${base}/kodi/details?type=series&imdb=tt0903747`)).json()

    expect(body).toEqual({
      imdbId: 'tt0903747', type: 'series', name: 'Breaking Bad', year: 2008, plot: 'Un profesor de química.',
      genres: ['Drama', 'Crimen'], rating: 8.9, seasons: 2, source: 'tmdb', warnings: [],
    })
  })

  it('gives the card from Cinemeta when there is no TMDB key', async () => {
    const { fetch } = mockFetch([
      ['GET', /v3-cinemeta\.strem\.io\/meta\/movie\/tt0133093\.json$/, () => ({
        json: {
          meta: {
            id: 'tt0133093', type: 'movie', name: 'The Matrix', releaseInfo: '1999', description: 'A hacker learns the truth.',
            poster: 'https://img.example/p.jpg', background: 'https://img.example/b.jpg', logo: 'https://img.example/l.png',
            runtime: '136 min', genres: ['Action', 'Sci-Fi'], imdbRating: '8.7',
          },
        },
      })],
    ])
    const base = await serve(fetch, NO_TMDB)

    const body = await (await globalThis.fetch(`${base}/kodi/details?type=movie&imdb=tt0133093`)).json()

    expect(body).toEqual({
      imdbId: 'tt0133093', type: 'movie', name: 'The Matrix', year: 1999, plot: 'A hacker learns the truth.',
      poster: 'https://img.example/p.jpg', backdrop: 'https://img.example/b.jpg', logo: 'https://img.example/l.png',
      runtime: 136, genres: ['Action', 'Sci-Fi'], rating: 8.7, source: 'cinemeta', warnings: [],
    })
  })

  it('gives the card from Cinemeta when TMDB does not know the title, and says so', async () => {
    const { fetch } = mockFetch([
      ['GET', /\/3\/find\/tt0133093\?/, () => ({ json: { movie_results: [], tv_results: [] } })],
      ['GET', /v3-cinemeta\.strem\.io\/meta\/movie\/tt0133093\.json$/, () => ({ json: { meta: { id: 'tt0133093', type: 'movie', name: 'The Matrix' } } })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/details?type=movie&imdb=tt0133093`)).json()) as { name: string; source: string; warnings: string[] }

    expect(body.name).toBe('The Matrix')
    expect(body.source).toBe('cinemeta')
    expect(body.warnings.join(' ')).toMatch(/TMDB/)
  })

  it('refuses a card without an IMDb id', async () => {
    const base = await serve(mockFetch([]).fetch, { config: WITH_TMDB })

    const res = await globalThis.fetch(`${base}/kodi/details?type=movie&imdb=matrix`)

    expect(res.status).toBe(400)
  })

  it('names the episodes in Spanish from TMDB, with their stills and length, numbered as the engines number them', async () => {
    const { fetch, calls } = mockFetch([
      cinemetaBreakingBad([video(1, 1, 'Pilot'), video(1, 2, "Cat's in the Bag..."), video(0, 1, 'Good Cop Bad Cop')]),
      findBreakingBad,
      ['GET', /\/3\/tv\/1396\?/, () => ({
        json: {
          id: 1396,
          'season/1': {
            episodes: [
              { episode_number: 1, name: 'Piloto', air_date: '2008-01-20', still_path: '/s1.jpg', runtime: 59 },
              { episode_number: 2, name: 'El gato está en la bolsa...', air_date: '2008-01-27', still_path: null, runtime: 49 },
            ],
          },
        },
      })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = await (await globalThis.fetch(`${base}/kodi/episodes?imdb=tt0903747`)).json()

    expect(body).toEqual({
      seasons: [{
        season: 1,
        episodes: [
          { episode: 1, title: 'Piloto', released: '2008-01-20', thumbnail: `${IMG}/w300/s1.jpg`, runtime: 59 },
          { episode: 2, title: 'El gato está en la bolsa...', released: '2008-01-20', runtime: 49 },
        ],
      }],
      source: 'tmdb',
      warnings: [],
    })
    const seasons = new URL(calls.find(c => /\/3\/tv\/1396\?/.test(c.url))!.url)
    expect(seasons.searchParams.get('append_to_response')).toBe('season/1')
  })

  it('keeps the English names of a season TMDB numbers differently, and says which', async () => {
    const { fetch } = mockFetch([
      cinemetaBreakingBad([video(1, 1, 'Pilot'), video(1, 2, "Cat's in the Bag..."), video(2, 1, 'Seven Thirty-Seven')]),
      findBreakingBad,
      ['GET', /\/3\/tv\/1396\?/, () => ({
        json: {
          id: 1396,
          'season/1': { episodes: [{ episode_number: 1, name: 'Piloto y gato, en uno' }] },
          'season/2': { episodes: [{ episode_number: 1, name: 'Siete treinta y siete' }] },
        },
      })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/episodes?imdb=tt0903747`)).json()) as {
      seasons: Array<{ season: number; episodes: Array<{ title: string }> }>
      warnings: string[]
    }

    expect(body.seasons.map(s => s.episodes.map(e => e.title))).toEqual([['Pilot', "Cat's in the Bag..."], ['Siete treinta y siete']])
    expect(body.warnings).toEqual([expect.stringMatching(/season 1/)])
  })

  it('keeps the English name of an episode TMDB has not translated', async () => {
    const { fetch } = mockFetch([
      cinemetaBreakingBad([video(1, 1, 'Pilot')]),
      findBreakingBad,
      ['GET', /\/3\/tv\/1396\?/, () => ({ json: { id: 1396, 'season/1': { episodes: [{ episode_number: 1, name: 'Episodio 1', still_path: '/s1.jpg' }] } } })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    const body = (await (await globalThis.fetch(`${base}/kodi/episodes?imdb=tt0903747`)).json()) as { seasons: Array<{ episodes: Array<{ title: string; thumbnail: string }> }> }

    expect(body.seasons[0]!.episodes[0]).toMatchObject({ title: 'Pilot', thumbnail: `${IMG}/w300/s1.jpg` })
  })

  it('asks TMDB for twenty seasons at a time', async () => {
    const videos = Array.from({ length: 25 }, (_, i) => video(i + 1, 1, `Episode ${i + 1}`))
    const { fetch, calls } = mockFetch([
      cinemetaBreakingBad(videos),
      findBreakingBad,
      ['GET', /\/3\/tv\/1396\?/, () => ({ json: { id: 1396 } })],
    ])
    const base = await serve(fetch, { config: WITH_TMDB })

    await globalThis.fetch(`${base}/kodi/episodes?imdb=tt0903747`)

    const asked = calls.filter(c => /\/3\/tv\/1396\?/.test(c.url)).map(c => new URL(c.url).searchParams.get('append_to_response')!.split(',').length)
    expect(asked).toEqual([20, 5])
  })
})

describe('the remote (the iPhone app)', () => {
  const H = 'd'.repeat(40)
  const AUTH = { authorization: 'Bearer REMOTEKEY' }
  const TVS = `
[[kodi.targets]]
id = "haier"
name = "Haier"
url = "http://haier.test:8080"

[[kodi.targets]]
id = "magcubic"
name = "Magcubic"
url = "http://magcubic.test:8080"
`
  const REMOTE = `${CONFIG}\n[kodi]\nremote_key = "REMOTEKEY"\n${TVS}`

  /** A Kodi that answers JSON-RPC at host:8080 with whatever `reply` gives for each method. */
  const kodi = (host: string, reply: (method: string) => unknown) =>
    ['POST', new RegExp(`//${host.replace(/\./g, '\\.')}:8080/jsonrpc$`), (call: { body: string }) => {
      const req = JSON.parse(call.body) as { id: number; method: string }
      return { json: { jsonrpc: '2.0', id: req.id, result: reply(req.method) } }
    }] as const
  /** AllDebrid adding the magnet as id 100, ready or still downloading. */
  const adds = (ready: boolean) =>
    ['POST', /\/v4\/magnet\/upload/, (call: { body: string }) => ({
      json: { status: 'success', data: { magnets: [{ id: 100, hash: /([a-f0-9]{40})/.exec(call.body)![1], ready }] } },
    })] as const
  const opened = (calls: Array<{ url: string; body: string }>, host: string) =>
    calls.filter(c => c.url.includes(host) && c.body.includes('Player.Open')).map(c => new URL((JSON.parse(c.body) as { params: { item: { file: string } } }).params.item.file))

  it('refuses whoever does not send the remote key', async () => {
    const { fetch, calls } = mockFetch([adds(true), kodi('haier.test', () => 'OK')])
    const base = await serve(fetch, { config: REMOTE })

    const targets = await globalThis.fetch(`${base}/kodi/targets`, { headers: { authorization: 'Bearer WRONG' } })
    const cast = await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}`, { method: 'POST' })

    expect([targets.status, cast.status]).toEqual([401, 401])
    expect(calls).toHaveLength(0)
  })

  it('stays shut while no remote key is stored', async () => {
    const base = await serve(mockFetch([]).fetch, {
      config: `${CONFIG}\n${TVS}`,
      resolve: async ref => (ref?.startsWith('keychain:') ? undefined : ref),
    })

    const res = await globalThis.fetch(`${base}/kodi/targets`, { headers: AUTH })

    expect(res.status).toBe(503)
  })

  it('lists the TVs by name and whether their Kodi answers, without their addresses', async () => {
    const { fetch } = mockFetch([kodi('haier.test', () => 'pong')])
    const base = await serve(fetch, { config: REMOTE })

    const res = await globalThis.fetch(`${base}/kodi/targets`, { headers: AUTH })

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({
      targets: [
        { id: 'haier', name: 'Haier', online: true },
        { id: 'magcubic', name: 'Magcubic', online: false },
      ],
    })
  })

  it('sends a ready film to the chosen TV through the Dante add-on', async () => {
    const { fetch, calls } = mockFetch([adds(true), kodi('haier.test', () => 'OK')])
    const base = await serve(fetch, { config: REMOTE })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}&type=movie&imdb=tt0133093&title=The+Matrix&year=1999`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ sent: true, target: 'haier', magnet: '100' })
    const [file] = opened(calls, 'haier.test')
    expect(file?.protocol).toBe('plugin:')
    expect(file?.host).toBe('plugin.video.dante')
    expect(Object.fromEntries(file!.searchParams)).toEqual({ magnet: '100', type: 'movie', imdb: 'tt0133093', title: 'The Matrix', year: '1999' })
  })

  it('passes on where to resume, for what was left halfway', async () => {
    const { fetch, calls } = mockFetch([adds(true), kodi('haier.test', () => 'OK')])
    const base = await serve(fetch, { config: REMOTE })

    await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}&type=movie&imdb=tt0133093&resume=41`, { method: 'POST', headers: AUTH })

    expect(opened(calls, 'haier.test')[0]?.searchParams.get('resume')).toBe('41')
  })

  it('passes the season and episode on, so the add-on picks that file of a season pack', async () => {
    const { fetch, calls } = mockFetch([adds(true), kodi('haier.test', () => 'OK')])
    const base = await serve(fetch, { config: REMOTE })

    await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}&type=series&imdb=tt0903747&title=Breaking+Bad&season=3&episode=6`, { method: 'POST', headers: AUTH })

    const [file] = opened(calls, 'haier.test')
    expect(file?.searchParams.get('season')).toBe('3')
    expect(file?.searchParams.get('episode')).toBe('6')
  })

  it('does not bother the TV with a source that is not ready yet', async () => {
    const { fetch, calls } = mockFetch([adds(false), kodi('haier.test', () => 'OK')])
    const base = await serve(fetch, { config: REMOTE })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}&type=movie&imdb=tt0133093`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(409)
    expect(await res.json()).toMatchObject({ sent: false, ready: false })
    expect(opened(calls, 'haier.test')).toHaveLength(0)
  })

  it('says which TV did not answer when its Kodi is off', async () => {
    const { fetch } = mockFetch([adds(true)])
    const base = await serve(fetch, { config: REMOTE })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=magcubic&hash=${H}&type=movie&imdb=tt0133093`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(502)
    expect(((await res.json()) as { error: string }).error).toContain('Magcubic')
  })

  it('refuses a TV that is not in dante.toml, before touching the debrid', async () => {
    const { fetch, calls } = mockFetch([adds(true)])
    const base = await serve(fetch, { config: REMOTE })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=kitchen&hash=${H}&type=movie&imdb=tt0133093`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(400)
    expect(calls).toHaveLength(0)
  })
})

describe('Dante\'s lists (the Dragon Ball ones), for the phone', () => {
  const AUTH = { authorization: 'Bearer REMOTEKEY' }
  const DB = {
    id: 'db',
    title: 'Dragon Ball · sin relleno',
    show: 'Dragon Ball',
    tmdb: 12609,
    plot: '137 de 153 episodios.',
    poster: 'https://img.test/db.jpg',
    fanart: 'https://img.test/db-fan.jpg',
    audio: 2,
    episodes: [
      { n: 1, title: 'Bulma y Son Goku', plot: 'Saga de Pilaf', thumb: 'https://img.test/1.jpg', match: 'S01E01.', magnet: 'M1', link: 'https://alldebrid.test/f/1' },
      { n: 2, title: 'El emperador Pilaf', plot: 'Saga de Pilaf', thumb: 'https://img.test/2.jpg', match: 'S01E02.', magnet: 'M1' },
    ],
  }
  const DBZ = {
    id: 'dbz',
    title: 'Dragon Ball Z · sin relleno',
    show: 'Dragon Ball Z',
    plot: '256 de 291 episodios.',
    poster: 'https://img.test/dbz.jpg',
    fanart: 'https://img.test/dbz-fan.jpg',
    episodes: [
      { n: 8, title: 'Piccolo y Gohan', season: 1, episode: 8, thumb: 'https://img.test/8.jpg', match: '008', magnet: 'M2' },
      { n: 11, title: 'El camino de la serpiente', season: 1, episode: 11, thumb: 'https://img.test/11.jpg', match: '011', magnet: 'M2' },
      { n: 17, title: 'Gohan contra los dinosaurios', season: 1, episode: 17, thumb: 'https://img.test/17.jpg', match: '017', magnet: 'M2' },
    ],
  }
  const TVS = `
[[kodi.targets]]
id = "haier"
name = "Haier"
url = "http://haier.test:8080"

[[kodi.targets]]
id = "magcubic"
name = "Magcubic"
url = "http://magcubic.test:8080"
`
  function setup() {
    const dir = mkdtempSync(join(tmpdir(), 'dante-lists-'))
    writeFileSync(join(dir, 'dragonball.json'), JSON.stringify(DB))
    writeFileSync(join(dir, 'dragonballz.json'), JSON.stringify(DBZ))
    return { dir, config: `${CONFIG}\n[kodi]\nremote_key = "REMOTEKEY"\nlists = "${dir}"\n${TVS}` }
  }
  interface Kept {
    n: number
    playcount?: number
    position?: number
    total?: number
    lastplayed?: string
  }
  /**
   * A TV with the Dante add-on at `version`: its "Seguir viendo" folder holds `goesOn`, its state folder says what
   * was watched of list dbz, and `playing` is the file its player has (undefined: nothing playing).
   */
  const tv = (host: string, { version = '0.4.1', goesOn = [] as string[], state = [] as Kept[], playing = undefined as string | undefined } = {}) =>
    ['POST', new RegExp(`//${host.replace(/\./g, '\\.')}:8080/jsonrpc$`), (call: { body: string }) => {
      const req = JSON.parse(call.body) as { id: number; method: string; params?: { directory?: string } }
      const dir = req.params?.directory ?? ''
      const result =
        req.method === 'Addons.GetAddonDetails'
          ? { addon: { addonid: 'plugin.video.dante', type: 'xbmc.python.pluginsource', version } }
          : req.method === 'Files.GetDirectory' && dir.includes('action=continue')
            ? { files: goesOn.map(file => ({ file, label: 'x' })) }
            : req.method === 'Files.GetDirectory' && dir.includes('action=state')
              ? {
                  files: state.map(k => ({
                    file: `plugin://plugin.video.dante/?play=dbz&n=${k.n}`,
                    label: String(k.n),
                    playcount: k.playcount ?? 0,
                    resume: { position: k.position ?? 0, total: k.total ?? 0 },
                    lastplayed: k.lastplayed ?? '',
                  })),
                }
              : req.method === 'Player.GetActivePlayers'
                ? playing ? [{ playerid: 1, playertype: 'internal', type: 'video' }] : []
                : req.method === 'Player.GetItem'
                  ? { item: { file: playing, label: '', type: 'episode' } }
                  : req.method === 'Player.GetProperties'
                    ? { totaltime: { hours: 0, minutes: 24, seconds: 13, milliseconds: 0 } }
                    : 'OK'
      return { json: { jsonrpc: '2.0', id: req.id, result } }
    }] as const
  /** A TV whose Dante add-on says each list goes on with these episodes (its "Seguir viendo" folder). */
  const goesOn = (host: string, files: string[]) => tv(host, { goesOn: files })
  const rpc = (calls: Array<{ url: string; body: string }>, host: string) =>
    calls.filter(c => c.url.includes(host)).map(c => {
      const { method, params } = JSON.parse(c.body) as { method: string; params: unknown }
      return { method, params }
    })

  it('lists them with where the TV says each goes on, and nothing that plays them', async () => {
    const { config } = setup()
    const { fetch } = mockFetch([goesOn('haier.test', ['plugin://plugin.video.dante/?play=dbz&n=11'])])
    const base = await serve(fetch, { config })

    const res = await globalThis.fetch(`${base}/kodi/lists`)
    const text = await res.text()

    expect(res.status).toBe(200)
    expect(JSON.parse(text)).toEqual({
      lists: [
        { id: 'db', title: 'Dragon Ball · sin relleno', show: 'Dragon Ball', plot: '137 de 153 episodios.', poster: 'https://img.test/db.jpg', fanart: 'https://img.test/db-fan.jpg', count: 2, next: null },
        {
          id: 'dbz',
          title: 'Dragon Ball Z · sin relleno',
          show: 'Dragon Ball Z',
          plot: '256 de 291 episodios.',
          poster: 'https://img.test/dbz.jpg',
          fanart: 'https://img.test/dbz-fan.jpg',
          count: 3,
          next: { n: 11, title: 'El camino de la serpiente', thumb: 'https://img.test/11.jpg', position: 2, tv: 'Haier' },
        },
      ],
      asked: { answered: ['Haier'], silent: ['Magcubic'] },
    })
    expect(text).not.toMatch(/magnet|alldebrid|"match"|M1|M2/)
  })

  it('goes on from the furthest episode when both TVs have watched some', async () => {
    const { config } = setup()
    const { fetch } = mockFetch([
      goesOn('haier.test', ['plugin://plugin.video.dante/?play=dbz&n=17', 'plugin://plugin.video.dante/?play=db&n=1']),
      goesOn('magcubic.test', ['plugin://plugin.video.dante/?play=dbz&n=11', 'plugin://plugin.video.dante/?play=db&n=2']),
    ])
    const base = await serve(fetch, { config })

    const body = (await (await globalThis.fetch(`${base}/kodi/lists`)).json()) as { lists: Array<{ id: string; next: { n: number; tv: string } }> }

    expect(body.lists.map(l => [l.id, l.next.n, l.next.tv])).toEqual([
      ['db', 2, 'Magcubic'],
      ['dbz', 17, 'Haier'],
    ])
  })

  it('gives one list\'s episodes in order, without what plays them', async () => {
    const { config } = setup()
    const base = await serve(mockFetch([]).fetch, { config })

    const res = await globalThis.fetch(`${base}/kodi/list?id=dbz`)
    const text = await res.text()

    expect(res.status).toBe(200)
    expect(JSON.parse(text)).toMatchObject({
      id: 'dbz',
      title: 'Dragon Ball Z · sin relleno',
      episodes: [
        { n: 8, title: 'Piccolo y Gohan', season: 1, episode: 8, thumb: 'https://img.test/8.jpg' },
        { n: 11, title: 'El camino de la serpiente', season: 1, episode: 11, thumb: 'https://img.test/11.jpg' },
        { n: 17, title: 'Gohan contra los dinosaurios', season: 1, episode: 17, thumb: 'https://img.test/17.jpg' },
      ],
    })
    expect(text).not.toMatch(/magnet|"match"|M2/)
  })

  it('refuses a list that is not there, or a path', async () => {
    const { config } = setup()
    const base = await serve(mockFetch([]).fetch, { config })

    const statuses = await Promise.all(['nope', '../dante', ''].map(async id => (await globalThis.fetch(`${base}/kodi/list?id=${encodeURIComponent(id)}`)).status))

    expect(statuses).toEqual([400, 400, 400])
  })

  it('queues the list from the chosen episode as the add-on lists it, so Kodi knows each is an episode', async () => {
    const { config } = setup()
    const { fetch, calls } = mockFetch([tv('haier.test')])
    const base = await serve(fetch, { config })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=haier&list=dbz&n=11`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ sent: true, target: 'haier', list: 'dbz', n: 11 })
    expect(rpc(calls, 'haier.test')).toEqual([
      { method: 'Addons.GetAddonDetails', params: { addonid: 'plugin.video.dante', properties: ['version'] } },
      { method: 'Playlist.Clear', params: { playlistid: 1 } },
      { method: 'Playlist.Add', params: { playlistid: 1, item: { directory: 'plugin://plugin.video.dante/?list=dbz&from=11', media: 'video' } } },
      { method: 'Player.Open', params: { item: { playlistid: 1, position: 0 } } },
    ])
    expect(calls.some(c => c.url.includes('alldebrid'))).toBe(false)
  })

  it('goes on where the episode was left, once the TV is playing it', async () => {
    const { config } = setup()
    const { fetch, calls } = mockFetch([tv('haier.test', { playing: 'plugin://plugin.video.dante/?play=dbz&n=11' })])
    const base = await serve(fetch, { config })

    const res = await globalThis.fetch(`${base}/kodi/cast?target=haier&list=dbz&n=11&resume=574`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(200)
    await vi.waitFor(() => expect(rpc(calls, 'haier.test').some(c => c.method === 'Player.Seek')).toBe(true))
    expect(rpc(calls, 'haier.test').find(c => c.method === 'Player.Seek')).toEqual({
      method: 'Player.Seek',
      params: { playerid: 1, value: { time: { hours: 0, minutes: 9, seconds: 34, milliseconds: 0 } } },
    })
  })

  it('queues the episodes one by one on a TV whose add-on is older than the list folder', async () => {
    const { config } = setup()
    const { fetch, calls } = mockFetch([tv('haier.test', { version: '0.4.0' })])
    const base = await serve(fetch, { config })

    await globalThis.fetch(`${base}/kodi/cast?target=haier&list=dbz&n=11`, { method: 'POST', headers: AUTH })

    expect(rpc(calls, 'haier.test').slice(1)).toEqual([
      { method: 'Playlist.Clear', params: { playlistid: 1 } },
      {
        method: 'Playlist.Add',
        params: { playlistid: 1, item: [{ file: 'plugin://plugin.video.dante/?play=dbz&n=11' }, { file: 'plugin://plugin.video.dante/?play=dbz&n=17' }] },
      },
      { method: 'Player.Open', params: { item: { playlistid: 1, position: 0 } } },
    ])
    expect(calls.some(c => c.url.includes('alldebrid'))).toBe(false)
  })

  it('says which episodes each TV has seen, where one was left, and where the list goes on', async () => {
    const { config } = setup()
    const { fetch } = mockFetch([
      tv('haier.test', { state: [{ n: 8, playcount: 1, lastplayed: '2026-12-07 14:16:50' }, { n: 11, position: 574.4, total: 1453.5, lastplayed: '2026-12-07 15:39:32' }] }),
    ])
    const base = await serve(fetch, { config })

    const body = (await (await globalThis.fetch(`${base}/kodi/list?id=dbz`)).json()) as Record<string, unknown> & { episodes: unknown[] }

    expect(body.episodes).toEqual([
      expect.objectContaining({ n: 8, seen: true, lastPlayed: '2026-12-07 14:16:50' }),
      expect.objectContaining({ n: 11, seen: false, resume: { seconds: 574, total: 1453 }, lastPlayed: '2026-12-07 15:39:32' }),
      expect.objectContaining({ n: 17, seen: false }),
    ])
    expect((body.episodes[2] as Record<string, unknown>).resume).toBeUndefined()
    expect(body.next).toEqual({ n: 11, title: 'El camino de la serpiente', thumb: 'https://img.test/11.jpg', position: 2, tv: 'Haier' })
    expect(body.asked).toEqual({ answered: ['Haier'], silent: ['Magcubic'], outdated: [] })
  })

  it('puts both TVs together: seen on either is seen, and the latest play decides where it goes on', async () => {
    const { config } = setup()
    const { fetch } = mockFetch([
      tv('haier.test', { state: [{ n: 8, playcount: 1, lastplayed: '2026-12-01 20:00:00' }] }),
      tv('magcubic.test', { state: [{ n: 11, playcount: 1, lastplayed: '2026-12-02 20:00:00' }, { n: 17, position: 60, total: 1400, lastplayed: '2026-12-03 20:00:00' }] }),
    ])
    const base = await serve(fetch, { config })

    const body = (await (await globalThis.fetch(`${base}/kodi/list?id=dbz`)).json()) as { episodes: Array<{ n: number; seen: boolean }>; next: { n: number; tv: string } }

    expect(body.episodes.map(e => [e.n, e.seen])).toEqual([[8, true], [11, true], [17, false]])
    expect([body.next.n, body.next.tv]).toEqual([17, 'Magcubic'])
  })

  it('does not ask an older add-on for the state, which would open the list on that TV', async () => {
    const { config } = setup()
    const { fetch, calls } = mockFetch([tv('haier.test', { version: '0.4.0' })])
    const base = await serve(fetch, { config })

    const body = (await (await globalThis.fetch(`${base}/kodi/list?id=dbz`)).json()) as { asked: unknown; next: unknown }

    expect(rpc(calls, 'haier.test').map(c => c.method)).toEqual(['Addons.GetAddonDetails'])
    expect(body.asked).toEqual({ answered: [], silent: ['Magcubic'], outdated: ['Haier'] })
    expect(body.next).toBeNull()
  })

  it('refuses an episode the list does not have, and anyone without the remote key', async () => {
    const { config } = setup()
    const { fetch, calls } = mockFetch([goesOn('haier.test', [])])
    const base = await serve(fetch, { config })

    const missing = await globalThis.fetch(`${base}/kodi/cast?target=haier&list=dbz&n=9`, { method: 'POST', headers: AUTH })
    const stranger = await globalThis.fetch(`${base}/kodi/cast?target=haier&list=dbz&n=11`, { method: 'POST' })

    expect([missing.status, stranger.status]).toEqual([400, 401])
    expect(calls).toHaveLength(0)
  })
})

describe('the remote control (what the TV plays, and its buttons)', () => {
  const AUTH = { authorization: 'Bearer REMOTEKEY' }
  const DBZ = {
    id: 'dbz',
    title: 'Dragon Ball Z · sin relleno',
    show: 'Dragon Ball Z',
    fanart: 'https://img.test/dbz-fan.jpg',
    episodes: [{ n: 11, title: 'El camino de la serpiente', season: 1, episode: 11, thumb: 'https://img.test/11.jpg', magnet: 'M2', match: '011' }],
  }
  function setup() {
    const dir = mkdtempSync(join(tmpdir(), 'dante-remote-'))
    writeFileSync(join(dir, 'dragonballz.json'), JSON.stringify(DBZ))
    return `${CONFIG}\n[kodi]\nremote_key = "REMOTEKEY"\nlists = "${dir}"\n\n[[kodi.targets]]\nid = "haier"\nname = "Haier"\nurl = "http://haier.test:8080"\n`
  }
  const PLAYING = {
    time: { hours: 0, minutes: 9, seconds: 34, milliseconds: 400 },
    totaltime: { hours: 0, minutes: 24, seconds: 13, milliseconds: 0 },
    speed: 1,
    position: 0,
    playlistid: 1,
    audiostreams: [
      { index: 0, name: 'Español - AC3 stereo', language: 'spa', codec: 'ac3', channels: 2 },
      { index: 1, name: 'Japones - AC3 mono', language: 'jpn', codec: 'ac3', channels: 1 },
    ],
    currentaudiostream: { index: 0, name: 'Español - AC3 stereo', language: 'spa' },
    subtitles: [{ index: 0, name: 'Castellano', language: 'spa' }],
    currentsubtitle: { index: 0, name: 'Castellano', language: 'spa' },
    subtitleenabled: false,
  }
  /**
   * A Kodi playing `item` (nothing when undefined) with PLAYING's state, at volume 80, showing Dante's skip button
   * `offer`, with `queue` as the files of its video playlist.
   */
  const kodi = (item?: Record<string, unknown>, props: Record<string, unknown> = PLAYING, offer = '', queue: string[] = []) =>
    ['POST', /\/\/haier\.test:8080\/jsonrpc$/, (call: { body: string }) => {
      const req = JSON.parse(call.body) as { id: number; method: string; params?: { limits?: { start: number; end: number } } }
      const result: unknown =
        req.method === 'Player.GetActivePlayers'
          ? item ? [{ playerid: 1, playertype: 'internal', type: 'video' }] : []
          : req.method === 'Player.GetProperties'
            ? props
            : req.method === 'Player.GetItem'
              ? { item }
              : req.method === 'Application.GetProperties'
                ? { volume: 80, muted: false }
                : req.method === 'Playlist.GetProperties'
                  ? { size: 50 }
                  : req.method === 'XBMC.GetInfoLabels'
                    ? { 'Window(Home).Property(dante.skip.offer)': offer }
                    : req.method === 'Playlist.GetItems'
                      ? { items: queue.slice(req.params?.limits?.start ?? 0, req.params?.limits?.end).map(file => ({ file })) }
                      : 'OK'
      return { json: { jsonrpc: '2.0', id: req.id, result } }
    }] as const
  const sent = (calls: Array<{ url: string; body: string }>) =>
    calls
      .map(c => JSON.parse(c.body) as { method: string; params?: unknown })
      .filter(c => !/^(Player\.GetActivePlayers|Player\.GetProperties|Player\.GetItem|Application\.GetProperties|Playlist\.GetProperties|Playlist\.GetItems|XBMC\.GetInfoLabels)$/.test(c.method))
      .map(({ method, params }) => ({ method, params }))

  it('tells the phone what the TV plays: the episode of a list by its name, how far it is, its tracks and the volume', async () => {
    const { fetch } = mockFetch([kodi({ file: 'plugin://plugin.video.dante/?play=dbz&n=11', label: '', title: '', type: 'song', art: { thumb: 'image://https%3a%2f%2fimg.test%2fframe.jpg/', icon: 'image://DefaultVideo.png/' } })])
    const base = await serve(fetch, { config: setup() })

    const res = await globalThis.fetch(`${base}/kodi/now?target=haier`, { headers: AUTH })

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({
      playing: true,
      paused: false,
      time: 574,
      total: 1453,
      title: 'El camino de la serpiente',
      show: 'Dragon Ball Z',
      season: 1,
      episode: 11,
      list: { id: 'dbz', n: 11 },
      thumb: 'https://img.test/frame.jpg',
      fanart: 'https://img.test/dbz-fan.jpg',
      audio: [
        { index: 0, name: 'Español - AC3 stereo', language: 'spa' },
        { index: 1, name: 'Japones - AC3 mono', language: 'jpn' },
      ],
      audioIndex: 0,
      subtitles: [{ index: 0, name: 'Castellano', language: 'spa' }],
      subtitleIndex: null,
      queue: { position: 1, count: 50 },
      volume: 80,
      muted: false,
    })
  })

  it('knows the list episode Kodi went on to by itself, though Kodi names it by the debrid address it plays', async () => {
    // Once Kodi moves down the queue alone, it gives the address the add-on resolved to, not the queued one: on the TV
    // on 8 December 2026, episode 20 of Dragon Ball Z lost its list that way after 19 ended.
    const resolved = { file: 'https://c1.debrid.test/dl?file=5h4r', label: '', title: '' }
    const { fetch } = mockFetch([kodi(resolved, PLAYING, '', ['plugin://plugin.video.dante/?play=dbz&n=11', 'plugin://plugin.video.dante/?play=dbz&n=12'])])
    const base = await serve(fetch, { config: setup() })

    const body = (await (await globalThis.fetch(`${base}/kodi/now?target=haier`, { headers: AUTH })).json()) as Record<string, unknown>

    expect(body).toMatchObject({ list: { id: 'dbz', n: 11 }, title: 'El camino de la serpiente', season: 1, episode: 11 })
  })

  it('shows the phone the skip button the TV shows (intro, recap, next episode), and nothing when there is none', async () => {
    const episode = { file: 'plugin://plugin.video.dante/?play=dbz&n=11', title: '' }
    const offering = mockFetch([kodi(episode, PLAYING, 'Saltar intro')])
    const plain = mockFetch([kodi(episode)])

    const shown = (await (await globalThis.fetch(`${await serve(offering.fetch, { config: setup() })}/kodi/now?target=haier`, { headers: AUTH })).json()) as Record<string, unknown>
    const none = (await (await globalThis.fetch(`${await serve(plain.fetch, { config: setup() })}/kodi/now?target=haier`, { headers: AUTH })).json()) as Record<string, unknown>

    expect(shown.skip).toBe('Saltar intro')
    expect(none.skip).toBeUndefined()
    expect('skip' in none).toBe(false)
  })

  it('names a film the way Kodi has it, and says when nothing plays', async () => {
    const film = mockFetch([kodi({ file: 'plugin://plugin.video.dante/?magnet=100&title=Dune', label: 'Dune: Parte dos', title: 'Dune: Parte dos', type: 'movie', season: -1, episode: -1, art: {} }, { ...PLAYING, speed: 0, playlistid: -1, position: -1, subtitleenabled: true })])
    const idle = mockFetch([kodi(undefined)])

    const playing = (await (await globalThis.fetch(`${await serve(film.fetch, { config: setup() })}/kodi/now?target=haier`, { headers: AUTH })).json()) as Record<string, unknown>
    const nothing = await (await globalThis.fetch(`${await serve(idle.fetch, { config: setup() })}/kodi/now?target=haier`, { headers: AUTH })).json()

    expect(playing).toMatchObject({ playing: true, paused: true, title: 'Dune: Parte dos', subtitleIndex: 0, queue: null })
    expect(playing.show).toBeUndefined()
    expect(playing.list).toBeUndefined()
    expect(nothing).toEqual({ playing: false, volume: 80, muted: false })
  })

  it('shows what it sent with the episode\'s picture from TMDB when Kodi has none, and not for something else', async () => {
    const H = 'e'.repeat(40)
    const tmdb = [
      ['POST', /\/v4\/magnet\/upload/, () => ({ json: { status: 'success', data: { magnets: [{ id: 100, hash: H, ready: true }] } } })],
      ['GET', /\/3\/find\/tt33043892\?/, () => ({ json: { movie_results: [], tv_results: [{ id: 259909 }] } })],
      ['GET', /\/3\/tv\/259909\?/, () => ({
        json: { id: 259909, name: 'Dexter', backdrop_path: '/fan.jpg', poster_path: '/p.jpg', genres: [], 'season/2': { episodes: [{ episode_number: 6, name: 'Ataque', still_path: '/s6.jpg' }] } },
      })],
    ] as const
    const playing = (episode: number) => kodi({ file: 'https://dl.test/dexter.mkv', title: `Dexter · 2x0${episode}`, showtitle: 'Dexter', season: 2, episode, type: 'episode', art: { icon: 'image://DefaultFolder.png/' } })
    const run = async (episode: number) => {
      const { fetch } = mockFetch([playing(episode), ...tmdb])
      const base = await serve(fetch, { config: `${setup()}\n[catalog]\ntmdb = "TMDBKEY"\n` })
      await globalThis.fetch(`${base}/kodi/cast?target=haier&hash=${H}&type=series&imdb=tt33043892&title=Dexter&season=2&episode=6`, { method: 'POST', headers: AUTH })
      return (await (await globalThis.fetch(`${base}/kodi/now?target=haier`, { headers: AUTH })).json()) as Record<string, unknown>
    }

    const same = await run(6)
    const other = await run(7)

    expect(same).toMatchObject({ title: 'Dexter · 2x06', thumb: 'https://image.tmdb.org/t/p/w300/s6.jpg', fanart: 'https://image.tmdb.org/t/p/w1280/fan.jpg' })
    expect(other.thumb).toBeUndefined()
  })

  it('works the player, the tracks, the volume and the arrows', async () => {
    const { fetch, calls } = mockFetch([kodi({ file: 'plugin://plugin.video.dante/?play=dbz&n=11' })])
    const base = await serve(fetch, { config: setup() })
    const press = (q: string) => globalThis.fetch(`${base}/kodi/control?target=haier&${q}`, { method: 'POST', headers: AUTH })

    const statuses = []
    for (const q of ['do=playpause', 'do=seek&to=600', 'do=jump&by=-10', 'do=next', 'do=audio&index=1', 'do=subtitle&index=0', 'do=subtitle&index=off', 'do=volume&level=35', 'do=mute', 'do=key&name=up', 'do=key&name=select', 'do=key&name=back', 'do=skip', 'do=stop']) {
      statuses.push((await press(q)).status)
    }

    expect(statuses.every(s => s === 200)).toBe(true)
    expect(sent(calls)).toEqual([
      { method: 'Player.PlayPause', params: { playerid: 1 } },
      { method: 'Player.Seek', params: { playerid: 1, value: { time: { hours: 0, minutes: 10, seconds: 0, milliseconds: 0 } } } },
      { method: 'Player.Seek', params: { playerid: 1, value: { seconds: -10 } } },
      { method: 'Player.GoTo', params: { playerid: 1, to: 'next' } },
      { method: 'Player.SetAudioStream', params: { playerid: 1, stream: 1 } },
      { method: 'Player.SetSubtitle', params: { playerid: 1, subtitle: 0, enable: true } },
      { method: 'Player.SetSubtitle', params: { playerid: 1, subtitle: 'off' } },
      { method: 'Application.SetVolume', params: { volume: 35 } },
      { method: 'Application.SetMute', params: { mute: 'toggle' } },
      { method: 'Input.Up' },
      { method: 'Input.Select' },
      { method: 'Input.Back' },
      { method: 'JSONRPC.NotifyAll', params: { sender: 'dante', message: 'skip' } },
      { method: 'Player.Stop', params: { playerid: 1 } },
    ])
  })

  it('says nothing plays when a player button has no player, and refuses what it does not know or who has no key', async () => {
    const { fetch, calls } = mockFetch([kodi(undefined)])
    const base = await serve(fetch, { config: setup() })

    const idle = await globalThis.fetch(`${base}/kodi/control?target=haier&do=playpause`, { method: 'POST', headers: AUTH })
    const unknown = await globalThis.fetch(`${base}/kodi/control?target=haier&do=explode`, { method: 'POST', headers: AUTH })
    const badKey = await globalThis.fetch(`${base}/kodi/control?target=haier&do=key&name=sideways`, { method: 'POST', headers: AUTH })
    const stranger = await globalThis.fetch(`${base}/kodi/now?target=haier`)

    expect([idle.status, unknown.status, badKey.status, stranger.status]).toEqual([409, 400, 400, 401])
    expect(((await idle.json()) as { error: string }).error).toMatch(/Haier/)
    expect(sent(calls)).toEqual([])
  })
})

describe('what the person says of a recommendation', () => {
  const CONFIGURED = `${CONFIG}\n[kodi]\nremote_key = "REMOTEKEY"\n\n[trakt]\nclient_id = "CID"\n`
  const AUTH = { authorization: 'Bearer REMOTEKEY' }
  const NO_KEYCHAIN = async (ref: string | undefined) => (ref?.startsWith('keychain:') ? undefined : ref)
  const connected = (): TokenStore => ({
    read: async () => ({ access: 'ACCESS', refresh: 'REFRESH', expiresAt: Date.now() + 5 * 86_400_000 }),
    write: async () => {},
  })
  const title = (imdbId: string, type: string, name: string) => ({ imdbId, type, name, available: { versions: 3, castilian: true, fourK: false, ready: true } })
  function withFeed() {
    const dir = mkdtempSync(join(tmpdir(), 'dante-kodi-'))
    const shelves = [
      { id: 'movies-for-you', name: 'Películas para ti', about: 'x', feature: true, titles: [title('tt0137523', 'movie', 'El club de la lucha')] },
      { id: 'series-for-you', name: 'Series para ti', about: 'x', feature: true, titles: [title('tt9018736', 'series', 'Avatar: Los Siete Refugios'), title('tt0141842', 'series', 'Los Soprano')] },
    ]
    writeFileSync(join(dir, 'watchable.json'), JSON.stringify({ shelves, checkedAt: new Date().toISOString(), warnings: [], source: 'trakt', checks: {} }))
    return dir
  }
  const trakt = ['DELETE', /api\.trakt\.tv\/recommendations\/shows\/tt9018736$/, () => ({ status: 204 })] as const
  const sync = ['POST', /api\.trakt\.tv\/sync\/(history|ratings|watchlist)$/, () => ({ status: 201, json: {} })] as const

  it('hides one that is not for the person on Trakt, takes it off the shelves at once, and remembers it', async () => {
    const dir = withFeed()
    const { fetch, calls } = mockFetch([trakt, sync])
    const base = await serve(fetch, { config: CONFIGURED, resolve: NO_KEYCHAIN, traktStore: connected(), dir })

    const res = await globalThis.fetch(`${base}/kodi/opinion?say=not-for-me&type=series&imdb=tt9018736`, { method: 'POST', headers: AUTH })
    const feed = (await (await globalThis.fetch(`${base}/kodi/watchable`)).json()) as { shelves: Array<{ titles: Array<{ imdbId: string }> }> }

    expect(res.status).toBe(200)
    expect(calls.map(c => [c.method, new URL(c.url).pathname])).toEqual([['DELETE', '/recommendations/shows/tt9018736']])
    expect(feed.shelves.flatMap(s => s.titles.map(t => t.imdbId))).toEqual(['tt0137523', 'tt0141842'])
    const taste = JSON.parse(readFileSync(join(dir, 'taste.json'), 'utf8')) as { opinions: Array<Record<string, unknown>> }
    expect(taste.opinions).toEqual([expect.objectContaining({ say: 'not-for-me', type: 'series', imdb: 'tt9018736', name: 'Avatar: Los Siete Refugios' })])
  })

  it('marks one seen with how it was liked, and keeps one wanted on the shelves', async () => {
    const dir = withFeed()
    const { fetch, calls } = mockFetch([trakt, sync])
    const base = await serve(fetch, { config: CONFIGURED, resolve: NO_KEYCHAIN, traktStore: connected(), dir })

    await globalThis.fetch(`${base}/kodi/opinion?say=seen&liked=false&type=movie&imdb=tt0137523`, { method: 'POST', headers: AUTH })
    await globalThis.fetch(`${base}/kodi/opinion?say=want&type=series&imdb=tt0141842`, { method: 'POST', headers: AUTH })
    const feed = (await (await globalThis.fetch(`${base}/kodi/watchable`)).json()) as { shelves: Array<{ titles: Array<{ imdbId: string }> }> }

    expect(calls.map(c => new URL(c.url).pathname)).toEqual(['/sync/history', '/sync/ratings', '/sync/watchlist'])
    expect(JSON.parse(calls[1]!.body)).toEqual({ movies: [{ ids: { imdb: 'tt0137523' }, rating: 3 }] })
    expect(feed.shelves.flatMap(s => s.titles.map(t => t.imdbId))).toEqual(['tt9018736', 'tt0141842'])
  })

  it('marks one seen without a rating when the person gave none, and remembers it unrated', async () => {
    const dir = withFeed()
    const { fetch, calls } = mockFetch([trakt, sync])
    const base = await serve(fetch, { config: CONFIGURED, resolve: NO_KEYCHAIN, traktStore: connected(), dir })

    const res = await globalThis.fetch(`${base}/kodi/opinion?say=seen&type=movie&imdb=tt0137523`, { method: 'POST', headers: AUTH })

    expect(res.status).toBe(200)
    expect(calls.map(c => new URL(c.url).pathname)).toEqual(['/sync/history'])
    const taste = JSON.parse(readFileSync(join(dir, 'taste.json'), 'utf8')) as { opinions: Array<Record<string, unknown>> }
    expect(taste.opinions).toEqual([expect.objectContaining({ say: 'seen', imdb: 'tt0137523' })])
    expect(taste.opinions[0]).not.toHaveProperty('liked')
  })

  it('refuses what it does not understand, anyone without the remote key, and says when Trakt is not connected', async () => {
    const { fetch, calls } = mockFetch([trakt, sync])
    const base = await serve(fetch, { config: CONFIGURED, resolve: NO_KEYCHAIN, traktStore: connected(), dir: withFeed() })
    const notConnected = await serve(fetch, { config: CONFIGURED, resolve: NO_KEYCHAIN, traktStore: { read: async () => undefined, write: async () => {} }, dir: withFeed() })
    const post = (b: string, q: string, headers: Record<string, string> = AUTH) => globalThis.fetch(`${b}/kodi/opinion?${q}`, { method: 'POST', headers }).then(r => r.status)

    expect(await post(base, 'say=love&type=movie&imdb=tt0137523')).toBe(400)
    expect(await post(base, 'say=seen&liked=maybe&type=movie&imdb=tt0137523')).toBe(400)
    expect(await post(base, 'say=want&type=movie&imdb=matrix')).toBe(400)
    expect(await post(base, 'say=want&type=movie&imdb=tt0137523', {})).toBe(401)
    expect(await post(notConnected, 'say=want&type=movie&imdb=tt0137523')).toBe(409)
    expect(calls).toHaveLength(0)
  })
})

describe('the TV telling Trakt what is watched', () => {
  const TRAKT = `${CONFIG}\n[trakt]\nclient_id = "CID"\n`
  const NO_KEYCHAIN = async (ref: string | undefined) => (ref?.startsWith('keychain:') ? undefined : ref)
  const connected = (): TokenStore => ({
    read: async () => ({ access: 'ACCESS', refresh: 'REFRESH', expiresAt: Date.now() + 5 * 86_400_000 }),
    write: async () => {},
  })
  const scrobbles = ['POST', /api\.trakt\.tv\/scrobble\/(start|pause|stop)$/, () => ({ status: 201, json: { action: 'scrobble', progress: 95.2 } })] as const

  it('passes a stopped episode on to Trakt by its series and numbers', async () => {
    const { fetch, calls } = mockFetch([scrobbles])
    const base = await serve(fetch, { config: TRAKT, resolve: NO_KEYCHAIN, traktStore: connected() })

    const res = await globalThis.fetch(`${base}/kodi/scrobble?action=stop&progress=95.2&type=series&imdb=tt0903747&tmdb=1396&season=5&episode=14`, { method: 'POST' })

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ action: 'scrobble' })
    expect(calls[0]!.url).toMatch(/\/scrobble\/stop$/)
    expect(JSON.parse(calls[0]!.body)).toEqual({ show: { ids: { imdb: 'tt0903747', tmdb: 1396 } }, episode: { season: 5, number: 14 }, progress: 95.2 })
  })

  it('has the phone\'s shelves looked at again once something stops', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'dante-kodi-'))
    writeFileSync(join(dir, 'watchable.json'), JSON.stringify({ shelves: [], checkedAt: new Date().toISOString(), warnings: [], source: 'trakt', checks: {} }))
    const { fetch } = mockFetch([scrobbles])
    const base = await serve(fetch, { config: TRAKT, resolve: NO_KEYCHAIN, traktStore: connected(), dir })
    const feed = async () => ((await (await globalThis.fetch(`${base}/kodi/watchable`)).json()) as { building: unknown }).building

    const before = await feed()
    await globalThis.fetch(`${base}/kodi/scrobble?action=stop&progress=99&type=movie&imdb=tt0133093`, { method: 'POST' })
    const after = await feed()

    expect(before).toBeNull()
    expect(after).not.toBeNull()
  })

  it('refuses a scrobble that does not say what or how far', async () => {
    const { fetch, calls } = mockFetch([scrobbles])
    const base = await serve(fetch, { config: TRAKT, resolve: NO_KEYCHAIN, traktStore: connected() })
    const post = (q: string) => globalThis.fetch(`${base}/kodi/scrobble?${q}`, { method: 'POST' }).then(r => r.status)

    expect(await post('action=watch&progress=10&type=movie&imdb=tt0133093')).toBe(400)
    expect(await post('action=start&progress=10&type=movie')).toBe(400)
    expect(await post('action=start&progress=101&type=movie&imdb=tt0133093')).toBe(400)
    expect(await post('action=start&progress=10&type=series&imdb=tt0903747')).toBe(400)
    expect(await globalThis.fetch(`${base}/kodi/scrobble?action=start&progress=10&type=movie&imdb=tt0133093`).then(r => r.status)).toBe(405)
    expect(calls).toHaveLength(0)
  })

  it('says Trakt is not connected, and how to connect it', async () => {
    const base = await serve(mockFetch([]).fetch, { config: CONFIG, resolve: NO_KEYCHAIN })

    const res = await globalThis.fetch(`${base}/kodi/scrobble?action=start&progress=1&type=movie&imdb=tt0133093`, { method: 'POST' })

    expect(res.status).toBe(409)
    expect(((await res.json()) as { error: string }).error).toMatch(/dante trakt/)
  })
})
