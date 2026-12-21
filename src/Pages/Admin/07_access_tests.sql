\set ON_ERROR_STOP 1
update members set auth_user_id = '00000000-0000-0000-0000-00000000000a' where member_no = 'C2';
insert into loan_staff values ('00000000-0000-0000-0000-00000000000f');
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('t.uid', true),'')::uuid $$;
grant usage on schema public, auth to authenticated;
grant select on loan_repayment_schedule, loan_account to authenticated;
set t.uid = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select 'member sees only own schedule', count(*) > 0 and bool_and(owns_loan(loan_id)) from loan_repayment_schedule;
do $$ begin
  perform record_loan_payment((select loan_id from loan_account where member_no = my_member_no()), 10, 'bank_bank', current_date, 'hack');
  raise exception 'FAIL';
exception when others then if sqlerrm <> 'Only loan staff can do this' then raise; end if; end $$;
select 'member cannot post a payment', true;
set t.uid = '00000000-0000-0000-0000-00000000000f';
select 'staff can post', record_loan_payment(loan_id, 10, 'bank_bank', current_date, 'ok1') is not null from loan_account where loan_type = 'Business Working Capital';
