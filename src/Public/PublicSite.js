// src/Public/PublicSite.js
//
// Umova homepage, "swipe cards" layout: one large coloured card per product (Financial, Chama,
// My Business, Elimu) that you swipe through, with a tab bar underneath on phones.
// Routes and sign-in links are not decided here: they come from PRODUCTS in PublicShared.js,
// exactly as before. Styling lives in PublicSwipe.css (every class is prefixed "us-").

import React, { useCallback, useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import "./PublicSwipe.css";

import logo from "../asset/logo/umovalogo.png";
import { PRODUCTS, Icon, usePageScroll } from "./PublicShared";

// One colour per product so each card is easy to tell apart at a glance.
const TONES = ["green", "gold", "clay", "navy"];

// Small extra icons for the tab bar (inline SVG, same style as PublicShared).
function TabIcon({ name }) {
  const paths = {
    home: <><path d="M4 11l8-7 8 7" /><path d="M6 10v10h12V10" /></>,
    grid: <><rect x="4" y="4" width="6.5" height="6.5" rx="1.5" /><rect x="13.5" y="4" width="6.5" height="6.5" rx="1.5" /><rect x="4" y="13.5" width="6.5" height="6.5" rx="1.5" /><rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.5" /></>,
    help: <><circle cx="12" cy="12" r="9" /><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 .9-1 1.7" /><path d="M12 17h.01" /></>,
    user: <><circle cx="12" cy="8" r="3.5" /><path d="M5 20c0-3.6 3.1-6 7-6s7 2.4 7 6" /></>,
  };
  return (
    <svg className="us-ticon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      {paths[name]}
    </svg>
  );
}

export default function PublicSite() {
  usePageScroll();

  const trackRef = useRef(null);
  const [active, setActive] = useState(0);
  const [sheet, setSheet] = useState(null); // null | "help" | "signin"

  // Work out which card is centred while the visitor swipes, so the dots follow.
  const onScroll = useCallback(() => {
    const el = trackRef.current;
    if (!el || !el.children.length) return;
    const mid = el.scrollLeft + el.clientWidth / 2;
    let best = 0;
    let bestDist = Infinity;
    Array.from(el.children).forEach((c, i) => {
      const d = Math.abs(c.offsetLeft + c.offsetWidth / 2 - mid);
      if (d < bestDist) { bestDist = d; best = i; }
    });
    setActive(best);
  }, []);

  const goTo = (i) => {
    const el = trackRef.current;
    const card = el && el.children[i];
    if (!card) return;
    el.scrollTo({ left: card.offsetLeft - (el.clientWidth - card.offsetWidth) / 2, behavior: "smooth" });
  };

  // Escape closes whichever sheet is open.
  useEffect(() => {
    if (!sheet) return undefined;
    const onKey = (e) => { if (e.key === "Escape") setSheet(null); };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [sheet]);

  return (
    <div className="us-root">
      <header className="us-top">
        <Link to="/" className="us-brand" aria-label="Umova home">
          <img src={logo} alt="" />
          <span>Umova</span>
        </Link>
        <nav className="us-toplinks" aria-label="Site">
          <Link to="/products">Products</Link>
          <button type="button" onClick={() => setSheet("help")}>Help</button>
          <button type="button" className="us-toplinks-cta" onClick={() => setSheet("signin")}>Sign in</button>
        </nav>
      </header>

      <main className="us-main">
        <div className="us-intro">
          <p className="us-kicker">Karibu</p>
          <h1>Pick a workspace</h1>
          <p className="us-sub">Swipe to see what each one does, then tap to open it.</p>
        </div>

        <div className="us-stage">
          <button type="button" className="us-arrow us-arrow-prev" onClick={() => goTo(Math.max(active - 1, 0))} disabled={active === 0} aria-label="Previous product">
            <Icon name="back" />
          </button>

          <ul className="us-track" ref={trackRef} onScroll={onScroll} aria-label="Umova products">
            {PRODUCTS.map((p, i) => (
              <li key={p.key} className={`us-card us-${TONES[i % TONES.length]}`} aria-roledescription="slide" aria-label={`${i + 1} of ${PRODUCTS.length}: ${p.title}`}>
                <div className="us-card-icon"><Icon name={p.icon} /></div>
                <div className="us-card-body">
                  <p className="us-card-tag">{p.tag}</p>
                  <h2>{p.title}</h2>
                  <p className="us-card-desc">{p.description}</p>
                  <ul className="us-chips">
                    {p.points.map((pt) => <li key={pt}>{pt}</li>)}
                  </ul>
                  <Link to={p.route} className="us-open">
                    {p.exploreLabel}
                    <Icon name="arrow" />
                  </Link>
                  {p.loginRoute !== p.route && (
                    <Link to={p.loginRoute} className="us-signin-link">Already a member? Sign in</Link>
                  )}
                </div>
              </li>
            ))}
          </ul>

          <button type="button" className="us-arrow us-arrow-next" onClick={() => goTo(Math.min(active + 1, PRODUCTS.length - 1))} disabled={active === PRODUCTS.length - 1} aria-label="Next product">
            <Icon name="arrow" />
          </button>
        </div>

        <div className="us-dots" role="tablist" aria-label="Choose a product">
          {PRODUCTS.map((p, i) => (
            <button key={p.key} type="button" role="tab" aria-selected={active === i} aria-label={p.title} className={active === i ? "is-on" : ""} onClick={() => goTo(i)} />
          ))}
        </div>

        <p className="us-copy">© {new Date().getFullYear()} Umova. All rights reserved.</p>
      </main>

      <nav className="us-tabbar" aria-label="Main">
        <button type="button" className="us-tab is-on" onClick={() => { setSheet(null); goTo(0); window.scrollTo({ top: 0, behavior: "smooth" }); }}>
          <TabIcon name="home" /> Home
        </button>
        <Link to="/products" className="us-tab"><TabIcon name="grid" /> Products</Link>
        <button type="button" className="us-tab" onClick={() => setSheet("help")}><TabIcon name="help" /> Help</button>
        <button type="button" className="us-tab" onClick={() => setSheet("signin")}><TabIcon name="user" /> Sign in</button>
      </nav>

      {sheet && (
        <div className="us-scrim" onClick={() => setSheet(null)}>
          <section className="us-sheet" role="dialog" aria-modal="true" aria-label={sheet === "help" ? "Which one is for me?" : "Sign in"} onClick={(e) => e.stopPropagation()}>
            <span className="us-grip" aria-hidden="true" />
            {sheet === "help" ? (
              <>
                <h3>Which one is for me?</h3>
                <ul className="us-list">
                  {PRODUCTS.map((p) => (
                    <li key={p.key}>
                      <Link to={p.route} onClick={() => setSheet(null)}>
                        <span className="us-list-icon"><Icon name={p.icon} /></span>
                        <span><strong>{p.title}</strong><small>{p.description}</small></span>
                      </Link>
                    </li>
                  ))}
                </ul>
              </>
            ) : (
              <>
                <h3>Sign in to</h3>
                <ul className="us-list">
                  {PRODUCTS.map((p) => (
                    <li key={p.key}>
                      <Link to={p.loginRoute} onClick={() => setSheet(null)}>
                        <span className="us-list-icon"><Icon name={p.icon} /></span>
                        <span><strong>{p.title}</strong><small>{p.short}</small></span>
                      </Link>
                    </li>
                  ))}
                </ul>
              </>
            )}
            <button type="button" className="us-close" onClick={() => setSheet(null)}>Close</button>
          </section>
        </div>
      )}
    </div>
  );
}
