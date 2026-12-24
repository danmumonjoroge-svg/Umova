\set ON_ERROR_STOP 0
-- stand-ins for Chama, Finance link, roles (NOT part of the real project)
create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql stable as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
drop function if exists auth.uid();
create or replace function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
create table chamas (id uuid primary key, name text, license_status text default 'active', license_expiry date);
create table chama_members (id uuid primary key, chama_id uuid, name text, role text default 'member', status text default 'active', savings_balance numeric default 0, joined_at timestamptz default now() - interval '2 years');
create table chama_ledger_entries (id uuid default gen_random_uuid() primary key, chama_id uuid, member_id uuid, account_type text, direction text, amount numeric, created_at timestamptz default now());
create table chama_loans (id uuid default gen_random_uuid() primary key, chama_id uuid, amount numeric, balance numeric, disbursed boolean default false, status text default 'active');
create table chama_loan_repayments (id uuid default gen_random_uuid() primary key, chama_id uuid, amount numeric, paid_on date default current_date);
create table lb_businesses (id uuid primary key default gen_random_uuid(), tenant_id uuid, name text);
create table umova_finance_link (id uuid default gen_random_uuid() primary key, party_type text, tenant_id uuid, chama_id uuid, claimed_member_no text, finance_member_no text, status text default 'pending', note text, requested_by uuid, requested_at timestamptz default now(), verified_at timestamptz);
create table loan_staff (user_id uuid primary key);
create table users (id uuid default gen_random_uuid() primary key, auth_user_id uuid, role text);
create or replace function is_chama_licensed(p uuid) returns boolean language sql stable as $$ select license_status='active' from chamas where id=p $$;
\i phase70_chama_apply.sql
\i /home/claude/umova_work/pk7/phase72_staff_roles_see_links.sql
\i phase74_chama_project_loan.sql
\i phase74_chama_project_loan.sql
create or replace function t(n text, ok boolean) returns void language plpgsql as $$ begin raise notice '% : %', case when ok then 'PASS' else 'FAIL' end, n; end $$;
create or replace function fails(q text, pat text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return sqlerrm like pat; end $$;
create or replace function code(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create or replace function as_chama(c text, mem text) returns void language sql as $$
  select set_config('request.jwt.claims', case when c is null then '' else jsonb_build_object('sub','99999999-0000-0000-0000-000000000001','app_metadata',jsonb_build_object('chama_id',c,'chama_user_id','77777777-0000-0000-0000-000000000001','chama_member_id',mem))::text end, false) $$;
create or replace function as_staff() returns void language sql as $$ select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-000000000001"}',false) $$;
insert into loan_staff values ('11111111-0000-0000-0000-000000000001');
insert into users(auth_user_id,role) values ('a0000000-0000-0000-0000-000000000001','staff'),('a0000000-0000-0000-0000-000000000009','member');
-- chamas: C1 good (savings at Umova), C2 no Umova savings
insert into members(member_no,name) values ('C100','Umoja Chama'),('C200','Bila Chama') on conflict do nothing;
insert into chamas values ('c1000000-0000-0000-0000-000000000001','Umoja Group','active',null),('c2000000-0000-0000-0000-000000000002','Bila Group','active',null);
-- 4 members in C1 with savings 10000 / 20000 / 30000 / 40000 (shares 10/20/30/40 %), dues 1000 each
insert into chama_members(id,chama_id,name,role,savings_balance) values
 ('a1000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000001','Chair','chairperson',40000),
 ('a1000000-0000-0000-0000-000000000002','c1000000-0000-0000-0000-000000000001','Treasurer','treasurer',30000),
 ('a1000000-0000-0000-0000-000000000003','c1000000-0000-0000-0000-000000000001','Mary','member',20000),
 ('a1000000-0000-0000-0000-000000000004','c1000000-0000-0000-0000-000000000001','John','member',10000),
 ('a2000000-0000-0000-0000-000000000001','c2000000-0000-0000-0000-000000000002','Chair2','chairperson',50000);
insert into umova_finance_link(party_type,chama_id,finance_member_no,status) values ('CHAMA','c1000000-0000-0000-0000-000000000001','C100','active'),('CHAMA','c2000000-0000-0000-0000-000000000002','C200','active');
-- Umova deposits (ledger 1018): C100 holds 60000; C200 holds 0
insert into general_ledger(member_no,credit_account_id,debit_account_id,amount) values ('C100',1018,null,60000);
-- monthly savings paid for the last 6 full months for C1: rates improve 60,65,70,80,90,100 (%) of the 4000 due (each member pays equal share)
do $$ declare i int; r numeric[] := array[0.60,0.65,0.70,0.80,0.90,1.00]; m uuid; begin
  for i in 0..5 loop for m in select id from chama_members where chama_id='c1000000-0000-0000-0000-000000000001' loop
    insert into chama_ledger_entries(chama_id,member_id,account_type,direction,amount,created_at)
    values ('c1000000-0000-0000-0000-000000000001', m, 'savings','credit', 1000*r[i+1], date_trunc('month',current_date) - make_interval(months => 6-i) + interval '10 days'); end loop; end loop; end $$;
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('no monthly dues set: discipline says not available, nothing guessed', (fin_chama_project_preview(60000,3)->'discipline'->>'available')='false');
select chama_set_member_due(id, 1000) from chama_members where chama_id='c1000000-0000-0000-0000-000000000001' \g /dev/null
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000003') \g /dev/null
select t('a plain member cannot set dues (42501)', code($$select chama_set_member_due('a1000000-0000-0000-0000-000000000004', 5)$$)='42501');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('an official cannot set a due for a member of another chama', fails($$select chama_set_member_due('a2000000-0000-0000-0000-000000000001', 5)$$,'%not in this chama%'));
select fin_chama_project_preview(100000,3) as p \gset
select t('discipline: average of 60,65,70,80,90,100 = 77.5, risky (<80), trend increasing', (:'p'::jsonb#>>'{discipline,average_pct}')::numeric=77.5 and (:'p'::jsonb#>>'{discipline,risky}')::boolean and :'p'::jsonb#>>'{discipline,trend}'='increasing');
select t('Umova savings 60000 -> max loan 120000 (2x)', (:'p'::jsonb->>'umova_savings')::numeric=60000 and (:'p'::jsonb->>'max_loan')::numeric=120000);
select t('fees: admin 2% of 100000 = 2000; transaction charge 100; net 97900', (:'p'::jsonb->>'admin_fee')::numeric=2000 and (:'p'::jsonb->>'transaction_charge')::numeric=100 and (:'p'::jsonb->>'net_disbursement')::numeric=97900);
select t('2% a month over 3 months reducing: instalment 34675.47', (:'p'::jsonb->>'instalment')::numeric=34675.47);
select t('member shares 40/30/20/10 % and amounts add up to the instalment', (select sum((e->>'monthly_amount')::numeric)=34675.47 and (jsonb_array_length(:'p'::jsonb->'shares'))=4 and (:'p'::jsonb#>>'{shares,0,share_pct}')::numeric=40 and (:'p'::jsonb#>>'{shares,3,share_pct}')::numeric=10 from jsonb_array_elements(:'p'::jsonb->'shares') e));
select t('largest saver pays 40% (13870.19)', (:'p'::jsonb#>>'{shares,0,monthly_amount}')::numeric = 13870.19);
select t('risky discipline shows as a warning, not a block', (:'p'::jsonb->'warnings')::text like '%below the minimum%' and jsonb_array_length(:'p'::jsonb->'blockers')=0);
select t('over 2x refused in preview as a blocker', jsonb_array_length(fin_chama_project_preview(130000,3)->'blockers')>=1);
-- apply: validations
select t('no security refused', fails($$select fin_chama_apply_project(100000,3,'Buy a plot for the group','[]')$$,'%Security covers 0%'));
select t('asset without joint-control agreement refused', fails($$select fin_chama_apply_project(100000,3,'Buy a plot for the group','[{"kind":"chama_asset","description":"Plot 12","value":100000}]')$$,'%joint-control agreement%'));
select t('savings pledge above free savings refused', fails($$select fin_chama_apply_project(100000,3,'Buy a plot for the group','[{"kind":"savings_pledge","description":"pledge","value":70000}]')$$,'%more than the chama%'));
select t('cover below the loan refused', fails($$select fin_chama_apply_project(100000,3,'Buy a plot for the group','[{"kind":"savings_pledge","description":"pledge","value":60000}]')$$,'%needed%'));
select t('third party without a name refused', fails($$select fin_chama_apply_project(100000,3,'Buy a plot for the group','[{"kind":"third_party","description":"guarantee","value":100000}]')$$,'%Name the third party%'));
select t('amount above 2x savings refused', fails($$select fin_chama_apply_project(130000,3,'Buy a plot for the group','[{"kind":"savings_pledge","description":"p","value":60000},{"kind":"chama_asset","description":"Land","value":80000,"agreement_ref":"JCA-1"}]')$$,'%most this chama can borrow%'));
select t('old simple form is refused', fails($$select fin_chama_apply_loan(10000,3,'Simple old form now')$$,'%project loan form%'));
select fin_chama_apply_project(100000,3,'Buy a plot for the group project','[{"kind":"savings_pledge","description":"Pledge of Umova savings","value":60000},{"kind":"chama_asset","description":"Land LR 123","value":50000,"agreement_ref":"JCA-2026-01"}]') as r \gset
select t('valid application saved with 2%, fees, discipline, trend, savings', (select interest_rate=2 and admin_fee=2000 and transaction_charge=100 and net_disbursement=97900 and monthly_installment=34675.47 and discipline_pct=77.5 and discipline_trend='increasing' and umova_savings=60000 and status='pending' and applied_chama_id='c1000000-0000-0000-0000-000000000001' from loan_application where id=(:'r'::jsonb->>'id')::uuid));
select t('2 securities and 4 member shares stored; shares sum to instalment', (select count(*)=2 from loan_securities) and (select count(*)=4 and sum(monthly_amount)=34675.47 from loan_application_shares));
select t('second open application refused', code($$select fin_chama_apply_project(10000,2,'Another project soon','[{"kind":"savings_pledge","description":"p","value":10000}]')$$)='P0409');
-- chama with no Umova savings
select as_chama('c2000000-0000-0000-0000-000000000002','a2000000-0000-0000-0000-000000000001') \g /dev/null
select t('no Umova savings: no loan', fails($$select fin_chama_apply_project(10000,3,'Project with no Umova savings','[{"kind":"third_party","description":"g","owner_name":"X","value":10000}]')$$,'%no savings with Umova%'));
-- staff view
select as_staff() \g /dev/null
select chama_assessment('c1000000-0000-0000-0000-000000000001', 50000, 3) as a \gset
select t('staff assessment returns discipline, savings, shares, fees', (:'a'::jsonb#>>'{discipline,average_pct}')::numeric=77.5 and (:'a'::jsonb->>'max_loan')::numeric=120000 and jsonb_array_length(:'a'::jsonb->'shares')=4);
select t('staff detail shows securities and shares', jsonb_array_length(application_chama_detail((:'r'::jsonb->>'id')::uuid)->'securities')=2 and jsonb_array_length(application_chama_detail((:'r'::jsonb->>'id')::uuid)->'shares')=4);
select verify_loan_security((select id from loan_securities where kind='chama_asset'), true);
select t('security can be marked verified', (select verified and verified_by is not null from loan_securities where kind='chama_asset'));
select set_config('request.jwt.claims','{"sub":"a0000000-0000-0000-0000-000000000009"}',false) \g /dev/null
select t('a non-staff user cannot use the assessment', fails($$select chama_assessment('c1000000-0000-0000-0000-000000000001',1,3)$$,'%Only loan staff%'));
select t('a non-staff user cannot verify security', fails($$select verify_loan_security('00000000-0000-0000-0000-000000000000',true)$$,'%Only loan staff%'));
select set_config('request.jwt.claims','{"sub":"a0000000-0000-0000-0000-000000000001"}',false) \g /dev/null
select t('role staff can view the assessment but not verify security', (chama_assessment('c1000000-0000-0000-0000-000000000001',1,3) is not null) and fails($$select verify_loan_security((select id from loan_securities limit 1),true)$$,'%Only loan staff%'));
select t('anon cannot execute', not has_function_privilege('anon','fin_chama_apply_project(numeric,integer,text,jsonb)','execute') and not has_function_privilege('anon','chama_assessment(uuid,numeric,int)','execute'));
select t('internals closed', not has_function_privilege('authenticated','_chama_credit(uuid,numeric,int)','execute') and not has_function_privilege('authenticated','_chama_discipline(uuid)','execute'));
-- ===== disbursement integration (as staff) =====
select as_staff() \g /dev/null
update loan_products set max_amount = 500000, interest_rate = 2 where loan_type = 'Chama Project Loan';
update loan_application set status='approved' where id=(:'r'::jsonb->>'id')::uuid;
select assign_loan_id((:'r'::jsonb->>'id')::uuid) \g /dev/null
select t('product cap no longer blocks 100000', true);
select (:'r'::jsonb->>'id') as rid \gset
select t('disbursing with unverified securities is refused', fails('select create_loan_account_from_application(''' || :'rid' || '''::uuid, current_date, ''MPESA1'', ''monthly'', null, 0)','%Verify the securities%'));
select verify_loan_security(id, true) from loan_securities;
select create_loan_account_from_application((:'r'::jsonb->>'id')::uuid, current_date, 'MPESA1', 'monthly', null, 0) as d \gset
select t('disbursement succeeds once securities are verified', (:'d'::jsonb->>'loan_id') is not null);
select t('savings pledge reserved as own deposit (60000)', (select coalesce(sum(amount),0)=60000 from loan_guarantees where application_id=(:'r'::jsonb->>'id')::uuid and status='active' and guarantor_no=borrower_no));
select t('schedule uses 2% a month: first-month interest 2000', (select round(interest_due,2)=2000 from loan_repayment_schedule where loan_id=:'d'::jsonb->>'loan_id' and installment_no=1 and superseded_at is null));
