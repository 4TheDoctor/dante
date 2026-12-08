import { createServer, type IncomingMessage } from 'node:http'
import type { AddressInfo } from 'node:net'
import { describe, expect, it } from 'vitest'
import { DnsBypass, fetchAt, getJson, HttpError, type Fetch } from '../src/http.js'

const NOW = 1_800_000_000_000

/** A fetch that never connects, as when the Mac's resolver sends a host to a dead address. */
const deadFetch = (calls: string[] = []): Fetch =>
  (async (url: string | URL | Request) => {
    calls.push(String(url))
    throw new TypeError('fetch failed')
  }) as Fetch

function bypass({ system = ['172.67.0.1'], servers = ['188.114.96.5', '188.114.97.5'], answer = (address: string) => (address === '188.114.96.5' ? { streams: [1] } : undefined) } = {}) {
  const asked: string[] = []
  let now = NOW
  const b = new DnsBypass({
    systemLookup: async () => system,
    lookup: async () => servers,
    fetchAt: async (address, url) => {
      asked.push(`${address} ${new URL(url).pathname}`)
      const body = answer(address)
      if (!body) throw new TypeError('connect ETIMEDOUT')
      return new Response(JSON.stringify(body), { status: 200 })
    },
    now: () => now,
  })
  return { b, asked, later: (ms: number) => (now += ms) }
}

describe('reaching a host the Mac\'s resolver sends to a dead address', () => {
  it('asks the DNS servers themselves, connects to an address they give, and keeps using it', async () => {
    const { b, asked } = bypass()
    const tried: string[] = []

    const first = await getJson<{ streams: number[] }>('https://torrentio.example/stream/movie/tt1.json', { fetchImpl: deadFetch(tried), bypass: b })
    const second = await getJson<{ streams: number[] }>('https://torrentio.example/stream/movie/tt2.json', { fetchImpl: deadFetch(tried), bypass: b })

    expect(first.streams).toEqual([1])
    expect(second.streams).toEqual([1])
    expect(tried).toEqual(['https://torrentio.example/stream/movie/tt1.json'])
    expect(asked).toEqual(['188.114.96.5 /stream/movie/tt1.json', '188.114.96.5 /stream/movie/tt2.json'])
  })

  it('tries the next address when the first one does not answer either', async () => {
    const { b, asked } = bypass({ answer: a => (a === '188.114.97.5' ? { streams: [2] } : undefined) })

    const body = await getJson<{ streams: number[] }>('https://torrentio.example/x.json', { fetchImpl: deadFetch(), bypass: b })

    expect(body.streams).toEqual([2])
    expect(asked.map(a => a.split(' ')[0])).toEqual(['188.114.96.5', '188.114.97.5'])
  })

  it('goes back to the Mac\'s resolver after an hour', async () => {
    const { b, later } = bypass()
    await getJson('https://torrentio.example/a.json', { fetchImpl: deadFetch(), bypass: b })
    later(61 * 60_000)
    const tried: string[] = []

    await getJson('https://torrentio.example/b.json', { fetchImpl: deadFetch(tried), bypass: b })

    expect(tried).toEqual(['https://torrentio.example/b.json'])
  })

  it('gives up with the first error when the DNS servers say the same as the Mac', async () => {
    const { b, asked } = bypass({ servers: ['172.67.0.1'] })

    await expect(getJson('https://torrentio.example/x.json', { fetchImpl: deadFetch(), bypass: b })).rejects.toThrow(HttpError)
    expect(asked).toEqual([])
  })

  it('leaves addresses on the home network alone', async () => {
    const { b, asked } = bypass()

    await expect(getJson('http://192.168.1.40:8080/jsonrpc', { fetchImpl: deadFetch(), bypass: b })).rejects.toThrow(/192\.168\.1\.40/)
    expect(asked).toEqual([])
  })

  it('does nothing for a host that answers with an HTTP error', async () => {
    const { b, asked } = bypass()
    const refusing = (async () => new Response('busy', { status: 429 })) as Fetch

    await expect(getJson('https://torrentio.example/x.json', { fetchImpl: refusing, bypass: b })).rejects.toThrow(/429/)
    expect(asked).toEqual([])
  })
})

describe('connecting to a chosen address', () => {
  it('sends the request with the host\'s name, the method, the headers and a form body', async () => {
    let seen: { host?: string; method?: string; type?: string; agent?: string; body: string } = { body: '' }
    const server = createServer((req: IncomingMessage, res) => {
      let body = ''
      req.on('data', d => (body += String(d)))
      req.on('end', () => {
        seen = { host: req.headers.host, method: req.method, type: req.headers['content-type'], agent: req.headers['user-agent'], body }
        res.writeHead(201, { 'content-type': 'application/json', 'x-several': ['a', 'b'] })
        res.end('{"ok":true}')
      })
    })
    await new Promise<void>(r => server.listen(0, '127.0.0.1', r))
    const port = (server.address() as AddressInfo).port

    try {
      const res = await fetchAt('127.0.0.1', `http://torrentio.example:${port}/magnet/upload?x=1`, {
        method: 'POST',
        headers: { 'user-agent': 'dante' },
        body: new URLSearchParams({ 'magnets[]': 'abc' }),
      })

      expect(res.status).toBe(201)
      expect(await res.json()).toEqual({ ok: true })
      expect(res.headers.get('x-several')).toBe('a, b')
      expect(seen).toEqual({
        host: `torrentio.example:${port}`,
        method: 'POST',
        type: 'application/x-www-form-urlencoded;charset=UTF-8',
        agent: 'dante',
        body: 'magnets%5B%5D=abc',
      })
    } finally {
      server.close()
    }
  })
})
