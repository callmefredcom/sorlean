\set ON_ERROR_STOP 1
-- Workflows: definition rights, the structured-condition compiler, event starts, automated steps (trusted), waits,
-- approvals (reject -> end / goto), attention + retry, working-day due dates, RLS of runs and tasks, versions, escalation.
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
-- a business error with the given problem code (SQLSTATE ERP01, code in the detail)
create or replace function pg_temp.code(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_state text; v_detail text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_state = returned_sqlstate, v_detail = pg_exception_detail; end;
  if v_state is distinct from 'ERP01' or v_detail is distinct from p_code then
    raise exception 'ASSERT % : expected code %, got % (%)', msg, p_code, coalesce(v_detail, 'success'), coalesce(v_state, '-');
  end if;
  raise notice 'ok  %', msg;
end $$;

-- fixtures: a sales designer (maria: sales admin), an accountant (alex), a manager (wfmgr) above Sam in the org chart
insert into core.party (id, name, kind) overriding system value values (601,'Maria Manager','person'),(602,'Alex Accountant','person'),(603,'Walt Manager','person');
insert into core.app_user (id, login, party_id, kind, company_id) overriding system value values (601,'maria',601,'internal',1),(602,'alex',602,'internal',1),(603,'wfmgr',603,'internal',1);
insert into core.role (code, name) values ('wf_sales_admin', 'Sales administrator (test)');
insert into core.role_grant (role_id, domain, level, scope) select id, 'sales', 'admin', 'all' from core.role where code = 'wf_sales_admin';
insert into core.user_role select u.id, r.id from core.app_user u join core.role r on
 (u.login = 'maria' and r.code in ('employee','sales_manager','wf_sales_admin')) or (u.login = 'alex' and r.code in ('employee','accountant')) or (u.login = 'wfmgr' and r.code = 'employee');
insert into hr.employee (name, user_id, calendar_id) values ('Walt Manager', 603, 1001);
insert into hr.employee (name, user_id, calendar_id, manager_id) values ('Sam Sales', 501, 1001, (select id from hr.employee where user_id = 603));
select pg_temp.eq((select count(*) from core.event where topic = 'hr.employee.created' and entity = 'hr.employee' and entity_id = (select id from hr.employee where user_id = 501)), 1::bigint, 'creating an employee emits hr.employee.created');
select pg_temp.eq((select count(*) from core.event_topics() t where t in ('sales.sales_order.confirmed','hr.expense.submitted','hr.expense.paid','comms.activity.done','hr.employee.created','core.workflow.run.done')), 6::bigint, 'event_topics lists emitted topics, including the new ones');

-- the structured-condition compiler (the API filter grammar), as the owner
select pg_temp.eq(core.filter_predicate('sales.sales_order', '{"gross_total": {"gt": 10000}}'), $$(r.gross_total > '10000'::numeric)$$, 'filter_predicate: gt on a numeric column');
select pg_temp.eq(core.filter_predicate('sales.sales_order', '{"state": "draft"}'), $$r.state = 'draft'::text$$, 'filter_predicate: bare value = eq');
select pg_temp.eq(core.filter_predicate('sales.sales_order', '{"state": {"in": ["sent","confirmed"]}}'), $$(r.state = any('{sent,confirmed}'::text[]))$$, 'filter_predicate: in');
select pg_temp.eq(core.filter_predicate('sales.sales_order', '{"or": [{"state": "draft"}, {"not": {"party_id": {"is_null": true}}}]}'), $$(r.state = 'draft'::text or not ((r.party_id is null)))$$, 'filter_predicate: or / not / is_null');
select pg_temp.eq(core.filter_predicate('sales.sales_order', '{"and": [{"gross_total": {"gte": 1, "lte": 5}}, {"name": {"ilike": "S%"}}]}'), $$((r.gross_total >= '1'::numeric and r.gross_total <= '5'::numeric) and (r.name::text ilike 'S%'))$$, 'filter_predicate: and with two operators');
select pg_temp.eq(core.filter_predicate('sales.sales_order', null), 'true', 'filter_predicate: no filter = true');
select pg_temp.code($$select core.filter_predicate('sales.sales_order', '{"nope": 1}')$$, 'unknown_column', 'filter_predicate rejects unknown columns');
select pg_temp.code($$select core.filter_predicate('sales.sales_order', '{"state": {"between": [1,2]}}')$$, 'unknown_operator', 'filter_predicate rejects unknown operators');
select pg_temp.code($$select core.filter_predicate('sales.sales_order', '{"or": {"state": "draft"}}')$$, 'bad_filter', 'or takes an array');
select pg_temp.eq(core.workflow_eval('sales.sales_order', 1001, '{"gross_total": {"gt": 10000}, "state": {"in": ["confirmed","done"]}}', null), true, 'workflow_eval: structured condition true on the record');
select pg_temp.eq(core.workflow_eval('sales.sales_order', 1002, '{"gross_total": {"gt": 10000}}', null), false, 'workflow_eval: false when it does not hold');
select pg_temp.eq(core.workflow_eval('sales.sales_order', 1002, '{"gross_total": {"lt": 1000}}', 'r.state = e.payload ->> ''state''', '{"state": "confirmed"}'), true, 'workflow_eval: raw SQL sees the record and the event payload');
-- a raw condition runs read-only with the API's rights, for the current user, within the workflow's company
select pg_temp.eq(core.workflow_eval('sales.sales_order', 1001, null, 'exists (select 1 from core.company c where c.id = 1)'), true, 'workflow_eval: raw SQL reads the workflow''s company');
select pg_temp.eq(core.workflow_eval('sales.sales_order', 1001, null, 'exists (select 1 from core.company c where c.id = 2)'), false, 'workflow_eval: and no other company');
select pg_temp.code($$select core.workflow_eval('sales.sales_order', 1001, null, 'exists (select 1 from core.credential c where c.secret_hash is not null)')$$, 'invalid_condition', 'workflow_eval: secret columns are out of its reach');
select pg_temp.code($$select core.workflow_eval('sales.sales_order', 1001, null, 'core.notification_mute(''sales.%'') is not null')$$, 'invalid_condition', 'workflow_eval: raw SQL writes nothing');
select pg_temp.eq((select preferences #> '{notifications,muted}' from core.app_user where id = 1), null::jsonb, 'workflow_eval: the write it tried is not there');
do $$
declare v_msg text;
begin
  begin
    perform core.workflow_eval('sales.sales_order', 1001, null, '(select c.name from core.company c where c.id = 1)::int > 0');
  exception when others then v_msg := sqlerrm;
  end;
  perform pg_temp.eq(v_msg like '%SQLSTATE 22P02%' and v_msg not like '%Acme%', true, 'workflow_eval: a failing condition gives its SQLSTATE, never a value it read');
  perform set_config('app.company_ids', '1,2', true);
  perform core.trust_begin();
  perform core.workflow_eval('sales.sales_order', 1001, null, 'r.id > 0');
  perform pg_temp.eq(core.uid() || '/' || current_setting('app.company_ids') || '/' || current_setting('transaction_read_only') || '/' || core.is_trusted(), '1/1,2/off/true',
                     'workflow_eval: afterwards the identity, the read-write mode and the trust are the caller''s again');
  perform core.trust_end();
end $$;

-- working days: Friday + 1 = Monday; a public holiday is skipped; no calendar = Mon-Fri
select pg_temp.eq(core.add_work_days(1001, '2026-12-18', 1), '2026-12-21'::date, 'add_work_days: Friday + 1 working day = Monday');
select pg_temp.eq(core.add_work_days(1001, '2026-12-14', 0), '2026-12-14'::date, 'add_work_days: 0 days = same day');
insert into core.time_off (kind, name, period) values ('public_holiday', 'Test holiday', '[2026-12-21 00:00+00,2026-12-22 00:00+00)');
select pg_temp.eq(core.add_work_days(1001, '2026-12-18', 1), '2026-12-22'::date, 'add_work_days: a public holiday is skipped');
select pg_temp.eq(core.add_work_days(1001, '2026-12-14', 5), '2026-12-22'::date, 'add_work_days: five working days across a weekend and the holiday');
select pg_temp.eq(core.add_work_days(null, '2026-12-11', 1), '2026-12-14'::date, 'add_work_days: Mon-Fri without a calendar');

-- database roles the gateway would use for each person
select set_config('app.user_id','501',false) \g /dev/null
select core.request_role() as role_sam \gset
select set_config('app.user_id','502',false) \g /dev/null
select core.request_role() as role_sue \gset
select set_config('app.user_id','601',false) \g /dev/null
select core.request_role() as role_maria \gset
select set_config('app.user_id','602',false) \g /dev/null
select core.request_role() as role_alex \gset
select set_config('app.user_id','603',false) \g /dev/null
select core.request_role() as role_wfmgr \gset
select set_config('app.user_id','1',false) \g /dev/null
select core.request_role() as role_admin \gset
grant :"role_sam", :"role_sue", :"role_maria", :"role_alex", :"role_wfmgr", :"role_admin" to erp_login;
set session authorization erp_login;

-- ---------------------------------------------------------------------
-- definitions: who may design, and what the triggers validate
-- ---------------------------------------------------------------------
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
select pg_temp.denied($$insert into core.workflow (entity, name) values ('sales.sales_order', 'Nope')$$, '{42501}', 'an employee cannot define workflows');

set role :"role_maria";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','601',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_maria";
insert into core.workflow (entity, name, description, trigger_topic, trigger_filter)
values ('sales.sales_order', 'Large order approval', 'Orders above 10k need a manager', 'sales.sales_order.confirmed', '{"gross_total": {"gt": 10000}}') returning id as wf_a \gset
select pg_temp.eq((select family_id = id and version = 1 from core.workflow where id = :wf_a), true, 'a sales administrator defines a sales workflow (family = itself, version 1)');
select pg_temp.denied($$insert into core.workflow (entity, name) values ('hr.expense', 'Nope')$$, '{42501}', 'but not an HR one');
select pg_temp.code($$insert into core.workflow (entity, name, trigger_topic) values ('sales.sales_order', 'Typo', 'sales.sales_order.confirmd')$$, 'unknown_topic', 'unknown trigger topic refused');
select pg_temp.code($$insert into core.workflow (entity, name, trigger_filter) values ('sales.sales_order', 'Typo', '{"amount": {"gt": 1}}')$$, 'unknown_column', 'trigger filter on an unknown column refused');
select pg_temp.code($$insert into core.workflow (entity, name, trigger_sql) values ('sales.sales_order', 'SQL', 'r.gross_total > 1')$$, 'sql_condition_admin_only', 'raw SQL conditions are for core administrators only');
select pg_temp.code($$insert into core.workflow (entity, name) values ('sales.nope', 'Bad')$$, 'unknown_entity', 'unknown entity refused');
insert into core.workflow_step (workflow_id, sequence, label, mode, action) values (:wf_a, 10, 'Create invoice', 'automated', 'sales.order_create_invoice') returning id as a10 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, due_days, reject_action, on_reject, show_fields, instructions)
values (:wf_a, 20, 'Sales manager approval', 'approval', 'role', (select id from core.role where code = 'sales_manager'), 2, 'sales.order_cancel', 'end', '{name,gross_total}', 'Check margin and credit.') returning id as a20 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, action, action_args) values (:wf_a, 30, 'Post the invoice', 'automated', 'accounting.journal_entry_post', '{"p_journal_entry_id": "$result.10"}') returning id as a30 \gset
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, action) values ($$ || :wf_a || $$, 99, 'Bad', 'automated', 'sales.nope')$$, 'unknown_action', 'a step must name an @action function');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, action) values ($$ || :wf_a || $$, 99, 'Bad', 'automated', 'core.trust_begin')$$, 'unknown_action', 'an internal function is not an action');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, action, action_args) values ($$ || :wf_a || $$, 99, 'Bad', 'automated', 'accounting.journal_entry_post', '{"entry": 1}')$$, 'unknown_action_argument', 'action_args keys must be parameters of the action');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode) values ($$ || :wf_a || $$, 99, 'Bad', 'wait')$$, 'condition_required', 'a wait step needs a condition');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode) values ($$ || :wf_a || $$, 99, 'Bad', 'approval')$$, 'assignee_required', 'an approval needs an assignee');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind) values ($$ || :wf_a || $$, 99, 'Bad', 'manual', 'role')$$, 'assignee_required', 'assignee_kind role needs the role');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, show_fields) values ($$ || :wf_a || $$, 99, 'Bad', 'manual', 'initiator', '{nope}')$$, 'unknown_column', 'show_fields must be record columns');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, capture) values ($$ || :wf_a || $$, 99, 'Bad', 'manual', 'initiator', '[{"key": "x", "data_type": "blob"}]')$$, 'invalid_capture', 'capture definitions are typed');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql, wait_topic) values ($$ || :wf_a || $$, 40, 'Paid', 'wait', 'true', 'accounting.journal_entry.paid')$$, 'sql_condition_admin_only', 'a designer cannot write a raw SQL step condition');

-- the core administrator adds the SQL wait (the order has no "paid" column) and the closing automated step
set role :"role_admin";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_admin";
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql) values ($$ || :wf_a || $$, 40, 'Paid', 'wait', 'r.nope = 1')$$, 'invalid_condition', 'raw SQL is dry-run: a bad predicate is refused');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql) values ($$ || :wf_a || $$, 40, 'Paid', 'wait', 'true; delete from core.event')$$, 'invalid_condition', 'and so is anything but one expression');
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql) values ($$ || :wf_a || $$, 40, 'Paid', 'wait', '(select string_agg(secret_hash, '','') from core.credential)::int > 0')$$,
                    'invalid_condition', 'raw SQL is compiled with the API''s rights: no secret column');
insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql, wait_topic, due_days, escalate)
values (:wf_a, 40, 'Paid', 'wait', $$exists (select 1 from accounting.journal_entry m join accounting.journal_line ml on ml.journal_entry_id = m.id join sales.sales_order_line sl on sl.id = ml.sales_order_line_id where sl.order_id = r.id and m.state = 'posted' and m.payment_status = 'paid')$$, 'accounting.journal_entry.paid', 30, true) returning id as a40 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, action, action_args)
values (:wf_a, 50, 'Thank-you note', 'automated', 'comms.post_message', '{"p_entity": "sales.sales_order", "p_body": "Thank you for your order", "p_kind": "comment"}') returning id as a50 \gset

-- expense approval: manual check with capture, approval by the manager (goto on reject), posting by accounting, wait for reimbursement
insert into core.workflow (entity, name, trigger_topic) values ('hr.expense', 'Expense approval', 'hr.expense.submitted') returning id as wf_b \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, due_days, capture)
values (:wf_b, 10, 'Check receipt', 'manual', 'initiator', 3, '[{"key": "ok", "label": "Receipt attached", "data_type": "boolean", "required": true}]') returning id as b10 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, due_days, action, on_reject, reject_goto_step_id, show_fields)
values (:wf_b, 20, 'Manager approval', 'approval', 'employee_manager', 2, 'hr.expense_approve', 'goto', :b10, '{name,total}') returning id as b20 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, due_days, action, condition_filter)
values (:wf_b, 30, 'Post to accounting', 'action', 'role', (select id from core.role where code = 'accountant'), 5, 'hr.expense_post', '{"state": {"in": ["posted", "paid"]}}') returning id as b30 \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, condition_filter, wait_topic, due_days)
values (:wf_b, 40, 'Reimbursed', 'wait', '{"state": "paid"}', 'hr.expense.paid', 10) returning id as b40 \gset
select pg_temp.code($$insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, on_reject, reject_goto_step_id) values ($$ || :wf_b || $$, 99, 'Bad', 'approval', 'initiator', 'goto', $$ || :a10 || $$)$$, 'invalid_goto', 'goto must target a step of the same workflow');

-- a manual-start workflow whose automated step may fail
insert into core.workflow (entity, name, trigger_topic) values ('sales.sales_order', 'Confirm now', null) returning id as wf_c \gset
insert into core.workflow_step (workflow_id, sequence, label, mode, action) values (:wf_c, 10, 'Confirm', 'automated', 'sales.order_confirm') returning id as c10 \gset
select pg_temp.eq((select count(*) from core.workflow_step where workflow_id in (:wf_a, :wf_b, :wf_c)), 10::bigint, 'ten steps defined');

-- ---------------------------------------------------------------------
-- event start with a condition; the automated first step runs trusted in the salesperson's transaction
-- ---------------------------------------------------------------------
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
insert into sales.sales_order (party_id) values (10) returning id as o_small \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_small, (select id from catalog.variant where product_id = 1), 50);
insert into sales.sales_order (party_id) values (10) returning id as o_big1 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_big1, (select id from catalog.variant where product_id = 1), 150);
insert into sales.sales_order (party_id) values (10) returning id as o_big2 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_big2, (select id from catalog.variant where product_id = 1), 150);
select pg_temp.eq((select count(*) from core.workflow where id = :wf_a), 1::bigint, 'a salesperson sees the sales workflow definition');
select sales.order_confirm(:o_small) \g /dev/null
select pg_temp.eq((select count(*) from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_small), 0::bigint, 'a 6k order confirmed: no run (condition gross_total > 10000)');
select sales.order_confirm(:o_big1) \g /dev/null
select id as run1 from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_big1 \gset
select pg_temp.eq((select status || '/' || version from core.workflow_run where id = :run1), 'running/1', 'an 18k order confirmed: a run started (version 1)');
select pg_temp.eq((select s.label from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id where r.id = :run1), 'Sales manager approval', 'the automated first step ran and the approval is active');
select pg_temp.eq((select sr.status || '/' || (sr.result ->> 'actor') from core.workflow_step_run sr where run_id = :run1 and step_id = :a10), 'done/workflow', 'automated step done by the workflow');
select (sr.result ->> 'value')::bigint as inv1 from core.workflow_step_run sr where run_id = :run1 and step_id = :a10 \gset
select pg_temp.eq((select origin || '/' || state from accounting.journal_entry where id = :inv1), (select name from sales.sales_order where id = :o_big1) || '/draft', 'result.value is the invoice the trusted step created in the salesperson''s transaction');
select pg_temp.eq((select owner_id from core.workflow_task where run_id = :run1 and step_id = :a20), 601::bigint, 'the approval task went to the sales manager (role assignee)');
select pg_temp.eq((select t.state || '/' || ty.code from core.workflow_task t join comms.activity a on a.id = t.activity_id join comms.activity_type ty on ty.id = a.type_id where t.run_id = :run1 and t.step_id = :a20), 'planned/approval', 'as a planned approval activity');
select pg_temp.eq((select count(*) from comms.message where entity = 'sales.sales_order' and entity_id = :o_big1 and body like 'Workflow started:%'), 1::bigint, 'the run is logged on the record');
reset role; reset session authorization;
select set_config('app.user_id','1',false) \g /dev/null
select core.emit('sales.sales_order.confirmed', 'sales.sales_order', :o_big1, '{}', 1) \g /dev/null
select pg_temp.eq((select count(*) from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_big1), 1::bigint, 're-emitting the event does not start a second run');
select pg_temp.eq((select core.workflow_args(s, r, 'hr.expense_refuse', '{"p_reason": "$feedback"}', '{"feedback": "too high"}')
                     from core.workflow_step s, core.workflow_run r where s.id = :a20 and r.id = :run1),
                  format($$p_expense_id => '%s'::bigint, p_reason => 'too high'::text$$, :o_big1), 'workflow_args: the record id for the first *_id parameter, $feedback mapped');
select pg_temp.eq((select core.workflow_args(s, r, 'sales.order_create_invoice', '{"p_downpayment_percent": 30, "p_post": "$record.is_locked"}', '{}')
                     from core.workflow_step s, core.workflow_run r where s.id = :a10 and r.id = :run1),
                  format($$p_order_id => '%s'::bigint, p_downpayment_percent => '30'::numeric, p_post => 'true'::boolean$$, :o_big1), 'workflow_args: literals and $record.<column>');

-- ---------------------------------------------------------------------
-- approval: reject ends the run and runs the reject action; approve runs the rest (trusted) up to the wait
-- ---------------------------------------------------------------------
set session authorization erp_login;
set role :"role_maria";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','601',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_maria";
select id as sr1_20 from core.workflow_step_run where run_id = :run1 and step_id = :a20 \gset
select pg_temp.eq((select count(*) from core.workflow_task where owner_id = 601 and state = 'planned'), 1::bigint, 'My work: the manager has one workflow task');
select pg_temp.eq((select snapshot ->> 'name' from core.workflow_task where step_run_id = :sr1_20), (select name from sales.sales_order where id = :o_big1), 'show_fields snapshot on the task');
select pg_temp.code($$select core.workflow_step_complete($$ || :sr1_20 || $$, 'done')$$, 'invalid_outcome', 'an approval ends with approved or rejected');
select pg_temp.code($$select core.workflow_step_complete($$ || :sr1_20 || $$, 'rejected')$$, 'feedback_required', 'rejecting needs a reason');
select pg_temp.code($$select comms.activity_done((select activity_id from core.workflow_step_run where id = $$ || :sr1_20 || $$))$$, 'workflow_task', 'a workflow task cannot be closed as a plain activity');
select pg_temp.eq(core.workflow_step_complete(:sr1_20, 'rejected', 'Margin too thin'), :run1::bigint, 'manager rejects');
select pg_temp.eq((select status || '/' || outcome || '/' || note from core.workflow_run where id = :run1), 'rejected/rejected/Margin too thin', 'on_reject end: the run is rejected');
select pg_temp.eq((select state from sales.sales_order where id = :o_big1), 'cancelled', 'the reject action (sales.order_cancel) ran with the approver''s rights');
select pg_temp.eq((select state from accounting.journal_entry where id = :inv1), 'cancelled', 'and cancelled the draft invoice');
select pg_temp.eq((select count(*) from core.workflow_step_run where run_id = :run1 and status = 'pending'), 3::bigint, 'the remaining steps stay pending');

set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
select sales.order_confirm(:o_big2) \g /dev/null
select id as run2 from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_big2 \gset
select (sr.result ->> 'value')::bigint as inv2 from core.workflow_step_run sr where run_id = :run2 and step_id = :a10 \gset
select id as sr2_20 from core.workflow_step_run where run_id = :run2 and step_id = :a20 \gset
select pg_temp.denied($$select core.workflow_step_complete($$ || :sr2_20 || $$, 'approved')$$, '{42501}', 'the salesperson cannot approve the manager''s step');
update comms.activity set owner_id = 501 where id = (select activity_id from core.workflow_step_run where id = :sr2_20);
select pg_temp.eq((select owner_id from comms.activity where id = (select activity_id from core.workflow_step_run where id = :sr2_20)), 501::bigint, 'a task can be reassigned freely, even to the person who started the run');
select pg_temp.denied($$select core.workflow_step_complete($$ || :sr2_20 || $$, 'approved')$$, '{42501}', 'who started the run cannot approve it, even holding the task');
update comms.activity set owner_id = 601 where id = (select activity_id from core.workflow_step_run where id = :sr2_20);
select pg_temp.denied($$select accounting.journal_entry_post($$ || :inv2 || $$)$$, '{42501,ERP01}', 'nor post the invoice himself');
set role :"role_maria";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','601',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_maria";
select pg_temp.denied($$select accounting.journal_entry_post($$ || :inv2 || $$)$$, '{42501,ERP01}', 'the sales manager cannot post invoices either');
select pg_temp.eq(core.workflow_step_complete(:sr2_20, 'approved', 'Fine'), :run2::bigint, 'manager approves');
select pg_temp.eq((select state from accounting.journal_entry where id = :inv2), 'posted', 'the automated step posted the invoice, trusted, in the manager''s transaction');
select pg_temp.eq((select s.label || '/' || sr.status from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id where r.id = :run2), 'Paid/active', 'the run waits for payment');
select pg_temp.eq((select due_on from core.workflow_step_run where run_id = :run2 and step_id = :a40), core.add_work_days(core.workflow_calendar(501, 1), current_date, 30), 'a wait step gets a due date in working days');
select pg_temp.eq((select core.workflow_check(:run2)), 'running', 'Check now: still running (not paid)');

-- escalation: an overdue wait is flagged once, with a task for the initiator's manager
reset role; reset session authorization;
select set_config('app.user_id','1',false) \g /dev/null
update core.workflow_step_run set due_on = current_date - 1 where run_id = :run2 and step_id = :a40;
select pg_temp.eq((select core.workflow_escalate()), 1, 'escalate flags the overdue wait');
select pg_temp.eq((select escalated_at is not null from core.workflow_step_run where run_id = :run2 and step_id = :a40), true, 'escalated_at set');
select pg_temp.eq((select count(*) from core.event where topic = 'core.workflow.task.overdue' and entity_id = :o_big2), 1::bigint, 'core.workflow.task.overdue emitted');
select pg_temp.eq((select count(*) from comms.activity where entity = 'sales.sales_order' and entity_id = :o_big2 and owner_id = 603 and summary like 'Overdue:%' and state = 'planned'), 1::bigint, 'escalate: a task for the manager of the initiator');
select pg_temp.eq((select core.workflow_escalate()), 0, 'a second run flags nothing new');
select pg_temp.eq((select active from core.job where name = 'core.workflow_escalate'), true, 'escalation is a daily job');
set session authorization erp_login;

-- the payment completes the wait (wait_topic accounting.journal_entry.paid, the invoice is not the record) and the thank-you step
set role :"role_alex";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','602',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_alex";
select accounting.register_payment(array[:inv2]::bigint[], 3) \g /dev/null
select pg_temp.eq((select status || '/' || outcome from core.workflow_run where id = :run2), 'done/done', 'payment advanced the wait; the run is done');
select pg_temp.eq((select count(*) from comms.message where entity = 'sales.sales_order' and entity_id = :o_big2 and body = 'Thank you for your order' and kind = 'comment'), 1::bigint, 'the closing automated step posted the thank-you note');
select pg_temp.eq((select count(*) from core.workflow_step_run where run_id = :run2 and status = 'done'), 5::bigint, 'all five steps done');
select pg_temp.eq((select count(*) from core.event where topic in ('core.workflow.run.started','core.workflow.run.done') and entity_id = :o_big2), 2::bigint, 'run started / done events');

-- ---------------------------------------------------------------------
-- expense: capture, approval with goto, action step run by the accountant, wait on hr.expense.paid, and RLS
-- ---------------------------------------------------------------------
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
insert into hr.expense (employee_id, name, total, currency_id) values ((select id from hr.employee where user_id = 501), 'Taxi', 60, 1) returning id as exp1 \gset
select hr.expense_submit(:exp1) \g /dev/null
select id as runb from core.workflow_run where entity = 'hr.expense' and entity_id = :exp1 \gset
select id as srb_10 from core.workflow_step_run where run_id = :runb and step_id = :b10 \gset
select id as srb_20 from core.workflow_step_run where run_id = :runb and step_id = :b20 \gset
select id as srb_30 from core.workflow_step_run where run_id = :runb and step_id = :b30 \gset
select pg_temp.eq((select owner_id || '/' || step_label from core.workflow_task where step_run_id = :srb_10), '501/Check receipt', 'submitting the expense started the run: first task for the initiator');
select pg_temp.eq((select due_on from comms.activity where id = (select activity_id from core.workflow_step_run where id = :srb_10)), core.add_work_days(1001, current_date, 3), 'due in 3 working days of the assignee''s calendar');
select pg_temp.code($$select comms.activity_done((select activity_id from core.workflow_step_run where id = $$ || :srb_10 || $$))$$, 'workflow_task', 'the task holder cannot close it as a plain activity either');
select pg_temp.code($$select core.workflow_step_complete($$ || :srb_10 || $$, 'done')$$, 'invalid_capture', 'a required capture field is checked');
select pg_temp.code($$select core.workflow_step_complete($$ || :srb_10 || $$, 'done', null, '{"ok": "yes"}')$$, 'invalid_capture', 'and typed');
select pg_temp.code($$select core.workflow_step_complete($$ || :srb_20 || $$, 'approved')$$, 'step_not_active', 'a pending step cannot be completed');
select core.workflow_step_complete(:srb_10, 'done', 'Receipt is in the envelope', '{"ok": true}') \g /dev/null
select pg_temp.eq((select result -> 'captured' from core.workflow_step_run where id = :srb_10), '{"ok": true}'::jsonb, 'captured values stored on the step run');
select pg_temp.eq((select owner_id from core.workflow_task where step_run_id = :srb_20), 603::bigint, 'approval assigned to the employee''s manager');
select pg_temp.eq((select count(*) from core.workflow_task where owner_id = 501 and state = 'planned'), 0::bigint, 'My work: the salesperson''s task is closed');
select id as act_b10_first from comms.activity where id = (select activity_id from core.workflow_step_run where id = :srb_10) \gset

-- the manager sees the run and the task (with the snapshot) but not the private expense; a third employee sees neither
set role :"role_wfmgr";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','603',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_wfmgr";
select pg_temp.eq((select count(*) from hr.expense where id = :exp1), 0::bigint, 'the manager cannot read the expense (private HR row)');
select pg_temp.eq((select count(*) from core.workflow_run where id = :runb), 1::bigint, 'but sees the run he is involved in');
select pg_temp.eq((select snapshot ->> 'name' || '/' || (snapshot ->> 'total')::numeric from core.workflow_task where step_run_id = :srb_20 and owner_id = 603), 'Taxi/60', 'and his task with the show_fields snapshot');
select pg_temp.eq((select step_count || '/' || steps_done from core.workflow_task where step_run_id = :srb_20), '4/1', 'task shows progress (step 2 of 4)');
select pg_temp.denied($$select core.workflow_step_complete($$ || :srb_10 || $$, 'done')$$, '{ERP01}', 'he cannot complete a step that is not active');
set role :"role_sue";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','502',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sue";
select pg_temp.eq((select count(*) from core.workflow_run where id in (:runb, :run2)), 0::bigint, 'a third employee sees neither run');
select pg_temp.eq((select count(*) from core.workflow_task where run_id in (:runb, :run2)), 0::bigint, 'nor their tasks');
select pg_temp.denied($$select core.workflow_step_complete($$ || :srb_20 || $$, 'approved')$$, '{42501}', 'nor approve');
select pg_temp.denied($$select core.workflow_run_cancel($$ || :runb || $$, 'x')$$, '{42501}', 'nor cancel the run');

-- reject with goto: the run rewinds to the check step; then approve, which runs hr.expense_approve as the manager
set role :"role_wfmgr";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','603',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_wfmgr";
select core.workflow_step_complete(:srb_20, 'rejected', 'Receipt missing') \g /dev/null
select pg_temp.eq((select status from core.workflow_run where id = :runb), 'running', 'on_reject goto: the run keeps running');
select pg_temp.eq((select status from core.workflow_step_run where id = :srb_10), 'active', 'the check step is active again');
select pg_temp.eq((select status || '/' || coalesce(activity_id::text, '-') from core.workflow_step_run where id = :srb_20), 'pending/-', 'the approval is pending again');
select pg_temp.eq((select activity_id <> :act_b10_first from core.workflow_step_run where id = :srb_10), true, 'with a new task for the initiator');
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
select pg_temp.eq((select state from comms.activity where id = :act_b10_first), 'done', 'the first task stays closed');
select core.workflow_step_complete(:srb_10, 'done', null, '{"ok": true}') \g /dev/null
set role :"role_wfmgr";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','603',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_wfmgr";
select core.workflow_step_complete(:srb_20, 'approved', 'OK') \g /dev/null
reset role; reset session authorization;
select pg_temp.eq((select state || '/' || approved_by from hr.expense where id = :exp1), 'approved/603', 'approving ran hr.expense_approve with the manager''s own rights');
set session authorization erp_login;

-- the accountant runs the action step; the condition is what completes it
set role :"role_alex";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','602',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_alex";
select pg_temp.eq((select owner_id || '/' || mode from core.workflow_task where step_run_id = :srb_30), '602/action', 'posting assigned to the accountant (role) as an action step');
select pg_temp.code($$select core.workflow_step_complete($$ || :srb_30 || $$, 'done')$$, 'action_not_done', 'an action step cannot be marked done before its condition holds');
select core.workflow_run_action(:srb_30) as bill_b \gset
select pg_temp.eq((select (result ->> 'value')::bigint from core.workflow_step_run where id = :srb_30), :bill_b::bigint, 'Run: hr.expense_post ran with the accountant''s rights and returned the bill');
select pg_temp.eq((select s.label || '/' || sr.status from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id where r.id = :runb), 'Reimbursed/active', 'the run waits for reimbursement');
select accounting.register_payment(array[:bill_b]::bigint[], 3) \g /dev/null
select pg_temp.eq((select status from core.workflow_run where id = :runb), 'done', 'hr.expense.paid completed the wait: run done');
reset role; reset session authorization;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
select pg_temp.eq((select state || '/' || journal_entry_id from hr.expense where id = :exp1), 'paid/' || :bill_b, 'the expense was posted by the action step and reimbursed');

-- ---------------------------------------------------------------------
-- attention: a failing automated step, retry, complete by hand, cancel, and a deleted record
-- ---------------------------------------------------------------------
insert into sales.sales_order (party_id) values (10) returning id as o_empty1 \gset
insert into sales.sales_order (party_id) values (10) returning id as o_empty2 \gset
insert into sales.sales_order (party_id) values (10) returning id as o_empty3 \gset
insert into sales.sales_order (party_id) values (10) returning id as o_empty4 \gset
select core.workflow_start(:wf_c, :o_empty1) as runc1 \gset
select pg_temp.eq((select status from core.workflow_run where id = :runc1), 'attention', 'the automated step failed: run in attention');
select pg_temp.eq((select status || '/' || error_code from core.workflow_step_run where run_id = :runc1), 'failed/order_empty', 'step failed with the problem code');
select pg_temp.eq((select state from sales.sales_order where id = :o_empty1), 'draft', 'the action''s effects were rolled back');
select pg_temp.eq((select owner_id || '/' || summary from core.workflow_task where run_id = :runc1), '1/Confirm now · Confirm needs attention', 'an attention task for the initiator (fallback assignee)');
select pg_temp.eq((select count(*) from core.event where topic = 'core.workflow.run.attention' and entity_id = :o_empty1), 1::bigint, 'core.workflow.run.attention emitted');
select pg_temp.code($$select core.workflow_start($$ || :wf_c || $$, $$ || :o_empty1 || $$)$$, 'workflow_already_running', 'no second run while one is active');
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_empty1, (select id from catalog.variant where product_id = 3), 1);
select core.workflow_retry((select id from core.workflow_step_run where run_id = :runc1)) \g /dev/null
select pg_temp.eq((select status from core.workflow_run where id = :runc1), 'done', 'retry after fixing the cause: run done');
select pg_temp.eq((select state from sales.sales_order where id = :o_empty1), 'confirmed', 'the order was confirmed by the retried step');
select pg_temp.eq((select count(*) from core.workflow_task where run_id = :runc1 and state = 'planned'), 0::bigint, 'the attention task is closed');
select core.workflow_start(:wf_c, :o_empty2) as runc2 \gset
select core.workflow_step_complete((select id from core.workflow_step_run where run_id = :runc2), 'done', 'confirmed by phone') \g /dev/null
select pg_temp.eq((select status from core.workflow_run where id = :runc2), 'done', 'a failed step completed by hand: run done');
select pg_temp.eq((select status || '/' || (result ->> 'feedback') from core.workflow_step_run where run_id = :runc2), 'done/confirmed by phone', 'with its feedback');
select core.workflow_start(:wf_c, :o_empty3) as runc3 \gset
select core.workflow_run_cancel(:runc3, 'Not needed') \g /dev/null
select pg_temp.eq((select status || '/' || outcome || '/' || note from core.workflow_run where id = :runc3), 'cancelled/cancelled/Not needed', 'run cancelled with a reason');
select pg_temp.eq((select state from comms.activity where id = (select activity_id from core.workflow_step_run where run_id = :runc3)), 'cancelled', 'its task cancelled');
select core.workflow_start(:wf_c, :o_empty4) as runc4 \gset
delete from sales.sales_order where id = :o_empty4;
select pg_temp.eq((select status || '/' || outcome from core.workflow_run where id = :runc4), 'cancelled/record_deleted', 'deleting the record ends its run with outcome record_deleted');
select pg_temp.eq((select count(*) from comms.activity where entity = 'sales.sales_order' and entity_id = :o_empty4), 0::bigint, 'and purges its tasks');

-- ---------------------------------------------------------------------
-- versions: steps are frozen while runs are active; a new version is a copy; runs keep their version
-- ---------------------------------------------------------------------
set session authorization erp_login;
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
insert into sales.sales_order (party_id) values (10) returning id as o_big3 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_big3, (select id from catalog.variant where product_id = 1), 150);
select sales.order_confirm(:o_big3) \g /dev/null
select id as run3 from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_big3 \gset
set role :"role_maria";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','601',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_maria";
select pg_temp.code($$update core.workflow_step set due_days = 3 where id = $$ || :a20, 'workflow_in_use', 'steps are frozen while a run is active');
select pg_temp.code($$delete from core.workflow_step where id = $$ || :a50, 'workflow_in_use', 'and cannot be deleted');
select core.workflow_new_version(:wf_a) as wf_a2 \gset
select pg_temp.eq((select active || '/' || version from core.workflow where id = :wf_a), 'false/1', 'the old version is inactive');
select pg_temp.eq((select active || '/' || version || '/' || (family_id = :wf_a) from core.workflow where id = :wf_a2), 'true/2/true', 'version 2 is active, same family');
select pg_temp.eq((select count(*) from core.workflow_step where workflow_id = :wf_a2), 5::bigint, 'with a copy of the five steps');
select pg_temp.eq((select condition_sql is not null from core.workflow_step where workflow_id = :wf_a2 and sequence = 40), true, 'including the administrator''s SQL condition');
update core.workflow_step set due_days = 3 where workflow_id = :wf_a2 and sequence = 20;
select pg_temp.eq((select due_days from core.workflow_step where workflow_id = :wf_a2 and sequence = 20), 3, 'the new version is editable');
select pg_temp.eq((select version from core.workflow_run where id = :run3), 1, 'the active run keeps version 1');
select core.workflow_step_complete((select id from core.workflow_step_run where run_id = :run3 and step_id = :a20), 'approved') \g /dev/null
select pg_temp.eq((select s.label from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id where r.id = :run3), 'Paid', 'and follows its version 1 steps');
set role :"role_sam";
reset role;   -- identity settings are the owner's: switch the way the gateway does
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role :"role_sam";
insert into sales.sales_order (party_id) values (10) returning id as o_big4 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_big4, (select id from catalog.variant where product_id = 1), 150);
select sales.order_confirm(:o_big4) \g /dev/null
select pg_temp.eq((select workflow_id || '/' || version from core.workflow_run where entity = 'sales.sales_order' and entity_id = :o_big4), :wf_a2 || '/2', 'new events start version 2');
select pg_temp.code($$select core.workflow_start($$ || :wf_a || $$, $$ || :o_small || $$)$$, 'workflow_inactive', 'an inactive version cannot be started by hand');

-- plain activities are untouched by the guard
select comms.schedule_activity('sales.sales_order', :o_small, 'call', 'Call the customer') as act_plain \gset
select comms.activity_cancel(:act_plain, 'Customer called us') \g /dev/null
select pg_temp.eq((select state || '/' || feedback from comms.activity where id = :act_plain), 'cancelled/Customer called us', 'comms.activity_cancel cancels a planned activity');
select comms.schedule_activity('sales.sales_order', :o_small, 'call', 'Call the customer again') as act_plain2 \gset
select comms.activity_done(:act_plain2, 'Done') \g /dev/null
select pg_temp.eq((select count(*) from core.event where topic = 'comms.activity.done' and entity_id = :o_small), 1::bigint, 'comms.activity_done emits comms.activity.done');
reset role; reset session authorization;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
