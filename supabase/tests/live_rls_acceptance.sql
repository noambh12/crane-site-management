-- Owner-approved live acceptance test. All fixture rows and temporary helpers roll back.
-- Auth users below are synthetic SQL fixtures, not login/email acceptance tests.
begin;
create temporary table craneops_test_context(key text primary key,value uuid);
create temporary table craneops_test_results(name text primary key,passed boolean not null);
grant all on craneops_test_context,craneops_test_results to authenticated;
grant select,insert on craneops_test_results to anon;
grant select on craneops_test_context to anon;
do $$ begin execute format('grant usage on schema %I to authenticated,anon',(select nspname from pg_namespace where oid=pg_my_temp_schema())); end $$;
create function pg_temp.assert_ok(ok boolean,label text) returns void language plpgsql as $$
begin
 if ok is distinct from true then raise exception 'Acceptance failed: %',label; end if;
 insert into pg_temp.craneops_test_results values(label,true);
end $$;
create function pg_temp.expect_denied(statement text,label text,expected text[] default array['42501']) returns void language plpgsql as $$
declare rejected boolean := false;
begin
 begin execute statement;
 exception when others then
  if sqlstate = any(expected) then rejected:=true; else raise; end if;
 end;
 perform pg_temp.assert_ok(rejected,label);
end $$;
do $$ declare n int; uid uuid; begin
 for n in 1..9 loop
  uid:=gen_random_uuid();
  insert into pg_temp.craneops_test_context values('u'||n,uid);
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values(uid,'authenticated','authenticated','craneops-test-'||uid||'@example.invalid',case when n=8 then null else now() end,'{"provider":"email","providers":["email"]}','{}',now(),now());
 end loop;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u1'),true);
insert into pg_temp.craneops_test_context values('a',public.register_company('CRANEOPS TEST Alpha — temporary'));
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u2'),true);
insert into pg_temp.craneops_test_context values('b',public.register_company('CRANEOPS TEST Beta — temporary'));
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u1'),true);
do $$ declare n int; role_name public.company_role; begin
 for n in 3..6 loop
  role_name:=case n when 3 then 'fleet_manager' when 4 then 'site_manager' when 5 then 'technician' else 'viewer' end;
  perform public.add_company_member('craneops-test-'||(select value from pg_temp.craneops_test_context where key='u'||n)||'@example.invalid',role_name);
 end loop;
 perform public.add_company_member('craneops-test-'||(select value from pg_temp.craneops_test_context where key='u9')||'@example.invalid','company_admin');
end $$;
-- Seed each company through normal authenticated grants, RLS, triggers and RPCs.
do $$ declare n int; cid uuid; sid uuid; crane uuid; fault uuid; task uuid; begin
 for n in 1..2 loop
  perform set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u'||n),true);
  cid:=(select value from pg_temp.craneops_test_context where key=case n when 1 then 'a' else 'b' end);
  insert into public.sites(company_id,name,address) values(cid,'Test site '||n,'Temporary test address') returning id into sid;
  insert into public.cranes(company_id,name,serial_number,manufacturer,model,capacity_t,site_id) values(cid,'Test crane '||n,'TEMP-'||n,'Test manufacturer','Test model',10,sid) returning id into crane;
  insert into public.faults(company_id,crane_id,title) values(cid,crane,'Test fault '||n) returning id into fault;
  insert into public.maintenance(company_id,crane_id,title,kind,due_date) values(cid,crane,'Test task '||n,'inspection',current_date) returning id into task;
  insert into pg_temp.craneops_test_context values('site'||n,sid),('crane'||n,crane),('fault'||n,fault),('task'||n,task);
 end loop;
end $$;
do $$ declare n int; cid uuid; other uuid; tab text; col text; total int; foreign_rows int; changed int; begin
 for n in 1..2 loop
  perform set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u'||n),true);
  cid:=(select value from pg_temp.craneops_test_context where key=case n when 1 then 'a' else 'b' end);
  other:=(select value from pg_temp.craneops_test_context where key=case n when 1 then 'b' else 'a' end);
  foreach tab in array array['companies','memberships','sites','cranes','faults','maintenance','activity_log'] loop
   col:=case when tab='companies' then 'id' else 'company_id' end;
   execute format('select count(*),count(*) filter(where %I<>$1) from public.%I',col,tab) into total,foreign_rows using cid;
   perform pg_temp.assert_ok(total>0 and foreign_rows=0,'company '||n||' isolated SELECT '||tab);
  end loop;
  foreach tab in array array['sites','cranes','faults','maintenance'] loop
   col:=case when tab in ('sites','cranes') then 'name' else 'title' end;
   execute format('update public.%I set %I=''Forbidden edit'' where company_id=$1',tab,col) using other;
   get diagnostics changed=row_count;
   perform pg_temp.assert_ok(changed=0,'company '||n||' foreign UPDATE '||tab);
   perform pg_temp.expect_denied(format('delete from public.%I where company_id=%L',tab,other),'company '||n||' DELETE denied '||tab);
  end loop;
 end loop;
end $$;
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u1'),true);
select pg_temp.expect_denied('insert into public.sites(company_id,name,address) values((select value from pg_temp.craneops_test_context where key=''b''),''Bad'',''Bad'')','cross-company INSERT');
select pg_temp.expect_denied('update public.cranes set site_id=(select value from pg_temp.craneops_test_context where key=''site2'') where id=(select value from pg_temp.craneops_test_context where key=''crane1'')','cross-company site reference',array['23503']);
select pg_temp.expect_denied('insert into public.faults(company_id,crane_id,title) values((select value from pg_temp.craneops_test_context where key=''a''),(select value from pg_temp.craneops_test_context where key=''crane2''),''Bad'')','cross-company fault reference',array['23503']);
select pg_temp.expect_denied('insert into public.maintenance(company_id,crane_id,title,kind,due_date) values((select value from pg_temp.craneops_test_context where key=''a''),(select value from pg_temp.craneops_test_context where key=''crane2''),''Bad'',''service'',current_date)','cross-company maintenance reference',array['23503']);
select pg_temp.expect_denied('update public.cranes set company_id=(select value from pg_temp.craneops_test_context where key=''b'') where id=(select value from pg_temp.craneops_test_context where key=''crane1'')','record company immutable',array['P0001','42501']);
select pg_temp.expect_denied('insert into public.activity_log(company_id,entity,entity_id,action,details) values((select value from pg_temp.craneops_test_context where key=''a''),''cranes'',gen_random_uuid(),''fake'',''{}'')','client cannot forge activity');
select pg_temp.expect_denied('select private.log_record()','trigger function cannot be directly executed');
select pg_temp.expect_denied('select public.register_company(''Duplicate'')','duplicate company registration rejected',array['P0001']);
select pg_temp.expect_denied('select public.change_member_role((select value from pg_temp.craneops_test_context where key=''u2''),''viewer'')','foreign member role rejected',array['P0001']);
-- Verify every role's write matrix on the live policies.
do $$ declare n int; tab text; allowed boolean; statement text; cid uuid; crane uuid; saved uuid; changed int; begin
 cid:=(select value from pg_temp.craneops_test_context where key='a');
 crane:=(select value from pg_temp.craneops_test_context where key='crane1');
 foreach n in array array[1,3,4,5,6] loop
  perform set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u'||n),true);
  foreach tab in array array['sites','cranes','faults','maintenance'] loop
   allowed:= n in (1,3) or (n=4 and tab<>'cranes') or (n=5 and tab in ('faults','maintenance'));
   statement:=case tab
    when 'sites' then format('insert into public.sites(company_id,name,address) values(%L,''Role site'',''Temporary'') returning id',cid)
    when 'cranes' then format('insert into public.cranes(company_id,name,serial_number,manufacturer,model,capacity_t) values(%L,''Role crane'',%L,''Test'',''Test'',1) returning id',cid,'ROLE-'||n)
    when 'faults' then format('insert into public.faults(company_id,crane_id,title) values(%L,%L,''Role fault'') returning id',cid,crane)
    else format('insert into public.maintenance(company_id,crane_id,title,kind,due_date) values(%L,%L,''Role task'',''service'',current_date) returning id',cid,crane) end;
   if allowed then
    execute statement into saved;
    execute format('update public.%I set %I=''Updated role test'' where id=$1',tab,case when tab in ('sites','cranes') then 'name' else 'title' end) using saved;
    get diagnostics changed=row_count;
    perform pg_temp.assert_ok(changed=1,'role '||n||' allowed write '||tab);
   else
    perform pg_temp.expect_denied(statement,'role '||n||' denied INSERT '||tab);
    execute format('update public.%I set %I=''Denied''',tab,case when tab in ('sites','cranes') then 'name' else 'title' end);
    get diagnostics changed=row_count;
    perform pg_temp.assert_ok(changed=0,'role '||n||' denied UPDATE '||tab);
   end if;
  end loop;
 end loop;
end $$;
select pg_temp.expect_denied('update public.memberships set role=''company_admin'' where user_id=auth.uid()','viewer cannot change memberships');
select pg_temp.expect_denied('select public.change_member_role(auth.uid(),''company_admin'')','viewer cannot escalate role',array['P0001']);
select pg_temp.expect_denied('select public.add_company_member(''nobody@example.invalid'',''viewer'')','viewer cannot add members',array['P0001']);
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u1'),true);
select public.change_member_role((select value from pg_temp.craneops_test_context where key='u9'),'viewer');
select pg_temp.expect_denied('select public.change_member_role(auth.uid(),''viewer'')','last admin protected',array['P0001']);
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u8'),true);
select pg_temp.expect_denied('select public.register_company(''Unverified'')','unverified founder rejected',array['P0001']);
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u7'),true);
do $$ declare tab text; total int; begin
 foreach tab in array array['companies','memberships','sites','cranes','faults','maintenance','activity_log'] loop
  execute format('select count(*) from public.%I',tab) into total;
  perform pg_temp.assert_ok(total=0,'unassigned user reads no '||tab);
 end loop;
end $$;
select set_config('request.jwt.claim.sub',(select value::text from pg_temp.craneops_test_context where key='u5'),true);
do $$ declare task uuid; cid uuid; crane uuid; total int; finished int; begin
 cid:=(select value from pg_temp.craneops_test_context where key='a'); crane:=(select value from pg_temp.craneops_test_context where key='crane1');
 insert into public.maintenance(company_id,crane_id,title,kind,due_date,interval_days) values(cid,crane,'LIVE TEST recurring','inspection',current_date,30) returning id into task;
 update public.maintenance set status='completed' where id=task;
 select count(*),count(*) filter(where status='completed' and completed_at is not null) into total,finished from public.maintenance where title='LIVE TEST recurring';
 perform pg_temp.assert_ok(total=2 and finished=1,'recurrence creates one next task and completes original');
 perform pg_temp.expect_denied(format('update public.maintenance set status=''scheduled'' where id=%L',task),'completed task immutable',array['P0001']);
 perform pg_temp.expect_denied(format('insert into public.faults(company_id,crane_id,title,status) values(%L,%L,''No resolution'',''resolved'')',cid,crane),'resolved fault requires resolution',array['23514']);
end $$;
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$ declare tab text; begin
 foreach tab in array array['companies','memberships','sites','cranes','faults','maintenance','activity_log'] loop
  perform pg_temp.expect_denied(format('select * from public.%I',tab),'anonymous table denied '||tab);
 end loop;
 perform pg_temp.expect_denied('select public.register_company(''Anonymous'')','anonymous registration RPC denied');
 perform pg_temp.expect_denied('select private.current_company_id()','anonymous private schema denied');
end $$;
reset role;
select jsonb_build_object('passed',count(*),'failed',count(*) filter(where not passed),'checks',jsonb_agg(name order by name),'test_data','temporary; rolled back after this result','auth_testing','SQL role/JWT fixtures, not real sign-in or email') as acceptance_report from pg_temp.craneops_test_results;
rollback;
