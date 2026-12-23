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

-- API keys: an administrator's own people only, through the action or directly (as the gateway runs it: through the
-- administrator's profile role, which reads and writes user ids)
reset role;
select core.request_role() as role_ada \gset
set role :"role_ada";
select pg_temp.denied(format('select core.api_key_create(%s, ''borrowed'')', :far), 'not_found', 'an administrator mints keys only for the people of their own companies');
select pg_temp.denied(format('insert into core.credential (user_id, kind, name, secret_hash) values (%s, ''api_key'', ''planted'', ''00'')', :far), '42501',
                      'nor plants a key hash for someone of another company');
select id as pat from core.app_user where login = 'pat' \gset
select pg_temp.eq(core.api_key_create(:pat, 'pat''s key') like 'sor_%', true, 'and creates one for someone of their own company');
insert into core.credential (user_id, kind, name, secret_hash) values (:pat, 'api_key', 'pat''s second key', '01');
reset role;
select pg_temp.eq((select count(*) from core.credential where user_id = :pat), 2::bigint, 'directly too');
insert into core.credential (user_id, kind, name, secret_hash) values (:far, 'api_key', 'far''s key', encode(digest('far-key', 'sha256'), 'hex')) returning id as far_key \gset
set role :"role_ada";
select pg_temp.eq((select count(*) from core.credential where id = :far_key), 0::bigint, 'another company''s keys are not listed');
delete from core.credential where id = :far_key;
reset role;
select pg_temp.eq((select count(*) from core.credential where id = :far_key), 1::bigint, 'nor revoked');
set role :"role_ada";
select pg_temp.eq((select count(*) from core.credential where user_id = :pat), 2::bigint, 'their own people''s keys are');

-- a company's letterhead (VAT, e-mail, phone) is printed for the companies of the request only
select pg_temp.eq(core.report_company(1) ->> 'name', 'Acme BV', 'the letterhead of one''s own company is there for printing');
select pg_temp.eq(core.report_company(:other_co), null::jsonb, 'another company''s is not');

-- companies: an administrator links people to their own companies only
select pg_temp.denied(format('insert into core.user_company (user_id, company_id) values (%s, %s)', :ada, :other_co), '42501',
                      'an administrator cannot give themselves another company');
insert into core.user_company (user_id, company_id) values (:pat, 1);
select pg_temp.eq((select count(*) from core.user_company where user_id = :pat and company_id = 1), 1::bigint, 'but links people to their own');

-- what every company shares is the platform administrators' (core admins working in every active company)
select pg_temp.eq(core.is_platform_admin(), false, 'the administrator of one company among several is not a platform administrator');
select pg_temp.denied($$insert into core.role_grant (role_id, domain, level, scope) select id, 'hr', 'admin', 'all' from core.role where code = 'employee'$$, '42501',
                      'so they cannot grant a role more rights in every company');
select pg_temp.denied($$insert into core.hook (topic, handler) values ('sales.sales_order.confirmed', 'core.purge_trash')$$, '42501', 'nor add a hook to every company''s events');
select pg_temp.denied($$insert into core.role (code, name) values ('tenant_role', 'Tenant role')$$, '42501', 'nor define a role');
delete from core.field_permission where entity = 'hr.employee' and field = 'hourly_cost';
reset role;
select pg_temp.eq((select count(*) from core.field_permission where entity = 'hr.employee' and field = 'hourly_cost'), 1::bigint, 'nor lift a field restriction');
insert into core.party (name, kind, company_id) values ('Paul Platform', 'person', 1) returning id as paul_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('paul.platform', :paul_party, 'internal', 1) returning id as paul \gset
insert into core.user_role (user_id, role_id) select :paul, id from core.role where code = 'admin';
insert into core.user_company (user_id, company_id) select :paul, id from core.company where active and id <> 1;
select set_config('app.user_id', :'paul', false) \g /dev/null
select core.request_role() as role_paul \gset
set role :"role_paul";
select pg_temp.eq(core.is_platform_admin(), true, 'an administrator working in every active company is a platform administrator');
insert into core.role (code, name) values ('platform_role', 'Platform role');
insert into core.role_grant (role_id, domain, level, scope) select id, 'hr', 'read', 'all' from core.role where code = 'platform_role';
select pg_temp.eq((select count(*) from core.role_grant g join core.role r on r.id = g.role_id where r.code = 'platform_role'), 1::bigint, 'who defines roles and their grants');
reset role;
select set_config('app.user_id', :'ada', false) \g /dev/null
set role :"role_ada";

-- one's own access, whichever way it is changed
select pg_temp.denied(format('delete from core.user_role where user_id = %s and role_id = (select id from core.role where code = ''admin'')', :ada), 'own_admin_role',
                      'an administrator cannot delete their own administrator role directly');
select pg_temp.denied(format('update core.app_user set active = false where id = %s', :ada), 'own_account', 'nor deactivate themselves directly');
delete from core.user_role where user_id = :pat;
select pg_temp.eq((select count(*) from core.user_role where user_id = :pat), 0::bigint, 'someone else''s roles are removed directly as before');

-- what a user is stays as created; their person is one of the administrator's contacts
select pg_temp.denied(format('update core.app_user set kind = ''system'' where id = %s', :pat), 'user_kind_fixed', 'nobody turns a user into the system user');
select pg_temp.denied(format('update core.app_user set kind = ''internal'' where id = %s', :pat), 'user_kind_fixed', 'nor changes a user''s kind');
select pg_temp.denied(format('update core.app_user set party_id = %s where id = %s', :far_party, :pat), 'party_not_found', 'nor gives a user another company''s person');
update core.app_user set lang = 'fr' where id = :pat;
reset role;
select pg_temp.eq((select lang from core.app_user where id = :pat), 'fr', 'the rest of a user stays the administrator''s to change');
insert into core.tag (scope, name, company_id) values ('core.party', 'Shared label', null) returning id as shared_tag \gset
insert into core.tag (scope, name, company_id) values ('core.party', 'Elsewhere label', :other_co) returning id as far_tag \gset
insert into core.saved_filter (user_id, entity, name, query) values (:pat, 'core.party', 'Pat''s view', '{}') returning id as pat_filter \gset
set role :"role_ada";

-- what every company shares, an administrator of one company does not change; a company's own labels it does
select pg_temp.denied($$insert into core.stage (scope, name) values ('crm.lead', 'Tenant stage')$$, '42501', 'pipeline stages are shared: not one company''s administrator''s');
select pg_temp.denied($$insert into core.unit (name) values ('Tenant unit')$$, '42501', 'nor units of measure');
select pg_temp.denied($$insert into core.lookup (scope, code, name) values ('party.industry', 'tenant', 'Tenant')$$, '42501', 'nor value lists');
select pg_temp.denied($$insert into comms.blocklist (channel, address) values ('email', 'anyone@else.example')$$, '42501', 'nor the blocklist every company mails by');
select pg_temp.denied($$insert into core.search_field (entity, field) values ('core.party', 'note')$$, '42501', 'nor what search reads');
insert into core.tag (scope, name) values ('core.party', 'Acme label');
select pg_temp.eq((select company_id from core.tag where name = 'Acme label'), 1::bigint, 'a new label is the company''s own');
update core.tag set name = 'Renamed' where id = :shared_tag;
select pg_temp.eq((select count(*) from core.tag where id = :far_tag), 0::bigint, 'another company''s labels are not listed');
select pg_temp.eq((select count(*) from core.saved_filter where id = :pat_filter), 0::bigint, 'nor someone else''s saved views');
reset role;
select pg_temp.eq((select name from core.tag where id = :shared_tag), 'Shared label', 'a shared label is not renamed by one company');

-- calendars, holidays, products, price lists and vendor prices without a company are shared too, and so is what hangs
-- off them; translations follow the row they translate
insert into core.stage (scope, name) values ('crm.lead', 'Shared stage') returning id as shared_stage \gset
insert into core.work_calendar (name, company_id) values ('Shared week', null) returning id as shared_cal \gset
insert into core.work_calendar_slot (calendar_id, weekday, from_time, to_time) values (:shared_cal, 1, '09:00', '17:00') returning id as shared_slot \gset
insert into core.time_off (calendar_id, company_id, name, kind, period) values (:shared_cal, null, 'Shared holiday', 'public_holiday', '[2026-12-25,2026-12-26)') returning id as shared_hol \gset
insert into catalog.product (name, unit_id, sales_price, company_id) values ('Shared widget', (select id from core.unit where name = 'Unit'), 100, null) returning id as shared_prod \gset
insert into catalog.price_list (name, currency_id, company_id) values ('Shared prices', 1, null) returning id as shared_pl \gset
insert into catalog.supplier_price (party_id, product_id, price, currency_id, company_id) values (:other_party, :shared_prod, 10, 1, null) returning id as shared_sp \gset
select id as shared_var from catalog.variant where product_id = :shared_prod \gset
set role :"role_ada";
select pg_temp.denied(format($$insert into core.translation (entity, entity_id, field, lang, value) values ('core.stage', %s, 'name', 'fr', 'Pirate')$$, :shared_stage), '42501',
                      'one company''s administrator does not translate a shared stage');
update core.work_calendar set hours_per_day = 2 where id = :shared_cal;
update core.work_calendar_slot set to_time = '10:00' where id = :shared_slot;
delete from core.time_off where id = :shared_hol;
update catalog.product set sales_price = 1 where id = :shared_prod;
update catalog.variant set extra_price = 5 where id = :shared_var;
update catalog.price_list set name = 'Renamed' where id = :shared_pl;
update catalog.supplier_price set price = 0 where id = :shared_sp;
insert into core.work_calendar (name) values ('Acme week') returning id as own_cal \gset
insert into catalog.product (name, unit_id) values ('Acme widget', (select id from core.unit where name = 'Unit')) returning id as own_prod \gset
insert into core.translation (entity, entity_id, field, lang, value) values ('catalog.product', :own_prod, 'name', 'fr', 'Gadget Acme');
reset role;
select pg_temp.eq((select hours_per_day from core.work_calendar where id = :shared_cal), 8::numeric, 'nor changes a shared calendar''s hours');
select pg_temp.eq((select to_time from core.work_calendar_slot where id = :shared_slot), '17:00'::time, 'nor its working times');
select pg_temp.eq((select count(*) from core.time_off where id = :shared_hol), 1::bigint, 'nor removes a holiday every company keeps');
select pg_temp.eq((select sales_price from catalog.product where id = :shared_prod), 100::numeric, 'nor reprices a shared product');
select pg_temp.eq((select extra_price from catalog.variant where id = :shared_var), 0::numeric, 'nor its variants');
select pg_temp.eq((select name from catalog.price_list where id = :shared_pl), 'Shared prices', 'nor renames a shared price list');
select pg_temp.eq((select price from catalog.supplier_price where id = :shared_sp), 10::numeric, 'nor changes a shared vendor price');
select pg_temp.eq((select company_id from core.work_calendar where id = :own_cal) || '/' || (select company_id from catalog.product where id = :own_prod), '1/1',
                  'a new calendar or product is the company''s own');
select pg_temp.eq((select value from core.translation where entity = 'catalog.product' and entity_id = :own_prod and lang = 'fr'), 'Gadget Acme',
                  'and its rows are translated by those who may change them');
-- contacts, payment terms, departments and the rest of a business's rows are the company's own by default; a shared
-- one is the platform administrators'; a company's own card stays shared and is kept by its people
insert into accounting.payment_term (name, company_id) values ('Shared net 45', null) returning id as shared_term \gset
insert into catalog.category (name, company_id) values ('Shared category', null) returning id as shared_cat \gset
insert into catalog.attribute (name, company_id) values ('Shared attribute', null) returning id as shared_attr \gset
insert into catalog.attribute_value (attribute_id, name) values (:shared_attr, 'Shared value') returning id as shared_attr_value \gset
insert into core.party (name, kind, company_id, is_supplier) values ('Acme Vendor', 'company', 1, true) returning id as acme_vendor \gset
insert into core.party_bank_account (party_id, account_number, holder_name) values (:acme_vendor, 'BE68539007547034', 'Acme Vendor') returning id as acme_iban \gset
insert into core.party (name, kind, company_id) values ('Omar Outsider', 'person', :other_co) returning id as omar_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('omar.outsider', :omar_party, 'internal', :other_co) returning id as omar \gset
insert into core.user_role (user_id, role_id) select :omar, id from core.role where code in ('employee', 'accountant');
set role :"role_ada";
update accounting.payment_term set name = 'Renamed' where id = :shared_term;
insert into accounting.payment_term (name) values ('Acme net 60') returning company_id as own_term_company \gset
insert into hr.department (name) values ('Acme Research') returning company_id as own_dept_company \gset
update core.party set street = 'Main street 1' where id = 1;
insert into catalog.category (name) values ('Acme category') returning company_id as own_cat_company \gset
update catalog.category set name = 'Renamed' where id = :shared_cat;
update catalog.attribute_value set name = 'Renamed' where id = :shared_attr_value;
reset role;
select pg_temp.eq((select name from catalog.category where id = :shared_cat) || '/' || (select name from catalog.attribute_value where id = :shared_attr_value), 'Shared category/Shared value',
                  'nor a product category or attribute value every company uses');
select pg_temp.eq(:own_cat_company::bigint, 1::bigint, 'a new category is the company''s own');
select pg_temp.eq((select count(*) from core.role_grant g join core.role r on r.id = g.role_id where r.code = 'sales_manager' and (g.domain, g.level) in (('catalog', 'write'), ('inventory', 'read'))), 2::bigint,
                  'a sales manager keeps the catalog and reads the stock');
select pg_temp.eq((select name from accounting.payment_term where id = :shared_term), 'Shared net 45', 'a payment term every company uses is not changed by one company''s administrator');
select pg_temp.eq(:own_term_company || '/' || :own_dept_company, '1/1', 'a new payment term or department is the company''s own');
select pg_temp.eq((select street from core.party where id = 1), 'Main street 1', 'the company''s own card, shared with the group, is kept by its people');
insert into core.user_company (user_id, company_id) values (:omar, 1);
select set_config('app.user_id', :'omar', false), set_config('app.company_ids', '1', false) \g /dev/null
select core.request_role() as role_omar \gset
set role :"role_omar";
select pg_temp.eq((select count(*) from core.party where id = :omar_party), 1::bigint, 'a user sees their own card in every company they work in');
select pg_temp.eq((select count(*) from core.party where id = :far_party), 0::bigint, 'but not another person of a company the request leaves out');
reset role;
select set_config('app.company_ids', :'other_co', false) \g /dev/null
set role :"role_omar";
select pg_temp.eq((select count(*) from core.party where id = :acme_vendor), 0::bigint, 'another company''s accountant does not see a company''s vendor');
select pg_temp.eq((select count(*) from core.party_bank_account where id = :acme_iban), 0::bigint, 'nor its bank account');
update core.party_bank_account set holder_name = 'Omar' where id = :acme_iban;
update core.party set street = 'Elsewhere' where id = 1;
reset role;
select pg_temp.eq((select holder_name from core.party_bank_account where id = :acme_iban), 'Acme Vendor', 'nor changes it');
select pg_temp.eq((select street from core.party where id = 1), 'Main street 1', 'nor another company''s card');
select set_config('app.user_id', :'paul', false), set_config('app.company_ids', '1', false) \g /dev/null
set role :"role_paul";
update accounting.payment_term set name = 'Shared net 45 days' where id = :shared_term;
reset role;
select pg_temp.eq((select name from accounting.payment_term where id = :shared_term), 'Shared net 45 days', 'a platform administrator keeps the shared payment terms');
set role :"role_paul";
insert into core.stage (scope, name) values ('crm.lead', 'Platform stage');
select pg_temp.eq((select count(*) from core.stage where name = 'Platform stage'), 1::bigint, 'a platform administrator adds a stage');
insert into core.translation (entity, entity_id, field, lang, value) values ('core.stage', :shared_stage, 'name', 'fr', 'Étape partagée');
update core.work_calendar_slot set to_time = '16:00' where id = :shared_slot;
update catalog.product set sales_price = 120 where id = :shared_prod;
reset role;
select pg_temp.eq((select count(*) from core.translation where entity = 'core.stage' and entity_id = :shared_stage)::text || '/' ||
                  (select to_time from core.work_calendar_slot where id = :shared_slot) || '/' || (select sales_price from catalog.product where id = :shared_prod),
                  '1/16:00:00/120', 'a platform administrator translates shared rows, and keeps shared calendars and products');
set role :"role_paul";
reset role;
select set_config('app.user_id', :'ada', false) \g /dev/null
set role :"role_ada";

-- and a non-administrator cannot invite at all
reset role;
select set_config('app.user_id', :'grace', false) \g /dev/null
update core.app_user set active = true where id = :grace;
set role erp_api;
select pg_temp.denied($$select core.user_invite('Y', 'y@users.test')$$, '42501', 'only administrators invite');
reset role;
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
