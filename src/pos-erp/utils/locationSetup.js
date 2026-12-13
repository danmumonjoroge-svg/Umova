// Helpers for the phone-first "business location" setup. No browser or map library needed, so plain Node can test them.
// Nobody is ever asked to type or read coordinates: these functions only deal in plain words, metres and statuses.
export const GOOD_ACCURACY_M = 100;      // a GPS fix within about 100 m is accepted as it is; a worse one asks the owner to move the pin

export function gpsErrorMessage(err, { secure = true, supported = true } = {}) {
  if (!supported) return 'This phone or browser cannot share its location here. Tap the map on your shop door instead.';
  if (!secure) return 'Location only works on a secure (https) page. Tap the map on your shop door instead.';
  switch (err && err.code) {
    case 1: return 'Location is switched off for this site, so we cannot find you. You can allow it in your browser settings, or tap the map on your shop door instead.';
    case 2: return 'Your phone could not work out where it is. Try near a window or outside, or tap the map on your shop door instead.';
    case 3: return 'Finding your location took too long. Try again outside, or tap the map on your shop door instead.';
    default: return 'We could not find your location. Tap the map on your shop door instead.';
  }
}

// plain words for how sure the phone is; metres are shown, coordinates never
export function accuracyInfo(m) {
  const n = Number(m);
  if (m == null || m === '' || !Number.isFinite(n) || n < 0) return { level: 'unknown', ok: false, text: '' };
  const r = Math.max(1, Math.round(n));
  if (n <= 30) return { level: 'great', ok: true, text: `Found you, accurate to about ${r} m. Check the pin is on your shop.` };
  if (n <= GOOD_ACCURACY_M) return { level: 'ok', ok: true, text: `Found you, accurate to about ${r} m. Check the pin is on your shop and drag it if it is not.` };
  return { level: 'poor', ok: false, text: `Your phone is not very sure of the spot (about ${r} m). Drag the pin onto your shop door, then save.` };
}

// one fix from the phone's GPS (high accuracy); resolves { lat, lng, accuracy } or rejects with the geolocation error
export function locate({ geo = typeof navigator !== 'undefined' ? navigator.geolocation : null, timeoutMs = 20000 } = {}) {
  return new Promise((resolve, reject) => {
    if (!geo) return reject(Object.assign(new Error('unsupported'), { code: 0, unsupported: true }));
    geo.getCurrentPosition(
      (p) => resolve({ lat: Math.round(p.coords.latitude * 1e6) / 1e6, lng: Math.round(p.coords.longitude * 1e6) / 1e6, accuracy: Number.isFinite(p.coords.accuracy) ? Math.round(p.coords.accuracy) : null }),
      reject, { enableHighAccuracy: true, timeout: timeoutMs, maximumAge: 0 });
  });
}

// the status of the main place, as the owner reads it
export function locationStatusInfo(status) {
  switch (status && status.status) {
    case 'SAVED': return { key: 'SAVED', tone: 'good', label: 'Location saved', action: 'Update location', detail: [status.label, status.town].filter(Boolean).join(' — ') };
    case 'NEEDS_CONFIRMATION': return { key: 'NEEDS_CONFIRMATION', tone: 'warn', label: 'Location needs confirmation', action: 'Check my location', detail: 'Open the map and check the pin is on your shop.' };
    case 'NOT_SET': return { key: 'NOT_SET', tone: 'bad', label: 'Location not set', action: 'Set business location', detail: 'Shoppers and suppliers cannot find your shop on the map yet.' };
    default: return null;
  }
}

// should this save count as "the owner confirmed the pin"?
export function isPinConfirmed({ moved, fromGps, accuracy, clickedRight, alreadyConfirmedUnchanged }) {
  return !!(moved || clickedRight || alreadyConfirmedUnchanged || (fromGps && Number.isFinite(accuracy) && accuracy <= GOOD_ACCURACY_M));
}

// the same answer as the database's network_location_status(), worked out from the list of my places already on the screen
export function statusFromPlaces(places) {
  const list = (Array.isArray(places) ? places : []).filter((p) => p && p.is_active !== false && Number.isFinite(Number(p.latitude)) && Number.isFinite(Number(p.longitude)));
  const main = list.find((p) => p.is_default) || list[0];
  if (!main) return { status: 'NOT_SET' };
  return { status: main.pin_confirmed_at ? 'SAVED' : 'NEEDS_CONFIRMATION', place_id: main.id, label: main.label, town: main.town, county: main.county };
}
