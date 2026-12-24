import React, { useCallback, useEffect, useState } from "react";
import { chamaSupabase as supabase } from "../../supabaseClient";
import { Loader2 } from "lucide-react";
import { Notice } from "../shell/ui";
import { friendlyChamaError, validateReport } from "./UmovaFinanceLoan";
import "./MemberLoanApplication.css";

// Individual member loan from Umova Finance (phase 77). The member borrows on the chama's Umova account.
// Own chama savings are pledged first; the part ABOVE them is guaranteed by exactly 2 other members (each accepts on their own sign-in)
// or by the chama's free savings with Umova (chairperson + treasurer agree). The database re-checks everything.

const KES = (v) => `KES ${Number(v || 0).toLocaleString(undefined, { maximumFractionDigits: 0 })}`;
const KES2 = (v) => `KES ${Number(v || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const todayISO = () => new Date().toLocaleDateString("en-CA");
const useRpc = () => useCallback(async (name, args) => { const r = await supabase.rpc(name, args); if (r.error) throw r.error; return r.data; }, []);

export function validateMemberLoan(f, prev, g) {
  if (!prev) return "Enter the amount and months.";
  const amt = Number(f.amount);
  if (!Number.isFinite(amt) || amt <= 0) return "Enter the amount.";
  if (Math.abs(Math.round(amt * 100) - amt * 100) > 1e-6) return "Use at most two decimals.";
  const m = Number(f.months);
  if (!Number.isInteger(m) || m < 1 || m > Number(prev.max_months || 1)) return `Repayment must be between 1 and ${prev.max_months} months.`;
  if (prev.blockers?.length) return prev.blockers[0];
  const why = String(f.purpose || "").trim();
  if (why.length < 5) return "Say what the money is for (at least 5 letters).";
  const gap = Number(prev.guarantee_gap || 0);
  if (gap <= 0) return "";
  if (f.mode === "chama_umova") return gap > Number(prev.chama_umova_available || 0) ? `The chama has only ${KES(prev.chama_umova_available)} of free savings with Umova.` : "";
  if (f.mode !== "members") return "Choose how the part above your savings is guaranteed.";
  const picked = g.filter((x) => x.member_id);
  if (picked.length !== 2 || picked[0].member_id === picked[1].member_id) return "Choose 2 different members as guarantors.";
  let sum = 0;
  for (const x of picked) {
    const a = Number(x.amount); const c = (prev.candidates || []).find((k) => k.member_id === x.member_id);
    if (!(a > 0)) return "Enter each guarantor's amount.";
    if (!c || a > Number(c.free_savings)) return `${c?.name || "A guarantor"} has only ${KES(c?.free_savings)} free.`;
    sum += a;
  }
  if (sum < gap) return `The guarantors cover ${KES(sum)} but ${KES(gap)} is needed above your savings.`;
  return "";
}

function Apply({ onSent }) {
  const rpc = useRpc();
  const [f, setF] = useState({ amount: "", months: "3", purpose: "", mode: "" });
  const [g, setG] = useState([{ member_id: "", amount: "" }, { member_id: "", amount: "" }]);
  const [prev, setPrev] = useState(null);
  const [err, setErr] = useState(""); const [busy, setBusy] = useState(false); const [done, setDone] = useState("");
  useEffect(() => {
    let live = true; const a = Number(f.amount); const m = Number(f.months);
    (async () => { try { const p = await rpc("fin_member_loan_preview", { p_amount: a > 0 ? a : null, p_months: Number.isInteger(m) && m > 0 ? m : 3 }); if (live) setPrev(p); } catch (e) { if (live) setErr(friendlyChamaError(e)); } })();
    return () => { live = false; };
  }, [f.amount, f.months, rpc]);
  const send = async () => {
    const why = validateMemberLoan(f, prev, g); if (why) { setErr(why); return; }
    setBusy(true); setErr("");
    try {
      const gap = Number(prev.guarantee_gap || 0);
      const r = await rpc("fin_member_loan_apply", { p_amount: Number(f.amount), p_months: Number(f.months), p_purpose: f.purpose.trim(), p_mode: gap > 0 ? f.mode : "own",
        p_guarantors: gap > 0 && f.mode === "members" ? g.map((x) => ({ member_id: x.member_id, amount: Number(x.amount) })) : [] });
      setDone(r.application_id); onSent();
    } catch (e) { setErr(friendlyChamaError(e)); } finally { setBusy(false); }
  };
  if (done) return <Notice tone="gold"><span data-sent>Sent: {done}. {Number(prev?.guarantee_gap) > 0 ? "It waits for your guarantors before Umova looks at it." : "Umova will now check it."}</span></Notice>;
  const gap = Number(prev?.guarantee_gap || 0);
  return (
    <div className="mla-form" data-member-form>
      <h3>Borrow from Umova Finance</h3>
      {prev && <p data-savings>Your free savings in the chama: {KES(prev.free_savings)}. Rate {prev.rate_per_month}% a month on the balance.</p>}
      <label>Amount<input inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></label>
      <label>Months<input inputMode="numeric" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} /></label>
      <label>What is the money for<input value={f.purpose} onChange={(e) => setF({ ...f, purpose: e.target.value })} /></label>
      {prev?.blockers?.length > 0 && <div data-blockers><Notice tone="warn">{prev.blockers[0]}</Notice></div>}
      {prev?.instalment != null && Number(f.amount) > 0 && (
        <div data-terms>
          <p>Monthly instalment {KES2(prev.instalment)} · Total {KES2(prev.total_repayable)}</p>
          <p>Admin fee {KES2(prev.admin_fee)} + transaction charge {KES2(prev.transaction_charge)} are kept at payout. You receive {KES2(prev.net_disbursement)}.</p>
          <p data-cover>Your savings guarantee {KES(prev.own_pledge)}{gap > 0 ? `. Still to be guaranteed: ${KES(gap)}.` : ". Fully covered."}</p>
        </div>)}
      {gap > 0 && (
        <div data-gap>
          <label><input type="radio" name="mode" checked={f.mode === "members"} onChange={() => setF({ ...f, mode: "members" })} /> 2 other members guarantee with their chama savings</label>
          <label><input type="radio" name="mode" checked={f.mode === "chama_umova"} onChange={() => setF({ ...f, mode: "chama_umova" })} /> The chama's savings with Umova (chairperson and treasurer must agree) — free: {KES(prev?.chama_umova_available)}</label>
          {f.mode === "members" && g.map((x, i) => (
            <div key={i} data-guarantor={i}>
              <select aria-label={`Guarantor ${i + 1}`} value={x.member_id} onChange={(e) => setG(g.map((y, j) => (j === i ? { ...y, member_id: e.target.value } : y)))}>
                <option value="">Choose member</option>
                {(prev?.candidates || []).map((c) => <option key={c.member_id} value={c.member_id}>{c.name} (free {KES(c.free_savings)})</option>)}
              </select>
              <input aria-label={`Guarantor ${i + 1} amount`} inputMode="decimal" value={x.amount} onChange={(e) => setG(g.map((y, j) => (j === i ? { ...y, amount: e.target.value } : y)))} />
            </div>))}
        </div>)}
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      <button type="button" className="mla-apply-btn" disabled={busy} onClick={send}>{busy ? "Sending…" : "Send application"}</button>
    </div>
  );
}

function Requests({ onChanged }) {
  const rpc = useRpc(); const [rows, setRows] = useState([]); const [err, setErr] = useState("");
  const load = useCallback(async () => { try { setRows((await rpc("chama_member_pledge_requests")) || []); } catch (e) { setErr(friendlyChamaError(e)); } }, [rpc]);
  useEffect(() => { load(); }, [load]);
  const answer = async (id, accept) => { setErr(""); try { await rpc("chama_member_answer_pledge", { p_pledge: id, p_accept: accept }); await load(); onChanged(); } catch (e) { setErr(friendlyChamaError(e)); } };
  if (!rows.length && !err) return null;
  return (
    <div className="mla-form" data-requests><h3>Members asking you to guarantee</h3>
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {rows.map((r) => (
        <div key={r.id} data-request={r.id}>{r.borrower} wants {KES(r.loan_amount)}. You would guarantee {KES(r.amount)} of your chama savings (it stays yours; you cannot withdraw it below this while the loan runs).
          <button type="button" onClick={() => answer(r.id, true)}>Accept</button> <button type="button" onClick={() => answer(r.id, false)}>Decline</button></div>))}
    </div>
  );
}

function Officials({ onChanged }) {
  const rpc = useRpc(); const [rows, setRows] = useState([]); const [err, setErr] = useState("");
  const load = useCallback(async () => { try { setRows((await rpc("chama_official_member_loans")) || []); } catch { setRows([]); } }, [rpc]);
  useEffect(() => { load(); }, [load]);
  const answer = async (id, accept) => { setErr(""); try { await rpc("chama_official_answer_member_loan", { p_application: id, p_accept: accept }); await load(); onChanged(); } catch (e) { setErr(friendlyChamaError(e)); } };
  if (!rows.length) return null;
  return (
    <div className="mla-form" data-official><h3>Member loans using the chama's Umova savings</h3>
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {rows.map((r) => (
        <div key={r.id} data-official-row={r.id}>{r.borrower}: {KES(r.amount)}, chama guarantee {KES(r.gap)}. {r.purpose}. Agreed so far: {(r.accepted_by || []).join(", ") || "nobody"}.
          {!r.my_answer && <> <button type="button" onClick={() => answer(r.id, true)}>Agree</button> <button type="button" onClick={() => answer(r.id, false)}>Decline</button></>}
          {r.my_answer && <> You {r.my_answer}.</>}</div>))}
    </div>
  );
}

function Mine({ rows, onChanged }) {
  const rpc = useRpc(); const [r, setR] = useState({ amount: "", reference: "", date: todayISO(), note: "" }); const [err, setErr] = useState(""); const [ok, setOk] = useState("");
  if (!rows.length) return null;
  const report = async (loanId) => {
    const why = validateReport(r); if (why) { setErr(why); return; }
    setErr(""); setOk("");
    try { await rpc("chama_member_report_payment", { p_loan_id: loanId, p_amount: Number(r.amount), p_reference: r.reference.trim().toUpperCase(), p_paid_on: r.date, p_note: r.note || null }); setOk("Sent to Umova. Your balance changes only when staff record it."); onChanged(); }
    catch (e) { setErr(friendlyChamaError(e)); }
  };
  return (
    <div className="mla-form" data-mine><h3>My Umova loans</h3>
      {rows.map((a) => (
        <div key={a.id} data-mine-row={a.application_id}>
          <p>{a.application_id} · {KES(a.amount)} over {a.months} months · {String(a.status).replace(/_/g, " ")}{a.reason ? ` (${a.reason})` : ""}</p>
          <ul>{(a.pledges || []).map((p, i) => <li key={i}>{p.name}: {KES(p.amount)} {p.kind === "own" ? "(own savings)" : ""} — {p.status}</li>)}</ul>
          {a.loan && (
            <div data-mine-loan={a.loan.loan_id}>
              <p>{a.loan.loan_id} · owe {KES2(a.loan.outstanding_balance)}</p>
              <ul>{a.loan.schedule.map((s) => <li key={s.installment_no}>#{s.installment_no} {s.due_date} {KES2(s.total_due)} {s.status}</li>)}</ul>
              {(a.loan.claims || []).map((c) => <p key={c.id}>Reported {KES2(c.amount)} ({c.payment_reference}): {c.status}</p>)}
              <label>Amount paid<input aria-label="Amount paid" value={r.amount} onChange={(e) => setR({ ...r, amount: e.target.value })} /></label>
              <label>M-Pesa or bank code<input aria-label="Payment code" value={r.reference} onChange={(e) => setR({ ...r, reference: e.target.value })} /></label>
              <label>Date paid<input type="date" aria-label="Date paid" value={r.date} onChange={(e) => setR({ ...r, date: e.target.value })} /></label>
              <button type="button" onClick={() => report(a.loan.loan_id)}>Tell Umova I paid</button>
            </div>)}
        </div>))}
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {ok && <p data-reported>{ok}</p>}
    </div>
  );
}

export default function MemberUmovaLoan() {
  const rpc = useRpc(); const [st, setSt] = useState({ loading: true, rows: [], error: "" });
  const load = useCallback(async () => { try { setSt({ loading: false, rows: (await rpc("chama_member_loans")) || [], error: "" }); } catch (e) { setSt({ loading: false, rows: [], error: friendlyChamaError(e) }); } }, [rpc]);
  useEffect(() => { load(); }, [load]);
  if (st.loading) return <p><Loader2 size={14} className="spin" /> Loading…</p>;
  const open = st.rows.some((a) => !["rejected", "cancelled"].includes(a.status) && (!a.loan || !["completed", "closed"].includes(String(a.loan.status || "").toLowerCase())));
  return (
    <div className="mla-page" data-member-umova>
      {st.error && <div role="alert"><Notice tone="warn">{st.error}</Notice></div>}
      <Requests onChanged={load} />
      <Officials onChanged={load} />
      {!st.error && !open && <Apply onSent={load} />}
      {open && <p data-apply-open>You already have an open loan or application.</p>}
      <Mine rows={st.rows} onChanged={load} />
    </div>
  );
}
