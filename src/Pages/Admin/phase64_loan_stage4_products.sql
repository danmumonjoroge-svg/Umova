-- Stage 4: Chama and working capital products. Requires phase60-63. Safe to re-run.
alter table public.loan_application add column if not exists chama_name text;

insert into public.loan_products (loan_type, family, interest_rate, max_amount, max_duration, is_active) values
  ('Chama Project Loan',       'CHA', 3,  100000, 3, true),   -- 100,000 is for the whole chama
  ('Business Working Capital', 'BIZ', 10, 50000,  3, true)    -- 50,000 is per borrower
on conflict (loan_type) do update set interest_rate = excluded.interest_rate, max_amount = excluded.max_amount,
  max_duration = excluded.max_duration, is_active = true;

-- Limits count principal still owed plus the new loan.
create or replace function public.check_product_limits(p_application_id uuid, p_amount numeric)
returns void language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; pr loan_products%rowtype; v_key text; v_owed numeric; v_months numeric;
begin
  select * into a from loan_application where id = p_application_id;
  select * into pr from loan_products where loan_type = a.loan_type;
  if a.loan_type not in ('Chama Project Loan','Business Working Capital') then return; end if;
  v_months := coalesce(a.duration, a.months);
  if v_months is null or v_months > pr.max_duration then
    raise exception '% must be repaid within % months', a.loan_type, pr.max_duration; end if;
  if pr.family = 'CHA' then
    v_key := upper(regexp_replace(trim(coalesce(a.chama_name, '')), '\s+', ' ', 'g'));
    if v_key = '' then raise exception 'Enter the chama name'; end if;
  else v_key := a.member_no; end if;
  perform pg_advisory_xact_lock(hashtext('limit:' || v_key));
  select coalesce(sum(la.outstanding_balance), 0) into v_owed
    from loan_account la join loan_application o on o.id = la.application_id
   where o.loan_type = a.loan_type and o.id <> a.id and la.status not in ('completed','closed','refinanced')
     and la.loan_id is distinct from a.refinances_loan_id
     and case when pr.family = 'CHA' then upper(regexp_replace(trim(o.chama_name), '\s+', ' ', 'g')) = v_key
              else o.member_no = v_key end;
  if v_owed + p_amount > pr.max_amount then
    raise exception 'Limit is %: % already owed, so at most % can be lent', pr.max_amount, v_owed, greatest(pr.max_amount - v_owed, 0);
  end if;
end $$;

create or replace function public.enforce_product_limits()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'loan_account' then perform check_product_limits(new.application_id, new.principal);
  else perform check_product_limits(new.id, new.amount); end if;
  return null;
end $$;
-- at approval (ID assignment) and again at disbursement
drop trigger if exists trg_limits_approval on public.loan_application;
create trigger trg_limits_approval after update of loan_id on public.loan_application
  for each row when (new.loan_id is not null and old.loan_id is null) execute function public.enforce_product_limits();
drop trigger if exists trg_product_limits on public.loan_account;
create trigger trg_product_limits after insert on public.loan_account
  for each row execute function public.enforce_product_limits();
revoke all on function public.check_product_limits(uuid, numeric) from public, anon;
