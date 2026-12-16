\set ON_ERROR_STOP 1
-- Row-level security and action permissions, exercised as the API role.
do $$ begin if not exists (select from pg_roles where rolname = 'erp_login') then create role erp_login login; end if; end $$;
-- the test session stands in for the gateway's owner-side code, which is what sets the identity settings
grant execute on function pg_catalog.set_config(text, text, boolean) to erp_login;
grant erp_api to erp_login;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
insert into core.party (id, name, kind) overriding system value values (501,'Sam Sales','person'),(502,'Sue Sales','person'),(503,'Robo Agent','person'),(504,'Other Co',  'company');
insert into core.company (id, name, party_id, currency_id) overriding system value values (2,'Other Co',504,1);
insert into core.app_user (id, login, party_id, kind, company_id) overriding system value values
 (501,'sam',501,'internal',1),(502,'sue',502,'internal',1),(503,'robo',503,'agent',1),(504,'hank',12,'portal',1);
insert into core.user_role select u.id, r.id from core.app_user u join core.role r on
 (u.login in ('sam','sue') and r.code in ('employee','sales_user')) or (u.login = 'robo' and r.code = 'agent_readonly') or (u.login = 'hank' and r.code = 'portal');
insert into sales.sales_order (id, party_id, owner_id) overriding system value values (9001, 10, 502);
insert into sales.sales_order_line (order_id, variant_id, quantity) values (9001, (select id from catalog.variant where product_id = 2), 1);
insert into sales.sales_order (id, party_id, owner_id, company_id) overriding system value values (9002, 504, null, 2);
select comms.post_message('sales.sales_order', 9001, 'internal remark', 'note') \g /dev/null
select comms.post_message('sales.sales_order', 9001, 'Dear customer', 'comment', null, array[12]::bigint[]) \g /dev/null
update catalog.product set service_creates = 'nothing' where id = 2;

-- run as the database role the gateway would pick for each user (core.request_role)
select set_config('app.user_id','501',false) \g /dev/null
select core.request_role() as role_501 \gset
select set_config('app.user_id','503',false) \g /dev/null
select core.request_role() as role_503 \gset
select set_config('app.user_id','504',false) \g /dev/null
select core.request_role() as role_504 \gset
grant :"role_501", :"role_503", :"role_504" to erp_login;
set session authorization erp_login;
set role erp_api;
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_states text[], msg text) returns void language plpgsql as $$
declare v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_state = returned_sqlstate; end;
  if v_state is null or not v_state = any(p_states) then raise exception 'ASSERT % : expected one of %, got %', msg, p_states, coalesce(v_state, 'success'); end if;
  raise notice 'ok  %', msg;
end $$;

-- no user context: nothing is visible
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','',false), set_config('app.company_ids','',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from sales.sales_order), 0::bigint, 'no user => no rows');

-- Sam: salesperson with "own" scope
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
set role :"role_501";
insert into sales.sales_order (party_id) values (10);
insert into sales.sales_order_line (order_id, variant_id, quantity) select id, (select id from catalog.variant where product_id = 2), 2 from sales.sales_order where owner_id = 501;
select pg_temp.eq((select count(*) from sales.sales_order where owner_id is not null), 1::bigint, 'salesperson sees only own orders');
select pg_temp.eq((select count(*) from sales.sales_order where id = 9001), 0::bigint, 'colleague''s order is hidden');
select pg_temp.eq((select gross_total from sales.sales_order where owner_id = 501), 363.00, 'triggers computed totals for the API role');
select pg_temp.denied($$update sales.sales_order set state = 'confirmed' where owner_id = 501$$, '{ERP01}', 'state cannot be written directly');
select pg_temp.denied($$select sales.order_confirm(9001)$$, '{ERP01}', 'cannot confirm a colleague''s order');
select pg_temp.eq((select sales.order_confirm(id) is not null from sales.sales_order where owner_id = 501), true, 'can confirm own order (action crosses domains)');
select pg_temp.eq((select count(*) from hr.contract) + (select count(*) from hr.expense), 0::bigint, 'private HR tables hidden');
select pg_temp.eq((select count(*) > 0 from hr.employee), true, 'employee directory readable');
select pg_temp.denied($$select password_hash from core.app_user$$, '{42501}', 'secret columns are not selectable');
select pg_temp.denied($$select inventory.stock_level_add(1, 1, 1, 100)$$, '{42501}', 'internal functions are not callable');
select pg_temp.denied($$select accounting.journal_entry_post(id) from accounting.journal_entry limit 1$$, '{42501,ERP01}', 'salesperson cannot post entries');
select pg_temp.denied($$insert into core.role_grant select id, 'accounting', 'admin', 'all' from core.role where code = 'sales_user'$$, '{42501}', 'cannot escalate own role');
update core.app_user set kind = 'system' where id = 501;  -- filtered by RLS: updates nothing
select pg_temp.eq((select count(*) from core.app_user where id = 501 and kind = 'internal'), 1::bigint, 'cannot make oneself a system user');

-- company isolation
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','503',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_501";
set role :"role_503";
select pg_temp.eq((select count(*) from sales.sales_order where id in (9001, 9002)), 1::bigint, 'read-only agent sees company 1 only');
select pg_temp.denied($$select sales.order_confirm(9001)$$, '{42501,ERP01}', 'read-only agent cannot act');
select pg_temp.denied($$insert into crm.lead (name) values ('x')$$, '{42501}', 'read-only agent cannot write');

-- portal customer of Globex
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','504',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_503";
set role :"role_504";
select pg_temp.eq((select bool_and(core.account_holder(party_id) = 10) and count(*) > 0 from sales.sales_order), true, 'portal user sees only their company''s orders');
select pg_temp.eq((select count(*) from sales.sales_order_line where order_id = 9001), 1::bigint, 'portal user sees lines of visible orders');
select pg_temp.eq((select string_agg(body, '|') from comms.message where entity = 'sales.sales_order' and entity_id = 9001), 'Dear customer', 'portal user sees customer messages, not internal notes');
select pg_temp.eq((select count(*) from core.party where id = 11), 0::bigint, 'portal user cannot see other parties');
select pg_temp.eq((select count(*) from catalog.supplier_price), 0::bigint, 'portal user cannot see vendor prices');
select pg_temp.denied($$insert into sales.sales_order (party_id) values (10)$$, '{42501}', 'portal user cannot create orders directly');
reset role; reset session authorization;
