// src/pos-erp/pages/MarketShopPage.jsx
// My Market Shop: how this business appears on Umova Market and how shoppers can receive goods
// (they collect, you deliver, or they bring their own approved transporter). Nothing is shown to shoppers until "Show my shop" is on.
// The business's address words and map pin are never shown: only town, and the pin only if you choose to share it.
import React, { useEffect, useState } from 'react';
import { FitPage, LoadingBlock, Notice } from '../components/CardKit';
import { Field, OfflineBanner, Toggle, primaryBtn, useLoad, useOnline } from '../components/network/networkKit';
import { fieldClass } from '../components/workspace/Sheet';
import { marketService } from '../services/marketService';
import { usePermissions } from '../navigation/PermissionsContext';
import { mapMarketError, profileError } from '../utils/marketHelpers';
import { parseCoordinate } from '../utils/networkHelpers';

const TYPES = ['Supermarket', 'Hardware', 'Pharmacy', 'Electronics', 'Fashion', 'Wholesale', 'Restaurant', 'Shop'];
const blank = { displayName: '', description: '', businessType: 'Shop', county: '', town: '', estate: '', latitude: '', longitude: '', sharePin: false, hours: '', phone: '', showPhone: false,
  collectionEnabled: true, collectionNote: '', deliveryEnabled: false, deliveryFee: '', deliveryNote: '', isPublic: false };
const fromServer = (p) => ({ ...blank, displayName: p.display_name || '', description: p.description || '', businessType: p.business_type || 'Shop', county: p.county || '', town: p.town || '', estate: p.estate || '',
  latitude: p.latitude == null ? '' : String(p.latitude), longitude: p.longitude == null ? '' : String(p.longitude), sharePin: !!p.share_pin, hours: p.opening_hours?.text || '',
  phone: p.phone || '', showPhone: !!p.show_phone, collectionEnabled: !!p.collection_enabled, collectionNote: p.collection_note || '', deliveryEnabled: !!p.delivery_enabled,
  deliveryFee: p.delivery_fee == null ? '' : String(p.delivery_fee), deliveryNote: p.delivery_note || '', isPublic: !!p.is_public });

export default function MarketShopPage() {
  const online = useOnline();
  const { can } = usePermissions();
  const canEdit = can('settings.manage');
  const prof = useLoad(() => marketService.myProfile(), []);
  const [f, setF] = useState(blank);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState(null);
  const [err, setErr] = useState(null);
  useEffect(() => { if (prof.data?.exists) setF(fromServer(prof.data)); }, [prof.data]);
  const set = (k) => (v) => setF((x) => ({ ...x, [k]: v && v.target ? v.target.value : v }));

  const save = async () => {
    setErr(null); setMsg(null);
    const bad = profileError(f); if (bad) return setErr(bad);
    let lat = null, lng = null;
    if (f.latitude !== '' || f.longitude !== '') {
      const a = parseCoordinate(f.latitude, 'lat'), b = parseCoordinate(f.longitude, 'lng');
      if (a.error || b.error) return setErr(a.error || b.error);
      lat = a.value; lng = b.value;
    }
    setBusy(true);
    try {
      await marketService.saveProfile({ ...f, latitude: lat, longitude: lng, openingHours: f.hours.trim() ? { text: f.hours.trim() } : {} });
      setMsg('Saved.'); await prof.reload();
    } catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };

  return (
    <FitPage title="My Market Shop" subtitle="How your shop appears on Umova Market.">
      {!online && <OfflineBanner />}
      {prof.loading && !prof.data ? <LoadingBlock /> : (
        <div className="max-w-xl">
          {err && <Notice tone="bad">{err}</Notice>}
          {msg && <Notice tone="good">{msg}</Notice>}
          {!canEdit && <Notice tone="gold">Only the owner or a manager can change these settings.</Notice>}
          <fieldset disabled={!canEdit || busy} className="space-y-1">
            <Field label="Shop name"><input aria-label="Shop name" className={fieldClass} value={f.displayName} onChange={set('displayName')} maxLength={80} /></Field>
            <Field label="Type of business"><select aria-label="Type of business" className={fieldClass} value={f.businessType} onChange={set('businessType')}>{TYPES.map((t) => <option key={t}>{t}</option>)}</select></Field>
            <Field label="About your shop (optional)"><textarea aria-label="About your shop" className={fieldClass + ' py-2'} rows={2} value={f.description} onChange={set('description')} maxLength={500} /></Field>
            <div className="grid grid-cols-2 gap-2">
              <Field label="Town or area" hint="Shown to shoppers"><input aria-label="Town or area" className={fieldClass} value={f.town} onChange={set('town')} /></Field>
              <Field label="County"><input aria-label="County" className={fieldClass} value={f.county} onChange={set('county')} /></Field>
            </div>
            <Field label="Estate or street (optional)"><input aria-label="Estate or street" className={fieldClass} value={f.estate} onChange={set('estate')} /></Field>
            <Field label="Opening hours (optional)"><input aria-label="Opening hours" className={fieldClass} value={f.hours} onChange={set('hours')} placeholder="Mon to Sat 8am to 7pm" /></Field>
            <Field label="Shop phone"><input aria-label="Shop phone" inputMode="tel" className={fieldClass} value={f.phone} onChange={set('phone')} /></Field>
            <Toggle on={f.showPhone} onChange={set('showPhone')} title="Show my phone to shoppers" hint="Off: shoppers never see it" />

            <h2 className="pt-3 text-[13px] font-bold text-[#23382B]">How shoppers can receive goods</h2>
            <Toggle on={f.collectionEnabled} onChange={set('collectionEnabled')} title="Shoppers can collect" hint="Also needed when a shopper sends their own transporter: the goods are handed over at your shop" />
            {f.collectionEnabled && <Field label="Pickup note (shown only after you accept an order)"><input aria-label="Pickup note" className={fieldClass} value={f.collectionNote} onChange={set('collectionNote')} placeholder="Gate B, ask for the pickup desk" /></Field>}
            <Toggle on={f.deliveryEnabled} onChange={set('deliveryEnabled')} title="I deliver" hint="With your own vehicle or rider" />
            {f.deliveryEnabled && (<>
              <Field label="Delivery fee (KES)" hint="Leave empty to agree the fee with each shopper. We never guess a fee for you."><input aria-label="Delivery fee" inputMode="decimal" className={fieldClass} value={f.deliveryFee} onChange={set('deliveryFee')} /></Field>
              <Field label="Delivery note (optional)"><input aria-label="Delivery note" className={fieldClass} value={f.deliveryNote} onChange={set('deliveryNote')} /></Field>
            </>)}

            <h2 className="pt-3 text-[13px] font-bold text-[#23382B]">Distance from you</h2>
            <p className="text-[11.5px] text-[#8B8766]">Transporters near you are found using your location. It stays private unless you choose to show your pin.</p>
            <div className="grid grid-cols-2 gap-2">
              <Field label="Latitude"><input aria-label="Latitude" inputMode="decimal" className={fieldClass} value={f.latitude} onChange={set('latitude')} placeholder="-1.2864" /></Field>
              <Field label="Longitude"><input aria-label="Longitude" inputMode="decimal" className={fieldClass} value={f.longitude} onChange={set('longitude')} placeholder="36.8172" /></Field>
            </div>
            <Toggle on={f.sharePin} onChange={set('sharePin')} title="Show my pin on the map" hint="Rounded to about 100 m. Off: only your town is shown" />

            <h2 className="pt-3 text-[13px] font-bold text-[#23382B]">Visibility</h2>
            <Toggle on={f.isPublic} onChange={set('isPublic')} title="Show my shop on Umova Market" hint="Off: nothing of yours is visible to shoppers" />
          </fieldset>
          {canEdit && <button type="button" className={primaryBtn + ' mt-4'} disabled={busy || !online} onClick={save}>{busy ? 'Saving…' : 'Save shop settings'}</button>}
        </div>)}
    </FitPage>
  );
}
