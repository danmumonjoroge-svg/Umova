// ============================================================================
// FILE: src/Pages/Admin/OwnerNav.jsx
// The strip at the top of every owner page: a Back button, one tab per product (Platform / Elimu / My Business / Chama), the pages inside
// the current product, and links that open that product's own app in a NEW tab, so the owner console is still there when you come back.
// Drawn from ownerMenu.js. Page (elimuOwnerUi.jsx) shows it automatically; the older POS pages add it with one line.
// Colours are written out here on purpose, so this file does not import elimuOwnerUi (which imports this one).
// ============================================================================
import React from "react";
import { Link, useLocation, useNavigate } from "react-router-dom";
import { ChevronLeft, ArrowUpRight } from "lucide-react";
import { OWNER_MENU, OWNER_ROUTES } from "./ownerMenu";

const C = { paper: "#FFFDF7", border: "#E3DBB8", dark: "#12261F", text: "#23382B", muted: "#6F7461", primary: "#1F6B45", accent: "#C9A227", accentTint: "#F6EBC4", accentDeep: "#8A6D0B", soft: "#F4EFD3" };

export default function OwnerNav() {
  const { pathname } = useLocation(); const go = useNavigate();
  const cur = OWNER_MENU.find((m) => pathname.startsWith(m.base));
  if (!cur) return null;
  const hasHistory = typeof window !== "undefined" && !!window.history.state && window.history.state.idx > 0;
  const atRoot = pathname === OWNER_ROUTES.dashboard;
  const back = () => (hasHistory ? go(-1) : go(OWNER_ROUTES.dashboard));
  const sectionOn = (s) => (s.exact ? pathname === s.to : pathname.startsWith(s.to));
  return (
    <nav aria-label="Owner console" className="mb-4 space-y-2">
      <div className="flex items-center gap-2">
        {!(atRoot && !hasHistory) && (
          <button type="button" onClick={back} aria-label="Go back" className="shrink-0 w-11 h-11 rounded-full inline-flex items-center justify-center transition active:scale-95" style={{ background: C.paper, border: `1px solid ${C.border}`, color: C.text }}><ChevronLeft size={20} /></button>)}
        <div className="flex gap-2 overflow-x-auto flex-1 py-0.5 -mx-1 px-1" role="tablist" aria-label="Products">
          {OWNER_MENU.map((m) => { const on = m.key === cur.key; return (
            <Link key={m.key} to={m.to} role="tab" aria-selected={on} className="shrink-0 min-h-[40px] px-4 inline-flex items-center rounded-full text-[13px] font-bold transition"
              style={on ? { background: C.dark, color: "#fff" } : { background: C.paper, color: C.text, border: `1px solid ${C.border}` }}>{m.label}</Link>); })}
        </div>
      </div>
      {cur.sections.length > 1 && (
        <div className="flex gap-1 overflow-x-auto -mx-1 px-1" style={{ borderBottom: `1px solid ${C.border}` }} role="tablist" aria-label={`${cur.label} pages`}>
          {cur.sections.map((s) => { const on = sectionOn(s); return (
            <Link key={s.to} to={s.to} role="tab" aria-selected={on} className="shrink-0 px-3.5 py-2.5 text-[13px] font-bold -mb-px"
              style={{ color: on ? C.primary : C.muted, borderBottom: `3px solid ${on ? C.primary : "transparent"}` }}>{s.label}</Link>); })}
        </div>)}
      {cur.external.length > 0 && (
        <div className="flex flex-wrap gap-2">
          {cur.external.map((x) => (
            <a key={x.href} href={x.href} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 min-h-[40px] px-4 rounded-full text-[13px] font-extrabold transition active:scale-[.98]"
              style={{ background: C.accentTint, color: C.accentDeep }}>{x.label}<ArrowUpRight size={15} /></a>))}
        </div>)}
    </nav>
  );
}
