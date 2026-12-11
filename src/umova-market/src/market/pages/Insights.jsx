import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { api } from '../api/index.js';
import { useAsync } from '../lib/useAsync.js';
import { kes } from '../lib/format.js';

const iso = (d) => d.toISOString().slice(0, 10);
function Bars({ rows, label, value }) {
  const max = Math.max(1, ...rows.map((r) => r[value]));
  return <svg viewBox={`0 0 300 ${rows.length * 24 + 6}`} role="img" aria-label={t('Spending chart')} className="bars">{rows.map((r, i) => (
    <g key={i}><text x="0" y={i * 24 + 16} fontSize="11">{r[label]}</text><rect x="90" y={i * 24 + 5} width={(r[value] / max) * 150} height="14" rx="3" fill="#1F6B45" /><text x={96 + (r[value] / max) * 150} y={i * 24 + 16} fontSize="11">{kes(r[value])}</text></g>))}</svg>;
}
export default function Insights() {
  const [days, setDays] = useState(180);
  const { data: d, error } = useAsync(() => { const t = new Date(); return api.insights(iso(new Date(t.getTime() - days * 864e5)), iso(t)); }, [days]);
  return (
    <main className="page">
      <h1>{t('My Shopping Insights')}</h1><p className="muted small">{t('Private to you. Based on completed orders only.')}</p>
      <label>{t('Period')} <select value={days} onChange={(e) => setDays(+e.target.value)}><option value={30}>{t('Last 30 days')}</option><option value={90}>{t('Last 3 months')}</option><option value={180}>{t('Last 6 months')}</option><option value={365}>{t('Last 12 months')}</option></select></label>
      {error && <p className="warn">{t('Sign in to see your insights.')}</p>}
      {d && (<>
        <div className="kpis"><div className="card"><p className="muted small">{t('Spent')}</p><p className="big">{kes(d.total_spend)}</p></div><div className="card"><p className="muted small">{t('Orders')}</p><p className="big">{d.completed_orders}</p></div>
          <div className="card"><p className="muted small">{t('Average order')}</p><p className="big">{d.average_order_value != null ? kes(d.average_order_value) : '—'}</p></div><div className="card"><p className="muted small">{t('Repeat purchases')}</p><p className="big">{d.repeat_purchase_rate != null ? d.repeat_purchase_rate + '%' : '—'}</p></div></div>
        <section className="card"><h2>{t('Savings')}</h2><p>{t('Discounts you received:')} <b>{kes(d.discount_savings)}</b></p><p>{t('Estimated savings:')} <b>{kes(d.estimated_savings)}</b></p><p className="muted small">{d.estimated_savings_note}</p></section>
        <section className="card"><h2>{t('By category')}</h2><Bars rows={d.by_category || []} label="name" value="spend" /></section>
        <section className="card"><h2>{t('By month')}</h2><Bars rows={d.by_month || []} label="month" value="spend" /></section>
        <section className="card"><h2>{t('Items you buy often')}</h2><ul className="plainlist">{(d.frequent_products || []).map((p) => <li key={p.title} className="row"><span>{p.title}</span><span className="muted small">{p.times} times{p.avg_interval_days ? ` · about every ${p.avg_interval_days} days` : ''}</span></li>)}</ul></section>
      </>)}
    </main>
  );
}
