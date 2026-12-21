-- =====================================================================
-- phase60_loan_stage1_ids_schedule.sql
-- Finance Management System — Loan module, STAGE 1
--   1. Permanent unique loan IDs  (FIN-PER-2026-000001 / FIN-CHA- / FIN-BIZ-)
--   2. loan_products (rate + family per loan_type, configurable)
--   3. loan_account extended (frequency, first due date, grace, family)
--   4. loan_repayment_schedule (one row per instalment, with reference)
--   5. loan_audit_logs
--   6. RPCs: assign_loan_id, create_loan_account_from_application,
--            generate_loan_schedule
--
-- Safe to re-run (idempotent). Reuses loan_application and loan_account.
-- Does NOT touch: general_ledger, journals, loans, loan_schedule,
-- loan_schedules (legacy tables are left alone).
-- RUN ON STAGING FIRST.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. LOAN PRODUCTS
-- One row per loan_type name already used by the application form.
-- interest_rate = % PER MONTH on reducing balance (matches buildSchedule()
-- in LoanApplication.js, where the rate is applied monthly).
-- ---------------------------------------------------------------------
create table if not exists public.loan_products (
  id              uuid primary key default gen_random_uuid(),
  loan_type       text not null unique,                 -- e.g. 'Business Loan'
  family          text not null check (family in ('PER','CHA','BIZ')),
  interest_rate   numeric(6,3),                         -- % per month; null = not configured
  calc_method     text not null default 'reducing_balance'
                  check (calc_method in ('reducing_balance')),
  min_amount      numeric(14,2),
  max_amount      numeric(14,2),
  max_duration    integer,                              -- months
  allowed_frequencies text[] not null default array['monthly'],
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint loan_products_freq_check
    check (allowed_frequencies <@ array['weekly','fortnightly','monthly'])
);

drop trigger if exists trg_loan_products_updated_at on public.loan_products;
create trigger trg_loan_products_updated_at before update on public.loan_products
  for each row execute function public.set_updated_at();

-- Seed from the rates currently hard-coded in LoanApplication.js buildProducts().
-- Chama Project Loan has NO rate yet and is inactive until an admin sets one.
insert into public.loan_products (loan_type, family, interest_rate, max_duration, is_active)
values
  ('Instant Loan',       'PER', 10, 3,  true),
  ('Salary Advance',     'PER', 10, 3,  true),
  ('Emergency Loan',     'PER', 3,  12, true),
  ('Development Loan',   'PER', 3,  36, true),
  ('School Fees Loan',   'PER', 3,  12, true),
  ('Asset Finance Loan', 'PER', 5,  48, true),
  ('Business Loan',      'BIZ', 4,  24, true),
  ('Chama Project Loan', 'CHA', null, null, false)
on conflict (loan_type) do nothing;

-- ---------------------------------------------------------------------
-- 2. LOAN ID COUNTERS  (race-safe: row lock via INSERT .. ON CONFLICT)
-- ---------------------------------------------------------------------
create table if not exists public.loan_id_counters (
  family   text not null check (family in ('PER','CHA','BIZ')),
  year     integer not null,
  last_seq integer not null default 0,
  primary key (family, year)
);

create or replace function public.next_loan_id(p_family text, p_date date default current_date)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_year integer := extract(year from p_date)::integer;
  v_seq  integer;
begin
  if p_family not in ('PER','CHA','BIZ') then
    raise exception 'Unknown loan family: %', p_family;
  end if;

  insert into public.loan_id_counters as c (family, year, last_seq)
  values (p_family, v_year, 1)
  on conflict (family, year)
  do update set last_seq = c.last_seq + 1
  returning last_seq into v_seq;

  return format('FIN-%s-%s-%s', p_family, v_year, lpad(v_seq::text, 6, '0'));
end;
$$;

-- ---------------------------------------------------------------------
-- 3. EXTEND loan_account
-- ---------------------------------------------------------------------
alter table public.loan_account
  add column if not exists family               text,
  add column if not exists repayment_frequency  text not null default 'monthly',
  add column if not exists installments_count   integer,
  add column if not exists first_due_date       date,
  add column if not exists grace_periods        integer not null default 0,
  add column if not exists insurance_total      numeric(14,2) not null default 0,
  add column if not exists disbursement_reference text,
  add column if not exists schedule_generated_at timestamptz;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'loan_account_frequency_check') then
    alter table public.loan_account
      add constraint loan_account_frequency_check
      check (repayment_frequency in ('weekly','fortnightly','monthly'));
  end if;
  -- one loan account per application
  if not exists (select 1 from pg_constraint where conname = 'loan_account_application_id_key') then
    alter table public.loan_account
      add constraint loan_account_application_id_key unique (application_id);
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 4. REPAYMENT SCHEDULE — one row per instalment
-- *_paid columns are filled by Stage 2 (payment allocation); they exist
-- now so the shape does not have to change later.
-- ---------------------------------------------------------------------
create table if not exists public.loan_repayment_schedule (
  id               uuid primary key default gen_random_uuid(),
  loan_id          text not null references public.loan_account(loan_id) on delete restrict,
  installment_no   integer not null check (installment_no > 0),
  installment_ref  text not null unique,                 -- e.g. FIN-PER-2026-000001-01
  due_date         date not null,
  principal_due    numeric(14,2) not null default 0 check (principal_due >= 0),
  interest_due     numeric(14,2) not null default 0 check (interest_due  >= 0),
  insurance_due    numeric(14,2) not null default 0 check (insurance_due >= 0),
  fees_due         numeric(14,2) not null default 0 check (fees_due      >= 0),
  total_due        numeric(14,2) generated always as
                   (principal_due + interest_due + insurance_due + fees_due) stored,
  principal_paid   numeric(14,2) not null default 0,
  interest_paid    numeric(14,2) not null default 0,
  insurance_paid   numeric(14,2) not null default 0,
  fees_paid        numeric(14,2) not null default 0,
  total_paid       numeric(14,2) generated always as
                   (principal_paid + interest_paid + insurance_paid + fees_paid) stored,
  opening_balance  numeric(14,2) not null,
  closing_balance  numeric(14,2) not null,
  is_grace         boolean not null default false,
  status           text not null default 'upcoming'
                   check (status in ('upcoming','current','partial','paid','in_arrears','waived')),
  version          integer not null default 1,           -- bumped when an approved adjustment re-generates
  superseded_at    timestamptz,                          -- non-null = replaced by a newer version
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- only one ACTIVE row per instalment number per loan
create unique index if not exists uq_lrs_active_installment
  on public.loan_repayment_schedule (loan_id, installment_no) where superseded_at is null;
create index if not exists idx_lrs_loan_due
  on public.loan_repayment_schedule (loan_id, due_date);
create index if not exists idx_lrs_due_status
  on public.loan_repayment_schedule (due_date, status) where superseded_at is null;

drop trigger if exists trg_lrs_updated_at on public.loan_repayment_schedule;
create trigger trg_lrs_updated_at before update on public.loan_repayment_schedule
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------
-- 5. AUDIT LOG
-- ---------------------------------------------------------------------
create table if not exists public.loan_audit_logs (
  id          uuid primary key default gen_random_uuid(),
  loan_id     text,
  application_id uuid,
  action      text not null,
  detail      jsonb not null default '{}'::jsonb,
  actor       uuid default auth.uid(),
  created_at  timestamptz not null default now()
);
create index if not exists idx_lal_loan on public.loan_audit_logs (loan_id, created_at);

-- ---------------------------------------------------------------------
-- 6. ROW LEVEL SECURITY
-- Reads for signed-in users; writes ONLY through the SECURITY DEFINER
-- functions below. Tighten the read policy to your staff-role check.
-- ---------------------------------------------------------------------
alter table public.loan_products          enable row level security;
alter table public.loan_repayment_schedule enable row level security;
alter table public.loan_audit_logs        enable row level security;
alter table public.loan_id_counters       enable row level security;   -- no policy = no access

do $$ begin
  if not exists (select 1 from pg_policies where tablename='loan_products' and policyname='loan_products_read') then
    create policy loan_products_read on public.loan_products for select to authenticated using (true);
  end if;
  if not exists (select 1 from pg_policies where tablename='loan_repayment_schedule' and policyname='lrs_read') then
    create policy lrs_read on public.loan_repayment_schedule for select to authenticated using (true);
  end if;
  if not exists (select 1 from pg_policies where tablename='loan_audit_logs' and policyname='lal_read') then
    create policy lal_read on public.loan_audit_logs for select to authenticated using (true);
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 7. HELPERS
-- ---------------------------------------------------------------------
create or replace function public.loan_family_for_type(p_loan_type text)
returns text language sql stable set search_path = public as $$
  select family from public.loan_products where loan_type = p_loan_type
$$;

-- Add n periods to a date. Monthly uses month arithmetic anchored on the
-- FIRST due date so 31 Jan -> 28 Feb -> 31 Mar (no drift to the 28th).
create or replace function public.loan_due_date(p_first date, p_freq text, p_n integer)
returns date language sql immutable as $$
  select case p_freq
    when 'weekly'      then p_first + (7  * (p_n - 1))
    when 'fortnightly' then p_first + (14 * (p_n - 1))
    else (p_first + ((p_n - 1) || ' months')::interval)::date
  end
$$;

-- ---------------------------------------------------------------------
-- 8. assign_loan_id(application_id)
-- Idempotent. Called at APPROVAL. Never changes an ID once set.
-- ---------------------------------------------------------------------
create or replace function public.assign_loan_id(p_application_id uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  a      public.loan_application%rowtype;
  v_fam  text;
  v_id   text;
begin
  select * into a from public.loan_application where id = p_application_id for update;
  if not found then raise exception 'Application % not found', p_application_id; end if;

  if a.loan_id is not null then
    return a.loan_id;                      -- permanent: never reassigned
  end if;

  v_fam := public.loan_family_for_type(a.loan_type);
  if v_fam is null then
    raise exception 'Loan type "%" has no row in loan_products', a.loan_type;
  end if;

  v_id := public.next_loan_id(v_fam, current_date);

  update public.loan_application set loan_id = v_id where id = a.id;

  insert into public.loan_audit_logs (loan_id, application_id, action, detail)
  values (v_id, a.id, 'loan_id_assigned',
          jsonb_build_object('member_no', a.member_no, 'loan_type', a.loan_type));
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 9. generate_loan_schedule(loan_id)
-- Reducing balance, level instalment (matches buildSchedule()).
--   * interest rate is % per MONTH; weekly/fortnightly use r*12/52, r*12/26
--   * n instalments = months (monthly) / round(months*52/12) / round(months*26/12)
--   * grace_periods = first g instalments are INTEREST-ONLY (inside the term)
--   * insurance_total spread evenly, last instalment absorbs the cents
--   * last instalment clears the exact remaining principal
-- Refuses to regenerate if any instalment has a payment against it.
-- ---------------------------------------------------------------------
create or replace function public.generate_loan_schedule(p_loan_id text)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  la     public.loan_account%rowtype;
  v_rate numeric;     -- per-period rate as a fraction
  v_n    integer;
  v_g    integer;
  v_pmt  numeric;
  v_bal  numeric;
  v_int  numeric;
  v_prin numeric;
  v_ins  numeric;
  v_ins_each numeric;
  v_open numeric;
  v_ver  integer;
  k      integer;
  v_due  date;
begin
  select * into la from public.loan_account where loan_id = p_loan_id for update;
  if not found then raise exception 'Loan account % not found', p_loan_id; end if;
  if la.first_due_date is null or la.installments_count is null then
    raise exception 'Loan % has no first_due_date / installments_count', p_loan_id;
  end if;

  if exists (select 1 from public.loan_repayment_schedule
              where loan_id = p_loan_id and superseded_at is null and total_paid > 0) then
    raise exception 'Loan % already has payments allocated; use an approved adjustment instead', p_loan_id;
  end if;

  v_n := la.installments_count;
  v_g := least(coalesce(la.grace_periods, 0), v_n - 1);
  v_rate := coalesce(la.interest_rate, 0) / 100.0
            * case la.repayment_frequency
                when 'weekly'      then 12.0/52.0
                when 'fortnightly' then 12.0/26.0
                else 1 end;

  -- level payment of principal+interest over the amortising periods
  if v_rate = 0 then
    v_pmt := la.principal / (v_n - v_g);
  else
    v_pmt := la.principal * v_rate / (1 - power(1 + v_rate, -(v_n - v_g)));
  end if;

  v_ins_each := round(coalesce(la.insurance_total, 0) / v_n, 2);

  select coalesce(max(version), 0) + 1 into v_ver
    from public.loan_repayment_schedule where loan_id = p_loan_id;

  update public.loan_repayment_schedule
     set superseded_at = now()
   where loan_id = p_loan_id and superseded_at is null;

  -- superseded rows keep their installment_ref; make the ref unique per version
  v_bal := la.principal;
  for k in 1..v_n loop
    v_open := v_bal;
    v_int  := round(v_bal * v_rate, 2);

    if k <= v_g then
      v_prin := 0;
    elsif k = v_n then
      v_prin := v_bal;                                  -- clear exactly
    else
      v_prin := least(round(v_pmt - v_bal * v_rate, 2), v_bal);
    end if;

    v_ins := case when k = v_n
                  then la.insurance_total - v_ins_each * (v_n - 1)
                  else v_ins_each end;

    v_bal := v_bal - v_prin;
    v_due := public.loan_due_date(la.first_due_date, la.repayment_frequency, k);

    insert into public.loan_repayment_schedule
      (loan_id, installment_no, installment_ref, due_date,
       principal_due, interest_due, insurance_due,
       opening_balance, closing_balance, is_grace, version)
    values
      (p_loan_id, k,
       p_loan_id || '-' || lpad(k::text, 2, '0') || case when v_ver > 1 then '-v' || v_ver else '' end,
       v_due, v_prin, v_int, v_ins, v_open, v_bal, k <= v_g, v_ver);
  end loop;

  update public.loan_account
     set schedule_generated_at = now(),
         matures_on = public.loan_due_date(first_due_date, repayment_frequency, v_n)
   where loan_id = p_loan_id;

  insert into public.loan_audit_logs (loan_id, application_id, action, detail)
  values (p_loan_id, la.application_id, 'schedule_generated',
          jsonb_build_object('version', v_ver, 'installments', v_n, 'frequency', la.repayment_frequency,
                             'grace_periods', v_g));
  return v_n;
end;
$$;

-- ---------------------------------------------------------------------
-- 10. create_loan_account_from_application(...)
-- Idempotent. Called at DISBURSEMENT. One transaction:
--   loan_account row + full repayment schedule + audit entries.
-- Returns jsonb { loan_id, created, installments, reconciliation }.
-- ---------------------------------------------------------------------
create or replace function public.create_loan_account_from_application(
  p_application_id  uuid,
  p_disbursed_at    date,
  p_reference       text,
  p_frequency       text    default 'monthly',
  p_first_due_date  date    default null,
  p_grace_periods   integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  a        public.loan_application%rowtype;
  prod     public.loan_products%rowtype;
  v_id     text;
  v_rate   numeric;
  v_months numeric;
  v_n      integer;
  v_first  date;
  v_exists public.loan_account%rowtype;
  v_sched_pi numeric;
  v_recon  jsonb;
begin
  select * into a from public.loan_application where id = p_application_id for update;
  if not found then raise exception 'Application % not found', p_application_id; end if;

  -- idempotent: already converted
  select * into v_exists from public.loan_account where application_id = a.id;
  if found then
    return jsonb_build_object('loan_id', v_exists.loan_id, 'created', false,
      'journal_posted', exists (select 1 from public.loan_audit_logs
                                 where loan_id = v_exists.loan_id and action = 'disbursement_posted'));
  end if;

  if lower(coalesce(a.status,'')) <> 'approved' then
    raise exception 'Application % is "%", only approved applications can be disbursed', a.id, a.status;
  end if;
  if coalesce(a.amount,0) <= 0 then raise exception 'Application % has no approved amount', a.id; end if;
  if p_frequency not in ('weekly','fortnightly','monthly') then
    raise exception 'Unsupported repayment frequency %', p_frequency;
  end if;

  select * into prod from public.loan_products where loan_type = a.loan_type;
  if not found then raise exception 'Loan type "%" has no row in loan_products', a.loan_type; end if;
  if not (p_frequency = any (prod.allowed_frequencies)) then
    raise exception 'Product "%" does not allow % repayments', a.loan_type, p_frequency;
  end if;

  v_rate := coalesce(a.interest_rate, prod.interest_rate);
  if v_rate is null then
    raise exception 'No interest rate for "%": set it in loan_products first', a.loan_type;
  end if;

  v_months := coalesce(a.duration, a.months);
  if v_months is null or v_months <= 0 then raise exception 'Application % has no duration', a.id; end if;

  v_n := case p_frequency
           when 'weekly'      then round(v_months * 52.0 / 12.0)
           when 'fortnightly' then round(v_months * 26.0 / 12.0)
           else round(v_months) end;
  if v_n < 1 then raise exception 'Duration gives no instalments'; end if;

  -- ID was normally minted at approval; mint now if an older approval skipped it
  v_id := coalesce(a.loan_id, public.assign_loan_id(a.id));

  -- default first due date: one period after disbursement (end-of-period style is a policy
  -- decision — pass p_first_due_date to override)
  v_first := coalesce(p_first_due_date,
             case p_frequency
               when 'weekly'      then p_disbursed_at + 7
               when 'fortnightly' then p_disbursed_at + 14
               else (p_disbursed_at + interval '1 month')::date end);
  if v_first <= p_disbursed_at then raise exception 'First due date must be after disbursement date'; end if;

  insert into public.loan_account
    (loan_id, application_id, member_no, loan_type, principal, interest_rate, duration,
     monthly_installment, total_interest, total_repayable, outstanding_balance,
     status, disbursed_at, family, repayment_frequency, installments_count,
     first_due_date, grace_periods, insurance_total, disbursement_reference)
  values
    (v_id, a.id, a.member_no, a.loan_type, a.amount, v_rate, v_months,
     a.monthly_installment, a.total_interest, a.total_repayable,
     a.amount,                                      -- outstanding principal at disbursement
     'active', p_disbursed_at::timestamptz, prod.family, p_frequency, v_n,
     v_first, greatest(p_grace_periods,0), coalesce(a.insurance_fee,0), p_reference);

  perform public.generate_loan_schedule(v_id);

  -- reconcile the generated schedule against what the application promised the member
  select coalesce(sum(interest_due),0) into v_sched_pi
    from public.loan_repayment_schedule where loan_id = v_id and superseded_at is null;
  v_recon := jsonb_build_object(
    'application_total_interest', a.total_interest,
    'schedule_total_interest',    v_sched_pi,
    'interest_difference',        round(coalesce(a.total_interest,0) - v_sched_pi, 2),
    'matches', abs(coalesce(a.total_interest,0) - v_sched_pi) <= greatest(1, v_n));  -- rounding tolerance

  insert into public.loan_audit_logs (loan_id, application_id, action, detail)
  values (v_id, a.id, 'loan_account_created',
          jsonb_build_object('principal', a.amount, 'reference', p_reference,
                             'frequency', p_frequency, 'reconciliation', v_recon));

  return jsonb_build_object('loan_id', v_id, 'created', true, 'journal_posted', false,
                            'installments', v_n, 'reconciliation', v_recon);
end;
$$;

-- Called by the app AFTER the disbursement journal posts successfully, so a retry
-- after a failed/interrupted disbursement knows whether the journal still has to be posted.
create or replace function public.mark_disbursement_posted(p_loan_id text, p_journal_reference text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.loan_account where loan_id = p_loan_id) then
    raise exception 'Loan account % not found', p_loan_id;
  end if;
  if not exists (select 1 from public.loan_audit_logs where loan_id = p_loan_id and action = 'disbursement_posted') then
    insert into public.loan_audit_logs (loan_id, action, detail)
    values (p_loan_id, 'disbursement_posted', jsonb_build_object('journal_reference', p_journal_reference));
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 11. GRANTS
-- ---------------------------------------------------------------------
revoke all on function public.next_loan_id(text, date) from public, anon, authenticated;
revoke all on function public.assign_loan_id(uuid) from public, anon;
revoke all on function public.create_loan_account_from_application(uuid, date, text, text, date, integer) from public, anon;
revoke all on function public.generate_loan_schedule(text) from public, anon;
revoke all on function public.mark_disbursement_posted(text, text) from public, anon;
grant execute on function public.mark_disbursement_posted(text, text) to authenticated;
grant execute on function public.assign_loan_id(uuid) to authenticated;
grant execute on function public.create_loan_account_from_application(uuid, date, text, text, date, integer) to authenticated;
grant execute on function public.generate_loan_schedule(text) to authenticated;
