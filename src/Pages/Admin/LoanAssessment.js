import ErpSnapshot from "./ErpSnapshot";
import { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import "./LoanAssessment.css";

const m = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2 });
const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
const today = () => new Date().toLocaleDateString("en-CA");
const BLANK = { appId: "", source: "erp", business: "", from: "", to: today(), net: "", debt: "", gross: "", deductions: "", employer: "" };

export default function LoanAssessment() {
  const [apps, setApps] = useState([]);
  const [list, setList] = useState([]);
  const [f, setF] = useState(BLANK);
  const [erp, setErp] = useState(null);
  const [businesses, setBusinesses] = useState([]);
  const [message, setMessage] = useState("");

  const run = async (fn) => { setMessage(""); try { await fn(); } catch (e) { setMessage(e.message); } };
  const load = async (id) => setList(id ? ok(await supabase.from("loan_assessments").select("*").eq("application_id", id).order("created_at", { ascending: false })) : []);
  useEffect(() => { run(async () => setBusinesses(ok(await supabase.rpc("list_erp_businesses")))); }, []);
  useEffect(() => { run(async () => setApps(ok(await supabase.from("loan_application").select("id,application_id,member_no,loan_type,amount").neq("status", "rejected").order("created_at", { ascending: false })))); }, []);

  const set = (k) => (e) => { setF({ ...f, [k]: e.target.value }); if (k === "appId") run(() => load(e.target.value)); };

  const pull = () => run(async () => {
    const r = ok(await supabase.rpc("erp_snapshot", { p_business: f.business, p_from: f.from, p_to: f.to }));
    setErp(r); setF({ ...f, net: String(r.suggested_monthly_net) });
  });
  const link = () => run(async () => {
    const memberNo = apps.find((a) => a.id === f.appId)?.member_no;
    if (!memberNo || !f.business) throw new Error("Choose the application and the business first.");
    ok(await supabase.rpc("link_business", { p_member: memberNo, p_business: f.business }));
    setMessage(`Business linked to member ${memberNo}.`);
  });
  const live = list.filter((a) => a.status !== "rejected");
  const nets = live.map((a) => Number(a.net_cashflow)).filter((n) => n > 0);
  const gap = new Set(live.map((a) => a.source)).size > 1 && nets.length > 1 ? Math.max(...nets) / Math.min(...nets) - 1 : 0;

  const save = (e) => { e.preventDefault(); run(async () => {
    const payslip = f.source === "payslip" ? { gross: Number(f.gross), deductions: Number(f.deductions), employer: f.employer } : {};
    ok(await supabase.rpc("save_assessment", {
      p_application: f.appId, p_source: f.source, p_from: f.from, p_to: f.to,
      p_business: f.source === "erp" ? f.business : null,
      p_net_cashflow: Number(f.net), p_external_debt: Number(f.debt || 0), p_snapshot: payslip,
    }));
    await load(f.appId); setMessage("Assessment saved. It must be verified before the loan can be approved.");
  }); };

  const verify = (id, accept) => run(async () => {
    const note = window.prompt(accept ? "Verification note" : "Reason for rejecting");
    if (!note) return;
    ok(await supabase.rpc("verify_assessment", { p_id: id, p_accept: accept, p_note: note }));
    await load(f.appId);
  });

  return (
    <div className="asm">
      <h2>Cashflow assessment</h2>
      <form onSubmit={save}>
        <label>Application<select required value={f.appId} onChange={set("appId")}>
          <option value="">Choose an application</option>
          {apps.map((a) => <option key={a.id} value={a.id}>{a.member_no}, {a.loan_type}, KES {m(a.amount)}</option>)}
        </select></label>
        <ErpSnapshot applicationId={apps.find((a) => String(a.id) === String(f.appId))?.application_id} />
        <label>Source<select value={f.source} onChange={set("source")}>
          <option value="erp">Business ERP</option><option value="payslip">Payslip (typed in)</option><option value="manual">Other verified source</option>
        </select></label>
        <label>Period from<input required type="date" max={today()} value={f.from} onChange={set("from")} /></label>
        <label>Period to<input required type="date" max={today()} value={f.to} onChange={set("to")} /></label>
        {f.source === "erp" && <label>ERP business<select required value={f.business} onChange={set("business")}>
          <option value="">Choose a business</option>
          {businesses.map((b) => <option key={b.id} value={b.id}>{b.name}{b.registration_no ? ` (${b.registration_no})` : ""}</option>)}
        </select></label>}
        {f.source === "payslip" && (<>
          <label>Gross salary<input type="number" min="0" step="0.01" value={f.gross} onChange={set("gross")} /></label>
          <label>Total deductions<input type="number" min="0" step="0.01" value={f.deductions} onChange={set("deductions")} /></label>
          <label>Employer<input required value={f.employer} onChange={set("employer")} /></label>
        </>)}
        <label>Verified net cashflow (KES, monthly)<input required type="number" min="0" step="0.01" value={f.net} onChange={set("net")} /></label>
        <label>Other debt payments (KES, monthly)<input type="number" min="0" step="0.01" value={f.debt} onChange={set("debt")} /></label>
        <div className="asm-actions">
          {f.source === "erp" && <button type="button" onClick={link}>Link business to member</button>}
          {f.source === "erp" && <button type="button" onClick={pull}>Pull ERP figures</button>}
          <button>Save assessment</button>
        </div>
      </form>

      {erp && (
        <div className="asm-erp">
          <p>Sales {m(erp.sales)} ({erp.sales_count} sales), cost of goods sold {m(erp.cogs)}, gross profit {m(erp.gross_profit)}, expenses {m(erp.opex)}, purchases {m(erp.purchases)}.
            Net operating cashflow {m(erp.net_cash)} on a cash basis and {m(erp.net_accrual)} after cost of goods sold, over {erp.months} months.
            The lower figure, per month, is filled in below. Change it if the officer verifies a different one.</p>
          <p>Stock at cost {m(erp.stock_value)}; eligible {m(erp.eligible_stock)}. Turnover about {erp.stock_turnover_per_year ?? "n/a"} times a year (current stock). Already pledged to loans: {m(erp.pledged)}.
            By age: {Object.entries(erp.stock_by_age).map(([k, v]) => `${k} days ${m(v)}`).join("; ")}. By condition: {Object.entries(erp.stock_by_status).map(([k, v]) => `${k} ${m(v)}`).join("; ") || "none"}.</p>
        </div>
      )}
      {gap > 0.2 && <p className="asm-warn" role="alert">The sources differ by {Math.round(gap * 100)}%. Resolve this before verifying.</p>}
      {message && <p role="status">{message}</p>}

      <div className="asm-table"><table>
        <thead><tr><th>Date</th><th>Source</th><th>Net cashflow</th><th>Max instalment</th><th>Inventory limit</th><th>Loan ceiling</th><th>Status</th><th /></tr></thead>
        <tbody>{list.map((a) => (
          <tr key={a.id}><td>{a.created_at.slice(0, 10)}</td><td>{a.source}</td><td>{m(a.net_cashflow)}</td><td>{m(a.max_instalment)}</td>
            <td>{a.inventory_limit == null ? "n/a" : m(a.inventory_limit)}</td><td>{m(a.loan_ceiling)}</td><td>{a.status}</td>
            <td>{a.status === "pending" && <><button type="button" onClick={() => verify(a.id, true)}>Verify</button> <button type="button" onClick={() => verify(a.id, false)}>Reject</button></>}</td></tr>
        ))}</tbody>
      </table></div>
    </div>
  );
}
