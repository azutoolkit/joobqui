import { describe, expect, it } from 'vitest'
import { passwordSlot, redisPrefill, withPassword } from '~/utils/setupPrefill'

describe('setup prefill', () => {
  it('fills host and port from a plain redis:// address, and the URL field otherwise', () => {
    expect(redisPrefill('redis://redis:6379')).toEqual({ mode: 'host', host: 'redis', port: 6379, user: '' })
    expect(redisPrefill('redis://app@cache')).toEqual({ mode: 'host', host: 'cache', port: 6379, user: 'app' })
    expect(redisPrefill('rediss://cache.example.com:6380/2')).toEqual({ mode: 'url', url: 'rediss://cache.example.com:6380/2' })
    expect(redisPrefill('redis://redis:6379/3')).toEqual({ mode: 'url', url: 'redis://redis:6379/3' })
    expect(redisPrefill('redis://ap%40p@cache')).toEqual({ mode: 'host', host: 'cache', port: 6379, user: 'ap@p' })
    // A user that is not valid percent-encoding is not decoded: the URL is shown as it is.
    expect(redisPrefill('redis://bad%zz@cache:6379')).toEqual({ mode: 'url', url: 'redis://bad%zz@cache:6379' })
    expect(redisPrefill('')).toBeNull()
    expect(redisPrefill(null)).toBeNull()
  })

  it('adds the typed password to a PostgreSQL URL that names a user and has none', () => {
    const url = 'postgres://joobqui@postgres:5432/joobqui'
    expect(withPassword(url, '')).toBe(url)
    expect(withPassword(url, 's3cret')).toBe('postgres://joobqui:s3cret@postgres:5432/joobqui')
    expect(withPassword(url, 'p@ss:w/rd?#')).toBe('postgres://joobqui:p%40ss%3Aw%2Frd%3F%23@postgres:5432/joobqui')
    expect(withPassword('postgres://joobqui:old@postgres/joobqui', 'new')).toBe('postgres://joobqui:old@postgres/joobqui')
    expect(withPassword('postgres://postgres/joobqui', 'new')).toBe('postgres://postgres/joobqui')
  })

  it('offers the password field only for a URL that names a user without a password', () => {
    expect(passwordSlot('postgres://joobqui@postgres:5432/joobqui')).toBe('user')
    expect(passwordSlot(' postgres://joobqui@postgres/joobqui ')).toBe('user')
    expect(passwordSlot('postgres://postgres:5432/joobqui')).toBe('no_user')
    expect(passwordSlot('')).toBe('no_user')
    expect(passwordSlot('postgres://joobqui:old@postgres/joobqui')).toBe('in_url')
  })
})
