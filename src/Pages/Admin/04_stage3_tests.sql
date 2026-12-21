\set ON_ERROR_STOP 1
insert into members values ('G1','Guarantor') on conflict do nothing;
insert into general_ledger(member_no,debit_account_id,credit_account_id,amount) values ('G1',1000,1018,10000);
insert into loan_application (id, member_no, loan_type, amount, status) values
 ('00000000-0000-0000-0000-0000000000b1','M001','Emergency Loan',5000,'pending'),
 ('00000000-0000-0000-0000-0000000000b2','M002','Emergency Loan',5000,'pending');
select add_guarantee('00000000-0000-0000-0000-0000000000b1','G1',6000) \g /dev/null
select 'capacity reduced', (guarantor_capacity('G1')->>'available')::numeric = 4000;
do $$ declare bad int := 0; begin
  begin perform add_guarantee('00000000-0000-0000-0000-0000000000b1','G1',100); exception when others then bad:=bad+1; end;
  begin perform add_guarantee('00000000-0000-0000-0000-0000000000b2','G1',4001); exception when others then bad:=bad+1; end;
  begin insert into general_ledger(member_no,debit_account_id,credit_account_id,amount) values ('G1',1018,1000,4001); exception when others then bad:=bad+1; end;
  begin perform replace_guarantor((select id from loan_guarantees),'NOBODY','x'); exception when others then bad:=bad+1; end;
  if bad<>4 then raise exception 'FAIL %', bad; end if;
end $$;
select 'duplicate, over-limit, withdrawal, bad replacement refused; old guarantee kept', count(*)=1 from loan_guarantees where status='active';
insert into general_ledger(member_no,debit_account_id,credit_account_id,amount) values ('G1',1018,1000,4000);
select 'free deposits can be withdrawn', (guarantor_capacity('G1')->>'deposits')::numeric = 6000;
update loan_application set status='rejected' where id='00000000-0000-0000-0000-0000000000b1';
select 'released on rejection', (guarantor_capacity('G1')->>'reserved')::numeric = 0;
