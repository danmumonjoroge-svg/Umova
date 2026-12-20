import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
// the helper is read from the source so the test does not need the app's Supabase client
const src = readFileSync(new URL('../services/marketService.js', import.meta.url), 'utf8');
const body = src.slice(src.indexOf('export function randomFileId'), src.indexOf('\n}\n', src.indexOf('export function randomFileId')) + 3).replace('export function', 'function');
const make = (win) => new Function('window', `${body}; return randomFileId;`)(win);
test('uses randomUUID when the page has it', () => { assert.equal(make({ crypto: { randomUUID: () => 'abc' } })(), 'abc'); });
test('falls back to random bytes on a page without randomUUID (plain http)', () => {
  const f = make({ crypto: { getRandomValues: (b) => { b.fill(171); return b; } } })(); assert.equal(f, 'ab'.repeat(16)); assert.match(f, /^[0-9a-f]{32}$/);
});
test('still works with no crypto at all, and never returns the same name twice in a row', () => {
  const f = make({}); const a = f(), b = f(); assert.match(a, /^[0-9a-f]{32}$/); assert.notEqual(a, b);
});
test('the file no longer uses globalThis (the app lint rule no-undef)', () => { assert.ok(!/\bglobalThis\b/.test(src.replace(/`globalThis` is not known[^\n]*/g, '').replace(/\(the app's lint rules do not know `globalThis`\)/, ''))); });
