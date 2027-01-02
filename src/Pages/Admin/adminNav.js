import {
  Home, Users, CreditCard, FileText, BarChart3, Settings as SettingsIcon,
  DollarSign, BookOpen, TrendingUp, Activity, Store, Building2, ClipboardList,
  Lock, Package, Wallet, Landmark, MoreHorizontal, GraduationCap, LifeBuoy,
  MessageSquare, Camera, Image as ImageIcon, Link2, ShieldCheck, Scale, CalendarClock, UserCheck, Percent,
} from "lucide-react";

// Single source of truth for Admin navigation. Every `to` is an existing
// route under /admin (see App.js). Modules with `children` also get a
// workspace page at /admin/hub/<key> that shows those children as cards.

export const APPROVER_ROLES = ["admin", "superadmin", "manager"];

export const NAV = [
  { key: "dashboard", label: "Dashboard", icon: Home, to: "dashboard" },
  {
    key: "money", label: "Money", icon: Wallet, blurb: "Receive, pay out and manage cash",
    children: [
      { label: "Payments", to: "payments", icon: DollarSign, desc: "Receive member payments" },
      { label: "Interest on Deposits", to: "interest-on-deposits", icon: Percent, desc: "Calculate, review and post interest", approverOnly: true },
      { label: "Withdrawals", to: "withdrawal", icon: CreditCard, desc: "Pay out member funds" },
      { label: "Cash & Bank", to: "cash-bank", icon: Building2, desc: "Balances and transfers" },
      { label: "Accounts Payable", to: "accounts-payable", icon: ClipboardList, desc: "Bills you owe" },
      { label: "Accounts Receivable", to: "accounts-receivable", icon: FileText, desc: "Money owed to you" },
      { label: "Fixed Assets", to: "fixed-assets", icon: Package, desc: "Assets and depreciation" },
    ],
  },
  {
    key: "loans", label: "Loans", icon: CreditCard, blurb: "From application to repayment",
    children: [
      { label: "Loan Portfolio", to: "loan-portfolio", icon: BarChart3, desc: "Loan book, PAR, products, downloads" },
      { label: "Ledger Loans", to: "loans", icon: BarChart3, desc: "Older ledger-based loan view" },
      { label: "Applications", to: "loan-application", icon: FileText, desc: "New and pending requests" },
      { label: "Applicant Records", to: "applicant-records", icon: UserCheck, desc: "Business and chama money records behind an application" },
      { label: "Assessment", to: "loan-assessment", icon: Scale, desc: "Cashflow, ERP figures, limits" },
      { label: "Guarantors", to: "loan-guarantors", icon: UserCheck, desc: "Cover, pledges and security" },
      { label: "Approval", to: "loan-approval", icon: ClipboardList, desc: "Review and decide" },
      { label: "Disbursement", to: "loan-disbursement", icon: DollarSign, desc: "Release approved loans" },
      { label: "Repayment Desk", to: "loan-repayment-desk", icon: Wallet, desc: "Receive and allocate payments" },
      { label: "Repayments (older loans)", to: "loan-repayments", icon: Wallet, desc: "Loans with no schedule" },
      { label: "Loan Schedule", to: "loan-schedule", icon: BookOpen, desc: "Instalments and dates" },
      { label: "Schedule View", to: "loan-schedule-view", icon: CalendarClock, desc: "One loan: schedule, arrears, cover" },
      { label: "Penalties", to: "loan-penalties", icon: Activity, desc: "Arrears and charges" },
      { label: "Adjustments", to: "loan-adjustments", icon: Activity, desc: "Refinance, restructure, reschedule", approverOnly: true },
    ],
  },
  {
    key: "members", label: "Members", icon: Users, blurb: "Members, statements and messaging",
    children: [
      { label: "Members", to: "members", icon: Users, desc: "Register and manage" },
      { label: "Member Statements", to: "member-statements", icon: FileText, desc: "Statements and PDFs" },
      { label: "WhatsApp Center", to: "whatsapp-center", icon: MessageSquare, desc: "Send statements, receipts and loan notices" },
    ],
  },
  {
    key: "accounting", label: "Accounting", icon: BookOpen, blurb: "Journals and financial statements",
    children: [
      { label: "Journal", to: "journal-entry", icon: BookOpen, desc: "Post and reverse journals" },
      { label: "Trial Balance", to: "trial-balance", icon: BarChart3, desc: "Debits versus credits" },
      { label: "Income Statement", to: "income-statement", icon: TrendingUp, desc: "Income and expenses" },
      { label: "Balance Sheet", to: "balance-sheet", icon: BarChart3, desc: "Assets, liabilities, equity" },
      { label: "Accounting Periods", to: "accounting-periods", icon: Lock, desc: "Open and close periods" },
    ],
  },
  {
    key: "reports", label: "Reports", icon: BarChart3, blurb: "Reports and risk",
    children: [
      { label: "Financial Reports", to: "reports", icon: BarChart3, desc: "Standard reports" },
      { label: "ERP Overview", to: "erp-dashboard", icon: Activity, desc: "Organisation snapshot" },
      { label: "Interest Dashboard", to: "interest-dashboard", icon: TrendingUp, desc: "Interest earned" },
    ],
  },
  {
    key: "pos", label: "POS", icon: Store, blurb: "POS businesses, staff access and the till",
    children: [
      { label: "Approvals", to: "pos-admin", icon: ClipboardList, desc: "Pending businesses and requests", approverOnly: true },
      { label: "POS Businesses", to: "pos-tenants", icon: Building2, desc: "Approve and manage tenants", approverOnly: true },
      { label: "Access Requests", to: "pos-requests", icon: Users, desc: "Staff registration requests", approverOnly: true },
      { label: "POS Terminal", to: "pos", icon: Store, desc: "Scan and sell" },
      { label: "Products", to: "pos/products", icon: Package, desc: "Catalogue and stock" },
      { label: "Goods Receiving", to: "pos/goods-receiving", icon: ClipboardList, desc: "Receive new stock" },
    ],
  },
  {
    key: "erplinks", label: "ERP & Market", icon: Link2, approverOnly: true, blurb: "Connect My Business and Chama customers to Umova Finance; Umova Market staff desk",
    children: [
      { label: "Umova Finance Connections", to: "umova-links", icon: Link2, desc: "Connect a customer to a Finance member", approverOnly: true },
      { label: "Umova Market Staff Desk", to: "market-admin", icon: ShieldCheck, desc: "Shopper IDs, shop verification, problems", approverOnly: true },
    ],
  },
  { key: "chama", label: "Chama", icon: Landmark, to: "chama", approverOnly: true, desc: "Chama oversight" },
  {
    key: "elimu", label: "Elimu", icon: GraduationCap, approverOnly: true, elimuOwnerOnly: true, blurb: "Schools, licences, payments and support",
    children: [
      { label: "Elimu Dashboard", to: "elimu", icon: BarChart3, desc: "Clients, students, payments at a glance", approverOnly: true },
      { label: "Schools", to: "elimu/schools", icon: Building2, desc: "Every client: status, students, licence", approverOnly: true },
      { label: "Payments", to: "elimu/payments", icon: Wallet, desc: "Record and review money received", approverOnly: true },
      { label: "Support Inbox", to: "elimu/support", icon: LifeBuoy, desc: "Messages and help requests from users", approverOnly: true },
      { label: "Elimu Team", to: "elimu/team", icon: Users, desc: "Who may use Elimu management", approverOnly: true },
    ],
  },
  { key: "stories", label: "Stories & Videos", icon: Camera, to: "stories", desc: "Financial, Chama, POS and Elimu stories" },
  { key: "site-photos", label: "Site Photos", icon: ImageIcon, to: "site-photos", approverOnly: true, desc: "Photos on the public homepage" },
  { key: "settings", label: "Settings", icon: SettingsIcon, to: "settings", desc: "System settings" },
];

// What the "More" tab lists.
export const MORE_KEYS = ["members", "accounting", "reports", "pos", "erplinks", "chama", "elimu", "stories", "site-photos", "settings"];

export const MORE_MODULE = { key: "more", label: "More", icon: MoreHorizontal };

export const hubPath = (key) => `/admin/hub/${key}`;
export const adminPath = (to) => `/admin/${to}`;

// Hides approver-only modules AND approver-only children for everyone else.
// Elimu management is shown only to people on the Elimu owners list (not to every Finance admin): pass elimuOwner=true for them.
export const visibleNav = (isApprover, elimuOwner = false) =>
  NAV.filter((n) => (!n.approverOnly || isApprover) && (!n.elimuOwnerOnly || elimuOwner)).map((n) =>
    n.children ? { ...n, children: n.children.filter((c) => !c.approverOnly || isApprover) } : n
  );
export const moduleByKey = (key) => NAV.find((n) => n.key === key);

// Which module owns this pathname (null = unknown).
export function moduleForPath(pathname, nav = NAV) {
  const hub = pathname.match(/^\/admin\/hub\/([^/]+)/);
  if (hub) return hub[1] === "more" ? MORE_MODULE : nav.find((n) => n.key === hub[1]) || null;
  for (const n of nav) {
    if (n.children) {
      if (n.children.some((c) => pathname === adminPath(c.to) || pathname.startsWith(adminPath(c.to) + "/"))) return n;
    } else if (pathname === adminPath(n.to) || pathname.startsWith(adminPath(n.to) + "/")) {
      return n;
    }
  }
  return null;
}

// Best (longest) child match for a pathname inside a module — so
// /admin/pos/products highlights "Products", not "POS Terminal".
export function childForPath(module, pathname) {
  if (!module?.children) return null;
  let best = null;
  for (const c of module.children) {
    const p = adminPath(c.to);
    if ((pathname === p || pathname.startsWith(p + "/")) && (!best || p.length > adminPath(best.to).length)) best = c;
  }
  return best;
}
