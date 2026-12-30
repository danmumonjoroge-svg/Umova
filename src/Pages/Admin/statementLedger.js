// How a member's statement is built from general_ledger.
// Used by MemberStatements.js AND WhatsAppCenter.js, so both always show the same figures.
import { supabase } from "../../supabaseClient";
import { accountSides, interestSide, dropIncomeContra, LOAN_SIDE } from "./interestSide";

// Account codes used by the statement.
export const ACC = { SAVINGS: 1018, SHARES: 1012, LOANS: 1011, SAV_INT: 1006 };

const PAGE = 1000;   // Supabase caps a response at 1000 rows → always page.
const CHUNK = 150;   // journal numbers per .in() request (keeps URL short).

// Read every row of a query, 1000 at a time.
async function fetchAll(build) {
  const rows = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build().range(from, from + PAGE - 1);
    if (error) throw error;
    rows.push(...(data || []));
    if (!data || data.length < PAGE) break;
  }
  return rows;
}

// cod is the real primary key. `id` is NOT unique (older rows store account ids in it), so never key on it.
export const rowKey = (t) => t.cod ?? `${t.journal_no}|${t.line_no}|${t.date}|${t.amount}`;
export const refOf = (t) => t.reference_no || t.journal_no || t.reference || "";

// Debit/credit shown from the member's point of view on each row.
// loanEffect: change to what the member owes. interestCharged: interest added (or taken back).
function classify(t) {
  const dr = t.debit_account_id || 0;
  const cr = t.credit_account_id || 0;
  const amt = Number(t.amount) || 0;
  const interest = interestSide(dr, cr, amt, t.description);
  if (interest) return interest;

  let label = "Other", memberDr = 0, memberCr = 0;
  const loanEffect = (LOAN_SIDE.has(dr) ? amt : 0) - (LOAN_SIDE.has(cr) ? amt : 0);
  if (dr === ACC.SAVINGS || cr === ACC.SAVINGS) { label = "Savings"; if (dr === ACC.SAVINGS) memberDr = amt; else memberCr = amt; }
  else if (dr === ACC.SHARES || cr === ACC.SHARES) { label = "Shares"; if (dr === ACC.SHARES) memberDr = amt; else memberCr = amt; }
  else if (LOAN_SIDE.has(dr) || LOAN_SIDE.has(cr)) { label = "Loan"; if (LOAN_SIDE.has(dr)) memberDr = amt; else memberCr = amt; }
  else if (cr === ACC.SAV_INT || dr === ACC.SAV_INT) { label = "Savings interest"; memberCr = cr === ACC.SAV_INT ? amt : 0; memberDr = dr === ACC.SAV_INT ? amt : 0; }
  return { label, memberDr, memberCr, loanEffect, interestCharged: 0 };
}

export async function loadStatementLedger(no, { fromDate = "", toDate = "", loanId = "all" } = {}) {
  const { data: chart } = await supabase.from("chart_of_accounts").select("id, account_code");
  const codes = Object.fromEntries((chart || []).map((a) => [a.id, a.account_code]));

  const dateFilter = (q) => {
    if (fromDate) q = q.gte("date", fromDate);
    if (toDate) q = q.lte("date", toDate);
    if (loanId !== "all") q = q.eq("loan_id", loanId);
    return q;
  };

  // 1) rows stamped with the member number
  const direct = await fetchAll(() =>
    dateFilter(supabase.from("general_ledger").select("*").eq("member_no", no))
      .order("date", { ascending: true })
  );

  // 2) rows that belong to the member's journals but were stored WITHOUT a
  //    member_no (older posting code). journal_lines is the source of truth.
  let linked = [];
  try {
    const jl = await fetchAll(() => supabase.from("journal_lines").select("journal_id").eq("member_no", no));
    const ids = [...new Set(jl.map((r) => r.journal_id).filter(Boolean))];
    const refs = [];
    for (let i = 0; i < ids.length; i += CHUNK) {
      const { data } = await supabase.from("journal_entries").select("reference").in("id", ids.slice(i, i + CHUNK));
      (data || []).forEach((r) => r.reference && refs.push(r.reference));
    }
    for (let i = 0; i < refs.length; i += CHUNK) {
      const part = refs.slice(i, i + CHUNK);
      const rows = await fetchAll(() =>
        dateFilter(supabase.from("general_ledger").select("*").in("journal_no", part).is("member_no", null))
          .order("date", { ascending: true })
      );
      linked.push(...rows);
    }
  } catch (e) {
    console.warn("Journal-linked lookup skipped:", e.message || e);
  }

  const seen = new Set();
  const merged = [...direct, ...linked].filter((t) => {
    const k = rowKey(t);
    if (seen.has(k)) return false;
    seen.add(k);
    return true;
  });
  const rows = dropIncomeContra(merged.map((t) => {
    const { dr, cr } = accountSides(t, codes);
    return { ...t, debit_account_id: dr || null, credit_account_id: cr || null };
  }));
  rows.sort((a, b) =>
    String(a.date || "").localeCompare(String(b.date || "")) ||
    String(a.created_at || "").localeCompare(String(b.created_at || "")) ||
    (Number(a.cod) || 0) - (Number(b.cod) || 0));


  return {
    rows: rows.map((t) => ({ ...t, amount: Number(t.amount || 0), ...classify(t) })),
    counts: { direct: direct.length, linked: linked.length, total: rows.length },
  };
}
