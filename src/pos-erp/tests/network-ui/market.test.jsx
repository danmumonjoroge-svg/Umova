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
import { networkService } from '/home/claude/proj/pos-erp/services/networkService.js';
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
const until = async (fn, ms = 12000) => { const t0 = Date.now(); let last; for (;;) { try { await fn(); return; } catch (e) { last = e; if (Date.now() - t0 > ms) throw last; await new Promise((r) => setTimeout(r, 100)); } } };
const mount = (el) => render(<MemoryRouter>{el}</MemoryRouter>);
const T = { timeout: 10000 };
const body = () => document.body.textContent;
const type = (label, v) => fireEvent.change(screen.getByLabelText(label), { target: { value: v } });
afterEach(() => cleanup());
// every test shopper has an ID on file (placing an order needs one, SQL 0017)
await q("insert into market_buyer_identity (user_id, id_number, full_name, phone, id_photo_path, status, consent_at) select u::uuid, '2000000' || n, 'Test Shopper ' || n, '0712000000', u || '/seed.jpg', 'PENDING', now() from (values ('"+U1+"',1),('33333333-0000-0000-0000-000000000002',2),('33333333-0000-0000-0000-000000000003',3)) v(u,n) on conflict do nothing");
after(() => globalThis.__pool.end());

test('Shop settings: the business is typed once (My Business Profile); this page shows it and keeps only market settings', async () => {
  // My Business Profile already has the name, but no place yet
  await q(`insert into network_business_profiles (tenant_id, display_name, description, business_types, opening_hours, collection_allowed) values ($1,'Mwangi Wholesalers','Sugar, rice and flour','{Wholesale}','{"text":"Mon to Sat 8am to 7pm"}', true)
           on conflict (tenant_id) do update set display_name = excluded.display_name, description = excluded.description, business_types = excluded.business_types, opening_hours = excluded.opening_hours, collection_allowed = true`, [S]);
  as(OWNER); mount(<MarketShopPage />);
  await screen.findByText('From My Business Profile', {}, T);
  assert.ok(body().includes('Mwangi Wholesalers') && body().includes('Mon to Sat 8am to 7pm'), 'name and hours come from the Business Profile');
  for (const dup of ['Shop name', 'Opening hours', 'Shop phone', 'Town or area', 'County', 'Latitude', 'Longitude', 'Type of business']) assert.equal(screen.queryByLabelText(dup), null, dup + ' is not typed a second time here');
  await screen.findByText(/add to My Business Profile: shop place with a town/, {}, T);
  fireEvent.click(screen.getByRole('switch', { name: /Show my shop on Umova Market/ }));
  fireEvent.click(screen.getByText('Save shop settings'));
  await screen.findByText(/place, with the town, in My Business Profile/, {}, T);
  assert.equal((await q('select count(*)::int n from market_seller_profiles'))[0].n, 0, 'nothing saved by the refused attempt');
  // the owner adds the place in My Business Profile (here: straight into its table), then returns
  await q(`insert into network_business_locations (tenant_id, label, county, town, address_text, latitude, longitude, is_default) values ($1,'Main','Nairobi','Nairobi CBD','SECRET-ADDRESS Plot 9',-1.2864,36.8172,true)`, [S]);
  cleanup(); as(OWNER); mount(<MarketShopPage />);
  await screen.findByText('Nairobi CBD, Nairobi', {}, T);
  fireEvent.click(screen.getByRole('switch', { name: /^I deliver/ }));
  type('Delivery fee', '200'); type('Estate or street', 'Moi Avenue');
  fireEvent.click(screen.getByRole('switch', { name: /Show my shop on Umova Market/ }));
  fireEvent.click(screen.getByText('Save shop settings'));
  await screen.findByText('Saved.', {}, T);
  const [p] = await q('select display_name, description, business_type, town, county, opening_hours, collection_enabled, delivery_enabled, delivery_fee::int fee, estate, is_public, share_pin, phone from market_seller_profiles');
  assert.deepEqual(p, { display_name: 'Mwangi Wholesalers', description: 'Sugar, rice and flour', business_type: 'Wholesale', town: 'Nairobi CBD', county: 'Nairobi', opening_hours: { text: 'Mon to Sat 8am to 7pm' },
    collection_enabled: true, delivery_enabled: true, fee: 200, estate: 'Moi Avenue', is_public: true, share_pin: false, phone: '0712 000 111' });
  assert.ok(!(await q('select to_jsonb(m)::text t from market_seller_profiles m'))[0].t.includes('SECRET-ADDRESS'), 'the Business Profile address words are never copied');
  // change the business in My Business Profile: the market follows
  await q(`update network_business_profiles set display_name = 'Mwangi Wholesalers Ltd' where tenant_id = $1`, [S]);
  assert.equal((await q('select display_name from market_seller_profiles'))[0].display_name, 'Mwangi Wholesalers Ltd');
  await q(`update network_business_profiles set display_name = 'Mwangi Wholesalers' where tenant_id = $1`, [S]);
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

test('Products: add a picture from the phone; wrong type or size refused before anything is uploaded; remove it', async () => {
  as(OWNER); mount(<MarketListingsPage />);
  await screen.findByText('Add picture', {}, T);
  const input = screen.getByLabelText('Product picture');
  globalThis.__uploads.length = 0;
  const bad = new File(['x'], 'a.gif', { type: 'image/gif' });
  fireEvent.click(screen.getByText('Add picture')); fireEvent.change(input, { target: { files: [bad] } });
  await screen.findByText(/Use a JPG, PNG or WebP/, {}, T);
  const big = new File([new Uint8Array(2 * 1024 * 1024 + 1)], 'b.jpg', { type: 'image/jpeg' });
  fireEvent.click(screen.getByText('Add picture')); fireEvent.change(input, { target: { files: [big] } });
  await screen.findByText(/too big/, {}, T);
  assert.equal(globalThis.__uploads.length, 0, 'nothing was sent for a refused file');
  const pub = (await q('select public_id from market_seller_profiles'))[0].public_id;
  fireEvent.click(screen.getByText('Add picture')); fireEvent.change(input, { target: { files: [new File(['ok'], 'c.png', { type: 'image/png' })] } });
  await screen.findByText('Picture saved.', {}, T);
  assert.equal(globalThis.__uploads.length, 1); assert.equal(globalThis.__uploads[0].bucket, 'market-images');
  assert.ok(globalThis.__uploads[0].path.startsWith(pub + '/'), 'saved in the shop folder named by the PUBLIC id');
  assert.ok(!globalThis.__uploads[0].path.includes(S), 'the tenant id is not in the path');
  const [l] = await q('select image_url from market_listings');
  assert.ok(l.image_url.includes('/market-images/' + pub + '/') && l.image_url.endsWith('.png'));
  fireEvent.click(await screen.findByText('Remove picture', {}, T));
  await until(async () => assert.equal((await q('select image_url from market_listings'))[0].image_url, null));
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

test('Maps: the shop sees the shopper\'s place and its own point, shares its vehicle\'s location only while on the way, and can stop', async () => {
  const shop = (await q('select public_id from market_seller_profiles'))[0].public_id;
  const listing = (await q('select id from market_listings'))[0].id;
  const oid = await asUser(U1, async (sql) => {
    await sql('select market_checkout($1,$2::jsonb,$3::jsonb,$4,$5)', ['REF-UI-0003', JSON.stringify([{ listing_id: listing, qty: 1 }]), JSON.stringify({ [shop]: { method: 'SELLER_DELIVERY', address: 'Plot 9, Ngong Road' } }), 'Achieng', '0733 111 222']);
    const id = (await sql("select id from market_orders where buyer_name = 'Achieng'"))[0].id;
    await sql('select market_set_delivery_pin($1, -1.31234, 36.77123)', [id]); return id;
  });
  as(OWNER); mount(<MarketOrdersPage />);
  let c = (await screen.findByText('Achieng', {}, T)).closest('article');
  fireEvent.click(within(c).getByText('Show on map'));
  await until(() => { if (!document.querySelector('[data-ordermap] .geo-drop') || !document.querySelector('[data-ordermap] .geo-shop')) throw new Error('pins not drawn yet'); });
  assert.match(body(), /in a straight line/); assert.match(body(), /by road \(estimate\)/);
  assert.equal(document.querySelector('[data-ordermap] .geo-courier'), null, 'no vehicle before dispatch');
  assert.equal(screen.queryByText('Share my location'), null, 'cannot share before the goods are on the way');
  assert.ok(document.querySelector('[data-ordermap] a[href*="destination=-1.31234,36.77123"]'), 'directions to the shopper');
  fireEvent.click(within(c).getByText('Accept order'));
  await until(async () => assert.equal((await q('select status from market_orders where id=$1', [oid]))[0].status, 'ACCEPTED'));
  fireEvent.click(screen.getByText(/In progress/)); c = (await screen.findByText('Achieng', {}, T)).closest('article');
  fireEvent.click(within(c).getByText('Mark ready'));
  await until(async () => assert.equal((await q('select status from market_orders where id=$1', [oid]))[0].status, 'READY'));
  await until(() => { const x = screen.getByText('Achieng').closest('article'); within(x).getByText('Out for delivery'); });   // wait for the list to redraw
  c = screen.getByText('Achieng').closest('article');
  fireEvent.click(within(c).getByText('Out for delivery'));
  await until(async () => assert.equal((await q('select status from market_orders where id=$1', [oid]))[0].status, 'DISPATCHED'));
  // a phone with a position
  Object.defineProperty(globalThis.navigator, 'geolocation', { configurable: true, value: { watchPosition: (ok) => { setTimeout(() => ok({ coords: { latitude: -1.295, longitude: 36.81, accuracy: 9 } }), 10); return 1; }, clearWatch() {} } });
  await until(() => { const x = screen.getByText('Achieng').closest('article'); if (within(x).queryByText('Mark ready') || within(x).queryByRole('button', { name: 'Out for delivery' })) throw new Error('list not refreshed'); });
  c = screen.getByText('Achieng').closest('article');
  if (within(c).queryByText('Show on map')) fireEvent.click(within(c).getByText('Show on map'));   // the card may be redrawn after the status change
  const share = await screen.findByText('Share my location', {}, T);
  fireEvent.click(share);
  await until(async () => assert.equal(Number((await q('select lat::float8 lat from market_delivery_live where order_id=$1', [oid]))[0]?.lat), -1.295));
  const seen = await asUser(U1, async (sql) => (await sql('select market_track_order($1) r', [oid]))[0].r);
  assert.equal(seen.courier.by, 'seller'); assert.ok(seen.on_the_way, 'the shopper sees the vehicle');
  fireEvent.click(await screen.findByText('Stop sharing', {}, T));
  await until(async () => assert.equal((await q('select count(*)::int n from market_delivery_live where order_id=$1', [oid]))[0].n, 0));
  await screen.findByText('Share my location', {}, T);
});

test('Other places: the owner chooses which places show on the market; nothing is typed twice; a place without a town is refused; a viewer cannot change anything', async () => {
  await q(`insert into network_business_locations (tenant_id, label, county, town, address_text, latitude, longitude, is_default) values ($1,'Westlands Branch','Nairobi','Westlands','SECRET-ADDRESS Mall 3',-1.2676,36.8108,false), ($1,'Roadside Pick-up','Nairobi',null,'SECRET-ADDRESS Gate',-1.29,36.78,false)`, [S]);
  as(OWNER); mount(<MarketShopPage />);
  await screen.findByText('Other places on Umova Market', {}, T);
  const row = (await screen.findByText('Westlands Branch', {}, T)).closest('li');
  assert.ok(!body().includes('SECRET-ADDRESS'), 'address words are never shown on this page');
  assert.equal(within(row).queryByLabelText(/Latitude|Longitude|Town/), null, 'nothing about the place is typed again here');
  type('Kind of Westlands Branch', 'COLLECTION_POINT');
  fireEvent.click(within(row).getByRole('switch', { name: /Show Westlands Branch on Umova Market/ }));
  fireEvent.click(within(row).getByRole('switch', { name: /Show Westlands Branch on the map/ }));
  type('Note for Westlands Branch', 'Ground floor, next to the pharmacy');
  fireEvent.click(within(row).getByText('Save Westlands Branch'));
  await within(row).findByText('Saved.', {}, T);
  const [p] = await q(`select p.kind, p.is_public, p.share_pin, p.note from market_shop_places p join network_business_locations l on l.id = p.location_id where l.label = 'Westlands Branch'`);
  assert.deepEqual(p, { kind: 'COLLECTION_POINT', is_public: true, share_pin: true, note: 'Ground floor, next to the pharmacy' });
  await until(() => assert.ok(screen.getByText('Roadside Pick-up').closest('li')));   // the list reloads after a save
  const row2 = screen.getByText('Roadside Pick-up').closest('li');
  fireEvent.click(within(row2).getByRole('switch', { name: /Show Roadside Pick-up on Umova Market/ }));
  fireEvent.click(within(row2).getByText('Save Roadside Pick-up'));
  await screen.findByText(/Add the town to this place in My Business Profile/, {}, T);
  assert.equal((await q(`select count(*)::int n from market_shop_places where is_public`))[0].n, 1, 'the refused place was not published');
  cleanup(); as(VIEWER); mount(<MarketShopPage />);
  await screen.findByText('Other places on Umova Market', {}, T);
  assert.equal(screen.queryByText('Save Westlands Branch'), null, 'no save buttons without the settings right');
});

test('Business location: the market follows My Business (one source), the pin stays private until the owner opts in, then it is shared rounded', async () => {
  await q("delete from network_business_locations where tenant_id=$1", [S]);
  as(OWNER);
  const view = async () => (await q("select market_shops_in_view(-2,36,0,38) j"))[0].j;
  const mine = async () => (await q("select county, town, latitude::float8 lat, longitude::float8 lng, share_pin, is_public from market_seller_profiles where tenant_id=$1", [S]))[0];
  // 10. the owner sets the business location once, in My Business...
  await networkService.saveLocation({ label: 'Main shop', county: 'Kiambu', town: 'Kikuyu', areaText: 'Kikuyu Market', landmark: 'Next to the chemist', addressText: 'PRIVATE-DOOR-7', latitude: -1.245612, longitude: 36.654399, pinConfirmed: true, gpsAccuracyM: 12 });
  // ...and the market profile has it, without anything typed on the market side
  await until(async () => { const m = await mine(); assert.deepEqual([m.county, m.town, m.lat, m.lng], ['Kiambu', 'Kikuyu', -1.245612, 36.654399]); });
  // 9. sharing stays opt-in: by default nothing is on the public map
  let m = await mine(); assert.deepEqual([m.share_pin, m.is_public], [false, false]);
  assert.ok(!JSON.stringify(await view()).includes('Kikuyu Market'), 'not on the public map before the owner opts in');
  await q("update market_seller_profiles set is_public=true, share_pin=true where tenant_id=$1", [S]);
  const shared = JSON.stringify(await view());
  assert.ok(/-1\.246/.test(shared) && /36\.654/.test(shared), 'shared rounded to 3 decimals');
  assert.ok(!/-1\.2456123|36\.6543987/.test(shared), 'the exact pin is never public');
  for (const w of ['PRIVATE-DOOR-7', 'Next to the chemist', 'tenant_id', 'Kikuyu Market']) assert.ok(!shared.includes(w), 'not public: ' + w);
  // moving the pin in My Business moves the market's too, and the opt-in choices are left alone
  await networkService.saveLocation({ id: (await q("select id from network_business_locations where tenant_id=$1", [S]))[0].id, label: 'Main shop', county: 'Kiambu', town: 'Limuru', latitude: -1.1111, longitude: 36.5555, pinConfirmed: true });
  await until(async () => { const x = await mine(); assert.deepEqual([x.town, x.lat, x.lng, x.share_pin, x.is_public], ['Limuru', -1.1111, 36.5555, true, true]); });
  assert.ok(/-1\.111/.test(JSON.stringify(await view())));
  // turning sharing off hides it again at once
  await q("update market_seller_profiles set share_pin=false where tenant_id=$1", [S]);
  assert.ok(!/-1\.111/.test(JSON.stringify(await view())));
  await q("delete from network_business_locations where tenant_id=$1", [S]);
});
