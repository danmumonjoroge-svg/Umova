import jsPDF from "jspdf";
import autoTable from "jspdf-autotable";

const m = (v) => Number(v || 0).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const pct = (v) => `${Number(v || 0).toFixed(1)}%`;
const esc = (s) => String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

const SUMMARY_HEAD = ["Product", "Loans", "Issued", "Interest", "Interest paid", "Loan book", "In arrears", "PAR 30", "PAR 30 %", "Default", "Default %"];
const sumRow = (t) => [t.product, t.loans, m(t.issued), m(t.interest), m(t.interestPaid), m(t.book), m(t.arrears), m(t.par30), pct(t.par30Rate), m(t.defaulted), pct(t.defaultRate)];
const LOAN_HEAD = ["Loan ID", "Member", "Name", "Product", "Disbursed", "Principal", "Interest", "Outstanding", "Overdue", "Days", "Status"];
const loanRow = (l) => [l.loan_id, l.member_no, l.name, l.product, l.disbursed, m(l.principal), m(l.interest), m(l.outstanding), m(l.overdue), l.days, l.state + (l.adjusted ? " (adjusted)" : "")];

const title = (f) => `Loan portfolio report${f.product ? ": " + f.product : ""}`;
const period = (f) => `Loans disbursed ${f.from || "the start"} to ${f.to || "today"}${f.status ? `, status ${f.status}` : ""}. Balances as at ${f.today}.`;
export const fileName = (f) => `loan-portfolio_${(f.product || "all").replace(/\W+/g, "-").toLowerCase()}_${f.from || "start"}_${f.to || f.today}`;

export function exportPdf({ filters: f, summary, loans }) {
  const doc = new jsPDF({ orientation: "landscape", unit: "pt", format: "a4" });
  doc.setFontSize(15); doc.text(title(f), 40, 40);
  doc.setFontSize(9); doc.text(period(f), 40, 56);
  autoTable(doc, { startY: 70, head: [SUMMARY_HEAD], body: [...summary.rows, summary.total].map(sumRow), styles: { fontSize: 8 }, headStyles: { fillColor: [21, 128, 61] } });
  autoTable(doc, { startY: doc.lastAutoTable.finalY + 16, head: [LOAN_HEAD], body: loans.map(loanRow), styles: { fontSize: 7 }, headStyles: { fillColor: [41, 37, 36] } });
  doc.save(`${fileName(f)}.pdf`);
}

function download(name, type, text) {
  const url = URL.createObjectURL(new Blob([text], { type }));
  const a = Object.assign(document.createElement("a"), { href: url, download: name });
  document.body.appendChild(a); a.click(); a.remove(); URL.revokeObjectURL(url);
}

const table = (head, rows) => `<table border="1" cellspacing="0" cellpadding="4" style="border-collapse:collapse;font-size:9pt"><tr>${head.map((h) => `<th style="background:#eee">${esc(h)}</th>`).join("")}</tr>${rows.map((r) => `<tr>${r.map((c) => `<td>${esc(c)}</td>`).join("")}</tr>`).join("")}</table>`;

// Opens in Word. It is an HTML document with a .doc extension, not a native .docx file.
export function exportWord({ filters: f, summary, loans }) {
  const html = `<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:w="urn:schemas-microsoft-com:office:word"><head><meta charset="utf-8"><style>@page{size:landscape}body{font-family:Calibri,Arial}</style></head><body>
<h2>${esc(title(f))}</h2><p>${esc(period(f))}</p>${table(SUMMARY_HEAD, [...summary.rows, summary.total].map(sumRow))}<br/>${table(LOAN_HEAD, loans.map(loanRow))}</body></html>`;
  download(`${fileName(f)}.doc`, "application/msword", "\ufeff" + html);
}

const csv = (rows) => rows.map((r) => r.map((c) => `"${String(c ?? "").replace(/"/g, '""')}"`).join(",")).join("\r\n");
export function exportCsv({ filters: f, summary, loans }) {
  const raw = (l) => [l.loan_id, l.member_no, l.name, l.product, l.disbursed, l.principal, l.interest, l.outstanding, l.overdue, l.days, l.state];
  download(`${fileName(f)}.csv`, "text/csv;charset=utf-8", "\ufeff" + csv([
    [title(f)], [period(f)], [], SUMMARY_HEAD,
    ...[...summary.rows, summary.total].map((t) => [t.product, t.loans, t.issued, t.interest, t.interestPaid, t.book, t.arrears, t.par30, t.par30Rate.toFixed(2), t.defaulted, t.defaultRate.toFixed(2)]),
    [], LOAN_HEAD, ...loans.map(raw)]));
}
