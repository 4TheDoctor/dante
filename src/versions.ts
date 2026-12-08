import type { HdrFormat, Ranked, Resolution } from './types.js'

/**
 * How the phone and the TV list the versions of a film or episode. Dante's ranking puts the picture first, so
 * Castilian versions end up scattered among better ones in other languages. The list keeps them together instead:
 *
 * - `ceiling`: at most two versions whose language nobody stated, when their picture beats the best Castilian one,
 *   so the best picture that exists is still in view (and they may well have Castilian inside);
 * - `castilian`: every version in Castilian;
 * - `rest`: everything else, in the ranking's order.
 *
 * Within each group, the ones AllDebrid has ready come first. Without any Castilian version it is one plain list.
 */
export type VersionGroup = 'ceiling' | 'castilian' | 'rest'

export const CEILING_MAX = 2

const RESOLUTION_ORDER: Resolution[] = ['2160p', '1440p', '1080p', '720p', '576p', '480p']
const HDR_ORDER: HdrFormat[] = ['DV', 'HDR10+', 'HDR10', 'HDR', 'HLG']

/** Lower is better: the resolution's place, then the best HDR format's place (none last). */
function picture(r: Ranked): [number, number] {
  const res = r.info.resolution ? RESOLUTION_ORDER.indexOf(r.info.resolution) : RESOLUTION_ORDER.length
  const hdr = Math.min(...r.info.hdr.map(h => HDR_ORDER.indexOf(h)).filter(i => i >= 0), HDR_ORDER.length)
  return [res, hdr]
}

const beats = (a: Ranked, b: Ranked) => {
  const [ra, ha] = picture(a)
  const [rb, hb] = picture(b)
  return ra < rb || (ra === rb && ha < hb)
}

const ready = (r: Ranked) => r.candidate.cache.alldebrid === true
const readyFirst = (list: Ranked[]) => [...list.filter(ready), ...list.filter(r => !ready(r))]

/** The versions, best ranked first, as the lists show them. */
export function arrange(ranked: Ranked[], castilian = 'spa'): Array<{ r: Ranked; group: VersionGroup }> {
  const inCastilian = ranked.filter(r => r.languages.includes(castilian))
  if (!inCastilian.length) return readyFirst(ranked).map(r => ({ r, group: 'rest' as const }))
  const best = inCastilian.reduce((a, b) => (beats(b, a) ? b : a))
  const ceiling = ranked.filter(r => !r.languages.length && beats(r, best)).slice(0, CEILING_MAX)
  const rest = ranked.filter(r => !ceiling.includes(r) && !inCastilian.includes(r))
  return [
    ...readyFirst(ceiling).map(r => ({ r, group: 'ceiling' as const })),
    ...readyFirst(inCastilian).map(r => ({ r, group: 'castilian' as const })),
    ...readyFirst(rest).map(r => ({ r, group: 'rest' as const })),
  ]
}
