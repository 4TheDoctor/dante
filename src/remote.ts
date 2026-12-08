import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import type { KodiTarget } from './config.js'
import { request, type Fetch } from './http.js'

/**
 * The remote: the iPhone app that searches through Dante and sends what you pick to a TV. Dante on
 * this computer does the work; the phone only shows the lists and says which TV.
 */

/** A new remote key: 32 random bytes, in characters that paste cleanly into a phone. */
export function newRemoteKey(): string {
  return randomBytes(32).toString('base64url')
}

/** Whether a request carries the remote key. Compares digests, so the time it takes says nothing about the key. */
export function authorized(header: string | undefined, key: string): boolean {
  const sent = /^Bearer (.+)$/.exec(header ?? '')?.[1] ?? ''
  const digest = (s: string) => createHash('sha256').update(s).digest()
  return timingSafeEqual(digest(sent), digest(key))
}

/** Calls one JSON-RPC method on a TV's Kodi. Throws when it does not answer or answers with an error. */
export async function kodiCall(
  target: KodiTarget,
  method: string,
  params?: unknown,
  opts: { timeoutMs?: number; fetchImpl?: Fetch } = {},
): Promise<unknown> {
  const res = await request(new URL('/jsonrpc', target.url).toString(), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    ...opts,
  })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  const body = (await res.json()) as { result?: unknown; error?: { message?: string } }
  if (body.error) throw new Error(body.error.message ?? 'JSON-RPC error')
  return body.result
}

/** What the add-on reads to file and play a Pedido, besides the magnet; `resume` is the percent to start at. */
const MEDIA_PARAMS = ['type', 'imdb', 'tmdb', 'title', 'year', 'season', 'episode', 'resume'] as const

/**
 * The add-on URL that plays an AllDebrid magnet on the TV the way a Pedido plays: it picks the file
 * (the episode's, in a season pack), the castellano track and the subtitles.
 */
export function addonUrl(magnet: string, query: URLSearchParams): string {
  const params = new URLSearchParams({ magnet })
  for (const key of MEDIA_PARAMS) {
    const value = query.get(key)
    if (value) params.set(key, value)
  }
  return `plugin://plugin.video.dante/?${params}`
}
