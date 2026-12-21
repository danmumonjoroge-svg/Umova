\set ON_ERROR_STOP 1
insert into members values ('B1','Borrower'),('G9','Guarantor');
insert into general_ledger(member_no,debit_account_id,credit_account_id,amount) values ('B1',1000,1018,30000),('G9',1000,1018,100000);
insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type) values
 ('00000000-0000-0000-0000-0000000000c1','B1','Development Loan',90000,12,'approved','Guarantor');
select assign_loan_id('00000000-0000-0000-0000-0000000000c1') as old \gset
do $$ begin perform create_loan_account_from_application('00000000-0000-0000-0000-0000000000c1',current_date,'D1');
  raise exception 'FAIL uncovered'; exception when others then if sqlerrm not like '%cover short%' then raise; end if; end $$;
select add_guarantee('00000000-0000-0000-0000-0000000000c1','G9',60000) \g /dev/null
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000c1',current_date,'D1') \g /dev/null
select 'cover = own 30k + guarantor 60k', sum(amount)=90000 from loan_guarantees where status='active';
select record_loan_payment(:'old',5000,'bank_bank',current_date,'P1') \g /dev/null
select 'cover unchanged after repayment', sum(amount)=90000 from loan_guarantees where status='active';
insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type) values
 ('00000000-0000-0000-0000-0000000000c2','B1','Development Loan',80000,12,'approved','Guarantor');
do $$ begin perform request_refinance('00000000-0000-0000-0000-0000000000c2',(select loan_id from loan_account));
  raise exception 'FAIL 50'; exception when others then if sqlerrm not like '%above 50%' then raise; end if; end $$;
select 'restructure preview changes nothing', adjust_loan(:'old','restructure',24,current_date+30,2,'ok') is not null and count(*)=12 from loan_repayment_schedule;
select adjust_loan(:'old','restructure',24,current_date+30,2,'approved',false) \g /dev/null
select 'new schedule sums to balance', sum(principal_due-principal_paid)=(select outstanding_balance from loan_account) and count(*)=24 from loan_repayment_schedule where superseded_at is null;
select record_loan_payment(:'old',(select outstanding_balance-40000 from loan_account)+(select sum(interest_due+insurance_due) from loan_repayment_schedule where superseded_at is null and installment_no<=14),'bank_bank',current_date,'P2') \g /dev/null
select assign_loan_id('00000000-0000-0000-0000-0000000000c2') \g /dev/null
select request_refinance('00000000-0000-0000-0000-0000000000c2',:'old') \g /dev/null
select add_guarantee('00000000-0000-0000-0000-0000000000c2','G9',50000) \g /dev/null
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000c2',current_date,'D2') \g /dev/null
select 'old refinanced, new cover 80k only', (select status from loan_account where loan_id=:'old')='refinanced' and sum(amount)=80000 from loan_guarantees where status='active';
select 'settlement recorded', settled_principal>0 and interest_change<0 from loan_adjustments where kind='refinance';
