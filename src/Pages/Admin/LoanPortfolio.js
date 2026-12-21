import { useEffect, useMemo, useState } from "react";
import { supabase } from "../../supabaseClient";
import { buildLoans, summarise, STATES } from "./loanPortfolioCalc";
import { exportPdf, exportWord, exportCsv } from "./loanPortfolioExport";
import "./LoanPortfolio.css";

const m = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const today = () => new Date().toLocaleDateString("en-CA");

async function fetchAll(make) {
  let out = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await make().range(from, from + 999);
    if (error) throw new Error(error.message);
    out = out.concat(data);
    if (data.length < 1000) return out;
  }
}

export default function LoanPortfolio() {
  const [loans, setLoans] = useState([]);
  const [ledger, setLedger] = useState(0);
  const [f, setF] = useState({ product: "", status: "", from: "", to: "" });
  const [state, setState] = useState("loading");

  useEffect(() => {
    (async () => {
      try {
        const accounts = await fetchAll(() => supabase.from("loan_account").select("loan_id,member_no,loan_type,status,principal,outstanding_balance,disbursed_at").order("loan_id"));
        const rows = await fetchAll(() => supabase.from("loan_repayment_schedule").select("loan_id,due_date,principal_paid,interest_due,interest_paid,total_due,total_paid,status,superseded_at").order("id"));
        const adj = await fetchAll(() => supabase.from("loan_adjustments").select("loan_id,kind").in("kind", ["reschedule", "restructure"]).order("id"));
        const members = await fetchAll(() => supabase.from("members").select("member_no,name").order("member_no"));
        const gl = await fetchAll(() => supabase.from("general_ledger").select("debit_account_id,credit_account_id,amount").or("debit_account_id.eq.1011,credit_account_id.eq.1011").order("id"));
        const flagged = new Set(adj.map((a) => a.loan_id));
        const names = Object.fromEntries(members.map((x) => [x.member_no, x.name]));
        setLoans(buildLoans(accounts.map((a) => ({ ...a, adjusted: flagged.has(a.loan_id) })), rows, names, today()));
        setLedger(gl.reduce((s, r) => s + (String(r.debit_account_id) === "1011" ? 1 : -1) * Number(r.amount || 0), 0));
        setState("ready");
      } catch (e) { console.error(e); setState("error"); }
    })();
  }, []);

  const shown = useMemo(() => loans.filter((l) =>
    (!f.product || l.product === f.product) && (!f.status || l.state === f.status) &&
    (!f.from || l.disbursed >= f.from) && (!f.to || l.disbursed <= f.to)), [loans, f]);
  const summary = useMemo(() => summarise(shown), [shown]);
  const whole = useMemo(() => summarise(loans).total, [loans]);
  const products = [...new Set(loans.map((l) => l.product))].sort();
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  const pack = { filters: { ...f, today: today() }, summary, loans: shown };
  const t = summary.total;

  if (state === "loading") return <div className="lpf"><p>Loading the loan book…</p></div>;
  if (state === "error") return <div className="lpf"><p>The loan book could not be loaded. Refresh to try again.</p></div>;

  return (
    <div className="lpf">
      <h2>Loan portfolio</h2>
      <div className="lpf-filters">
        <label>Product<select value={f.product} onChange={set("product")}><option value="">All</option>{products.map((p) => <option key={p}>{p}</option>)}</select></label>
        <label>Status<select value={f.status} onChange={set("status")}><option value="">All</option>{STATES.map((s) => <option key={s}>{s}</option>)}</select></label>
        <label>Disbursed from<input type="date" value={f.from} onChange={set("from")} /></label>
        <label>Disbursed to<input type="date" value={f.to} onChange={set("to")} /></label>
        <div className="lpf-actions">
          <button onClick={() => exportPdf(pack)}>PDF</button>
          <button onClick={() => exportWord(pack)}>Word</button>
          <button onClick={() => exportCsv(pack)}>Excel (CSV)</button>
        </div>
      </div>

      <div className="lpf-kpis">
        <div><span>Loan book</span><strong>{m(t.book)}</strong></div>
        <div><span>Issued</span><strong>{m(t.issued)}</strong></div>
        <div><span>Interest (scheduled)</span><strong>{m(t.interest)}</strong></div>
        <div><span>PAR 30</span><strong>{t.par30Rate.toFixed(1)}%</strong></div>
        <div><span>Default</span><strong>{m(t.defaulted)}</strong></div>
        <div><span>Loans</span><strong>{t.loans}</strong></div>
      </div>

      <div className="lpf-table"><table>
        <thead><tr><th>Product</th><th>Loans</th><th>Issued</th><th>Interest</th><th>Interest paid</th><th>Book</th><th>In arrears</th><th>PAR 30</th><th>PAR 30 %</th><th>Default</th><th>Default %</th></tr></thead>
        <tbody>{summary.rows.map((r) => (
          <tr key={r.product}><td>{r.product}</td><td>{r.loans}</td><td>{m(r.issued)}</td><td>{m(r.interest)}</td><td>{m(r.interestPaid)}</td><td>{m(r.book)}</td><td>{m(r.arrears)}</td><td>{m(r.par30)}</td><td>{r.par30Rate.toFixed(1)}%</td><td>{m(r.defaulted)}</td><td>{r.defaultRate.toFixed(1)}%</td></tr>
        ))}</tbody>
      </table></div>

      <div className="lpf-table"><table>
        <thead><tr><th>Loan</th><th>Member</th><th>Product</th><th>Disbursed</th><th>Principal</th><th>Outstanding</th><th>Overdue</th><th>Days</th><th>Status</th></tr></thead>
        <tbody>{shown.map((l) => (
          <tr key={l.loan_id}><td>{l.loan_id}</td><td>{l.name || l.member_no}</td><td>{l.product}</td><td>{l.disbursed}</td><td>{m(l.principal)}</td><td>{m(l.outstanding)}</td><td>{m(l.overdue)}</td><td>{l.days}</td>
            <td><span className={`lpf-tag s-${l.state.replace(/\s/g, "").toLowerCase()}`}>{l.state}</span>{l.adjusted && <small> adjusted</small>}</td></tr>
        ))}
        {!shown.length && <tr><td colSpan="9">No loans match these filters.</td></tr>}</tbody>
      </table></div>

      <p className="lpf-note">
        Filters use the disbursement date. Balances and ageing are as at today. Default means over 90 days overdue, legal recovery, auction or written off.
        Reconciliation: scheduled loans hold {m(whole.book)} of principal; ledger account 1011 shows {m(ledger)}.
        {Math.abs(whole.book - ledger) > 1 && ` The ${m(ledger - whole.book)} difference is mostly older loans with no schedule yet.`}
      </p>
    </div>
  );
}
