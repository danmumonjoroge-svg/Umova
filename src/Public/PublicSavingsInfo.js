// src/Public/PublicSavingsInfo.js  (route: /financial/savings)
// Savings information + a growth estimator. The estimate maths is unchanged; only the look and links changed.

import React, { useMemo, useState } from "react";
import InfoShell from "./PublicFinanceInfo";

const ANNUAL_RATE = 0.08; // illustrative dividend/interest rate used for the estimate

function formatKES(n) {
  return `KES ${Math.round(n).toLocaleString()}`;
}

const Tick = () => (
  <span className="pf-tick">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7" /></svg>
  </span>
);

const PublicSavingsInfo = () => {
  const [monthly, setMonthly] = useState(2000);
  const [months, setMonths] = useState(24);

  // Simple compounding estimate: monthly contribution growing at a fixed annual rate
  const projected = useMemo(() => {
    const monthlyRate = ANNUAL_RATE / 12;
    let balance = 0;
    for (let i = 0; i < months; i++) {
      balance = (balance + monthly) * (1 + monthlyRate);
    }
    const contributed = monthly * months;
    return { balance, contributed, growth: balance - contributed };
  }, [monthly, months]);

  return (
    <InfoShell
      current="savings"
      kicker="Savings products"
      title="Save a little, often. Watch it grow."
      intro="Savings are the foundation of every SACCO journey. The stronger your savings history, the better your loan terms and dividend potential."
    >
      <div className="pf-grid">
        <section className="pf-card is-feature pf-span4">
          <h2>About savings</h2>
          <p>
            Savings form the foundation of SACCO financial growth. Consistent, disciplined contributions build both
            your balance and your standing as a member in good repayment order.
          </p>
        </section>

        <section className="pf-card pf-span2">
          <h2>Savings rules</h2>
          <ul className="pf-checks">
            <li><Tick />Minimum monthly contribution required</li>
            <li><Tick />Regular deposits are encouraged</li>
            <li><Tick />Funds are used for the lending pool</li>
          </ul>
        </section>

        <section className="pf-card pf-span6">
          <h2>Benefits</h2>
          <ul className="pf-checks">
            <li><Tick />The basis for loan qualification</li>
            <li><Tick />Dividend earnings</li>
            <li><Tick />Financial discipline</li>
          </ul>
        </section>
      </div>

      {/* ================= GROWTH ESTIMATOR ================= */}
      <section className="pf-est" aria-labelledby="pf-est-title">
        <h2 id="pf-est-title">Estimate your savings growth</h2>
        <p>
          A rough projection based on an illustrative {(ANNUAL_RATE * 100).toFixed(0)}% annual rate. Actual dividends
          depend on SACCO performance.
        </p>

        <div className="pf-sliders">
          <label className="pf-field">
            Monthly contribution
            <input type="range" min={500} max={20000} step={500} value={monthly} onChange={(e) => setMonthly(Number(e.target.value))} />
            <output>{formatKES(monthly)} / month</output>
          </label>

          <label className="pf-field">
            Time horizon
            <input type="range" min={6} max={120} step={6} value={months} onChange={(e) => setMonths(Number(e.target.value))} />
            <output>{months} months (~{(months / 12).toFixed(1)} yrs)</output>
          </label>
        </div>

        <div className="pf-results">
          <div className="pf-res"><small>Total contributed</small><strong>{formatKES(projected.contributed)}</strong></div>
          <div className="pf-res is-growth"><small>Estimated growth</small><strong>{formatKES(projected.growth)}</strong></div>
          <div className="pf-res is-total"><small>Projected balance</small><strong>{formatKES(projected.balance)}</strong></div>
        </div>

        <p className="pf-fine">
          This is an illustrative estimate, not a guarantee. Speak with a member services representative for a
          personalised savings plan.
        </p>
      </section>
    </InfoShell>
  );
};

export default PublicSavingsInfo;
