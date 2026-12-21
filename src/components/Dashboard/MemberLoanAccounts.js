import { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import "./MemberLoanAccounts.css";

const money = (v) => `KES ${Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2 })}`;
const STATUS = { paid: "Paid", partial: "Part paid", current: "Next due", upcoming: "Upcoming", in_arrears: "Overdue", waived: "Waived" };

// The signed-in member's own loans, schedules and guarantees. Row security limits what is returned.
export default function MemberLoanAccounts({ memberNo }) {
  const [loans, setLoans] = useState([]);
  const [rows, setRows] = useState([]);
  const [guarantees, setGuarantees] = useState([]);
  const [open, setOpen] = useState("");
  const [state, setState] = useState("loading");

  useEffect(() => {
    if (!memberNo) return;
    (async () => {
      const l = await supabase.from("loan_account").select("loan_id,loan_type,status,principal,outstanding_balance")
        .eq("member_no", memberNo).order("disbursed_at", { ascending: false });
      const ids = (l.data || []).map((x) => x.loan_id);
      const s = await supabase.from("loan_repayment_schedule").select("*").in("loan_id", ids)
        .is("superseded_at", null).order("installment_no");
      const g = await supabase.from("loan_guarantees").select("id,borrower_no,amount")
        .eq("guarantor_no", memberNo).eq("status", "active");
      if (l.error || s.error || g.error) return setState("error");
      setLoans(l.data); setRows(s.data); setGuarantees(g.data); setState("ready");
    })();
  }, [memberNo]);

  if (state === "loading") return <p className="mla-note">Loading your loans…</p>;
  if (state === "error") return <p className="mla-note">Your loans could not be loaded. Refresh the page to try again.</p>;

  return (
    <section className="mla">
      <h3>Your loans</h3>
      {!loans.length && <p className="mla-note">No scheduled loans yet.</p>}
      {loans.map((l) => (
        <article key={l.loan_id}>
          <button type="button" aria-expanded={open === l.loan_id} onClick={() => setOpen(open === l.loan_id ? "" : l.loan_id)}>
            <span><strong>{l.loan_type}</strong><small>{l.loan_id}</small></span>
            <span><strong>{money(l.outstanding_balance)}</strong><small>principal left, {l.status}</small></span>
          </button>
          {open === l.loan_id && (
            <ul>
              {rows.filter((r) => r.loan_id === l.loan_id).map((r) => (
                <li key={r.id} className={r.status}>
                  <span>{r.due_date}<small>{STATUS[r.status]}</small></span>
                  <span>{money(r.total_due)}<small>paid {money(r.total_paid)}</small></span>
                </li>
              ))}
            </ul>
          )}
        </article>
      ))}
      {guarantees.some((g) => g.borrower_no !== memberNo) && <h3>Loans you guarantee</h3>}
      {guarantees.filter((g) => g.borrower_no !== memberNo).map((g) => (
        <p key={g.id} className="mla-note">{money(g.amount)} of your deposits is held for member {g.borrower_no}.</p>
      ))}
    </section>
  );
}
