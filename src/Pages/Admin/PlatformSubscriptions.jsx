// ============================================================================
// FILE: src/Pages/Admin/PlatformSubscriptions.jsx   Route: /admin/platform/subscriptions   (also ?product=elimu  ?state=grace)
// Every client of every product in one list: status, plan, paid-until and what is owed. Tap a row to manage that client in its own page.
// ============================================================================
import React, { useMemo, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { Search, Download, RefreshCw } from "lucide-react";
import { money, dateText, downloadCsv } from "./elimuAdminApi";
import { P, SHAPE, lift, num, Avatar, Page, Notice, Loading, Empty, Chips, btn, btnGhost, inputCls, inputStyle } from "./elimuOwnerUi";
import { usePlatform, STATE_UI, ROUTES } from "./platformApi";
import { PlatformOwnerGate, ProductTag, StatePill, prod } from "./platformUi";

const RANK = { ended: 4, suspended: 3, grace: 2, active: 1, free: 0, none: 0 };
const PRODUCTS = [["all", "All products"], ["elimu", "Elimu"], ["pos", "My Business"], ["chama", "Chama"]];
const STATES = [["all", "All"], ["active", "Active"], ["grace", "Overdue"], ["ended", "Stopped"], ["suspended", "Suspended"], ["free", "Free plan"], ["none", "Not set up"]];

function Subscriptions() {
  const { data: d, loading, reload } = usePlatform();
  const [params, setParams] = useSearchParams(); const [q, setQ] = useState(""); const [sort, setSort] = useState("risk");
  const product = params.get("product") || "all"; const state = params.get("state") || "all";
  const set = (k, v) => { const p = new URLSearchParams(params); if (v === "all") p.delete(k); else p.set(k, v); setParams(p); };
  const base = useMemo(() => (d ? d.clients.filter((c) => product === "all" || c.product === product) : []), [d, product]);
  const list = useMemo(() => {
    let r = base.filter((c) => state === "all" || c.state === state);
    const t = q.trim().toLowerCase(); if (t) r = r.filter((c) => `${c.name} ${c.code || ""} ${c.phone || ""} ${c.email || ""}`.toLowerCase().includes(t));
    const by = { risk: (a, b) => (RANK[b.state] - RANK[a.state]) || (b.due - a.due), name: (a, b) => a.name.localeCompare(b.name), due: (a, b) => b.due - a.due, expiry: (a, b) => String(a.paid_until || "9").localeCompare(String(b.paid_until || "9")) };
    return [...r].sort(by[sort]);
  }, [base, state, q, sort]);
  const counts = useMemo(() => { const c = { all: base.length }; base.forEach((x) => { c[x.state] = (c[x.state] || 0) + 1; }); return c; }, [base]);
  const exportCsv = () => downloadCsv("platform-subscriptions.csv", list.map((c) => ({ Product: prod(c.product).label, Client: c.name, Code: c.code || "", Status: STATE_UI[c.state].label, Plan: c.plan, "Paid until": c.paid_until || "", "Days left": c.days_left ?? "", "Monthly bill": c.monthly, "Amount due": c.due, Phone: c.phone || "", Email: c.email || "" })));
  const monthly = list.reduce((a, c) => a + c.monthly, 0); const due = list.reduce((a, c) => a + c.due, 0);
  return (
    <Page wide title="Subscriptions" subtitle="Every client of every product, whether they are paid up and when they renew."
      actions={<div className="flex gap-2"><button type="button" onClick={exportCsv} disabled={!list.length} className={btn} style={btnGhost}><Download size={15} /> Export CSV</button><button type="button" onClick={reload} className={btn} style={btnGhost}><RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Refresh</button></div>}>
      <Chips items={PRODUCTS.map(([k, l]) => [k, l])} value={product} onChange={(k) => set("product", k)} />
      <div className="mt-2"><Chips items={STATES.map(([k, l]) => [k, l, counts[k] || 0])} value={state} onChange={(k) => set("state", k)} /></div>
      <div className="flex gap-2 my-3 flex-wrap"><div className="relative flex-1 min-w-[220px]"><Search size={16} className="absolute left-3.5 top-3.5" style={{ color: P.muted }} /><input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, code, phone or email" aria-label="Search" className={`${inputCls} pl-10`} style={inputStyle} /></div>
        <select value={sort} onChange={(e) => setSort(e.target.value)} aria-label="Sort" className="min-h-[46px] px-3 rounded-xl text-sm bg-white" style={inputStyle}><option value="risk">Sort: needs attention first</option><option value="due">Sort: amount due</option><option value="expiry">Sort: renewal date</option><option value="name">Sort: name</option></select></div>
      {d && Object.keys(d.errors).some((k) => ["schools", "chamas", "posApproved"].includes(k)) && <Notice>One product could not load, so its clients are missing from this list. Open the dashboard to see which.</Notice>}
      {!d ? <Loading /> : list.length === 0 ? <Empty>No clients match.</Empty> : (<>
        <div className="relative pl-6" style={{ background: P.paper, borderRadius: SHAPE.ledger, boxShadow: lift, border: `1px solid ${P.border}` }}>
          <span aria-hidden="true" className="absolute left-3 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
          {list.map((c, i) => (
            <Link key={c.key} to={c.link} className="flex items-center gap-3 pr-4 py-3.5" style={{ borderTop: i ? `1px solid ${P.rule}` : "none" }}>
              <Avatar name={c.name} size={40} />
              <div className="min-w-0 flex-1"><div className="font-extrabold truncate" style={{ color: P.ink }}>{c.name}</div>
                <div className="text-[12px] flex items-center gap-1.5 flex-wrap" style={{ color: P.muted }}><ProductTag product={c.product} plain />{c.code && <span className="font-mono">· {c.code}</span>}{c.sizeLabel && <span>· {c.sizeLabel}</span>}{c.plan && c.product === "chama" && <span>· {c.plan} plan</span>}</div>
                <div className="text-[12px]" style={{ color: P.muted }}>{c.paid_until ? `Paid until ${dateText(c.paid_until)}${c.days_left !== null ? ` (${c.days_left < 0 ? `${-c.days_left} days ago` : `in ${c.days_left} days`})` : ""}` : c.product === "pos" ? "No expiry date for My Business" : "No licence yet"}</div></div>
              <div className="text-right shrink-0"><StatePill state={c.state} />{c.due > 0 ? <div className="text-[12px] font-extrabold mt-1" style={{ color: P.owed }}>{money(c.due)} due</div> : c.monthly > 0 ? <div className="text-[12px] font-bold mt-1 tabular-nums" style={{ color: P.text }}>{money(c.monthly)}/mo</div> : null}</div>
            </Link>))}
        </div>
        <p className="text-[12.5px] mt-3" style={{ color: P.muted }}>{list.length} client{list.length === 1 ? "" : "s"} · {num(monthly) !== "0" ? `${money(monthly)} billed per month · ` : ""}{due > 0 ? `${money(due)} overdue` : "nothing overdue"}. Billing amounts exist for Elimu only; <Link to={ROUTES.payments} style={{ color: P.primary }} className="font-bold">record My Business and Chama payments</Link> to track them.</p></>)}
    </Page>
  );
}
export default function PlatformSubscriptions() { return <PlatformOwnerGate><Subscriptions /></PlatformOwnerGate>; }
