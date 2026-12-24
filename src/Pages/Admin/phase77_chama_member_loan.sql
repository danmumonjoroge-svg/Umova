-- phase77_chama_member_loan.sql
-- INDIVIDUAL chama member loans from Umova Finance (stage 2).
--   * The member borrows on the chama's Umova Finance account (the chama stays the account holder; its arrears affect the chama).
--   * Own savings in the chama are pledged first (up to the loan). The amount ABOVE the member's savings must be guaranteed by either
--       (members)      exactly 2 other active chama members, each pledging part of THEIR chama savings and accepting on their own sign-in, or
--       (chama_umova)  the chama's free savings with Umova, with two chama officials agreeing (chairperson/admin and treasurer/admin, neither the borrower).
--   * Same terms as the project loan (chama_loan_policy): 2% a month on the balance, admin fee and transaction charge kept at payout.
--   * Umova cannot see or lock money held inside Chama. Pledges are recorded and counted here; to stop withdrawals use phase77b (optional).
-- Needs phases 70, 74, 75, 76. Staging first, after a backup. Safe to run twice.
do $$ begin
  if to_regclass('public.chama_loan_policy') is null or to_regclass('public.loan_payment_claims') is null
     or to_regprocedure('public._chama_official()') is null then raise exception 'phase77 needs phases 70, 74, 75 and 76 first'; end if;
end $$;

insert into public.loan_products (loan_type, family, interest_rate, max_duration, is_active)
  values ('Chama Member Loan', 'CHA', 2, 3, true)
  on conflict (loan_type) do nothing;

alter table public.loan_application
  add column if not exists borrower_chama_member_id uuid,
  add column if not exists own_pledge numeric(14,2),
  add column if not exists guarantee_gap numeric(14,2),
  add column if not exists guarantee_mode text check (guarantee_mode in ('own','members','chama_umova'));
create index if not exists loan_application_borrower_cm_idx on public.loan_application (borrower_chama_member_id);

create table if not exists public.chama_member_pledges (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_application(id),
  chama_id uuid not null,
  chama_member_id uuid not null,
  kind text not null check (kind in ('own','member')),
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'requested' check (status in ('requested','accepted','declined')),
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  unique (application_id, chama_member_id));
create table if not exists public.chama_member_loan_approvals (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_application(id),
  chama_member_id uuid not null,
  role text not null,
  accept boolean not null,
  decided_at timestamptz not null default now(),
  unique (application_id, chama_member_id));
alter table public.chama_member_pledges enable row level security;
alter table public.chama_member_loan_approvals enable row level security;
drop policy if exists cmp_staff_read on public.chama_member_pledges;
create policy cmp_staff_read on public.chama_member_pledges for select to authenticated using (public.is_loan_staff() or public.is_finance_staff_role());
drop policy if exists cma_staff_read on public.chama_member_loan_approvals;
create policy cma_staff_read on public.chama_member_loan_approvals for select to authenticated using (public.is_loan_staff() or public.is_finance_staff_role());
revoke insert, update, delete on public.chama_member_pledges, public.chama_member_loan_approvals from anon, authenticated;

-- ---------- helpers ----------
-- any ACTIVE member of a licensed chama whose chama has an ACTIVE Finance link
create or replace function public._chama_member_caller(out o_chama uuid, out o_member uuid, out o_name text, out o_role text, out o_chama_name text, out o_finance text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k record;
begin
  select * into k from _chama_claims();
  if auth.uid() is null or k.o_chama is null or k.o_member is null then raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  select cm.name, lower(cm.role) into o_name, o_role from chama_members cm where cm.id = k.o_member and cm.chama_id = k.o_chama and coalesce(cm.status, 'active') = 'active';
  if o_role is null then raise exception 'Sign in to Chama again to continue' using errcode = '42501'; end if;
  if not coalesce(is_chama_licensed(k.o_chama), false) then raise exception 'This chama licence is not active. Contact your administrator.' using errcode = '42501'; end if;
  o_chama := k.o_chama; o_member := k.o_member;
  select name into o_chama_name from chamas where id = k.o_chama;
  select finance_member_no into o_finance from umova_finance_link where chama_id = k.o_chama and status = 'active' and finance_member_no is not null limit 1;
  if o_finance is null then raise exception 'No active Umova Finance link for this account'; end if;
end $$;

create or replace function public._member_pledged(p_member uuid, p_except uuid default null) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(p.amount), 0) from chama_member_pledges p join loan_application a on a.id = p.application_id
   where p.chama_member_id = p_member and p.status in ('requested','accepted') and p.id is distinct from p_except
     and a.rejected_at is null and coalesce(a.status, '') not in ('rejected','cancelled')
     and not exists (select 1 from loan_account la where la.application_id = a.id and la.status in ('completed','closed','refinanced'))
$$;
create or replace function public._member_free(p_member uuid, p_except uuid default null) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select greatest(coalesce((select savings_balance from chama_members where id = p_member), 0) - _member_pledged(p_member, p_except), 0)
$$;
-- savings the chama has with Umova that are already promised to other applications not yet disbursed
create or replace function public._chama_umova_committed(p_chama uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(coalesce(a.guarantee_gap, 0)) filter (where a.guarantee_mode = 'chama_umova'), 0)
       + coalesce((select sum(s.value) from loan_securities s join loan_application b on b.id = s.application_id
            where s.kind = 'savings_pledge' and b.applied_chama_id = p_chama and b.rejected_at is null and coalesce(b.status,'') not in ('rejected','cancelled')
              and not exists (select 1 from loan_account la where la.application_id = b.id)), 0)
    from loan_application a
   where a.applied_chama_id = p_chama and a.rejected_at is null and coalesce(a.status, '') not in ('rejected','cancelled')
     and not exists (select 1 from loan_account la where la.application_id = a.id)
$$;

-- project-loan "one open application" must not be blocked by (or block) member loans
create or replace function public._fin_chama_open(p_chama uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from loan_application a
   where a.applied_chama_id = p_chama and a.applied_via = 'erp' and a.loan_id is null and a.borrower_chama_member_id is null
     and a.rejected_at is null and a.rejection_reason is null
     and coalesce(a.status, 'pending') not in ('rejected','cancelled','approved','disbursed'))
$$;

-- ---------- the numbers ----------
create or replace function public._member_loan_calc(p_chama uuid, p_member uuid, p_amount numeric, p_months int) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare pol chama_loan_policy%rowtype; pr loan_products%rowtype; v_fin text; v_save numeric; v_free numeric; v_own numeric := 0; v_gap numeric := 0;
  v_cap jsonb; v_umova_free numeric := 0; v_commit numeric; v_blockers text[] := '{}'; v_fee numeric; v_tx numeric; v_inst numeric; v_disc jsonb; v_cands jsonb;
begin
  select * into pol from chama_loan_policy where id = 1;
  select * into pr from loan_products where loan_type = 'Chama Member Loan' and is_active;
  if not found then v_blockers := v_blockers || 'Member loans are not available right now'; end if;
  select finance_member_no into v_fin from umova_finance_link where chama_id = p_chama and status = 'active' and finance_member_no is not null limit 1;
  v_save := coalesce((select savings_balance from chama_members where id = p_member), 0);
  v_free := _member_free(p_member);
  if v_fin is null then v_blockers := v_blockers || 'The chama is not connected to Umova Finance';
  else
    v_cap := guarantor_capacity(v_fin, null);
    if coalesce((v_cap->>'in_arrears')::boolean, false) then v_blockers := v_blockers || 'The chama is in arrears on an Umova loan'; end if;
    v_commit := _chama_umova_committed(p_chama);
    v_umova_free := greatest(coalesce((v_cap->>'available')::numeric, 0) - v_commit, 0);
  end if;
  if v_free <= 0 then v_blockers := v_blockers || 'You have no free savings in the chama to pledge'; end if;
  if exists (select 1 from loan_application a where a.borrower_chama_member_id = p_member and a.rejected_at is null and coalesce(a.status,'') not in ('rejected','cancelled')
               and (not exists (select 1 from loan_account la where la.application_id = a.id)
                    or exists (select 1 from loan_account la where la.application_id = a.id and la.status not in ('completed','closed','refinanced')))) then
    v_blockers := v_blockers || 'You already have a loan or application. Finish it first'; end if;
  if p_amount is not null and p_amount > 0 then
    v_own := least(v_free, p_amount); v_gap := p_amount - v_own;
    v_fee := round(p_amount * pol.admin_fee_pct / 100, 2); v_tx := _tx_charge(p_amount); v_inst := _instalment(p_amount, pol.rate_per_month, p_months);
  end if;
  v_disc := _chama_discipline(p_chama);
  select coalesce(jsonb_agg(jsonb_build_object('member_id', m.id, 'name', m.name, 'free_savings', _member_free(m.id)) order by m.name), '[]'::jsonb) into v_cands
    from chama_members m where m.chama_id = p_chama and m.id <> p_member and coalesce(m.status,'active') = 'active' and _member_free(m.id) > 0;
  return jsonb_build_object('finance_member_no', v_fin, 'savings', v_save, 'free_savings', v_free, 'own_pledge', v_own, 'guarantee_gap', v_gap,
    'rate_per_month', pol.rate_per_month, 'admin_fee_pct', pol.admin_fee_pct, 'max_months', pr.max_duration, 'amount', p_amount, 'months', p_months,
    'admin_fee', v_fee, 'transaction_charge', v_tx, 'net_disbursement', case when p_amount > 0 then p_amount - v_fee - v_tx end, 'instalment', v_inst,
    'total_repayable', case when v_inst is not null then round(v_inst * p_months, 2) end,
    'chama_umova_available', v_umova_free, 'candidates', v_cands, 'discipline', v_disc, 'blockers', to_jsonb(v_blockers),
    'warnings', to_jsonb(array_remove(array[ case when coalesce((v_disc->>'risky')::boolean, false) then 'The chama''s savings discipline is below the minimum' end,
        case when v_disc->>'trend' = 'decreasing' then 'The chama''s savings are trending down' end ], null)));
end $$;

create or replace function public.fin_member_loan_preview(p_amount numeric, p_months int) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _chama_member_caller();
  return _member_loan_calc(c.o_chama, c.o_member, p_amount, p_months);
end $$;

-- ---------- approval state ----------
create or replace function public._member_loan_ready(p_app uuid) returns boolean
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a loan_application%rowtype; n_acc int; n_all int; n_distinct int; has_chair boolean; has_tre boolean;
begin
  select * into a from loan_application where id = p_app;
  if a.borrower_chama_member_id is null then return true; end if;
  if a.guarantee_mode = 'own' then return true; end if;
  if a.guarantee_mode = 'members' then
    select count(*) filter (where status = 'accepted'), count(*) into n_acc, n_all from chama_member_pledges where application_id = p_app and kind = 'member';
    return n_all = 2 and n_acc = 2;
  end if;
  select count(distinct chama_member_id), bool_or(role in ('chairperson','admin')), bool_or(role in ('treasurer','admin'))
    into n_distinct, has_chair, has_tre from chama_member_loan_approvals where application_id = p_app and accept;
  return coalesce(n_distinct, 0) >= 2 and coalesce(has_chair, false) and coalesce(has_tre, false);
end $$;

create or replace function public._member_loan_refresh(p_app uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_reason is not null then
    update loan_application set status = 'rejected', workflow_status = 'rejected', rejected_at = now(), rejection_reason = p_reason
     where id = p_app and rejected_at is null;
  elsif _member_loan_ready(p_app) then
    update loan_application set workflow_status = 'pending' where id = p_app and workflow_status = 'awaiting_guarantor';
  end if;
end $$;

-- ---------- apply ----------
create or replace function public.fin_member_loan_apply(p_amount numeric, p_months int, p_purpose text, p_mode text, p_guarantors jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; pol chama_loan_policy%rowtype; pr loan_products%rowtype; j jsonb; v_id uuid; v_app text; v_purpose text := btrim(coalesce(p_purpose,''));
  v_gap numeric; v_own numeric; g jsonb; v_sum numeric := 0; v_ids uuid[] := '{}'; v_mid uuid; v_amt numeric; v_mode text := coalesce(p_mode, ''); k record;
begin
  select * into c from _chama_member_caller();
  select * into pol from chama_loan_policy where id = 1;
  select * into pr from loan_products where loan_type = 'Chama Member Loan' and is_active;
  if not found then raise exception 'Member loans are not available right now' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if p_months is null or p_months < 1 or p_months > pr.max_duration then raise exception 'Repayment must be between 1 and % months', pr.max_duration using errcode = '22023'; end if;
  if char_length(v_purpose) < 5 or char_length(v_purpose) > 300 then raise exception 'Say what the money is for (5 to 300 letters)' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('member-loan:' || c.o_member::text));
  j := _member_loan_calc(c.o_chama, c.o_member, p_amount, p_months);
  if jsonb_array_length(j->'blockers') > 0 then raise exception '%', j->'blockers'->>0 using errcode = '22023'; end if;
  v_own := (j->>'own_pledge')::numeric; v_gap := (j->>'guarantee_gap')::numeric;
  if v_gap = 0 then v_mode := 'own';
  elsif v_mode not in ('members','chama_umova') then raise exception 'Choose how the part above your savings is guaranteed' using errcode = '22023'; end if;
  if v_mode = 'own' and v_gap > 0 then raise exception 'Choose how the part above your savings is guaranteed' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('member-loan-chama:' || c.o_chama::text));
  if v_mode = 'chama_umova' and v_gap > (j->>'chama_umova_available')::numeric then
    raise exception 'The chama has only % of free savings with Umova to guarantee this', j->>'chama_umova_available' using errcode = '22023'; end if;
  if v_mode = 'members' then
    if p_guarantors is null or jsonb_typeof(p_guarantors) <> 'array' or jsonb_array_length(p_guarantors) <> 2 then raise exception 'Choose exactly 2 other members as guarantors' using errcode = '22023'; end if;
    for g in select * from jsonb_array_elements(p_guarantors) loop
      v_mid := nullif(g->>'member_id', '')::uuid; v_amt := (g->>'amount')::numeric;
      if v_mid is null or v_mid = c.o_member or v_mid = any (v_ids) then raise exception 'Choose 2 different members, not yourself' using errcode = '22023'; end if;
      if not exists (select 1 from chama_members where id = v_mid and chama_id = c.o_chama and coalesce(status,'active') = 'active') then raise exception 'A guarantor is not an active member of this chama' using errcode = '22023'; end if;
      if v_amt is null or v_amt <= 0 or v_amt <> round(v_amt, 2) then raise exception 'Enter each guarantor''s amount' using errcode = '22023'; end if;
      if v_amt > _member_free(v_mid) then raise exception 'A guarantor has only % of free savings', _member_free(v_mid) using errcode = '22023'; end if;
      v_ids := v_ids || v_mid; v_sum := v_sum + v_amt;
    end loop;
    if v_sum < v_gap then raise exception 'The guarantors cover % but % is needed above your savings', v_sum, v_gap using errcode = '22023'; end if;
  end if;

  perform pg_advisory_xact_lock(hashtext('app-id'));
  select 'APP' || extract(year from now())::int || lpad((coalesce(max(substr(application_id, 8)::int), 0) + 1)::text, 5, '0')
    into v_app from loan_application where application_id ~ ('^APP' || extract(year from now())::int || '[0-9]+$');
  select * into k from _chama_claims();
  insert into loan_application (member_no, name, loan_type, chama_name, amount, amount_requested, duration, months, interest_rate, purpose,
      status, approved, workflow_status, application_id, arrears_days, channel, applied_via, applied_chama_id, applied_by, security_type,
      monthly_installment, total_repayable, total_interest, admin_fee, transaction_charge, net_disbursement,
      borrower_chama_member_id, own_pledge, guarantee_gap, guarantee_mode, description)
  values (c.o_finance, c.o_name, 'Chama Member Loan', c.o_chama_name, p_amount, p_amount, p_months, p_months, pol.rate_per_month, v_purpose,
      'pending', 'pending', case when v_mode = 'own' then 'pending' else 'awaiting_guarantor' end, v_app, 0, 'erp', 'erp', c.o_chama,
      jsonb_build_object('source','chama','chama_id',c.o_chama,'chama_member_id',k.o_member,'chama_user_id',k.o_user,'member_no',c.o_finance,'at',now()),
      'Chama member savings', (j->>'instalment')::numeric, (j->>'total_repayable')::numeric, (j->>'total_repayable')::numeric - p_amount,
      (j->>'admin_fee')::numeric, (j->>'transaction_charge')::numeric, (j->>'net_disbursement')::numeric,
      c.o_member, v_own, v_gap, v_mode, 'Individual chama member loan applied from Chama by ' || c.o_name)
  returning id into v_id;
  insert into chama_member_pledges (application_id, chama_id, chama_member_id, kind, amount, status, decided_at) values (v_id, c.o_chama, c.o_member, 'own', v_own, 'accepted', now());
  if v_mode = 'members' then
    insert into chama_member_pledges (application_id, chama_id, chama_member_id, kind, amount)
      select v_id, c.o_chama, (e->>'member_id')::uuid, 'member', (e->>'amount')::numeric from jsonb_array_elements(p_guarantors) e;
  end if;
  return jsonb_build_object('id', v_id, 'application_id', v_app, 'status', 'pending', 'mode', v_mode);
end $$;

-- ---------- guarantor answers (any active member) ----------
create or replace function public.chama_member_pledge_requests() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _chama_member_caller();
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'borrower', a.name, 'loan_amount', a.amount, 'months', a.duration,
      'purpose', a.purpose, 'my_free_savings', _member_free(c.o_member, p.id), 'created_at', p.created_at) order by p.created_at)
    from chama_member_pledges p join loan_application a on a.id = p.application_id
   where p.chama_member_id = c.o_member and p.kind = 'member' and p.status = 'requested' and a.rejected_at is null), '[]'::jsonb);
end $$;

create or replace function public.chama_member_answer_pledge(p_pledge uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; p chama_member_pledges%rowtype; bname text;
begin
  select * into c from _chama_member_caller();
  select * into p from chama_member_pledges where id = p_pledge and chama_member_id = c.o_member and kind = 'member' and status = 'requested' for update;
  if not found then raise exception 'That request is not waiting for you' using errcode = '22023'; end if;
  if exists (select 1 from loan_application where id = p.application_id and rejected_at is not null) then raise exception 'That application is closed' using errcode = '22023'; end if;
  if p_accept and p.amount > _member_free(c.o_member, p.id) then raise exception 'You no longer have % of free savings', p.amount using errcode = '22023'; end if;
  update chama_member_pledges set status = case when p_accept then 'accepted' else 'declined' end, decided_at = now() where id = p.id;
  if not p_accept then select name into bname from chama_members where id = c.o_member; perform _member_loan_refresh(p.application_id, 'A guarantor (' || coalesce(bname, 'member') || ') declined'); 
  else perform _member_loan_refresh(p.application_id); end if;
end $$;

-- ---------- chama officials agree to guarantee with the chama's Umova savings ----------
create or replace function public.chama_official_member_loans() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record; v_me uuid;
begin
  select o_chama into c from _chama_official();
  select o_member into v_me from _chama_claims();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'application_id', a.application_id, 'borrower', a.name, 'borrower_member_id', a.borrower_chama_member_id,
      'amount', a.amount, 'own_pledge', a.own_pledge, 'gap', a.guarantee_gap, 'purpose', a.purpose,
      'my_answer', (select case when x.accept then 'accepted' else 'declined' end from chama_member_loan_approvals x where x.application_id = a.id and x.chama_member_id = v_me),
      'accepted_by', (select coalesce(jsonb_agg(m.name || ' (' || x.role || ')'), '[]'::jsonb) from chama_member_loan_approvals x join chama_members m on m.id = x.chama_member_id where x.application_id = a.id and x.accept))
      order by a.created_at)
    from loan_application a where a.applied_chama_id = c.o_chama and a.guarantee_mode = 'chama_umova' and a.rejected_at is null and a.workflow_status = 'awaiting_guarantor'), '[]'::jsonb);
end $$;

create or replace function public.chama_official_answer_member_loan(p_application uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; k record; a loan_application%rowtype; v_role text; v_name text;
begin
  select * into c from _chama_official();
  select * into k from _chama_claims();
  select lower(role), name into v_role, v_name from chama_members where id = k.o_member;
  select * into a from loan_application where id = p_application and applied_chama_id = c.o_chama and guarantee_mode = 'chama_umova' and rejected_at is null and workflow_status = 'awaiting_guarantor' for update;
  if not found then raise exception 'That application is not waiting for your approval' using errcode = '22023'; end if;
  if a.borrower_chama_member_id = k.o_member then raise exception 'You cannot approve your own loan' using errcode = '42501'; end if;
  if v_role not in ('chairperson','treasurer','admin') then raise exception 'Only the chairperson, treasurer or an admin can agree to this' using errcode = '42501'; end if;
  insert into chama_member_loan_approvals (application_id, chama_member_id, role, accept) values (p_application, k.o_member, v_role, p_accept)
    on conflict (application_id, chama_member_id) do update set accept = excluded.accept, role = excluded.role, decided_at = now();
  if not p_accept then perform _member_loan_refresh(p_application, 'An official (' || coalesce(v_name, v_role) || ') declined the chama guarantee');
  else perform _member_loan_refresh(p_application); end if;
end $$;

-- ---------- guards: approval and disbursement ----------
create or replace function public.guard_member_loan_approval() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.borrower_chama_member_id is not null and new.status = 'approved' and old.status is distinct from 'approved' and not _member_loan_ready(new.id) then
    raise exception 'Not all guarantees are in yet (guarantors or chama officials must agree first)' using errcode = '22023'; end if;
  return new;
end $$;
drop trigger if exists trg_member_loan_approval on public.loan_application;
create trigger trg_member_loan_approval before update of status on public.loan_application for each row execute function public.guard_member_loan_approval();

create or replace function public.on_member_loan_disbursed() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare a loan_application%rowtype; v_avail numeric;
begin
  select * into a from loan_application where id = new.application_id;
  if not found or a.borrower_chama_member_id is null then return null; end if;
  if not _member_loan_ready(a.id) then raise exception 'Not all guarantees are in yet' using errcode = '22023'; end if;
  if a.guarantee_mode = 'chama_umova' and coalesce(a.guarantee_gap, 0) > 0 then
    perform pg_advisory_xact_lock(hashtext('guarantor:' || new.member_no));
    v_avail := (guarantor_capacity(new.member_no)->>'available')::numeric;
    if a.guarantee_gap > v_avail then raise exception 'The chama has only % free savings with Umova; % is needed', v_avail, a.guarantee_gap using errcode = '22023'; end if;
    insert into loan_guarantees (application_id, borrower_no, guarantor_no, amount) values (a.id, new.member_no, new.member_no, a.guarantee_gap);
  end if;
  return null;
end $$;
drop trigger if exists trg_member_loan_disbursed on public.loan_account;
create trigger trg_member_loan_disbursed after insert on public.loan_account for each row execute function public.on_member_loan_disbursed();

-- ---------- the borrower's own view ----------
create or replace function public.chama_member_loans() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c record;
begin
  select * into c from _chama_member_caller();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'application_id', a.application_id, 'amount', a.amount, 'months', a.duration, 'status', coalesce(a.workflow_status, a.status),
      'reason', a.rejection_reason, 'mode', a.guarantee_mode, 'own_pledge', a.own_pledge, 'gap', a.guarantee_gap, 'instalment', a.monthly_installment,
      'net_disbursement', a.net_disbursement, 'created_at', a.created_at,
      'pledges', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'amount', p.amount, 'kind', p.kind, 'status', p.status) order by p.kind desc, m.name), '[]'::jsonb)
                    from chama_member_pledges p join chama_members m on m.id = p.chama_member_id where p.application_id = a.id),
      'loan', (select jsonb_build_object('loan_id', la.loan_id, 'outstanding_balance', la.outstanding_balance, 'status', la.status, 'arrears_days', la.arrears_days,
                  'schedule', (select coalesce(jsonb_agg(jsonb_build_object('installment_no', s.installment_no, 'due_date', s.due_date, 'total_due', s.total_due, 'total_paid', s.total_paid, 'status', s.status) order by s.installment_no), '[]'::jsonb)
                                 from loan_repayment_schedule s where s.loan_id = la.loan_id and s.superseded_at is null),
                  'claims', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'amount', x.amount, 'payment_reference', x.payment_reference, 'paid_on', x.paid_on, 'status', x.state, 'reject_reason', x.reject_reason, 'receipt_no', x.receipt_no) order by x.created_at desc), '[]'::jsonb)
                               from (select k.*, case when pp.id is not null then 'confirmed' else k.status end as state, pp.receipt_no
                                       from loan_payment_claims k left join loan_payments pp on pp.payment_reference = k.payment_reference and pp.loan_id = k.loan_id
                                      where k.loan_id = la.loan_id and (k.reported_by->>'chama_member_id')::uuid = c.o_member) x))
                   from loan_account la where la.application_id = a.id)) order by a.created_at desc)
    from loan_application a where a.borrower_chama_member_id = c.o_member), '[]'::jsonb);
end $$;

create or replace function public.chama_member_report_payment(p_loan_id text, p_amount numeric, p_reference text, p_paid_on date, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; la loan_account%rowtype; v_ref text := upper(btrim(coalesce(p_reference, ''))); v_id uuid;
begin
  select * into c from _chama_member_caller();
  select la2.* into la from loan_account la2 join loan_application a on a.id = la2.application_id where la2.loan_id = p_loan_id and a.borrower_chama_member_id = c.o_member;
  if not found then raise exception 'That loan was not found on your account' using errcode = '22023'; end if;
  if la.status in ('completed','closed','refinanced') then raise exception 'That loan is already closed' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Enter a valid amount' using errcode = '22023'; end if;
  if v_ref !~ '^[A-Z0-9]{6,20}$' then raise exception 'Enter the M-Pesa or bank code exactly as in your message (6 to 20 letters and numbers)' using errcode = '22023'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Africa/Nairobi')::date then raise exception 'The payment date cannot be in the future' using errcode = '22023'; end if;
  if la.disbursed_at is not null and p_paid_on < la.disbursed_at::date then raise exception 'The payment date is before the loan was paid out' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('claim:' || p_loan_id));
  if exists (select 1 from loan_payments where payment_reference = v_ref) then raise exception 'Umova has already recorded that code' using errcode = 'P0409'; end if;
  if exists (select 1 from loan_payment_claims where loan_id = p_loan_id and payment_reference = v_ref and status = 'pending') then raise exception 'You already reported that code. Wait for Umova to confirm it.' using errcode = 'P0409'; end if;
  if (select count(*) from loan_payment_claims where loan_id = p_loan_id and status = 'pending') >= 10 then raise exception 'You have 10 payments waiting for Umova to confirm. Wait for them first.' using errcode = 'P0409'; end if;
  insert into loan_payment_claims (loan_id, member_no, chama_id, amount, payment_reference, paid_on, note, reported_by)
  values (p_loan_id, la.member_no, c.o_chama, p_amount, v_ref, p_paid_on, nullif(left(btrim(coalesce(p_note, '')), 200), ''),
          jsonb_build_object('source', 'chama_member', 'chama_id', c.o_chama, 'chama_member_id', c.o_member, 'at', now()))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'pending');
end $$;

-- ---------- staff view ----------
create or replace function public.application_member_loan_detail(p_application uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a loan_application%rowtype;
begin
  if not (is_loan_staff() or is_finance_staff_role()) then raise exception 'Only loan staff can do this' using errcode = '42501'; end if;
  select * into a from loan_application where id = p_application and borrower_chama_member_id is not null;
  if not found then raise exception 'Not a chama member loan' using errcode = '22023'; end if;
  return jsonb_build_object('borrower', a.name, 'borrower_savings', (select savings_balance from chama_members where id = a.borrower_chama_member_id),
    'own_pledge', a.own_pledge, 'gap', a.guarantee_gap, 'mode', a.guarantee_mode, 'ready', _member_loan_ready(a.id),
    'chama_umova_free', (select (guarantor_capacity(a.member_no)->>'available')::numeric),
    'pledges', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'amount', p.amount, 'kind', p.kind, 'status', p.status, 'savings_balance', m.savings_balance) order by p.kind desc, m.name), '[]'::jsonb)
                  from chama_member_pledges p join chama_members m on m.id = p.chama_member_id where p.application_id = a.id),
    'approvals', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'role', x.role, 'accept', x.accept, 'at', x.decided_at) order by x.decided_at), '[]'::jsonb)
                  from chama_member_loan_approvals x join chama_members m on m.id = x.chama_member_id where x.application_id = a.id));
end $$;

revoke all on function public._chama_member_caller(), public._member_pledged(uuid,uuid), public._member_free(uuid,uuid), public._chama_umova_committed(uuid),
  public._member_loan_calc(uuid,uuid,numeric,int), public._member_loan_ready(uuid), public._member_loan_refresh(uuid,text),
  public.guard_member_loan_approval(), public.on_member_loan_disbursed() from public, anon, authenticated;
revoke all on function public.fin_member_loan_preview(numeric,int), public.fin_member_loan_apply(numeric,int,text,text,jsonb), public.chama_member_pledge_requests(),
  public.chama_member_answer_pledge(uuid,boolean), public.chama_official_member_loans(), public.chama_official_answer_member_loan(uuid,boolean),
  public.chama_member_loans(), public.chama_member_report_payment(text,numeric,text,date,text), public.application_member_loan_detail(uuid) from public, anon;
grant execute on function public.fin_member_loan_preview(numeric,int), public.fin_member_loan_apply(numeric,int,text,text,jsonb), public.chama_member_pledge_requests(),
  public.chama_member_answer_pledge(uuid,boolean), public.chama_official_member_loans(), public.chama_official_answer_member_loan(uuid,boolean),
  public.chama_member_loans(), public.chama_member_report_payment(text,numeric,text,date,text), public.application_member_loan_detail(uuid) to authenticated;
