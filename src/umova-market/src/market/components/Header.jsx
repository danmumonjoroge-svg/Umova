import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useStore } from '../lib/store.jsx';
import { getLang, setLang } from '../lib/i18n.js';
import { api } from '../api/index.js';
import LocationPicker from './LocationPicker.jsx';

export default function Header() {
  const nav = useNavigate();
  const { count } = useStore();
  const [q, setQ] = useState('');
  const [open, setOpen] = useState(false);
  const { place } = useStore();
  const go = (e) => { e.preventDefault(); nav(`/search?q=${encodeURIComponent(q)}`); };
  return (
    <header className="topbar">
      <Link to="/" className="logo" aria-label={t('Umova Market home')}><span className="logo-mark">U</span><span className="logo-text">Umova <b>Market</b></span></Link>
      <form className="search" onSubmit={go} role="search">
        <input aria-label={t('Search products or shops')} placeholder={t('Search products, shops and more')} value={q} onChange={(e) => setQ(e.target.value)} />
        <button type="submit" aria-label={t('Search')}>🔍</button>
      </form>
      <div className="loc">
        <button className="loc-btn" onClick={() => setOpen(!open)} aria-expanded={open}>📍 <span>{place.name}</span> <u>{t('Change')}</u></button>
        {open && <LocationPicker onDone={() => setOpen(false)} />}
      </div>
      <div className="lang" role="group" aria-label={t('Language')}>
        <button className={getLang() === 'en' ? 'on' : ''} onClick={() => { setLang('en'); location.reload(); }}>EN</button>
        <button className={getLang() === 'sw' ? 'on' : ''} onClick={() => { setLang('sw'); location.reload(); }}>SW</button>
      </div>
      <Link to="/basket" className="icon-btn" aria-label={`Basket, ${count} items`}>🛒{count > 0 && <i className="badge">{count}</i>}</Link>
      <button className="icon-btn" aria-label={t('Notifications')}>🔔</button>
      <Link to="/account" className="user"><span className="avatar">JD</span><span className="uname">{api.mode === 'demo' ? 'John Doe' : t('Account')}</span></Link>
    </header>
  );
}
