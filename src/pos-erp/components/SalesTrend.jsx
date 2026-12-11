// src/pos-erp/components/SalesTrend.jsx
//
// The dashboard's sales chart with a picker: 7 days / 30 days / 12 weeks / 12 months.
// Display only. "7 days" reuses the numbers the dashboard already loaded; the other views read once
// (salesTrendService, read-only) the first time they are chosen. The choice is remembered on this phone.

import React, { useEffect, useMemo, useState } from 'react';
import { salesTrendService } from '../services/salesTrendService';

const VIEWS = [
  { key: 'days7', label: '7 days', title: 'Last 7 days' },
  { key: 'days30', label: '30 days', title: 'Last 30 days' },
  { key: 'weeks12', label: 'Weeks', title: 'Last 12 weeks' },
  { key: 'months12', label: 'Months', title: 'Last 12 months' },
];
const STORE_KEY = 'umova_dash_sales_view';
const fmt = (n) => `KES ${Math.round(Number(n || 0)).toLocaleString()}`;
const compact = (n) => (n >= 1e6 ? `${(n / 1e6).toFixed(1)}M` : n >= 1e3 ? `${Math.round(n / 100) / 10}k` : String(Math.round(n)));

function readSaved() { try { const v = window.localStorage.getItem(STORE_KEY); return VIEWS.some((x) => x.key === v) ? v : 'days7'; } catch { return 'days7'; } }
function save(v) { try { window.localStorage.setItem(STORE_KEY, v); } catch { /* private mode: fine */ } }

export default function SalesTrend({ tenantId, weekValues }) {
  const [view, setView] = useState(readSaved);
  const [cache, setCache] = useState({});      // view -> { buckets, partial }
  const [failed, setFailed] = useState(null);  // view that could not load
  const [picked, setPicked] = useState(null);  // index of the bar the owner tapped

  useEffect(() => {
    if (view === 'days7' || cache[view] || !tenantId) return undefined;
    let live = true;
    setFailed(null);
    salesTrendService.getSalesTrend({ tenantId, view })
      .then((r) => { if (live) setCache((c) => ({ ...c, [view]: r })); })
      .catch(() => { if (live) setFailed(view); });
    return () => { live = false; };
  }, [view, tenantId, cache]);

  const data = useMemo(() => {
    if (view === 'days7') {
      if (!weekValues) return null;
      const buckets = weekValues.map((v, i) => {
        const d = new Date(); d.setDate(d.getDate() - (weekValues.length - 1 - i));
        return { key: String(i), label: d.toLocaleDateString(undefined, { weekday: 'short' }).slice(0, 2), long: d.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'short' }), total: v };
      });
      return { buckets, partial: false };
    }
    return cache[view] || null;
  }, [view, weekValues, cache]);

  const choose = (k) => { setView(k); setPicked(null); save(k); };
  const info = VIEWS.find((v) => v.key === view);
  const values = data ? data.buckets.map((b) => b.total) : [];
  const total = values.reduce((a, v) => a + v, 0);
  const max = Math.max(...values, 1);
  const best = values.length ? values.indexOf(Math.max(...values)) : -1;
  const avg = values.length ? total / values.length : 0;
  const per = view === 'months12' ? 'month' : view === 'weeks12' ? 'week' : 'day';
  const dense = values.length > 12;
  const shown = picked != null && data ? data.buckets[picked] : null;

  return (
    <div className="mt-4 pt-3 border-t border-white/15">
      <div className="flex items-center justify-between gap-2 mb-2">
        <div className="text-[11px] font-bold uppercase tracking-wider text-white/70">Sales</div>
        <div role="tablist" aria-label="Sales period" className="flex bg-white/10 rounded-full p-0.5">
          {VIEWS.map((v) => (
            <button key={v.key} role="tab" aria-selected={view === v.key} onClick={() => choose(v.key)}
              className={`px-2.5 py-1 rounded-full text-[11px] font-bold transition-colors ${view === v.key ? 'bg-[#E8C65A] text-[#17553A]' : 'text-white/75'}`}>
              {v.label}
            </button>
          ))}
        </div>
      </div>

      <div className="flex items-end justify-between gap-2">
        <div className="min-w-0">
          <div className="text-[11px] text-white/60">{shown ? shown.long : info.title}</div>
          <div className="text-[15px] font-extrabold leading-tight">{data ? fmt(shown ? shown.total : total) : '…'}</div>
        </div>
        {data && !shown && <div className="text-[11px] text-white/60 text-right shrink-0">Average {fmt(avg)} / {per}</div>}
      </div>

      {data ? (
        <div className={`flex items-end justify-between ${dense ? 'gap-[3px]' : 'gap-2'} h-[96px] mt-2`}>
          {data.buckets.map((b, i) => {
            const isNow = i === data.buckets.length - 1;
            const h = Math.max((b.total / max) * 100, b.total > 0 ? 8 : 3);
            const on = picked === i;
            return (
              <button key={b.key} type="button" onClick={() => setPicked(on ? null : i)} aria-label={`${b.long}: ${fmt(b.total)}`}
                className="flex-1 min-w-0 h-full flex flex-col items-center justify-end focus:outline-none">
                <div className="w-full flex items-end justify-center h-full">
                  <div className={`w-full ${dense ? 'max-w-[14px]' : 'max-w-[26px]'} rounded-t-md ${on ? 'bg-white' : isNow ? 'bg-[#E8C65A]' : b.total > 0 ? 'bg-white/45' : 'bg-white/15'}`}
                    style={{ height: `${h}%`, outline: b.total > 0 && i === best && !isNow && !on ? '1.5px solid #E8C65A' : 'none' }} />
                </div>
                <div className={`text-[9.5px] mt-1 font-semibold truncate max-w-full ${isNow ? 'text-[#E8C65A]' : 'text-white/60'} ${dense && i % 3 !== (data.buckets.length - 1) % 3 ? 'invisible' : ''}`}>{b.label}</div>
              </button>
            );
          })}
        </div>
      ) : (
        <div className="h-[96px] flex items-center justify-center text-white/60 text-sm">
          {failed === view ? (
            <span>Couldn’t load this view. <button className="underline font-bold" onClick={() => { setFailed(null); setCache((c) => ({ ...c })); }}>Try again</button></span>
          ) : 'Loading…'}
        </div>
      )}
      <div className="flex justify-between text-[10.5px] text-white/50 mt-1">
        <span>Tap a bar to see its amount{best >= 0 && values[best] > 0 ? ` · best: ${compact(values[best])}` : ''}</span>
        {data?.partial && <span>Showing the latest records only</span>}
      </div>
    </div>
  );
}
