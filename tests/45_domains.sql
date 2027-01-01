\set ON_ERROR_STOP 1
-- Domains switched on and off (sql/37_domains.sql): the catalogue, who may switch, the refusals, what a domain that is off
-- answers to an administrator and to an agent, and the whole list set in one call.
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
create or replace function pg_temp.raises(p_sql text, p_like text, msg text) returns void language plpgsql as $$
declare v_msg text := 'success';
begin
  begin execute p_sql; exception when others then v_msg := sqlerrm; end;
  if v_msg not like p_like then raise exception 'ASSERT % : %, expected like %', msg, v_msg, p_like; end if;
  raise notice 'ok  %', msg;
end $$;
create or replace function pg_temp.n(p_sql text) returns bigint language plpgsql as $$
declare v bigint; begin execute format('with x as (%s) select count(*) from x', p_sql) into v; return v; end $$;

begin;
-- a platform administrator (works in every company), an administrator of one company only, a salesperson and an agent that
-- reads everything
insert into core.party (name, kind, company_id) values ('Dom Admin', 'person', 1), ('Dom Local', 'person', 1), ('Dom Sales', 'person', 1), ('Dom Reader', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case when name = 'Dom Reader' then 'agent' else 'internal' end, company_id from core.party where name like 'Dom %';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login in ('dom.admin', 'dom.local') and r.code = 'admin') or (u.login = 'dom.sales' and r.code = 'sales_user')
  or (u.login = 'dom.reader' and r.code = 'agent_readonly');
select (select id from core.app_user where login = 'dom.admin') as u_admin, (select id from core.app_user where login = 'dom.local') as u_local,
       (select id from core.app_user where login = 'dom.sales') as u_sales, (select id from core.app_user where login = 'dom.reader') as u_reader \gset
insert into core.party (name, kind, company_id) values ('Elsewhere Dom', 'company', 1) returning id as other_party \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Elsewhere Dom', :other_party, 1, 1);
insert into core.user_company (user_id, company_id) select :u_admin, id from core.company where id <> 1;

-- the catalogue
select pg_temp.eq((select array_agg(code order by code) from core.domain),
                  (select array_agg(distinct domain order by domain) from core.rls_rule where domain <> all (core.extension_schemas())),
                  'every domain of the schema is in the catalogue, and nothing else');
select pg_temp.eq((select count(*) from core.domain where not is_active), 0::bigint, 'every domain starts switched on');
select pg_temp.eq((select count(*) from core.domain d, unnest(d.requires) r where not exists (select 1 from core.domain x where x.code = r)), 0::bigint, 'a domain only needs domains that exist');
select pg_temp.eq((select array_agg(code order by code) from core.domain where is_always_on), array['comms','core'], 'the platform and conversations stay on');
select pg_temp.eq(core.domain_closure(array['web']), array['accounting','catalog','sales','web'], 'the website needs sales, which needs accounting and the catalogue');
select pg_temp.eq(core.domain_is_active('an_extension'), true, 'a name outside the catalogue (an extension) is on');
select (select id from core.domain where code = 'crm') as d_crm, (select id from core.domain where code = 'catalog') as d_catalog,
       (select id from core.domain where code = 'core') as d_core, (select id from core.domain where code = 'web') as d_web,
       (select id from core.domain where code = 'mfg') as d_mfg \gset

-- who may switch: a platform administrator only
select set_config('app.user_id', :'u_sales', false), set_config('app.company_ids', '1', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.denied(format('select core.domain_deactivate(%s)', :d_mfg), '42501', 'a salesperson switches nothing off');
select pg_temp.denied($$select core.domain_keep(array['sales'])$$, '42501', 'nor sets the list');
select pg_temp.denied(format('select core.domain_activate(%s)', :d_mfg), '42501', 'nor switches anything on');
reset role;
select set_config('app.user_id', :'u_local', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.denied(format('select core.domain_deactivate(%s)', :d_mfg), '42501', 'the administrator of one company among several does not switch domains for all');
reset role;

-- the platform administrator enters a lead, then switches domains
select set_config('app.user_id', :'u_admin', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
insert into crm.lead (name, type, contact_name) values ('Dom lead', 'lead', 'Jo Dom') returning id as lead \gset
select pg_temp.eq(core.perm_scope('crm', 'read'), 'all', 'before: the administrator reads the CRM');
select pg_temp.denied(format('select core.domain_deactivate(%s)', :d_core), 'domain_always_on', 'the platform stays on');
select pg_temp.denied(format('select core.domain_deactivate(%s)', :d_catalog), 'domain_needed', 'a domain another one needs stays on');
select pg_temp.denied(format('select core.domain_deactivate(%s)', :d_crm), 'domain_holds_records', 'a domain holding entered records asks first');
select pg_temp.denied($$update core.domain set is_active = false where code = 'mfg'$$, '42501', 'the switch is an action, never a direct write');
select pg_temp.denied($$select core.domain_activate(0)$$, 'not_found', 'an unknown domain id is refused');
select pg_temp.eq(core.domain_deactivate(:d_crm, true) -> 'deactivated', '["crm"]'::jsonb, 'with p_hide_records the CRM is switched off');
select pg_temp.eq(core.perm_scope('crm', 'read'), null::text, 'off: no access for the administrator');
select pg_temp.eq((select count(*) from crm.lead), 0::bigint, 'its rows are closed to them');
select pg_temp.denied($$insert into crm.lead (name, type) values ('Another', 'lead')$$, '42501', 'no row is written in it');
select pg_temp.denied(format('select crm.lead_convert(%s)', :lead), 'domain_inactive', 'its actions answer domain_inactive');
select pg_temp.denied($$select core.require('crm', 'read')$$, 'domain_inactive', 'so does a check on the domain');
select pg_temp.eq(core.perm_scope('sales', 'read'), 'all', 'the other domains are as before');
reset role;
select pg_temp.eq((select count(*) from crm.lead where id = :lead), 1::bigint, 'the lead itself is untouched');
select pg_temp.eq((select payload ->> 'code' from core.event where topic = 'core.domain.deactivated' order by id desc limit 1), 'crm', 'the switch is announced');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'core.domain' and entity_id = :d_crm) > 0, true, 'and audited');

select set_config('app.user_id', :'u_reader', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from crm.lead), 0::bigint, 'off: an agent that reads everything reads none of it');
select pg_temp.eq((select count(*) from core.domain where code = 'crm' and not is_active), 1::bigint, 'and sees in the catalogue that it is off');
reset role;

select set_config('app.user_id', :'u_admin', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq(core.domain_activate(:d_crm) -> 'activated', '["crm"]'::jsonb, 'switched on again');
select pg_temp.eq((select count(*) from crm.lead where id = :lead), 1::bigint, 'the lead is back as it was');

-- the whole list in one call
select pg_temp.denied($$select core.domain_keep(array['sales', 'fishing'])$$, 'unknown_domain', 'an unknown code is refused, with the list');
select pg_temp.denied($$select core.domain_keep(array['sales'])$$, 'domain_holds_records', 'the list asks first when a domain to close holds entered records');
select core.domain_keep(array['sales'], true) as kept \gset
select pg_temp.eq((:'kept'::jsonb) -> 'active', '["accounting","catalog","comms","core","sales"]'::jsonb, 'keep sales: it stays with what it needs and what always runs');
select pg_temp.eq((:'kept'::jsonb) -> 'added_as_needed', '["accounting","catalog"]'::jsonb, 'and says what it added');
select pg_temp.eq((select array_agg(code order by code) from core.domain where not is_active),
                  array['crm','hr','inventory','marketing','mfg','pos','project','purchasing','web'], 'everything else is off');
select pg_temp.eq(core.domain_activate(:d_web) -> 'activated', '["web"]'::jsonb, 'switching the website on finds what it needs already on');
select pg_temp.eq(core.domain_keep(array['crm'], true) -> 'active', '["comms","core","crm"]'::jsonb, 'keep the CRM alone');
select pg_temp.eq(core.domain_activate(:d_web) -> 'activated', '["accounting","catalog","sales","web"]'::jsonb, 'switching the website on brings sales, accounting and the catalogue');
select pg_temp.eq(core.domain_keep((select array_agg(code) from core.domain)) -> 'deactivated', '[]'::jsonb, 'keeping every code switches nothing off');
select pg_temp.eq((select count(*) from core.domain where not is_active), 0::bigint, 'and all are on again');
reset role;
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
