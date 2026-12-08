import { describe, expect, it } from 'vitest'
import { newRemoteKey } from '../src/remote.js'

describe('the remote key', () => {
  it('is long enough not to be guessed, typeable, and new each time', () => {
    const a = newRemoteKey()
    const b = newRemoteKey()

    expect(a).toMatch(/^[A-Za-z0-9_-]{32,}$/)
    expect(a).not.toBe(b)
  })
})
