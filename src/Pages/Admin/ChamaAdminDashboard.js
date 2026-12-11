// ============================================================================
// FILE: src/Pages/Admin/ChamaAdminDashboard.js   Route: /admin/chama   (replaces the plain table page)
// The owner's view of every Chama: who is paying, who is overdue, who is on the free plan, what is renewing, the money received and the
// help requests. One card per Chama (no wide table, so it reads on a phone); tap a card for its sheet: contact, licence dates,
// payment history and a form to record a payment. Chama's own app (/chama) and its licence manager (/platform-admin) stay separate;
// they open from the buttons at the top in a new tab.
// Money and help requests need platform_owner_1033.sql; until it is run the page says so instead of showing zeros.
// ============================================================================
import React, { useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { Search, RefreshCw, Phone, MessageCircle, CalendarClock, ArrowUpRight } from "lucide-react";
import { money, dateText } from "./elimuAdminApi";
import { P, SHAPE, lift, num, Card, Eyebrow, Avatar, Page, Notice, Loading, Empty, Chips, Sheet, btn, btnPrimary, btnGhost, inputCls, inputStyle } from "./elimuOwnerUi";
import { usePlatform, platformAdmin, ROUTES, STATE_UI } from "./platformApi";
import { PlatformOwnerGate, StatePill, SectionHead, SegBar, StackedBars, HEALTH_COLOR, relTime, waLink } from "./platformUi";

const RANK = { suspended: 3, grace: 2, active: 1, free: 0 };
const FILTERS = [["all", "All"], ["active", "Active"], ["grace", "Overdue"], ["suspended", "Suspended"], ["free", "Free plan"]];
const Stat = ({ label, value }) => <div className="rounded-2xl p-3" style={{ background: P.soft }}><div className="text-[16px] font-black tabular-nums" style={{ color: P.ink }}>{value}</div><div className="text-[11.5px]" style={{ color: P.muted }}>{label}</div></div>;
const Field = ({ label, children }) => <label className="block text-[12px] font-bold" style={{ color: P.muted }}>{label}<div className="mt-1">{children}</div></label>;
const Section = ({ title, children }) => <section className="mt-6"><h3 className="text-[14px] font-black mb-2" style={{ color: P.ink }}>{title}</h3>{children}</section>;
const DAY = 86400000;

function Hero({ list, onFilter }) {
  const h = {}; list.forEach((c) => { h[c.state] = (h[c.state] || 0) + 1; });
  const paying = list.filter((c) => c.state !== "free").length;
  const fresh = list.filter((c) => c.created && Date.now() - new Date(c.created).getTime() <= 30 * DAY).length;
  const keys = ["active", "grace", "suspended", "free"];
  return (
    <Card tone="dark" shape="hero" className="relative overflow-hidden p-5 md:p-6 h-full flex flex-col">
      <svg aria-hidden="true" viewBox="0 0 200 200" className="absolute -right-10 -top-12 w-56 h-56 opacity-[.16]" fill="none" stroke={P.accent} strokeWidth="1.5"><circle cx="100" cy="100" r="40" /><circle cx="100" cy="100" r="62" /><circle cx="100" cy="100" r="84" /></svg>
      <Eyebrow color={P.accent}>Chamas using the platform</Eyebrow>
      <div className="mt-1 flex items-end gap-4 flex-wrap"><span className="text-[56px] md:text-[64px] leading-none font-black tracking-tight tabular-nums">{num(list.length)}</span><span className="pb-2 text-sm opacity-80">{fresh > 0 ? `${fresh} joined in the last 30 days` : "no new chamas in 30 days"}</span></div>
      <p className="mt-1 text-sm opacity-85"><b className="font-extrabold">{paying}</b> on a paid plan · <b className="font-extrabold">{h.free || 0}</b> on the free plan</p>
      <div className="mt-auto pt-6"><SegBar dark parts={keys.map((k) => ({ key: k, value: h[k] || 0, color: HEALTH_COLOR[k] }))} />
        <div className="mt-3 flex flex-wrap gap-2">{keys.map((k) => <button key={k} type="button" onClick={() => onFilter(k)} className="rounded-full px-3 py-1.5 text-[12px] font-bold" style={{ background: "rgba(255,255,255,.10)", color: "#fff" }}>{STATE_UI[k].label} <b className="ml-1">{h[k] || 0}</b></button>)}</div></div>
    </Card>
  );
}

function Money({ d, pays }) {
  const last = d.revenue[d.revenue.length - 1]; const total = pays.reduce((a, p) => a + p.amount, 0);
  const series = d.revenue.map((r) => ({ month: r.month, elimu: 0, pos: 0, chama: r.chama, other: 0 }));
  return (
    <Card shape="ledger" className="relative p-5 pl-7 overflow-hidden h-full" style={{ background: P.paper }}>
      <span aria-hidden="true" className="absolute left-3 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
      <div className="flex items-start justify-between gap-3">
        <div><Eyebrow>Received this month</Eyebrow><div className="text-[30px] font-black tracking-tight tabular-nums" style={{ color: P.jade }}>{money(last ? last.chama : 0)}</div><div className="text-[12px]" style={{ color: P.muted }}>All recorded {money(total)}</div></div>
        <Link to={ROUTES.payments} className="text-[12px] font-bold inline-flex items-center gap-0.5" style={{ color: P.primary }}>Record <ArrowUpRight size={14} /></Link></div>
      <div className="mt-2"><StackedBars data={series} /></div>
      {!d.installed.pay && <p className="text-[11.5px] mt-1" style={{ color: P.muted }}>Chama payments are not tracked yet. Run platform_owner_1033.sql to start recording them.</p>}
    </Card>
  );
}

function ChamaCard({ c, last, onOpen }) {
  const st = STATE_UI[c.state]; const left = c.days_left; const pct = c.state === "active" && left !== null ? Math.max(4, Math.min(100, (left / 90) * 100)) : 0;
  return (
    <button type="button" onClick={onOpen} className="text-left relative pl-5 pr-4 py-4 transition active:scale-[.985] hover:-translate-y-0.5 w-full" style={{ background: P.paper, borderRadius: "6px 22px 22px 6px", boxShadow: lift, border: `1px solid ${P.border}` }}>
      <span aria-hidden="true" className="absolute left-0 top-0 bottom-0 w-1.5" style={{ background: st.fg, borderRadius: "6px 0 0 6px" }} />
      <div className="flex items-start gap-3"><Avatar name={c.name} size={44} />
        <div className="min-w-0 flex-1"><div className="font-extrabold leading-tight" style={{ color: P.ink }}>{c.name}</div><div className="text-[11.5px] font-mono mt-0.5" style={{ color: P.muted }}>{c.code || "No number"}</div></div>
        <div className="flex flex-col items-end gap-1 shrink-0"><StatePill state={c.state} /><span className="rounded-full px-2 py-0.5 text-[11px] font-bold capitalize" style={{ background: P.soft, color: P.text }}>{c.plan || "no plan"}</span></div></div>
      <div className="mt-3 text-[12.5px]" style={{ color: P.muted }}>
        {c.state === "free" ? "Free plan: no expiry date." : c.paid_until ? `${left !== null && left < 0 ? "Expired" : "Expires"} ${dateText(c.paid_until)}${left !== null ? ` (${left < 0 ? `${-left} days ago` : `in ${left} days`})` : ""}` : "No expiry date set."}</div>
      {pct > 0 && <div className="h-1.5 rounded-full mt-1.5" style={{ background: P.soft }}><div className="h-1.5 rounded-full" style={{ width: `${pct}%`, background: left <= 14 ? P.accent : P.primary }} /></div>}
      <div className="mt-2 flex items-center justify-between text-[12px]" style={{ color: P.muted }}><span>{c.phone || "No phone"}</span><span>{last ? `Last paid ${dateText(last.paid_on)}` : "No payment recorded"}</span></div>
    </button>
  );
}

function ChamaSheet({ c, d, onClose, onDone }) {
  const [f, setF] = useState({ amount: "", months: "1", reference: "", method: "M-Pesa", paid_on: new Date().toISOString().slice(0, 10) });
  const [busy, setBusy] = useState(false); const [err, setErr] = useState(""); const [ok, setOk] = useState("");
  const pays = d.payments.filter((p) => p.product === "chama" && p.ref === c.id); const paid = pays.reduce((a, p) => a + p.amount, 0); const wa = waLink(c.phone); const st = c.state;
  const save = async () => {
    setErr(""); setOk(""); if (!f.amount || Number(f.amount) <= 0) return setErr("Enter the amount received.");
    setBusy(true);
    try {
      const r = await platformAdmin.addPayment({ product: "chama", client_ref: c.id, client_name: c.name, ...f });
      setOk(r?.licence_extended ? `Payment saved. The licence now runs to ${dateText(r.new_expiry)}.` : "Payment saved. The licence date was not changed (free plan, or it could not be moved). Check it in the Licence manager.");
      setF((p) => ({ ...p, reference: "", amount: "" })); await onDone();
    } catch (e) { setErr(e.message); } finally { setBusy(false); }
  };
  return (
    <Sheet title={c.name} subtitle={`Chama number ${c.code || "not set"}`} onClose={onClose}>
      {err && <Notice>{err}</Notice>}{ok && <Notice kind="ok">{ok}</Notice>}
      <Card tone="dark" shape="hero" className="p-5">
        <div className="flex items-center justify-between gap-3 flex-wrap"><StatePill state={st} /><span className="text-[13px] opacity-85 capitalize">{c.plan || "no plan"} plan</span></div>
        <div className="mt-3 text-[22px] font-black leading-tight">{st === "free" ? "Free plan" : c.paid_until ? `${c.days_left < 0 ? "Expired" : "Runs to"} ${dateText(c.paid_until)}` : "No expiry date"}</div>
        {c.days_left !== null && st !== "free" && <div className="text-[12.5px] opacity-80 mt-1">{c.days_left < 0 ? `${-c.days_left} days overdue` : `${c.days_left} days left`}</div>}
      </Card>
      <Section title="Contact">
        {c.phone ? <div className="flex flex-wrap gap-2 text-[13px] font-bold"><a href={`tel:${c.phone}`} className="inline-flex items-center gap-1.5 rounded-full px-3.5 py-2" style={{ background: P.tint, color: P.deep }}><Phone size={14} />{c.phone}</a>{wa && <a href={wa} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 rounded-full px-3.5 py-2" style={{ background: P.jadeBg, color: "#075B43" }}><MessageCircle size={14} />WhatsApp</a>}</div> : <p className="text-sm" style={{ color: P.muted }}>No phone number on file.</p>}</Section>
      <Section title="At a glance"><div className="grid grid-cols-3 gap-2"><Stat label="Joined" value={c.created ? dateText(c.created) : "—"} /><Stat label="Paid so far" value={money(paid)} /><Stat label="Payments" value={pays.length} /></div></Section>
      <Section title="Record a payment received">
        {!d.installed.pay ? <p className="text-sm rounded-2xl p-3" style={{ background: P.waitBg, color: P.wait }}>Run platform_owner_1033.sql on the database to record Chama payments.</p> : (<>
          <div className="grid grid-cols-2 gap-3"><Field label="Amount (KES)"><input className={inputCls} style={inputStyle} inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></Field>
            <Field label="Months covered"><input className={inputCls} style={inputStyle} inputMode="numeric" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} /></Field>
            <Field label="Reference (e.g. M-Pesa code)"><input className={inputCls} style={inputStyle} value={f.reference} onChange={(e) => setF({ ...f, reference: e.target.value })} /></Field>
            <Field label="Date paid"><input type="date" className={inputCls} style={inputStyle} value={f.paid_on} onChange={(e) => setF({ ...f, paid_on: e.target.value })} /></Field></div>
          <button type="button" disabled={busy} className={`${btn} mt-3`} style={btnPrimary} onClick={save}>{busy ? "Saving…" : "Save payment"}</button></>)}</Section>
      <Section title="Payment history">{pays.length === 0 ? <p className="text-sm" style={{ color: P.muted }}>No payments recorded yet.</p> : (
        <div className="space-y-2">{pays.slice(0, 8).map((p) => <div key={p.key} className="flex items-center justify-between gap-3 rounded-2xl px-4 py-3" style={{ background: P.paper, border: `1px solid ${P.border}` }}><div className="text-[13px]"><b style={{ color: P.ink }}>{dateText(p.paid_on)}</b><div style={{ color: P.muted }}>{p.months} month{p.months === 1 ? "" : "s"}{p.reference ? ` · ${p.reference}` : ""}</div></div><b className="tabular-nums" style={{ color: P.jade }}>{money(p.amount)}</b></div>)}</div>)}</Section>
      <Section title="Licence"><p className="text-sm mb-2" style={{ color: P.muted }}>Suspending, changing the plan or the exact expiry date is done in the Chama licence manager.</p>
        <a href={ROUTES.chamaLicence} target="_blank" rel="noreferrer" className={btn} style={btnGhost}>Open licence manager <ArrowUpRight size={15} /></a></Section>
    </Sheet>
  );
}

function Dashboard() {
  const { data: d, loading, reload } = usePlatform({ only: ["chamas", "gPay", "gHelp"] });
  const [filter, setFilter] = useState("all"); const [q, setQ] = useState(""); const [sort, setSort] = useState("risk"); const [open, setOpen] = useState(null);
  const all = useMemo(() => (d ? d.clients.filter((c) => c.product === "chama") : []), [d]);
  const pays = useMemo(() => (d ? d.payments.filter((p) => p.product === "chama") : []), [d]);
  const lastPay = (c) => pays.find((p) => p.ref === c.id);
  const counts = useMemo(() => { const x = { all: all.length }; all.forEach((c) => { x[c.state] = (x[c.state] || 0) + 1; }); return x; }, [all]);
  const list = useMemo(() => {
    let r = all.filter((c) => filter === "all" || c.state === filter); const t = q.trim().toLowerCase(); if (t) r = r.filter((c) => `${c.name} ${c.code || ""} ${c.phone || ""}`.toLowerCase().includes(t));
    const by = { risk: (a, b) => (RANK[b.state] - RANK[a.state]) || String(a.paid_until || "9").localeCompare(String(b.paid_until || "9")), expiry: (a, b) => String(a.paid_until || "9").localeCompare(String(b.paid_until || "9")), name: (a, b) => a.name.localeCompare(b.name), newest: (a, b) => String(b.created || "").localeCompare(String(a.created || "")) };
    return [...r].sort(by[sort]);
  }, [all, filter, q, sort]);
  const renewals = all.filter((c) => c.state === "active" && c.days_left !== null && c.days_left >= 0 && c.days_left <= 30).sort((a, b) => a.days_left - b.days_left);
  const risk = all.filter((c) => c.state === "grace" || c.state === "suspended").length;
  const help = d ? d.help.filter((h) => h.product === "chama" && h.status === "NEW").slice(0, 3) : [];
  const sel = open && all.find((c) => c.id === open);
  return (
    <Page wide title="Chama management" subtitle="Every Chama, its plan and licence, the money received and the help requests."
      actions={<button type="button" onClick={reload} className={btn} style={btnGhost}><RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Refresh</button>}>
      {d?.errors.chamas && <Notice>{d.errors.chamas}</Notice>}
      {!d ? <Loading /> : (
        <div className="space-y-5">
          {risk > 0 && <div className="rounded-2xl px-4 py-3 text-[13.5px]" style={{ background: P.owedBg, color: P.owed }}><b>{risk} chama{risk === 1 ? "" : "s"}</b> {risk === 1 ? "is" : "are"} overdue or suspended.</div>}
          <div className="grid gap-5 lg:grid-cols-12"><div className="lg:col-span-7"><Hero list={all} onFilter={setFilter} /></div><div className="lg:col-span-5"><Money d={d} pays={pays} /></div></div>
          {renewals.length > 0 && (
            <section aria-label="Renewals in the next 30 days"><SectionHead title="Expiring in the next 30 days" sub="Chamas on a paid plan whose licence ends soon." />
              <div className="flex gap-3 overflow-x-auto pb-1 -mx-1 px-1">{renewals.map((c) => (
                <button key={c.key} type="button" onClick={() => setOpen(c.id)} className="shrink-0 w-56 p-3.5 text-left" style={{ background: c.days_left <= 7 ? P.accentTint : P.paper, borderRadius: SHAPE.tab, boxShadow: lift, border: c.days_left <= 7 ? "none" : `1px solid ${P.border}` }}>
                  <div className="font-extrabold truncate" style={{ color: P.ink }}>{c.name}</div><div className="text-[12px] inline-flex items-center gap-1" style={{ color: P.accentDeep }}><CalendarClock size={13} />in {c.days_left} day{c.days_left === 1 ? "" : "s"} · {dateText(c.paid_until)}</div></button>))}</div></section>)}
          <section aria-label="All chamas">
            <SectionHead title="All chamas" sub="Tap one for contact, payments and its sheet." />
            <Chips items={FILTERS.map(([k, l]) => [k, l, counts[k] || 0])} value={filter} onChange={setFilter} />
            <div className="flex gap-2 my-3 flex-wrap"><div className="relative flex-1 min-w-[220px]"><Search size={16} className="absolute left-3.5 top-3.5" style={{ color: P.muted }} /><input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, number or phone" aria-label="Search chamas" className={`${inputCls} pl-10`} style={inputStyle} /></div>
              <select value={sort} onChange={(e) => setSort(e.target.value)} aria-label="Sort" className="min-h-[46px] px-3 rounded-xl text-sm bg-white" style={inputStyle}><option value="risk">Sort: needs attention</option><option value="expiry">Sort: expiry date</option><option value="newest">Sort: newest</option><option value="name">Sort: name</option></select></div>
            {list.length === 0 ? <Empty>{all.length === 0 ? "No chamas registered yet." : "No chamas match."}</Empty> : <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{list.map((c) => <ChamaCard key={c.key} c={c} last={lastPay(c)} onOpen={() => setOpen(c.id)} />)}</div>}
          </section>
          <section aria-label="Help centre"><SectionHead title="Help requests from chamas" sub="Messages and taps on Call, WhatsApp or Email." to={ROUTES.help} label="Open inbox" badge={d.help.filter((h) => h.product === "chama" && h.status === "NEW").length} />
            {help.length === 0 ? <Card className="p-5 text-sm" style={{ color: P.muted }}>{d.installed.help ? "No new messages from chamas." : "Chama messages will appear here once the Chama app sends help requests (see platform_owner_1033.sql)."}</Card> : (
              <div className="grid gap-3 md:grid-cols-3">{help.map((m) => <Link key={m.key} to={ROUTES.help} className="p-4 block" style={{ background: P.paper, borderRadius: SHAPE.ticket, boxShadow: lift, border: `1px solid ${P.border}` }}><div className="flex justify-between gap-2"><b className="truncate" style={{ color: P.ink }}>{m.client}</b><span className="text-[11.5px] shrink-0" style={{ color: P.muted }}>{relTime(m.created_at)}</span></div>{m.message && <p className="text-[13.5px] mt-1 line-clamp-2">{m.message}</p>}</Link>)}</div>)}</section>
        </div>)}
      {sel && d && <ChamaSheet c={sel} d={d} onClose={() => setOpen(null)} onDone={reload} />}
    </Page>
  );
}
export default function ChamaAdminDashboard() { return <PlatformOwnerGate><Dashboard /></PlatformOwnerGate>; }
