import { useState } from "react";
import * as api from "./loanInterestAPI";
import "./LoanInterest.css";

const money = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const today = () => new Date().toLocaleDateString("en-CA"); // local date, not UTC
const LABEL = { new: "Not generated", draft: "Draft", skipped: "Left out", posting: "Check ledger", posted: "Posted", upfront: "Charged at disbursement" };

export default function LoanInterest() {
  const [date, setDate] = useState(today());
  const [earlier, setEarlier] = useState(false);
  const [rows, setRows] = useState(null);
  const [edits, setEdits] = useState({});
  const [picked, setPicked] = useState({});
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);

  const load = async () => { setRows(await api.listInterest(date, earlier)); setEdits({}); setPicked({}); };
  const run = async (fn) => {
    setBusy(true); setMessage("");
    try { await fn(); } catch (e) { setMessage(e.message); } finally { setBusy(false); }
  };
  const reset = () => { setRows(null); setMessage(""); };

  const val = (r, k) => edits[r.charge_id]?.[k] ?? r[k] ?? "";
  const edit = (r, k) => (e) => setEdits({ ...edits, [r.charge_id]: { ...edits[r.charge_id], [k]: e.target.value } });
  const save = async (r) => {
    if (edits[r.charge_id]) await api.amendInterest(r.charge_id, val(r, "amount"), val(r, "reason"));
  };

  const drafts = (rows || []).filter((r) => r.state === "draft");
  const chosen = drafts.filter((r) => picked[r.charge_id]);
  const chosenTotal = chosen.reduce((s, r) => s + Number(val(r, "amount")), 0);

  const generate = () => run(async () => {
    const n = await api.generateInterest(date, earlier);
    await load();
    setMessage(n ? `${n} draft(s) generated. Check them, then post.` : "Nothing new to generate for this date.");
  });

  const post = () => {
    if (!window.confirm(`Post ${chosen.length} interest charge(s), KES ${money(chosenTotal)}, to the ledger?`)) return;
    run(async () => {
      let done = 0;
      const failed = [];
      for (const r of chosen) {
        try { await save(r); await api.postInterest(r.charge_id); done += 1; }
        catch (e) { failed.push(`${r.loan_id}: ${e.message}`); }
      }
      await load();
      setMessage([`${done} posted.`, ...failed].join(" "));
    });
  };

  const act = (fn) => run(async () => { await fn(); await load(); });

  return (
    <div className="lint">
      <h2>Loan interest due</h2>
      <p>Interest comes from each loan’s repayment schedule, at the rate set when the loan was taken.</p>

      <form className="lint-bar" onSubmit={(e) => { e.preventDefault(); run(load); }}>
        <label>Due date<input type="date" required value={date} onChange={(e) => { setDate(e.target.value); reset(); }} /></label>
        <label className="lint-check"><input type="checkbox" checked={earlier} onChange={(e) => { setEarlier(e.target.checked); reset(); }} />Include earlier dates not yet posted</label>
        <button disabled={busy}>Show members due</button>
        <button type="button" disabled={busy || !date} onClick={generate}>Generate drafts</button>
      </form>

      {message && <p className="lint-msg" role="status">{message}</p>}
      {rows && !rows.length && <p>No loan instalments with interest fall due on this date.</p>}

      {rows?.length > 0 && (
        <>
          <div className="lint-table">
            <table>
              <thead>
                <tr>
                  <th><input type="checkbox" aria-label="Select all drafts" checked={drafts.length > 0 && chosen.length === drafts.length}
                    onChange={(e) => setPicked(e.target.checked ? Object.fromEntries(drafts.map((r) => [r.charge_id, true])) : {})} /></th>
                  <th>Member</th><th>Loan</th><th>Due</th><th>Balance</th><th>Rate</th><th>Scheduled</th><th>Amount to post</th><th>Reason for change</th><th>Status</th><th></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.schedule_id}>
                    <td>{r.state === "draft" && <input type="checkbox" aria-label={`Select ${r.loan_id}`} checked={!!picked[r.charge_id]}
                      onChange={(e) => setPicked({ ...picked, [r.charge_id]: e.target.checked })} />}</td>
                    <td>{r.member_name || r.member_no}<small>{r.member_no}</small></td>
                    <td>{r.loan_id}<small>{r.loan_type}</small></td>
                    <td>{r.due_date}</td>
                    <td className="num">{money(r.opening_balance)}</td>
                    <td className="num">{r.opening_balance > 0 ? `${((r.scheduled / r.opening_balance) * 100).toFixed(2)}%` : ""}</td>
                    <td className="num">{money(r.scheduled)}{Number(r.suggested) !== Number(r.scheduled) && <small>{money(r.suggested)} not yet charged</small>}</td>
                    <td className="num">{r.state === "draft"
                      ? <input type="number" min="0.01" step="0.01" value={val(r, "amount")} onChange={edit(r, "amount")} />
                      : money(r.amount)}</td>
                    <td>{r.state === "draft" ? <input value={val(r, "reason")} onChange={edit(r, "reason")} /> : r.reason}</td>
                    <td>{LABEL[r.state]}</td>
                    <td>
                      {r.state === "draft" && <>
                        {edits[r.charge_id] && <button disabled={busy} onClick={() => act(() => save(r))}>Save</button>}
                        <button disabled={busy} onClick={() => act(() => api.amendInterest(r.charge_id, r.amount, val(r, "reason"), true))}>Leave out</button>
                      </>}
                      {r.state === "skipped" && <button disabled={busy} onClick={() => act(() => api.amendInterest(r.charge_id, r.amount, r.reason || "Restored"))}>Restore</button>}
                      {r.state === "posting" && <>
                        <small>Look for {api.journalRef(r)} in the ledger</small>
                        <button disabled={busy} onClick={() => act(() => api.finishInterest(r.charge_id))}>It is there</button>
                        <button disabled={busy} onClick={() => act(() => api.releaseInterest(r.charge_id))}>It is not there</button>
                      </>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="lint-foot">
            <span>{chosen.length} selected, KES {money(chosenTotal)}</span>
            <button disabled={busy || !chosen.length} onClick={post}>{busy ? "Working…" : "Post selected"}</button>
          </div>
        </>
      )}
    </div>
  );
}
