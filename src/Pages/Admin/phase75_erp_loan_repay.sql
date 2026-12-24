-- phase75_erp_loan_repay.sql
-- My Business owner REPORTS a repayment ("I have paid, M-Pesa code ..."); Umova staff confirm it in the Repayment Desk.
-- Nothing here moves money or changes a balance: only record_loan_payment (staff, Repayment Desk) does that.
-- Needs phases 61, 66, 69, 72. Safe to run twice. Test on a scratch/staging copy first, after a backup.
do $$ begin
  if to_regprocedure('public._fin_caller()') is null or to_regprocedure('public.is_finance_staff_role()') is null
     or to_regclass('public.loan_payments') is null then
    raise exception 'phase75 needs phases 61, 69 and 72 first'; end if;
end $$;

create table if not exists public.loan_payment_claims (
  id uuid primary key default gen_random_uuid(),
  loan_id text not null references public.loan_account(loan_id),
  member_no text not null,
  tenant_id uuid,
  amount numeric(14,2) not null check (amount > 0),
  payment_reference text not null check (payment_reference ~ '^[A-Z0-9]{6,20}$'),
  paid_on date not null,
  note text,
  status text not null default 'pending' check (status in ('pending','rejected')),   -- "confirmed" is worked out from loan_payments
  reject_reason text,
  decided_by uuid, decided_at timestamptz,
  reported_by jsonb,
  created_at timestamptz not null default now());
create unique index if not exists lpc_ref_uq on public.loan_payment_claims (loan_id, payment_reference) where status = 'pending';
create index if not exists lpc_loan_idx on public.loan_payment_claims (loan_id);
alter table public.loan_payment_claims enable row level security;
drop policy if exists lpc_staff_read on public.loan_payment_claims;
create policy lpc_staff_read on public.loan_payment_claims for select to authenticated using (public.is_loan_staff() or public.is_finance_staff_role());
revoke insert, update, delete on public.loan_payment_claims from anon, authenticated;

-- owner: report a payment already made to Umova
create or replace function public.fin_report_loan_payment(p_loan_id text, p_amount numeric, p_reference text, p_paid_on date, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; la loan_account%rowtype; v_ref text := upper(btrim(coalesce(p_reference, ''))); v_id uuid;
begin
  select * into c from _fin_caller();
  select * into la from loan_account where loan_id = p_loan_id and member_no = c.o_member;
  if not found then raise exception 'That loan was not found on your account' using errcode = '22023'; end if;
  if la.status in ('completed','closed','refinanced') then raise exception 'That loan is already closed' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if v_ref !~ '^[A-Z0-9]{6,20}$' then raise exception 'Enter the M-Pesa or bank code exactly as in your message (6 to 20 letters and numbers)' using errcode = '22023'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Africa/Nairobi')::date then raise exception 'The payment date cannot be in the future' using errcode = '22023'; end if;
  if la.disbursed_at is not null and p_paid_on < la.disbursed_at::date then raise exception 'The payment date is before the loan was paid out' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('claim:' || p_loan_id));
  if exists (select 1 from loan_payments where payment_reference = v_ref) then raise exception 'Umova has already recorded that code' using errcode = 'P0409'; end if;
  if exists (select 1 from loan_payment_claims where loan_id = p_loan_id and payment_reference = v_ref and status = 'pending') then
    raise exception 'You already reported that code. Wait for Umova to confirm it.' using errcode = 'P0409'; end if;
  if (select count(*) from loan_payment_claims where loan_id = p_loan_id and status = 'pending') >= 10 then
    raise exception 'You have 10 payments waiting for Umova to confirm. Wait for them first.' using errcode = 'P0409'; end if;
  insert into loan_payment_claims (loan_id, member_no, tenant_id, amount, payment_reference, paid_on, note, reported_by)
  values (p_loan_id, c.o_member, c.o_tenant, p_amount, v_ref, p_paid_on, nullif(left(btrim(coalesce(p_note, '')), 200), ''),
          jsonb_build_object('source', 'my_business', 'tenant_id', c.o_tenant, 'user', auth.uid(), 'at', now()))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'pending');
end $$;

-- owner: payments reported for one loan, with their state (confirmed = Umova recorded the same code)
create or replace function public.fin_my_payment_claims(p_loan_id text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _fin_caller();
  if not exists (select 1 from loan_account where loan_id = p_loan_id and member_no = c.o_member) then
    raise exception 'That loan was not found on your account' using errcode = '22023'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'amount', x.amount, 'payment_reference', x.payment_reference, 'paid_on', x.paid_on,
      'created_at', x.created_at, 'status', x.state, 'reject_reason', x.reject_reason, 'receipt_no', x.receipt_no) order by x.created_at desc)
    from (select k.*, case when p.id is not null then 'confirmed' else k.status end as state, p.receipt_no
            from loan_payment_claims k left join loan_payments p on p.payment_reference = k.payment_reference and p.loan_id = k.loan_id
           where k.loan_id = p_loan_id and k.tenant_id = c.o_tenant) x), '[]'::jsonb);
end $$;

-- staff: claims waiting (pending and not yet recorded)
create or replace function public.staff_payment_claims() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (is_loan_staff() or is_finance_staff_role()) then raise exception 'Only loan staff can do this' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'loan_id', k.loan_id, 'member_no', k.member_no, 'name', m.name, 'amount', k.amount,
      'payment_reference', k.payment_reference, 'paid_on', k.paid_on, 'note', k.note, 'created_at', k.created_at, 'outstanding', la.outstanding_balance) order by k.created_at)
    from loan_payment_claims k join loan_account la on la.loan_id = k.loan_id left join members m on m.member_no = k.member_no
   where k.status = 'pending' and not exists (select 1 from loan_payments p where p.payment_reference = k.payment_reference and p.loan_id = k.loan_id)), '[]'::jsonb);
end $$;

create or replace function public.reject_payment_claim(p_claim uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (is_loan_staff() or is_finance_staff_role()) then raise exception 'Only loan staff can do this' using errcode = '42501'; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Give a reason the business can read' using errcode = '22023'; end if;
  update loan_payment_claims set status = 'rejected', reject_reason = left(btrim(p_reason), 200), decided_by = auth.uid(), decided_at = now()
   where id = p_claim and status = 'pending'
     and not exists (select 1 from loan_payments p where p.payment_reference = loan_payment_claims.payment_reference and p.loan_id = loan_payment_claims.loan_id);
  if not found then raise exception 'That claim is not waiting (already recorded or decided)' using errcode = '22023'; end if;
end $$;

revoke all on function public.fin_report_loan_payment(text,numeric,text,date,text), public.fin_my_payment_claims(text),
  public.staff_payment_claims(), public.reject_payment_claim(uuid,text) from public, anon;
grant execute on function public.fin_report_loan_payment(text,numeric,text,date,text), public.fin_my_payment_claims(text),
  public.staff_payment_claims(), public.reject_payment_claim(uuid,text) to authenticated;
