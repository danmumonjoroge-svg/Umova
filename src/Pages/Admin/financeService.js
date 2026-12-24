// src/Pages/Admin/financeService.js
//
// Finance page: the ONLY place the app talks to Umova Finance (read-only gateway, Finance phase67) and to the
// external-records functions (My Business phase68). Nothing here is trusted for security: the database decides who the
// caller is from the sign-in token and refuses everything else. Errors are thrown raw; screens use mapFinanceError.

import { posSupabase as supabase } from '../../pos-erp/services/posSupabaseClient';

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data;
}

export const financeService = {
  // ---- Umova Finance (owned and processed by Umova Finance; we only read)
  myLink: () => rpc('umova_my_link'),
  requestLink: (claimedMemberNo, note) => rpc('request_umova_link', { p_claimed_member_no: claimedMemberNo || null, p_note: note || null }),
  loans: () => rpc('fin_my_loans'),
  schedule: (loanId) => rpc('fin_loan_schedule', { p_loan_id: loanId }),
  payments: (loanId) => rpc('fin_loan_payments', { p_loan_id: loanId }),
  applications: () => rpc('fin_my_applications'),

  // ---- Apply from here (phase69). Records the request only; Umova staff assess and decide as for any application.
  applyOptions: () => rpc('fin_apply_options'),
  applyLoan: (a) => rpc('fin_apply_loan', a),
  myErpApplications: () => rpc('fin_my_erp_applications'),

  // ---- Repay (phase75): tell Umova you paid. Umova staff record it; only then does the balance change.
  reportPayment: (args) => rpc('fin_report_loan_payment', args),
  paymentClaims: (loanId) => rpc('fin_my_payment_claims', { p_loan_id: loanId }),

  // ---- Other institutions (recorded by the owner for monitoring; Umova does not hold these)
  position: (businessId) => rpc('external_position', { p_business_id: businessId || null }),
  async deposits(businessId) {
    let q = supabase.from('lb_external_deposits').select('*').order('created_at', { ascending: false });
    if (businessId) q = q.eq('business_id', businessId);
    const { data, error } = await q;
    if (error) throw error;
    return data || [];
  },
  saveDeposit: (payload) => rpc('ext_deposit_save', { p: payload }),
  setDepositBalance: (id, balance, asOf, note) => rpc('ext_deposit_set_balance', { p_id: id, p_balance: Number(balance), p_as_of: asOf || null, p_note: note || null }),
  async guarantors(loanId) {
    const { data, error } = await supabase.from('lb_loan_guarantors').select('*').eq('loan_id', loanId).order('created_at');
    if (error) throw error;
    return data || [];
  },
  setLoanSecurity: (loanId, text, accountRef) => rpc('loan_set_security', { p_loan_id: loanId, p_security: text || null, p_account_ref: accountRef || null }),
  addGuarantor: (loanId, name, phone, amount, note) => rpc('loan_add_guarantor', { p_loan_id: loanId, p_name: name, p_phone: phone || null, p_amount: amount === '' || amount == null ? null : Number(amount), p_note: note || null }),
  releaseGuarantor: (id) => rpc('loan_release_guarantor', { p_id: id }),
};
