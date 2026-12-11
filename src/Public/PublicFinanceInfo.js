// src/Public/PublicFinanceInfo.js
//
// Shared frame for the three Financial information pages (Savings, Loans, Membership), which open from the
// Financial landing page (/product/financial). It gives them the same top bar, the little tab strip that
// switches between them, a hero, and a sign-in call to action. Styling: PublicFinanceInfo.css ("pf-" classes).

import React, { useEffect } from "react";
import { Link } from "react-router-dom";
import "./PublicFinanceInfo.css";

import logo from "../asset/logo/umovalogo.png";
import { Icon, usePageScroll } from "./PublicShared";

export const FINANCE_PAGES = [
  { key: "savings", to: "/financial/savings", label: "Savings", icon: "financial" },
  { key: "loans", to: "/financial/loans", label: "Loans", icon: "pos" },
  { key: "membership", to: "/financial/membership", label: "Membership", icon: "chama" },
];

export default function InfoShell({ current, kicker, title, intro, children }) {
  usePageScroll();
  useEffect(() => { window.scrollTo(0, 0); }, [current]);

  return (
    <div className="pf-root">
      <header className="pf-nav">
        <Link to="/" className="pf-brand" aria-label="Umova home">
          <img src={logo} alt="" />
          <span>Umova</span>
        </Link>
        <Link to="/login" className="pf-navcta">Sign in</Link>
      </header>

      <main className="pf-main">
        <Link to="/product/financial" className="pf-back"><Icon name="back" /> Financial</Link>

        <nav className="pf-tabs" aria-label="Financial information">
          {FINANCE_PAGES.map((p) => (
            <Link key={p.key} to={p.to} className={`pf-tab ${current === p.key ? "is-on" : ""}`} aria-current={current === p.key ? "page" : undefined}>
              {p.label}
            </Link>
          ))}
        </nav>

        <section className="pf-hero">
          <p className="pf-kicker">{kicker}</p>
          <h1>{title}</h1>
          <p className="pf-intro">{intro}</p>
        </section>

        {children}

        <section className="pf-cta">
          <h2>Ready to get started?</h2>
          <p>Sign in to your member account, or ask member services how to join.</p>
          <div className="pf-cta-row">
            <Link to="/login" className="pf-btn pf-btn-gold">Sign in <Icon name="arrow" /></Link>
            <Link to="/product/financial" className="pf-btn pf-btn-ghost">Back to Financial</Link>
          </div>
          <div className="pf-more">
            {FINANCE_PAGES.filter((p) => p.key !== current).map((p) => (
              <Link key={p.key} to={p.to}>{p.label} <Icon name="arrow" /></Link>
            ))}
          </div>
        </section>
      </main>

      <footer className="pf-foot">© {new Date().getFullYear()} Umova. All rights reserved.</footer>
    </div>
  );
}
