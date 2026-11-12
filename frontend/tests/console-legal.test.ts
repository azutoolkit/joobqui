import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { LEGAL_BASE, PRIVACY_URL, TERMS_URL } from '../console/utils/legal'

const website = new URL('../../website/src/legal/', import.meta.url)
const slugs = (JSON.parse(readFileSync(new URL('docs.json', website), 'utf8')) as { slug: string }[]).map(doc => doc.slug)
const websiteUrl = /websiteUrl:\s*'([^']+)'/.exec(readFileSync(new URL('legal-config.mjs', website), 'utf8'))?.[1]

describe('the legal pages on the website', () => {
  it('are linked at the website address, from one place', () => {
    expect(LEGAL_BASE).toBe(websiteUrl)
    expect(TERMS_URL).toBe(`${websiteUrl}/terms`)
    expect(PRIVACY_URL).toBe(`${websiteUrl}/privacy`)
  })

  it('exist as legal documents on the website', () => {
    expect(slugs).toContain('terms')
    expect(slugs).toContain('privacy')
  })
})
