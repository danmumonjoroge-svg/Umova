-- Stage 3: guarantees and deposit pledges. Requires phase60, phase61. Safe to re-run.
-- Deposits = credits minus debits on ledger account 1018 (as in LoanApplication.js).
create table if not exists public.loan_guarantees (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_application(id),
  borrower_no    text not null,
  guarantor_no   text not null references public.members(member_no),  -- = borrower for own-deposit pledge
  amount         numeric(14,2) not null check (amount > 0),
  status         text not null default 'active' check (status in ('active','released')),
  release_reason text,
  released_at    timestamptz,
  actor          uuid default auth.uid(),
  created_at     timestamptz not null default now()
);
create unique index if not exists uq_guarantee_borrower
  on public.loan_guarantees (guarantor_no, borrower_no) where status = 'active';
alter table public.loan_guarantees enable row level security;
drop policy if exists lg_read on public.loan_guarantees;
create policy lg_read on public.loan_guarantees for select to authenticated using (true);

create or replace function public.guarantor_capacity(p_member text)
returns jsonb language sql stable security definer set search_path = public as $$
  with d as (
    select coalesce(sum(case when credit_account_id::text = '1018' then amount
                             when debit_account_id::text  = '1018' then -amount end), 0) as dep
    from general_ledger where member_no = p_member),
  r as (select coalesce(sum(amount), 0) as res from loan_guarantees where guarantor_no = p_member and status = 'active')
  select jsonb_build_object('deposits', d.dep, 'reserved', r.res, 'available', greatest(d.dep - r.res, 0),
    'in_arrears', exists (select 1 from loan_account a join loan_repayment_schedule s on s.loan_id = a.loan_id
        where a.member_no = p_member and s.superseded_at is null and s.status <> 'waived'
          and s.due_date < current_date and s.total_paid < s.total_due))
  from d, r
$$;

create or replace function public.add_guarantee(p_application_id uuid, p_guarantor text, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public as $$
declare a loan_application%rowtype; c jsonb; v_id uuid;
begin
  select * into a from loan_application where id = p_application_id for update;
  if not found then raise exception 'Application not found'; end if;
  if a.status in ('rejected') or exists (select 1 from loan_account where application_id = a.id and status in ('completed','closed'))
    then raise exception 'This application is closed'; end if;
  perform pg_advisory_xact_lock(hashtext('guarantor:' || p_guarantor));  -- stops two officers reserving the same money
  if not exists (select 1 from members where member_no = p_guarantor) then raise exception 'Member % not found', p_guarantor; end if;
  if exists (select 1 from loan_guarantees where guarantor_no = p_guarantor and borrower_no = a.member_no and status = 'active')
    then raise exception '% already guarantees an active loan for this borrower', p_guarantor; end if;
  c := guarantor_capacity(p_guarantor);
  if (c->>'in_arrears')::boolean then raise exception '% is in arrears', p_guarantor; end if;
  if p_amount is null or p_amount <= 0 or p_amount > (c->>'available')::numeric
    then raise exception 'Amount must be above zero and within available capacity of %', c->>'available'; end if;
  insert into loan_guarantees (application_id, borrower_no, guarantor_no, amount)
  values (a.id, a.member_no, p_guarantor, round(p_amount, 2)) returning id into v_id;
  insert into loan_audit_logs (loan_id, application_id, action, detail)
  values (a.loan_id, a.id, 'guarantee_added', jsonb_build_object('guarantor', p_guarantor, 'amount', p_amount));
  return v_id;
end $$;

-- Replacement = release + add in one transaction, so a failed replacement keeps the old guarantor.
create or replace function public.replace_guarantor(p_guarantee_id uuid, p_new text, p_reason text)
returns uuid language plpgsql security definer set search_path = public as $$
declare g loan_guarantees%rowtype;
begin
  if coalesce(trim(p_reason), '') = '' then raise exception 'Give the approval reason'; end if;
  update loan_guarantees set status = 'released', released_at = now(), release_reason = p_reason
   where id = p_guarantee_id and status = 'active' returning * into g;
  if not found then raise exception 'No active guarantee to replace'; end if;
  insert into loan_audit_logs (application_id, action, detail)
  values (g.application_id, 'guarantor_replaced', jsonb_build_object('old', g.guarantor_no, 'new', p_new, 'reason', p_reason));
  return add_guarantee(g.application_id, p_new, g.amount);
end $$;

-- Automatic release on settlement or rejection. Written-off loans keep their pledges.
create or replace function public.release_guarantees_on_close()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_app uuid;
begin
  if tg_table_name = 'loan_account' then v_app := new.application_id; else v_app := new.id; end if;
  update loan_guarantees set status = 'released', released_at = now(), release_reason = new.status
   where application_id = v_app and status = 'active';
  return new;
end $$;
drop trigger if exists trg_release_on_settle on public.loan_account;
create trigger trg_release_on_settle after update of status on public.loan_account
  for each row when (new.status in ('completed','closed')) execute function public.release_guarantees_on_close();
drop trigger if exists trg_release_on_reject on public.loan_application;
create trigger trg_release_on_reject after update of status on public.loan_application
  for each row when (new.status = 'rejected') execute function public.release_guarantees_on_close();

-- Blocks a withdrawal (debit to 1018) that would take deposits below the pledged amount.
create or replace function public.protect_pledged_deposits()
returns trigger language plpgsql security definer set search_path = public as $$
declare c jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('guarantor:' || new.member_no));
  c := guarantor_capacity(new.member_no);
  if (c->>'reserved')::numeric > 0 and (c->>'deposits')::numeric - new.amount < (c->>'reserved')::numeric then
    raise exception 'Withdrawal refused: KES % of this member''s deposits is pledged', c->>'reserved';
  end if;
  return new;
end $$;
drop trigger if exists trg_protect_pledges on public.general_ledger;
create trigger trg_protect_pledges before insert on public.general_ledger
  for each row when (new.debit_account_id::text = '1018' and new.member_no is not null)
  execute function public.protect_pledged_deposits();

revoke all on function public.guarantor_capacity(text), public.add_guarantee(uuid, text, numeric),
  public.replace_guarantor(uuid, text, text) from public, anon;
grant execute on function public.guarantor_capacity(text), public.add_guarantee(uuid, text, numeric),
  public.replace_guarantor(uuid, text, text) to authenticated;
