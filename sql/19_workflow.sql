-- =====================================================================
-- SORlean · 19_workflow — workflows: a definable sequence of steps on a
-- record (manual, action, automated, wait, approval), advanced by the
-- database on events. A workflow is data (core.workflow + steps), a run
-- pins one version to one record, a task is a comms.activity owned by
-- the assignee. Conditions are structured filters (the API's own grammar,
-- compiled here) or — for core administrators only — a raw SQL predicate.
-- Automated steps run inside the trust bracket; their failure puts the
-- run in "attention" with a task for a person. Due dates count working
-- days (core.add_work_days).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Definitions
-- ---------------------------------------------------------------------
create table core.workflow (
  like core._base including all,
  entity        text not null,
  name          text not null,
  description   text,
  trigger_topic text,
  trigger_filter jsonb,
  trigger_sql   text,
  manual_start  boolean not null default true,
  owner_id      bigint references core.app_user default core.uid(),
  company_id    bigint not null references core.company default core.company_id(),
  active        boolean not null default true,
  version       int not null default 1 check (version >= 1),
  family_id     bigint references core.workflow,
  deleted_at    timestamptz
);
comment on table core.workflow is 'One version of a workflow definition: the steps a record of `entity` goes through, started by hand or when `trigger_topic` is emitted for a record matching the trigger condition. Edits are frozen while runs are active; core.workflow_new_version copies it. Archive with DELETE (trash). | flags: audited';
comment on column core.workflow.entity is 'Table the workflow runs on, as schema.table (e.g. sales.sales_order).';
comment on column core.workflow.trigger_topic is 'Event topic that starts a run for the record it concerns (core.event_topics lists them). NULL = manual start only.';
comment on column core.workflow.trigger_filter is 'Structured condition on the record, in the API filter grammar ({"gross_total": {"gt": 10000}}), evaluated when the trigger fires. NULL = always.';
comment on column core.workflow.trigger_sql is 'Raw SQL predicate over the record alias r (and e.payload); core administrators only. ANDed with trigger_filter.';
comment on column core.workflow.manual_start is 'Whether users may start a run from the record (core.workflow_start).';
comment on column core.workflow.owner_id is 'Owner of the definition and last-resort assignee when a step finds nobody.';
comment on column core.workflow.version is 'Version number within the family; core.workflow_new_version creates the next one and deactivates this one.';
comment on column core.workflow.family_id is 'First version of this workflow (itself for version 1; server set).';
comment on column core.workflow.deleted_at is 'When the definition was archived (server set). NULL = live.';
comment on column core.workflow.name is 'Name of the workflow, shown on its runs and tasks.';
comment on column core.workflow.description is 'What the workflow does and when, for designers and the people it gives tasks to.';
comment on column core.workflow.company_id is 'Company the workflow belongs to (default: the request''s company); it starts on that company''s events and records only.';
comment on column core.workflow.active is 'Whether the workflow starts new runs; core.workflow_new_version deactivates the previous version. Runs already started go on.';
create unique index on core.workflow (family_id, version);
create index on core.workflow (entity, trigger_topic) where active;

create table core.workflow_step (
  like core._base including all,
  workflow_id   bigint not null references core.workflow on delete cascade,
  sequence      int not null default 10,
  label         text not null,
  instructions  text,
  mode          text not null check (mode in ('manual','action','automated','wait','approval')),
  assignee_kind text check (assignee_kind in ('role','owner','owner_manager','employee_manager','initiator','user')),
  assignee_role_id bigint references core.role,
  assignee_user_id bigint references core.app_user,
  action        text,
  action_args   jsonb not null default '{}',
  reject_action text,
  reject_action_args jsonb not null default '{}',
  condition_filter jsonb,
  condition_sql text,
  wait_topic    text,
  skip_filter   jsonb,
  skip_sql      text,
  due_days      int check (due_days >= 0),
  escalate      boolean not null default false,
  on_reject     text not null default 'end' check (on_reject in ('end','goto')),
  reject_goto_step_id bigint references core.workflow_step on delete set null,
  capture       jsonb not null default '[]',
  show_fields   text[] not null default '{}',
  unique (workflow_id, sequence)
);
comment on table core.workflow_step is 'One step of a workflow, in `sequence` order. manual = a person does something and marks it done; action = a person runs the named action (or the step completes when its condition holds); automated = the database runs the action, trusted; wait = the run pauses until the condition holds; approval = a person approves or rejects. | flags: audited';
comment on column core.workflow_step.mode is 'manual, action, automated, wait or approval (see the table description).';
comment on column core.workflow_step.assignee_kind is 'Who gets the task: role (assignee_role_id, least loaded holder in the company), owner (the record''s owner_id/user_id/created_by), owner_manager (that person''s manager), employee_manager (manager of the record''s employee_id, or of the employee itself), initiator (who started the run), user (assignee_user_id).';
comment on column core.workflow_step.action is 'Action function to run (automated: by the database; action: by the assignee; approval: on approval), as schema.function. [action-name]';
comment on column core.workflow_step.action_args is 'Parameter mapping for the action: {"param": value}, where value is "$record.<column>", "$record_id", "$initiator", "$feedback", "$result.<sequence>" (the value returned by an earlier step) or a literal. The first required *_id parameter defaults to the record id.';
comment on column core.workflow_step.reject_action is 'Action run when an approval is rejected, e.g. sales.order_cancel or hr.expense_refuse. [action-name]';
comment on column core.workflow_step.reject_action_args is 'Parameter mapping for reject_action (same grammar as action_args; "$feedback" is the rejection comment).';
comment on column core.workflow_step.condition_filter is 'Structured condition (API filter grammar) on the record: a wait step completes when it holds; an action step completes when it holds after any event about the record.';
comment on column core.workflow_step.condition_sql is 'Raw SQL predicate over the record alias r and the event payload e.payload; core administrators only. ANDed with condition_filter.';
comment on column core.workflow_step.wait_topic is 'Also re-evaluate the condition whenever this topic is emitted for any record of the company (e.g. accounting.journal_entry.paid when the invoice, not the order, is the record).';
comment on column core.workflow_step.skip_filter is 'Structured condition: when it holds as the step becomes active, the step is skipped.';
comment on column core.workflow_step.skip_sql is 'Raw SQL skip predicate; core administrators only.';
comment on column core.workflow_step.due_days is 'Working days (per the assignee''s calendar) the step may take before it is overdue.';
comment on column core.workflow_step.escalate is 'When overdue, also create a task for the assignee''s manager.';
comment on column core.workflow_step.on_reject is 'Approval rejected: end the run (status rejected) or goto an earlier step (reject_goto_step_id) and redo from there.';
comment on column core.workflow_step.capture is 'Fields the person fills in when completing the step: [{key, label, data_type, options, required}] with the data types of core.custom_field. Values land in the step run''s result.captured.';
comment on column core.workflow_step.show_fields is 'Record columns whose values are copied into the task when it is created, so an assignee without access to the record still sees them.';
comment on column core.workflow_step.workflow_id is 'Workflow the step belongs to.';
comment on column core.workflow_step.sequence is 'Order of the step within the workflow, lowest first; unique per workflow, and what $result.<sequence> refers to.';
comment on column core.workflow_step.label is 'Short name of the step, the task''s title together with the workflow name.';
comment on column core.workflow_step.instructions is 'What the assignee has to do, shown in the task.';
comment on column core.workflow_step.assignee_role_id is 'For assignee_kind role: the role whose least loaded active holder in the run''s company gets the task.';
comment on column core.workflow_step.assignee_user_id is 'For assignee_kind user: the user who gets the task.';
comment on column core.workflow_step.reject_goto_step_id is 'For on_reject goto: the earlier step of the same workflow the run goes back to when the approval is rejected; it and the steps after it are reset and redone.';

create table core.workflow_run (
  like core._base including all,
  workflow_id   bigint not null references core.workflow,
  version       int not null,
  entity        text not null,
  entity_id     bigint not null,
  company_id    bigint not null references core.company,
  status        text not null default 'running' check (status in ('running','attention','done','cancelled','rejected')),
  current_step_run_id bigint,
  started_by    bigint references core.app_user default core.uid(),
  started_at    timestamptz not null default now(),
  finished_at   timestamptz,
  outcome       text,
  note          text
);
comment on table core.workflow_run is 'One execution of a workflow version on one record. Written by the workflow actions only. | flags: audited';
comment on column core.workflow_run.status is '[action-only] running -> done, or attention (a step failed: core.workflow_retry / workflow_step_complete), rejected (an approval ended it), cancelled (core.workflow_run_cancel).';
comment on column core.workflow_run.version is 'Workflow version the run follows (pinned at start).';
comment on column core.workflow_run.current_step_run_id is 'Step run currently active or failed (server set).';
comment on column core.workflow_run.outcome is 'done, rejected, cancelled or record_deleted once finished (server set).';
comment on column core.workflow_run.note is 'Reason given when the run was cancelled or rejected.';
comment on column core.workflow_run.workflow_id is 'Workflow (that version of it) the run follows.';
comment on column core.workflow_run.entity is 'Table of the record the run is on, as schema.table (the workflow''s entity).';
comment on column core.workflow_run.entity_id is 'The record the run is on.';
comment on column core.workflow_run.company_id is 'Company of the run: the workflow''s company.';
comment on column core.workflow_run.started_by is 'User who started the run (core.workflow_start, or whose action emitted the trigger event): the initiator, whom tasks fall back to. NULL when a job started it.';
comment on column core.workflow_run.started_at is 'When the run started.';
comment on column core.workflow_run.finished_at is 'When the run ended (done, rejected or cancelled); NULL while it is running or needs attention.';
create unique index on core.workflow_run (workflow_id, entity, entity_id) where status in ('running','attention');
create index on core.workflow_run (entity, entity_id);
create index on core.workflow_run (status) where status <> 'done';

create table core.workflow_step_run (
  like core._base including all,
  run_id        bigint not null references core.workflow_run on delete cascade,
  step_id       bigint not null references core.workflow_step,
  sequence      int not null,
  status        text not null default 'pending' check (status in ('pending','active','done','skipped','failed')),
  activity_id   bigint references comms.activity on delete set null,
  assignee_id   bigint references core.app_user,
  started_at    timestamptz,
  due_on        date,
  escalated_at  timestamptz,
  done_at       timestamptz,
  done_by       bigint references core.app_user,
  result        jsonb not null default '{}',
  error_code    text,
  error_hint    text,
  unique (run_id, step_id)
);
comment on table core.workflow_step_run is 'State of one step within a run: pending -> active -> done / skipped, or failed (automated step raised, nobody to assign). activity_id is the current task (manual, action, approval or the attention task). Written by the workflow actions only. | flags: audited';
comment on column core.workflow_step_run.status is '[action-only] pending -> active -> done or skipped; failed when an automated step raised (core.workflow_retry, or core.workflow_step_complete to finish it by hand).';
comment on column core.workflow_step_run.sequence is 'Step sequence copied at start, so the order is pinned.';
comment on column core.workflow_step_run.activity_id is 'Current task of the step (comms.activity): the assignee''s to-do or approval, or the attention task of a failed step.';
comment on column core.workflow_step_run.due_on is 'Due date in working days from activation (core.add_work_days).';
comment on column core.workflow_step_run.result is '{outcome, feedback, captured, value, actor, snapshot}: how the step ended, what the person captured, what the action returned (value), the show_fields snapshot taken at activation.';
comment on column core.workflow_step_run.error_code is 'Problem code of the failure of an automated step (or no_assignee).';
comment on column core.workflow_step_run.error_hint is 'Error message and hint of the failure.';
comment on column core.workflow_step_run.run_id is 'Run the step run belongs to.';
comment on column core.workflow_step_run.step_id is 'Step definition it executes.';
comment on column core.workflow_step_run.assignee_id is 'User the step''s task was given to (core.workflow_assignee), or who holds its attention task after a failure; reassigning the activity does not change it. NULL before activation and for wait steps.';
comment on column core.workflow_step_run.started_at is 'When the step became active; NULL while pending, cleared when a rejection sends the run back to it.';
comment on column core.workflow_step_run.escalated_at is 'When the daily job flagged the task overdue (core.workflow_escalate), so it is flagged once; NULL = not overdue yet.';
comment on column core.workflow_step_run.done_at is 'When the step was finished (done or skipped); cleared when a rejection sends the run back to it.';
comment on column core.workflow_step_run.done_by is 'User whose request finished the step: the person completing it, or the one whose action advanced the run; NULL when a job did.';
alter table core.workflow_run add foreign key (current_step_run_id) references core.workflow_step_run on delete set null;
create index on core.workflow_step_run (status) where status in ('active','failed');

create view core.workflow_task with (security_invoker = true) as
  select sr.id, sr.id as step_run_id, sr.run_id, sr.step_id, a.id as activity_id, a.owner_id, a.summary, a.due_on, a.state, a.note,
         s.label as step_label, s.mode, s.instructions, s.capture, sr.result -> 'snapshot' as snapshot,
         sr.status as step_status, sr.sequence, sr.due_on as step_due_on, sr.error_code, sr.error_hint,
         r.status as run_status, r.entity, r.entity_id, r.company_id, r.started_by, w.id as workflow_id, w.name as workflow_name,
         (select count(*) from core.workflow_step_run x where x.run_id = r.id) as step_count,
         (select count(*) from core.workflow_step_run x where x.run_id = r.id and x.status in ('done','skipped')) as steps_done
    from core.workflow_step_run sr
    join comms.activity a on a.id = sr.activity_id
    join core.workflow_step s on s.id = sr.step_id
    join core.workflow_run r on r.id = sr.run_id
    join core.workflow w on w.id = r.workflow_id;
comment on view core.workflow_task is 'Workflow tasks: each step run joined to its current activity, step, run and workflow — what "My work" lists (filter owner_id = me, state = planned). Read-only; complete a task with core.workflow_step_complete.';

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------
create function core.add_work_days(p_calendar_id bigint, p_from date, p_days int) returns date language plpgsql stable as $$
declare v_slots boolean := exists (select 1 from core.work_calendar_slot s where s.calendar_id = p_calendar_id); v_day date;
begin
  if p_days is null or p_days <= 0 or p_from is null then return p_from; end if;
  -- a working day has a slot in the calendar for its weekday (Mon-Fri without calendar or slots), and is not a
  -- public holiday (core.time_off with no resource) of that calendar or of every calendar
  select d::date into v_day
    from generate_series(p_from + 1, p_from + p_days * 4 + 14, interval '1 day') d
   where case when v_slots
              then exists (select 1 from core.work_calendar_slot s where s.calendar_id = p_calendar_id and s.weekday = extract(isodow from d)
                              and (s.week_parity is null or s.week_parity = extract(week from d)::int % 2))
              else extract(isodow from d) <= 5 end
     and not exists (select 1 from core.time_off o where o.resource_id is null and (o.calendar_id = p_calendar_id or o.calendar_id is null)
                        and o.period @> (d::date + time '12:00')::timestamptz)
   order by d offset p_days - 1 limit 1;
  return coalesce(v_day, p_from + p_days);
end $$;
comment on function core.add_work_days(bigint, date, integer) is 'Date p_days working days after p_from according to a calendar (Mon-Fri when none), skipping public holidays. 0 days = p_from.';

create function core.workflow_calendar(p_user_id bigint, p_company_id bigint) returns bigint language sql stable as $$
  select coalesce((select hr.employee_calendar(e.id) from hr.employee e where e.user_id = p_user_id and e.active order by e.id limit 1),
                  (select c.id from core.work_calendar c where c.company_id = p_company_id and c.active order by c.id limit 1))
$$;
comment on function core.workflow_calendar(bigint, bigint) is 'Working calendar for a user''s due dates: their employee''s, else the company''s first active calendar, else NULL (Mon-Fri).';

create function core.workflow_designer(p_entity text) returns boolean language sql stable as $$
  select core.is_maintenance() or core.perm_scope(split_part(p_entity, '.', 1), 'admin') is not null
$$;
comment on function core.workflow_designer(text) is 'True when the current user may define workflows on an entity: admin level in its domain (core administrators everywhere).';

create function core.workflow_designer_of(p_workflow_id bigint) returns boolean language sql stable security definer set search_path = core, pg_temp as $$
  select coalesce((select core.workflow_designer(w.entity) from core.workflow w where w.id = p_workflow_id), false)
$$;
comment on function core.workflow_designer_of(bigint) is 'True when the current user may edit the given workflow (admin level in the domain of its entity).';

create function core.workflow_involved(p_run_id bigint) returns boolean language sql stable security definer set search_path = core, comms, pg_temp as $$
  select core.uid() is not null and (
         exists (select 1 from core.workflow_run r where r.id = p_run_id and r.started_by = core.uid())
      or exists (select 1 from core.workflow_step_run sr where sr.run_id = p_run_id and sr.assignee_id = core.uid())
      or exists (select 1 from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = p_run_id and a.owner_id = core.uid()))
$$;
comment on function core.workflow_involved(bigint) is 'True when the current user started the run or holds one of its tasks: they see the run even without access to the record.';

create function core.filter_literal(p_value jsonb, p_type text) returns text language plpgsql immutable as $$
-- a JSON value as a typed SQL literal (arrays become array literals, JSON stays JSON)
begin
  if p_value is null or p_value = 'null'::jsonb then return 'null::' || p_type; end if;
  if p_type in ('jsonb', 'json') then return format('%L::%s', p_value::text, p_type); end if;
  if jsonb_typeof(p_value) = 'array' then
    return format('%L::%s', (select coalesce(array_agg(x #>> '{}'), '{}') from jsonb_array_elements(p_value) x)::text,
                  case when p_type like '%[]' then p_type else p_type || '[]' end);
  end if;
  return format('%L::%s', p_value #>> '{}', p_type);
end $$;

create function core.filter_predicate(p_entity text, p_filter jsonb) returns text language plpgsql stable as $$
-- compiles a structured filter — the API's grammar: {col: value | {op: value}, and: [...], or: [...], not: {...}} — to a
-- SQL predicate over the alias r; columns are validated against the table, values rendered as typed literals
declare v_tbl regclass := to_regclass(p_entity); k text; v jsonb; op text; ov jsonb; v_type text; v_col text;
        v_parts text[] := '{}'; v_ops text[]; v_sub text[];
begin
  if v_tbl is null then perform core.fail('unknown_entity', format('%s is not an entity', p_entity), 'Use schema.table, e.g. sales.sales_order.'); end if;
  if p_filter is null or p_filter = 'null'::jsonb then return 'true'; end if;
  if jsonb_typeof(p_filter) <> 'object' then perform core.fail('bad_filter', 'a filter must be a JSON object'); end if;
  for k, v in select * from jsonb_each(p_filter) loop
    if k in ('and', 'or') then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) = 0 then
        perform core.fail('bad_filter', format('`%s` takes a non-empty array of filter objects', k), null, k);
      end if;
      select array_agg(core.filter_predicate(p_entity, e) order by ord) into v_sub from jsonb_array_elements(v) with ordinality as t(e, ord);
      v_parts := v_parts || ('(' || array_to_string(v_sub, ' ' || k || ' ') || ')');
      continue;
    elsif k = 'not' then
      v_parts := v_parts || ('not (' || core.filter_predicate(p_entity, v) || ')');
      continue;
    end if;
    select format_type(a.atttypid, a.atttypmod) into v_type from pg_attribute a
     where a.attrelid = v_tbl and a.attname = k and a.attnum > 0 and not a.attisdropped;
    if v_type is null then
      perform core.fail('unknown_column', format('cannot filter on unknown field %s of %s', k, p_entity), null, k);
    end if;
    v_col := format('r.%I', k);
    if jsonb_typeof(v) <> 'object'
       or (v_type in ('jsonb', 'json') and exists (select 1 from jsonb_object_keys(v) key where key not in ('contains', 'is_null', 'eq'))) then
      v_parts := v_parts || case when v = 'null'::jsonb then v_col || ' is null' else format('%s = %s', v_col, core.filter_literal(v, v_type)) end;
      continue;
    end if;
    v_ops := '{}';
    for op, ov in select * from jsonb_each(v) loop
      if op not in ('eq', 'ne', 'gt', 'gte', 'lt', 'lte', 'in', 'like', 'ilike', 'is_null', 'contains', 'overlaps') then
        perform core.fail('unknown_operator', format('unknown operator %s on %s', op, k),
                          'Operators: eq, ne, gt, gte, lt, lte, in, like, ilike, is_null, contains, overlaps.', k);
      end if;
      if op = 'in' and jsonb_typeof(ov) <> 'array' then perform core.fail('bad_filter', format('`in` on %s takes an array', k), null, k); end if;
      v_ops := v_ops || case op
        when 'eq'   then format('%s = %s',  v_col, core.filter_literal(ov, v_type))
        when 'ne'   then format('%s <> %s', v_col, core.filter_literal(ov, v_type))
        when 'gt'   then format('%s > %s',  v_col, core.filter_literal(ov, v_type))
        when 'gte'  then format('%s >= %s', v_col, core.filter_literal(ov, v_type))
        when 'lt'   then format('%s < %s',  v_col, core.filter_literal(ov, v_type))
        when 'lte'  then format('%s <= %s', v_col, core.filter_literal(ov, v_type))
        when 'like' then format('%s::text like %L', v_col, ov #>> '{}')
        when 'ilike' then format('%s::text ilike %L', v_col, ov #>> '{}')
        when 'in'   then format('%s = any(%s)', v_col, core.filter_literal(ov, v_type))
        when 'is_null' then case when coalesce((ov #>> '{}')::boolean, true) then v_col || ' is null' else v_col || ' is not null' end
        when 'contains' then case when v_type in ('jsonb', 'json') then format('%s @> %L::jsonb', v_col, ov::text)
                                  else format('%s @> %s', v_col, core.filter_literal(case when jsonb_typeof(ov) = 'array' then ov else jsonb_build_array(ov) end, v_type)) end
        when 'overlaps' then format('%s && %s', v_col, core.filter_literal(case when jsonb_typeof(ov) in ('array', 'string') then ov else jsonb_build_array(ov) end, v_type))
        end;
    end loop;
    v_parts := v_parts || ('(' || array_to_string(v_ops, ' and ') || ')');
  end loop;
  return case when cardinality(v_parts) = 0 then 'true' else array_to_string(v_parts, ' and ') end;
end $$;
comment on function core.filter_predicate(text, jsonb) is 'Compiles a structured filter in the API grammar (eq ne gt gte lt lte in like ilike is_null contains overlaps; and/or/not) to a SQL predicate over the record alias r. Unknown columns or operators raise unknown_column / unknown_operator.';

-- A raw SQL condition runs as erp_condition, a role with nothing but the API's rights (member of erp_api): row-level
-- security and column grants apply to it as to the user it is evaluated for, inside a read-only bracket
do $$ begin
  if not exists (select from pg_roles where rolname = 'erp_condition') then
    create role erp_condition nologin in role erp_api;
  end if;
end $$;

create function core.workflow_condition(p_entity text, p_entity_id bigint, p_sql text, p_payload jsonb) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare v_ok boolean;
begin
  if p_entity_id is null then   -- compile only
    execute format('select 1 from %s r, (select ''{}''::jsonb as payload) e where (%s) limit 0', p_entity::regclass, p_sql);
    return false;
  end if;
  execute format('select exists (select 1 from %s r, (select $2::jsonb as payload) e where r.id = $1 and (%s))', p_entity::regclass, p_sql)
     into v_ok using p_entity_id, coalesce(p_payload, '{}');
  return v_ok;
end $$;
alter function core.workflow_condition(text, bigint, text, jsonb) owner to erp_condition;
revoke execute on function core.workflow_condition(text, bigint, text, jsonb) from public;
grant execute on function core.workflow_condition(text, bigint, text, jsonb) to current_user;
comment on function core.workflow_condition(text, bigint, text, jsonb) is 'Internal: evaluates a raw SQL condition on one record (alias r; the event payload as e.payload) as the role erp_condition, so only what the API may read is read. Called by core.workflow_sql_run, which sets who it is evaluated for; NULL p_entity_id only compiles it.';

create function core.workflow_sql_run(p_entity text, p_entity_id bigint, p_sql text, p_payload jsonb, p_user_id bigint, p_company_id bigint) returns boolean
language plpgsql as $$
-- the condition sees what p_user_id sees in p_company_id, writes nothing, and acts on nobody's trust: the identity,
-- the read-only mode and the open trust brackets are taken for the call and given back by rolling the block back
declare v_ok boolean; v_state text; v_msg text;
begin
  begin
    delete from core.trusted_call where xid = pg_current_xact_id_if_assigned();
    perform set_config('app.user_id', coalesce(p_user_id::text, ''), true), set_config('app.company_ids', coalesce(p_company_id::text, ''), true),
            set_config('transaction_read_only', 'on', true);
    v_ok := core.workflow_condition(p_entity, p_entity_id, p_sql, p_payload);
    raise exception using errcode = 'ERP0R';
  exception
    when sqlstate 'ERP0R' then null;
    when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
      -- only compiling (no record) tells the error's text, which then names no data; evaluating tells the error's code alone
      perform core.fail('invalid_condition', case when p_entity_id is null then v_msg else format('the condition failed (SQLSTATE %s)', v_state) end,
                        'Write a boolean expression over the record alias r, e.g. r.gross_total > 1000.');
  end;
  return v_ok;
end $$;
comment on function core.workflow_sql_run(text, bigint, text, jsonb, bigint, bigint) is 'Evaluates a raw SQL condition read-only, with the rights of a user within one company (core.workflow_condition). Errors are invalid_condition; only those of compiling it (NULL p_entity_id) carry their text.';

create function core.workflow_eval(p_entity text, p_entity_id bigint, p_filter jsonb, p_sql text, p_payload jsonb default '{}', p_workflow_id bigint default null) returns boolean
language plpgsql as $$
declare v_ok boolean; w core.workflow;
begin
  if p_filter is not null and p_filter <> 'null'::jsonb then
    execute format('select exists (select 1 from %s r where r.id = $1 and (%s))', p_entity::regclass, core.filter_predicate(p_entity, p_filter))
       into v_ok using p_entity_id;
    if not v_ok then return false; end if;
  end if;
  if nullif(btrim(p_sql), '') is null then return true; end if;
  -- the raw part: with the rights of the person whose request is running (with nobody signed in, a scheduled job, the
  -- workflow's owner), within the workflow's company; with nobody to evaluate it for, it does not hold
  select * into w from core.workflow where id = p_workflow_id;
  if coalesce(core.uid(), w.owner_id) is null then return false; end if;
  return core.workflow_sql_run(p_entity, p_entity_id, p_sql, p_payload, coalesce(core.uid(), w.owner_id), coalesce(w.company_id, core.company_id()));
end $$;
comment on function core.workflow_eval(text, bigint, jsonb, text, jsonb, bigint) is 'Evaluates a structured and/or raw condition on one record (alias r; the event payload as e.payload). The structured part is compiled (core.filter_predicate); the raw part runs read-only with the current user''s rights (with nobody signed in, the workflow''s owner''s) within the workflow''s company. No condition = true.';

create function core.workflow_sql_check(p_entity text, p_sql text, p_field text) returns void language plpgsql as $$
-- raw predicates: core administrators only (unless copied by core.workflow_new_version), one expression, compiled with the API's rights
declare v_msg text;
begin
  if nullif(btrim(p_sql), '') is null then return; end if;
  if coalesce(current_setting('app.workflow_copy', true), '') <> 'on' and not (core.is_maintenance() or core.perm_scope('core', 'admin') is not null) then
    perform core.fail('sql_condition_admin_only', 'raw SQL conditions may only be written by core administrators', 'Use the structured filter instead.', p_field);
  end if;
  if p_sql ~ ';' or p_sql ~* '\m(insert|update|delete|drop|alter|create|grant|revoke|truncate|copy|set_config|pg_sleep|lo_import|lo_export|pg_read_file|dblink)\M' then
    perform core.fail('invalid_condition', format('%s must be a single boolean expression', p_field), 'No statements, data changes or configuration calls.', p_field);
  end if;
  begin
    perform core.workflow_sql_run(p_entity, null, p_sql, '{}', core.uid(), core.company_id());
  exception when sqlstate 'ERP01' then
    get stacked diagnostics v_msg = message_text;
    perform core.fail('invalid_condition', format('%s does not compile: %s', p_field, regexp_replace(v_msg, '^invalid_condition: ', '')),
                      'Write a boolean expression over the record alias r, e.g. r.gross_total > 1000.', p_field);
  end;
end $$;

create function core.workflow_filter_check(p_entity text, p_filter jsonb, p_field text) returns void language plpgsql stable as $$
-- compiles a structured condition so that errors name the column of the definition that holds it
declare v_msg text; v_detail text; v_hint text; v_col text;
begin
  perform core.filter_predicate(p_entity, p_filter);
exception when sqlstate 'ERP01' then
  get stacked diagnostics v_msg = message_text, v_detail = pg_exception_detail, v_hint = pg_exception_hint, v_col = column_name;
  raise exception using errcode = 'ERP01', message = v_msg, detail = v_detail, hint = v_hint, column = p_field || case when v_col = '' then '' else '.' || v_col end;
end $$;

create function core.workflow_can_write(p_entity text, p_id bigint) returns boolean language plpgsql as $$
begin
  perform core.require_row(p_entity, p_id, 'write');
  return true;
exception when others then
  return false;
end $$;

create function core.workflow_can_read(p_entity text, p_id bigint) returns boolean language plpgsql as $$
begin
  perform core.require_row(p_entity, p_id, 'read');
  return true;
exception when others then
  return false;
end $$;

create function core.workflow_record(p_entity text, p_id bigint) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  execute format('select to_jsonb(x) from %s x where id = $1', p_entity::regclass) into v using p_id;
  return v;
end $$;

create function core.workflow_assignee(p_step core.workflow_step, p_run core.workflow_run) returns bigint language plpgsql as $$
declare v_user bigint; v_rec jsonb := core.workflow_record(p_run.entity, p_run.entity_id); v_owner bigint; v_emp bigint;
begin
  v_owner := coalesce((v_rec ->> 'owner_id')::bigint, (v_rec ->> 'user_id')::bigint, (v_rec ->> 'created_by')::bigint);
  case p_step.assignee_kind
    when 'user' then v_user := p_step.assignee_user_id;
    when 'role' then
      -- active staff holding the role in the run's company, the one with the fewest open activities first
      select u.id into v_user
        from core.app_user u join core.user_role ur on ur.user_id = u.id
       where ur.role_id = p_step.assignee_role_id and u.active and u.kind = 'internal'
         and (u.company_id = p_run.company_id or exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = p_run.company_id))
       order by (select count(*) from comms.activity a where a.owner_id = u.id and a.state = 'planned'), u.id
       limit 1;
    when 'owner' then v_user := v_owner;
    when 'owner_manager' then
      select m.user_id into v_user from hr.employee e join hr.employee m on m.id = e.manager_id where e.user_id = v_owner and e.active order by e.id limit 1;
    when 'employee_manager' then
      v_emp := case when p_run.entity = 'hr.employee' then p_run.entity_id else (v_rec ->> 'employee_id')::bigint end;
      select m.user_id into v_user from hr.employee e join hr.employee m on m.id = e.manager_id where e.id = v_emp;
    when 'initiator' then v_user := p_run.started_by;
    else v_user := null;
  end case;
  return coalesce(v_user, p_run.started_by, v_owner, (select w.owner_id from core.workflow w where w.id = p_run.workflow_id));
end $$;
comment on function core.workflow_assignee(core.workflow_step, core.workflow_run) is 'User who gets the task of a step: per assignee_kind, falling back to the initiator, the record owner, then the workflow owner. NULL when nobody is found.';

create function core.workflow_resolve(p_value jsonb, p_run core.workflow_run, p_record jsonb, p_extra jsonb) returns jsonb language plpgsql as $$
-- one mapped argument value: "$record.<col>", "$record_id", "$initiator", "$feedback", "$result.<sequence>" or a literal
declare v text;
begin
  if jsonb_typeof(p_value) <> 'string' then return p_value; end if;
  v := p_value #>> '{}';
  if v = '$record_id' then return to_jsonb(p_run.entity_id); end if;
  if v = '$initiator' then return to_jsonb(p_run.started_by); end if;
  if v = '$feedback' then return coalesce(p_extra -> 'feedback', 'null'::jsonb); end if;
  if v like '$record.%' then return coalesce(p_record -> substr(v, 9), 'null'::jsonb); end if;
  if v ~ '^\$result\.\d+$' then
    return coalesce((select sr.result -> 'value' from core.workflow_step_run sr where sr.run_id = p_run.id and sr.sequence = substr(v, 9)::int and sr.status = 'done'), 'null'::jsonb);
  end if;
  return p_value;
end $$;

create function core.workflow_args(p_step core.workflow_step, p_run core.workflow_run, p_action text, p_args jsonb, p_extra jsonb default '{}') returns text
language plpgsql as $$
-- the argument list of an action call: mapped values, the record id for the first unmapped required *_id parameter
declare v_proc regproc := to_regproc(p_action); v_rec jsonb; p record; v_pairs text[] := '{}'; v_map jsonb; v_lit text; v_id_done boolean := false;
begin
  if v_proc is null then perform core.fail('unknown_action', format('%s is not an action function', p_action)); end if;
  v_rec := core.workflow_record(p_run.entity, p_run.entity_id);
  for p in select split_part(a.arg, ' ', 1) as name, substr(a.arg, strpos(a.arg, ' ') + 1) as typ,
                  a.ord > pr.pronargs - pr.pronargdefaults as has_default
             from pg_proc pr, regexp_split_to_table(regexp_replace(pg_get_function_identity_arguments(pr.oid), '\m(IN|INOUT|VARIADIC) ', '', 'g'), ', ') with ordinality as a(arg, ord)
            where pr.oid = v_proc and a.arg <> '' order by a.ord loop
    v_map := coalesce(p_args, '{}') -> p.name;
    if v_map is null then
      if not p.has_default and not v_id_done and p.name ~ '_ids?$' then
        v_lit := format('%L::%s', case when p.name like '%\_ids' then '{' || p_run.entity_id || '}' else p_run.entity_id::text end, p.typ);
        v_id_done := true;
      elsif not p.has_default then
        perform core.fail('workflow_args', format('%s: no value for parameter %s', p_action, p.name),
                          format('Map it in the step''s action_args, e.g. {"%s": "$record.column"}.', p.name), p.name);
      else
        continue;
      end if;
    else
      v_lit := core.filter_literal(core.workflow_resolve(v_map, p_run, v_rec, coalesce(p_extra, '{}')), p.typ);
    end if;
    v_pairs := v_pairs || format('%I => %s', p.name, v_lit);
  end loop;
  return array_to_string(v_pairs, ', ');
end $$;
comment on function core.workflow_args(core.workflow_step, core.workflow_run, text, jsonb, jsonb) is 'Renders the named-argument list for an action call from a step''s mapping ($record.<col>, $record_id, $initiator, $feedback, $result.<sequence>, literals); the first unmapped required *_id parameter gets the record id.';

create function core.workflow_exec(p_action text, p_args text) returns jsonb language plpgsql as $$
declare v_proc regproc := to_regproc(p_action); v_void boolean; v_out jsonb;
begin
  if v_proc is null then perform core.fail('unknown_action', format('%s is not an action function', p_action)); end if;
  select prorettype = 'void'::regtype into v_void from pg_proc where oid = v_proc;
  if v_void then
    execute format('select %s(%s)', v_proc, p_args);
    return null;
  end if;
  execute format('select to_jsonb(%s(%s))', v_proc, p_args) into v_out;
  return v_out;
end $$;
comment on function core.workflow_exec(text, text) is 'Calls an action function with a rendered argument list and returns its result as JSON (NULL for void).';

create function core.workflow_check_capture(p_defs jsonb, p_values jsonb) returns void language plpgsql stable as $$
declare d jsonb; k text; v jsonb; v_ok boolean; v_type text;
begin
  if p_values is null or p_values = 'null'::jsonb then return; end if;
  if jsonb_typeof(p_values) <> 'object' then perform core.fail('invalid_capture', 'captured values must be a JSON object', null, 'captured'); end if;
  for k, v in select * from jsonb_each(p_values) loop
    select e into d from jsonb_array_elements(coalesce(p_defs, '[]')) e where e ->> 'key' = k;
    if d is null then perform core.fail('invalid_capture', format('the step does not capture %s', k), null, 'captured.' || k); end if;
    continue when v = 'null'::jsonb;
    v_type := d ->> 'data_type';
    v_ok := case v_type
      when 'text'        then jsonb_typeof(v) = 'string'
      when 'number'      then jsonb_typeof(v) = 'number'
      when 'boolean'     then jsonb_typeof(v) = 'boolean'
      when 'date'        then jsonb_typeof(v) = 'string' and (v #>> '{}') ~ '^\d{4}-\d{2}-\d{2}$'
      when 'datetime'    then jsonb_typeof(v) = 'string' and (v #>> '{}') ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
      when 'select'      then jsonb_typeof(v) = 'string' and (d -> 'options' is null or d -> 'options' ? (v #>> '{}'))
      when 'multiselect' then jsonb_typeof(v) = 'array' and (d -> 'options' is null or not exists
                                (select 1 from jsonb_array_elements(v) e where jsonb_typeof(e) <> 'string' or not d -> 'options' ? (e #>> '{}')))
      when 'reference'   then jsonb_typeof(v) = 'number'
      else true end;
    if not v_ok then
      perform core.fail('invalid_capture', format('%s must be a %s', k, v_type),
                        case when d -> 'options' is not null and v_type in ('select', 'multiselect') then 'Allowed values: ' || (d -> 'options')::text end, 'captured.' || k);
    end if;
  end loop;
  select e into d from jsonb_array_elements(coalesce(p_defs, '[]')) e
   where coalesce((e ->> 'required')::boolean, false) and (not p_values ? (e ->> 'key') or p_values -> (e ->> 'key') = 'null'::jsonb) limit 1;
  if d is not null then
    perform core.fail('invalid_capture', format('%s is required', coalesce(d ->> 'label', d ->> 'key')), null, 'captured.' || (d ->> 'key'));
  end if;
end $$;
comment on function core.workflow_check_capture(jsonb, jsonb) is 'Validates the values captured on completing a step against the step''s capture definitions (type rules of core.custom_field).';

create function core.workflow_snapshot(p_step core.workflow_step, p_run core.workflow_run) returns jsonb language plpgsql as $$
-- the show_fields values, read with definer rights so the assignee sees the designer-chosen facts even on a hidden record
declare v_rec jsonb; v_out jsonb; v_col text; v_target regclass; v_label_col text; v_label text;
begin
  if cardinality(p_step.show_fields) = 0 then return '{}'; end if;
  v_rec := core.workflow_record(p_run.entity, p_run.entity_id);
  v_out := coalesce((select jsonb_object_agg(k, v) from jsonb_each(coalesce(v_rec, '{}')) as t(k, v) where k = any(p_step.show_fields)), '{}');
  -- a foreign key is shown as the referenced row's label too (<col>_label): "Arlon Forest Products", not "133"
  foreach v_col in array p_step.show_fields loop
    continue when (v_out -> v_col) is null or jsonb_typeof(v_out -> v_col) <> 'number';
    select k.confrelid into v_target
      from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
     where k.conrelid = p_run.entity::regclass and k.contype = 'f' and array_length(k.conkey, 1) = 1 and a.attname = v_col;
    continue when v_target is null;
    select a.attname into v_label_col from pg_attribute a
     where a.attrelid = v_target and a.attnum > 0 and not a.attisdropped and a.attname in ('name', 'login', 'code', 'ref', 'title')
     order by array_position(array['name', 'login', 'code', 'ref', 'title'], a.attname::text) limit 1;
    continue when v_label_col is null;
    execute format('select %I::text from %s where id = $1', v_label_col, v_target) into v_label using (v_out ->> v_col)::bigint;
    if v_label is not null then v_out := v_out || jsonb_build_object(v_col || '_label', v_label); end if;
  end loop;
  return v_out;
end $$;

create function core.event_topics() returns setof text language sql stable as $$
  select distinct t from (
    select m[1] from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         cross join lateral regexp_matches(p.prosrc, 'core\.emit\(''([a-z_]+(?:\.[a-z_]+)+)''', 'g') m
     where n.nspname in ('core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing')
    union select 'hr.leave.' || s from unnest(array['approved_once','approved','refused','cancelled']) s
    union select 'core.workflow.' || s from unnest(array['run.started','run.attention','run.done','run.rejected','run.cancelled','task.assigned','task.overdue','step.done']) s
    union select topic from core.event
  ) x(t) where t is not null order by 1
$$;
comment on function core.event_topics() is '@action Every business event topic the system emits (sales.sales_order.confirmed, accounting.journal_entry.paid, hr.expense.submitted ...), for workflow triggers and wait steps. Read-only.';

create function core.workflow_advancing(p_run_id bigint, p_on boolean) returns void language plpgsql as $$
-- the runs being advanced in this transaction (GUC app.workflow_advancing): events they emit do not re-enter them
declare v text[] := coalesce(string_to_array(nullif(current_setting('app.workflow_advancing', true), ''), ','), '{}');
begin
  v := array_remove(v, p_run_id::text);
  if p_on then v := v || p_run_id::text; end if;
  perform set_config('app.workflow_advancing', array_to_string(v, ','), true);
end $$;

create function core.workflow_is_advancing(p_run_id bigint) returns boolean language sql stable as $$
  select p_run_id::text = any(coalesce(string_to_array(nullif(current_setting('app.workflow_advancing', true), ''), ','), '{}'))
$$;

create function core.workflow_message(p_run core.workflow_run, p_body text) returns void language plpgsql as $$
begin
  perform core.trust_begin();
  perform comms.post_message(p_run.entity, p_run.entity_id, p_body, 'system');
  perform core.trust_end();
end $$;

-- ---------------------------------------------------------------------
-- Engine
-- ---------------------------------------------------------------------
create function core.workflow_finish_step(p_step_run_id bigint, p_status text, p_result jsonb default '{}') returns void
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare sr core.workflow_step_run; r core.workflow_run; s core.workflow_step;
begin
  select * into sr from core.workflow_step_run where id = p_step_run_id for update;
  select * into r from core.workflow_run where id = sr.run_id;
  select * into s from core.workflow_step where id = sr.step_id;
  update core.workflow_step_run
     set status = p_status, done_at = now(), done_by = core.uid(), result = result || coalesce(p_result, '{}'), error_code = null, error_hint = null
   where id = sr.id;
  if sr.activity_id is not null then
    update comms.activity set state = 'done', done_at = now(), feedback = coalesce(p_result ->> 'feedback', feedback)
     where id = sr.activity_id and state = 'planned';
  end if;
  perform core.emit('core.workflow.step.done', r.entity, r.entity_id,
                    jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'step_id', s.id, 'label', s.label, 'status', p_status, 'outcome', p_result ->> 'outcome'), r.company_id);
end $$;
comment on function core.workflow_finish_step(bigint, text, jsonb) is 'Closes a step run (done or skipped) with its result, marks its task done and emits core.workflow.step.done.';

create function core.workflow_advance(p_run_id bigint) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare r core.workflow_run; w core.workflow; sr core.workflow_step_run; s core.workflow_step;
        v_assignee bigint; v_due date; v_act bigint; v_val jsonb; v_args text;
        v_msg text; v_detail text; v_hint text; v_state text;
begin
  select * into r from core.workflow_run where id = p_run_id for update;
  if not found or r.status <> 'running' or core.workflow_is_advancing(r.id) then return; end if;
  perform core.workflow_advancing(r.id, true);
  select * into w from core.workflow where id = r.workflow_id;
  loop
    select * into sr from core.workflow_step_run where run_id = r.id and status = 'active' order by sequence, id limit 1;
    if not found then
      select * into sr from core.workflow_step_run where run_id = r.id and status = 'pending' order by sequence, id limit 1;
      if not found then
        update core.workflow_run set status = 'done', finished_at = now(), outcome = 'done' where id = r.id;
        perform core.emit('core.workflow.run.done', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'workflow_id', w.id, 'name', w.name), r.company_id);
        perform core.workflow_message(r, format('Workflow completed: %s', w.name));
        exit;
      end if;
      update core.workflow_step_run set status = 'active', started_at = now() where id = sr.id returning * into sr;
      update core.workflow_run set current_step_run_id = sr.id where id = r.id;
    end if;
    select * into s from core.workflow_step where id = sr.step_id;
    if (s.skip_filter is not null or nullif(btrim(s.skip_sql), '') is not null) and core.workflow_eval(r.entity, r.entity_id, s.skip_filter, s.skip_sql, '{}', w.id) then
      perform core.workflow_finish_step(sr.id, 'skipped', jsonb_build_object('actor', 'workflow'));
      continue;
    end if;
    if s.mode = 'automated' then
      begin
        -- trusted: the designer (an administrator) decided this runs whoever triggered it
        perform core.trust_begin();
        v_args := core.workflow_args(s, r, s.action, s.action_args, '{}');
        v_val := core.workflow_exec(s.action, v_args);
        perform core.trust_end();
        perform core.workflow_finish_step(sr.id, 'done', jsonb_build_object('value', v_val, 'actor', 'workflow', 'executed_as', core.uid()));
      exception when others then
        -- the savepoint undid the action's writes and the trust row; the run now needs a person
        get stacked diagnostics v_msg = message_text, v_detail = pg_exception_detail, v_hint = pg_exception_hint, v_state = returned_sqlstate;
        update core.workflow_step_run set status = 'failed', error_code = coalesce(nullif(v_detail, ''), v_state), error_hint = concat_ws(' ', v_msg, nullif(v_hint, '')) where id = sr.id;
        update core.workflow_run set status = 'attention' where id = r.id;
        v_assignee := core.workflow_assignee(s, r);
        if v_assignee is not null then
          perform core.trust_begin();
          v_act := comms.schedule_activity(r.entity, r.entity_id, 'todo', format('%s · %s needs attention', w.name, s.label), current_date, v_assignee,
                                           format('The automated step failed: %s. Retry it, or complete it by hand, from the Workflow panel.', v_msg));
          perform core.trust_end();
          update comms.activity set company_id = r.company_id where id = v_act;
          update core.workflow_step_run set activity_id = v_act, assignee_id = v_assignee where id = sr.id;
        end if;
        perform core.emit('core.workflow.run.attention', r.entity, r.entity_id,
                          jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'label', s.label, 'error_code', coalesce(nullif(v_detail, ''), v_state), 'error', v_msg), r.company_id);
        perform core.workflow_message(r, format('Workflow %s needs attention: step "%s" failed — %s', w.name, s.label, v_msg));
        exit;
      end;
    elsif s.mode = 'wait' then
      if core.workflow_eval(r.entity, r.entity_id, s.condition_filter, s.condition_sql, '{}', w.id) then
        perform core.workflow_finish_step(sr.id, 'done', jsonb_build_object('actor', 'workflow'));
        continue;
      end if;
      if s.due_days is not null and sr.due_on is null then
        update core.workflow_step_run set due_on = core.add_work_days(core.workflow_calendar(r.started_by, r.company_id), current_date, s.due_days) where id = sr.id;
      end if;
      exit;
    else
      -- manual, action, approval: a person gets a task (unless the step already has an open one)
      if sr.activity_id is not null and exists (select 1 from comms.activity a where a.id = sr.activity_id and a.state = 'planned') then exit; end if;
      v_assignee := core.workflow_assignee(s, r);
      if v_assignee is null then
        update core.workflow_step_run set status = 'failed', error_code = 'no_assignee', error_hint = 'No user matches the assignee rule and no fallback owner was found.' where id = sr.id;
        update core.workflow_run set status = 'attention' where id = r.id;
        perform core.emit('core.workflow.run.attention', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'label', s.label, 'error_code', 'no_assignee'), r.company_id);
        perform core.workflow_message(r, format('Workflow %s needs attention: nobody to assign step "%s" to', w.name, s.label));
        exit;
      end if;
      v_due := case when s.due_days is not null then core.add_work_days(core.workflow_calendar(v_assignee, r.company_id), current_date, s.due_days) end;
      perform core.trust_begin();
      v_act := comms.schedule_activity(r.entity, r.entity_id, case when s.mode = 'approval' then 'approval' else 'todo' end,
                                       format('%s · %s', w.name, s.label), coalesce(v_due, current_date), v_assignee, s.instructions);
      perform core.trust_end();
      update comms.activity set company_id = r.company_id where id = v_act;
      update core.workflow_step_run set activity_id = v_act, assignee_id = v_assignee, due_on = v_due,
             result = result || jsonb_build_object('snapshot', core.workflow_snapshot(s, r)) where id = sr.id;
      perform core.emit('core.workflow.task.assigned', r.entity, r.entity_id,
                        jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'activity_id', v_act, 'assignee_id', v_assignee, 'label', s.label, 'mode', s.mode, 'due_on', v_due), r.company_id);
      exit;
    end if;
  end loop;
  perform core.workflow_advancing(r.id, false);
end $$;
comment on function core.workflow_advance(bigint) is 'Moves a running run forward: activates the next step, skips, waits, runs automated steps (trusted) or assigns a task, until a person or an event is needed.';

create function core.workflow_start_internal(p_workflow core.workflow, p_entity_id bigint, p_company_id bigint, p_initiator bigint) returns bigint
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare v_run bigint; r core.workflow_run;
begin
  insert into core.workflow_run (workflow_id, version, entity, entity_id, company_id, started_by)
  values (p_workflow.id, p_workflow.version, p_workflow.entity, p_entity_id, p_company_id, p_initiator) returning id into v_run;
  insert into core.workflow_step_run (run_id, step_id, sequence)
  select v_run, s.id, s.sequence from core.workflow_step s where s.workflow_id = p_workflow.id;
  select * into r from core.workflow_run where id = v_run;
  perform core.emit('core.workflow.run.started', p_workflow.entity, p_entity_id, jsonb_build_object('run_id', v_run, 'workflow_id', p_workflow.id, 'name', p_workflow.name), p_company_id);
  perform core.workflow_message(r, format('Workflow started: %s', p_workflow.name));
  perform core.workflow_advance(v_run);
  return v_run;
end $$;

create function core.workflow_on_event(p_topic text, p_entity text, p_entity_id bigint, p_payload jsonb, p_company_id bigint) returns void
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- called by core.emit inside its trust bracket: starts workflows triggered by the topic, re-evaluates waiting steps
declare v_depth int := coalesce(nullif(current_setting('app.workflow_depth', true), '')::int, 0); w core.workflow; x record;
begin
  if p_company_id is null then return; end if;
  if v_depth >= 8 then
    perform core.fail('workflow_recursion', format('workflow events nested more than 8 deep (topic %s)', p_topic),
                      'A workflow step probably emits the event that starts or advances its own workflow.');
  end if;
  perform set_config('app.workflow_depth', (v_depth + 1)::text, true);
  for w in select * from core.workflow wf
            where wf.active and wf.deleted_at is null and wf.trigger_topic = p_topic and wf.entity = p_entity and wf.company_id = p_company_id
              and not exists (select 1 from core.workflow_run r where r.workflow_id = wf.id and r.entity = p_entity and r.entity_id = p_entity_id and r.status in ('running', 'attention'))
            order by wf.id loop
    if core.workflow_eval(p_entity, p_entity_id, w.trigger_filter, w.trigger_sql, p_payload, w.id) then
      perform core.workflow_start_internal(w, p_entity_id, p_company_id, core.uid());
    end if;
  end loop;
  for x in select sr.id as step_run_id, sr.run_id, s.condition_filter, s.condition_sql, r.entity as r_entity, r.entity_id as r_entity_id, r.workflow_id
             from core.workflow_step_run sr
             join core.workflow_step s on s.id = sr.step_id
             join core.workflow_run r on r.id = sr.run_id
            where sr.status = 'active' and r.status = 'running' and r.company_id = p_company_id and s.mode in ('wait', 'action')
              and (s.condition_filter is not null or nullif(btrim(s.condition_sql), '') is not null or s.wait_topic is not null)
              and ((s.wait_topic is null and r.entity = p_entity and r.entity_id = p_entity_id) or s.wait_topic = p_topic)
              and not core.workflow_is_advancing(r.id)
            order by sr.id loop
    if core.workflow_eval(x.r_entity, x.r_entity_id, x.condition_filter, x.condition_sql, p_payload, x.workflow_id) then
      perform core.workflow_finish_step(x.step_run_id, 'done', jsonb_build_object('actor', 'workflow', 'topic', p_topic));
      perform core.workflow_advance(x.run_id);
    end if;
  end loop;
  perform set_config('app.workflow_depth', v_depth::text, true);
end $$;
comment on function core.workflow_on_event(text, text, bigint, jsonb, bigint) is 'Event hook (run by core.emit, trusted): starts the workflows triggered by the topic for the record and advances waiting steps whose condition now holds.';

create function core.workflow_recheck(p_run_id bigint) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- re-evaluates the condition of the current wait or action step of a running run
declare x record;
begin
  select sr.id as step_run_id, s.condition_filter, s.condition_sql, s.wait_topic, s.mode, r.entity, r.entity_id, r.workflow_id into x
    from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id
   where r.id = p_run_id and r.status = 'running' and sr.status = 'active' and s.mode in ('wait', 'action')
     and (s.condition_filter is not null or nullif(btrim(s.condition_sql), '') is not null);
  if found and core.workflow_eval(x.entity, x.entity_id, x.condition_filter, x.condition_sql, '{}', x.workflow_id) then
    perform core.workflow_finish_step(x.step_run_id, 'done', jsonb_build_object('actor', 'workflow'));
    perform core.workflow_advance(p_run_id);
  end if;
end $$;

create function core.workflow_cancel_internal(p_run core.workflow_run, p_outcome text, p_note text, p_message boolean default true) returns void
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare a record; w core.workflow;
begin
  select * into w from core.workflow where id = p_run.workflow_id;
  update core.workflow_run set status = 'cancelled', finished_at = now(), outcome = p_outcome, note = coalesce(p_note, note) where id = p_run.id;
  for a in select act.id from comms.activity act join core.workflow_step_run sr on sr.activity_id = act.id where sr.run_id = p_run.id and act.state = 'planned' loop
    perform core.trust_begin(); perform comms.activity_cancel(a.id, coalesce(p_note, 'Workflow cancelled')); perform core.trust_end();
  end loop;
  perform core.emit('core.workflow.run.cancelled', p_run.entity, p_run.entity_id, jsonb_build_object('run_id', p_run.id, 'workflow_id', w.id, 'name', w.name, 'outcome', p_outcome, 'note', p_note), p_run.company_id);
  if p_message then perform core.workflow_message(p_run, format('Workflow cancelled: %s%s', w.name, coalesce(' — ' || p_note, ''))); end if;
end $$;

create function core.workflow_record_deleted(p_entity text, p_entity_id bigint) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- core.purge_links: the record is gone, so its active runs end with outcome record_deleted
declare r core.workflow_run;
begin
  for r in select * from core.workflow_run where entity = p_entity and entity_id = p_entity_id and status in ('running', 'attention') order by id loop
    perform core.workflow_cancel_internal(r, 'record_deleted', 'The record was deleted.', false);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------
create function core.workflow_start(p_workflow_id bigint, p_entity_id bigint) returns bigint language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare w core.workflow;
begin
  select * into w from core.workflow where id = p_workflow_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('workflow %s not found', p_workflow_id)); end if;
  perform core.require_row('core.workflow', w.id, 'read');
  if not w.active then perform core.fail('workflow_inactive', format('workflow %s is not active', w.name), 'Start the current version instead.'); end if;
  if not w.manual_start then perform core.fail('workflow_not_manual', format('workflow %s only starts from its event (%s)', w.name, w.trigger_topic)); end if;
  perform core.require_row(w.entity, p_entity_id, 'write');
  if exists (select 1 from core.workflow_run r where r.workflow_id = w.id and r.entity = w.entity and r.entity_id = p_entity_id and r.status in ('running', 'attention')) then
    perform core.fail('workflow_already_running', format('workflow %s is already running on this record', w.name), 'Cancel the current run first (core.workflow_run_cancel).');
  end if;
  return core.workflow_start_internal(w, p_entity_id, w.company_id, core.uid());
end $$;
comment on function core.workflow_start(bigint, bigint) is '@action Start a workflow by hand on one record (the workflow must allow manual start and have no active run on the record). Returns the run id.';

create function core.workflow_may_act(p_sr core.workflow_step_run, p_run core.workflow_run, p_step core.workflow_step) returns boolean language plpgsql as $$
-- who may complete, run or retry a step: the system, the designer, the task holder; for manual/action steps also anyone who may write the record
begin
  if core.is_maintenance() or core.is_trusted() then return true; end if;
  if core.uid() is null then return false; end if;
  if core.workflow_designer_of(p_run.workflow_id) then return true; end if;
  if p_sr.assignee_id = core.uid() or exists (select 1 from comms.activity a where a.id = p_sr.activity_id and a.owner_id = core.uid()) then return true; end if;
  if p_step.mode in ('manual', 'action') and p_sr.status = 'active' then return core.workflow_can_write(p_run.entity, p_run.entity_id); end if;
  return false;
end $$;

create function core.workflow_own_request(p_run core.workflow_run) returns boolean language plpgsql as $$
-- the person who started the run, and the creator or owner of the record under approval, never approve it
declare v_rec jsonb;
begin
  if core.is_maintenance() or core.is_trusted() or core.uid() is null then return false; end if;
  if p_run.started_by = core.uid() then return true; end if;
  v_rec := core.workflow_record(p_run.entity, p_run.entity_id);
  return core.uid() in ((v_rec ->> 'created_by')::bigint, (v_rec ->> 'owner_id')::bigint, (v_rec ->> 'user_id')::bigint);
end $$;
comment on function core.workflow_own_request(core.workflow_run) is 'True when the current user started the run, or created, owns or is the user of its record: they never approve its approval steps, whoever holds the task.';

create function core.workflow_step_complete(p_step_run_id bigint, p_outcome text default 'done', p_feedback text default null, p_captured jsonb default '{}') returns bigint
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare sr core.workflow_step_run; r core.workflow_run; s core.workflow_step; w core.workflow; v_goto int; v_val jsonb; v_result jsonb;
begin
  select * into sr from core.workflow_step_run where id = p_step_run_id;
  if not found then perform core.fail('not_found', format('workflow step run %s not found', p_step_run_id)); end if;
  select * into r from core.workflow_run where id = sr.run_id for update;
  select * into s from core.workflow_step where id = sr.step_id;
  select * into w from core.workflow where id = r.workflow_id;
  if not (sr.status = 'active' or (sr.status = 'failed' and p_outcome = 'done')) or r.status not in ('running', 'attention') then
    perform core.fail('step_not_active', format('step "%s" is %s', s.label, sr.status), 'Only the active step of a running run can be completed (a failed one with outcome done).');
  end if;
  if not core.workflow_may_act(sr, r, s) then
    raise exception using errcode = '42501', message = format('permission denied: step "%s" is assigned to someone else', s.label);
  end if;
  if s.mode = 'approval' and sr.status = 'active' then
    if p_outcome not in ('approved', 'rejected') then perform core.fail('invalid_outcome', 'an approval ends with approved or rejected', null, 'outcome'); end if;
    if p_outcome = 'approved' and core.workflow_own_request(r) then
      raise exception using errcode = '42501', message = format('permission denied: you started this workflow or own its record, so "%s" is for someone else to approve', s.label),
            hint = 'Ask the approver: holding the task does not change who may approve.';
    end if;
    if p_outcome = 'rejected' and nullif(btrim(p_feedback), '') is null then perform core.fail('feedback_required', 'say why the step is rejected', null, 'feedback'); end if;
  elsif p_outcome <> 'done' then
    perform core.fail('invalid_outcome', format('a %s step ends with outcome done', s.mode), null, 'outcome');
  end if;
  if s.mode = 'action' and sr.status = 'active' and not core.workflow_eval(r.entity, r.entity_id, s.condition_filter, s.condition_sql, '{}', w.id) then
    perform core.fail('action_not_done', format('the result of "%s" is not there yet', s.label), 'Use the step''s Run button (core.workflow_run_action), or do the action first.');
  end if;
  perform core.workflow_check_capture(s.capture, p_captured);
  v_result := jsonb_strip_nulls(jsonb_build_object('outcome', p_outcome, 'feedback', p_feedback, 'actor', core.uid())) || jsonb_build_object('captured', coalesce(p_captured, '{}'));
  perform core.workflow_advancing(r.id, true);
  if s.mode = 'approval' and sr.status = 'active' then
    if p_outcome = 'approved' and s.action is not null then
      -- with the approver's own rights: the action's checks (self-approval, manager ...) apply to them
      v_val := core.workflow_exec(s.action, core.workflow_args(s, r, s.action, s.action_args, jsonb_build_object('feedback', p_feedback)));
      v_result := v_result || jsonb_build_object('value', v_val);
    elsif p_outcome = 'rejected' then
      if s.reject_action is not null then
        v_val := core.workflow_exec(s.reject_action, core.workflow_args(s, r, s.reject_action, s.reject_action_args, jsonb_build_object('feedback', p_feedback)));
        v_result := v_result || jsonb_build_object('value', v_val);
      end if;
      perform core.workflow_message(r, format('%s: "%s" rejected — %s', w.name, s.label, p_feedback));
      if s.on_reject = 'goto' and s.reject_goto_step_id is not null then
        select sequence into v_goto from core.workflow_step where id = s.reject_goto_step_id;
        update comms.activity set state = 'done', done_at = now(), feedback = p_feedback where id = sr.activity_id and state = 'planned';
        perform core.emit('core.workflow.step.done', r.entity, r.entity_id,
                          jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'step_id', s.id, 'label', s.label, 'status', 'done', 'outcome', 'rejected'), r.company_id);
        -- redo from the target step: those step runs start over (the last assignee stays on the row, so the people who
        -- acted keep seeing the run until the step is assigned again)
        update core.workflow_step_run set status = 'pending', activity_id = null, started_at = null, due_on = null, escalated_at = null,
               done_at = null, done_by = null, result = '{}', error_code = null, error_hint = null
         where run_id = r.id and sequence between v_goto and sr.sequence;
        perform core.workflow_advancing(r.id, false);
        perform core.workflow_advance(r.id);
        return r.id;
      end if;
      perform core.workflow_finish_step(sr.id, 'done', v_result);
      update core.workflow_run set status = 'rejected', finished_at = now(), outcome = 'rejected', note = p_feedback where id = r.id;
      perform core.emit('core.workflow.run.rejected', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'workflow_id', w.id, 'name', w.name, 'feedback', p_feedback), r.company_id);
      perform core.workflow_advancing(r.id, false);
      return r.id;
    end if;
  end if;
  -- the action may have completed the step through its own event meanwhile (not while we hold the run, but be safe)
  select * into sr from core.workflow_step_run where id = sr.id;
  if sr.status in ('active', 'failed') then
    perform core.workflow_finish_step(sr.id, 'done', v_result);
  end if;
  perform core.workflow_message(r, format('%s: "%s" %s%s', w.name, s.label, case when sr.status = 'failed' then 'completed by hand' else p_outcome end, coalesce(' — ' || p_feedback, '')));
  if r.status = 'attention' then update core.workflow_run set status = 'running' where id = r.id; end if;
  perform core.workflow_advancing(r.id, false);
  perform core.workflow_advance(r.id);
  return r.id;
end $$;
comment on function core.workflow_step_complete(bigint, text, text, jsonb) is '@action Complete the active step of a run: outcome done for manual and action steps (the action step''s condition must hold), approved or rejected for approvals (feedback required on reject; the step''s action or reject_action then runs with your rights; whoever started the run or created or owns the record cannot approve it). A failed automated step is finished by hand with outcome done. p_captured holds the step''s capture fields. Returns the run id.';

create function core.workflow_run_action(p_step_run_id bigint, p_args jsonb default '{}') returns jsonb language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare sr core.workflow_step_run; r core.workflow_run; s core.workflow_step; w core.workflow; v_val jsonb;
begin
  select * into sr from core.workflow_step_run where id = p_step_run_id;
  if not found then perform core.fail('not_found', format('workflow step run %s not found', p_step_run_id)); end if;
  select * into r from core.workflow_run where id = sr.run_id for update;
  select * into s from core.workflow_step where id = sr.step_id;
  select * into w from core.workflow where id = r.workflow_id;
  if sr.status <> 'active' or r.status <> 'running' then perform core.fail('step_not_active', format('step "%s" is %s', s.label, sr.status)); end if;
  if s.mode <> 'action' or s.action is null then perform core.fail('not_action_step', format('step "%s" has no action to run', s.label), 'Complete it with core.workflow_step_complete.'); end if;
  if not core.workflow_may_act(sr, r, s) then
    raise exception using errcode = '42501', message = format('permission denied: step "%s" is assigned to someone else', s.label);
  end if;
  if p_args is not null and jsonb_typeof(p_args) <> 'object' then perform core.fail('bad_request', 'p_args must be a JSON object of parameter values', null, 'args'); end if;
  perform core.workflow_advancing(r.id, true);
  -- the designer's mapping, completed by the person's values, run with the person's rights
  v_val := core.workflow_exec(s.action, core.workflow_args(s, r, s.action, s.action_args || coalesce(p_args, '{}'), '{}'));
  perform core.workflow_finish_step(sr.id, 'done', jsonb_build_object('outcome', 'done', 'value', v_val, 'actor', core.uid()));
  perform core.workflow_message(r, format('%s: "%s" done', w.name, s.label));
  perform core.workflow_advancing(r.id, false);
  perform core.workflow_advance(r.id);
  return v_val;
end $$;
comment on function core.workflow_run_action(bigint, jsonb) is '@action Run the action of an action step with your own rights, using the step''s parameter mapping completed by p_args ({"param": value}); the step is then done and the run moves on. Returns what the action returned.';

create function core.workflow_retry(p_step_run_id bigint) returns bigint language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare sr core.workflow_step_run; r core.workflow_run; s core.workflow_step;
begin
  select * into sr from core.workflow_step_run where id = p_step_run_id;
  if not found then perform core.fail('not_found', format('workflow step run %s not found', p_step_run_id)); end if;
  select * into r from core.workflow_run where id = sr.run_id for update;
  select * into s from core.workflow_step where id = sr.step_id;
  if sr.status <> 'failed' or r.status <> 'attention' then perform core.fail('step_not_failed', format('step "%s" is %s; only a failed step can be retried', s.label, sr.status)); end if;
  if not core.workflow_may_act(sr, r, s) then
    raise exception using errcode = '42501', message = format('permission denied: the attention task of "%s" belongs to someone else', s.label);
  end if;
  update comms.activity set state = 'done', done_at = now(), feedback = 'Retried' where id = sr.activity_id and state = 'planned';
  update core.workflow_step_run set status = 'active', error_code = null, error_hint = null, activity_id = null, assignee_id = null where id = sr.id;
  update core.workflow_run set status = 'running' where id = r.id;
  perform core.workflow_advance(r.id);
  return r.id;
end $$;
comment on function core.workflow_retry(bigint) is '@action Retry a failed step of a run in attention: an automated step runs again, a step nobody could be assigned to looks for its assignee again. Returns the run id.';

create function core.workflow_run_cancel(p_run_id bigint, p_reason text default null) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare r core.workflow_run;
begin
  select * into r from core.workflow_run where id = p_run_id for update;
  if not found then perform core.fail('not_found', format('workflow run %s not found', p_run_id)); end if;
  if r.status not in ('running', 'attention') then perform core.fail('run_finished', format('the run is already %s', r.status)); end if;
  if not (core.is_maintenance() or core.is_trusted() or core.workflow_designer_of(r.workflow_id) or r.started_by = core.uid() or core.workflow_can_write(r.entity, r.entity_id)) then
    raise exception using errcode = '42501', message = 'permission denied: only the designer, the initiator or someone who may change the record can cancel a run';
  end if;
  perform core.workflow_cancel_internal(r, 'cancelled', p_reason);
end $$;
comment on function core.workflow_run_cancel(bigint, text) is '@action Cancel a running workflow run with a reason; its open tasks are cancelled. [when status in (running, attention)]';

create function core.workflow_check(p_run_id bigint) returns text language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare r core.workflow_run;
begin
  select * into r from core.workflow_run where id = p_run_id for update;
  if not found then perform core.fail('not_found', format('workflow run %s not found', p_run_id)); end if;
  if not (core.is_maintenance() or core.is_trusted() or core.workflow_involved(r.id) or core.workflow_designer_of(r.workflow_id) or core.workflow_can_read(r.entity, r.entity_id)) then
    perform core.fail('not_found', format('not_found: workflow run %s not found or not accessible', p_run_id));
  end if;
  perform core.workflow_recheck(r.id);
  return (select status from core.workflow_run where id = r.id);
end $$;
comment on function core.workflow_check(bigint) is '@action Check a workflow run now: re-evaluate the condition of its current wait or action step and move on if it holds. Returns the run status.';

create function core.workflow_new_version(p_workflow_id bigint) returns bigint language plpgsql set app.action = 'on' set app.workflow_copy = 'on' as $$
declare w core.workflow; v_new bigint; v_version int; s core.workflow_step; v_sid bigint; v_map jsonb := '{}';
begin
  perform core.require_row('core.workflow', p_workflow_id, 'write');   -- another company's workflow is not found
  select * into w from core.workflow where id = p_workflow_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('workflow %s not found', p_workflow_id)); end if;
  if not (core.is_maintenance() or core.is_trusted() or core.workflow_designer_of(w.id)) then
    raise exception using errcode = '42501', message = format('permission denied: admin access to %s required to edit its workflows', split_part(w.entity, '.', 1));
  end if;
  select max(version) + 1 into v_version from core.workflow where family_id = w.family_id;
  insert into core.workflow (entity, name, description, trigger_topic, trigger_filter, trigger_sql, manual_start, owner_id, company_id, active, version, family_id)
  values (w.entity, w.name, w.description, w.trigger_topic, w.trigger_filter, w.trigger_sql, w.manual_start, w.owner_id, w.company_id, true, v_version, w.family_id)
  returning id into v_new;
  for s in select * from core.workflow_step where workflow_id = w.id order by sequence, id loop
    insert into core.workflow_step (workflow_id, sequence, label, instructions, mode, assignee_kind, assignee_role_id, assignee_user_id, action, action_args,
                                    reject_action, reject_action_args, condition_filter, condition_sql, wait_topic, skip_filter, skip_sql, due_days, escalate,
                                    on_reject, reject_goto_step_id, capture, show_fields)
    values (v_new, s.sequence, s.label, s.instructions, s.mode, s.assignee_kind, s.assignee_role_id, s.assignee_user_id, s.action, s.action_args,
            s.reject_action, s.reject_action_args, s.condition_filter, s.condition_sql, s.wait_topic, s.skip_filter, s.skip_sql, s.due_days, s.escalate,
            s.on_reject, null, s.capture, s.show_fields)
    returning id into v_sid;
    v_map := v_map || jsonb_build_object(s.id::text, v_sid);
  end loop;
  update core.workflow_step n set reject_goto_step_id = (v_map ->> o.reject_goto_step_id::text)::bigint
    from core.workflow_step o where o.workflow_id = w.id and o.reject_goto_step_id is not null and n.id = (v_map ->> o.id::text)::bigint;
  update core.workflow set active = false where id = w.id;
  return v_new;
end $$;
comment on function core.workflow_new_version(bigint) is '@action Create the next version of a workflow (a copy of the definition and its steps, editable) and deactivate the current one; running runs keep the version they started with. Returns the new workflow id.';

create function core.workflow_escalate() returns int language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- daily: overdue tasks and waits get a note, an event and — when the step escalates — a task for the manager; waits are re-checked
declare x record; n int := 0; v_manager bigint; v_act bigint; v_run core.workflow_run;
begin
  for x in select sr.id as step_run_id, sr.assignee_id, sr.due_on, s.label, s.escalate, s.mode, r.*, w.name as workflow_name
             from core.workflow_step_run sr
             join core.workflow_step s on s.id = sr.step_id
             join core.workflow_run r on r.id = sr.run_id
             join core.workflow w on w.id = r.workflow_id
            where sr.status = 'active' and r.status = 'running' and sr.due_on < current_date and sr.escalated_at is null
            order by sr.id loop
    select * into v_run from core.workflow_run where id = x.id;
    perform core.workflow_message(v_run, format('%s: "%s" is overdue (due %s)', x.workflow_name, x.label, x.due_on));
    perform core.emit('core.workflow.task.overdue', v_run.entity, v_run.entity_id,
                      jsonb_build_object('run_id', v_run.id, 'step_run_id', x.step_run_id, 'label', x.label, 'due_on', x.due_on, 'assignee_id', x.assignee_id), v_run.company_id);
    if x.escalate then
      select m.user_id into v_manager from hr.employee e join hr.employee m on m.id = e.manager_id
       where e.user_id = coalesce(x.assignee_id, v_run.started_by) and e.active order by e.id limit 1;
      if v_manager is not null then
        perform core.trust_begin();
        v_act := comms.schedule_activity(v_run.entity, v_run.entity_id, 'todo', format('Overdue: %s · %s', x.workflow_name, x.label), current_date, v_manager,
                                         format('The step was due on %s and is still open.', x.due_on));
        perform core.trust_end();
        update comms.activity set company_id = v_run.company_id where id = v_act;
      end if;
    end if;
    update core.workflow_step_run set escalated_at = now() where id = x.step_run_id;
    n := n + 1;
  end loop;
  for x in select r.id from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id
            where r.status = 'running' and sr.status = 'active' and s.mode = 'wait' order by r.id loop
    perform core.workflow_recheck(x.id);
  end loop;
  return n;
end $$;
comment on function core.workflow_escalate() is 'Daily job: flags overdue workflow tasks and waits once (note, core.workflow.task.overdue, a task for the manager when the step escalates) and re-checks waiting steps. Returns the number flagged.';

insert into core.job (name, command, schedule) values ('core.workflow_escalate', 'select core.workflow_escalate()', '1 day');

-- ---------------------------------------------------------------------
-- Triggers: definitions are validated where they are written
-- ---------------------------------------------------------------------
create function core.workflow_before() returns trigger language plpgsql as $$
declare v_hint text;
begin
  if to_regclass(new.entity) is null then
    perform core.fail('unknown_entity', format('%s is not an entity', new.entity), 'Use schema.table, e.g. sales.sales_order.', 'entity');
  end if;
  if tg_op = 'UPDATE' and new.entity <> old.entity and exists (select 1 from core.workflow_run r where r.workflow_id = new.id) then
    perform core.fail('workflow_in_use', 'the entity of a workflow with runs cannot change', 'Create a new workflow instead.', 'entity');
  end if;
  if new.trigger_topic is not null and not exists (select 1 from core.event_topics() t where t = new.trigger_topic) then
    select string_agg(t, ', ' order by similarity(t, new.trigger_topic) desc) into v_hint
      from (select t from core.event_topics() t order by similarity(t, new.trigger_topic) desc limit 3) x;
    perform core.fail('unknown_topic', format('no event has the topic %s', new.trigger_topic), coalesce('Did you mean: ' || v_hint || '?', 'core.event_topics() lists the topics.'), 'trigger_topic');
  end if;
  perform core.workflow_filter_check(new.entity, new.trigger_filter, 'trigger_filter');
  perform core.workflow_sql_check(new.entity, new.trigger_sql, 'trigger_sql');
  if new.family_id is null then new.family_id := new.id; end if;
  return new;
end $$;
create trigger workflow_before before insert or update on core.workflow for each row execute function core.workflow_before();

create function core.workflow_step_before() returns trigger language plpgsql as $$
declare w core.workflow; v_wf bigint := case when tg_op = 'DELETE' then old.workflow_id else new.workflow_id end; k text; d jsonb; v_params text[]; v_bad text;
begin
  if exists (select 1 from core.workflow_run r where r.workflow_id = v_wf and r.status in ('running', 'attention')) then
    perform core.fail('workflow_in_use', 'the steps of a workflow with active runs are frozen', 'Create the next version with core.workflow_new_version and edit that.');
  end if;
  if tg_op = 'DELETE' then
    if exists (select 1 from core.workflow_step_run sr where sr.step_id = old.id) then
      perform core.fail('step_has_history', format('step "%s" was run; it cannot be deleted', old.label), 'Create a new version of the workflow without it.');
    end if;
    return old;
  end if;
  select * into w from core.workflow where id = new.workflow_id;
  if new.mode in ('automated', 'action') and new.action is null then
    perform core.fail('action_required', format('a%s step needs an action', case new.mode when 'automated' then 'n automated' else 'n action' end), null, 'action');
  end if;
  if new.mode = 'wait' and new.condition_filter is null and nullif(btrim(new.condition_sql), '') is null then
    perform core.fail('condition_required', 'a wait step needs a condition to wait for', 'Set condition_filter (or condition_sql).', 'condition_filter');
  end if;
  if new.mode in ('manual', 'action', 'approval') and new.assignee_kind is null then
    perform core.fail('assignee_required', format('a%s step needs an assignee', case new.mode when 'approval' then 'n approval' else ' ' || new.mode end), null, 'assignee_kind');
  end if;
  if new.assignee_kind = 'role' and new.assignee_role_id is null then perform core.fail('assignee_required', 'assignee_kind role needs assignee_role_id', null, 'assignee_role_id'); end if;
  if new.assignee_kind = 'user' and new.assignee_user_id is null then perform core.fail('assignee_required', 'assignee_kind user needs assignee_user_id', null, 'assignee_user_id'); end if;
  if new.on_reject = 'goto' then
    if new.reject_goto_step_id is null or not exists (select 1 from core.workflow_step s where s.id = new.reject_goto_step_id and s.workflow_id = new.workflow_id) then
      perform core.fail('invalid_goto', 'on_reject goto needs reject_goto_step_id, a step of the same workflow', null, 'reject_goto_step_id');
    end if;
  end if;
  foreach k in array array['action', 'reject_action'] loop
    d := to_jsonb(new) -> k;
    continue when d is null or d = 'null'::jsonb;
    if to_regproc(d #>> '{}') is null or coalesce(obj_description((d #>> '{}')::regproc), '') not like '@action%' then
      perform core.fail('unknown_action', format('%s is not an action function', d #>> '{}'), 'Name an action as schema.function, e.g. sales.order_confirm.', k);
    end if;
    select array_agg(split_part(a, ' ', 1)) into v_params
      from regexp_split_to_table(regexp_replace(pg_get_function_identity_arguments((d #>> '{}')::regproc), '\m(IN|INOUT|VARIADIC) ', '', 'g'), ', ') a where a <> '';
    select key into v_bad from jsonb_object_keys(coalesce(to_jsonb(new) -> (k || '_args'), '{}')) key where not key = any(coalesce(v_params, '{}')) limit 1;
    if v_bad is not null then
      perform core.fail('unknown_action_argument', format('%s has no parameter %s', d #>> '{}', v_bad), 'Parameters: ' || array_to_string(v_params, ', '), k || '_args.' || v_bad);
    end if;
  end loop;
  if jsonb_typeof(new.capture) <> 'array' or exists (select 1 from jsonb_array_elements(new.capture) e
       where jsonb_typeof(e) <> 'object' or e ->> 'key' is null or e ->> 'data_type' not in ('text','number','boolean','date','datetime','select','multiselect','reference','json')) then
    perform core.fail('invalid_capture', 'capture must be an array of {key, label, data_type, options, required}', 'data_type: text, number, boolean, date, datetime, select, multiselect, reference, json.', 'capture');
  end if;
  select f into v_bad from unnest(new.show_fields) f where not exists (select 1 from pg_attribute a where a.attrelid = to_regclass(w.entity) and a.attname = f and a.attnum > 0 and not a.attisdropped) limit 1;
  if v_bad is not null then perform core.fail('unknown_column', format('%s has no column %s', w.entity, v_bad), null, 'show_fields'); end if;
  perform core.workflow_filter_check(w.entity, new.condition_filter, 'condition_filter');
  perform core.workflow_filter_check(w.entity, new.skip_filter, 'skip_filter');
  perform core.workflow_sql_check(w.entity, new.condition_sql, 'condition_sql');
  perform core.workflow_sql_check(w.entity, new.skip_sql, 'skip_sql');
  return new;
end $$;
create trigger workflow_step_before before insert or update or delete on core.workflow_step for each row execute function core.workflow_step_before();

create function core.workflow_task_guard() returns trigger language plpgsql as $$
-- a workflow task changes state through the workflow actions only (they set app.workflow); reassigning it stays free
declare a comms.activity := case when tg_op = 'DELETE' then old else new end;
begin
  if coalesce(current_setting('app.workflow', true), '') = 'on' then return a; end if;
  if tg_op = 'UPDATE' and new.state is not distinct from old.state then return new; end if;
  if exists (select 1 from core.workflow_step_run sr join core.workflow_run r on r.id = sr.run_id
              where sr.activity_id = a.id and sr.status in ('active', 'failed') and r.status in ('running', 'attention')) then
    perform core.fail('workflow_task', format('activity %s is a workflow task', a.id), 'Complete it from the Workflow panel (core.workflow_step_complete), or cancel the run.');
  end if;
  return a;
end $$;
create trigger workflow_task_guard before update of state or delete on comms.activity for each row execute function core.workflow_task_guard();
