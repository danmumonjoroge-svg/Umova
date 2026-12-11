// src/pos-erp/components/network/CompareSheet.jsx
// Side-by-side offers (2 to 4) at ONE quantity. Every number and every "best" mark comes from the server (network_compare_offers):
// nothing is worked out here. Deliberately NO overall winner: price is only some of the rows. An offer that cannot be bought at the
// quantity says so ("below the smallest order, needs N") and never wins a price row.
import React, { useEffect, useState } from 'react';
import Sheet from '../workspace/Sheet';
import { LoadingBlock, Notice } from '../CardKit';
import { networkService } from '../../services/networkService';
import { deliveryText, mapNetworkError, money, perUnitText, problemText, qtyText, stockBand } from '../../utils/networkHelpers';

export default function CompareSheet({ offerIds, quantity, onPick, onClose }) {
  const [state, setState] = useState({ loading: true, error: null, offers: [] });

  useEffect(() => {
    let live = true;
    setState({ loading: true, error: null, offers: [] });
    networkService.compareOffers(offerIds, quantity)
      .then((r) => { if (live) setState({ loading: false, error: null, offers: r?.offers || [] }); })
      .catch((e) => { if (live) setState({ loading: false, error: mapNetworkError(e).message, offers: [] }); });
    return () => { live = false; };
  }, [offerIds.join(','), quantity]);   // eslint-disable-line react-hooks/exhaustive-deps

  const offers = state.offers;
  const rows = [
    { label: quantity ? `Estimated cost for ${qtyText(quantity)}` : 'Estimated cost (smallest order)',
      get: (o) => problemText(o.problem, o.qty_needed) || (o.est_total == null ? 'Ask for price' : money(o.est_total)), mark: 'total' },
    { label: 'Price each', get: (o) => (o.problem || o.price == null ? '—' : `${money(o.price)}${o.tier_min_qty ? ` (from ${qtyText(o.tier_min_qty)})` : ''}`) },
    { label: 'Cost per kg / L / piece', get: (o) => perUnitText(o.price_per_base, o.base_dimension) || '—', mark: 'per_base' },
    { label: 'Delivery time', get: (o) => deliveryText(o.delivery_days), mark: 'delivery' },
    { label: 'Smallest order', get: (o) => qtyText(o.min_order_qty), mark: 'moq' },
    { label: 'Delivery fee', get: (o) => (Number(o.delivery_fee) > 0 ? money(o.delivery_fee) : 'None') },
    { label: 'Stock', get: (o) => stockBand(o.stock)?.label || 'Not shown' },
  ];
  const cols = { gridTemplateColumns: `repeat(${Math.max(offers.length, 1)}, minmax(0, 1fr))` };

  return (
    <Sheet title="Compare offers" onClose={onClose}>
      {state.loading && <LoadingBlock text="Comparing…" />}
      {state.error && <Notice tone="bad">{state.error}</Notice>}
      {!state.loading && !state.error && (
        <>
          <p className="text-[11.5px] text-[#8B8766] mb-2">A gold dot marks the best on that line. Choose by what matters to you, not price alone.</p>
          <div className="grid gap-2" style={cols}>
            {offers.map((o) => (
              <div key={o.offer_id} className="min-w-0 rounded-xl border border-[#E3DBB8] bg-[#FFFDF4] p-2">
                <p className="text-[12px] font-bold text-[#23382B] leading-tight line-clamp-2 break-words">{o.supplier_name}</p>
                <p className="text-[10.5px] text-[#8B8766] line-clamp-1 break-words">{o.product_name}</p>
              </div>
            ))}
          </div>
          {rows.map((r) => (
            <div key={r.label} className="mt-2">
              <p className="text-[10px] font-bold uppercase tracking-wide text-[#A29E80] mb-0.5">{r.label}</p>
              <div className="grid gap-2" style={cols}>
                {offers.map((o) => (
                  <div key={o.offer_id} className="min-w-0 text-[12.5px] font-semibold text-[#23382B] break-words">
                    {r.mark && o.best?.[r.mark] && <span className="inline-block w-2 h-2 rounded-full bg-[#C9A227] mr-1 align-middle" aria-label="best" />}{r.get(o)}
                  </div>
                ))}
              </div>
            </div>
          ))}
          <div className="grid gap-2 mt-4" style={cols}>
            {offers.map((o) => (
              <button key={o.offer_id} type="button" onClick={() => onPick(o)} className="min-h-[44px] rounded-xl bg-[#1F6B45] text-white text-[12.5px] font-bold border-b-2 border-[#C9A227]">View</button>
            ))}
          </div>
        </>
      )}
    </Sheet>
  );
}
