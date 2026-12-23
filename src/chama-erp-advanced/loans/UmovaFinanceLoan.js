import React, { useCallback, useEffect, useState } from "react";
import { chamaSupabase as supabase } from "../../supabaseClient";
import { Loader2 } from "lucide-react";
import { Notice } from "../shell/ui";
import "./MemberLoanApplication.css";

// Chama officials: ask Umova Finance for a Chama Project Loan from inside Chama (no second login).
// This only SENDS a request. Umova staff check it and decide. The database re-checks who you are, your role,
// your chama licence, the Finance link and the product limits (phase70); nothing here is trusted.
// Needs the chama-session function (real Supabase session). Without it the database says "Sign in again".

const KES = (v) => `KES ${Number(v || 0).toLocaleString(undefined, { maximumFractionDigits: 0 })}`;

export function validateChamaApplication(f, opt) {
  if (!opt) return "This loan is not available right now.";
  const amt = Number(f.amount);
  if (f.amount === "" || f.amount == null || !Number.isFinite(amt) || amt <= 0) return "Enter the amount.";
  if (Math.abs(Math.round(amt * 100) - amt * 100) > 1e-6) return "Use at most two decimals.";
  if (opt.min_amount != null && amt < Number(opt.min_amount)) return `The least you can ask for is ${KES(opt.min_amount)}.`;
  const cap = Math.min(Number(opt.max_amount ?? Infinity), Number(opt.room ?? Infinity));
  if (amt > cap) return `Your chama can ask for at most ${KES(cap)} right now.`;
  const m = Number(f.months);
  if (!Number.isInteger(m) || m < 1 || m > Number(opt.max_months || 1)) return `Repayment must be between 1 and ${opt.max_months} months.`;
  const why = String(f.purpose || "").trim();
  if (why.length < 5) return "Say what the money is for (at least 5 letters).";
  if (why.length > 300) return "Keep the reason under 300 letters.";
  return "";
}

export function friendlyChamaError(e) {
  const msg = String(e?.message || "");
  if (/failed to fetch|network|load failed/i.test(msg)) return "No internet. Nothing was sent.";
  if (/sign in to chama again/i.test(msg)) return "Please sign out and sign in again, then retry.";
  if (/only a chama official/i.test(msg)) return "Only a chama official can do that.";
  if (/no active umova finance link/i.test(msg)) return "This chama is not connected to Umova Finance yet.";
  return msg || "Something went wrong. Try again.";
}

export default function UmovaFinanceLoan() {
  const [st, setSt] = useState({ loading: true, error: "", link: null, opts: [], apps: [] });
  const [f, setF] = useState({ amount: "", months: "3", purpose: "" });
  const [lf, setLf] = useState({ member: "", note: "" });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const [ok, setOk] = useState("");

  const load = useCallback(async () => {
    try {
      const l = await supabase.rpc("chama_finance_link");
      if (l.error) throw l.error;
      if (l.data?.status === "active" && l.data?.is_official) {
        const [o, a] = await Promise.all([supabase.rpc("fin_chama_apply_options"), supabase.rpc("fin_chama_applications")]);
        if (o.error) throw o.error;
        if (a.error) throw a.error;
        setSt({ loading: false, error: "", link: l.data, opts: o.data || [], apps: a.data || [] });
      } else setSt({ loading: false, error: "", link: l.data, opts: [], apps: [] });
    } catch (e) { setSt({ loading: false, error: friendlyChamaError(e), link: null, opts: [], apps: [] }); }
  }, []);
  useEffect(() => { load(); }, [load]);

  const requestLink = async () => {
    setBusy(true); setErr("");
    try {
      const r = await supabase.rpc("chama_request_finance_link", { p_claimed_member_no: lf.member, p_note: lf.note });
      if (r.error) throw r.error;
      await load();
    } catch (e) { setErr(friendlyChamaError(e)); } finally { setBusy(false); }
  };

  const opt = st.opts[0];
  const submit = async () => {
    const bad = validateChamaApplication(f, opt);
    if (bad) { setErr(bad); return; }
    setBusy(true); setErr(""); setOk("");
    try {
      const r = await supabase.rpc("fin_chama_apply_loan", { p_amount: Number(f.amount), p_months: Number(f.months), p_purpose: f.purpose.trim() });
      if (r.error) throw r.error;
      setOk(`Application ${r.data?.application_id || ""} sent to Umova Finance. They will contact the chama. Nothing is paid out until they approve.`);
      setF({ amount: "", months: "3", purpose: "" });
      await load();
    } catch (e) { setErr(friendlyChamaError(e)); } finally { setBusy(false); }
  };

  if (st.loading) return <p><Loader2 size={14} className="spin" /> Checking your Umova Finance connection…</p>;
  const status = st.link?.status;
  return (
    <div className="mla-page" data-umova-loan>
      {st.error && <div role="alert"><Notice tone="warn">{st.error}</Notice></div>}
      {err && <div role="alert"><Notice tone="warn">{err}</Notice></div>}
      {ok && <div role="status"><Notice tone="good">{ok}</Notice></div>}
      {st.link && !st.link.is_official && <Notice>Only a chama official (chairperson, treasurer, secretary or admin) can borrow from Umova Finance for the chama.</Notice>}
      {st.link?.is_official && status === "none" && (
        <div className="mla-form" data-link-request>
          <h3>Connect this chama to Umova Finance</h3>
          <p>Ask Umova to connect this chama to its Umova Finance account. Staff will check who you are first. This does not apply for a loan.</p>
          <label>Umova member number (if you know it)<input value={lf.member} onChange={(e) => setLf({ ...lf, member: e.target.value })} /></label>
          <label>Note for Umova (optional)<input value={lf.note} onChange={(e) => setLf({ ...lf, note: e.target.value })} /></label>
          <button type="button" className="mla-apply-btn" disabled={busy} onClick={requestLink}>{busy ? "Sending…" : "Request connection"}</button>
        </div>
      )}
      {st.link?.is_official && (status === "pending" || status === "suspended") && <Notice tone="gold">{status === "pending" ? "Your connection request is waiting for Umova to check it." : "This connection is paused. Contact Umova Finance."}</Notice>}
      {st.link?.is_official && status === "revoked" && <Notice tone="warn">This connection was ended. Contact Umova Finance.</Notice>}
      {st.link?.is_official && status === "active" && (
        <div className="mla-form" data-apply-form>
          <h3>Borrow for the chama</h3>
          {!opt ? <p>No loan can be applied for from here right now.</p>
            : opt.open_application ? <p data-apply-open>{opt.chama_name} already has an open application. Wait for Umova to decide it.</p>
            : (
              <>
                <p>{opt.loan_type} for {opt.chama_name}: up to {KES(Math.min(Number(opt.max_amount), Number(opt.room)))} for {opt.max_months} months at {opt.rate_per_month}% a month. Umova staff review every application.</p>
                <label>Amount<input inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></label>
                <label>Months to repay (1 to {opt.max_months})<input inputMode="numeric" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} /></label>
                <label>What is the money for?<input value={f.purpose} onChange={(e) => setF({ ...f, purpose: e.target.value })} /></label>
                <button type="button" className="mla-apply-btn" disabled={busy} onClick={submit}>{busy ? "Sending…" : "Send application"}</button>
              </>
            )}
          {st.apps.length > 0 && (
            <div data-erp-apps>
              {st.apps.map((a) => <div key={a.id}>{a.application_id} · {KES(a.amount)} · {a.reason ? `${a.status}: ${a.reason}` : a.status}</div>)}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
