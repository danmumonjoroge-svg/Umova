import React, { useCallback, useEffect, useState } from 'react';
import { posSupabase as supabase } from '../../pos-erp/services/posSupabaseClient';
import { money } from '../../pos-erp/utils/loanHelpers';
import { mapFinanceError } from './financeHelpers';

const box = 'bg-white border border-[#E5DFC0] rounded-xl p-3 mb-3 text-[12px] text-[#23382B]';
const input = 'w-full border border-[#E5DFC0] rounded-lg px-2 py-2 mb-2 text-sm';
const Row = ({ label, a, b }) => (
  <tr className="border-t border-[#F0EACF]"><td className="py-1">{label}</td><td className="text-right">{a}</td><td className="text-right text-[#8B8766]">{b}</td></tr>
);

export default function LoanCapacity({ onDone }) {
  const [months, setMonths] = useState(3);
  const [d, setD] = useState(null);
  const [amount, setAmount] = useState('');
  const [purpose, setPurpose] = useState('');
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('fin_erp_assessment', { p_months: months });
    if (error) { setMsg(mapFinanceError(error)); return; }
    setD(data); setAmount(data.offer ? String(data.offer) : '');
  }, [months]);
  useEffect(() => { load(); }, [load]);

  const send = async () => {
    if (!(Number(amount) > 0 && Number(amount) <= d.offer)) return setMsg(`Enter up to ${money(d.offer)}.`);
    if (purpose.trim().length < 5) return setMsg('Say what the money is for.');
    setBusy(true); setMsg('');
    const { data, error } = await supabase.rpc('fin_apply_assessed', { p_amount: Number(amount), p_months: d.months, p_purpose: purpose.trim() });
    setBusy(false);
    if (error) return setMsg(mapFinanceError(error));
    setPurpose(''); setMsg(`Application ${data?.application_id || ''} sent to Umova Finance.`);
    await load(); if (onDone) onDone();
  };

  if (!d) return <div className={box}>{msg || 'Reading your stock and sales…'}</div>;
  const net = (p) => money(d[`${p}revenue`] - d[`${p}cogs`] - d[`${p}expenses`]);
  return (
    <div className={box}>
      <p>{d.applicant.name} · Member {d.applicant.member_no} {d.applicant.phone}</p>
      <p className="mt-2">You can apply for up to</p>
      <p className="text-2xl font-bold">{money(d.offer)}</p>
      <p className="mb-2">Stock movement is {d.trend}{d.change_pct != null && ` (${d.change_pct > 0 ? '+' : ''}${d.change_pct}%)`}.
        {d.arrears_days > 0 && ' Clear your overdue Umova loan first.'}</p>
      <table className="w-full mb-2">
        <thead><tr><th /><th className="text-right">Last 90 days</th><th className="text-right">90 days before</th></tr></thead>
        <tbody>
          <Row label="Revenue" a={money(d.revenue)} b={money(d.prev_revenue)} />
          <Row label="Cost of goods" a={money(d.cogs)} b={money(d.prev_cogs)} />
          <Row label="Expenses" a={money(d.expenses)} b={money(d.prev_expenses)} />
          <Row label="Left over" a={net('')} b={net('prev_')} />
        </tbody>
      </table>
      <p>Stock {money(d.stock_value)}{d.stock_days != null && `, about ${d.stock_days} days of sales`}. Umova savings {money(d.savings)}. Loans fully repaid: {d.loans_repaid}.</p>
      <p className="mb-2">Cashflow supports {money(d.by_cash)}; stock and savings support {money(d.by_stock)}.</p>
      {msg && <p className="font-bold mb-2">{msg}</p>}
      {d.product?.open_application ? <p>You already have an open application.</p> : (
        <>
          <label>Months (up to {d.product?.max_months})
            <input className={input} type="number" min="1" max={d.product?.max_months} value={months} onChange={(e) => setMonths(Number(e.target.value) || 1)} /></label>
          <label>Amount<input className={input} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
          <label>What is it for?<input className={input} maxLength={300} value={purpose} onChange={(e) => setPurpose(e.target.value)} /></label>
          <button type="button" className="w-full rounded-lg bg-[#23382B] text-white py-2 disabled:opacity-50" disabled={busy || !d.offer} onClick={send}>
            {busy ? 'Sending…' : 'Send application'}</button>
        </>
      )}
    </div>
  );
}
