import { useCallback, useEffect, useMemo, useState } from "react";
import { fetchSchedule } from "./loanAccountAPI";
import "./LoanScheduleView.css";

const kes = (v) =>
  Number(v || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 });

const STATUS_LABEL = {
  upcoming: "Upcoming", current: "Current", partial: "Partial",
  paid: "Paid", in_arrears: "In arrears", waived: "Waived",
};

// Read-only repayment schedule for one loan. Works with a loanId prop, or lets the
// user type one. Payment columns fill in once Stage 2 (payment allocation) is live.
export default function LoanScheduleView({ loanId: loanIdProp = "" }) {
  const [input, setInput] = useState(loanIdProp);
  const [loanId, setLoanId] = useState(loanIdProp);
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  const load = useCallback(async (id) => {
    if (!id) { setRows([]); return; }
    setLoading(true); setError("");
    try { setRows(await fetchSchedule(id)); }
    catch (e) { setError(e.message || "Could not load schedule"); setRows([]); }
    finally { setLoading(false); }
  }, []);

  useEffect(() => { setInput(loanIdProp); setLoanId(loanIdProp); }, [loanIdProp]);
  useEffect(() => { load(loanId); }, [loanId, load]);

  const totals = useMemo(() => rows.reduce((t, r) => ({
    principal: t.principal + Number(r.principal_due),
    interest:  t.interest  + Number(r.interest_due),
    insurance: t.insurance + Number(r.insurance_due),
    fees:      t.fees      + Number(r.fees_due),
    due:       t.due       + Number(r.total_due),
    paid:      t.paid      + Number(r.total_paid),
  }), { principal: 0, interest: 0, insurance: 0, fees: 0, due: 0, paid: 0 }), [rows]);

  return (
    <section className="lrs-page">
      <header className="lrs-header">
        <span className="lrs-eyebrow">Loan · Repayment Schedule</span>
        <h2>{loanId || "Repayment Schedule"}</h2>
        <form className="lrs-search" onSubmit={(e) => { e.preventDefault(); setLoanId(input.trim()); }}>
          <input value={input} onChange={(e) => setInput(e.target.value)} placeholder="Loan ID e.g. FIN-PER-2026-000001" />
          <button type="submit">Show</button>
          {rows.length > 0 && <button type="button" className="lrs-ghost" onClick={() => window.print()}>Print</button>}
        </form>
      </header>

      {loading && <p className="lrs-note">Loading…</p>}
      {error && <p className="lrs-note lrs-error">{error}</p>}
      {!loading && !error && loanId && rows.length === 0 && (
        <p className="lrs-note">No schedule found for {loanId}.</p>
      )}

      {rows.length > 0 && (
        <div className="lrs-wrap">
          <table className="lrs-table">
            <thead>
              <tr>
                <th>#</th><th>Reference</th><th>Due date</th>
                <th className="num">Principal</th><th className="num">Interest</th>
                <th className="num">Insurance</th><th className="num">Total due</th>
                <th className="num">Paid</th><th className="num">Balance after</th><th>Status</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.id}>
                  <td data-label="#">{r.installment_no}</td>
                  <td data-label="Reference" className="mono">{r.installment_ref}</td>
                  <td data-label="Due date">{r.due_date}{r.is_grace ? " · grace" : ""}</td>
                  <td data-label="Principal" className="num">{kes(r.principal_due)}</td>
                  <td data-label="Interest" className="num">{kes(r.interest_due)}</td>
                  <td data-label="Insurance" className="num">{kes(r.insurance_due)}</td>
                  <td data-label="Total due" className="num strong">{kes(r.total_due)}</td>
                  <td data-label="Paid" className="num">{kes(r.total_paid)}</td>
                  <td data-label="Balance after" className="num">{kes(r.closing_balance)}</td>
                  <td data-label="Status"><span className={`lrs-badge lrs-${r.status}`}>{STATUS_LABEL[r.status] || r.status}</span></td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <td colSpan={3}>Total</td>
                <td className="num">{kes(totals.principal)}</td>
                <td className="num">{kes(totals.interest)}</td>
                <td className="num">{kes(totals.insurance)}</td>
                <td className="num">{kes(totals.due)}</td>
                <td className="num">{kes(totals.paid)}</td>
                <td colSpan={2}></td>
              </tr>
            </tfoot>
          </table>
        </div>
      )}
    </section>
  );
}
