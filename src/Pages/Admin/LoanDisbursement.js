import { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import { postJournal } from "../../services/journalAPI";
import { getSystemAccount } from "../../services/chartOfAccountsAPI";
import { createLoanAccount, markDisbursementPosted } from "./loanAccountAPI";
import "./LoanDisbursement.css";
import { postPendingAdjustmentJournals } from "./loanAdjustmentAPI";

export default function LoanDisbursement() {

  const [applications, setApplications] = useState([]);
  const [selectedLoan, setSelectedLoan] = useState(null);
  const [reference, setReference] = useState("");
  const [disbursementDate, setDisbursementDate] = useState("");
  const [frequency, setFrequency] = useState("monthly");
  const [firstDueDate, setFirstDueDate] = useState("");
  const [gracePeriods, setGracePeriods] = useState(0);
  const [loading, setLoading] = useState(false);
  const [listLoading, setListLoading] = useState(false);

  const n = (v) => Number(v || 0);

  const format = (v) =>
    Number(v || 0).toLocaleString(undefined, {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    });

  // ================= LOAD APPROVED (NOT YET DISBURSED) LOANS =================
  const loadApplications = async () => {

    setListLoading(true);

    const { data, error } = await supabase
      .from("loan_application")
      .select("*")
      .eq("status", "approved")
      .order("created_at", { ascending: false });

    if (!error) setApplications(data || []);

    setListLoading(false);
  };

  useEffect(() => {
    loadApplications();
  }, []);

  // ================= DISBURSE LOAN =================
  const disburseLoan = async () => {

    if (!selectedLoan) {
      alert("Select a loan first");
      return;
    }

    if (!reference) {
      alert("Enter M-Pesa / Bank Reference");
      return;
    }

    if (!disbursementDate) {
      alert("Select disbursement date");
      return;
    }

    setLoading(true);

    try {

      const amount = n(selectedLoan.amount);
      const totalInterest = n(selectedLoan.total_interest);

      // ================= 1. CREATE LOAN ACCOUNT + REPAYMENT SCHEDULE =================
      // One database transaction: permanent Loan ID, loan_account row, and every
      // instalment. Safe to retry — an existing loan is returned, never duplicated.
      const acct = await createLoanAccount({
        applicationId: selectedLoan.id,
        disbursedAt: disbursementDate,
        reference,
        frequency,
        firstDueDate: firstDueDate || null,
        gracePeriods: Number(gracePeriods || 0),
      });
      const loanId = acct.loan_id;

      // Legacy "loans" table: only written the first time, so a retry cannot duplicate it.
      if (acct.created) {
        const { error: loanError } = await supabase
          .from("loans")
          .insert([{
            member_no: selectedLoan.member_no,
            amount,
            loan_type: selectedLoan.loan_type,
            status: "active",
            disbursed_at: disbursementDate,
            reference_code: reference
          }]);
        if (loanError) throw loanError;
      }

      // ================= 2/3. ACCOUNTING — only if not already posted =================
      // Posted through the central posting engine (journal_entries -> journal_lines ->
      // general_ledger). The loan_id is now carried on the journal so statements can
      // find it. acct.journal_posted guards against double-posting on a retry.
      if (!acct.journal_posted) {
        const glReference = `DISB-${loanId}`;

        const loanReceivableAcct = await getSystemAccount("LOAN_RECEIVABLE");
        const cashAcct = await getSystemAccount("CASH");
        // Chama project loans: the admin fee and transaction charge are kept back at disbursement.
        const fees = Math.round((n(selectedLoan.admin_fee) + n(selectedLoan.transaction_charge)) * 100) / 100;
        const feeIncomeAcct = fees > 0 ? await getSystemAccount("LOAN_FEE_INCOME") : null;

        await postJournal({
          member_no: selectedLoan.member_no,
          loan_id: loanId,
          reference: glReference,
          date: disbursementDate,
          description: `Loan Disbursement ${loanId} (Ext. Ref: ${reference})`,
          source_module: "loan_disbursement",
          lines: [
            { account_id: loanReceivableAcct, debit: amount, credit: 0 },
            { account_id: cashAcct, debit: 0, credit: amount - fees },
            ...(fees > 0 ? [{ account_id: feeIncomeAcct, debit: 0, credit: fees }] : []),
          ],
        });

        // Interest charge — UNCHANGED accounting treatment (see note in report):
        // debits Interest Income / credits General Income, which is unusual and needs
        // an accounting decision before Stage 2 relies on it.
        // Newer loans are charged on each due date (Loan interest screen), not here.
        const { data: flag, error: flagError } = await supabase
          .from("loan_account").select("interest_on_due").eq("loan_id", loanId).single();
        if (flagError) throw flagError;

        if (totalInterest > 0 && !flag.interest_on_due) {
          const interestIncomeAcct = await getSystemAccount("INTEREST_INCOME");
          const generalIncomeAcct = await getSystemAccount("GENERAL_INCOME");

          await postJournal({
            member_no: selectedLoan.member_no,
            loan_id: loanId,
            reference: `DISB-INT-${loanId}`,
            date: disbursementDate,
            description: `Interest on Loan Charged ${loanId}`,
            source_module: "loan_disbursement",
            lines: [
              { account_id: interestIncomeAcct, debit: totalInterest, credit: 0 },
              { account_id: generalIncomeAcct, debit: 0, credit: totalInterest },
            ],
          });
        }

        await markDisbursementPosted(loanId, glReference);
        await postPendingAdjustmentJournals(); // settles a refinanced loan in the ledger
      }

      // ================= 4. UPDATE APPLICATION STATUS =================
      const { error: appError } = await supabase
        .from("loan_application")
        .update({
          status: "disbursed",
          disbursed_at: disbursementDate,
          reference_code: reference
        })
        .eq("id", selectedLoan.id);

      if (appError) throw appError;

      alert(`Loan Disbursed Successfully — Loan ID ${loanId}`);

      // ================= 5. OPTIMISTIC + AUTHORITATIVE REFRESH =================
      // Remove immediately from the visible list so it can't be
      // double-clicked, then re-sync with the server.
      setApplications((prev) => prev.filter((a) => a.id !== selectedLoan.id));

      setSelectedLoan(null);
      setReference("");
      setDisbursementDate("");
      setFirstDueDate("");
      setGracePeriods(0);
      setFrequency("monthly");

      await loadApplications();

    } catch (err) {
      alert(err.message);
    }

    setLoading(false);
  };

  // ================= UI =================
  return (
    <div className="disbursementPage">

      <div className="header">
        <span className="eyebrow">Disbursement · Ledger 1011 / 1020 / 1007 / 1005</span>
        <h1>Loan Disbursement Engine</h1>
        <p>Approved applications awaiting payout. Disbursing posts principal and interest entries and removes the loan from this queue.</p>
      </div>

      <div className="layout">

        {/* LEFT: APPROVED APPLICATIONS */}
        <div className="panel">

          <h2>
            Approved — Awaiting Disbursement
            {applications.length > 0 && (
              <span className="badgeCount">{applications.length}</span>
            )}
          </h2>

          {listLoading ? (
            <p className="loadingText">Loading applications…</p>
          ) : applications.length === 0 ? (
            <p className="loadingText">No approved loans pending disbursement.</p>
          ) : (
            <div className="loanList">
              {applications.map((l) => (
                <div
                  key={l.id}
                  onClick={() => setSelectedLoan(l)}
                  className={`loanCard ${selectedLoan?.id === l.id ? "active" : ""}`}
                >
                  <div className="loanCardTop">
                    <span className="memberNo">{l.member_no}</span>
                    <span className="statusTag">{l.status}</span>
                  </div>
                  <div className="loanCardMeta">
                    {l.loan_type} · KES {format(l.amount)}
                  </div>
                  {n(l.total_interest) > 0 && (
                    <div className="loanCardInterest">
                      Interest, charged on due dates: KES {format(l.total_interest)}
                    </div>
                  )}
                </div>
              ))}
            </div>
          )}

        </div>

        {/* RIGHT: DISBURSEMENT PANEL */}
        <div className="panel">

          <h2>Disburse Loan</h2>

          {selectedLoan ? (
            <>
              <div className="selectedSummary">
                <div className="snapRow">
                  <span>Member</span>
                  <strong>{selectedLoan.member_no}</strong>
                </div>
                <div className="snapRow">
                  <span>Product</span>
                  <strong>{selectedLoan.loan_type}</strong>
                </div>
                <div className="snapRow">
                  <span>Principal (1011)</span>
                  <strong>KES {format(selectedLoan.amount)}</strong>
                </div>
                {n(selectedLoan.total_interest) > 0 && (
                  <div className="snapRow">
                    <span>Interest (charged on due dates)</span>
                    <strong className="interest">KES {format(selectedLoan.total_interest)}</strong>
                  </div>
                )}
                <div className="snapRow">
                  <span>Duration</span>
                  <strong>{selectedLoan.duration || "—"} mo</strong>
                </div>
              </div>

              <label className="field">
                <span>Disbursement Date</span>
                <input
                  type="date"
                  value={disbursementDate}
                  onChange={(e) => setDisbursementDate(e.target.value)}
                />
              </label>

              <label className="field">
                <span>M-Pesa / Bank Reference Code</span>
                <input
                  type="text"
                  placeholder="e.g. QFT5XJ2K9P"
                  value={reference}
                  onChange={(e) => setReference(e.target.value)}
                />
              </label>

              <label className="field">
                <span>Repayment Frequency</span>
                <select value={frequency} onChange={(e) => setFrequency(e.target.value)}>
                  <option value="monthly">Monthly</option>
                  <option value="fortnightly">Fortnightly</option>
                  <option value="weekly">Weekly</option>
                </select>
              </label>

              <label className="field">
                <span>First Repayment Date (optional)</span>
                <input type="date" value={firstDueDate} onChange={(e) => setFirstDueDate(e.target.value)} />
              </label>

              <label className="field">
                <span>Grace Periods — interest-only instalments</span>
                <input type="number" min="0" value={gracePeriods} onChange={(e) => setGracePeriods(e.target.value)} />
              </label>

              <div className="postingPreview">
                <div className="postingTitle">Postings on Disbursement</div>
                <div className="postingRow">
                  <span>Dr 1011 Loan Principal</span>
                  <strong>KES {format(selectedLoan.amount)}</strong>
                </div>
                <div className="postingRow">
                  <span>Cr 1007 Disbursement Clearing (net to send)</span>
                  <strong>KES {format(n(selectedLoan.amount) - n(selectedLoan.admin_fee) - n(selectedLoan.transaction_charge))}</strong>
                </div>
                {n(selectedLoan.admin_fee) + n(selectedLoan.transaction_charge) > 0 && (
                  <div className="postingRow">
                    <span>Cr Loan fee income (admin fee {format(selectedLoan.admin_fee)} + transaction charge {format(selectedLoan.transaction_charge)})</span>
                    <strong>KES {format(n(selectedLoan.admin_fee) + n(selectedLoan.transaction_charge))}</strong>
                  </div>
                )}
                {n(selectedLoan.total_interest) > 0 && (
                  <>
                    <div className="postingRow">
                      <span>Interest, posted later on each due date</span>
                      <strong className="interest">KES {format(selectedLoan.total_interest)}</strong>
                    </div>
                  </>
                )}
              </div>

              <button
                className="btn btnPrimary"
                onClick={disburseLoan}
                disabled={loading}
              >
                {loading ? "Processing…" : "✓ Disburse Loan"}
              </button>
            </>
          ) : (
            <p className="loadingText">Select a loan application to disburse.</p>
          )}

        </div>

      </div>

    </div>
  );
}