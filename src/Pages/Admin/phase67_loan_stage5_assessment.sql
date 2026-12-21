-- Stage 5 (part): assessments, 40% retained-cashflow rule, inventory limit. Requires phase60-66.
-- Reads the Business ERP tables lb_sales and lb_inventory in the same database. Safe to re-run.
create table if not exists public.loan_settings (key text primary key, value numeric);
insert into public.loan_settings values ('cashflow_share', 0.60), ('inventory_max_age_days', 90), ('inventory_lending_ratio', null)
  on conflict (key) do nothing;   -- the ratio is deliberately empty: set it before assessing working capital loans
alter table public.loan_settings enable row level security;
drop policy if exists ls_read on public.loan_settings;
create policy ls_read on public.loan_settings for select to authenticated using (is_loan_staff());

create table if not exists public.loan_assessments (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_application(id),
  source text not null check (source in ('erp','payslip','manual')),
  period_from date not null, period_to date not null,
  business_id uuid,
  net_cashflow numeric(14,2) not null check (net_cashflow >= 0),     -- as verified by the officer
  existing_debt numeric(14,2) not null default 0,                   -- finance-company loans plus declared external debt
  max_instalment numeric(14,2) not null,
  affordability_ceiling numeric(14,2) not null,
  inventory_limit numeric(14,2),
  loan_ceiling numeric(14,2) not null,
  snapshot jsonb not null default '{}',                              -- ERP figures and payslip details as they were
  status text not null default 'pending' check (status in ('pending','verified','rejected')),
  prepared_by uuid default auth.uid(), verified_by uuid, verified_at timestamptz, note text,
  created_at timestamptz not null default now()
);
alter table public.loan_assessments enable row level security;
drop policy if exists la_read on public.loan_assessments;
create policy la_read on public.loan_assessments for select to authenticated using (is_loan_staff());
drop trigger if exists trg_staff_only on public.loan_assessments;
create trigger trg_staff_only before insert or update on public.loan_assessments for each row execute function public.require_loan_staff();

create or replace function public.setting(p_key text) returns numeric language sql stable security definer set search_path = public as $$
  select value from loan_settings where key = p_key $$;

create or replace function public.erp_snapshot(p_business uuid, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_sales numeric; v_n int; v_tot numeric; v_elig numeric; v_stale numeric; v_age int := setting('inventory_max_age_days');
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  select coalesce(sum(total_amount), 0), count(*) into v_sales, v_n from lb_sales
   where business_id = p_business and completed_at is not null and status::text <> 'VOIDED'
     and completed_at::date between p_from and p_to;
  select coalesce(sum(greatest(quantity - reserved_quantity, 0) * average_cost), 0),
         coalesce(sum(greatest(quantity - reserved_quantity, 0) * average_cost) filter
           (where stock_status::text = 'NORMAL' and last_movement_at >= now() - make_interval(days => v_age)), 0)
    into v_tot, v_elig from lb_inventory where business_id = p_business;
  v_stale := v_tot - v_elig;
  return jsonb_build_object('sales', round(v_sales, 2), 'sales_count', v_n, 'stock_value', round(v_tot, 2),
    'eligible_stock', round(v_elig, 2), 'ineligible_stock', round(v_stale, 2), 'max_age_days', v_age,
    'not_available', jsonb_build_array('cost of goods sold', 'operating expenses', 'purchases', 'stock movement history'));
end $$;

-- instalment and loan size for a product's monthly rate, reducing balance
create or replace function public.pmt(p_amount numeric, p_rate numeric, p_n int) returns numeric language sql immutable as $$
  select case when p_rate = 0 then p_amount / p_n else p_amount * p_rate / (1 - power(1 + p_rate, -p_n)) end $$;
create or replace function public.pv(p_pmt numeric, p_rate numeric, p_n int) returns numeric language sql immutable as $$
  select case when p_rate = 0 then p_pmt * p_n else p_pmt * (1 - power(1 + p_rate, -p_n)) / p_rate end $$;

create or replace function public.save_assessment(p_application uuid, p_source text, p_from date, p_to date, p_business uuid,
  p_net_cashflow numeric, p_external_debt numeric, p_snapshot jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; pr loan_products%rowtype; v_debt numeric; v_max numeric; v_aff numeric; v_inv numeric;
  v_ceil numeric; v_n int; v_r numeric; v_snap jsonb := coalesce(p_snapshot, '{}'); v_id uuid; v_ratio numeric := setting('inventory_lending_ratio');
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  select * into a from loan_application where id = p_application;
  if not found then raise exception 'Application not found'; end if;
  select * into pr from loan_products where loan_type = a.loan_type;
  if p_to < p_from or p_to > current_date then raise exception 'Check the reporting period'; end if;
  if p_net_cashflow is null or p_net_cashflow < 0 then raise exception 'Enter the verified net cashflow'; end if;
  v_n := coalesce(a.duration, a.months)::int; v_r := coalesce(pr.interest_rate, a.interest_rate, 0) / 100.0;
  select coalesce(sum(monthly_installment), 0) into v_debt from loan_account
   where member_no = a.member_no and status = 'active' and loan_id is distinct from a.refinances_loan_id;
  v_debt := v_debt + coalesce(p_external_debt, 0);
  v_max := greatest(round(setting('cashflow_share') * p_net_cashflow - v_debt, 2), 0);
  v_aff := round(pv(v_max, v_r, v_n), 2);
  v_ceil := least(v_aff, coalesce(pr.max_amount, v_aff));
  if p_source = 'erp' then
    if p_business is null then raise exception 'Choose the business'; end if;
    if v_ratio is null then raise exception 'Set inventory_lending_ratio in loan_settings first'; end if;
    v_snap := erp_snapshot(p_business, p_from, p_to) || v_snap;
    v_inv := round((v_snap->>'eligible_stock')::numeric * v_ratio, 2);
    v_ceil := least(v_ceil, v_inv);
  end if;
  insert into loan_assessments (application_id, source, period_from, period_to, business_id, net_cashflow, existing_debt,
      max_instalment, affordability_ceiling, inventory_limit, loan_ceiling, snapshot)
  values (p_application, p_source, p_from, p_to, p_business, p_net_cashflow, v_debt, v_max, v_aff, v_inv, round(v_ceil, 2), v_snap)
  returning id into v_id;
  insert into loan_audit_logs (application_id, action, detail)
  values (p_application, 'assessment_saved', jsonb_build_object('id', v_id, 'source', p_source, 'ceiling', round(v_ceil, 2)));
  return v_id;
end $$;

create or replace function public.verify_assessment(p_id uuid, p_accept boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  update loan_assessments set status = case when p_accept then 'verified' else 'rejected' end,
    verified_by = auth.uid(), verified_at = now(), note = p_note where id = p_id and status = 'pending';
  if not found then raise exception 'Assessment is not pending'; end if;
end $$;

-- Working capital: a verified assessment must exist, the loan must fit its ceiling and keep 40% of cashflow free.
create or replace function public.check_affordability(p_application_id uuid, p_amount numeric)
returns void language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; s loan_assessments%rowtype; v_inst numeric;
begin
  select * into a from loan_application where id = p_application_id;
  if a.loan_type <> 'Business Working Capital' then return; end if;
  select * into s from loan_assessments where application_id = a.id and status = 'verified' order by created_at desc limit 1;
  if not found then raise exception 'A verified cashflow assessment is required'; end if;
  v_inst := pmt(p_amount, coalesce((select interest_rate from loan_products where loan_type = a.loan_type), 0) / 100.0, coalesce(a.duration, a.months)::int);
  if p_amount > s.loan_ceiling then raise exception 'Amount is above the assessed ceiling of %', s.loan_ceiling; end if;
  if v_inst > s.max_instalment then raise exception 'Instalment % is above the maximum of %', round(v_inst, 2), s.max_instalment; end if;
end $$;

create or replace function public.enforce_product_limits()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'loan_account' then
    perform check_product_limits(new.application_id, new.principal); perform check_affordability(new.application_id, new.principal);
  else perform check_product_limits(new.id, new.amount); perform check_affordability(new.id, new.amount); end if;
  return null;
end $$;

revoke all on function public.erp_snapshot(uuid, date, date), public.save_assessment(uuid, text, date, date, uuid, numeric, numeric, jsonb),
  public.verify_assessment(uuid, boolean, text), public.check_affordability(uuid, numeric), public.setting(text) from public, anon;
grant execute on function public.erp_snapshot(uuid, date, date), public.save_assessment(uuid, text, date, date, uuid, numeric, numeric, jsonb),
  public.verify_assessment(uuid, boolean, text) to authenticated;
