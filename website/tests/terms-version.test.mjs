// The control plane records which version of the Terms a customer accepted (#124): it is the date the website prints.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { legalConfig } from '../src/legal/legal-config.mjs';

const terms = readFileSync(new URL('../../src/services/control_plane/terms.cr', import.meta.url), 'utf8');

test('TERMS_VERSION is the effective date of the website Terms', () => {
  const version = terms.match(/^\s*TERMS_VERSION = "([^"]+)"$/m);
  assert.ok(version, 'src/services/control_plane/terms.cr does not declare TERMS_VERSION');
  assert.equal(version[1], legalConfig.effectiveDate);
});
