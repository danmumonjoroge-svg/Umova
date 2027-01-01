// src/Public/PublicSite.js
//
// Umova homepage: hero, four solutions side by side, Umova Market, "Why Umova?" and footer.
// Product routes and sign-in links still come from PRODUCTS in PublicShared.js.
// Styling lives in PublicLandingHome.css (every class is prefixed "um-").

import React from "react";
import { Link } from "react-router-dom";
import "./PublicLandingHome.css";

import heroPhoto from "../asset/home/hero.jpg";
import elimuPhoto from "../asset/home/elimu.jpg";
import businessPhoto from "../asset/home/business.jpg";
import chamaPhoto from "../asset/home/chama.jpg";
import financePhoto from "../asset/home/finance.jpg";
import marketPhoto from "../asset/home/market.jpg";
import { PRODUCTS, usePageScroll } from "./PublicShared";
import { useSitePhotos } from "./sitePhotos";

// Fill this in when the page exists. While it is empty the button shows
// "coming soon" and does nothing.
const MARKET_PATH = "";

// Homepage order and wording. "key" matches PRODUCTS in PublicShared.js.
const SOLUTIONS = [
  { key: "school", name: "Elimu", tag: "Schools", photo: elimuPhoto, icon: "school", text: "Manage admissions, attendance, exams and fees." },
  { key: "pos", name: "My Business", tag: "Sales & stock", photo: businessPhoto, icon: "shop", text: "Take control of your business." },
  { key: "chama", name: "Chama", tag: "Group savings", photo: chamaPhoto, icon: "group", text: "Save together, grow together." },
  { key: "financial", name: "Finance", tag: "Save & borrow", photo: financePhoto, icon: "bank", text: "Build your financial future." },
];

const REASONS = [
  { icon: "phone", title: "Convenient Access", text: "Use your solutions across supported devices." },
  { icon: "shield", title: "Security & Trust", text: "Your data is safe with us." },
  { icon: "network", title: "Connected Solutions", text: "Manage more, achieve more." },
  { icon: "growth", title: "Grow Together", text: "Build a prosperous future." },
];

const ICONS = {
  school: <><path d="M1 9l11-5 11 5-11 5z" /><path d="M5.5 12.5V17c3.5 3 9.5 3 13 0v-4.500L12 15.500z" /><path d="M21 10h1.500v7H21z" /></>,
  shop: <><path d="M4 3h16l2 6c0 3-4 3.500-5 1-1 2.500-4 2.500-5 0-1 2.500-4 2.500-5 0-1 2.500-5 2-5-1z" /><path d="M4 13h16v8h-5v-5H9v5H4z" /></>,
  group: <><circle cx="12" cy="7" r="3.500" /><circle cx="4.500" cy="9.500" r="2.500" /><circle cx="19.500" cy="9.500" r="2.500" /><path d="M6 20c0-8 12-8 12 0zM0 18c0-5 4-6 6.500-4.500C5 15 4.500 16.500 4.500 18zM24 18c0-5-4-6-6.500-4.500 1.500 1.500 2 3 2 4.500z" /></>,
  bank: <><path d="M12 2L2 7v2h20V7zM4 11h3v7H4zM10.500 11h3v7h-3zM17 11h3v7h-3zM2 19.500h20V22H2z" /></>,
  phone: <path fillRule="evenodd" d="M8 2h8a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zm0 3v12h8V5zm3 13.500v1.500h2v-1.500z" />,
  shield: <path fillRule="evenodd" d="M12 2l8 3v6c0 5.500-3.500 9-8 11-4.500-2-8-5.500-8-11V5zm-4 10l3 3 5.500-5.500L15 8l-4 4-1.500-1.500z" />,
  network: <><path d="M11 5h2v3h-2zM8.500 9.500l1.700 1-4 7-1.700-1zM15.500 9.500l4 7-1.700 1-4-7zM7 18h10v2H7z" /><circle cx="12" cy="5" r="3" /><circle cx="5" cy="19" r="3" /><circle cx="19" cy="19" r="3" /></>,
  growth: <><path d="M3 15h4v7H3zM10 12h4v10h-4zM17 9h4v13h-4z" /><path d="M2 11l7-6 3 3 5-5h-3V1h8v8h-2V5l-8 8-3-3-5 4z" /></>,
  cart: <><path d="M1 2h4l.800 3H23l-3 10H8.500l.500 2h11v2H7.500L3.500 4H1zm5.500 5l1.500 6h10.500l2-6z" /><path d="M9 7h1.500v6H9zM13 7h1.500v6H13zM17 7h1.500v6H17z" /><circle cx="9" cy="21.500" r="2" /><circle cx="18" cy="21.500" r="2" /></>,
};

function Glyph({ name }) {
  return (
    <svg className="um-glyph" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false">
      {ICONS[name]}
    </svg>
  );
}

const Arrow = () => (
  <svg className="um-arrow" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M4 12h15M13 6l6 6-6 6" />
  </svg>
);

const Brand = () => (
  <Link to="/" className="um-brand" aria-label="Umova home">
    <span className="um-mark" aria-hidden="true">U</span>
    <span>
      <strong>UMOVA</strong>
      <em>Grow with us. Save. Invest. Prosper.</em>
    </span>
  </Link>
);

// A link when the page exists, otherwise plain (inactive) text.
const MaybeLink = ({ to, className, children }) =>
  to ? (
    <Link to={to} className={className}>{children}</Link>
  ) : (
    <span className={`${className || ""} is-soon`} title="Coming soon">{children}</span>
  );

export default function PublicSite() {
  usePageScroll();
  const photos = useSitePhotos(); // uploaded pictures replace the built-in ones

  return (
    <div className="um-root">
      <div className="um-page">
        <header className="um-header">
          <Brand />
        </header>

        <main>
          <section className={`um-hero ${photos.hero ? "um-hero--custom" : ""}`}>
            <div className="um-hero-copy">
              <h1>
                <span>One Platform.</span>
                <span>Multiple Solutions.</span>
                <span className="um-gold">Greater Possibilities.</span>
              </h1>
              <p>Tools to manage your business, school, group and financial future.</p>
            </div>
            <div className="um-hero-photo">
              <img src={photos.hero || heroPhoto} alt="Two adults and two pupils looking at a phone together" width="1683" height="1134" />
            </div>
            <svg className="um-swoosh" viewBox="0 0 100 40" preserveAspectRatio="none" aria-hidden="true">
              <path d="M0 10C30 22 60 44 100 39V40H0z" fill="#fff" />
              <path d="M0 10C30 22 60 44 100 39" fill="none" stroke="#f9c513" strokeWidth="5" vectorEffect="non-scaling-stroke" />
            </svg>
          </section>

          <section id="solutions" className="um-solutions" aria-labelledby="um-solutions-title">
            <h2 id="um-solutions-title" className="um-ruled">Our Solutions</h2>
            <div className="um-grid">
              {SOLUTIONS.map((s) => {
                const product = PRODUCTS.find((p) => p.key === s.key);
                return (
                  <article key={s.key} className="um-card">
                    <div className="um-card-photo">
                      <img src={photos[s.key] || s.photo} alt="" loading="lazy" />
                      <svg viewBox="0 0 100 20" preserveAspectRatio="none" aria-hidden="true">
                        <path d="M0 18Q50-8 100 18V20H0z" fill="#fff" />
                        <path d="M0 18Q50-8 100 18" fill="none" stroke="#6aab2e" strokeWidth="5" vectorEffect="non-scaling-stroke" />
                      </svg>
                    </div>
                    <span className="um-badge"><Glyph name={s.icon} /></span>
                    <h3>{s.name}</h3>
                    <p className="um-tag">{s.tag}</p>
                    <p className="um-desc">{s.text}</p>
                    <Link to={product.route} className="um-btn um-btn-green" >
                      Explore {s.name} <Arrow />
                    </Link>
                    <Link to={product.loginRoute} className="um-btn um-btn-line" aria-label={`Login to ${s.name}`}>Login</Link>
                  </article>
                );
              })}
            </div>
          </section>

          <section className="um-market" aria-labelledby="um-market-title">
            <span className="um-cart"><Glyph name="cart" /></span>
            <div className="um-market-copy">
              <h2 id="um-market-title">Discover Umova Market</h2>
              <p>Find products and services from businesses around you. Shop, sell and grow together.</p>
              <MaybeLink to={MARKET_PATH} className="um-btn um-btn-green">
                {MARKET_PATH ? <>Visit Umova Market <Arrow /></> : "Umova Market coming soon"}
              </MaybeLink>
            </div>
            <img src={photos.market || marketPhoto} alt="" loading="lazy" />
          </section>

          <section className="um-why" aria-labelledby="um-why-title">
            <h2 id="um-why-title">Why Umova?</h2>
            <p className="um-lead">One ecosystem designed to make everyday management and financial growth easier.</p>
            <ul>
              {REASONS.map((r) => (
                <li key={r.title}>
                  <span className="um-why-icon"><Glyph name={r.icon} /></span>
                  <h3>{r.title}</h3>
                  <p>{r.text}</p>
                </li>
              ))}
            </ul>
          </section>
        </main>

        <footer className="um-footer">
          <svg className="um-skyline" viewBox="0 0 300 90" aria-hidden="true">
            <path fill="currentColor" d="M0 90V70h14V55h12v15h10V40h16v50h6V62h14V30l8-6 8 6v60h8V48h18v24h8V20h6V4h2v16h6v70h8V52h20V36h14v54h8V60h16V44h12v30h10V58h18v18h14v14z" />
          </svg>
          <div className="um-footer-top">
            <Brand />
            <p className="um-motto">Your Growth. Our Priority.</p>
          </div>
          <svg className="um-footer-wave" viewBox="0 0 100 20" preserveAspectRatio="none" aria-hidden="true">
            <path d="M0 14C30 24 65 12 100 2" fill="none" stroke="#f9c513" strokeWidth="5" vectorEffect="non-scaling-stroke" />
          </svg>
        </footer>
      </div>
    </div>
  );
}
