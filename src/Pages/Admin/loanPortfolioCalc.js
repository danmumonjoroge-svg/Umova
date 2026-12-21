// Pure portfolio maths. Nothing here touches the database.
const DAY = 86400000;
const CLOSED = ["completed", "closed", "refinanced"];
const BAD = ["written_off", "legal_recovery", "auction"];
const num = (v) => Number(v || 0);
const r2 = (v) => Math.round(v * 100) / 100;
const day = (d) => Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10));

export function loanState(loan, days) {
  if (CLOSED.includes(loan.status)) return loan.status === "refinanced" ? "Refinanced" : "Completed";
  if (loan.status === "written_off") return "Written off";
  if (loan.status === "legal_recovery") return "Legal recovery";
  if (loan.status === "auction") return "Auction";
  if (days > 90) return "Default";
  return days > 0 ? "In arrears" : "Active";
}
export const STATES = ["Active", "In arrears", "Default", "Legal recovery", "Auction", "Written off", "Completed", "Refinanced"];

// today: "YYYY-MM-DD". Default means over 90 days overdue, or legal recovery, auction or written off.
export function buildLoans(accounts, scheduleRows, names, today) {
  const byLoan = {};
  scheduleRows.forEach((r) => (byLoan[r.loan_id] = byLoan[r.loan_id] || []).push(r));
  return accounts.map((a) => {
    const rows = byLoan[a.loan_id] || [];
    const live = rows.filter((r) => !r.superseded_at && r.status !== "waived");
    const old = rows.filter((r) => r.superseded_at);
    const paidP = rows.reduce((s, r) => s + num(r.principal_paid), 0);
    const late = live.filter((r) => r.due_date < today && num(r.total_paid) < num(r.total_due));
    const days = late.length ? Math.round((day(today) - day(late.map((r) => r.due_date).sort()[0])) / DAY) : 0;
    const state = loanState(a, days);
    const owed = rows.length ? num(a.principal) - paidP : num(a.outstanding_balance);
    return {
      loan_id: a.loan_id, member_no: a.member_no, name: names[a.member_no] || "", product: a.loan_type || "Unspecified",
      disbursed: String(a.disbursed_at).slice(0, 10), principal: num(a.principal),
      interest: r2(live.reduce((s, r) => s + num(r.interest_due), 0) + old.reduce((s, r) => s + num(r.interest_paid), 0)),
      interestPaid: r2(rows.reduce((s, r) => s + num(r.interest_paid), 0)),
      outstanding: r2(["Completed", "Refinanced"].includes(state) ? 0 : owed),
      overdue: r2(late.reduce((s, r) => s + num(r.total_due) - num(r.total_paid), 0)),
      days, state, adjusted: !!a.adjusted,
    };
  });
}

export function summarise(loans) {
  const groups = {};
  const blank = (p) => ({ product: p, loans: 0, issued: 0, interest: 0, interestPaid: 0, book: 0, arrears: 0, par30: 0, defaulted: 0 });
  const all = blank("All products");
  loans.forEach((l) => {
    const g = (groups[l.product] = groups[l.product] || blank(l.product));
    const live = l.state !== "Written off";
    [g, all].forEach((t) => {
      t.loans += 1; t.issued += l.principal; t.interest += l.interest; t.interestPaid += l.interestPaid;
      if (live) t.book += l.outstanding;
      if (l.state === "In arrears") t.arrears += l.outstanding;
      if (live && l.days > 30) t.par30 += l.outstanding;
      if (["Default", "Legal recovery", "Auction", "Written off"].includes(l.state)) t.defaulted += l.outstanding;
    });
  });
  const fin = (t) => ({ ...t, par30Rate: t.book ? (t.par30 / t.book) * 100 : 0, defaultRate: t.book + t.defaulted ? (t.defaulted / (t.book + t.defaulted)) * 100 : 0 });
  return { rows: Object.values(groups).sort((a, b) => b.book - a.book).map(fin), total: fin(all) };
}
