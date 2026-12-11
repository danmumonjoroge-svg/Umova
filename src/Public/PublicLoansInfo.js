// src/Public/PublicLoansInfo.js  (route: /financial/loans)

import React from "react";
import InfoShell from "./PublicFinanceInfo";

const LOAN_TYPES = ["Business Loan", "Emergency Loan", "School Fees Loan", "Development Loan", "Asset Financing"];
const ELIGIBILITY = [
  "Must be a registered SACCO member",
  "Regular savings contribution",
  "Good repayment history",
  "Guarantors or collateral required",
];
const PRINCIPLES = [
  ["Loan size depends on savings", "The more you have saved, the more you can usually borrow."],
  ["Income stability is considered", "We look at how steady your income is."],
  ["Repayment capacity is reviewed", "Repayments should fit comfortably within what you earn."],
];

const Tick = () => (
  <span className="pf-tick">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7" /></svg>
  </span>
);

const PublicLoansInfo = () => (
  <InfoShell
    current="loans"
    kicker="Loan products"
    title="Borrow against what you save."
    intro="Loans for business, emergencies, school fees, development and assets. Your savings and your repayment record decide how much you can borrow."
  >
    <div className="pf-grid">
      <section className="pf-card is-feature pf-span6">
        <h2>Loan types</h2>
        <ul className="pf-tags" style={{ marginTop: 4 }}>
          {LOAN_TYPES.map((t) => (<li key={t}>{t}</li>))}
        </ul>
      </section>

      <section className="pf-card pf-span3">
        <h2>Eligibility requirements</h2>
        <ul className="pf-checks">
          {ELIGIBILITY.map((t) => (<li key={t}><Tick />{t}</li>))}
        </ul>
      </section>

      <section className="pf-card pf-span3">
        <h2>Loan principles</h2>
        <ul className="pf-steps">
          {PRINCIPLES.map(([t, d], i) => (
            <li key={t}>
              <span className="pf-num">{i + 1}</span>
              <div><strong>{t}</strong><span>{d}</span></div>
            </li>
          ))}
        </ul>
      </section>
    </div>

    <p className="pf-note">Loan approval is subject to SACCO policy.</p>
  </InfoShell>
);

export default PublicLoansInfo;
