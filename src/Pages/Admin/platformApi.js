// ============================================================================
// FILE: src/Pages/Admin/platformApi.js
// One place that gathers everything the platform owner's dashboard needs, from every product: Elimu (existing owner RPCs), My Business
// (list_pos_tenants + pos_registration_requests) and Chama (chamas table). Every source is loaded on its own, so if one fails the rest of
// the page still works and that one section says why. Money for My Business / Chama and their help requests come from the two optional
// tables in platform_owner_1033.sql; until that is run, those parts show a short "not set up yet" note instead of fake numbers.
// ============================================================================
import { useState, useEffect, useCallback } from "react";
import { supabase } from "../../supabaseClient";
import { elimuAdmin, plain, money } from "./elimuAdminApi";
import { OWNER_ROUTES } from "./ownerMenu";

// Routes and the owner menu live in ownerMenu.js (one place, so the menu and the links never disagree).
export const ROUTES = OWNER_ROUTES;
export const STATE_UI = {
  active: { label: "Active", fg: "#0B7A5A", bg: "#E2F4EC" },
  grace: { label: "Overdue", fg: "#94650F", bg: "#FBF0D2" },
  ended: { label: "Stopped", fg: "#B5452B", bg: "#FBE9E2" },
  suspended: { label: "Suspended", fg: "#6B2D86", bg: "#F1E6F7" },
  free: { label: "Free plan", fg: "#2F5D8A", bg: "#E3EDF7" },
  pending: { label: "Waiting approval", fg: "#94650F", bg: "#FBF0D2" },
  none: { label: "Not set up", fg: "#5C5648", bg: "#F1ECE3" },
};
export const HEALTH_ORDER = ["active", "free", "grace", "ended", "suspended", "pending", "none"];
export const CHANNEL_LABEL = { message: "Wrote a message", whatsapp: "Opened WhatsApp", call: "Tapped Call", email: "Opened Email" };
const CHANNEL_VERB = { message: "wrote to you", whatsapp: "opened WhatsApp", call: "tapped Call", email: "opened Email" };
const SEV = { high: 3, med: 2, low: 1, info: 0 };
const STATE_RANK = { ended: 4, suspended: 3, grace: 2, pending: 1 };

const DAY = 86400000;
const pad = (n) => String(n).padStart(2, "0");
const day0 = (iso) => new Date(`${String(iso).slice(0, 10)}T00:00:00`);
const todayStart = () => { const d = new Date(); d.setHours(0, 0, 0, 0); return d; };
const daysUntil = (iso) => (iso ? Math.ceil((day0(iso) - todayStart()) / DAY) : null);
const monthKey = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
const within = (iso, days) => !!iso && Date.now() - new Date(iso).getTime() <= days * DAY;

const plainP = (e) => {
  const m = String(e?.message || e || "");
  if (/PGRST202|does not exist|schema cache/i.test(`${e?.code || ""} ${m}`)) return "The platform setup is not finished on the database yet. Run platform_owner_1033.sql and try again.";
  return plain(e);
};
const settle = async (p) => { try { return { ok: true, data: await p }; } catch (e) { return { ok: false, error: plainP(e), data: null }; } };

// For the two optional 1033 functions: "not installed yet" is a normal state, not an error.
async function optional(fn, args) {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) {
    if (/PGRST202|42883|does not exist|schema cache/i.test(`${error.code || ""} ${error.message || ""}`)) return { installed: false, rows: [] };
    throw error;
  }
  return { installed: true, rows: data || [] };
}
async function posTenants(status) { const { data, error } = await supabase.rpc("list_pos_tenants", { p_status: status }); if (error) throw error; return data || []; }
async function posRequests() { const { data, error } = await supabase.from("pos_registration_requests").select("id, full_name, requested_role, created_at").eq("status", "pending"); if (error) throw error; return data || []; }
async function loadChamas() { const { data, error } = await supabase.from("chamas").select("id, name, chama_no, phone, license_status, license_expiry, license_plan, created_at"); if (error) throw error; return data || []; }

async function loadRaw({ from, to, only } = {}) {
  const start = from || (() => { const d = new Date(); return `${monthKey(new Date(d.getFullYear(), d.getMonth() - 5, 1))}-01`; })();
  // `only` lets a page ask for just the sources it shows (the Chama page does not need Elimu's overview, and so on).
  const want = (k, fn) => (!only || only.includes(k) ? settle(fn()) : Promise.resolve({ ok: true, data: null }));
  const [overview, schools, chamas, posPending, posApproved, posSuspended, posReq, elInbox, elPay, gHelp, gPay] = await Promise.all([
    want("overview", () => elimuAdmin.overview()), want("schools", () => elimuAdmin.schools()), want("chamas", loadChamas),
    want("posPending", () => posTenants("pending")), want("posApproved", () => posTenants("approved")), want("posSuspended", () => posTenants("suspended")), want("posReq", posRequests),
    want("elInbox", () => elimuAdmin.inbox()), want("elPay", () => elimuAdmin.paymentsAll(start, to)),
    want("gHelp", () => optional("platform_owner_help_list", { p_status: null })), want("gPay", () => optional("platform_owner_payments_list", { p_from: from || null, p_to: to || null })),
  ]);
  return { overview, schools, chamas, posPending, posApproved, posSuspended, posReq, elInbox, elPay, gHelp, gPay };
}

export function build(r) {
  const errors = {};
  Object.entries(r).forEach(([k, x]) => { if (!x.ok) errors[k] = x.error; });
  const ov = r.overview.data || null;
  const elSchools = r.schools.data || [];
  const chamas = r.chamas.data || [];
  const pos = { pending: r.posPending.data || [], approved: r.posApproved.data || [], suspended: r.posSuspended.data || [] };
  const posReq = r.posReq.data || [];
  const gh = r.gHelp.ok && r.gHelp.data ? r.gHelp.data : { installed: false, rows: [] };
  const gp = r.gPay.ok && r.gPay.data ? r.gPay.data : { installed: false, rows: [] };

  const posClient = (t, state) => ({ key: `pos:${t.id}`, product: "pos", id: t.id, name: t.business_name, code: t.business_code, state, paid_until: null, days_left: null, monthly: 0, due: 0, sizeLabel: t.owner_name || "", plan: "", phone: t.phone, email: t.email, link: ROUTES.posTenants, created: t.created_at || null });
  const clients = [
    ...elSchools.map((s) => ({ key: `elimu:${s.tenant_id}`, product: "elimu", id: s.tenant_id, name: s.name, code: s.school_code, state: s.licence?.state || "none", paid_until: s.licence?.paid_until || null, days_left: s.licence?.days_left ?? null, monthly: Number(s.monthly_amount || 0), due: Number(s.amount_due || 0), sizeLabel: `${Number(s.students || 0).toLocaleString("en-KE")} students`, plan: "Per student", phone: s.phone, email: s.email, link: `${ROUTES.elimuSchools}?open=${s.tenant_id}`, created: null })),
    ...chamas.map((c) => {
      const left = daysUntil(c.license_expiry);
      const state = c.license_plan === "free" ? "free" : c.license_status === "suspended" ? "suspended" : left !== null && left < 0 ? "grace" : "active";
      return { key: `chama:${c.id}`, product: "chama", id: c.id, name: c.name, code: c.chama_no, state, paid_until: c.license_expiry || null, days_left: left, monthly: 0, due: 0, sizeLabel: "", plan: c.license_plan || "", phone: c.phone, email: null, link: ROUTES.chama, created: c.created_at };
    }),
    ...pos.approved.map((t) => posClient(t, "active")),
    ...pos.suspended.map((t) => posClient(t, "suspended")),
  ];

  const health = Object.fromEntries(HEALTH_ORDER.map((k) => [k, 0]));
  clients.forEach((c) => { health[c.state] = (health[c.state] || 0) + 1; });
  health.pending = pos.pending.length;

  const chamaC = clients.filter((c) => c.product === "chama");
  const byProduct = {
    elimu: { clients: elSchools.length, students: Number(ov?.students || 0), new30: Number(ov?.new_schools_30d || 0) },
    pos: { clients: pos.approved.length + pos.suspended.length, pending: pos.pending.length, requests: posReq.length, suspended: pos.suspended.length },
    chama: { clients: chamaC.length, free: chamaC.filter((c) => c.state === "free").length, overdue: chamaC.filter((c) => c.state === "grace").length, expiring: chamaC.filter((c) => c.state === "active" && c.days_left !== null && c.days_left <= 30).length },
  };
  const newClients30 = byProduct.elimu.new30 + chamas.filter((c) => within(c.created_at, 30)).length + pos.approved.filter((t) => within(t.created_at, 30)).length;

  // Money
  const manual = gp.rows.map((p) => ({ key: `platform:${p.id}`, product: p.product, ref: p.client_ref, client: p.client_name, amount: Number(p.amount), months: p.months, paid_on: String(p.paid_on).slice(0, 10), reference: p.reference, method: p.method, note: p.note }));
  const elPay = (r.elPay.data || []).map((p) => ({ key: `elimu:${p.id}`, product: "elimu", client: p.school, amount: Number(p.amount), months: p.months, paid_on: String(p.paid_on).slice(0, 10), reference: p.reference, method: p.method }));
  const payments = [...elPay, ...manual].sort((a, b) => b.paid_on.localeCompare(a.paid_on));
  const now = new Date(); const months = [];
  for (let i = 5; i >= 0; i--) months.push(monthKey(new Date(now.getFullYear(), now.getMonth() - i, 1)));
  const elMap = Object.fromEntries((ov?.monthly_collected || []).map((m) => [String(m.month).slice(0, 7), Number(m.amount)]));
  const revenue = months.map((m) => {
    const row = { month: m, elimu: elMap[m] || 0, pos: 0, chama: 0, other: 0 };
    manual.filter((p) => p.paid_on.slice(0, 7) === m).forEach((p) => { row[p.product === "pos" || p.product === "chama" ? p.product : "other"] += p.amount; });
    return row;
  });
  const manualThisMonth = manual.filter((p) => p.paid_on.slice(0, 7) === months[5]).reduce((a, p) => a + p.amount, 0);
  const billed = Number(ov?.billed_monthly || 0);
  const kpi = {
    billedMonthly: billed, outstanding: Number(ov?.outstanding || 0),
    collectedMonth: Number(ov?.collected_this_month || 0) + manualThisMonth,
    collectedTotal: Number(ov?.collected_total || 0) + manual.reduce((a, p) => a + p.amount, 0),
    rate: billed > 0 ? Number(ov?.collected_this_month || 0) / billed : null,
  };

  // Help centre (Elimu inbox + generic inbox for the other products)
  const help = [
    ...(r.elInbox.data || []).map((m) => ({ key: `elimu:${m.id}`, src: "elimu", id: m.id, product: "elimu", client: m.school || m.school_code || "Unknown school", code: m.school_code, tenant_id: m.tenant_id, from_name: m.from_name, from_kind: m.from_kind, channel: m.channel, phone: null, email: null, message: m.message, status: m.status, note: m.owner_note, created_at: m.created_at })),
    ...gh.rows.map((m) => ({ key: `platform:${m.id}`, src: "platform", id: m.id, product: m.product, client: m.client_name || m.client_code || "Unknown client", code: m.client_code, tenant_id: null, from_name: m.from_name, from_kind: m.from_kind, channel: m.channel, phone: m.phone, email: m.email, message: m.message, status: m.status, note: m.owner_note, created_at: m.created_at })),
  ].sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));

  // Attention queue + renewals
  const attention = [
    ...clients.filter((c) => ["ended", "suspended", "grace"].includes(c.state)).map((c) => ({ key: c.key, product: c.product, name: c.name, state: c.state, due: c.due, sizeLabel: c.sizeLabel, paid_until: c.paid_until, to: c.link })),
    ...pos.pending.map((t) => ({ key: `pending:${t.id}`, product: "pos", name: t.business_name, state: "pending", due: 0, sizeLabel: t.owner_name || "", paid_until: null, to: ROUTES.posTenants })),
  ].sort((a, b) => (STATE_RANK[b.state] - STATE_RANK[a.state]) || (b.due - a.due));
  const renewals = clients.filter((c) => c.state === "active" && c.days_left !== null && c.days_left >= 0 && c.days_left <= 30).sort((a, b) => a.days_left - b.days_left);

  // Notifications (worked out from the data above; read/unread is remembered on this device)
  const notifications = [];
  help.filter((h) => h.status === "NEW").forEach((h) => notifications.push({ id: `help:${h.key}`, sev: "med", kind: "help", product: h.product, title: `${h.client} ${CHANNEL_VERB[h.channel] || "contacted you"}`, body: h.message || "", when: h.created_at, to: ROUTES.help }));
  clients.filter((c) => ["ended", "suspended", "grace"].includes(c.state)).forEach((c) => notifications.push({ id: `state:${c.key}:${c.state}`, sev: c.state === "ended" ? "high" : "med", kind: "licence", product: c.product, title: `${c.name} is ${STATE_UI[c.state].label.toLowerCase()}`, body: c.due > 0 ? `${money(c.due)} unpaid` : "", when: null, to: c.link }));
  renewals.filter((c) => c.days_left <= 7).forEach((c) => notifications.push({ id: `renew:${c.key}:${c.paid_until}`, sev: "low", kind: "renewal", product: c.product, title: `${c.name} renews in ${c.days_left} day${c.days_left === 1 ? "" : "s"}`, body: c.monthly > 0 ? `${money(c.monthly)} expected` : "", when: null, to: c.link }));
  pos.pending.forEach((t) => notifications.push({ id: `pos:${t.id}`, sev: "med", kind: "approval", product: "pos", title: `${t.business_name} is waiting for approval`, body: t.owner_name || "", when: t.created_at || null, to: ROUTES.posTenants }));
  if (posReq.length) notifications.push({ id: `posreq:${posReq.map((x) => x.id).join(",").slice(0, 80)}`, sev: "med", kind: "approval", product: "pos", title: `${posReq.length} staff access request${posReq.length === 1 ? "" : "s"} waiting`, body: "My Business staff registrations", when: posReq[0]?.created_at || null, to: ROUTES.posRequests });
  notifications.sort((a, b) => (SEV[b.sev] - SEV[a.sev]) || String(b.when || "").localeCompare(String(a.when || "")));

  return { errors, installed: { help: gh.installed, pay: gp.installed }, clients, health, byProduct, newClients30, revenue, kpi, payments, help, helpNew: help.filter((h) => h.status === "NEW").length, attention, renewals, notifications, posPending: pos.pending, posRequests: posReq };
}

export function usePlatform({ from, to, only } = {}) {
  const [state, setState] = useState({ data: null, loading: true });
  const key = only ? only.join(",") : "";
  const load = useCallback(async () => {
    setState((s) => ({ ...s, loading: true }));
    const r = await loadRaw({ from, to, only: key ? key.split(",") : undefined });
    setState({ data: build(r), loading: false });
  }, [from, to, key]);
  useEffect(() => { load(); const id = setInterval(load, 120000); return () => clearInterval(id); }, [load]);
  return { ...state, reload: load };
}

// Notification read-state: remembered in this browser only.
const READ_KEY = "platform.notifications.read";
export const getRead = () => { try { return new Set(JSON.parse(localStorage.getItem(READ_KEY) || "[]")); } catch { return new Set(); } };
export const saveRead = (set) => { try { localStorage.setItem(READ_KEY, JSON.stringify([...set].slice(-500))); } catch { /* storage blocked */ } };

export const platformAdmin = {
  addPayment: async (f) => {
    const { data, error } = await supabase.rpc("platform_owner_payment_add", { p_product: f.product, p_client_ref: f.client_ref || null, p_client_name: f.client_name, p_amount: Number(f.amount), p_months: Number(f.months || 1), p_reference: f.reference || null, p_method: f.method || null, p_note: f.note || null, p_paid_on: f.paid_on || null });
    if (error) { console.warn("[platform]", error); throw new Error(plainP(error)); }
    return data;
  },
  helpSet: async (id, status, note) => {
    const { error } = await supabase.rpc("platform_owner_help_set", { p_id: id, p_status: status, p_note: note || null });
    if (error) { console.warn("[platform]", error); throw new Error(plainP(error)); }
  },
  unread: async () => {
    let n = await elimuAdmin.unread();
    try { const { data } = await supabase.rpc("platform_owner_unread"); n += Number(data || 0); } catch { /* not installed */ }
    return n;
  },
};
