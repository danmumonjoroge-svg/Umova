-- Minimal stand-ins for the user's existing objects (their real DDL for loan_application / loan_account is used)
create schema if not exists extensions;
create extension if not exists pgcrypto;
do $$ begin
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
end $$;
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql as $$ select null::uuid $$;
create or replace function public.set_updated_at() returns trigger language plpgsql as $$ begin new.updated_at = now(); return new; end $$;
create table public.members (member_no text primary key, name text);
insert into public.members values ('M001','Test One'),('M002','Test Two');
