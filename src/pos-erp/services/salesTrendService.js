// src/pos-erp/services/salesTrendService.js
//
// READ-ONLY. Feeds the dashboard's "Sales" chart when the owner picks a longer view than 7 days
// (30 days / 12 weeks / 12 months). It uses the SAME rule as reportsService's live day total:
// lb_sales of this tenant with status COMPLETED or PARTIALLY_REFUNDED, summed by total_amount, and the same
// day (UTC date of created_at) the 7-day strip already uses -- so the numbers line up with it.
// It writes nothing and changes no other service.

import { posSupabase as supabase } from './posSupabaseClient';

const PAGE = 1000;
const MAX_PAGES = 30; // safety stop: 30,000 sales in one view is far beyond a small shop

const iso = (d) => d.toISOString().slice(0, 10);
const addDays = (d, n) => { const x = new Date(d.getTime()); x.setUTCDate(x.getUTCDate() + n); return x; };
const startOfToday = () => new Date(`${iso(new Date())}T00:00:00Z`);
const SHORT_MONTH = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** Builds the empty buckets (oldest first, current one last) for a view. */
export function buildBuckets(view) {
  const today = startOfToday();
  const out = [];
  if (view === 'days30') {
    for (let i = 29; i >= 0; i--) {
      const d = addDays(today, -i);
      out.push({ key: iso(d), from: iso(d), label: String(d.getUTCDate()), long: `${d.getUTCDate()} ${SHORT_MONTH[d.getUTCMonth()]}`, total: 0 });
    }
  } else if (view === 'weeks12') {
    const dow = (today.getUTCDay() + 6) % 7; // Monday = 0
    const thisMonday = addDays(today, -dow);
    for (let i = 11; i >= 0; i--) {
      const m = addDays(thisMonday, -7 * i);
      out.push({ key: iso(m), from: iso(m), label: `${m.getUTCDate()}/${m.getUTCMonth() + 1}`, long: `Week of ${m.getUTCDate()} ${SHORT_MONTH[m.getUTCMonth()]}`, total: 0 });
    }
  } else { // months12
    for (let i = 11; i >= 0; i--) {
      const d = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth() - i, 1));
      out.push({ key: iso(d), from: iso(d), label: SHORT_MONTH[d.getUTCMonth()], long: `${SHORT_MONTH[d.getUTCMonth()]} ${d.getUTCFullYear()}`, total: 0 });
    }
  }
  return out;
}

function bucketKeyFor(view, day) { // day = 'YYYY-MM-DD'
  if (view === 'days30') return day;
  if (view === 'months12') return `${day.slice(0, 7)}-01`;
  const d = new Date(`${day}T00:00:00Z`);
  return iso(addDays(d, -((d.getUTCDay() + 6) % 7)));
}

export const salesTrendService = {
  /** @returns {Promise<{buckets: Array<{key,label,long,total}>, partial: boolean}>} */
  async getSalesTrend({ tenantId, view }) {
    const buckets = buildBuckets(view);
    const index = new Map(buckets.map((b, i) => [b.key, i]));
    const fromDate = buckets[0].from;
    let partial = false;
    for (let page = 0; ; page++) {
      if (page >= MAX_PAGES) { partial = true; break; }
      const { data, error } = await supabase
        .from('lb_sales')
        .select('created_at, total_amount')
        .eq('tenant_id', tenantId)
        .in('status', ['COMPLETED', 'PARTIALLY_REFUNDED'])
        .gte('created_at', `${fromDate}T00:00:00`)
        .order('created_at', { ascending: true })
        .range(page * PAGE, page * PAGE + PAGE - 1);
      if (error) throw error;
      for (const s of data || []) {
        const i = index.get(bucketKeyFor(view, String(s.created_at).slice(0, 10)));
        if (i != null) buckets[i].total += Number(s.total_amount || 0);
      }
      if (!data || data.length < PAGE) break;
    }
    return { buckets, partial };
  },
};
