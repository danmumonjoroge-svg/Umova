import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { kes } from '../lib/format.js';
import { useAsync } from '../lib/useAsync.js';

export const periods = () => {
  const t = new Date(), iso = (d) => d.toISOString().slice(0, 10);
  const from = new Date(t.getFullYear(), t.getMonth() - 5, 1), pFrom = new Date(t.getFullYear(), t.getMonth() - 11, 1), pTo = new Date(t.getFullYear(), t.getMonth() - 5, 0);
  return { from: iso(from), to: iso(t), pFrom: iso(pFrom), pTo: iso(pTo) };
};
export default function InsightsPanel() {
  const { data: d, error } = useAsync(async () => {
    const p = periods();
    const [cur, prev] = await Promise.all([api.insights(p.from, p.to), api.insights(p.pFrom, p.pTo)]);
    return { cur, prev };
  }, []);
  const cur = d?.cur;
  const change = cur && d.prev?.total_spend > 0 ? Math.round(((cur.total_spend - d.prev.total_spend) / d.prev.total_spend) * 100) : null;
  return (
    <section className="card" aria-label={t('Your Shopping Insights')}>
      <h2>{t('Your Shopping Insights')}</h2>
      {error && <p className="small muted">{t('Sign in to see your insights.')}</p>}
      {cur && (<>
        <p className="muted small">{t('Total Spent (last 6 months)')}</p>
        <p className="big">{kes(cur.total_spend)} {change != null && <span className={change >= 0 ? 'up' : 'down'}>{change >= 0 ? '▲' : '▼'} {Math.abs(change)}%</span>}</p>
        <dl className="kv"><dt>{t('Orders')}</dt><dd>{cur.completed_orders}</dd><dt>{t('Top Category')}</dt><dd>{cur.top_category?.name || '—'}</dd><dt>{t('Repeat Purchases')}</dt><dd>{cur.repeat_purchase_rate != null ? cur.repeat_purchase_rate + '%' : '—'}</dd></dl>
      </>)}
      <Link className="btn ghost wide" to="/insights">{t('View Full History')}</Link>
    </section>
  );
}
