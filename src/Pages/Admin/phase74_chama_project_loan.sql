-- Phase 74: Chama PROJECT loan with credit checks (stage 1 of the chama lending policy).
-- Needs phases 60 to 66, 70 (Chama session), 72 (staff roles) and the Chama tables. Safe to run twice. It only RECORDS a request.
-- Policy (editable in chama_loan_policy): no loan unless the chama's savings are with Umova Finance; loan limit = 2 x those savings;
-- interest 2% a month (reducing balance); admin fee 2% and the usual transaction charge deducted at disbursement;
-- savings discipline = average of (paid / due) over the last 6 full months, risky below 80%, with the direction of the trend;
-- cover (savings pledge + assets + third party) must equal the loan; assets need a joint-control agreement reference;
-- each member's monthly share of the instalment = their savings balance / all members' savings.

do $$
declare m text[] := '{}'; r text;
begin
  foreach r in array array['loan_application','loan_products','chamas','chama_members','chama_ledger_entries','umova_finance_link','members','general_ledger'] loop
    if to_regclass('public.' || r) is null then m := m || ('table ' || r); end if;
  end loop;
  foreach r in array array['_chama_claims()','guarantor_capacity(text,text)','is_loan_staff()','is_finance_staff_role()','is_finance_approver_role()','check_product_limits(uuid,numeric)'] loop
    if to_regprocedure('public.' || r) is null then m := m || ('function ' || r); end if;
  end loop;
  if array_length(m, 1) > 0 then raise exception 'Missing: %. Nothing was changed. Run the earlier phases (60 to 66, 70, 72) first.', array_to_string(m, ', '); end if;
end $$;

-- ---------- policy (one row) ----------
create table if not exists public.chama_loan_policy (
  id int primary key default 1 check (id = 1),
  savings_multiple numeric not null default 2 check (savings_multiple > 0),
  rate_per_month numeric not null default 2 check (rate_per_month >= 0),
  admin_fee_pct numeric not null default 2 check (admin_fee_pct >= 0),
  discipline_min_pct numeric not null default 80 check (discipline_min_pct between 0 and 100),
  discipline_months int not null default 6 check (discipline_months between 3 and 24),
  cover_pct numeric not null default 100 check (cover_pct between 0 and 300),
  updated_at timestamptz not null default now());
insert into public.chama_loan_policy (id) values (1) on conflict do nothing;
alter table public.chama_loan_policy enable row level security;
drop policy if exists clp_read on public.chama_loan_policy;
create policy clp_read on public.chama_loan_policy for select to authenticated using (true);

-- ---------- what each member should pay ----------
alter table public.chama_members add column if not exists monthly_savings_due numeric(14,2);

-- ---------- application extras ----------
alter table public.loan_application add column if not exists admin_fee numeric(14,2);
alter table public.loan_application add column if not exists transaction_charge numeric(14,2);
alter table public.loan_application add column if not exists net_disbursement numeric(14,2);
alter table public.loan_application add column if not exists discipline_pct numeric(6,2);
alter table public.loan_application add column if not exists discipline_trend text;
alter table public.loan_application add column if not exists umova_savings numeric(14,2);

create table if not exists public.loan_securities (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_application(id),
  kind text not null check (kind in ('savings_pledge','chama_asset','member_asset','third_party')),
  description text not null,
  owner_name text,
  value numeric(14,2) not null check (value > 0),
  agreement_ref text,                       -- joint-control agreement (assets): reference or document path
  verified boolean not null default false,  -- staff tick this after seeing the papers
  verified_by uuid, verified_at timestamptz,
  created_at timestamptz not null default now());
create index if not exists loan_securities_app_idx on public.loan_securities (application_id);
alter table public.loan_securities enable row level security;
drop policy if exists ls_staff_read on public.loan_securities;
create policy ls_staff_read on public.loan_securities for select to authenticated using (public.is_loan_staff() or public.is_finance_staff_role());

create table if not exists public.loan_application_shares (
  application_id uuid not null references public.loan_application(id),
  chama_member_id uuid not null,
  member_name text, savings_balance numeric(14,2) not null, share_pct numeric(9,4) not null, monthly_amount numeric(14,2) not null,
  primary key (application_id, chama_member_id));
alter table public.loan_application_shares enable row level security;
drop policy if exists las_staff_read on public.loan_application_shares;
create policy las_staff_read on public.loan_application_shares for select to authenticated using (public.is_loan_staff() or public.is_finance_staff_role());

-- ---------- helpers ----------
create or replace function public._tx_charge(a numeric) returns numeric language sql immutable as $$
  select case when a <= 0 then 0 when a <= 500 then 10 when a <= 1000 then 15 when a <= 5000 then 25 when a <= 10000 then 35 else 100 end $$;

-- reducing-balance instalment: rate is per MONTH
create or replace function public._instalment(p numeric, r_pct numeric, n int) returns numeric language sql immutable as $$
  select round(case when n <= 0 then 0 when r_pct = 0 then p / n else p * (r_pct/100) / (1 - power(1 + r_pct/100, -n)) end, 2) $$;

-- Savings discipline over the last N FULL months. For each month: sum over members of least(paid, due) / sum of due.
-- Members with no monthly due set are left out and counted. Nothing is guessed: with no dues set, available = false.
create or replace function public._chama_discipline(p_chama uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare pol chama_loan_policy%rowtype; v_n int; v_months jsonb := '[]'::jsonb; v_rates numeric[] := '{}'; v_due numeric; v_ok numeric;
  v_first date; v_i int; v_avg numeric; v_slope numeric; v_dir text; v_nodue int; v_withdue int; mx numeric; my numeric; sxx numeric := 0; sxy numeric := 0; rec record;
begin
  select * into pol from chama_loan_policy where id = 1; v_n := pol.discipline_months;
  select count(*) filter (where monthly_savings_due is null or monthly_savings_due <= 0), count(*) filter (where monthly_savings_due > 0)
    into v_nodue, v_withdue from chama_members where chama_id = p_chama and coalesce(status,'active') = 'active';
  if v_withdue = 0 then return jsonb_build_object('available', false, 'reason', 'No member has a monthly savings amount set', 'members_without_due', v_nodue, 'min_pct', pol.discipline_min_pct); end if;
  v_first := (date_trunc('month', current_date) - make_interval(months => v_n))::date;
  for v_i in 0..v_n-1 loop
    select coalesce(sum(m.monthly_savings_due), 0),
           coalesce(sum(least(coalesce(p.paid, 0), m.monthly_savings_due)), 0)
      into v_due, v_ok
      from chama_members m
      left join (select member_id, sum(amount) paid from chama_ledger_entries
                  where chama_id = p_chama and account_type = 'savings' and direction = 'credit'
                    and created_at >= (v_first + make_interval(months => v_i)) and created_at < (v_first + make_interval(months => v_i + 1))
                  group by member_id) p on p.member_id = m.id
     where m.chama_id = p_chama and coalesce(m.status,'active') = 'active' and m.monthly_savings_due > 0
       and m.joined_at < (v_first + make_interval(months => v_i + 1));
    v_rates := v_rates || case when v_due > 0 then round(100 * v_ok / v_due, 2) else null end;
    v_months := v_months || jsonb_build_object('month', to_char(v_first + make_interval(months => v_i), 'YYYY-MM'), 'due', v_due, 'paid_counted', v_ok, 'rate_pct', v_rates[v_i+1]);
  end loop;
  select avg(x) into v_avg from unnest(v_rates) x where x is not null;
  -- trend: least-squares slope of the monthly rate, in percentage points per month
  select avg(i::numeric), avg(x) into mx, my from unnest(v_rates) with ordinality as t(x, i) where x is not null;
  for rec in select x, i from unnest(v_rates) with ordinality as t(x, i) where x is not null loop
    sxx := sxx + power(rec.i - mx, 2); sxy := sxy + (rec.i - mx) * (rec.x - my);
  end loop;
  v_slope := case when sxx > 0 then round(sxy / sxx, 2) else 0 end;
  v_dir := case when v_slope >= 1 then 'increasing' when v_slope <= -1 then 'decreasing' else 'steady' end;
  return jsonb_build_object('available', true, 'months', v_months, 'average_pct', round(v_avg, 2), 'trend', v_dir, 'trend_pp_per_month', v_slope,
    'risky', v_avg < pol.discipline_min_pct, 'min_pct', pol.discipline_min_pct, 'members_without_due', v_nodue, 'members_with_due', v_withdue);
end $$;

-- Each active member's share of the monthly instalment, by savings balance. Rounding is put on the largest saver so the parts add up.
create or replace function public._chama_shares(p_chama uuid, p_instalment numeric) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  with s as (select id, name, savings_balance as bal from chama_members
              where chama_id = p_chama and coalesce(status,'active') = 'active' and savings_balance > 0),
       t as (select sum(bal) as tot from s),
       r as (select s.id, s.name, s.bal, round(100 * s.bal / t.tot, 4) as pct, round(p_instalment * s.bal / t.tot, 2) as amt,
                    row_number() over (order by s.bal desc, s.id) as rn from s, t),
       d as (select round(p_instalment - coalesce(sum(amt), 0), 2) as diff from r)
  select coalesce(jsonb_agg(jsonb_build_object('member_id', r.id, 'name', r.name, 'savings_balance', r.bal, 'share_pct', r.pct,
           'monthly_amount', r.amt + case when r.rn = 1 then d.diff else 0 end) order by r.bal desc, r.name), '[]'::jsonb)
    from r, d
$$;

-- What a chama may borrow: its savings with Umova Finance (through its verified link), the limit, fees, instalment, discipline, other loans.
create or replace function public._chama_credit(p_chama uuid, p_amount numeric, p_months int) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare pol chama_loan_policy%rowtype; pr loan_products%rowtype; v_member text; v_cap jsonb; v_dep numeric := 0; v_avail numeric := 0; v_max numeric := 0;
  v_name text; v_blockers text[] := '{}'; v_fee numeric := 0; v_tx numeric := 0; v_inst numeric; v_umova_owed numeric := 0; v_own jsonb; v_disc jsonb;
begin
  select * into pol from chama_loan_policy where id = 1;
  select * into pr from loan_products where loan_type = 'Chama Project Loan' and is_active;
  select name into v_name from chamas where id = p_chama;
  select finance_member_no into v_member from umova_finance_link where chama_id = p_chama and status = 'active' and finance_member_no is not null limit 1;
  if v_member is null then v_blockers := v_blockers || 'The chama is not connected to Umova Finance';
  else
    v_cap := guarantor_capacity(v_member, null); v_dep := coalesce((v_cap->>'deposits')::numeric, 0); v_avail := coalesce((v_cap->>'available')::numeric, 0);
    if v_dep <= 0 then v_blockers := v_blockers || 'No loan: the chama has no savings with Umova Finance'; end if;
    if coalesce((v_cap->>'in_arrears')::boolean, false) then v_blockers := v_blockers || 'The chama is in arrears on an Umova loan'; end if;
  end if;
  v_max := round(v_dep * pol.savings_multiple, 2);
  select coalesce(sum(la.outstanding_balance), 0) into v_umova_owed from loan_account la join loan_application o on o.id = la.application_id
   where o.loan_type = 'Chama Project Loan' and la.status not in ('completed','closed','refinanced')
     and upper(regexp_replace(trim(o.chama_name), '\s+', ' ', 'g')) = upper(regexp_replace(trim(v_name), '\s+', ' ', 'g'));
  v_disc := _chama_discipline(p_chama);
  select jsonb_build_object('loans_given', count(*) filter (where coalesce(disbursed,false)), 'owed_to_chama', coalesce(sum(balance) filter (where status = 'active' and coalesce(disbursed,false)), 0),
         'defaulted', coalesce(sum(balance) filter (where status = 'defaulted'), 0)) into v_own from chama_loans where chama_id = p_chama;
  if p_amount is not null and p_amount > 0 then
    v_fee := round(p_amount * pol.admin_fee_pct / 100, 2); v_tx := _tx_charge(p_amount); v_inst := _instalment(p_amount, pol.rate_per_month, p_months);
    if p_amount > v_max then v_blockers := v_blockers || format('The most this chama can borrow is %s (%sx its Umova savings)', v_max, pol.savings_multiple); end if;
    if p_amount + v_umova_owed > v_max and v_max > 0 and p_amount <= v_max then v_blockers := v_blockers || format('With %s already owed, the room left is %s', v_umova_owed, greatest(v_max - v_umova_owed, 0)); end if;
  end if;
  return jsonb_build_object('chama', v_name, 'finance_member_no', v_member, 'umova_savings', v_dep, 'umova_savings_free', v_avail,
    'savings_multiple', pol.savings_multiple, 'max_loan', v_max, 'umova_owed', v_umova_owed, 'room', greatest(v_max - v_umova_owed, 0),
    'rate_per_month', pol.rate_per_month, 'admin_fee_pct', pol.admin_fee_pct, 'product_max_months', pr.max_duration, 'product_cap', pr.max_amount,
    'amount', p_amount, 'months', p_months, 'admin_fee', v_fee, 'transaction_charge', v_tx,
    'net_disbursement', case when p_amount > 0 then p_amount - v_fee - v_tx end, 'instalment', v_inst,
    'total_repayable', case when v_inst is not null then round(v_inst * p_months, 2) end,
    'cover_required', case when p_amount > 0 then round(p_amount * pol.cover_pct / 100, 2) end,
    'discipline', v_disc, 'chama_own_loans', v_own, 'blockers', to_jsonb(v_blockers),
    'warnings', to_jsonb(array_remove(array[ case when coalesce((v_disc->>'available')::boolean, false) = false then 'Savings discipline cannot be worked out: no monthly savings amounts are set' end,
        case when coalesce((v_disc->>'risky')::boolean, false) then 'Savings discipline is below the minimum: risky' end,
        case when v_disc->>'trend' = 'decreasing' then 'Savings are trending down' end,
        case when p_amount > pr.max_amount then format('Above the product cap of %s: raise the product limit or approval will refuse it', pr.max_amount) end ], null)));
end $$;

-- ---------- staff view ----------
create or replace function public.chama_assessment(p_chama uuid, p_amount numeric default null, p_months int default 3) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c jsonb;
begin
  if not (is_loan_staff() or is_finance_staff_role()) then raise exception 'Only loan staff can do this'; end if;
  c := _chama_credit(p_chama, p_amount, p_months);
  return c || jsonb_build_object('shares', case when (c->>'instalment') is not null then _chama_shares(p_chama, (c->>'instalment')::numeric) else '[]'::jsonb end);
end $$;

-- ---------- chama official: set what each member should pay each month ----------
create or replace function public.chama_set_member_due(p_member uuid, p_amount numeric) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare k record; v_role text;
begin
  select * into k from _chama_claims();
  if auth.uid() is null or k.o_chama is null or k.o_member is null then raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select role into v_role from chama_members where id = k.o_member and chama_id = k.o_chama and coalesce(status,'active') = 'active';
  if v_role is null or lower(v_role) not in ('admin','chairperson','treasurer','secretary') then raise exception 'Only a chama official can do that.' using errcode = '42501'; end if;
  if p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  update chama_members set monthly_savings_due = nullif(p_amount, 0) where id = p_member and chama_id = k.o_chama;
  if not found then raise exception 'That member is not in this chama' using errcode = '22023'; end if;
end $$;

-- ---------- chama official: preview (what the form shows as the amount is typed) ----------
create or replace function public.fin_chama_project_preview(p_amount numeric, p_months int) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record; j jsonb;
begin
  select * into c from _fin_chama_caller();
  j := _chama_credit(c.o_chama, p_amount, p_months);
  return j || jsonb_build_object('shares', case when (j->>'instalment') is not null then _chama_shares(c.o_chama, (j->>'instalment')::numeric) else '[]'::jsonb end);
end $$;

-- ---------- chama official: apply ----------
-- p_securities: [{"kind":"savings_pledge|chama_asset|member_asset|third_party","description":"..","owner_name":"..","value":123,"agreement_ref":".."}]
create or replace function public.fin_chama_apply_project(p_amount numeric, p_months integer, p_purpose text, p_securities jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; pol chama_loan_policy%rowtype; pr loan_products%rowtype; j jsonb; v_id uuid; v_app text; v_name text; v_purpose text := btrim(coalesce(p_purpose,''));
  s jsonb; v_cover numeric := 0; v_pledge numeric := 0; v_inst numeric; v_k text; v_claims record;
begin
  select * into c from _fin_chama_caller();
  select * into pol from chama_loan_policy where id = 1;
  select * into pr from loan_products where loan_type = 'Chama Project Loan' and is_active;
  if not found then raise exception 'That product is not available right now' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if p_months is null or p_months < 1 or p_months > pr.max_duration then raise exception 'Repayment must be between 1 and % months', pr.max_duration using errcode = '22023'; end if;
  if char_length(v_purpose) < 5 or char_length(v_purpose) > 300 then raise exception 'Say what the money is for (5 to 300 letters)' using errcode = '22023'; end if;
  if p_securities is null or jsonb_typeof(p_securities) <> 'array' or jsonb_array_length(p_securities) > 20 then raise exception 'Add the security for this loan' using errcode = '22023'; end if;

  perform pg_advisory_xact_lock(hashtext('erp-apply-chama:' || c.o_chama::text));
  if _fin_chama_open(c.o_chama) then raise exception 'Your chama already has an open application. Wait for Umova to decide it.' using errcode = 'P0409'; end if;
  j := _chama_credit(c.o_chama, p_amount, p_months);
  if jsonb_array_length(j->'blockers') > 0 then raise exception '%', j->'blockers'->>0 using errcode = '22023'; end if;

  for s in select * from jsonb_array_elements(p_securities) loop
    v_k := s->>'kind';
    if v_k not in ('savings_pledge','chama_asset','member_asset','third_party') then raise exception 'Unknown security type' using errcode = '22023'; end if;
    if coalesce(btrim(s->>'description'),'') = '' or coalesce((s->>'value')::numeric, 0) <= 0 then raise exception 'Each security needs a description and a value' using errcode = '22023'; end if;
    if v_k in ('chama_asset','member_asset') and coalesce(btrim(s->>'agreement_ref'),'') = '' then
      raise exception 'An asset needs the joint-control agreement reference' using errcode = '22023'; end if;
    if v_k = 'third_party' and coalesce(btrim(s->>'owner_name'),'') = '' then raise exception 'Name the third party' using errcode = '22023'; end if;
    v_cover := v_cover + (s->>'value')::numeric;
    if v_k = 'savings_pledge' then v_pledge := v_pledge + (s->>'value')::numeric; end if;
  end loop;
  if v_pledge > (j->>'umova_savings_free')::numeric then raise exception 'The savings pledge is more than the chama''s free savings with Umova (%)', j->>'umova_savings_free' using errcode = '22023'; end if;
  if v_cover < (j->>'cover_required')::numeric then raise exception 'Security covers % but % is needed', v_cover, j->>'cover_required' using errcode = '22023'; end if;

  select name into v_name from members where member_no = c.o_member;
  perform pg_advisory_xact_lock(hashtext('app-id'));
  select 'APP' || extract(year from now())::int || lpad((coalesce(max(substr(application_id, 8)::int), 0) + 1)::text, 5, '0')
    into v_app from loan_application where application_id ~ ('^APP' || extract(year from now())::int || '[0-9]+$');
  v_inst := (j->>'instalment')::numeric;
  select * into v_claims from _chama_claims();
  insert into loan_application (member_no, name, loan_type, chama_name, amount, amount_requested, duration, months, interest_rate, purpose,
      status, approved, workflow_status, application_id, arrears_days, channel, applied_via, applied_chama_id, applied_by, security_type,
      monthly_installment, total_repayable, total_interest, admin_fee, transaction_charge, net_disbursement, discipline_pct, discipline_trend, umova_savings, description)
  values (c.o_member, v_name, 'Chama Project Loan', c.o_name, p_amount, p_amount, p_months, p_months, pol.rate_per_month, v_purpose,
      'pending', 'pending', 'pending', v_app, 0, 'erp', 'erp', c.o_chama,
      jsonb_build_object('source','chama','chama_id',c.o_chama,'chama_member_id',v_claims.o_member,'chama_user_id',v_claims.o_user,'member_no',c.o_member,'at',now()),
      'Chama securities', v_inst, (j->>'total_repayable')::numeric, (j->>'total_repayable')::numeric - p_amount, (j->>'admin_fee')::numeric, (j->>'transaction_charge')::numeric,
      (j->>'net_disbursement')::numeric, (j->'discipline'->>'average_pct')::numeric, j->'discipline'->>'trend', (j->>'umova_savings')::numeric,
      'Chama project loan applied from Chama by a chama official')
  returning id into v_id;
  insert into loan_securities (application_id, kind, description, owner_name, value, agreement_ref)
    select v_id, e->>'kind', btrim(e->>'description'), nullif(btrim(e->>'owner_name'),''), (e->>'value')::numeric, nullif(btrim(e->>'agreement_ref'),'')
      from jsonb_array_elements(p_securities) e;
  insert into loan_application_shares (application_id, chama_member_id, member_name, savings_balance, share_pct, monthly_amount)
    select v_id, (e->>'member_id')::uuid, e->>'name', (e->>'savings_balance')::numeric, (e->>'share_pct')::numeric, (e->>'monthly_amount')::numeric
      from jsonb_array_elements(_chama_shares(c.o_chama, v_inst)) e;
  perform check_product_limits(v_id, p_amount);
  return jsonb_build_object('id', v_id, 'application_id', v_app, 'status', 'pending');
end $$;

-- the earlier simple chama form is replaced by the project loan form: refuse it so no loan bypasses the credit checks
create or replace function public.fin_chama_apply_loan(p_amount numeric, p_months integer, p_purpose text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin raise exception 'Use the chama project loan form'; end $$;

-- staff: the saved snapshot of a chama application (security, member shares) for the assessment screen
create or replace function public.application_chama_detail(p_application uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (is_loan_staff() or is_finance_staff_role()) then raise exception 'Only loan staff can do this'; end if;
  return jsonb_build_object(
    'securities', coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at) from loan_securities s where s.application_id = p_application), '[]'::jsonb),
    'shares', coalesce((select jsonb_agg(to_jsonb(h) order by h.savings_balance desc) from loan_application_shares h where h.application_id = p_application), '[]'::jsonb));
end $$;

-- staff: tick a security as verified (papers seen). Approver roles or loan staff.
create or replace function public.verify_loan_security(p_security uuid, p_verified boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (is_loan_staff() or is_finance_approver_role()) then raise exception 'Only loan staff can do this'; end if;
  update loan_securities set verified = p_verified, verified_by = case when p_verified then auth.uid() end, verified_at = case when p_verified then now() end where id = p_security;
  if not found then raise exception 'Security not found'; end if;
end $$;


-- Disbursement gate for chama project loans (runs when the loan account is created).
-- security_type 'Chama securities' makes the older guarantor-cover rule step aside (phase 63);
-- this rule replaces it: verified securities must cover the loan, and the savings pledge is reserved
-- as the chama's own deposit so it cannot be withdrawn while the loan is open.
create or replace function public.on_chama_loan_disbursed() returns trigger
language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; pol chama_loan_policy%rowtype; v_ver numeric; v_pledge numeric; v_avail numeric;
begin
  select * into a from loan_application where id = new.application_id;
  if not found or a.loan_type <> 'Chama Project Loan' or a.security_type is distinct from 'Chama securities' then return null; end if;
  select * into pol from chama_loan_policy limit 1;
  select coalesce(sum(value),0), coalesce(sum(value) filter (where kind='savings_pledge'),0) into v_ver, v_pledge
    from loan_securities where application_id = a.id and verified;
  if v_ver < a.amount * pol.cover_pct / 100 then
    raise exception 'Verified security covers % but % is needed. Verify the securities first.', v_ver, a.amount * pol.cover_pct / 100 using errcode = '22023'; end if;
  if v_pledge > 0 then
    perform pg_advisory_xact_lock(hashtext('guarantor:' || new.member_no));
    v_avail := (guarantor_capacity(new.member_no)->>'available')::numeric;
    if v_pledge > v_avail then raise exception 'The pledged savings (%) are more than the free savings with Umova (%)', v_pledge, v_avail using errcode = '22023'; end if;
    insert into loan_guarantees (application_id, borrower_no, guarantor_no, amount) values (a.id, new.member_no, new.member_no, v_pledge);
  end if;
  return null;
end $$;
drop trigger if exists trg_chama_loan_disbursed on public.loan_account;
create trigger trg_chama_loan_disbursed after insert on public.loan_account for each row execute function public.on_chama_loan_disbursed();
revoke all on function public.on_chama_loan_disbursed() from public, anon, authenticated;

revoke all on function public._tx_charge(numeric), public._instalment(numeric,numeric,int), public._chama_discipline(uuid), public._chama_shares(uuid,numeric), public._chama_credit(uuid,numeric,int) from public, anon, authenticated;
revoke all on function public.chama_assessment(uuid,numeric,int), public.chama_set_member_due(uuid,numeric), public.fin_chama_project_preview(numeric,int),
  public.fin_chama_apply_project(numeric,integer,text,jsonb), public.fin_chama_apply_loan(numeric,integer,text), public.application_chama_detail(uuid), public.verify_loan_security(uuid,boolean) from public, anon;
grant execute on function public.chama_assessment(uuid,numeric,int), public.chama_set_member_due(uuid,numeric), public.fin_chama_project_preview(numeric,int),
  public.fin_chama_apply_project(numeric,integer,text,jsonb), public.fin_chama_apply_loan(numeric,integer,text), public.application_chama_detail(uuid), public.verify_loan_security(uuid,boolean) to authenticated;
