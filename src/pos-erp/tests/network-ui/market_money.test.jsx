// Market order money screen (rendered in jsdom) -> the REAL marketService -> the REAL 0019 posting functions on the scratch Postgres
// (tables in the real My Business shape, plus the real _reverse_sale_core). Run with UI_DB=umarket_t after integration/tests/run.sh.
// Not covered: phone layout, touch, a real browser, a real Supabase project.
import test, { afterEach, after } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { MemoryRouter } from 'react-router-dom';
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react';
import MarketOrdersPage from '/home/claude/proj/pos-erp/pages/MarketOrdersPage.jsx';

const S9 = '11111111-0000-0000-0000-000000000009';
const OWNER = 'payments.record,sales.create,sales.view,refunds.approve', VIEWER = 'sales.view';
const as = (perms) => { globalThis.__who = { tenant: S9, perms }; };
const q = async (sql, p) => (await globalThis.__pool.query(sql, p)).rows;
const mount = (el) => render(<MemoryRouter>{el}</MemoryRouter>);
const T = { timeout: 10000 };
afterEach(() => cleanup());
after(() => globalThis.__pool.end());

const LA = async () => (await q("select id from market_listings where tenant_id=$1 and title='Posting Oil'", [S9]))[0].id;
async function newOrder(ref, qty) {
  const l = await LA();
  const r = await q("select mk_order($1,$2,jsonb_build_array(jsonb_build_object('l',$3::text,'p','99999999-0000-0000-0000-0000000000a1','q',$4::numeric,'u',200,'t','Posting Oil'))) as id", [S9, ref, l, qty]);
  return r[0].id;
}
const card = (ref) => document.querySelector(`[data-order="${ref}"]`);
const openMoney = async (ref) => { await waitFor(() => assert.ok(card(ref)), T); fireEvent.click(card(ref).querySelector('button[aria-expanded]:not([aria-label])') && [...card(ref).querySelectorAll('button')].find((b) => /Money/.test(b.textContent))); await waitFor(() => assert.ok(card(ref).querySelector('[data-money]')), T); };

test('M-Pesa: the shop records the payment and the order becomes a sale; the number on screen matches the database', async () => {
  const id = await newOrder('UI-MP1', 2);
  as(OWNER); mount(<MarketOrdersPage />);
  await openMoney('UI-MP1');
  const c = card('UI-MP1');
  assert.match(c.querySelector('[data-money]').textContent, /Not a sale yet/);
  fireEvent.change(c.querySelector('select[aria-label="How it was paid"]'), { target: { value: 'MOBILE_MONEY' } });
  const save = [...c.querySelectorAll('button')].find((b) => b.textContent === 'Save payment');
  assert.ok(save.disabled, 'no code yet, so Save is off');
  fireEvent.change(c.querySelector('input[aria-label="M-Pesa code"]'), { target: { value: 'UIQ1W2E3R4' } });
  fireEvent.click([...c.querySelectorAll('button')].find((b) => b.textContent === 'Save payment'));
  await waitFor(() => assert.match(card('UI-MP1').querySelector('[role="status"]')?.textContent || '', /recorded as a sale/), T);
  const s = await q("select s.status::text st, s.total_amount::float t, p.payment_method::text m, p.reference_no r from lb_sales s join lb_payments p on p.sale_id=s.id where s.client_reference='MKT-UI-MP1'");
  assert.deepEqual(s, [{ st: 'COMPLETED', t: 400, m: 'MOBILE_MONEY', r: 'UIQ1W2E3R4' }]);
  await waitFor(() => assert.match(card('UI-MP1').querySelector('[data-posting]').textContent, /Recorded as a sale/), T);
  assert.ok(!card('UI-MP1').querySelector('[data-record-payment]'), 'no payment form once it is a sale');
  // the same code on another order is refused in plain words
  await newOrder('UI-MP2', 1); cleanup(); as(OWNER); mount(<MarketOrdersPage />);
  await openMoney('UI-MP2');
  const c2 = card('UI-MP2');
  fireEvent.change(c2.querySelector('input[aria-label="M-Pesa code"]'), { target: { value: 'uiq1-w2e3r4' } });
  fireEvent.click([...c2.querySelectorAll('button')].find((b) => b.textContent === 'Save payment'));
  await waitFor(() => assert.match(card('UI-MP2').querySelector('[role="alert"]')?.textContent || '', /already recorded/), T);
  assert.equal((await q("select count(*)::int n from lb_sales where client_reference='MKT-UI-MP2'"))[0].n, 0);
});

test('a received till payment is offered for the order and one tap uses it', async () => {
  await newOrder('UI-C2B', 1);
  await q("insert into lb_mpesa_c2b_payments (tenant_id,business_id,trans_id,amount,bill_ref_number,msisdn,payer_name) values ($1,'99999999-0000-0000-0000-0000000000b9','UIC2B00001',200,'UI-C2B','254712345678','Wanjiku')", [S9]);
  as(OWNER); mount(<MarketOrdersPage />);
  await openMoney('UI-C2B');
  await waitFor(() => assert.match(card('UI-C2B').querySelector('[data-suggest]')?.textContent || '', /UIC2B00001/), T);
  fireEvent.click([...card('UI-C2B').querySelectorAll('button')].find((b) => b.textContent === 'Use this'));
  await waitFor(() => assert.match(card('UI-C2B').querySelector('[role="status"]')?.textContent || '', /Matched/), T);
  assert.equal((await q("select status from lb_mpesa_c2b_payments where trans_id='UIC2B00001'"))[0].status, 'USED');
  assert.equal((await q("select count(*)::int n from lb_sales where client_reference='MKT-UI-C2B'"))[0].n, 1);
});

test('returns: part of the order comes back, the refund shows as money to send, and "I have sent it" closes it', async () => {
  as(OWNER); mount(<MarketOrdersPage />);
  await openMoney('UI-MP1');
  const c = card('UI-MP1');
  fireEvent.click([...c.querySelectorAll('button')].find((b) => b.textContent === 'Return items'));
  const reason = c.querySelector('input[aria-label="Reason for the return"]');
  fireEvent.change(c.querySelector('input[aria-label="Return quantity for Posting Oil"]'), { target: { value: '1' } });
  assert.ok([...c.querySelectorAll('button')].find((b) => b.textContent === 'Confirm return').disabled, 'a reason is required');
  fireEvent.change(reason, { target: { value: 'bottle was leaking' } });
  fireEvent.click([...c.querySelectorAll('button')].find((b) => b.textContent === 'Confirm return'));
  await waitFor(() => assert.match(card('UI-MP1').querySelector('[role="status"]')?.textContent || '', /You owe the shopper KES 200/), T);
  await waitFor(() => assert.ok(card('UI-MP1').querySelector('[data-refund-due]')), T);
  await waitFor(() => assert.match(document.querySelector('[data-money-todo]')?.textContent || '', /UI-MP1/), T);
  const send = () => [...card('UI-MP1').querySelectorAll('button')].find((b) => b.textContent === 'I have sent it');
  fireEvent.click(send());
  await waitFor(() => assert.match(card('UI-MP1').querySelector('[role="alert"]')?.textContent || '', /M-Pesa code/), T);
  fireEvent.change(card('UI-MP1').querySelector('input[aria-label="Code of the money you sent back"]'), { target: { value: 'UIREFUND99' } });
  fireEvent.click(send());
  await waitFor(() => assert.ok(!card('UI-MP1').querySelector('[data-refund-due]')), T);
  assert.equal((await q("select status from market_order_refunds where order_id=(select id from market_orders where order_ref='UI-MP1')"))[0].status, 'PAID');
});

test('a person who can only view sales sees the money but gets no payment or return buttons', async () => {
  await newOrder('UI-VIEW', 1);
  as(VIEWER); mount(<MarketOrdersPage />);
  await openMoney('UI-VIEW');
  const c = card('UI-VIEW');
  assert.ok(!c.querySelector('[data-record-payment]') && ![...c.querySelectorAll('button')].some((b) => /Return items|Save payment/.test(b.textContent)));
});
