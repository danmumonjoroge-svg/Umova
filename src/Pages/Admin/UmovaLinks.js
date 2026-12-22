// src/Pages/Admin/UmovaLinks.js
// Staff screen: connect a My Business or Chama customer to its Umova Finance account (phase67).
// A business or chama only REQUESTS a link. Here staff check who it is, type the Finance member number, and verify.
// Nothing is trusted from this screen: verify_umova_link and set_umova_link_status check loan staff in the database.
import { Fragment, useCallback, useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";
import "./UmovaLinks.css";

const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
const when = (v) => (v ? new Date(v).toLocaleString("en-KE", { dateStyle: "medium", timeStyle: "short" }) : "");
const FILTERS = [["pending", "Waiting"], ["active", "Connected"], ["suspended", "Paused"], ["revoked", "Ended"], ["all", "All"]];

// Best effort: names help staff recognise who is asking. If a lookup is not allowed or fails, the id is shown instead.
async function namesFor(rows) {
  const names = {};
  const ids = (key) => [...new Set(rows.map((r) => r[key]).filter(Boolean))];
  const tenants = ids("tenant_id"), chamas = ids("chama_id");
  try { if (tenants.length) (ok(await supabase.from("pos_tenants").select("id,business_name").in("id", tenants)) || []).forEach((t) => { names[t.id] = t.business_name; }); } catch { /* id shown */ }
  try { if (chamas.length) (ok(await supabase.from("chamas").select("id,name").in("id", chamas)) || []).forEach((c) => { names[c.id] = c.name; }); } catch { /* id shown */ }
  return names;
}
const memberName = (m) => m && (m.name || m.full_name || [m.first_name, m.last_name].filter(Boolean).join(" ") || "");

export default function UmovaLinks() {
  const [filter, setFilter] = useState("pending");
  const [rows, setRows] = useState([]);
  const [names, setNames] = useState({});
  const [typed, setTyped] = useState({});      // link id -> member number staff typed
  const [found, setFound] = useState({});      // link id -> member name found for that number
  const [audit, setAudit] = useState({});      // link id -> audit rows
  const [message, setMessage] = useState({ text: "", bad: false });
  const [busy, setBusy] = useState("");

  const say = (text, bad = false) => setMessage({ text, bad });
  const run = async (key, fn) => { setBusy(key); if (key !== "load") say(""); try { await fn(); } catch (e) { say(e.message, true); } finally { setBusy(""); } };

  const load = useCallback(() => run("load", async () => {
    let q = supabase.from("umova_finance_link").select("*").order("requested_at", { ascending: false });
    if (filter !== "all") q = q.eq("status", filter);
    const data = ok(await q) || [];
    setRows(data);
    setNames(await namesFor(data));
    setTyped((t) => { const n = { ...t }; data.forEach((r) => { if (n[r.id] === undefined) n[r.id] = r.finance_member_no || r.claimed_member_no || ""; }); return n; });
  }), [filter]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { load(); }, [load]);

  const lookup = (r) => run(`look-${r.id}`, async () => {
    const no = (typed[r.id] || "").trim();
    if (!no) throw new Error("Type the member number first.");
    const m = ok(await supabase.from("members").select("*").eq("member_no", no).maybeSingle());
    setFound((f) => ({ ...f, [r.id]: m ? (memberName(m) || "Member found") : "No member with that number" }));
  });

  const verify = (r) => run(`ver-${r.id}`, async () => {
    const no = (typed[r.id] || "").trim();
    if (!no) throw new Error("Type the member number to connect to.");
    const label = names[r.tenant_id || r.chama_id] || r.tenant_id || r.chama_id;
    const who = found[r.id] ? ` (${found[r.id]})` : "";
    if (!window.confirm(`Connect ${label} to member ${no}${who}? They will see this member's loans.`)) return;
    ok(await supabase.rpc("verify_umova_link", { p_link_id: r.id, p_member_no: no }));
    say("Connected.");
    await load();
  });

  const setStatus = (r, status) => run(`st-${r.id}`, async () => {
    const reason = window.prompt(`Reason for ${status === "active" ? "reactivating" : status === "suspended" ? "pausing" : "ending"} this connection`);
    if (!reason || !reason.trim()) return;
    ok(await supabase.rpc("set_umova_link_status", { p_link_id: r.id, p_status: status, p_reason: reason.trim() }));
    say("Updated.");
    await load();
  });

  const showAudit = (r) => run(`aud-${r.id}`, async () => {
    if (audit[r.id]) { setAudit((a) => { const n = { ...a }; delete n[r.id]; return n; }); return; }
    const data = ok(await supabase.from("umova_link_audit").select("*").eq("link_id", r.id).order("created_at", { ascending: false })) || [];
    setAudit((a) => ({ ...a, [r.id]: data }));
  });

  return (
    <div className="uml">
      <h1>Umova Finance connections</h1>
      <p className="uml-sub">A My Business owner or Chama official asks to be connected. Check who they are, type their Umova member number, and connect. They then see that member's loans inside their own app.</p>
      <div className="uml-filters">
        {FILTERS.map(([k, label]) => <button key={k} type="button" className={k === filter ? "on" : ""} onClick={() => setFilter(k)}>{label}</button>)}
      </div>
      {message.text && <div className={`uml-msg ${message.bad ? "bad" : ""}`}>{message.text}</div>}
      {busy === "load" ? <p>Loading…</p> : rows.length === 0 ? <p className="uml-empty">Nothing here.</p> : (
        <div className="uml-table">
          <table>
            <thead><tr><th>Asked</th><th>Who</th><th>Said their member no</th><th>Connected to</th><th>Status</th><th></th></tr></thead>
            <tbody>
              {rows.map((r) => (
                <Fragment key={r.id}>
                  <tr>
                    <td>{when(r.requested_at)}</td>
                    <td><strong>{names[r.tenant_id || r.chama_id] || (r.tenant_id || r.chama_id)}</strong><br /><span className="uml-dim">{r.party_type === "BUSINESS" ? "My Business" : "Chama"}{r.note ? ` · ${r.note}` : ""}</span></td>
                    <td>{r.claimed_member_no || "—"}</td>
                    <td>
                      {r.status === "pending" ? (
                        <div className="uml-verify">
                          <input value={typed[r.id] ?? ""} placeholder="Member no" onChange={(e) => setTyped({ ...typed, [r.id]: e.target.value })} />
                          <button type="button" className="ghost" disabled={busy === `look-${r.id}`} onClick={() => lookup(r)}>Check</button>
                          {found[r.id] && <span className="uml-dim">{found[r.id]}</span>}
                        </div>
                      ) : (r.finance_member_no || "—")}
                    </td>
                    <td><span className={`uml-pill ${r.status}`}>{r.status}</span></td>
                    <td className="uml-actions">
                      {r.status === "pending" && <button type="button" disabled={busy === `ver-${r.id}`} onClick={() => verify(r)}>Connect</button>}
                      {r.status === "active" && <button type="button" className="ghost" disabled={busy === `st-${r.id}`} onClick={() => setStatus(r, "suspended")}>Pause</button>}
                      {r.status === "suspended" && <button type="button" className="ghost" disabled={busy === `st-${r.id}`} onClick={() => setStatus(r, "active")}>Reactivate</button>}
                      {(r.status === "active" || r.status === "suspended") && <button type="button" className="danger" disabled={busy === `st-${r.id}`} onClick={() => setStatus(r, "revoked")}>End</button>}
                      <button type="button" className="ghost" onClick={() => showAudit(r)}>{audit[r.id] ? "Hide history" : "History"}</button>
                    </td>
                  </tr>
                  {audit[r.id] && (
                    <tr><td colSpan={6} className="uml-audit">
                      {audit[r.id].length === 0 ? "No history." : audit[r.id].map((a) => (
                        <div key={a.id}>{when(a.created_at)} · {a.action}{a.detail?.reason ? ` · ${a.detail.reason}` : ""}{a.detail?.member_no ? ` · ${a.detail.member_no}` : ""}</div>
                      ))}
                    </td></tr>
                  )}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
