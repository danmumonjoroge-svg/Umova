import { supabase } from "../../supabaseClient";

// Thin wrappers over the Stage 1 database functions (phase60 migration).
// All ID minting and schedule generation happens in Postgres, never in the browser.

// Called at APPROVAL. Idempotent: returns the existing ID if one was already assigned.
export async function assignLoanId(applicationId) {
  const { data, error } = await supabase.rpc("assign_loan_id", { p_application_id: applicationId });
  if (error) throw new Error(error.message);
  return data; // e.g. "FIN-PER-2026-000001"
}

// Called at DISBURSEMENT. Creates the loan account + full schedule in one transaction.
// Safe to call again after a failure: returns { created:false, journal_posted } for an existing loan.
export async function createLoanAccount({
  applicationId, disbursedAt, reference,
  frequency = "monthly", firstDueDate = null, gracePeriods = 0,
}) {
  const { data, error } = await supabase.rpc("create_loan_account_from_application", {
    p_application_id: applicationId,
    p_disbursed_at: disbursedAt,
    p_reference: reference,
    p_frequency: frequency,
    p_first_due_date: firstDueDate || null,
    p_grace_periods: gracePeriods,
  });
  if (error) throw new Error(error.message);
  return data; // { loan_id, created, journal_posted, installments?, reconciliation? }
}

// Call after the disbursement journal has posted.
export async function markDisbursementPosted(loanId, journalReference) {
  const { error } = await supabase.rpc("mark_disbursement_posted", {
    p_loan_id: loanId, p_journal_reference: journalReference,
  });
  if (error) throw new Error(error.message);
}

export async function fetchSchedule(loanId) {
  const { data, error } = await supabase
    .from("loan_repayment_schedule")
    .select("*")
    .eq("loan_id", loanId)
    .is("superseded_at", null)
    .order("installment_no", { ascending: true });
  if (error) throw new Error(error.message);
  return data || [];
}
