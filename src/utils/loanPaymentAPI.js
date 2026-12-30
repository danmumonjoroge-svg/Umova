import { supabase } from "../../supabaseClient";
import { postJournal } from "../../services/journalAPI";
import { getSystemAccount } from "../../services/chartOfAccountsAPI";

// Credit account for each allocated component.
// INSURANCE_PAYABLE and LOAN_FEE_INCOME are new keys: add them to your Chart of Accounts.
const KEYS = { principal: "LOAN_RECEIVABLE", interest: "LOAN_INTEREST_RECEIVABLE", insurance: "INSURANCE_PAYABLE", fees: "LOAN_FEE_INCOME" };

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

const toArgs = (p) => ({
  p_loan_id: p.loanId, p_amount: Number(p.amount), p_route: p.route, p_txn_date: p.date,
  p_reference: p.reference, p_external_charge: Number(p.charge || 0),
});

export const previewPayment = (p) => rpc("record_loan_payment", { ...toArgs(p), p_dry_run: true });

export async function postPayment(p) {
  // Resolve every account BEFORE recording, so a missing mapping stops the payment cleanly.
  const plan = await previewPayment(p);
  const cash = await getSystemAccount("CASH");
  const acct = {};
  for (const k of Object.keys(KEYS)) if (Number(plan[k]) > 0) acct[k] = await getSystemAccount(KEYS[k]);

  const res = await rpc("record_loan_payment", toArgs(p)); // same reference again = same receipt
  if (res.journal_posted) return res;

  const credits = Object.keys(KEYS).filter((k) => Number(res[k]) > 0);
  for (const k of credits) if (!acct[k]) acct[k] = await getSystemAccount(KEYS[k]);
  const total = credits.reduce((s, k) => s + Math.round(Number(res[k]) * 100), 0) / 100;

  await postJournal({
    member_no: res.member_no, loan_id: p.loanId, reference: res.receipt_no, date: res.txn_date,
    description: `Loan repayment ${res.receipt_no}`, source_module: "loan_repayment",
    lines: [
      { account_id: cash, debit: total, credit: 0 },
      ...credits.map((k) => ({ account_id: acct[k], debit: 0, credit: Number(res[k]) })),
    ],
  });
  await rpc("mark_payment_posted", { p_payment_id: res.payment_id });
  return res;
}

export async function fetchArrears() {
  await rpc("refresh_loan_arrears", {});
  const { data, error } = await supabase.from("loan_arrears_summary").select("*")
    .order("days_overdue", { ascending: false });
  if (error) throw new Error(error.message);
  return data || [];
}
