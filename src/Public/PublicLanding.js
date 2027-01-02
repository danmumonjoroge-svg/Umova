// src/Public/PublicLanding.js
//
// One landing page per product, opened from "Explore ..." on the homepage and the products page.
//   Route (add next to your other public routes):
//     import PublicLanding from "./Public/PublicLanding";
//     <Route path="/product/:key" element={<PublicLanding />} />
//   Works for: financial, chama, pos, school.
//
// Names, routes and sign-in links come from PRODUCTS in PublicShared.js. The wording of each page is the
// CONTENT object below -- edit the text there. Styling: PublicLanding.css (classes start with "pl-").

import React, { useEffect, useState } from "react";
import { Link, Navigate, useParams } from "react-router-dom";
import "./PublicLanding.css";
import ProductExplore from "./ProductExplore";

import logo from "../asset/logo/umovalogo.png";
import { supabase } from "../supabaseClient";
import { parseVideo } from "../utils/storyVideo";
import { PRODUCTS, Icon, img, usePageScroll } from "./PublicShared";
import { useSitePhotos } from "./sitePhotos";

// ---------- small icon set for the feature cards (inline SVG) ----------
const G = {
  users: <><circle cx="9" cy="8" r="3.2" /><path d="M3 20c0-3.3 2.7-6 6-6s6 2.7 6 6" /><circle cx="17" cy="9" r="2.5" /><path d="M17 14c2.5 0 4 2 4 5" /></>,
  coins: <><ellipse cx="12" cy="7" rx="7" ry="3" /><path d="M5 7v5c0 1.7 3.1 3 7 3s7-1.3 7-3V7" /><path d="M5 12v5c0 1.7 3.1 3 7 3s7-1.3 7-3v-5" /></>,
  calendar: <><rect x="4" y="5" width="16" height="15" rx="2" /><path d="M4 10h16M9 3v4M15 3v4" /></>,
  receipt: <><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z" /><path d="M9 8h6M9 12h6" /></>,
  box: <><path d="M4 8l8-4 8 4v9l-8 4-8-4z" /><path d="M4 8l8 4 8-4M12 12v9" /></>,
  chart: <><path d="M4 20V4" /><path d="M4 20h16" /><path d="M8 16v-4M12 16V8M16 16v-6" /></>,
  bell: <><path d="M6 17V11a6 6 0 0 1 12 0v6l1.5 2h-15z" /><path d="M10 21h4" /></>,
  book: <><path d="M5 4h10a3 3 0 0 1 3 3v13H8a3 3 0 0 1-3-3z" /><path d="M5 17a3 3 0 0 1 3-3h10" /></>,
  phone: <><rect x="7" y="3" width="10" height="18" rx="2.5" /><path d="M11 18h2" /></>,
  shield: <path d="M12 3l7 3v5c0 5-3 8-7 10-4-2-7-5-7-10V6z" />,
  wifi: <><path d="M3 9a14 14 0 0 1 18 0" /><path d="M6 12.5a9.5 9.5 0 0 1 12 0" /><path d="M9 16a5 5 0 0 1 6 0" /><path d="M12 19.5h.01" /></>,
  clock: <><circle cx="12" cy="12" r="9" /><path d="M12 7v5l3 2" /></>,
  card: <><rect x="3" y="6" width="18" height="12" rx="2" /><path d="M3 10h18M7 15h3" /></>,
  check: <path d="M5 12.5l4.5 4.5L19 7" />,
};
function Glyph({ name }) {
  return (
    <svg className="pl-glyph" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      {G[name]}
    </svg>
  );
}

// ---------- page text (edit freely) ----------
const CONTENT = {
  financial: {
    tone: "green",
    headline: "Savings and loans your members can see.",
    lead: "Savings, loans and investment plans for individuals and SACCOs, with every member able to follow their own money.",
    features: [
      { icon: "coins", title: "Savings accounts", text: "Deposits and balances for every member, always up to date." },
      { icon: "card", title: "Loans and repayments", text: "Apply, approve, disburse and repay, with the schedule in front of everyone." },
      { icon: "receipt", title: "Member statements", text: "Members open their own statement from their phone." },
      { icon: "users", title: "Members", text: "A clean register with each member's shares, savings and loans." },
      { icon: "chart", title: "Reports and books", text: "Trial balance, income statement and balance sheet for the SACCO." },
      { icon: "shield", title: "Safe by role", text: "Members see their own account. Staff see only what their role allows." },
    ],
    steps: [
      ["Join or sign in", "Members sign in with their own account. Staff use the staff sign-in."],
      ["Save and borrow", "Savings, shares and loans are recorded against your account."],
      ["Follow your money", "Statements and balances are there whenever you open the app."],
    ],
    forWho: ["Members", "SACCOs", "Savings groups", "Staff and managers"],
    alt: { to: "/admin-login", label: "Staff sign in" },
    links: [
      { to: "/financial/savings", icon: "coins", title: "Savings products", text: "How savings work, the rules, and an estimate of how your savings can grow." },
      { to: "/financial/loans", icon: "card", title: "Loan products", text: "Loan types, who can borrow, and the principles behind every loan." },
      { to: "/financial/membership", icon: "users", title: "Membership", text: "Who can join, what you need, and how to become a member." },
    ],
  },
  chama: {
    tone: "gold",
    headline: "Your chama, kept honest and easy.",
    lead: "Contributions, table banking loans, meetings and welfare for your group, all in one place that every member can trust.",
    features: [
      { icon: "coins", title: "Contributions", text: "Record who paid, how much and when. Arrears show up on their own." },
      { icon: "card", title: "Table banking loans", text: "Give loans, set repayments and see what each member still owes." },
      { icon: "calendar", title: "Meetings", text: "Keep minutes and attendance for every meeting in one list." },
      { icon: "users", title: "Welfare and members", text: "A member register and welfare contributions, without paper books." },
      { icon: "receipt", title: "Statements", text: "Each member can see their own savings and loan statement." },
      { icon: "shield", title: "Safe by role", text: "Officials do the work, members see only what is theirs." },
    ],
    steps: [
      ["Set up your group", "Add your chama and its members."],
      ["Record as you meet", "Contributions, loans and welfare go in during or after the meeting."],
      ["Everyone sees the truth", "Balances and statements are always up to date."],
    ],
    forWho: ["Chamas", "Table banking groups", "Welfare groups", "Savings clubs"],
  },
  pos: {
    tone: "clay",
    headline: "Run your shop from your phone.",
    lead: "Sell, track your stock, know who owes you and see your profit. Plain words, built for how small businesses in Kenya really trade.",
    features: [
      { icon: "receipt", title: "Sell", text: "Quick sales with cash, M-Pesa or credit, and a receipt for every customer." },
      { icon: "box", title: "My Stock", text: "See what is left, what is running low and what came in from suppliers." },
      { icon: "users", title: "People who owe me", text: "Know who has not paid and send a reminder on WhatsApp." },
      { icon: "coins", title: "My Spending", text: "Write down expenses and loans, so your profit is a real number." },
      { icon: "chart", title: "My Reports", text: "Sales, spending and profit by day, week or month." },
      { icon: "wifi", title: "Works with poor internet", text: "Keep selling when the network drops. It syncs when you are back." },
    ],
    steps: [
      ["Create your business", "Add your name, your items and your staff."],
      ["Sell and record", "Every sale, delivery and expense is saved as you work."],
      ["See how you are doing", "Check sales and profit any time, from anywhere."],
    ],
    forWho: ["Kiosks and shops", "Salons and barbers", "Hotels and lodges", "Hardware and agrovets"],
  },
  school: {
    tone: "navy",
    headline: "A calmer school day, from gate to report card.",
    lead: "Students, attendance, timetable, exams, fees and parent updates. One system for the whole school, with a view for every role.",
    features: [
      { icon: "users", title: "Students", text: "Admissions, classes and guardians kept in one clean register." },
      { icon: "calendar", title: "Attendance and timetable", text: "Take the register in seconds. Guardians can be told when a child is absent." },
      { icon: "book", title: "Exams and report cards", text: "Enter marks, compute results and print report cards." },
      { icon: "coins", title: "Fees", text: "Fee structures, payments, receipts and balances for each student." },
      { icon: "bell", title: "Parent updates", text: "Send messages and results to parents, and let them follow along on the parent app." },
      { icon: "chart", title: "School dashboard", text: "Attendance, fees and results at a glance for the head and the bursar." },
    ],
    steps: [
      ["Set up your school", "Classes, subjects, staff and your school colours."],
      ["Run the term", "Attendance, exams and fees are recorded as they happen."],
      ["Keep parents informed", "Updates, results and balances reach them without extra work."],
    ],
    forWho: ["Primary schools", "Secondary schools", "Academies", "Tuition centres"],
  },
};

export default function PublicLanding() {
  usePageScroll();
  const { key } = useParams();
  const photos = useSitePhotos();
  useEffect(() => { window.scrollTo(0, 0); }, [key]);

  // Financial only: member stories written in Admin > Member Stories (table member_stories). If none load, the section stays hidden.
  const [stories, setStories] = useState([]);
  useEffect(() => {
    if (key !== "financial") return undefined;
    let live = true;
    // Newer stories can carry a video link (video_url). If that column is not in the database yet, load without it.
    const base = "*";
    const load = (cols) => supabase.from("member_stories").select(cols).order("created_at", { ascending: false });
    load(base)
      .then(({ data, error }) => { if (live && !error && Array.isArray(data)) setStories(data.filter((s) => (s.product || "financial") === "financial").slice(0, 6)); })
      .catch(() => {});
    return () => { live = false; };
  }, [key]);

  if (["chama", "pos", "school"].includes(key)) return <ProductExplore key={key} page={key} />;

  const p = PRODUCTS.find((x) => x.key === key);
  const c = CONTENT[key];
  if (!p || !c) return <Navigate to="/products" replace />;

  return (
    <div className={`pl-root pl-${c.tone}`}>
      <header className="pl-nav">
        <Link to="/" className="pl-brand" aria-label="Umova home">
          <img src={logo} alt="" />
          <span>Umova</span>
        </Link>
        <nav className="pl-navlinks" aria-label="Site">
          <Link to="/products">All products</Link>
          <Link to={p.loginRoute} className="pl-navcta">Sign in</Link>
        </nav>
      </header>

      <main>
        {/* ---------- hero ---------- */}
        <section className="pl-hero">
          <div className="pl-hero-text">
            <Link to="/products" className="pl-back"><Icon name="back" /> All products</Link>
            <p className="pl-tag"><span className="pl-tagicon"><Icon name={p.icon} /></span>{p.tag}</p>
            <h1>{c.headline}</h1>
            <p className="pl-lead">{c.lead}</p>
            <div className="pl-ctas">
              <Link to={p.loginRoute} className="pl-btn pl-btn-main">Sign in to {p.title} <Icon name="arrow" /></Link>
              <a href="#features" className="pl-btn pl-btn-ghost">See what it does</a>
              {c.alt && <Link to={c.alt.to} className="pl-btn pl-btn-ghost">{c.alt.label}</Link>}
            </div>
          </div>
          <div className="pl-hero-media">
            <img src={photos[key] || img(p.image, 900)} alt="" width="900" height="600" decoding="async" />
            <span className="pl-badge"><Icon name={p.icon} />{p.title}</span>
          </div>
        </section>

        {/* ---------- features: different sizes on purpose ---------- */}
        <section id="features" className="pl-sec">
          <h2>What you can do with {p.title}</h2>
          <div className="pl-feats">
            {c.features.map((f, i) => (
              <article key={f.title} className={`pl-feat pl-feat-${i}`}>
                <span className="pl-feat-icon"><Glyph name={f.icon} /></span>
                <h3>{f.title}</h3>
                <p>{f.text}</p>
              </article>
            ))}
          </div>
        </section>

        {/* ---------- learn more (Financial) ---------- */}
        {c.links && (
          <section className="pl-sec">
            <h2>Learn more</h2>
            <div className="pl-links">
              {c.links.map((l) => (
                <Link key={l.to} to={l.to} className="pl-link">
                  <span className="pl-feat-icon"><Glyph name={l.icon} /></span>
                  <div><h3>{l.title}</h3><p>{l.text}</p></div>
                  <span className="pl-link-go"><Icon name="arrow" /></span>
                </Link>
              ))}
            </div>
          </section>
        )}

        {/* ---------- member stories (Financial) ---------- */}
        {key === "financial" && stories.length > 0 && (
          <section className="pl-sec">
            <h2>Member stories</h2>
            <div className="pl-stories">
              {stories.map((st) => {
                const vid = parseVideo(st.video_url);
                return (
                <article key={st.id} className="pl-story">
                  {vid ? (
                    <div className="pl-story-video">
                      {vid.kind === "embed" ? (
                        <iframe src={vid.src} title={st.title} loading="lazy" allow="encrypted-media; picture-in-picture" allowFullScreen />
                      ) : (
                        <video src={vid.src} controls preload="metadata" playsInline poster={st.image_url || undefined} />
                      )}
                    </div>
                  ) : (
                    st.image_url && <img src={st.image_url} alt="" loading="lazy" decoding="async" />
                  )}
                  <div className="pl-story-body">
                    <h3>{st.title}</h3>
                    <p>{st.story}</p>
                    <span>{st.name}</span>
                  </div>
                </article>
                );
              })}
            </div>
          </section>
        )}

        {/* ---------- how it works ---------- */}
        <section className="pl-sec pl-how">
          <h2>How it works</h2>
          <ol className="pl-steps">
            {c.steps.map(([t, d], i) => (
              <li key={t}>
                <span className="pl-num">{i + 1}</span>
                <div><h3>{t}</h3><p>{d}</p></div>
              </li>
            ))}
          </ol>
        </section>

        {/* ---------- who it is for ---------- */}
        <section className="pl-sec pl-who">
          <h2>Made for</h2>
          <ul className="pl-pills">
            {c.forWho.map((w) => (<li key={w}><Glyph name="check" />{w}</li>))}
          </ul>
        </section>

        {/* ---------- call to action ---------- */}
        <section className="pl-cta">
          <h2>Ready to start with {p.title}?</h2>
          <p>{p.short}. Sign in to continue where you left off.</p>
          <Link to={p.loginRoute} className="pl-btn pl-btn-main">Sign in to {p.title} <Icon name="arrow" /></Link>
        </section>
      </main>

      <footer className="pl-foot">
        <Link to="/" className="pl-brand" aria-label="Umova home"><img src={logo} alt="" /><span>Umova</span></Link>
        <p>© {new Date().getFullYear()} Umova. All rights reserved.</p>
      </footer>

      {/* phones: the main action stays in reach */}
      <div className="pl-sticky">
        <Link to={p.loginRoute} className="pl-btn pl-btn-main">Sign in to {p.title} <Icon name="arrow" /></Link>
      </div>
    </div>
  );
}
