-- Requires phase60-62. Safe to re-run.
alter table public.loan_application add column if not exists refinances_loan_id text;
drop index if exists public.uq_guarantee_borrower;  -- now checked in add_guarantee (a refinance carries the same guarantor over)

create table if not exists public.loan_adjustments (
  id              uuid primary key default gen_random_uuid(),
  loan_id         text not null references public.loan_account(loan_id),
  kind            text not null check (kind in ('refinance','reschedule','restructure')),
  new_loan_id     text,
  settled_principal numeric(14,2) not null default 0,
  settled_other     numeric(14,2) not null default 0,  -- unpaid due interest, insurance, fees
  interest_change   numeric(14,2) not null default 0,  -- scheduled interest added (+) or waived (-)
  reason          text,
  journal_posted  boolean not null default false,
  actor           uuid default auth.uid(),
  created_at      timestamptz not null default now()
);
alter table public.loan_adjustments enable row level security;
drop policy if exists ladj_read on public.loan_adjustments;
create policy ladj_read on public.loan_adjustments for select to authenticated using (true);

drop function if exists public.guarantor_capacity(text);
create or replace function public.guarantor_capacity(p_member text, p_excluding_loan text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with d as (
    select coalesce(sum(case when credit_account_id::text = '1018' then amount
                             when debit_account_id::text  = '1018' then -amount end), 0) as dep
    from general_ledger where member_no = p_member),
  r as (select coalesce(sum(g.amount), 0) as res from loan_guarantees g join loan_application a on a.id = g.application_id
        where g.guarantor_no = p_member and g.status = 'active'
          and (p_excluding_loan is null or a.loan_id is distinct from p_excluding_loan))
  select jsonb_build_object('deposits', d.dep, 'reserved', r.res, 'available', greatest(d.dep - r.res, 0),
    'in_arrears', exists (select 1 from loan_account a join loan_repayment_schedule s on s.loan_id = a.loan_id
        where a.member_no = p_member and s.superseded_at is null and s.status <> 'waived'
          and s.due_date < current_date and s.total_paid < s.total_due))
  from d, r
$$;

-- Guarantee needed = loan amount less the borrower's own free deposits.
create or replace function public.required_cover(p_application_id uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select case when coalesce(a.security_type, 'Guarantor') not in ('Guarantor','Deposits') then 0
    else greatest(a.amount - (guarantor_capacity(a.member_no, a.refinances_loan_id)->>'available')::numeric, 0) end
  from loan_application a where a.id = p_application_id
$$;

create or replace function public.add_guarantee(p_application_id uuid, p_guarantor text, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; c jsonb; v_id uuid; v_short numeric;
begin
  select * into a from loan_application where id = p_application_id for update;
  if not found then raise exception 'Application not found'; end if;
  if a.status = 'rejected' or exists (select 1 from loan_account where application_id = a.id and status <> 'active')
    then raise exception 'This application is closed'; end if;
  if p_guarantor = a.member_no then raise exception 'The borrower''s own deposits are reserved automatically at disbursement'; end if;
  perform pg_advisory_xact_lock(hashtext('guarantor:' || p_guarantor));
  if not exists (select 1 from members where member_no = p_guarantor) then raise exception 'Member % not found', p_guarantor; end if;
  if exists (select 1 from loan_guarantees g join loan_application o on o.id = g.application_id
              where g.guarantor_no = p_guarantor and g.borrower_no = a.member_no and g.status = 'active'
                and (a.refinances_loan_id is null or o.loan_id is distinct from a.refinances_loan_id))
    then raise exception '% already guarantees an active loan for this borrower', p_guarantor; end if;
  c := guarantor_capacity(p_guarantor, a.refinances_loan_id);
  if (c->>'in_arrears')::boolean then raise exception '% is in arrears', p_guarantor; end if;
  if p_amount is null or p_amount <= 0 or p_amount > (c->>'available')::numeric
    then raise exception 'Amount must be above zero and within available capacity of %', c->>'available'; end if;
  v_short := required_cover(a.id) - coalesce((select sum(amount) from loan_guarantees
              where application_id = a.id and status = 'active' and guarantor_no <> a.member_no), 0);
  if p_amount > v_short then raise exception 'Only % more cover is needed', greatest(v_short, 0); end if;
  insert into loan_guarantees (application_id, borrower_no, guarantor_no, amount)
  values (a.id, a.member_no, p_guarantor, round(p_amount, 2)) returning id into v_id;
  insert into loan_audit_logs (loan_id, application_id, action, detail)
  values (a.loan_id, a.id, 'guarantee_added', jsonb_build_object('guarantor', p_guarantor, 'amount', p_amount));
  return v_id;
end $$;

create or replace function public.check_refinance(p_loan_id text, p_member text)
returns numeric language plpgsql security definer set search_path = public as $$
declare la loan_account%rowtype; v_bal numeric; v_late boolean;
begin
  select * into la from loan_account where loan_id = p_loan_id for update;
  if not found or la.member_no <> p_member then raise exception 'That loan does not belong to this borrower'; end if;
  if la.status <> 'active' then raise exception 'Loan is %, so it cannot be refinanced', la.status; end if;
  select sum(principal_due - principal_paid), bool_or(due_date < current_date and total_paid < total_due)
    into v_bal, v_late from loan_repayment_schedule where loan_id = p_loan_id and superseded_at is null;
  if v_bal is null then raise exception 'Loan has no schedule'; end if;
  if v_late then raise exception 'Loan is in arrears, so it cannot be refinanced'; end if;
  if v_bal > la.principal * 0.5 then raise exception 'Balance % is above 50%% of the original %', v_bal, la.principal; end if;
  return v_bal;
end $$;

create or replace function public.request_refinance(p_application_id uuid, p_loan_id text)
returns numeric language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; v numeric;
begin
  select * into a from loan_application where id = p_application_id for update;
  if not found or a.status in ('disbursed','rejected') then raise exception 'Choose an application not yet disbursed or rejected'; end if;
  v := check_refinance(p_loan_id, a.member_no);
  if a.amount < v then raise exception 'New loan must be at least the % being paid off', v; end if;
  update loan_application set refinances_loan_id = p_loan_id where id = a.id;
  return v;
end $$;

-- Runs inside the disbursement transaction: settle the refinanced loan, then enforce cover.
create or replace function public.on_loan_disbursed()
returns trigger language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; v_p numeric; v_o numeric; v_w numeric; v_own numeric; v_cov numeric; v_req numeric;
begin
  select * into a from loan_application where id = new.application_id;
  if a.refinances_loan_id is not null then
    v_p := check_refinance(a.refinances_loan_id, new.member_no);
    if new.principal < v_p then raise exception 'New loan is smaller than the balance being paid off'; end if;
    select sum(case when due_date <= current_date then interest_due - interest_paid else 0 end
               + insurance_due - insurance_paid + fees_due - fees_paid),
           sum(case when due_date > current_date then interest_due - interest_paid else 0 end)
      into v_o, v_w from loan_repayment_schedule where loan_id = a.refinances_loan_id and superseded_at is null;
    update loan_repayment_schedule set
      interest_due  = case when due_date > current_date then interest_paid else interest_due end,
      interest_paid = case when due_date > current_date then interest_paid else interest_due end,
      principal_paid = principal_due, insurance_paid = insurance_due, fees_paid = fees_due, status = 'paid'
     where loan_id = a.refinances_loan_id and superseded_at is null;
    insert into loan_adjustments (loan_id, kind, new_loan_id, settled_principal, settled_other, interest_change, reason)
    values (a.refinances_loan_id, 'refinance', new.loan_id, v_p, v_o, -v_w, 'Refinanced at disbursement');
    update loan_account set status = 'refinanced', outstanding_balance = 0, arrears_days = 0 where loan_id = a.refinances_loan_id;
  end if;

  if coalesce(a.security_type, 'Guarantor') in ('Guarantor','Deposits') then
    perform pg_advisory_xact_lock(hashtext('guarantor:' || new.member_no));
    v_own := least((guarantor_capacity(new.member_no)->>'available')::numeric, new.principal);
    select coalesce(sum(amount), 0) into v_cov from loan_guarantees
     where application_id = a.id and status = 'active' and guarantor_no <> new.member_no;
    v_req := new.principal - v_own;
    if v_cov < v_req then raise exception 'Guarantee cover short by %', v_req - v_cov; end if;
    if v_own > 0 then
      insert into loan_guarantees (application_id, borrower_no, guarantor_no, amount)
      values (a.id, new.member_no, new.member_no, v_own);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_loan_disbursed on public.loan_account;
create trigger trg_loan_disbursed after insert on public.loan_account for each row execute function public.on_loan_disbursed();

drop trigger if exists trg_release_on_settle on public.loan_account;
create trigger trg_release_on_settle after update of status on public.loan_account
  for each row when (new.status in ('completed','closed','refinanced')) execute function public.release_guarantees_on_close();

-- Reschedule = new dates/term. Restructure = may also change the rate. Same loan ID, same cover.
create or replace function public.adjust_loan(p_loan_id text, p_kind text, p_months int, p_first_due date,
  p_rate numeric, p_reason text, p_dry_run boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare la loan_account%rowtype; v_bal numeric; v_int numeric; v_fut numeric; v_ins numeric; v_fee numeric;
  v_r numeric; v_pmt numeric; v_ver int; v_new numeric := 0; k int; i numeric; p numeric; b numeric; v_change numeric;
begin
  select * into la from loan_account where loan_id = p_loan_id for update;
  if not found or la.status <> 'active' then raise exception 'Only an active loan can be adjusted'; end if;
  if p_kind not in ('reschedule','restructure') then raise exception 'Unknown adjustment'; end if;
  if p_months is null or p_months < 1 or p_months > 120 then raise exception 'Enter a term of 1 to 120 months'; end if;
  if p_first_due is null or p_first_due <= current_date then raise exception 'First due date must be in the future'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Give the approval reason'; end if;
  if p_rate < 0 then raise exception 'Rate cannot be negative'; end if;
  v_r := (case when p_kind = 'restructure' then coalesce(p_rate, la.interest_rate) else la.interest_rate end) / 100.0;

  select sum(principal_due - principal_paid),
         sum(case when due_date <= current_date then interest_due - interest_paid else 0 end),
         sum(case when due_date > current_date then interest_due - interest_paid else 0 end),
         sum(insurance_due - insurance_paid), sum(fees_due - fees_paid), max(version)
    into v_bal, v_int, v_fut, v_ins, v_fee, v_ver
    from loan_repayment_schedule where loan_id = p_loan_id and superseded_at is null;
  if coalesce(v_bal, 0) <= 0 then raise exception 'No principal left to reschedule'; end if;
  v_pmt := case when v_r = 0 then v_bal / p_months else v_bal * v_r / (1 - power(1 + v_r, -p_months)) end;

  if not p_dry_run then
    update loan_repayment_schedule set superseded_at = now() where loan_id = p_loan_id and superseded_at is null;
  end if;
  b := v_bal;
  for k in 1..p_months loop
    i := round(b * v_r, 2);
    p := case when k = p_months then b else least(round(v_pmt - b * v_r, 2), b) end;
    v_new := v_new + i;
    if not p_dry_run then  -- unpaid overdue interest, insurance and fees go into instalment 1
      insert into loan_repayment_schedule (loan_id, installment_no, installment_ref, due_date, principal_due, interest_due,
        insurance_due, fees_due, opening_balance, closing_balance, version)
      values (p_loan_id, k, p_loan_id || '-' || lpad(k::text, 2, '0') || '-v' || (v_ver + 1),
        public.loan_due_date(p_first_due, 'monthly', k), p, i + case when k = 1 then v_int else 0 end,
        case when k = 1 then v_ins else 0 end, case when k = 1 then v_fee else 0 end, b, b - p, v_ver + 1);
    end if;
    b := b - p;
  end loop;
  v_change := v_new - v_fut;

  if not p_dry_run then
    update loan_account set interest_rate = v_r * 100, repayment_frequency = 'monthly', installments_count = p_months,
      first_due_date = p_first_due, matures_on = public.loan_due_date(p_first_due, 'monthly', p_months), arrears_days = 0
     where loan_id = p_loan_id;
    insert into loan_adjustments (loan_id, kind, interest_change, reason) values (p_loan_id, p_kind, v_change, p_reason);
    perform refresh_loan_arrears(p_loan_id);
  end if;
  return jsonb_build_object('principal', v_bal, 'installment', round(v_pmt, 2), 'carried', v_int + v_ins + v_fee, 'interest_change', v_change);
end $$;

create or replace function public.mark_adjustment_posted(p_id uuid)
returns void language sql security definer set search_path = public as $$
  update loan_adjustments set journal_posted = true where id = p_id $$;

revoke all on function public.guarantor_capacity(text, text), public.required_cover(uuid), public.check_refinance(text, text),
  public.request_refinance(uuid, text), public.adjust_loan(text, text, int, date, numeric, text, boolean),
  public.mark_adjustment_posted(uuid) from public, anon;
grant execute on function public.guarantor_capacity(text, text), public.required_cover(uuid),
  public.request_refinance(uuid, text), public.adjust_loan(text, text, int, date, numeric, text, boolean),
  public.mark_adjustment_posted(uuid) to authenticated;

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
    outstanding_balance = a.principal - (select sum(principal_paid) from loan_repayment_schedule z where z.loan_id = a.loan_id),
    status = case when t.done and a.status = 'active' then 'completed' else a.status end
  from t where a.loan_id = t.loan_id;
end $$;

