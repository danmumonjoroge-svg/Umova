// Stand-in for maplibre-gl in the jsdom tests: records the maps and markers so tests can tap the map and read the pins.
const maps = (globalThis.__maps = []);
class Marker { constructor(o) { this.el = o.element; this.opts = o; this.ll = null; this.h = {}; } setLngLat(ll) { this.ll = ll; return this; } getLngLat() { return { lng: this.ll[0], lat: this.ll[1] }; } setDraggable(v) { this.opts.draggable = v; return this; } on(ev, fn) { (this.h[ev] ||= []).push(fn); return this; } fire(ev) { (this.h[ev] || []).forEach((f) => f()); } addTo(m) { m.markers.add(this); m.host.appendChild(this.el); return this; } remove() { this.el.remove(); } getElement() { return this.el; } }
class MapStub {
  constructor(o) { this.opts = o; this.h = {}; this.markers = new Set(); this.host = o.container; maps.push(this); }
  on(ev, fn) { (this.h[ev] ||= []).push(fn); return this; }
  fire(ev, e) { (this.h[ev] || []).forEach((f) => f(e)); }
  addControl() {} fitBounds() {} easeTo(o) { this.lastEase = o; } getBounds() { return { getSouth: () => -1.4, getWest: () => 36.7, getNorth: () => -1.2, getEast: () => 36.9 }; } getZoom() { return 12; }
  remove() { this.removed = true; }
}
class NavigationControl {}
export default { Map: MapStub, Marker, NavigationControl, supported: () => true };
