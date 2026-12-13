// src/pos-erp/utils/locationKit.js
// Helpers for setting a business location from the owner's phone. No React, no map library: testable with plain Node.
// Rule: the owner NEVER sees or types latitude and longitude. Numbers live in the code and the database only.
import { validPoint, NAIROBI } from './mapKit.js';

// What the map shows before there is a pin: all of Kenya. Never a guessed pin (the old default was Nairobi).
export const KENYA_VIEW = { lat: 0.18, lng: 37.9, zoom: 5.4 };
export const PIN_ZOOM = 17;           // close enough to see the shop's own street
export const GOOD_M = 50;             // a phone fix this tight is trusted without a second look
export const POOR_M = 150;            // looser than this: ask the owner to check the pin ("needs confirmation")

export const COUNTIES = ['Baringo', 'Bomet', 'Bungoma', 'Busia', 'Elgeyo-Marakwet', 'Embu', 'Garissa', 'Homa Bay', 'Isiolo', 'Kajiado', 'Kakamega', 'Kericho', 'Kiambu', 'Kilifi',
  'Kirinyaga', 'Kisii', 'Kisumu', 'Kitui', 'Kwale', 'Laikipia', 'Lamu', 'Machakos', 'Makueni', 'Mandera', 'Marsabit', 'Meru', 'Migori', 'Mombasa', "Murang'a", 'Nairobi',
  'Nakuru', 'Nandi', 'Narok', 'Nyamira', 'Nyandarua', 'Nyeri', 'Samburu', 'Siaya', 'Taita-Taveta', 'Tana River', 'Tharaka-Nithi', 'Trans Nzoia', 'Turkana', 'Uasin Gishu',
  'Vihiga', 'Wajir', 'West Pokot'];

export const roundCoord = (n) => Math.round(Number(n) * 1e6) / 1e6;

/** 'good' | 'fair' | 'poor' | 'unknown', from the phone's own accuracy figure in metres. */
export function accuracyBand(m) {
  const n = Number(m);
  if (m == null || m === '' || !Number.isFinite(n) || n < 0) return 'unknown';
  return n <= GOOD_M ? 'good' : n <= POOR_M ? 'fair' : 'poor';
}

/** "about 20 metres" / "about 1 km": the only number about the position the owner is ever shown. */
export function accuracyText(m) {
  const n = Number(m);
  if (m == null || m === '' || !Number.isFinite(n) || n < 0) return '';
  if (n >= 950) return `about ${Math.round(n / 100) / 10} km`;
  return `about ${Math.max(5, Math.round(n / 5) * 5)} metres`;
}

/** Plain words for a failed phone location request. `err` is a GeolocationPositionError-like object, or { unsupported: true }. */
export function geoErrorText(err) {
  if (err && err.unsupported) return 'This phone or browser cannot share its location. Move the map to your shop and tap the exact spot.';
  const code = err && err.code;
  if (code === 1) return 'Location is switched off for Umova. To use it: open your phone settings, allow Location for this browser or app, then try again. Or move the map and tap your shop.';
  if (code === 2) return 'The phone could not find where you are. Go outside or near a window, make sure Location is on, then try again. Or move the map and tap your shop.';
  if (code === 3) return 'Finding your location took too long. Try again, or move the map and tap your shop.';
  return 'We could not get your location. Move the map and tap your shop instead.';
}

/**
 * Ask the phone where it is, using GPS if it has it. Phones often give a rough first answer and a better one a few seconds later,
 * so this listens briefly and keeps the most accurate reading. Resolves { lat, lng, accuracy } or rejects with a geolocation-style error.
 * `geo` is navigator.geolocation (passed in so tests can fake it).
 */
export function locateOnce({ geo, maxWaitMs = 15000, goodEnoughM = 30, settleAfterMs = 7000, settleM = 100, errGraceMs = 4000 } = {}) {
  return new Promise((resolve, reject) => {
    if (!geo || (typeof geo.watchPosition !== 'function' && typeof geo.getCurrentPosition !== 'function')) return reject({ unsupported: true });
    let best = null, lastErr = null, done = false, watchId = null, maxTimer = null, settleTimer = null, errTimer = null;
    const stop = () => {
      done = true; clearTimeout(maxTimer); clearTimeout(settleTimer); clearTimeout(errTimer);
      if (watchId != null) { try { geo.clearWatch(watchId); } catch { /* already stopped */ } }
    };
    const finish = () => {
      if (done) return;
      stop();
      if (best) resolve(best); else reject(lastErr || { code: 3 });
    };
    const onFix = (p) => {
      if (done || !p || !p.coords) return;
      const c = p.coords;
      const here = { lat: roundCoord(c.latitude), lng: roundCoord(c.longitude), accuracy: Number.isFinite(Number(c.accuracy)) ? Math.round(Number(c.accuracy)) : null };
      if (!validPoint(here)) return;
      if (!best || (here.accuracy != null && (best.accuracy == null || here.accuracy < best.accuracy))) best = here;
      if (best.accuracy != null && best.accuracy <= goodEnoughM) finish();
    };
    const onErr = (e) => {
      if (done) return;
      lastErr = e || { code: 0 };
      if (lastErr.code === 1) { best = null; finish(); }   // permission refused: no point waiting
      else if (!best && typeof geo.watchPosition !== 'function') finish();
      else if (!best && !errTimer) errTimer = setTimeout(finish, errGraceMs);   // the phone said "cannot find you": give it a few seconds to recover, not the whole wait
    };
    maxTimer = setTimeout(finish, maxWaitMs);
    settleTimer = setTimeout(() => { if (best && best.accuracy != null && best.accuracy <= settleM) finish(); }, settleAfterMs);
    try {
      if (typeof geo.watchPosition === 'function') watchId = geo.watchPosition(onFix, onErr, { enableHighAccuracy: true, maximumAge: 0, timeout: maxWaitMs });
      else geo.getCurrentPosition((p) => { onFix(p); finish(); }, onErr, { enableHighAccuracy: true, maximumAge: 0, timeout: maxWaitMs });
    } catch (e) { onErr(e); finish(); }
  });
}

/** True when a pin is usable for saving: a real point, and not the map's own fallback centre (which would be a guess). */
export function isSavablePin(p) {
  if (!validPoint(p)) return false;
  return !(Math.abs(Number(p.lat) - NAIROBI.lat) < 1e-5 && Math.abs(Number(p.lng) - NAIROBI.lng) < 1e-5);
}

/** The pin of a saved place (from network_my_locations), or null. */
export const pinOf = (place) => {
  if (!place) return null;
  const p = { lat: Number(place.latitude), lng: Number(place.longitude) };
  return validPoint(p) ? p : null;
};

/**
 * Where the business location stands, for the status line on My Business Profile.
 *   none     no place has been saved                       -> "Location not set"
 *   confirm  saved, but worth checking                     -> "Location needs confirmation"
 *   saved    saved with a trustworthy pin and the town     -> "Location saved"
 * Needs confirmation when: the phone was not sure where it was (accuracy looser than POOR_M and the owner did not move the pin),
 * the town is missing, or the pin was typed in by hand in the older version (geocode_source MANUAL).
 */
export function locationStatus(places) {
  const list = Array.isArray(places) ? places.filter(Boolean) : [];
  if (!list.length) return { state: 'none', title: 'Location not set', detail: 'Add your shop on the map so buyers and drivers can find you. It takes under a minute.', action: 'Set business location', reasons: [], main: null };
  const main = list.find((p) => p.is_default) || list[0];
  const reasons = [];
  if (!pinOf(main)) reasons.push('pin');
  if (accuracyBand(main.gps_accuracy_m) === 'poor') reasons.push('accuracy');
  if (!String(main.town || '').trim()) reasons.push('town');
  if (main.geocode_source === 'MANUAL') reasons.push('manual');
  if (reasons.length) {
    const why = reasons.includes('pin') ? 'The map pin is missing.'
      : reasons.includes('accuracy') ? 'Your phone was not sure where you were. Check that the pin is on your shop.'
      : reasons.includes('town') ? 'Add the town so shoppers know where you are.'
      : 'The pin was set by hand. Open the map and check it is on your shop.';
    return { state: 'confirm', title: 'Location needs confirmation', detail: why, action: 'Update location', reasons, main };
  }
  return { state: 'saved', title: 'Location saved', detail: [main.label, [main.town, main.county].filter(Boolean).join(', ')].filter(Boolean).join(' · '), action: 'Update location', reasons, main };
}
