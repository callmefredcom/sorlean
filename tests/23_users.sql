\set ON_ERROR_STOP 1
-- Users & access: core.user_invite, core.user_set_roles, core.user_set_active (sql/28_signin.sql), as the gateway runs
-- them: the API role, an administrator's identity, their own companies only.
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

begin;
-- an administrator of company 1, and a second company they do not belong to
insert into core.party (name, kind, email, company_id) values ('Ada Admin', 'person', 'ada.admin@users.test', 1) returning id as ada_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('ada.admin', :ada_party, 'internal', 1) returning id as ada \gset
insert into core.user_role (user_id, role_id) select :ada, id from core.role where code = 'admin';
insert into core.party (name, kind, company_id) values ('Elsewhere BV', 'person', 1) returning id as other_party \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Elsewhere BV', :other_party, 1, 1) returning id as other_co \gset
select set_config('app.user_id', :'ada', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;

select (core.user_invite('Grace Hopper', 'Grace.Hopper@Users.TEST', 'internal', '{employee,sales_user}')) as inv \gset
select pg_temp.eq((:'inv'::jsonb ->> 'login'), 'grace.hopper', 'an invitation derives the login from the e-mail');
reset role;   -- check what was written as the owner (the API role reads user ids through a profile role, as the gateway does)
select pg_temp.eq((select p.email::text from core.app_user u join core.party p on p.id = u.party_id where u.login = 'grace.hopper'), 'grace.hopper@users.test',
                  'the person is created in the contacts with the address, lower-cased');
select pg_temp.eq((select array_agg(r.code order by r.code) from core.user_role ur join core.role r on r.id = ur.role_id join core.app_user u on u.id = ur.user_id where u.login = 'grace.hopper'),
                  '{employee,sales_user}'::text[], 'and holds exactly the roles given');
set role erp_api;
select pg_temp.denied($$select core.user_invite('Grace Again', 'grace.hopper@users.test')$$, 'already_a_user', 'one address, one person with access');
select pg_temp.denied($$select core.user_invite('X', 'x@users.test', 'internal', '{wizard}')$$, 'unknown_role', 'an unknown role is refused');
select pg_temp.denied($$select core.user_invite('X', 'x@users.test', 'internal', '{}')$$, 'roles_required', 'a user without roles would see nothing: refused');
select pg_temp.denied($$select core.user_invite('X', 'x@users.test', 'agent')$$, 'kind_invalid', 'agents get API keys, not invitations');
select pg_temp.denied(format('select core.user_invite(''X'', ''x@users.test'', ''internal'', ''{employee}'', ''{%s}'')', :other_co), 'company_not_yours',
                      'nobody invites into a company they do not belong to');
select pg_temp.eq((core.user_invite('Pat Portal', 'pat@customer.test', 'portal', '{portal}')) ->> 'kind', 'portal', 'portal contacts are invited the same way');

select id as grace from core.app_user where login = 'grace.hopper' \gset
select pg_temp.eq(core.user_set_roles(:grace, '{employee}'), '["employee"]'::jsonb, 'roles are replaced, not added to');
select pg_temp.denied(format('select core.user_set_roles(%s, ''{employee}'')', :ada), 'own_admin_role', 'an administrator cannot drop their own administrator role');
select pg_temp.denied(format('select core.user_set_active(%s, false)', :ada), 'own_account', 'nor deactivate themselves');
select pg_temp.eq(core.user_set_active(:grace, false), false, 'a user is deactivated');
reset role;
select pg_temp.eq((select active from core.app_user where id = :grace), false, 'and can no longer sign in');
set role erp_api;
select pg_temp.denied('select core.user_set_active(1, false)', 'not_found', 'the system user is not managed from here');

-- someone else's company: invisible, so unmanageable
reset role;
insert into core.party (name, kind, company_id) values ('Far Away', 'person', :other_co) returning id as far_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('far.away', :far_party, 'internal', :other_co) returning id as far \gset
set role erp_api;
select pg_temp.denied(format('select core.user_set_roles(%s, ''{admin}'')', :far), 'not_found', 'an administrator cannot touch a user of another company');

-- and a non-administrator cannot invite at all
reset role;
select set_config('app.user_id', :'grace', false) \g /dev/null
update core.app_user set active = true where id = :grace;
set role erp_api;
select pg_temp.denied($$select core.user_invite('Y', 'y@users.test')$$, '42501', 'only administrators invite');
reset role;
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
