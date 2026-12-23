\set ON_ERROR_STOP 0
-- scratch stand-ins for the My Business + gateway pieces (NOT part of the real project)
create table if not exists umova_finance_link (id uuid default gen_random_uuid() primary key, party_type text, tenant_id uuid, chama_id uuid, claimed_member_no text, finance_member_no text, status text default 'pending');
create or replace function get_current_tenant_id() returns uuid language sql as $$ select nullif(current_setting('t.tenant', true), '')::uuid $$;
create or replace function is_pos_session() returns boolean language sql as $$ select coalesce(current_setting('t.pos', true), '') = 'on' $$;
create or replace function is_pos_owner() returns boolean language sql as $$ select coalesce(current_setting('t.owner', true), '') = 'on' $$;
create or replace function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
\i phase69_erp_loan_apply.sql
\i phase69_erp_loan_apply.sql
create or replace function t(n text, ok boolean) returns void language plpgsql as $$ begin raise notice '% : %', case when ok then 'PASS' else 'FAIL' end, n; end $$;
create or replace function fails(q text, pat text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return sqlerrm like pat; end $$;
create or replace function code(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
insert into members(member_no,name) values ('M100','Wanjiku Traders') on conflict do nothing;
insert into umova_finance_link(party_type,tenant_id,finance_member_no,status) values ('BUSINESS','aaaaaaaa-0000-0000-0000-000000000001','M100','active'),('BUSINESS','aaaaaaaa-0000-0000-0000-000000000002','M002','pending'),('BUSINESS','aaaaaaaa-0000-0000-0000-000000000003','M001','active');
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false), set_config('t.pos','on',false), set_config('t.owner','on',false), set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000001',false) \g /dev/null
select t('options list only Business Working Capital with limit 50000/3 months', (select jsonb_array_length(fin_apply_options())=1 and fin_apply_options()->0->>'loan_type'='Business Working Capital' and (fin_apply_options()->0->>'room')::numeric=50000 and (fin_apply_options()->0->>'max_months')::int=3));
select t('Chama product refused from My Business', fails($$select fin_apply_loan('Chama Project Loan',10000,3,'Shamba project work')$$, '%cannot be applied for%'));
select t('amount above limit refused', fails($$select fin_apply_loan('Business Working Capital',50001,3,'Buy stock for shop')$$, '%most you can ask%'));
select t('amount zero/negative refused', fails($$select fin_apply_loan('Business Working Capital',-5,3,'Buy stock for shop')$$, '%valid amount%'));
select t('fractional cents refused', fails($$select fin_apply_loan('Business Working Capital',1000.555,3,'Buy stock for shop')$$, '%valid amount%'));
select t('months above 3 refused', fails($$select fin_apply_loan('Business Working Capital',20000,4,'Buy stock for shop')$$, '%between 1 and 3%'));
select t('months 0 refused', fails($$select fin_apply_loan('Business Working Capital',20000,0,'Buy stock for shop')$$, '%between 1 and 3%'));
select t('short purpose refused', fails($$select fin_apply_loan('Business Working Capital',20000,3,'abc')$$, '%what the money is for%'));
select fin_apply_loan('Business Working Capital',20000,3,'  Buy stock for the shop  ') as r \gset
select t('valid application recorded, pending, source erp', (select status='pending' and channel='erp' and applied_via='erp' and member_no='M100' and amount=20000 and duration=3 and purpose='Buy stock for the shop' and applied_tenant_id='aaaaaaaa-0000-0000-0000-000000000001' and loan_id is null and interest_rate=10 from loan_application where id = (:'r'::jsonb->>'id')::uuid));
select t('application id looks like APP<year>00001', :'r'::jsonb->>'application_id' = 'APP' || extract(year from now())::int || '00001');
select t('a second open application is refused (P0409)', code($$select fin_apply_loan('Business Working Capital',10000,2,'Second request now')$$) = 'P0409');
select t('options show open_application=true', (fin_apply_options()->0->>'open_application')::boolean);
select t('applier recorded on the application', (select applied_by->>'source'='my_business' and applied_by->>'tenant_id'='aaaaaaaa-0000-0000-0000-000000000001' from loan_application where applied_via='erp' order by created_at limit 1));
select t('my applications lists it', jsonb_array_length(fin_my_erp_applications())=1);
-- another business of the same Finance member does not see it; unlinked / pending-link business is refused
select set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000003',false) \g /dev/null
select t('other business sees none of it', jsonb_array_length(fin_my_erp_applications())=0);
select set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000002',false) \g /dev/null
select t('pending link refused', fails($$select fin_apply_loan('Business Working Capital',10000,2,'Needs a link first')$$, '%No active Umova Finance link%'));
select set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000009',false) \g /dev/null
select t('no link at all refused', fails($$select fin_apply_options()$$, '%No active Umova Finance link%'));
-- not owner / not a POS session
select set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000001',false), set_config('t.owner','off',false) \g /dev/null
select t('cashier/manager refused (42501)', code($$select fin_apply_loan('Business Working Capital',10000,2,'Cashier tries this')$$) = '42501');
select set_config('t.owner','on',false), set_config('t.pos','off',false) \g /dev/null
select t('non-POS session refused (Chama/Finance login) 42501', code($$select fin_apply_loan('Business Working Capital',10000,2,'Not a POS session')$$) = '42501');
select set_config('t.pos','on',false) \g /dev/null
-- limit counts what is already owed; rejected application frees the slot
update loan_application set rejection_reason='Not enough cashflow', rejected_at=now() where id=(:'r'::jsonb->>'id')::uuid;
select t('after rejection a new application is allowed', code($$select fin_apply_loan('Business Working Capital',10000,2,'Try again smaller')$$) = 'ok');
select set_config('request.jwt.claims','',false) \g /dev/null
insert into loan_application (id,member_no,loan_type,amount,duration,status,applied_via,security_type) values ('00000000-0000-0000-0000-0000000000e1','M100','Business Working Capital',40000,3,'approved','staff','Chattels');
update loan_application set status='cancelled', rejected_at=now() where applied_via='erp' and loan_id is null;
insert into loan_account (loan_id,application_id,member_no,loan_type,principal,outstanding_balance,status) values ('BIZ-T1','00000000-0000-0000-0000-0000000000e1','M100','Business Working Capital',40000,40000,'active');
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false) \g /dev/null
select t('room shrinks by what is already owed', (fin_apply_options()->0->>'room')::numeric = 10000);
select t('over remaining room refused by the product limit rule', fails($$select fin_apply_loan('Business Working Capital',10001,2,'More than the room left')$$, '%Limit is%'));
select t('nothing was left behind by the refused one', (select count(*) from loan_application where amount=10001)=0);
select t('exactly the room left is accepted', code($$select fin_apply_loan('Business Working Capital',10000,2,'Exactly the room left')$$) = 'ok');
-- grants
select t('anon cannot execute', not has_function_privilege('anon','fin_apply_loan(text,numeric,integer,text)','execute'));
select t('authenticated can execute apply/options/list', has_function_privilege('authenticated','fin_apply_loan(text,numeric,integer,text)','execute') and has_function_privilege('authenticated','fin_apply_options()','execute') and has_function_privilege('authenticated','fin_my_erp_applications()','execute'));
select t('internals are closed', not has_function_privilege('authenticated','_fin_caller()','execute') and not has_function_privilege('authenticated','_fin_owed(text,text)','execute'));
