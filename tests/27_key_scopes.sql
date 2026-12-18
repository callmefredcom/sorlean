\set ON_ERROR_STOP 1
-- API key scopes: a key with a scope can do at most what its scope says, and never more than its user's roles.
-- Each block runs as the gateway does: core.begin_request with the key, then the API role (or the user's profile role),
-- in one transaction.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; if v_code = '' then v_code := sqlstate; end if; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

-- a sales manager, a salesperson limited to their own orders, an administrator
insert into core.party (name, kind, company_id) values ('Scope Manager', 'person', 1), ('Scope Seller', 'person', 1), ('Scope Admin', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, 'internal', 1 from core.party where name like 'Scope %';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login = 'scope.manager' and r.code in ('employee', 'sales_manager')) or (u.login = 'scope.seller' and r.code in ('employee', 'sales_user'))
  or (u.login = 'scope.admin' and r.code = 'admin');
select id as mgr from core.app_user where login = 'scope.manager' \gset
select id as seller from core.app_user where login = 'scope.seller' \gset
select id as adm from core.app_user where login = 'scope.admin' \gset
select core.api_key_create(:mgr, 'crm only', null, 'crm:read') as k_crm, core.api_key_create(:mgr, 'sales', null, 'sales:write crm:read') as k_sales,
       core.api_key_create(:mgr, 'unscoped') as k_all, core.api_key_create(:seller, 'too wide', null, 'sales:admin') as k_seller,
       core.api_key_create(:adm, 'auditor', null, '*:read') as k_audit \gset
insert into sales.sales_order (party_id, owner_id) values (10, :mgr) returning id as o_mgr \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_mgr, (select id from catalog.variant where product_id = 2), 1);
insert into sales.sales_order (party_id, owner_id) values (10, :mgr) returning id as o_mgr2 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_mgr2, (select id from catalog.variant where product_id = 2), 1);

-- a key scoped to reading CRM
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_crm', null) x \gset
set local role :"dbr";
select pg_temp.eq((:'ident'::jsonb -> 'permissions')::text, '[{"level": "read", "scope": "all", "domain": "crm"}]', 'a crm:read key reports crm read as its only permission');
select pg_temp.eq((select count(*) > 0 from crm.lead), true, 'it reads leads');
select pg_temp.eq((select count(*) from sales.sales_order), 0::bigint, 'it sees no sales order, though its user manages sales');
select pg_temp.denied($$insert into crm.lead (name) values ('scoped write')$$, '42501', 'it cannot write in the domain it reads');
select pg_temp.denied(format('select sales.order_confirm(%s)', :o_mgr), 'not_found', 'nor run a sales action');
select pg_temp.denied($$select core.api_key_create(core.uid(), 'escape')$$, 'scope_too_wide', 'nor mint itself an unscoped key');
select pg_temp.denied($$select core.api_key_create(core.uid(), 'escape', null, 'sales:read')$$, 'scope_too_wide', 'nor a key for a domain outside its scope');
select pg_temp.eq((select core.api_key_create(core.uid(), 'narrower', null, 'crm:read')) like 'sor_%', true, 'but it may mint a key within its scope');
commit;

-- a key scoped to selling
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_sales', null) x \gset
set local role :"dbr";
select pg_temp.eq((select sales.order_confirm(:o_mgr)) is not null, true, 'a sales:write key confirms an order (the action crosses into inventory on its behalf)');
select pg_temp.eq((select count(*) from hr.employee), 0::bigint, 'it sees no one in the staff directory its employee role may read');
select pg_temp.denied($$insert into crm.lead (name) values ('scoped write')$$, '42501', 'its crm:read part stays read-only');
commit;

-- the same user's unscoped key keeps every right of the roles
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_all', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) > 0 from sales.sales_order), true, 'an unscoped key reads what the roles allow');
select pg_temp.eq((select count(*) from jsonb_array_elements(:'ident'::jsonb -> 'permissions')) > 2, true, 'and reports every permission of the roles');
commit;

-- a scope never widens the roles
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_seller', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from sales.sales_order where owner_id = :mgr), 0::bigint, 'a sales:admin key of a salesperson still sees only their own orders');
select pg_temp.denied(format('select sales.order_confirm(%s)', :o_mgr2), 'not_found', 'and cannot act on a colleague''s');
select pg_temp.eq((select string_agg(x ->> 'level', ',') from jsonb_array_elements(:'ident'::jsonb -> 'permissions') x where x ->> 'domain' = 'sales'), 'write',
                  'it reports the role''s write level, not the scope''s admin');
commit;

-- an administrator's read-everything key: an auditor
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_audit', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) > 0 from sales.sales_order) and (select count(*) > 0 from crm.lead), true, 'a *:read key of an administrator reads every domain');
select pg_temp.denied($$insert into crm.lead (name) values ('audit write')$$, '42501', 'and writes nothing');
select pg_temp.denied(format('select core.user_set_roles(%s, array[''admin''])', :seller), '42501', 'nor changes anyone''s roles');
select pg_temp.denied($$select core.api_key_create(core.uid(), 'x', null, '*:write')$$, 'scope_too_wide', 'nor mints a key that writes');
commit;

-- scopes are checked when a key is made
select pg_temp.denied(format('select core.api_key_create(%s, ''x'', null, ''sales:delete'')', :mgr), 'invalid_scope', 'an unknown level is refused');
select pg_temp.denied(format('select core.api_key_create(%s, ''x'', null, ''nowhere:read'')', :mgr), 'invalid_scope', 'an unknown domain is refused');
select pg_temp.eq(core.scope_allows('sales:write', 'sales', 'read') and not core.scope_allows('sales:write', 'sales', 'admin')
                  and core.scope_allows(null, 'hr', 'admin') and not core.scope_allows('', 'hr', 'read'), true,
                  'write implies read, not admin; no scope means no restriction; an empty scope allows nothing');
