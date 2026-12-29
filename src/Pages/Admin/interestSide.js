// Loan interest and penalty rules for member statements.
// Imported by MemberStatements.js, so keep both files in the same folder.

export const RECEIVABLE = 1101; // Loan Interest Receivable
export const PENALTY = 1102; // Loan Penalty Receivable
export const INCOME = 1020; // Loan Interest Income
// What the member owes on loans.
export const LOAN_SIDE = new Set([1011, RECEIVABLE, PENALTY, 1103]);
const MONEY = [1007, 1008, 1009]; // cashbook, bank, cash

// Returns the debit and credit account CODES of a general_ledger row.
// codes maps chart_of_accounts.id to account_code, in case the two differ.
export function accountSides(row, codes = {}) {
  const code = (id) => Number(codes[id] ?? id) || 0;
  let dr = code(row.debit_account_id);
  let cr = code(row.credit_account_id);
  // Some rows may carry only account_id. For interest accounts the side follows from the wording.
  if (!dr && !cr) {
    const only = code(row.account_id);
    const reversal = /revers|waiv|paid|payment|received/i.test(row.description || "");
    if (only === RECEIVABLE || only === PENALTY) { if (reversal) cr = only; else dr = only; }
    else if (only === INCOME) { if (/revers|waiv/i.test(row.description || "")) dr = only; else cr = only; }
  }
  return { dr, cr };
}

// Which column the row belongs in, or null when it is not interest or a penalty.
export function interestSide(dr, cr, amount, description = "") {
  const text = String(description || "");
  const isReversal = /revers|waiv/i.test(text);
  const loanEffect = (LOAN_SIDE.has(dr) ? amount : 0) - (LOAN_SIDE.has(cr) ? amount : 0);
  const out = (label, memberDr, memberCr, interestCharged = 0, effect = loanEffect) =>
    ({ label, memberDr, memberCr, interestCharged, loanEffect: effect });

  if (dr === RECEIVABLE) return out("Loan interest", amount, 0, amount); // charged: loan goes up
  if (cr === RECEIVABLE) return out("Loan interest", 0, amount, dr === INCOME || isReversal ? -amount : 0);
  if (dr === PENALTY) return out("Loan penalty", amount, 0);
  if (cr === PENALTY) return out("Loan penalty", 0, amount);
  if (dr === INCOME && MONEY.includes(cr)) return out("Loan interest", amount, 0, 0); // receipt reversed
  if (dr === INCOME) { // income reversed or waived
    return out("Loan interest", 0, amount, -amount, LOAN_SIDE.has(cr) ? loanEffect : loanEffect - amount);
  }
  if (cr === INCOME) {
    if (LOAN_SIDE.has(dr)) return out("Loan interest", amount, 0, amount);
    // Reversal of an entry that debited income: the amount goes back on the loan.
    if (isReversal && !MONEY.includes(dr)) return out("Loan interest", amount, 0, amount, loanEffect + amount);
    // A charge where the member was recorded on the income line only.
    if (/charge|accru/i.test(text) && !isReversal && !/paid|payment|received/i.test(text) && !MONEY.includes(dr)) {
      return out("Loan interest", amount, 0, amount, loanEffect + amount);
    }
    return out("Loan interest", 0, amount); // interest paid in
  }
  return null;
}

// When a journal stores its two sides as separate rows, the income row is only the
// other half of the receivable row. Drop it so the charge is not counted twice.
// Rows must already carry account codes (see accountSides).
export function dropIncomeContra(rows) {
  const receivable = rows.filter((t) => t.debit_account_id === RECEIVABLE || t.credit_account_id === RECEIVABLE);
  return rows.filter((t) => {
    const dr = t.debit_account_id || 0;
    const cr = t.credit_account_id || 0;
    const incomeOnly = (cr === INCOME && !LOAN_SIDE.has(dr) && !MONEY.includes(dr)) ||
      (dr === INCOME && !LOAN_SIDE.has(cr));
    if (!incomeOnly || !t.journal_no) return true;
    return !receivable.some((r) => r.journal_no === t.journal_no &&
      (!t.member_no || Number(r.amount) === Number(t.amount)));
  });
}
