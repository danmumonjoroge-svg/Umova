// src/Pages/Admin/LoanPaymentClaims.js
// Staff: repayments that business owners say they made from My Business. Nothing here changes a balance.
// "Record" opens the Repayment Desk filled in; posting there is what records the payment. The claim then shows as recorded.
import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../../supabaseClient";

const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
const money = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

export default function LoanPaymentClaims() {
  const [rows, setRows] = useState([]);
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);
  const load = async () => setRows(ok(await supabase.rpc("staff_payment_claims")) || []);
  const run = async (fn) => { setBusy(true); setMsg(""); try { await fn(); } catch (e) { setMsg(e.message); } finally { setBusy(false); } };
  useEffect(() => { run(load); }, []); // eslint-disable-line
  const reject = (c) => run(async () => {
    const reason = window.prompt("Reason the business will read (for example: code not found on our statement)");
    if (!reason) return;
    ok(await supabase.rpc("reject_payment_claim", { p_claim: c.id, p_reason: reason }));
    await load();
  });
  const desk = (c) => `/admin/loan-repayment-desk?${new URLSearchParams({ loan: c.loan_id, amount: c.amount, ref: c.payment_reference, date: c.paid_on })}`;
  return (
    <div className="pay">
      <h2>Payments reported by businesses</h2>
      <p>Check each code on your M-Pesa or bank statement, then record it in the Repayment Desk. The business sees it as recorded once you post it. Reject it if the code is not on your statement.</p>
      {msg && <p role="alert">{msg}</p>}
      {rows.length === 0 ? <p>{busy ? "Loading…" : "Nothing waiting."}</p> : (
        <table><thead><tr><th>Business</th><th>Loan</th><th>Reported</th><th>Code</th><th>Paid on</th><th>Balance now</th><th /></tr></thead>
          <tbody>{rows.map((c) => (
            <tr key={c.id}><td>{c.name || c.member_no}</td><td>{c.loan_id}</td><td>{money(c.amount)}</td><td>{c.payment_reference}</td><td>{c.paid_on}</td><td>{money(c.outstanding)}</td>
              <td><Link to={desk(c)}>Record in Repayment Desk</Link> <button type="button" disabled={busy} onClick={() => reject(c)}>Reject</button></td></tr>
          ))}</tbody></table>
      )}
    </div>
  );
}
