import { describe, expect, it } from 'vitest'
import { parseConfig, toPreferences } from '../src/config.js'
import { rank } from '../src/rank.js'
import type { Candidate } from '../src/types.js'
import { arrange } from '../src/versions.js'

const PREFS = { ...toPreferences(parseConfig('')), languages: ['spa'], dubFallback: true }

let n = 0
const c = (name: string, cached: boolean | 'unchecked' = true): Candidate => ({
  id: `t:${++n}`,
  engine: 'torrentio',
  name,
  infoHash: String(n).padStart(40, '0'),
  languages: [],
  multiAudio: false,
  cache: cached === 'unchecked' ? {} : { alldebrid: cached },
})

const names = (list: ReturnType<typeof arrange>) => list.map(x => [x.group, x.r.candidate.name])

describe('the order of the versions on the phone and the TV', () => {
  // Dexter: Resurrection 2x06, as the engines answered it (names shortened).
  const DEXTER = [
    c('Dexter.Resurrection.S02E06.MULTi.2160p.ATV.WEB-DL.DV.HDR.H.265.DDP5.1.Atmos-K83.mkv'),
    c('Dexter Resurrection [4k 2160p][Cap.206] Castellano.mkv'),
    c('Dexter Resurrection S02E06 Panic Attack 2160p ATV WEB-DL DDP5 1 Atmos DV HDR H 265-FLUX'),
    c('Dexter.Resurrection.S02E06.2160p.ATVP.WEB-DL.DV.HDR10+[Ben The Men].mp4'),
    c('Dexter.Resurrection.S02E06.ITA.ENG.2160p.ATV.WEB-DL.DDP5.1.DV.HDR.H.265-MeM.GP.mkv'),
    c('Dexter Resurreccion [HDTV 1080p][Cap.206] Castellano.mkv'),
    c('Dexter.Resurrection.S02E06.MULTi.1080p.AMZN.WEB-DL.DDP5.1.Atmos.H.264-KPFR.mkv'),
  ]

  it('shows the best ones whose language is not known first, as the ceiling, then every Castilian one together', () => {
    const list = arrange(rank(DEXTER, PREFS))

    expect(names(list).slice(0, 4)).toEqual([
      ['ceiling', 'Dexter.Resurrection.S02E06.MULTi.2160p.ATV.WEB-DL.DV.HDR.H.265.DDP5.1.Atmos-K83.mkv'],
      ['ceiling', 'Dexter Resurrection S02E06 Panic Attack 2160p ATV WEB-DL DDP5 1 Atmos DV HDR H 265-FLUX'],
      ['castilian', 'Dexter Resurrection [4k 2160p][Cap.206] Castellano.mkv'],
      ['castilian', 'Dexter Resurreccion [HDTV 1080p][Cap.206] Castellano.mkv'],
    ])
    expect(list.slice(4).every(x => x.group === 'rest')).toBe(true)
    expect(list).toHaveLength(DEXTER.length)
  })

  it('puts nothing above the Castilian ones when none beats them', () => {
    const list = arrange(rank([c('Film.2026.1080p.WEB-DL.MULTi-X.mkv'), c('Film.2026.2160p.WEB-DL.DV.Castellano-Y.mkv')], PREFS))

    expect(list.map(x => x.group)).toEqual(['castilian', 'rest'])
  })

  it('keeps one plain list when nothing is in Castilian, those ready at once first', () => {
    const list = arrange(rank([c('Film.2026.2160p.WEB-DL.DV-A.mkv', false), c('Film.2026.1080p.WEB-DL-B.mkv', true)], PREFS))

    expect(names(list)).toEqual([
      ['rest', 'Film.2026.1080p.WEB-DL-B.mkv'],
      ['rest', 'Film.2026.2160p.WEB-DL.DV-A.mkv'],
    ])
  })

  it('within each group, those ready at once come first', () => {
    const list = arrange(rank([c('Film.2026.2160p.WEB-DL.DV.Castellano-A.mkv', 'unchecked'), c('Film.2026.1080p.WEB-DL.Castellano-B.mkv', true)], PREFS))

    expect(names(list)).toEqual([
      ['castilian', 'Film.2026.1080p.WEB-DL.Castellano-B.mkv'],
      ['castilian', 'Film.2026.2160p.WEB-DL.DV.Castellano-A.mkv'],
    ])
  })
})
