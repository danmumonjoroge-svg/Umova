-- Phase 70: a Chama official applies for a Chama Project Loan from inside Chama (no second login).
-- Needs: phases 60 to 66, the Finance gateway (umova_finance_link) and the Chama schema, AND the chama-session Edge Function deployed.
-- The Edge Function signs the person in to Supabase with these claims in app_metadata (only the server can set them):
--     chama_id, chama_user_id, chama_member_id
-- The database trusts those claims, then re-checks the member, role, licence and link on every call.
-- Safe to run twice. It only RECORDS a request: staff assess and decide. No money moves.

do $$
declare m text[] := '{}'; r text; v_def text;
begin
  foreach r in array array['loan_application','loan_products','loan_account','loan_audit_logs','umova_finance_link','members','chamas','chama_members'] loop
    if to_regclass('public.' || r) is null then m := m || ('table ' || r); end if;
  end loop;
  foreach r in array array['is_chama_licensed(uuid)','check_product_limits(uuid,numeric)'] loop
    if to_regprocedure('public.' || r) is null then m := m || ('function ' || r); end if;
  end loop;
  if to_regprocedure('auth.jwt()') is null then m := m || 'function auth.jwt()'; end if;
  if array_length(m, 1) > 0 then
    raise exception 'Missing: %. Nothing was changed. Run the earlier phases first.', array_to_string(m, ', ');
  end if;
  -- if party_type has a check constraint it must allow CHAMA
  select string_agg(pg_get_constraintdef(c.oid), ' ') into v_def from pg_constraint c
   where c.conrelid = 'public.umova_finance_link'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) ilike '%party_type%';
  if v_def is not null and v_def not ilike '%CHAMA%' then
    raise exception 'umova_finance_link.party_type does not allow CHAMA (%). Nothing was changed.', v_def;
  end if;
end $$;

alter table public.loan_application add column if not exists applied_via text;
alter table public.loan_application add column if not exists applied_tenant_id uuid;
alter table public.loan_application add column if not exists applied_chama_id uuid;
alter table public.loan_application add column if not exists applied_by jsonb;   -- who applied (kept on the application: phase66 blocks signed-in non-staff from writing loan_audit_logs)
create index if not exists loan_application_chama_idx on public.loan_application (applied_chama_id) where applied_chama_id is not null;

-- Claims from the signed-in session. app_metadata can only be written by the server (service role), never by the user.
create or replace function public._chama_claims(out o_chama uuid, out o_user uuid, out o_member uuid)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare md jsonb := coalesce(auth.jwt() -> 'app_metadata', '{}'::jsonb);
begin
  begin
    o_chama := nullif(md ->> 'chama_id', '')::uuid;
    o_user := nullif(md ->> 'chama_user_id', '')::uuid;
    o_member := nullif(md ->> 'chama_member_id', '')::uuid;
  exception when invalid_text_representation then o_chama := null; o_user := null; o_member := null;
  end;
end $$;

-- Who is calling: an active OFFICIAL of a licensed chama, whose chama has an ACTIVE link to a Finance member.
create or replace function public._fin_chama_caller(out o_chama uuid, out o_name text, out o_member text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k record; v_role text;
begin
  select * into k from _chama_claims();
  if auth.uid() is null or k.o_chama is null or k.o_member is null then
    raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select cm.role into v_role from chama_members cm
   where cm.id = k.o_member and cm.chama_id = k.o_chama and coalesce(cm.status, 'active') = 'active';
  if v_role is null then raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  if v_role not in ('admin','chairperson','treasurer','secretary') then
    raise exception 'Only a chama official can do that.' using errcode = '42501'; end if;
  if not coalesce(is_chama_licensed(k.o_chama), false) then
    raise exception 'This chama licence is not active. Contact your administrator.' using errcode = '42501'; end if;
  o_chama := k.o_chama;
  select name into o_name from chamas where id = k.o_chama;
  select finance_member_no into o_member from umova_finance_link
   where chama_id = k.o_chama and status = 'active' and finance_member_no is not null limit 1;
  if o_member is null then raise exception 'No active Umova Finance link for this account'; end if;
  if not exists (select 1 from members where member_no = o_member) then
    raise exception 'The connected Finance member was not found. Contact Umova Finance.'; end if;
end $$;

create or replace function public._fin_chama_key(p text)
returns text language sql immutable as $$ select upper(regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g')) $$;

create or replace function public._fin_chama_owed(p_name text)
returns numeric language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(la.outstanding_balance), 0) from loan_account la join loan_application o on o.id = la.application_id
   where o.loan_type = 'Chama Project Loan' and la.status not in ('completed','closed','refinanced')
     and _fin_chama_key(o.chama_name) = _fin_chama_key(p_name)
$$;

create or replace function public._fin_chama_open(p_chama uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from loan_application a
   where a.applied_chama_id = p_chama and a.applied_via = 'erp' and a.loan_id is null
     and a.rejected_at is null and a.rejection_reason is null
     and coalesce(a.status, 'pending') not in ('rejected','cancelled','approved','disbursed'))
$$;

-- Ask Umova to connect this chama to its Finance account. Officials only. Staff verify and type the member number.
create or replace function public.chama_finance_link() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k record; v_role text; l record;
begin
  select * into k from _chama_claims();
  if auth.uid() is null or k.o_chama is null or k.o_member is null then
    raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select role into v_role from chama_members where id = k.o_member and chama_id = k.o_chama and coalesce(status,'active')='active';
  if v_role is null then raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select status into l from umova_finance_link where chama_id = k.o_chama order by requested_at desc limit 1;
  return jsonb_build_object('status', coalesce(l.status, 'none'), 'is_official', v_role in ('admin','chairperson','treasurer','secretary'));
end $$;

create or replace function public.chama_request_finance_link(p_claimed_member_no text, p_note text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare k record; v_role text; v_id uuid;
begin
  select * into k from _chama_claims();
  if auth.uid() is null or k.o_chama is null or k.o_member is null then
    raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select role into v_role from chama_members where id = k.o_member and chama_id = k.o_chama and coalesce(status,'active')='active';
  if v_role is null or v_role not in ('admin','chairperson','treasurer','secretary') then
    raise exception 'Only a chama official can do that.' using errcode = '42501'; end if;
  if exists (select 1 from umova_finance_link where chama_id = k.o_chama and status in ('pending','active','suspended')) then
    raise exception 'A Umova Finance link already exists for this account'; end if;
  insert into umova_finance_link (party_type, chama_id, claimed_member_no, status, note, requested_by)
    values ('CHAMA', k.o_chama, nullif(btrim(p_claimed_member_no), ''), 'pending', left(nullif(btrim(p_note), ''), 300), k.o_user)
    returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'pending');
end $$;

create or replace function public.fin_chama_apply_options() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record; p loan_products%rowtype; v_owed numeric;
begin
  select * into c from _fin_chama_caller();
  select * into p from loan_products where loan_type = 'Chama Project Loan' and is_active;
  if not found then return '[]'::jsonb; end if;
  v_owed := _fin_chama_owed(c.o_name);
  return jsonb_build_array(jsonb_build_object('loan_type', p.loan_type, 'chama_name', c.o_name, 'rate_per_month', p.interest_rate,
    'min_amount', p.min_amount, 'max_amount', p.max_amount, 'max_months', p.max_duration,
    'owed', v_owed, 'room', greatest(coalesce(p.max_amount, 0) - v_owed, 0), 'open_application', _fin_chama_open(c.o_chama)));
end $$;

create or replace function public.fin_chama_apply_loan(p_amount numeric, p_months integer, p_purpose text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; p loan_products%rowtype; v_id uuid; v_app text; v_name text; v_purpose text := btrim(coalesce(p_purpose, ''));
begin
  select * into c from _fin_chama_caller();
  select * into p from loan_products where loan_type = 'Chama Project Loan' and is_active;
  if not found then raise exception 'That product is not available right now' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if p.min_amount is not null and p_amount < p.min_amount then raise exception 'The least you can ask for is %', p.min_amount using errcode = '22023'; end if;
  if p.max_amount is not null and p_amount > p.max_amount then raise exception 'The most you can ask for is %', p.max_amount using errcode = '22023'; end if;
  if p_months is null or p_months < 1 or p_months > coalesce(p.max_duration, 120) then
    raise exception 'Repayment must be between 1 and % months', coalesce(p.max_duration, 120) using errcode = '22023'; end if;
  if char_length(v_purpose) < 5 or char_length(v_purpose) > 300 then raise exception 'Say what the money is for (5 to 300 letters)' using errcode = '22023'; end if;

  perform pg_advisory_xact_lock(hashtext('erp-apply-chama:' || c.o_chama::text));
  if _fin_chama_open(c.o_chama) then
    raise exception 'Your chama already has an open application. Wait for Umova to decide it.' using errcode = 'P0409'; end if;

  select name into v_name from members where member_no = c.o_member;
  perform pg_advisory_xact_lock(hashtext('app-id'));
  select 'APP' || extract(year from now())::int || lpad((coalesce(max(substr(application_id, 8)::int), 0) + 1)::text, 5, '0')
    into v_app from loan_application where application_id ~ ('^APP' || extract(year from now())::int || '[0-9]+$');

  insert into loan_application (member_no, name, loan_type, chama_name, amount, amount_requested, duration, months, interest_rate, purpose,
      status, approved, workflow_status, application_id, arrears_days, channel, applied_via, applied_chama_id, applied_by, description)
  values (c.o_member, v_name, 'Chama Project Loan', c.o_name, p_amount, p_amount, p_months, p_months, p.interest_rate, v_purpose,
      'pending', 'pending', 'pending', v_app, 0, 'erp', 'erp', c.o_chama, jsonb_build_object('source','chama','chama_id',c.o_chama,'chama_member_id',(select o_member from _chama_claims()),'chama_user_id',(select o_user from _chama_claims()),'member_no',c.o_member,'at',now()), 'Applied from Chama by a chama official')
  returning id into v_id;

  perform check_product_limits(v_id, p_amount);
  return jsonb_build_object('id', v_id, 'application_id', v_app, 'status', 'pending');
end $$;

create or replace function public.fin_chama_applications() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _fin_chama_caller();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'application_id', a.application_id, 'loan_type', a.loan_type,
      'amount', a.amount, 'months', a.duration, 'purpose', a.purpose, 'status', coalesce(a.workflow_status, a.status),
      'loan_id', a.loan_id, 'reason', a.rejection_reason, 'created_at', a.created_at) order by a.created_at desc)
    from loan_application a where a.applied_chama_id = c.o_chama and a.applied_via = 'erp'), '[]'::jsonb);
end $$;

revoke all on function public._chama_claims(), public._fin_chama_caller(), public._fin_chama_key(text), public._fin_chama_owed(text), public._fin_chama_open(uuid) from public, anon, authenticated;
revoke all on function public.chama_finance_link(), public.chama_request_finance_link(text, text), public.fin_chama_apply_options(),
  public.fin_chama_apply_loan(numeric, integer, text), public.fin_chama_applications() from public, anon;
grant execute on function public.chama_finance_link(), public.chama_request_finance_link(text, text), public.fin_chama_apply_options(),
  public.fin_chama_apply_loan(numeric, integer, text), public.fin_chama_applications() to authenticated;
