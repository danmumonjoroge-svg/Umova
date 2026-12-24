// src/Pages/Admin/financeHelpers.js
// Pure helpers for the Finance page (no React, no network). Tests: node --test tests/finance_helpers.test.mjs

export const ACCOUNT_TYPES = {
  SAVINGS: 'Savings', FIXED_DEPOSIT: 'Fixed deposit', MONEY_MARKET: 'Money market fund',
  SHARES: 'SACCO shares or deposits', OTHER: 'Other',
};

/** Plain words for an error from the Finance functions. */
export function mapFinanceError(err) {
  const msg = String(err?.message || '');
  const code = String(err?.code || '');
  if (/failed to fetch|network|load failed|offline/i.test(msg)) return 'No internet. Nothing was changed. Finance needs a connection.';
  if (/not signed in as a business owner/i.test(msg)) return 'Umova Finance is for the business owner. Ask the owner to open this page.';
  if (code === '42501' || /only the business owner/i.test(msg)) return 'Only the business owner can do that.';
  if (/already exists/i.test(msg)) return 'A link request already exists for this business.';
  if (/no active umova finance link/i.test(msg)) return 'This business is not linked to Umova Finance yet.';
  if (/loan not found/i.test(msg)) return 'That loan was not found.';
  if (/older than the current balance/i.test(msg)) return 'That date is older than the balance already saved. Pick today or a later date.';
  if (/check constraint|violates|invalid input/i.test(msg)) return 'Some of the numbers are not valid. Check them and try again.';
  return msg || 'Something went wrong. Try again.';
}

/** What to show for the link between this business and Umova Finance. link = result of umova_my_link(). */
export function linkView(link) {
  switch (link?.status) {
    case 'active': return { kind: 'active', tone: 'good', label: 'Connected', text: '' };
    case 'pending': return { kind: 'pending', tone: 'warn', label: 'Waiting', text: 'Umova is checking your request. You will see your loans here once it is confirmed.' };
    case 'suspended': return { kind: 'suspended', tone: 'bad', label: 'Paused', text: 'Your Umova Finance connection is paused. Contact Umova Finance.' };
    case 'none': return { kind: 'none', tone: 'neutral', label: 'Not connected', text: '' };
    default: return { kind: 'unknown', tone: 'neutral', label: '', text: '' };
  }
}

/** Pill for one Umova loan (a row of fin_my_loans). */
export function umovaLoanPill(loan) {
  const s = String(loan?.status || '').toLowerCase();
  if (s === 'active') return Number(loan.arrears_days) > 0 ? { tone: 'bad', label: 'In arrears' } : { tone: 'good', label: 'On track' };
  if (s === 'completed' || s === 'closed') return { tone: 'good', label: 'Paid off' };
  const label = s ? s.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase()) : '';
  return { tone: 'neutral', label };
}

/** Header numbers for the Umova tab. */
export function umovaTotals(loans) {
  const live = (loans || []).filter((l) => String(l.status).toLowerCase() === 'active');
  const owed = live.reduce((a, l) => a + (Number(l.outstanding_balance) || 0), 0);
  const withDue = live.filter((l) => l.next_due_date).sort((a, b) => String(a.next_due_date).localeCompare(String(b.next_due_date)));
  const next = withDue[0] ? { date: String(withDue[0].next_due_date).slice(0, 10), amount: Number(withDue[0].next_due_amount) || 0, loanId: withDue[0].loan_id } : null;
  return { owed: Math.round(owed * 100) / 100, next, inArrears: live.filter((l) => Number(l.arrears_days) > 0).length, count: live.length };
}

/** Returns an error sentence, or '' when the deposit form is fine. */
export function validateDeposit(f) {
  if (!String(f.institution_name || '').trim()) return 'Enter the name of the bank or SACCO.';
  const bal = Number(f.balance);
  if (f.balance === '' || f.balance == null || !Number.isFinite(bal) || bal < 0) return 'Enter the balance (zero or more).';
  if (f.interest_rate !== '' && f.interest_rate != null && (!Number.isFinite(Number(f.interest_rate)) || Number(f.interest_rate) < 0)) return 'The interest rate must be zero or more.';
  return '';
}

export function depositPayload(f, businessId) {
  return {
    business_id: businessId,
    institution_name: String(f.institution_name).trim(),
    account_type: f.account_type || 'SAVINGS',
    account_ref: f.account_ref?.trim() || null,
    balance: Number(f.balance),
    balance_as_of: f.balance_as_of || null,
    interest_rate: f.interest_rate === '' || f.interest_rate == null ? null : Number(f.interest_rate),
    interest_info: f.interest_info?.trim() || null,
    notes: f.notes?.trim() || null,
  };
}

/** Returns an error sentence, or '' when the loan application form is fine. opt = one item from fin_apply_options(). */
export function validateApplication(f, opt) {
  if (!opt) return 'This loan is not available right now.';
  const amt = Number(f.amount);
  if (f.amount === '' || f.amount == null || !Number.isFinite(amt) || amt <= 0) return 'Enter the amount you want to borrow.';
  if (Math.round(amt * 100) !== amt * 100 && Math.abs(Math.round(amt * 100) - amt * 100) > 1e-6) return 'Use at most two decimals.';
  if (opt.min_amount != null && amt < Number(opt.min_amount)) return `The least you can ask for is ${Number(opt.min_amount).toLocaleString()}.`;
  const cap = Math.min(Number(opt.max_amount ?? Infinity), Number(opt.room ?? Infinity));
  if (amt > cap) return `You can ask for at most ${cap.toLocaleString()} right now.`;
  const m = Number(f.months);
  if (!Number.isInteger(m) || m < 1 || m > Number(opt.max_months || 1)) return `Repayment must be between 1 and ${opt.max_months} months.`;
  const why = String(f.purpose || '').trim();
  if (why.length < 5) return 'Say what the money is for (at least 5 letters).';
  if (why.length > 300) return 'Keep the reason under 300 letters.';
  return '';
}

export function applicationArgs(f, opt) {
  return { p_loan_type: opt.loan_type, p_amount: Number(f.amount), p_months: Number(f.months), p_purpose: String(f.purpose).trim() };
}

// ---- Report a repayment (phase75). The database repeats every check; this only saves a round trip.
export function validatePayment(f, todayISO) {
  const amount = Number(f.amount);
  if (!f.amount || !(amount > 0) || Math.abs(Math.round(amount * 100) / 100 - amount) > 1e-9) return 'Enter the amount you paid.';
  if (!/^[A-Za-z0-9]{6,20}$/.test(String(f.reference || '').trim())) return 'Enter the M-Pesa or bank code exactly as in your message (6 to 20 letters and numbers).';
  if (!f.date) return 'Pick the date you paid.';
  if (todayISO && f.date > todayISO) return 'The payment date cannot be in the future.';
  return '';
}
export const paymentArgs = (loanId, f) => ({
  p_loan_id: loanId, p_amount: Number(f.amount), p_reference: String(f.reference).trim().toUpperCase(), p_paid_on: f.date, p_note: (f.note || '').trim() || null,
});
