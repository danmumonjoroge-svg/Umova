// ============================================================================
// FILE: src/Pages/Admin/PlatformPayments.jsx   Route: /admin/platform/payments
// Money received from clients of every product, in one ledger, and one form to record a payment for any of them. Elimu payments go
// through the existing Elimu payment function (so its licence date moves as before). Chama payments move the Chama licence date;
// My Business payments are logged. The last two need platform_owner_1033.sql.
// ============================================================================
import React, { useMemo, useState } from "react";
import { Download } from "lucide-react";
import { elimuAdmin, money, dateText, downloadCsv } from "./elimuAdminApi";
import { P, SHAPE, lift, Card, Eyebrow, Avatar, Page, Notice, Loading, Empty, Chips, btn, btnPrimary, btnGhost, inputCls, inputStyle } from "./elimuOwnerUi";
import { usePlatform, platformAdmin } from "./platformApi";
import { PlatformOwnerGate, ProductTag, prod } from "./platformUi";

const TODAY = () => new Date().toISOString().slice(0, 10);

function Payments() {
  const [from, setFrom] = useState(""); const [to, setTo] = useState(""); const [pf, setPf] = useState("all");
  const { data: d, reload } = usePlatform({ from: from || undefined, to: to || undefined });
  const [f, setF] = useState({ product: "elimu", client: "", amount: "", months: "1", reference: "", method: "M-Pesa", paid_on: TODAY(), note: "" });
  const [busy, setBusy] = useState(false); const [error, setError] = useState(""); const [ok, setOk] = useState("");
  const choices = useMemo(() => (d ? d.clients.filter((c) => c.product === f.product) : []), [d, f.product]);
  const rows = useMemo(() => (d ? d.payments.filter((p) => (pf === "all" || p.product === pf) && (!from || p.paid_on >= from) && (!to || p.paid_on <= to)) : null), [d, pf, from, to]);
  const total = (rows || []).reduce((a, r) => a + r.amount, 0);
  const lockedOut = f.product !== "elimu" && d && !d.installed.pay;
  const pickProduct = (k) => setF((p) => ({ ...p, product: k, client: "" }));
  const pickClient = (id) => { const c = choices.find((x) => x.key === id); setF((p) => ({ ...p, client: id, amount: c && c.monthly ? String(c.monthly) : p.amount })); };
  const save = async (e) => {
    e.preventDefault(); setError(""); setOk("");
    const c = choices.find((x) => x.key === f.client);
    if (!c) return setError("Choose who paid."); if (!f.amount || Number(f.amount) <= 0) return setError("Enter the amount received.");
    setBusy(true);
    try {
      if (f.product === "elimu") { await elimuAdmin.pay(c.id, f); setOk("Payment saved. The school is open until the new date."); }
      else {
        const r = await platformAdmin.addPayment({ product: f.product, client_ref: c.id, client_name: c.name, amount: f.amount, months: f.months, reference: f.reference, method: f.method, note: f.note, paid_on: f.paid_on });
        setOk(f.product === "chama" ? (r?.licence_extended ? `Payment saved. The Chama licence now runs to ${dateText(r.new_expiry)}.` : "Payment saved. The licence date was not changed (free plan, or it could not be moved). Check it on the Chama page.") : "Payment saved.");
      }
      setF((p) => ({ ...p, reference: "", note: "" })); await reload();
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  };
  return (
    <Page wide title="Payments" subtitle="Money received from every product."
      actions={<button type="button" disabled={!rows?.length} onClick={() => downloadCsv("platform-payments.csv", rows.map((r) => ({ Date: r.paid_on, Product: prod(r.product).label, Client: r.client, Amount: r.amount, Months: r.months, Reference: r.reference || "", Method: r.method || "" })))} className={btn} style={btnGhost}><Download size={15} /> Export CSV</button>}>
      {error && <Notice>{error}</Notice>}{ok && <Notice kind="ok">{ok}</Notice>}
      <div className="grid gap-5 lg:grid-cols-12 items-start">
        <div className="lg:col-span-5 space-y-5">
          <Card tone="dark" shape="hero" className="p-5">
            <Eyebrow color={P.accent}>{from || to ? "Received in this period" : "Received, last six months"}</Eyebrow>
            <div className="text-[40px] leading-none font-black tracking-tight tabular-nums mt-1">{money(total)}</div>
            <div className="text-[12.5px] opacity-75 mt-1">{rows ? `${rows.length} payment${rows.length === 1 ? "" : "s"}` : ""}</div>
          </Card>
          <form onSubmit={save} className="p-5" style={{ background: P.paper, borderRadius: SHAPE.tab, boxShadow: lift, border: `1px solid ${P.border}` }}>
            <h2 className="font-black mb-3" style={{ color: P.ink }}>Record a payment</h2>
            <Chips items={[["elimu", "Elimu"], ["pos", "My Business"], ["chama", "Chama"]]} value={f.product} onChange={pickProduct} />
            {lockedOut && <div className="rounded-2xl p-3 text-[13px] mt-3" style={{ background: P.waitBg, color: P.wait }}>Run platform_owner_1033.sql on the database to record My Business and Chama payments.</div>}
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 mt-3">
              <select aria-label="Client" value={f.client} onChange={(e) => pickClient(e.target.value)} className={`${inputCls} sm:col-span-2`} style={inputStyle}><option value="">Choose who paid…</option>{choices.map((c) => <option key={c.key} value={c.key}>{c.name}{c.code ? ` (${c.code})` : ""}</option>)}</select>
              <input className={inputCls} style={inputStyle} inputMode="decimal" placeholder="Amount (KES)" aria-label="Amount" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} />
              <input className={inputCls} style={inputStyle} inputMode="numeric" placeholder="Months covered" aria-label="Months covered" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} />
              <input className={inputCls} style={inputStyle} placeholder="Reference (e.g. M-Pesa code)" aria-label="Reference" value={f.reference} onChange={(e) => setF({ ...f, reference: e.target.value })} />
              <input className={inputCls} style={inputStyle} placeholder="Method" aria-label="Method" value={f.method} onChange={(e) => setF({ ...f, method: e.target.value })} />
              {f.product !== "elimu" && <input type="date" className={inputCls} style={inputStyle} aria-label="Date paid" value={f.paid_on} onChange={(e) => setF({ ...f, paid_on: e.target.value })} />}
              {f.product !== "elimu" && <input className={inputCls} style={inputStyle} placeholder="Note (optional)" aria-label="Note" value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} />}
            </div>
            <button type="submit" disabled={busy || lockedOut} className={`${btn} mt-4 w-full sm:w-auto`} style={btnPrimary}>{busy ? "Saving…" : "Save payment"}</button>
          </form>
        </div>
        <div className="lg:col-span-7">
          <div className="flex flex-wrap items-end gap-3 mb-3">
            <label className="text-[12px] font-bold" style={{ color: P.muted }}>From<input type="date" className={`${inputCls} mt-1`} style={inputStyle} value={from} onChange={(e) => setFrom(e.target.value)} /></label>
            <label className="text-[12px] font-bold" style={{ color: P.muted }}>To<input type="date" className={`${inputCls} mt-1`} style={inputStyle} value={to} onChange={(e) => setTo(e.target.value)} /></label>
          </div>
          <Chips items={[["all", "All"], ["elimu", "Elimu"], ["pos", "My Business"], ["chama", "Chama"]]} value={pf} onChange={setPf} />
          <div className="mt-3">{rows === null ? <Loading /> : rows.length === 0 ? <Empty>No payments in this period.</Empty> : (
            <div className="relative pl-6" style={{ background: P.paper, borderRadius: SHAPE.ledger, boxShadow: lift, border: `1px solid ${P.border}` }}>
              <span aria-hidden="true" className="absolute left-3 top-0 bottom-0 w-px" style={{ background: P.margin, opacity: .55 }} />
              {rows.map((r, i) => (
                <div key={r.key} className="flex items-center gap-3 pr-4 py-3.5" style={{ borderTop: i ? `1px solid ${P.rule}` : "none" }}>
                  <Avatar name={r.client} size={38} />
                  <div className="min-w-0 flex-1"><div className="font-extrabold truncate" style={{ color: P.ink }}>{r.client}</div><div className="text-[12px]" style={{ color: P.muted }}><ProductTag product={r.product} plain /> · {dateText(r.paid_on)} · {r.months} month{r.months === 1 ? "" : "s"}{r.reference ? ` · ${r.reference}` : ""}{r.method ? ` (${r.method})` : ""}</div></div>
                  <b className="tabular-nums" style={{ color: P.jade }}>{money(r.amount)}</b>
                </div>))}
            </div>)}</div>
        </div>
      </div>
    </Page>
  );
}
export default function PlatformPayments() { return <PlatformOwnerGate><Payments /></PlatformOwnerGate>; }
