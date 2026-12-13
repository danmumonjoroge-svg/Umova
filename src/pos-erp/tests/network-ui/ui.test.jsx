// UI integration test: the REAL screens (rendered in jsdom) -> the REAL networkService -> the REAL phase36 functions on scratch Postgres.
// Not covered here (jsdom has no layout engine): visual fit on a phone, touch behaviour, real browser.
import test, { afterEach, after } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { MemoryRouter } from 'react-router-dom';
import { render, screen, fireEvent, waitFor, within, cleanup } from '@testing-library/react';
import FindStockPage from '/home/claude/proj/pos-erp/pages/FindStockPage.jsx';
import { networkService } from '/home/claude/proj/pos-erp/services/networkService.js';
import NetworkOrdersPage from '/home/claude/proj/pos-erp/pages/NetworkOrdersPage.jsx';
import MyOffersPage from '/home/claude/proj/pos-erp/pages/MyOffersPage.jsx';
import MySuppliersPage from '/home/claude/proj/pos-erp/pages/MySuppliersPage.jsx';
import NetworkWorkspace from '/home/claude/proj/pos-erp/pages/workspaces/NetworkWorkspace.jsx';
import NetworkProfilePage from '/home/claude/proj/pos-erp/pages/NetworkProfilePage.jsx';
import PublishSheet from '/home/claude/proj/pos-erp/components/network/PublishSheet.jsx';

const S = '00000000-0000-0000-0000-0000000000a1', B = '00000000-0000-0000-0000-0000000000a2';
const SUP = 'products.manage,sales.create,sales.view,inventory.view,settings.manage';
const BUY = 'purchases.create,inventory.view,inventory.receive';
const as = (tenant, perms) => { globalThis.__who = { tenant, perms }; };
const q = async (sql, p) => (await globalThis.__pool.query(sql, p)).rows;
const mount = (el) => render(<MemoryRouter>{el}</MemoryRouter>);
const T = { timeout: 4000 };
const until = async (fn, ms = 12000) => { const t0 = Date.now(); let last; for (;;) { try { await fn(); return; } catch (e) { last = e; if (Date.now() - t0 > ms) throw last; await new Promise((r) => setTimeout(r, 100)); } } };
const cardOf = (text) => screen.getByText(text).closest('.flex-col');
const body = () => document.body.textContent;

afterEach(() => { cleanup(); globalThis.__online = true; });
after(() => globalThis.__pool.end());

test('Find Stock: a buyer sees published offers only, and nothing private', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  assert.ok(screen.getByText('Rice 25kg'));
  assert.ok(screen.getByText(/^Flour 2kg with a really long/), 'a very long product name still renders (truncated by CSS)');
  assert.equal(screen.getAllByRole('button', { name: 'View Offer' }).length, 3);
  for (const secret of ['Hidden Item', 'SECRET', '3500', '3000']) assert.ok(!body().includes(secret), `leaked: ${secret}`);
  assert.ok(within(cardOf('Sugar 50kg')).getByText('In stock'));
  assert.ok(within(cardOf('Rice 25kg')).getByText('Ask for price'), 'request-price offer shows no number');
  assert.ok(within(screen.getByText(/^Flour 2kg/).closest('.flex-col')).getByText('Connect first'), 'closed-to-new-buyers offer says so');
});

test('Find Stock: search narrows, and an empty result is a friendly message', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.change(screen.getByPlaceholderText(/Search a product/), { target: { value: 'rice' } });
  await waitFor(() => assert.ok(!screen.queryByText('Sugar 50kg') && screen.queryByText('Rice 25kg')), T);
  fireEvent.change(screen.getByPlaceholderText(/Search a product/), { target: { value: 'zzzz' } });
  await screen.findByText(/No offers match/, {}, T);
});

test('No internet: a clear banner, and the order button is disabled', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  globalThis.__online = false; window.dispatchEvent(new window.Event('offline'));
  await screen.findByText(/No internet/, {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  assert.equal(screen.getByRole('button', { name: 'Order' }).disabled, true);
});

test('Order from a phone: estimate shown, double tap sends ONE order, reference shown, nothing reserved', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  fireEvent.click(await screen.findByRole('button', { name: 'Order' }));
  fireEvent.change(screen.getByDisplayValue('2'), { target: { value: '5' } });
  fireEvent.click(screen.getByText('I will collect'));
  assert.ok(body().includes('KES 500'), 'estimated total 5 x 100 shown');
  const send = screen.getByRole('button', { name: /Send order/ });
  fireEvent.click(send); fireEvent.click(send);                       // double tap
  await screen.findByText('Order sent', {}, T);
  assert.match(body(), /NET-\d{4}-\d{6}/);
  const rows = await q("select status,total,client_reference from network_orders");
  assert.equal(rows.length, 1, 'double tap made exactly one order');
  assert.equal(rows[0].status, 'AWAITING_CONFIRMATION'); assert.equal(Number(rows[0].total), 500);
  assert.equal((await q("select count(*)::int n from network_reservations"))[0].n, 0);
  assert.ok(body().includes('Nothing is reserved'));
});

test('Lost answer: UI admits it is unsure, locks the form, and retrying creates NO duplicate', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  fireEvent.click(await screen.findByRole('button', { name: 'Order' }));
  fireEvent.change(screen.getByDisplayValue('2'), { target: { value: '3' } });
  fireEvent.click(screen.getByText('I will collect'));
  await new Promise((r) => setTimeout(r, 200));                          // let the sheet's own reads (price, places) finish so the lost answer is the ORDER's
  globalThis.__dropResponseOnce = true;                                 // server saves the order; the reply never arrives
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await screen.findByText(/could not tell if your order was received/, {}, T);
  assert.equal(screen.getByDisplayValue('3').disabled, true, 'form is locked so a different order cannot be sent by accident');
  assert.ok(!body().includes('Order sent'), 'never claims success');
  fireEvent.click(screen.getByRole('button', { name: /Try sending again/ }));
  await screen.findByText('Order sent', {}, T);
  assert.equal((await q("select count(*)::int n from network_orders"))[0].n, 2, 'the retry did not create a third order');
});

test('Price changed after the buyer looked: refused, nothing created, new total shown, second tap succeeds', async () => {
  await q("update network_offers set network_price = 120 where tenant_id = $1 and price_mode = 'SHOW' and product_id = '00000000-0000-0000-0000-0000000000c1'", [S]);
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);                          // this load already shows 120, so make the page stale first
  await q("update network_offers set network_price = 100 where product_id = '00000000-0000-0000-0000-0000000000c1'");
  cleanup(); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);                          // page now holds price 100
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  fireEvent.click(await screen.findByRole('button', { name: 'Order' }));
  fireEvent.click(screen.getByText('I will collect'));                   // qty 2 x 100
  await q("update network_offers set network_price = 120 where product_id = '00000000-0000-0000-0000-0000000000c1'");   // supplier raises it meanwhile
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await screen.findByText(/price has changed/i, {}, T);
  assert.equal((await q("select count(*)::int n from network_orders"))[0].n, 2, 'no order was created at the old price');
  assert.ok(body().includes('KES 240'), 'the new total is shown');
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await screen.findByText('Order sent', {}, T);
  assert.equal((await q("select total from network_orders order by created_at desc limit 1"))[0].total, '240');
});

test('Supplier: sees the incoming order, confirms, prepares, dispatches; invoice and payment are NOT assumed; stock untouched', async () => {
  as(S, SUP); mount(<NetworkOrdersPage />);
  await screen.findAllByRole('button', { name: 'Confirm Order' }, T);
  assert.ok(!screen.queryByText('Purchases'), 'a supplier-only user has no Purchases tab');
  assert.equal(screen.getAllByRole('button', { name: 'Confirm Order' }).length, 3);
  fireEvent.click(screen.getAllByRole('button', { name: 'Confirm Order' })[0]);   // newest = the 240 order (qty 2)
  fireEvent.click(await screen.findByRole('button', { name: 'Confirm order' }));
  fireEvent.click(await screen.findByRole('button', { name: 'Confirm order' }));
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_orders where status='CONFIRMED'"))[0].n, 1), T);
  assert.equal(Number((await q("select sum(quantity) s from network_reservations where status='ACTIVE'"))[0].s), 2);
  fireEvent.click(await screen.findByRole('button', { name: /Start preparing/ }, T));
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_orders where status='PREPARING'"))[0].n, 1), T);
  fireEvent.click(await screen.findByRole('button', { name: 'Mark as sent' }, T));
  fireEvent.click(await screen.findByRole('button', { name: 'Mark as sent' }, T));
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_orders where status='DISPATCHED'"))[0].n, 1), T);
  await screen.findByText('Not invoiced yet', {}, T); assert.ok(body().includes('Not paid yet'));
  const o = (await q("select invoice_status, payment_status from network_orders where status='DISPATCHED'"))[0];
  assert.deepEqual([o.invoice_status, o.payment_status], ['NOT_INVOICED', 'UNPAID']);
  assert.equal(Number((await q("select quantity from lb_inventory where product_id='00000000-0000-0000-0000-0000000000c1'"))[0].quantity), 100, 'stock only moves through the existing stock workflow (Phase 6)');
});

test('Buyer: sees the order as On the way, cannot see supplier-private data or supplier buttons', async () => {
  as(B, BUY); mount(<NetworkOrdersPage />);
  await screen.findAllByRole('button', { name: 'View Order' }, T);
  assert.ok(!screen.queryByText('Sales'), 'a buyer-only user has no Sales tab');
  const card = screen.getByText('On the way').closest('.flex-col');
  fireEvent.click(within(card).getByRole('button', { name: 'View Order' }));
  await screen.findByRole('button', { name: 'Report a problem' }, T);
  for (const bad of ['SECRET', 'supplier_product_id', 'Confirm order', 'Start preparing']) assert.ok(!body().includes(bad), bad);
  assert.ok(body().includes('coming in the next update'), 'honest about receiving not being wired yet');
});

test('Trips: the supplier adds a trip and moves it on; the buyer sees the driver and a call link, and neither side can do the other\'s part', async () => {
  const row = (await q("select id, delivery_method m from network_orders where status='DISPATCHED' limit 1"))[0];
  const id = row.id;
  await q("update network_orders set delivery_method='DELIVERY' where id=$1", [id]);
  try {
    as(S, SUP); mount(<NetworkOrdersPage />);
    fireEvent.click((await screen.findAllByRole('button', { name: 'View Order' }, T))[0]);
    await screen.findByText('Add a delivery trip', {}, T);
    fireEvent.click(screen.getByRole('button', { name: /Save trip/ }));
    await screen.findByText(/Enter the vehicle/, {}, T);
    const inputs = () => [...document.querySelectorAll('input')];
    const byLabel = (re) => { const l = [...document.querySelectorAll('label')].find((x) => re.test(x.textContent)); return l.querySelector('input'); };
    fireEvent.change(byLabel(/^Vehicle/), { target: { value: 'KDA 123X' } });
    fireEvent.change(byLabel(/Driver name/), { target: { value: 'Peter Kamau' } });
    fireEvent.change(byLabel(/Driver phone/), { target: { value: 'abc' } });
    fireEvent.click(screen.getByRole('button', { name: /Save trip/ }));
    await screen.findByText(/digits only/, {}, T);
    assert.equal((await q('select count(*)::int n from network_shipments'))[0].n, 0);
    fireEvent.change(byLabel(/Driver phone/), { target: { value: '0712 345 678' } });
    fireEvent.click(screen.getByRole('button', { name: /Save trip/ })); fireEvent.click(screen.getByRole('button', { name: /Save trip/ }));
    await screen.findByText(/Trip 1: KDA 123X/, {}, T);
    assert.equal((await q('select count(*)::int n from network_shipments'))[0].n, 1, 'double tap makes one trip');
    assert.ok(!screen.queryByRole('link', { name: /Call the driver/ }), 'the supplier has no call link');
    fireEvent.click(await screen.findByRole('button', { name: /Mark on the way/ }, T));
    await waitFor(() => assert.ok(!screen.queryByRole('button', { name: /Mark on the way/ })), T);
    assert.equal((await q('select status from network_shipments'))[0].status, 'IN_TRANSIT');
    assert.ok(screen.getByRole('button', { name: /Mark arrived/ }));
    cleanup();
    as(B, BUY); mount(<NetworkOrdersPage />);
    const card = (await screen.findByText('On the way', {}, T)).closest('.flex-col');
    fireEvent.click(within(card).getByRole('button', { name: 'View Order' }));
    await screen.findByText(/Trip 1: KDA 123X/, {}, T);
    assert.ok(body().includes('Driver Peter Kamau'));
    const a = await screen.findByRole('link', { name: /Call the driver/ }, T);
    assert.equal(a.getAttribute('href'), 'tel:0712345678');
    assert.ok(!screen.queryByRole('button', { name: /Mark arrived|Add a delivery trip|Save trip/ }), 'a buyer cannot move or add trips');
    for (const bad of ['SECRET', 'supplier_product_id']) assert.ok(!body().includes(bad), bad);
  } finally {
    await q("update network_orders set delivery_method=$2 where id=$1", [id, row.m]);
  }
});

test('Buyer cancels an unanswered order; supplier must give a reason to reject', async () => {
  as(B, BUY); mount(<NetworkOrdersPage />);
  await screen.findAllByRole('button', { name: 'View Order' }, T);
  const open = screen.getAllByRole('button', { name: 'View Order' }).map((b) => b.closest('.flex-col')).find((c) => within(c).queryByText('Waiting for supplier'));
  fireEvent.click(within(open).getByRole('button', { name: 'View Order' }));
  fireEvent.click(await screen.findByRole('button', { name: 'Cancel order' }));
  fireEvent.click(await screen.findByRole('button', { name: 'Cancel order' }));
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_orders where status='CANCELLED'"))[0].n, 1), T);
  cleanup();
  as(S, SUP); mount(<NetworkOrdersPage />);
  fireEvent.click((await screen.findAllByRole('button', { name: 'Confirm Order' }, T))[0]);
  fireEvent.click(await screen.findByRole('button', { name: 'Reject' }));
  fireEvent.click(await screen.findByRole('button', { name: 'Reject order' }));
  await screen.findByText('Give the buyer a short reason.', {}, T);
  assert.equal((await q("select count(*)::int n from network_orders where status='AWAITING_CONFIRMATION'"))[0].n, 1, 'still awaiting: nothing changed');
  fireEvent.change(screen.getByRole('textbox'), { target: { value: 'Out of season' } });
  fireEvent.click(screen.getByRole('button', { name: 'Reject order' }));
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_orders where status='CANCELLED'"))[0].n, 2), T);
});

test('Network home shows only the cards a person may use', async () => {
  as(B, BUY); mount(<NetworkWorkspace />);
  await screen.findByText('Find Stock', {}, T);
  assert.ok(screen.getByText('My Orders') && screen.getByText('My Suppliers'));
  assert.ok(!screen.queryByText('My Offers'), 'a buyer-only user has no My Offers');
  assert.ok(!screen.queryByText('My Business Profile'), 'only someone who may change settings sees the profile card');
  cleanup(); as(S, SUP); mount(<NetworkWorkspace />);
  await screen.findByText('My Offers', {}, T);
  assert.ok(screen.getByText('My Business Profile'));
});

test('My Offers: pause and resume work; publishing an item from the screen creates one live offer', async () => {
  as(S, SUP); mount(<MyOffersPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('Pause'));
  await waitFor(async () => assert.equal((await q("select status from network_offers where product_id='00000000-0000-0000-0000-0000000000c1'"))[0].status, 'PAUSED'), T);
  await within(cardOf('Sugar 50kg')).findByText('Paused', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('Resume'));
  await waitFor(async () => assert.equal((await q("select status from network_offers where product_id='00000000-0000-0000-0000-0000000000c1'"))[0].status, 'ACTIVE'), T);
  fireEvent.click(screen.getByRole('button', { name: /Publish/ }));
  fireEvent.click(await screen.findByText('Race Item', {}, T));
  const sheet = (await screen.findByText('Publish to Network', {}, T)).closest('.fixed');
  assert.equal(within(sheet).getByDisplayValue('9').tagName, 'INPUT', 'price suggested from the item, editable');
  fireEvent.click(within(sheet).getByRole('button', { name: 'Publish' }));
  await waitFor(async () => assert.equal((await q("select status, network_price from network_offers where product_id='00000000-0000-0000-0000-0000000000c7'"))[0].status, 'ACTIVE'), T);
});

test('Connections: ask from an offer, owner accepts, buyer can then order from a connected-only supplier', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(screen.getByText(/^Flour 2kg/).closest('.flex-col')).getByText('View Offer'));
  fireEvent.click(await screen.findByRole('button', { name: /Ask to connect/ }));
  await screen.findByText(/Request sent/, {}, T);
  cleanup();
  as(S, SUP); mount(<MySuppliersPage />);
  await screen.findByText('Wants to connect', {}, T);
  fireEvent.click(screen.getByRole('button', { name: 'Accept' }));
  await waitFor(async () => assert.equal((await q("select status from network_connections"))[0].status, 'ACCEPTED'), T);
  cleanup();
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText(/^Flour 2kg/, {}, T);
  assert.ok(!within(screen.getByText(/^Flour 2kg/).closest('.flex-col')).queryByText('Connect first'));
});

test('Compare: two offers side by side, with the reminder not to choose on price alone', async () => {
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('Compare'));
  fireEvent.click(within(cardOf('Rice 25kg')).getByText('Compare'));
  fireEvent.click(await screen.findByRole('button', { name: /Compare 2 offers/ }));
  await screen.findByText('Compare offers', {}, T);
  await screen.findByText(/not price alone/, {}, T);   // the numbers and the best marks now come from the server, so wait for them
  assert.ok(screen.getAllByLabelText('best').length >= 1);
});

test('Price break: the order sheet shows the supplier\'s discount price from the server once the quantity reaches the break, and the order is charged that price', async () => {
  // earlier tests change Sugar's price, so read it: the supplier adds "from 20, 10 less each (for every unit)"
  const base = Number((await q("select network_price from network_offers where product_id='00000000-0000-0000-0000-0000000000c1'"))[0].network_price);
  const disc = base - 10, fmt = (n) => `KES ${n.toLocaleString('en-KE', { maximumFractionDigits: 2 })}`;
  await q("insert into network_offer_price_breaks (offer_id, min_qty, unit_price) select id, 20, $1 from network_offers where product_id='00000000-0000-0000-0000-0000000000c1'", [disc]);
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  await screen.findByText(/Buy more, pay less per unit/, {}, T);
  assert.ok(body().includes(`20 or more: ${fmt(disc)} each`));
  fireEvent.click(await screen.findByRole('button', { name: 'Order' }));
  fireEvent.change(screen.getByDisplayValue('2'), { target: { value: '19' } });
  fireEvent.click(screen.getByText('I will collect'));
  await waitFor(() => assert.ok(body().includes(fmt(19 * base))), T);       // just below the break: the normal price
  fireEvent.change(screen.getByDisplayValue('19'), { target: { value: '20' } });
  await waitFor(() => assert.ok(body().includes(fmt(20 * disc))), T);       // at the break: the discount applies to EVERY unit
  assert.ok(body().includes('applies from 20'));
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await screen.findByText('Order sent', {}, T);
  const last = (await q("select total from network_orders order by created_at desc limit 1"))[0];
  assert.equal(Number(last.total), 20 * disc);
});

test('My Business Profile: the owner saves the profile, adds places with a pin, a bad pin is refused in plain words, and the main place can be moved and a place removed', async () => {
  as(S, SUP); mount(<NetworkProfilePage />);
  const name = await screen.findByDisplayValue('Mwangi Wholesalers', {}, T);   // no profile row yet: the business name is the starting point
  fireEvent.change(name, { target: { value: 'Mwangi Wholesale Ltd' } });
  fireEvent.change(screen.getByRole('textbox', { name: /What you do/ }), { target: { value: 'Bulk sugar and rice' } });
  fireEvent.click(screen.getByRole('switch', { name: /I supply stock/ }));
  fireEvent.click(screen.getByRole('switch', { name: /Let any business see my profile/ }));
  fireEvent.click(screen.getByRole('button', { name: /Save profile/ }));
  await screen.findByText('Saved.', {}, T);
  const p = (await q("select display_name, description, trade_roles, public_listing, verification_status from network_business_profiles where tenant_id=$1", [S]))[0];
  assert.deepEqual([p.display_name, p.description, p.trade_roles, p.public_listing, p.verification_status], ['Mwangi Wholesale Ltd', 'Bulk sugar and rice', ['SUPPLIER'], true, 'NOT_VERIFIED']);

  // weekly opening hours: Monday 08:00-17:00, copied to Friday, a note; Saturday and Sunday stay closed
  fireEvent.click(screen.getByRole('checkbox', { name: 'Monday open' }));
  fireEvent.change(screen.getByLabelText('Monday closes'), { target: { value: '17:00' } });
  fireEvent.click(screen.getByRole('button', { name: /Copy Monday to Tuesday/ }));
  assert.equal(screen.getByLabelText('Friday closes').value, '17:00', 'copied to the other weekdays');
  fireEvent.change(screen.getByLabelText(/Note about opening times/), { target: { value: 'Closed on public holidays' } });
  fireEvent.click(screen.getByRole('button', { name: /Save profile/ }));
  await until(async () => { const h = (await q('select opening_hours from network_business_profiles where tenant_id=$1', [S]))[0].opening_hours; assert.deepEqual(h.week.fri, [['08:00', '17:00']]); });
  const hrs = (await q('select opening_hours from network_business_profiles where tenant_id=$1', [S]))[0].opening_hours;
  assert.deepEqual([hrs.week.mon, hrs.week.sat, hrs.week.sun, hrs.note], [[['08:00', '17:00']], [], [], 'Closed on public holidays']);
  assert.match(hrs.text, /^Mon–Fri 08:00–17:00, Sat–Sun closed\. Closed on public holidays$/);
  fireEvent.click(screen.getByRole('checkbox', { name: 'Tuesday open' }));   // a wrong entry is refused in plain words
  fireEvent.change(screen.getByLabelText('Monday closes'), { target: { value: '08:00' } });
  fireEvent.click(screen.getByRole('button', { name: /Save profile/ }));
  await screen.findByText(/Monday: the opening and closing times are the same/, {}, T);
  fireEvent.change(screen.getByLabelText('Monday closes'), { target: { value: '17:00' } });
  fireEvent.click(screen.getByRole('checkbox', { name: 'Tuesday open' }));

  // no business location yet: the status says so and offers the obvious action
  await screen.findByText('No places yet.', {}, T);
  assert.equal(document.querySelector('[data-location-status]').getAttribute('data-location-status'), 'NOT_SET'); screen.getByText('Location not set');
  fireEvent.click(screen.getByRole('button', { name: 'Set business location' }));
  fireEvent.click(await screen.findByRole('button', { name: /Use my phone location/ }, T));
  await screen.findByText(/cannot share its location here\. Tap the map/, {}, T);   // jsdom has no GPS: plain words, and the map is still there
  assert.ok(!screen.queryByPlaceholderText('-1.2921') && !screen.queryByText(/Latitude|Longitude/), 'nobody is asked to type coordinates');
  fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: 'Main shop' } });
  fireEvent.change(screen.getByPlaceholderText('Kikuyu'), { target: { value: 'Kikuyu' } });
  fireEvent.change(screen.getByPlaceholderText('Kiambu'), { target: { value: 'Kiambu' } });
  fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
  await screen.findByText(/Put the pin on the map first/, {}, T);                    // no pin: refused, and NO default Nairobi pin is saved
  assert.equal((await q("select count(*)::int c from network_business_locations where tenant_id=$1", [S]))[0].c, 0, 'nothing was saved');
  await waitFor(() => assert.ok(globalThis.__maps.length > 0 && !globalThis.__maps.at(-1).removed), T);
  globalThis.__maps.at(-1).fire('click', { lngLat: { lat: -1.2456, lng: 36.6543 } });                // tap the shop door on the map
  await waitFor(() => assert.ok(document.querySelector('.geo-mine')), T);
  fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
  await waitFor(() => assert.ok(screen.queryByText('Kikuyu, Kiambu')), T);
  let rows = await q("select label, is_default, is_dispatch_point, latitude::float8 lat, pin_confirmed_at is not null as conf from network_business_locations where tenant_id=$1 and is_active", [S]);
  assert.deepEqual(rows.map((r) => [r.label, r.is_default, r.is_dispatch_point, r.lat, r.conf]), [['Main shop', true, true, -1.2456, true]]);
  screen.getByText('Location saved');

  fireEvent.click(screen.getByText(/Add a place/));
  fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: 'Store' } });
  await waitFor(() => assert.ok(globalThis.__maps.length > 0 && !globalThis.__maps.at(-1).removed), T);
  globalThis.__maps.at(-1).fire('click', { lngLat: { lat: -1.30123, lng: 36.80456 } });                 // tap on the map
  await waitFor(() => assert.ok(document.querySelector('.geo-mine')), T);                              // the pin is drawn where I tapped
  fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
  await screen.findByText('Store', {}, T);
  assert.equal((await q("select latitude::float8 lat, longitude::float8 lng from network_business_locations where tenant_id=$1 and label='Store'", [S]))[0].lat, -1.30123, 'the tapped point was saved');
  rows = await q("select label, is_default from network_business_locations where tenant_id=$1 and is_active order by created_at", [S]);
  assert.deepEqual(rows.map((r) => [r.label, r.is_default]), [['Main shop', true], ['Store', false]], 'the second place is not the main one');
  fireEvent.click(screen.getByText('Make main'));
  await waitFor(async () => assert.equal((await q("select label from network_business_locations where tenant_id=$1 and is_default and is_active", [S]))[0].label, 'Store'), T);
  fireEvent.click(within(cardOf('Main shop')).getByText(/Remove/));
  await waitFor(() => assert.ok(!screen.queryByText('Main shop')), T);
  rows = await q("select label, is_active, is_default from network_business_locations where tenant_id=$1 order by created_at", [S]);
  assert.deepEqual(rows.map((r) => [r.label, r.is_active, r.is_default]), [['Main shop', false, false], ['Store', true, true]], 'a removed place is kept, switched off');
});

test('My Business Profile: apply to be verified, withdraw, apply again, and see the approval an administrator gives (the business cannot approve itself)', async () => {
  as(S, SUP); mount(<NetworkProfilePage />);
  await screen.findByText('Not verified', {}, T);
  fireEvent.click(screen.getByRole('button', { name: 'Apply to be verified' }));
  fireEvent.click(screen.getByRole('button', { name: /Send for checking/ }));
  await screen.findByText(/Add at least one document/, {}, T);                   // nothing typed: refused in words
  fireEvent.change(screen.getByLabelText('Document 1 file or link'), { target: { value: 'docs/certificate.pdf' } });
  fireEvent.click(screen.getByRole('button', { name: /Send for checking/ }));
  await screen.findByText('Waiting for review', {}, T);
  assert.equal((await q("select verification_status s from network_business_profiles where tenant_id=$1", [S]))[0].s, 'PENDING');
  assert.ok(!screen.queryByRole('button', { name: 'Apply to be verified' }), 'cannot apply twice');
  fireEvent.click(screen.getByRole('button', { name: /Withdraw my request/ }));
  await screen.findByText('Not verified', {}, T);
  fireEvent.click(screen.getByRole('button', { name: 'Apply to be verified' }));
  fireEvent.change(screen.getByLabelText('Document 1 file or link'), { target: { value: 'docs/certificate-clear.pdf' } });
  fireEvent.click(screen.getByRole('button', { name: /Send for checking/ }));
  await screen.findByText('Waiting for review', {}, T);

  // an administrator (a plain signed-in user, not a business session) approves it through the real admin function
  const ADMIN = '00000000-0000-0000-0000-00000000f001';
  await q("insert into auth.users values ($1) on conflict do nothing", [ADMIN]);
  await q("insert into network_admins (auth_user_id, display_name, admin_role) values ($1,'Sue Super','SUPER') on conflict do nothing", [ADMIN]);
  const c = await globalThis.__pool.connect();
  try {
    await c.query("select set_config('test.pos','off',false), set_config('test.uid',$1,false), set_config('test.tenant','',false), set_config('test.perms','',false)", [ADMIN]);
    const id = (await c.query("select (e->>'id') id from jsonb_array_elements(network_admin_verification_queue()) e where e->>'tenant'=$1", [S])).rows[0].id;
    await c.query("select network_admin_verification_decide($1::uuid,'APPROVED','documents checked')", [id]);
    await c.query("select set_config('test.pos','on',false), set_config('test.uid','',false)");
  } finally { c.release(); }
  cleanup(); as(S, SUP); mount(<NetworkProfilePage />);
  await screen.findByText('Verified', {}, T);
  await screen.findByText(/^Until /, {}, T);
  assert.ok(!screen.queryByRole('button', { name: 'Apply to be verified' }));
});

test('My Business Profile: someone who may not change settings can look but not change', async () => {
  as(B, BUY); mount(<NetworkProfilePage />);
  await screen.findByText(/Only the owner or a manager can change it/, {}, T);
  assert.ok(!screen.queryByRole('button', { name: /Save profile/ }) && !screen.queryByText(/Add a place/) && !screen.queryByRole('button', { name: /Apply to be verified/ }));
  assert.ok(screen.getByDisplayValue('Kikuyu Retail').disabled, 'the fields are read-only');
});

test('Delivery choices: the supplier turns collection off, sets a free-delivery amount, a bad amount is refused in plain words, and someone without permission can look but not change', async () => {
  as(S, SUP); mount(<NetworkProfilePage />);
  await screen.findByText('Delivery and collection', {}, T);
  assert.equal(screen.getByRole('switch', { name: /Buyers may collect from me/ }).getAttribute('aria-checked'), 'true', 'collection is allowed unless the supplier says otherwise');
  fireEvent.click(screen.getByRole('switch', { name: /Buyers may collect from me/ }));
  fireEvent.change(screen.getByRole('textbox', { name: /Free delivery from/ }), { target: { value: '0' } });
  fireEvent.click(screen.getByRole('button', { name: /Save delivery choices/ }));
  await screen.findByText(/must be more than zero/, {}, T);
  assert.equal((await q("select collection_allowed, free_delivery_threshold from network_business_profiles where tenant_id=$1", [S]))[0].free_delivery_threshold, null, 'a refused value changes nothing');
  fireEvent.change(screen.getByRole('textbox', { name: /Free delivery from/ }), { target: { value: '15,000' } });
  fireEvent.click(screen.getByRole('button', { name: /Save delivery choices/ }));
  await screen.findByText('Saved.', {}, T);
  const r = (await q("select collection_allowed, free_delivery_threshold from network_business_profiles where tenant_id=$1", [S]))[0];
  assert.deepEqual([r.collection_allowed, Number(r.free_delivery_threshold)], [false, 15000]);
  cleanup(); as(S, 'sales.view,inventory.view'); mount(<NetworkProfilePage />);   // may look, may not change
  await screen.findByText('Delivery and collection', {}, T);
  assert.ok(!screen.queryByRole('button', { name: /Save delivery choices/ }), 'no save button without permission');
  assert.ok(screen.getByRole('textbox', { name: /Free delivery from/ }).disabled);
  assert.equal(screen.getByRole('switch', { name: /Buyers may collect from me/ }).disabled, true);
  cleanup(); as(S, SUP); mount(<NetworkProfilePage />);   // put the supplier back to the starting point for later tests
  await screen.findByText('Delivery and collection', {}, T);
  fireEvent.click(screen.getByRole('switch', { name: /Buyers may collect from me/ }));
  fireEvent.change(screen.getByRole('textbox', { name: /Free delivery from/ }), { target: { value: '' } });
  fireEvent.click(screen.getByRole('button', { name: /Save delivery choices/ }));
  await screen.findByText('Saved.', {}, T);
});

test('Publish sheet: the supplier gives the weight and size of one unit; a bad value is refused, an empty one removes it', async () => {
  as(S, SUP);
  const o = (await q("select id, price_mode, network_price, min_order_qty, show_stock, accept_new_buyers from network_offers where product_id='00000000-0000-0000-0000-0000000000c1'"))[0];
  const offer = { offer_id: o.id, price_mode: o.price_mode, network_price: Number(o.network_price), min_order_qty: Number(o.min_order_qty), show_stock: o.show_stock, accept_new_buyers: o.accept_new_buyers };
  let saved = 0;
  mount(<PublishSheet product={{ id: '00000000-0000-0000-0000-0000000000c1', name: 'Sugar 50kg' }} offer={offer} onClose={() => {}} onSaved={() => { saved += 1; }} />);
  fireEvent.click(await screen.findByRole('button', { name: /More options/ }));
  fireEvent.change(screen.getByRole('textbox', { name: /Weight of one unit/ }), { target: { value: '0' } });
  fireEvent.click(screen.getByRole('button', { name: /Save changes/ }));
  await screen.findByText(/Weight must be more than zero/, {}, T);
  fireEvent.change(screen.getByRole('textbox', { name: /Weight of one unit/ }), { target: { value: '50' } });
  fireEvent.change(screen.getByRole('textbox', { name: /Size of one unit/ }), { target: { value: '0.06' } });
  fireEvent.click(screen.getByRole('button', { name: /Save changes/ }));
  await waitFor(() => assert.equal(saved, 1), T);
  const l = (await q("select unit_weight_kg, unit_volume_m3 from network_offers where id=$1", [o.id]))[0];
  assert.deepEqual([Number(l.unit_weight_kg), Number(l.unit_volume_m3)], [50, 0.06]);
  cleanup();
  mount(<PublishSheet product={{ id: '00000000-0000-0000-0000-0000000000c1', name: 'Sugar 50kg' }} offer={offer} onClose={() => {}} onSaved={() => {}} />);
  fireEvent.click(await screen.findByRole('button', { name: /More options/ }));
  await waitFor(() => assert.equal(screen.getByRole('textbox', { name: /Weight of one unit/ }).value, '50'), T);   // what was saved is shown again
  fireEvent.change(screen.getByRole('textbox', { name: /Weight of one unit/ }), { target: { value: '' } });
  fireEvent.change(screen.getByRole('textbox', { name: /Size of one unit/ }), { target: { value: '' } });
  fireEvent.click(screen.getByRole('button', { name: /Save changes/ }));
  await waitFor(async () => assert.equal((await q("select unit_weight_kg from network_offers where id=$1", [o.id]))[0].unit_weight_kg, null), T);
});

test('Order with the platform delivery price: one delivery price shown, an expired quote is explained and renewed, the order carries the quote', async () => {
  const ADM = '00000000-0000-0000-0000-00000000f004';
  const c = await globalThis.__pool.connect();
  try {   // set up delivery the way an administrator would (through the API), then two places
    await c.query("insert into auth.users values ($1) on conflict do nothing", [ADM]);
    await c.query("insert into network_admins (auth_user_id, display_name, admin_role) values ($1,'Lou','LOGISTICS') on conflict do nothing", [ADM]);
    await c.query("select set_config('test.uid',$1,false), set_config('test.pos','off',false), set_config('test.tenant','',false), set_config('test.perms','',false)", [ADM]);
    await c.query("delete from network_business_locations where tenant_id in ($1,$2)", [S, B]);
    await c.query("insert into network_business_locations (tenant_id,label,latitude,longitude,county,town,is_default,is_dispatch_point) values ($1,'Yard',-1.2921,36.8219,'Nairobi','Nairobi',true,true),($2,'Shop',-1.1,36.9,'Kiambu','Ruiru',true,false)", [S, B]);
    const loc = (await c.query("select id from network_business_locations where tenant_id=$1", [S])).rows[0].id;
    const cat = (await c.query("select network_admin_save_vehicle_category(null,'PICKUP','Pickup','',1000,3,1,true,1,'test') ->> 'id' as id")).rows[0].id;
    await c.query("select network_admin_save_rate($1,45,300,800,(now() at time zone 'Africa/Nairobi')::date,'test')", [cat]);
    await c.query("select network_admin_save_policy((now() at time zone 'Africa/Nairobi')::date,'ROUND_TRIP',1.0,3,30,true,null,false,1.3,1500,'test')");
    await c.query("select network_admin_set_distance($1,-1.1,36.9,18.4,35,'test')", [loc]);
    await c.query("update network_offers set unit_weight_kg = 50, unit_volume_m3 = 0.06 where id = (select o.id from network_offers o join lb_products p on p.id = o.product_id where p.name = 'Sugar 50kg')");
  } finally {
    await c.query("select set_config('test.uid','',false), set_config('test.pos','',false)");
    c.release();
  }
  as(B, BUY); mount(<FindStockPage />);
  await screen.findByText('Sugar 50kg', {}, T);
  fireEvent.click(within(cardOf('Sugar 50kg')).getByText('View Offer'));
  fireEvent.click(await screen.findByRole('button', { name: 'Order' }));
  fireEvent.change(screen.getByDisplayValue('2'), { target: { value: '5' } });
  fireEvent.change(screen.getByPlaceholderText('Town, street, landmark'), { target: { value: 'Kikuyu town, Main St' } });
  await screen.findByText('Total with delivery', {}, T);
  assert.ok(body().includes('KES 2,556'), '5 x 120 (the price at this point of the suite) + 1,956 delivery');
  assert.ok(body().includes('KES 1,956'));
  assert.ok(!/Delivery fee/.test(body()), 'only ONE delivery price is shown (the supplier\'s flat fee row is gone)');
  assert.ok(!/36\.8219|Yard|Nairobi/.test(body()), 'no supplier location in the sheet');
  const before = (await q("select count(*)::int n from network_orders"))[0].n;
  await q("update network_delivery_quotes set expires_at = now() - interval '1 second'");
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await waitFor(() => assert.ok(/delivery quote has expired/i.test(body()), 'saw: ' + body().slice(0, 700)), T);
  assert.equal((await q("select count(*)::int n from network_orders"))[0].n, before, 'nothing was created');
  await waitFor(async () => assert.equal((await q("select count(*)::int n from network_delivery_quotes where expires_at > now()"))[0].n, 1), T);   // a fresh quote was asked for
  await screen.findByText('Total with delivery', {}, T);
  fireEvent.click(screen.getByRole('button', { name: /Send order/ }));
  await screen.findByText('Order sent', {}, T);
  const o = (await q("select total, delivery_fee, delivery_quote_id from network_orders where delivery_quote_id is not null"))[0];
  assert.deepEqual([Number(o.total), Number(o.delivery_fee)], [2556, 1956]);
  assert.ok(o.delivery_quote_id, 'the order carries the quote');
  assert.equal((await q("select count(*)::int n from network_order_delivery"))[0].n, 1);
});

test('Receipt: the buyer records part of the goods, double tap saves once, then the rest closes the order and the trip', async () => {
  const row = (await q("select id, order_ref from network_orders where status='DISPATCHED' limit 1"))[0];
  const id = row.id;
  await q("update network_orders set delivery_method='DELIVERY' where id=$1", [id]);
  try {
    const trip = (await q("insert into network_shipments (order_id, shipment_no, vehicle_label) select $1, coalesce(max(shipment_no), 0) + 1, 'KDA 123X' from network_shipments where order_id = $1 returning id", [id]))[0].id;
    const dispatched = Number((await q('select sum(qty_dispatched) n from network_order_lines where order_id=$1', [id]))[0].n);
    assert.ok(dispatched >= 2, 'the test order has at least 2 units sent');
    as(B, BUY); mount(<NetworkOrdersPage />);
    fireEvent.click(within((await screen.findByText(row.order_ref, {}, T)).closest('.flex-col')).getByRole('button', { name: 'View Order' }));
    fireEvent.click(await screen.findByRole('button', { name: /We received the goods/ }, T));
    const input = (await screen.findByText(/What arrived\?/, {}, T)) && [...document.querySelectorAll('label')].find((x) => /up to/.test(x.textContent)).querySelector('input');
    fireEvent.change(input, { target: { value: '99999' } });
    fireEvent.click(screen.getByRole('button', { name: /Save what arrived/ }));
    await screen.findByText(/Only .* is still to be received/, {}, T);
    assert.equal(Number((await q('select sum(qty_received) n from network_order_lines where order_id=$1', [id]))[0].n), 0, 'nothing saved for a too-large number');
    fireEvent.change(input, { target: { value: '1' } });
    let tripSelect; await waitFor(() => { tripSelect = [...document.querySelectorAll('select')].find((x) => !x.getAttribute('aria-label')); assert.ok(tripSelect, 'the trip list is shown'); }, T);
    fireEvent.change(tripSelect, { target: { value: trip } });
    fireEvent.click(screen.getByRole('button', { name: /Save what arrived/ })); fireEvent.click(screen.getByRole('button', { name: /Save what arrived/ }));
    await waitFor(() => assert.ok(!screen.queryByText(/What arrived\?/)), T);
    assert.equal(Number((await q('select sum(qty_received) n from network_order_lines where order_id=$1', [id]))[0].n), 1, 'double tap received once');
    assert.equal((await q('select status from network_orders where id=$1', [id]))[0].status, 'PARTIALLY_RECEIVED');
    assert.equal((await q('select status from network_shipments where id=$1', [trip]))[0].status, 'DELIVERED');
    await screen.findByText('Delivered', {}, T);
    fireEvent.click(await screen.findByRole('button', { name: /We received the goods/ }, T));
    await screen.findByText(/What arrived\?/, {}, T);
    fireEvent.click(screen.getByRole('button', { name: /Save what arrived/ }));
    await waitFor(async () => assert.equal((await q('select status from network_orders where id=$1', [id]))[0].status, 'RECEIVED'), T);
    await waitFor(() => assert.ok(!screen.queryByRole('button', { name: /We received the goods|Report a problem/ })), T);
  } finally {
    // put the order back to "sent, nothing received" for the next test
    await q("update network_order_lines set qty_received = 0 where order_id=$1", [id]);
    await q("update network_orders set status='DISPATCHED' where id=$1", [id]);
  }
});

test('Problem thread: both sides talk, only the buyer can close it, and the order goes back to the right state', async () => {
  const row = (await q("select id, order_ref from network_orders where status='DISPATCHED' limit 1"))[0];
  assert.ok(row, 'a sent order exists');
  const id = row.id;
  const openIt = async () => fireEvent.click(within((await screen.findByText(row.order_ref, {}, T)).closest('.flex-col')).getByRole('button', { name: 'View Order' }));
  as(B, BUY); mount(<NetworkOrdersPage />);
  await openIt();
  fireEvent.click(await screen.findByRole('button', { name: /Report a problem/ }, T));
  fireEvent.change([...document.querySelectorAll('label')].find((x) => /What is the problem/.test(x.textContent)).querySelector('input'), { target: { value: 'Only half came' } });
  fireEvent.click(screen.getByRole('button', { name: 'Report problem' }));
  await screen.findByText('A problem was raised', {}, T);
  assert.ok(body().includes('You said: Only half came'));
  const say = (text) => { const i = [...document.querySelectorAll('label')].find((x) => /Add a message/.test(x.textContent)).querySelector('input'); fireEvent.change(i, { target: { value: text } }); fireEvent.click(screen.getByRole('button', { name: /Send message/ })); };
  say('Photo sent on WhatsApp');
  await screen.findByText(/Photo sent on WhatsApp/, {}, T);
  assert.equal((await q("select count(*)::int n from network_dispute_messages where order_id=$1", [id]))[0].n, 1);
  assert.ok(!screen.queryByRole('button', { name: /We received the goods/ }), 'no receipt while a problem is open');
  cleanup();
  as(S, SUP); mount(<NetworkOrdersPage />);
  await openIt();
  await screen.findByText('A problem was raised', {}, T);
  assert.ok(body().includes('The buyer said: Only half came') && body().includes('Photo sent on WhatsApp'));
  assert.ok(!screen.queryByRole('button', { name: /The problem is settled/ }), 'the supplier cannot close it');
  say('We resend the rest tomorrow');
  await screen.findByText(/We resend the rest tomorrow/, {}, T);
  cleanup();
  as(B, BUY); mount(<NetworkOrdersPage />);
  await openIt();
  fireEvent.click(await screen.findByRole('button', { name: /The problem is settled/ }, T));
  fireEvent.click(screen.getByRole('button', { name: /Close the problem/ }));
  await screen.findByText('Say briefly how it was settled.', {}, T);
  fireEvent.change([...document.querySelectorAll('label')].find((x) => /How was it settled/.test(x.textContent)).querySelector('input'), { target: { value: 'Rest delivered' } });
  fireEvent.click(screen.getByRole('button', { name: /Close the problem/ }));
  await screen.findByText('Closed', {}, T);
  assert.equal((await q('select status from network_orders where id=$1', [id]))[0].status, 'DISPATCHED');
  await screen.findByText(/Rest delivered/, {}, T);
  for (const bad of ['SECRET', 'supplier_product_id', 'actor']) assert.ok(!body().includes(bad), bad);
});

test('Order on a map: each side picks only its own place; the other side sees the pin only while the order is live', async () => {
  const row = (await q("select id, order_ref from network_orders where status='DISPATCHED' limit 1"))[0];
  assert.ok(row, 'a sent order exists'); const id = row.id;
  const ins = async (t, label, lat, lng, active = true) => (await q("insert into network_business_locations (tenant_id, label, latitude, longitude, address_text, town, is_active) values ($1,$2,$3,$4,$5,'Nairobi',$6) returning id", [t, label, lat, lng, `${label} street`, active]))[0].id;
  const sFrom = await ins(S, 'Main warehouse', -1.30, 36.82), sOther = await ins(S, 'Other depot', -1.0, 36.0);
  const bTo = await ins(B, 'Shop receiving bay', -1.20, 36.90), bTo2 = await ins(B, 'Second bay', -1.25, 36.85), bOff = await ins(B, 'Old shop', -1.1, 36.7, false);
  const code = async (p) => { try { await p; return 'ok'; } catch (e) { return e.code || e.message; } };
  const setStatus = (st) => q('update network_orders set status=$2 where id=$1', [id, st]);
  try {
    as(S, SUP);
    assert.equal(await code(networkService.setOrderPlace(id, 'DISPATCH', sFrom)), 'ok');
    assert.equal(await code(networkService.setOrderPlace(id, 'RECEIVE', bTo)), '42501', 'the supplier cannot choose where the buyer receives');
    assert.equal(await code(networkService.setOrderPlace(id, 'DISPATCH', bTo)), '22023', "a supplier cannot use the buyer's place");
    as(B, BUY);
    assert.equal(await code(networkService.setOrderPlace(id, 'DISPATCH', sFrom)), '42501', 'the buyer cannot choose where it leaves from');
    assert.equal(await code(networkService.setOrderPlace(id, 'RECEIVE', bOff)), '22023', 'a switched-off place is refused');
    assert.equal(await code(networkService.setOrderPlace(id, 'RECEIVE', sFrom)), '22023', "a buyer cannot use the supplier's place");
    assert.equal(await code(networkService.setOrderPlace(id, 'RECEIVE', bTo)), 'ok');
    as('00000000-0000-0000-0000-0000000000a9', SUP);
    assert.equal(await code(networkService.orderMap(id)), '42501', 'a business that is not part of the order cannot read its map');
    assert.equal(await code(networkService.setOrderPlace(id, 'RECEIVE', bTo)), '42501');

    // live order: the buyer sees the supplier's pin and label/town only (no address, no place id); the supplier sees the buyer's pin
    as(B, BUY); let m = await networkService.orderMap(id);
    assert.equal(m.dispatch.lat, -1.3); assert.equal(m.receive.mine, true); assert.equal(m.receive.address, 'Shop receiving bay street'); assert.equal(m.receive.location_id, bTo);
    assert.equal(m.dispatch.address, undefined); assert.equal(m.dispatch.location_id, undefined); assert.equal(m.dispatch.mine, false);
    assert.equal(m.straight_km, 14); assert.equal(m.road_km_estimate, 18);   // 14.2 km straight (checked by hand with the haversine formula), x1.3 = 18.4 -> 18
    assert.ok(!JSON.stringify(m).match(/price|total|qty|cost|Other depot/i), 'no prices, quantities or other places');
    as(S, SUP); m = await networkService.orderMap(id);
    assert.equal(m.receive.lat, -1.2); assert.equal(m.receive.address, undefined); assert.equal(m.dispatch.address, 'Main warehouse street'); assert.equal(m.side, 'SUPPLIER');

    // before confirmation and after the order is closed: the other side's pin is hidden, the distance is not worked out
    await setStatus('AWAITING_CONFIRMATION');
    as(B, BUY); m = await networkService.orderMap(id);
    assert.deepEqual([m.dispatch.pin_hidden, m.dispatch.lat, m.straight_km], [true, undefined, null]); assert.equal(m.receive.lat, -1.2, 'my own place always shows');
    await setStatus('RECEIVED');
    as(S, SUP); m = await networkService.orderMap(id);
    assert.deepEqual([m.receive.pin_hidden, m.receive.lat, m.straight_km], [true, undefined, null]); assert.equal(m.dispatch.lat, -1.3);
    assert.equal(await code(networkService.setOrderPlace(id, 'DISPATCH', sOther)), 'P0413', 'a closed order cannot be changed');
    assert.equal((await q('select dispatch_location_id from network_order_places where order_id=$1', [id]))[0].dispatch_location_id, sFrom);
    await setStatus('DISPATCHED');

    // the screen: the buyer opens the order, sees the route, and changes the arrival place
    as(B, BUY); mount(<NetworkOrdersPage />);
    fireEvent.click(within((await screen.findByText(row.order_ref, {}, T)).closest('.flex-col')).getByRole('button', { name: 'View Order' }));
    await screen.findByText('Order on a map', {}, T);
    await screen.findByText(/About 14(\.0)? km in a straight line, about 18(\.0)? km by road \(estimate\)/, {}, T);
    assert.ok(body().includes('Main warehouse') && body().includes('Shop receiving bay'));
    assert.ok(!body().includes('Main warehouse street'), "the supplier's street address is not shown to the buyer");
    await waitFor(() => assert.ok([...document.querySelectorAll('select[aria-label="Arrival place"] option')].some((o) => /Second bay/.test(o.textContent))), T);
    fireEvent.change(document.querySelector('select[aria-label="Arrival place"]'), { target: { value: bTo2 } });
    await waitFor(async () => assert.equal((await q('select receive_location_id from network_order_places where order_id=$1', [id]))[0].receive_location_id, bTo2), T);
    await waitFor(() => assert.ok([...document.querySelectorAll('[data-netmap] li b')].some((b) => b.textContent === 'Second bay')), T);   // the route list now names the new place
  } finally {
    await q('delete from network_order_places where order_id=$1', [id]); await q("update network_orders set status='DISPATCHED' where id=$1", [id]);
    await q("delete from network_business_locations where label in ('Main warehouse','Other depot','Shop receiving bay','Old shop','Second bay')");
  }
});

// ── Business location setup (phone-first): GPS, denied, unavailable, inaccurate, tap, drag, edit, main/branch rules ─────────────────────────────
const setGeo = (impl) => Object.defineProperty(navigator, 'geolocation', { value: impl ? { getCurrentPosition: impl } : undefined, configurable: true });
const fix = (lat, lng, accuracy) => (ok) => ok({ coords: { latitude: lat, longitude: lng, accuracy } });
const fail = (code) => (ok, bad) => bad({ code });
const noCoordinatesOnScreen = () => assert.ok(!/-?\d{1,3}\.\d{4,}/.test(document.body.textContent) && !/latitude|longitude/i.test(document.body.textContent), 'no coordinates are shown anywhere');
const mapPin = () => [...globalThis.__maps.at(-1).markers].find((m) => m.el.classList.contains('geo-mine'));
const locRow = async (label) => (await q("select label, latitude::float8 lat, longitude::float8 lng, area_text, landmark, address_text, gps_accuracy_m, pin_confirmed_at is not null as conf, is_default, is_dispatch_point from network_business_locations where tenant_id=$1 and label=$2 and is_active", [S, label]))[0];
const openSetup = async () => { fireEvent.click(await screen.findByRole('button', { name: /Set business location|Update location|Check my location/ }, T)); await screen.findByRole('button', { name: /Save business location/ }, T); };
const nameIt = (label) => { fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: label } }); fireEvent.change(screen.getByPlaceholderText('Kikuyu'), { target: { value: 'Kikuyu' } }); };
const status = () => document.querySelector('[data-location-status]')?.getAttribute('data-location-status');

test('Business location: first set-up with the phone GPS, then a poor fix, a refused permission and a phone with no GPS, each in plain words', async () => {
  await q('delete from network_business_locations where tenant_id=$1', [S]);
  try {
    as(S, SUP); mount(<NetworkProfilePage />);
    await screen.findByText('Location not set', {}, T);
    // 1. first-time set-up with GPS (accurate to 15 m)
    setGeo(fix(-1.2921, 36.8219, 15));
    await openSetup();
    fireEvent.click(screen.getByRole('button', { name: /Use my phone location/ }));
    await screen.findByText(/accurate to about 15 m/, {}, T);
    await waitFor(() => assert.ok(mapPin()), T);                                   // the visible business pin
    assert.deepEqual([mapPin().ll[1], mapPin().ll[0]], [-1.2921, 36.8219]); assert.equal(mapPin().opts.draggable, true, 'the pin can be dragged');
    assert.ok(globalThis.__maps.at(-1).lastEase, 'the map was centred on the pin'); noCoordinatesOnScreen();
    assert.equal(screen.getByRole('button', { name: /Use my current location/ }).disabled, false);
    nameIt('Main shop'); fireEvent.change(screen.getByPlaceholderText('Kikuyu Market'), { target: { value: 'Kikuyu Market' } });
    fireEvent.change(screen.getByPlaceholderText('Next to the Equity Bank'), { target: { value: 'Opposite the chief’s camp' } });
    fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
    await waitFor(() => assert.equal(status(), 'SAVED'), T); screen.getByText('Location saved'); noCoordinatesOnScreen();
    let r = await locRow('Main shop');
    assert.deepEqual([r.lat, r.lng, r.area_text, r.landmark, r.gps_accuracy_m, r.conf, r.is_default, r.is_dispatch_point], [-1.2921, 36.8219, 'Kikuyu Market', 'Opposite the chief’s camp', 15, true, true, true]);

    // 4. a poor GPS fix (400 m): the screen asks for the pin to be moved; saved untouched it stays "needs confirmation"; moved by hand it is confirmed
    await q('delete from network_business_locations where tenant_id=$1', [S]);
    cleanup(); mount(<NetworkProfilePage />); await screen.findByText('Location not set', {}, T);
    setGeo(fix(-1.30, 36.70, 400)); await openSetup();
    fireEvent.click(screen.getByRole('button', { name: /Use my phone location/ }));
    await screen.findByText(/not very sure of the spot \(about 400 m\)/, {}, T);
    nameIt('Main shop'); fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
    await waitFor(() => assert.equal(status(), 'NEEDS_CONFIRMATION'), T); screen.getByText('Location needs confirmation');
    r = await locRow('Main shop'); assert.deepEqual([r.lat, r.conf, r.gps_accuracy_m], [-1.3, false, 400]);
    // reopen: the pin is still the phone's; drag it onto the door (6) and save
    fireEvent.click(screen.getByRole('button', { name: 'Check my location' })); await screen.findByRole('button', { name: /Save business location/ }, T);
    screen.getByText(/Please check it is on your shop/);
    await waitFor(() => assert.ok(mapPin()), T);
    const pin = mapPin(); pin.ll = [36.7123, -1.3121]; pin.fire('dragend');
    await screen.findByText(/Pin placed on the map\. Drag it/, {}, T);
    fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
    await waitFor(() => assert.equal(status(), 'SAVED'), T);
    r = await locRow('Main shop'); assert.deepEqual([r.lat, r.lng, r.conf, r.gps_accuracy_m], [-1.3121, 36.7123, true, null]);

    // 2/3. permission denied, position unavailable, timeout, no GPS at all: plain words, the map stays, tapping the map still works, nothing is typed
    for (const [impl, words] of [[fail(1), /switched off for this site/], [fail(2), /could not work out where it is/], [fail(3), /took too long/], [null, /cannot share its location here/]]) {
      setGeo(impl);
      fireEvent.click(screen.getByRole('button', { name: 'Update location' })); await screen.findByRole('button', { name: /Save business location/ }, T);
      fireEvent.click(screen.getByRole('button', { name: /Use my current location|Use my phone location/ }));
      const msg = await screen.findByText(words, {}, T); assert.match(msg.textContent, /Tap the map on your shop door/i);
      assert.equal(screen.getByRole('button', { name: /Use my current location/ }).disabled, false, 'not stuck on "finding"');
      assert.ok(globalThis.__maps.at(-1) && !globalThis.__maps.at(-1).removed, 'the map is still there'); noCoordinatesOnScreen();
      globalThis.__maps.at(-1).fire('click', { lngLat: { lat: -1.4, lng: 36.9 } });                    // 5. tapping the map still places the pin
      await screen.findByText(/Pin placed on the map\. Drag it/, {}, T);
      fireEvent.click(screen.getByLabelText?.('Close') || document.querySelector('[aria-label="Close"]') || screen.getByRole('button', { name: /Close/ }));
      await waitFor(() => assert.ok(!screen.queryByRole('button', { name: /Save business location/ })), T);
    }
    r = await locRow('Main shop'); assert.deepEqual([r.lat, r.lng], [-1.3121, 36.7123], 'closing without saving changed nothing');
  } finally { setGeo(null); }
});

test('Business location: tap, drag, edit an existing place, keep the main-place and dispatch rules, and the status follows the MAIN place', async () => {
  await q('delete from network_business_locations where tenant_id=$1', [S]);
  // an older place saved before the new screen: it has a pin but nobody confirmed it
  await q("insert into network_business_locations (tenant_id, label, latitude, longitude, address_text, county, town, is_default, is_dispatch_point, geocode_source) values ($1,'Old shop',-1.2456,36.6543,'Opposite the market','Kiambu','Kikuyu',true,true,'MANUAL')", [S]);
  as(S, SUP); mount(<NetworkProfilePage />);
  await waitFor(() => assert.equal(status(), 'NEEDS_CONFIRMATION'), T);
  fireEvent.click(screen.getByRole('button', { name: 'Check my location' })); await screen.findByRole('button', { name: /Save business location/ }, T);
  screen.getByText(/Please check it is on your shop/);
  assert.equal(screen.getByPlaceholderText('Main shop').value, 'Old shop'); assert.equal(screen.getByDisplayValue('Opposite the market').tagName, 'INPUT');
  // 7. edit an existing place without moving the pin: confirm it, add a landmark
  fireEvent.click(screen.getByRole('button', { name: /This pin is on my shop/ }));
  fireEvent.change(screen.getByPlaceholderText('Next to the Equity Bank'), { target: { value: 'Next to the chemist' } });
  fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
  await waitFor(() => assert.equal(status(), 'SAVED'), T);
  let r = await locRow('Old shop');
  assert.deepEqual([r.lat, r.lng, r.landmark, r.address_text, r.conf, r.is_default, r.is_dispatch_point], [-1.2456, 36.6543, 'Next to the chemist', 'Opposite the market', true, true, true], 'same pin, confirmed, details kept');
  // 8. a branch: not the main place, not a dispatch point unless asked; it never changes the main place
  fireEvent.click(screen.getByText(/Add a place/));
  fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: 'Branch' } });
  await waitFor(() => assert.ok(globalThis.__maps.length > 0 && !globalThis.__maps.at(-1).removed), T);
  globalThis.__maps.at(-1).fire('click', { lngLat: { lat: -1.20, lng: 36.90 } });                       // 5. map tapped
  await waitFor(() => assert.deepEqual(mapPin()?.ll, [36.90, -1.20]), T);                              // the pin is drawn where tapped
  const pin = mapPin(); pin.ll = [36.9123, -1.2123]; pin.fire('dragend');                              // 6. then dragged
  await new Promise((r) => setTimeout(r, 50));
  fireEvent.click(screen.getByRole('button', { name: /Save business location/ }));
  await screen.findByText('Branch', {}, T);
  r = await locRow('Branch'); assert.deepEqual([r.lat, r.lng, r.is_default, r.is_dispatch_point, r.conf], [-1.2123, 36.9123, false, false, true]);
  assert.equal(status(), 'SAVED');
  // the main place cannot be switched off from its own sheet; moving the main role to the branch works and the status follows the new main place
  await q("update network_business_locations set pin_confirmed_at=null where tenant_id=$1 and label='Branch'", [S]);
  fireEvent.click(screen.getByText('Make main'));
  await waitFor(async () => assert.equal((await q("select label from network_business_locations where tenant_id=$1 and is_default and is_active", [S]))[0].label, 'Branch'), T);
  assert.equal((await q("select count(*)::int c from network_business_locations where tenant_id=$1 and is_default and is_active", [S]))[0].c, 1, 'exactly one main place');
  await waitFor(() => assert.equal(status(), 'NEEDS_CONFIRMATION'), T);
  // the database agrees with the screen
  assert.equal((await networkService.locationStatus()).status, 'NEEDS_CONFIRMATION');
  // a pin of 0,0 or a missing pin is refused by the database itself
  const bad = async (p) => { try { await p; return 'ok'; } catch (e) { return e.code || e.message; } };
  assert.equal(await bad(networkService.saveLocation({ label: 'X', latitude: 0, longitude: 0 })), '22023');
  assert.equal(await bad(networkService.saveLocation({ label: 'X', latitude: null, longitude: 36.8 })), '22023');
  assert.equal(await bad(networkService.saveLocation({ label: 'X', latitude: -1.2, longitude: 36.8, areaText: 'x'.repeat(81) })), '22023');
  await q('delete from network_business_locations where tenant_id=$1', [S]);
  assert.equal((await networkService.locationStatus()).status, 'NOT_SET');
});
