import React, { useEffect, useRef, useState } from 'react';
import { styleFor, boundsOf, validPoint, NAIROBI } from '../../utils/mapKit.js';

// One map for the whole site. The map library loads only when a map is shown, and if it cannot start (old phone, no WebGL, blocked tiles)
// the `fallback` content is shown instead: a map is never required to shop.
// markers: [{ id, lat, lng, kind: 'shop'|'you'|'drop'|'courier', label }]   onPick(lat, lng): tap on the map   onMoveEnd({ south, west, north, east })
const ICON = { mine: '📍', shop: '🏪', you: '🔵', drop: '📍', courier: '🚚', branch: '🏬', warehouse: '🏭', collect: '📦' };
export default function GeoMap({ markers = [], center, zoom = 12, fit = false, height = 240, label, onPick, onMoveEnd, onMarker, onMarkerDrag, recenter = 0, lines, follow = false, fallback = null, styleUrl = import.meta.env.VITE_MAP_STYLE_URL }) {
  const box = useRef(null), mapRef = useRef(null), libRef = useRef(null), live = useRef(new Map()), cb = useRef({});
  const [failed, setFailed] = useState(false), [ready, setReady] = useState(false);
  cb.current = { onPick, onMoveEnd, onMarker, onMarkerDrag };
  const start = validPoint(center) ? center : (markers.find(validPoint) || NAIROBI);

  useEffect(() => {
    let dead = false, timer = null;
    (async () => {
      try {
        const [lib] = await Promise.all([import('maplibre-gl'), import('maplibre-gl/dist/maplibre-gl.css')]);
        const ml = lib.default || lib;
        if (dead || !box.current) return;
        if (ml.supported && !ml.supported()) throw new Error('no webgl');
        const map = new ml.Map({ container: box.current, style: styleFor(styleUrl), center: [Number(start.lng), Number(start.lat)], zoom, attributionControl: { compact: true } });
        map.addControl(new ml.NavigationControl({ showCompass: false }), 'top-right');
        map.on('click', (e) => cb.current.onPick && cb.current.onPick(+e.lngLat.lat.toFixed(5), +e.lngLat.lng.toFixed(5)));
        map.on('moveend', () => { clearTimeout(timer); timer = setTimeout(() => { if (!cb.current.onMoveEnd) return; const b = map.getBounds(); cb.current.onMoveEnd({ south: b.getSouth(), west: b.getWest(), north: b.getNorth(), east: b.getEast(), zoom: map.getZoom() }); }, 400); });
        map.on('error', (e) => { if (e && e.error && /webgl|context/i.test(String(e.error.message))) setFailed(true); });
        map.on('load', () => { if (!dead) setReady(true); });
        libRef.current = ml; mapRef.current = map; box.current.__map = map;   // handle for browser tests
        setReady(true);
      } catch { if (!dead) setFailed(true); }
    })();
    return () => { dead = true; clearTimeout(timer); for (const m of live.current.values()) m.remove(); live.current.clear(); if (mapRef.current) { mapRef.current.remove(); mapRef.current = null; } };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // when the chosen place changes (a new town, "Use my current location", a tap on the map) the map moves there too; it used to stay where it started
  const lastCenter = useRef(null);
  useEffect(() => {
    const map = mapRef.current; if (!ready || !map || fit || !validPoint(center)) return;
    const k = `${Number(center.lat)},${Number(center.lng)}`;
    if (lastCenter.current === null) { lastCenter.current = k; return; }
    if (lastCenter.current === k) return;
    lastCenter.current = k; map.easeTo({ center: [Number(center.lng), Number(center.lat)], duration: 500 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [center && center.lat, center && center.lng, ready, fit]);

  // keep the pins in step with `markers`
  useEffect(() => {
    const map = mapRef.current, ml = libRef.current;
    if (!map || !ml || !ready) return;
    const want = new Map(markers.filter(validPoint).map((m) => [String(m.id), m]));
    for (const [id, mk] of live.current) if (!want.has(id)) { mk.remove(); live.current.delete(id); }
    for (const [id, m] of want) {
      let mk = live.current.get(id);
      if (!mk) {
        const el = document.createElement('button');
        el.type = 'button'; el.className = `geo-pin geo-${m.kind || 'shop'}`; if (m.draggable) el.style.touchAction = 'none';
        if (m.kind === 'stop') { el.textContent = String(m.n || ''); el.style.cssText = 'width:26px;height:26px;border-radius:50%;background:#e8590c;color:#fff;border:2px solid #fff;font:700 13px/22px system-ui,sans-serif;padding:0;cursor:pointer;box-shadow:0 1px 3px rgba(0,0,0,.5)'; }
        else { el.textContent = ICON[m.kind] || ICON.shop; el.style.cssText = `background:none;border:0;padding:0;font-size:${m.kind === 'mine' ? 40 : 24}px;line-height:1;cursor:${m.draggable ? 'grab' : 'pointer'};filter:drop-shadow(0 1px 2px rgba(0,0,0,.45))`; }
        el.addEventListener('click', (ev) => { ev.stopPropagation(); cb.current.onMarker && cb.current.onMarker(m); });
        mk = new ml.Marker({ element: el, anchor: 'bottom', draggable: !!m.draggable }).setLngLat([Number(m.lng), Number(m.lat)]).addTo(map); live.current.set(id, mk);
        if (m.draggable) mk.on('dragend', () => { const ll = mk.getLngLat(); cb.current.onMarkerDrag && cb.current.onMarkerDrag(m, +ll.lat.toFixed(5), +ll.lng.toFixed(5)); });
      }
      mk.setLngLat([Number(m.lng), Number(m.lat)]); if (mk.setDraggable) mk.setDraggable(!!m.draggable);
      const el = mk.getElement(); el.title = m.label || ''; el.setAttribute('aria-label', m.label || m.kind || 'place');
    }
    if (follow && !fit && want.size === 1) { const [m] = want.values(); map.easeTo({ center: [Number(m.lng), Number(m.lat)], duration: 0 }); }
    if (fit) { const b = boundsOf(markers); if (b) { if (b[0][0] === b[1][0] && b[0][1] === b[1][1]) map.easeTo({ center: b[0], zoom: Math.max(zoom, 15), duration: 0 }); else map.fitBounds(b, { padding: 40, maxZoom: 16, duration: 0 }); } }
  }, [markers, ready, fit, zoom, follow]);

  // "centre the map on the pin": every change of `recenter` flies to the first pin
  useEffect(() => {
    const map = mapRef.current; if (!map || !ready || !recenter) return;
    const m = markers.find(validPoint); if (m) map.easeTo({ center: [Number(m.lng), Number(m.lat)], zoom: Math.max(map.getZoom ? map.getZoom() : 0, 16), duration: 400 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [recenter]);

  // straight lines between stops (a trip plan); drawn once the map style is ready
  useEffect(() => {
    const map = mapRef.current; if (!map || !ready) return undefined;
    if (!lines && !map.getSource?.('trip')) return undefined; // no trip: leave the map style alone
    const data = { type: 'FeatureCollection', features: (lines || []).filter((l) => (l.points || []).filter(validPoint).length > 1).map((l) => ({ type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: l.points.filter(validPoint).map((p) => [Number(p.lng), Number(p.lat)]) } })) };
    const apply = () => {
      try {
        const src = map.getSource('trip');
        if (src) src.setData(data);
        else { map.addSource('trip', { type: 'geojson', data }); map.addLayer({ id: 'trip-line', type: 'line', source: 'trip', paint: { 'line-color': '#e8590c', 'line-width': 4, 'line-dasharray': [2, 1.5] } }); }
      } catch { /* style not ready yet: the pins and the list still show the trip */ }
    };
    if (map.isStyleLoaded && map.isStyleLoaded()) apply(); else map.once?.('load', apply);
    return undefined;
  }, [lines, ready]);

  if (failed) return fallback;
  return <div ref={box} className="geomap" role="region" aria-label={label || 'Map'} data-testid="geomap" style={{ height, width: '100%', borderRadius: 12, overflow: 'hidden', background: '#e8f1ea' }} />;
}
