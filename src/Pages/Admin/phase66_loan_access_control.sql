-- Run after phase65. Members see only their own loan data; only listed staff can change loans.
create table if not exists public.loan_staff (user_id uuid primary key);
alter table public.loan_staff enable row level security;  -- no policy: managed from the SQL editor

create or replace function public.is_loan_staff() returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is null or exists (select 1 from loan_staff where user_id = auth.uid()) $$;  -- null uid = SQL editor / service role
create or replace function public.my_member_no() returns text language sql stable security definer set search_path = public as $$
  select member_no from members where auth_user_id::text = auth.uid()::text limit 1 $$;
create or replace function public.owns_loan(p_loan_id text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from loan_account where loan_id = p_loan_id and member_no = my_member_no()) $$;

drop policy if exists lrs_read on public.loan_repayment_schedule;
create policy lrs_read on public.loan_repayment_schedule for select to authenticated using (is_loan_staff() or owns_loan(loan_id));
drop policy if exists lp_read on public.loan_payments;
create policy lp_read on public.loan_payments for select to authenticated using (is_loan_staff() or owns_loan(loan_id));
drop policy if exists lpa_read on public.loan_payment_allocations;
create policy lpa_read on public.loan_payment_allocations for select to authenticated using (is_loan_staff());
drop policy if exists lg_read on public.loan_guarantees;
create policy lg_read on public.loan_guarantees for select to authenticated
  using (is_loan_staff() or guarantor_no = my_member_no() or borrower_no = my_member_no());
drop policy if exists ladj_read on public.loan_adjustments;
create policy ladj_read on public.loan_adjustments for select to authenticated using (is_loan_staff() or owns_loan(loan_id));
drop policy if exists lal_read on public.loan_audit_logs;
create policy lal_read on public.loan_audit_logs for select to authenticated using (is_loan_staff());

-- Any loan write by a signed-in non-staff user rolls back, whichever function made it.
create or replace function public.require_loan_staff() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  return new;
end $$;
do $$ declare t text; begin
  foreach t in array array['loan_payments','loan_guarantees','loan_adjustments','loan_account','loan_audit_logs'] loop
    execute format('drop trigger if exists trg_staff_only on public.%I', t);
    execute format('create trigger trg_staff_only before insert on public.%I for each row execute function public.require_loan_staff()', t);
  end loop;
end $$;
drop trigger if exists trg_staff_only_upd on public.loan_payments;
create trigger trg_staff_only_upd before update on public.loan_payments for each row execute function public.require_loan_staff();
drop trigger if exists trg_staff_only_upd on public.loan_adjustments;
create trigger trg_staff_only_upd before update on public.loan_adjustments for each row execute function public.require_loan_staff();
drop trigger if exists trg_staff_only_app on public.loan_application;
create trigger trg_staff_only_app before update of loan_id, refinances_loan_id on public.loan_application
  for each row execute function public.require_loan_staff();

-- Deposit capacity of any member is staff information.
create or replace function public.staff_guarantor_capacity(p_member text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  return guarantor_capacity(p_member);
end $$;
revoke all on function public.guarantor_capacity(text, text), public.required_cover(uuid) from public, anon, authenticated;
revoke all on function public.staff_guarantor_capacity(text) from public, anon;
grant execute on function public.staff_guarantor_capacity(text) to authenticated;
