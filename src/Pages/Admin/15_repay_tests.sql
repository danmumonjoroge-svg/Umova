\set ON_ERROR_STOP 0
create or replace function t(n text, ok boolean) returns void language plpgsql as $$ begin raise notice '% : %', case when ok then 'PASS' else 'FAIL' end, n; end $$;
create or replace function fails(q text, pat text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return sqlerrm like pat; end $$;
create or replace function code(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create table if not exists umova_finance_link (id uuid default gen_random_uuid() primary key, party_type text, tenant_id uuid, chama_id uuid, claimed_member_no text, finance_member_no text, status text default 'pending');
create table if not exists users (auth_user_id uuid, role text);
create or replace function get_current_tenant_id() returns uuid language sql as $$ select nullif(current_setting('t.tenant', true), '')::uuid $$;
create or replace function is_pos_session() returns boolean language sql as $$ select coalesce(current_setting('t.pos', true), '') = 'on' $$;
create or replace function is_pos_owner() returns boolean language sql as $$ select coalesce(current_setting('t.owner', true), '') = 'on' $$;
\i phase69_erp_loan_apply.sql
\i phase72_staff_roles_see_links.sql
\i phase75_erp_loan_repay.sql
\i phase75_erp_loan_repay.sql
insert into members(member_no,name) values ('M100','Wanjiku Traders'),('M200','Other Traders') on conflict do nothing;
insert into loan_staff values ('11111111-0000-0000-0000-0000000000aa') on conflict do nothing;
delete from umova_finance_link;
insert into umova_finance_link(party_type,tenant_id,finance_member_no,status) values ('BUSINESS','aaaaaaaa-0000-0000-0000-000000000001','M100','active'),('BUSINESS','aaaaaaaa-0000-0000-0000-000000000002','M200','active');
insert into loan_application (id,member_no,loan_type,amount,duration,status,applied_via,security_type) values ('00000000-0000-0000-0000-0000000000f1','M100','Business Working Capital',40000,3,'approved','staff','Chattels'),('00000000-0000-0000-0000-0000000000f2','M200','Business Working Capital',10000,3,'approved','staff','Chattels');
insert into loan_account (loan_id,application_id,member_no,loan_type,principal,outstanding_balance,status,disbursed_at) values
 ('BIZ-R1','00000000-0000-0000-0000-0000000000f1','M100','Business Working Capital',40000,40000,'active',current_date - 20),
 ('BIZ-R2','00000000-0000-0000-0000-0000000000f2','M200','Business Working Capital',10000,10000,'active',current_date - 20);
insert into loan_repayment_schedule (loan_id,installment_no,installment_ref,due_date,principal_due,interest_due,opening_balance,closing_balance) values ('BIZ-R1',1,'BIZ-R1-01',current_date + 10,40000,1000,40000,0),('BIZ-R2',1,'BIZ-R2-01',current_date + 10,10000,500,10000,0);
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false), set_config('t.pos','on',false), set_config('t.owner','on',false), set_config('t.tenant','aaaaaaaa-0000-0000-0000-000000000001',false) \g /dev/null
select fin_report_loan_payment('BIZ-R1', 15000, ' qft5xj2k9p ', current_date - 1, '  paid by till  ') as r \gset
select t('claim saved pending, code upper-cased, note trimmed', (select status='pending' and payment_reference='QFT5XJ2K9P' and note='paid by till' and amount=15000 and member_no='M100' from loan_payment_claims where id=(:'r'::jsonb->>'id')::uuid));
select t('lists as pending to the owner', fin_my_payment_claims('BIZ-R1')->0->>'status'='pending');
select t('same code twice refused (P0409)', code($$select fin_report_loan_payment('BIZ-R1', 15000, 'QFT5XJ2K9P', current_date, null)$$)='P0409');
select t('someone else''s loan refused', fails($$select fin_report_loan_payment('BIZ-R2', 100, 'ABCDEF1234', current_date, null)$$,'%not found on your account%'));
select t('someone else''s loan claims refused', fails($$select fin_my_payment_claims('BIZ-R2')$$,'%not found on your account%'));
select t('zero amount refused', fails($$select fin_report_loan_payment('BIZ-R1', 0, 'ABCDEF1235', current_date, null)$$,'%valid amount%'));
select t('cents beyond 2 places refused', fails($$select fin_report_loan_payment('BIZ-R1', 10.005, 'ABCDEF1236', current_date, null)$$,'%valid amount%'));
select t('bad code refused', fails($$select fin_report_loan_payment('BIZ-R1', 100, 'ab', current_date, null)$$,'%exactly as in your message%'));
select t('future date refused', fails($$select fin_report_loan_payment('BIZ-R1', 100, 'ABCDEF1237', current_date + 2, null)$$,'%cannot be in the future%'));
select t('date before the loan refused', fails($$select fin_report_loan_payment('BIZ-R1', 100, 'ABCDEF1238', current_date - 60, null)$$,'%before the loan%'));
select t('cashier refused', (select set_config('t.owner','off',false)) is not null and code($$select fin_report_loan_payment('BIZ-R1', 100, 'ABCDEF1239', current_date, null)$$)='42501');
select set_config('t.owner','on',false) \g /dev/null
select t('table cannot be written directly by a signed-in user', not has_table_privilege('authenticated','loan_payment_claims','insert'));
-- staff
select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-0000000000aa"}',false) \g /dev/null
select t('staff see the waiting claim with name and balance', (staff_payment_claims()->0->>'name')='Wanjiku Traders' and (staff_payment_claims()->0->>'outstanding')::numeric=40000);
select t('staff reject needs a reason', fails($$select reject_payment_claim((select id from loan_payment_claims limit 1), 'x')$$,'%reason%'));
-- staff records the payment in the Repayment Desk (record_loan_payment): the claim then reads as confirmed
select record_loan_payment('BIZ-R1', 15000, 'mpesa_mpesa', current_date - 1, 'QFT5XJ2K9P', 0, false) \g /dev/null
select t('payment recorded by staff makes claim confirmed for the owner', (select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false)) is not null and fin_my_payment_claims('BIZ-R1')->0->>'status'='confirmed');
select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-0000000000aa"}',false) \g /dev/null
select t('confirmed claim leaves the staff queue', jsonb_array_length(staff_payment_claims())=0);
select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false) \g /dev/null
select t('a code Umova already recorded cannot be reported again', code($$select fin_report_loan_payment('BIZ-R1', 15000, 'QFT5XJ2K9P', current_date, null)$$)='P0409');
select fin_report_loan_payment('BIZ-R1', 500, 'ZZZ111222', current_date, null) as r2 \gset
select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-0000000000aa"}',false) \g /dev/null
select reject_payment_claim((:'r2'::jsonb->>'id')::uuid, 'Code not found on our statement') \g /dev/null
select t('rejected claim shows reason to the owner', (select set_config('request.jwt.claims','{"sub":"99999999-0000-0000-0000-000000000009"}',false)) is not null and (select x->>'reject_reason' from jsonb_array_elements(fin_my_payment_claims('BIZ-R1')) x where x->>'payment_reference'='ZZZ111222')='Code not found on our statement');
select t('rejecting twice refused', (select set_config('request.jwt.claims','{"sub":"11111111-0000-0000-0000-0000000000aa"}',false)) is not null and fails($$select reject_payment_claim((select id from loan_payment_claims where payment_reference='ZZZ111222'),'again please')$$,'%not waiting%'));
select set_config('request.jwt.claims','{"sub":"a0000000-0000-0000-0000-000000000009"}',false) \g /dev/null
select t('non-staff cannot list or reject', code($$select staff_payment_claims()$$)='42501' and code($$select reject_payment_claim(gen_random_uuid(),'nope here')$$)='42501');
select t('anon has no access', not has_function_privilege('anon','fin_report_loan_payment(text,numeric,text,date,text)','execute') and not has_function_privilege('anon','staff_payment_claims()','execute'));
