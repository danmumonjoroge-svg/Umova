import React, { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { Landmark, ArrowRight } from "lucide-react";
import { posSupabase } from "../services/posSupabaseClient";
import { usePermissions } from "../navigation/PermissionsContext";
import { ROUTE_PERMISSIONS } from "../navigation/navConfig";

const kes = (n) => `KES ${Number(n || 0).toLocaleString(undefined, { maximumFractionDigits: 0 })}`;

// Umova Finance loan summary. The database works out the figure (fin_erp_assessment, phase76).
export default function LoanCard() {
  const { canAny } = usePermissions();
  const allowed = canAny(ROUTE_PERMISSIONS.finance);
  const [d, setD] = useState(null);
  useEffect(() => {
    if (allowed) posSupabase.rpc("fin_erp_assessment", { p_months: 3 }).then(({ data }) => setD(data));
  }, [allowed]);
  if (!allowed) return null;

  let title = "Apply for a loan from Umova Finance";
  let detail = "See your connection, loans and how much you can apply for";
  if (d?.product?.open_application) {
    title = "Your loan application is with Umova Finance";
    detail = "Open to follow its progress";
  } else if (d) {
    title = d.offer > 0 ? `You can apply for up to ${kes(d.offer)}` : "No loan amount available yet";
    detail = `${d.offer > 0 ? `Over ${d.months} month${d.months === 1 ? "" : "s"}. ` : ""}Stock movement: ${d.trend}. Stock value: ${kes(d.stock_value)}.`;
  }

  return (
    <Link to="/pos/finance" className="flex items-center justify-between gap-3 bg-white border border-slate-200 rounded-2xl p-5 mb-6">
      <div className="flex items-center gap-3">
        <Landmark size={18} className="text-emerald-700 shrink-0" />
        <div>
          <div className="font-semibold text-slate-800">{title}</div>
          <div className="text-xs text-slate-500">{detail}</div>
        </div>
      </div>
      <ArrowRight size={16} className="text-slate-400 shrink-0" />
    </Link>
  );
}
