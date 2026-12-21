-- Stage 5 (ERP part 2): COGS, expenses, purchases, stock age and condition, inventory pledges, business links.
-- Requires phase60-67 and the ERP tables lb_sales, lb_inventory, lb_stock_movements, lb_expenses, lb_businesses. Safe to re-run.
create table if not exists public.loan_business_links (
  member_no text not null references public.members(member_no), business_id uuid not null,
  linked_by uuid default auth.uid(), created_at timestamptz not null default now(), primary key (member_no, business_id));
-- Tells the system which ERP movement types are sales and which are purchases. Staff fill this in once.
create table if not exists public.loan_erp_movement_map (movement_type text primary key, role text not null check (role in ('sale','purchase')));
create table if not exists public.loan_inventory_pledges (
  id uuid primary key default gen_random_uuid(), business_id uuid not null,
  application_id uuid not null references public.loan_application(id), amount numeric(14,2) not null,
  status text not null default 'active' check (status in ('active','released')), created_at timestamptz not null default now(), released_at timestamptz);
do $$ declare t text; begin
  foreach t in array array['loan_business_links','loan_erp_movement_map','loan_inventory_pledges'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t||'_r', t);
    execute format('create policy %I on public.%I for select to authenticated using (is_loan_staff())', t||'_r', t);
    execute format('drop trigger if exists trg_staff_only on public.%I', t);
    execute format('create trigger trg_staff_only before insert or update or delete on public.%I for each row execute function public.require_loan_staff()', t);
  end loop; end $$;

create or replace function public.list_erp_businesses() returns table (id uuid, name text, registration_no text)
language plpgsql security definer set search_path = public as $$
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  return query select b.id, b.name, b.registration_no from lb_businesses b order by b.name;
end $$;
create or replace function public.link_business(p_member text, p_business uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  if not exists (select 1 from lb_businesses where id = p_business) then raise exception 'Business not found in the ERP'; end if;
  insert into loan_business_links (member_no, business_id) values (p_member, p_business) on conflict do nothing;
end $$;

create or replace function public.erp_snapshot(p_business uuid, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_sales numeric; v_n int; v_cogs numeric; v_purch numeric; v_opex numeric; v_stock numeric; v_elig numeric;
  v_age int := setting('inventory_max_age_days'); v_months numeric := greatest((p_to - p_from + 1) / 30.4375, 0.1);
  v_seen text; v_acc numeric; v_cash numeric; v_ages jsonb; v_status jsonb; v_pledged numeric;
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  if not exists (select 1 from loan_erp_movement_map where role = 'sale') or not exists (select 1 from loan_erp_movement_map where role = 'purchase') then
    select string_agg(distinct movement_type::text, ', ') into v_seen from lb_stock_movements where business_id = p_business;
    raise exception 'Map stock movement types to sale and purchase in loan_erp_movement_map first. Types in this business: %', coalesce(v_seen, 'none');
  end if;
  select coalesce(sum(total_amount), 0), count(*) into v_sales, v_n from lb_sales
   where business_id = p_business and completed_at is not null and status::text not in ('VOIDED','DRAFT','CANCELLED','REFUNDED')
     and completed_at::date between p_from and p_to;
  select coalesce(sum(abs(coalesce(nullif(m.total_cost, 0), m.quantity * m.unit_cost))) filter (where r.role = 'sale'), 0),
         coalesce(sum(abs(coalesce(nullif(m.total_cost, 0), m.quantity * m.unit_cost))) filter (where r.role = 'purchase'), 0)
    into v_cogs, v_purch from lb_stock_movements m join loan_erp_movement_map r on r.movement_type = m.movement_type::text
   where m.business_id = p_business and m.created_at::date between p_from and p_to;
  select coalesce(sum(amount), 0) into v_opex from lb_expenses
   where business_id = p_business and expense_date between p_from and p_to and status::text not in ('VOIDED','CANCELLED','REJECTED','DRAFT');
  with i as (select greatest(quantity - reserved_quantity, 0) * average_cost as v, stock_status::text as st, last_movement_at as lm
               from lb_inventory where business_id = p_business)
  select coalesce(sum(v), 0), coalesce(sum(v) filter (where st = 'NORMAL' and lm >= now() - make_interval(days => v_age)), 0),
    jsonb_build_object('0-30', round(coalesce(sum(v) filter (where lm >= now() - interval '30 days'), 0), 2),
      '31-90', round(coalesce(sum(v) filter (where lm < now() - interval '30 days' and lm >= now() - interval '90 days'), 0), 2),
      '91-180', round(coalesce(sum(v) filter (where lm < now() - interval '90 days' and lm >= now() - interval '180 days'), 0), 2),
      'over 180 or never moved', round(coalesce(sum(v) filter (where lm is null or lm < now() - interval '180 days'), 0), 2)),
    coalesce((select jsonb_object_agg(st, round(s, 2)) from (select st, sum(v) s from i group by st) q), '{}')
   into v_stock, v_elig, v_ages, v_status from i;
  select coalesce(sum(amount), 0) into v_pledged from loan_inventory_pledges where business_id = p_business and status = 'active';
  v_acc := v_sales - v_cogs - v_opex;       -- accrual view: gross profit less expenses
  v_cash := v_sales - v_purch - v_opex;     -- cash view: stock bought is cash spent
  return jsonb_build_object('sales', round(v_sales, 2), 'sales_count', v_n, 'cogs', round(v_cogs, 2), 'gross_profit', round(v_sales - v_cogs, 2),
    'purchases', round(v_purch, 2), 'opex', round(v_opex, 2), 'net_accrual', round(v_acc, 2), 'net_cash', round(v_cash, 2), 'months', round(v_months, 2),
    'suggested_monthly_net', round(greatest(least(v_acc, v_cash), 0) / v_months, 2),
    'stock_value', round(v_stock, 2), 'eligible_stock', round(v_elig, 2), 'ineligible_stock', round(v_stock - v_elig, 2), 'max_age_days', v_age,
    'stock_by_age', v_ages, 'stock_by_status', v_status, 'pledged', round(v_pledged, 2),
    'stock_turnover_per_year', case when v_stock > 0 then round(v_cogs / v_months * 12 / v_stock, 2) end,
    'not_available', jsonb_build_array('opening and closing stock at the period dates (only current stock is read)'));
end $$;

create or replace function public.save_assessment(p_application uuid, p_source text, p_from date, p_to date, p_business uuid,
  p_net_cashflow numeric, p_external_debt numeric, p_snapshot jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; pr loan_products%rowtype; v_debt numeric; v_max numeric; v_aff numeric; v_inv numeric;
  v_ceil numeric; v_n int; v_r numeric; v_snap jsonb := coalesce(p_snapshot, '{}'); v_id uuid; v_ratio numeric := setting('inventory_lending_ratio'); v_other numeric;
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
    if not exists (select 1 from loan_business_links where member_no = a.member_no and business_id = p_business)
      then raise exception 'This business is not linked to member %', a.member_no; end if;
    if v_ratio is null then raise exception 'Set inventory_lending_ratio in loan_settings first'; end if;
    v_snap := erp_snapshot(p_business, p_from, p_to) || v_snap;
    select coalesce(sum(p.amount), 0) into v_other from loan_inventory_pledges p
      left join loan_application o on o.id = p.application_id
     where p.business_id = p_business and p.status = 'active' and p.application_id <> a.id and o.loan_id is distinct from a.refinances_loan_id;
    v_inv := greatest(round((v_snap->>'eligible_stock')::numeric * v_ratio - v_other, 2), 0);
    v_snap := v_snap || jsonb_build_object('other_pledges', v_other);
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

-- Inventory is pledged for the loan amount when a working capital loan is disbursed, and freed when it closes.
create or replace function public.pledge_inventory() returns trigger language plpgsql security definer set search_path = public as $$
declare v_b uuid;
begin
  select business_id into v_b from loan_assessments where application_id = new.application_id and status = 'verified' and source = 'erp'
   order by created_at desc limit 1;
  if v_b is not null then insert into loan_inventory_pledges (business_id, application_id, amount) values (v_b, new.application_id, new.principal); end if;
  return new;
end $$;
drop trigger if exists trg_pledge_inventory on public.loan_account;
create trigger trg_pledge_inventory after insert on public.loan_account for each row when (new.loan_type = 'Business Working Capital') execute function public.pledge_inventory();
create or replace function public.release_pledges() returns trigger language plpgsql security definer set search_path = public as $$
begin update loan_inventory_pledges set status = 'released', released_at = now() where application_id = new.application_id and status = 'active'; return new; end $$;
drop trigger if exists trg_release_pledges on public.loan_account;
create trigger trg_release_pledges after update of status on public.loan_account for each row when (new.status in ('completed','closed','refinanced')) execute function public.release_pledges();

revoke all on function public.list_erp_businesses(), public.link_business(text, uuid), public.erp_snapshot(uuid, date, date),
  public.save_assessment(uuid, text, date, date, uuid, numeric, numeric, jsonb) from public, anon;
grant execute on function public.list_erp_businesses(), public.link_business(text, uuid), public.erp_snapshot(uuid, date, date),
  public.save_assessment(uuid, text, date, date, uuid, numeric, numeric, jsonb) to authenticated;
