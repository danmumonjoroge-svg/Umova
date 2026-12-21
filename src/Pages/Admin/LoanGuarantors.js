import { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import "./LoanGuarantors.css";

const money = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2 });
const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };

export default function LoanGuarantors() {
  const [apps, setApps] = useState([]);
  const [appId, setAppId] = useState("");
  const [rows, setRows] = useState([]);
  const [member, setMember] = useState("");
  const [amount, setAmount] = useState("");
  const [capacity, setCapacity] = useState(null);
  const [message, setMessage] = useState("");

  const run = async (fn) => { setMessage(""); try { await fn(); } catch (e) { setMessage(e.message); } };
  const load = async (id) => setRows(id
    ? ok(await supabase.from("loan_guarantees").select("*").eq("application_id", id).order("created_at"))
    : []);

  useEffect(() => {
    run(async () => setApps(ok(await supabase.from("loan_application")
      .select("id,member_no,loan_type,amount,status").neq("status", "rejected").order("created_at", { ascending: false }))));
  }, []);

  const check = () => run(async () =>
    setCapacity(ok(await supabase.rpc("staff_guarantor_capacity", { p_member: member.trim() }))));

  const add = (e) => { e.preventDefault(); run(async () => {
    ok(await supabase.rpc("add_guarantee", { p_application_id: appId, p_guarantor: member.trim(), p_amount: Number(amount) }));
    setMember(""); setAmount(""); setCapacity(null);
    await load(appId);
    setMessage("Guarantee reserved.");
  }); };

  const replace = (id) => run(async () => {
    if (!member.trim()) throw new Error("Enter the new guarantor's member number first.");
    const reason = window.prompt("Approval reason for replacing this guarantor");
    if (!reason) return;
    ok(await supabase.rpc("replace_guarantor", { p_guarantee_id: id, p_new: member.trim(), p_reason: reason }));
    setMember(""); setCapacity(null);
    await load(appId);
    setMessage("Guarantor replaced.");
  });

  const cover = rows.filter((r) => r.status === "active").reduce((s, r) => s + Number(r.amount), 0);

  return (
    <div className="grt">
      <h2>Guarantors and pledged deposits</h2>
      <form onSubmit={add}>
        <label>Application
          <select required value={appId} onChange={(e) => { setAppId(e.target.value); run(() => load(e.target.value)); }}>
            <option value="">Choose an application</option>
            {apps.map((a) => <option key={a.id} value={a.id}>{a.member_no}, {a.loan_type}, KES {money(a.amount)}</option>)}
          </select>
        </label>
        <label>Guarantor member no.
          <input required value={member} onChange={(e) => { setMember(e.target.value); setCapacity(null); }} onBlur={() => member.trim() && check()} />
        </label>
        <label>Amount to reserve (KES)<input required type="number" min="0.01" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
        <button>Reserve guarantee</button>
      </form>
      {capacity && (
        <p>Deposits {money(capacity.deposits)}, already reserved {money(capacity.reserved)}, available {money(capacity.available)}.
          {capacity.in_arrears && <b> In arrears.</b>}</p>
      )}
      {message && <p role="status">{message}</p>}
      {appId && <p>Active cover: KES {money(cover)}</p>}
      <div className="grt-table">
        <table>
          <thead><tr><th>Guarantor</th><th>Amount</th><th>Status</th><th>Action</th></tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id}>
                <td>{r.guarantor_no}{r.guarantor_no === r.borrower_no && " (own deposit)"}</td>
                <td>{money(r.amount)}</td><td>{r.status}</td>
                <td>{r.status === "active" && r.guarantor_no !== r.borrower_no && <button type="button" onClick={() => replace(r.id)}>Replace</button>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
