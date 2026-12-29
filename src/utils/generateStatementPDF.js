import jsPDF from "jspdf";
import logo from "../asset/logo/umovalogo.png";
import { savePdf } from "./saveFile";

// The amounts in the ledger rows (memberDr, memberCr, loanEffect) are worked out by
// MemberStatements.js, so the PDF always agrees with the screen.
const ACC = {
  SAVINGS: 1018,
  SHARES: 1012,
  SAVINGS_INTEREST: 1006,
};

const n = (v) => Number(v || 0);

// How one ledger row changes an account where a credit increases the balance.
const change = (t, accounts) =>
  (accounts.includes(Number(t.credit_account_id)) ? n(t.amount) : 0) -
  (accounts.includes(Number(t.debit_account_id)) ? n(t.amount) : 0);

const isLoanRow = (t) => String(t.label || "").startsWith("Loan") || n(t.loanEffect) !== 0;

const SECTIONS = {
  savings: {
    includes: (t) => change(t, [ACC.SAVINGS, ACC.SAVINGS_INTEREST]) !== 0,
    effect: (t) => change(t, [ACC.SAVINGS, ACC.SAVINGS_INTEREST]),
  },
  loans: {
    includes: isLoanRow,
    effect: (t) => n(t.loanEffect),
  },
  shares: {
    includes: (t) => change(t, [ACC.SHARES]) !== 0,
    effect: (t) => change(t, [ACC.SHARES]),
  },
};

const format = (v) =>
  n(v).toLocaleString(undefined, {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });

// Async: resolves once the file is saved (browser) or the share sheet has been opened (phone app).
export const generateStatementPDF = async (member, ledger = []) => {
  const doc = new jsPDF();

  let y = 20;
  let page = 1;

  const PAGE_BOTTOM = 275;
  const ROW_HEIGHT = 6;

  const COLORS = {
    primary: [0, 102, 51],
    savings: [22, 163, 74],
    loans: [220, 38, 38],
    shares: [37, 99, 235],
    gray: [120, 120, 120],
  };

  // ================= HEADER =================
  const drawHeader = () => {
    doc.setFillColor(...COLORS.primary);
    doc.rect(0, 0, 210, 28, "F");

    if (logo) doc.addImage(logo, "PNG", 10, 5, 18, 18);

    doc.setTextColor(255);
    doc.setFont("helvetica", "bold");

    doc.setFontSize(13);
    doc.text("UMOVA SACCO", 32, 12);

    doc.setFontSize(9);
    doc.text("OFFICIAL MEMBER STATEMENT", 32, 18);

    doc.setFontSize(8);
    doc.text(`Member: ${member?.member_no || "-"}`, 150, 12);
    doc.text(`Date: ${new Date().toLocaleDateString()}`, 150, 18);

    y = 35;
  };

  const drawFooter = () => {
    doc.setFontSize(8);
    doc.setTextColor(...COLORS.gray);
    doc.text(`Page ${page}`, 200, 285, { align: "right" });
  };

  const newPage = () => {
    drawFooter();
    doc.addPage();
    page++;
    drawHeader();
    drawMemberInfo();
  };

  const checkPage = (space) => {
    if (y + space > PAGE_BOTTOM) newPage();
  };

  // ================= MEMBER INFO =================
  const drawMemberInfo = () => {
    checkPage(12);

    doc.setTextColor(0);
    doc.setFontSize(9);

    doc.text(`Name: ${member?.name || "-"}`, 14, y);
    doc.text(`Member No: ${member?.member_no || "-"}`, 110, y);

    y += 5;

    doc.text(`Phone: ${member?.phone || "-"}`, 14, y);
    doc.text(`ID: ${member?.national_id || "-"}`, 110, y);

    y += 8;
  };

  drawHeader();
  drawMemberInfo();

  // ================= SUMMARY =================
  const total = (section) =>
    ledger.reduce((sum, t) => sum + SECTIONS[section].effect(t), 0);
  const savingsBal = total("savings");
  const sharesBal = total("shares");
  const loanBal = total("loans");

  // ================= SUMMARY BOX =================
  const drawSummary = () => {
    checkPage(30);

    doc.setFont("helvetica", "bold");
    doc.setFontSize(10);
    doc.text("ACCOUNT SUMMARY", 14, y);

    y += 6;

    doc.setDrawColor(...COLORS.primary);
    doc.rect(10, y, 190, 24);

    doc.setFont("helvetica", "normal");

    doc.text("Savings", 14, y + 8);
    doc.text(format(savingsBal), 90, y + 8, { align: "right" });

    doc.text("Loans", 110, y + 8);
    doc.text(format(loanBal), 190, y + 8, { align: "right" });

    doc.text("Shares", 14, y + 18);
    doc.text(format(sharesBal), 90, y + 18, { align: "right" });

    y += 30;
  };

  drawSummary();

  // ================= TABLE HEADER =================
  const drawTableHeader = (title, color) => {
    checkPage(14);

    doc.setFillColor(...color);
    doc.rect(10, y, 190, 8, "F");

    doc.setTextColor(255);
    doc.setFontSize(9);
    doc.text(title, 14, y + 6);

    y += 10;

    doc.setTextColor(0);
    doc.setFontSize(8);

    doc.text("DATE", 14, y);
    doc.text("DESCRIPTION", 45, y);
    doc.text("DEBIT", 120, y, { align: "right" });
    doc.text("CREDIT", 150, y, { align: "right" });
    doc.text("BALANCE", 190, y, { align: "right" });

    y += 4;
    doc.line(10, y, 200, y);
    y += 4;
  };

  // ================= ACCOUNT ENGINE =================
  const renderAccount = (title, section, color) => {
    const { includes, effect } = SECTIONS[section];
    const rows = ledger
      .filter(includes)
      .sort((a, b) => new Date(a.date) - new Date(b.date));

    if (!rows.length) return;

    let balance = 0;
    let index = 0;

    while (index < rows.length) {
      drawTableHeader(
        index === 0 ? title : `${title} (continued)`,
        color
      );

      while (index < rows.length) {
        checkPage(ROW_HEIGHT);

        const t = rows[index];
        const move = effect(t);
        balance += move;

        let dr = 0;
        let cr = 0;
        if (section === "loans") {
          // Loan rows carry their own side. Others (e.g. savings used to repay) follow the effect.
          if (String(t.label || "").startsWith("Loan")) {
            dr = n(t.memberDr);
            cr = n(t.memberCr);
          } else if (move > 0) dr = move;
          else cr = -move;
        } else if (move > 0) cr = move;
        else dr = -move;

        const debit = dr ? format(dr) : "-";
        const credit = cr ? format(cr) : "-";

        doc.text(String(t.date || ""), 14, y);
        doc.text(doc.splitTextToSize(String(t.description || "-"), 52)[0], 45, y);

        doc.text(debit, 120, y, { align: "right" });
        doc.text(credit, 150, y, { align: "right" });

        doc.text(format(balance), 190, y, {
          align: "right",
        });

        y += ROW_HEIGHT;
        index++;

        if (y + ROW_HEIGHT > PAGE_BOTTOM) {
          newPage();
          break;
        }
      }
    }

    doc.setDrawColor(...color);
    doc.line(10, y, 200, y);

    y += 6;

    doc.setFont("helvetica", "bold");
    doc.text("TOTAL BALANCE", 14, y);
    doc.text(format(balance), 190, y, {
      align: "right",
    });

    y += 12;
  };

  renderAccount("SAVINGS ACCOUNT", "savings", COLORS.savings);
  renderAccount("LOAN ACCOUNT", "loans", COLORS.loans);
  renderAccount("SHARE CAPITAL ACCOUNT", "shares", COLORS.shares);

  drawFooter();

  return savePdf(doc, `STATEMENT_${member?.member_no || "UNKNOWN"}.pdf`);
};