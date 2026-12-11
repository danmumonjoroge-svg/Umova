import test from 'node:test';
import assert from 'node:assert/strict';
import { t, setLang, getLang } from '../src/market/lib/i18n.js';
import { SW } from '../src/market/lib/sw.js';

test('English is the default', () => { assert.equal(getLang(), 'en'); assert.equal(t('Place order'), 'Place order'); });
test('Kiswahili is used when chosen, and falls back to English when a text is missing', () => {
  setLang('sw'); assert.equal(t('Place order'), 'Weka oda'); assert.equal(t('A sentence nobody translated'), 'A sentence nobody translated'); setLang('en');
});
test('placeholders are filled in both languages', () => {
  assert.equal(t('Your Basket ({n} items)', { n: 3 }), 'Your Basket (3 items)');
  setLang('sw'); assert.equal(t('Your Basket ({n} items)', { n: 3 }), 'Kikapu Chako (bidhaa 3)'); setLang('en');
});
test('every Kiswahili text keeps the same {placeholders} as its English key', () => {
  const ph = (s) => (s.match(/\{[a-z]+\}/g) || []).sort().join();
  for (const [k, v] of Object.entries(SW)) assert.equal(ph(v), ph(k), `placeholders differ for: ${k}`);
});
