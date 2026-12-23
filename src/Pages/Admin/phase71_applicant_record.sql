-- Phase 71: Umova Finance staff can see the financial record of the business or chama behind an application.
-- Staff only (is_loan_staff). Read-only. Needs phases 60 to 68, the Finance gateway (umova_finance_link) and the Chama and My Business tables.
-- Safe to run twice. It changes no data and no existing function.

do $$
declare m text[] := '{}'; r text;
begin
  foreach r in array array['loan_application','loan_account','umova_finance_link','lb_businesses','chamas','chama_members','chama_ledger_entries','chama_loans','chama_loan_repayments'] loop
    if to_regclass('public.' || r) is null then m := m || ('table ' || r); end if;
  end loop;
  foreach r in array array['is_loan_staff()','erp_snapshot(uuid,date,date)'] loop
    if to_regprocedure('public.' || r) is null then m := m || ('function ' || r); end if;
  end loop;
  if not exists (select 1 from information_schema.columns where table_name = 'loan_application' and column_name = 'applied_chama_id') then m := m || 'column loan_application.applied_chama_id (run phase 70)'; end if;
  if array_length(m, 1) > 0 then raise exception 'Missing: %. Nothing was changed.', array_to_string(m, ', '); end if;
end $$;

-- Who is behind an application: a My Business tenant (with its ERP businesses) or a chama. Works for ERP and staff-entered applications.
create or replace function public.applicant_party(p_application uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a loan_application%rowtype; v_tenant uuid; v_chama uuid; v_via text; v_cname text; v_biz jsonb := '[]'::jsonb;
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  select * into a from loan_application where id = p_application;
  if not found then raise exception 'Application not found'; end if;
  v_tenant := a.applied_tenant_id; v_chama := a.applied_chama_id;
  if v_tenant is not null or v_chama is not null then v_via := 'applied_from_erp';
  else  -- staff-entered: use the verified Finance link for this member number
    select l.tenant_id, l.chama_id into v_tenant, v_chama from umova_finance_link l
     where l.finance_member_no = a.member_no and l.status = 'active' order by l.verified_at desc nulls last limit 1;
    if v_tenant is not null or v_chama is not null then v_via := 'verified_link'; end if;
  end if;
  if v_tenant is not null then
    select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name), '[]'::jsonb) into v_biz from lb_businesses b where b.tenant_id = v_tenant;
  end if;
  if v_chama is not null then select name into v_cname from chamas where id = v_chama; end if;
  return jsonb_build_object('kind', case when v_tenant is not null then 'business' when v_chama is not null then 'chama' else 'none' end,
    'via', v_via, 'tenant_id', v_tenant, 'businesses', v_biz, 'chama_id', v_chama, 'chama_name', v_cname,
    'member_no', a.member_no, 'applied_by', a.applied_by);
end $$;

-- A chama's money record for a period. Read straight from the Chama ledger and loans. Figures are what the chama itself has recorded.
create or replace function public.chama_snapshot(p_chama uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_name text; v_months numeric := greatest((p_to - p_from + 1) / 30.4375, 0.1);
  v_ledger jsonb; v_period jsonb; v_cm int; v_contributors int; v_active int; v_total int; v_umova jsonb;
  v_issued_n int; v_issued numeric; v_out numeric; v_def numeric; v_repaid numeric; v_late int;
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  select name into v_name from chamas where id = p_chama;
  if v_name is null then raise exception 'Chama not found'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Pick a valid period'; end if;
  select count(*) filter (where coalesce(status,'active') = 'active'), count(*) into v_active, v_total from chama_members where chama_id = p_chama;
  select coalesce(jsonb_object_agg(account_type, jsonb_build_object('in', cr, 'out', dr, 'net', cr - dr)), '{}'::jsonb) into v_ledger
    from (select account_type, round(coalesce(sum(amount) filter (where direction = 'credit'), 0), 2) cr, round(coalesce(sum(amount) filter (where direction = 'debit'), 0), 2) dr
            from chama_ledger_entries where chama_id = p_chama group by account_type) q;
  select coalesce(jsonb_object_agg(account_type, round(s, 2)), '{}'::jsonb) into v_period
    from (select account_type, sum(amount) s from chama_ledger_entries where chama_id = p_chama and direction = 'credit' and created_at::date between p_from and p_to group by account_type) q;
  select count(distinct date_trunc('month', created_at)), count(distinct member_id) into v_cm, v_contributors
    from chama_ledger_entries where chama_id = p_chama and direction = 'credit' and account_type in ('savings','shares') and created_at::date between p_from and p_to;
  select count(*), coalesce(sum(amount), 0), coalesce(sum(balance) filter (where status = 'active'), 0), coalesce(sum(balance) filter (where status = 'defaulted'), 0)
    into v_issued_n, v_issued, v_out, v_def from chama_loans where chama_id = p_chama and coalesce(disbursed, false);
  select coalesce(sum(amount), 0) into v_repaid from chama_loan_repayments where chama_id = p_chama and paid_on between p_from and p_to;
  -- the chama's earlier Umova Finance loans (matched by chama name, the same key the product limit uses)
  select jsonb_build_object('loans', count(*), 'owed', coalesce(sum(la.outstanding_balance) filter (where la.status not in ('completed','closed','refinanced')), 0),
         'worst_arrears_days', coalesce(max(la.arrears_days), 0), 'completed', count(*) filter (where la.status in ('completed','closed')))
    into v_umova from loan_account la join loan_application o on o.id = la.application_id
   where o.loan_type = 'Chama Project Loan' and upper(regexp_replace(trim(o.chama_name), '\s+', ' ', 'g')) = upper(regexp_replace(trim(v_name), '\s+', ' ', 'g'));
  return jsonb_build_object('chama', v_name, 'from', p_from, 'to', p_to, 'months', round(v_months, 2),
    'members_active', v_active, 'members_total', v_total,
    'ledger_all_time', v_ledger, 'credits_in_period', v_period,
    'months_with_contributions', v_cm, 'contributors_in_period', v_contributors,
    'avg_monthly_contributions', round((coalesce((v_period ->> 'savings')::numeric, 0) + coalesce((v_period ->> 'shares')::numeric, 0)) / v_months, 2),
    'own_loans_issued_count', v_issued_n, 'own_loans_issued_total', round(v_issued, 2), 'own_loans_outstanding', round(v_out, 2),
    'own_loans_defaulted', round(v_def, 2), 'own_repayments_in_period', round(v_repaid, 2),
    'umova_history', v_umova,
    'not_available', jsonb_build_array('bank or M-Pesa statements (not held in Chama)', 'whether each member is individually in arrears with the chama'));
end $$;

-- The applicant's Umova Finance loan history (any member number), for staff.
create or replace function public.applicant_umova_history(p_member text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not is_loan_staff() then raise exception 'Only loan staff can do this'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('loan_id', la.loan_id, 'loan_type', o.loan_type, 'principal', la.principal,
      'outstanding', la.outstanding_balance, 'status', la.status, 'arrears_days', la.arrears_days) order by la.created_at desc)
    from loan_account la left join loan_application o on o.id = la.application_id where la.member_no = p_member), '[]'::jsonb);
end $$;

revoke all on function public.applicant_party(uuid), public.chama_snapshot(uuid, date, date), public.applicant_umova_history(text) from public, anon;
grant execute on function public.applicant_party(uuid), public.chama_snapshot(uuid, date, date), public.applicant_umova_history(text) to authenticated;
