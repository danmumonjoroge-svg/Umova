// src/pos-erp/components/network/CatalogueMatch.jsx
//
// "Which product is this?" Links one of the owner's items to the shared network catalogue, so buyers can compare the same product
// from different sellers. Shown inside PublishSheet. The owner's private item (price, cost, SKU, stock) is never sent here:
// only a barcode (to look for a match) and the identity details the owner types when a product is missing.
//
//   value    = the shared product now chosen (object from the server) or null
//   onChange = called with a shared product, or null to clear the choice
// Linking is optional: an offer without a shared product still works, it just is not compared with others.
import React, { useEffect, useState } from 'react';
import { CheckCircle2, Loader2, Plus, Search } from 'lucide-react';
import { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, ghostBtn, primaryBtn, useIdempotentRef, useLoad } from './networkKit';
import { networkService } from '../../services/networkService';
import { mapNetworkError, packLabel, productTitle } from '../../utils/networkHelpers';

const PACKS = [['UNIT', 'Single item'], ['CARTON', 'Carton'], ['SACK', 'Sack'], ['BALE', 'Bale'], ['CRATE', 'Crate'], ['OTHER', 'Other']];
const EMPTY = { name: '', brand: '', variant: '', sizeQty: '', sizeUnit: 'kg', packType: 'UNIT', unitsPerPack: '1', categoryId: '' };

export default function CatalogueMatch({ itemName, barcode, value, onChange }) {
  const [text, setText] = useState('');
  const [query, setQuery] = useState('');
  const [adding, setAdding] = useState(false);
  const [form, setForm] = useState({ ...EMPTY, name: '' });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const [conflict, setConflict] = useState(null);
  const refFor = useIdempotentRef('NETPROD');
  const lookups = useLoad(() => (adding ? networkService.catalogueLookups() : Promise.resolve(null)), [adding]);

  useEffect(() => { const t = setTimeout(() => setQuery(text.trim()), 350); return () => clearTimeout(t); }, [text]);

  // a scanned / typed barcode that is already in the catalogue is offered as a suggestion (the owner confirms; nothing links by itself)
  const match = useLoad(() => (barcode && !value ? networkService.matchBarcode(barcode).catch(() => null) : Promise.resolve(null)), [barcode, !!value]);
  const results = useLoad(() => (query.length >= 2 && !value ? networkService.searchProducts({ query, limit: 6 }) : Promise.resolve([])), [query, !!value]);

  const choose = (p) => { setErr(null); setConflict(null); setAdding(false); onChange(p); };
  const set = (k) => (e) => setForm((f) => ({ ...f, [k]: e.target.value }));

  const create = async () => {
    setErr(null); setConflict(null);
    if (form.name.trim().length < 2) return setErr('Enter the product name, without the brand or size.');
    if (form.sizeQty !== '' && !(Number(form.sizeQty) > 0)) return setErr('The size must be more than zero.');
    setBusy(true);
    try {
      const body = { ...form, name: form.name.trim(), brand: form.brand.trim(), variant: form.variant.trim(), barcode: barcode || '' };
      const r = await networkService.proposeProduct(refFor(JSON.stringify(body)), body);
      if (r?.status === 'BARCODE_CONFLICT') setConflict(r); else choose(r.product);
    } catch (e) { setErr(mapNetworkError(e).message); } finally { setBusy(false); }
  };

  if (value) {
    return (
      <div className="mb-3 rounded-xl border border-[#BFDCC9] bg-[#EEF7F1] p-3">
        <p className="flex items-start gap-2 text-[13px] font-semibold text-[#1B5138]"><CheckCircle2 size={16} className="shrink-0 mt-0.5" /> <span className="min-w-0 break-words">{productTitle(value)}</span></p>
        <p className="text-[11px] text-[#5E6350] mt-1">
          Shared catalogue code {value.network_code}{value.status === 'PENDING_REVIEW' ? ' · under review by Umova, you can still sell it' : ''}.
          {' '}Buyers compare this product across sellers.
        </p>
        <button type="button" onClick={() => onChange(null)} className="mt-1 text-[12px] font-semibold text-[#1F6B45] underline min-h-[32px]">Choose a different product</button>
      </div>
    );
  }

  const suggestion = match.data?.product || null;
  return (
    <div className="mb-3 rounded-xl border border-[#E3DBB8] bg-[#FFFDF3] p-3">
      <p className="text-[13px] font-bold text-[#23382B]">Match to the shared catalogue <span className="font-normal text-[#8B8766]">(optional)</span></p>
      <p className="text-[11px] text-[#8B8766] mb-2">So buyers can compare {itemName ? `"${itemName}"` : 'this product'} with the same product from other sellers. Your price, cost and stock stay private.</p>
      {err && <Notice tone="bad">{err}</Notice>}

      {suggestion && !adding && (
        <div className="mb-2 rounded-lg bg-[#E3F1E7] border border-[#BFDCC9] p-2">
          <p className="text-[12px] text-[#1B5138] font-semibold">Your barcode matches: {productTitle(suggestion)}</p>
          <button type="button" className={`${primaryBtn} mt-1 !min-h-[40px]`} onClick={() => choose(suggestion)}>Yes, this is it</button>
        </div>
      )}

      {!adding && (
        <>
          <label className="flex items-center gap-2 border border-[#E3DBB8] rounded-xl bg-white px-3 min-h-[44px]">
            <Search size={15} className="text-[#8B8766]" />
            <input value={text} onChange={(e) => setText(e.target.value)} placeholder="Search brand or product, e.g. cooking oil" className="flex-1 min-w-0 bg-transparent outline-none text-[14px]" />
          </label>
          {results.loading && query.length >= 2 && <p className="text-[12px] text-[#8B8766] mt-2 flex items-center gap-1"><Loader2 size={13} className="animate-spin" /> Searching…</p>}
          {results.error && <p className="text-[12px] text-[#A3352A] mt-2">{mapNetworkError(results.error).message}</p>}
          {(results.data || []).map((p) => (
            <button key={p.id} type="button" disabled={p.i_sell_it} onClick={() => choose(p)}
              className="mt-2 w-full text-left rounded-xl border border-[#E3DBB8] bg-white px-3 py-2 min-h-[48px] disabled:opacity-50">
              <span className="block text-[13px] font-semibold text-[#23382B] break-words">{productTitle(p)}</span>
              <span className="block text-[11px] text-[#8B8766]">
                {p.i_sell_it ? 'You already sell this from another item' : `${p.offer_count} seller${p.offer_count === 1 ? '' : 's'}`}{p.category ? ` · ${p.category}` : ''}
              </span>
            </button>
          ))}
          {query.length >= 2 && !results.loading && (results.data || []).length === 0 && <p className="text-[12px] text-[#8B8766] mt-2">Nothing found for "{query}".</p>}
          <button type="button" onClick={() => { setAdding(true); setForm((f) => ({ ...f, name: f.name || itemName || '' })); }} className="mt-2 inline-flex items-center gap-1.5 text-[12px] font-semibold text-[#1F6B45] min-h-[36px]">
            <Plus size={14} /> My product is not listed
          </button>
        </>
      )}

      {adding && (
        <div>
          {conflict && (
            <Notice tone="gold">
              {conflict.message}
              <button type="button" className="underline font-semibold ml-1" onClick={() => choose(conflict.product)}>Use {productTitle(conflict.product)}</button>
            </Notice>
          )}
          <Field label="Product name" hint="Without the brand or size, for example “Cooking Oil”"><input value={form.name} onChange={set('name')} className={fieldClass} /></Field>
          <Field label="Brand" hint="Leave empty if it has no brand">
            <input list="net-brands" value={form.brand} onChange={set('brand')} className={fieldClass} />
            <datalist id="net-brands">{(lookups.data?.brands || []).map((b) => <option key={b.id} value={b.name} />)}</datalist>
          </Field>
          <Field label="Type or flavour (optional)"><input value={form.variant} onChange={set('variant')} placeholder="Vegetable, Whole grain…" className={fieldClass} /></Field>
          <div className="grid grid-cols-2 gap-2">
            <Field label="Size"><input inputMode="decimal" value={form.sizeQty} onChange={(e) => setForm((f) => ({ ...f, sizeQty: e.target.value.replace(/[^0-9.]/g, '') }))} placeholder="e.g. 2" className={fieldClass} /></Field>
            <Field label="Unit">
              <select value={form.sizeUnit} onChange={set('sizeUnit')} className={fieldClass}>{(lookups.data?.units || [{ code: 'kg', name: 'Kilogram' }, { code: 'L', name: 'Litre' }, { code: 'pc', name: 'Piece' }]).map((u) => <option key={u.code} value={u.code}>{u.code} ({u.name})</option>)}</select>
            </Field>
          </div>
          <div className="grid grid-cols-2 gap-2">
            <Field label="Sold as"><select value={form.packType} onChange={set('packType')} className={fieldClass}>{PACKS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></Field>
            <Field label="Items in a pack"><input inputMode="numeric" value={form.unitsPerPack} onChange={(e) => setForm((f) => ({ ...f, unitsPerPack: e.target.value.replace(/[^0-9.]/g, '') }))} className={fieldClass} /></Field>
          </div>
          <Field label="Category">
            <select value={form.categoryId} onChange={set('categoryId')} className={fieldClass}>
              <option value="">Choose…</option>
              {(lookups.data?.categories || []).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
            </select>
          </Field>
          {form.sizeQty !== '' && <p className="text-[11px] text-[#8B8766] mb-2">This will read: {packLabel({ net_content_qty: Number(form.sizeQty), net_content_unit: form.sizeUnit, units_per_pack: Number(form.unitsPerPack) || 1, pack_type: form.packType })}</p>}
          <button type="button" className={primaryBtn} disabled={busy} onClick={create}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Plus size={16} />} Add to the catalogue</button>
          <button type="button" className={`${ghostBtn} mt-2`} onClick={() => { setAdding(false); setConflict(null); setErr(null); }}>Back to search</button>
        </div>
      )}
    </div>
  );
}
