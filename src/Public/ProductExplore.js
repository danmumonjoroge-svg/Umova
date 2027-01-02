// src/Public/ProductExplore.js -- Explore pages for Chama, POS and Elimu. Styles: ProductExplore.css
import React, { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../supabaseClient";
import { parseVideo } from "../utils/storyVideo";
import chamaHero from "../asset/home/chama-hero.jpg";
import posHero from "../asset/home/pos-hero.jpg";
import elimuHero from "../asset/home/elimu-hero.jpg";
import chamaPhoto from "../asset/home/chama.jpg";
import posPhoto from "../asset/home/business.jpg";
import elimuPhoto from "../asset/home/elimu.jpg";
import "./ProductExplore.css";

const ICONS = {
  group: <><circle cx="12" cy="7" r="3.5"/><circle cx="4.5" cy="9" r="2.5"/><circle cx="19.500" cy="9" r="2.500"/><path d="M6 20c0-8 12-8 12 0zM0 18c0-4 3-6 6-5-1.500 1.500-2 3-2 5zM24 18c0-4-3-6-6-5 1.500 1.500 2 3 2 5z"/></>,
  coins: <><ellipse cx="9" cy="14" rx="7" ry="2.500"/><path d="M2 16c0 3.500 14 3.500 14 0v2c0 4-14 4-14 0z"/><ellipse cx="15" cy="5" rx="7" ry="2.500"/><path d="M8 7c0 3.500 14 3.500 14 0v2c0 4-14 4-14 0zM17 13c3 0 5-1 5-2v3c0 1-2 2-5 2z"/></>,
  shield: <path fillRule="evenodd" d="M12 2l8 3v6c0 5.500-3.500 9-8 11-4.500-2-8-5.500-8-11V5zM7 12l3.500 3.500L17 9l-1.500-1.500-5 5-2-2z"/>,
  chart: <><path d="M3 15h4v7H3zM10 12h4v10h-4zM17 9h4v13h-4zM2 11l7-6 3 3 5-5h-3V1h8v8h-2V5l-8 8-3-3-5 4z"/></>,
  calendar: <path fillRule="evenodd" d="M6 2h2v2h8V2h2v2h3v17H3V4h3zM5 10v9h14v-9z"/>,
  cart: <path d="M1 2h4l1 3h17l-3 10H8l.5 2H20v2H7L3.500 4H1zM9 19a2 2 0 1 0 .1 0zM18 19a2 2 0 1 0 .1 0z"/>,
  box: <path d="M8 2h8v8H8zM2 13h8v8H2zM14 13h8v8h-8z"/>,
  book: <path d="M2 4c4-2 7-1 9 1v16c-2-2-5-3-9-1zM22 4c-4-2-7-1-9 1v16c2-2 5-3 9-1z"/>,
  heart: <path d="M12 21C-6 10 5-2 12 6c7-8 18 4 0 15z"/>,
};
const Icon = ({ name }) => <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">{ICONS[name]}</svg>;

// All wording per page. demo: paste a YouTube, Vimeo or .mp4 link to enable "Watch Demo".
const PAGES = {
  chama: {
    name: "Chama", icon: "group", hero: chamaHero, photo: chamaPhoto, login: "/chama", signup: { screen: "register_chama" },
    alt: "Chama members looking at a tablet together",
    title: "Save Together.", gold: "Grow Together.",
    lead: "The modern way to manage your chama, save more, access loans and grow as a group.",
    start: "Start a Chama", heading: "Powerful Chama Features",
    features: [
      ["group", "Group Management", "Manage your chama members easily."],
      ["coins", "Member Contributions", "Track contributions and view balances."],
      ["shield", "Loans & Savings", "Offer loans and grow your savings."],
      ["chart", "Financial Reports", "Get real-time reports and insights."],
      ["calendar", "Meetings & Minutes", "Record attendance and decisions."],
      ["heart", "Welfare Support", "Keep welfare contributions in order."],
    ],
    storyHead: "Our Chama Members’ Stories", storySub: "See how our chamas are transforming lives.", role: "Chama Member",
    ctaTitle: "Join a Chama Today", ctaText: "Together, we achieve more.", ctaButton: "Get Started",
    sample: { name: "Mama Joyce", title: "From a Small Contribution to a Big Dream", story: "Mama Joyce joined her chama three years ago with just KES 500 per month. Today, her business has grown, and she is able to support her family and educate her children.\n\n“I am grateful for Umova Chama. It has brought financial discipline and hope to my life.”" },
  },
  pos: {
    name: "POS", icon: "cart", hero: posHero, photo: posPhoto, login: "/pos", demo: "",
    alt: "A shopkeeper using a point of sale tablet",
    title: "Sell Smart.", gold: "Grow Faster.",
    lead: "A simple, secure and powerful Point of Sale system for your business.",
    start: "Start Using POS", heading: "Powerful POS Features",
    features: [
      ["cart", "Fast & Easy Sales", "Process transactions quickly."],
      ["box", "Inventory Management", "Track stock in real-time."],
      ["chart", "Detailed Reports", "Know your business performance."],
      ["shield", "Secure & Reliable", "Your data is always safe."],
      ["group", "Customer Credit", "Know who still owes you."],
      ["coins", "Spending", "Record expenses and see profit."],
    ],
    storyHead: "Our POS Clients’ Stories", storySub: "Real businesses. Real growth.", role: "Kiosk Owner",
    ctaTitle: "Get Started with Umova POS Today", ctaText: "Grow your business with ease.", ctaButton: "Start Now",
    sample: { name: "James Otieno", title: "From a Small Shop to a Growing Business", story: "James, a small kiosk owner in Nairobi, adopted Umova POS to manage his sales and stock. Today, he is able to serve more customers, track his inventory easily and increase his profits.\n\n“Umova POS has been a game changer for my business.”" },
  },
  school: {
    name: "Elimu", icon: "book", hero: elimuHero, photo: elimuPhoto, login: "/school", demo: "",
    alt: "A teacher helping two pupils with their work",
    title: "Learn Today.", gold: "Build a Better Tomorrow.",
    lead: "A modern way to manage education contributions, access loans and support your children’s future.",
    start: "Start Using Elimu", heading: "Powerful Elimu Features",
    features: [
      ["group", "Manage Learners", "Track students and manage classes."],
      ["calendar", "School Contributions", "Record and monitor payments."],
      ["book", "Education Loans", "Get loans to support your studies."],
      ["chart", "Reports & Insights", "Know your impact with real-time reports."],
      ["shield", "Attendance", "Take the class register quickly."],
      ["heart", "Parent Updates", "Keep parents informed."],
    ],
    storyHead: "Our Education Impact Stories", storySub: "Real stories. Brighter futures.", role: "Student",
    ctaTitle: "Join Elimu Today", ctaText: "Invest in education. Empower the next generation.", ctaButton: "Get Started",
    sample: { name: "Grace Achieng", title: "From Support to Success", story: "Grace Achieng, a form two student, shares how Elimu has helped her school manage contributions smoothly and get the right support for her education.\n\n“Thanks to Umova Elimu, my school fees are now secure, and I can focus on my studies.”" },
  },
};

export default function ProductExplore({ page }) {
  const c = PAGES[page];
  const start = { to: c.login, state: c.signup };
  const [demo, setDemo] = useState("");
  const track = useRef(null);
  const [stories, setStories] = useState([]);
  const [at, setAt] = useState(0);
  const [playing, setPlaying] = useState(false);

  useEffect(() => {
    let live = true;
    supabase.from("member_stories").select("*").eq("product", page).order("created_at", { ascending: false })
      .then(({ data }) => { if (live && data) setStories(data); });
    return () => { live = false; };
  }, [page]);

  const list = stories.length ? stories : [{ ...c.sample, id: "sample", sample: true }];
  const s = list[at % list.length];
  const video = parseVideo(s.video_url);
  const photo = s.image_url || c.photo;
  const move = (d) => { setPlaying(false); setAt((at + d + list.length) % list.length); };
  const slide = (d) => track.current.scrollBy({ left: d * track.current.clientWidth * 0.8, behavior: "smooth" });

  return (
    <div className="cx-page">
      <section className="cx-hero">
        <img className="cx-photo" src={c.hero} alt={c.alt} />
        <svg className="cx-shapes" viewBox="0 0 1536 430" preserveAspectRatio="none" aria-hidden="true">
          <path fill="#05502c" d="M0 74H600C690 80 685 150 645 220C612 290 605 355 560 409H0Z" />
          <path fill="#fffdf5" d="M0 0H1536V74H1290C1225 74 1235 18 1150 18H800C700 18 690 76 590 76H0Z" />
          <path fill="#fffdf5" d="M0 396C120 430 330 426 600 409H1440C1490 406 1520 392 1536 380V430H0Z" />
          <path fill="#fdd20e" d="M0 367C100 412 230 416 420 413L600 408C400 428 170 440 0 398Z" />
        </svg>

        <header className="cx-head">
          <Link to="/" className="cx-brand" aria-label="Umova home">
            <b>U</b><span><strong>UMOVA</strong><em>Grow with us. Save. Invest. Prosper.</em></span>
          </Link>
          <span className="cx-chip"><Icon name={c.icon} />{c.name}</span>
          <nav>
            <Link to={c.login} className="cx-btn cx-white">Login</Link>
            <Link {...start} className="cx-btn cx-green">Get Started →</Link>
          </nav>
        </header>

        <div className="cx-copy">
          <span className="cx-tag">Explore {c.name}</span>
          <h1>{c.title}<span>{c.gold}</span></h1>
          <p>{c.lead}</p>
          <div>
            <Link {...start} className="cx-btn cx-gold">{c.start} →</Link>
            {page === "chama"
              ? <Link to={c.login} className="cx-btn cx-ghost">Member Login</Link>
              : <button className="cx-btn cx-ghost" onClick={() => setDemo(parseVideo(c.demo) || "soon")}>Watch Demo ▶</button>}
          </div>
        </div>
      </section>

      {demo && (
        <div className="cx-demo">
          {demo === "soon" ? <p role="status">The demo video is coming soon.</p>
            : demo.kind === "embed" ? <iframe src={demo.src} title="Demo" allowFullScreen />
            : <video src={demo.src} controls autoPlay playsInline />}
          <button onClick={() => setDemo("")}>Close</button>
        </div>
      )}

      <section className="cx-features">
        <h2>{c.heading}</h2>
        <div className="cx-carousel">
          <button className="cx-arrow" onClick={() => slide(-1)} aria-label="Previous features">‹</button>
          <ul ref={track} tabIndex="0">
            {c.features.map(([icon, title, text]) => (
              <li key={title}><i><Icon name={icon} /></i><h3>{title}</h3><p>{text}</p></li>
            ))}
          </ul>
          <button className="cx-arrow" onClick={() => slide(1)} aria-label="More features">›</button>
        </div>
      </section>

      <section className="cx-stories">
        <h2>{c.storyHead}</h2>
        <p>{c.storySub}</p>
        <div className="cx-story">
          <button className="cx-arrow" onClick={() => move(-1)} disabled={list.length < 2} aria-label="Previous story">‹</button>
          <figure>
            {playing && video ? (
              video.kind === "embed"
                ? <iframe src={`${video.src}${video.src.includes("?") ? "&" : "?"}autoplay=1`} title={s.title} allow="autoplay; encrypted-media" allowFullScreen />
                : <video src={video.src} controls autoPlay playsInline />
            ) : (
              <>
                <img src={photo} alt={s.name} />
                {video && <button className="cx-play" onClick={() => setPlaying(true)} aria-label="Play video">▶</button>}
                <figcaption>{video ? `Watch ${s.name}’s story` : s.sample ? "Sample story" : s.name}</figcaption>
              </>
            )}
          </figure>
          <article key={s.id} tabIndex="0">
            <h3>{s.title}</h3>
            <p>{s.story}</p>
            <small>– {s.name}, {c.role}{s.sample ? " (sample)" : ""}</small>
          </article>
          <button className="cx-arrow" onClick={() => move(1)} disabled={list.length < 2} aria-label="Next story">›</button>
        </div>
      </section>

      <section className="cx-cta">
        <span aria-hidden="true">🤝</span>
        <div><h2>{c.ctaTitle}</h2><p>{c.ctaText}</p></div>
        <Link {...start} className="cx-btn cx-gold">{c.ctaButton} →</Link>
      </section>
    </div>
  );
}
