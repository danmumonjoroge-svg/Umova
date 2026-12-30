import { supabase } from "../../supabaseClient";
import { postJournal } from "../../services/journalAPI";
import { getSystemAccount } from "../../services/chartOfAccountsAPI";

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

export const listInterest = (date, earlier) => rpc("interest_due_list", { p_date: date, p_earlier: earlier });
export const generateInterest = (date, earlier) => rpc("generate_interest", { p_date: date, p_earlier: earlier });
export const amendInterest = (id, amount, reason, skip = false) =>
  rpc("amend_interest", { p_id: id, p_amount: Number(amount), p_reason: reason, p_skip: skip });
export const releaseInterest = (id) => rpc("release_interest", { p_id: id });
export const finishInterest = (id) => rpc("finish_interest", { p_id: id });

export const journalRef = (c) => `INT-${c.loan_id}-${c.due_date}`;

export async function postInterest(id) {
  // Interest charged: Dr Loan Interest Receivable (1101) / Cr Loan Interest Income (1020).
  const receivable = await getSystemAccount("LOAN_INTEREST_RECEIVABLE");
  const income = await getSystemAccount("INTEREST_INCOME");
  const c = await rpc("claim_interest", { p_id: id });
  // If anything fails from here, the charge stays "posting" until someone checks the ledger.
  await postJournal({
    member_no: c.member_no, loan_id: c.loan_id, reference: journalRef(c), date: c.due_date,
    description: `Interest on Loan Charged ${c.loan_id} due ${c.due_date}`,
    source_module: "loan_interest",
    lines: [
      { account_id: receivable, member_no: c.member_no, debit: Number(c.amount), credit: 0 },
      { account_id: income, debit: 0, credit: Number(c.amount) },
    ],
  });
  await finishInterest(id);
}
