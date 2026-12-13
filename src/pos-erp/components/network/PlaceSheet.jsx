// src/pos-erp/components/network/PlaceSheet.jsx
// Add or change one of MY places (shop, store, yard), or set the business location the first time. Phone-first: "Use my phone location", check the pin on the map,
// drag it or tap the map if it is not on your door, save. Nobody ever types or sees latitude and longitude. A pin is required and is never a guessed default.
// Other businesses are only ever shown the town and county, never the pin or the address words; shoppers see a pin only if the owner shares it on Umova Market.
import React, { useState } from 'react';
import { Crosshair, Loader2, Save, LocateFixed, CheckCircle2 } from 'lucide-react';
import Sheet, { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, Toggle, primaryBtn, ghostBtn } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError } from '../../utils/networkHelpers';
import { gpsErrorMessage, accuracyInfo, locate, isPinConfirmed } from '../../utils/locationSetup';
import GeoMap from '../market/GeoMap';
import { validPoint } from '../../utils/mapKit';

/** place: one entry of network_my_locations (to edit) or null (to add). hasOthers: the business already has a place. */
export default function PlaceSheet({ place, hasOthers, onClose, onSaved }) {
  const first = !place && !hasOthers;                                  // the very first place = "Set business location"
  const [label, setLabel] = useState(place?.label || '');
  const [county, setCounty] = useState(place?.county || '');
  const [town, setTown] = useState(place?.town || '');
  const [area, setArea] = useState(place?.area_text || '');
  const [landmark, setLandmark] = useState(place?.landmark || '');
  const [address, setAddress] = useState(place?.address_text || '');
  const orig = place && validPoint({ lat: place.latitude, lng: place.longitude }) ? { lat: Number(place.latitude), lng: Number(place.longitude) } : null;
  const [pin, setPin] = useState(orig);                                // { lat, lng } or null: never a default Nairobi pin
  const [gps, setGps] = useState(null);                                // { accuracy } while the pin is exactly what the phone gave
  const [moved, setMoved] = useState(false);                           // the owner placed or moved the pin by hand
  const [rightClicked, setRightClicked] = useState(false);
  const [recenter, setRecenter] = useState(0);
  const [note, setNote] = useState(null);                              // { tone, text } about the last location attempt
  const [isDefault, setIsDefault] = useState(place ? !!place.is_default : !hasOthers);
  const [dispatch, setDispatch] = useState(place ? !!place.is_dispatch_point : !hasOthers);
  const [locating, setLocating] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const lockedDefault = !!place?.is_default;   // the default cannot be switched off here: choose another place as the default instead
  const unchanged = !!(orig && pin && Math.abs(orig.lat - pin.lat) < 1e-6 && Math.abs(orig.lng - pin.lng) < 1e-6);
  const needsCheck = !!(place && !place.pin_confirmed_at && unchanged && !rightClicked && !gps);

  const useMyLocation = async () => {
    setErr(null); setNote(null); setLocating(true);
    try {
      const p = await locate();
      setPin({ lat: p.lat, lng: p.lng }); setGps({ accuracy: p.accuracy }); setMoved(false); setRightClicked(false); setRecenter((n) => n + 1);
      const a = accuracyInfo(p.accuracy);
      setNote({ tone: a.ok ? 'good' : 'warn', text: a.text || 'Found you. Check the pin is on your shop.' });
    } catch (e) {
      setNote({ tone: 'bad', text: gpsErrorMessage(e, { secure: typeof window === 'undefined' || window.isSecureContext !== false, supported: !e?.unsupported && typeof navigator !== 'undefined' && !!navigator.geolocation }) });
    } finally { setLocating(false); }
  };
  const place_ = (la, lo) => { setPin({ lat: la, lng: lo }); setGps(null); setMoved(true); setNote(null); };

  const save = singleFlight(`place-${place?.id || 'new'}`, async () => {
    setErr(null);
    if (!label.trim()) return setErr('Give the place a name, for example “Main shop”.');
    if (!pin) return setErr('Put the pin on the map first: use your phone location, or tap the map on your shop door.');
    setBusy(true);
    try {
      await networkService.saveLocation({
        id: place?.id, label: label.trim(), latitude: pin.lat, longitude: pin.lng, addressText: address.trim(), county: county.trim(), town: town.trim(),
        areaText: area.trim(), landmark: landmark.trim(), isDefault, isDispatchPoint: dispatch, geocodeSource: 'PIN',
        gpsAccuracyM: gps ? gps.accuracy : (unchanged ? (place?.gps_accuracy_m ?? null) : null),
        pinConfirmed: isPinConfirmed({ moved, fromGps: !!gps, accuracy: gps?.accuracy, clickedRight: rightClicked, alreadyConfirmedUnchanged: !!(place?.pin_confirmed_at && unchanged) }),
      });
      onSaved?.(); onClose();
    } catch (e) { setErr(mapNetworkError(e).message); } finally { setBusy(false); }
  });

  return (
    <Sheet title={first ? 'Set business location' : place ? 'Change place' : 'Add a place'} onClose={onClose}>
      {err && <Notice tone="bad">{err}</Notice>}
      <p className="text-[12px] text-[#5E6350] mb-2">Stand at your shop and tap the button. Check the pin is on your door, move it if it is not, then save. The pin is private: other businesses and shoppers only see it if you choose to share it.</p>
      <button type="button" className={`${primaryBtn} mb-2 min-h-[48px]`} onClick={useMyLocation} disabled={locating}>
        {locating ? <Loader2 size={18} className="animate-spin" /> : <Crosshair size={18} />} {locating ? 'Finding your location…' : pin ? 'Use my current location' : 'Use my phone location'}
      </button>
      {note && <Notice tone={note.tone}>{note.text}</Notice>}
      <GeoMap label="Your shop on the map" height={280} zoom={pin ? 17 : 12} follow recenter={recenter}
        center={pin || undefined}
        markers={pin ? [{ id: 'mine', kind: 'mine', draggable: true, lat: pin.lat, lng: pin.lng, label: 'Your shop. Drag to move it.' }] : []}
        onPick={place_} onMarkerDrag={(_, la, lo) => place_(la, lo)}
        fallback={<p className="text-[12px] text-[#8B8766] mb-1">The map could not load. Use your phone location to place the pin.</p>} />
      <div className="flex flex-wrap items-center gap-2 mt-2 mb-1">
        <button type="button" className={ghostBtn} onClick={() => setRecenter((n) => n + 1)} disabled={!pin}><LocateFixed size={15} /> Centre map on pin</button>
        {needsCheck && <button type="button" className={ghostBtn} onClick={() => setRightClicked(true)}><CheckCircle2 size={15} /> This pin is on my shop</button>}
      </div>
      <p className="text-[12px] mb-3" role="status" data-pin-state>
        {!pin ? 'No pin yet. Use your phone location, or tap the map on your shop door.'
          : needsCheck ? 'Pin placed. Please check it is on your shop, then tap “This pin is on my shop”, or move it.'
            : 'Pin placed on the map. Drag it, or tap the map, to move it.'}
      </p>
      <Field label="Name of the place" hint="Your shop or business name, or a label such as “Main shop”."><input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} placeholder="Main shop" className={fieldClass} /></Field>
      <Field label="County"><input value={county} maxLength={60} onChange={(e) => setCounty(e.target.value)} placeholder="Kiambu" className={fieldClass} /></Field>
      <Field label="Town" hint="Other businesses see the town and county only."><input value={town} maxLength={60} onChange={(e) => setTown(e.target.value)} placeholder="Kikuyu" className={fieldClass} /></Field>
      <Field label="Estate, market, street or shopping centre"><input value={area} maxLength={80} onChange={(e) => setArea(e.target.value)} placeholder="Kikuyu Market" className={fieldClass} /></Field>
      <Field label="Nearby landmark (optional)"><input value={landmark} maxLength={100} onChange={(e) => setLandmark(e.target.value)} placeholder="Next to the Equity Bank" className={fieldClass} /></Field>
      <Field label="Extra directions (private, optional)" hint="For example: second floor, blue door. Not shown to other businesses."><input value={address} maxLength={300} onChange={(e) => setAddress(e.target.value)} className={fieldClass} /></Field>
      <Toggle on={isDefault} onChange={setIsDefault} disabled={lockedDefault} title="This is my main place" hint={lockedDefault ? 'To change the main place, open another place and make it the main one.' : 'Its town and county are shown on your profile.'} />
      <Toggle on={dispatch} onChange={setDispatch} title="I send goods from here" hint="Deliveries to buyers start from places marked like this." />
      <button type="button" className={`${primaryBtn} mt-3 min-h-[48px]`} disabled={busy} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Save size={16} />} Save business location</button>
    </Sheet>
  );
}
