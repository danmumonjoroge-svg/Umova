// src/Public/ChamaExplore.js -- Explore Chama page (/product/chama). Styles: ChamaExplore.css
import React, { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../supabaseClient";
import { parseVideo } from "../utils/storyVideo";
import heroPhoto from "../asset/home/chama-hero.jpg";
import samplePhoto from "../asset/home/chama.jpg";
import "./ChamaExplore.css";

const START = { pathname: "/chama" };
const START_STATE = { screen: "register_chama" };

const ICONS = {
  group: <><circle cx="12" cy="7" r="3.5"/><circle cx="4.5" cy="9" r="2.5"/><circle cx="19.500" cy="9" r="2.500"/><path d="M6 20c0-8 12-8 12 0zM0 18c0-4 3-6 6-5-1.500 1.500-2 3-2 5zM24 18c0-4-3-6-6-5 1.500 1.500 2 3 2 5z"/></>,
  coins: <><ellipse cx="9" cy="14" rx="7" ry="2.500"/><path d="M2 16c0 3.500 14 3.500 14 0v2c0 4-14 4-14 0z"/><ellipse cx="15" cy="5" rx="7" ry="2.500"/><path d="M8 7c0 3.500 14 3.500 14 0v2c0 4-14 4-14 0zM17 13c3 0 5-1 5-2v3c0 1-2 2-5 2z"/></>,
  shield: <path fillRule="evenodd" d="M12 2l8 3v6c0 5.500-3.500 9-8 11-4.500-2-8-5.500-8-11V5zM7 12l3.500 3.500L17 9l-1.500-1.500-5 5-2-2z"/>,
  chart: <><path d="M3 15h4v7H3zM10 12h4v10h-4zM17 9h4v13h-4zM2 11l7-6 3 3 5-5h-3V1h8v8h-2V5l-8 8-3-3-5 4z"/></>,
  calendar: <path fillRule="evenodd" d="M6 2h2v2h8V2h2v2h3v17H3V4h3zM5 10v9h14v-9z"/>,
  heart: <path d="M12 21C-6 10 5-2 12 6c7-8 18 4 0 15z"/>,
};
const Icon = ({ name }) => <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">{ICONS[name]}</svg>;

const FEATURES = [
  ["group", "Group Management", "Manage your chama members easily."],
  ["coins", "Member Contributions", "Track contributions and view balances."],
  ["shield", "Loans & Savings", "Offer loans and grow your savings."],
  ["chart", "Financial Reports", "Get real-time reports and insights."],
  ["calendar", "Meetings & Minutes", "Record attendance and decisions."],
  ["heart", "Welfare Support", "Keep welfare contributions in order."],
];

// Shown only until a real Chama story is published. Labelled so visitors are not misled.
const SAMPLE = {
  id: "sample", sample: true, name: "Mama Joyce", title: "From a Small Contribution to a Big Dream",
  story: "Mama Joyce joined her chama three years ago with just KES 500 per month. Today, her business has grown, and she is able to support her family and educate her children.\n\n“I am grateful for Umova Chama. It has brought financial discipline and hope to my life.”",
};

export default function ChamaExplore() {
  const track = useRef(null);
  const [stories, setStories] = useState([]);
  const [at, setAt] = useState(0);
  const [playing, setPlaying] = useState(false);

  useEffect(() => {
    let live = true;
    supabase.from("member_stories").select("*").eq("product", "chama").order("created_at", { ascending: false })
      .then(({ data }) => { if (live && data) setStories(data); });
    return () => { live = false; };
  }, []);

  const list = stories.length ? stories : [SAMPLE];
  const s = list[at % list.length];
  const video = parseVideo(s.video_url);
  const photo = s.image_url || samplePhoto;
  const move = (d) => { setPlaying(false); setAt((at + d + list.length) % list.length); };
  const slide = (d) => track.current.scrollBy({ left: d * track.current.clientWidth * 0.8, behavior: "smooth" });

  return (
    <div className="cx-page">
      <section className="cx-hero">
        <img className="cx-photo" src={heroPhoto} alt="Chama members looking at a tablet together" />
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
          <span className="cx-chip"><Icon name="group" />Chama</span>
          <nav>
            <Link to="/chama" className="cx-btn cx-white">Login</Link>
            <Link to={START} state={START_STATE} className="cx-btn cx-green">Get Started →</Link>
          </nav>
        </header>

        <div className="cx-copy">
          <span className="cx-tag">Explore Chama</span>
          <h1>Save Together.<span>Grow Together.</span></h1>
          <p>The modern way to manage your chama, save more, access loans and grow as a group.</p>
          <div>
            <Link to={START} state={START_STATE} className="cx-btn cx-gold">Start a Chama →</Link>
            <Link to="/chama" className="cx-btn cx-ghost">Member Login</Link>
          </div>
        </div>
      </section>

      <section className="cx-features">
        <h2>Powerful Chama Features</h2>
        <div className="cx-carousel">
          <button className="cx-arrow" onClick={() => slide(-1)} aria-label="Previous features">‹</button>
          <ul ref={track} tabIndex="0">
            {FEATURES.map(([icon, title, text]) => (
              <li key={title}><i><Icon name={icon} /></i><h3>{title}</h3><p>{text}</p></li>
            ))}
          </ul>
          <button className="cx-arrow" onClick={() => slide(1)} aria-label="More features">›</button>
        </div>
      </section>

      <section className="cx-stories">
        <h2>Our Chama Members’ Stories</h2>
        <p>See how our chamas are transforming lives.</p>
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
            <small>– {s.name}, Chama Member{s.sample ? " (sample)" : ""}</small>
          </article>
          <button className="cx-arrow" onClick={() => move(1)} disabled={list.length < 2} aria-label="Next story">›</button>
        </div>
      </section>

      <section className="cx-cta">
        <span aria-hidden="true">🤝</span>
        <div><h2>Join a Chama Today</h2><p>Together, we achieve more.</p></div>
        <Link to={START} state={START_STATE} className="cx-btn cx-gold">Get Started →</Link>
      </section>
    </div>
  );
}
