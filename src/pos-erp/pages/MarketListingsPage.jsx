// src/pos-erp/pages/MarketListingsPage.jsx
// My Market Products: the items this shop has chosen to sell on Umova Market. Reuses the existing items (productService): no second product list.
// The selling price always comes from My Items; the exact stock is never shown to shoppers (they only see whether an item can be bought).
// Pausing or removing a product here never touches the item, its stock or any past order.
import React, { useEffect, useRef, useState } from 'react';
import { ImageIcon, RefreshCw } from 'lucide-react';
import { FitPage, AddButton, SearchBox, MiniStats, DataCard, IconTile, TextBtn, Notice, LoadingBlock, EmptyBlock } from '../components/CardKit';
import Sheet, { fieldClass } from '../components/workspace/Sheet';
import { Field, OfflineBanner, primaryBtn, ghostBtn, useLoad, useOnline } from '../components/network/networkKit';
import { marketService } from '../services/marketService';
import { productService } from '../services/productService';
import { usePermissions } from '../navigation/PermissionsContext';
import { mapMarketError, money, rowsFromTiers, suggestKey, tiersFromRows, whyHidden } from '../utils/marketHelpers';

function PickProduct({ publishedTitles, onPick, onClose }) {
  const [text, setText] = useState('');
  const [q, setQ] = useState('');
  useEffect(() => { const t = setTimeout(() => setQ(text.trim()), 300); return () => clearTimeout(t); }, [text]);
  const list = useLoad(() => productService.getAll({ activeOnly: true, search: q || undefined, limit: 30 }), [q]);
  const rows = list.data?.data || [];
  return (
    <Sheet title="Choose an item to sell" onClose={onClose}>
      <SearchBox value={text} onChange={setText} placeholder="Search your items…" />
      <div className="mt-3 space-y-2">
        {list.loading && !list.data ? <LoadingBlock /> : list.error ? <Notice>Could not load your items.</Notice> : rows.length === 0 ? <EmptyBlock>No items found.</EmptyBlock>
          : rows.map((p) => (
            <button key={p.id} type="button" onClick={() => onPick(p)} className="w-full flex items-center gap-3 text-left min-h-[56px] rounded-xl border border-[#E3DBB8] bg-white px-3">
              <IconTile icon={ImageIcon} src={p.image_url} tone="gold" />
              <span className="min-w-0 flex-1"><span className="block text-[13px] font-bold text-[#23382B] truncate">{p.name}</span>
                <span className="block text-[11px] text-[#8B8766]">{money(p.selling_price)}{publishedTitles.has(p.name) ? ' · already on the market' : ''}</span></span>
            </button>))}
      </div>
    </Sheet>
  );
}

function PublishForm({ product, onClose, onSaved }) {
  const cats = useLoad(() => marketService.categories(), []);
  const [category, setCategory] = useState('');
  const [title, setTitle] = useState(product.name || '');
  const [brand, setBrand] = useState('');
  const [pack, setPack] = useState('');
  const [minQty, setMinQty] = useState('1');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const list = Array.isArray(cats.data) ? cats.data : cats.data?.items || [];
  const save = async () => {
    setErr(null);
    if (!category) return setErr('Choose a category so shoppers can find it.');
    if (!(Number(minQty) > 0)) return setErr('The smallest order must be more than zero.');
    if (!(Number(product.selling_price) > 0)) return setErr('Set a selling price for this item in My Items first.');
    setBusy(true);
    try {
      await marketService.publish({ productId: product.id, category, title: title.trim(), brand: brand.trim(), packSize: pack.trim(), productKey: suggestKey(title, pack), minQty: Number(minQty) });
      onSaved(); onClose();
    } catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };
  return (
    <Sheet title="Sell on Umova Market" onClose={onClose}>
      <p className="text-[12px] text-[#6F7461] mb-3">Shoppers will see the name, price and pack size below. Your stock count, cost and codes stay private. The price is the selling price in My Items ({money(product.selling_price)}).</p>
      {err && <Notice tone="bad">{err}</Notice>}
      <Field label="Name shoppers see"><input aria-label="Name shoppers see" className={fieldClass} value={title} onChange={(e) => setTitle(e.target.value)} maxLength={120} /></Field>
      <Field label="Category"><select aria-label="Category" className={fieldClass} value={category} onChange={(e) => setCategory(e.target.value)}><option value="">Choose…</option>{list.map((c) => <option key={c.slug} value={c.slug}>{c.name}</option>)}</select></Field>
      <div className="grid grid-cols-2 gap-2">
        <Field label="Brand (optional)"><input aria-label="Brand" className={fieldClass} value={brand} onChange={(e) => setBrand(e.target.value)} /></Field>
        <Field label="Pack size (optional)" hint="e.g. 5L, 2kg"><input aria-label="Pack size" className={fieldClass} value={pack} onChange={(e) => setPack(e.target.value)} /></Field>
      </div>
      <Field label="Smallest order"><input aria-label="Smallest order" inputMode="decimal" className={fieldClass} value={minQty} onChange={(e) => setMinQty(e.target.value)} /></Field>
      <button type="button" className={primaryBtn} disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Sell this item'}</button>
    </Sheet>
  );
}

function TiersSheet({ listing, onClose, onSaved }) {
  const [rows, setRows] = useState(() => { const r = rowsFromTiers(listing.tiers); return r.length ? r : [{ minQty: '', price: '', kind: 'BULK' }]; });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const set = (i, k, v) => setRows((rs) => rs.map((r, j) => (j === i ? { ...r, [k]: v } : r)));
  const save = async () => {
    setErr(null);
    const res = tiersFromRows(rows, listing.retail_price);
    if (res.error) return setErr(res.error);
    setBusy(true);
    try { await marketService.setTiers(listing.listing_id, res.tiers); onSaved(); onClose(); } catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };
  return (
    <Sheet title="Bulk prices" onClose={onClose}>
      <p className="text-[13px] font-bold text-[#23382B]">{listing.title}</p>
      <p className="text-[12px] text-[#6F7461] mb-3">Normal price {money(listing.retail_price)}. From a bigger quantity, every unit gets the lower price. Leave empty for none.</p>
      {err && <Notice tone="bad">{err}</Notice>}
      {rows.map((r, i) => (
        <div key={i} className="grid grid-cols-[1fr_1fr_auto] gap-2 mb-2">
          <input aria-label={`From quantity ${i + 1}`} placeholder="From qty" inputMode="decimal" className={fieldClass} value={r.minQty} onChange={(e) => set(i, 'minQty', e.target.value)} />
          <input aria-label={`Price each ${i + 1}`} placeholder="Price each" inputMode="decimal" className={fieldClass} value={r.price} onChange={(e) => set(i, 'price', e.target.value)} />
          <select aria-label={`Kind ${i + 1}`} className={fieldClass} value={r.kind} onChange={(e) => set(i, 'kind', e.target.value)}><option value="BULK">Bulk</option><option value="WHOLESALE">Wholesale</option></select>
        </div>))}
      <button type="button" className={ghostBtn + ' mb-3'} onClick={() => setRows((rs) => [...rs, { minQty: '', price: '', kind: 'BULK' }])}>Add another bulk price</button>
      <button type="button" className={primaryBtn} disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save bulk prices'}</button>
    </Sheet>
  );
}

export default function MarketListingsPage() {
  const online = useOnline();
  const { can } = usePermissions();
  const canManage = can('products.manage');
  const list = useLoad(() => marketService.myListings(), []);
  const [picking, setPicking] = useState(false);
  const [publishing, setPublishing] = useState(null);
  const [tiering, setTiering] = useState(null);
  const [busyId, setBusyId] = useState(null);
  const [err, setErr] = useState(null);
  const [note, setNote] = useState(null);
  const rows = Array.isArray(list.data) ? list.data : [];
  const onShow = rows.filter((r) => r.on_show).length;
  const titles = new Set(rows.map((r) => r.title));

  const fileRef = useRef(null);
  const [photoFor, setPhotoFor] = useState(null);
  const pickPhoto = (r) => { setPhotoFor(r); setErr(null); setNote(null); fileRef.current?.click(); };
  const onFile = async (e) => {
    const file = e.target.files?.[0]; e.target.value = ''; const r = photoFor; if (!file || !r) return;
    setBusyId(r.listing_id);
    try { await marketService.uploadPhoto(r.listing_id, file); setNote('Picture saved.'); await list.reload(); } catch (x) { setErr(mapMarketError(x).message); } finally { setBusyId(null); setPhotoFor(null); }
  };
  const dropPhoto = async (r) => {
    setBusyId(r.listing_id); setErr(null);
    try { await marketService.removePhoto(r.listing_id); await list.reload(); } catch (x) { setErr(mapMarketError(x).message); } finally { setBusyId(null); }
  };
  const toggle = async (r) => {
    if (busyId) return; setBusyId(r.listing_id); setErr(null);
    try { await marketService.setPublished(r.listing_id, !r.published); await list.reload(); } catch (e) { setErr(mapMarketError(e).message); } finally { setBusyId(null); }
  };
  const sync = async () => {
    setErr(null); setNote(null);
    try { const r = await marketService.syncPrices(); setNote(r?.changed ? `${r.changed} price${r.changed === 1 ? '' : 's'} updated from My Items.` : 'Prices are already up to date.'); await list.reload(); } catch (e) { setErr(mapMarketError(e).message); }
  };

  return (
    <FitPage title="My Market Products" subtitle="Items you sell on Umova Market."
      action={canManage ? <AddButton onClick={() => setPicking(true)} label="Sell an item" /> : null}
      summary={<MiniStats items={[{ label: 'On the market', value: onShow, tone: 'good' }, { label: 'Hidden', value: rows.length - onShow, tone: rows.length - onShow ? 'gold' : 'muted' }]} />}>
      {!online && <OfflineBanner />}
      {err && <Notice tone="bad">{err}</Notice>}
      {note && <Notice tone="good">{note}</Notice>}
      {canManage && rows.length > 0 && <button type="button" className={ghostBtn + ' mb-3'} onClick={sync} disabled={!online}><RefreshCw size={14} /> Update prices from My Items</button>}
      {list.loading && !list.data ? <LoadingBlock />
        : list.error && !list.data ? <Notice>Could not load your products. <button type="button" className="underline font-semibold" onClick={list.reload}>Try again</button></Notice>
        : rows.length === 0 ? <EmptyBlock>You have not put anything on the market yet. Tap “Sell an item”.</EmptyBlock>
        : <div className="grid gap-2">{rows.map((r) => (
          <DataCard key={r.listing_id} title={r.title} subtitle={r.on_show ? 'Shoppers can see this' : whyHidden(r.why_hidden) || 'Hidden'} pill={r.on_show ? { tone: 'good', label: 'On the market' } : { tone: 'warn', label: 'Hidden' }}
            big={{ value: money(r.retail_price) }} metrics={r.tiers?.length ? [{ label: 'Bulk prices', value: String(r.tiers.length) }] : undefined}
            actions={canManage ? (<>
              <TextBtn onClick={() => toggle(r)} disabled={busyId === r.listing_id}>{r.published ? 'Pause' : 'Show again'}</TextBtn>
              <TextBtn onClick={() => setTiering(r)}>Bulk prices</TextBtn>
              <TextBtn onClick={() => pickPhoto(r)} disabled={busyId === r.listing_id}>{r.image_url ? 'Change picture' : 'Add picture'}</TextBtn>
              {r.image_url && <TextBtn onClick={() => dropPhoto(r)} disabled={busyId === r.listing_id}>Remove picture</TextBtn>}</>) : null} />))}</div>}
      <input ref={fileRef} type="file" accept="image/jpeg,image/png,image/webp" className="hidden" aria-label="Product picture" onChange={onFile} />
      {picking && <PickProduct publishedTitles={titles} onClose={() => setPicking(false)} onPick={(p) => { setPicking(false); setPublishing(p); }} />}
      {publishing && <PublishForm product={publishing} onClose={() => setPublishing(null)} onSaved={list.reload} />}
      {tiering && <TiersSheet listing={tiering} onClose={() => setTiering(null)} onSaved={list.reload} />}
    </FitPage>
  );
}
