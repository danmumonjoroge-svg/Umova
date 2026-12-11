import React, { useState } from 'react';
import { t } from '../lib/i18n.js';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import LocationPicker from '../components/LocationPicker.jsx';
import { VEHICLES } from '../components/TransporterPicker.jsx';

function TransporterForm() {
  const { data, error } = useAsync(() => api.myTransporter(), []);
  const [f, setF] = useState({ vehicleType: 'BODA' }), [msg, setMsg] = useState('');
  const set = (k, v) => setF((x) => ({ ...x, [k]: v }));
  const STATUS = { PENDING: 'Waiting for approval', APPROVED: 'Approved: shoppers can choose you', REJECTED: 'Not approved', SUSPENDED: 'Suspended' };
  const send = () => api.transporterApply({ ...f, loadKg: f.loadKg ? Number(f.loadKg) : undefined, areas: (f.areas || '').split(',').map((x) => x.trim()).filter(Boolean) })
    .then((r) => setMsg(t('Sent. Status: {s}', { s: t(STATUS[r.status] || r.status) })), (e) => setMsg(e.message));
  return (
    <section className="card" id="transporter"><h2>{t('Become a transporter')}</h2>
      <p className="small muted">{t('Transporters are checked by Umova Market (identity, licence and vehicle) before shoppers can choose them. You agree your price with each shopper, and you are responsible for the goods from the moment the shop hands them over.')}</p>
      {data?.exists && <p className="ok small">{t('Your application')}: {t(STATUS[data.status] || data.status)}{data.vetted_note ? ` · ${data.vetted_note}` : ''}</p>}
      {error && <p className="small muted">{t('Sign in to apply.')}</p>}
      <input placeholder={t('Your name')} aria-label={t('Your name')} onChange={(e) => set('name', e.target.value)} />
      <input placeholder={t('Phone, e.g. 0712 345 678')} aria-label={t('Phone')} inputMode="tel" onChange={(e) => set('phone', e.target.value)} />
      <label>{t('Vehicle')} <select value={f.vehicleType} onChange={(e) => set('vehicleType', e.target.value)}>{Object.entries(VEHICLES).map(([k, v]) => <option key={k} value={k}>{t(v)}</option>)}</select></label>
      <input placeholder={t('Vehicle registration number, e.g. KMDA 123A')} aria-label={t('Vehicle registration number')} onChange={(e) => set('vehicleReg', e.target.value)} />
      <input placeholder={t('Biggest load in kg (optional)')} aria-label={t('Biggest load in kg')} inputMode="numeric" onChange={(e) => set('loadKg', e.target.value)} />
      <input placeholder={t('Where you are based, e.g. Westlands')} aria-label={t('Base town')} onChange={(e) => set('baseTown', e.target.value)} />
      <input placeholder={t('Areas you cover, separated by commas')} aria-label={t('Areas you cover')} onChange={(e) => set('areas', e.target.value)} />
      <button className="btn green" onClick={send}>{t('Apply to be a transporter')}</button>{msg && <p className="small">{msg}</p>}
    </section>
  );
}
export default function Account() {
  const { place } = useStore();
  const [email, setEmail] = useState(''), [msg, setMsg] = useState('');
  return (
    <main className="page"><h1>{t('Account')}</h1>
      <section className="card"><h2>{t('Sign in')}</h2><input type="email" placeholder={t('Email')} aria-label={t('Email')} value={email} onChange={(e) => setEmail(e.target.value)} />
        <button className="btn green" onClick={() => api.signIn(email).then(() => setMsg(t('Check your email for the sign-in link.')), (e) => setMsg(e.message))}>{t('Email me a sign-in link')}</button>
        <button className="link" onClick={() => api.signOut()}>{t('Sign out')}</button>{msg && <p className="small">{msg}</p>}
        {api.mode === 'demo' && <p className="muted small">{t('Demo mode: no database is connected and nothing is saved.')}</p>}</section>
      <section className="card"><h2>{t('My Addresses')}</h2><p className="small">{t('Current shopping location:')} <b>{place.name}</b></p><LocationPicker onDone={() => {}} /></section>
      <TransporterForm />
      <section className="card" id="support"><h2>{t('Customer Support')}</h2><p className="small">{t('Add your support phone and email here before launch.')}</p></section>
      <section className="card" id="help"><h2>{t('Help & FAQs')}</h2><p className="small">{t("Prices come from each shop's own system. You pay the price shown when you order. Delivery fees are never guessed: if a shop has not published one, you agree it with the shop.")}</p></section>
    </main>
  );
}
