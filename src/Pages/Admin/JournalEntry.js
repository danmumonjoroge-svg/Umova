import React, { useEffect, useMemo, useRef, useState } from "react";
import "./JournalEntry.css";
import { supabase } from "../../supabaseClient";
import { postJournal as postJournalToEngine } from "../../services/journalAPI";

/**
 * Posts through the central journal-engine (journal_entries -> journal_lines ->
 * general_ledger). History is read from general_ledger, which the rest of the
 * app still uses. Every class is prefixed "je" so global styles cannot collide.
 */

const TRANSACTION_TYPES = [
  "General Journal", "Savings Deposit", "Savings Withdrawal", "Share Capital",
  "Loan Disbursement", "Loan Repayment", "Interest Accrual", "Interest Payment",
  "Penalty Charge", "Penalty Payment", "Expense", "Income", "Asset Purchase",
  "Depreciation", "Adjustment", "Opening Balance", "Closing Entry",
  "Member Transfer", "Cash Transaction", "Bank Transaction",
];

// Control account used by each kind of member transfer.
const TRANSFER_TYPE_ACCOUNTS = {
  Savings: "1018",
  "Share Capital": "1012",
  Loan: "1011",
  Other: "1999",
};

const PAGE_SIZE = 10;

// Interest charged on a loan: the member owes more (Dr), the group earns it (Cr).
const INTEREST_RECEIVABLE = "1101";
const INTEREST_INCOME = "1020";

const money = (value) =>
  Number(value || 0).toLocaleString(undefined, {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });

const round2 = (value) => Math.round((Number(value) + Number.EPSILON) * 100) / 100;

// Local calendar date (toISOString would give yesterday before 3am in Kenya).
const todayDate = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};

const shortDate = (value) => {
  if (!value) return "—";
  const d = new Date(`${String(value).slice(0, 10)}T00:00:00`);
  return Number.isNaN(d.getTime())
    ? value
    : d.toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
};

const prettyText = (text) => {
  const t = String(text || "").replace(/_/g, " ").trim();
  return t ? t.charAt(0).toUpperCase() + t.slice(1).toLowerCase() : "—";
};

const storageGet = (key) => {
  try { return localStorage.getItem(key); } catch { return null; }
};
const storageSet = (key, value) => {
  try {
    if (value === null) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
    return true;
  } catch { return false; }
};

const draftKey = () => `JV_DRAFT_${storageGet("full_name") || "default"}`;

const readDraft = () => {
  try {
    const draft = JSON.parse(storageGet(draftKey()));
    return draft && draft.header && Array.isArray(draft.lines) ? draft : null;
  } catch { return null; }
};

const generateJournalId = () => {
  const datePart = todayDate().replace(/-/g, "");
  const counterKey = `JV_COUNTER_${datePart}`;
  const counter = Number(storageGet(counterKey) || "0") + 1;
  storageSet(counterKey, String(counter));
  return `JV-${datePart}-${String(counter).padStart(6, "0")}`;
};

const createLine = (values = {}) => ({
  id: crypto.randomUUID(),
  account_id: "",
  member_no: "",
  debit_amount: "",
  credit_amount: "",
  narration: "",
  ...values,
});

const emptyHeader = () => ({
  journal_id: generateJournalId(),
  posting_date: todayDate(),
  transaction_type: "General Journal",
  purpose: "",
  reference_no: "",
  description: "",
});

const emptyTransfer = () => ({
  from_member_no: "",
  to_member_no: "",
  transfer_type: "Savings",
  amount: "",
  purpose: "",
  narration: "",
});

// True when this number is already used. Two journals sharing a number would be
// merged in history and could not be reversed safely.
const referenceExists = async (reference) => {
  const [entries, ledger] = await Promise.all([
    supabase.from("journal_entries").select("id").eq("reference", reference).limit(1),
    supabase.from("general_ledger").select("journal_no").eq("journal_no", reference).limit(1),
  ]);
  if (entries.error) throw entries.error;
  if (ledger.error) throw ledger.error;
  return entries.data.length > 0 || ledger.data.length > 0;
};

// The counter lives on each device, so skip numbers another device already used.
const freeJournalId = async (first) => {
  let id = first;
  for (let i = 0; i < 50; i += 1) {
    if (!(await referenceExists(id))) return id;
    id = generateJournalId();
  }
  throw new Error("Could not find a free journal number. Enter a Reference and try again.");
};

// The ledger is the source of truth, so read back what was actually stored for
// each member line. Returns a warning, or "" when everything is there.
const checkLedger = async (reference, sent) => {
  const { data, error } = await supabase.from("general_ledger").select("*").eq("journal_no", reference);
  if (error) return "The ledger could not be read back to check it.";
  const missing = sent.filter((l) => l.member_no).filter((l) => !data.some((r) =>
    r.member_no === l.member_no &&
    Number(l.debit ? r.debit_account_id : r.credit_account_id) === l.account_id &&
    Math.abs(Number(r.amount) - (l.debit || l.credit)) < 0.005));
  if (!missing.length) return "";
  const stored = data.map((r) =>
    `[member ${r.member_no || "none"}, Dr ${r.debit_account_id || "none"}, Cr ${r.credit_account_id || "none"}, ` +
    `account ${r.account_id || "none"}, ${money(r.amount)}]`).join(" ");
  return `The ledger did not store the member line as entered. Stored rows: ${stored || "none"}`;
};

// Each ledger row can carry a debit account, a credit account, or both.
const ledgerLines = (rows) =>
  rows.flatMap((row) => {
    const amount = Number(row.amount || 0);
    const base = { member_no: row.member_no || null, description: row.description };
    const out = [];
    if (row.debit_account_id != null) out.push({ ...base, account_id: row.debit_account_id, debit: amount, credit: 0 });
    if (row.credit_account_id != null) out.push({ ...base, account_id: row.credit_account_id, debit: 0, credit: amount });
    return out;
  });

function MemberSelect({ members, loading, value, onChange, placeholder, label, id }) {
  return (
    <select id={id} className="je-input" aria-label={label} value={value} onChange={(e) => onChange(e.target.value)}>
      <option value="">{loading ? "Loading members…" : placeholder}</option>
      {members.map((m) => (
        <option key={m.member_no} value={m.member_no}>
          {m.member_no} · {m.name}
        </option>
      ))}
    </select>
  );
}

function Field({ label, required, className = "", children }) {
  return (
    <label className={`je-field ${className}`}>
      <span className="je-label">
        {label}
        {required && <span className="je-required" aria-hidden="true"> *</span>}
      </span>
      {children}
    </label>
  );
}

const Badge = ({ status }) => (
  <span className={`je-badge je-badge-${String(status).toLowerCase()}`}>{prettyText(status)}</span>
);

export default function JournalEntry() {
  const [tab, setTab] = useState("entry");
  const [notice, setNotice] = useState(null); // { type: "ok" | "error" | "warn", text, journal }
  const [busy, setBusy] = useState("");
  const busyRef = useRef(false); // blocks double taps before React re-renders

  const [header, setHeader] = useState(emptyHeader);
  const [lines, setLines] = useState(() => [createLine(), createLine()]);
  const [showNotes, setShowNotes] = useState(false);
  const [openNarration, setOpenNarration] = useState({});
  const [openMember, setOpenMember] = useState({});
  const [savedDraft, setSavedDraft] = useState(readDraft);

  const [accounts, setAccounts] = useState([]);
  const [members, setMembers] = useState([]);
  const [loadingLists, setLoadingLists] = useState(true);
  const [listError, setListError] = useState("");

  const [transfer, setTransfer] = useState(emptyTransfer);

  const [history, setHistory] = useState([]);
  const [loadingHistory, setLoadingHistory] = useState(true);
  const [historyError, setHistoryError] = useState("");
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState("all");
  const [period, setPeriod] = useState("all");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState(null);
  const detailRef = useRef(null);

  /* ---------------- loading ---------------- */

  const loadLists = async () => {
    setLoadingLists(true);
    setListError("");
    const [coa, mem] = await Promise.all([
      supabase.from("chart_of_accounts").select("*").order("account_code"),
      supabase.from("members").select("member_no, name").order("name", { ascending: true }),
    ]);
    if (coa.error || mem.error) {
      console.error(coa.error || mem.error);
      setListError("Could not load accounts or members.");
    } else if (!coa.data.length) {
      setListError("No accounts found. Check the Chart of Accounts and your permissions.");
    }
    setAccounts(
      (coa.data || [])
        .slice()
        .sort((a, b) => String(a.account_code).localeCompare(String(b.account_code), undefined, { numeric: true }))
    );
    setMembers(mem.data || []);
    setLoadingLists(false);
  };

  const loadHistory = async () => {
    setLoadingHistory(true);
    setHistoryError("");
    try {
      // Read in pages: one request returns at most 1000 rows.
      const rows = [];
      for (;;) {
        const { data, error } = await supabase
          .from("general_ledger")
          .select("*")
          .not("journal_no", "is", null)
          .order("created_at", { ascending: false })
          .range(rows.length, rows.length + 999);
        if (error) throw error;
        if (!data.length) break;
        rows.push(...data);
      }

      const grouped = new Map();
      for (const row of rows) {
        if (!grouped.has(row.journal_no)) {
          grouped.set(row.journal_no, {
            journal_id: row.journal_no,
            posting_date: row.date,
            type: row.type,
            purpose: row.description,
            reference_no: row.reference_no,
            status: row.reversed ? "REVERSED" : row.status || "PENDING",
            rows: [],
          });
        }
        grouped.get(row.journal_no).rows.push(row);
      }

      setHistory(
        [...grouped.values()].map((journal) => {
          const journalLines = ledgerLines(journal.rows);
          const debit = journalLines.reduce((s, l) => s + l.debit, 0);
          const credit = journalLines.reduce((s, l) => s + l.credit, 0);
          return { ...journal, lines: journalLines, amount: round2(Math.max(debit, credit)) };
        })
      );
    } catch (error) {
      console.error("Failed to load journal history", error);
      setHistoryError(`Could not load history: ${error.message || error}`);
    } finally {
      setLoadingHistory(false);
    }
  };

  useEffect(() => {
    loadLists();
    loadHistory();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const accountLabel = (id) => {
    const acc = accounts.find((a) => String(a.id) === String(id));
    return acc ? `${acc.account_code} · ${acc.name}` : `Account ${id}`;
  };
  const memberName = (no) => members.find((m) => m.member_no === no)?.name || no;

  /* ---------------- shared helpers ---------------- */

  const fail = (text) => setNotice({ type: "error", text });

  const runOnce = async (name, task) => {
    if (busyRef.current) return;
    busyRef.current = true;
    setBusy(name);
    setNotice(null);
    try {
      await task();
    } finally {
      busyRef.current = false;
      setBusy("");
    }
  };

  const switchTab = (next) => {
    setTab(next);
    setNotice(null);
  };

  /* ---------------- new entry ---------------- */

  const debitTotal = round2(lines.reduce((s, l) => s + Number(l.debit_amount || 0), 0));
  const creditTotal = round2(lines.reduce((s, l) => s + Number(l.credit_amount || 0), 0));
  const difference = round2(debitTotal - creditTotal);
  const hasAmounts = debitTotal > 0 || creditTotal > 0;
  const hasContent =
    header.purpose || header.reference_no || header.description ||
    lines.some((l) => l.account_id || l.debit_amount || l.credit_amount || l.member_no || l.narration);

  const updateHeader = (field, value) => setHeader((prev) => ({ ...prev, [field]: value }));

  // A line is a debit or a credit, never both.
  const updateLine = (id, field, value) =>
    setLines((prev) =>
      prev.map((line) => {
        if (line.id !== id) return line;
        const next = { ...line, [field]: value };
        if (field === "debit_amount" && value) next.credit_amount = "";
        if (field === "credit_amount" && value) next.debit_amount = "";
        return next;
      })
    );

  const accountId = (code) => String(accounts.find((a) => String(a.account_code) === code)?.id ?? "");
  const codeOf = (id) => String(accounts.find((a) => String(a.id) === String(id))?.account_code ?? "");

  const fillInterestCharge = () => {
    const debitAcc = accountId(INTEREST_RECEIVABLE);
    const creditAcc = accountId(INTEREST_INCOME);
    if (!debitAcc || !creditAcc) {
      return fail(`Add accounts ${INTEREST_RECEIVABLE} and ${INTEREST_INCOME} to the Chart of Accounts first.`);
    }
    if (lines.some((l) => l.account_id || l.debit_amount || l.credit_amount || l.member_no) &&
        !window.confirm("Replace the lines with an interest charge?")) return;
    setLines([createLine({ account_id: debitAcc }), createLine({ account_id: creditAcc })]);
    setHeader((prev) => ({
      ...prev,
      transaction_type: "Interest Accrual",
      purpose: prev.purpose || "Loan interest charge",
    }));
    setNotice({ type: "ok", text: `Choose the member on the ${INTEREST_RECEIVABLE} line and enter the amount on both lines.` });
  };

  const addLine = () => setLines((prev) => [...prev, createLine()]);

  const copyLine = (id) =>
    setLines((prev) => {
      const index = prev.findIndex((l) => l.id === id);
      const next = [...prev];
      next.splice(index + 1, 0, { ...prev[index], id: crypto.randomUUID() });
      return next;
    });

  const removeLine = (id) => {
    if (lines.length <= 2) return fail("A journal needs at least two lines.");
    setLines((prev) => prev.filter((l) => l.id !== id));
  };

  const resetEntry = () => {
    setHeader(emptyHeader());
    setLines([createLine(), createLine()]);
    setShowNotes(false);
    setOpenNarration({});
    setOpenMember({});
  };

  const clearEntry = () => {
    if (hasContent && !window.confirm("Clear everything on this entry?")) return;
    resetEntry();
    setNotice(null);
  };

  const saveDraft = () => {
    if (savedDraft && savedDraft.header.journal_id !== header.journal_id &&
        !window.confirm("Replace the draft you saved earlier?")) return;
    const draft = { header, lines, saved_at: new Date().toISOString() };
    if (!storageSet(draftKey(), JSON.stringify(draft))) {
      return fail("This browser would not save the draft.");
    }
    setSavedDraft(draft);
    setNotice({ type: "ok", text: "Draft saved on this device. It is not in the ledger yet." });
  };

  const openDraft = () => {
    if (hasContent && !window.confirm("Replace what is on screen with the saved draft?")) return;
    setHeader(savedDraft.header);
    setLines(savedDraft.lines);
    setShowNotes(Boolean(savedDraft.header.description));
    setNotice(null);
  };

  const discardDraft = () => {
    if (!window.confirm("Delete the saved draft?")) return;
    storageSet(draftKey(), null);
    setSavedDraft(null);
  };

  const validate = () => {
    if (!header.posting_date) return "Enter the date.";
    if (!header.purpose.trim()) return "Enter the purpose.";
    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i];
      if (!line.account_id) return `Line ${i + 1}: choose an account.`;
      const debit = Number(line.debit_amount || 0);
      const credit = Number(line.credit_amount || 0);
      if (debit < 0 || credit < 0) return `Line ${i + 1}: amounts cannot be negative.`;
      if (debit <= 0 && credit <= 0) return `Line ${i + 1}: enter a debit or a credit.`;
    }
    const charges = lines.filter(
      (l) => codeOf(l.account_id) === INTEREST_RECEIVABLE && Number(l.debit_amount) > 0
    );
    if (charges.some((l) => !l.member_no)) {
      return `Choose the member on the ${INTEREST_RECEIVABLE} line, so the charge reaches their statement.`;
    }
    if (charges.length && lines.some((l) => codeOf(l.account_id) === INTEREST_INCOME && l.member_no)) {
      return `Remove the member from the ${INTEREST_INCOME} income line. It belongs on the ${INTEREST_RECEIVABLE} line only.`;
    }
    // Stop an interest charge being posted the wrong way round or to the wrong account.
    if (/interest.*charge|charge.*interest/i.test(header.purpose) && !/revers|waiv|paid|payment/i.test(header.purpose)) {
      const debits = lines.filter((l) => Number(l.debit_amount) > 0).map((l) => codeOf(l.account_id));
      const credits = lines.filter((l) => Number(l.credit_amount) > 0).map((l) => codeOf(l.account_id));
      if (debits.some((c) => c !== INTEREST_RECEIVABLE) || credits.some((c) => c !== INTEREST_INCOME)) {
        return `An interest charge must debit ${INTEREST_RECEIVABLE} and credit ${INTEREST_INCOME}. Use "Fill interest charge".`;
      }
    }
    if (!debitTotal || !creditTotal) return "A journal needs a debit line and a credit line.";
    if (difference !== 0) return `Not balanced. Difference: ${money(Math.abs(difference))}.`;
    return "";
  };

  const postEntry = () => {
    const problem = validate();
    if (problem) return fail(problem);

    return runOnce("post", async () => {
      try {
        const typed = header.reference_no.trim();
        if (typed && (await referenceExists(typed))) {
          fail(`Reference "${typed}" is already used. Use a different one, or leave it empty.`);
          return;
        }
        const reference = typed || (await freeJournalId(header.journal_id));

        const sent = lines.map((line) => ({
          account_id: Number(line.account_id),
          debit: Number(line.debit_amount || 0),
          credit: Number(line.credit_amount || 0),
          member_no: line.member_no || null,
          description: line.narration || header.purpose.trim(),
        }));
        await postJournalToEngine({
          reference,
          description: header.purpose.trim(),
          date: header.posting_date,
          lines: sent,
        });

        if (savedDraft?.header.journal_id === header.journal_id) {
          storageSet(draftKey(), null);
          setSavedDraft(null);
        }
        resetEntry();
        await loadHistory();
        const warning = await checkLedger(reference, sent);
        setNotice(warning
          ? { type: "warn", text: `Posted ${reference}, but check it. ${warning}`, journal: reference }
          : { type: "ok", text: `Posted ${reference} to the ledger.`, journal: reference });
      } catch (error) {
        console.error("Failed to post journal", error);
        fail(`Not posted: ${error.message || error}. Check History before trying again.`);
      }
    });
  };

  /* ---------------- member transfer ---------------- */

  const updateTransfer = (field, value) => setTransfer((prev) => ({ ...prev, [field]: value }));
  const transferAccount = TRANSFER_TYPE_ACCOUNTS[transfer.transfer_type];
  const amount = round2(transfer.amount || 0);
  const sameMember = transfer.from_member_no && transfer.from_member_no === transfer.to_member_no;

  // The From member's line is debited and the To member's is credited. On a loan
  // account (an asset) that moves the balances the opposite way to savings.
  const isLoan = transfer.transfer_type === "Loan";
  const balanceName = { Savings: "savings", "Share Capital": "share capital", Loan: "loan balance", Other: "suspense balance" }[transfer.transfer_type];

  const postTransfer = () => {
    const { from_member_no, to_member_no, purpose, narration } = transfer;
    if (!from_member_no || !to_member_no) return fail("Choose both members.");
    if (from_member_no === to_member_no) return fail("Choose two different members.");
    if (!(amount > 0)) return fail("Enter an amount above zero.");
    if (!purpose.trim()) return fail("Enter the purpose.");

    const question =
      `Post this transfer of ${money(amount)}?\n\n` +
      `${memberName(from_member_no)}: ${balanceName} ${isLoan ? "UP" : "DOWN"}\n` +
      `${memberName(to_member_no)}: ${balanceName} ${isLoan ? "DOWN" : "UP"}`;
    if (!window.confirm(question)) return undefined;

    return runOnce("transfer", async () => {
      try {
        const reference = await freeJournalId(generateJournalId());
        const line = (member_no, debit, credit, fallback) => ({
          account_id: Number(transferAccount),
          debit,
          credit,
          member_no,
          description: narration || fallback,
        });
        await postJournalToEngine({
          reference,
          description: purpose.trim(),
          date: todayDate(),
          lines: [
            line(to_member_no, 0, amount, `Transfer in from ${from_member_no}`),
            line(from_member_no, amount, 0, `Transfer out to ${to_member_no}`),
          ],
        });
        setTransfer(emptyTransfer());
        await loadHistory();
        setNotice({ type: "ok", text: `Transfer posted as ${reference}.`, journal: reference });
      } catch (error) {
        console.error("Failed to post transfer", error);
        fail(`Transfer not posted: ${error.message || error}. Check History before trying again.`);
      }
    });
  };

  /* ---------------- history ---------------- */

  const filtered = useMemo(() => {
    const needle = search.trim().toLowerCase();
    const today = todayDate();
    const prefix = period === "month" ? today.slice(0, 7) : period === "year" ? today.slice(0, 4) : "";
    return history.filter(
      (j) =>
        (statusFilter === "all" || String(j.status).toLowerCase() === statusFilter) &&
        String(j.posting_date || "").startsWith(prefix) &&
        `${j.journal_id} ${j.purpose || ""} ${j.type || ""} ${j.reference_no || ""}`.toLowerCase().includes(needle)
    );
  }, [history, search, statusFilter, period]);

  const statuses = useMemo(
    () => [...new Set(history.map((j) => String(j.status).toLowerCase()))],
    [history]
  );
  const pageCount = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const currentPage = Math.min(page, pageCount);
  const visible = filtered.slice((currentPage - 1) * PAGE_SIZE, currentPage * PAGE_SIZE);
  const selected = history.find((j) => j.journal_id === selectedId);

  useEffect(() => {
    if (selectedId) detailRef.current?.scrollIntoView({ block: "nearest", behavior: "smooth" });
  }, [selectedId]);

  const viewJournal = (id) => {
    setSearch(id);
    setStatusFilter("all");
    setPeriod("all");
    setPage(1);
    setSelectedId(id);
    switchTab("history");
  };

  const copyAsNew = (journal) => {
    if (hasContent && !window.confirm("Replace what is on the New entry tab?")) return;
    resetEntry();
    setHeader((prev) => ({ ...prev, purpose: journal.purpose || "" }));
    const copied = journal.lines.map((l) =>
      createLine({
        account_id: String(l.account_id),
        member_no: l.member_no || "",
        debit_amount: l.debit ? String(l.debit) : "",
        credit_amount: l.credit ? String(l.credit) : "",
      })
    );
    while (copied.length < 2) copied.push(createLine());
    setLines(copied);
    switchTab("entry");
  };

  // A reversal is its own posted journal with debit and credit swapped.
  const reverseJournal = (journal) => {
    if (!window.confirm(`Reverse ${journal.journal_id} (${money(journal.amount)})? This posts an offsetting entry.`)) return;

    runOnce("reverse", async () => {
      let posted = "";
      try {
        const original = await supabase
          .from("journal_entries")
          .select("id, reversed")
          .eq("reference", journal.journal_id)
          .maybeSingle();
        if (original.error) throw original.error;
        if (!original.data) {
          fail("This older entry was not posted through the journal engine, so it cannot be reversed here.");
          return;
        }

        const earlier = await supabase
          .from("journal_entries")
          .select("reference")
          .eq("reversal_of", original.data.id)
          .limit(1);
        if (earlier.error) throw earlier.error;
        // Also catches a reversal that posted but could not be linked or marked.
        const named = await supabase
          .from("journal_entries")
          .select("reference")
          .like("description", `Reversal of ${journal.journal_id}:%`)
          .limit(1);
        if (named.error) throw named.error;
        if (original.data.reversed || earlier.data.length || named.data.length) {
          fail("This journal has already been reversed.");
          return;
        }

        const debit = round2(journal.lines.reduce((s, l) => s + l.debit, 0));
        const credit = round2(journal.lines.reduce((s, l) => s + l.credit, 0));
        if (!debit || debit !== credit) {
          fail("The ledger rows for this journal do not balance, so it cannot be reversed here.");
          return;
        }

        const reversalId = await freeJournalId(generateJournalId());
        const result = await postJournalToEngine({
          reference: reversalId,
          description: `Reversal of ${journal.journal_id}: ${journal.purpose || ""}`,
          date: todayDate(),
          lines: journal.lines.map((l) => ({
            account_id: Number(l.account_id),
            debit: l.credit,
            credit: l.debit,
            member_no: l.member_no,
            description: `Reversal of ${journal.journal_id}`,
          })),
        });
        posted = reversalId;

        if (result?.journal_entry_id) {
          const link = await supabase
            .from("journal_entries")
            .update({ reversal_of: original.data.id })
            .eq("id", result.journal_entry_id);
          if (link.error) throw link.error;
        }
        const mark = await supabase.from("journal_entries").update({ reversed: true }).eq("id", original.data.id);
        if (mark.error) throw mark.error;

        // Other screens still read these flags straight from general_ledger.
        const flags = await supabase
          .from("general_ledger")
          .update({ reversed: true, reversal_reference: reversalId, status: "REVERSED" })
          .eq("journal_no", journal.journal_id);
        if (flags.error) throw flags.error;

        await loadHistory();
        setNotice({ type: "ok", text: `Reversed. The reversal entry is ${reversalId}.` });
      } catch (error) {
        console.error("Failed to reverse journal", error);
        if (posted) {
          await loadHistory();
          setNotice({
            type: "warn",
            text: `Reversal ${posted} WAS posted, but the original could not be marked as reversed (${error.message || error}). Do not reverse it again. Ask your system administrator to mark it.`,
          });
        } else {
          fail(`Not reversed: ${error.message || error}`);
        }
      }
    });
  };

  /* ---------------- screen ---------------- */

  const balanceState = !hasAmounts ? "idle" : difference === 0 ? "ok" : "warn";

  return (
    <div className="je">
      <div className="je-top">
        <div className="je-tabs" role="tablist">
          {[
            ["entry", "New entry"],
            ["transfer", "Member transfer"],
            ["history", "History"],
          ].map(([key, text]) => (
            <button key={key} type="button" role="tab" aria-selected={tab === key}
              className={tab === key ? "je-tab je-on" : "je-tab"} onClick={() => switchTab(key)}>
              {text}
              {key === "history" && !loadingHistory && <span className="je-count"> · {history.length}</span>}
            </button>
          ))}
        </div>
        {tab === "entry" && (
          <div className="je-id">
            No. <strong>{header.journal_id}</strong> <Badge status="draft" />
          </div>
        )}
        {tab === "history" && (
          <button type="button" className="je-btn" onClick={loadHistory} disabled={loadingHistory}>
            {loadingHistory ? "Refreshing…" : "Refresh"}
          </button>
        )}
      </div>

      {notice && (
        <div className={`je-notice je-notice-${notice.type}`} role={notice.type === "ok" ? "status" : "alert"}>
          <span>{notice.text}</span>
          {notice.journal && (
            <button type="button" className="je-link" onClick={() => viewJournal(notice.journal)}>View</button>
          )}
          <button type="button" className="je-icon" aria-label="Dismiss message" onClick={() => setNotice(null)}>✕</button>
        </div>
      )}

      {listError && (
        <div className="je-notice je-notice-error" role="alert">
          <span>{listError}</span>
          <button type="button" className="je-link" onClick={loadLists}>Try again</button>
        </div>
      )}

      {tab === "entry" && (
        <>
          {savedDraft && savedDraft.header.journal_id !== header.journal_id && (
            <div className="je-notice je-notice-warn">
              <span>You have a saved draft: {savedDraft.header.purpose || savedDraft.header.journal_id}</span>
              <button type="button" className="je-link" onClick={openDraft}>Open</button>
              <button type="button" className="je-link" onClick={discardDraft}>Delete</button>
            </div>
          )}

          <fieldset className="je-fieldset" disabled={busy === "post"}>
            <section className="je-card je-pad">
              <div className="je-head-grid">
                <Field label="Date" required>
                  <input className="je-input" type="date" value={header.posting_date}
                    onChange={(e) => updateHeader("posting_date", e.target.value)} />
                </Field>
                <Field label="Type">
                  <select className="je-input" value={header.transaction_type}
                    onChange={(e) => updateHeader("transaction_type", e.target.value)}>
                    {TRANSACTION_TYPES.map((t) => <option key={t}>{t}</option>)}
                  </select>
                </Field>
                <Field label="Reference">
                  <input className="je-input" placeholder="Optional" value={header.reference_no}
                    onChange={(e) => updateHeader("reference_no", e.target.value)} />
                </Field>
                <Field label="Purpose" required className="je-purpose">
                  <input className="je-input" placeholder="e.g. Bank charges for December" value={header.purpose}
                    onChange={(e) => updateHeader("purpose", e.target.value)} />
                </Field>
              </div>
              {showNotes ? (
                <Field label="Notes (kept with your draft only, not saved to the ledger)" className="je-notes">
                  <textarea className="je-input" rows="2" value={header.description}
                    onChange={(e) => updateHeader("description", e.target.value)} />
                </Field>
              ) : (
                <button type="button" className="je-link je-add-notes" onClick={() => setShowNotes(true)}>+ Add notes</button>
              )}
            </section>

            <section className="je-card">
              <div className="je-card-title">
                <h3>Lines</h3>
                <button type="button" className="je-link" onClick={fillInterestCharge} disabled={loadingLists}>
                  Fill interest charge
                </button>
              </div>
              <div className="je-line je-line-head" aria-hidden="true">
                <span>#</span><span>Account</span><span>Member (optional)</span>
                <span className="je-right">Debit</span><span className="je-right">Credit</span><span />
              </div>

              {lines.map((line, i) => (
                <div className="je-line" key={line.id}>
                  <span className="je-num"><span className="je-num-word">Line </span>{i + 1}</span>
                  <select className="je-input je-account" aria-label={`Line ${i + 1} account`} value={line.account_id}
                    onChange={(e) => updateLine(line.id, "account_id", e.target.value)}>
                    <option value="">{loadingLists ? "Loading accounts…" : "Select account"}</option>
                    {accounts
                      .filter((a) => a.is_active !== false || String(a.id) === line.account_id)
                      .map((a) => <option key={a.id} value={String(a.id)}>{a.account_code} · {a.name}</option>)}
                  </select>
                  <div className={line.member_no || openMember[line.id] ? "je-member" : "je-member je-closed"}>
                    <MemberSelect members={members} loading={loadingLists} value={line.member_no}
                      label={`Line ${i + 1} member`} placeholder="No member"
                      onChange={(v) => updateLine(line.id, "member_no", v)} />
                  </div>
                  {["debit_amount", "credit_amount"].map((field) => {
                    const word = field === "debit_amount" ? "Debit" : "Credit";
                    return (
                      <label key={field} className={`je-amount je-${word.toLowerCase()}`}>
                        <span className="je-label">{word}</span>
                        <input className="je-input" aria-label={`Line ${i + 1} ${word.toLowerCase()}`} type="number"
                          inputMode="decimal" min="0" step="0.01" placeholder="0.00" value={line[field]}
                          onChange={(e) => updateLine(line.id, field, e.target.value)} />
                      </label>
                    );
                  })}
                  <div className="je-tools">
                    <button type="button" className="je-icon" title="Narration" aria-label={`Line ${i + 1} narration`}
                      onClick={() => setOpenNarration((p) => ({ ...p, [line.id]: !p[line.id] }))}>✎</button>
                    <button type="button" className="je-icon" title="Copy line" aria-label={`Copy line ${i + 1}`}
                      onClick={() => copyLine(line.id)}>⧉</button>
                    <button type="button" className="je-icon" title="Remove line" aria-label={`Remove line ${i + 1}`}
                      onClick={() => removeLine(line.id)}>✕</button>
                  </div>
                  {!line.member_no && !openMember[line.id] && (
                    <button type="button" className="je-link je-add-member"
                      onClick={() => setOpenMember((p) => ({ ...p, [line.id]: true }))}>+ Member</button>
                  )}
                  {(openNarration[line.id] || line.narration) && (
                    <input className="je-input je-narration" aria-label={`Line ${i + 1} narration text`}
                      placeholder="Narration (defaults to Purpose)" value={line.narration}
                      onChange={(e) => updateLine(line.id, "narration", e.target.value)} />
                  )}
                </div>
              ))}

              <div className="je-card-foot">
                <button type="button" className="je-link" onClick={addLine}>+ Add line</button>
              </div>
            </section>
          </fieldset>

          <div className="je-bar">
            <div className="je-totals">
              <div><small>Total debit</small><strong>{money(debitTotal)}</strong></div>
              <div><small>Total credit</small><strong>{money(creditTotal)}</strong></div>
              <span className={`je-balance je-balance-${balanceState}`} role="status">
                {balanceState === "idle" ? "Enter amounts"
                  : balanceState === "ok" ? "✓ Balanced"
                  : `Out by ${money(Math.abs(difference))}`}
              </span>
            </div>
            <div className="je-actions">
              <button type="button" className="je-btn je-plain" onClick={clearEntry} disabled={Boolean(busy)}>Clear</button>
              <button type="button" className="je-btn" onClick={saveDraft} disabled={Boolean(busy)}>Save draft</button>
              <button type="button" className="je-btn je-primary" onClick={postEntry} disabled={Boolean(busy)}>
                {busy === "post" ? "Posting…" : "Post to ledger"}
              </button>
            </div>
          </div>
        </>
      )}

      {tab === "transfer" && (
        <section className="je-card je-pad je-transfer">
          <fieldset className="je-fieldset je-transfer-grid" disabled={busy === "transfer"}>
            <Field label="Balance type" className="je-wide">
              <select className="je-input" value={transfer.transfer_type}
                onChange={(e) => updateTransfer("transfer_type", e.target.value)}>
                {Object.keys(TRANSFER_TYPE_ACCOUNTS).map((t) => <option key={t}>{t}</option>)}
              </select>
              <small className="je-hint">Posts on {accountLabel(transferAccount)}</small>
            </Field>
            {[["from_member_no", "From member"], ["to_member_no", "To member"]].map(([field, text]) => (
              <Field key={field} label={text} required>
                <MemberSelect members={members} loading={loadingLists} value={transfer[field]}
                  placeholder="Select member" onChange={(v) => updateTransfer(field, v)} />
              </Field>
            ))}
            <Field label="Amount (KES)" required>
              <input className="je-input je-right" type="number" inputMode="decimal" min="0" step="0.01"
                placeholder="0.00" value={transfer.amount} onChange={(e) => updateTransfer("amount", e.target.value)} />
            </Field>
            <Field label="Purpose" required>
              <input className="je-input" placeholder="Reason for transfer" value={transfer.purpose}
                onChange={(e) => updateTransfer("purpose", e.target.value)} />
            </Field>
            <Field label="Narration (optional)" className="je-wide">
              <input className="je-input" value={transfer.narration}
                onChange={(e) => updateTransfer("narration", e.target.value)} />
            </Field>
          </fieldset>

          {sameMember && <p className="je-preview">Choose two different members.</p>}
          {!sameMember && transfer.from_member_no && transfer.to_member_no && amount > 0 && (
            <p className="je-preview">
              <strong>{memberName(transfer.from_member_no)}</strong>: {balanceName} {isLoan ? "up" : "down"} by {money(amount)}
              <br />
              <strong>{memberName(transfer.to_member_no)}</strong>: {balanceName} {isLoan ? "down" : "up"} by {money(amount)}
            </p>
          )}

          <button type="button" className="je-btn je-primary je-transfer-post" onClick={postTransfer} disabled={Boolean(busy)}>
            {busy === "transfer" ? "Posting…" : "Review and post transfer"}
          </button>
        </section>
      )}

      {tab === "history" && (
        <div className={selected ? "je-history je-split" : "je-history"}>
          <section className="je-card je-list">
            <div className="je-filters">
              <input className="je-input je-search" type="search" aria-label="Search journals"
                placeholder="Search number, purpose, reference" value={search}
                onChange={(e) => { setSearch(e.target.value); setPage(1); }} />
              <select className="je-input" aria-label="Status" value={statusFilter}
                onChange={(e) => { setStatusFilter(e.target.value); setPage(1); }}>
                <option value="all">All statuses</option>
                {statuses.map((s) => <option key={s} value={s}>{prettyText(s)}</option>)}
              </select>
              <select className="je-input" aria-label="Period" value={period}
                onChange={(e) => { setPeriod(e.target.value); setPage(1); }}>
                <option value="all">All time</option>
                <option value="year">This year</option>
                <option value="month">This month</option>
              </select>
            </div>

            {historyError && <p className="je-empty" role="alert">{historyError}</p>}
            {!historyError && !visible.length && (
              <p className="je-empty">
                {loadingHistory ? "Loading journals…" : history.length ? "No journals match." : "No journals yet."}
              </p>
            )}

            {visible.map((j) => (
              <button type="button" key={j.journal_id}
                className={j.journal_id === selectedId ? "je-row je-on" : "je-row"}
                onClick={() => setSelectedId(j.journal_id)}>
                <span className="je-row-date">{shortDate(j.posting_date)}</span>
                <span className="je-row-main">
                  <strong>{j.purpose || "—"}</strong>
                  <small>{j.journal_id}</small>
                </span>
                <span className="je-row-amount">{money(j.amount)}</span>
                <span className="je-row-status"><Badge status={j.status} /></span>
              </button>
            ))}

            <div className="je-card-foot je-pager">
              <span>
                {filtered.length
                  ? `${(currentPage - 1) * PAGE_SIZE + 1}–${Math.min(currentPage * PAGE_SIZE, filtered.length)} of ${filtered.length}`
                  : "0 journals"}
              </span>
              <span>
                <button type="button" className="je-link" disabled={currentPage === 1} onClick={() => setPage(currentPage - 1)}>‹ Previous</button>
                <button type="button" className="je-link" disabled={currentPage === pageCount} onClick={() => setPage(currentPage + 1)}>Next ›</button>
              </span>
            </div>
          </section>

          {selected && (
            <aside className="je-card je-pad je-detail" ref={detailRef}>
              <div className="je-detail-head">
                <h3>{selected.journal_id}</h3>
                <Badge status={selected.status} />
                <button type="button" className="je-icon" aria-label="Close details" onClick={() => setSelectedId(null)}>✕</button>
              </div>
              <p className="je-hint">{shortDate(selected.posting_date)} · {prettyText(selected.type)}</p>
              <p><strong>{selected.purpose || "—"}</strong></p>
              {selected.reference_no && selected.reference_no !== selected.journal_id && (
                <p className="je-hint">Reference: {selected.reference_no}</p>
              )}
              <h4>Lines</h4>
              {selected.lines.map((l, i) => (
                <div className="je-kv" key={i}>
                  <span>
                    {accountLabel(l.account_id)}
                    {l.member_no && <small>{memberName(l.member_no)}</small>}
                  </span>
                  <strong>{l.debit ? `Dr ${money(l.debit)}` : `Cr ${money(l.credit)}`}</strong>
                </div>
              ))}
              <div className="je-detail-actions">
                <button type="button" className="je-btn" onClick={() => copyAsNew(selected)} disabled={Boolean(busy)}>Copy as new</button>
                <button type="button" className="je-btn je-danger" onClick={() => reverseJournal(selected)}
                  disabled={Boolean(busy) || String(selected.status).toUpperCase() === "REVERSED"}>
                  {busy === "reverse" ? "Reversing…" : "Reverse journal"}
                </button>
              </div>
            </aside>
          )}
        </div>
      )}
    </div>
  );
}
