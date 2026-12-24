// src/Pages/Admin/FinancePage.jsx  (rendered inside My Business: route /pos/finance, see FINANCE_WIRING.md)
//
// One Finance section with two clearly separate tabs:
//   1. Umova Finance      : the business's loans with Umova Finance. Umova owns these records; this page only reads them
//                           (Finance phase67 gateway) and lets the owner ask Umova to connect the business to its account.
//   2. Other institutions : loans and savings the owner has with banks, SACCOs and other lenders, recorded here for
//                           monitoring (My Loans data plus phase68). Umova does not hold them and nothing here applies to a lender.
// Who may do what is decided by the database from the sign-in; the screen only chooses what to show.

import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { Landmark, Building2, PiggyBank, RefreshCw, Plus, X } from 'lucide-react';
import { useLoans } from '../../pos-erp/hooks/useLoans';
import { usePermissions } from '../../pos-erp/navigation/PermissionsContext';
import { usePosErpAuth } from '../../pos-erp/auth/usePosErpAuth';
import { financeService } from './financeService';
import { money, prettyDate, localISODate, LENDER_TYPES, loanSummary } from '../../pos-erp/utils/loanHelpers';
import { ACCOUNT_TYPES, mapFinanceError, linkView, umovaLoanPill, umovaTotals, validateDeposit, depositPayload, validateApplication, applicationArgs, validatePayment, paymentArgs } from './financeHelpers';
import {
  FitPage, AddButton, MiniStats, FilterChips, CardGrid, DataCard, IconTile, TextBtn, Notice, LoadingBlock, EmptyBlock, formCard, inputCls, saveBtnCls,
} from '../../pos-erp/components/CardKit';
import { singleFlight } from '../../pos-erp/utils/singleFlight';

const run = (key, fn) => singleFlight(key, fn)();

function Sheet({ title, onClose, children }) {
  return (
    <div className="fixed inset-0 z-50 bg-black/40 flex items-end sm:items-center justify-center" onClick={onClose}>
      <div className="bg-white w-full max-w-lg max-h-[88vh] overflow-y-auto rounded-t-2xl sm:rounded-2xl p-4" onClick={(e) => e.stopPropagation()}>
        <div className="flex items-center justify-between mb-2">
          <h2 className="text-base font-bold text-[#23382B]">{title}</h2>
          <button type="button" onClick={onClose} aria-label="Close" className="p-1 text-[#6F7461]"><X size={18} /></button>
        </div>
        {children}
      </div>
    </div>
  );
}

const Field = ({ label, children }) => (
  <label className="block mb-2"><span className="block text-[11px] font-semibold text-[#6F7461] mb-0.5">{label}</span>{children}</label>
);

// ───────────────────────────── tab 1: Umova Finance ─────────────────────────────
function UmovaLoanSheet({ loan, onClose }) {
  const [state, setState] = useState({ loading: true, schedule: [], payments: [], claims: [], error: '' });
  const [pay, setPay] = useState({ amount: '', reference: '', date: localISODate(), note: '' });
  const [payBusy, setPayBusy] = useState(false);
  const [payMsg, setPayMsg] = useState({ tone: '', text: '' });
  const reload = useCallback(() => Promise.all([financeService.schedule(loan.loan_id), financeService.payments(loan.loan_id), financeService.paymentClaims(loan.loan_id)])
      .then(([schedule, payments, claims]) => setState({ loading: false, schedule: schedule || [], payments: payments || [], claims: claims || [], error: '' }))
      .catch((e) => setState({ loading: false, schedule: [], payments: [], claims: [], error: mapFinanceError(e) })), [loan.loan_id]);
  useEffect(() => { reload(); }, [reload]);
  const sendPayment = async () => {
    const bad = validatePayment(pay, localISODate());
    if (bad) { setPayMsg({ tone: 'bad', text: bad }); return; }
    setPayBusy(true); setPayMsg({ tone: '', text: '' });
    try {
      await financeService.reportPayment(paymentArgs(loan.loan_id, pay));
      setPayMsg({ tone: 'good', text: 'Sent. Umova will check the code and record it. Your balance changes only when they do.' });
      setPay({ amount: '', reference: '', date: localISODate(), note: '' });
      await reload();
    } catch (e) { setPayMsg({ tone: 'bad', text: mapFinanceError(e) }); } finally { setPayBusy(false); }
  };
  return (
    <Sheet title={`${loan.loan_type} · ${loan.loan_id}`} onClose={onClose}>
      <Notice tone="gold">This loan is held and processed by Umova Finance. To change it, contact Umova Finance.</Notice>
      {state.error && <Notice tone="bad">{state.error}</Notice>}
      {state.loading ? <LoadingBlock text="Loading the schedule…" /> : (
        <>
          <h3 className="text-xs font-bold uppercase text-[#8B8766] mt-2 mb-1">Instalments</h3>
          <div className="text-[12px] divide-y divide-[#F0EACF]">
            {state.schedule.map((s) => (
              <div key={s.installment_no} className="flex justify-between py-1.5 gap-2">
                <span>{s.installment_no}. {prettyDate(s.due_date)}</span>
                <span className="text-right">{money(s.total_due)} <span className="text-[#8B8766]">· paid {money(s.total_paid)} · {String(s.status).replace('_', ' ')}</span></span>
              </div>
            ))}
          </div>
          <h3 className="text-xs font-bold uppercase text-[#8B8766] mt-3 mb-1">I have paid Umova</h3>
          <div className={formCard} data-report-payment>
            <p className="text-[12px] text-[#6F7461] mb-2">Pay Umova by M-Pesa or bank as they told you, then enter the code here so they can record it.</p>
            {payMsg.text && <Notice tone={payMsg.tone}>{payMsg.text}</Notice>}
            <Field label="Amount paid"><input className={inputCls} inputMode="decimal" value={pay.amount} onChange={(e) => setPay({ ...pay, amount: e.target.value })} /></Field>
            <Field label="M-Pesa or bank code"><input className={inputCls} value={pay.reference} onChange={(e) => setPay({ ...pay, reference: e.target.value })} /></Field>
            <Field label="Date paid"><input className={inputCls} type="date" max={localISODate()} value={pay.date} onChange={(e) => setPay({ ...pay, date: e.target.value })} /></Field>
            <button type="button" className={`${saveBtnCls} w-full`} disabled={payBusy} onClick={sendPayment}>{payBusy ? 'Sending…' : 'Tell Umova I paid'}</button>
          </div>
          {state.claims.length > 0 && (
            <div className="text-[12px] divide-y divide-[#F0EACF] mt-2" data-claims>
              {state.claims.map((c) => (
                <div key={c.id} className="flex justify-between py-1.5 gap-2"><span>{prettyDate(c.paid_on)} · {c.payment_reference}</span>
                  <span className="text-right">{money(c.amount)} <span className="text-[#8B8766]">· {c.status === 'confirmed' ? `recorded${c.receipt_no ? ` (${c.receipt_no})` : ''}` : c.status === 'rejected' ? `not accepted: ${c.reject_reason || ''}` : 'waiting for Umova'}</span></span></div>
              ))}
            </div>
          )}
          <h3 className="text-xs font-bold uppercase text-[#8B8766] mt-3 mb-1">Payments received</h3>
          {state.payments.length === 0 ? <div className="text-[12px] text-[#8B8766]">No payments yet.</div> : (
            <div className="text-[12px] divide-y divide-[#F0EACF]">
              {state.payments.map((p) => (
                <div key={p.receipt_no} className="flex justify-between py-1.5 gap-2"><span>{prettyDate(p.txn_date)} · {p.receipt_no}</span><span>{money(p.amount)}</span></div>
              ))}
            </div>
          )}
        </>
      )}
    </Sheet>
  );
}

function ApplyLoan({ onDone }) {
  const [opts, setOpts] = useState(null);
  const [apps, setApps] = useState([]);
  const [f, setF] = useState({ amount: '', months: '3', purpose: '' });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [ok, setOk] = useState('');
  const load = useCallback(async () => {
    try {
      const [o, a] = await Promise.all([financeService.applyOptions(), financeService.myErpApplications()]);
      setOpts(o || []); setApps(a || []);
    } catch (e) { setOpts([]); setErr(mapFinanceError(e)); }
  }, []);
  useEffect(() => { load(); }, [load]);
  const opt = opts && opts[0];
  const submit = async () => {
    const bad = validateApplication(f, opt);
    if (bad) { setErr(bad); return; }
    setBusy(true); setErr(''); setOk('');
    try {
      const r = await financeService.applyLoan(applicationArgs(f, opt));
      setOk(`Application ${r?.application_id || ''} sent to Umova Finance. They will contact you. Nothing is paid out until they approve.`);
      setF({ amount: '', months: '3', purpose: '' });
      await load(); if (onDone) onDone();
    } catch (e) { setErr(mapFinanceError(e)); } finally { setBusy(false); }
  };
  if (opts === null) return null;
  return (
    <div className={formCard} data-apply-loan>
      <h2 className="text-sm font-bold text-[#23382B] mb-1">Apply for a loan</h2>
      {err && <Notice tone="bad">{err}</Notice>}
      {ok && <Notice tone="good">{ok}</Notice>}
      {!opt ? <p className="text-[12px] text-[#6F7461]">No loan can be applied for from here right now.</p>
        : opt.open_application ? <p className="text-[12px] text-[#6F7461]" data-apply-open>You already have an open {opt.loan_type} application. Wait for Umova to decide it.</p>
        : (
          <>
            <p className="text-[12px] text-[#6F7461] mb-2">{opt.loan_type}: up to {money(Math.min(Number(opt.max_amount), Number(opt.room)))} for {opt.max_months} months at {opt.rate_per_month}% a month. Umova staff review every application.</p>
            <Field label="Amount"><input className={inputCls} inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></Field>
            <Field label={`Months to repay (1 to ${opt.max_months})`}><input className={inputCls} inputMode="numeric" value={f.months} onChange={(e) => setF({ ...f, months: e.target.value })} /></Field>
            <Field label="What is the money for?"><input className={inputCls} value={f.purpose} onChange={(e) => setF({ ...f, purpose: e.target.value })} /></Field>
            <button type="button" className={`${saveBtnCls} w-full`} disabled={busy} onClick={submit}>{busy ? 'Sending…' : 'Send application'}</button>
          </>
        )}
      {apps.length > 0 && (
        <div className="text-[12px] divide-y divide-[#F0EACF] mt-3" data-erp-apps>
          {apps.map((a) => (
            <div key={a.id} className="flex justify-between py-1.5 gap-2"><span>{a.application_id} · {money(a.amount)}</span><span className="text-[#8B8766]">{a.reason ? `${a.status}: ${a.reason}` : a.status}</span></div>
          ))}
        </div>
      )}
    </div>
  );
}

function UmovaTab() {
  const [st, setSt] = useState({ loading: true, error: '', link: null, loans: [], apps: [] });
  const [open, setOpen] = useState(null);
  const [form, setForm] = useState({ member: '', note: '' });
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    setSt((s) => ({ ...s, loading: true, error: '' }));
    try {
      const link = await financeService.myLink();
      if (link?.status === 'active') {
        const [loans, apps] = await Promise.all([financeService.loans(), financeService.applications()]);
        setSt({ loading: false, error: '', link, loans: loans || [], apps: apps || [] });
      } else setSt({ loading: false, error: '', link, loans: [], apps: [] });
    } catch (e) { setSt({ loading: false, error: mapFinanceError(e), link: null, loans: [], apps: [] }); }
  }, []);
  useEffect(() => { load(); }, [load]);

  const view = linkView(st.link);
  const totals = useMemo(() => umovaTotals(st.loans), [st.loans]);

  const request = () => run('finance-link', async () => {
    setBusy(true);
    try { await financeService.requestLink(form.member.trim(), form.note.trim()); await load(); }
    catch (e) { setSt((s) => ({ ...s, error: mapFinanceError(e) })); }
    finally { setBusy(false); }
  });

  if (st.loading && !st.link) return <LoadingBlock text="Checking your Umova Finance connection…" />;
  return (
    <>
      {st.error && <Notice tone="bad">{st.error}</Notice>}
      {view.kind === 'none' && (
        <div className={formCard}>
          <h2 className="text-sm font-bold text-[#23382B] mb-1">Connect to Umova Finance</h2>
          <p className="text-[12px] text-[#6F7461] mb-2">Ask Umova to connect this business to your Umova Finance account, so your loans and statements show here without another login. This does not apply for a loan.</p>
          <Field label="Your Umova member number (if you know it)"><input className={inputCls} value={form.member} onChange={(e) => setForm({ ...form, member: e.target.value })} /></Field>
          <Field label="Note for Umova (optional)"><input className={inputCls} value={form.note} onChange={(e) => setForm({ ...form, note: e.target.value })} /></Field>
          <button type="button" className={`${saveBtnCls} w-full`} disabled={busy} onClick={request}>{busy ? 'Sending…' : 'Request connection'}</button>
        </div>
      )}
      {(view.kind === 'pending' || view.kind === 'suspended') && (
        <>
          <Notice tone={view.kind === 'suspended' ? 'bad' : 'gold'}>{view.text}</Notice>
          <TextBtn onClick={load}><RefreshCw size={12} className="inline -mt-0.5" /> Check again</TextBtn>
        </>
      )}
      {view.kind === 'active' && (
        <>
          <ApplyLoan onDone={load} />
          <div className="mt-3" />
          <MiniStats items={[
            { label: 'I still owe Umova', value: money(totals.owed), tone: totals.owed > 0 ? 'gold' : undefined },
            { label: 'Next payment', value: totals.next ? `${money(totals.next.amount)} · ${prettyDate(totals.next.date)}` : '—' },
            { label: 'In arrears', value: String(totals.inArrears), tone: totals.inArrears ? 'bad' : 'good' },
          ]} />
          <div className="mt-2.5" />
          {st.loans.length === 0 ? <EmptyBlock>No Umova Finance loans yet.</EmptyBlock> : (
            <CardGrid>
              {st.loans.map((l) => (
                <DataCard
                  key={l.loan_id}
                  onClick={() => setOpen(l)}
                  thumb={<IconTile icon={Landmark} tone="green" />}
                  title={l.loan_type}
                  subtitle={l.loan_id}
                  pill={umovaLoanPill(l)}
                  alert={Number(l.arrears_days) > 0}
                  big={l.next_due_date ? { value: money(l.next_due_amount), label: `due ${prettyDate(l.next_due_date)}` } : undefined}
                  metrics={[{ label: 'Still owe', value: money(l.outstanding_balance) }, { label: 'Borrowed', value: money(l.principal) }]}
                />
              ))}
            </CardGrid>
          )}
          {st.apps.length > 0 && (
            <>
              <h3 className="text-xs font-bold uppercase text-[#8B8766] mt-4 mb-1">Applications</h3>
              <div className="text-[12px] divide-y divide-[#F0EACF] bg-white border border-[#E3DBB8] rounded-xl px-3">
                {st.apps.map((a) => (
                  <div key={a.id} className="flex justify-between py-1.5 gap-2"><span>{a.loan_type} · {money(a.amount)}</span><span className="text-[#8B8766]">{a.workflow_status || a.status || a.approved}</span></div>
                ))}
              </div>
            </>
          )}
        </>
      )}
      {open && <UmovaLoanSheet loan={open} onClose={() => setOpen(null)} />}
    </>
  );
}

// ───────────────────────────── tab 2: Other institutions ─────────────────────────────
function SecuritySheet({ loan, isOwner, onClose, onChanged }) {
  const [sec, setSec] = useState({ text: loan.security_description || '', ref: loan.institution_account_ref || '' });
  const [g, setG] = useState({ name: '', phone: '', amount: '' });
  const [list, setList] = useState([]);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  const reload = useCallback(() => financeService.guarantors(loan.id).then(setList).catch((e) => setErr(mapFinanceError(e))), [loan.id]);
  useEffect(() => { reload(); }, [reload]);
  const act = (key, fn) => run(key, async () => {
    setBusy(true); setErr('');
    try { await fn(); await reload(); onChanged(); } catch (e) { setErr(mapFinanceError(e)); } finally { setBusy(false); }
  });
  return (
    <Sheet title={`${loan.lender_name}: security and guarantors`} onClose={onClose}>
      {err && <Notice tone="bad">{err}</Notice>}
      <Field label="Security the lender holds (land title, logbook, stock…)">
        <textarea className={inputCls} rows={2} disabled={!isOwner} value={sec.text} onChange={(e) => setSec({ ...sec, text: e.target.value })} />
      </Field>
      <Field label="Account or loan number at the lender"><input className={inputCls} disabled={!isOwner} value={sec.ref} onChange={(e) => setSec({ ...sec, ref: e.target.value })} /></Field>
      {isOwner && <button type="button" className={`${saveBtnCls} w-full mb-3`} disabled={busy} onClick={() => act(`sec-${loan.id}`, () => financeService.setLoanSecurity(loan.id, sec.text, sec.ref))}>Save security</button>}
      <h3 className="text-xs font-bold uppercase text-[#8B8766] mb-1">Guarantors</h3>
      {list.length === 0 ? <div className="text-[12px] text-[#8B8766] mb-2">None recorded.</div> : (
        <div className="text-[12px] divide-y divide-[#F0EACF] mb-2">
          {list.map((x) => (
            <div key={x.id} className={`flex justify-between items-center py-1.5 gap-2 ${x.released_at ? 'opacity-50' : ''}`}>
              <span>{x.guarantor_name}{x.guarantor_phone ? ` · ${x.guarantor_phone}` : ''}{x.amount != null ? ` · ${money(x.amount)}` : ''}{x.released_at ? ' · released' : ''}</span>
              {isOwner && !x.released_at && <TextBtn disabled={busy} onClick={() => act(`rel-${x.id}`, () => financeService.releaseGuarantor(x.id))}>Release</TextBtn>}
            </div>
          ))}
        </div>
      )}
      {isOwner && (
        <div className={formCard}>
          <Field label="Guarantor name"><input className={inputCls} value={g.name} onChange={(e) => setG({ ...g, name: e.target.value })} /></Field>
          <div className="grid grid-cols-2 gap-2">
            <Field label="Phone"><input className={inputCls} value={g.phone} onChange={(e) => setG({ ...g, phone: e.target.value })} /></Field>
            <Field label="Amount guaranteed"><input className={inputCls} inputMode="decimal" value={g.amount} onChange={(e) => setG({ ...g, amount: e.target.value })} /></Field>
          </div>
          <button type="button" className={`${saveBtnCls} w-full`} disabled={busy || !g.name.trim()}
            onClick={() => act(`add-${loan.id}`, async () => { await financeService.addGuarantor(loan.id, g.name.trim(), g.phone.trim(), g.amount); setG({ name: '', phone: '', amount: '' }); })}>Add guarantor</button>
        </div>
      )}
    </Sheet>
  );
}

const emptyDeposit = () => ({ institution_name: '', account_type: 'SAVINGS', account_ref: '', balance: '', balance_as_of: localISODate(), interest_rate: '', interest_info: '', notes: '' });

function OtherTab() {
  const { tenant } = usePosErpAuth();
  const { isOwner } = usePermissions();
  const { loans, loading: loansLoading, error: loansError, refetch } = useLoans();
  const businessId = tenant?.business_id;
  const today = localISODate();
  const [pos, setPos] = useState(null);
  const [deposits, setDeposits] = useState([]);
  const [err, setErr] = useState('');
  const [showForm, setShowForm] = useState(false);
  const [form, setForm] = useState(emptyDeposit());
  const [formErr, setFormErr] = useState('');
  const [balEdit, setBalEdit] = useState(null);
  const [sheet, setSheet] = useState(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    try {
      const [p, d] = await Promise.all([financeService.position(businessId), financeService.deposits(businessId)]);
      setPos(p); setDeposits(d); setErr('');
    } catch (e) { setErr(mapFinanceError(e)); }
  }, [businessId]);
  useEffect(() => { if (businessId) load(); }, [businessId, load]);

  const activeLoans = useMemo(() => loans.filter((l) => l.status === 'ACTIVE'), [loans]);
  const next = pos?.next_due?.[0];

  const saveDeposit = () => run('dep-save', async () => {
    const v = validateDeposit(form);
    if (v) { setFormErr(v); return; }
    setBusy(true); setFormErr('');
    try { await financeService.saveDeposit(depositPayload(form, businessId)); setShowForm(false); setForm(emptyDeposit()); await load(); }
    catch (e) { setFormErr(mapFinanceError(e)); } finally { setBusy(false); }
  });
  const saveBalance = () => run('dep-bal', async () => {
    setBusy(true);
    try { await financeService.setDepositBalance(balEdit.id, balEdit.balance, balEdit.asOf, null); setBalEdit(null); await load(); }
    catch (e) { setErr(mapFinanceError(e)); } finally { setBusy(false); }
  });

  return (
    <>
      <Notice tone="gold">These loans and savings are with other banks, SACCOs and lenders. You record them here to see your whole position. Umova does not hold them, and you cannot apply to those lenders from this page. Do not record Umova Finance loans here: they appear on the Umova Finance tab.</Notice>
      {(err || loansError) && <Notice tone="bad">{err || String(loansError?.message || loansError)}</Notice>}
      <MiniStats items={[
        { label: 'I owe elsewhere', value: money(pos?.loans?.outstanding_total ?? 0), tone: Number(pos?.loans?.outstanding_total) > 0 ? 'gold' : undefined },
        { label: 'Saved elsewhere', value: money(pos?.deposits?.total ?? 0), tone: 'good' },
        { label: 'Next payment', value: next ? `${money(next.amount)} · ${prettyDate(next.due_date)}` : '—' },
      ]} />

      <div className="flex items-center justify-between mt-4 mb-1">
        <h3 className="text-xs font-bold uppercase text-[#8B8766]">Loans from other institutions</h3>
        <span className="text-[11px] text-[#8B8766]">Add or edit loans in My Loans</span>
      </div>
      {loansLoading && !loans.length ? <LoadingBlock text="Loading your loans…" /> : activeLoans.length === 0 ? <EmptyBlock>No loans from other institutions recorded.</EmptyBlock> : (
        <CardGrid>
          {activeLoans.map((l) => {
            const sum = loanSummary(l, today);
            return (
              <DataCard key={l.id} onClick={() => setSheet(l)} thumb={<IconTile icon={Building2} tone="gold" />}
                title={l.lender_name} subtitle={`${LENDER_TYPES[l.lender_type]?.split(' ')[0] || ''}${l.security_description ? ' · security recorded' : ''}`}
                metrics={[{ label: 'Still owe', value: money(sum.owed) }, { label: 'Borrowed', value: money(l.principal) }]} />
            );
          })}
        </CardGrid>
      )}

      <div className="flex items-center justify-between mt-5 mb-1">
        <h3 className="text-xs font-bold uppercase text-[#8B8766]">Savings and deposits elsewhere</h3>
        {isOwner && <AddButton onClick={() => { setFormErr(''); setShowForm((v) => !v); }} open={showForm} label="Savings" icon={Plus} />}
      </div>
      {showForm && (
        <div className={formCard}>
          {formErr && <Notice tone="bad">{formErr}</Notice>}
          <Field label="Bank or SACCO"><input className={inputCls} value={form.institution_name} onChange={(e) => setForm({ ...form, institution_name: e.target.value })} /></Field>
          <div className="grid grid-cols-2 gap-2">
            <Field label="Type"><select className={inputCls} value={form.account_type} onChange={(e) => setForm({ ...form, account_type: e.target.value })}>{Object.entries(ACCOUNT_TYPES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Field>
            <Field label="Account number"><input className={inputCls} value={form.account_ref} onChange={(e) => setForm({ ...form, account_ref: e.target.value })} /></Field>
            <Field label="Balance (KES)"><input className={inputCls} inputMode="decimal" value={form.balance} onChange={(e) => setForm({ ...form, balance: e.target.value })} /></Field>
            <Field label="Balance as at"><input className={inputCls} type="date" value={form.balance_as_of} onChange={(e) => setForm({ ...form, balance_as_of: e.target.value })} /></Field>
            <Field label="Interest rate % a year"><input className={inputCls} inputMode="decimal" value={form.interest_rate} onChange={(e) => setForm({ ...form, interest_rate: e.target.value })} /></Field>
            <Field label="Interest notes"><input className={inputCls} value={form.interest_info} onChange={(e) => setForm({ ...form, interest_info: e.target.value })} /></Field>
          </div>
          <button type="button" className={`${saveBtnCls} w-full`} disabled={busy} onClick={saveDeposit}>{busy ? 'Saving…' : 'Save'}</button>
        </div>
      )}
      {deposits.filter((d) => d.status === 'ACTIVE').length === 0 && !showForm ? <EmptyBlock>No savings with other institutions recorded.</EmptyBlock> : (
        <CardGrid>
          {deposits.filter((d) => d.status === 'ACTIVE').map((d) => (
            <DataCard key={d.id} thumb={<IconTile icon={PiggyBank} tone="green" />} title={d.institution_name}
              subtitle={`${ACCOUNT_TYPES[d.account_type] || d.account_type}${d.account_ref ? ` · ${d.account_ref}` : ''}`}
              big={{ value: money(d.balance), label: `as at ${prettyDate(d.balance_as_of)}` }}
              metrics={[{ label: 'Interest', value: d.interest_rate != null ? `${d.interest_rate}% a year` : (d.interest_info || '—') }]}
              actions={isOwner ? <TextBtn onClick={() => setBalEdit({ id: d.id, name: d.institution_name, balance: String(d.balance), asOf: today })}>Update balance</TextBtn> : null} />
          ))}
        </CardGrid>
      )}
      {balEdit && (
        <Sheet title={`Update balance: ${balEdit.name}`} onClose={() => setBalEdit(null)}>
          <Field label="New balance (KES)"><input className={inputCls} inputMode="decimal" value={balEdit.balance} onChange={(e) => setBalEdit({ ...balEdit, balance: e.target.value })} /></Field>
          <Field label="As at"><input className={inputCls} type="date" value={balEdit.asOf} onChange={(e) => setBalEdit({ ...balEdit, asOf: e.target.value })} /></Field>
          <button type="button" className={`${saveBtnCls} w-full`} disabled={busy || balEdit.balance === '' || Number(balEdit.balance) < 0} onClick={saveBalance}>Save balance</button>
        </Sheet>
      )}
      {sheet && <SecuritySheet loan={sheet} isOwner={isOwner} onClose={() => setSheet(null)} onChanged={() => { refetch(); load(); }} />}
    </>
  );
}

// ───────────────────────────── page ─────────────────────────────
export default function FinancePage() {
  const [tab, setTab] = useState('umova');
  return (
    <FitPage
      title="Apply for a loan"
      icon={Landmark}
      subtitle="Apply to Umova Finance, follow your loans, and record loans and savings with other institutions."
      toolbar={<FilterChips value={tab} onChange={setTab} options={[{ key: 'umova', label: 'Umova Finance' }, { key: 'other', label: 'Other institutions' }]} />}
    >
      {tab === 'umova' ? <UmovaTab /> : <OtherTab />}
    </FitPage>
  );
}
