// ============================================================================
// FILE: src/Pages/Admin/ownerMenu.js
// The ONE list of what the platform owner's console contains. OwnerNav draws it on every owner page, and your admin sidebar can read the
// same list so the two never disagree. Only owner things live here: clients, licences, money, approvals and help requests. Nothing that
// a client does in their own app (selling, stock, goods received, fees, attendance...) belongs in this list.
// Adjust the paths to match App.js.
// ============================================================================
export const OWNER_ROUTES = {
  dashboard: "/admin/platform", subscriptions: "/admin/platform/subscriptions", payments: "/admin/platform/payments",
  notifications: "/admin/platform/notifications", help: "/admin/platform/help",
  elimu: "/admin/elimu", elimuSchools: "/admin/elimu/schools", elimuPayments: "/admin/elimu/payments", elimuSupport: "/admin/elimu/support", elimuTeam: "/admin/elimu/team",
  elimuWorkspace: "/school",
  posHub: "/admin/pos", posTenants: "/admin/pos-tenants", posRequests: "/admin/pos-requests", posApp: "/pos",
  chama: "/admin/chama", chamaApp: "/chama", chamaLicence: "/platform-admin",
};
const R = OWNER_ROUTES;

// `external` links open the client's own app in a new tab, so the owner console stays exactly where it was.
export const OWNER_MENU = [
  { key: "platform", label: "Platform", base: R.dashboard, to: R.dashboard, external: [], sections: [
    { label: "Overview", to: R.dashboard, exact: true }, { label: "Subscriptions", to: R.subscriptions }, { label: "Payments", to: R.payments },
    { label: "Notifications", to: R.notifications }, { label: "Help centre", to: R.help }] },
  { key: "elimu", label: "Elimu", base: R.elimu, to: R.elimu, external: [{ label: "Open Elimu workspace", href: R.elimuWorkspace }], sections: [
    { label: "Overview", to: R.elimu, exact: true }, { label: "Schools", to: R.elimuSchools }, { label: "Payments", to: R.elimuPayments },
    { label: "Support inbox", to: R.elimuSupport }, { label: "Team", to: R.elimuTeam }] },
  { key: "pos", label: "My Business", base: R.posHub, to: R.posHub, external: [{ label: "Open My Business app", href: R.posApp }], sections: [
    { label: "Overview", to: R.posHub, exact: true }, { label: "Businesses", to: R.posTenants }, { label: "Staff requests", to: R.posRequests }] },
  { key: "chama", label: "Chama", base: R.chama, to: R.chama, external: [{ label: "Open Chama app", href: R.chamaApp }, { label: "Licence manager", href: R.chamaLicence }], sections: [] },
];
