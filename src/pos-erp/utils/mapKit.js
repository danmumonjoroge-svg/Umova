// Map helpers with no browser or map-library dependency, so they can be tested with plain Node.
// The map is never required: every screen that uses it also shows the same facts as text.
export const NAIROBI = { lat: -1.2864, lng: 36.8172 };
export const OSM_ATTRIBUTION = '© OpenStreetMap contributors';

// A full https style address (for example a MapTiler style with your key) wins; otherwise the free OpenStreetMap tiles are used.
// Note: tile.openstreetmap.org is fine for launch-level traffic but its usage policy does not allow heavy use: set VITE_MAP_STYLE_URL before growth.
export function styleFor(url) {
  const u = typeof url === 'string' ? url.trim() : '';
  if (/^https:\/\/\S+$/.test(u)) return u;
  return { version: 8, sources: { osm: { type: 'raster', tiles: ['https://tile.openstreetmap.org/{z}/{x}/{y}.png'], tileSize: 256, maxzoom: 19, attribution: OSM_ATTRIBUTION } }, layers: [{ id: 'osm', type: 'raster', source: 'osm' }] };
}

export const validPoint = (p) => !!p && Number.isFinite(Number(p.lat)) && Number.isFinite(Number(p.lng)) && Math.abs(Number(p.lat)) <= 90 && Math.abs(Number(p.lng)) <= 180
  && !(Math.abs(Number(p.lat)) < 0.0001 && Math.abs(Number(p.lng)) < 0.0001);

// [[west, south], [east, north]] around the valid points, or null
export function boundsOf(points) {
  const ok = (points || []).filter(validPoint).map((p) => ({ lat: Number(p.lat), lng: Number(p.lng) }));
  if (!ok.length) return null;
  const lats = ok.map((p) => p.lat), lngs = ok.map((p) => p.lng);
  return [[Math.min(...lngs), Math.min(...lats)], [Math.max(...lngs), Math.max(...lats)]];
}

// A polygon (GeoJSON geometry) of roughly a circle of `meters` around a point: shows how sure the phone was. 48 sides is smooth enough at phone sizes.
export function circlePolygon(center, meters, steps = 48) {
  const lat = Number(center.lat), lng = Number(center.lng), r = Math.min(Math.max(Number(meters) || 0, 0), 50000);
  const dLat = r / 111320, dLng = r / (111320 * Math.max(Math.cos((lat * Math.PI) / 180), 0.01));
  const ring = [];
  for (let i = 0; i <= steps; i++) { const a = (i / steps) * 2 * Math.PI; ring.push([+(lng + dLng * Math.cos(a)).toFixed(6), +(lat + dLat * Math.sin(a)).toFixed(6)]); }
  return { type: 'Polygon', coordinates: [ring] };
}

// opens the phone's own maps app for directions: no key, no cost
export const directionsUrl = (p) => (validPoint(p) ? `https://www.google.com/maps/dir/?api=1&destination=${Number(p.lat)},${Number(p.lng)}` : null);

export function formatKm(km) {
  if (km == null || !Number.isFinite(Number(km))) return '';
  const n = Number(km);
  return n < 1 ? `${Math.max(Math.round(n * 10) * 100, 100)} m` : `${n.toFixed(1)} km`;
}

export function ageText(iso, now = Date.now()) {
  const s = Math.round((now - new Date(iso).getTime()) / 1000);
  if (!Number.isFinite(s)) return '';
  if (s < 45) return 'just now';
  const m = Math.round(s / 60);
  return m < 60 ? `${m} min ago` : `${Math.round(m / 60)} h ago`;
}

// Share the phone's position every `minMs` while the page is open. Returns stop(). Browsers cannot track in the background:
// the screen must stay on and the page open (the Android app will lift that limit later).
export function startSharing(send, { minMs = 6000, geo = typeof navigator !== 'undefined' ? navigator.geolocation : null, onError = () => {}, now = () => Date.now() } = {}) {
  if (!geo) { onError(new Error('This phone cannot share its location.')); return () => {}; }
  let last = 0, stopped = false;
  const id = geo.watchPosition((g) => {
    if (stopped || now() - last < minMs) return;
    last = now();
    Promise.resolve(send(+g.coords.latitude.toFixed(5), +g.coords.longitude.toFixed(5), Math.round(g.coords.accuracy || 0))).catch(onError);
  }, (e) => onError(e), { enableHighAccuracy: true, maximumAge: 5000, timeout: 20000 });
  return () => { stopped = true; try { geo.clearWatch(id); } catch { /* already stopped */ } };
}
