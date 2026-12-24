// Run: node --test tests/finance_helpers.test.mjs   (from src/Pages/Admin)
import test from 'node:test';
import assert from 'node:assert/strict';
import { mapFinanceError, linkView, umovaLoanPill, umovaTotals, validateDeposit, depositPayload, validateApplication, applicationArgs } from './financeHelpers.js';

test('errors are turned into plain words', () => {
  assert.match(mapFinanceError({ message: 'Failed to fetch' }), /No internet/);
  assert.match(mapFinanceError({ message: 'Not signed in as a business owner or chama official' }), /business owner/);
  assert.equal(mapFinanceError({ code: '42501', message: 'x' }), 'Only the business owner can do that.');
  assert.match(mapFinanceError({ message: 'A Umova Finance link already exists for this account' }), /already exists/);
  assert.match(mapFinanceError({ message: 'No active Umova Finance link for this account' }), /not linked/);
  assert.match(mapFinanceError({ message: 'new row violates check constraint' }), /not valid/);
  assert.equal(mapFinanceError({ message: 'Something odd' }), 'Something odd');
  assert.match(mapFinanceError(null), /Something went wrong/);
});

test('link status maps to what the screen shows', () => {
  assert.equal(linkView({ status: 'none' }).kind, 'none');
  assert.equal(linkView({ status: 'pending' }).kind, 'pending');
  assert.match(linkView({ status: 'pending' }).text, /checking/);
  assert.equal(linkView({ status: 'suspended' }).tone, 'bad');
  assert.equal(linkView({ status: 'active' }).label, 'Connected');
  assert.equal(linkView(null).kind, 'unknown');
});

test('loan pills', () => {
  assert.deepEqual(umovaLoanPill({ status: 'active', arrears_days: 0 }), { tone: 'good', label: 'On track' });
  assert.deepEqual(umovaLoanPill({ status: 'active', arrears_days: 12 }), { tone: 'bad', label: 'In arrears' });
  assert.equal(umovaLoanPill({ status: 'completed' }).label, 'Paid off');
  assert.equal(umovaLoanPill({ status: 'legal_recovery' }).label, 'Legal recovery');
});

test('totals use active loans only and pick the earliest due date', () => {
  const t = umovaTotals([
    { loan_id: 'A', status: 'active', outstanding_balance: '1000.10', next_due_date: '2026-02-10', next_due_amount: '300', arrears_days: 0 },
    { loan_id: 'B', status: 'active', outstanding_balance: 500.2, next_due_date: '2026-01-05', next_due_amount: 100, arrears_days: 3 },
    { loan_id: 'C', status: 'completed', outstanding_balance: 0, next_due_date: null },
    { loan_id: 'D', status: 'refinanced', outstanding_balance: 9999, next_due_date: '2025-01-01' },
  ]);
  assert.equal(t.owed, 1500.3);
  assert.deepEqual(t.next, { date: '2026-01-05', amount: 100, loanId: 'B' });
  assert.equal(t.inArrears, 1);
  assert.equal(t.count, 2);
  assert.deepEqual(umovaTotals([]), { owed: 0, next: null, inArrears: 0, count: 0 });
  assert.equal(umovaTotals(null).count, 0);
});

test('deposit form checks', () => {
  assert.match(validateDeposit({ institution_name: ' ', balance: '5' }), /name/);
  assert.match(validateDeposit({ institution_name: 'Kenya SACCO', balance: '' }), /balance/);
  assert.match(validateDeposit({ institution_name: 'Kenya SACCO', balance: '-1' }), /balance/);
  assert.match(validateDeposit({ institution_name: 'Kenya SACCO', balance: '10', interest_rate: 'abc' }), /interest/);
  assert.equal(validateDeposit({ institution_name: 'Kenya SACCO', balance: '0', interest_rate: '' }), '');
});

test('deposit payload is trimmed and typed', () => {
  const p = depositPayload({ institution_name: ' Co-op ', account_type: '', balance: '1500.5', interest_rate: '8', account_ref: ' ', balance_as_of: '2026-12-22' }, 'b1');
  assert.deepEqual(p, { business_id: 'b1', institution_name: 'Co-op', account_type: 'SAVINGS', account_ref: null, balance: 1500.5, balance_as_of: '2026-12-22', interest_rate: 8, interest_info: null, notes: null });
  assert.equal(depositPayload({ institution_name: 'X', balance: 0, interest_rate: '' }, 'b').interest_rate, null);
});

const OPT = { loan_type: 'Business Working Capital', min_amount: 1000, max_amount: 50000, room: 30000, max_months: 3 };
test('loan application form checks', () => {
  const ok = { amount: '20000', months: '3', purpose: 'Buy stock for the shop' };
  assert.equal(validateApplication(ok, OPT), '');
  assert.match(validateApplication({ ...ok, amount: '' }, OPT), /amount/);
  assert.match(validateApplication({ ...ok, amount: '-5' }, OPT), /amount/);
  assert.match(validateApplication({ ...ok, amount: '500' }, OPT), /least/);
  assert.match(validateApplication({ ...ok, amount: '30001' }, OPT), /at most 30,001|at most 30,000/);
  assert.match(validateApplication({ ...ok, amount: '1000.555' }, OPT), /two decimals/);
  assert.match(validateApplication({ ...ok, months: '4' }, OPT), /between 1 and 3/);
  assert.match(validateApplication({ ...ok, months: '1.5' }, OPT), /between 1 and 3/);
  assert.match(validateApplication({ ...ok, purpose: ' abc ' }, OPT), /what the money/);
  assert.match(validateApplication(ok, null), /not available/);
  assert.deepEqual(applicationArgs({ ...ok, purpose: '  Buy stock for the shop ' }, OPT), { p_loan_type: 'Business Working Capital', p_amount: 20000, p_months: 3, p_purpose: 'Buy stock for the shop' });
});

import { validatePayment, paymentArgs } from './financeHelpers.js';
test('reporting a payment is checked before sending', () => {
  const ok = { amount: '15000', reference: 'qft5xj2k9p', date: '2026-12-01' };
  assert.equal(validatePayment(ok, '2026-12-24'), '');
  assert.match(validatePayment({ ...ok, amount: '' }, '2026-12-24'), /amount/);
  assert.match(validatePayment({ ...ok, amount: '10.005' }, '2026-12-24'), /amount/);
  assert.match(validatePayment({ ...ok, reference: 'ab' }, '2026-12-24'), /code/);
  assert.match(validatePayment({ ...ok, date: '2026-12-30' }, '2026-12-24'), /future/);
  assert.deepEqual(paymentArgs('BIZ-1', { ...ok, note: ' hi ' }), { p_loan_id: 'BIZ-1', p_amount: 15000, p_reference: 'QFT5XJ2K9P', p_paid_on: '2026-12-01', p_note: 'hi' });
});
