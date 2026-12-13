// src/pos-erp/components/market/MarketPlacesCard.jsx
// Which of my places are shown on Umova Market. The places themselves (name, town, pin) are typed once, in My Business Profile > My places.
// Here the owner only chooses: show it or not, what kind it is, share its pin or not, and a short note. The main place is the shop itself.
import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice } from '../CardKit';
import { Toggle, ghostBtn, primaryBtn, useLoad } from '../network/networkKit';
import { fieldClass } from '../workspace/Sheet';
import { marketService } from '../../services/marketService';
import { mapMarketError } from '../../utils/marketHelpers';

const KINDS = [['BRANCH', 'Branch'], ['WAREHOUSE', 'Warehouse'], ['COLLECTION_POINT', 'Collection point']];

function Row({ p, canEdit, onSaved }) {
  const [f, setF] = useState({ kind: p.kind, is_public: p.is_public, share_pin: p.share_pin, note: p.note || '' });
  const [busy, setBusy] = useState(false), [msg, setMsg] = useState(null);
  useEffect(() => setF({ kind: p.kind, is_public: p.is_public, share_pin: p.share_pin, note: p.note || '' }), [p]);
  const save = async () => {
    setBusy(true); setMsg(null);
    try { await marketService.setPlace(p.location_id, f); setMsg({ ok: true, t: 'Saved.' }); onSaved(); } catch (e) { setMsg({ ok: false, t: mapMarketError(e).message }); } finally { setBusy(false); }
  };
  return (
    <li className="border border-[#E3DBB8] rounded-xl p-3 bg-white" data-place={p.label}>
      <p className="text-[13px] font-bold text-[#23382B]">{p.label} <span className="font-normal text-[#8B8766]">{[p.town, p.county].filter(Boolean).join(', ') || 'no town yet'}</span></p>
      {p.is_main ? <p className="text-[12px] text-[#5E6350]">Main place: this is the shop itself. Change it in My Business Profile.</p> : (
        <div>
          <label className="block text-[12px] mt-2">Kind of place
            <select aria-label={`Kind of ${p.label}`} className={fieldClass} value={f.kind} disabled={!canEdit} onChange={(e) => setF({ ...f, kind: e.target.value })}>{KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
          <Toggle on={f.is_public} onChange={(v) => setF({ ...f, is_public: v, share_pin: v ? f.share_pin : false })} disabled={!canEdit} title={`Show ${p.label} on Umova Market`} hint="Shoppers see its name, kind, town and note." />
          {f.is_public && <Toggle on={f.share_pin} onChange={(v) => setF({ ...f, share_pin: v })} disabled={!canEdit} title={`Show ${p.label} on the map`} hint="Shown to about 100 metres. Off: no pin, no distance." />}
          <label className="block text-[12px] mt-2">Note for shoppers
            <input aria-label={`Note for ${p.label}`} className={fieldClass} maxLength={200} value={f.note} disabled={!canEdit} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="Ground floor, next to the pharmacy" /></label>
          {canEdit && <button type="button" className={`${primaryBtn} mt-2 !w-auto !px-4`} disabled={busy} onClick={save}>{busy ? 'Saving…' : `Save ${p.label}`}</button>}
          {msg && <p className={`mt-1 text-[12px] ${msg.ok ? 'text-[#1F6B45]' : 'text-[#9A3B2E]'}`} role="status">{msg.t}</p>}
        </div>)}
    </li>
  );
}

export default function MarketPlacesCard({ canEdit }) {
  const d = useLoad(() => marketService.myPlaces(), []);
  const items = d.data?.items || [];
  return (
    <section className="mt-6" aria-label="Places shown on Umova Market">
      <h2 className="text-[14px] font-bold text-[#23382B]">Other places on Umova Market</h2>
      <p className="text-[12px] text-[#5E6350] mb-2">Branches, warehouses and collection points. Add or edit them in <Link className="underline font-semibold" to="/pos/network/profile">My Business Profile</Link>; choose here which ones shoppers can see.</p>
      {d.error && <Notice tone="bad">{mapMarketError(d.error).message}</Notice>}
      {!d.error && items.filter((p) => !p.is_main).length === 0 && <p className="text-[12px] text-[#8B8766]">You have no other places yet.</p>}
      <ul className="space-y-2">{items.map((p) => <Row key={p.location_id} p={p} canEdit={canEdit} onSaved={d.reload} />)}</ul>
    </section>
  );
}
