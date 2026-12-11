// src/pos-erp/pages/MarketReviewsPage.jsx
// Shopper reviews of this shop on Umova Market, with the shop's own numbers. A review can be answered once.
// Reviews come only from shoppers who completed an order; they carry no shopper name or phone.
import React, { useState } from 'react';
import { FitPage, MiniStats, LoadingBlock, EmptyBlock, Notice } from '../components/CardKit';
import { OfflineBanner, useLoad, useOnline, primaryBtn } from '../components/network/networkKit';
import { marketService } from '../services/marketService';
import { usePermissions } from '../navigation/PermissionsContext';
import { mapMarketError } from '../utils/marketHelpers';

function ReviewRow({ r, canReply, onDone }) {
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const send = async () => {
    setBusy(true); setErr(null);
    try { await marketService.replyReview(r.review_id, text.trim()); onDone(); } catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };
  return (
    <article className="bg-white border border-[#E3DBB8] rounded-2xl p-3" data-review>
      <p className="text-[13px] font-bold text-[#23382B]">{'★'.repeat(r.overall)}<span className="text-[#D8D3B8]">{'★'.repeat(5 - r.overall)}</span></p>
      {r.comment && <p className="text-[13px] text-[#3D4A3F] mt-1">“{r.comment}”</p>}
      {r.reply ? <p className="mt-2 text-[12px] text-[#5E6350] border-l-2 border-[#C9A227] pl-2">Your reply: {r.reply}</p>
        : canReply && (<div className="mt-2 space-y-2">
          {err && <Notice tone="bad">{err}</Notice>}
          <input aria-label="Your reply" placeholder="Reply to this review (once)" className="w-full border border-[#E3DBB8] rounded-xl px-3 min-h-[44px] text-sm" value={text} onChange={(e) => setText(e.target.value)} maxLength={500} />
          <button type="button" className={primaryBtn} disabled={busy || text.trim().length < 2} onClick={send}>Send reply</button></div>)}
    </article>
  );
}

export default function MarketReviewsPage() {
  const online = useOnline();
  const { can } = usePermissions();
  const dash = useLoad(() => marketService.dashboard(90), []);
  const d = dash.data;
  const reviews = d?.recent_reviews || [];
  return (
    <FitPage title="Market Reviews" subtitle="What shoppers say about your shop."
      summary={d?.exists ? <MiniStats items={[{ label: 'Rating', value: d.rating?.avg != null ? `${d.rating.avg} (${d.rating.count})` : '—' }, { label: 'To answer', value: d.unreplied, tone: d.unreplied ? 'gold' : 'muted' }, { label: 'Price reports', value: d.price_reports_open, tone: d.price_reports_open ? 'bad' : 'muted' }]} /> : null}>
      {!online && <OfflineBanner />}
      {dash.loading && !d ? <LoadingBlock />
        : dash.error && !d ? <Notice>Could not load reviews. <button type="button" className="underline font-semibold" onClick={dash.reload}>Try again</button></Notice>
        : !d?.exists ? <EmptyBlock>Set up your market shop first (My Market Shop).</EmptyBlock>
        : reviews.length === 0 ? <EmptyBlock>No reviews yet. Shoppers can review after they complete an order.</EmptyBlock>
        : <div className="grid gap-3 sm:grid-cols-2">{reviews.map((r) => <ReviewRow key={r.review_id} r={r} canReply={can('sales.create')} onDone={dash.reload} />)}</div>}
      {d?.exists && (d.frequently_reported || []).length > 0 && (
        <Notice tone="gold">Shoppers often reported the price of: {d.frequently_reported.map((x) => `${x.title} (${x.reports})`).join(', ')}. Check these prices in My Items.</Notice>)}
    </FitPage>
  );
}
