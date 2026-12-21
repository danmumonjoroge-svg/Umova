-- Run after 00, 01, phase60, phase61 on an empty database.
\set ON_ERROR_STOP 1
insert into loan_application (id, member_no, loan_type, amount, duration, status, insurance_fee)
values ('00000000-0000-0000-0000-0000000000a1','M001','Business Loan',100000,12,'approved',1200);
select assign_loan_id('00000000-0000-0000-0000-0000000000a1') as id \gset
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000a1', current_date - 100, 'D1', 'monthly', current_date - 70) \g /dev/null
select refresh_loan_arrears();
create temp table t as select total_due, insurance_due, interest_due from loan_repayment_schedule where loan_id=:'id' and installment_no=1;

select 'three instalments overdue', count(*)=3 from loan_repayment_schedule where status='in_arrears';
select 'days overdue = 70', days_overdue=70 from loan_arrears_summary;
select 'dry run writes nothing', (record_loan_payment(:'id',500,'bank_bank',current_date,'',0,true)->>'insurance')::numeric=100 and (select count(*)=0 from loan_payments);
select 'order: insurance then interest', (j->>'insurance')::numeric=100 and (j->>'interest')::numeric=400 and (j->>'principal')::numeric=0
  from (select record_loan_payment(:'id',500,'mpesa_mpesa',current_date,'abc1',30) j) x;
select 'partial overdue stays in arrears', status='in_arrears' from loan_repayment_schedule where installment_no=1;
select 'same reference does not pay twice', (record_loan_payment(:'id',500,'mpesa_mpesa',current_date,'ABC1')->>'created')='false' and (select sum(total_paid)=500 from loan_repayment_schedule);
select 'clears oldest first', record_loan_payment(:'id',(select total_due-500 from t),'bank_mpesa',current_date,'abc2') is not null;
select 'instalment 1 paid, age moves on', (select status='paid' from loan_repayment_schedule where installment_no=1) and days_overdue < 70 and days_overdue > 0 from loan_arrears_summary;
select 'charge not allocated', (select sum(total_paid) from loan_repayment_schedule)=(select sum(amount) from loan_payments);
do $$ declare id text := (select loan_id from loan_account); bad int := 0; begin
  begin perform record_loan_payment(id,99999999,'bank_bank',current_date,'x1'); exception when others then bad:=bad+1; end;
  begin perform record_loan_payment(id,10,'cash',current_date,'x2'); exception when others then bad:=bad+1; end;
  begin perform record_loan_payment(id,10,'bank_bank',current_date+1,'x3'); exception when others then bad:=bad+1; end;
  begin perform record_loan_payment(id,10,'bank_bank',current_date,'abc1'); exception when others then bad:=bad+1; end;
  if bad<>4 then raise exception 'FAIL refusals %', bad; end if;
  raise notice 'refusals ok';
end $$;
select record_loan_payment(:'id', (select sum(total_due-total_paid) from loan_repayment_schedule), 'bank_bank', current_date, 'final') \g /dev/null
select 'full settlement completes loan', status='completed' and outstanding_balance=0 and arrears_days=0 from loan_account;
select 'retry preview works on completed loan', (record_loan_payment(loan_id,(select amount from loan_payments where payment_reference='FINAL'),'bank_bank',current_date,'final',0,true)->>'created')='false' from loan_account;
