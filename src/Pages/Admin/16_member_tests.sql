\set ON_ERROR_STOP 0
\i phase77_chama_member_loan.sql
\i phase77_chama_member_loan.sql
insert into general_ledger(member_no,credit_account_id,debit_account_id,amount) values ('C100',1018,null,100000);
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000003') \g /dev/null
select fin_member_loan_preview(50000,3) as pv \gset
select t('preview: own 20000 gap 30000', (:'pv'::jsonb->>'own_pledge')::numeric=20000 and (:'pv'::jsonb->>'guarantee_gap')::numeric=30000);
select t('preview fees 1000 + tx 100', (:'pv'::jsonb->>'admin_fee')::numeric=1000 and (:'pv'::jsonb->>'transaction_charge')::numeric=100);
-- validation
select t('only 1 guarantor refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":30000}]')$$,'%exactly 2%'));
select t('guarantor over free savings refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":45000},{"member_id":"a1000000-0000-0000-0000-000000000002","amount":1000}]')$$,'%free savings%'));
select t('same guarantor twice refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":15000},{"member_id":"a1000000-0000-0000-0000-000000000001","amount":15000}]')$$,'%2 different%'));
select t('borrower as guarantor refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000003","amount":15000},{"member_id":"a1000000-0000-0000-0000-000000000001","amount":15000}]')$$,'%2 different%'));
select t('guarantors below gap refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":10000},{"member_id":"a1000000-0000-0000-0000-000000000002","amount":10000}]')$$,'%needed above%'));
select t('no mode refused', fails($$select fin_member_loan_apply(50000,3,'stock for shop','','[]')$$,'%Choose how%'));
-- apply with 2 members
select fin_member_loan_apply(50000,3,'stock for shop','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":15000},{"member_id":"a1000000-0000-0000-0000-000000000002","amount":15000}]') as r \gset
select t('applied, awaiting guarantors', (select status='pending' and workflow_status='awaiting_guarantor' and own_pledge=20000 and guarantee_gap=30000 and loan_type='Chama Member Loan' from loan_application where id=(:'r'::jsonb->>'id')::uuid));
select t('own accepted, 2 requested', (select count(*) filter (where status='accepted')=1 and count(*) filter (where status='requested')=2 from chama_member_pledges where application_id=(:'r'::jsonb->>'id')::uuid));
select t('second open application refused', fails($$select fin_member_loan_apply(10000,3,'another thing','members','[]')$$,'%'));
select as_staff() \g /dev/null
select t('approval before consent refused', fails(format('update loan_application set status=%L where id=%L','approved',:'r'::jsonb->>'id'),'%Not all guarantees%'));
-- guarantor answers
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000004') \g /dev/null
select t('non-guarantor sees no requests', jsonb_array_length(chama_member_pledge_requests())=0);
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('chair sees 1 request', jsonb_array_length(chama_member_pledge_requests())=1);
select (chama_member_pledge_requests()->0->>'id') as p1 \gset
select chama_member_answer_pledge(:'p1'::uuid, true) \g /dev/null
select t('chair free savings reduced by 15000', _member_free('a1000000-0000-0000-0000-000000000001')=25000);
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000004') \g /dev/null
select t('non-guarantor cannot answer', code(format('select chama_member_answer_pledge(%L, true)', :'p1'))<>'ok');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000002') \g /dev/null
select (chama_member_pledge_requests()->0->>'id') as p2 \gset
select chama_member_answer_pledge(:'p2'::uuid, true) \g /dev/null
select t('both accepted -> workflow pending', (select workflow_status='pending' from loan_application where id=(:'r'::jsonb->>'id')::uuid));
-- staff approve + disburse
select as_staff() \g /dev/null
select t('staff detail shows pledges', jsonb_array_length(application_member_loan_detail((:'r'::jsonb->>'id')::uuid)->'pledges')=3);
update loan_application set status='approved' where id=(:'r'::jsonb->>'id')::uuid;
select assign_loan_id((:'r'::jsonb->>'id')::uuid) \g /dev/null
select t('approved', (select status='approved' from loan_application where id=(:'r'::jsonb->>'id')::uuid));
select create_loan_account_from_application((:'r'::jsonb->>'id')::uuid, current_date, 'MPESA77', 'monthly', null, 0) as d \gset
select t('loan disbursed', exists(select 1 from loan_account where application_id=(:'r'::jsonb->>'id')::uuid));
-- borrower view and report
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000003') \g /dev/null
select t('borrower sees loan and schedule', (chama_member_loans()->0->'loan'->>'loan_id') is not null and jsonb_array_length(chama_member_loans()->0->'loan'->'schedule')=3);
select (chama_member_loans()->0->'loan'->>'loan_id') as lid \gset
select chama_member_report_payment(:'lid', 17000, 'MBR77ABC1', current_date, 'part') as cr \gset
select t('report pending', chama_member_loans()->0->'loan'->'claims'->0->>'status'='pending');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000004') \g /dev/null
select t('other member cannot report on it', code(format('select chama_member_report_payment(%L, 100, %L, current_date, null)', :'lid','MBR77ZZZ1'))<>'ok');
select as_staff() \g /dev/null
select t('staff see report', exists (select 1 from jsonb_array_elements(staff_payment_claims()) e where e->>'payment_reference'='MBR77ABC1'));
-- decline path
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000004') \g /dev/null
select fin_member_loan_apply(20000,3,'school fees','members','[{"member_id":"a1000000-0000-0000-0000-000000000001","amount":5000},{"member_id":"a1000000-0000-0000-0000-000000000002","amount":5000}]') as r2 \gset
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000002') \g /dev/null
select chama_member_answer_pledge((chama_member_pledge_requests()->0->>'id')::uuid, false) \g /dev/null
select t('decline rejects application', (select rejected_at is not null from loan_application where id=(:'r2'::jsonb->>'id')::uuid));
select t('declined pledge released', _member_free('a1000000-0000-0000-0000-000000000001')=25000 or _member_pledged('a1000000-0000-0000-0000-000000000004')=0);
-- chama_umova mode
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000004') \g /dev/null
select fin_member_loan_apply(20000,3,'school fees','chama_umova','[]') as r3 \gset
select t('umova mode awaiting officials', (select workflow_status='awaiting_guarantor' and guarantee_mode='chama_umova' from loan_application where id=(:'r3'::jsonb->>'id')::uuid));
select t('borrower cannot approve own', code(format('select chama_official_answer_member_loan(%L,true)', :'r3'::jsonb->>'id'))<>'ok');
select as_chama('c1000000-0000-0000-0000-000000000003','a1000000-0000-0000-0000-000000000003') \g /dev/null
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000003') \g /dev/null
select t('plain member cannot approve', code(format('select chama_official_answer_member_loan(%L,true)', :'r3'::jsonb->>'id'))<>'ok');
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001') \g /dev/null
select t('official sees it', jsonb_array_length(chama_official_member_loans())=1);
select chama_official_answer_member_loan((:'r3'::jsonb->>'id')::uuid, true) \g /dev/null
select t('chair alone not enough', (select workflow_status='awaiting_guarantor' from loan_application where id=(:'r3'::jsonb->>'id')::uuid));
select as_chama('c1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000002') \g /dev/null
select chama_official_answer_member_loan((:'r3'::jsonb->>'id')::uuid, true) \g /dev/null
select t('chair + treasurer ready', (select workflow_status='pending' from loan_application where id=(:'r3'::jsonb->>'id')::uuid));
select as_staff() \g /dev/null
update loan_application set status='approved' where id=(:'r3'::jsonb->>'id')::uuid;
select assign_loan_id((:'r3'::jsonb->>'id')::uuid) \g /dev/null
select create_loan_account_from_application((:'r3'::jsonb->>'id')::uuid, current_date, 'MPESA78', 'monthly', null, 0) \g /dev/null
select t('umova gap reserved in loan_guarantees', exists(select 1 from loan_guarantees where application_id=(:'r3'::jsonb->>'id')::uuid and amount=10000));
select t('anon no access', not has_function_privilege('anon','fin_member_loan_apply(numeric,int,text,text,jsonb)','execute') and not has_function_privilege('anon','chama_member_loans()','execute'));
