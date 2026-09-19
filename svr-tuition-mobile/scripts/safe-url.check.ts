// node --experimental-strip-types scripts/safe-url.check.ts
import assert from 'node:assert/strict'
import { safeWebUrl } from '../src/lib/safe-url.ts'

for (const bad of [null, undefined, 42, '', '   ', 'not a url', '/api/files/view?token=x', 'javascript:alert(1)',
  'intent://scan/#Intent;scheme=zxing;end', 'file:///data/data/com.svrtuition.app/x', 'content://x/y', 'data:text/html,hi', 'http://'])
  assert.equal(safeWebUrl(bad), null, String(bad))
assert.equal(safeWebUrl(' https://drive.google.com/file/d/abc/preview '), 'https://drive.google.com/file/d/abc/preview')
assert.equal(safeWebUrl('http://example.com'), 'http://example.com/')
console.log('safe-url: all checks passed')
