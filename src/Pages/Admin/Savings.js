// src/components/Dashboard/Savings.js

import React, { useEffect, useState, useMemo, useRef } from "react";
import { useOutletContext } from "react-router-dom";
import { supabase } from "../../supabaseClient";
import { Wallet, DownloadCloud } from "lucide-react";
import { PageHero, Card, SearchBar, StatementList, PageLoading, PageNotice, kes } from "./MemberUI";
import { saveText } from "../../utils/saveFile";

const SAVINGS_ACCOUNT = 1018;
const PAGE_SIZE = 1000;

// Interest posted by interest_post, or the reversal of such a posting.
const isInterestEntry = (tx) =>
  tx.transaction_type === "member_interest" || String(tx.reference_no || "").startsWith("REV-INT-");

// Quote every text value, and stop spreadsheets reading it as a formula.
const csvCell = (value) => {
  let text = String(value ?? "");
  if (typeof value !== "number" && /^[=+\-@]/.test(text)) text = `'${text}`;
  return `"${text.replace(/"/g, '""')}"`;
};

export default function Savings({ memberNo: propMemberNo }) {
  // Pull the reactive context data passed down from DashboardMain's <Outlet />
  const routerContext = useOutletContext() || {};
  
  const [memberNo, setMemberNo] = useState(null);
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(true);
  const [showStatement, setShowStatement] = useState(true);
  const [searchTerm, setSearchTerm] = useState("");
  const [loadError, setLoadError] = useState("");
  const latestRequest = useRef(0);

  // ==========================================
  // RESOLVE AUTHENTICATED IDENTITY PIPELINE
  // ==========================================
  useEffect(() => {
    // Priority 1: Direct component property injection
    // Priority 2: Shared App Router Context from Dashboard Shell
    // Priority 3: Legacy local storage key fallback strings
    const resolved = propMemberNo || routerContext.memberNo;
    
    if (resolved) {
      setMemberNo(resolved);
    } else {
      const stored = localStorage.getItem("member") || localStorage.getItem("user");
      if (stored) {
        try {
          const parsed = JSON.parse(stored);
          setMemberNo(parsed?.member_no || parsed?.memberNo || parsed?.profile?.member_no);
        } catch {
          setMemberNo(null);
        }
      }
    }
  }, [propMemberNo, routerContext.memberNo]);

  // ==========================================
  // CORE DB FETCHER & REAL-TIME RE-SYNC PIPELINE
  // ==========================================
  const loadSavingsLedger = async (targetMember) => {
    if (!targetMember) return;
    const request = ++latestRequest.current;
    try {
      // Read in pages: one request returns a limited number of rows.
      const all = [];
      for (;;) {
        const { data, error } = await supabase
          .from("general_ledger")
          .select("*")
          .eq("member_no", targetMember)
          .or(`debit_account_id.eq.${SAVINGS_ACCOUNT},credit_account_id.eq.${SAVINGS_ACCOUNT}`)
          .order("date", { ascending: true })
          .order("cod", { ascending: true })
          .range(all.length, all.length + PAGE_SIZE - 1);

        if (error) throw error;
        if (!data?.length) break;
        all.push(...data);
      }

      if (request !== latestRequest.current) return; // a newer load has started
      setRows(all);
      setLoadError("");
    } catch (err) {
      console.error("[SAVINGS_LEDGER_ERROR]:", err.message);
      if (request === latestRequest.current) setLoadError(err.message || "Unknown error");
    } finally {
      if (request === latestRequest.current) setLoading(false);
    }
  };

  useEffect(() => {
    if (!memberNo) return;

    // Clear the previous member's figures. Later realtime reloads stay silent.
    setRows([]);
    setLoadError("");
    setLoading(true);
    loadSavingsLedger(memberNo);

    // Initialize duplex real-time sync channel focused on this member's modifications
    const savingsChannel = supabase
      .channel(`realtime-savings-${memberNo}`)
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "general_ledger", filter: `member_no=eq.${memberNo}` },
        () => loadSavingsLedger(memberNo)
      )
      .subscribe();

    return () => {
      supabase.removeChannel(savingsChannel);
    };
  }, [memberNo]);

  // ==========================================
  // MEMOIZED LEDGER TRANSFORMATIONS & BALANCING
  // ==========================================
  const processedStatement = useMemo(() => {
    let runningBalance = 0;
    let totalDeposits = 0;
    let totalWithdrawals = 0;
    let totalInterest = 0;

    const transformed = rows.map((tx) => {
      const amount = Number(tx.amount || 0);
      const isDeposit = Number(tx.credit_account_id) === SAVINGS_ACCOUNT;
      const isWithdrawal = Number(tx.debit_account_id) === SAVINGS_ACCOUNT;

      if (isDeposit) {
        runningBalance += amount;
        totalDeposits += amount;
      } else if (isWithdrawal) {
        runningBalance -= amount;
        totalWithdrawals += amount;
      }

      const isInterest = isInterestEntry(tx);
      if (isInterest) totalInterest += isDeposit ? amount : -amount;

      return {
        ...tx,
        isInterest,
        isDeposit,
        isWithdrawal,
        currentAmount: amount,
        computedBalance: runningBalance
      };
    });

    // Reactive filtering string evaluations (Receipts, Methods, Descriptions)
    const term = searchTerm.trim().toLowerCase();
    const filtered = transformed.filter(
      (tx) =>
        !term ||
        [tx.description, tx.receipt_no, tx.mode].some((v) => String(v || "").toLowerCase().includes(term))
    );

    return {
      statementRows: filtered,
      totals: {
        deposits: totalDeposits,
        withdrawals: totalWithdrawals,
        interest: totalInterest,
        balance: runningBalance
      }
    };
  }, [rows, searchTerm]);

  // Client-Side CSV Ledger Generator
  const exportToCSV = () => {
    if (!processedStatement.statementRows.length) return;
    const headers = ["Date", "Receipt No", "Description", "Mode", "Type", "Amount", "Running Balance"];
    const csvContent = processedStatement.statementRows.map(tx => [
      tx.date,
      tx.receipt_no || "N/A",
      tx.description || "Savings Ledger Action",
      tx.mode || "System",
      tx.isInterest ? "INTEREST" : tx.isDeposit ? "CREDIT" : "DEBIT",
      tx.currentAmount,
      tx.computedBalance
    ].map(csvCell).join(",")).join("\n");

    saveText(`${headers.join(",")}\n${csvContent}`, `Savings_Statement_${memberNo}.csv`)
      .catch((e) => alert(e?.message || "Could not prepare the file."));
  };

  // Error state when user claims are missing
  if (!memberNo) {
    return <PageNotice tone="bad" title="Session problem">No verified member number was found for this session. Please sign in again.</PageNotice>;
  }

  if (loading) return <PageLoading text="Loading your savings…" />;

  const retry = (
    <button type="button" className="mu-btn mu-btn--soft" onClick={() => loadSavingsLedger(memberNo)}>
      Try again
    </button>
  );

  // Never show a zero balance just because the load failed.
  if (loadError && !rows.length) {
    return <PageNotice tone="bad" title="Could not load your savings">Please check your connection. {retry}</PageNotice>;
  }

  const { statementRows, totals } = processedStatement;

  // Same rows as before, newest first for reading; each row keeps the running balance computed chronologically above.
  const listRows = [...statementRows].reverse().map((tx, i) => ({
    id: tx.cod || `${tx.date}-${i}`,
    date: tx.date,
    ref: tx.receipt_no,
    desc: tx.description || (tx.isInterest ? "Interest on deposits" : "Savings transaction"),
    mode: tx.mode,
    amount: tx.currentAmount,
    isIn: tx.isDeposit,
    balance: tx.computedBalance,
  }));

  return (
    <div className="mu">
      {loadError && (
        <PageNotice tone="bad" title="Figures may be out of date">The latest update failed. {retry}</PageNotice>
      )}
      <PageHero
        label="Your savings"
        amount={kes(totals.balance)}
        subs={[
          { label: "Money in", value: kes(totals.deposits) },
          { label: "Money out", value: kes(totals.withdrawals) },
          ...(totals.interest ? [{ label: "Interest after tax (in money in)", value: kes(totals.interest) }] : []),
        ]}
      />

      <Card icon={Wallet} title="Statement" hint={`${statementRows.length} ${statementRows.length === 1 ? "entry" : "entries"}`}>
        <div className="mu-tools">
          <SearchBar value={searchTerm} onChange={setSearchTerm} placeholder="Search receipt, description, mode" />
          <div className="mu-tools-btns">
            <button type="button" className="mu-btn mu-btn--ghost" onClick={exportToCSV} disabled={!statementRows.length}>
              <DownloadCloud size={16} /> Export
            </button>
            <button type="button" className="mu-btn mu-btn--soft" onClick={() => setShowStatement(!showStatement)}>
              {showStatement ? "Hide" : "Show"}
            </button>
          </div>
        </div>
        {showStatement && (
          <StatementList rows={listRows} empty="No matching savings transactions yet." />
        )}
      </Card>
    </div>
  );
}
