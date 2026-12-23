-- =====================================================================
-- SORlean · 10_project — projects, tasks, milestones, timesheets,
-- and service delivery from sales orders.
-- =====================================================================

create table project.project (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  description text,
  party_id bigint references core.party,
  owner_id   bigint references core.app_user,
  stage_id   bigint references core.stage,
  analytic_account_id bigint references accounting.analytic_account,
  visibility text not null default 'employees' check (visibility in ('followers','employees','portal')),
  allows_timesheets boolean not null default true,
  billing    text not null default 'none' check (billing in ('none','fixed_price','timesheets','milestones')),
  sales_order_id bigint references sales.sales_order,
  sales_order_line_id  bigint references sales.sales_order_line,
  starts_on  date,
  ends_on    date,
  allocated_hours numeric not null default 0,
  status     text not null default 'on_track' check (status in ('on_track','at_risk','off_track','on_hold','done','to_define')),
  task_label text not null default 'Tasks',
  rating_policy text not null default 'none' check (rating_policy in ('none','on_stage','periodic')),
  is_template boolean not null default false,
  color      smallint not null default 0,
  sequence   int not null default 10,
  active     boolean not null default true,
  deleted_at timestamptz
);
comment on table project.project is 'A body of work made of tasks, optionally billed to a customer. owner_id is the project manager. | flags: audited';
comment on column project.project.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';
comment on column project.project.company_id is 'Company running the project (default: the request''s company).';
comment on column project.project.name is 'Project name; also the name of its analytic account.';
comment on column project.project.description is 'What the project is about, free text.';
comment on column project.project.party_id is 'Customer the work is done for; copied onto new tasks and the analytic account. NULL = internal project.';
comment on column project.project.owner_id is 'Project manager.';
comment on column project.project.stage_id is 'Stage of the project, a core.stage row with scope project.project.';
comment on column project.project.analytic_account_id is 'Analytic account the timesheets, costs and revenues of the project are booked on; created on the first timesheet when missing.';
comment on column project.project.visibility is 'Who sees the project and its tasks: followers = invited users only; employees = every internal user; portal = also the customer''s portal users.';
comment on column project.project.allows_timesheets is 'Hours can be logged on the project''s tasks (project.log_time); false refuses timesheets.';
comment on column project.project.billing is 'none = not billed; fixed_price = sold as a fixed-price service line; timesheets = hours logged are delivered on the sales order line; milestones = reaching milestones delivers their share of the line.';
comment on column project.project.sales_order_id is 'Sales order the project was sold on; set when a confirmed service line creates the project.';
comment on column project.project.sales_order_line_id is 'Sales order line the project''s time is billed on, unless the task names its own.';
comment on column project.project.starts_on is 'Planned first day of the project.';
comment on column project.project.ends_on is 'Planned last day of the project.';
comment on column project.project.allocated_hours is 'Hours budgeted for the whole project; a project sold on a sales order gets the line''s quantity.';
comment on column project.project.status is 'Health reported by the latest status update: on_track, at_risk, off_track, on_hold, done; to_define = not yet reported. Kept current by the database from project.status_update.';
comment on column project.project.task_label is 'Word used for the project''s tasks in the interface, e.g. Tasks, Tickets, Jobs.';
comment on column project.project.rating_policy is 'When customers are asked to rate the work: none = never; on_stage = when a task changes stage; periodic = at regular intervals.';
comment on column project.project.is_template is 'The project is a model for project.project_copy, not real work.';
comment on column project.project.color is 'Colour index of the project in kanban views; 0 = none.';
comment on column project.project.sequence is 'Display order among projects (lowest first).';
comment on column project.project.active is 'False archives the project: hidden from lists, kept with its tasks and timesheets.';

create table project.milestone (
  like core._base including all,
  project_id bigint not null references project.project on delete cascade,
  name       text not null,
  deadline   date,
  reached_at timestamptz,
  sales_order_line_id bigint references sales.sales_order_line,
  billing_percent numeric
);
comment on table project.milestone is 'Checkpoint of a project; reaching it can deliver a share of a sales order line (milestone billing).';
comment on column project.milestone.project_id is 'Project the milestone belongs to.';
comment on column project.milestone.name is 'Milestone name.';
comment on column project.milestone.deadline is 'Date the milestone is due.';
comment on column project.milestone.reached_at is 'When the milestone was reached (project.milestone_reach); NULL = not yet.';
comment on column project.milestone.sales_order_line_id is 'Sales order line a share of which is delivered when the milestone is reached.';
comment on column project.milestone.billing_percent is 'Share of the sales order line delivered (made invoiceable) when the milestone is reached, percent 0-100; NULL = reaching it delivers nothing.';

create table project.task (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  project_id bigint references project.project on delete cascade,
  name       text not null,
  description text,
  stage_id   bigint references core.stage,
  state      text not null default 'in_progress' check (state in ('in_progress','changes_requested','approved','waiting','done','cancelled')),
  priority   smallint not null default 0 check (priority between 0 and 3),
  sequence   int not null default 10,
  parent_id  bigint references project.task on delete cascade,
  milestone_id bigint references project.milestone on delete set null,
  party_id bigint references core.party,
  owner_id   bigint references core.app_user,
  deadline_at timestamptz,
  planned    tstzrange,
  allocated_hours numeric not null default 0,
  effective_hours numeric not null default 0,
  rrule      text,
  sales_order_line_id bigint references sales.sales_order_line,
  assigned_at timestamptz,
  closed_at  timestamptz,
  is_template boolean not null default false,
  color      smallint not null default 0,
  active     boolean not null default true,
  deleted_at timestamptz
);
comment on table project.task is 'Unit of work in a project (or a private to-do when project_id is NULL). Stages are core.stage rows with scope project.task and scope_id = project id. Sub-tasks via parent_id. | flags: audited';
comment on column project.task.company_id is 'Company whose task it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column project.task.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';
comment on column project.task.state is 'in_progress, changes_requested, approved, waiting (blocked by a dependency; server set), done, cancelled.';
comment on column project.task.effective_hours is 'Hours logged in timesheets (server computed).';
comment on column project.task.owner_id is 'Main assignee; further assignees in project.task_assignee.';
comment on column project.task.project_id is 'Project the task belongs to; NULL = a private to-do.';
comment on column project.task.name is 'Task title.';
comment on column project.task.description is 'Details of the work, free text; a task created from a sales order gets the line description.';
comment on column project.task.stage_id is 'Kanban stage, a core.stage row with scope project.task (the project''s own stages first); defaults to the first stage. Moving to a closed stage marks the task done.';
comment on column project.task.priority is 'Urgency shown as stars, 0 (none) to 3 (highest).';
comment on column project.task.sequence is 'Position within its stage column (lowest first).';
comment on column project.task.parent_id is 'Parent task this one is a sub-task of; deleted with it.';
comment on column project.task.milestone_id is 'Milestone the task contributes to.';
comment on column project.task.party_id is 'Customer the task is done for; defaults to the project''s customer and goes onto its timesheets.';
comment on column project.task.deadline_at is 'When the task is due; an open task past it is overdue in project.task_analysis.';
comment on column project.task.planned is 'Planned start and end of the work, as a timestamp range (Gantt).';
comment on column project.task.allocated_hours is 'Hours budgeted for the task; progress compares effective_hours with it.';
comment on column project.task.rrule is 'Recurrence of the task as an iCalendar RRULE (e.g. FREQ=WEEKLY;BYDAY=MO); NULL = one-off.';
comment on column project.task.sales_order_line_id is 'Sales order line the task''s hours are billed on; defaults to the project''s line.';
comment on column project.task.assigned_at is 'When the task was last given a main assignee; filled in by the database when owner_id changes.';
comment on column project.task.closed_at is 'When the task was done or cancelled; filled in by the database from state, cleared when the task is reopened.';
comment on column project.task.is_template is 'The task is a model (part of a template project), not real work.';
comment on column project.task.color is 'Colour index of the task card in kanban views; 0 = none.';
comment on column project.task.active is 'False archives the task: hidden from lists and skipped when its project is copied.';
create index on project.task (project_id, stage_id, sequence);
create index on project.task (owner_id) where state not in ('done','cancelled');

create table project.task_assignee (
  task_id bigint not null references project.task on delete cascade,
  user_id bigint not null references core.app_user on delete cascade,
  primary key (task_id, user_id)
);
comment on table project.task_assignee is 'Additional users assigned to a task.';
comment on column project.task_assignee.task_id is 'Task assigned.';
comment on column project.task_assignee.user_id is 'Additional user assigned to the task, besides its owner.';

create table project.task_dependency (
  task_id       bigint not null references project.task on delete cascade,
  depends_on_id bigint not null references project.task on delete cascade,
  primary key (task_id, depends_on_id),
  check (task_id <> depends_on_id)
);
comment on table project.task_dependency is 'task_id cannot start before depends_on_id is done.';
comment on column project.task_dependency.task_id is 'The task that waits.';
comment on column project.task_dependency.depends_on_id is 'The task that must be done (or cancelled) first; until then task_id is in state waiting.';

create table project.status_update (
  like core._base including all,
  project_id bigint not null references project.project on delete cascade,
  name       text not null,
  status     text not null check (status in ('on_track','at_risk','off_track','on_hold','done')),
  progress_percent smallint check (progress_percent between 0 and 100),
  description text,
  owner_id   bigint default core.uid() references core.app_user,
  date       date not null default current_date
);
comment on table project.status_update is 'Periodic status report of a project; the latest one sets project.status.';
comment on column project.status_update.project_id is 'Project reported on; its status follows this update.';
comment on column project.status_update.name is 'Title of the report.';
comment on column project.status_update.status is 'Health at the time of the report: on_track, at_risk (needs attention), off_track (behind), on_hold (paused), done. Copied onto the project.';
comment on column project.status_update.progress_percent is 'Completion of the project as estimated by the reporter, percent 0-100.';
comment on column project.status_update.description is 'The report itself: progress, risks and next steps.';
comment on column project.status_update.owner_id is 'Who wrote the report (default: the current user).';
comment on column project.status_update.date is 'Date the report covers (default: today).';

alter table accounting.analytic_entry
  add column project_id bigint references project.project on delete set null,
  add column task_id bigint references project.task on delete set null,
  add column employee_id bigint references hr.employee,
  add column sales_order_line_id bigint references sales.sales_order_line on delete set null,
  add column is_validated boolean not null default false;
comment on column accounting.analytic_entry.project_id is 'Project the analytic line belongs to (timesheets and project costs).';
comment on column accounting.analytic_entry.task_id is 'Task the time was spent on (timesheets).';
comment on column accounting.analytic_entry.employee_id is 'Employee who spent the time (timesheets).';
comment on column accounting.analytic_entry.sales_order_line_id is 'Sales order line this time is billed on.';
comment on column accounting.analytic_entry.is_validated is 'Timesheets: whether a manager has approved the hours; set by hand, nothing in the database acts on it.';
create index on accounting.analytic_entry (task_id) where task_id is not null;
create index on accounting.analytic_entry (employee_id, date) where employee_id is not null;

create view project.timesheet with (security_invoker = true) as
  select a.id, a.company_id, a.date, a.employee_id, a.owner_id as user_id, a.project_id, a.task_id, a.name as description,
         a.quantity as hours, -a.amount as cost, a.sales_order_line_id, a.is_validated, a.account_id as analytic_account_id
    from accounting.analytic_entry a where a.category = 'timesheet';
comment on view project.timesheet is 'Timesheet entries (analytic lines of category timesheet): who spent how many hours on which task, and what it cost. Create them with project.log_time.';

-- =====================================================================
create function project.task_before() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.project_id is not null then
      select coalesce(new.company_id, p.company_id), coalesce(new.party_id, p.party_id), coalesce(new.sales_order_line_id, p.sales_order_line_id)
        into new.company_id, new.party_id, new.sales_order_line_id from project.project p where p.id = new.project_id;
      new.stage_id := coalesce(new.stage_id, (select id from core.stage where scope = 'project.task' and (scope_id = new.project_id or scope_id is null) and active
                                               order by (scope_id is not null) desc, sequence, id limit 1));
    end if;
    if new.owner_id is not null then new.assigned_at := now(); end if;
  else
    if new.owner_id is distinct from old.owner_id and new.owner_id is not null then new.assigned_at := now(); end if;
    if new.stage_id is distinct from old.stage_id and (select is_closed from core.stage where id = new.stage_id) and new.state not in ('done','cancelled') then
      new.state := 'done';
    end if;
    if new.state in ('done','cancelled') and old.state not in ('done','cancelled') then new.closed_at := now();
    elsif new.state not in ('done','cancelled') then new.closed_at := null; end if;
  end if;
  if new.state not in ('done','cancelled')
     and exists (select 1 from project.task_dependency d join project.task b on b.id = d.depends_on_id where d.task_id = new.id and b.state not in ('done','cancelled')) then
    new.state := 'waiting';
  end if;
  return new;
end $$;
create trigger task_before before insert or update on project.task for each row execute function project.task_before();

create function project.task_after() returns trigger language plpgsql as $$
begin
  -- finishing a task unblocks the tasks that were waiting only for it
  if new.state in ('done','cancelled') and old.state not in ('done','cancelled') then
    update project.task t set state = 'in_progress'
     where t.state = 'waiting' and t.id in (select task_id from project.task_dependency where depends_on_id = new.id)
       and not exists (select 1 from project.task_dependency d join project.task b on b.id = d.depends_on_id
                        where d.task_id = t.id and b.id <> new.id and b.state not in ('done','cancelled'));
    perform core.emit('project.task.closed', 'project.task', new.id, jsonb_build_object('state', new.state), new.company_id);
  end if;
  return null;
end $$;
create trigger task_after after update of state on project.task for each row execute function project.task_after();

create function project.status_update_after() returns trigger language plpgsql as $$
begin
  update project.project set status = new.status where id = new.project_id;
  return null;
end $$;
create trigger status_update_after after insert on project.status_update for each row execute function project.status_update_after();

create function project.refresh_task_hours() returns trigger language plpgsql as $$
declare r record;
begin
  for r in select distinct task_id, sales_order_line_id from changed where task_id is not null or sales_order_line_id is not null loop
    if r.task_id is not null then
      update project.task set effective_hours = coalesce((select sum(quantity) from accounting.analytic_entry where task_id = r.task_id and category = 'timesheet'), 0)
       where id = r.task_id;
    end if;
    -- services invoiced on timesheets: delivered quantity = hours logged (converted to the line's unit)
    if r.sales_order_line_id is not null then
      update sales.sales_order_line l set delivered_manually = true,
             delivered_qty = coalesce((select sum(core.unit_convert(a.quantity, a.unit_id, l.unit_id)) from accounting.analytic_entry a
                                        where a.sales_order_line_id = l.id and a.category = 'timesheet'), 0)
        from catalog.variant v join catalog.product p on p.id = v.product_id
       where l.id = r.sales_order_line_id and v.id = l.variant_id and p.kind = 'service' and p.invoicing_basis = 'delivery';
    end if;
  end loop;
  return null;
end $$;
create trigger timesheet_ins after insert on accounting.analytic_entry referencing new table as changed for each statement execute function project.refresh_task_hours();
create trigger timesheet_upd after update on accounting.analytic_entry referencing new table as changed for each statement execute function project.refresh_task_hours();
create trigger timesheet_del after delete on accounting.analytic_entry referencing old table as changed for each statement execute function project.refresh_task_hours();

create function project.log_time(p_task_id bigint, p_hours numeric, p_description text default '/', p_date date default current_date, p_employee_id bigint default null)
returns bigint language plpgsql as $$
declare t project.task; p project.project; e hr.employee; v_acc bigint; v_id bigint; v_hour bigint;
begin
  select * into t from project.task where id = p_task_id;
  if not found then perform core.fail('not_found', 'task not found'); end if;
  select * into p from project.project where id = t.project_id;
  if p.id is null or not p.allows_timesheets then perform core.fail('timesheets_disabled', 'this task''s project does not accept timesheets'); end if;
  select * into e from hr.employee where id = coalesce(p_employee_id, hr.my_employee_id());
  if e.id is null then perform core.fail('no_employee', 'no employee is linked to the current user'); end if;
  if e.id is distinct from hr.my_employee_id() then perform core.require('project', 'write'); end if;
  if p_hours <= 0 then perform core.fail('hours_invalid', 'hours must be positive'); end if;
  v_acc := p.analytic_account_id;
  if v_acc is null then
    insert into accounting.analytic_dimension (name) select 'Projects' where not exists (select 1 from accounting.analytic_dimension where name = 'Projects');
    insert into accounting.analytic_account (dimension_id, name, party_id, company_id)
    values ((select id from accounting.analytic_dimension where name = 'Projects' limit 1), p.name, p.party_id, p.company_id) returning id into v_acc;
    update project.project set analytic_account_id = v_acc where id = p.id;
  end if;
  select id into v_hour from core.unit where name = 'Hour';
  insert into accounting.analytic_entry (account_id, company_id, date, name, amount, quantity, unit_id, party_id, owner_id, category, project_id, task_id, employee_id, sales_order_line_id)
  values (v_acc, p.company_id, p_date, p_description, -round(p_hours * e.hourly_cost, 2), p_hours, v_hour, t.party_id, e.user_id, 'timesheet', p.id, t.id, e.id,
          case when p.billing in ('timesheets','fixed_price','milestones') then coalesce(t.sales_order_line_id, p.sales_order_line_id) end)
  returning id into v_id;
  return v_id;
end $$;
comment on function project.log_time(bigint, numeric, text, date, bigint) is '@action Log hours on a task for an employee (default: yourself). Creates the timesheet entry at the employee''s hourly cost and, for services billed on timesheets, raises the delivered quantity of the sales order line. Returns the timesheet id.';

create function project.milestone_reach(p_milestone_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m project.milestone;
begin
  perform core.require_row('project.milestone', p_milestone_id, 'write');
  update project.milestone set reached_at = now() where id = p_milestone_id and reached_at is null returning * into m;
  if not found then perform core.fail('milestone_reached', 'milestone does not exist or is already reached'); end if;
  if m.sales_order_line_id is not null and m.billing_percent is not null then
    update sales.sales_order_line set delivered_manually = true, delivered_qty = least(delivered_qty + quantity * m.billing_percent / 100.0, quantity) where id = m.sales_order_line_id;
  end if;
  perform core.emit('project.milestone.reached', 'project.milestone', m.id, '{}');
end $$;
comment on function project.milestone_reach(bigint) is '@action Mark a milestone as reached; with milestone billing this delivers its percentage of the linked sales order line, making it invoiceable.';

create function project.project_copy(p_template_id bigint, p_name text, p_party_id bigint default null) returns bigint language plpgsql as $$
declare v_new bigint; t record; v_map jsonb := '{}'; v_id bigint;
begin
  perform core.require_row('project.project', p_template_id, 'read');
  perform core.require('project', 'write');
  insert into project.project (company_id, name, description, party_id, owner_id, visibility, allows_timesheets, billing, allocated_hours, task_label, color)
  select company_id, p_name, description, coalesce(p_party_id, party_id), owner_id, visibility, allows_timesheets, billing, allocated_hours, task_label, color
    from project.project where id = p_template_id returning id into v_new;
  if v_new is null then perform core.fail('not_found', 'template project not found'); end if;
  insert into core.stage (scope, scope_id, name, sequence, is_closed, folded)
  select scope, v_new, name, sequence, is_closed, folded from core.stage where scope = 'project.task' and scope_id = p_template_id;
  for t in select * from project.task where project_id = p_template_id and active order by parent_id nulls first, sequence, id loop
    insert into project.task (project_id, name, description, priority, sequence, parent_id, owner_id, allocated_hours, stage_id)
    values (v_new, t.name, t.description, t.priority, t.sequence, (v_map ->> t.parent_id::text)::bigint, t.owner_id, t.allocated_hours,
            (select n.id from core.stage o join core.stage n on n.scope = 'project.task' and n.scope_id = v_new and n.name = o.name where o.id = t.stage_id limit 1))
    returning id into v_id;
    v_map := v_map || jsonb_build_object(t.id::text, v_id);
  end loop;
  insert into project.task_dependency
  select (v_map ->> d.task_id::text)::bigint, (v_map ->> d.depends_on_id::text)::bigint
    from project.task_dependency d where v_map ? d.task_id::text and v_map ? d.depends_on_id::text;
  return v_new;
end $$;
comment on function project.project_copy(bigint, text, bigint) is '@action Create a project from a template (or any project): copies stages, tasks, sub-tasks and dependencies. Returns the new project id.';

-- services sold create their project / task when the order is confirmed
create function project.on_sale_confirmed(p_order_id bigint, p_payload jsonb) returns void language plpgsql as $$
declare o sales.sales_order; l record; v_project bigint; v_task bigint;
begin
  select * into o from sales.sales_order where id = p_order_id;
  for l in select sl.*, p.service_creates, p.name as product_name, p.invoicing_basis
             from sales.sales_order_line sl join catalog.variant v on v.id = sl.variant_id join catalog.product p on p.id = v.product_id
            where sl.order_id = o.id and sl.kind = 'product' and p.kind = 'service'
              and p.service_creates in ('task','project','task_in_new_project') order by sl.sequence, sl.id loop
    if l.service_creates in ('project','task_in_new_project') or v_project is null then
      select id into v_project from project.project where sales_order_id = o.id order by id limit 1;
      if v_project is null or l.service_creates = 'project' then
        insert into project.project (company_id, name, party_id, owner_id, sales_order_id, sales_order_line_id, billing, allocated_hours)
        values (o.company_id, o.name || ' - ' || l.product_name, core.account_holder(o.party_id), o.owner_id, o.id, l.id,
                case when l.invoicing_basis = 'delivery' then 'timesheets' else 'fixed_price' end, l.quantity)
        returning id into v_project;
      end if;
    end if;
    if l.service_creates in ('task','task_in_new_project') then
      insert into project.task (project_id, name, party_id, sales_order_line_id, allocated_hours, description)
      values (v_project, o.name || ': ' || split_part(l.name, E'\n', 1), o.party_id, l.id, l.quantity, l.name);
    end if;
  end loop;
end $$;
insert into core.hook (topic, handler) values ('sales.sales_order.confirmed', 'project.on_sale_confirmed');

create view project.task_analysis with (security_invoker = true) as
  select t.id, t.company_id, t.project_id, p.name as project, t.stage_id, s.name as stage, t.state, t.priority, t.owner_id, t.party_id, t.milestone_id,
         t.created_at, t.assigned_at, t.closed_at, t.deadline_at, t.allocated_hours, t.effective_hours,
         t.allocated_hours - t.effective_hours as remaining_hours,
         case when t.allocated_hours > 0 then round(t.effective_hours / t.allocated_hours * 100, 1) end as progress_percent,
         extract(epoch from t.assigned_at - t.created_at) / 86400.0 as days_to_assign,
         extract(epoch from t.closed_at - t.created_at) / 86400.0 as days_to_close,
         (t.deadline_at < now() and t.state not in ('done','cancelled')) as is_overdue,
         (select avg(r.score) from comms.rating r where r.entity = 'project.task' and r.entity_id = t.id and r.answered_at is not null) as rating
    from project.task t left join project.project p on p.id = t.project_id left join core.stage s on s.id = t.stage_id
   where t.active;
comment on view project.task_analysis is 'Tasks with progress, lead times, overdue flag and customer rating.';

create view project.profitability with (security_invoker = true) as
  select p.id as project_id, p.name, p.company_id, p.party_id,
         coalesce((select sum(quantity) from accounting.analytic_entry a where a.project_id = p.id and a.category = 'timesheet'), 0) as hours_logged,
         coalesce((select sum(amount) filter (where amount < 0) from accounting.analytic_entry a where a.account_id = p.analytic_account_id), 0) as costs,
         coalesce((select sum(amount) filter (where amount > 0) from accounting.analytic_entry a where a.account_id = p.analytic_account_id), 0) as revenues,
         coalesce((select sum(amount) from accounting.analytic_entry a where a.account_id = p.analytic_account_id), 0) as margin
    from project.project p;
comment on view project.profitability is 'Revenue, cost and margin per project from its analytic account.';
