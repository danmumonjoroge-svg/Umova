// src/pos-erp/pages/MarketShopPage.jsx
// My Market Shop: the few settings that belong only to Umova Market.
// Name, description, type, opening hours, phone, place (town, county) and map pin are NOT typed here: they come from My Business Profile,
// so the business is edited in one place. This page shows them read-only, and says what is missing.
// Nothing is shown to shoppers until "Show my shop" is on. Street words are only what you type in "Estate or street"; the pin only if you share it.
import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { FitPage, LoadingBlock, Notice } from '../components/CardKit';
import { Field, OfflineBanner, Toggle, primaryBtn, ghostBtn, useLoad, useOnline } from '../components/network/networkKit';
import { fieldClass } from '../components/workspace/Sheet';
import { marketService } from '../services/marketService';
import MarketPlacesCard from '../components/market/MarketPlacesCard';
import { usePermissions } from '../navigation/PermissionsContext';
import { mapMarketError, profileError } from '../utils/marketHelpers';

const PROFILE_PATH = '/pos/network/profile';
const blank = { estate: '', sharePin: false, showPhone: false, collectionNote: '', deliveryEnabled: false, deliveryFee: '', deliveryNote: '', isPublic: false };
const fromServer = (p) => ({ ...blank, estate: p.estate || '', sharePin: !!p.share_pin, showPhone: !!p.show_phone, collectionNote: p.collection_note || '', deliveryEnabled: !!p.delivery_enabled,
  deliveryFee: p.delivery_fee == null ? '' : String(p.delivery_fee), deliveryNote: p.delivery_note || '', isPublic: !!p.is_public });
const hoursText = (h) => (h && typeof h === 'object' ? (h.text || Object.values(h).filter((v) => typeof v === 'string').join(', ')) : '');

function Row({ k, v }) { return <div className="flex justify-between gap-3 py-1 text-[12.5px]"><span className="text-[#8B8766]">{k}</span><span className="text-right font-semibold text-[#23382B]">{v || <span className="font-normal text-[#B0A878]">Not set</span>}</span></div>; }

export default function MarketShopPage() {
  const online = useOnline();
  const { can } = usePermissions();
  const canEdit = can('settings.manage');
  // pick up a changed business phone or name before showing the page (the market keeps a copy for speed)
  const prof = useLoad(async () => { try { await marketService.refreshProfile(); } catch { /* the page still loads */ } return marketService.myProfile(); }, []);
  const [f, setF] = useState(blank);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState(null);
  const [err, setErr] = useState(null);
  useEffect(() => { if (prof.data?.exists) setF(fromServer(prof.data)); }, [prof.data]);
  const set = (k) => (v) => setF((x) => ({ ...x, [k]: v && v.target ? v.target.value : v }));
  const biz = prof.data?.business || {};
  const missing = prof.data?.missing || [];

  const save = async () => {
    setErr(null); setMsg(null);
    const bad = profileError(f, biz); if (bad) return setErr(bad);
    setBusy(true);
    try { await marketService.saveProfile(f); setMsg('Saved.'); await prof.reload(); } catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };

  return (
    <FitPage title="My Market Shop" subtitle="How your shop appears on Umova Market.">
      {!online && <OfflineBanner />}
      {prof.loading && !prof.data ? <LoadingBlock /> : (
        <div className="max-w-xl">
          {err && <Notice tone="bad">{err}</Notice>}
          {msg && <Notice tone="good">{msg}</Notice>}
          {!canEdit && <Notice tone="gold">Only the owner or a manager can change these settings.</Notice>}

          <section aria-label="From My Business Profile" className="mb-3 rounded-2xl border border-[#E9E2C4] bg-white p-3">
            <div className="mb-1 flex items-center justify-between gap-2">
              <h2 className="text-[13px] font-bold text-[#23382B]">From My Business Profile</h2>
              <Link to={PROFILE_PATH} className={ghostBtn + ' !w-auto !min-h-[36px] !px-3 text-[12px]'}>Change there</Link>
            </div>
            <p className="mb-1 text-[11.5px] text-[#8B8766]">Typed once, used here and on the network. Change them in My Business Profile.</p>
            <Row k="Shop name" v={biz.display_name} />
            <Row k="Type of business" v={biz.business_type} />
            <Row k="About" v={biz.description} />
            <Row k="Town, county" v={[biz.town, biz.county].filter(Boolean).join(', ')} />
            <Row k="Map pin" v={biz.latitude != null ? 'Saved (private unless you share it below)' : ''} />
            <Row k="Opening hours" v={hoursText(biz.opening_hours)} />
            <Row k="Business phone" v={biz.phone} />
            <Row k="Shoppers can collect" v={biz.collection_enabled ? 'Yes' : 'No'} />
            {missing.length > 0 && <div className="mt-2"><Notice tone="gold">Before you can show your shop, add to My Business Profile: {missing.join(' and ')}.</Notice></div>}
          </section>

          <fieldset disabled={!canEdit || busy} className="space-y-1">
            <h2 className="pt-1 text-[13px] font-bold text-[#23382B]">Only for Umova Market</h2>
            <Field label="Estate or street (optional)" hint="Shown to shoppers. Your full address is never shown."><input aria-label="Estate or street" className={fieldClass} value={f.estate} onChange={set('estate')} maxLength={80} /></Field>
            <Toggle on={f.showPhone} onChange={set('showPhone')} title="Show my phone to shoppers" hint="Off: shoppers never see it" />
            <Toggle on={f.sharePin} onChange={set('sharePin')} title="Show my pin on the map" hint="Rounded to about 100 m. Off: only your town is shown" />

            <h2 className="pt-3 text-[13px] font-bold text-[#23382B]">How shoppers can receive goods</h2>
            <p className="text-[11.5px] text-[#8B8766]">Collection is set in My Business Profile ("Buyers may collect from me"). It is also needed when a shopper sends their own transporter: the goods are handed over at your shop.</p>
            {biz.collection_enabled && <Field label="Pickup note (shown only after you accept an order)"><input aria-label="Pickup note" className={fieldClass} value={f.collectionNote} onChange={set('collectionNote')} placeholder="Gate B, ask for the pickup desk" maxLength={200} /></Field>}
            <Toggle on={f.deliveryEnabled} onChange={set('deliveryEnabled')} title="I deliver" hint="With your own vehicle or rider" />
            {f.deliveryEnabled && (<>
              <Field label="Delivery fee (KES)" hint="Leave empty to agree the fee with each shopper. We never guess a fee for you."><input aria-label="Delivery fee" inputMode="decimal" className={fieldClass} value={f.deliveryFee} onChange={set('deliveryFee')} /></Field>
              <Field label="Delivery note (optional)"><input aria-label="Delivery note" className={fieldClass} value={f.deliveryNote} onChange={set('deliveryNote')} maxLength={200} /></Field>
            </>)}

            <h2 className="pt-3 text-[13px] font-bold text-[#23382B]">Visibility</h2>
            <Toggle on={f.isPublic} onChange={set('isPublic')} title="Show my shop on Umova Market" hint="Off: nothing of yours is visible to shoppers" />
          </fieldset>
          {canEdit && <button type="button" className={primaryBtn + ' mt-4'} disabled={busy || !online} onClick={save}>{busy ? 'Saving…' : 'Save shop settings'}</button>}
          {prof.data?.exists && <MarketPlacesCard canEdit={canEdit} />}
        </div>)}
    </FitPage>
  );
}
