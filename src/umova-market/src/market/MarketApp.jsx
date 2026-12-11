import { t } from './lib/i18n.js';
import React from 'react';
import { HashRouter, Routes, Route, NavLink } from 'react-router-dom';
import { StoreProvider, useStore } from './lib/store.jsx';
import Header from './components/Header.jsx';
import Home from './pages/Home.jsx';
import Search from './pages/Search.jsx';
import Product from './pages/Product.jsx';
import Seller from './pages/Seller.jsx';
import Basket from './pages/Basket.jsx';
import Checkout from './pages/Checkout.jsx';
import Orders from './pages/Orders.jsx';
import Insights from './pages/Insights.jsx';
import Account from './pages/Account.jsx';

function BottomNav() {
  const { count } = useStore();
  const L = ({ to, children, end }) => <NavLink to={to} end={end}>{children}</NavLink>;
  return <nav className="bottomnav" aria-label={t('Main')}><L to="/" end>🏠<span>{t('Home')}</span></L><L to="/search">🔍<span>{t('Search')}</span></L><L to="/basket">🛒<span>{t('Basket')}{count ? ` (${count})` : ''}</span></L><L to="/orders">📦<span>{t('Orders')}</span></L><L to="/insights">📊<span>{t('Insights')}</span></L><L to="/account">👤<span>{t('Account')}</span></L></nav>;
}
export default function MarketApp() {
  return (
    <HashRouter><StoreProvider>
      <div className="app"><Header />
        <Routes><Route path="/" element={<Home />} /><Route path="/search" element={<Search />} /><Route path="/product/:id" element={<Product />} /><Route path="/shop/:id" element={<Seller />} />
          <Route path="/basket" element={<Basket />} /><Route path="/checkout" element={<Checkout />} /><Route path="/orders" element={<Orders />} /><Route path="/insights" element={<Insights />} /><Route path="/account" element={<Account />} /><Route path="*" element={<p className="pad">{t('Page not found.')}</p>} /></Routes>
        <BottomNav /></div>
    </StoreProvider></HashRouter>
  );
}
