-- Phase 76: loan capacity from POS stock and cashflow. Needs phases 69 and 75. Back up first.
begin;
create table if not exists public.erp_loan_snapshots (
  application_id text primary key, member_no text not null, tenant_id uuid not null,
  snapshot jsonb not null, created_at timestamptz not null default now());
alter table public.erp_loan_snapshots enable row level security;
drop policy if exists els_staff on public.erp_loan_snapshots;
create policy els_staff on public.erp_loan_snapshots for select to authenticated
  using (public.is_loan_staff() or public.is_finance_staff_role());
revoke insert, update, delete on public.erp_loan_snapshots from anon, authenticated;

create or replace function public.fin_erp_assessment(p_months int default 3)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; m jsonb; o jsonb; w record; stock numeric; savings numeric; arrears int; repaid int;
  net numeric; factor numeric; change numeric; trend text; rate numeric; n int;
  instal numeric; by_cash numeric; by_stock numeric; offer numeric; first_sale timestamptz;
begin
  select * into c from _fin_caller();
  select to_jsonb(x) into m from members x where x.member_no = c.o_member;
  select to_jsonb(x) into o from public.fin_apply_options() x limit 1;
  if jsonb_typeof(o) = 'array' then o := o->0; end if;

  -- last 90 days against the 90 days before
  with s as (
    select id, total_amount, created_at >= now() - interval '90 days' as recent from lb_sales
     where tenant_id = c.o_tenant and status::text in ('COMPLETED','PARTIALLY_REFUNDED')
       and created_at >= now() - interval '180 days'),
  k as (select s.recent, sum(i.cost_price * i.quantity) as cogs from s join lb_sale_items i on i.sale_id = s.id group by 1),
  e as (select expense_date >= current_date - 90 as recent, sum(amount) as ex from lb_expenses
     where tenant_id = c.o_tenant and status::text = 'PAID' and expense_date >= current_date - 180 group by 1)
  select coalesce((select sum(total_amount) from s where recent),0) as rev,
         coalesce((select sum(total_amount) from s where not recent),0) as prev_rev,
         coalesce((select cogs from k where recent),0) as cogs,
         coalesce((select cogs from k where not recent),0) as prev_cogs,
         coalesce((select ex from e where recent),0) as exp,
         coalesce((select ex from e where not recent),0) as prev_exp
    into w;
  select min(created_at) into first_sale from lb_sales where tenant_id = c.o_tenant;
  select coalesce(sum(greatest(quantity,0) * coalesce(average_cost,0)),0) into stock from lb_inventory where tenant_id = c.o_tenant;
  select coalesce(sum(case when credit_account_id::text = '1018' then amount
                           when debit_account_id::text = '1018' then -amount else 0 end),0)
    into savings from general_ledger where member_no = c.o_member;
  select count(*) filter (where status in ('completed','closed')),
         coalesce(max(case when status not in ('completed','closed','refinanced')
                           then (to_jsonb(la)->>'arrears_days')::int end),0)
    into repaid, arrears from loan_account la where member_no = c.o_member;

  net := (w.rev - w.cogs - w.exp) / 3;   -- monthly average
  if first_sale is null or first_sale > now() - interval '90 days' or w.prev_cogs <= 0 then
    trend := 'not enough history'; factor := 0;
  else
    change := round((w.cogs - w.prev_cogs) / w.prev_cogs * 100, 1);
    if change > 10 then trend := 'increasing'; factor := 1;
    elsif change < -10 then trend := 'decreasing'; factor := 0.7;
    else trend := 'steady'; factor := 0.9; end if;
  end if;

  n := greatest(1, least(coalesce(p_months,3), coalesce((o->>'max_months')::int, 1)));
  rate := coalesce((o->>'rate_per_month')::numeric, 0) / 100;
  -- POLICY: 40% of monthly net goes to instalments (flat interest); plus a cap of 50% of stock and all savings
  instal := greatest(net,0) * 0.4;
  by_cash := instal * n / (1 + rate * n) * factor;
  by_stock := stock * 0.5 + greatest(savings,0);
  offer := floor(greatest(0, least(by_cash, by_stock,
             coalesce((o->>'max_amount')::numeric,0), coalesce((o->>'room')::numeric,0))) / 100) * 100;
  if arrears > 0 or offer < coalesce((o->>'min_amount')::numeric,0) then offer := 0; end if;

  return jsonb_build_object(
    'applicant', jsonb_build_object('member_no', c.o_member, 'name', m->>'name',
       'phone', coalesce(m->>'phone', m->>'phone_number')),
    'product', o, 'months', n, 'offer', offer, 'stock_value', round(stock), 'savings', round(savings),
    'stock_days', case when w.cogs > 0 then round(stock / (w.cogs/90)) end,
    'revenue', round(w.rev), 'cogs', round(w.cogs), 'expenses', round(w.exp),
    'prev_revenue', round(w.prev_rev), 'prev_cogs', round(w.prev_cogs), 'prev_expenses', round(w.prev_exp),
    'monthly_net', round(net), 'trend', trend, 'change_pct', change,
    'affordable_instalment', round(instal), 'by_cash', round(by_cash), 'by_stock', round(by_stock),
    'loans_repaid', repaid, 'arrears_days', arrears);
end $$;

create or replace function public.fin_apply_assessed(p_amount numeric, p_months int, p_purpose text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; a jsonb; r jsonb;
begin
  select * into c from _fin_caller();
  a := public.fin_erp_assessment(p_months);
  if p_amount is null or p_amount <= 0 or p_amount > (a->>'offer')::numeric or p_months <> (a->>'months')::int then
    raise exception 'That amount or period is above what your records support' using errcode = '22023'; end if;
  select to_jsonb(public.fin_apply_loan(p_loan_type := a->'product'->>'loan_type', p_amount := p_amount,
         p_months := p_months, p_purpose := p_purpose)) into r;
  insert into erp_loan_snapshots values (r->>'application_id', c.o_member, c.o_tenant, a, now());
  return r;
end $$;
revoke all on function public.fin_erp_assessment(int), public.fin_apply_assessed(numeric,int,text) from public, anon;
grant execute on function public.fin_erp_assessment(int), public.fin_apply_assessed(numeric,int,text) to authenticated;
commit;
