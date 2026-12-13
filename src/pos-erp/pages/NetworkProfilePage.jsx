// src/pos-erp/pages/NetworkProfilePage.jsx
// My Business Profile (network): how this business appears to other businesses, where it is, and whether it is verified.
// Everything here is the business's own choice. Verification is decided by Umova staff, never by this screen.
import React, { useEffect, useState } from 'react';
import { BadgeCheck, Loader2, MapPin, Pencil, Plus, Save, Store, Trash2 } from 'lucide-react';
import { FitPage, DataCard, Notice, LoadingBlock, EmptyBlock, Pill, formCard, TextBtn } from '../components/CardKit';
import { Field, OfflineBanner, Toggle, ghostBtn, primaryBtn, useLoad, useOnline } from '../components/network/networkKit';
import { fieldClass } from '../components/workspace/Sheet';
import PlaceSheet from '../components/network/PlaceSheet';
import VerifySheet from '../components/network/VerifySheet';
import { usePermissions } from '../navigation/PermissionsContext';
import { networkService } from '../services/networkService';
import { singleFlight } from '../utils/singleFlight';
import { statusFromPlaces, locationStatusInfo } from '../utils/locationSetup';
import { DAYS, rowsFromHours, hasWeek, validateRows, hoursValue } from '../utils/openingHours';
import { TRADE_ROLES, mapNetworkError, parseFreeDelivery, typesFromText, verificationText } from '../utils/networkHelpers';

function ProfileForm({ profile, canEdit, onSaved }) {
  const [name, setName] = useState(profile.display_name || '');
  const [about, setAbout] = useState(profile.description || '');
  const [types, setTypes] = useState((profile.business_types || []).join(', '));
  const [roles, setRoles] = useState(profile.trade_roles || []);
  const [listed, setListed] = useState(!!profile.public_listing);
  const [phone, setPhone] = useState(!!profile.contact_visibility?.phone);
  const [rows, setRows] = useState(() => rowsFromHours(profile.opening_hours));
  const [note, setNote] = useState(hasWeek(profile.opening_hours) ? (profile.opening_hours?.note || '') : (profile.opening_hours?.text || ''));   // an old free-text entry stays as the note
  const setRow = (key, patch) => setRows((rs) => rs.map((r) => (r.key === key ? { ...r, ...patch } : r)));
  const copyMonday = () => setRows((rs) => rs.map((r, i) => (i === 0 || i > 4 ? r : { ...r, open: rs[0].open, from: rs[0].from, to: rs[0].to })));
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState(null);   // { tone, text }
  const toggleRole = (v) => setRoles((rs) => (rs.includes(v) ? rs.filter((r) => r !== v) : [...rs, v]));

  const save = singleFlight('profile-save', async () => {
    setMsg(null);
    if (name.trim().length < 2) return setMsg({ tone: 'bad', text: 'The business name must be at least 2 letters.' });
    const bad = validateRows(rows); if (bad) return setMsg({ tone: 'bad', text: bad });
    setBusy(true);
    try {
      await networkService.saveProfile({
        displayName: name.trim(), description: about.trim(), businessTypes: typesFromText(types), tradeRoles: roles, publicListing: listed,
        contactVisibility: { phone }, openingHours: hoursValue(rows, note),
      });
      setMsg({ tone: 'good', text: 'Saved.' }); onSaved?.();
    } catch (e) { setMsg({ tone: 'bad', text: mapNetworkError(e).message }); } finally { setBusy(false); }
  });

  return (
    <div className={formCard}>
      <h2 className="text-[13px] font-bold text-[#23382B] mb-2">About my business</h2>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      <Field label="Business name shown to others"><input value={name} maxLength={80} disabled={!canEdit} onChange={(e) => setName(e.target.value)} className={fieldClass} /></Field>
      <Field label="What you do" hint="A few words other businesses will read."><textarea value={about} maxLength={600} disabled={!canEdit} onChange={(e) => setAbout(e.target.value)} rows={3} className={`${fieldClass} py-2`} /></Field>
      <Field label="Kind of business" hint="Separate with commas, for example Wholesaler, Distributor."><input value={types} disabled={!canEdit} onChange={(e) => setTypes(e.target.value)} className={fieldClass} /></Field>
      <div className="mb-3">
        <span className="block text-[12px] font-bold text-[#4B5646] mb-1">On the network I…</span>
        {TRADE_ROLES.map((r) => <Toggle key={r.value} on={roles.includes(r.value)} disabled={!canEdit} onChange={() => toggleRole(r.value)} title={r.label} />)}
      </div>
      <div className="mb-3" data-hours>
        <span className="block text-[12px] font-bold text-[#4B5646] mb-1">Opening hours (Kenya time)</span>
        <p className="text-[11px] text-[#6B7566] mb-1">Shoppers can filter for shops that are open now. A day left off is shown as closed. For after midnight, close at an earlier time than you open.</p>
        {DAYS.map(([key, name]) => { const r = rows.find((x) => x.key === key); return (
          <div key={key} className="flex items-center gap-2 mb-1" data-day={key}>
            <span className="w-[84px] text-[12px]">{name}</span>
            <label className="flex items-center gap-1 text-[12px] w-[64px]"><input type="checkbox" aria-label={`${name} open`} checked={r.open} disabled={!canEdit} onChange={(e) => setRow(key, { open: e.target.checked })} />{r.open ? 'Open' : 'Closed'}</label>
            {r.open && <>
              <input type="time" aria-label={`${name} opens`} value={r.from} disabled={!canEdit} onChange={(e) => setRow(key, { from: e.target.value })} className={fieldClass} />
              <span>–</span>
              <input type="time" aria-label={`${name} closes`} value={r.to === '24:00' ? '23:59' : r.to} disabled={!canEdit} onChange={(e) => setRow(key, { to: e.target.value })} className={fieldClass} />
            </>}
          </div>); })}
        {canEdit && <button type="button" className={ghostBtn} onClick={copyMonday}>Copy Monday to Tuesday–Friday</button>}
      </div>
      <Field label="Note about opening times" hint="For example: closed on public holidays."><input value={note} maxLength={120} disabled={!canEdit} onChange={(e) => setNote(e.target.value)} className={fieldClass} /></Field>
      <Toggle on={listed} disabled={!canEdit} onChange={setListed} title="Let any business see my profile" hint="Off: only businesses you are connected with can open it." />
      <Toggle on={phone} disabled={!canEdit} onChange={setPhone} title="Show my phone number on my profile" hint="Off by default." />
      {canEdit && <button type="button" className={`${primaryBtn} mt-3`} disabled={busy} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Save size={16} />} Save profile</button>}
    </div>
  );
}

// How buyers get goods from me: may they collect, and from what order value delivery is free (I bear it). The price of delivery itself is set by Umova, not here.
function DeliveryForm({ settings, canEdit, onSaved }) {
  const [collect, setCollect] = useState(!!settings.collection_allowed_effective);
  const [free, setFree] = useState(settings.free_delivery_threshold == null ? '' : String(settings.free_delivery_threshold));
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState(null);
  const save = singleFlight('delivery-save', async () => {
    setMsg(null);
    const f = parseFreeDelivery(free);
    if (f.error) return setMsg({ tone: 'bad', text: f.error });
    setBusy(true);
    try { await networkService.saveDeliverySettings({ collectionAllowed: collect, freeDeliveryThreshold: f.value }); setMsg({ tone: 'good', text: 'Saved.' }); onSaved?.(); }
    catch (e) { setMsg({ tone: 'bad', text: mapNetworkError(e).message }); } finally { setBusy(false); }
  });
  return (
    <div className={formCard}>
      <h2 className="text-[13px] font-bold text-[#23382B] mb-2">Delivery and collection</h2>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {!settings.has_dispatch_point && <Notice tone="warn">Buyers cannot get a delivery price from you yet. Mark one of your places as “Sends goods” so we know where deliveries start.</Notice>}
      <Toggle on={collect} disabled={!canEdit} onChange={setCollect} title="Buyers may collect from me" hint="Off: buyers must ask for delivery." />
      <Field label="Free delivery from (KES)" hint="Orders of goods worth this much or more get free delivery and you pay the delivery. Leave empty for none.">
        <input inputMode="decimal" value={free} disabled={!canEdit} onChange={(e) => setFree(e.target.value.replace(/[^0-9.,]/g, ''))} placeholder="No free delivery" className={fieldClass} />
      </Field>
      {canEdit && <button type="button" className={`${primaryBtn} mt-3`} disabled={busy} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Save size={16} />} Save delivery choices</button>}
    </div>
  );
}

export default function NetworkProfilePage() {
  const online = useOnline();
  const { can } = usePermissions();
  const canEdit = can('settings.manage');
  const profile = useLoad(() => networkService.myProfile(), []);
  const places = useLoad(() => networkService.myLocations(), []);
  const verification = useLoad(() => networkService.myVerification(), []);
  const delivery = useLoad(() => networkService.myDeliverySettings(), []);
  const [sheet, setSheet] = useState(null);   // { place } | 'verify'
  const [err, setErr] = useState(null);
  const [busyId, setBusyId] = useState(null);

  // a short note on the page after a withdraw or removal; cleared when the next thing happens
  useEffect(() => { if (!err) return undefined; const t = setTimeout(() => setErr(null), 8000); return () => clearTimeout(t); }, [err]);

  const act = async (id, fn) => {
    if (busyId) return;
    setBusyId(id); setErr(null);
    try { await fn(); await Promise.all([places.reload(), profile.reload(), verification.reload(), delivery.reload()]); }
    catch (e) { setErr(mapNetworkError(e).message); } finally { setBusyId(null); }
  };

  const list = places.data || [];
  const v = verificationText(verification.data);
  const loading = (profile.loading && !profile.data) || (places.loading && !places.data) || (verification.loading && !verification.data);
  const failed = (profile.error && !profile.data) || (places.error && !places.data) || (verification.error && !verification.data);
  const reloadAll = () => { profile.reload(); places.reload(); verification.reload(); };

  return (
    <FitPage title="My Business Profile" icon={Store} subtitle="How other businesses see you, and where you are.">
      {!online && <OfflineBanner />}
      {err && <Notice tone="bad">{err}</Notice>}
      {loading ? <LoadingBlock />
        : failed ? <Notice>{mapNetworkError(profile.error || places.error || verification.error).message} <button type="button" className="underline font-semibold ml-1" onClick={reloadAll}>Try again</button></Notice>
        : (
          <>
            {!canEdit && <Notice tone="warn">You can look at this page. Only the owner or a manager can change it.</Notice>}
            <ProfileForm key={profile.data.tenant} profile={profile.data} canEdit={canEdit} onSaved={profile.reload} />

            {(() => {
              const st = statusFromPlaces(list), info = locationStatusInfo(st);
              const main = list.find((x) => x.id === st.place_id);
              return (
                <div className={formCard} data-location-status={st.status}>
                  <div className="flex items-center justify-between gap-2 mb-1">
                    <h2 className="text-[13px] font-bold text-[#23382B] flex items-center gap-1.5"><MapPin size={15} className="text-[#2E7D52]" /> Business location</h2>
                    <Pill tone={info.tone}>{info.label}</Pill>
                  </div>
                  <p className="text-[12px] text-[#6F7461]">{info.detail}</p>
                  {canEdit && <button type="button" className={`${st.status === 'SAVED' ? ghostBtn : primaryBtn} mt-3 min-h-[48px]`} onClick={() => setSheet({ place: main || null })}>{info.action}</button>}
                </div>
              );
            })()}

            <div className={formCard}>
              <div className="flex items-center justify-between gap-2 mb-2">
                <h2 className="text-[13px] font-bold text-[#23382B]">My places</h2>
                {canEdit && <TextBtn onClick={() => setSheet({ place: null })}><Plus size={14} /> Add a place</TextBtn>}
              </div>
              {list.length === 0 ? (
                <EmptyBlock><p>No places yet.</p><p className="mt-1 text-[12px]">Add your shop or store with a map pin. Other businesses will only see the town and county.</p></EmptyBlock>
              ) : (
                <div className="grid gap-2">
                  {list.map((p) => (
                    <DataCard key={p.id} title={p.label} subtitle={[p.town, p.county].filter(Boolean).join(', ') || 'No town yet'}
                      pill={p.is_default ? { tone: 'good', label: 'Main' } : undefined}
                      metrics={[{ label: 'Sends goods', value: p.is_dispatch_point ? 'Yes' : 'No' }, { label: 'Pin', value: p.verified_at ? 'Checked' : 'Not checked yet', tone: p.verified_at ? 'good' : 'muted' }]}
                      actions={canEdit ? (
                        <>
                          <TextBtn onClick={() => setSheet({ place: p })} title="Change"><Pencil size={13} /> Change</TextBtn>
                          {!p.is_default && <TextBtn disabled={!!busyId} onClick={() => act(p.id, () => networkService.saveLocation({ id: p.id, label: p.label, latitude: p.latitude, longitude: p.longitude, addressText: p.address_text, county: p.county, town: p.town, isDefault: true, isDispatchPoint: p.is_dispatch_point, geocodeSource: p.geocode_source }))}>Make main</TextBtn>}
                          <TextBtn tone="danger" disabled={!!busyId} onClick={() => act(p.id, () => networkService.removeLocation(p.id))}><Trash2 size={13} /> Remove</TextBtn>
                        </>
                      ) : undefined}>
                      <div className="mt-1 flex items-center gap-1 text-[10.5px] text-[#8B8766]"><MapPin size={11} /> Pin saved</div>
                    </DataCard>
                  ))}
                </div>
              )}
            </div>

            {delivery.data && <DeliveryForm key={`${delivery.data.collection_allowed_effective}-${delivery.data.free_delivery_threshold}-${delivery.data.has_dispatch_point}`} settings={delivery.data} canEdit={canEdit} onSaved={delivery.reload} />}

            <div className={formCard}>
              <div className="flex items-center justify-between gap-2 mb-1">
                <h2 className="text-[13px] font-bold text-[#23382B] flex items-center gap-1.5"><BadgeCheck size={15} className="text-[#2E7D52]" /> Verification</h2>
                <Pill tone={v.tone}>{v.text}</Pill>
              </div>
              {v.detail && <p className="text-[12px] text-[#6F7461]">{v.detail}</p>}
              {!v.detail && v.canApply && <p className="text-[12px] text-[#6F7461]">A “Verified” badge tells other businesses you have shown proof that you are real.</p>}
              {canEdit && v.canApply && <button type="button" className={`${ghostBtn} mt-3`} onClick={() => setSheet('verify')}>Apply to be verified</button>}
              {canEdit && v.canWithdraw && <button type="button" className={`${ghostBtn} mt-3`} disabled={!!busyId} onClick={() => act('withdraw', () => networkService.withdrawVerification())}>Withdraw my request</button>}
            </div>
          </>
        )}
      {sheet && sheet !== 'verify' && <PlaceSheet place={sheet.place} hasOthers={list.length > 0} onClose={() => setSheet(null)} onSaved={() => { places.reload(); profile.reload(); }} />}
      {sheet === 'verify' && <VerifySheet onClose={() => setSheet(null)} onSaved={() => { verification.reload(); profile.reload(); }} />}
    </FitPage>
  );
}
