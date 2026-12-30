import React, { useCallback, useEffect, useMemo, useState } from "react";
import {
  Search, Send, Loader2, RefreshCw, Users, PenSquare, Inbox, Trash2, MessageCircle,
} from "lucide-react";
import { supabase } from "../../supabaseClient";

// Business engines (unchanged contracts)
import { generateMemberStatement } from "../../services/generateMemberStatement";
import { loadStatementLedger } from "./statementLedger";
import { generateReceiptPDF } from "../../services/receiptService";
import { uploadPDFToStorage } from "../../services/documentService";
import { pushToOutbox } from "../../services/outboxService";
// One shared phone normaliser: +254…, 254…, 07…, 01…, 7… and 00254… all become 254XXXXXXXXX
import { formatPhone, isValidPhone, prettyPhone } from "../../utils/phone";

// Shared admin pieces, so this page looks and behaves like the rest of Admin
import {
  AdminPageHeader, Banner, ConfirmDialog, EmptyState, LoadingState, StatusBadge, Tabs, kes,
} from "./AdminUI";

import "./WhatsAppCenter.css";

/* ───────── helpers ───────── */

const STATEMENT_LINK = "[Statement link will be added when you queue this message]";
const RECEIPT_LINK = "[Receipt link will be added when you queue this message]";

const ACTIONS = [
  { key: "statement", label: "Account statement (PDF link)" },
  { key: "receipt", label: "Payment receipt (PDF link)" },
  { key: "loan_approved", label: "Loan approved" },
  { key: "loan_due", label: "Loan repayment reminder" },
  { key: "loan_arrears", label: "Loan arrears notice" },
  { key: "manual", label: "Custom message (type your own)" },
];

const TYPE_LABEL = Object.fromEntries(ACTIONS.map((a) => [a.key, a.label.split(" (")[0]]));

function buildTemplate(action, member, receipt) {
  if (!member) return "";
  const hi = `Dear ${member.name || "member"},`;
  switch (action) {
    case "statement":
      return `📄 *Account Statement*\n\n${hi}\n\nYour latest account statement is ready.\n\n📥 *Download:*\n${STATEMENT_LINK}\n\nMember No: ${member.member_no}\nThank you for saving with us.`;
    case "receipt":
      if (!receipt) return "";
      return `🧾 *Payment Receipt*\n\n${hi}\n\nWe confirm receipt of *KES ${kes(receipt.amount)}* on ${receipt.date || "N/A"}.\n\n*Receipt No:* ${receipt.receipt_no}\n📥 *Download your receipt:*\n${RECEIPT_LINK}\n\nThank you for your contribution.`;
    case "loan_approved":
      return `🎉 *Loan Approved*\n\n${hi}\n\nYour loan application has been approved by the credit committee. The funds will be released to you shortly.\n\nRegards,\n*Credit Office*`;
    case "loan_due":
      return `⏰ *Loan Repayment Reminder*\n\n${hi}\n\nYour next loan instalment falls due within the next 5 days. Please make sure your payment is ready to avoid penalties.\n\nThank you.`;
    case "loan_arrears":
      return `⚠️ *Loan Arrears Notice*\n\n${hi}\n\nYour loan repayment is overdue and the account is now in arrears. Please clear the outstanding balance as soon as possible to avoid further penalties and to protect your guarantors.\n\nPlease contact the office if you need to discuss a payment plan.`;
    default:
      return "";
  }
}

/* ───────── page ───────── */

export default function WhatsAppCenter() {
  const [members, setMembers] = useState([]);
  const [outbox, setOutbox] = useState([]);
  const [selectedMember, setSelectedMember] = useState(null);
  const [search, setSearch] = useState("");

  const [action, setAction] = useState("statement");
  const [ledger, setLedger] = useState([]);
  const [receipts, setReceipts] = useState([]);
  const [receiptNo, setReceiptNo] = useState("");
  const [message, setMessage] = useState("");

  const [loading, setLoading] = useState(true);
  const [ledgerLoading, setLedgerLoading] = useState(false);
  const [queueing, setQueueing] = useState(false);
  const [busyId, setBusyId] = useState(null);
  const [discardItem, setDiscardItem] = useState(null);

  const [result, setResult] = useState(null); // { ok, text }
  const [view, setView] = useState("members"); // members | compose | outbox (phones/tablets)

  /* ----- data ----- */
  const loadMembers = useCallback(async () => {
    const { data, error } = await supabase.from("members").select("*").order("name", { ascending: true });
    if (error) setResult({ ok: false, text: `Could not load members: ${error.message}` });
    else setMembers(data || []);
  }, []);

  const loadOutbox = useCallback(async () => {
    const { data, error } = await supabase
      .from("whatsapp_outbox").select("*").order("created_at", { ascending: false });
    if (error) setResult({ ok: false, text: `Could not load the outbox: ${error.message}` });
    else setOutbox(data || []);
  }, []);

  const refreshAll = useCallback(async () => {
    setLoading(true);
    await Promise.all([loadMembers(), loadOutbox()]);
    setLoading(false);
  }, [loadMembers, loadOutbox]);

  useEffect(() => { refreshAll(); }, [refreshAll]);

  const filteredMembers = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (!q) return members;
    return members.filter((m) => `${m.name || ""} ${m.member_no || ""} ${m.phone || ""}`.toLowerCase().includes(q));
  }, [members, search]);

  const selectMember = async (m) => {
    setSelectedMember(m);
    setReceiptNo("");
    setReceipts([]);
    setLedger([]);
    setMessage("");
    setView("compose");
    setLedgerLoading(true);

    const { data, error } = await supabase
      .from("general_ledger").select("*").eq("member_no", m.member_no).order("date", { ascending: false });
    setLedgerLoading(false);
    if (error) {
      setResult({ ok: false, text: `Could not load ${m.name || "member"}'s ledger: ${error.message}` });
      return;
    }
    const rows = data || [];
    setLedger(rows);

    const seen = new Map();
    rows.forEach((row) => {
      if (row.receipt_no && !seen.has(row.receipt_no)) {
        seen.set(row.receipt_no, { receipt_no: row.receipt_no, date: row.date, amount: row.amount });
      }
    });
    setReceipts([...seen.values()]);
  };

  const activeReceipt = useMemo(() => receipts.find((r) => r.receipt_no === receiptNo) || null, [receipts, receiptNo]);

  // Refill the text whenever the template inputs change. Custom messages are never overwritten.
  useEffect(() => {
    if (!selectedMember || action === "manual") return;
    setMessage(buildTemplate(action, selectedMember, activeReceipt));
  }, [action, selectedMember, activeReceipt]);

  const onActionChange = (next) => {
    setAction(next);
    if (next === "manual") setMessage("");
  };

  /* ----- actions ----- */
  const phoneOk = selectedMember ? isValidPhone(selectedMember.phone) : false;
  const canQueue =
    !!selectedMember && phoneOk && !queueing && message.trim() &&
    !(action === "receipt" && !receiptNo);

  const queueMessage = async () => {
    if (!canQueue) return;
    setQueueing(true);
    setResult(null);
    try {
      let body = message;

      if (action === "statement") {
        // Same figures as the Member Statements page.
        const { rows } = await loadStatementLedger(selectedMember.member_no);
        const blob = await generateMemberStatement(selectedMember, rows);
        const url = await uploadPDFToStorage(blob, `statements/${selectedMember.member_no}_${Date.now()}.pdf`);
        body = body.replace(STATEMENT_LINK, url);
      }
      if (action === "receipt") {
        const lines = ledger.filter((l) => l.receipt_no === receiptNo);
        const blob = await generateReceiptPDF(selectedMember, activeReceipt, lines);
        const url = await uploadPDFToStorage(blob, `receipts/${receiptNo}.pdf`);
        body = body.replace(RECEIPT_LINK, url);
      }

      await pushToOutbox({
        member_no: selectedMember.member_no,
        phone: formatPhone(selectedMember.phone),
        type: action,
        message: body,
      });

      await loadOutbox();
      if (action === "manual") setMessage("");
      setResult({ ok: true, text: `Message for ${selectedMember.name || selectedMember.member_no} is in the outbox, ready to send.` });
    } catch (err) {
      console.error("Queue failed:", err);
      setResult({ ok: false, text: `Could not queue the message: ${err.message || "unknown error"}` });
    } finally {
      setQueueing(false);
    }
  };

  // Opens WhatsApp first (must happen straight from the click so the browser allows it), then clears the row.
  const sendViaWhatsApp = async (item) => {
    const phone = formatPhone(item.phone);
    if (!isValidPhone(phone)) {
      setResult({ ok: false, text: `The phone number “${item.phone || "empty"}” is not valid, so this message cannot be sent.` });
      return;
    }
    window.open(`https://wa.me/${phone}?text=${encodeURIComponent(item.message)}`, "_blank", "noopener");
    setBusyId(item.id);
    try {
      const { error } = await supabase.from("whatsapp_outbox").delete().eq("id", item.id);
      if (error) throw error;
      await loadOutbox();
    } catch (err) {
      setResult({ ok: false, text: `WhatsApp opened, but the message could not be cleared from the outbox: ${err.message}. Remove it manually to avoid sending twice.` });
    } finally {
      setBusyId(null);
    }
  };

  const confirmDiscard = async () => {
    const item = discardItem;
    if (!item) return;
    setBusyId(item.id);
    try {
      const { error } = await supabase.from("whatsapp_outbox").delete().eq("id", item.id);
      if (error) throw error;
      await loadOutbox();
      setResult({ ok: true, text: "Message removed from the outbox." });
    } catch (err) {
      setResult({ ok: false, text: `Could not remove the message: ${err.message}` });
    } finally {
      setBusyId(null);
      setDiscardItem(null);
    }
  };

  /* ----- render ----- */
  const panelClass = (key) => `wa-panel ${view === key ? "is-active" : ""}`;

  return (
    <div className="wa-page">
      <AdminPageHeader
        title="WhatsApp Center"
        subtitle="Prepare statements, receipts and loan notices, then send them to members on WhatsApp."
        actions={
          <button type="button" className="wa-refresh" onClick={refreshAll} disabled={loading}>
            <RefreshCw size={16} className={loading ? "wa-spin" : ""} /> Refresh
          </button>
        }
      />

      <Banner result={result} onClose={() => setResult(null)} />

      <Tabs
        className="wa-tabs"
        value={view}
        onChange={setView}
        items={[
          { key: "members", label: "Members" },
          { key: "compose", label: "Compose" },
          { key: "outbox", label: "Outbox", count: outbox.length },
        ]}
      />

      <div className="wa-grid">
        {/* ───── members ───── */}
        <section className={panelClass("members")} aria-label="Members">
          <h2 className="wa-title"><Users size={16} /> Members</h2>
          <div className="wa-search">
            <Search size={16} />
            <input
              type="search"
              placeholder="Search name, member no. or phone"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              aria-label="Search members"
            />
          </div>

          {loading ? (
            <LoadingState message="Loading members…" />
          ) : (
            <ul className="wa-list">
              {filteredMembers.slice(0, 200).map((m) => {
                const active = selectedMember?.member_no === m.member_no;
                const ok = isValidPhone(m.phone);
                return (
                  <li key={m.member_no}>
                    <button type="button" className={`wa-member ${active ? "is-active" : ""}`} onClick={() => selectMember(m)}>
                      <strong>{m.name || "Unnamed member"}</strong>
                      <small>
                        {m.member_no} · {prettyPhone(m.phone)}
                        {!ok && <span className="wa-flag">check number</span>}
                      </small>
                    </button>
                  </li>
                );
              })}
              {filteredMembers.length === 0 && (
                <EmptyState title="No members found" message={search ? `Nothing matches “${search}”.` : "No members yet."} />
              )}
              {filteredMembers.length > 200 && (
                <li className="wa-more">Showing the first 200. Type in the search box to narrow down.</li>
              )}
            </ul>
          )}
        </section>

        {/* ───── compose ───── */}
        <section className={panelClass("compose")} aria-label="Compose message">
          <h2 className="wa-title"><PenSquare size={16} /> Compose</h2>

          {!selectedMember ? (
            <EmptyState title="Pick a member" message="Choose someone from the Members list to prepare a message." />
          ) : (
            <div className="wa-compose">
              <div className="wa-who">
                <strong>{selectedMember.name}</strong>
                <small>Member {selectedMember.member_no} · WhatsApp: {prettyPhone(selectedMember.phone)}</small>
                {!phoneOk && (
                  <StatusBadge tone="danger">
                    “{selectedMember.phone || "empty"}” is not a valid Kenyan mobile number. Fix it on the Members page first.
                  </StatusBadge>
                )}
              </div>

              <label className="wa-field">
                <span>Message type</span>
                <select value={action} onChange={(e) => onActionChange(e.target.value)}>
                  {ACTIONS.map((a) => <option key={a.key} value={a.key}>{a.label}</option>)}
                </select>
              </label>

              {action === "receipt" && (
                <label className="wa-field">
                  <span>Which payment?</span>
                  <select value={receiptNo} onChange={(e) => setReceiptNo(e.target.value)} disabled={ledgerLoading}>
                    <option value="">{ledgerLoading ? "Loading payments…" : receipts.length ? "Choose a receipt…" : "No receipts found for this member"}</option>
                    {receipts.map((r) => (
                      <option key={r.receipt_no} value={r.receipt_no}>
                        {r.receipt_no} · {r.date} · KES {kes(r.amount)}
                      </option>
                    ))}
                  </select>
                </label>
              )}

              <label className="wa-field wa-grow">
                <span>
                  Message
                  <em>{action === "manual" ? "You can edit this" : "Preview. Pick “Custom message” to type your own"}</em>
                </span>
                <textarea
                  value={message}
                  readOnly={action !== "manual"}
                  onChange={(e) => setMessage(e.target.value)}
                  placeholder={action === "manual" ? "Type your message here…" : action === "receipt" ? "Choose a receipt to see the message." : ""}
                />
              </label>

              <button type="button" className="wa-primary" onClick={queueMessage} disabled={!canQueue}>
                {queueing ? (
                  <><Loader2 size={16} className="wa-spin" /> Preparing…</>
                ) : (
                  <><Send size={16} /> Add to outbox</>
                )}
              </button>
            </div>
          )}
        </section>

        {/* ───── outbox ───── */}
        <section className={panelClass("outbox")} aria-label="Outbox">
          <h2 className="wa-title"><Inbox size={16} /> Outbox <span className="wa-count">{outbox.length}</span></h2>

          <ul className="wa-list">
            {outbox.length === 0 ? (
              <EmptyState title="Outbox is empty" message="Messages you add will wait here until you send them." />
            ) : (
              outbox.map((item) => (
                <li key={item.id} className="wa-out">
                  <div className="wa-out-head">
                    <StatusBadge tone="neutral">{TYPE_LABEL[item.type] || item.type}</StatusBadge>
                    <small>{prettyPhone(item.phone)}</small>
                  </div>
                  <pre className="wa-out-body">{item.message}</pre>
                  <div className="wa-out-actions">
                    <button type="button" className="wa-send" onClick={() => sendViaWhatsApp(item)} disabled={busyId === item.id}>
                      {busyId === item.id ? <Loader2 size={15} className="wa-spin" /> : <MessageCircle size={15} />} Send on WhatsApp
                    </button>
                    <button type="button" className="wa-discard" onClick={() => setDiscardItem(item)} disabled={busyId === item.id} aria-label="Remove from outbox">
                      <Trash2 size={15} />
                    </button>
                  </div>
                </li>
              ))
            )}
          </ul>
        </section>
      </div>

      <ConfirmDialog
        open={!!discardItem}
        danger
        title="Remove this message?"
        message="It will be deleted from the outbox and will not be sent."
        confirmLabel="Remove"
        busy={busyId === discardItem?.id}
        onConfirm={confirmDiscard}
        onCancel={() => setDiscardItem(null)}
      />
    </div>
  );
}
