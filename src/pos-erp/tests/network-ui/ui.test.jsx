// UI integration test: the REAL screens (rendered in jsdom) -> the REAL networkService -> the REAL phase36 functions on scratch Postgres.
// Not covered here (jsdom has no layout engine): visual fit on a phone, touch behaviour, real browser.
import test, { afterEach, after } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { MemoryRouter } from 'react-router-dom';
import { render, screen, fireEvent, waitFor, within, cleanup } from '@testing-library/react';
import FindStockPage from '/home/claude/proj/pos-erp/pages/FindStockPage.jsx';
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

  await screen.findByText('No places yet.', {}, T);
  fireEvent.click(screen.getByText(/Add a place/));
  fireEvent.click(screen.getByRole('button', { name: /Use my location/ }));
  await screen.findByText(/cannot share its location/, {}, T);                  // jsdom has no GPS: the screen says so and offers the numbers
  fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: 'Main shop' } });
  fireEvent.change(screen.getByPlaceholderText('Kikuyu'), { target: { value: 'Kikuyu' } });
  fireEvent.change(screen.getByPlaceholderText('Kiambu'), { target: { value: 'Kiambu' } });
  fireEvent.change(screen.getByPlaceholderText('-1.2921'), { target: { value: '91' } });
  fireEvent.change(screen.getByPlaceholderText('36.8219'), { target: { value: '36.7' } });
  fireEvent.click(screen.getByRole('button', { name: /Save place/ }));
  await screen.findByText(/between -90 and 90/, {}, T);
  assert.equal((await q("select count(*)::int c from network_business_locations where tenant_id=$1", [S]))[0].c, 0, 'nothing was saved');
  fireEvent.change(screen.getByPlaceholderText('-1.2921'), { target: { value: '-1.2456' } });
  fireEvent.click(screen.getByRole('button', { name: /Save place/ }));
  await waitFor(() => assert.ok(screen.queryByText('Kikuyu, Kiambu')), T);
  let rows = await q("select label, is_default, is_dispatch_point, latitude::float8 lat from network_business_locations where tenant_id=$1 and is_active", [S]);
  assert.deepEqual(rows.map((r) => [r.label, r.is_default, r.is_dispatch_point, r.lat]), [['Main shop', true, true, -1.2456]]);

  fireEvent.click(screen.getByText(/Add a place/));
  fireEvent.change(screen.getByPlaceholderText('Main shop'), { target: { value: 'Store' } });
  fireEvent.change(screen.getByPlaceholderText('-1.2921'), { target: { value: '-1.3' } });
  fireEvent.change(screen.getByPlaceholderText('36.8219'), { target: { value: '36.8' } });
  fireEvent.click(screen.getByRole('button', { name: /Save place/ }));
  await screen.findByText('Store', {}, T);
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
    fireEvent.change(screen.getByRole('combobox'), { target: { value: trip } });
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
