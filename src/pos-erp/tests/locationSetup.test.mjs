import test from 'node:test';
import assert from 'node:assert/strict';
import { gpsErrorMessage, accuracyInfo, locate, locationStatusInfo, isPinConfirmed } from '../utils/locationSetup.js';

test('every GPS problem is explained in plain words and points to the map, never to typing numbers', () => {
  for (const code of [1, 2, 3, 99]) { const m = gpsErrorMessage({ code }); assert.match(m, /tap the map/i); assert.doesNotMatch(m, /latitude|longitude|coordinate|type the numbers/i); }
  assert.match(gpsErrorMessage({ code: 1 }), /switched off/);
  assert.match(gpsErrorMessage({ code: 3 }), /too long/);
  assert.match(gpsErrorMessage(null, { supported: false }), /cannot share its location/);
  assert.match(gpsErrorMessage({ code: 1 }, { secure: false }), /secure/);
});
test('accuracy is told in metres and plain words; a poor fix asks the owner to move the pin', () => {
  assert.equal(accuracyInfo(12).level, 'great'); assert.match(accuracyInfo(12).text, /about 12 m/);
  assert.equal(accuracyInfo(80).level, 'ok'); assert.equal(accuracyInfo(80).ok, true);
  const p = accuracyInfo(350); assert.equal(p.level, 'poor'); assert.equal(p.ok, false); assert.match(p.text, /Drag the pin/); assert.match(p.text, /350 m/);
  assert.equal(accuracyInfo(null).level, 'unknown'); assert.equal(accuracyInfo(-3).ok, false);
  for (const n of [5, 80, 350]) assert.doesNotMatch(accuracyInfo(n).text, /\d+\.\d{3}/);   // never a coordinate-looking number
});
test('locate gives rounded numbers and the accuracy, and passes the error code through', async () => {
  const ok = { getCurrentPosition: (res, rej, o) => { assert.equal(o.enableHighAccuracy, true); res({ coords: { latitude: -1.2921234567, longitude: 36.8219876543, accuracy: 18.4 } }); } };
  assert.deepEqual(await locate({ geo: ok }), { lat: -1.292123, lng: 36.821988, accuracy: 18 });
  const denied = { getCurrentPosition: (res, rej) => rej({ code: 1 }) };
  await assert.rejects(locate({ geo: denied }), (e) => e.code === 1);
  await assert.rejects(locate({ geo: null }), (e) => e.unsupported === true);
});
test('the three statuses read as the owner expects, and nothing else is invented', () => {
  assert.equal(locationStatusInfo({ status: 'NOT_SET' }).label, 'Location not set'); assert.equal(locationStatusInfo({ status: 'NOT_SET' }).action, 'Set business location');
  assert.equal(locationStatusInfo({ status: 'SAVED', label: 'Main shop', town: 'Kikuyu' }).action, 'Update location');
  assert.equal(locationStatusInfo({ status: 'NEEDS_CONFIRMATION' }).label, 'Location needs confirmation');
  assert.equal(locationStatusInfo({}), null); assert.equal(locationStatusInfo(null), null);
});
test('a pin counts as confirmed only when the owner moved it, said it is right, kept a confirmed one, or the GPS was good', () => {
  assert.equal(isPinConfirmed({ fromGps: true, accuracy: 20 }), true);
  assert.equal(isPinConfirmed({ fromGps: true, accuracy: 400 }), false, 'a poor GPS fix alone is not confirmed');
  assert.equal(isPinConfirmed({ fromGps: true, accuracy: 400, moved: true }), true, 'moving the pin by hand confirms it');
  assert.equal(isPinConfirmed({ clickedRight: true }), true);
  assert.equal(isPinConfirmed({ alreadyConfirmedUnchanged: true }), true);
  assert.equal(isPinConfirmed({}), false); assert.equal(isPinConfirmed({ fromGps: true }), false);
});
import { statusFromPlaces } from '../utils/locationSetup.js';
test('the status of the main place is worked out from my places', () => {
  assert.equal(statusFromPlaces([]).status, 'NOT_SET'); assert.equal(statusFromPlaces(null).status, 'NOT_SET');
  assert.equal(statusFromPlaces([{ id: 1, latitude: -1.2, longitude: 36.8, is_default: true }]).status, 'NEEDS_CONFIRMATION');
  assert.equal(statusFromPlaces([{ id: 1, latitude: -1.2, longitude: 36.8, is_default: true, pin_confirmed_at: '2026-12-13T10:00:00Z' }]).status, 'SAVED');
  // the MAIN place decides, not a branch
  assert.equal(statusFromPlaces([{ id: 2, latitude: -1.3, longitude: 36.7, pin_confirmed_at: 'x' }, { id: 1, latitude: -1.2, longitude: 36.8, is_default: true }]).status, 'NEEDS_CONFIRMATION');
});
