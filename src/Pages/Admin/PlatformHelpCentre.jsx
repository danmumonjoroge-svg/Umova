// ============================================================================
// FILE: src/Pages/Admin/PlatformHelpCentre.jsx   Route: /admin/platform/help
// One inbox for help requests from every product. Elimu messages come from the existing Elimu inbox; My Business and Chama messages come
// from platform_help_requests (platform_owner_1033.sql) once those apps call platform_submit_help_request. A tap on Call, WhatsApp or
// Email tells you someone reached out; what they say stays in that app. Typed messages show in full. Mark each Seen or Done with a note.
// ============================================================================
import React, { useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { MessageSquare, Phone, Mail, MessageCircle, Search, RefreshCw } from "lucide-react";
import { elimuAdmin } from "./elimuAdminApi";
import { P, SHAPE, lift, Page, Notice, Loading, Empty, Chips, btn, btnPrimary, btnGhost, inputCls, inputStyle } from "./elimuOwnerUi";
import { usePlatform, platformAdmin, ROUTES, CHANNEL_LABEL } from "./platformApi";
import { PlatformOwnerGate, ProductTag, prod, relTime, waLink } from "./platformUi";

const CH_ICON = { message: MessageSquare, whatsapp: MessageCircle, call: Phone, email: Mail };
const WHO = { staff: "Staff", parent: "Parent", visitor: "Visitor", member: "Member", owner: "Owner" };

function Help() {
  const { data: d, loading, reload } = usePlatform();
  const [status, setStatus] = useState("NEW"); const [pr, setPr] = useState("all"); const [q, setQ] = useState(""); const [notes, setNotes] = useState({}); const [error, setError] = useState("");
  const all = d ? d.help : [];
  const list = useMemo(() => all.filter((h) => (status === "ALL" || h.status === status) && (pr === "all" || h.product === pr) && (!q.trim() || `${h.client} ${h.code || ""} ${h.from_name || ""} ${h.message || ""}`.toLowerCase().includes(q.trim().toLowerCase()))), [all, status, pr, q]);
  const count = (st) => all.filter((h) => st === "ALL" || h.status === st).length;
  const mark = async (h, st) => {
    setError("");
    try { if (h.src === "elimu") await elimuAdmin.inboxSet(h.id, st, notes[h.key]); else await platformAdmin.helpSet(h.id, st, notes[h.key]); await reload(); }
    catch (e) { setError(e.message); }
  };
  return (
    <Page title="Help centre" subtitle="Help requests from every client, in one inbox. Refreshes every two minutes."
      actions={<button type="button" onClick={reload} className={btn} style={btnGhost}><RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Refresh</button>}>
      <Chips items={[["NEW", "New", count("NEW")], ["SEEN", "Seen", count("SEEN")], ["DONE", "Done", count("DONE")], ["ALL", "All", count("ALL")]]} value={status} onChange={setStatus} />
      <div className="flex gap-2 my-3 flex-wrap"><div className="relative flex-1 min-w-[220px]"><Search size={16} className="absolute left-3.5 top-3.5" style={{ color: P.muted }} /><input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search client, person or message" aria-label="Search" className={`${inputCls} pl-10`} style={inputStyle} /></div>
        <select value={pr} onChange={(e) => setPr(e.target.value)} aria-label="Product" className="min-h-[46px] px-3 rounded-xl text-sm bg-white" style={inputStyle}><option value="all">All products</option><option value="elimu">Elimu</option><option value="pos">My Business</option><option value="chama">Chama</option></select></div>
      {d && !d.installed.help && <div className="rounded-2xl p-3.5 text-[13px] mb-3" style={{ background: P.waitBg, color: P.wait }}>Only Elimu messages show for now. To receive My Business and Chama requests, run platform_owner_1033.sql and make their Help buttons call <b>platform_submit_help_request</b>.</div>}
      {error && <Notice>{error}</Notice>}
      {d && d.errors.elInbox && <Notice>{d.errors.elInbox}</Notice>}
      {!d ? <Loading /> : list.length === 0 ? <Empty>Nothing here.</Empty> : (
        <div className="space-y-3">{list.map((h) => { const Icon = CH_ICON[h.channel] || MessageSquare; const isNew = h.status === "NEW"; const wa = waLink(h.phone); const p = prod(h.product); return (
          <div key={h.key} className="p-4" style={{ background: P.paper, borderRadius: SHAPE.ticket, boxShadow: lift, border: `1px solid ${isNew ? P.primary : P.border}` }}>
            <div className="flex items-start gap-3"><span className="shrink-0 w-11 h-11 rounded-2xl inline-flex items-center justify-center" style={{ background: p.tint, color: p.color }}><Icon size={19} /></span>
              <div className="min-w-0 flex-1"><div className="font-extrabold truncate" style={{ color: P.ink }}>{h.src === "elimu" && h.tenant_id ? <Link to={`${ROUTES.elimuSchools}?open=${h.tenant_id}`}>{h.client}</Link> : h.client}</div>
                <div className="text-[12px] flex items-center gap-1.5 flex-wrap" style={{ color: P.muted }}><ProductTag product={h.product} />{h.from_name || "Someone"} · {WHO[h.from_kind] || h.from_kind || "Client"} · {CHANNEL_LABEL[h.channel]}</div></div>
              <div className="text-right shrink-0"><div className="text-[11.5px]" style={{ color: P.muted }}>{relTime(h.created_at)}</div>
                <span className="inline-block mt-1 rounded-full px-2 py-0.5 text-[10.5px] font-extrabold uppercase tracking-wide" style={{ background: isNew ? P.primary : P.soft, color: isNew ? "#fff" : P.muted }}>{h.status}</span></div></div>
            {h.message && <p className="mt-3 text-[14px] whitespace-pre-wrap rounded-2xl p-3" style={{ background: P.soft }}>{h.message}</p>}
            {(h.phone || h.email) && <div className="mt-3 flex flex-wrap gap-2 text-[13px] font-bold">{h.phone && <a href={`tel:${h.phone}`} className="rounded-full px-3 py-1.5" style={{ background: P.tint, color: P.deep }}>Call {h.phone}</a>}{wa && <a href={wa} target="_blank" rel="noreferrer" className="rounded-full px-3 py-1.5" style={{ background: P.jadeBg, color: "#075B43" }}>WhatsApp</a>}{h.email && <a href={`mailto:${h.email}`} className="rounded-full px-3 py-1.5" style={{ background: P.accentTint, color: P.accentDeep }}>Email</a>}</div>}
            {h.note && <p className="mt-2 text-[12px] italic" style={{ color: P.muted }}>Your note: {h.note}</p>}
            <div className="mt-3 flex flex-wrap items-center gap-2"><input value={notes[h.key] || ""} onChange={(e) => setNotes({ ...notes, [h.key]: e.target.value })} placeholder="Add a note (optional)" aria-label="Note" className="flex-1 min-w-[150px] min-h-[44px] px-3 rounded-xl text-sm bg-white" style={inputStyle} />
              {h.status === "NEW" && <button type="button" className={btn} style={btnGhost} onClick={() => mark(h, "SEEN")}>Mark seen</button>}
              {h.status !== "DONE" && <button type="button" className={btn} style={btnPrimary} onClick={() => mark(h, "DONE")}>Done</button>}
              {h.status === "DONE" && <button type="button" className={btn} style={btnGhost} onClick={() => mark(h, "NEW")}>Reopen</button>}</div>
          </div>); })}</div>)}
    </Page>
  );
}
export default function PlatformHelpCentre() { return <PlatformOwnerGate><Help /></PlatformOwnerGate>; }
