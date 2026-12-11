// Market seller screens (rendered in jsdom) -> the REAL marketService -> the REAL phase63 market functions on the scratch Postgres
// (the same database that holds the network tables, so name clashes and the shared stock rules are exercised too).
// Shoppers act through direct SQL as a signed-in user. Not covered: phone layout, touch, a real browser, a real Supabase project.
import test, { afterEach, after } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { MemoryRouter } from 'react-router-dom';
import { render, screen, fireEvent, waitFor, within, cleanup } from '@testing-library/react';
import MarketShopPage from '/home/claude/proj/pos-erp/pages/MarketShopPage.jsx';
import MarketListingsPage from '/home/claude/proj/pos-erp/pages/MarketListingsPage.jsx';
import MarketOrdersPage from '/home/claude/proj/pos-erp/pages/MarketOrdersPage.jsx';
import MarketReviewsPage from '/home/claude/proj/pos-erp/pages/MarketReviewsPage.jsx';
import MarketWorkspace from '/home/claude/proj/pos-erp/pages/workspaces/MarketWorkspace.jsx';

const S = '00000000-0000-0000-0000-0000000000a1';
const U1 = '33333333-0000-0000-0000-000000000001', TR = '33333333-0000-0000-0000-000000000009';
const OWNER = 'products.manage,sales.create,sales.view,settings.manage,inventory.view';
const VIEWER = 'sales.view';
const as = (perms) => { globalThis.__who = { tenant: S, perms }; };
const q = async (sql, p) => (await globalThis.__pool.query(sql, p)).rows;
// run SQL as a signed-in shopper (own connection, so the seller's session settings are untouched)
async function asUser(uid, fn) {
  const c = await globalThis.__pool.connect();
  try { await c.query("select set_config('test.uid',$1,false), set_config('test.tenant','',false), set_config('test.perms','',false)", [uid]); return await fn((sql, p) => c.query(sql, p).then((r) => r.rows)); } finally { c.release(); }
}
// poll the database until the check holds (waitFor does not await an async callback reliably)
const until = async (fn, ms = 6000) => { const t0 = Date.now(); let last; for (;;) { try { await fn(); return; } catch (e) { last = e; if (Date.now() - t0 > ms) throw last; await new Promise((r) => setTimeout(r, 100)); } } };
const mount = (el) => render(<MemoryRouter>{el}</MemoryRouter>);
const T = { timeout: 5000 };
const body = () => document.body.textContent;
const type = (label, v) => fireEvent.change(screen.getByLabelText(label), { target: { value: v } });
afterEach(() => cleanup());
after(() => globalThis.__pool.end());

test('Shop settings: needs a town and a way to receive goods; saves once valid; nothing public until switched on', async () => {
  as(OWNER); mount(<MarketShopPage />);
  await screen.findByLabelText('Shop name', {}, T);
  type('Shop name', 'Mwangi Wholesalers');
  fireEvent.click(screen.getByText('Save shop settings'));
  await screen.findByText(/Enter the town/, {}, T);
  assert.equal((await q('select count(*)::int n from market_seller_profiles'))[0].n, 0, 'nothing saved by the refused attempt');
  type('Town or area', 'Nairobi CBD'); type('County', 'Nairobi'); type('Latitude', '-1.2864'); type('Longitude', '36.8172');
  fireEvent.click(screen.getByRole('switch', { name: /^I deliver/ }));
  type('Delivery fee', '200');
  fireEvent.click(screen.getByText('Save shop settings'));
  await screen.findByText('Saved.', {}, T);
  const [p] = await q('select display_name, town, collection_enabled, delivery_enabled, delivery_fee::int fee, is_public, share_pin from market_seller_profiles');
  assert.deepEqual(p, { display_name: 'Mwangi Wholesalers', town: 'Nairobi CBD', collection_enabled: true, delivery_enabled: true, fee: 200, is_public: false, share_pin: false });
  fireEvent.click(screen.getByRole('switch', { name: /Show my shop on Umova Market/ }));
  fireEvent.click(screen.getByText('Save shop settings'));
  await until(async () => assert.equal((await q('select is_public from market_seller_profiles'))[0].is_public, true));
});

test('Shop settings: a person without the settings right cannot change anything', async () => {
  as(VIEWER); mount(<MarketShopPage />);
  await screen.findByText(/Only the owner or a manager/, {}, T);
  assert.equal(screen.queryByText('Save shop settings'), null);
});

test('Products: sell an item, set a bulk price, pause it; the stock count and cost never appear', async () => {
  as(OWNER); mount(<MarketListingsPage />);
  await screen.findByText(/not put anything on the market/, {}, T);
  fireEvent.click(screen.getByText('Sell an item'));
  fireEvent.click(await screen.findByText('Race Item', {}, T));   // the stub product list has one item
  await screen.findByText('Sell on Umova Market', {}, T);
  fireEvent.click(screen.getByText('Sell this item'));
  await screen.findByText(/Choose a category/, {}, T);
  const cats = await q("select slug from market_categories order by sort limit 1");
  type('Category', cats[0].slug); type('Pack size', '1 pc');
  fireEvent.click(screen.getByText('Sell this item'));
  await until(async () => assert.equal((await q('select count(*)::int n from market_listings'))[0].n, 1));
  await screen.findByText('Shoppers can see this', {}, T);
  const [l] = await q('select title, product_key, is_published from market_listings');
  assert.equal(l.title, 'Race Item'); assert.equal(l.product_key, 'race-item-1-pc'); assert.equal(l.is_published, true);
  assert.ok(!body().includes('SECRET') && !body().includes('Race Item · 10'), 'no SKU or stock shown');
  fireEvent.click(screen.getByText('Bulk prices'));
  type('From quantity 1', '10'); type('Price each 1', '99');
  fireEvent.click(screen.getByText('Save bulk prices'));
  await screen.findByText('Bulk prices', { selector: 'div' }, T).catch(() => {});
  await screen.findByText(/must be lower than the normal price/, {}, T);   // 99 is above the item's price of 9
  type('Price each 1', '8');
  fireEvent.click(screen.getByText('Save bulk prices'));
  await until(async () => assert.equal((await q('select count(*)::int n from market_listing_tiers'))[0].n, 1));
  fireEvent.click(screen.getByText('Pause'));
  await screen.findByText('Paused by you', {}, T);
  assert.equal((await q('select is_published from market_listings'))[0].is_published, false);
  fireEvent.click(screen.getByText('Show again'));
  await screen.findByText('Shoppers can see this', {}, T);
});

test('End to end: a shopper orders with their own transporter; the shop answers, hands over; the shopper completes, reviews; the shop replies', async () => {
  // a vetted transporter, and a shopper who places the order
  await asUser(TR, (sql) => sql("select market_transporter_apply('Peter Kamau','0711 000 111','BODA','kmda 123a',100,'Nairobi CBD',ARRAY['Nairobi CBD'],-1.29,36.82)"));
  await q("select market_transporter_review(public_id,'APPROVED','checked') from market_transporters");
  const shop = (await q('select public_id from market_seller_profiles'))[0].public_id;
  const tp = (await q('select public_id from market_transporters'))[0].public_id;
  const listing = (await q('select id from market_listings'))[0].id;
  const placed = await asUser(U1, async (sql) => {
    const near = (await sql('select market_find_transporters($1) r', [shop]))[0].r;
    assert.equal(near.items[0].name, 'Peter Kamau'); assert.ok(!JSON.stringify(near).includes('0711'), 'phone not listed');
    return (await sql('select market_checkout($1,$2::jsonb,$3::jsonb,$4,$5) r', ['REF-UI-0001', JSON.stringify([{ listing_id: listing, qty: 2 }]),
      JSON.stringify({ [shop]: { method: 'TRANSPORTER', address: 'House 12, Sigona, Kikuyu', transporter_id: tp } }), 'Wanjiru', '0712 345 678']))[0].r;
  });
  assert.equal(placed.orders[0].fulfilment, 'TRANSPORTER');

  as(OWNER); mount(<MarketWorkspace />);
  await waitFor(() => assert.match(document.body.textContent.replace(/\s+/g, ' '), /Market Orders\s*1\s*need your answer/), T);
  cleanup();

  as(OWNER); mount(<MarketOrdersPage />);
  const card = async () => (await screen.findByText('Wanjiru', {}, T)).closest('article');
  let c = await card();
  assert.ok(within(c).getByText('0712 345 678') && within(c).getByText(/House 12, Sigona/), 'shopper contact and destination shown to the shop');
  const tb = c.querySelector('[data-transporter]');
  assert.ok(tb.textContent.includes('Peter Kamau') && tb.textContent.includes('KMDA 123A') && tb.textContent.includes('0711 000 111'), 'transporter name, vehicle number and phone shown');
  assert.ok(/shopper agrees the transport price/.test(c.textContent), 'no transport price is invented');
  fireEvent.click(within(c).getByText('Accept order'));
  await until(async () => assert.equal((await q('select status from market_orders'))[0].status, 'ACCEPTED'));
  fireEvent.click(screen.getByText(/In progress/));
  c = await card();
  fireEvent.click(within(c).getByText('Mark ready'));
  await until(async () => assert.equal((await q('select status from market_orders'))[0].status, 'READY'));
  c = await card();
  assert.ok(/responsible for them/.test(c.textContent), 'hand-over warning shown');
  assert.equal(within(c).queryByText('Shopper collected'), null, 'a transporter order does not offer "shopper collected"');
  assert.equal(within(c).queryByText('Out for delivery'), null);
  fireEvent.click(within(c).getByText('Handed to transporter'));
  await until(async () => assert.equal((await q('select status from market_orders'))[0].status, 'COLLECTED'));

  // shopper side: receive, rate, review (as the shopper)
  await asUser(U1, async (sql) => {
    const id = (await sql("select id from market_orders"))[0].id;
    await sql('select market_buyer_order_action($1,$2)', [id, 'RECEIVED']);
    await sql("select market_rate_transporter($1, 5, 'Careful')", [id]);
    await sql("select market_submit_review($1, '{\"overall\":4}'::jsonb, 'Good service')", [id]);
  });
  cleanup(); as(OWNER); mount(<MarketReviewsPage />);
  await screen.findByText(/Good service/, {}, T);
  assert.ok(!body().includes('Wanjiru') && !body().includes('0712'), 'a review carries no shopper identity');
  type('Your reply', 'Thank you!');
  fireEvent.click(screen.getByText('Send reply'));
  await screen.findByText(/Your reply: Thank you!/, {}, T);
  assert.equal((await q('select reply from market_reviews'))[0].reply, 'Thank you!');
});

test('Declining needs a reason, and frees the stock; a viewer gets no buttons', async () => {
  const shop = (await q('select public_id from market_seller_profiles'))[0].public_id;
  const listing = (await q('select id from market_listings'))[0].id;
  const before = (await q('select count(*)::int n from market_reservations where status = $1', ['ACTIVE']))[0].n;
  await asUser(U1, (sql) => sql('select market_checkout($1,$2::jsonb,$3::jsonb,$4,$5)', ['REF-UI-0002', JSON.stringify([{ listing_id: listing, qty: 1 }]), JSON.stringify({ [shop]: { method: 'COLLECTION' } }), 'Otieno', '0733 111 222']));
  as(VIEWER); mount(<MarketOrdersPage />);
  const c0 = (await screen.findByText('Otieno', {}, T)).closest('article');
  assert.equal(within(c0).queryByText('Accept order'), null, 'no buttons without the sales.create right');
  cleanup(); as(OWNER); mount(<MarketOrdersPage />);
  const c = (await screen.findByText('Otieno', {}, T)).closest('article');
  fireEvent.click(within(c).getByText('Decline'));
  assert.equal(screen.getByText('Confirm decline').disabled, true, 'a reason is required');
  type('Reason for declining', 'Out of the brand today');
  fireEvent.click(screen.getByText('Confirm decline'));
  await until(async () => assert.equal((await q("select status from market_orders where buyer_name = 'Otieno'"))[0].status, 'REJECTED'));
  assert.equal((await q('select count(*)::int n from market_reservations where status = $1', ['ACTIVE']))[0].n, before, 'the reserved stock came back');
});
