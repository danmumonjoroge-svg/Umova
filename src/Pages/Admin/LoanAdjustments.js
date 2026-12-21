import { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import { requestRefinance, adjustLoan, postPendingAdjustmentJournals } from "./loanAdjustmentAPI";
import "./LoanAdjustments.css";

const money = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2 });

export default function LoanAdjustments() {
  const [loans, setLoans] = useState([]);
  const [apps, setApps] = useState([]);
  const [f, setF] = useState({ loanId: "", kind: "refinance", appId: "", months: "", firstDue: "", rate: "", reason: "" });
  const [plan, setPlan] = useState(null);
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);

  const load = async () => {
    const l = await supabase.from("loan_account").select("loan_id,member_no").eq("status", "active");
    const a = await supabase.from("loan_application").select("id,member_no,amount,loan_type").not("status", "in", "(disbursed,rejected)");
    if (l.error || a.error) throw new Error((l.error || a.error).message);
    setLoans(l.data); setApps(a.data);
  };
  const run = async (fn) => { setBusy(true); setMessage(""); try { await fn(); } catch (e) { setMessage(e.message); } finally { setBusy(false); } };
  useEffect(() => { run(load); }, []); // eslint-disable-line

  const set = (k) => (e) => { setF({ ...f, [k]: e.target.value }); setPlan(null); };
  const member = loans.find((l) => l.loan_id === f.loanId)?.member_no;

  const submit = (e) => { e.preventDefault(); run(async () => {
    if (f.kind === "refinance") {
      const bal = await requestRefinance(f.appId, f.loanId);
      setMessage(`Linked. KES ${money(bal)} principal will be paid off when the new loan is disbursed.`);
    } else setPlan(await adjustLoan(f, true));
  }); };

  const confirm = () => run(async () => {
    await adjustLoan(f, false);
    setPlan(null);
    await postPendingAdjustmentJournals();
    await load();
    setMessage("New schedule saved.");
  });

  return (
    <div className="adj">
      <h2>Refinance, reschedule or restructure</h2>
      <form onSubmit={submit}>
        <label>Action<select value={f.kind} onChange={set("kind")}>
          <option value="refinance">Refinance</option><option value="reschedule">Reschedule</option><option value="restructure">Restructure</option>
        </select></label>
        <label>Existing loan<select required value={f.loanId} onChange={set("loanId")}>
          <option value="">Choose a loan</option>
          {loans.map((l) => <option key={l.loan_id} value={l.loan_id}>{l.loan_id} ({l.member_no})</option>)}
        </select></label>
        {f.kind === "refinance" ? (
          <label>New application<select required value={f.appId} onChange={set("appId")}>
            <option value="">Choose an application</option>
            {apps.filter((a) => a.member_no === member).map((a) => <option key={a.id} value={a.id}>{a.loan_type}, KES {money(a.amount)}</option>)}
          </select></label>
        ) : (<>
          <label>New term (months)<input required type="number" min="1" max="120" value={f.months} onChange={set("months")} /></label>
          <label>First due date<input required type="date" value={f.firstDue} onChange={set("firstDue")} /></label>
          {f.kind === "restructure" && <label>New rate (% per month)<input type="number" min="0" step="0.001" value={f.rate} onChange={set("rate")} /></label>}
          <label>Approval reason<input required value={f.reason} onChange={set("reason")} /></label>
        </>)}
        <button disabled={busy}>{f.kind === "refinance" ? "Link for refinancing" : "Preview"}</button>
      </form>
      {plan && (<>
        <p>Principal {money(plan.principal)}, instalment {money(plan.installment)}, overdue charges carried {money(plan.carried)}, interest change {money(plan.interest_change)}.</p>
        <button onClick={confirm} disabled={busy}>Save new schedule</button>
      </>)}
      {message && <p role="status">{message}</p>}
      <button type="button" disabled={busy} onClick={() => run(async () => setMessage(`${await postPendingAdjustmentJournals()} pending journals posted.`))}>Post pending journals</button>
    </div>
  );
}
