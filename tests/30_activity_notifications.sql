\set ON_ERROR_STOP 1
-- Activity and notifications: every audit entry carries its company, so one company's administrator never reads
-- another's history; core.notifications_since gives each person the events of their roles' rules, on records they may
-- see, minus what they muted; core.purge_activity keeps the history to the retention the operator chose.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.err(p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v = pg_exception_detail; return coalesce(nullif(v, ''), sqlstate); end;
  return 'success';
end $$;

-- people: an administrator of each company, a salesperson of Acme
insert into core.party (name, kind) values ('Ada Admin', 'person') returning id as p_a1 \gset
insert into core.party (name, kind) values ('Otto Other', 'person') returning id as p_a2 \gset
insert into core.party (name, kind) values ('Sal Seller', 'person') returning id as p_s \gset
insert into core.app_user (login, party_id, kind, company_id) values ('act.admin1', :p_a1, 'internal', 1) returning id as a1 \gset
insert into core.app_user (login, party_id, kind, company_id) values ('act.admin2', :p_a2, 'internal', 2) returning id as a2 \gset
insert into core.app_user (login, party_id, kind, company_id) values ('act.seller', :p_s, 'internal', 1) returning id as s \gset
insert into core.user_company values (:a1, 1), (:a2, 2), (:s, 1) on conflict do nothing;
insert into core.user_role select :a1, id from core.role where code = 'admin';
insert into core.user_role select :a2, id from core.role where code = 'admin';
insert into core.user_role select :s, id from core.role where code in ('employee', 'sales_user');

-- the audit trail is per company
insert into core.party (name, company_id) values ('Audited One', 1) returning id as ao \gset
select set_config('app.company_ids','2',false) \g /dev/null
insert into core.party (name, company_id) values ('Audited Two', 2) returning id as at2 \gset
select set_config('app.company_ids','1',false) \g /dev/null
select pg_temp.eq((select company_id from core.audit_log where entity = 'core.party' and entity_id = :ao and operation = 'insert'), 1::bigint, 'an audit entry carries the company of its row');
update core.company set settings = settings || '{"act_probe": 1}' where id = 2;
select pg_temp.eq((select company_id from core.audit_log where entity = 'core.company' and entity_id = 2 order by id desc limit 1), 2::bigint, 'a change to a company is filed under that company');
update core.company set settings = settings - 'act_probe' where id = 2;
select set_config('app.user_id', :'a2', false), set_config('app.company_ids','2',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.audit_log where entity = 'core.party' and entity_id = :ao), 0::bigint, 'another company''s administrator does not read Acme''s history');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'core.party' and entity_id = :at2), 1::bigint, 'but reads their own');
reset role;
select set_config('app.user_id', :'a1', false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.audit_log where entity = 'core.party' and entity_id = :ao), 1::bigint, 'Acme''s administrator reads Acme''s history');
select pg_temp.eq(pg_temp.err($$insert into core.notification_rule (role_id, topic_pattern) select id, 'pos.%' from core.role where code = 'pos_user'$$), '42501',
                  'one company''s administrator does not change the notification rules every company shares');
reset role;
-- a platform administrator (working in every active company) does
insert into core.user_company (user_id, company_id) select :a1, id from core.company where active and id <> 1 on conflict do nothing;
set role erp_api;
select pg_temp.eq(pg_temp.err($$insert into core.notification_rule (role_id, topic_pattern) select id, 'pos.%' from core.role where code = 'pos_user'$$), 'success',
                  'a platform administrator adds a notification rule');
reset role;
delete from core.user_company where user_id = :a1 and company_id <> 1;

-- notifications: what the salesperson's roles cover, on records they may see, minus their mutes
insert into sales.sales_order (party_id, currency_id, owner_id) values (10, 1, :s) returning id as mine \gset
insert into sales.sales_order (party_id, currency_id, owner_id) values (10, 1, :a1) returning id as theirs \gset
select set_config('app.user_id', :'s', false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select (core.notifications_since() ->> 'cursor')::bigint as cur \gset
select pg_temp.eq(jsonb_array_length(core.notifications_since() -> 'events'), 0, 'the first call starts from now: nothing from the past');
select pg_temp.eq(pg_temp.err($$insert into core.notification_rule (role_id, topic_pattern) select id, 'sales.%' from core.role where code = 'sales_user'$$) <> 'success', true,
                  'a salesperson cannot change the rules');
reset role;
select set_config('app.user_id','1',false) \g /dev/null
select core.emit('sales.sales_order.confirmed', 'sales.sales_order', :mine, '{"name": "S-MINE"}'::jsonb, 1);
select core.emit('sales.sales_order.confirmed', 'sales.sales_order', :theirs, '{"name": "S-THEIRS"}'::jsonb, 1);
select core.emit('sales.sales_order.cancelled', 'sales.sales_order', :mine, '{}'::jsonb, 1);
select set_config('app.user_id', :'s', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select string_agg(e ->> 'topic' || ':' || (e -> 'payload' ->> 'name'), ',') from jsonb_array_elements(core.notifications_since(:cur) -> 'events') e),
                  'sales.sales_order.confirmed:S-MINE', 'only the confirmation of their own order: the colleague''s is not theirs to see, a cancellation is not in their rules');
select (core.notifications_since(:cur) ->> 'cursor')::bigint > :cur as moved \gset
select pg_temp.eq(:'moved'::boolean, true, 'the cursor moves past what was returned');
select pg_temp.eq(core.notification_mute('sales.sales_order.confirmed') -> 'muted', '["sales.sales_order.confirmed"]'::jsonb, 'a person mutes a kind for themselves');
select pg_temp.eq(jsonb_array_length(core.notifications_since(:cur) -> 'events'), 0, 'and no longer hears of it');
select pg_temp.eq(core.notification_mute('sales.sales_order.confirmed', false) -> 'muted', '[]'::jsonb, 'unmuting brings it back');
select pg_temp.eq(jsonb_array_length(core.notifications_since(:cur) -> 'events'), 1, 'the confirmation is listed again');
select pg_temp.eq(pg_temp.err($$select core.notification_mute('drop table; --')$$), 'invalid_topic', 'a mute is a topic or a pattern');
reset role;
select core.emit('sales.sales_order.confirmed', 'sales.sales_order', :mine, '{"name": "S-SELF"}'::jsonb, 1);   -- as the salesperson themselves
set role erp_api;
select pg_temp.eq((select count(*) from jsonb_array_elements(core.notifications_since(:cur) -> 'events') e where e -> 'payload' ->> 'name' = 'S-SELF'), 0::bigint,
                  'what they did themselves does not pop up');
reset role;
select pg_temp.eq((select preferences #> '{notifications,muted}' from core.app_user where id = :a1), null::jsonb, 'muting changed nobody else''s preferences');

-- retention: nothing goes unless the operator sets a number of days
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
insert into core.event (topic, entity, entity_id, company_id, occurred_at) values ('test.old', 'core.party', :ao, 1, now() - interval '400 days') returning id as old_ev \gset
insert into core.audit_log (entity, entity_id, operation, changes, company_id, at) values ('core.party', :ao, 'update', '{}', 1, now() - interval '400 days') returning id as old_au \gset
insert into core.audit_log (entity, entity_id, operation, changes, company_id, at) values ('core.party', :ao, 'update', '{}', 1, now() - interval '10 days') returning id as recent_au \gset
select pg_temp.eq(core.purge_activity() ->> 'events', '0', 'with no retention set, history is kept');
insert into core.setting (key, value) values ('activity_retention_days', '7');
select pg_temp.eq((core.purge_activity() ->> 'retention_days')::int, 365, 'a retention below a year counts as a year');
select pg_temp.eq((select count(*) from core.event where id = :old_ev) + (select count(*) from core.audit_log where id = :old_au), 0::bigint, 'past it, old events are deleted with their audit entries');
select pg_temp.eq((select count(*) from core.audit_log where id = :recent_au), 1::bigint, 'the last year of history stays');
select pg_temp.eq(pg_temp.err(format('update core.audit_log set changes = ''{}'' where id = %s', :recent_au)), 'audit_log_append_only', 'an audit entry is never changed');
select pg_temp.eq(pg_temp.err(format('delete from core.audit_log where id = %s', :recent_au)), 'audit_log_append_only', 'nor deleted, outside the retention purge');
select set_config('app.user_id', :'a1', false) \g /dev/null
set role erp_api;
select pg_temp.eq(pg_temp.err(format('update core.audit_log set changes = ''{}'' where id = %s', :recent_au)), '42501', 'an administrator does not edit the history over the API');
select pg_temp.eq(pg_temp.err(format('delete from core.audit_log where id = %s', :recent_au)), '42501', 'nor delete it');
select pg_temp.eq(pg_temp.err(format($$insert into core.audit_log (entity, entity_id, operation, changes, company_id) values ('core.party', %s, 'update', '{}', 1)$$, :ao)), '42501', 'nor write entries of their own');
select pg_temp.eq(pg_temp.err($$delete from core.llm_call$$) || '/' || pg_temp.err($$update core.llm_call set cost = 0$$), '42501/42501', 'nor delete or change the language-model usage log');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
select pg_temp.eq((select count(*) > 0 from core.audit_log where entity = 'core.party' and entity_id = :ao), true, 'recent history stays');
delete from core.setting where key = 'activity_retention_days';
select pg_temp.eq((select active from core.job where name = 'core.purge_activity'), true, 'a daily job applies the retention');

-- why it happened: the events and changes of one request share its transaction and carry its cause
begin;
set local app.cause = 'sales.order_confirm';
update sales.sales_order set note = 'why probe' where id = :mine;
select core.emit('sales.sales_order.confirmed', 'sales.sales_order', :mine, '{"name": "S-WHY"}'::jsonb, 1);
select pg_temp.eq((select cause from core.event where payload ->> 'name' = 'S-WHY'), 'sales.order_confirm', 'an event says which action caused it');
select pg_temp.eq((select a.txid = e.txid and a.cause = e.cause from core.audit_log a, core.event e
                    where a.entity = 'sales.sales_order' and a.entity_id = :mine and a.changes ? 'note' and e.payload ->> 'name' = 'S-WHY'), true,
                  'the change and the event of one request share its transaction and its cause');
commit;
select pg_temp.eq((select cause from core.audit_log where entity = 'core.party' and entity_id = :ao and operation = 'insert'), null::text, 'maintenance without a request has no cause');
select set_config('app.user_id', '', false) \g /dev/null
insert into core.job (name, command, schedule, next_run_at) values ('test.why', $$update core.party set ref = 'by a job' where id = $$ || :ao, '1 day', now() - interval '1 minute');
select core.run_due_jobs() \g /dev/null
select pg_temp.eq((select cause from core.audit_log where entity = 'core.party' and entity_id = :ao and changes ? 'ref' order by id desc limit 1), 'job:test.why', 'a job''s changes say which job made them');
delete from core.job where name = 'test.why';
select set_config('app.user_id', '1', false) \g /dev/null
