import { execFileSync } from 'node:child_process'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { ffprobe, languagesOf, tracksOf } from '../src/probe.js'

const hasFfmpeg = (() => {
  try {
    execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' })
    return true
  } catch {
    return false
  }
})()

describe('the languages a file\'s audio tracks say', () => {
  it('reads the language each track is tagged with', () => {
    expect(languagesOf([{ language: 'pol', title: 'Lektor' }, { language: 'eng' }])).toEqual(['pol', 'eng'])
  })

  it('tells Castilian from Latin American Spanish by the track\'s name', () => {
    expect(languagesOf([{ language: 'spa', title: 'Español Latino' }, { language: 'spa', title: 'Castellano' }])).toEqual(['lat', 'spa'])
    expect(languagesOf([{ language: 'spa', title: 'Spanish (Latin America)' }])).toEqual(['lat'])
    expect(languagesOf([{ language: 'es', title: 'Español (España)' }])).toEqual(['spa'])
  })

  it('reads the name when the tag says nothing', () => {
    expect(languagesOf([{ language: 'und', title: 'Castellano 5.1' }, { title: 'Polski' }])).toEqual(['spa', 'pol'])
    expect(languagesOf([{}, { language: 'und' }])).toEqual([])
  })

  it('reads ffprobe\'s answer', () => {
    const json = '{"streams":[{"index":1,"tags":{"language":"pol","title":"Lektor PL"}},{"index":2,"tags":{"language":"eng"}},{"index":3}]}'
    expect(tracksOf(json)).toEqual([{ language: 'pol', title: 'Lektor PL' }, { language: 'eng' }, {}])
  })

  it.skipIf(!hasFfmpeg)('asks ffprobe for the audio tracks of a real file', async () => {
    const file = join(mkdtempSync(join(tmpdir(), 'dante-probe-')), 'two-tracks.mkv')
    execFileSync('ffmpeg', [
      '-v', 'error',
      '-f', 'lavfi', '-i', 'anullsrc=r=8000:cl=mono',
      '-f', 'lavfi', '-i', 'anullsrc=r=8000:cl=mono',
      '-t', '1', '-map', '0', '-map', '1', '-c:a', 'pcm_s16le',
      '-metadata:s:a:0', 'language=pol', '-metadata:s:a:0', 'title=Lektor',
      '-metadata:s:a:1', 'language=spa', '-metadata:s:a:1', 'title=Castellano',
      file,
    ])

    const tracks = await ffprobe(file)

    expect(tracks).toEqual([{ language: 'pol', title: 'Lektor' }, { language: 'spa', title: 'Castellano' }])
    expect(languagesOf(tracks)).toEqual(['pol', 'spa'])
  })
})
