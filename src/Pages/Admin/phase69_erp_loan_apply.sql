-- Phase 69: a My Business owner applies for a loan from inside My Business (no second login).
-- Needs phase60 to phase66, the Finance gateway (umova_finance_link) and the My Business permission functions.
-- Safe to run twice. Adds two columns to loan_application, creates three functions, changes nothing else.
-- It only RECORDS a request. Staff still run assessment, guarantors and approval exactly as for any application. No money moves.
-- Chama is not included yet: it needs the Chama sign-in claim name (see the delivery note).

do $$
declare m text[] := '{}'; r text;
begin
  foreach r in array array['loan_application','loan_products','loan_account','loan_audit_logs','umova_finance_link','members'] loop
    if to_regclass('public.' || r) is null then m := m || ('table ' || r); end if;
  end loop;
  foreach r in array array['get_current_tenant_id()','is_pos_session()','is_pos_owner()','check_product_limits(uuid,numeric)'] loop
    if to_regprocedure('public.' || r) is null then m := m || ('function ' || r); end if;
  end loop;
  if array_length(m, 1) > 0 then
    raise exception 'Missing: %. Nothing was changed. Run the earlier phases first.', array_to_string(m, ', ');
  end if;
end $$;

alter table public.loan_application add column if not exists applied_via text;
alter table public.loan_application add column if not exists applied_tenant_id uuid;
alter table public.loan_application add column if not exists applied_by jsonb;   -- who applied (audit trail kept on the application itself; phase66 blocks signed-in non-staff from writing loan_audit_logs)
create index if not exists loan_application_tenant_idx on public.loan_application (applied_tenant_id) where applied_tenant_id is not null;

-- Who is calling: a signed-in My Business OWNER whose business is connected to a Finance member.
create or replace function public._fin_caller(out o_tenant uuid, out o_member text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not is_pos_session() then
    raise exception 'Applying from the ERP is for a signed-in My Business owner' using errcode = '42501';
  end if;
  if not is_pos_owner() then
    raise exception 'Only the business owner can do that.' using errcode = '42501';
  end if;
  o_tenant := get_current_tenant_id();
  select finance_member_no into o_member from umova_finance_link
   where tenant_id = o_tenant and status = 'active' and finance_member_no is not null limit 1;
  if o_member is null then raise exception 'No active Umova Finance link for this account'; end if;
  if not exists (select 1 from members where member_no = o_member) then
    raise exception 'The connected Finance member was not found. Contact Umova Finance.'; end if;
end $$;

create or replace function public._fin_open_application(p_member text, p_type text)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from loan_application a
   where a.member_no = p_member and a.loan_type = p_type and a.applied_via = 'erp'
     and a.loan_id is null and a.rejected_at is null and a.rejection_reason is null
     and coalesce(a.status, 'pending') not in ('rejected','cancelled','approved','disbursed'))
$$;

create or replace function public._fin_owed(p_member text, p_type text)
returns numeric language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(la.outstanding_balance), 0) from loan_account la join loan_application o on o.id = la.application_id
   where o.loan_type = p_type and la.member_no = p_member and la.status not in ('completed','closed','refinanced')
$$;

-- What this business may apply for, and how much room is left.
create or replace function public.fin_apply_options() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record; out jsonb := '[]'::jsonb; p record; v_owed numeric;
begin
  select * into c from _fin_caller();
  for p in select * from loan_products where is_active and loan_type = 'Business Working Capital' loop
    v_owed := _fin_owed(c.o_member, p.loan_type);
    out := out || jsonb_build_object('loan_type', p.loan_type, 'rate_per_month', p.interest_rate,
      'min_amount', p.min_amount, 'max_amount', p.max_amount, 'max_months', p.max_duration,
      'owed', v_owed, 'room', greatest(coalesce(p.max_amount, 0) - v_owed, 0),
      'open_application', _fin_open_application(c.o_member, p.loan_type));
  end loop;
  return out;
end $$;

create or replace function public.fin_apply_loan(p_loan_type text, p_amount numeric, p_months integer, p_purpose text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; p loan_products%rowtype; v_id uuid; v_app text; v_name text; v_purpose text := btrim(coalesce(p_purpose, ''));
begin
  select * into c from _fin_caller();
  if p_loan_type is distinct from 'Business Working Capital' then
    raise exception 'That product cannot be applied for from My Business' using errcode = '22023'; end if;
  select * into p from loan_products where loan_type = p_loan_type and is_active;
  if not found then raise exception 'That product is not available right now' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if p.min_amount is not null and p_amount < p.min_amount then raise exception 'The least you can ask for is %', p.min_amount using errcode = '22023'; end if;
  if p.max_amount is not null and p_amount > p.max_amount then raise exception 'The most you can ask for is %', p.max_amount using errcode = '22023'; end if;
  if p_months is null or p_months < 1 or p_months > coalesce(p.max_duration, 120) then
    raise exception 'Repayment must be between 1 and % months', coalesce(p.max_duration, 120) using errcode = '22023'; end if;
  if char_length(v_purpose) < 5 or char_length(v_purpose) > 300 then raise exception 'Say what the money is for (5 to 300 letters)' using errcode = '22023'; end if;

  perform pg_advisory_xact_lock(hashtext('erp-apply:' || c.o_member));
  if _fin_open_application(c.o_member, p_loan_type) then
    raise exception 'You already have an open % application. Wait for Umova to decide it.', p_loan_type using errcode = 'P0409'; end if;

  select name into v_name from members where member_no = c.o_member;
  perform pg_advisory_xact_lock(hashtext('app-id'));
  select 'APP' || extract(year from now())::int || lpad((coalesce(max(substr(application_id, 8)::int), 0) + 1)::text, 5, '0')
    into v_app from loan_application where application_id ~ ('^APP' || extract(year from now())::int || '[0-9]+$');

  insert into loan_application (member_no, name, loan_type, amount, amount_requested, duration, months, interest_rate, purpose,
      status, approved, workflow_status, application_id, arrears_days, channel, applied_via, applied_tenant_id, applied_by, description)
  values (c.o_member, v_name, p_loan_type, p_amount, p_amount, p_months, p_months, p.interest_rate, v_purpose,
      'pending', 'pending', 'pending', v_app, 0, 'erp', 'erp', c.o_tenant, jsonb_build_object('source','my_business','tenant_id',c.o_tenant,'member_no',c.o_member,'at',now()), 'Applied from My Business by the business owner')
  returning id into v_id;

  perform check_product_limits(v_id, p_amount);   -- same limit rule staff approval uses; rolls everything back if over the limit
  return jsonb_build_object('id', v_id, 'application_id', v_app, 'status', 'pending');
end $$;

-- This business's own ERP applications.
create or replace function public.fin_my_erp_applications() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _fin_caller();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'application_id', a.application_id, 'loan_type', a.loan_type,
      'amount', a.amount, 'months', a.duration, 'purpose', a.purpose, 'status', coalesce(a.workflow_status, a.status),
      'loan_id', a.loan_id, 'reason', a.rejection_reason, 'created_at', a.created_at) order by a.created_at desc)
    from loan_application a where a.applied_tenant_id = c.o_tenant and a.applied_via = 'erp'), '[]'::jsonb);
end $$;

revoke all on function public._fin_caller(), public._fin_open_application(text, text), public._fin_owed(text, text) from public, anon, authenticated;
revoke all on function public.fin_apply_options(), public.fin_apply_loan(text, numeric, integer, text), public.fin_my_erp_applications() from public, anon;
grant execute on function public.fin_apply_options(), public.fin_apply_loan(text, numeric, integer, text), public.fin_my_erp_applications() to authenticated;
