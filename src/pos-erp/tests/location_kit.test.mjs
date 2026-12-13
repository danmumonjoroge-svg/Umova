import test from 'node:test';
import assert from 'node:assert/strict';
import { accuracyBand, accuracyText, geoErrorText, locateOnce, isSavablePin, locationStatus, pinOf, KENYA_VIEW, COUNTIES } from '../utils/locationKit.js';
import { circlePolygon, validPoint, NAIROBI } from '../utils/mapKit.js';

// a fake navigator.geolocation: `script` is a list of [delayMs, 'fix'|'error', payload]
function fakeGeo(script) {
  const log = { watching: 0, cleared: 0 };
  return {
    log,
    watchPosition(ok, bad) { log.watching++; script.forEach(([ms, kind, v]) => setTimeout(() => (kind === 'fix' ? ok({ coords: v }) : bad(v)), ms)); return 1; },
    clearWatch() { log.cleared++; },
  };
}
const fix = (lat, lng, accuracy) => ({ latitude: lat, longitude: lng, accuracy });

test('the map starts on Kenya, not on a guessed Nairobi pin; 47 counties offered', () => {
  assert.ok(validPoint(KENYA_VIEW)); assert.ok(KENYA_VIEW.zoom < 7);
  assert.equal(COUNTIES.length, 47); assert.ok(COUNTIES.includes('Kiambu') && COUNTIES.includes("Murang'a"));
});

test('GPS accuracy bands and the only number an owner sees (about N metres)', () => {
  assert.equal(accuracyBand(12), 'good'); assert.equal(accuracyBand(50), 'good'); assert.equal(accuracyBand(120), 'fair'); assert.equal(accuracyBand(151), 'poor');
  for (const v of [null, undefined, '', 'x', -3]) assert.equal(accuracyBand(v), 'unknown');
  assert.equal(accuracyText(18), 'about 20 metres'); assert.equal(accuracyText(2), 'about 5 metres'); assert.equal(accuracyText(2400), 'about 2.4 km'); assert.equal(accuracyText(null), '');
});

test('permission denied, unavailable, timeout and unsupported each get plain words and never ask for numbers', () => {
  const t = { denied: geoErrorText({ code: 1 }), gone: geoErrorText({ code: 2 }), slow: geoErrorText({ code: 3 }), none: geoErrorText({ unsupported: true }), odd: geoErrorText(null) };
  assert.match(t.denied, /switched off|settings/i); assert.match(t.gone, /could not find where you are/i); assert.match(t.slow, /too long/i); assert.match(t.none, /cannot share its location/i);
  for (const m of Object.values(t)) { assert.doesNotMatch(m, /latitude|longitude|coordinate|numbers/i); assert.match(m, /tap|map|try again/i); }
});

test('locate: a good fix returns at once and stops listening', async () => {
  const geo = fakeGeo([[5, 'fix', fix(-1.2456789, 36.6543219, 12.4)]]);
  const r = await locateOnce({ geo, maxWaitMs: 500 });
  assert.deepEqual(r, { lat: -1.245679, lng: 36.654322, accuracy: 12 }); assert.equal(geo.log.cleared, 1);
});
test('locate: a rough first reading is improved by a better one; the best is kept', async () => {
  const geo = fakeGeo([[5, 'fix', fix(-1.30, 36.80, 900)], [20, 'fix', fix(-1.2501, 36.7001, 60)], [40, 'fix', fix(-1.25, 36.70, 25)]]);
  const r = await locateOnce({ geo, maxWaitMs: 500 });
  assert.equal(r.accuracy, 25); assert.equal(r.lat, -1.25);
});
test('locate: only rough readings until the time is up still gives the best one (the owner is then asked to check the pin)', async () => {
  const geo = fakeGeo([[5, 'fix', fix(-1.30, 36.80, 800)], [20, 'fix', fix(-1.31, 36.81, 400)]]);
  const r = await locateOnce({ geo, maxWaitMs: 120, settleAfterMs: 60 });
  assert.equal(r.accuracy, 400); assert.equal(accuracyBand(r.accuracy), 'poor'); assert.equal(geo.log.cleared, 1);
});
test('locate: permission denied rejects at once with code 1, even after a rough reading', async () => {
  await assert.rejects(locateOnce({ geo: fakeGeo([[5, 'error', { code: 1 }]]), maxWaitMs: 500 }), (e) => e.code === 1);
  await assert.rejects(locateOnce({ geo: fakeGeo([[5, 'fix', fix(-1.3, 36.8, 900)], [10, 'error', { code: 1 }]]), maxWaitMs: 500 }), (e) => e.code === 1);
});
test('locate: position unavailable, then nothing: rejects with the phone\'s error; silence rejects as a timeout', async () => {
  await assert.rejects(locateOnce({ geo: fakeGeo([[5, 'error', { code: 2 }]]), maxWaitMs: 60 }), (e) => e.code === 2);
  await assert.rejects(locateOnce({ geo: fakeGeo([]), maxWaitMs: 40 }), (e) => e.code === 3);
});
test('locate: "cannot find you" with no reading gives up after a short grace, not the full wait; a fix inside the grace still wins', async () => {
  const t0 = Date.now();
  await assert.rejects(locateOnce({ geo: fakeGeo([[5, 'error', { code: 2 }]]), maxWaitMs: 2000, errGraceMs: 40 }), (e) => e.code === 2);
  assert.ok(Date.now() - t0 < 500, 'did not wait for the full time');
  const r = await locateOnce({ geo: fakeGeo([[5, 'error', { code: 2 }], [20, 'fix', fix(-1.25, 36.7, 20)]]), maxWaitMs: 2000, errGraceMs: 80 });
  assert.equal(r.accuracy, 20);
});
test('locate: no geolocation at all is "unsupported"', async () => {
  await assert.rejects(locateOnce({ geo: undefined }), (e) => e.unsupported === true);
  await assert.rejects(locateOnce({ geo: {} }), (e) => e.unsupported === true);
});
test('locate: a nonsense reading (0,0 or NaN) is ignored', async () => {
  const geo = fakeGeo([[5, 'fix', fix(0, 0, 5)], [10, 'fix', fix(NaN, 36, 5)]]);
  await assert.rejects(locateOnce({ geo, maxWaitMs: 60 }), (e) => e.code === 3);
});

test('a pin can be saved only if it is real and not the map\'s own fallback centre', () => {
  assert.equal(isSavablePin(null), false); assert.equal(isSavablePin({ lat: 0, lng: 0 }), false); assert.equal(isSavablePin({ lat: 95, lng: 1 }), false);
  assert.equal(isSavablePin({ lat: NAIROBI.lat, lng: NAIROBI.lng }), false);
  assert.equal(isSavablePin({ lat: -1.2456, lng: 36.6543 }), true);
});
test('pinOf: a saved place gives its pin, a broken one gives none', () => {
  assert.deepEqual(pinOf({ latitude: '-1.25', longitude: '36.7' }), { lat: -1.25, lng: 36.7 });
  assert.equal(pinOf({ latitude: null, longitude: null }), null); assert.equal(pinOf(null), null);
});

test('status: not set / saved / needs confirmation', () => {
  assert.equal(locationStatus([]).state, 'none'); assert.equal(locationStatus(null).title, 'Location not set'); assert.equal(locationStatus([]).action, 'Set business location');
  const ok = { id: 'a', label: 'Main shop', latitude: -1.25, longitude: 36.7, town: 'Kikuyu', county: 'Kiambu', is_default: true, geocode_source: 'PIN', gps_accuracy_m: 18 };
  const s = locationStatus([ok]); assert.equal(s.state, 'saved'); assert.equal(s.title, 'Location saved'); assert.equal(s.action, 'Update location'); assert.match(s.detail, /Main shop · Kikuyu, Kiambu/);
  assert.equal(locationStatus([{ ...ok, gps_accuracy_m: null }]).state, 'saved', 'a pin moved by hand has no phone accuracy and is trusted');
  assert.equal(locationStatus([{ ...ok, gps_accuracy_m: 400 }]).state, 'confirm');
  assert.equal(locationStatus([{ ...ok, town: '  ' }]).state, 'confirm');
  assert.equal(locationStatus([{ ...ok, geocode_source: 'MANUAL' }]).state, 'confirm');
  assert.equal(locationStatus([{ ...ok, latitude: null, longitude: null }]).state, 'confirm');
  const branch = { ...ok, id: 'b', label: 'Branch', is_default: false, gps_accuracy_m: 900 };
  assert.equal(locationStatus([branch, ok]).state, 'saved', 'the MAIN place decides, not a branch');
  for (const st of [s, locationStatus([{ ...ok, gps_accuracy_m: 400 }])]) assert.doesNotMatch(st.detail + st.title, /latitude|longitude|-1\.25|36\.7/i);
});

test('accuracy circle: closed ring around the point, about the right size, never huge', () => {
  const g = circlePolygon({ lat: -1.25, lng: 36.7 }, 100); const ring = g.coordinates[0];
  assert.equal(g.type, 'Polygon'); assert.deepEqual(ring[0], ring.at(-1)); assert.equal(ring.length, 49);
  const dLat = Math.abs(ring[12][1] - -1.25) * 111320; assert.ok(dLat > 95 && dLat < 105, `radius ${dLat}`);
  const big = circlePolygon({ lat: -1.25, lng: 36.7 }, 9e9).coordinates[0]; assert.ok(Math.abs(big[0][0] - 36.7) < 1);
});
