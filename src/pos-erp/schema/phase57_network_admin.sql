-- phase57_network_admin.sql   (Umova Supply Chain Network, Phase 3A: platform administrators, business profiles, locations, verification)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, Section 5.3 (locations), 7.7 (platform administrator identity), 7.8 (audit), 7.10 (locking), 7.11 (order).
--
-- WHAT IT DOES
--   1. A PLATFORM ADMINISTRATOR identity that belongs to no business (blueprint 7.7, option A).
--        network_admins  = who may administer the network, keyed by their normal Supabase sign-in (auth.users.id).
--        _net_admin(roles) = the one gate every network_admin_* function passes first. It refuses unless ALL of these hold:
--          the caller is signed in, the session is NOT a business (POS) session, the caller has an ACTIVE row in network_admins, and
--          the row's role is one of the roles that function allows (SUPER passes every role check).
--        Every refusal gives the SAME message ("Not allowed.", 42501) so a business cannot learn who the administrators are.
--        An administrator can never be staff of a business, and never acts on a business they are staff of.
--   2. An APPEND-ONLY platform audit log (network_audit_log). A trigger refuses UPDATE, DELETE and TRUNCATE.
--      Every administrator action writes one row with the before and after values.
--   3. Business profile (network_business_profiles): the name, description, logo, business types, trade roles, public-listing choice,
--      what contact detail is shared, opening hours. The business edits these. VERIFICATION and PARTICIPATION are NOT editable by the business.
--   4. Business locations (network_business_locations): a map pin per place (required), optional address words, county, town,
--      one default, dispatch-point flag. Coordinates are never shown to other businesses; only county and town.
--   5. Verification (network_verifications): a business submits documents (references to files it already stored); a SUPPORT or
--      SUPER administrator approves or rejects with a reason. Approval has an expiry; an expired approval reads as EXPIRED, with no cron needed.
--   6. Platform settings (network_settings): key and value, changed only by SUPER. History is the audit log (before and after).
--   7. The catalogue review tools that phase55 left to the SQL editor become network_admin_catalogue_* functions
--      (the phase55 helpers _net_catalogue_approve / _net_catalogue_reject stay, and are now only called through the audited wrappers).
--   * 6 new tables, 1 trigger set. All locked exactly like phase36: RLS on, no policies, REVOKE ALL from PUBLIC, anon, authenticated.
--   * It does NOT replace or change any existing function. phase36, phase55 and phase56 behaviour is unchanged.
--
-- DECISIONS BUILT IN (the owner's Sections 8 to 14 were not supplied, so these are DEFAULTS, flagged for the owner)
--   D5-locations  A map pin is required (latitude and longitude); address words are optional. Valid range is any place on earth, not only Kenya.
--   D7-admin      Option A. Sign-in for administrators is an ordinary Supabase auth user. No two-person rule for settings or verification.
--   Roles         SUPPORT (businesses, verification, audit), CATALOGUE (catalogue review), LOGISTICS and FINANCE (reserved for Phase 4 and later,
--                 they can sign in and read settings but own no action yet), SUPER (everything, and the only role that manages administrators and settings).
--   Trade roles   BUYER, SUPPLIER, CARRIER. Business types are free labels (up to 8). These lists are a first draft.
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * There is NO suspend / reinstate function. participation_status exists on the profile but nothing changes it and nothing reads it yet.
--     A suspend button that does not stop offers and orders would give false comfort; it needs search and ordering changes (a later phase).
--   * Verification is not shown in search results or on offers yet. A buyer can read it with network_supplier_profile only.
--   * No document storage. The documents list holds references (a storage path or link) the business already has.
--   * No admin screen in the app. The functions exist and are tested; the screen is a later step.
--   * Locations are soft-removed (is_active = false), never deleted, so later quotes can keep pointing at them.
--
-- PERMISSIONS (existing keys only, checked with pos_require; no new keys)
--   edit profile, locations, submit verification ..... settings.manage
--   read own profile, locations, verification ........ settings.manage | purchases.create | inventory.view | products.manage
--   read another business's public profile ........... purchases.create | inventory.view | products.manage
--
-- ERROR CODES (continues phase36 / phase55: 42501 not allowed / not found, 22023 bad input, P0409 reference reused)
--
-- BEFORE YOU RUN (staging only)
--   1. phase28, phase35, phase36_network.sql, phase55 and phase56 must already be on the database (this file stops if not).
--   2. Run this file once. Safe to run twice.
--   3. There is no administrator yet. Create the FIRST one by hand in the SQL editor (service role), with a real auth user id:
--        INSERT INTO network_admins (auth_user_id, display_name, admin_role, created_by) VALUES ('<auth.users id>', 'Name', 'SUPER', NULL);
--      That user then adds the others with network_admin_set_admin. There is deliberately no function that makes the first administrator.
--      The user must NOT also be business staff (pos_staff); the insert is refused by a trigger if they are.
-- ROLLBACK
--   DROP the network_admin_*, network_* (profile, location, verification) and _net_admin* functions listed in the grants section, then
--   DROP TABLE network_settings, network_verifications, network_business_locations, network_business_profiles, network_audit_log, network_admins;
--   Existing offers, orders and every lb_* table are unaffected.

DO $$ BEGIN
  IF to_regclass('public.network_offers') IS NULL OR to_regprocedure('_net_me()') IS NULL OR to_regprocedure('pos_require(text[])') IS NULL
     OR to_regprocedure('_net_catalogue_approve(uuid,text)') IS NULL OR to_regclass('public.network_offer_price_breaks') IS NULL
     OR to_regprocedure('is_pos_session()') IS NULL OR to_regclass('public.pos_tenants') IS NULL OR to_regclass('public.pos_staff') IS NULL THEN
    RAISE EXCEPTION 'phase57 needs phase28, phase35, phase36_network.sql, phase55 and phase56 first.';
  END IF;
END $$;

-- ============================================================ tables ============================================================

CREATE TABLE IF NOT EXISTS network_admins (                   -- platform administrators: NOT tenant staff, never a pos_staff row
  auth_user_id    uuid PRIMARY KEY,
  display_name    text NOT NULL CHECK (length(btrim(display_name)) BETWEEN 2 AND 80),
  admin_role      text NOT NULL CHECK (admin_role IN ('SUPPORT','CATALOGUE','LOGISTICS','FINANCE','SUPER')),
  is_active       boolean NOT NULL DEFAULT true,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS network_audit_log (                -- append-only platform audit (blueprint 7.8)
  id            bigserial PRIMARY KEY,
  at            timestamptz NOT NULL DEFAULT now(),
  admin_user    uuid NOT NULL,
  tenant_id     uuid,
  action        text NOT NULL,
  entity_type   text NOT NULL,
  entity_id     text,
  before_value  jsonb,
  after_value   jsonb,
  reason        text
);
CREATE INDEX IF NOT EXISTS network_audit_log_at_idx ON network_audit_log (at DESC);
CREATE INDEX IF NOT EXISTS network_audit_log_tenant_idx ON network_audit_log (tenant_id, at DESC) WHERE tenant_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS network_business_profiles (
  tenant_id               uuid PRIMARY KEY,
  display_name            text NOT NULL CHECK (length(btrim(display_name)) BETWEEN 2 AND 80),
  description             text CHECK (description IS NULL OR length(description) <= 600),
  logo_url                text CHECK (logo_url IS NULL OR (logo_url ~ '^https://' AND length(logo_url) <= 500)),
  business_types          text[] NOT NULL DEFAULT '{}',
  trade_roles             text[] NOT NULL DEFAULT '{}' CHECK (trade_roles <@ ARRAY['BUYER','SUPPLIER','CARRIER']),
  participation_status    text NOT NULL DEFAULT 'ACTIVE' CHECK (participation_status IN ('ACTIVE','SUSPENDED','LEFT')),
  verification_status     text NOT NULL DEFAULT 'NOT_VERIFIED' CHECK (verification_status IN ('NOT_VERIFIED','PENDING','VERIFIED','REJECTED')),
  verification_expires_at timestamptz,
  public_listing          boolean NOT NULL DEFAULT false,
  contact_visibility      jsonb NOT NULL DEFAULT '{"phone": false}',
  opening_hours           jsonb NOT NULL DEFAULT '{}',
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS network_business_locations (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id          uuid NOT NULL,
  label              text NOT NULL CHECK (length(btrim(label)) BETWEEN 1 AND 60),
  latitude           numeric(9,6) NOT NULL CHECK (latitude BETWEEN -90 AND 90),
  longitude          numeric(9,6) NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  address_text       text CHECK (address_text IS NULL OR length(address_text) <= 300),
  county             text CHECK (county IS NULL OR length(county) <= 60),
  town               text CHECK (town IS NULL OR length(town) <= 60),
  is_default         boolean NOT NULL DEFAULT false,
  is_dispatch_point  boolean NOT NULL DEFAULT false,
  geocode_source     text NOT NULL DEFAULT 'PIN' CHECK (geocode_source IN ('PIN','ADDRESS','MANUAL')),
  verified_at        timestamptz,
  is_active          boolean NOT NULL DEFAULT true,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS network_business_locations_tenant_idx ON network_business_locations (tenant_id) WHERE is_active;
CREATE UNIQUE INDEX IF NOT EXISTS network_business_locations_one_default_uq ON network_business_locations (tenant_id) WHERE is_default AND is_active;

CREATE TABLE IF NOT EXISTS network_verifications (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id        uuid NOT NULL,
  status           text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','APPROVED','REJECTED','WITHDRAWN')),
  submitted_at     timestamptz NOT NULL DEFAULT now(),
  submitted_note   text CHECK (submitted_note IS NULL OR length(submitted_note) <= 500),
  documents        jsonb NOT NULL DEFAULT '[]',
  reviewed_by      uuid,
  reviewed_at      timestamptz,
  decision_reason  text,
  expires_at       timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS network_verifications_one_pending_uq ON network_verifications (tenant_id) WHERE status = 'PENDING';
CREATE INDEX IF NOT EXISTS network_verifications_queue_idx ON network_verifications (status, submitted_at);

CREATE TABLE IF NOT EXISTS network_settings (
  key          text PRIMARY KEY CHECK (key ~ '^[a-z0-9_.]{3,60}$'),
  value        jsonb NOT NULL,
  updated_by   uuid,
  updated_at   timestamptz NOT NULL DEFAULT now()
);

-- lock every new table exactly like phase36 (RLS on, no policies, no grants): only the functions below can reach them
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['network_admins','network_audit_log','network_business_profiles','network_business_locations','network_verifications','network_settings'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE network_audit_log_id_seq FROM PUBLIC, anon, authenticated;

INSERT INTO network_settings (key, value) VALUES ('verification.validity_days', '365') ON CONFLICT (key) DO NOTHING;

-- one profile per existing business (name copied from the business record; nothing is made public)
INSERT INTO network_business_profiles (tenant_id, display_name)
SELECT t.id, left(btrim(t.business_name), 80) FROM pos_tenants t
WHERE length(btrim(coalesce(t.business_name, ''))) >= 2
ON CONFLICT (tenant_id) DO NOTHING;

-- ============================================================ triggers ============================================================

CREATE OR REPLACE FUNCTION _net_audit_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN RAISE EXCEPTION 'The network audit log can only be added to.' USING ERRCODE = '42501'; END $$;

DROP TRIGGER IF EXISTS network_audit_log_no_change ON network_audit_log;
CREATE TRIGGER network_audit_log_no_change BEFORE UPDATE OR DELETE ON network_audit_log FOR EACH ROW EXECUTE FUNCTION _net_audit_immutable();
DROP TRIGGER IF EXISTS network_audit_log_no_truncate ON network_audit_log;
CREATE TRIGGER network_audit_log_no_truncate BEFORE TRUNCATE ON network_audit_log FOR EACH STATEMENT EXECUTE FUNCTION _net_audit_immutable();

-- verification fields on a profile change only inside the verification functions below (they switch network.verif_ok on for their own transaction)
CREATE OR REPLACE FUNCTION _net_profile_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF (NEW.verification_status, NEW.verification_expires_at) IS DISTINCT FROM (OLD.verification_status, OLD.verification_expires_at)
     AND coalesce(current_setting('network.verif_ok', true), '') <> 'on' THEN
    RAISE EXCEPTION 'Verification can only be changed through the verification process.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS network_business_profiles_guard ON network_business_profiles;
CREATE TRIGGER network_business_profiles_guard BEFORE UPDATE ON network_business_profiles FOR EACH ROW EXECUTE FUNCTION _net_profile_guard();

-- an administrator is never business staff (checked when the row is written)
CREATE OR REPLACE FUNCTION _net_admin_not_staff_trg() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM pos_staff s WHERE s.auth_user_id = NEW.auth_user_id) THEN
    RAISE EXCEPTION 'A platform administrator cannot also be staff of a business.' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS network_admins_not_staff ON network_admins;
CREATE TRIGGER network_admins_not_staff BEFORE INSERT OR UPDATE OF auth_user_id ON network_admins FOR EACH ROW EXECUTE FUNCTION _net_admin_not_staff_trg();

-- ============================================================ internal helpers (not callable from the API) ============================================================

-- The single administrator gate. Returns the administrator's user id. One message for every refusal.
CREATE OR REPLACE FUNCTION _net_admin(p_roles text[]) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid uuid := auth.uid(); v_role text;
BEGIN
  IF v_uid IS NULL OR is_pos_session() THEN RAISE EXCEPTION 'Not allowed.' USING ERRCODE = '42501'; END IF;
  SELECT a.admin_role INTO v_role FROM network_admins a WHERE a.auth_user_id = v_uid AND a.is_active;
  IF v_role IS NULL OR NOT (v_role = 'SUPER' OR v_role = ANY (p_roles)) THEN RAISE EXCEPTION 'Not allowed.' USING ERRCODE = '42501'; END IF;
  RETURN v_uid;
END $$;

-- An administrator must not act on a business they are staff of (belt and braces: the trigger above already stops it for new rows).
CREATE OR REPLACE FUNCTION _net_admin_not_staff(p_admin uuid, p_tenant uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_tenant IS NOT NULL AND EXISTS (SELECT 1 FROM pos_staff s WHERE s.auth_user_id = p_admin AND s.pos_tenant_id = p_tenant) THEN
    RAISE EXCEPTION 'Not allowed.' USING ERRCODE = '42501';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION _net_admin_audit(p_admin uuid, p_action text, p_tenant uuid, p_entity_type text, p_entity text, p_before jsonb, p_after jsonb, p_reason text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  INSERT INTO network_audit_log (admin_user, tenant_id, action, entity_type, entity_id, before_value, after_value, reason)
  VALUES (p_admin, p_tenant, p_action, p_entity_type, p_entity, p_before, p_after, p_reason)
$$;

-- What the verification really is right now. An approval past its expiry reads as EXPIRED (no scheduled job needed).
CREATE OR REPLACE FUNCTION _net_verification_state(p_tenant uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce((SELECT CASE WHEN p.verification_status = 'VERIFIED' AND p.verification_expires_at IS NOT NULL AND p.verification_expires_at <= now()
                               THEN 'EXPIRED' ELSE p.verification_status END
                   FROM network_business_profiles p WHERE p.tenant_id = p_tenant), 'NOT_VERIFIED')
$$;

CREATE OR REPLACE FUNCTION _net_setting_int(p_key text, p_default integer) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce((SELECT CASE WHEN jsonb_typeof(value) = 'number' THEN (value #>> '{}')::numeric::integer END FROM network_settings WHERE key = p_key), p_default)
$$;

CREATE OR REPLACE FUNCTION _net_location_json(l network_business_locations) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_build_object('id', l.id, 'label', l.label, 'latitude', l.latitude, 'longitude', l.longitude, 'address_text', l.address_text,
    'county', l.county, 'town', l.town, 'is_default', l.is_default, 'is_dispatch_point', l.is_dispatch_point,
    'geocode_source', l.geocode_source, 'verified_at', l.verified_at)
$$;

CREATE OR REPLACE FUNCTION _net_locations_json(p_tenant uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(jsonb_agg(_net_location_json(l) ORDER BY l.is_default DESC, l.created_at, l.id), '[]'::jsonb)
  FROM network_business_locations l WHERE l.tenant_id = p_tenant AND l.is_active
$$;

-- The owner's own view of the profile. Works even before a profile row exists (falls back to the business name).
CREATE OR REPLACE FUNCTION _net_profile_json(p_tenant uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'tenant', t.id, 'business_name', t.business_name,
    'display_name', coalesce(p.display_name, t.business_name), 'description', p.description, 'logo_url', p.logo_url,
    'business_types', to_jsonb(coalesce(p.business_types, '{}'::text[])), 'trade_roles', to_jsonb(coalesce(p.trade_roles, '{}'::text[])),
    'participation_status', coalesce(p.participation_status, 'ACTIVE'),
    'verification_status', _net_verification_state(t.id), 'verification_expires_at', p.verification_expires_at,
    'public_listing', coalesce(p.public_listing, false), 'contact_visibility', coalesce(p.contact_visibility, '{"phone": false}'::jsonb),
    'opening_hours', coalesce(p.opening_hours, '{}'::jsonb),
    'locations_count', (SELECT count(*) FROM network_business_locations l WHERE l.tenant_id = t.id AND l.is_active))
  FROM pos_tenants t LEFT JOIN network_business_profiles p ON p.tenant_id = t.id WHERE t.id = p_tenant
$$;

-- ============================================================ my profile (business side) ============================================================

CREATE OR REPLACE FUNCTION network_my_profile() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pos_require('settings.manage', 'purchases.create', 'inventory.view', 'products.manage');
  RETURN _net_profile_json(_net_me());
END $$;

-- NULL means "leave as it is". There is no way to pass verification or participation: they are not parameters.
CREATE OR REPLACE FUNCTION network_save_my_profile(
  p_display_name text DEFAULT NULL, p_description text DEFAULT NULL, p_logo_url text DEFAULT NULL,
  p_business_types text[] DEFAULT NULL, p_trade_roles text[] DEFAULT NULL, p_public_listing boolean DEFAULT NULL,
  p_contact_visibility jsonb DEFAULT NULL, p_opening_hours jsonb DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_name text; v_bt text[]; v_tr text[]; v_k text; v_biz text;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  SELECT t.business_name INTO v_biz FROM pos_tenants t WHERE t.id = v_me;
  IF v_biz IS NULL THEN RAISE EXCEPTION 'Business not found.' USING ERRCODE = '42501'; END IF;
  v_name := nullif(btrim(p_display_name), '');
  IF p_display_name IS NOT NULL AND (v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 80) THEN
    RAISE EXCEPTION 'The business name must be 2 to 80 characters.' USING ERRCODE = '22023';
  END IF;
  IF p_description IS NOT NULL AND length(p_description) > 600 THEN RAISE EXCEPTION 'The description is too long (600 characters at most).' USING ERRCODE = '22023'; END IF;
  IF p_logo_url IS NOT NULL AND p_logo_url <> '' AND (p_logo_url !~ '^https://' OR length(p_logo_url) > 500) THEN
    RAISE EXCEPTION 'The logo must be a secure (https) link.' USING ERRCODE = '22023';
  END IF;
  IF p_business_types IS NOT NULL THEN
    SELECT coalesce(array_agg(DISTINCT btrim(x)) FILTER (WHERE btrim(x) <> ''), '{}') INTO v_bt FROM unnest(p_business_types) x;
    IF cardinality(v_bt) > 8 OR EXISTS (SELECT 1 FROM unnest(v_bt) x WHERE length(x) > 40) THEN
      RAISE EXCEPTION 'Give at most 8 business types, each up to 40 characters.' USING ERRCODE = '22023';
    END IF;
  END IF;
  IF p_trade_roles IS NOT NULL THEN
    SELECT coalesce(array_agg(DISTINCT upper(btrim(x))), '{}') INTO v_tr FROM unnest(p_trade_roles) x;
    IF NOT (v_tr <@ ARRAY['BUYER','SUPPLIER','CARRIER']) THEN RAISE EXCEPTION 'Trade roles can be BUYER, SUPPLIER or CARRIER.' USING ERRCODE = '22023'; END IF;
  END IF;
  IF p_contact_visibility IS NOT NULL THEN
    IF jsonb_typeof(p_contact_visibility) <> 'object' THEN RAISE EXCEPTION 'Contact choices must be an object.' USING ERRCODE = '22023'; END IF;
    FOR v_k IN SELECT jsonb_object_keys(p_contact_visibility) LOOP
      IF v_k <> 'phone' OR jsonb_typeof(p_contact_visibility -> v_k) <> 'boolean' THEN
        RAISE EXCEPTION 'Contact choices can only say whether the phone number is shown (true or false).' USING ERRCODE = '22023';
      END IF;
    END LOOP;
  END IF;
  IF p_opening_hours IS NOT NULL AND (jsonb_typeof(p_opening_hours) <> 'object' OR length(p_opening_hours::text) > 2000) THEN
    RAISE EXCEPTION 'Opening hours must be an object of up to 2000 characters.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO network_business_profiles (tenant_id, display_name, description, logo_url, business_types, trade_roles, public_listing, contact_visibility, opening_hours)
  VALUES (v_me, coalesce(v_name, left(btrim(v_biz), 80)), nullif(btrim(p_description), ''), nullif(p_logo_url, ''), coalesce(v_bt, '{}'), coalesce(v_tr, '{}'),
          coalesce(p_public_listing, false), coalesce(p_contact_visibility, '{"phone": false}'), coalesce(p_opening_hours, '{}'))
  ON CONFLICT (tenant_id) DO UPDATE SET
    display_name       = coalesce(v_name, network_business_profiles.display_name),
    description        = CASE WHEN p_description IS NULL THEN network_business_profiles.description ELSE nullif(btrim(p_description), '') END,
    logo_url           = CASE WHEN p_logo_url IS NULL THEN network_business_profiles.logo_url ELSE nullif(p_logo_url, '') END,
    business_types     = coalesce(v_bt, network_business_profiles.business_types),
    trade_roles        = coalesce(v_tr, network_business_profiles.trade_roles),
    public_listing     = coalesce(p_public_listing, network_business_profiles.public_listing),
    contact_visibility = coalesce(p_contact_visibility, network_business_profiles.contact_visibility),
    opening_hours      = coalesce(p_opening_hours, network_business_profiles.opening_hours),
    updated_at         = now();
  PERFORM _net_audit(v_me, 'NETWORK_PROFILE_SAVED', 'network_business_profiles', v_me, NULL);
  RETURN _net_profile_json(v_me);
END $$;

-- What OTHER businesses see: name, description, logo, types, roles, a verified badge, the town and county of the default place,
-- opening hours, and the phone number only if the business chose to show it. Never coordinates, never address words.
-- A business that is not publicly listed is visible only to businesses it is connected with. A hidden business and a missing one look the same.
CREATE OR REPLACE FUNCTION network_supplier_profile(p_tenant uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; p network_business_profiles; v_loc network_business_locations; v_phone text;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view', 'products.manage');
  v_me := _net_me();
  SELECT * INTO p FROM network_business_profiles WHERE tenant_id = p_tenant;
  IF NOT FOUND OR p.participation_status <> 'ACTIVE'
     OR NOT (p_tenant = v_me OR p.public_listing OR _net_connected(v_me, p_tenant)) THEN
    RAISE EXCEPTION 'Business not found.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_loc FROM network_business_locations WHERE tenant_id = p_tenant AND is_active AND is_default;
  IF coalesce((p.contact_visibility ->> 'phone')::boolean, false) THEN SELECT t.phone INTO v_phone FROM pos_tenants t WHERE t.id = p_tenant; END IF;
  RETURN jsonb_build_object('tenant', p.tenant_id, 'display_name', p.display_name, 'description', p.description, 'logo_url', p.logo_url,
    'business_types', to_jsonb(p.business_types), 'trade_roles', to_jsonb(p.trade_roles),
    'verified', _net_verification_state(p_tenant) = 'VERIFIED', 'county', v_loc.county, 'town', v_loc.town,
    'opening_hours', p.opening_hours, 'phone', v_phone);
END $$;

-- ============================================================ my locations ============================================================

CREATE OR REPLACE FUNCTION network_my_locations() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pos_require('settings.manage', 'purchases.create', 'inventory.view', 'products.manage');
  RETURN _net_locations_json(_net_me());
END $$;

-- p_id NULL adds a place; otherwise edits one of MY places. A pin is required. Moving the pin clears its "verified" mark.
-- The first place becomes the default and a dispatch point. There is always exactly one default while any place exists.
CREATE OR REPLACE FUNCTION network_save_location(
  p_id uuid, p_label text, p_latitude numeric, p_longitude numeric, p_address_text text DEFAULT NULL, p_county text DEFAULT NULL,
  p_town text DEFAULT NULL, p_is_default boolean DEFAULT NULL, p_is_dispatch_point boolean DEFAULT NULL, p_geocode_source text DEFAULT 'PIN'
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_label text; v_lat numeric(9,6); v_lng numeric(9,6); v_old network_business_locations; v_id uuid; v_first boolean; v_src text := coalesce(p_geocode_source, 'PIN');
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  v_label := btrim(coalesce(p_label, ''));
  IF length(v_label) NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Give the place a name (up to 60 characters).' USING ERRCODE = '22023'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL OR p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Put the place on the map: a pin is needed.' USING ERRCODE = '22023';
  END IF;
  IF v_src NOT IN ('PIN','ADDRESS','MANUAL') THEN RAISE EXCEPTION 'Unknown pin source.' USING ERRCODE = '22023'; END IF;
  IF p_address_text IS NOT NULL AND length(p_address_text) > 300 THEN RAISE EXCEPTION 'The address words are too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_county, '')) > 60 OR length(coalesce(p_town, '')) > 60 THEN RAISE EXCEPTION 'County and town can be 60 characters at most.' USING ERRCODE = '22023'; END IF;
  v_lat := round(p_latitude, 6); v_lng := round(p_longitude, 6);
  PERFORM pg_advisory_xact_lock(hashtextextended('net_loc:' || v_me::text, 0));   -- two phones saving at once cannot make two defaults
  v_first := NOT EXISTS (SELECT 1 FROM network_business_locations WHERE tenant_id = v_me AND is_active AND id IS DISTINCT FROM p_id);
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM network_business_locations WHERE tenant_id = v_me AND is_active) >= 20 THEN
      RAISE EXCEPTION 'A business can have at most 20 places.' USING ERRCODE = '22023';
    END IF;
    IF coalesce(p_is_default, false) THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    INSERT INTO network_business_locations (tenant_id, label, latitude, longitude, address_text, county, town, is_default, is_dispatch_point, geocode_source)
    VALUES (v_me, v_label, v_lat, v_lng, nullif(btrim(p_address_text), ''), nullif(btrim(p_county), ''), nullif(btrim(p_town), ''),
            v_first OR coalesce(p_is_default, false), v_first OR coalesce(p_is_dispatch_point, false), v_src)
    RETURNING id INTO v_id;
  ELSE
    SELECT * INTO v_old FROM network_business_locations WHERE id = p_id AND tenant_id = v_me AND is_active FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
    IF p_is_default = false AND v_old.is_default THEN RAISE EXCEPTION 'Choose another place as the default instead.' USING ERRCODE = '22023'; END IF;
    IF p_is_default = true AND NOT v_old.is_default THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    UPDATE network_business_locations SET label = v_label, latitude = v_lat, longitude = v_lng,
      address_text = nullif(btrim(p_address_text), ''), county = nullif(btrim(p_county), ''), town = nullif(btrim(p_town), ''),
      is_default = coalesce(p_is_default, is_default), is_dispatch_point = coalesce(p_is_dispatch_point, is_dispatch_point), geocode_source = v_src,
      verified_at = CASE WHEN (v_old.latitude, v_old.longitude) IS DISTINCT FROM (v_lat, v_lng) THEN NULL ELSE verified_at END, updated_at = now()
    WHERE id = p_id;
    v_id := p_id;
  END IF;
  PERFORM _net_audit(v_me, 'NETWORK_LOCATION_SAVED', 'network_business_locations', v_id, NULL);
  RETURN _net_locations_json(v_me);
END $$;

CREATE OR REPLACE FUNCTION network_remove_location(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_was_default boolean;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  PERFORM pg_advisory_xact_lock(hashtextextended('net_loc:' || v_me::text, 0));
  SELECT is_default INTO v_was_default FROM network_business_locations WHERE id = p_id AND tenant_id = v_me AND is_active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
  UPDATE network_business_locations SET is_active = false, is_default = false, is_dispatch_point = false, updated_at = now() WHERE id = p_id;
  IF v_was_default THEN   -- the oldest remaining place takes over as the default
    UPDATE network_business_locations SET is_default = true, updated_at = now()
    WHERE id = (SELECT id FROM network_business_locations WHERE tenant_id = v_me AND is_active ORDER BY created_at, id LIMIT 1);
  END IF;
  PERFORM _net_audit(v_me, 'NETWORK_LOCATION_REMOVED', 'network_business_locations', p_id, NULL);
  RETURN _net_locations_json(v_me);
END $$;

-- ============================================================ my verification ============================================================

CREATE OR REPLACE FUNCTION network_my_verification() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('settings.manage', 'purchases.create', 'inventory.view', 'products.manage');
  v_me := _net_me();
  RETURN jsonb_build_object('status', _net_verification_state(v_me),
    'expires_at', (SELECT p.verification_expires_at FROM network_business_profiles p WHERE p.tenant_id = v_me),
    'latest', (SELECT jsonb_build_object('id', v.id, 'status', v.status, 'submitted_at', v.submitted_at, 'reviewed_at', v.reviewed_at,
                 'decision_reason', v.decision_reason, 'documents', v.documents)
               FROM network_verifications v WHERE v.tenant_id = v_me ORDER BY v.submitted_at DESC, v.id LIMIT 1));
END $$;

-- documents: a list of 1 to 10 items {kind, ref, note}. "ref" is where the business already stored the file; nothing is uploaded here.
CREATE OR REPLACE FUNCTION network_submit_verification(p_documents jsonb, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; d jsonb; v_state text; v_id uuid; v_docs jsonb := '[]'::jsonb;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  IF p_documents IS NULL OR jsonb_typeof(p_documents) <> 'array' OR jsonb_array_length(p_documents) NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'Send between 1 and 10 documents.' USING ERRCODE = '22023';
  END IF;
  FOR d IN SELECT * FROM jsonb_array_elements(p_documents) LOOP
    IF jsonb_typeof(d) <> 'object' OR coalesce(d ->> 'kind', '') NOT IN ('BUSINESS_REGISTRATION','KRA_PIN','ID','PREMISES','OTHER')
       OR length(btrim(coalesce(d ->> 'ref', ''))) NOT BETWEEN 1 AND 300 OR length(coalesce(d ->> 'note', '')) > 200 THEN
      RAISE EXCEPTION 'Each document needs a kind (BUSINESS_REGISTRATION, KRA_PIN, ID, PREMISES or OTHER) and a reference.' USING ERRCODE = '22023';
    END IF;
    v_docs := v_docs || jsonb_build_array(jsonb_build_object('kind', d ->> 'kind', 'ref', btrim(d ->> 'ref'), 'note', nullif(btrim(coalesce(d ->> 'note', '')), '')));
  END LOOP;
  IF p_note IS NOT NULL AND length(p_note) > 500 THEN RAISE EXCEPTION 'The note is too long (500 characters at most).' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_business_profiles (tenant_id, display_name)
  SELECT t.id, left(btrim(t.business_name), 80) FROM pos_tenants t WHERE t.id = v_me AND length(btrim(coalesce(t.business_name, ''))) >= 2
  ON CONFLICT (tenant_id) DO NOTHING;
  PERFORM 1 FROM network_business_profiles WHERE tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Business not found.' USING ERRCODE = '42501'; END IF;
  v_state := _net_verification_state(v_me);
  IF v_state = 'PENDING' THEN RAISE EXCEPTION 'You already have a verification waiting for review.' USING ERRCODE = '22023'; END IF;
  IF v_state = 'VERIFIED' THEN RAISE EXCEPTION 'This business is already verified. You can apply again when it expires.' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_verifications (tenant_id, documents, submitted_note) VALUES (v_me, v_docs, nullif(btrim(p_note), '')) RETURNING id INTO v_id;
  PERFORM set_config('network.verif_ok', 'on', true);
  UPDATE network_business_profiles SET verification_status = 'PENDING', verification_expires_at = NULL, updated_at = now() WHERE tenant_id = v_me;
  PERFORM set_config('network.verif_ok', 'off', true);
  PERFORM _net_audit(v_me, 'NETWORK_VERIFICATION_SUBMITTED', 'network_verifications', v_id, NULL);
  RETURN network_my_verification();
END $$;

CREATE OR REPLACE FUNCTION network_withdraw_verification() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_id uuid;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  UPDATE network_verifications SET status = 'WITHDRAWN', reviewed_at = now() WHERE tenant_id = v_me AND status = 'PENDING' RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Nothing is waiting for review.' USING ERRCODE = '22023'; END IF;
  PERFORM set_config('network.verif_ok', 'on', true);
  UPDATE network_business_profiles SET verification_status = 'NOT_VERIFIED', updated_at = now() WHERE tenant_id = v_me AND verification_status = 'PENDING';
  PERFORM set_config('network.verif_ok', 'off', true);
  PERFORM _net_audit(v_me, 'NETWORK_VERIFICATION_WITHDRAWN', 'network_verifications', v_id, NULL);
  RETURN network_my_verification();
END $$;

-- ============================================================ administrators ============================================================

CREATE OR REPLACE FUNCTION network_admin_me() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid uuid := _net_admin(ARRAY['SUPPORT','CATALOGUE','LOGISTICS','FINANCE']);
BEGIN
  RETURN (SELECT jsonb_build_object('user', a.auth_user_id, 'name', a.display_name, 'role', a.admin_role) FROM network_admins a WHERE a.auth_user_id = v_uid);
END $$;

CREATE OR REPLACE FUNCTION network_admin_admins() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM _net_admin(ARRAY[]::text[]);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('user', a.auth_user_id, 'name', a.display_name, 'role', a.admin_role, 'is_active', a.is_active,
                   'created_at', a.created_at) ORDER BY a.display_name, a.auth_user_id) FROM network_admins a), '[]'::jsonb);
END $$;

-- Add or change an administrator (SUPER only). You cannot change yourself, so at least one active SUPER always remains.
CREATE OR REPLACE FUNCTION network_admin_set_admin(p_user uuid, p_name text, p_role text, p_active boolean, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before jsonb; v_after jsonb; v_cnt integer;
BEGIN
  v_admin := _net_admin(ARRAY[]::text[]);
  IF p_user IS NULL OR p_user = v_admin THEN RAISE EXCEPTION 'You cannot change your own access.' USING ERRCODE = '22023'; END IF;
  IF p_role NOT IN ('SUPPORT','CATALOGUE','LOGISTICS','FINANCE','SUPER') THEN RAISE EXCEPTION 'Unknown administrator role.' USING ERRCODE = '22023'; END IF;
  IF p_active IS NULL THEN RAISE EXCEPTION 'Say whether the administrator is active.' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_name, ''))) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'Give the administrator a name.' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF to_regclass('auth.users') IS NOT NULL THEN
    EXECUTE 'SELECT count(*) FROM auth.users WHERE id = $1' INTO v_cnt USING p_user;
    IF v_cnt = 0 THEN RAISE EXCEPTION 'That user does not exist.' USING ERRCODE = '22023'; END IF;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('net_admins', 0));
  SELECT to_jsonb(a) INTO v_before FROM network_admins a WHERE a.auth_user_id = p_user;
  -- No "last SUPER" check is needed: only an active SUPER gets here, and a SUPER cannot change themselves, so the caller always remains.
  INSERT INTO network_admins (auth_user_id, display_name, admin_role, is_active, created_by) VALUES (p_user, btrim(p_name), p_role, p_active, v_admin)
  ON CONFLICT (auth_user_id) DO UPDATE SET display_name = btrim(p_name), admin_role = p_role, is_active = p_active, updated_at = now();
  SELECT to_jsonb(a) INTO v_after FROM network_admins a WHERE a.auth_user_id = p_user;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_SET', NULL, 'network_admins', p_user::text, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- ============================================================ businesses, verification, locations (SUPPORT) ============================================================

CREATE OR REPLACE FUNCTION network_admin_businesses(p_search text DEFAULT NULL, p_verification text DEFAULT NULL, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_lim integer := least(greatest(coalesce(p_limit, 50), 1), 100);
BEGIN
  PERFORM _net_admin(ARRAY['SUPPORT']);
  RETURN coalesce((SELECT jsonb_agg(r ORDER BY r ->> 'business_name', r ->> 'tenant') FROM (
    SELECT jsonb_build_object('tenant', t.id, 'business_name', t.business_name, 'display_name', p.display_name, 'status', t.status,
      'verification_status', _net_verification_state(t.id), 'public_listing', coalesce(p.public_listing, false),
      'participation_status', coalesce(p.participation_status, 'ACTIVE'),
      'locations_count', (SELECT count(*) FROM network_business_locations l WHERE l.tenant_id = t.id AND l.is_active),
      'active_offers', (SELECT count(*) FROM network_offers o WHERE o.tenant_id = t.id AND o.status = 'ACTIVE')) AS r
    FROM pos_tenants t LEFT JOIN network_business_profiles p ON p.tenant_id = t.id
    WHERE (p_search IS NULL OR btrim(p_search) = '' OR t.business_name ILIKE '%' || btrim(p_search) || '%' OR p.display_name ILIKE '%' || btrim(p_search) || '%')
      AND (p_verification IS NULL OR _net_verification_state(t.id) = upper(p_verification))
    ORDER BY t.business_name, t.id LIMIT v_lim OFFSET greatest(coalesce(p_offset, 0), 0)) q), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION network_admin_verification_queue(p_status text DEFAULT 'PENDING', p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_lim integer := least(greatest(coalesce(p_limit, 50), 1), 100); v_st text := upper(coalesce(p_status, 'PENDING'));
BEGIN
  PERFORM _net_admin(ARRAY['SUPPORT']);
  IF v_st NOT IN ('PENDING','APPROVED','REJECTED','WITHDRAWN') THEN RAISE EXCEPTION 'Unknown status.' USING ERRCODE = '22023'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', v.id, 'tenant', v.tenant_id, 'business_name', t.business_name, 'status', v.status,
      'submitted_at', v.submitted_at, 'submitted_note', v.submitted_note, 'documents', v.documents, 'reviewed_at', v.reviewed_at,
      'decision_reason', v.decision_reason, 'expires_at', v.expires_at,
      'locations', _net_locations_json(v.tenant_id)) ORDER BY v.submitted_at, v.id)
    FROM (SELECT * FROM network_verifications WHERE status = v_st ORDER BY submitted_at, id LIMIT v_lim) v JOIN pos_tenants t ON t.id = v.tenant_id), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION network_admin_verification_decide(p_id uuid, p_decision text, p_reason text DEFAULT NULL, p_expires_at timestamptz DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v network_verifications; v_exp timestamptz; v_before jsonb; v_after jsonb;
BEGIN
  v_admin := _net_admin(ARRAY['SUPPORT']);
  IF upper(coalesce(p_decision, '')) NOT IN ('APPROVED','REJECTED') THEN RAISE EXCEPTION 'The decision must be APPROVED or REJECTED.' USING ERRCODE = '22023'; END IF;
  IF upper(p_decision) = 'REJECTED' AND length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason for the rejection.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v FROM network_verifications WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Verification not found.' USING ERRCODE = '22023'; END IF;
  PERFORM _net_admin_not_staff(v_admin, v.tenant_id);
  IF v.status <> 'PENDING' THEN RAISE EXCEPTION 'This verification has already been decided or withdrawn.' USING ERRCODE = '22023'; END IF;
  v_exp := CASE WHEN upper(p_decision) = 'APPROVED' THEN coalesce(p_expires_at, now() + make_interval(days => _net_setting_int('verification.validity_days', 365))) END;
  IF v_exp IS NOT NULL AND v_exp <= now() THEN RAISE EXCEPTION 'The expiry date must be in the future.' USING ERRCODE = '22023'; END IF;
  SELECT jsonb_build_object('verification', to_jsonb(v), 'profile_status', (SELECT p.verification_status FROM network_business_profiles p WHERE p.tenant_id = v.tenant_id)) INTO v_before;
  UPDATE network_verifications SET status = upper(p_decision), reviewed_by = v_admin, reviewed_at = now(), decision_reason = nullif(btrim(p_reason), ''), expires_at = v_exp WHERE id = p_id;
  PERFORM set_config('network.verif_ok', 'on', true);
  UPDATE network_business_profiles SET verification_status = CASE WHEN upper(p_decision) = 'APPROVED' THEN 'VERIFIED' ELSE 'REJECTED' END,
    verification_expires_at = v_exp, updated_at = now() WHERE tenant_id = v.tenant_id;
  PERFORM set_config('network.verif_ok', 'off', true);
  SELECT jsonb_build_object('verification', to_jsonb(x), 'profile_status', (SELECT p.verification_status FROM network_business_profiles p WHERE p.tenant_id = x.tenant_id)) INTO v_after
  FROM network_verifications x WHERE x.id = p_id;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_VERIFICATION_' || upper(p_decision), v.tenant_id, 'network_verifications', p_id::text, v_before, v_after, nullif(btrim(p_reason), ''));
  RETURN v_after;
END $$;

CREATE OR REPLACE FUNCTION network_admin_verify_location(p_id uuid, p_reason text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before network_business_locations; v_after network_business_locations;
BEGIN
  v_admin := _net_admin(ARRAY['SUPPORT']);
  SELECT * INTO v_before FROM network_business_locations WHERE id = p_id AND is_active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '22023'; END IF;
  PERFORM _net_admin_not_staff(v_admin, v_before.tenant_id);
  UPDATE network_business_locations SET verified_at = now(), updated_at = now() WHERE id = p_id RETURNING * INTO v_after;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_LOCATION_VERIFIED', v_before.tenant_id, 'network_business_locations', p_id::text,
    jsonb_build_object('verified_at', v_before.verified_at), jsonb_build_object('verified_at', v_after.verified_at), nullif(btrim(p_reason), ''));
  RETURN _net_location_json(v_after);
END $$;

CREATE OR REPLACE FUNCTION network_admin_audit(p_tenant uuid DEFAULT NULL, p_action text DEFAULT NULL, p_limit integer DEFAULT 50, p_before timestamptz DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_lim integer := least(greatest(coalesce(p_limit, 50), 1), 200);
BEGIN
  PERFORM _net_admin(ARRAY['SUPPORT']);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'at', x.at, 'admin_user', x.admin_user, 'tenant', x.tenant_id, 'action', x.action,
      'entity_type', x.entity_type, 'entity_id', x.entity_id, 'before', x.before_value, 'after', x.after_value, 'reason', x.reason) ORDER BY x.at DESC, x.id DESC)
    FROM (SELECT * FROM network_audit_log
          WHERE (p_tenant IS NULL OR tenant_id = p_tenant) AND (p_action IS NULL OR action = p_action) AND (p_before IS NULL OR at < p_before)
          ORDER BY at DESC, id DESC LIMIT v_lim) x), '[]'::jsonb);
END $$;

-- ============================================================ catalogue review (CATALOGUE): replaces the SQL-editor tools ============================================================

CREATE OR REPLACE FUNCTION network_admin_catalogue_queue(p_status text DEFAULT 'OPEN', p_kind text DEFAULT NULL, p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_lim integer := least(greatest(coalesce(p_limit, 50), 1), 100); v_st text := upper(coalesce(p_status, 'OPEN'));
BEGIN
  PERFORM _net_admin(ARRAY['CATALOGUE']);
  IF v_st NOT IN ('OPEN','RESOLVED','DISMISSED') THEN RAISE EXCEPTION 'Unknown status.' USING ERRCODE = '22023'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'status', r.status, 'created_at', r.created_at, 'payload', r.payload,
      'raised_by_tenant', r.raised_by_tenant, 'note', r.note,
      'product', CASE WHEN r.product_id IS NULL THEN NULL ELSE _net_product_json(r.product_id) END,
      'related_product', CASE WHEN r.related_product_id IS NULL THEN NULL ELSE _net_product_json(r.related_product_id) END) ORDER BY r.created_at, r.id)
    FROM (SELECT * FROM network_catalogue_reviews WHERE status = v_st AND (p_kind IS NULL OR kind = upper(p_kind)) ORDER BY created_at, id LIMIT v_lim) r), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION network_admin_catalogue_approve(p_product uuid, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_tenant uuid; v_before jsonb;
BEGIN
  v_admin := _net_admin(ARRAY['CATALOGUE']);
  SELECT created_by_tenant, jsonb_build_object('status', status) INTO v_tenant, v_before FROM network_products WHERE id = p_product;
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found or not waiting for review.' USING ERRCODE = '22023'; END IF;
  PERFORM _net_admin_not_staff(v_admin, v_tenant);
  PERFORM _net_catalogue_approve(p_product, nullif(btrim(p_note), ''));
  UPDATE network_products SET reviewed_by = v_admin WHERE id = p_product;
  UPDATE network_catalogue_reviews SET resolved_by = v_admin WHERE product_id = p_product AND kind = 'NEW_PRODUCT' AND status = 'RESOLVED' AND resolved_by IS NULL;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_CATALOGUE_APPROVED', v_tenant, 'network_products', p_product::text, v_before,
    jsonb_build_object('status', (SELECT status FROM network_products WHERE id = p_product)), nullif(btrim(p_note), ''));
  RETURN _net_product_json(p_product);
END $$;

CREATE OR REPLACE FUNCTION network_admin_catalogue_reject(p_product uuid, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_tenant uuid; v_before jsonb; v_unlinked integer;
BEGIN
  v_admin := _net_admin(ARRAY['CATALOGUE']);
  SELECT created_by_tenant, jsonb_build_object('status', status) INTO v_tenant, v_before FROM network_products WHERE id = p_product;
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found or already closed.' USING ERRCODE = '22023'; END IF;
  PERFORM _net_admin_not_staff(v_admin, v_tenant);
  SELECT count(*) INTO v_unlinked FROM network_offers WHERE network_product_id = p_product;
  PERFORM _net_catalogue_reject(p_product, p_reason);
  UPDATE network_products SET reviewed_by = v_admin WHERE id = p_product;
  UPDATE network_catalogue_reviews SET resolved_by = v_admin WHERE product_id = p_product AND status = 'RESOLVED' AND resolved_by IS NULL;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_CATALOGUE_REJECTED', v_tenant, 'network_products', p_product::text, v_before,
    jsonb_build_object('status', (SELECT status FROM network_products WHERE id = p_product), 'offers_unlinked', v_unlinked), btrim(p_reason));
  RETURN _net_product_json(p_product);
END $$;

-- ============================================================ platform settings (read: any administrator, write: SUPER) ============================================================

CREATE OR REPLACE FUNCTION network_admin_settings() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM _net_admin(ARRAY['SUPPORT','CATALOGUE','LOGISTICS','FINANCE']);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('key', s.key, 'value', s.value, 'updated_at', s.updated_at, 'updated_by', s.updated_by) ORDER BY s.key)
                   FROM network_settings s), '[]'::jsonb);
END $$;

-- Only keys the network knows about can be set. Later phases add their keys here (one place).
CREATE OR REPLACE FUNCTION network_admin_set_setting(p_key text, p_value jsonb, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before jsonb; v_n numeric;
BEGIN
  v_admin := _net_admin(ARRAY[]::text[]);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF p_key IS NULL OR p_value IS NULL THEN RAISE EXCEPTION 'Give a setting and a value.' USING ERRCODE = '22023'; END IF;
  IF p_key = 'verification.validity_days' THEN
    IF jsonb_typeof(p_value) <> 'number' THEN RAISE EXCEPTION 'The value must be a whole number of days (30 to 1095).' USING ERRCODE = '22023'; END IF;
    v_n := (p_value #>> '{}')::numeric;
    IF v_n <> trunc(v_n) OR v_n NOT BETWEEN 30 AND 1095 THEN RAISE EXCEPTION 'The value must be a whole number of days (30 to 1095).' USING ERRCODE = '22023'; END IF;
  ELSE
    RAISE EXCEPTION 'Unknown setting.' USING ERRCODE = '22023';
  END IF;
  SELECT s.value INTO v_before FROM network_settings s WHERE s.key = p_key;
  INSERT INTO network_settings (key, value, updated_by) VALUES (p_key, p_value, v_admin)
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_by = v_admin, updated_at = now();
  PERFORM _net_admin_audit(v_admin, 'ADMIN_SETTING_CHANGED', NULL, 'network_settings', p_key, jsonb_build_object('value', v_before), jsonb_build_object('value', p_value), btrim(p_reason));
  RETURN jsonb_build_object('key', p_key, 'value', p_value);
END $$;

-- ============================================================ who may call what ============================================================
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    '_net_audit_immutable()', '_net_profile_guard()', '_net_admin_not_staff_trg()', '_net_admin(text[])', '_net_admin_not_staff(uuid,uuid)',
    '_net_admin_audit(uuid,text,uuid,text,text,jsonb,jsonb,text)', '_net_verification_state(uuid)', '_net_setting_int(text,integer)',
    '_net_location_json(network_business_locations)', '_net_locations_json(uuid)', '_net_profile_json(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY[
    'network_my_profile()', 'network_save_my_profile(text,text,text,text[],text[],boolean,jsonb,jsonb)', 'network_supplier_profile(uuid)',
    'network_my_locations()', 'network_save_location(uuid,text,numeric,numeric,text,text,text,boolean,boolean,text)', 'network_remove_location(uuid)',
    'network_my_verification()', 'network_submit_verification(jsonb,text)', 'network_withdraw_verification()',
    'network_admin_me()', 'network_admin_admins()', 'network_admin_set_admin(uuid,text,text,boolean,text)',
    'network_admin_businesses(text,text,integer,integer)', 'network_admin_verification_queue(text,integer)',
    'network_admin_verification_decide(uuid,text,text,timestamptz)', 'network_admin_verify_location(uuid,text)', 'network_admin_audit(uuid,text,integer,timestamptz)',
    'network_admin_catalogue_queue(text,text,integer)', 'network_admin_catalogue_approve(uuid,text)', 'network_admin_catalogue_reject(uuid,text)',
    'network_admin_settings()', 'network_admin_set_setting(text,jsonb,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
