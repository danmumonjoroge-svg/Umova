-- Stage 2: payments, allocation, arrears. Requires phase60. Safe to re-run.
create sequence if not exists public.loan_receipt_seq;

create table if not exists public.loan_payments (
  id                uuid primary key default gen_random_uuid(),
  receipt_no        text not null unique,
  payment_reference text not null unique,   -- M-Pesa / bank code
  loan_id           text not null references public.loan_account(loan_id),
  member_no         text not null,
  route             text not null check (route in ('mpesa_mpesa','bank_mpesa','bank_bank')),
  txn_date          date not null,
  amount            numeric(14,2) not null check (amount > 0),   -- applied to the loan
  external_charge   numeric(14,2) not null default 0 check (external_charge >= 0), -- provider fee, never allocated
  journal_posted    boolean not null default false,
  reconciliation_status text not null default 'unreconciled'
                    check (reconciliation_status in ('unreconciled','reconciled')),
  actor             uuid default auth.uid(),
  created_at        timestamptz not null default now()
);

create table if not exists public.loan_payment_allocations (
  id          uuid primary key default gen_random_uuid(),
  payment_id  uuid not null references public.loan_payments(id),
  schedule_id uuid not null references public.loan_repayment_schedule(id),
  fees        numeric(14,2) not null default 0,
  insurance   numeric(14,2) not null default 0,
  interest    numeric(14,2) not null default 0,
  principal   numeric(14,2) not null default 0
);

alter table public.loan_payments enable row level security;
alter table public.loan_payment_allocations enable row level security;
drop policy if exists lp_read on public.loan_payments;
create policy lp_read on public.loan_payments for select to authenticated using (true);
drop policy if exists lpa_read on public.loan_payment_allocations;
create policy lpa_read on public.loan_payment_allocations for select to authenticated using (true);

create or replace function public.refresh_loan_arrears(p_loan_id text default null, p_as_of date default current_date)
returns void language plpgsql security definer set search_path = public as $$
begin
  with x as (
    select id,
      case
        when status = 'waived' then 'waived'
        when total_paid >= total_due then 'paid'
        when due_date < p_as_of then 'in_arrears'
        when total_paid > 0 then 'partial'
        when due_date = min(due_date) filter (where total_paid < total_due and due_date >= p_as_of)
                        over (partition by loan_id) then 'current'
        else 'upcoming'
      end as s
    from loan_repayment_schedule
    where superseded_at is null and (p_loan_id is null or loan_id = p_loan_id)
  )
  update loan_repayment_schedule r set status = x.s from x where r.id = x.id and r.status is distinct from x.s;

  with t as (
    select loan_id,
      sum(principal_paid) as paid_p,
      bool_and(total_paid >= total_due or status = 'waived') as done,
      coalesce(p_as_of - min(due_date) filter (where status = 'in_arrears'), 0) as days
    from loan_repayment_schedule
    where superseded_at is null and (p_loan_id is null or loan_id = p_loan_id)
    group by loan_id
  )
  update loan_account a set
    arrears_days = t.days,
    outstanding_balance = a.principal - t.paid_p,
    status = case when t.done and a.status = 'active' then 'completed' else a.status end
  from t where a.loan_id = t.loan_id;
end $$;

-- Allocation: oldest instalment first; inside each: fees, insurance, interest, principal.
create or replace function public.record_loan_payment(
  p_loan_id text, p_amount numeric, p_route text, p_txn_date date,
  p_reference text, p_external_charge numeric default 0, p_dry_run boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  la loan_account%rowtype; pay loan_payments%rowtype; r loan_repayment_schedule%rowtype;
  v_left numeric := round(p_amount, 2); v_due numeric; v_ref text := upper(trim(p_reference));
  f numeric; n numeric; i numeric; p numeric;
  tf numeric := 0; tn numeric := 0; ti numeric := 0; tp numeric := 0;
  v_created boolean := false;
begin
  select * into la from loan_account where loan_id = p_loan_id for update;
  if not found then raise exception 'Loan % not found', p_loan_id; end if;

  if not p_dry_run and coalesce(v_ref, '') = '' then raise exception 'A payment reference is required'; end if;
  if coalesce(v_ref, '') <> '' then   -- a known reference returns its receipt, so a failed journal can be retried
    select * into pay from loan_payments where payment_reference = v_ref;
    if found then
      if pay.loan_id <> p_loan_id or pay.amount <> v_left then
        raise exception 'Reference % is already used on receipt %', v_ref, pay.receipt_no;
      end if;
      select coalesce(sum(fees),0), coalesce(sum(insurance),0), coalesce(sum(interest),0), coalesce(sum(principal),0)
        into tf, tn, ti, tp from loan_payment_allocations where payment_id = pay.id;
      return jsonb_build_object('created', false, 'payment_id', pay.id, 'receipt_no', pay.receipt_no,
        'journal_posted', pay.journal_posted, 'member_no', pay.member_no, 'txn_date', pay.txn_date,
        'fees', tf, 'insurance', tn, 'interest', ti, 'principal', tp);
    end if;
  end if;

  if v_left is null or v_left <= 0 then raise exception 'Amount must be above zero'; end if;
  if p_txn_date is null or p_txn_date > current_date then raise exception 'Transaction date is missing or in the future'; end if;
  if p_txn_date < la.disbursed_at::date then raise exception 'Payment is dated before disbursement'; end if;
  if la.status not in ('active','legal_recovery','auction') then raise exception 'Loan is %, not open for repayment', la.status; end if;

  select coalesce(sum(total_due - total_paid), 0) into v_due from loan_repayment_schedule
   where loan_id = p_loan_id and superseded_at is null and status <> 'waived';
  if v_due = 0 then raise exception 'Loan % has nothing left to pay (or has no schedule)', p_loan_id; end if;
  if v_left > v_due then raise exception 'Amount exceeds the % still owed on this loan', v_due; end if;

  if not p_dry_run then
    insert into loan_payments (receipt_no, payment_reference, loan_id, member_no, route, txn_date, amount, external_charge)
    values (format('RCT-%s-%s', to_char(p_txn_date,'YYYY'), lpad(nextval('loan_receipt_seq')::text, 6, '0')),
            v_ref, p_loan_id, la.member_no, p_route, p_txn_date, v_left, coalesce(p_external_charge, 0))
    returning * into pay;
    v_created := true;
  end if;

  for r in select * from loan_repayment_schedule
            where loan_id = p_loan_id and superseded_at is null and status <> 'waived' and total_paid < total_due
            order by due_date, installment_no for update
  loop
    exit when v_left <= 0;
    f := least(v_left, greatest(r.fees_due - r.fees_paid, 0));           v_left := v_left - f;
    n := least(v_left, greatest(r.insurance_due - r.insurance_paid, 0)); v_left := v_left - n;
    i := least(v_left, greatest(r.interest_due - r.interest_paid, 0));   v_left := v_left - i;
    p := least(v_left, greatest(r.principal_due - r.principal_paid, 0)); v_left := v_left - p;
    tf := tf + f; tn := tn + n; ti := ti + i; tp := tp + p;
    if not p_dry_run then
      insert into loan_payment_allocations (payment_id, schedule_id, fees, insurance, interest, principal)
      values (pay.id, r.id, f, n, i, p);
      update loan_repayment_schedule set fees_paid = fees_paid + f, insurance_paid = insurance_paid + n,
        interest_paid = interest_paid + i, principal_paid = principal_paid + p where id = r.id;
    end if;
  end loop;

  if not p_dry_run then
    perform refresh_loan_arrears(p_loan_id);
    insert into loan_audit_logs (loan_id, application_id, action, detail)
    values (p_loan_id, la.application_id, 'payment_recorded',
            jsonb_build_object('receipt', pay.receipt_no, 'amount', pay.amount, 'reference', v_ref));
  end if;

  return jsonb_build_object('created', v_created, 'payment_id', pay.id, 'receipt_no', pay.receipt_no,
    'journal_posted', false, 'member_no', la.member_no, 'txn_date', p_txn_date,
    'fees', tf, 'insurance', tn, 'interest', ti, 'principal', tp);
end $$;

create or replace function public.mark_payment_posted(p_payment_id uuid)
returns void language sql security definer set search_path = public as $$
  update loan_payments set journal_posted = true where id = p_payment_id
$$;

create or replace view public.loan_arrears_summary with (security_invoker = true) as
select a.loan_id, a.member_no, a.loan_type, a.status,
  coalesce(current_date - min(s.due_date) filter (where s.due_date < current_date and s.total_paid < s.total_due), 0) as days_overdue,
  coalesce(sum(s.total_due - s.total_paid) filter (where s.due_date < current_date), 0) as amount_overdue,
  sum(s.principal_due - s.principal_paid) as principal_outstanding,
  sum(s.interest_due - s.interest_paid) as interest_scheduled_unpaid,
  min(s.due_date) filter (where s.due_date >= current_date and s.total_paid < s.total_due) as next_due_date
from public.loan_account a
join public.loan_repayment_schedule s on s.loan_id = a.loan_id and s.superseded_at is null and s.status <> 'waived'
group by a.loan_id, a.member_no, a.loan_type, a.status;

revoke all on function public.refresh_loan_arrears(text, date) from public, anon;
revoke all on function public.record_loan_payment(text, numeric, text, date, text, numeric, boolean) from public, anon;
revoke all on function public.mark_payment_posted(uuid) from public, anon;
grant execute on function public.refresh_loan_arrears(text, date), public.mark_payment_posted(uuid),
  public.record_loan_payment(text, numeric, text, date, text, numeric, boolean) to authenticated;
grant select on public.loan_arrears_summary to authenticated;
