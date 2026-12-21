# Loan module: what is complete and what remains

As of 21 December 2026. **Built** = code written and database logic tested on local Postgres. No screen has been run in your app, and nothing has been run on your Supabase.

## Stages
| Stage | Status | Remaining |
|---|---|---|
| 1. Loan IDs, accounts, schedules | Built | Backfill older loans; none for Chama rate (set in Stage 4) |
| 2. Payment allocation, arrears | Built | Reversals, printed receipts, reconciliation, unallocated balance, nightly refresh |
| 3. Guarantors and security | Partly built | See below |
| Added: refinancing, restructuring, rescheduling | Built | See below |
| 4. Chama and business products | Built | Group record for chamas; inventory security; affordability rule (Stage 5) |
| 5. Business ERP and M-Pesa assessment | Partly built | M-Pesa statements; fuller ERP figures; rule for personal and Chama loans |
| 6. Approvals, dashboards, reports | Portfolio report built | Approval limits and history, collections, guarantor exposure report |
| 7. CSS and responsive | Started | Only per-screen CSS so far; printing of statements and agreements |
| 8. Testing and delivery | Not started | End-to-end tests, reconciliation to ledger, setup guide |

## Stage 3
**Complete**
- Capacity = deposits (account 1018) less active pledges.
- Refuses over-guaranteeing, a second guarantee for the same borrower, and guarantors in arrears.
- Own-deposit pledges; guarantor replacement with a recorded reason.
- Blocks new ledger withdrawals into pledged deposits.
- Releases pledges on settlement or rejection; audit entries for adds and replacements.
- Guarantors screen.

**Since added**
- Disbursement refuses a loan unless guarantors cover the amount above the borrower's free deposits. The borrower's own share is reserved automatically.
- The reserved amount stays fixed until the loan is completed or refinanced.

**Remaining**
- `LoanApplication.js` still uses its old 2x check and does not create pledges; add guarantors on the Guarantors screen.
- Inventory and Chama group security, valuation, enforcement records.
- Arrears checks see only loans with a schedule.
- Edits or reversals of ledger rows are not checked against pledges.

## Refinancing, restructuring, rescheduling
**Rules built**
- Refinance: principal balance 50% or less, no arrears, new loan at least the balance, new loan ID. Future interest is waived; due charges are settled from the new loan.
- Reschedule: new term and first due date, same rate. Restructure: may also change the rate. Both keep the loan ID and cover, repay monthly, and put overdue interest, insurance and fees in the first new instalment. Arrears days reset to zero.

**Remaining**
- A second person's approval (only a reason is recorded).
- The flag on the ledger-based portfolio dashboard (it is on the arrears screen only); loan status stays active so repayments continue.
- The disbursement screen does not show the net amount to send on a refinance (new loan less balance settled).
- Journals post from the browser; a failure between posting and flagging could post twice on retry.

## Decisions for you
1. Confirmed: logbook, title and other asset-backed loans skip guarantors.
2. Confirmed: rescheduled and restructured loans reset arrears days and are flagged on the arrears screen.
3. The interest accounting treatment is still open; refinance and restructure journals follow your current one.
4. Staff access is now the `loan_staff` list (phase66). Should it follow your app roles instead?

## Stage 4 products
| Product | Rate per month | Limit | Term |
|---|---|---|---|
| Chama Project Loan | 3% | KES 100,000 owed across the whole chama | 3 months (assumed; please confirm) |
| Business Working Capital | 10% | KES 50,000 owed per borrower (assumed per borrower) | up to 3 months |

- Limits and terms are checked at approval and at disbursement.
- Chamas are matched by the name typed on the application. A chama register would be safer.
- The existing Business Loan (4%) is unchanged.
- **Not enforced yet:** the 40% retained cashflow rule and the inventory lending limit.

## Stage 5 assessment (`/admin/loan-assessment`)
**Built**
- Assessment records with source, period, evidence snapshot and verification.
- Maximum instalment = 60% of verified net cashflow less existing debt (the 40% retained rule); working capital loans are refused without a verified assessment, above its ceiling, or with a breaking instalment.
- Business ERP figures read directly: sales, cost of goods sold, gross profit, expenses, purchases, net cashflow (cash and accrual), stock turnover, stock age and condition, eligible stock.
- Inventory limit = eligible stock x lending ratio, less stock already pledged to other loans; stock is pledged at disbursement and freed at closure.
- A business must be linked to the member before its ERP data is used.
- Payslip typed in (no upload); a warning when sources differ by more than 20%.

**Remaining**
- M-Pesa statement upload and analysis (needs a sample statement).
- Opening and closing stock at the period dates (only current stock is read).
- The 40% rule for personal and Chama loans; a second person to verify.
- Stock pledges are by value, not by item.

**Set before use**
- `loan_settings.inventory_lending_ratio` is empty on purpose. `inventory_max_age_days` is 90, my assumption.
- Fill `loan_erp_movement_map` with your movement types, for example `insert into loan_erp_movement_map values ('SALE','sale'), ('PURCHASE','purchase');`. The screen lists your types if the map is empty.
- Run `phase68` after the ERP tables exist.

## Loan portfolio (`/admin/loan-portfolio`)
Built: loan book, issued, scheduled interest, PAR 30, default and in-arrears amounts by product, every loan with its status, filters (product, status, disbursement dates), reconciliation to ledger 1011, and PDF, Word and Excel (CSV) downloads of whatever is filtered.
- Default = over 90 days overdue, legal recovery, auction or written off. Confirm against your collections policy.
- Word download is an HTML file with a .doc extension (opens in Word), not a native .docx.
- Covers scheduled loans only; older loans appear once backfilled.
- Not built: balances as at a past date, a per-loan statement download, the old ledger-based dashboard stays at `/admin/loans`.

## Folders
- Admin side: `src/Pages/Admin/` (screens, one CSS file each, APIs, SQL, tests)
- Member side: `src/components/Dashboard/` (`Loans.js`, `MemberLoanAccounts.js` and `.css`)

## Deploy
1. Staging: run `phase60` to `phase68` in order. Do not run the test files (`00_` to `07_`) there.
2. Add staff, or no one can change loans: `insert into loan_staff values ('<auth user id>');`
3. Add accounts `INSURANCE_PAYABLE` and `LOAN_FEE_INCOME`, then copy `src` over your project.
