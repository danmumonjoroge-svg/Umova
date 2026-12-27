// Which column a loan-interest ledger row belongs in on a member's statement.
// Returns { type, debit, credit }, or null for any other row (keep your own logic).
const RECEIVABLE = "1101"; // Loan Interest Receivable
const INCOME = "1020"; // Loan Interest Income

export function interestSide(row) {
  const dr = String(row.debit_account_id ?? "");
  const cr = String(row.credit_account_id ?? "");
  const amount = Number(row.amount || 0);
  const debit = { type: "Loan interest", debit: amount, credit: 0 }; // loan goes up
  const credit = { type: "Loan interest", debit: 0, credit: amount }; // loan goes down

  if (dr === RECEIVABLE) return debit; // interest charged
  if (cr === RECEIVABLE) return credit; // interest paid or reversed

  // Older charges where the member was put on the income line only.
  const text = String(row.description || "");
  if (cr === INCOME && !dr && /charge|accru/i.test(text) && !/^reversal/i.test(text)) return debit;
  if (dr === INCOME && !cr) return credit; // reversal of such a charge

  return null;
}
