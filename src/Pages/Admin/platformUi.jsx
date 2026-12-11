// ============================================================================
// FILE: src/Pages/Admin/platformUi.jsx
// Shared pieces for the platform owner pages: the gate, product identity, state pill, the stacked revenue chart and small helpers.
// Builds on elimuOwnerUi.jsx so both consoles look like one family.
// ============================================================================
import React, { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { School, Store, PiggyBank, Landmark } from "lucide-react";
import { elimuAdmin } from "./elimuAdminApi";
import { P, Loading } from "./elimuOwnerUi";
import { STATE_UI } from "./platformApi";

export const PRODUCT = {
  elimu: { label: "Elimu", Icon: School, color: P.primary, tint: P.tint },
  pos: { label: "My Business", Icon: Store, color: P.accentDeep, tint: P.accentTint },
  chama: { label: "Chama", Icon: PiggyBank, color: "#2F5D8A", tint: "#E3EDF7" },
  sacco: { label: "SACCO", Icon: Landmark, color: "#6B2D86", tint: "#F1E6F7" },
  other: { label: "Other", Icon: Landmark, color: "#5C5648", tint: "#F1ECE3" },
};
export const prod = (k) => PRODUCT[k] || PRODUCT.other;
export const HEALTH_COLOR = { active: "#3FBF92", free: "#7FA6CC", grace: P.accent, ended: "#E5836B", suspended: "#B58CD0", none: "#8E8A7B" };

// Same check as the Elimu pages: only people on the owners list get in.
export function PlatformOwnerGate({ children }) {
  const [ok, setOk] = useState(null);
  useEffect(() => { elimuAdmin.isOwner().then(setOk); }, []);
  if (ok === null) return <Loading />;
  if (!ok) return (
    <div className="p-8 max-w-md mx-auto text-center">
      <h1 className="text-lg font-black" style={{ color: P.ink }}>This page is for the platform owner</h1>
      <p className="text-sm mt-2" style={{ color: P.muted }}>Your sign-in is not on the owners list. Ask the platform owner to add it under Elimu team, then reload this page.</p>
    </div>
  );
  return children;
}

export function ProductTag({ product, plain }) {
  const p = prod(product); const Icon = p.Icon;
  if (plain) return <span className="inline-flex items-center gap-1 font-bold" style={{ color: p.color }}><Icon size={12} />{p.label}</span>;
  return <span className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-bold whitespace-nowrap" style={{ background: p.tint, color: p.color }}><Icon size={12} />{p.label}</span>;
}
export function StatePill({ state }) {
  const s = STATE_UI[state] || STATE_UI.none;
  return <span className="inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11.5px] font-bold whitespace-nowrap" style={{ background: s.bg, color: s.fg }}><i className="w-1.5 h-1.5 rounded-full" style={{ background: s.fg }} />{s.label}</span>;
}
export function SectionHead({ title, sub, to, label = "See all", badge }) {
  return (
    <div className="flex items-end justify-between mb-2 gap-3">
      <div><h2 className="text-[17px] font-black" style={{ color: P.ink }}>{title}{badge > 0 && <span className="ml-2 align-middle inline-flex min-w-[22px] h-[22px] px-1.5 items-center justify-center rounded-full text-[12px] text-white" style={{ background: P.owed }}>{badge}</span>}</h2>{sub && <p className="text-[12.5px]" style={{ color: P.muted }}>{sub}</p>}</div>
      {to && <Link to={to} className="text-[13px] font-bold shrink-0" style={{ color: P.primary }}>{label}</Link>}
    </div>
  );
}
export function SegBar({ parts, dark }) {
  const total = Math.max(1, parts.reduce((a, p) => a + p.value, 0));
  return (
    <div className="flex h-2.5 rounded-full overflow-hidden gap-[3px]" style={{ background: dark ? "rgba(255,255,255,.10)" : P.soft }} role="img" aria-label="Clients by status">
      {parts.filter((p) => p.value > 0).map((p) => <span key={p.key} style={{ width: `${(p.value / total) * 100}%`, background: p.color }} />)}
    </div>
  );
}
const SERIES = [["elimu", P.primary], ["pos", P.accent], ["chama", "#2F5D8A"], ["other", "#8E8A7B"]];
export function StackedBars({ data }) {
  const max = Math.max(1, ...data.map((d) => d.elimu + d.pos + d.chama + d.other));
  return (
    <svg viewBox="0 0 300 110" className="w-full h-32" role="img" aria-label="Money collected in the last six months">
      {data.map((d, i) => {
        const x = i * 50 + 8; let y = 86; const total = d.elimu + d.pos + d.chama + d.other;
        const bars = SERIES.map(([k, c]) => { const h = (d[k] / max) * 62; if (h <= 0) return null; y -= h; return <rect key={k} x={x} y={y} width="34" height={Math.max(h, 2)} fill={c} rx="3" />; });
        return (
          <g key={d.month}>
            {total === 0 && <rect x={x} y={83} width="34" height="3" rx="1.5" fill={P.border} />}
            {bars}
            <text x={x + 17} y="101" textAnchor="middle" fontSize="9.5" fill={P.muted}>{d.month.slice(5)}/{d.month.slice(2, 4)}</text>
            {total > 0 && <text x={x + 17} y={y - 4} textAnchor="middle" fontSize="8.5" fontWeight="700" fill={P.ink}>{total >= 1000 ? `${Math.round(total / 100) / 10}k` : Math.round(total)}</text>}
          </g>
        );
      })}
    </svg>
  );
}
export function Legend({ keys = ["elimu", "pos", "chama"] }) {
  return <div className="flex flex-wrap gap-x-4 gap-y-1 text-[11.5px]" style={{ color: P.muted }}>{keys.map((k) => <span key={k} className="inline-flex items-center gap-1.5"><i className="w-2.5 h-2.5 rounded-sm" style={{ background: SERIES.find((s) => s[0] === k)[1] }} />{prod(k).label}</span>)}</div>;
}
export function relTime(iso) {
  if (!iso) return "";
  const s = (Date.now() - new Date(iso).getTime()) / 1000;
  if (s < 60) return "just now"; if (s < 3600) return `${Math.floor(s / 60)} min ago`; if (s < 86400) return `${Math.floor(s / 3600)} h ago`; if (s < 604800) return `${Math.floor(s / 86400)} d ago`;
  return new Date(iso).toLocaleDateString("en-KE", { day: "numeric", month: "short" });
}
// Kenyan numbers: 0712... or 254712... -> wa.me link
export function waLink(phone) {
  let d = String(phone || "").replace(/\D/g, ""); if (!d) return null;
  if (d.startsWith("0")) d = `254${d.slice(1)}`; return `https://wa.me/${d}`;
}
