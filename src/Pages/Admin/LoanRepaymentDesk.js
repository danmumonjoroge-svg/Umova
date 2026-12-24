import { useEffect, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { fetchArrears, previewPayment, postPayment } from "./loanPaymentAPI";
import "./LoanRepaymentDesk.css";

const money = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const today = () => new Date().toLocaleDateString("en-CA"); // local date, not UTC
const BUCKETS = [["Current", 0, 0], ["1–7 days", 1, 7], ["8–30 days", 8, 30], ["31–60 days", 31, 60], ["61–90 days", 61, 90], ["Over 90 days", 91, Infinity]];
const bucket = (d) => BUCKETS.find(([, a, b]) => d >= a && d <= b) || BUCKETS[0];
const EMPTY = { loanId: "", amount: "", route: "mpesa_mpesa", date: today(), reference: "", charge: "" };

export default function LoanRepaymentDesk() {
  const [loans, setLoans] = useState([]);
  const [qs] = useSearchParams();
  // Opened from "Payments reported by businesses": fill the form, staff still check and post it.
  const [form, setForm] = useState(() => ({ ...EMPTY, loanId: qs.get("loan") || "", amount: qs.get("amount") || "", reference: qs.get("ref") || "", date: qs.get("date") || EMPTY.date }));
  const [plan, setPlan] = useState(null);
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);

  const run = async (fn) => {
    setBusy(true); setMessage("");
    try { await fn(); } catch (e) { setMessage(e.message); } finally { setBusy(false); }
  };
  const load = async () => setLoans(await fetchArrears());
  useEffect(() => { run(load); }, []); // eslint-disable-line

  const set = (k) => (e) => { setForm({ ...form, [k]: e.target.value }); setPlan(null); };

  const save = () => run(async () => {
    const r = await postPayment(form);
    setForm({ ...EMPTY }); setPlan(null);
    await load();
    setMessage(`Payment posted. Receipt ${r.receipt_no}.`);
  });

  const open = loans.filter((l) => l.status !== "completed" && l.status !== "closed");

  return (
    <div className="pay">
      <h2>Loan repayments and arrears</h2>

      <div className="pay-buckets">
        {BUCKETS.slice(1).map((b) => {
          const rows = open.filter((l) => bucket(l.days_overdue) === b);
          return (
            <div key={b[0]}>
              <span>{b[0]}</span>
              <strong>KES {money(rows.reduce((s, l) => s + Number(l.amount_overdue), 0))}</strong>
              <small>{rows.length} loans</small>
            </div>
          );
        })}
      </div>

      <p>
        Rescheduled or restructured loans: {open.filter((l) => l.adjusted).length}, principal KES{" "}
        {money(open.filter((l) => l.adjusted).reduce((s, l) => s + Number(l.principal_outstanding), 0))}.
        Their arrears days restarted at zero, so review them alongside the ageing figures.
      </p>

      <form className="pay-form" onSubmit={(e) => { e.preventDefault(); run(async () => setPlan(await previewPayment(form))); }}>
        <label>Loan
          <select required value={form.loanId} onChange={set("loanId")}>
            <option value="">Choose a loan</option>
            {open.map((l) => <option key={l.loan_id} value={l.loan_id}>{l.loan_id} ({l.member_no})</option>)}
          </select>
        </label>
        <label>Amount (KES)<input required type="number" min="0.01" step="0.01" value={form.amount} onChange={set("amount")} /></label>
        <label>Payment route
          <select value={form.route} onChange={set("route")}>
            <option value="mpesa_mpesa">M-Pesa to M-Pesa</option>
            <option value="bank_mpesa">Bank to M-Pesa</option>
            <option value="bank_bank">Bank to Bank</option>
          </select>
        </label>
        <label>Transaction date<input required type="date" max={today()} value={form.date} onChange={set("date")} /></label>
        <label>Reference code<input required value={form.reference} onChange={set("reference")} /></label>
        <label>Provider charge (KES)<input type="number" min="0" step="0.01" value={form.charge} onChange={set("charge")} /></label>
        <button disabled={busy}>Preview allocation</button>
      </form>

      {plan && (
        <div className="pay-plan">
          {["fees", "insurance", "interest", "principal"].map((k) => (
            <p key={k}><span>{k[0].toUpperCase() + k.slice(1)}</span><strong>KES {money(plan[k])}</strong></p>
          ))}
          <button onClick={save} disabled={busy}>Post payment</button>
        </div>
      )}
      {message && <p className="pay-msg" role="status">{message}</p>}

      <div className="pay-table">
        <table>
          <thead><tr><th>Loan</th><th>Member</th><th>Age</th><th>Days</th><th>Overdue</th><th>Principal left</th><th>Next due</th><th>Adjusted</th></tr></thead>
          <tbody>
            {loans.map((l) => (
              <tr key={l.loan_id} className={l.days_overdue > 0 ? "late" : ""}>
                <td>{l.loan_id}</td><td>{l.member_no}</td>
                <td>{l.status === "completed" ? "Completed" : bucket(l.days_overdue)[0]}</td>
                <td>{l.days_overdue}</td><td>{money(l.amount_overdue)}</td>
                <td>{money(l.principal_outstanding)}</td><td>{l.next_due_date || "None"}</td>
                <td>{l.adjusted ? `${l.adjusted}d` : "No"}</td>
              </tr>
            ))}
            {!loans.length && !busy && <tr><td colSpan="8">No scheduled loans yet. Disburse a loan to see it here.</td></tr>}
          </tbody>
        </table>
      </div>
    </div>
  );
}
