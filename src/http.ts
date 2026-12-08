/** Small fetch helpers: timeouts, JSON, and errors that never carry secrets. */
import { promises as dns } from 'node:dns'
import { request as httpRequest } from 'node:http'
import { request as httpsRequest } from 'node:https'
import { isIP } from 'node:net'
import { Readable } from 'node:stream'

export class HttpError extends Error {
  constructor(
    message: string,
    readonly status?: number,
    readonly code?: string,
  ) {
    super(message)
    this.name = 'HttpError'
  }
}

export type Fetch = typeof fetch

const DEFAULT_TIMEOUT_MS = 20_000

/** A URL safe to show: host and path only, never query strings or long path tokens. */
export function redactUrl(url: string): string {
  try {
    const u = new URL(url)
    const path = u.pathname
      .split('/')
      .map(part => (part.length >= 16 ? '…' : part))
      .join('/')
    return `${u.protocol}//${u.host}${path}`
  } catch {
    return '(invalid URL)'
  }
}

export interface RequestOptions {
  method?: string
  headers?: Record<string, string>
  body?: BodyInit
  timeoutMs?: number
  fetchImpl?: Fetch
  /** Who reaches a host the Mac's resolver sends to a dead address. On by default with the real fetch; false turns it off. */
  bypass?: DnsBypass | false
}

/** What a request sends, without where. */
export interface FetchInit {
  method: string
  headers: Record<string, string>
  body?: BodyInit
  signal?: AbortSignal
}

export async function request(url: string, opts: RequestOptions = {}): Promise<Response> {
  const fetchImpl = opts.fetchImpl ?? fetch
  const bypass = opts.bypass === undefined ? (opts.fetchImpl ? undefined : defaultBypass) : opts.bypass || undefined
  const init: FetchInit = {
    method: opts.method ?? 'GET',
    headers: { 'user-agent': 'dante (+https://github.com/4TheDoctor/dante)', ...opts.headers },
    body: opts.body,
  }
  const timeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS
  const host = hostOf(url)
  const pinned = bypass && host ? bypass.pinned(host) : undefined
  try {
    return pinned ? await bypass!.attempt(pinned, url, init, timeoutMs) : await withTimeout(timeoutMs, signal => fetchImpl(url, { ...init, signal }))
  } catch (err) {
    if (pinned) bypass!.forget(host!)
    // It did not connect (no HTTP answer at all): the Mac's resolver may be sending it somewhere dead.
    const retried = bypass && !pinned ? await bypass.retry(url, init, timeoutMs) : undefined
    if (retried) return retried
    const reason = (err as Error).name === 'AbortError' ? 'timed out' : (err as Error).message
    throw new HttpError(`${redactUrl(url)}: ${reason}`)
  }
}

async function withTimeout<T>(ms: number, run: (signal: AbortSignal) => Promise<T>): Promise<T> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), ms)
  try {
    return await run(controller.signal)
  } finally {
    clearTimeout(timer)
  }
}

function hostOf(url: string): string | undefined {
  try {
    return new URL(url).hostname
  } catch {
    return undefined
  }
}

/** How long an address found past the Mac's resolver is used before trying the resolver again. */
const PIN_MS = 3600_000

export interface BypassDeps {
  /** What the Mac's resolver answers: /etc/hosts and whatever it has kept. */
  systemLookup: (host: string) => Promise<string[]>
  /** What the DNS servers answer when asked directly. */
  lookup: (host: string) => Promise<string[]>
  /** A request to this address for the URL's host. */
  fetchAt: (address: string, url: string, init: FetchInit) => Promise<Response>
  now: () => number
}

/**
 * The Mac's resolver can keep sending a host to an address that no longer answers (an old /etc/hosts line it
 * still serves, or a block on some of Cloudflare's addresses). When a request gets no answer at all, public DNS
 * servers are asked directly, and an address they give that answers is used for that host for an hour.
 */
export class DnsBypass {
  private readonly pins = new Map<string, { address: string; until: number }>()

  constructor(private readonly deps: BypassDeps = SYSTEM_DEPS) {}

  /** The address to use instead of the resolver's, while it is remembered. */
  pinned(host: string): string | undefined {
    const pin = this.pins.get(host)
    if (pin && pin.until > this.deps.now()) return pin.address
    this.pins.delete(host)
    return undefined
  }

  forget(host: string): void {
    this.pins.delete(host)
  }

  attempt(address: string, url: string, init: FetchInit, timeoutMs: number): Promise<Response> {
    return withTimeout(timeoutMs, signal => this.deps.fetchAt(address, url, { ...init, signal }))
  }

  /** The addresses the DNS servers give and the resolver does not, until one answers; undefined when none does. */
  async retry(url: string, init: FetchInit, timeoutMs: number): Promise<Response | undefined> {
    const host = hostOf(url)
    if (!host || isIP(host) || host === 'localhost' || host.endsWith('.local')) return undefined
    const [system, servers] = await Promise.all([this.deps.systemLookup(host).catch((): string[] => []), this.deps.lookup(host).catch((): string[] => [])])
    for (const address of servers.filter(a => !system.includes(a)).slice(0, 3)) {
      try {
        const res = await this.attempt(address, url, init, timeoutMs)
        this.pins.set(host, { address, until: this.deps.now() + PIN_MS })
        return res
      } catch {
        // The next one.
      }
    }
    return undefined
  }
}

/** Public DNS servers asked when the Mac's answer does not connect: the Mac's own servers can give the same dead address. */
const PUBLIC_DNS = ['1.1.1.1', '8.8.8.8', '9.9.9.9']

/** Every address the public servers give for a host, the first server's first; only the host's name goes out. */
async function publicLookup(host: string): Promise<string[]> {
  const answers = await Promise.all(
    PUBLIC_DNS.map(server => {
      const resolver = new dns.Resolver({ timeout: 3000, tries: 1 })
      resolver.setServers([server])
      return resolver.resolve4(host).catch((): string[] => [])
    }),
  )
  return [...new Set(answers.flat())]
}

const SYSTEM_DEPS: BypassDeps = {
  systemLookup: async host => (await dns.lookup(host, { all: true, family: 4 })).map(a => a.address),
  lookup: publicLookup,
  fetchAt: (address, url, init) => fetchAt(address, url, init),
  now: () => Date.now(),
}

const defaultBypass = new DnsBypass()

/** A request to `url` that connects to `address`, whatever the resolver says; TLS still checks the URL's host. */
export function fetchAt(address: string, url: string, init: Partial<FetchInit> = {}): Promise<Response> {
  const target = new URL(url)
  const headers: Record<string, string> = { ...init.headers }
  const has = (name: string) => Object.keys(headers).some(k => k.toLowerCase() === name)
  let body: string | undefined
  if (init.body instanceof URLSearchParams) {
    body = init.body.toString()
    if (!has('content-type')) headers['content-type'] = 'application/x-www-form-urlencoded;charset=UTF-8'
  } else if (init.body !== undefined && init.body !== null) {
    body = String(init.body)
    if (!has('content-type')) headers['content-type'] = 'text/plain;charset=UTF-8'
  }
  if (body !== undefined) headers['content-length'] = String(Buffer.byteLength(body))
  const send = target.protocol === 'http:' ? httpRequest : httpsRequest
  return new Promise((resolve, reject) => {
    const req = send(
      target,
      {
        method: init.method ?? 'GET',
        headers,
        signal: init.signal,
        lookup: (_host, options, done) => {
          const callback = done as unknown as (err: Error | null, address: string | Array<{ address: string; family: number }>, family?: number) => void
          if ((options as { all?: boolean }).all) callback(null, [{ address, family: isIP(address) || 4 }])
          else callback(null, address, isIP(address) || 4)
        },
      },
      res => {
        const out = new Headers()
        for (const [name, value] of Object.entries(res.headers)) {
          if (value !== undefined) out.set(name, Array.isArray(value) ? value.join(', ') : value)
        }
        const status = res.statusCode ?? 502
        const empty = status === 204 || status === 304 || init.method === 'HEAD'
        if (empty) res.resume()
        resolve(new Response(empty ? null : (Readable.toWeb(res) as ReadableStream), { status, headers: out }))
      },
    )
    req.on('error', reject)
    req.end(body)
  })
}

export async function getJson<T>(url: string, opts: RequestOptions = {}): Promise<T> {
  const res = await request(url, opts)
  const text = await res.text()
  if (!res.ok && !text.trim().startsWith('{')) {
    throw new HttpError(`${redactUrl(url)}: HTTP ${res.status}`, res.status)
  }
  try {
    return JSON.parse(text) as T
  } catch {
    throw new HttpError(`${redactUrl(url)}: HTTP ${res.status}, not JSON`, res.status)
  }
}

export function form(fields: Record<string, string | string[] | number | undefined>): URLSearchParams {
  const body = new URLSearchParams()
  for (const [key, value] of Object.entries(fields)) {
    if (value === undefined) continue
    if (Array.isArray(value)) value.forEach(v => body.append(key, v))
    else body.append(key, String(value))
  }
  return body
}

/**
 * Follow redirects by hand and return the last URL. Engine playback links (Comet, AIOStreams)
 * carry the user's config, debrid key included, in their path; the debrid CDN link they redirect
 * to does not, so that is the one worth showing or handing to a player.
 */
export async function resolveFinalUrl(url: string, fetchImpl: Fetch = fetch, hops = 5): Promise<{ url: string; resolved: boolean }> {
  let current = url
  for (let i = 0; i < hops; i++) {
    let res: Response
    try {
      res = await fetchImpl(current, { method: 'GET', redirect: 'manual', headers: { range: 'bytes=0-0' } })
    } catch {
      return { url: current, resolved: current !== url }
    }
    const location = res.headers.get('location')
    await res.body?.cancel().catch(() => {})
    if (res.status >= 300 && res.status < 400 && location) {
      current = new URL(location, current).toString()
      continue
    }
    return { url: current, resolved: current !== url }
  }
  return { url: current, resolved: current !== url }
}

const UNITS: Record<string, number> = { KB: 1024, MB: 1024 ** 2, GB: 1024 ** 3, TB: 1024 ** 4 }

/** "5.5 GB" -> bytes. */
export function parseSize(text: string): number | undefined {
  const m = /(\d+(?:[.,]\d+)?)\s*(KB|MB|GB|TB)/i.exec(text)
  if (!m) return undefined
  return Math.round(Number(m[1]!.replace(',', '.')) * UNITS[m[2]!.toUpperCase()]!)
}

export function formatSize(bytes: number | undefined): string {
  if (bytes === undefined) return '?'
  if (bytes >= 1024 ** 3) return `${(bytes / 1024 ** 3).toFixed(1)} GB`
  return `${Math.round(bytes / 1024 ** 2)} MB`
}
