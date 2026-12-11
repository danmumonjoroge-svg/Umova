-- SCRATCH-ONLY stand-ins for the parts of the POS ERP engine that Umova Market reads (shapes taken from the engine's own code). Never run on a real database.
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF; IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF; END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE OR REPLACE FUNCTION get_current_tenant_id() RETURNS uuid LANGUAGE sql AS $$ SELECT nullif(current_setting('test.tenant', true), '')::uuid $$;
CREATE OR REPLACE FUNCTION pos_require(VARIADIC p_perms text[]) RETURNS void LANGUAGE plpgsql AS $$
DECLARE a text; have text := coalesce(current_setting('test.perms', true), '');
BEGIN FOREACH a IN ARRAY p_perms LOOP IF position(a in have) > 0 THEN RETURN; END IF; END LOOP;
  RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501'; END $$;
CREATE TABLE pos_tenants (id uuid PRIMARY KEY, business_name text, phone text, status text);
CREATE TABLE lb_products (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, name text, sku text, cost_price numeric, selling_price numeric, track_inventory boolean DEFAULT true, is_active text DEFAULT 'active');
CREATE TABLE lb_inventory (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, product_id uuid, quantity numeric);
