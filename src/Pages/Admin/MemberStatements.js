import { useState, useMemo } from "react";
import { supabase } from "../../supabaseClient";
import { generateStatementPDF } from "../../utils/generateStatementPDF";
import {
  Page, SectionCard, Field, KpiCard, PrimaryButton, SecondaryButton,
  EmptyState, LoadingState, kes,
} from "./AdminUI";
import { ACC, refOf, rowKey, loadStatementLedger } from "./statementLedger";
import "./MemberStatements.css";

// Shown on screen so you can tell which version of this page is running.
const RULES_VERSION = "v5";

export default function AdminMemberStatement() {
  const [memberNo, setMemberNo] = useState("");
  const [member, setMember] = useState(null);
  const [ledger, setLedger] = useState([]);
  const [loading, setLoading] = useState(false);
  const [result, setResult] = useState(null);
  const [fromDate, setFromDate] = useState("");
  const [toDate, setToDate] = useState("");
  const [loans, setLoans] = useState([]);
  const [selectedLoanId, setSelectedLoanId] = useState("all");
  const [typeFilter, setTypeFilter] = useState("all");
  const [search, setSearch] = useState("");
  const [newestFirst, setNewestFirst] = useState(true);
  const [counts, setCounts] = useState(null);

  const fetchStatement = async (loanOverride) => {
    const no = memberNo.trim();
    if (!no) return setResult({ ok: false, text: "Enter a member number." });
    setLoading(true);
    setResult(null);
    const activeLoan = loanOverride !== undefined ? loanOverride : selectedLoanId;

    try {
      const { data: m } = await supabase.from("members").select("*").eq("member_no", no).maybeSingle();

      const { data: loanAccounts } = await supabase
        .from("loan_account").select("*").eq("member_no", no)
        .order("disbursed_at", { ascending: false });
      setLoans(loanAccounts || []);

      const { rows, counts: found } = await loadStatementLedger(no, { fromDate, toDate, loanId: activeLoan });

      setCounts(found);
      setMember(m || null);
      setLedger(rows);
      if (!m) setResult({ ok: false, text: `No member found with number ${no}. Showing ledger rows only.` });
    } catch (err) {
      setResult({ ok: false, text: `Failed to load statement: ${err.message || err}` });
    } finally {
      setLoading(false);
    }
  };

  const onMemberChange = (v) => {
    setMemberNo(v);
    setSelectedLoanId("all");
    setLoans([]);
    setMember(null);
    setLedger([]);
  };

  const selectedLoan = selectedLoanId === "all" ? null : loans.find((l) => l.loan_id === selectedLoanId);

  const summary = useMemo(() => ledger.reduce((a, t) => {
    const dr = Number(t.debit_account_id), cr = Number(t.credit_account_id), amt = t.amount;
    // Member's own balances: savings & shares are credit balances, loans are debit balances.
    if (cr === ACC.SAVINGS) a.savings += amt;
    if (dr === ACC.SAVINGS) a.savings -= amt;
    if (cr === ACC.SHARES) a.shares += amt;
    if (dr === ACC.SHARES) a.shares -= amt;
    a.loans += t.loanEffect;
    a.loan_interest += t.interestCharged;
    if (cr === ACC.SAV_INT) { a.savings += amt; a.savings_interest += amt; }
    if (dr === ACC.SAV_INT) { a.savings -= amt; a.savings_interest -= amt; }
    return a;
  }, { savings: 0, loans: 0, shares: 0, loan_interest: 0, savings_interest: 0 }), [ledger]);

  const shown = useMemo(() => {
    const s = search.trim().toLowerCase();
    const rows = ledger.filter((t) =>
      (typeFilter === "all" || t.label === typeFilter) &&
      (!s || `${refOf(t)} ${t.description || ""}`.toLowerCase().includes(s)));
    return newestFirst ? [...rows].reverse() : rows;
  }, [ledger, typeFilter, search, newestFirst]);

  const types = useMemo(() => ["all", ...new Set(ledger.map((t) => t.label))], [ledger]);

  const downloadPDF = async () => {
    try {
      await generateStatementPDF(member, ledger, {
        summary, loan: selectedLoan || null, generated_at: new Date().toISOString(),
      });
    } catch (e) {
      console.error("[ADMIN STATEMENT DOWNLOAD]", e);
      setResult({ ok: false, text: `Could not prepare the statement: ${e?.message || e}` });
    }
  };

  return (
    <Page
      intro="Generate a member's statement from the general ledger. Includes the newest postings."
      result={result}
      onCloseResult={() => setResult(null)}
    >
      <SectionCard title="Statement filters">
        <div className="ms-filters">
          <Field label="Member number" htmlFor="ms-no">
            <input id="ms-no" value={memberNo} onChange={(e) => onMemberChange(e.target.value)}
              placeholder="e.g. TEST001" autoCapitalize="characters"
              onKeyDown={(e) => e.key === "Enter" && fetchStatement()} />
          </Field>
          <Field label="From" htmlFor="ms-from">
            <input id="ms-from" type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} />
          </Field>
          <Field label="To" htmlFor="ms-to">
            <input id="ms-to" type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} />
          </Field>
          {member && loans.length > 0 && (
            <Field label="Account" htmlFor="ms-loan">
              <select id="ms-loan" value={selectedLoanId}
                onChange={(e) => { setSelectedLoanId(e.target.value); fetchStatement(e.target.value); }}>
                <option value="all">All accounts (savings, loans, shares)</option>
                {loans.map((l) => (
                  <option key={l.loan_id} value={l.loan_id}>
                    {l.loan_id} — {l.loan_type || "Loan"} ({kes(l.outstanding_balance)} outstanding)
                  </option>
                ))}
              </select>
            </Field>
          )}
        </div>
        <div className="ms-actions">
          <PrimaryButton onClick={() => fetchStatement()} disabled={loading}>
            {loading ? "Generating…" : "Generate statement"}
          </PrimaryButton>
          {member && <SecondaryButton onClick={downloadPDF}>Download PDF</SecondaryButton>}
        </div>
      </SectionCard>

      {loading && <LoadingState message="Loading statement…" />}

      {!loading && (member || ledger.length > 0) && (
        <>
          {member && (
            <SectionCard title={member.name || member.member_no} subtitle={member.member_no}>
              <div className="ms-kpis">
                <KpiCard label="Savings" value={kes(summary.savings)} />
                <KpiCard label="Shares" value={kes(summary.shares)} />
                <KpiCard label="Loan balance" value={kes(summary.loans)} />
                <KpiCard label="Loan interest charged" value={kes(summary.loan_interest)} />
                <KpiCard label="Savings interest" value={kes(summary.savings_interest)} />
              </div>
            </SectionCard>
          )}

          {selectedLoan && (
            <SectionCard title={selectedLoan.loan_id} subtitle={`${selectedLoan.loan_type || "Loan"} • ${selectedLoan.status || ""}`}>
              <div className="ms-kpis">
                <KpiCard label="Principal" value={kes(selectedLoan.principal)} />
                <KpiCard label="Outstanding" value={kes(selectedLoan.outstanding_balance)} />
                <KpiCard label="Instalment" value={kes(selectedLoan.monthly_installment)} />
                <KpiCard label="Arrears (days)" value={selectedLoan.arrears_days || 0} />
              </div>
            </SectionCard>
          )}

          <SectionCard title="Transactions" subtitle={`${shown.length} of ${ledger.length} entries${ledger.length ? ` · latest posting ${ledger[ledger.length - 1].date}` : ""}${counts ? ` · ${counts.direct} by member no, ${counts.linked} via journals` : ""} · rules ${RULES_VERSION}`}>
            <div className="ms-filters">
              <Field label="Type">
                <select value={typeFilter} onChange={(e) => setTypeFilter(e.target.value)}>
                  {types.map((t) => <option key={t} value={t}>{t === "all" ? "All types" : t}</option>)}
                </select>
              </Field>
              <Field label="Order">
                <select value={newestFirst ? "new" : "old"} onChange={(e) => setNewestFirst(e.target.value === "new")}>
                  <option value="new">Newest first</option>
                  <option value="old">Oldest first</option>
                </select>
              </Field>
              <Field label="Search">
                <input type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Reference or description" />
              </Field>
            </div>

            {shown.length === 0 ? (
              <EmptyState title="No transactions" message="Nothing matches these filters." />
            ) : (
              <table className="ua-table stack">
                <thead>
                  <tr><th>Date</th><th>Ref</th><th>Type</th><th>Description</th>
                    <th className="num">Debit</th><th className="num">Credit</th><th className="num">Amount</th></tr>
                </thead>
                <tbody>
                  {shown.map((t) => (
                    <tr key={rowKey(t)}>
                      <td data-label="Date">{t.date}</td>
                      <td data-label="Ref">{refOf(t)}</td>
                      <td data-label="Type">{t.label}</td>
                      <td data-label="Description">{t.description}
                        {!t.memberDr && !t.memberCr && (
                          <small style={{ display: "block" }}>
                            Not recognised: Dr {t.debit_account_id || "none"}, Cr {t.credit_account_id || "none"}, account {t.account_id || "none"}
                          </small>
                        )}
                      </td>
                      <td data-label="Debit" className="num ms-dr">{t.memberDr ? kes(t.memberDr) : "—"}</td>
                      <td data-label="Credit" className="num ms-cr">{t.memberCr ? kes(t.memberCr) : "—"}</td>
                      <td data-label="Amount" className="num"><b>{kes(t.amount)}</b></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </SectionCard>
        </>
      )}
    </Page>
  );
}
