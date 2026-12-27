\set ON_ERROR_STOP 1
-- Insights (sql/35_insights.sql): saved questions, their verification, boards and their cards, definitions, subscriptions,
-- alerts and shares, each as the gateway runs them (core.begin_request with a key, then the user's database role), with
-- the refusals; then the worker's side (claims, alert transitions, in-app to-dos) and the plumbing API roles cannot call.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.code(q text) returns text language plpgsql as $$
declare d text;
begin execute q; return null;
exception when others then get stacked diagnostics d = pg_exception_detail; return coalesce(nullif(d, ''), split_part(sqlerrm, ':', 1)); end $$;

-- a salesperson, a sales manager (designs sales), an accountant (designs accounting), a member of staff, and two agents
insert into core.party (name, kind, company_id) values ('Ins Rep', 'person', 1), ('Ins Manager', 'person', 1), ('Ins Accountant', 'person', 1),
  ('Ins Staff', 'person', 1), ('Ins Reader', 'person', 1), ('Ins Writer', 'person', 1);
update core.party set email = lower(replace(name, ' ', '.')) || '@insights.example' where name like 'Ins %';
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case when name in ('Ins Reader', 'Ins Writer') then 'agent' else 'internal' end, 1 from core.party where name like 'Ins %';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login in ('ins.rep', 'ins.manager', 'ins.accountant', 'ins.staff') and r.code = 'employee')
  or (u.login = 'ins.rep' and r.code = 'sales_user') or (u.login = 'ins.manager' and r.code = 'sales_manager')
  or (u.login = 'ins.accountant' and r.code = 'accountant')
  or (u.login = 'ins.reader' and r.code = 'agent_readonly') or (u.login = 'ins.writer' and r.code = 'sales_user');
select core.api_key_create((select id from core.app_user where login = 'ins.rep'), 'insights') as k_rep,
       core.api_key_create((select id from core.app_user where login = 'ins.manager'), 'insights') as k_mgr,
       core.api_key_create((select id from core.app_user where login = 'ins.accountant'), 'insights') as k_acct,
       core.api_key_create((select id from core.app_user where login = 'ins.staff'), 'insights') as k_staff \gset
select (select id from core.app_user where login = 'ins.rep') as u_rep, (select id from core.app_user where login = 'ins.manager') as u_mgr,
       (select id from core.app_user where login = 'ins.staff') as u_staff, (select id from core.app_user where login = 'ins.reader') as u_reader,
       (select id from core.app_user where login = 'ins.writer') as u_writer \gset

-- 0. parameters: what the SQL names and what a value becomes
select pg_temp.eq(core.insight_sql_params('select 1 where a >= :from_on and b::date < :to_on and c = '':quoted'' and d = :to_on'), '{from_on,to_on}'::text[],
                  'parameters are the :names of the SQL, not casts nor quoted text');
select pg_temp.eq(core.insight_param_value('date', 'start_of_year'), date_trunc('year', current_date)::date::text, 'start_of_year is the first day of the year');
select pg_temp.eq(core.insight_param_value('date', '-30d'), (current_date - 30)::text, '-30d is thirty days ago');
select pg_temp.eq(pg_temp.code($q$select core.insight_param_value('date', 'yesterday-ish')$q$), 'param_invalid', 'a date that is not one is refused');
select pg_temp.eq(pg_temp.code($q$select core.insight_param_value('id', '12; drop')$q$), 'param_invalid', 'an id is digits only');
select pg_temp.eq(core.insight_domains('select * from sales.sales_order o join core.party p on p.id = o.party_id join accounting.journal_entry j on true'),
                  '{accounting,sales}'::text[], 'the domains a query reads, core left out');

-- 1. the salesperson saves questions: private until shared, the shape of the SQL and its parameters checked
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
insert into core.insight_question (title, prompt, sql_text, chart)
values ('Orders by state', 'How many orders per state?', 'select state, count(*) as n from sales.sales_order group by state', '{"type": "bar", "x": "state", "y": "n"}')
returning id as q_sales \gset
insert into core.insight_question (title, sql_text, params)
values ('Invoiced since', 'select count(*) as invoices from accounting.journal_entry where date >= :from_on', '[{"name": "from_on", "kind": "date", "default": "start_of_year"}]')
returning id as q_acct \gset
select pg_temp.eq(pg_temp.code($q$insert into core.insight_question (title, sql_text) values ('Two', 'select 1; select 2')$q$) like '%check constraint%', true,
                  'two statements are refused');
select pg_temp.eq(pg_temp.code($q$insert into core.insight_question (title, sql_text) values ('Write', 'delete from core.party')$q$) like '%check constraint%', true,
                  'anything but a SELECT is refused');
select pg_temp.eq(pg_temp.code($q$insert into core.insight_question (title, sql_text) values ('Undeclared', 'select 1 where 1 = :n')$q$), 'param_undeclared',
                  'a :name the params do not declare is refused');
select pg_temp.eq(pg_temp.code($q$insert into core.insight_question (title, sql_text, params) values ('Kind', 'select :n', '[{"name": "n", "kind": "colour"}]')$q$), 'param_invalid',
                  'a parameter kind outside date, number, id and text is refused');
select pg_temp.eq(pg_temp.code($q$insert into core.insight_question (title, sql_text, params) values ('Default', 'select :d', '[{"name": "d", "kind": "date", "default": "soon"}]')$q$), 'param_invalid',
                  'a default that does not fit its kind is refused');
select pg_temp.eq(pg_temp.code(format('select core.insight_question_verify(%s)', :q_sales)), 'not_a_verifier', 'a salesperson cannot verify a sales question');
commit;

-- 2. the manager does not see the private question; shared, they see it and verify it (they design sales), not the accounting one
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_mgr', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from core.insight_question where id = :q_sales), 0::bigint, 'a private question is its owner''s alone');
commit;
update core.insight_question set is_shared = true where id in (:q_sales, :q_acct);
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_mgr', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from core.insight_question where id in (:q_sales, :q_acct)), 2::bigint, 'shared, the company sees them');
select core.insight_question_verify(:q_sales) \g /dev/null
select pg_temp.eq((select verified_by from core.insight_question where id = :q_sales), :u_mgr::bigint, 'the sales manager verifies the sales question');
select pg_temp.eq(pg_temp.code(format('select core.insight_question_verify(%s)', :q_acct)), 'not_a_verifier', 'but not an accounting one');
select pg_temp.eq(pg_temp.code(format('update core.insight_question set verified_at = now() where id = %s', :q_acct)) like '%action%', true,
                  'verified_at is set by the action only');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_acct', null) x \gset
set local role :"dbr";
select core.insight_question_verify(:q_acct) \g /dev/null
select pg_temp.eq((select verified_at is not null from core.insight_question where id = :q_acct), true, 'the accountant verifies the accounting question');
commit;
select pg_temp.eq((select count(*) from core.event where topic = 'core.insight_question.verified' and entity_id in (:q_sales, :q_acct)), 2::bigint, 'each verification is an event');

-- 3. changing a verified question's SQL clears its verification; a definition is written by curators only
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
insert into core.insight_question (title, sql_text, is_shared) values ('Leads', 'select count(*) as n from crm.lead', true) returning id as q_leads \gset
commit;
select core.insight_question_verify(:q_leads) \g /dev/null
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
update core.insight_question set title = 'Leads (all)' where id = :q_leads;
select pg_temp.eq((select verified_at is not null from core.insight_question where id = :q_leads), true, 'a new title keeps the verification');
update core.insight_question set sql_text = 'select count(*) as n from crm.lead where active' where id = :q_leads;
select pg_temp.eq((select verified_at is null and verified_by is null from core.insight_question where id = :q_leads), true, 'new SQL is not verified');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
select pg_temp.eq(pg_temp.code($q$insert into core.insight_definition (title, body) values ('Revenue', 'whatever I say')$q$) like '%row-level security%', true,
                  'a member of staff cannot write a definition');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_mgr', null) x \gset
set local role :"dbr";
insert into core.insight_definition (title, body, context) values ('Fiscal year', 'The fiscal year starts on 1 January.', 'always'),
  ('Open order', 'An order is open while its state is sale and it is not fully delivered.', 'relevant');
select pg_temp.eq((select jsonb_array_length(core.insight_context('weather tomorrow') -> 'definitions')), 1, 'an unrelated question gets the always definitions only');
select pg_temp.eq((select jsonb_array_length(core.insight_context('which orders are still open?') -> 'definitions')), 2, 'a related one also gets the relevant definition');
select pg_temp.eq((select core.insight_context('orders per state please') -> 'examples' -> 0 ->> 'id')::bigint, :q_sales::bigint,
                  'and the verified question that resembles it, as an example');
select pg_temp.eq((select jsonb_array_length(core.insight_context('leads count') -> 'examples')), 0, 'an unverified question is never an example');
commit;

-- 4. boards: a shared board shows shared questions only, cards follow their board, parameters must exist
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
insert into core.insight_question (title, sql_text) values ('My pipeline', 'select count(*) as n from crm.lead') returning id as q_private \gset
insert into core.insight_board (title) values ('Monday review') returning id as b \gset
insert into core.insight_board_filter (board_id, name, kind, default_value) values (:b, 'period_from', 'date', 'start_of_year');
insert into core.insight_board_card (board_id, question_id, position) values (:b, :q_sales, 1), (:b, :q_private, 2);
insert into core.insight_board_card (board_id, question_id, position, param_map) values (:b, :q_acct, 3, '{"from_on": "filter:period_from"}');
select pg_temp.eq(pg_temp.code(format($q$insert into core.insight_board_card (board_id, question_id, param_map) values (%s, %s, '{"to_on": "today"}')$q$, :b, :q_acct)),
                  'param_unknown', 'a card maps only the parameters its question has');
select pg_temp.eq(pg_temp.code(format('update core.insight_board set is_shared = true where id = %s', :b)), 'question_not_shared',
                  'a board with a private question cannot be shared');
delete from core.insight_board_card where board_id = :b and question_id = :q_private;
update core.insight_board set is_shared = true where id = :b;
select pg_temp.eq(pg_temp.code(format('insert into core.insight_board_card (board_id, question_id) values (%s, %s)', :b, :q_private)), 'question_not_shared',
                  'nor take a private question once shared');
select pg_temp.eq(pg_temp.code(format('update core.insight_question set is_shared = false where id = %s', :q_sales)), 'question_in_use',
                  'a question a shared board shows stays shared');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from core.insight_board_card where board_id = :b), 2::bigint, 'the company reads a shared board''s cards');
select pg_temp.eq(pg_temp.code(format('insert into core.insight_board_card (board_id, question_id) values (%s, %s)', :b, :q_leads)) like '%row-level security%', true,
                  'but a member of staff cannot change someone else''s board');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_mgr', null) x \gset
set local role :"dbr";
insert into core.insight_board_card (board_id, question_id, position) values (:b, :q_leads, 4);
select pg_temp.eq((select count(*) from core.insight_board_card where board_id = :b), 3::bigint, 'a curator keeps a shared board');
commit;

-- 5. subscriptions and alerts: yourself, unless a curator; the recipient must see what is sent
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
select pg_temp.eq(pg_temp.code(format('insert into core.insight_subscription (board_id, recipient_id) values (%s, %s)', :b, :u_rep)), 'recipient_not_you',
                  'a member of staff subscribes nobody but themselves');
insert into core.insight_subscription (board_id, channel) values (:b, 'in_app') returning id as sub \gset
select pg_temp.eq(pg_temp.code(format($q$insert into core.insight_subscription (board_id, channel) values (%s, 'slack')$q$, :b)) like '%check constraint%', true,
                  'Slack needs a channel');
select pg_temp.eq(pg_temp.code(format($q$insert into core.insight_alert (question_id, column_name, op) values (%s, 'n', '>')$q$, :q_sales)) like '%check constraint%', true,
                  'a threshold alert needs its threshold');
insert into core.insight_alert (question_id, column_name, op, threshold, channel) values (:q_sales, 'n', '>', 15, 'in_app') returning id as al \gset
select pg_temp.eq(pg_temp.code($q$insert into core.insight_chat_destination (name, kind, webhook_url) values ('#team', 'discord', 'https://discord.com/api/webhooks/1/x')$q$) like '%row-level security%', true,
                  'only an administrator adds a chat channel');
commit;
insert into core.insight_chat_destination (name, kind, webhook_url, company_id) values ('#sales', 'slack', 'https://hooks.slack.com/services/T0/B0/x', 1) returning id as ch_slack \gset
insert into core.insight_chat_destination (name, kind, webhook_url, company_id) values ('#ops', 'discord', 'https://discord.com/api/webhooks/123456/abc_DEF-9', 1) returning id as ch_discord \gset
select pg_temp.eq(coalesce(pg_temp.code($q$insert into core.insight_chat_destination (name, kind, webhook_url, company_id) values ('#x', 'discord', 'https://evil.example/api/webhooks/1/x', 1)$q$) ~ '(check constraint|Failing row)', false), true,
                  'a Discord webhook must be a discord.com webhook address');
select pg_temp.eq(coalesce(pg_temp.code($q$insert into core.insight_chat_destination (name, kind, webhook_url, company_id) values ('#x', 'slack', 'https://discord.com/api/webhooks/1/x', 1)$q$) ~ '(check constraint|Failing row)', false), true,
                  'and a Slack one a hooks.slack.com address');
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
insert into core.insight_subscription (board_id, channel, chat_destination_id) values (:b, 'discord', :ch_discord);
select pg_temp.eq((select count(*) from core.insight_subscription where channel = 'discord'), 1::bigint, 'anyone subscribes themselves to a Discord channel');
select pg_temp.eq(pg_temp.code(format($q$insert into core.insight_subscription (board_id, channel, chat_destination_id) values (%s, 'discord', %s)$q$, :b, :ch_slack)),
                  'chat_destination_mismatch', 'a Discord subscription cannot post to a Slack channel');
rollback;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_mgr', null) x \gset
set local role :"dbr";
select pg_temp.eq(pg_temp.code(format('insert into core.insight_subscription (question_id, recipient_id) values (%s, %s)', :q_private, :u_mgr)), 'not_found',
                  'a private question cannot even be named by someone else');
insert into core.insight_subscription (board_id, recipient_id) values (:b, :u_rep) returning id as sub_rep \gset
select pg_temp.eq((select count(*) from core.insight_subscription where id = :sub), 0::bigint, 'someone else''s subscription is not listed');
commit;

-- 6. shares: every card verified; an embed is a core administrator's, as a read-only agent, framed by named origins
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
select pg_temp.eq(pg_temp.code(format($q$select core.insight_board_share(%s, 'public')$q$, :b)), 'question_not_verified_for_share',
                  'a board with an unverified card is not shared');
commit;
delete from core.insight_board_card where board_id = :b and question_id = :q_leads;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_rep', null) x \gset
set local role :"dbr";
select x ->> 'token' as tok, (x ->> 'id')::bigint as sh from core.insight_board_share(:b, 'public') x \gset
select pg_temp.eq(:'tok' like 'sis_%', true, 'a public share returns its token once');
select pg_temp.eq(pg_temp.code(format($q$select core.insight_board_share(%s, 'embed', '{}', %s, '{https://portal.example.com}')$q$, :b, :u_reader)) like 'permission denied%', true,
                  'only a core administrator embeds a board');
select core.insight_share_snapshot(:sh, '{"cards": []}') \g /dev/null
select pg_temp.eq((select snapshot_at is not null from core.insight_share where id = :sh), true, 'its owner stores the snapshot they saw');
commit;
select pg_temp.eq(has_column_privilege('erp_api', 'core.insight_share', 'token_hash', 'select'), false, 'the token hash is never returned by the API');
select pg_temp.eq(has_column_privilege('erp_api', 'core.insight_chat_destination', 'webhook_url', 'select'), false, 'nor a Slack or Discord webhook');
select pg_temp.eq((core.insight_share_open(:'tok') ->> 'board_id')::bigint, :b::bigint, 'the token opens its board');
select pg_temp.eq(core.insight_share_open('sis_nope'), null::jsonb, 'an unknown token opens nothing');
select pg_temp.eq(pg_temp.code(format($q$select core.insight_board_share(%s, 'embed', '{}', %s, '{https://portal.example.com}')$q$, :b, :u_writer)), 'share_principal_not_read_only',
                  'an embed''s agent may only read');
select pg_temp.eq(pg_temp.code(format($q$select core.insight_board_share(%s, 'embed', '{}', %s, '{http://portal.example.com/page}')$q$, :b, :u_reader)), 'origin_invalid',
                  'origins are https, without a path');
select x ->> 'token' as etok from core.insight_board_share(:b, 'embed', '{"period_from": "2026-01-01"}', :u_reader, '{https://portal.example.com}') x \gset
select pg_temp.eq(core.insight_share_open(:'etok') -> 'locked_params' ->> 'period_from', '2026-01-01', 'an embed carries its locked filters');
begin;
select set_config('app.user_id', '', true) \g /dev/null
select pg_temp.eq((core.insight_share_begin(:'etok') ->> 'principal_id')::bigint, :u_reader::bigint, 'an embed token takes on its agent');
select pg_temp.eq(core.uid(), :u_reader::bigint, 'for the rest of the transaction');
rollback;
begin;
select set_config('app.user_id', '', true) \g /dev/null
select pg_temp.eq(core.insight_share_begin(:'tok'), null::jsonb, 'a public token takes on nobody');
rollback;
insert into core.user_role (user_id, role_id) select :u_reader, id from core.role where code = 'sales_user';
begin;
select set_config('app.user_id', '', true) \g /dev/null
select pg_temp.eq(core.insight_share_begin(:'etok'), null::jsonb, 'an agent given more than reading since stops its embed');
rollback;
delete from core.user_role where user_id = :u_reader and role_id = (select id from core.role where code = 'sales_user');
select core.insight_share_revoke(:sh) \g /dev/null
select pg_temp.eq(core.insight_share_open(:'tok'), null::jsonb, 'a revoked share opens nothing');
select pg_temp.eq((select snapshot from core.insight_share where id = :sh), null::jsonb, 'and its snapshot is gone');

-- 7. the worker: claims what is due, runs it as the recipient, tells an alert once per crossing, files in-app to-dos
update core.insight_subscription set next_run_at = now() - interval '1 minute' where id in (:sub, :sub_rep);
update core.insight_alert set next_check_at = now() - interval '1 minute' where id = :al;
create temp table claimed as select * from core.insight_claim(10);
select pg_temp.eq((select count(*) from claimed where kind = 'digest'), 2::bigint, 'the due subscriptions are claimed');
select pg_temp.eq((select count(*) from claimed where kind = 'alert'), 1::bigint, 'and the due alert');
select pg_temp.eq((select email from claimed where recipient_id = :u_rep), 'ins.rep@insights.example', 'with the recipient''s address');
select pg_temp.eq((select count(*) from core.insight_claim(10)), 0::bigint, 'a claim moves the next run on: nothing is claimed twice');
select pg_temp.eq((select next_run_at > now() + interval '6 days' from core.insight_subscription where id = :sub), true, 'the next send is a schedule away');
select delivery_id as dal from claimed where kind = 'alert' \gset
select delivery_id as dsub from claimed where kind = 'digest' and recipient_id = :u_staff \gset
select pg_temp.eq(core.insight_alert_evaluate(:dal, 20), true, 'a value over the line triggers the alert');
select pg_temp.eq(core.insight_alert_evaluate(:dal, 22), false, 'still over: no second message');
select pg_temp.eq(core.insight_alert_evaluate(:dal, 10), false, 'back under: nothing to tell');
select pg_temp.eq(core.insight_alert_evaluate(:dal, 30), true, 'over again: told again');
select core.insight_result(:dsub, 'sent', null, 3, 'Monday review: 3 rows') \g /dev/null
select pg_temp.eq((select count(*) from comms.activity where entity = 'core.insight_board' and entity_id = :b and owner_id = :u_staff), 1::bigint,
                  'an in-app delivery is a to-do in the recipient''s My work');
select pg_temp.eq((select status || ':' || rows_count from core.insight_delivery where id = :dsub), 'sent:3', 'the delivery records how it went');

-- 8. begin_as sets a user's identity for the worker and the embed; API roles call none of the plumbing
begin;
select set_config('app.user_id', '', true) \g /dev/null
select x ->> 'db_role' as dbr from core.begin_as(:u_rep) x \gset
select pg_temp.eq(core.uid(), :u_rep::bigint, 'begin_as sets the user');
set local role :"dbr";
select pg_temp.eq((select count(*) from core.insight_question where id = :q_private), 1::bigint, 'and runs with their row-level security');
rollback;
begin;
select pg_temp.eq(pg_temp.code(format('select core.begin_as(%s)', :u_rep)) = 'core.begin_as', true, 'begin_as refuses once an identity is set');
rollback;
select pg_temp.eq(has_function_privilege('erp_api', 'core.begin_as(bigint)', 'execute') or has_function_privilege('erp_gateway', 'core.begin_as(bigint)', 'execute'), false,
                  'neither the API role nor the gateway can call begin_as');
select pg_temp.eq(has_function_privilege('erp_gateway', 'core.insight_share_begin(text)', 'execute') and has_function_privilege('erp_gateway', 'core.insight_share_open(text)', 'execute')
                  and not has_function_privilege('erp_api', 'core.insight_share_begin(text)', 'execute'), true,
                  'the gateway opens shares and takes on an embed''s agent; API callers cannot');
select pg_temp.eq(has_function_privilege('erp_api', 'core.insight_claim(int)', 'execute') or has_function_privilege('erp_api', 'core.insight_result(bigint, text, text, int, text)', 'execute')
                  or has_function_privilege('erp_api', 'core.insight_alert_evaluate(bigint, numeric)', 'execute') or has_function_privilege('erp_gateway', 'core.insight_claim(int)', 'execute'),
                  false, 'nor the worker''s and the share functions');
select pg_temp.eq((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'core' and p.proname in ('begin_as', 'insight_claim', 'insight_result', 'insight_alert_evaluate', 'insight_share_open', 'insight_share_begin', 'insight_share_snapshot')
                      and obj_description(p.oid) like '@action%'), 0::bigint, 'none of them is published as an action');
