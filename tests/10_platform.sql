\set ON_ERROR_STOP 1
-- Platform conventions: custom fields, secret columns in the audit log, soft delete, full-text search,
-- field permissions, visibility of rows attached to other rows, idempotency keys.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_states text[], msg text) returns void language plpgsql as $$
declare v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_state = returned_sqlstate; end;
  if v_state is null or not v_state = any(p_states) then raise exception 'ASSERT % : expected one of %, got %', msg, p_states, coalesce(v_state, 'success'); end if;
  raise notice 'ok  %', msg;
end $$;

-- custom fields are declared, typed and indexed
insert into core.custom_field (entity, key, label, data_type, options) values
 ('core.party', 'tier', 'Tier', 'select', '["bronze","silver","gold"]'), ('core.party', 'linkedin', 'LinkedIn', 'text', null);
select pg_temp.denied($$update core.party set extra = '{"nope": 1}' where id = 10$$, '{ERP01}', 'undeclared extra key refused');
select pg_temp.denied($$update core.party set extra = '{"tier": "platinum"}' where id = 10$$, '{ERP01}', 'select value outside its options refused');
select pg_temp.denied($$update core.party set extra = '{"linkedin": 42}' where id = 10$$, '{ERP01}', 'number given for a text field refused');
update core.party set extra = '{"tier": "gold", "linkedin": "https://linkedin.example/globex"}' where id = 10;
select pg_temp.eq((select extra ->> 'tier' from core.party where id = 10), 'gold', 'declared values accepted');
select pg_temp.eq((select count(*) from pg_indexes where tablename = 'party' and indexdef like '%gin (extra jsonb_path_ops)%'), 1::bigint, 'first custom field adds a GIN index on extra');
-- promoting adds a column every company shares: a platform administrator's call (one who works in every active company)
insert into core.party (name, kind, company_id) values ('Tia Tenant', 'person', 1), ('Pia Platform', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, 'internal', 1 from core.party where name in ('Tia Tenant', 'Pia Platform');
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u, core.role r where u.login in ('tia.tenant', 'pia.platform') and r.code = 'admin';
insert into core.user_company (user_id, company_id) select u.id, c.id from core.app_user u, core.company c where u.login = 'pia.platform' and c.active and c.id <> 1;
select set_config('app.user_id', (select id::text from core.app_user where login = 'tia.tenant'), false) \g /dev/null
select pg_temp.eq(core.is_platform_admin(), false, 'an administrator of one company among several is not a platform administrator');
select pg_temp.denied($$select core.custom_field_promote('core.party', 'tier')$$, '{42501}', 'and cannot promote a custom field');
select set_config('app.user_id', (select id::text from core.app_user where login = 'pia.platform'), false) \g /dev/null
select pg_temp.eq(core.is_platform_admin(), true, 'an administrator working in every active company is one');
select pg_temp.eq((select (core.custom_field_promote('core.party', 'tier') ->> 'rows_migrated')::int), 1, 'custom field promoted to a column');
select set_config('app.user_id', '1', false) \g /dev/null
select pg_temp.eq((select tier from core.party where id = 10), 'gold', 'value moved into the new column');
select pg_temp.eq((select extra ? 'tier' from core.party where id = 10), false, 'and removed from extra');
select pg_temp.eq((select count(*) from core.custom_field where entity = 'core.party' and key = 'tier'), 0::bigint, 'declaration removed');

select pg_temp.denied($$insert into core.party (name, email) values ('Bad Mail', 'not-an-address')$$, '{23514}', 'malformed e-mail refused');
select pg_temp.denied($$insert into core.party (name, additional_emails) values ('Bad Mail', '{ok@example.com,broken@}')$$, '{23514}', 'every secondary e-mail is checked');
insert into core.party (name, email, additional_emails) values ('Good Mail', 'ok@example.com', '{a@example.com,b@example.org}');

-- a promotion on a busy table moves rows in batches; rows written meanwhile move by themselves
insert into core.custom_field (entity, key, label, data_type) values ('core.party', 'budget', 'Budget', 'number');
update core.party set extra = jsonb_build_object('budget', id * 100) where id in (select id from core.party where deleted_at is null order by id limit 3);
create temp table before_promote as select id, updated_at from core.party where extra ? 'budget';
select set_config('app.user_id', (select id::text from core.app_user where login = 'pia.platform'), false) \g /dev/null
select pg_temp.eq((select core.custom_field_promote('core.party', 'budget', 1) ->> 'status'), 'migrating', 'first batch moved, the rest is left to a job');
select set_config('app.user_id', '1', false) \g /dev/null
select pg_temp.eq((select count(*) from core.party where budget is not null), 1::bigint, 'one row moved so far');
select pg_temp.eq((select active from core.job where name = 'core.promote:core.party.budget'), true, 'a job moves the rest');
update core.party set name = name || '' where id = (select max(id) from before_promote);
select pg_temp.eq((select budget from core.party where id = (select max(id) from before_promote)), (select max(id) * 100 from before_promote)::numeric, 'a row written meanwhile moves its own value');
select core.custom_field_backfill((select id from core.custom_field where entity = 'core.party' and key = 'budget'), 1) \g /dev/null
select pg_temp.eq((select count(*) from core.party where extra ? 'budget'), 0::bigint, 'the job moved the last rows');
select pg_temp.eq((select count(*) from core.custom_field where entity = 'core.party' and key = 'budget'), 0::bigint, 'promotion finished: declaration removed');
select pg_temp.eq((select count(*) from pg_trigger where tgname = 'ab_promote_budget'), 0::bigint, 'and its trigger dropped');
select pg_temp.eq((select count(*) from core.party l join before_promote b using (id) where l.updated_at <> b.updated_at and l.id <> (select max(id) from before_promote)),
                  0::bigint, 'moving storage does not touch updated_at');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'core.party' and changes ? 'budget' and entity_id <> (select max(id) from before_promote)),
                  0::bigint, 'nor write audit entries');

-- secret columns never reach the audit log
update hr.employee set pin = '9999' where id = (select min(id) from hr.employee);
select pg_temp.eq((select count(*) from core.audit_log where changes ? 'pin'), 0::bigint, 'secret column changes are not audited');

-- soft delete
insert into core.party (name) values ('Trash Me Ltd');
delete from core.party where name = 'Trash Me Ltd';
select pg_temp.eq((select deleted_at is not null from core.party where name = 'Trash Me Ltd'), true, 'delete moves the row to the trash');
select core.record_restore('core.party', (select id from core.party where name = 'Trash Me Ltd')) \g /dev/null
select pg_temp.eq((select deleted_at from core.party where name = 'Trash Me Ltd'), null::timestamptz, 'restore takes it out of the trash');
select set_config('app.hard_delete', 'on', false) \g /dev/null
select pg_temp.denied($$delete from core.party where name = 'Trash Me Ltd'$$, '{ERP01}', 'permanent delete only from the trash');
select set_config('app.hard_delete', '', false) \g /dev/null
delete from core.party where name = 'Trash Me Ltd';
select set_config('app.hard_delete', 'on', false) \g /dev/null
delete from core.party where name = 'Trash Me Ltd';
select set_config('app.hard_delete', '', false) \g /dev/null
select pg_temp.eq((select count(*) from core.party where name = 'Trash Me Ltd'), 0::bigint, 'trashed row deleted permanently');
insert into core.party (name) values ('Old Trash Ltd');
delete from core.party where name = 'Old Trash Ltd';
update core.party set deleted_at = now() - interval '40 days' where name = 'Old Trash Ltd';
select pg_temp.eq((select core.purge_trash() >= 1), true, 'purge removes rows past the retention period');
select pg_temp.eq((select count(*) from core.party where name = 'Old Trash Ltd'), 0::bigint, 'purged');
insert into core.party (name, barcode) values ('Barcode Holder', 'BC-123');
delete from core.party where name = 'Barcode Holder';
insert into core.party (name, barcode) values ('Barcode Reuser', 'BC-123');
select pg_temp.eq((select count(*) from core.party where barcode = 'BC-123'), 2::bigint, 'a trashed row frees its unique values');
select pg_temp.denied($$select core.record_restore('core.party', (select id from core.party where name = 'Barcode Holder'))$$, '{23505}', 'restoring it then reports the clash');

-- full-text search: accents, e-mail domains, secondary addresses, prefixes
insert into core.party (name, email, additional_emails) values ('Société Ébène', 'contact@ebene-trading.fr', '{ops@ebene-logistics.example}');
select pg_temp.eq((select count(*) from core.party where search_vector @@ core.search_query('ebene')), 1::bigint, 'search ignores accents');
select pg_temp.eq((select count(*) from core.party where search_vector @@ core.search_query('trading')), 1::bigint, 'search finds e-mail domain words');
select pg_temp.eq((select count(*) from core.party where search_vector @@ core.search_query('logist')), 1::bigint, 'search covers secondary e-mails, by prefix');
select pg_temp.eq((select label from core.search('soc eben') limit 1), 'Société Ébène', 'cross-entity search ranks the match first');
delete from core.party where name = 'Société Ébène';
select pg_temp.eq((select count(*) from core.search('soc eben')), 0::bigint, 'trashed rows are not found');

select comms.post_message('sales.sales_order', 1006, 'Sam''s own note', 'note') \g /dev/null
insert into sales.sales_order (party_id, owner_id) values (10, 501);
insert into sales.sales_order_line (order_id, variant_id, quantity)
select max(o.id), (select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.kind = 'goods' order by v.id limit 1), 1
  from sales.sales_order o where o.owner_id = 501;
insert into sales.sales_order (party_id, owner_id) values (10, 501);
insert into sales.sales_order_line (order_id, variant_id, quantity)
select max(o.id), (select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.kind = 'goods' order by v.id limit 1), 1
  from sales.sales_order o where o.owner_id = 501;
insert into core.attachment (entity, entity_id, name, content, company_id) values ('hr.contract', (select min(id) from hr.contract), 'contract.pdf', 'x', 1);

-- as Sam (employee + salesperson), through the database role the gateway would use: field permissions and rows
-- attached to other rows
select set_config('app.user_id','501',false) \g /dev/null
select core.request_role() as sam_role \gset
grant :"sam_role" to erp_login;
set session authorization erp_login;
set role :"sam_role";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"sam_role";
select pg_temp.eq((select core.field_restrictions() -> 'catalog.variant' -> 'hidden' ? 'cost'), true, 'product cost hidden from staff');
select pg_temp.eq((select core.field_restrictions() -> 'hr.employee' -> 'hidden' ? 'hourly_cost'), true, 'colleagues'' hourly cost hidden');
select pg_temp.eq((select core.field_restrictions() -> 'crm.lead' -> 'readonly' ? 'probability'), true, 'salesperson cannot set win probability');
select pg_temp.eq((select core.field_restrictions() -> 'crm.lead' -> 'hidden' ? 'probability'), false, 'but can read it');
select pg_temp.eq((select count(*) from comms.message where entity = 'sales.sales_order' and entity_id = 1006 and kind = 'note'), 1::bigint, 'notes on own order visible');
select pg_temp.eq((select count(*) from comms.message where entity = 'sales.sales_order' and entity_id = 9001), 0::bigint, 'messages on a colleague''s order hidden');
select pg_temp.eq((select count(*) from core.attachment where entity = 'hr.contract'), 0::bigint, 'attachments of hidden HR records hidden');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'sales.sales_order' and entity_id = 9001), 0::bigint, 'audit trail of hidden rows hidden');
select pg_temp.denied($$insert into core.attachment (entity, entity_id, name, content) values ('sales.sales_order', 9001, 'x.txt', 'x')$$, '{42501}', 'cannot attach files to a hidden row');

-- an action that calls other actions (confirming an order creates and confirms its delivery) is checked once, at the top
select pg_temp.eq((select sales.order_confirm(id) is not null from sales.sales_order where owner_id = 501 and state = 'draft' order by id desc limit 1), true,
                  'salesperson confirms an order of stockable goods (the delivery is confirmed on their behalf)');
select pg_temp.denied($$select inventory.transfer_confirm(id) from inventory.transfer limit 1$$, '{42501,ERP01}', 'but cannot confirm a transfer directly');
begin;
select sales.order_confirm(id) from sales.sales_order where owner_id = 501 and state = 'draft' order by id desc limit 1 \g /dev/null
select pg_temp.denied($$select inventory.transfer_confirm(id) from inventory.transfer limit 1$$, '{42501,ERP01}', 'trust ends with the inner call, even later in the same transaction');
commit;
select pg_temp.denied($$select core.trust_begin()$$, '{42501}', 'callers cannot open a trust bracket themselves');
select pg_temp.denied($$insert into core.trusted_call values (pg_current_xact_id(), 1)$$, '{42501}', 'nor write the trust table');

-- field permissions are enforced by PostgreSQL too, not only by the API
set role erp_api;
select pg_temp.denied($$select cost from catalog.variant limit 1$$, '{42501}', 'hidden column unreadable in SQL as the API role');
select pg_temp.denied($$select unit_cost from sales.sales_order_line limit 1$$, '{42501}', 'and so are its copies on order lines');
select pg_temp.denied($$update crm.lead set probability = 50 where owner_id = 501$$, '{42501}', 'read-only column unwritable in SQL');
reset role; reset session authorization;
select pg_temp.eq(:'sam_role' <> 'erp_api', true, 'a user allowed some restricted columns gets a profile role');
set role :"sam_role";
select pg_temp.eq((select count(*) >= 0 from (select unit_cost from inventory.movement limit 1) x), true, 'which can read the restricted columns the user may see (stock movement costs)');
select pg_temp.denied($$select cost from catalog.variant limit 1$$, '{42501}', 'but still not the hidden ones');
select pg_temp.eq((select count(*) from sales.sales_order where owner_id is distinct from 501 and owner_id is not null), 0::bigint, 'and row-level security still applies to it');
reset role;
select set_config('app.user_id','1',false) \g /dev/null
select core.request_role() as admin_role \gset
set role :"admin_role";
select pg_temp.eq((select count(*) > 0 from (select cost from catalog.variant) x), true, 'an unrestricted user''s profile reads every column');
reset role;
select pg_temp.eq((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    cross join lateral unnest(p.proargnames, p.proargmodes) a(name, mode)
                    where obj_description(p.oid) like '@action%' and a.mode in ('t', 'o')
                      and a.name in (select field from core.field_permission where not can_read)), 0::bigint,
                  'no action returns a column some role may not read');
set session authorization erp_login;
set role erp_api;
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;

-- idempotency keys
select pg_temp.eq((select core.idempotency_claim('k1', 'POST /sales/sales_orders', 'h1')), null::jsonb, 'new key claimed');
select core.idempotency_put('k1', '{"status": 201}') \g /dev/null
select pg_temp.eq((select core.idempotency_claim('k1', 'POST /sales/sales_orders', 'h1')), '{"status": 201}'::jsonb, 'retry gets the stored response');
select pg_temp.denied($$select core.idempotency_claim('k1', 'POST /sales/sales_orders', 'h2')$$, '{ERP01}', 'same key with another body refused');
reset role; reset session authorization;

-- language-model usage log: priced by the database, written for the authenticated user only, read own (admins: all)
set session authorization erp_login;
set role erp_api;
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select core.llm_log('assistant.sql', 'groq', 'openai/gpt-oss-120b', 1000000, 500000, 850, 'ok') as llm_sam \gset
select pg_temp.eq((select cost from core.llm_call where id = :llm_sam), (select input_per_mtok + output_per_mtok / 2 from core.llm_price where model = 'openai/gpt-oss-120b'),
                  'llm call cost computed from the model price');
select pg_temp.eq((select user_id from core.llm_call where id = :llm_sam), 501::bigint, 'llm_log records the authenticated user (core.uid())');
select core.llm_log('assistant.answer', 'groq', 'some/unpriced-model', 1200, 300, 400, 'ok') as llm_unpriced \gset
select pg_temp.eq((select cost from core.llm_call where id = :llm_unpriced), null::numeric, 'unknown model price leaves the cost null');
select core.llm_log('assistant.sql', 'groq', 'openai/gpt-oss-120b', null, null, 60000, 'error', 'network') as llm_failed \gset
select pg_temp.eq((select cost from core.llm_call where id = :llm_failed), null::numeric, 'a call without reported usage has no cost');
select pg_temp.denied($$insert into core.llm_call (user_id, feature, provider, model, status) values (502, 'assistant.sql', 'groq', 'x', 'ok')$$,
                      '{42501}', 'users cannot write usage rows directly (or for someone else)');
select pg_temp.denied($$insert into core.llm_price (model, provider, input_per_mtok, output_per_mtok) values ('free/model', 'x', 0, 0)$$, '{42501}', 'nor add prices');
update core.llm_price set input_per_mtok = 0;
select pg_temp.eq((select count(*) from core.llm_price where input_per_mtok = 0), 0::bigint, 'nor change them (only administrators write prices)');
select pg_temp.eq((select count(*) from core.llm_call), 3::bigint, 'a user sees their own calls');
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','502',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.llm_call), 0::bigint, 'another user does not see them');
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','504',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.llm_call), 0::bigint, 'nor does a portal user');
select pg_temp.eq((select count(*) > 0 from core.llm_price), true, 'prices are readable by every signed-in user');
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','1',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.llm_call where user_id = 501), 3::bigint, 'an administrator sees everyone''s calls');
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','',false) \g /dev/null
set role erp_api;
select pg_temp.denied($$select core.llm_log('assistant.sql', 'groq', 'openai/gpt-oss-120b', 1, 1, 1, 'ok')$$, '{ERP01}', 'llm_log refuses a transaction without a user');
reset role; reset session authorization;

-- setup wizard: a visitor company provisioned next to Acme (demo.seed_company, the pieces the wizard runs one transaction
-- at a time) is invisible to Acme's users and vice versa; an expired one is purged
\set pack_be `cat packs/be.json`
select set_config('app.user_id','',false), set_config('app.company_ids','',false) \g /dev/null
select (demo.seed_company(jsonb_build_object('company', jsonb_build_object('name', 'Atelier Lumière', 'country', 'BE'), 'domains', '["crm"]'::jsonb,
                                             'logins_prefix', 'lum_', 'scale', 'small', 'pack', :'pack_be'::jsonb)) ->> 'company_id')::bigint as lum_co \gset
select id as lum_sam from core.app_user where login = 'lum_sam' \gset
select core.api_key_create(:lum_sam, 'test') as lum_key \gset
select pg_temp.eq((select count(*) > 0 from crm.lead where company_id = :lum_co), true, 'wizard company provisioned with its own leads');
select pg_temp.eq((select count(*) from core.app_user where login like 'lum\_%' and company_id = :lum_co), (select count(*) from core.app_user where login like 'lum\_%'), 'its users belong to it only');
select pg_temp.denied($$select core.begin_request('$$ || :'lum_key' || $$', array[1]::bigint[])$$, '{42501}', 'a visitor key cannot open a request on Acme');
set session authorization erp_login;
set role erp_api;
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id', :'lum_sam', false), set_config('app.company_ids', :'lum_co'::text, false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from sales.sales_order), 0::bigint, 'a visitor salesperson sees none of Acme''s orders');
select pg_temp.eq((select count(*) from crm.lead where company_id <> :lum_co), 0::bigint, 'nor its leads');
select pg_temp.eq((select count(*) from core.party where company_id = 1), 0::bigint, 'nor its own contacts');
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from crm.lead where company_id = :lum_co), 0::bigint, 'Acme''s salesperson sees none of the visitor''s leads');
reset role; reset session authorization;
select set_config('app.user_id','',false), set_config('app.company_ids','',false) \g /dev/null
select pg_temp.eq((select active from core.job where name = 'demo.purge_expired'), true, 'a daily job purges expired visitor companies');
update core.company set settings = settings || '{"demo": {"expires_at": "2000-01-01T00:00:00Z"}}' where id = :lum_co;
select pg_temp.eq((select r ->> 'status' from jsonb_array_elements(demo.purge_expired()) r where (r ->> 'company_id')::bigint = :lum_co), 'deleted', 'the expired company is deleted, children first');
select pg_temp.eq((select count(*) from core.company where id = :lum_co), 0::bigint, 'company row gone');
select pg_temp.eq((select count(*) from core.app_user where login like 'lum\_%'), 0::bigint, 'its users and keys gone');
select pg_temp.eq((select count(*) from crm.lead where company_id = :lum_co), 0::bigint, 'and its data');
select pg_temp.eq((select count(*) from core.audit_log where company_id = :lum_co) + (select count(*) from core.event where company_id = :lum_co), 0::bigint, 'and its history');
select pg_temp.eq((select count(*) > 0 from crm.lead where company_id = 1), true, 'Acme''s rows untouched');
-- a business that sells only services still gets its books: the foreign-currency invoice bills a service
select (demo.seed_company(jsonb_build_object('company', jsonb_build_object('name', 'Bureau Verbeke', 'country', 'BE'), 'domains', '["crm", "accounting"]'::jsonb,
                                             'products', '[{"name": "Brand strategy", "kind": "service", "price": 120}, {"name": "Campaign design", "kind": "service", "price": 95},
                                                           {"name": "Account management", "kind": "service", "price": 80}]'::jsonb,
                                             'logins_prefix', 'vbk_', 'scale', 'small', 'pack', :'pack_be'::jsonb)) ->> 'company_id')::bigint as vbk_co \gset
select pg_temp.eq((select count(*) from accounting.journal_entry e join accounting.journal_line l on l.journal_entry_id = e.id and l.kind = 'product'
                    where e.company_id = :vbk_co and e.ref like 'EXPORT-%' and e.state = 'posted') > 0, true, 'a services-only company is provisioned with its foreign-currency invoice');
update core.company set settings = settings || '{"demo": {"expires_at": "2000-01-01T00:00:00Z"}}' where id = :vbk_co;
select pg_temp.eq((select r ->> 'status' from jsonb_array_elements(demo.purge_expired()) r where (r ->> 'company_id')::bigint = :vbk_co), 'deleted', 'and purged like any other');
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null

-- scheduled jobs: the API may pause a job or move it, never change what it runs (it runs as the owner); identity settings are the owner's.
-- Jobs run for every company: a platform administrator's to pause
insert into core.user_company (user_id, company_id) select u.id, c.id from core.app_user u, core.company c where u.login = 'pia.platform' and c.active and c.id <> 1 on conflict do nothing;
select set_config('app.user_id', (select id::text from core.app_user where login = 'pia.platform'), false) \g /dev/null
set role erp_api;
select pg_temp.denied($$update core.job set command = 'select 1' where name = 'core.purge_trash'$$, '{ERP01}', 'an API role cannot change a job''s command');
select pg_temp.denied($$insert into core.job (name, command) values ('evil', 'alter role erp_gateway superuser')$$, '{ERP01}', 'nor schedule a new command');
update core.job set next_run_at = now() + interval '1 hour', active = false where name = 'core.purge_trash';
select pg_temp.eq((select active from core.job where name = 'core.purge_trash'), false, 'but may pause a job and move it');
reset role;
select set_config('app.user_id', (select id::text from core.app_user where login = 'tia.tenant'), false) \g /dev/null
set role erp_api;
update core.job set active = true where name = 'core.purge_trash';
select pg_temp.eq((select active from core.job where name = 'core.purge_trash'), false, 'one company''s administrator does not pause or resume every company''s jobs');
select pg_temp.denied($$select set_config('app.user_id', '2', true)$$, '{42501}', 'an API role cannot call set_config (no identity switch inside a SELECT)');
reset role;
select set_config('app.user_id','',false), set_config('app.company_ids','',false) \g /dev/null
update core.job set command = 'select core.purge_trash()', active = true, next_run_at = now() where name = 'core.purge_trash';
select pg_temp.eq((select command from core.job where name = 'core.purge_trash'), 'select core.purge_trash()', 'a maintenance session (the SQL files, an operator in psql) sets commands');
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null

-- one's own companies only, whatever the read level: a second company and its user are invisible to a user of the first
begin;
select set_config('app.user_id','',false), set_config('app.company_ids','',false) \g /dev/null
insert into core.party (name, kind, company_id) values ('Other Tenant BV', 'person', 1) returning id as other_party \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Other Tenant BV', :other_party, 1, 1) returning id as other_co \gset
insert into core.app_user (login, party_id, kind, company_id) values ('other.tenant', :other_party, 'internal', :other_co);
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.company where id <> 1), 0::bigint, 'a user lists only their own companies');
select pg_temp.eq((select count(*) from core.app_user where login = 'other.tenant'), 0::bigint, 'and only their own companies'' people');
select pg_temp.denied($$select marketing.unsubscribe('someone.else@example.com')$$, '{42501}', 'closing someone else''s subscriptions needs marketing write access');
reset role;
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
