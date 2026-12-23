\set ON_ERROR_STOP 0
-- scratch stand-ins (NOT part of the real project)
create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql stable as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub' $$;
drop function auth.uid();
create or replace function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
create table if not exists chamas (id uuid primary key, name text, license_status text default 'active', license_expiry date);
create table if not exists chama_members (id uuid primary key, chama_id uuid, name text, role text default 'member', status text default 'active');
create or replace function is_chama_licensed(p uuid) returns boolean language sql stable as $$ select license_status='active' and (license_expiry is null or license_expiry>=current_date) from chamas where id=p $$;
create table if not exists umova_finance_link (id uuid default gen_random_uuid() primary key, party_type text, tenant_id uuid, chama_id uuid, claimed_member_no text, finance_member_no text, status text default 'pending', note text, requested_by uuid, requested_at timestamptz default now(), constraint pt check (party_type in ('BUSINESS','CHAMA')));
\i phase70_chama_apply.sql
\i phase70_chama_apply.sql
create or replace function t(n text, ok boolean) returns void language plpgsql as $$ begin raise notice '% : %', case when ok then 'PASS' else 'FAIL' end, n; end $$;
create or replace function fails(q text, pat text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return sqlerrm like pat; end $$;
create or replace function code(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create or replace function as_chama(c text, mem text) returns void language sql as $$
  select set_config('request.jwt.claims', case when c is null then '' else jsonb_build_object('sub','99999999-0000-0000-0000-000000000001','app_metadata',jsonb_build_object('chama_id',c,'chama_user_id','77777777-0000-0000-0000-000000000001','chama_member_id',mem))::text end, false) $$;
insert into members(member_no,name) values ('C100','Umoja Chama') on conflict do nothing;
insert into chamas values ('c1000000-0000-0000-0000-000000000001','Umoja Group','active',null),('c2000000-0000-0000-0000-000000000002','Expired Group','expired',null),('c3000000-0000-0000-0000-000000000003','Unlinked Group','active',null),('c4000000-0000-0000-0000-000000000004','umoja   group','active',null);
insert into chama_members values ('a1000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000001','Chair','chairperson','active'),
 ('a1000000-0000-0000-0000-000000000002','c1000000-0000-0000-0000-000000000001','Plain','member','active'),
 ('a1000000-0000-0000-0000-000000000003','c1000000-0000-0000-0000-000000000001','Gone','treasurer','inactive'),
 ('a2000000-0000-0000-0000-000000000001','c2000000-0000-0000-0000-000000000002','Chair2','chairperson','active'),
 ('a3000000-0000-0000-0000-000000000001','c3000000-0000-0000-0000-000000000003','Chair3','chairperson','active');
insert into umova_finance_link(party_type,chama_id,finance_member_no,status) values ('CHAMA','c1000000-0000-0000-0000-000000000001','C100','active'),('CHAMA','c2000000-0000-0000-0000-000000000002','C100','active');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('options: Chama Project Loan, limit 100000, 3 months, chama name', (fin_chama_apply_options()->0->>'loan_type')='Chama Project Loan' and (fin_chama_apply_options()->0->>'room')::numeric=100000 and (fin_chama_apply_options()->0->>'max_months')::int=3 and fin_chama_apply_options()->0->>'chama_name'='Umoja Group');
select t('over limit refused', fails($$select fin_chama_apply_loan(100001,3,'Buy land for project')$$,'%most you can ask%'));
select t('months above 3 refused', fails($$select fin_chama_apply_loan(50000,4,'Buy land for project')$$,'%between 1 and 3%'));
select t('short purpose refused', fails($$select fin_chama_apply_loan(50000,3,'abc')$$,'%what the money%'));
select fin_chama_apply_loan(60000,3,' Buy land for the group project ') as r \gset
select t('recorded: pending, erp, chama name, finance member, chama id', (select status='pending' and channel='erp' and applied_via='erp' and member_no='C100' and chama_name='Umoja Group' and applied_chama_id='c1000000-0000-0000-0000-000000000001' and amount=60000 and duration=3 and purpose='Buy land for the group project' and loan_id is null from loan_application where id=(:'r'::jsonb->>'id')::uuid));
select t('second open application refused (P0409)', code($$select fin_chama_apply_loan(10000,2,'Another project here')$$)='P0409');
select t('applier recorded on the application', (select applied_by->>'source'='chama' and applied_by->>'chama_member_id'='a1000000-0000-0000-0000-000000000001' from loan_application where applied_via='erp' order by created_at limit 1));
select t('list shows it', jsonb_array_length(fin_chama_applications())=1);
-- identity checks
select as_chama(null,null) \g /dev/null
select t('no claims refused (42501)', code($$select fin_chama_apply_options()$$)='42501');
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000001"}',false) \g /dev/null
select t('signed-in user without chama claims refused', code($$select fin_chama_apply_loan(10000,2,'No chama claims here')$$)='42501');
select set_config('request.jwt.claims',jsonb_build_object('sub','99999999-0000-0000-0000-000000000001','user_metadata',jsonb_build_object('chama_id','c1000000-0000-0000-0000-000000000001','chama_member_id','a1000000-0000-0000-0000-000000000001'))::text,false) \g /dev/null
select t('claims in user_metadata (user-writable) are ignored', code($$select fin_chama_apply_options()$$)='42501');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000002') \g /dev/null
select t('plain member refused (42501)', code($$select fin_chama_apply_loan(10000,2,'A member tries this')$$)='42501');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000003') \g /dev/null
select t('removed official refused', code($$select fin_chama_apply_options()$$)='42501');
select as_chama('c1000000-0000-0000-0000-000000000001','a3000000-0000-0000-0000-000000000001') \g /dev/null
select t('member id from another chama refused', code($$select fin_chama_apply_options()$$)='42501');
select as_chama('c2000000-0000-0000-0000-000000000002','a2000000-0000-0000-0000-000000000001') \g /dev/null
select t('expired licence refused', code($$select fin_chama_apply_options()$$)='42501');
select as_chama('c3000000-0000-0000-0000-000000000003','a3000000-0000-0000-0000-000000000001') \g /dev/null
select t('not linked refused', fails($$select fin_chama_apply_options()$$,'%No active Umova Finance link%'));
select t('link status none, official', chama_finance_link()->>'status'='none' and (chama_finance_link()->>'is_official')::boolean);
select chama_request_finance_link(' C555 ','We are Unlinked Group') as lk \gset
select t('link request created pending with party CHAMA', (select status='pending' and party_type='CHAMA' and claimed_member_no='C555' and chama_id='c3000000-0000-0000-0000-000000000003' from umova_finance_link where id=(:'lk'::jsonb->>'id')::uuid));
select t('duplicate link request refused', fails($$select chama_request_finance_link('C555','again')$$,'%already exists%'));
select t('still not usable until staff verify', fails($$select fin_chama_apply_options()$$,'%No active Umova Finance link%'));
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000002') \g /dev/null
select t('plain member cannot request a link', code($$select chama_request_finance_link('C1','x')$$)='42501');
-- limits are per chama NAME (spaces/case ignored), counting what is owed
update loan_application set rejected_at=now(), rejection_reason='Not now' where applied_via='erp';
select set_config('request.jwt.claims','',false) \g /dev/null
insert into loan_application (id,member_no,loan_type,chama_name,amount,duration,status,applied_via,security_type) values ('00000000-0000-0000-0000-0000000000f1','C100','Chama Project Loan','UMOJA GROUP',90000,3,'approved','staff','Chattels');
insert into loan_account (loan_id,application_id,member_no,loan_type,principal,outstanding_balance,status) values ('CHA-T1','00000000-0000-0000-0000-0000000000f1','C100','Chama Project Loan',90000,90000,'active');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('room shrinks by what the chama owes', (fin_chama_apply_options()->0->>'room')::numeric=10000);
select t('over remaining room refused', fails($$select fin_chama_apply_loan(10001,2,'More than the room left')$$,'%Limit is%'));
select t('refused one left nothing behind', (select count(*) from loan_application where amount=10001)=0);
select t('exactly the room left accepted', code($$select fin_chama_apply_loan(10000,2,'Exactly the room left')$$)='ok');
-- a different chama with a similar name is a different chama in claims but same loan key: shared limit is the intended rule
select t('anon cannot execute', not has_function_privilege('anon','fin_chama_apply_loan(numeric,integer,text)','execute'));
select t('authenticated can execute public functions', has_function_privilege('authenticated','fin_chama_apply_loan(numeric,integer,text)','execute') and has_function_privilege('authenticated','chama_request_finance_link(text,text)','execute'));
select t('internals closed', not has_function_privilege('authenticated','_fin_chama_caller()','execute') and not has_function_privilege('authenticated','_chama_claims()','execute'));
