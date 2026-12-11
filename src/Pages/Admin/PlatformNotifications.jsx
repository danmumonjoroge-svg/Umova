// ============================================================================
// FILE: src/Pages/Admin/PlatformNotifications.jsx   Route: /admin/platform/notifications
// Everything that needs the owner's eyes, worked out from live data: new help messages, clients that are overdue / stopped / suspended,
// renewals within a week, businesses waiting for approval. Tap one to go straight to it. Read / unread is remembered on this device.
// ============================================================================
import React, { useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { Check, RefreshCw } from "lucide-react";
import { P, lift, Page, Notice, Loading, Empty, Chips, btn, btnGhost } from "./elimuOwnerUi";
import { usePlatform, getRead, saveRead } from "./platformApi";
import { PlatformOwnerGate, ProductTag, relTime } from "./platformUi";

const KINDS = [["all", "All"], ["help", "Help"], ["licence", "Licences"], ["approval", "Approvals"], ["renewal", "Renewals"]];
const SEV_COLOR = { high: P.owed, med: P.accent, low: P.primary, info: P.muted };
const SEV_LABEL = { high: "Urgent", med: "Needs you", low: "Coming up", info: "FYI" };

function Notifications() {
  const { data: d, loading, reload } = usePlatform();
  const [read, setRead] = useState(getRead); const [kind, setKind] = useState("all"); const [unreadOnly, setUnreadOnly] = useState(true);
  const mark = (ids) => { const s = new Set(read); ids.forEach((i) => s.add(i)); saveRead(s); setRead(s); };
  const all = d ? d.notifications : [];
  const list = useMemo(() => all.filter((n) => (kind === "all" || n.kind === kind) && (!unreadOnly || !read.has(n.id))), [all, kind, unreadOnly, read]);
  const unread = all.filter((n) => !read.has(n.id)).length;
  return (
    <Page title="Notifications" subtitle={d ? `${unread} unread. Updated every two minutes while this page is open.` : "Loading…"}
      actions={<div className="flex gap-2"><button type="button" disabled={!unread} onClick={() => mark(all.map((n) => n.id))} className={btn} style={btnGhost}><Check size={15} /> Mark all read</button><button type="button" onClick={reload} className={btn} style={btnGhost}><RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Refresh</button></div>}>
      <Chips items={KINDS.map(([k, l]) => [k, l, all.filter((n) => k === "all" || n.kind === k).length])} value={kind} onChange={setKind} />
      <div className="my-3 flex gap-2"><button type="button" onClick={() => setUnreadOnly(true)} className="text-[13px] font-bold underline-offset-4" style={{ color: unreadOnly ? P.primary : P.muted, textDecoration: unreadOnly ? "underline" : "none" }}>Unread</button><button type="button" onClick={() => setUnreadOnly(false)} className="text-[13px] font-bold underline-offset-4" style={{ color: !unreadOnly ? P.primary : P.muted, textDecoration: !unreadOnly ? "underline" : "none" }}>Everything</button></div>
      {d && Object.keys(d.errors).some((k) => !["gHelp", "gPay"].includes(k)) && <Notice>Some sources could not load, so a few notifications may be missing.</Notice>}
      {!d ? <Loading /> : list.length === 0 ? <Empty>{unreadOnly ? "You are all caught up." : "Nothing here."}</Empty> : (
        <div className="space-y-3">{list.map((n) => { const isRead = read.has(n.id); return (
          <Link key={n.id} to={n.to} onClick={() => mark([n.id])} className="block relative pl-5 pr-4 py-3.5 transition active:scale-[.985]" style={{ background: isRead ? P.bg : P.paper, borderRadius: "6px 20px 20px 6px", boxShadow: isRead ? "none" : lift, border: `1px solid ${P.border}`, opacity: isRead ? .75 : 1 }}>
            <span aria-hidden="true" className="absolute left-0 top-0 bottom-0 w-1.5" style={{ background: SEV_COLOR[n.sev], borderRadius: "6px 0 0 6px" }} />
            <div className="flex items-start gap-3"><div className="min-w-0 flex-1"><div className="flex items-center gap-2 flex-wrap"><span className="text-[10.5px] font-extrabold uppercase tracking-wide" style={{ color: SEV_COLOR[n.sev] }}>{SEV_LABEL[n.sev]}</span><ProductTag product={n.product} /></div>
              <div className="mt-1 text-[14.5px] font-extrabold" style={{ color: P.ink }}>{n.title}</div>{n.body && <p className="text-[13px] line-clamp-2" style={{ color: P.muted }}>{n.body}</p>}</div>
              <span className="text-[11.5px] shrink-0" style={{ color: P.muted }}>{relTime(n.when)}</span></div></Link>); })}</div>)}
      <p className="text-[12px] mt-4" style={{ color: P.muted }}>Tip: help messages stay in the Help centre until you mark them Seen or Done there; this page only remembers what you have looked at.</p>
    </Page>
  );
}
export default function PlatformNotifications() { return <PlatformOwnerGate><Notifications /></PlatformOwnerGate>; }
