// src/Pages/Admin/LoanApplicantRecord.js
// Staff screen: see the money record of the business or chama behind a loan application, before deciding.
// Read-only. Every figure comes from a database function that checks loan staff (phase 67/68/71); nothing is trusted here.
import { useCallback, useEffect, useMemo, useState } from "react";
import { supabase } from "../../supabaseClient";
import "./LoanApplicantRecord.css";

const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
const kes = (v) => (v == null ? "—" : `KES ${Number(v).toLocaleString("en-KE", { maximumFractionDigits: 0 })}`);
const iso = (d) => d.toISOString().slice(0, 10);
const monthsAgo = (n) => { const d = new Date(); d.setMonth(d.getMonth() - n); return iso(d); };
const SOURCE = { erp: "From the app", staff: "Entered by staff" };

export function Rows({ rows }) {
  return <table className="lar-table"><tbody>{rows.map(([k, v]) => <tr key={k}><td>{k}</td><td className="r">{v}</td></tr>)}</tbody></table>;
}

export function businessRows(s) {
  return [
    ["Sales in the period", `${kes(s.sales)} (${s.sales_count ?? 0} sales)`],
    ["Cost of goods sold", kes(s.cogs)], ["Gross profit", kes(s.gross_profit)], ["Expenses", kes(s.opex)],
    ["Net profit (accrual)", kes(s.net_accrual)], ["Net cash (stock bought counted as spent)", kes(s.net_cash)],
    ["Suggested monthly net", kes(s.suggested_monthly_net)],
    ["Stock value now", kes(s.stock_value)], ["Stock that qualifies as security", kes(s.eligible_stock)], ["Already pledged", kes(s.pledged)],
  ];
}

export function chamaRows(s) {
  const led = s.ledger_all_time || {};
  const u = s.umova_history || {};
  const rows = [
    ["Active members", `${s.members_active} of ${s.members_total}`],
    ["Months with contributions (period)", `${s.months_with_contributions} of about ${Math.round(s.months)}`],
    ["Members who contributed (period)", String(s.contributors_in_period)],
    ["Average monthly savings and shares in", kes(s.avg_monthly_contributions)],
    ["Own loans given to members", `${s.own_loans_issued_count} · ${kes(s.own_loans_issued_total)}`],
    ["Own loans still owed to the chama", kes(s.own_loans_outstanding)], ["Own loans defaulted", kes(s.own_loans_defaulted)],
    ["Repaid to the chama in the period", kes(s.own_repayments_in_period)],
    ["Earlier Umova loans", `${u.loans ?? 0} · owed ${kes(u.owed)} · worst arrears ${u.worst_arrears_days ?? 0} days`],
  ];
  Object.keys(led).sort().forEach((k) => rows.push([`Ledger (all time): ${k}`, `in ${kes(led[k].in)} · out ${kes(led[k].out)} · net ${kes(led[k].net)}`]));
  return rows;
}

const SEC = { savings_pledge: "Savings with Umova", chama_asset: "Chama asset", member_asset: "Member asset", third_party: "Third party" };
const TREND = { increasing: "increasing", decreasing: "decreasing", steady: "steady" };
export function projectRows(a) {
  const d = a.discipline_pct;
  return [
    ["Chama savings with Umova", kes(a.umova_savings)],
    ["Savings discipline (average of last 6 months)", d == null ? "Not available" : `${Number(d)}%${Number(d) < 80 ? " — RISKY (below 80%)" : ""}`],
    ["Direction of contributions", TREND[a.discipline_trend] || "—"],
    ["Interest", `${a.interest_rate ?? "—"}% a month, reducing balance`],
    ["Monthly instalment (whole chama)", kes(a.monthly_installment)],
    ["Admin fee and transaction charge (kept at disbursement)", `${kes(a.admin_fee)} + ${kes(a.transaction_charge)}`],
    ["Net to send at disbursement", kes(a.net_disbursement)],
  ];
}

export default function LoanApplicantRecord() {
  const [apps, setApps] = useState([]);
  const [onlyErp, setOnlyErp] = useState(true);
  const [sel, setSel] = useState(null);
  const [party, setParty] = useState(null);
  const [hist, setHist] = useState([]);
  const [range, setRange] = useState({ from: monthsAgo(6), to: iso(new Date()) });
  const [snaps, setSnaps] = useState({});     // key -> { snap } or { error }
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState("");
  const [proj, setProj] = useState(null);   // chama project loan: securities and member shares
  const [mem, setMem] = useState(null);     // individual chama member loan: pledges and approvals

  const run = async (key, fn) => { setBusy(key); setMsg(""); try { await fn(); } catch (e) { setMsg(e.message); } finally { setBusy(""); } };

  useEffect(() => { run("apps", async () => {
    setApps(ok(await supabase.from("loan_application").select("*").is("loan_id", null).order("created_at", { ascending: false }).limit(200)) || []);
  }); }, []);

  const shown = useMemo(() => apps.filter((a) => !onlyErp || a.applied_via === "erp"), [apps, onlyErp]);

  const open = (a) => run("open", async () => {
    setSel(a); setParty(null); setHist([]); setSnaps({}); setProj(null); setMem(null);
    const p = ok(await supabase.rpc("applicant_party", { p_application: a.id }));
    setParty(p);
    setHist(ok(await supabase.rpc("applicant_umova_history", { p_member: p.member_no })) || []);
    if (a.loan_type === "Chama Member Loan") setMem(ok(await supabase.rpc("application_member_loan_detail", { p_application: a.id })));
    if (a.loan_type === "Chama Project Loan" && a.discipline_pct != null) setProj(ok(await supabase.rpc("application_chama_detail", { p_application: a.id })));
  });
  const verifySec = (sec, v) => run("verify", async () => {
    ok(await supabase.rpc("verify_loan_security", { p_security: sec.id, p_verified: v }));
    setProj(ok(await supabase.rpc("application_chama_detail", { p_application: sel.id })));
  });

  const loadBusiness = (b) => run(`b-${b.id}`, async () => {
    try {
      const snap = ok(await supabase.rpc("erp_snapshot", { p_business: b.id, p_from: range.from, p_to: range.to }));
      setSnaps((x) => ({ ...x, [b.id]: { snap } }));
    } catch (e) { setSnaps((x) => ({ ...x, [b.id]: { error: e.message } })); }
  });
  const loadChama = () => run("chama", async () => {
    const snap = ok(await supabase.rpc("chama_snapshot", { p_chama: party.chama_id, p_from: range.from, p_to: range.to }));
    setSnaps((x) => ({ ...x, chama: { snap } }));
  });

  return (
    <div className="lar">
      <h1>Applicant records</h1>
      <p className="lar-sub">Before deciding, see the money record of the business or chama that is asking. Figures are what they recorded in their own app. They are a guide, not proof: check bank or M-Pesa statements for large loans.</p>
      {msg && <div className="lar-msg" role="alert">{msg}</div>}
      <div className="lar-cols">
        <div className="lar-list">
          <label className="lar-check"><input type="checkbox" checked={onlyErp} onChange={(e) => setOnlyErp(e.target.checked)} /> Only applications made from My Business or Chama</label>
          {busy === "apps" ? <p>Loading…</p> : shown.length === 0 ? <p className="lar-dim">Nothing waiting.</p> : shown.map((a) => (
            <button key={a.id} type="button" className={`lar-item ${sel?.id === a.id ? "on" : ""}`} onClick={() => open(a)} data-app={a.id}>
              <strong>{a.name || a.member_no}</strong>
              <span>{a.loan_type} · {kes(a.amount)}</span>
              <span className="lar-dim">{SOURCE[a.applied_via === "erp" ? "erp" : "staff"]}{a.chama_name ? ` · ${a.chama_name}` : ""}</span>
            </button>
          ))}
        </div>
        <div className="lar-detail">
          {!sel ? <p className="lar-dim">Pick an application.</p> : busy === "open" || !party ? <p>Loading…</p> : (
            <>
              <h2>{sel.name || sel.member_no} · {sel.loan_type} · {kes(sel.amount)}</h2>
              <p className="lar-dim">Member {party.member_no} · {party.kind === "business" ? "My Business" : party.kind === "chama" ? `Chama: ${party.chama_name}` : "No connected business or chama"}{party.via === "verified_link" ? " (through the verified connection)" : ""}</p>
              <h3>Earlier Umova loans</h3>
              {hist.length === 0 ? <p className="lar-dim">None.</p> : (
                <table className="lar-table"><thead><tr><th>Loan</th><th>Type</th><th className="r">Borrowed</th><th className="r">Owed</th><th>Status</th><th className="r">Arrears days</th></tr></thead>
                  <tbody>{hist.map((h) => <tr key={h.loan_id}><td>{h.loan_id}</td><td>{h.loan_type}</td><td className="r">{kes(h.principal)}</td><td className="r">{kes(h.outstanding)}</td><td>{h.status}</td><td className="r">{h.arrears_days ?? 0}</td></tr>)}</tbody></table>
              )}
              {party.kind !== "none" && (
                <div className="lar-range">
                  <label>From <input type="date" value={range.from} onChange={(e) => setRange({ ...range, from: e.target.value })} /></label>
                  <label>To <input type="date" value={range.to} onChange={(e) => setRange({ ...range, to: e.target.value })} /></label>
                </div>
              )}
              {party.kind === "business" && (party.businesses.length === 0 ? <p className="lar-dim">This business has no records in My Business yet.</p> : party.businesses.map((b) => (
                <div key={b.id} className="lar-block" data-business={b.id}>
                  <h3>{b.name}</h3>
                  <button type="button" disabled={busy === `b-${b.id}`} onClick={() => loadBusiness(b)}>{snaps[b.id]?.snap ? "Reload" : "Show sales, expenses and stock"}</button>
                  {snaps[b.id]?.error && <div className="lar-msg">{snaps[b.id].error}</div>}
                  {snaps[b.id]?.snap && <Rows rows={businessRows(snaps[b.id].snap)} />}
                </div>
              )))}
              {mem && (
                <div className="lar-block" data-member-loan>
                  <h3>Chama member loan: {mem.borrower}</h3>
                  <Rows rows={[["Savings in the chama", kes(mem.borrower_savings)], ["Pledged from own savings", kes(mem.own_pledge)], ["Above savings, to be guaranteed", kes(mem.gap)],
                    ["Guaranteed by", mem.mode === "members" ? "2 other members" : mem.mode === "chama_umova" ? "The chama's savings with Umova" : "Own savings"],
                    ["Guarantees complete", mem.ready ? "Yes" : "No, not yet"], ...(mem.mode === "chama_umova" ? [["Chama free savings with Umova now", kes(mem.chama_umova_free)]] : [])]} />
                  <table className="lar-table"><thead><tr><th>Who</th><th>Pledge</th><th className="r">Amount</th><th>Answer</th><th className="r">Their savings now</th></tr></thead>
                    <tbody>{mem.pledges.map((x, i) => <tr key={i}><td>{x.name}</td><td>{x.kind === "own" ? "Own savings" : "Guarantor"}</td><td className="r">{kes(x.amount)}</td><td>{x.status}</td><td className="r">{kes(x.savings_balance)}</td></tr>)}</tbody></table>
                  {mem.approvals.length > 0 && <p className="lar-dim">Chama officials: {mem.approvals.map((x) => `${x.name} (${x.role}) ${x.accept ? "agreed" : "declined"}`).join("; ")}</p>}
                  <p className="lar-dim">Umova cannot lock savings held inside Chama. Check the guarantors' savings above before approving.</p>
                </div>
              )}
              {proj && (
                <div className="lar-block" data-project>
                  <h3>Chama project loan</h3>
                  <Rows rows={projectRows(sel)} />
                  <h4>Securities (tick when you have seen the papers; disbursement needs verified cover of the full loan)</h4>
                  <table className="lar-table"><thead><tr><th>Type</th><th>Description</th><th>Owner</th><th>Agreement</th><th className="r">Value</th><th>Verified</th></tr></thead>
                    <tbody>{proj.securities.map((x) => <tr key={x.id}><td>{SEC[x.kind] || x.kind}</td><td>{x.description}</td><td>{x.owner_name || "—"}</td><td>{x.agreement_ref || "—"}</td><td className="r">{kes(x.value)}</td>
                      <td><input type="checkbox" checked={!!x.verified} disabled={busy === "verify"} onChange={(e) => verifySec(x, e.target.checked)} aria-label={`Verified ${x.description}`} /></td></tr>)}</tbody></table>
                  <p className="lar-dim">Verified cover {kes(proj.securities.filter((x) => x.verified).reduce((t, x) => t + Number(x.value), 0))} of {kes(sel.amount)} needed.</p>
                  <h4>Monthly share of each member</h4>
                  <table className="lar-table"><thead><tr><th>Member</th><th className="r">Savings</th><th className="r">Share</th><th className="r">Pays each month</th></tr></thead>
                    <tbody>{proj.shares.map((m) => <tr key={m.id}><td>{m.member_name}</td><td className="r">{kes(m.savings_balance)}</td><td className="r">{Number(m.share_pct)}%</td><td className="r">{kes(m.monthly_amount)}</td></tr>)}</tbody></table>
                </div>
              )}
              {party.kind === "chama" && (
                <div className="lar-block" data-chama>
                  <h3>{party.chama_name}</h3>
                  <button type="button" disabled={busy === "chama"} onClick={loadChama}>{snaps.chama?.snap ? "Reload" : "Show the chama's money record"}</button>
                  {snaps.chama?.snap && <><Rows rows={chamaRows(snaps.chama.snap)} /><p className="lar-dim">Not available: {(snaps.chama.snap.not_available || []).join("; ")}</p></>}
                </div>
              )}
              <p className="lar-dim">When satisfied, go to Assessment to save the figures against this application, then approve in the usual way.</p>
            </>
          )}
        </div>
      </div>
    </div>
  );
}
