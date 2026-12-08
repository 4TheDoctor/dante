import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import type { MediaType } from './types.js'

/**
 * What the person said of the titles they were offered, kept on this computer next to Dante's state. Trakt hears
 * it too, but Trakt only filters its own recommendations: this keeps a "not for me" off every shelf (the new
 * releases come from TMDB), and it is what Dante will learn the person's taste from.
 */
export type Say = 'not-for-me' | 'seen' | 'want'

export interface Said {
  say: Say
  /** For a title already seen: whether it was liked. */
  liked?: boolean
  type: MediaType
  imdb: string
  name?: string
  at: string
}

export class Taste {
  private said?: Said[]

  constructor(
    private readonly path: string,
    private readonly now: () => Date = () => new Date(),
  ) {}

  record(said: Omit<Said, 'at'>): void {
    const all = this.read().filter(s => s.imdb !== said.imdb)
    all.push({ ...said, at: this.now().toISOString() })
    this.said = all
    this.save()
  }

  /** IMDb ids the person said are not for them. */
  notForMe(): Set<string> {
    return new Set(this.read().filter(s => s.say === 'not-for-me').map(s => s.imdb))
  }

  private read(): Said[] {
    if (!this.said) {
      try {
        this.said = (JSON.parse(readFileSync(this.path, 'utf8')) as { opinions?: Said[] }).opinions ?? []
      } catch {
        this.said = []
      }
    }
    return this.said
  }

  private save(): void {
    try {
      mkdirSync(dirname(this.path), { recursive: true })
      writeFileSync(`${this.path}.tmp`, `${JSON.stringify({ opinions: this.said }, null, 1)}\n`)
      renameSync(`${this.path}.tmp`, this.path)
    } catch {
      // Kept in memory until the next start.
    }
  }
}
