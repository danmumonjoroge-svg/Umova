\set ON_ERROR_STOP 0
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
create table if not exists chamas (id uuid primary key, name text, license_status text default 'active', license_expiry date);
create table if not exists chama_members (id uuid primary key, chama_id uuid, name text, role text default 'member', status text default 'active');
create table if not exists chama_ledger_entries (id uuid default gen_random_uuid() primary key, chama_id uuid, member_id uuid, account_type text, direction text, amount numeric, created_at timestamptz default now());
create table if not exists chama_loans (id uuid default gen_random_uuid() primary key, chama_id uuid, amount numeric, balance numeric, disbursed boolean default false, status text default 'active');
create table if not exists chama_loan_repayments (id uuid default gen_random_uuid() primary key, chama_id uuid, amount numeric, paid_on date default current_date);
create table if not exists lb_businesses (id uuid primary key default gen_random_uuid(), tenant_id uuid, name text);
create table if not exists umova_finance_link (id uuid default gen_random_uuid() primary key, party_type text, tenant_id uuid, chama_id uuid, claimed_member_no text, finance_member_no text, status text default 'pending', verified_at timestamptz);
create or replace function erp_snapshot(p uuid, f date, t date) returns jsonb language sql as $$ select '{}'::jsonb $$;
alter table loan_application add column if not exists applied_chama_id uuid, add column if not exists applied_tenant_id uuid, add column if not exists applied_by jsonb;
\i phase71_applicant_record.sql
\i phase71_applicant_record.sql
create or replace function t(n text, ok boolean) returns void language plpgsql as $$ begin raise notice '% : %', case when ok then 'PASS' else 'FAIL' end, n; end $$;
create or replace function fails(q text, pat text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return sqlerrm like pat; end $$;
create table if not exists loan_staff (user_id uuid primary key);
insert into loan_staff values ('11111111-0000-0000-0000-000000000001') on conflict do nothing;
insert into members(member_no,name) values ('C100','Umoja Chama'),('B100','Wanjiku Traders') on conflict do nothing;
insert into chamas values ('c1000000-0000-0000-0000-000000000001','Umoja Group','active',null);
insert into chama_members values (gen_random_uuid(),'c1000000-0000-0000-0000-000000000001','A','member','active'),(gen_random_uuid(),'c1000000-0000-0000-0000-000000000001','B','member','active'),(gen_random_uuid(),'c1000000-0000-0000-0000-000000000001','C','member','inactive');
insert into chama_ledger_entries(chama_id,member_id,account_type,direction,amount,created_at) values
 ('c1000000-0000-0000-0000-000000000001','d0000000-0000-0000-0000-000000000001','savings','credit',3000,date_trunc('month',now())-interval '1 month'),
 ('c1000000-0000-0000-0000-000000000001','d0000000-0000-0000-0000-000000000002','savings','credit',2000,now()-interval '10 days'),
 ('c1000000-0000-0000-0000-000000000001','d0000000-0000-0000-0000-000000000002','savings','debit',500,now()-interval '5 days'),
 ('c1000000-0000-0000-0000-000000000001','d0000000-0000-0000-0000-000000000002','shares','credit',1000,now()-interval '3 days'),
 ('c9000000-0000-0000-0000-000000000009','d0000000-0000-0000-0000-000000000009','savings','credit',999999,now());
insert into chama_loans(chama_id,amount,balance,disbursed,status) values ('c1000000-0000-0000-0000-000000000001',20000,5000,true,'active'),('c1000000-0000-0000-0000-000000000001',10000,10000,true,'defaulted'),('c1000000-0000-0000-0000-000000000001',9000,9000,false,'active');
insert into chama_loan_repayments(chama_id,amount,paid_on) values ('c1000000-0000-0000-0000-000000000001',1500,current_date-3),('c1000000-0000-0000-0000-000000000001',700,current_date-400);
insert into lb_businesses values ('b1000000-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001','Shop One'),('b2000000-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000001','Shop Two'),('b3000000-0000-0000-0000-000000000003','aaaaaaaa-0000-0000-0000-000000000009','Someone Else');
insert into umova_finance_link(party_type,tenant_id,finance_member_no,status) values ('BUSINESS','aaaaaaaa-0000-0000-0000-000000000001','B100','active');
insert into loan_application (id,member_no,loan_type,amount,status,applied_via,applied_tenant_id,applied_by) values ('00000000-0000-0000-0000-0000000000b1','B100','Business Working Capital',10000,'pending','erp','aaaaaaaa-0000-0000-0000-000000000001','{"source":"my_business"}');
insert into loan_application (id,member_no,loan_type,amount,status,applied_via,applied_chama_id) values ('00000000-0000-0000-0000-0000000000c1','C100','Chama Project Loan',10000,'pending','erp','c1000000-0000-0000-0000-000000000001');
insert into loan_application (id,member_no,loan_type,amount,status) values ('00000000-0000-0000-0000-0000000000d1','B100','Business Working Capital',5000,'pending');
select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-000000000001"}',false) \g /dev/null
select t('business application: kind business with ONLY its own businesses', (applicant_party('00000000-0000-0000-0000-0000000000b1')->>'kind')='business' and jsonb_array_length(applicant_party('00000000-0000-0000-0000-0000000000b1')->'businesses')=2 and applicant_party('00000000-0000-0000-0000-0000000000b1')->>'via'='applied_from_erp');
select t('chama application: kind chama with name', (applicant_party('00000000-0000-0000-0000-0000000000c1')->>'kind')='chama' and applicant_party('00000000-0000-0000-0000-0000000000c1')->>'chama_name'='Umoja Group');
select t('staff-entered application found through the verified link', applicant_party('00000000-0000-0000-0000-0000000000d1')->>'via'='verified_link' and jsonb_array_length(applicant_party('00000000-0000-0000-0000-0000000000d1')->'businesses')=2);
select chama_snapshot('c1000000-0000-0000-0000-000000000001', current_date-60, current_date) as s \gset
select t('members: 2 active of 3', (:'s'::jsonb->>'members_active')::int=2 and (:'s'::jsonb->>'members_total')::int=3);
select t('ledger all time excludes other chama; savings net 4500', (:'s'::jsonb#>>'{ledger_all_time,savings,net}')::numeric=4500 and (:'s'::jsonb#>>'{ledger_all_time,savings,out}')::numeric=500);
select t('period credits only count the period (older month excluded if outside)', (:'s'::jsonb#>>'{credits_in_period,savings}')::numeric>=2000 and (:'s'::jsonb#>>'{credits_in_period,shares}')::numeric=1000);
select t('contributors in period = 1 distinct member and own loans counted: issued 2, outstanding 5000, defaulted 10000', (:'s'::jsonb->>'contributors_in_period')::int>=1 and (:'s'::jsonb->>'own_loans_issued_count')::int=2 and (:'s'::jsonb->>'own_loans_outstanding')::numeric=5000 and (:'s'::jsonb->>'own_loans_defaulted')::numeric=10000);
select t('undisbursed loan not counted; old repayment outside period excluded', (:'s'::jsonb->>'own_repayments_in_period')::numeric=1500 and (:'s'::jsonb->>'own_loans_issued_total')::numeric=30000);
select t('states what is not available', jsonb_array_length(:'s'::jsonb->'not_available')>=1);
select t('bad period refused', fails($$select chama_snapshot('c1000000-0000-0000-0000-000000000001', current_date, current_date-5)$$,'%valid period%'));
select t('unknown chama refused', fails($$select chama_snapshot('c5000000-0000-0000-0000-000000000005', current_date-5, current_date)$$,'%not found%'));
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000001"}',false) \g /dev/null
select t('non-staff refused: party', fails($$select applicant_party('00000000-0000-0000-0000-0000000000b1')$$,'%Only loan staff%'));
select t('non-staff refused: chama snapshot', fails($$select chama_snapshot('c1000000-0000-0000-0000-000000000001', current_date-60, current_date)$$,'%Only loan staff%'));
select t('non-staff refused: history', fails($$select applicant_umova_history('B100')$$,'%Only loan staff%'));
select t('anon cannot execute', not has_function_privilege('anon','chama_snapshot(uuid,date,date)','execute') and not has_function_privilege('anon','applicant_party(uuid)','execute'));
