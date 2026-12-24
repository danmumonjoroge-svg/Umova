import { supabase } from "../../supabaseClient";
import { postJournal } from "../../services/journalAPI";
import { getSystemAccount } from "../../services/chartOfAccountsAPI";

const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };

export const requestRefinance = async (applicationId, loanId) =>
  ok(await supabase.rpc("request_refinance", { p_application_id: applicationId, p_loan_id: loanId }));

export const adjustLoan = async (f, dryRun) => ok(await supabase.rpc("adjust_loan", {
  p_loan_id: f.loanId, p_kind: f.kind, p_months: Number(f.months), p_first_due: f.firstDue || null,
  p_rate: f.rate === "" ? null : Number(f.rate), p_reason: f.reason, p_dry_run: dryRun,
}));

// Settlement and interest journals for refinances and adjustments not yet in the ledger.
export async function postPendingAdjustmentJournals() {
  const rows = ok(await supabase.from("loan_adjustments")
    .select("*, loan_account(member_no, interest_on_due)").eq("journal_posted", false));
  for (const r of rows) {
    const lines = [];
    const add = async (dr, cr, amount) => {
      if (amount <= 0) return;
      lines.push({ account_id: await getSystemAccount(dr), debit: amount, credit: 0 },
                 { account_id: await getSystemAccount(cr), debit: 0, credit: amount });
    };
    // Old loan paid out of the new one. Non-principal dues are treated as interest.
    await add("CASH", "LOAN_RECEIVABLE", Number(r.settled_principal));
    await add("CASH", "INTEREST_INCOME", Number(r.settled_other));
    // Same treatment your disbursement uses for interest; reversed when interest is waived.
    // Loans charged on due dates have no future interest in the ledger to adjust.
    const d = r.loan_account.interest_on_due ? 0 : Number(r.interest_change);
    await add("INTEREST_INCOME", "GENERAL_INCOME", d);
    await add("GENERAL_INCOME", "INTEREST_INCOME", -d);
    if (lines.length) await postJournal({
      member_no: r.loan_account.member_no, loan_id: r.loan_id, reference: `ADJ-${r.id}`,
      date: r.created_at.slice(0, 10), description: `Loan ${r.kind} ${r.loan_id}`, source_module: "loan_adjustment", lines,
    });
    ok(await supabase.rpc("mark_adjustment_posted", { p_id: r.id }));
  }
  return rows.length;
}
