import React, { useEffect, useState } from "react";
import { supabase } from "../../supabaseClient";

export default function ErpSnapshot({ applicationId }) {
  const [s, setS] = useState(null);
  useEffect(() => {
    setS(null);
    if (applicationId) supabase.from("erp_loan_snapshots").select("snapshot").eq("application_id", applicationId)
      .maybeSingle().then(({ data }) => setS(data?.snapshot || null));
  }, [applicationId]);
  if (!s) return null;
  const k = (v) => `KES ${Number(v || 0).toLocaleString()}`;
  return (
    <p>POS figures at application: supported amount {k(s.offer)}; monthly net {k(s.monthly_net)}; stock {k(s.stock_value)};
      movement {s.trend} {s.change_pct != null && `(${s.change_pct}%)`}; savings {k(s.savings)}; arrears {s.arrears_days} days.</p>
  );
}
