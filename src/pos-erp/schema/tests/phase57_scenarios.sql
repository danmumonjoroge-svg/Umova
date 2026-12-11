-- Scenarios for phase57 (administrators, profiles, locations, verification) on a SCRATCH database (run by phase57_run.sh). Results land in t_res.
CREATE TABLE t_res (n serial, name text, ok boolean);
CREATE TABLE kv (k text PRIMARY KEY, v text);
GRANT ALL ON t_res, kv TO PUBLIC; GRANT USAGE ON SEQUENCE t_res_n_seq TO PUBLIC;
CREATE FUNCTION chk(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_res(name, ok) VALUES (p_name, coalesce(p_ok, false)) $$;
CREATE FUNCTION try(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION trym(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION kvv(p text) RETURNS text LANGUAGE sql AS $$ SELECT v FROM kv WHERE k = p $$;
CREATE FUNCTION put(k text, v text) RETURNS void LANGUAGE sql AS $$ INSERT INTO kv VALUES (k, v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;
-- a business session: tenant, permissions, optional signed-in user; the session IS a POS session
CREATE FUNCTION as_biz(t text, perms text, uid text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('test.tenant', t, false), set_config('test.perms', perms, false), set_config('test.pos', 'on', false), set_config('test.uid', coalesce(uid, ''), false) $$;
-- a platform administrator session: signed in, NOT a business session, no tenant
CREATE FUNCTION as_admin(uid text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('test.tenant', '', false), set_config('test.perms', '', false), set_config('test.pos', 'off', false), set_config('test.uid', coalesce(uid, ''), false) $$;
GRANT EXECUTE ON FUNCTION chk(text, boolean), try(text), trym(text), kvv(text), put(text, text), as_biz(text, text, text), as_admin(text) TO PUBLIC;

\set S  '00000000-0000-0000-0000-0000000000a1'
\set B  '00000000-0000-0000-0000-0000000000a2'
\set S2 '00000000-0000-0000-0000-0000000000a3'
\set X  '00000000-0000-0000-0000-0000000000a4'
\set N  '00000000-0000-0000-0000-0000000000a5'
\set SUPER   '00000000-0000-0000-0000-00000000f001'
\set SUPPORT '00000000-0000-0000-0000-00000000f002'
\set CAT     '00000000-0000-0000-0000-00000000f003'
\set LOG     '00000000-0000-0000-0000-00000000f004'
\set OFF     '00000000-0000-0000-0000-00000000f005'
\set SUPER2  '00000000-0000-0000-0000-00000000f006'
\set PLAIN   '00000000-0000-0000-0000-00000000f007'
\set STAFFU  '00000000-0000-0000-0000-00000000f008'
\set NEWADM  '00000000-0000-0000-0000-00000000f009'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'
\set BUY 'purchases.create,inventory.view'
\set NOPERM 'nothing.here'

-- businesses existed BEFORE the migration in real life; here phase57 already ran on an empty database, so only N (created after) has no profile row
INSERT INTO pos_tenants VALUES (:'S','Mwangi Wholesalers','0700000001','approved'),(:'B','Kikuyu Retail','0700000002','approved'),
  (:'S2','Limuru Traders','0700000003','approved'),(:'X','Other Shop','0700000004','approved'),(:'N','New Shop No Profile','0700000005','approved');
INSERT INTO auth.users VALUES (:'SUPER'),(:'SUPPORT'),(:'CAT'),(:'LOG'),(:'OFF'),(:'SUPER2'),(:'PLAIN'),(:'STAFFU'),(:'NEWADM');
INSERT INTO pos_staff (pos_tenant_id, auth_user_id) VALUES (:'S', :'STAFFU');
-- the first administrator is made by hand (service role / SQL editor), as the file header says
INSERT INTO network_admins (auth_user_id, display_name, admin_role) VALUES (:'SUPER','Sue Super','SUPER'),(:'SUPPORT','Sam Support','SUPPORT'),
  (:'CAT','Cathy Catalogue','CATALOGUE'),(:'LOG','Lou Logistics','LOGISTICS');
INSERT INTO network_admins (auth_user_id, display_name, admin_role, is_active) VALUES (:'OFF','Olga Off','SUPPORT',false);
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1',:'S',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, name, is_active) VALUES ('00000000-0000-0000-0000-0000000000c1',:'S',true,'Oil item','active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',50);

-- ============ 1. everything is locked ============
SELECT chk('the six tables have row security on', (SELECT count(*) FROM pg_class WHERE relname IN ('network_admins','network_audit_log','network_business_profiles','network_business_locations','network_verifications','network_settings') AND relrowsecurity) = 6);
SELECT chk('no business or visitor has any right on the six tables',
  NOT EXISTS (SELECT 1 FROM unnest(ARRAY['network_admins','network_audit_log','network_business_profiles','network_business_locations','network_verifications','network_settings']) t,
              unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, t, p)));
SELECT chk('the audit log sequence is locked too', NOT has_sequence_privilege('authenticated','network_audit_log_id_seq','USAGE') AND NOT has_sequence_privilege('anon','network_audit_log_id_seq','USAGE'));
SELECT chk('the internal helpers cannot be called by a business',
  NOT EXISTS (SELECT 1 FROM unnest(ARRAY['_net_admin(text[])','_net_admin_not_staff(uuid,uuid)','_net_admin_audit(uuid,text,uuid,text,text,jsonb,jsonb,text)','_net_verification_state(uuid)',
    '_net_setting_int(text,integer)','_net_locations_json(uuid)','_net_profile_json(uuid)','_net_audit_immutable()','_net_profile_guard()','_net_admin_not_staff_trg()']) f
    WHERE has_function_privilege('authenticated', f, 'EXECUTE') OR has_function_privilege('anon', f, 'EXECUTE')));
SELECT chk('the 22 API functions are callable by signed-in users and not by visitors',
  (SELECT count(*) FROM pg_proc WHERE proname IN ('network_my_profile','network_save_my_profile','network_supplier_profile','network_my_locations','network_save_location','network_remove_location',
    'network_my_verification','network_submit_verification','network_withdraw_verification','network_admin_me','network_admin_admins','network_admin_set_admin','network_admin_businesses',
    'network_admin_verification_queue','network_admin_verification_decide','network_admin_verify_location','network_admin_audit','network_admin_catalogue_queue',
    'network_admin_catalogue_approve','network_admin_catalogue_reject','network_admin_settings','network_admin_set_setting')
    AND has_function_privilege('authenticated', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE')) = 22);
SELECT chk('every API function is SECURITY DEFINER with a fixed search path',
  NOT EXISTS (SELECT 1 FROM pg_proc WHERE (proname LIKE 'network\_admin\_%' OR proname IN ('network_my_profile','network_save_my_profile','network_supplier_profile','network_my_locations',
    'network_save_location','network_remove_location','network_my_verification','network_submit_verification','network_withdraw_verification'))
    AND (NOT prosecdef OR proconfig IS NULL OR NOT (proconfig::text ~ 'search_path'))));
SELECT chk('the phase55 staff helpers are still closed to businesses', NOT has_function_privilege('authenticated','_net_catalogue_approve(uuid,text)','EXECUTE') AND NOT has_function_privilege('authenticated','_net_catalogue_reject(uuid,text)','EXECUTE'));

-- ============ 2. the administrator gate ============
SELECT as_biz(:'S', :'SUP', :'SUPER');   -- a business session, even if the signed-in user also happens to be an administrator
SELECT chk('a business session is refused by every admin function, even for an administrator user',
  (SELECT bool_and(try(q) = '42501') FROM unnest(ARRAY['select network_admin_me()','select network_admin_admins()','select network_admin_businesses()','select network_admin_verification_queue()',
    'select network_admin_catalogue_queue()','select network_admin_settings()','select network_admin_audit()']) q));
SELECT as_admin(:'PLAIN');
SELECT chk('a signed-in user who is not an administrator is refused', (SELECT bool_and(try(q) = '42501') FROM unnest(ARRAY['select network_admin_me()','select network_admin_admins()','select network_admin_businesses()',
  'select network_admin_settings()','select network_admin_audit()']) q));
SELECT as_admin(NULL);
SELECT chk('a call with no signed-in user is refused', try('select network_admin_me()') = '42501');
SELECT as_admin(:'OFF');
SELECT chk('an administrator who is not active is refused', try('select network_admin_me()') = '42501' AND try('select network_admin_businesses()') = '42501');
SELECT as_admin(:'SUPPORT');
SELECT chk('SUPPORT can use the SUPPORT tools', try('select network_admin_businesses()') = 'OK' AND try('select network_admin_verification_queue()') = 'OK' AND try('select network_admin_audit()') = 'OK');
SELECT chk('SUPPORT cannot use CATALOGUE, SUPER-only or settings-write tools', try('select network_admin_catalogue_queue()') = '42501' AND try('select network_admin_admins()') = '42501'
  AND try($q$select network_admin_set_setting('verification.validity_days','100','test')$q$) = '42501');
SELECT chk('any administrator can read who they are and the settings', try('select network_admin_me()') = 'OK' AND try('select network_admin_settings()') = 'OK');
SELECT as_admin(:'CAT');
SELECT chk('CATALOGUE can use catalogue tools only', try('select network_admin_catalogue_queue()') = 'OK' AND try('select network_admin_businesses()') = '42501' AND try('select network_admin_audit()') = '42501');
SELECT as_admin(:'LOG');
SELECT chk('LOGISTICS owns no action yet (it can read who it is and the settings)', try('select network_admin_me()') = 'OK' AND try('select network_admin_settings()') = 'OK'
  AND try('select network_admin_businesses()') = '42501' AND try('select network_admin_catalogue_queue()') = '42501');
SELECT as_admin(:'SUPER');
SELECT chk('SUPER passes every role check', try('select network_admin_businesses()') = 'OK' AND try('select network_admin_catalogue_queue()') = 'OK' AND try('select network_admin_admins()') = 'OK' AND try('select network_admin_audit()') = 'OK');
SELECT as_admin(:'PLAIN');
SELECT put('m1', trym('select network_admin_me()'));
SELECT as_admin(:'OFF');
SELECT put('m2', trym('select network_admin_me()'));
SELECT as_admin(:'CAT');
SELECT put('m3', trym('select network_admin_businesses()'));
SELECT chk('every refusal says the same words, so a business learns nothing about who is an administrator', kvv('m1') = 'Not allowed.' AND kvv('m2') = 'Not allowed.' AND kvv('m3') = 'Not allowed.');
SELECT as_admin(:'SUPER');
SELECT chk('an administrator is not a business: business functions refuse an administrator session', try('select network_my_profile()') = '42501' AND try('select network_my_locations()') = '42501');
SELECT chk('a business staff member cannot be made an administrator', try(format($q$insert into network_admins (auth_user_id, display_name, admin_role) values (%L,'Staff Person','SUPPORT')$q$, :'STAFFU')) = '22023');
SELECT chk('and the API refuses it too', try(format($q$select network_admin_set_admin(%L,'Staff Person','SUPPORT',true,'trying')$q$, :'STAFFU')) = '22023');

-- ============ 3. administrators manage administrators (SUPER only) ============
SELECT chk('add an administrator', (network_admin_set_admin(:'NEWADM','New Admin','SUPPORT',true,'new support person') ->> 'admin_role') = 'SUPPORT');
SELECT chk('the new administrator is in the list', EXISTS (SELECT 1 FROM jsonb_array_elements(network_admin_admins()) e WHERE e ->> 'user' = :'NEWADM'));
SELECT chk('an administrator cannot change themselves', try(format($q$select network_admin_set_admin(%L,'Sue Super','SUPPORT',true,'oops')$q$, :'SUPER')) = '22023');
SELECT chk('unknown role, missing name, missing reason, unknown user are refused',
  try(format($q$select network_admin_set_admin(%L,'New Admin','BOSS',true,'x1x')$q$, :'NEWADM')) = '22023'
  AND try(format($q$select network_admin_set_admin(%L,'','SUPPORT',true,'x1x')$q$, :'NEWADM')) = '22023'
  AND try(format($q$select network_admin_set_admin(%L,'New Admin','SUPPORT',true,'')$q$, :'NEWADM')) = '22023'
  AND try($q$select network_admin_set_admin('00000000-0000-0000-0000-00000000ffff','Ghost','SUPPORT',true,'no such user')$q$) = '22023');
SELECT as_admin(:'NEWADM');
SELECT chk('a new SUPPORT administrator can work at once', try('select network_admin_businesses()') = 'OK' AND try('select network_admin_admins()') = '42501');
SELECT as_admin(:'SUPER');
SELECT network_admin_set_admin(:'NEWADM','New Admin','SUPPORT',false,'left the team');
SELECT as_admin(:'NEWADM');
SELECT chk('a deactivated administrator loses access on the very next call', try('select network_admin_businesses()') = '42501');
SELECT as_admin(:'SUPER');
SELECT network_admin_set_admin(:'SUPER2','Second Super','SUPER',true,'backup super');
SELECT chk('a second SUPER can be added', (SELECT admin_role FROM network_admins WHERE auth_user_id = :'SUPER2') = 'SUPER');
SELECT as_admin(:'SUPER2');
SELECT network_admin_set_admin(:'SUPER','Sue Super','SUPPORT',true,'step down');
SELECT chk('a SUPER can be demoted by another SUPER, and one SUPER always remains', (SELECT count(*) FROM network_admins WHERE admin_role = 'SUPER' AND is_active) = 1);
SELECT network_admin_set_admin(:'SUPER','Sue Super','SUPER',true,'step back up');

-- ============ 4. my profile ============
SELECT as_biz(:'N', :'BUY');
SELECT chk('a business with no profile row yet still sees one (name from the business record, nothing public, not verified)',
  (network_my_profile() ->> 'display_name') = 'New Shop No Profile' AND (network_my_profile() ->> 'public_listing') = 'false' AND (network_my_profile() ->> 'verification_status') = 'NOT_VERIFIED');
SELECT chk('reading needs one of the read permissions', (SELECT try('select network_my_profile()') = 'OK'));
SELECT as_biz(:'N', :'NOPERM');
SELECT chk('reading without a permission is refused', try('select network_my_profile()') = '42501');
SELECT as_biz(:'N', :'BUY');
SELECT chk('saving needs settings.manage', try($q$select network_save_my_profile('New Name')$q$) = '42501');
SELECT as_biz(:'S', :'SUP');
SELECT chk('save: name, description, types, roles, public listing, phone choice, hours',
  (network_save_my_profile('Mwangi Wholesale', 'Bulk oil and sugar', 'https://example.com/logo.png', ARRAY['Wholesaler','Distributor'], ARRAY['supplier'], true, '{"phone": true}', '{"mon":"8-17"}') ->> 'display_name') = 'Mwangi Wholesale');
SELECT chk('the profile reads back as saved', (network_my_profile() -> 'trade_roles') = '["SUPPLIER"]'::jsonb AND (network_my_profile() ->> 'public_listing') = 'true'
  AND (network_my_profile() #>> '{contact_visibility,phone}') = 'true' AND (network_my_profile() -> 'business_types') = '["Distributor","Wholesaler"]'::jsonb);
SELECT put('partial', network_save_my_profile(NULL, 'New words')::text);
SELECT chk('a partial save leaves the other fields alone', (kvv('partial')::jsonb ->> 'display_name') = 'Mwangi Wholesale'
  AND (network_my_profile() ->> 'description') = 'New words' AND (network_my_profile() ->> 'public_listing') = 'true');
SELECT chk('a bad name, long description, plain-http logo, 9 types, unknown role are refused',
  try($q$select network_save_my_profile('A')$q$) = '22023' AND try(format($q$select network_save_my_profile(NULL, %L)$q$, repeat('x', 601))) = '22023'
  AND try($q$select network_save_my_profile(NULL, NULL, 'http://example.com/l.png')$q$) = '22023'
  AND try($q$select network_save_my_profile(NULL, NULL, NULL, ARRAY['a','b','c','d','e','f','g','h','i'])$q$) = '22023'
  AND try($q$select network_save_my_profile(NULL, NULL, NULL, NULL, ARRAY['BOSS'])$q$) = '22023');
SELECT chk('contact choices can only say yes or no to the phone; opening hours must be an object',
  try($q$select network_save_my_profile(NULL,NULL,NULL,NULL,NULL,NULL,'{"email": true}')$q$) = '22023' AND try($q$select network_save_my_profile(NULL,NULL,NULL,NULL,NULL,NULL,'{"phone": "yes"}')$q$) = '22023'
  AND try($q$select network_save_my_profile(NULL,NULL,NULL,NULL,NULL,NULL,NULL,'["mon"]')$q$) = '22023');
SELECT chk('an empty logo link clears the logo', (network_save_my_profile(NULL, NULL, '') ->> 'logo_url') IS NULL);
SELECT as_biz(:'N', :'SUP');
SELECT put('firstsave', network_save_my_profile(NULL, 'Hello')::text);
SELECT chk('the first save for a business with no row creates it', (kvv('firstsave')::jsonb ->> 'display_name') = 'New Shop No Profile'
  AND (SELECT count(*) FROM network_business_profiles WHERE tenant_id = :'N') = 1);

-- ============ 5. the business cannot set its own verification ============
SELECT as_biz(:'S', :'SUP');
SELECT chk('verification is not something the save function can change', (SELECT verification_status FROM network_business_profiles WHERE tenant_id = :'S') = 'NOT_VERIFIED');
SET ROLE authenticated;
SELECT put('direct', try($q$update network_business_profiles set verification_status = 'VERIFIED' where tenant_id = '00000000-0000-0000-0000-0000000000a1'$q$));
SELECT put('direct2', try($q$select * from network_audit_log$q$));
SELECT put('direct3', try($q$select * from network_admins$q$));
RESET ROLE;
SELECT chk('a business cannot write the profile table directly, nor read the audit log or the administrator list', kvv('direct') = '42501' AND kvv('direct2') = '42501' AND kvv('direct3') = '42501');
SELECT chk('even the table owner cannot flip verification outside the verification process (trigger)',
  try($q$update network_business_profiles set verification_status = 'VERIFIED' where tenant_id = '00000000-0000-0000-0000-0000000000a1'$q$) = '42501'
  AND try($q$update network_business_profiles set verification_expires_at = now() + interval '1 day' where tenant_id = '00000000-0000-0000-0000-0000000000a1'$q$) = '42501');
SELECT chk('other profile fields still update normally', try($q$update network_business_profiles set description = 'x' where tenant_id = '00000000-0000-0000-0000-0000000000a1'$q$) = 'OK');

-- ============ 6. my locations ============
SELECT as_biz(:'S', :'SUP');
SELECT chk('a pin is required, within the globe', try($q$select network_save_location(NULL,'Shop',NULL,36.7)$q$) = '22023' AND try($q$select network_save_location(NULL,'Shop',91,36.7)$q$) = '22023'
  AND try($q$select network_save_location(NULL,'Shop',-1.2,181)$q$) = '22023');
SELECT chk('a name is required, the pin source must be known', try($q$select network_save_location(NULL,'',-1.2,36.7)$q$) = '22023' AND try($q$select network_save_location(NULL,'Shop',-1.2,36.7,NULL,NULL,NULL,NULL,NULL,'GUESS')$q$) = '22023');
SELECT put('l1', (network_save_location(NULL, 'Main shop', -1.2456789, 36.6543219, 'Opposite the market', 'Kiambu', 'Kikuyu') -> 0 ->> 'id'));
SELECT chk('the first place becomes the default and a dispatch point; the pin is stored to 6 places',
  (SELECT is_default AND is_dispatch_point AND latitude = -1.245679 AND longitude = 36.654322 FROM network_business_locations WHERE id = kvv('l1')::uuid));
SELECT put('l2', (SELECT e ->> 'id' FROM jsonb_array_elements(network_save_location(NULL, 'Store', -1.30, 36.80, NULL, 'Nairobi', 'Industrial Area')) e WHERE e ->> 'label' = 'Store'));
SELECT chk('the second place is not the default and not a dispatch point', (SELECT NOT is_default AND NOT is_dispatch_point FROM network_business_locations WHERE id = kvv('l2')::uuid));
SELECT network_save_location(kvv('l2')::uuid, 'Store', -1.30, 36.80, NULL, 'Nairobi', 'Industrial Area', true, true);
SELECT chk('choosing a new default moves it: exactly one default', (SELECT count(*) FROM network_business_locations WHERE tenant_id = :'S' AND is_active AND is_default) = 1
  AND (SELECT is_default FROM network_business_locations WHERE id = kvv('l2')::uuid));
SELECT chk('the default cannot be switched off directly (pick another instead)', try(format($q$select network_save_location(%L,'Store',-1.30,36.80,NULL,NULL,NULL,false)$q$, kvv('l2'))) = '22023');
SELECT chk('the database itself refuses two defaults', try(format($q$update network_business_locations set is_default = true where id = %L$q$, kvv('l1'))) = '23505');
SELECT as_admin(:'SUPPORT');
SELECT network_admin_verify_location(kvv('l1')::uuid, 'visited');
SELECT as_biz(:'S', :'SUP');
SELECT chk('an administrator verified the place', (SELECT verified_at IS NOT NULL FROM network_business_locations WHERE id = kvv('l1')::uuid));
SELECT network_save_location(kvv('l1')::uuid, 'Main shop (renamed)', -1.245679, 36.654322, 'Opposite the market', 'Kiambu', 'Kikuyu');
SELECT chk('renaming keeps the verified mark', (SELECT verified_at IS NOT NULL FROM network_business_locations WHERE id = kvv('l1')::uuid));
SELECT network_save_location(kvv('l1')::uuid, 'Main shop (renamed)', -1.25, 36.66, 'Opposite the market', 'Kiambu', 'Kikuyu');
SELECT chk('moving the pin clears the verified mark', (SELECT verified_at IS NULL FROM network_business_locations WHERE id = kvv('l1')::uuid));
SELECT as_biz(:'B', :'SUP');
SELECT chk('another business cannot edit or remove my place, and gets the same answer as for a place that does not exist',
  try(format($q$select network_save_location(%L,'Mine now',-1,36)$q$, kvv('l1'))) = '42501' AND try(format($q$select network_remove_location(%L)$q$, kvv('l1'))) = '42501'
  AND try($q$select network_remove_location('00000000-0000-0000-0000-00000000dead')$q$) = '42501');
SELECT chk('another business does not see my places', jsonb_array_length(network_my_locations()) = 0);
SELECT as_biz(:'S', :'BUY');
SELECT chk('reading places needs only a read permission; saving and removing need settings.manage', jsonb_array_length(network_my_locations()) = 2
  AND try($q$select network_save_location(NULL,'Shop',-1,36)$q$) = '42501' AND try(format($q$select network_remove_location(%L)$q$, kvv('l1'))) = '42501');
SELECT as_biz(:'S', :'SUP');
SELECT network_remove_location(kvv('l2')::uuid);
SELECT chk('removing the default hands the default to the remaining place', (SELECT is_default FROM network_business_locations WHERE id = kvv('l1')::uuid) AND jsonb_array_length(network_my_locations()) = 1);
SELECT chk('a removed place is kept in the table, switched off', (SELECT NOT is_active AND NOT is_default AND NOT is_dispatch_point FROM network_business_locations WHERE id = kvv('l2')::uuid));
SELECT chk('removing it again is refused', try(format($q$select network_remove_location(%L)$q$, kvv('l2'))) = '42501');
SELECT as_biz(:'S2', :'SUP');
DO $$ DECLARE i int; BEGIN FOR i IN 1..20 LOOP PERFORM network_save_location(NULL, 'P' || i, -1 - i / 100.0, 36 + i / 100.0); END LOOP; END $$;
SELECT chk('20 places are allowed, the 21st is refused', jsonb_array_length(network_my_locations()) = 20 AND try($q$select network_save_location(NULL,'One too many',-2,37)$q$) = '22023');

-- ============ 7. what other businesses can see of me ============
SELECT as_biz(:'X', :'SUP');
SELECT network_save_my_profile('Other Shop Ltd');
SELECT as_biz(:'B', :'BUY');
SELECT chk('a business that is not listed publicly is hidden from a stranger; a missing business looks the same',
  (SELECT trym(format($q$select network_supplier_profile(%L)$q$, :'X'))) = 'Business not found.' AND (SELECT trym($q$select network_supplier_profile('00000000-0000-0000-0000-00000000dead')$q$)) = 'Business not found.');
SELECT chk('a listed business is visible', try(format($q$select network_supplier_profile(%L)$q$, :'S')) = 'OK');
SELECT chk('it shows name, roles, the town and county of the default place, the phone because the owner allowed it, and not verified',
  (network_supplier_profile(:'S') ->> 'display_name') = 'Mwangi Wholesale' AND (network_supplier_profile(:'S') ->> 'town') = 'Kikuyu' AND (network_supplier_profile(:'S') ->> 'county') = 'Kiambu'
  AND (network_supplier_profile(:'S') ->> 'phone') = '0700000001' AND (network_supplier_profile(:'S') ->> 'verified') = 'false');
SELECT chk('it never shows coordinates, address words, tenant staff or any private field',
  NOT (network_supplier_profile(:'S') ?| ARRAY['latitude','longitude','address_text','locations','sku','cost','stock','verification_status','participation_status','contact_visibility']));
SELECT as_biz(:'S', :'SUP');
SELECT network_save_my_profile(NULL, NULL, NULL, NULL, NULL, NULL, '{"phone": false}');
SELECT as_biz(:'B', :'BUY');
SELECT chk('the phone is hidden when the owner turns it off', (network_supplier_profile(:'S') ->> 'phone') IS NULL);
SELECT as_biz(:'S', :'SUP');
SELECT network_save_my_profile(NULL, NULL, NULL, NULL, NULL, false);
SELECT as_biz(:'B', :'BUY');
SELECT chk('switching public listing off hides the business again', try(format($q$select network_supplier_profile(%L)$q$, :'S')) = '42501');
INSERT INTO network_connections (requester_tenant, target_tenant, status) VALUES (:'B', :'S', 'ACCEPTED');
SELECT chk('but a connected business still sees it', try(format($q$select network_supplier_profile(%L)$q$, :'S')) = 'OK');
SELECT as_biz(:'B', :'SUP');
SELECT network_save_my_profile('Kikuyu Retail Ltd');
SELECT as_biz(:'B', :'BUY');
SELECT chk('a business can always see its own profile, even when not listed', (network_supplier_profile(:'B') ->> 'display_name') = 'Kikuyu Retail Ltd');
UPDATE network_business_profiles SET participation_status = 'SUSPENDED' WHERE tenant_id = :'S';
SELECT chk('a suspended business is hidden even from connections', try(format($q$select network_supplier_profile(%L)$q$, :'S')) = '42501');
UPDATE network_business_profiles SET participation_status = 'ACTIVE' WHERE tenant_id = :'S';

-- ============ 8. verification: submit, review, approve, expire ============
SELECT as_biz(:'S', :'BUY');
SELECT chk('submitting needs settings.manage', try($q$select network_submit_verification('[{"kind":"KRA_PIN","ref":"docs/pin.pdf"}]')$q$) = '42501');
SELECT as_biz(:'S', :'SUP');
SELECT chk('documents are checked: none, too many, bad kind, no reference, long reference, not a list',
  try($q$select network_submit_verification('[]')$q$) = '22023'
  AND try(format($q$select network_submit_verification(%L::jsonb)$q$, (SELECT jsonb_agg(jsonb_build_object('kind','OTHER','ref','a'))::text FROM generate_series(1,11)))) = '22023'
  AND try($q$select network_submit_verification('[{"kind":"SELFIE","ref":"x"}]')$q$) = '22023'
  AND try($q$select network_submit_verification('[{"kind":"ID"}]')$q$) = '22023'
  AND try(format($q$select network_submit_verification(%L::jsonb)$q$, '[{"kind":"ID","ref":"' || repeat('r', 301) || '"}]')) = '22023'
  AND try($q$select network_submit_verification('{"kind":"ID","ref":"x"}')$q$) = '22023');
SELECT chk('submit: the status becomes PENDING', (network_submit_verification('[{"kind":"BUSINESS_REGISTRATION","ref":"docs/cert.pdf","note":"2019"},{"kind":"KRA_PIN","ref":"docs/pin.pdf"}]', 'please check') ->> 'status') = 'PENDING');
SELECT chk('a second submission while one waits is refused', try($q$select network_submit_verification('[{"kind":"ID","ref":"x"}]')$q$) = '22023');
SELECT chk('the business sees its latest case', (network_my_verification() #>> '{latest,status}') = 'PENDING' AND jsonb_array_length(network_my_verification() #> '{latest,documents}') = 2);
SELECT put('withdrawn', network_withdraw_verification()::text);
SELECT chk('withdrawing puts the status back', (kvv('withdrawn')::jsonb ->> 'status') = 'NOT_VERIFIED' AND (network_my_verification() #>> '{latest,status}') = 'WITHDRAWN');
SELECT chk('withdrawing with nothing waiting is refused', try('select network_withdraw_verification()') = '22023');
SELECT network_submit_verification('[{"kind":"BUSINESS_REGISTRATION","ref":"docs/cert.pdf"}]');
SELECT as_biz(:'B', :'SUP');
SELECT chk('another business sees nothing of S''s case', (network_my_verification() ->> 'status') = 'NOT_VERIFIED' AND (network_my_verification() -> 'latest') = 'null'::jsonb);
SELECT as_admin(:'CAT');
SELECT chk('only SUPPORT or SUPER can see the queue', try('select network_admin_verification_queue()') = '42501');
SELECT as_admin(:'SUPPORT');
SELECT chk('the queue lists the case with its documents and the places', jsonb_array_length(network_admin_verification_queue()) = 1
  AND (network_admin_verification_queue() -> 0 ->> 'business_name') = 'Mwangi Wholesalers' AND jsonb_array_length(network_admin_verification_queue() -> 0 -> 'documents') = 1
  AND jsonb_array_length(network_admin_verification_queue() -> 0 -> 'locations') = 1);
SELECT put('v1', network_admin_verification_queue() -> 0 ->> 'id');
SELECT chk('a rejection needs a reason; a decision must be APPROVED or REJECTED', try(format($q$select network_admin_verification_decide(%L,'REJECTED')$q$, kvv('v1'))) = '22023'
  AND try(format($q$select network_admin_verification_decide(%L,'MAYBE','x')$q$, kvv('v1'))) = '22023');
SELECT as_biz(:'B', :'SUP');
SELECT chk('a business cannot decide a case', try(format($q$select network_admin_verification_decide(%L,'APPROVED')$q$, kvv('v1'))) = '42501');
SELECT as_admin(:'SUPPORT');
SELECT network_admin_verification_decide(kvv('v1')::uuid, 'REJECTED', 'The certificate is not readable');
SELECT chk('rejected: the case and the profile both say so, with the reason', (SELECT status FROM network_verifications WHERE id = kvv('v1')::uuid) = 'REJECTED'
  AND (SELECT verification_status FROM network_business_profiles WHERE tenant_id = :'S') = 'REJECTED');
SELECT chk('a decided case cannot be decided again', try(format($q$select network_admin_verification_decide(%L,'APPROVED')$q$, kvv('v1'))) = '22023');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the business sees the reason', (network_my_verification() #>> '{latest,decision_reason}') = 'The certificate is not readable' AND (network_my_verification() ->> 'status') = 'REJECTED');
SELECT network_submit_verification('[{"kind":"BUSINESS_REGISTRATION","ref":"docs/cert-clear.pdf"}]');
SELECT chk('after a rejection the business can apply again', (network_my_verification() ->> 'status') = 'PENDING');
SELECT as_admin(:'SUPPORT');
SELECT put('v2', network_admin_verification_queue() -> 0 ->> 'id');
SELECT chk('an expiry in the past is refused', try(format($q$select network_admin_verification_decide(%L,'APPROVED',NULL,now() - interval '1 day')$q$, kvv('v2'))) = '22023');
SELECT network_admin_verification_decide(kvv('v2')::uuid, 'APPROVED', 'documents checked');
SELECT chk('approved: VERIFIED, expires in about a year (the setting)', (SELECT verification_status FROM network_business_profiles WHERE tenant_id = :'S') = 'VERIFIED'
  AND (SELECT verification_expires_at BETWEEN now() + interval '364 days' AND now() + interval '366 days' FROM network_business_profiles WHERE tenant_id = :'S'));
SELECT as_biz(:'S', :'SUP');
SELECT network_save_my_profile(NULL, NULL, NULL, NULL, NULL, true);
SELECT as_biz(:'B', :'BUY');
SELECT chk('other businesses now see the verified badge', (network_supplier_profile(:'S') ->> 'verified') = 'true');
SELECT as_biz(:'S', :'SUP');
SELECT chk('a verified business cannot apply again', try($q$select network_submit_verification('[{"kind":"ID","ref":"x"}]')$q$) = '22023');
SELECT chk('saving the profile does not touch verification', (network_save_my_profile('Mwangi Wholesale') ->> 'verification_status') = 'VERIFIED');
-- expiry: move the expiry into the past the way the process would (switching the guard on for this one statement)
SELECT set_config('network.verif_ok', 'on', false);
UPDATE network_business_profiles SET verification_expires_at = now() - interval '1 hour' WHERE tenant_id = :'S';
SELECT set_config('network.verif_ok', 'off', false);
SELECT chk('an approval past its expiry reads as EXPIRED, with no scheduled job', (network_my_profile() ->> 'verification_status') = 'EXPIRED' AND (network_my_verification() ->> 'status') = 'EXPIRED');
SELECT as_biz(:'B', :'BUY');
SELECT chk('and the verified badge goes away', (network_supplier_profile(:'S') ->> 'verified') = 'false');
SELECT as_biz(:'S', :'SUP');
SELECT chk('an expired business can apply again', try($q$select network_submit_verification('[{"kind":"ID","ref":"renewal"}]')$q$) = 'OK');
SELECT as_admin(:'SUPPORT');
SELECT put('v3', network_admin_verification_queue() -> 0 ->> 'id');
-- a SUPPORT user who is ALSO staff of the business under review must not decide it
INSERT INTO pos_staff (pos_tenant_id, auth_user_id) VALUES (:'S', :'SUPPORT');
SELECT chk('an administrator who is staff of that business cannot decide its case', try(format($q$select network_admin_verification_decide(%L,'APPROVED')$q$, kvv('v3'))) = '42501'
  AND try(format($q$select network_admin_verify_location(%L)$q$, kvv('l1'))) = '42501');
DELETE FROM pos_staff WHERE auth_user_id = :'SUPPORT';
SELECT as_admin(:'SUPER');
SELECT chk('SUPER can set the validity period; bad values are refused', (network_admin_set_setting('verification.validity_days', '30', 'shorter trial') ->> 'value') = '30'
  AND try($q$select network_admin_set_setting('verification.validity_days','10','x1x')$q$) = '22023' AND try($q$select network_admin_set_setting('verification.validity_days','"a year"','x1x')$q$) = '22023'
  AND try($q$select network_admin_set_setting('verification.validity_days','100.5','x1x')$q$) = '22023' AND try($q$select network_admin_set_setting('verification.validity_days','2000','x1x')$q$) = '22023');
SELECT chk('an unknown setting, a missing reason and a missing value are refused', try($q$select network_admin_set_setting('delivery.free','1','x1x')$q$) = '22023'
  AND try($q$select network_admin_set_setting('verification.validity_days','60','')$q$) = '22023' AND try($q$select network_admin_set_setting('verification.validity_days',NULL,'x1x')$q$) = '22023');
SELECT as_admin(:'SUPPORT');
SELECT network_admin_verification_decide(kvv('v3')::uuid, 'APPROVED', NULL, now() + interval '10 days');
SELECT chk('a custom expiry date can be given (10 days)', (SELECT verification_expires_at BETWEEN now() + interval '9 days' AND now() + interval '11 days' FROM network_business_profiles WHERE tenant_id = :'S'));
SELECT as_biz(:'X', :'SUP');
SELECT network_submit_verification('[{"kind":"KRA_PIN","ref":"x/pin.pdf"}]');
SELECT as_admin(:'SUPPORT');
SELECT put('v4', (SELECT e ->> 'id' FROM jsonb_array_elements(network_admin_verification_queue()) e WHERE e ->> 'business_name' = 'Other Shop'));
SELECT network_admin_verification_decide(kvv('v4')::uuid, 'APPROVED');
SELECT chk('the new validity period applies to the next approval (30 days)', (SELECT verification_expires_at BETWEEN now() + interval '29 days' AND now() + interval '31 days' FROM network_business_profiles WHERE tenant_id = :'X'));

-- ============ 9. the audit log ============
SELECT as_admin(:'SUPPORT');
SELECT chk('every administrator action wrote a row', (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_VERIFICATION_REJECTED') = 1
  AND (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_VERIFICATION_APPROVED') = 3 AND (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_LOCATION_VERIFIED') = 1
  AND (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_SET') = 5 AND (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_SETTING_CHANGED') = 1);
SELECT chk('a refused action wrote nothing', (SELECT count(*) FROM network_audit_log WHERE action = 'ADMIN_VERIFICATION_APPROVED' AND entity_id = kvv('v1')) = 0);
SELECT chk('rows keep the acting administrator, the business, the before and after values and the reason',
  EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_VERIFICATION_REJECTED' AND admin_user = :'SUPPORT' AND tenant_id = :'S' AND reason = 'The certificate is not readable'
    AND before_value #>> '{verification,status}' = 'PENDING' AND after_value #>> '{verification,status}' = 'REJECTED' AND before_value ->> 'profile_status' = 'PENDING' AND after_value ->> 'profile_status' = 'REJECTED'));
SELECT chk('settings keep their history in the audit log (before and after)', EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_SETTING_CHANGED'
  AND before_value ->> 'value' = '365' AND after_value ->> 'value' = '30' AND entity_id = 'verification.validity_days'));
SELECT chk('administrator changes keep before and after', EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_SET' AND entity_id = :'NEWADM' AND before_value IS NULL AND after_value ->> 'admin_role' = 'SUPPORT')
  AND EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_SET' AND entity_id = :'NEWADM' AND before_value ->> 'is_active' = 'true' AND after_value ->> 'is_active' = 'false'));
SELECT chk('the log cannot be changed: update, delete and truncate are all refused', try($q$update network_audit_log set reason = 'edited'$q$) = '42501'
  AND try($q$delete from network_audit_log$q$) = '42501' AND try($q$truncate network_audit_log$q$) = '42501');
SELECT chk('the audit tool filters by business and by action', jsonb_array_length(network_admin_audit(:'S')) = 4 AND jsonb_array_length(network_admin_audit(NULL, 'ADMIN_SETTING_CHANGED')) = 1);
SELECT chk('the audit tool caps its page and pages backwards', jsonb_array_length(network_admin_audit(NULL, NULL, 1000)) <= 200 AND jsonb_array_length(network_admin_audit(NULL, NULL, 2)) = 2
  AND jsonb_array_length(network_admin_audit(NULL, NULL, 50, now() - interval '1 day')) = 0);

-- ============ 10. the catalogue tools replace the SQL editor ============
SELECT as_biz(:'S', :'SUP');
SELECT put('np1', network_propose_product('PROP-5700-0001', 'Cooking Oil', 'Fresh Fri', '2 L', 2, 'L', 'UNIT', 1) #>> '{product,id}');
SELECT put('np2', network_propose_product('PROP-5700-0002', 'Sugar', 'Mumias', '1 kg', 1, 'kg', 'UNIT', 1) #>> '{product,id}');
SELECT chk('a business cannot use the review tools', try('select network_admin_catalogue_queue()') = '42501' AND try(format($q$select network_admin_catalogue_approve(%L)$q$, kvv('np1'))) = '42501');
SELECT as_admin(:'SUPPORT');
SELECT chk('SUPPORT cannot review the catalogue', try('select network_admin_catalogue_queue()') = '42501' AND try(format($q$select network_admin_catalogue_approve(%L)$q$, kvv('np1'))) = '42501');
SELECT as_admin(:'CAT');
SELECT chk('the queue shows the new products with their identity', (SELECT count(*) FROM jsonb_array_elements(network_admin_catalogue_queue('OPEN','NEW_PRODUCT')) e WHERE e #>> '{product,status}' = 'PENDING_REVIEW') = 2);
SELECT chk('the queue refuses an unknown status', try($q$select network_admin_catalogue_queue('BOGUS')$q$) = '22023');
SELECT chk('approve returns the product, now ACTIVE', (network_admin_catalogue_approve(kvv('np1')::uuid, 'checked') ->> 'status') = 'ACTIVE');
SELECT chk('approval records who decided, on the product and on the queue item', (SELECT reviewed_by FROM network_products WHERE id = kvv('np1')::uuid) = :'CAT'
  AND (SELECT resolved_by FROM network_catalogue_reviews WHERE product_id = kvv('np1')::uuid AND kind = 'NEW_PRODUCT') = :'CAT');
SELECT chk('approving twice is refused', try(format($q$select network_admin_catalogue_approve(%L)$q$, kvv('np1'))) = '22023');
SELECT chk('reject needs a reason', try(format($q$select network_admin_catalogue_reject(%L,'')$q$, kvv('np2'))) = '22023');
SELECT chk('reject closes the product', (network_admin_catalogue_reject(kvv('np2')::uuid, 'duplicate of another sugar') ->> 'status') = 'REJECTED');
SELECT chk('the audit log has both, with before and after', EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_CATALOGUE_APPROVED' AND admin_user = :'CAT' AND tenant_id = :'S'
    AND before_value ->> 'status' = 'PENDING_REVIEW' AND after_value ->> 'status' = 'ACTIVE')
  AND EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_CATALOGUE_REJECTED' AND reason = 'duplicate of another sugar' AND after_value ->> 'status' = 'REJECTED'));
SELECT chk('the queue item is resolved, with the reason as its note', (SELECT status || '|' || note FROM network_catalogue_reviews WHERE product_id = kvv('np2')::uuid AND kind = 'NEW_PRODUCT') = 'RESOLVED|duplicate of another sugar');
-- a CATALOGUE administrator who is staff of the proposing business cannot review its product
SELECT as_biz(:'B', :'SUP');
SELECT put('np3', network_propose_product('PROP-5700-0003', 'Rice', 'Pishori', '5 kg', 5, 'kg', 'UNIT', 1) #>> '{product,id}');
INSERT INTO pos_staff (pos_tenant_id, auth_user_id) VALUES (:'B', :'CAT');
SELECT as_admin(:'CAT');
SELECT chk('an administrator cannot review a product from a business they are staff of', try(format($q$select network_admin_catalogue_approve(%L)$q$, kvv('np3'))) = '42501'
  AND try(format($q$select network_admin_catalogue_reject(%L,'no good')$q$, kvv('np3'))) = '42501');
DELETE FROM pos_staff WHERE auth_user_id = :'CAT';

-- ============ 11. the business list for support ============
SELECT as_admin(:'SUPPORT');
SELECT chk('the list shows every business, name-sorted, with counts and no private fields', jsonb_array_length(network_admin_businesses()) = 5
  AND (network_admin_businesses() -> 0 ->> 'business_name') = 'Kikuyu Retail'
  AND NOT (network_admin_businesses() -> 0 ?| ARRAY['sku','cost','stock','phone','locations','contract_price']));
SELECT chk('search and verification filters work', jsonb_array_length(network_admin_businesses('mwangi')) = 1 AND jsonb_array_length(network_admin_businesses(NULL, 'verified')) = 2
  AND jsonb_array_length(network_admin_businesses(NULL, 'not_verified')) = 3);
SELECT chk('paging works and is capped', jsonb_array_length(network_admin_businesses(NULL, NULL, 2, 0)) = 2 AND jsonb_array_length(network_admin_businesses(NULL, NULL, 2, 4)) = 1
  AND jsonb_array_length(network_admin_businesses(NULL, NULL, 100000)) <= 100);
SELECT chk('it counts places and live offers', (SELECT (e ->> 'locations_count')::int FROM jsonb_array_elements(network_admin_businesses('mwangi')) e) = 1);

-- ============ 12. the older network keeps working ============
SELECT as_biz(:'B', :'BUY');
SELECT chk('searching offers still works for a business', try($q$select network_search_offers('oil')$q$) = 'OK');
SELECT as_biz(:'S', :'SUP');
SELECT chk('my offers still works for a business', try('select network_my_offers()') = 'OK');
