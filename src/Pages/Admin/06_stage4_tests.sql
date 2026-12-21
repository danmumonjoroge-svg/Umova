\set ON_ERROR_STOP 1
insert into members values ('C1','A'),('C2','B');
insert into general_ledger(member_no,debit_account_id,credit_account_id,amount) values ('C1',1000,1018,200000),('C2',1000,1018,200000);
insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type,chama_name) values
 ('00000000-0000-0000-0000-0000000000d1','C1','Chama Project Loan',70000,3,'approved','Deposits','Umoja Group'),
 ('00000000-0000-0000-0000-0000000000d2','C2','Chama Project Loan',40000,3,'approved','Deposits',' umoja  group'),
 ('00000000-0000-0000-0000-0000000000d3','C1','Business Working Capital',50000,4,'approved','Deposits',null),
 ('00000000-0000-0000-0000-0000000000d4','C2','Business Working Capital',50000,3,'approved','Deposits',null);
select assign_loan_id('00000000-0000-0000-0000-0000000000d1') \g /dev/null
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000d1',current_date,'C-1') \g /dev/null
do $$ declare bad int := 0; begin
  begin perform assign_loan_id('00000000-0000-0000-0000-0000000000d2'); exception when others then if sqlerrm like 'Limit is%' then bad:=bad+1; end if; end;
  begin perform assign_loan_id('00000000-0000-0000-0000-0000000000d3'); exception when others then if sqlerrm like '%within%' then bad:=bad+1; end if; end;
  if bad<>2 then raise exception 'FAIL %', bad; end if;
end $$;
select 'chama cap and 3-month term enforced', true;
select save_assessment('00000000-0000-0000-0000-0000000000d4','manual',current_date-30,current_date,null,100000,0,null) as aid \gset
select verify_assessment(:'aid', true, 'ok') \g /dev/null
select assign_loan_id('00000000-0000-0000-0000-0000000000d4') \g /dev/null
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000d4',current_date,'C-4') \g /dev/null
select 'working capital 50k at 10% disburses', interest_rate=10 and principal=50000 from loan_account where member_no='C2';
