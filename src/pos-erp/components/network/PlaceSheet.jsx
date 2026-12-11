// src/pos-erp/components/network/PlaceSheet.jsx
// Add or change one of MY places (shop, store, yard). A map pin is required: the pin is how distance and delivery are worked out later.
// Other businesses are only ever shown the town and county, never the pin or the address words (the database decides that).
import React, { useState } from 'react';
import { Crosshair, Loader2, Save } from 'lucide-react';
import Sheet, { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, Toggle, primaryBtn, ghostBtn } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError, parseCoordinate } from '../../utils/networkHelpers';

/** place: one entry of network_my_locations (to edit) or null (to add). hasOthers: the business already has a place. */
export default function PlaceSheet({ place, hasOthers, onClose, onSaved }) {
  const [label, setLabel] = useState(place?.label || '');
  const [county, setCounty] = useState(place?.county || '');
  const [town, setTown] = useState(place?.town || '');
  const [address, setAddress] = useState(place?.address_text || '');
  const [lat, setLat] = useState(place ? String(place.latitude) : '');
  const [lng, setLng] = useState(place ? String(place.longitude) : '');
  const [source, setSource] = useState(place?.geocode_source || 'PIN');
  const [isDefault, setIsDefault] = useState(place ? !!place.is_default : !hasOthers);
  const [dispatch, setDispatch] = useState(place ? !!place.is_dispatch_point : !hasOthers);
  const [locating, setLocating] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const lockedDefault = !!place?.is_default;   // the default cannot be switched off here: choose another place as the default instead

  const useMyLocation = () => {
    if (!navigator.geolocation) return setErr('This phone cannot share its location. Type the numbers instead.');
    setErr(null); setLocating(true);
    navigator.geolocation.getCurrentPosition(
      (p) => { setLat(String(Math.round(p.coords.latitude * 1e6) / 1e6)); setLng(String(Math.round(p.coords.longitude * 1e6) / 1e6)); setSource('PIN'); setLocating(false); },
      () => { setLocating(false); setErr('Could not get your location. Allow location for this site, or type the numbers instead.'); },
      { enableHighAccuracy: true, timeout: 15000 },
    );
  };

  const save = singleFlight(`place-${place?.id || 'new'}`, async () => {
    setErr(null);
    if (!label.trim()) return setErr('Give the place a name, for example “Main shop”.');
    const la = parseCoordinate(lat, 'lat'); if (la.error) return setErr(la.error);
    const lo = parseCoordinate(lng, 'lng'); if (lo.error) return setErr(lo.error);
    setBusy(true);
    try {
      await networkService.saveLocation({
        id: place?.id, label: label.trim(), latitude: la.value, longitude: lo.value, addressText: address.trim(), county: county.trim(), town: town.trim(),
        isDefault, isDispatchPoint: dispatch, geocodeSource: source,
      });
      onSaved?.(); onClose();
    } catch (e) { setErr(mapNetworkError(e).message); } finally { setBusy(false); }
  });

  return (
    <Sheet title={place ? 'Change place' : 'Add a place'} onClose={onClose}>
      {err && <Notice tone="bad">{err}</Notice>}
      <Field label="Name of the place"><input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} placeholder="Main shop" className={fieldClass} /></Field>
      <Field label="Town" hint="Other businesses see the town and county only."><input value={town} maxLength={60} onChange={(e) => setTown(e.target.value)} placeholder="Kikuyu" className={fieldClass} /></Field>
      <Field label="County"><input value={county} maxLength={60} onChange={(e) => setCounty(e.target.value)} placeholder="Kiambu" className={fieldClass} /></Field>
      <Field label="Address in words (private)" hint="For example: opposite the market. Not shown to other businesses."><input value={address} maxLength={300} onChange={(e) => setAddress(e.target.value)} className={fieldClass} /></Field>
      <button type="button" className={`${ghostBtn} mb-3`} onClick={useMyLocation} disabled={locating}>
        {locating ? <Loader2 size={16} className="animate-spin" /> : <Crosshair size={16} />} Use my location (stand at the place)
      </button>
      <div className="grid grid-cols-2 gap-2">
        <Field label="Latitude"><input inputMode="decimal" value={lat} onChange={(e) => { setLat(e.target.value); setSource('MANUAL'); }} placeholder="-1.2921" className={fieldClass} /></Field>
        <Field label="Longitude"><input inputMode="decimal" value={lng} onChange={(e) => { setLng(e.target.value); setSource('MANUAL'); }} placeholder="36.8219" className={fieldClass} /></Field>
      </div>
      <Toggle on={isDefault} onChange={setIsDefault} disabled={lockedDefault} title="This is my main place" hint={lockedDefault ? 'To change the main place, open another place and make it the main one.' : 'Its town and county are shown on your business profile.'} />
      <Toggle on={dispatch} onChange={setDispatch} title="I send goods from here" hint="Deliveries to buyers start from places marked like this." />
      <button type="button" className={`${primaryBtn} mt-3`} disabled={busy} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Save size={16} />} Save place</button>
    </Sheet>
  );
}
