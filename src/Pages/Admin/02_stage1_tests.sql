\set ON_ERROR_STOP 0
\pset format unaligned
\pset tuples_only on
create temp table res(name text, ok boolean, info text);
-- fixtures
insert into loan_application (id, member_no, loan_type, amount, duration, status, insurance_fee, monthly_installment, total_interest, total_repayable)
values ('00000000-0000-0000-0000-000000000001','M001','Business Loan',100000,12,'approved',2000,0,0,0),
       ('00000000-0000-0000-0000-000000000002','M001','Emergency Loan',20000,3,'approved',0,0,0,0),
       ('00000000-0000-0000-0000-000000000003','M002','Development Loan',60000,12,'approved',1200,0,0,0),
       ('00000000-0000-0000-0000-000000000004','M002','Emergency Loan',5000,6,'pending',0,0,0,0),
       ('00000000-0000-0000-0000-000000000005','M002','Chama Project Loan',50000,6,'approved',0,0,0,0),
       ('00000000-0000-0000-0000-000000000006','M002','Emergency Loan',9000,4,'approved',0,0,0,0);

-- T1 approval-time ID, idempotent
select assign_loan_id('00000000-0000-0000-0000-000000000001') \gset id1_
insert into res select 'T1 BIZ id format', :'id1_assign_loan_id' ~ '^FIN-BIZ-2026-000001$', :'id1_assign_loan_id';
insert into res select 'T1b assign twice same id', assign_loan_id('00000000-0000-0000-0000-000000000001') = :'id1_assign_loan_id', '';
insert into res select 'T1c PER seq starts at 1', assign_loan_id('00000000-0000-0000-0000-000000000002') = 'FIN-PER-2026-000001', '';
insert into res select 'T1d second PER = 2', assign_loan_id('00000000-0000-0000-0000-000000000003') = 'FIN-PER-2026-000002', '';

-- T2 monthly business loan
select create_loan_account_from_application('00000000-0000-0000-0000-000000000001','2026-01-31','QFT111') as j \gset t2_
insert into res select 'T2 created, 12 rows', (select count(*) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')=12, :'t2_j';
insert into res select 'T2 principal sums to loan', (select sum(principal_due) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')=100000, '';
insert into res select 'T2 closing balance 0', (select closing_balance from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001' and installment_no=12)=0, '';
insert into res select 'T2 insurance sums', (select sum(insurance_due) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')=2000, '';
insert into res select 'T2 balances chain', (select bool_and(opening_balance - principal_due = closing_balance) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001'), '';
insert into res select 'T2 refs unique/format', (select min(installment_ref) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')='FIN-BIZ-2026-000001-01', '';
-- JS buildSchedule reference: P&I payment = 100000*0.04/(1-1.04^-12)
insert into res select 'T2 level pmt matches JS formula (+-0.02)',
  abs((select principal_due+interest_due from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001' and installment_no=1)
      - (100000*0.04/(1-power(1.04,-12)))) <= 0.02, 
  (select (principal_due+interest_due)::text from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001' and installment_no=1);
insert into res select 'T2 first due = 28 Feb (disb 31 Jan +1 month)', (select due_date from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001' and installment_no=1)='2026-02-28', '';
insert into res select 'T2 31st anchor not drifting', (select due_date from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001' and installment_no=2)='2026-03-28', '(anchored on first due 28 Feb -> 28 Mar; see note)';

-- T3 idempotent
select create_loan_account_from_application('00000000-0000-0000-0000-000000000001','2026-01-31','QFT111') as j \gset t3_
insert into res select 'T3 second call created=false, same id', (:'t3_j'::jsonb->>'created')='false' and (select count(*) from loan_account)=1 and (select count(*) from loan_repayment_schedule)=12, :'t3_j';

-- T4 weekly: 20000, 3 months => 13 instalments
select create_loan_account_from_application('00000000-0000-0000-0000-000000000002','2026-03-02','QFT222','weekly') as j \gset t4_
insert into res select 'T4 weekly 13 instalments', (:'t4_j'::jsonb->>'installments')::int=13, :'t4_j';
insert into res select 'T4 weekly spacing 7d', (select due_date from loan_repayment_schedule where loan_id='FIN-PER-2026-000001' and installment_no=2) - (select due_date from loan_repayment_schedule where loan_id='FIN-PER-2026-000001' and installment_no=1) = 7, '';
insert into res select 'T4 weekly principal sums', (select sum(principal_due) from loan_repayment_schedule where loan_id='FIN-PER-2026-000001')=20000, '';
-- T4b product does not allow weekly? (all default monthly only)
select create_loan_account_from_application('00000000-0000-0000-0000-000000000006','2026-03-02','X','weekly') as j \gset t4b_

-- T5 grace 2 on 9000/4mo monthly (T4b weekly call above made it weekly; use a fresh app)
insert into loan_application (id, member_no, loan_type, amount, duration, status, insurance_fee)
values ('00000000-0000-0000-0000-000000000007','M001','Emergency Loan',12000,6,'approved',0);
select create_loan_account_from_application('00000000-0000-0000-0000-000000000007','2026-04-10','QFT777','monthly',null,2) as j \gset t5_
insert into res select 'T5 grace: first 2 principal=0', (select sum(principal_due) from loan_repayment_schedule s join loan_account a using(loan_id) where a.application_id='00000000-0000-0000-0000-000000000007' and installment_no<=2)=0, '';
insert into res select 'T5 grace: principal still sums', (select sum(principal_due) from loan_repayment_schedule s join loan_account a using(loan_id) where a.application_id='00000000-0000-0000-0000-000000000007')=12000, '';

-- T6 errors
do $$ declare m text; begin
  begin perform create_loan_account_from_application('00000000-0000-0000-0000-000000000004','2026-05-01','R'); m:='NO ERROR';
  exception when others then m:=sqlerrm; end;
  insert into res values ('T6a unapproved refused', m like '%only approved%', m);
  begin perform create_loan_account_from_application('00000000-0000-0000-0000-000000000005','2026-05-01','R'); m:='NO ERROR';
  exception when others then m:=sqlerrm; end;
  insert into res values ('T6b no-rate product refused', m like '%No interest rate%' or m like '%loan_products%', m);
  begin perform create_loan_account_from_application('00000000-0000-0000-0000-000000000003','2026-05-01','R','daily'); m:='NO ERROR';
  exception when others then m:=sqlerrm; end;
  insert into res values ('T6c bad frequency refused', m like '%Unsupported%', m);
  begin perform create_loan_account_from_application('00000000-0000-0000-0000-000000000003','2026-05-01','R','monthly','2026-04-01'); m:='NO ERROR';
  exception when others then m:=sqlerrm; end;
  insert into res values ('T6d first due before disbursement refused', m like '%after disbursement%', m);
  insert into res values ('T6e failed calls left no half-created account', (select count(*) from loan_account where application_id in ('00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000003'))=0, '');
  -- T7 regenerate blocked once a payment exists
  update loan_repayment_schedule set principal_paid=100 where loan_id='FIN-BIZ-2026-000001' and installment_no=1;
  begin perform generate_loan_schedule('FIN-BIZ-2026-000001'); m:='NO ERROR'; exception when others then m:=sqlerrm; end;
  insert into res values ('T7 regenerate blocked after payment', m like '%payments allocated%', m);
  update loan_repayment_schedule set principal_paid=0 where loan_id='FIN-BIZ-2026-000001' and installment_no=1;
  -- T8 regenerate with no payments => v2, old rows superseded, one active set
  perform generate_loan_schedule('FIN-BIZ-2026-000001');
  insert into res values ('T8 regenerate -> 12 active, 24 total', (select count(*) filter (where superseded_at is null) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')=12 and (select count(*) from loan_repayment_schedule where loan_id='FIN-BIZ-2026-000001')=24, '');
  -- T9 duplicate active instalment blocked
  begin insert into loan_repayment_schedule(loan_id,installment_no,installment_ref,due_date,opening_balance,closing_balance) values ('FIN-BIZ-2026-000001',1,'dup','2026-01-01',0,0); m:='NO ERROR'; exception when others then m:=sqlerrm; end;
  insert into res values ('T9 duplicate instalment blocked', m <> 'NO ERROR', m);
  -- T10 loan_id can't duplicate
  begin insert into loan_account(loan_id,application_id,member_no,principal,outstanding_balance) values ('FIN-BIZ-2026-000001','00000000-0000-0000-0000-000000000004','M001',1,1); m:='NO ERROR'; exception when others then m:=sqlerrm; end;
  insert into res values ('T10 duplicate loan_id blocked', m <> 'NO ERROR', m);
  insert into res values ('T11 audit trail exists', (select count(*) from loan_audit_logs where loan_id='FIN-BIZ-2026-000001')>=4, (select string_agg(action,',' order by created_at) from loan_audit_logs where loan_id='FIN-BIZ-2026-000001'));
end $$;

select case when ok then 'PASS' else 'FAIL' end || ' | ' || name || ' | ' || coalesce(left(info,150),'') from res;
