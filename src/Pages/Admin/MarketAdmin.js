// src/Pages/Admin/MarketAdmin.js
// Umova Market staff desk: shopper ID review, shop verification, shopper problems. Route: /admin/market-admin (approver roles only, see App.js).
// The database answers platform owners only (is_platform_admin(), SQL 0020); this page is just the front.
// Needs SQL 0017 + 0020 applied, and the private 'buyer-ids' bucket (0017) with the staff read policy (0020).
import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from '../../supabaseClient';
import './MarketAdmin.css';

const KIND = { NOT_RECEIVED: 'Not received', WRONG_ITEM: 'Wrong item', DAMAGED: 'Damaged or spoilt', WRONG_PRICE: 'Wrong price', SELLER_CONDUCT: 'Shop behaviour', TRANSPORTER: 'Transporter', OTHER: 'Other' };

// Shop verification and Problems have no database functions yet. Set to true once they exist.
const READY = { ids: true, shops: false, problems: false };

async function call(fn, args) {
  const { data, error } = await supabase.rpc(fn, args || {});
  if (error) throw Object.assign(new Error(error.code === '42501' ? `Not allowed: ${error.message}` : error.message), { code: error.code });
  return data;
}

function useList(fn, args, deps) {
  const [st, setSt] = useState({ items: null, err: '' });
  const reload = useCallback(() => call(fn, args).then((d) => setSt({ items: d.items || [], err: '' }), (e) => setSt({ items: [], err: e.message })), deps); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { reload(); }, [reload]);
  return [st, reload];
}

function Ids({ onChanged }) {
  const [status, setStatus] = useState('PENDING');
  const [st, reload] = useList('market_admin_list_identities', { p_status: status }, [status]);
  const [photo, setPhoto] = useState({}), [why, setWhy] = useState({}), [msg, setMsg] = useState('');
  const see = async (it) => {
    const { data, error } = await supabase.storage.from('buyer-ids').createSignedUrl(it.photo_path, 60);
    setPhoto((p) => ({ ...p, [it.user_id]: error ? 'ERR' : data.signedUrl }));
  };
  const decide = async (it, s) => {
    setMsg('');
    try { await call('market_admin_review_identity', { p_user: it.user_id, p_status: s, p_reason: s === 'REJECTED' ? (why[it.user_id] || '') : null }); await reload(); onChanged(); }
    catch (e) { setMsg(e.message); }
  };
  return (<div>
    <label>Show <select value={status} onChange={(e) => setStatus(e.target.value)} aria-label="ID status">{['PENDING', 'VERIFIED', 'REJECTED'].map((s) => <option key={s}>{s}</option>)}</select></label>
    {st.err && <p role="alert">{st.err}</p>}{msg && <p role="alert">{msg}</p>}
    {!st.err && st.items && st.items.length === 0 && <p>Nothing here.</p>}
    {(st.items || []).map((it) => (
      <div className="mka-box" key={it.user_id} data-id-row={it.user_id}>
        <p><b>{it.full_name}</b> · ID {it.id_number} · {it.phone}</p>
        <p className="mka-dim">Sent {new Date(it.submitted_at).toLocaleString()}{it.reason ? ` · Reason: ${it.reason}` : ''}</p>
        {photo[it.user_id] === 'ERR' ? <p role="alert">Could not open the photo.</p> : photo[it.user_id] ? <img src={photo[it.user_id]} alt="ID photo" className="mka-img" /> : <button className="mka-btn" onClick={() => see(it)}>Open ID photo (60 s link)</button>}
        {it.status === 'PENDING' && <div className="mka-gap">
          <input className="mka-in" aria-label="Reason if rejecting" placeholder="Reason if rejecting (the shopper sees it)" value={why[it.user_id] || ''} onChange={(e) => setWhy({ ...why, [it.user_id]: e.target.value })} />
          <p><button className="mka-btn main" onClick={() => decide(it, 'VERIFIED')}>Approve</button> <button className="mka-btn" onClick={() => decide(it, 'REJECTED')}>Reject</button></p></div>}
      </div>))}
  </div>);
}

function Shops({ onChanged }) {
  const [status, setStatus] = useState('PENDING');
  const [st, reload] = useList('market_admin_list_verifications', { p_status: status }, [status]);
  const [why, setWhy] = useState({}), [msg, setMsg] = useState('');
  const decide = async (it, s) => { setMsg(''); try { await call('market_admin_decide_verification', { p_tenant: it.tenant_id, p_status: s, p_reason: why[it.tenant_id] || null }); await reload(); onChanged(); } catch (e) { setMsg(e.message); } };
  return (<div>
    <label>Show <select value={status} onChange={(e) => setStatus(e.target.value)} aria-label="Shop status">{['PENDING', 'VERIFIED', 'REJECTED', 'SUSPENDED'].map((s) => <option key={s}>{s}</option>)}</select></label>
    {st.err && <p role="alert">{st.err}</p>}{msg && <p role="alert">{msg}</p>}
    {!st.err && st.items && st.items.length === 0 && <p>Nothing here.</p>}
    {(st.items || []).map((it) => (
      <div className="mka-box" key={it.tenant_id} data-shop-row={it.tenant_id}>
        <p><b>{it.shop}</b> · {[it.town, it.county].filter(Boolean).join(', ')}</p>
        <p>Contact {it.contact_name} · {it.contact_phone} · KRA PIN {it.kra_pin}</p>
        {it.note && <p>Note: {it.note}</p>}
        <input className="mka-in" aria-label="Reason" placeholder="Reason (needed to reject or suspend)" value={why[it.tenant_id] || ''} onChange={(e) => setWhy({ ...why, [it.tenant_id]: e.target.value })} />
        <p>{it.status !== 'VERIFIED' && <button className="mka-btn main" onClick={() => decide(it, 'VERIFIED')}>Verify</button>} {it.status === 'PENDING' && <button className="mka-btn" onClick={() => decide(it, 'REJECTED')}>Reject</button>} {it.status === 'VERIFIED' && <button className="mka-btn" onClick={() => decide(it, 'SUSPENDED')}>Suspend</button>}</p>
      </div>))}
  </div>);
}

function Problems({ onChanged }) {
  const [status, setStatus] = useState('OPEN');
  const [st, reload] = useList('market_admin_list_complaints', { p_status: status }, [status]);
  const [res, setRes] = useState({}), [msg, setMsg] = useState('');
  const upd = async (it, s) => { setMsg(''); try { await call('market_admin_update_complaint', { p_id: it.id, p_status: s, p_resolution: res[it.id] || null }); await reload(); onChanged(); } catch (e) { setMsg(e.message); } };
  return (<div>
    <label>Show <select value={status} onChange={(e) => setStatus(e.target.value)} aria-label="Problem status">{['OPEN', 'IN_REVIEW', 'RESOLVED', 'DISMISSED'].map((s) => <option key={s}>{s}</option>)}</select></label>
    {st.err && <p role="alert">{st.err}</p>}{msg && <p role="alert">{msg}</p>}
    {!st.err && st.items && st.items.length === 0 && <p>Nothing here.</p>}
    {(st.items || []).map((it) => (
      <div className="mka-box" key={it.id} data-problem-row={it.id}>
        <p><b>{it.order_ref}</b> · {it.shop} · {KIND[it.kind] || it.kind}</p>
        <p>{it.details}</p>{it.seller_reply && <p>Shop replied: {it.seller_reply}</p>}
        {['OPEN', 'IN_REVIEW'].includes(it.status) && <div>
          <input className="mka-in" aria-label="Outcome" placeholder="What was decided (the shopper sees it)" value={res[it.id] || ''} onChange={(e) => setRes({ ...res, [it.id]: e.target.value })} />
          <p>{it.status === 'OPEN' && <button className="mka-btn" onClick={() => upd(it, 'IN_REVIEW')}>Start review</button>} <button className="mka-btn main" onClick={() => upd(it, 'RESOLVED')}>Resolve</button> <button className="mka-btn" onClick={() => upd(it, 'DISMISSED')}>Dismiss</button></p></div>}
      </div>))}
  </div>);
}

export default function MarketAdminPage() {
  const [tab, setTab] = useState('ids'), [c, setC] = useState(null), [err, setErr] = useState('');
  const counts = useCallback(() => call('market_admin_counts').then((d) => { setC(d); setErr(''); }, (e) => setErr(e.message)), []);
  useEffect(() => { counts(); }, [counts]);
  const tabs = [['ids', 'Shopper IDs', c?.ids_pending], ['shops', 'Shop verification', c?.sellers_pending], ['problems', 'Problems', c?.complaints_open]].filter(([k]) => READY[k]);
  return (
    <div className="mka">
      <h1>Umova Market: staff desk</h1>
      {err && <p role="alert">{err}</p>}
      {c && <p data-counts className="mka-dim">Money to send back: {c.refunds_due} · Orders not yet recorded as sales: {c.postings_failed}</p>}
      <div role="tablist" className="mka-tabs">
        {tabs.map(([k, label, n]) => <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? 'mka-btn main' : 'mka-btn'} onClick={() => setTab(k)}>{label}{n > 0 ? ` (${n})` : ''}</button>)}
      </div>
      {tab === 'ids' && <Ids onChanged={counts} />}{tab === 'shops' && <Shops onChanged={counts} />}{tab === 'problems' && <Problems onChanged={counts} />}
    </div>
  );
}
