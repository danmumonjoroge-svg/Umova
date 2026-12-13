-- 0016 location set-up: database-level checks. Run on a scratch DB built by tests/network-ui/setup_db.sh (psql -v ON_ERROR_STOP=1 -f this file).
select set_config('test.tenant','00000000-0000-0000-0000-0000000000a1',false), set_config('test.perms','settings.manage,sales.view',false);
delete from network_business_locations where tenant_id='00000000-0000-0000-0000-0000000000a1';
create temp table r(n text, ok boolean);
create or replace function pg_temp.err(sql text) returns text language plpgsql as $f$ begin execute sql; return 'ok'; exception when others then return sqlstate; end $f$;
insert into r select 'status NOT_SET with no place', (network_location_status()->>'status')='NOT_SET';
-- old 10-argument call still works (no confirmation)
select network_save_location(null,'Main shop',-1.2921,36.8219,'private door','Nairobi','Nairobi',null,null,'PIN');
insert into r select 'legacy call: saved, unconfirmed -> NEEDS_CONFIRMATION', (network_location_status()->>'status')='NEEDS_CONFIRMATION';
insert into r select 'first place is main and dispatch', exists(select 1 from network_business_locations where label='Main shop' and is_default and is_dispatch_point);
-- confirm without moving
select network_save_location((select id from network_business_locations where label='Main shop'),'Main shop',-1.2921,36.8219,'private door','Nairobi','Nairobi',null,null,'PIN','Westlands','by the bank',20,true);
insert into r select 'confirmed -> SAVED', (network_location_status()->>'status')='SAVED';
-- re-save with the same pin and no flag: stays confirmed; moved pin and no flag: confirmation lost
select network_save_location((select id from network_business_locations where label='Main shop'),'Main shop',-1.2921,36.8219,null,'Nairobi','Nairobi',null,null,'PIN',null,null,null,null);
insert into r select 'same pin keeps confirmation', (network_location_status()->>'status')='SAVED';
select network_save_location((select id from network_business_locations where label='Main shop'),'Main shop',-1.30,36.80,null,'Nairobi','Nairobi',null,null,'PIN',null,null,null,null);
insert into r select 'moved pin loses confirmation', (network_location_status()->>'status')='NEEDS_CONFIRMATION';
insert into r select 'gps accuracy cleared when pin moved without it', (select gps_accuracy_m is null from network_business_locations where label='Main shop');
-- refusals
insert into r select '0,0 refused', pg_temp.err($$select network_save_location(null,'X',0,0,null,'a','b',null,null,'PIN',null,null,null,null)$$)='22023';
insert into r select 'no pin refused', pg_temp.err($$select network_save_location(null,'X',null,36.8,null,'a','b',null,null,'PIN',null,null,null,null)$$)='22023';
insert into r select 'area too long refused', pg_temp.err($$select network_save_location(null,'X',-1.2,36.8,null,'a','b',null,null,'PIN',repeat('x',81),null,null,null)$$)='22023';
insert into r select 'landmark too long refused', pg_temp.err($$select network_save_location(null,'X',-1.2,36.8,null,'a','b',null,null,'PIN',null,repeat('x',101),null,null)$$)='22023';
insert into r select 'bad accuracy refused', pg_temp.err($$select network_save_location(null,'X',-1.2,36.8,null,'a','b',null,null,'PIN',null,null,-5,null)$$)='22023';
-- permissions
select set_config('test.perms','',false);
insert into r select 'no right: status refused', pg_temp.err($$select network_location_status()$$)='42501';
insert into r select 'anon cannot execute status', not has_function_privilege('anon','network_location_status()','execute');
-- the JSON shown to the owner never carries a tenant id
select set_config('test.perms','settings.manage',false);
select network_save_location(null,$q$Z$q$,-1.2,36.8,null,$q$a$q$,$q$b$q$,null,null,$q$PIN$q$,null,null,null,null);
insert into r select 'location json has no tenant_id', not (network_my_locations()::text like '%tenant_id%');
delete from network_business_locations where tenant_id='00000000-0000-0000-0000-0000000000a1';
select n, case when ok then 'PASS' else 'FAIL' end from r;
select 'FAILED: '||count(*) from r where not ok having count(*)>0;
