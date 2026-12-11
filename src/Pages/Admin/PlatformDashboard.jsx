// ============================================================================
// FILE: src/Pages/Admin/PlatformDashboard.jsx   Route: /admin/platform
// The platform owner's landing page for the whole ERP: every client across Elimu, My Business and Chama, the money, what needs doing
// today, renewals coming up, notifications and the help centre. Same visual language as the Elimu owner pages. Phone first.
// ============================================================================
import React from "react";
import { Link } from "react-router-dom";
import { Bell, RefreshCw, AlertTriangle, ArrowUpRight, ChevronRight, LifeBuoy, Users, CreditCard, Download, CalendarClock, MessageSquare, Phone, Mail, MessageCircle } from "lucide-react";
import { money, dateText, downloadCsv } from "./elimuAdminApi";
import { P, SHAPE, lift, num, Card, Eyebrow, Avatar, Page, Notice, Loading, btn, btnGhost } from "./elimuOwnerUi";
import { usePlatform, getRead, ROUTES, STATE_UI, HEALTH_ORDER, CHANNEL_LABEL } from "./platformApi";
import { PlatformOwnerGate, ProductTag, StatePill, SectionHead, SegBar, StackedBars, Legend, HEALTH_COLOR, prod, relTime } from "./platformUi";

const CH_ICON = { message: MessageSquare, whatsapp: MessageCircle, call: Phone, email: Mail };
const Err = ({ d, keys }) => { const m = keys.map((k) => d.errors[k]).find(Boolean); return m ? <div className="text-[11.5px] mt-2" style={{ color: P.owed }}>{m}</div> : null; };

function Hero({ d }) {
  const h = d.health; const risk = h.grace + h.ended + h.suspended;
  return (
    <Card tone="dark" shape="hero" className="relative overflow-hidden p-5 md:p-6 h-full flex flex-col">
      <svg aria-hidden="true" viewBox="0 0 200 200" className="absolute -right-10 -top-12 w-56 h-56 opacity-[.16]" fill="none" stroke={P.accent} strokeWidth="1.5"><circle cx="100" cy="100" r="40" /><circle cx="100" cy="100" r="62" /><circle cx="100" cy="100" r="84" /></svg>
      <Eyebrow color={P.accent}>Clients across every product</Eyebrow>
      <div className="mt-1 flex items-end gap-4 flex-wrap">
        <span className="text-[56px] md:text-[64px] leading-none font-black tracking-tight tabular-nums">{num(d.clients.length)}</span>
        <span className="pb-2 text-sm opacity-80">{d.newClients30 > 0 ? `${d.newClients30} joined in the last 30 days` : "no new clients in 30 days"}</span>
      </div>
      <p className="mt-1 text-sm opacity-85"><b className="font-extrabold">{num(d.byProduct.elimu.students)}</b> students in Elimu · <b className="font-extrabold">{risk}</b> client{risk === 1 ? "" : "s"} need{risk === 1 ? "s" : ""} attention{d.byProduct.pos.pending > 0 && <> · <b className="font-extrabold">{d.byProduct.pos.pending}</b> waiting approval</>}</p>
      <div className="mt-auto pt-6">
        <SegBar dark parts={HEALTH_ORDER.filter((k) => k !== "pending").map((k) => ({ key: k, value: h[k] || 0, color: HEALTH_COLOR[k] }))} />
        <div className="mt-3 flex flex-wrap gap-2">{HEALTH_ORDER.filter((k) => k !== "pending").map((k) => (
          <Link key={k} to={`${ROUTES.subscriptions}?state=${k}`} className="rounded-full px-3 py-1.5 text-[12px] font-bold" style={{ background: "rgba(255,255,255,.10)", color: "#fff" }}>{STATE_UI[k].label} <b className="ml-1">{h[k] || 0}</b></Link>))}</div>
      </div>
    </Card>
  );
}

function Money({ d }) {
  const k = d.kpi; const owing = k.outstanding > 0; const pct = k.rate === null ? null : Math.min(100, Math.round(k.rate * 100));
  return (
    <div className="grid gap-4 h-full" style={{ gridTemplateRows: "auto auto" }}>
      <Card shape="ledger" className="relative p-5 pl-7 overflow-hidden" style={{ background: P.paper }}>
        <span aria-hidden="true" className="absolute left-3 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
        <div className="flex items-start justify-between gap-3">
          <div><Eyebrow>Collected this month</Eyebrow><div className="text-[30px] font-black tracking-tight tabular-nums" style={{ color: P.jade }}>{money(k.collectedMonth)}</div>
            <div className="text-[12px]" style={{ color: P.muted }}>All time {money(k.collectedTotal)}</div></div>
          <Link to={ROUTES.payments} className="text-[12px] font-bold inline-flex items-center gap-0.5" style={{ color: P.primary }}>Payments <ArrowUpRight size={14} /></Link>
        </div>
        <div className="mt-2"><StackedBars data={d.revenue} /></div>
        <Legend />
        {!d.installed.pay && <p className="text-[11.5px] mt-2" style={{ color: P.muted }}>Only Elimu money is counted so far. Run platform_owner_1033.sql to record My Business and Chama payments too.</p>}
        <Err d={d} keys={["overview"]} />
      </Card>
      <div className="grid grid-cols-2 gap-4">
        <Card shape="paper" className="p-4"><Eyebrow>Billed per month</Eyebrow><div className="text-[20px] font-black tabular-nums mt-1" style={{ color: P.ink }}>{money(k.billedMonthly)}</div>
          {pct !== null ? <><div className="h-1.5 rounded-full mt-2" style={{ background: P.soft }}><div className="h-1.5 rounded-full" style={{ width: `${pct}%`, background: P.primary }} /></div><div className="text-[11.5px] mt-1" style={{ color: P.muted }}>{pct}% of Elimu bill collected</div></> : <div className="text-[11.5px]" style={{ color: P.muted }}>Elimu students × price</div>}</Card>
        <Card shape="gauge" className="p-4" style={{ background: owing ? P.owedBg : P.jadeBg, border: "none" }}><Eyebrow color={owing ? P.owed : "#075B43"}>Outstanding</Eyebrow>
          <div className="text-[20px] font-black tabular-nums mt-1" style={{ color: owing ? P.owed : "#075B43" }}>{money(k.outstanding)}</div><div className="text-[11.5px]" style={{ color: owing ? P.owed : "#075B43" }}>{owing ? "owed by overdue schools" : "nobody owes anything"}</div></Card>
      </div>
    </div>
  );
}

function Products({ d }) {
  const { elimu, pos, chama } = d.byProduct; const e = prod("elimu"); const b = prod("pos"); const c = prod("chama");
  const Head = ({ p, to, children }) => (<div className="flex items-start gap-3"><span className="w-10 h-10 rounded-2xl inline-flex items-center justify-center shrink-0" style={{ background: p.tint, color: p.color }}><p.Icon size={20} /></span><div className="min-w-0 flex-1"><div className="font-extrabold" style={{ color: P.ink }}>{p.label}</div>{children}</div><Link to={to} className="text-[12px] font-bold inline-flex items-center gap-0.5 shrink-0" style={{ color: P.primary }}>Manage <ChevronRight size={14} /></Link></div>);
  const Chip = ({ label, value, warn }) => <span className="rounded-full px-2.5 py-1 text-[11.5px] font-bold" style={{ background: warn && value > 0 ? P.owedBg : P.soft, color: warn && value > 0 ? P.owed : P.text }}>{label} <b className="ml-0.5">{value}</b></span>;
  return (
    <div className="grid gap-4 md:grid-cols-3">
      <Card shape="tab" className="p-4"><Head p={e} to={ROUTES.elimu}><div className="text-[12px]" style={{ color: P.muted }}>School management</div></Head>
        <div className="mt-3 flex items-baseline gap-2"><span className="text-[34px] leading-none font-black tabular-nums" style={{ color: P.ink }}>{num(elimu.clients)}</span><span className="text-[12.5px]" style={{ color: P.muted }}>schools · {num(elimu.students)} students</span></div>
        <div className="mt-3 flex flex-wrap gap-2"><Chip label="New in 30 days" value={elimu.new30} /><Chip label="Need attention" value={d.clients.filter((x) => x.product === "elimu" && ["grace", "ended", "suspended"].includes(x.state)).length} warn /></div><Err d={d} keys={["schools"]} /></Card>
      <Card shape="ledger" className="p-4 pl-6 relative"><span aria-hidden="true" className="absolute left-2.5 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} /><Head p={b} to={ROUTES.posHub}><div className="text-[12px]" style={{ color: P.muted }}>Small-business POS</div></Head>
        <div className="mt-3 flex items-baseline gap-2"><span className="text-[34px] leading-none font-black tabular-nums" style={{ color: P.ink }}>{num(pos.clients)}</span><span className="text-[12.5px]" style={{ color: P.muted }}>businesses</span></div>
        <div className="mt-3 flex flex-wrap gap-2"><Chip label="Waiting approval" value={pos.pending} warn /><Chip label="Staff requests" value={pos.requests} warn /><Chip label="Suspended" value={pos.suspended} /></div><Err d={d} keys={["posApproved", "posPending", "posReq"]} /></Card>
      <Card shape="gauge" className="p-4"><Head p={c} to={ROUTES.chama}><div className="text-[12px]" style={{ color: P.muted }}>Savings groups</div></Head>
        <div className="mt-3 flex items-baseline gap-2"><span className="text-[34px] leading-none font-black tabular-nums" style={{ color: P.ink }}>{num(chama.clients)}</span><span className="text-[12.5px]" style={{ color: P.muted }}>chamas</span></div>
        <div className="mt-3 flex flex-wrap gap-2"><Chip label="Overdue" value={chama.overdue} warn /><Chip label="Expiring in 30 days" value={chama.expiring} /><Chip label="Free plan" value={chama.free} /></div><Err d={d} keys={["chamas"]} /></Card>
    </div>
  );
}

function Attention({ d }) {
  const list = d.attention;
  return (
    <section aria-label="Needs attention">
      <SectionHead title="Needs attention" sub="Overdue, stopped, suspended or waiting for you. Worst first." to={ROUTES.subscriptions} label="All subscriptions" />
      {list.length === 0 ? <Card className="p-5 text-sm flex items-center gap-3" style={{ background: P.jadeBg, border: "none", color: "#075B43" }}><span className="text-xl">✓</span> Every client is in good standing.</Card> : (
        <div className="grid gap-3">{list.slice(0, 8).map((x) => { const st = STATE_UI[x.state]; return (
          <Link key={x.key} to={x.to} className="block relative pl-5 pr-4 py-3.5 transition active:scale-[.985] hover:-translate-y-0.5" style={{ background: P.paper, borderRadius: "6px 20px 20px 6px", boxShadow: lift, border: `1px solid ${P.border}` }}>
            <span aria-hidden="true" className="absolute left-0 top-0 bottom-0 w-1.5" style={{ background: st.fg, borderRadius: "6px 0 0 6px" }} />
            <div className="flex items-center gap-3"><Avatar name={x.name} size={40} />
              <div className="min-w-0 flex-1"><div className="font-extrabold truncate" style={{ color: P.ink }}>{x.name}</div><div className="text-[12px] flex items-center gap-1.5 flex-wrap" style={{ color: P.muted }}><ProductTag product={x.product} plain />{x.sizeLabel && <span>· {x.sizeLabel}</span>}{x.paid_until && <span>· paid until {dateText(x.paid_until)}</span>}</div></div>
              <div className="text-right shrink-0"><StatePill state={x.state} />{x.due > 0 && <div className="text-[12px] font-extrabold mt-1" style={{ color: P.owed }}>{money(x.due)}</div>}</div></div></Link>); })}</div>)}
    </section>
  );
}

const SEV_COLOR = { high: P.owed, med: P.accent, low: P.primary, info: P.muted };
function Notifications({ d, read }) {
  const items = d.notifications.filter((n) => !read.has(n.id)).slice(0, 5);
  return (
    <section aria-label="Notifications">
      <SectionHead title="Notifications" sub="What changed and what is waiting for you." to={ROUTES.notifications} badge={d.notifications.filter((n) => !read.has(n.id)).length} />
      {items.length === 0 ? <Card className="p-5 text-sm" style={{ color: P.muted }}>You are all caught up.</Card> : (
        <div className="relative pl-5" style={{ background: P.paper, borderRadius: SHAPE.ledger, boxShadow: lift, border: `1px solid ${P.border}` }}>
          <span aria-hidden="true" className="absolute left-2.5 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
          {items.map((n, i) => (
            <Link key={n.id} to={n.to} className="flex items-start gap-3 pr-4 py-3" style={{ borderTop: i ? `1px solid ${P.rule}` : "none" }}>
              <i className="mt-1.5 w-2.5 h-2.5 rounded-full shrink-0" style={{ background: SEV_COLOR[n.sev] }} />
              <div className="min-w-0 flex-1"><div className="text-[13.5px] font-extrabold" style={{ color: P.ink }}>{n.title}</div>{n.body && <div className="text-[12.5px] line-clamp-1" style={{ color: P.muted }}>{n.body}</div>}</div>
              <span className="text-[11.5px] shrink-0" style={{ color: P.muted }}>{relTime(n.when)}</span></Link>))}
        </div>)}
    </section>
  );
}

function HelpPreview({ d }) {
  const list = d.help.filter((h) => h.status === "NEW").slice(0, 3);
  return (
    <section aria-label="Help centre">
      <SectionHead title="Help centre" sub="Messages, calls, WhatsApp and email taps from clients." to={ROUTES.help} label="Open inbox" badge={d.helpNew} />
      {list.length === 0 ? <Card className="p-5 text-sm" style={{ color: P.muted }}>No new messages. When someone asks for help it appears here.</Card> : (
        <div className="grid gap-3">{list.map((m) => { const Icon = CH_ICON[m.channel] || MessageSquare; return (
          <Link key={m.key} to={ROUTES.help} className="flex gap-3 p-4 transition active:scale-[.985]" style={{ background: P.paper, borderRadius: SHAPE.ticket, boxShadow: lift, border: `1px solid ${P.border}` }}>
            <span className="shrink-0 w-10 h-10 rounded-2xl inline-flex items-center justify-center" style={{ background: prod(m.product).tint, color: prod(m.product).color }}><Icon size={18} /></span>
            <div className="min-w-0 flex-1"><div className="flex justify-between gap-2"><b className="truncate" style={{ color: P.ink }}>{m.client}</b><span className="text-[11.5px] shrink-0" style={{ color: P.muted }}>{relTime(m.created_at)}</span></div>
              <div className="text-[12px]" style={{ color: P.muted }}>{m.from_name || "Someone"} · {prod(m.product).label} · {CHANNEL_LABEL[m.channel]}</div>{m.message && <p className="text-[13.5px] mt-1 line-clamp-2">{m.message}</p>}</div></Link>); })}</div>)}
    </section>
  );
}

function Renewals({ d }) {
  return (
    <section aria-label="Renewals in the next 30 days">
      <SectionHead title="Renewals in the next 30 days" sub="Active clients whose paid-until date is coming up." />
      {d.renewals.length === 0 ? <Card className="p-5 text-sm" style={{ color: P.muted }}>Nothing is due to renew in the next 30 days.</Card> : (
        <div className="flex gap-3 overflow-x-auto pb-1 -mx-1 px-1">{d.renewals.map((x) => (
          <Link key={x.key} to={x.link} className="shrink-0 w-56 p-3.5" style={{ background: x.days_left <= 7 ? P.accentTint : P.paper, borderRadius: SHAPE.tab, boxShadow: lift, border: x.days_left <= 7 ? "none" : `1px solid ${P.border}` }}>
            <ProductTag product={x.product} plain /><div className="font-extrabold truncate mt-1" style={{ color: P.ink }}>{x.name}</div>
            <div className="text-[12px] inline-flex items-center gap-1" style={{ color: P.accentDeep }}><CalendarClock size={13} />in {x.days_left} day{x.days_left === 1 ? "" : "s"} · {dateText(x.paid_until)}</div>
            {x.monthly > 0 && <div className="text-[15px] font-black mt-1 tabular-nums" style={{ color: P.ink }}>{money(x.monthly)}</div>}</Link>))}</div>)}
    </section>
  );
}

function RecentPayments({ d }) {
  const rows = d.payments.slice(0, 6);
  return (
    <section aria-label="Recent payments">
      <SectionHead title="Recent payments" sub="Latest money received, all products." to={ROUTES.payments} label="All payments" />
      {rows.length === 0 ? <Card className="p-5 text-sm" style={{ color: P.muted }}>No payments recorded in this period.</Card> : (
        <div className="relative pl-6" style={{ background: P.paper, borderRadius: SHAPE.ledger, boxShadow: lift, border: `1px solid ${P.border}` }}>
          <span aria-hidden="true" className="absolute left-3 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
          {rows.map((r, i) => (
            <div key={r.key} className="flex items-center gap-3 pr-4 py-3" style={{ borderTop: i ? `1px solid ${P.rule}` : "none" }}>
              <Avatar name={r.client} size={36} />
              <div className="min-w-0 flex-1"><div className="font-extrabold truncate" style={{ color: P.ink }}>{r.client}</div><div className="text-[12px]" style={{ color: P.muted }}><ProductTag product={r.product} plain /> · {dateText(r.paid_on)}{r.reference ? ` · ${r.reference}` : ""}</div></div>
              <b className="tabular-nums" style={{ color: P.jade }}>{money(r.amount)}</b></div>))}
        </div>)}
    </section>
  );
}

function Tiles({ d }) {
  const T = [[ROUTES.payments, CreditCard, "Record a payment", "Any product", "ledger", 0], [ROUTES.subscriptions, Users, "Subscriptions", "Every client and licence", "tab", 0], [ROUTES.help, LifeBuoy, "Help centre", "Client messages", "ticket", d.helpNew], [ROUTES.elimuTeam, Users, "Owner team", "Who can manage", "gauge", 0]];
  return (
    <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">{T.map(([to, Icon, title, sub, shape, n]) => (
      <Link key={to + title} to={to} className="relative p-4 transition active:scale-[.985] hover:-translate-y-0.5" style={{ background: P.paper, borderRadius: SHAPE[shape], boxShadow: lift, border: `1px solid ${P.border}` }}>
        <span className="w-10 h-10 rounded-2xl inline-flex items-center justify-center" style={{ background: P.tint, color: P.primary }}><Icon size={20} /></span>
        {n > 0 && <span className="absolute top-3 right-3 min-w-[22px] h-[22px] px-1.5 inline-flex items-center justify-center rounded-full text-[12px] font-bold text-white" style={{ background: P.owed }}>{n}</span>}
        <div className="mt-3 font-extrabold" style={{ color: P.ink }}>{title}</div><div className="text-[12px] pr-5" style={{ color: P.muted }}>{sub}</div>
        <ChevronRight size={16} className="absolute bottom-4 right-3" style={{ color: P.muted }} /></Link>))}</div>
  );
}

function Dashboard() {
  const { data: d, loading, reload } = usePlatform();
  const read = getRead();
  const unread = d ? d.notifications.filter((n) => !read.has(n.id)).length : 0;
  const hour = new Date().getHours(); const hello = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
  const exportAll = () => downloadCsv("platform-subscriptions.csv", d.clients.map((c) => ({ Product: prod(c.product).label, Client: c.name, Code: c.code || "", Status: STATE_UI[c.state].label, Plan: c.plan, "Paid until": c.paid_until || "", "Days left": c.days_left ?? "", "Monthly bill": c.monthly, "Amount due": c.due, Phone: c.phone || "", Email: c.email || "" })));
  const risk = d ? d.health.grace + d.health.ended + d.health.suspended : 0;
  return (
    <Page wide title={`${hello}`} subtitle={`${new Date().toLocaleDateString("en-KE", { weekday: "long", day: "numeric", month: "long", year: "numeric" })} · your whole platform at a glance.`}
      actions={<div className="flex gap-2 flex-wrap">
        <Link to={ROUTES.notifications} className={`${btn} relative`} style={btnGhost} aria-label={`${unread} unread notifications`}><Bell size={16} /> Notifications{unread > 0 && <span className="ml-1 min-w-[20px] h-5 px-1.5 inline-flex items-center justify-center rounded-full text-[11px] font-bold text-white" style={{ background: P.owed }}>{unread}</span>}</Link>
        <button type="button" onClick={exportAll} disabled={!d?.clients.length} className={btn} style={btnGhost}><Download size={15} /> Export</button>
        <button type="button" onClick={reload} className={btn} style={btnGhost}><RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Refresh</button></div>}>
      {!d && loading && <Loading />}
      {d && (
        <div className="space-y-5">
          {Object.keys(d.errors).filter((k) => !["gHelp", "gPay"].includes(k)).length > 0 && <Notice>Some parts could not load, so their numbers may be missing. The message under each section says which.</Notice>}
          {(risk > 0 || d.kpi.outstanding > 0) && (
            <div className="flex items-center gap-3 rounded-2xl px-4 py-3 text-[13.5px]" style={{ background: P.owedBg, color: P.owed }}><AlertTriangle size={18} className="shrink-0" /><span><b>{risk} client{risk === 1 ? "" : "s"}</b> need{risk === 1 ? "s" : ""} attention{d.kpi.outstanding > 0 && <>. {money(d.kpi.outstanding)} is overdue in Elimu</>}.</span></div>)}
          <div className="grid gap-5 lg:grid-cols-12"><div className="lg:col-span-7"><Hero d={d} /></div><div className="lg:col-span-5"><Money d={d} /></div></div>
          <Products d={d} />
          <div className="grid gap-5 lg:grid-cols-2 items-start">
            <div className="space-y-5"><Attention d={d} /><Renewals d={d} /></div>
            <div className="space-y-5"><Notifications d={d} read={read} /><HelpPreview d={d} /></div>
          </div>
          <RecentPayments d={d} />
          <Tiles d={d} />
        </div>)}
    </Page>
  );
}
export default function PlatformDashboard() { return <PlatformOwnerGate><Dashboard /></PlatformOwnerGate>; }
