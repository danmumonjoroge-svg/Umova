-- SCRATCH-ONLY extras for phase57 on top of phase35_stubs.sql + phase36_stubs.sql + phase55_stubs.sql. Never run on a real database.
-- auth.uid() reads test.uid. is_pos_session() reads test.pos ('off' = a plain signed-in user such as a platform administrator; anything else = a business session,
-- which is what the earlier stubs always returned). pos_staff and auth.users have only the columns phase57 reads.
CREATE TABLE IF NOT EXISTS auth.users (id uuid PRIMARY KEY);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE OR REPLACE FUNCTION is_pos_session() RETURNS boolean LANGUAGE sql AS $$ SELECT coalesce(current_setting('test.pos', true), 'on') <> 'off' $$;
CREATE TABLE IF NOT EXISTS pos_staff (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), pos_tenant_id uuid, auth_user_id uuid, status text DEFAULT 'active');
