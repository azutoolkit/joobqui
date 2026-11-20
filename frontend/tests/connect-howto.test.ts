import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { DOCS_URL, QUICKSTART_URL, SELF_HOSTED_RUN } from '../utils/links'

describe('Connect a self-hosted server', () => {
  it('shows the run command of the public image and links the quickstart', () => {
    expect(SELF_HOSTED_RUN).toBe('docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest')
    expect(QUICKSTART_URL).toBe(`${DOCS_URL}quickstart`)
    const panel = readFileSync(new URL('../console/components/LicensingPanel.vue', import.meta.url), 'utf8')
    expect(panel).toContain('{{ SELF_HOSTED_RUN }}')
    expect(panel).toContain(':href="QUICKSTART_URL"')
  })
})
