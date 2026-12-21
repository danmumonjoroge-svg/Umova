\set ON_ERROR_STOP 1
reset role; reset t.uid;
create type lb_stock_status as enum ('NORMAL','LOW','DEAD'); create type lb_sale_status as enum ('DRAFT','COMPLETED','VOIDED');
create table lb_inventory (business_id uuid, quantity numeric, reserved_quantity numeric default 0, average_cost numeric, last_movement_at timestamptz, stock_status lb_stock_status default 'NORMAL');
create table lb_sales (business_id uuid, total_amount numeric, status lb_sale_status, completed_at timestamptz);
insert into lb_inventory values ('11111111-1111-1111-1111-111111111111',100,10,200,now(),'NORMAL'),   -- 18,000 eligible
  ('11111111-1111-1111-1111-111111111111',50,0,100,now()-interval '200 days','NORMAL'),             -- stale 5,000
  ('11111111-1111-1111-1111-111111111111',10,0,100,now(),'DEAD');                                   -- 1,000 not normal
insert into lb_sales values ('11111111-1111-1111-1111-111111111111',50000,'COMPLETED',now()-interval '10 days'),
  ('11111111-1111-1111-1111-111111111111',9999,'VOIDED',now()-interval '10 days');
create type lb_movement_type as enum ('PURCHASE','SALE','ADJUSTMENT'); create type lb_expense_status as enum ('PAID','VOIDED');
create table lb_stock_movements (business_id uuid, movement_type lb_movement_type, quantity numeric, unit_cost numeric, total_cost numeric, created_at timestamptz default now());
create table lb_expenses (business_id uuid, amount numeric, expense_date date, status lb_expense_status);
create table lb_businesses (id uuid, name text, registration_no text);
insert into lb_businesses values ('11111111-1111-1111-1111-111111111111','Mama Mboga Shop','REG1');
insert into lb_stock_movements values ('11111111-1111-1111-1111-111111111111','SALE',-60,0,12000,now()),('11111111-1111-1111-1111-111111111111','SALE',-40,200,0,now()),
  ('11111111-1111-1111-1111-111111111111','PURCHASE',100,150,15000,now()),('11111111-1111-1111-1111-111111111111','ADJUSTMENT',5,100,500,now());
insert into lb_expenses values ('11111111-1111-1111-1111-111111111111',5000,current_date-5,'PAID'),('11111111-1111-1111-1111-111111111111',700,current_date-5,'VOIDED');
insert into members values ('W1','Trader') on conflict do nothing;
do $$ begin perform erp_snapshot('11111111-1111-1111-1111-111111111111', current_date-30, current_date); raise exception 'FAIL map';
 exception when others then if sqlerrm not like '%Map stock movement types%PURCHASE%' then raise; end if; end $$;
insert into loan_erp_movement_map values ('SALE','sale'),('PURCHASE','purchase');
select 'COGS, purchases, expenses, profit, cash', (j->>'cogs')::numeric=20000 and (j->>'purchases')::numeric=15000 and (j->>'opex')::numeric=5000
  and (j->>'gross_profit')::numeric=30000 and (j->>'net_accrual')::numeric=25000 and (j->>'net_cash')::numeric=30000
  and (j->'stock_by_status'->>'DEAD')::numeric=1000 and (j->'stock_by_age'->>'over 180 or never moved')::numeric=5000
  from (select erp_snapshot('11111111-1111-1111-1111-111111111111', current_date-30, current_date) j) x;

insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type) values
 ('00000000-0000-0000-0000-0000000000e1','W1','Business Working Capital',50000,3,'approved','Business Assets');
do $$ begin perform save_assessment('00000000-0000-0000-0000-0000000000e1','erp',current_date-30,current_date,'11111111-1111-1111-1111-111111111111',60000,0,null);
 raise exception 'FAIL link'; exception when others then if sqlerrm not like '%not linked%' then raise; end if; end $$;
select link_business('W1','11111111-1111-1111-1111-111111111111');
select 'snapshot: sales, eligible, ineligible', (j->>'sales')::numeric=50000 and (j->>'eligible_stock')::numeric=18000 and (j->>'ineligible_stock')::numeric=6000
  from (select erp_snapshot('11111111-1111-1111-1111-111111111111', current_date-30, current_date) j) x;
do $$ begin perform assign_loan_id('00000000-0000-0000-0000-0000000000e1'); raise exception 'FAIL no assessment';
 exception when others then if sqlerrm not like '%verified cashflow assessment%' then raise; end if; end $$;
do $$ begin perform save_assessment('00000000-0000-0000-0000-0000000000e1','erp',current_date-30,current_date,'11111111-1111-1111-1111-111111111111',60000,0,null);
 raise exception 'FAIL ratio'; exception when others then if sqlerrm not like '%inventory_lending_ratio%' then raise; end if; end $$;
update loan_settings set value = 0.5 where key = 'inventory_lending_ratio';
select save_assessment('00000000-0000-0000-0000-0000000000e1','erp',current_date-30,current_date,'11111111-1111-1111-1111-111111111111',60000,0,null) as aid \gset
select 'max instalment 36,000; inventory limit 9,000 is the ceiling', max_instalment=36000 and inventory_limit=9000 and loan_ceiling=9000 from loan_assessments where application_id='00000000-0000-0000-0000-0000000000e1';
select verify_assessment(:'aid', true, 'checked') \g /dev/null
do $$ begin perform assign_loan_id('00000000-0000-0000-0000-0000000000e1'); raise exception 'FAIL ceiling';
 exception when others then if sqlerrm not like '%above the assessed ceiling%' then raise; end if; end $$;
update loan_application set amount = 9000 where id = '00000000-0000-0000-0000-0000000000e1';
select assign_loan_id('00000000-0000-0000-0000-0000000000e1') \g /dev/null
select 'loan within ceiling approved', loan_id is not null from loan_application where id='00000000-0000-0000-0000-0000000000e1';
select create_loan_account_from_application('00000000-0000-0000-0000-0000000000e1',current_date,'E1') \g /dev/null
select 'stock pledged on disbursement', amount=9000 from loan_inventory_pledges;
insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type) values
 ('00000000-0000-0000-0000-0000000000e3','W1','Business Working Capital',1000,3,'approved','Business Assets');
select save_assessment('00000000-0000-0000-0000-0000000000e3','erp',current_date-30,current_date,'11111111-1111-1111-1111-111111111111',60000,0,null) \g /dev/null
select 'second loan sees stock already pledged', inventory_limit=0 and loan_ceiling=0 from loan_assessments where application_id='00000000-0000-0000-0000-0000000000e3';
-- 40% rule on its own: low cashflow, high inventory
update loan_settings set value = 5 where key = 'inventory_lending_ratio';
insert into loan_application (id,member_no,loan_type,amount,duration,status,security_type) values
 ('00000000-0000-0000-0000-0000000000e2','W1','Business Working Capital',30000,3,'approved','Business Assets');
select save_assessment('00000000-0000-0000-0000-0000000000e2','payslip',current_date-30,current_date,null,10000,0,'{"gross":12000}') as bid \gset
select verify_assessment(:'bid', true, 'ok') \g /dev/null
do $$ begin perform assign_loan_id('00000000-0000-0000-0000-0000000000e2'); raise exception 'FAIL 40';
 exception when others then if sqlerrm not like '%above the assessed ceiling%' and sqlerrm not like '%maximum%' then raise; end if; end $$;
select '40% rule blocks oversize loan', true;
