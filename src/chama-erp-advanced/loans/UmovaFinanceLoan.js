import React, { useCallback, useEffect, useMemo, useState } from "react";
import { chamaSupabase as supabase } from "../../supabaseClient";
import { Loader2 } from "lucide-react";
import { Notice } from "../shell/ui";
import "./MemberLoanApplication.css";

// Chama officials, from inside Chama (no second login):
//   1. set each member's monthly savings due (needed for the savings-discipline figure),
//   2. apply to Umova Finance for a Chama Project Loan (limits, fees, discipline and each member's monthly share are worked out by the database),
//   3. see the chama's Umova loans and tell Umova when a repayment was made.
// This only SENDS requests. Umova staff check and decide; a reported payment changes no balance until staff record it.
// The database re-checks who you are, your role, the licence, the Finance link and every limit (phases 70, 74, 76).

const KES = (v) => `KES ${Number(v || 0).toLocaleString(undefined, { maximumFractionDigits: 0 })}`;
const KES2 = (v) => `KES ${Number(v || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const todayISO = () => new Date().toLocaleDateString("en-CA");
export const SECURITY_KINDS = { savings_pledge: "Chama savings with Umova", chama_asset: "Chama asset", member_asset: "Member's asset", third_party: "Third party guarantee" };
const EMPTY_SEC = { kind: "savings_pledge", description: "", owner_name: "", value: "", agreement_ref: "" };

export function friendlyChamaError(e) {
  const msg = String(e?.message || "");
  if (/failed to fetch|network|load failed/i.test(msg)) return "No internet. Nothing was sent.";
  if (/sign in to chama again/i.test(msg)) return "Please sign out and sign in again, then retry.";
  if (/only a chama official/i.test(msg)) return "Only a chama official can do that.";
  if (/no active umova finance link/i.test(msg)) return "This chama is not connected to Umova Finance yet.";
  return msg || "Something went wrong. Try again.";
}

// Checks before sending. The database repeats all of them.
export function validateProject(f, prev, secs) {
  if (!prev) return "Enter the amount and months to see what the chama can borrow.";
  const amt = Number(f.amount);
  if (!Number.isFinite(amt) || amt <= 0) return "Enter the amount.";
  if (Math.abs(Math.round(amt * 100) - amt * 100) > 1e-6) return "Use at most two decimals.";
  const m = Number(f.months);
  if (!Number.isInteger(m) || m < 1 || m > Number(prev.product_max_months || 1)) return `Repayment must be between 1 and ${prev.product_max_months} months.`;
  if (prev.blockers?.length) return prev.blockers[0];
  const why = String(f.purpose || "").trim();
  if (why.length < 5) return "Say what the money is for (at least 5 letters).";
  if (why.length > 300) return "Keep the reason under 300 letters.";
  if (!secs.length) return "Add the security for this loan.";
  let cover = 0, pledge = 0;
  for (const s of secs) {
    const v = Number(s.value);
    if (!String(s.description).trim() || !(v > 0)) return "Each security needs a description and a value.";
    if ((s.kind === "chama_asset" || s.kind === "member_asset") && !String(s.agreement_ref).trim()) return "An asset needs the joint-control agreement reference.";
    if (s.kind === "third_party" && !String(s.owner_name).trim()) return "Name the third party.";
    cover += v; if (s.kind === "savings_pledge") pledge += v;
  }
  if (pledge > Number(prev.umova_savings_free || 0)) return `The savings pledge is more than the chama's free savings with Umova (${KES(prev.umova_savings_free)}).`;
  if (cover < Number(prev.cover_required || 0)) return `Security covers ${KES(cover)} but ${KES(prev.cover_required)} is needed.`;
  return "";
}
export const secPayload = (secs) => secs.map((s) => ({ kind: s.kind, description: s.description.trim(), owner_name: s.owner_name.trim() || null, value: Number(s.value), agreement_ref: s.agreement_ref.trim() || null }));
export function validateReport(f) {
  const a = Number(f.amount);
  if (!f.amount || !(a > 0) || Math.abs(Math.round(a * 100) / 100 - a) > 1e-9) return "Enter the amount paid.";
  if (!/^[A-Za-z0-9]{6,20}$/.test(String(f.reference || "").trim())) return "Enter the M-Pesa or bank code exactly as in your message (6 to 20 letters and numbers).";
  if (!f.date) return "Pick the date paid.";
  if (f.date > todayISO()) return "The payment date cannot be in the future.";
  return "";
}

const useRpc = () => useCallback(async (name, args) => { const r = await supabase.rpc(name, args); if (r.error) throw r.error; return r.data; }, []);

function MemberDues() {
  const rpc = useRpc();
  const [rows, setRows] = useState(null);
  const [edit, setEdit] = useState({});
  const [msg, setMsg] = useState({ tone: "", text: "" });
  const load = useCallback(async () => { try { setRows(await rpc("chama_member_dues")); } catch (e) { setRows([]); setMsg({ tone: "warn", text: friendlyChamaError(e) }); } }, [rpc]);
  useEffect(() => { load(); }, [load]);
  const save = async (m) => {
    const v = edit[m.id]; if (v === undefined) return;
    try { await rpc("chama_set_member_due", { p_member: m.id, p_amount: Number(v || 0) }); setEdit((x) => { const n = { ...x }; delete n[m.id]; return n; }); setMsg({ tone: "good", text: `Saved for ${m.name}.` }); await load(); }
    catch (e) { setMsg({ tone: "warn", text: friendlyChamaError(e) }); }
  };
  if (rows === null) return null;
  return (
    <div className="mla-form" data-dues>
      <h3>Monthly savings each member should pay</h3>
      <p>Umova looks at how well members keep to this amount over the last 6 months. Until it is set the savings discipline shows "not available". Put 0 to clear.</p>
      {msg.text && <div role="status"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {rows.map((m) => (
        <div key={m.id} data-due-row={m.id} style={{ display: "flex", gap: 8, alignItems: "center", margin: "4px 0" }}>
          <span style={{ flex: 1 }}>{m.name} <small>({KES(m.savings_balance)} saved)</small></span>
          <input aria-label={`Monthly due for ${m.name}`} inputMode="decimal" style={{ width: 110 }} value={edit[m.id] ?? (m.monthly_savings_due ?? "")} onChange={(e) => setEdit({ ...edit, [m.id]: e.target.value })} />
          <button type="button" disabled={edit[m.id] === undefined} onClick={() => save(m)}>Save</button>
        </div>
      ))}
    </div>
  );
}

function ProjectForm({ onSent }) {
  const rpc = useRpc();
  const [f, setF] = useState({ amount: "", months: "3", purpose: "" });
  const [secs, setSecs] = useState([{ ...EMPTY_SEC }]);
  const [prev, setPrev] = useState(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const [ok, setOk] = useState("");

  useEffect(() => {
    const a = Number(f.amount), m = Number(f.months);
    let live = true;
    const t = setTimeout(async () => {
      try { const p = await rpc("fin_chama_project_preview", { p_amount: a > 0 ? a : null, p_months: Number.isInteger(m) && m > 0 ? m : 3 }); if (live) setPrev(p); }
      catch (e) { if (live) { setPrev(null); setErr(friendlyChamaError(e)); } }
    }, 350);
    return () => { live = false; clearTimeout(t); };
  }, [f.amount, f.months, rpc]);

  const bad = useMemo(() => validateProject(f, prev, secs), [f, prev, secs]);
  const cover = secs.reduce((t, s) => t + (Number(s.value) > 0 ? Number(s.value) : 0), 0);
  const setSec = (i, k, v) => setSecs(secs.map((s, j) => (j === i ? { ...s, [k]: v } : s)));
  const submit = async () => {
    if (bad) { setErr(bad); return; }
    setBusy(true); setErr(""); setOk("");
    try {
      const r = await rpc("fin_chama_apply_project", { p_amount: Number(f.amount), p_months: Number(f.months), p_purpose: f.purpose.trim(), p_securities: secPayload(secs) });
      setOk(`Application ${r?.application_id || ""} sent to Umova Finance. They will check the chama's records and securities. Nothing is paid out until they approve.`);
      setF({ amount: "", months: "3", purpose: "" }); setSecs([{ ...EMPTY_SEC }]);
      if (onSent) onSent();
    } catch (e) { setErr(friendlyChamaError(e)); } finally { setBusy(false); }
  };
  const d = prev?.discipline;
  return (
    <div className="mla-form" data-apply-form>
      <h3>Borrow for the chama</h3>
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {ok && <div role="status"><Notice tone="good">{ok}</Notice></div>}
      {prev && (
        <div data-credit>
          <p>Chama savings with Umova: <b>{KES(prev.umova_savings)}</b>. The chama can borrow up to <b>{KES(prev.max_loan)}</b> ({prev.savings_multiple}× those savings){Number(prev.umova_owed) > 0 ? `, ${KES(prev.room)} still free` : ""}.
            Interest {prev.rate_per_month}% a month on the balance; admin fee {prev.admin_fee_pct}% and a transaction charge are kept back when the money is paid out.</p>
          {d && (d.available
            ? <p data-discipline>Savings discipline (average of the last {(d.months || []).length} months): <b>{Number(d.average_pct)}%</b>{d.risky ? " — below 80%, risky" : ""}. Contributions are <b>{d.trend}</b>.
                {" "}Month by month: {(d.months || []).map((m) => `${m.month} ${Number(m.rate_pct)}%`).join(", ")}.
                {Number(d.members_without_due) > 0 ? ` ${d.members_without_due} member(s) have no monthly due set and are left out.` : ""}</p>
            : <p data-discipline>Savings discipline cannot be worked out yet. Set each member's monthly due above.</p>)}
          {(prev.blockers || []).map((b) => <div key={b} role="alert"><Notice tone="warn">{b}</Notice></div>)}
          {(prev.warnings || []).map((w) => <div key={w}><Notice tone="gold">{w}</Notice></div>)}
        </div>
      )}
      <label>Amount<input inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></label>
      <label>Months to repay{prev ? ` (1 to ${prev.product_max_months})` : ""}<input inputMode="numeric" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} /></label>
      <label>What is the money for?<input value={f.purpose} onChange={(e) => setF({ ...f, purpose: e.target.value })} /></label>
      {prev?.instalment != null && (
        <div data-preview>
          <p>Monthly instalment for the whole chama: <b>{KES2(prev.instalment)}</b>. Total to repay {KES2(prev.total_repayable)}. You receive {KES2(prev.net_disbursement)} after the fee {KES2(prev.admin_fee)} and charge {KES2(prev.transaction_charge)}.</p>
          <table data-shares><thead><tr><th>Member</th><th>Savings</th><th>Share</th><th>Pays each month</th></tr></thead>
            <tbody>{(prev.shares || []).map((m) => <tr key={m.member_id}><td>{m.name}</td><td>{KES(m.savings_balance)}</td><td>{Number(m.share_pct)}%</td><td>{KES2(m.monthly_amount)}</td></tr>)}</tbody></table>
        </div>
      )}
      <h4>Security (needed: {prev?.cover_required ? KES(prev.cover_required) : "the loan amount"}; you have listed {KES(cover)})</h4>
      {secs.map((s, i) => (
        <div key={i} data-sec={i} style={{ border: "1px solid #ddd", borderRadius: 8, padding: 8, margin: "6px 0" }}>
          <label>Type<select value={s.kind} onChange={(e) => setSec(i, "kind", e.target.value)}>{Object.entries(SECURITY_KINDS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
          <label>Description<input value={s.description} onChange={(e) => setSec(i, "description", e.target.value)} /></label>
          <label>Value<input inputMode="decimal" value={s.value} onChange={(e) => setSec(i, "value", e.target.value)} /></label>
          {s.kind !== "savings_pledge" && <label>{s.kind === "third_party" ? "Name of the third party" : "Owner"}<input value={s.owner_name} onChange={(e) => setSec(i, "owner_name", e.target.value)} /></label>}
          {(s.kind === "chama_asset" || s.kind === "member_asset") && <label>Joint-control agreement reference<input value={s.agreement_ref} onChange={(e) => setSec(i, "agreement_ref", e.target.value)} /></label>}
          {secs.length > 1 && <button type="button" onClick={() => setSecs(secs.filter((_, j) => j !== i))}>Remove</button>}
        </div>
      ))}
      <button type="button" onClick={() => setSecs([...secs, { ...EMPTY_SEC, kind: "chama_asset" }])}>Add another security</button>
      <p><small>Umova will ask to see the papers. An asset used as security needs a signed agreement that the chama and the asset owner control it jointly with Umova.</small></p>
      <button type="button" className="mla-apply-btn" disabled={busy} onClick={submit}>{busy ? "Sending…" : "Send application"}</button>
    </div>
  );
}

function LoanDetail({ loan }) {
  const rpc = useRpc();
  const [d, setD] = useState({ loading: true, sched: [], shares: [], claims: [] });
  const [r, setR] = useState({ amount: "", reference: "", date: todayISO(), note: "" });
  const [msg, setMsg] = useState({ tone: "", text: "" });
  const [busy, setBusy] = useState(false);
  const load = useCallback(async () => {
    try {
      const [sched, shares, claims] = await Promise.all([rpc("fin_chama_loan_schedule", { p_loan_id: loan.loan_id }), rpc("fin_chama_loan_shares", { p_loan_id: loan.loan_id }), rpc("fin_chama_payment_claims", { p_loan_id: loan.loan_id })]);
      setD({ loading: false, sched: sched || [], shares: shares || [], claims: claims || [] });
    } catch (e) { setD({ loading: false, sched: [], shares: [], claims: [] }); setMsg({ tone: "warn", text: friendlyChamaError(e) }); }
  }, [rpc, loan.loan_id]);
  useEffect(() => { load(); }, [load]);
  const send = async () => {
    const bad = validateReport(r);
    if (bad) { setMsg({ tone: "warn", text: bad }); return; }
    setBusy(true); setMsg({ tone: "", text: "" });
    try {
      await rpc("fin_chama_report_payment", { p_loan_id: loan.loan_id, p_amount: Number(r.amount), p_reference: r.reference.trim().toUpperCase(), p_paid_on: r.date, p_note: r.note.trim() || null });
      setMsg({ tone: "good", text: "Sent. Umova will check the code and record it. The balance changes only when they do." });
      setR({ amount: "", reference: "", date: todayISO(), note: "" }); await load();
    } catch (e) { setMsg({ tone: "warn", text: friendlyChamaError(e) }); } finally { setBusy(false); }
  };
  if (d.loading) return <p><Loader2 size={14} className="spin" /> Loading…</p>;
  return (
    <div data-loan-detail={loan.loan_id}>
      {msg.text && <div role="status"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <h4>Instalments</h4>
      {d.sched.map((s) => <div key={s.installment_no}>{s.installment_no}. {s.due_date} · {KES2(s.total_due)} · paid {KES2(s.total_paid)} · {String(s.status).replace("_", " ")}</div>)}
      {d.shares.length > 0 && (<><h4>Each member's monthly share</h4>
        <table><tbody>{d.shares.map((m) => <tr key={m.member_name}><td>{m.member_name}</td><td>{Number(m.share_pct)}%</td><td>{KES2(m.monthly_amount)}</td></tr>)}</tbody></table></>)}
      <h4>We have paid Umova</h4>
      <p><small>Pay Umova by M-Pesa or bank as they told you, then enter the code so they can record it.</small></p>
      <label>Amount paid<input aria-label="Amount paid" inputMode="decimal" value={r.amount} onChange={(e) => setR({ ...r, amount: e.target.value })} /></label>
      <label>M-Pesa or bank code<input aria-label="Payment code" value={r.reference} onChange={(e) => setR({ ...r, reference: e.target.value })} /></label>
      <label>Date paid<input type="date" max={todayISO()} value={r.date} onChange={(e) => setR({ ...r, date: e.target.value })} /></label>
      <button type="button" className="mla-apply-btn" disabled={busy} onClick={send}>{busy ? "Sending…" : "Tell Umova we paid"}</button>
      {d.claims.length > 0 && (
        <div data-claims>{d.claims.map((c) => (
          <div key={c.id}>{c.paid_on} · {c.payment_reference} · {KES2(c.amount)} · {c.status === "confirmed" ? `recorded${c.receipt_no ? ` (${c.receipt_no})` : ""}` : c.status === "rejected" ? `not accepted: ${c.reject_reason || ""}` : "waiting for Umova"}</div>
        ))}</div>
      )}
    </div>
  );
}

export default function UmovaFinanceLoan() {
  const rpc = useRpc();
  const [st, setSt] = useState({ loading: true, error: "", link: null, apps: [], loans: [], open: false });
  const [lf, setLf] = useState({ member: "", note: "" });
  const [sel, setSel] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const load = useCallback(async () => {
    try {
      const link = await rpc("chama_finance_link");
      if (link?.status === "active" && link?.is_official) {
        const [apps, loans, opts] = await Promise.all([rpc("fin_chama_applications"), rpc("fin_chama_my_loans"), rpc("fin_chama_apply_options")]);
        setSt({ loading: false, error: "", link, apps: apps || [], loans: loans || [], open: !!(opts && opts[0] && opts[0].open_application) });
      } else setSt({ loading: false, error: "", link, apps: [], loans: [], open: false });
    } catch (e) { setSt({ loading: false, error: friendlyChamaError(e), link: null, apps: [], loans: [], open: false }); }
  }, [rpc]);
  useEffect(() => { load(); }, [load]);

  const requestLink = async () => {
    setBusy(true); setErr("");
    try { await rpc("chama_request_finance_link", { p_claimed_member_no: lf.member, p_note: lf.note }); await load(); }
    catch (e) { setErr(friendlyChamaError(e)); } finally { setBusy(false); }
  };

  if (st.loading) return <p><Loader2 size={14} className="spin" /> Checking your Umova Finance connection…</p>;
  const status = st.link?.status;
  const official = !!st.link?.is_official;
  return (
    <div className="mla-page" data-umova-loan>
      {st.error && <div role="alert"><Notice tone="warn">{st.error}</Notice></div>}
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {st.link && !official && <Notice>Only a chama official (chairperson, treasurer, secretary or admin) can borrow from Umova Finance for the chama.</Notice>}
      {official && <MemberDues />}
      {official && status === "none" && (
        <div className="mla-form" data-link-request>
          <h3>Connect this chama to Umova Finance</h3>
          <p>Ask Umova to connect this chama to its Umova Finance account. Staff will check who you are first. This does not apply for a loan.</p>
          <label>Umova member number (if you know it)<input value={lf.member} onChange={(e) => setLf({ ...lf, member: e.target.value })} /></label>
          <label>Note for Umova (optional)<input value={lf.note} onChange={(e) => setLf({ ...lf, note: e.target.value })} /></label>
          <button type="button" className="mla-apply-btn" disabled={busy} onClick={requestLink}>{busy ? "Sending…" : "Request connection"}</button>
        </div>
      )}
      {official && (status === "pending" || status === "suspended") && <Notice tone="gold">{status === "pending" ? "Your connection request is waiting for Umova to check it." : "This connection is paused. Contact Umova Finance."}</Notice>}
      {official && status === "revoked" && <Notice tone="warn">This connection was ended. Contact Umova Finance.</Notice>}
      {official && status === "active" && (
        <>
          {st.open ? <p data-apply-open>Your chama already has an open application. Wait for Umova to decide it.</p> : <ProjectForm onSent={load} />}
          {st.apps.length > 0 && (
            <div className="mla-form" data-erp-apps><h3>Applications</h3>
              {st.apps.map((a) => <div key={a.id}>{a.application_id} · {KES(a.amount)} · {a.reason ? `${a.status}: ${a.reason}` : a.status}</div>)}</div>
          )}
          {st.loans.length > 0 && (
            <div className="mla-form" data-loans><h3>Our Umova loans</h3>
              {st.loans.map((l) => (
                <div key={l.loan_id} data-loan={l.loan_id}>
                  <button type="button" onClick={() => setSel(sel === l.loan_id ? "" : l.loan_id)}>{l.loan_id} · owe {KES2(l.outstanding_balance)}{l.next_due_date ? ` · next ${KES2(l.next_due_amount)} on ${l.next_due_date}` : ""}{Number(l.arrears_days) > 0 ? ` · ${l.arrears_days} days late` : ""}</button>
                  {sel === l.loan_id && <LoanDetail loan={l} />}
                </div>
              ))}
            </div>
          )}
        </>
      )}
    </div>
  );
}
