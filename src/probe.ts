import { execFile } from 'node:child_process'
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import { pickFile, type DebridFile } from './debrid/debrid.js'
import { normLanguage } from './languages.js'

/**
 * Listening to a file: when a release name does not say its audio languages ("MULTi", "DUAL", nothing), Dante opens
 * the file on AllDebrid and reads its audio tracks with ffprobe, as a person would in a player. Only the header is
 * read, a few megabytes. What a file says never changes, so it is kept on disk and never asked again.
 */

export interface AudioTrack {
  language?: string
  title?: string
}

export type Prober = (url: string) => Promise<AudioTrack[]>

/** Two-letter tags (ISO 639-1), which some files use, as Dante's codes. */
const TWO_LETTERS: Record<string, string> = {
  es: 'spa', en: 'eng', fr: 'fre', de: 'ger', it: 'ita', pt: 'por', pl: 'pol', ru: 'rus', uk: 'ukr', cs: 'cze', hu: 'hun',
  ro: 'rum', el: 'gre', tr: 'tur', ar: 'ara', he: 'heb', hi: 'hin', ja: 'jpn', ko: 'kor', zh: 'chi', th: 'tha', vi: 'vie',
  id: 'ind', nl: 'dut', da: 'dan', fi: 'fin', no: 'nor', nb: 'nor', sv: 'swe', ca: 'cat', eu: 'baq', gl: 'glg',
}

/** The other ISO 639-2 spellings, and words track names use. */
const OTHER: Record<string, string> = {
  ces: 'cze', ron: 'rum', ell: 'gre', zho: 'chi', eus: 'baq', fra: 'fre', deu: 'ger', nld: 'dut', nob: 'nor',
  polski: 'pol', lektor: 'pol', français: 'fre', francais: 'fre', castilian: 'spa', espanol: 'spa', deutsch: 'ger', italiano: 'ita',
}

const SAYS_NOTHING = new Set(['und', 'mul', 'zxx', 'mis', ''])
const LATIN = /latin|latam|am[eé]rica|m[eé]xic|(?<![\p{L}])lat(?![\p{L}])|419/iu

function code(word: string): string | undefined {
  const w = word.trim().toLowerCase()
  if (SAYS_NOTHING.has(w)) return undefined
  return normLanguage(w) ?? TWO_LETTERS[w] ?? OTHER[w]
}

/** A track's language: its tag, else the first language its name says; Spanish named as Latin American is `lat`. */
function trackLanguage(t: AudioTrack): string | undefined {
  const words = (t.title ?? '').split(/[^\p{L}\p{N}-]+/u).filter(Boolean)
  const found = (t.language ? code(t.language) : undefined) ?? words.map(code).find(Boolean)
  if (found === 'spa' && LATIN.test(t.title ?? '')) return 'lat'
  return found
}

/** The languages of a file's audio tracks, in their order, each once. */
export function languagesOf(tracks: AudioTrack[]): string[] {
  const out: string[] = []
  for (const t of tracks) {
    const l = trackLanguage(t)
    if (l && !out.includes(l)) out.push(l)
  }
  return out
}

/** The audio tracks in ffprobe's JSON answer. */
export function tracksOf(json: string): AudioTrack[] {
  const body = JSON.parse(json) as { streams?: Array<{ tags?: Record<string, string> }> }
  return (body.streams ?? []).map(s => {
    const tags = Object.fromEntries(Object.entries(s.tags ?? {}).map(([k, v]) => [k.toLowerCase(), v]))
    return { ...(tags.language ? { language: tags.language } : {}), ...(tags.title ? { title: tags.title } : {}) }
  })
}

/** Reads a file's audio tracks (a local path or an https link) with ffprobe. */
export const ffprobe: Prober = url =>
  new Promise((resolve, reject) => {
    const args = ['-v', 'error', '-probesize', '20000000', '-analyzeduration', '0', '-select_streams', 'a', '-show_entries', 'stream=index:stream_tags=language,title', '-of', 'json']
    // A link that stops answering would hold the list up: it gets 15 seconds.
    if (/^https?:/.test(url)) args.push('-rw_timeout', '15000000')
    execFile('ffprobe', [...args, url], { timeout: 30_000, maxBuffer: 4 * 1024 * 1024 }, (err, stdout) => {
      if (err) return reject(err)
      try {
        resolve(tracksOf(stdout))
      } catch (e) {
        reject(e)
      }
    })
  })

export interface Heard {
  languages: string[]
  tracks: AudioTrack[]
  at: string
}

/** The part of AllDebrid listening needs. */
export interface Listener {
  /** The hashes already on the account, which listening must not remove. */
  held(): Promise<Set<string>>
  add(hash: string): Promise<{ id: string; ready: boolean }>
  files(id: string): Promise<DebridFile[]>
  unlock(link: string): Promise<{ url: string }>
  remove(id: string): Promise<void>
}

export interface ToHear {
  /** Where its answer is kept: the torrent and the file. */
  key: string
  hash: string
  /** The file's name, to find it in the torrent. */
  name: string
}

export class Ears {
  private store?: Record<string, Heard>

  constructor(
    private readonly path: string,
    private readonly prober: Prober = ffprobe,
    private readonly now: () => Date = () => new Date(),
  ) {}

  heard(key: string): Heard | undefined {
    return this.read()[key]
  }

  /**
   * Opens each file on AllDebrid and reads its audio tracks, all at once, for at most `budgetMs`; what is not done
   * by then is kept when it ends. Magnets it adds are removed again. Answers how many files it read.
   */
  async listen(client: Listener, items: ToHear[], budgetMs: number): Promise<number> {
    if (!items.length) return 0
    let learned = 0
    const before = await client.held()
    const all = Promise.all(
      items.map(async item => {
        let added: string | undefined
        try {
          const transfer = await client.add(item.hash)
          if (!before.has(item.hash.toLowerCase())) added = transfer.id
          if (!transfer.ready) return
          const file = pickFile(await client.files(transfer.id), item.name)
          if (!file) return
          const tracks = await this.prober((await client.unlock(file.link)).url)
          this.read()[item.key] = { languages: languagesOf(tracks), tracks, at: this.now().toISOString() }
          this.save()
          learned++
        } catch {
          // Nothing learned about this one; the list keeps what its name says.
        } finally {
          if (added) await client.remove(added).catch(() => undefined)
        }
      }),
    )
    await Promise.race([all, new Promise(r => setTimeout(r, budgetMs))])
    return learned
  }

  private read(): Record<string, Heard> {
    if (!this.store) {
      try {
        this.store = JSON.parse(readFileSync(this.path, 'utf8')) as Record<string, Heard>
      } catch {
        this.store = {}
      }
    }
    return this.store
  }

  private save(): void {
    try {
      mkdirSync(dirname(this.path), { recursive: true })
      writeFileSync(`${this.path}.tmp`, `${JSON.stringify(this.store)}\n`)
      renameSync(`${this.path}.tmp`, this.path)
    } catch {
      // Kept in memory until the next start.
    }
  }
}
