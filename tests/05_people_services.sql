\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare v_mon timestamptz := (date_trunc('week', make_date(extract(year from current_date)::int, 6, 15))::date || ' 00:00+00')::timestamptz;   -- a Monday of this year: the leave balance counts the current year
  cal bigint; emp bigint; mgr bigint; lt bigint; lv bigint; ex bigint; je bigint; so bigint; proj bigint; v_task bigint; t2 bigint; ts bigint; inv bigint; app bigint; att bigint; u2 bigint; p2 bigint;
begin
  insert into core.work_calendar (name, tz) values ('40h', 'UTC') returning id into cal;
  insert into core.work_calendar_slot (calendar_id, weekday, from_time, to_time) select cal, d, t.f, t.t from generate_series(1,5) d, (values ('08:00'::time,'12:00'::time),('13:00','17:00')) t(f,t);
  perform pg_temp.eq(core.work_hours(cal, '2026-12-07 00:00+00', '2026-12-14 00:00+00'), 40::numeric, 'work calendar: 40h week');
  insert into core.party (name, kind) values ('Ada Employee','person') returning id into p2;
  insert into core.app_user (login, party_id, company_id) values ('ada', p2, 1) returning id into u2;
  insert into hr.employee (name, calendar_id, hourly_cost) values ('Max Manager', cal, 80) returning id into mgr;
  insert into hr.employee (name, user_id, calendar_id, manager_id, hourly_cost) values ('Ada Employee', u2, cal, mgr, 50) returning id into emp;
  perform pg_temp.eq((select party_id from hr.employee where id = emp), p2, 'employee reuses the user''s party');

  -- time off: Mon-Wed = 3 days, needs allocation
  insert into hr.leave_type (name) values ('Paid time off') returning id into lt;
  begin
    insert into hr.leave (employee_id, leave_type_id, period) values (emp, lt, tstzrange(v_mon, v_mon + interval '3 days'));
    raise exception 'leave without allocation accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  leave refused without allocation'; end;
  insert into hr.leave_allocation (employee_id, leave_type_id, days) values (emp, lt, 20);
  insert into hr.leave (employee_id, leave_type_id, period) values (emp, lt, tstzrange(v_mon, v_mon + interval '3 days')) returning id into lv;
  perform pg_temp.eq((select days from hr.leave where id = lv), 3.00, 'leave days from schedule');
  perform pg_temp.eq(hr.leave_approve(lv), 'approved', 'leave approved');
  perform pg_temp.eq((select remaining from hr.leave_balance where employee_id = emp and leave_type_id = lt), 17.00, 'leave balance');
  perform pg_temp.eq(core.work_hours(cal, v_mon, v_mon + interval '7 days', (select resource_id from hr.employee where id = emp)), 16::numeric, 'approved leave removes working hours');

  -- attendance
  att := hr.attendance_toggle(emp);
  perform pg_temp.eq(hr.attendance_toggle(emp), att, 'second toggle checks out the same attendance');
  perform pg_temp.eq((select checked_out_at is not null from hr.attendance where id = att), true, 'checked out');

  -- expense: 121 incl. 21% VAT, reimbursed
  insert into hr.expense (employee_id, name, total, currency_id, tax_ids) values (emp, 'Train ticket', 121, 1, '{2}') returning id into ex;
  perform hr.expense_submit(ex); perform hr.expense_approve(ex);
  je := hr.expense_post(ex);
  perform pg_temp.eq((select net_total||'/'||gross_total from accounting.journal_entry where id = je), '100.00/121.00', 'expense bill splits tax');
  perform accounting.register_payment(array[je], 3);
  perform pg_temp.eq((select state from hr.expense where id = ex), 'paid', 'expense marked paid by hook');

  -- recruitment
  insert into hr.job (name, is_recruiting, openings) values ('Developer', true, 1);
  insert into hr.applicant (name, email, job_id, salary_proposed) values ('Grace Hopper', 'grace@test.example', (select id from hr.job where name='Developer'), 5000) returning id into app;
  je := hr.applicant_hire(app);
  perform pg_temp.eq((select name from hr.employee where id = je), 'Grace Hopper', 'applicant hired -> employee');

  -- service sold on timesheets -> project + task -> timesheet -> invoice
  update catalog.product set service_creates = 'task_in_new_project', invoicing_basis = 'delivery' where id = 2;
  insert into sales.sales_order (party_id) values (10) returning id into so;
  insert into sales.sales_order_line (order_id, variant_id, quantity) values (so, (select id from catalog.variant where product_id = 2), 10);
  perform sales.order_confirm(so);
  select id into proj from project.project where sales_order_id = so;
  select id into v_task from project.task where project_id = proj;
  perform pg_temp.eq(v_task is not null, true, 'confirming a service order creates project and task');
  perform pg_temp.eq((select invoicing_status from sales.sales_order where id = so), 'nothing', 'nothing to invoice before work is done');
  ts := project.log_time(v_task, 6, 'Workshop', current_date, emp);
  perform pg_temp.eq((select effective_hours from project.task where id = v_task), 6::numeric, 'task hours');
  perform pg_temp.eq((select cost from project.timesheet where id = ts), 300.00, 'timesheet cost');
  perform pg_temp.eq((select delivered_qty from sales.sales_order_line where order_id = so), 6::numeric, 'timesheets deliver the service line');
  inv := sales.order_create_invoice(so, null, true);
  perform pg_temp.eq((select net_total from accounting.journal_entry where id = inv), 900.00, 'invoice 6h x 150');
  -- dependencies
  insert into project.task (project_id, name) values (proj, 'Follow-up') returning id into t2;
  insert into project.task_dependency values (t2, v_task);
  update project.task set name = name where id = t2;
  perform pg_temp.eq((select state from project.task where id = t2), 'waiting', 'dependent task waits');
  update project.task set state = 'done' where id = v_task;
  perform pg_temp.eq((select state from project.task where id = t2), 'in_progress', 'dependent task released');
end $$;

-- ---------------------------------------------------------------------
-- As API users: approvals belong to the manager, the designated approver or HR, never to a colleague or to oneself;
-- what was submitted stays as submitted; entitlements wait for HR; another company's HR records stay out of sight
-- ---------------------------------------------------------------------
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text; v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_detail = pg_exception_detail, v_state = returned_sqlstate; end;
  if coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success') <> p_code then
    raise exception 'ASSERT % : expected %, got %', msg, p_code, coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success');
  end if;
  raise notice 'ok  %', msg;
end $$;
insert into core.party (id, name, kind) overriding system value values (9301, 'Elsewhere Holdings', 'company') on conflict (id) do nothing;
insert into core.company (id, name, party_id, currency_id, country_id) overriding system value values (9301, 'Elsewhere Holdings', 9301, 1, 1) on conflict (id) do nothing;
select set_config('app.company_ids', '1,9301', false) \g /dev/null
select id as cal from core.work_calendar where name = '40h' \gset
insert into core.party (name, kind) values ('Mia Manager', 'person'), ('Sid Staff', 'person'), ('Pat Peer', 'person'), ('Hugo Officer', 'person');
insert into core.app_user (login, party_id, company_id) select lower(replace(name, ' ', '.')), id, 1 from core.party where name in ('Mia Manager', 'Sid Staff', 'Pat Peer', 'Hugo Officer');
insert into core.user_role select u.id, r.id from core.app_user u join core.role r on r.code = 'employee' or (r.code = 'hr_officer' and u.login = 'hugo.officer')
 where u.login in ('mia.manager', 'sid.staff', 'pat.peer', 'hugo.officer');
select id as u_mgr from core.app_user where login = 'mia.manager' \gset
select id as u_staff from core.app_user where login = 'sid.staff' \gset
select id as u_peer from core.app_user where login = 'pat.peer' \gset
select id as u_hr from core.app_user where login = 'hugo.officer' \gset
insert into hr.employee (name, user_id, calendar_id) values ('Mia Manager', :u_mgr, :cal) returning id as e_mgr \gset
insert into hr.employee (name, user_id, calendar_id, manager_id) values ('Sid Staff', :u_staff, :cal, :e_mgr) returning id as e_staff \gset
insert into hr.employee (name, user_id, calendar_id, manager_id) values ('Pat Peer', :u_peer, :cal, :e_mgr) returning id as e_peer \gset
insert into hr.employee (name, user_id, calendar_id) values ('Hugo Officer', :u_hr, :cal) returning id as e_hr \gset
insert into hr.employee (name, company_id) values ('Elsewhere Employee', 9301) returning id as e_x \gset
insert into hr.leave_type (name) values ('Holidays') returning id as lt \gset
insert into hr.leave_allocation (employee_id, leave_type_id, days) values (:e_staff, :lt, 10) returning id as alloc \gset
insert into hr.leave (employee_id, leave_type_id, period) values (:e_staff, :lt, '[2055-01-11 00:00+00,2055-01-13 00:00+00)') returning id as lv \gset
insert into hr.expense (employee_id, name, total, currency_id) values (:e_staff, 'Client dinner', 80, 1) returning id as x_staff \gset
insert into hr.expense (employee_id, name, total, currency_id) values (:e_hr, 'Training book', 40, 1) returning id as x_hr \gset
insert into hr.expense (employee_id, name, total, currency_id, company_id) values (:e_x, 'Elsewhere taxi', 30, 1, 9301) returning id as x_x \gset
select hr.expense_submit(id) from hr.expense where id in (:x_staff, :x_hr, :x_x) \g /dev/null
insert into hr.attendance (employee_id, checked_in_at, checked_out_at) values (:e_x, '2055-01-04 08:00+00', '2055-01-04 16:00+00');
insert into hr.resume_line (employee_id, name) values (:e_x, 'Elsewhere since 2020');
insert into hr.leave_allocation (employee_id, leave_type_id, days) values (:e_x, :lt, 25);
insert into hr.skill_type (name) values ('Languages (people tests)') returning id as st \gset
insert into hr.skill (type_id, name) values (:st, 'Dutch') returning id as sk \gset
insert into hr.person_skill (employee_id, skill_id, progress) values (:e_x, :sk, 50);
select pg_temp.eq((select count(*) from hr.attendance where employee_id = :e_x and company_id = 9301) + (select count(*) from hr.resume_line where employee_id = :e_x and company_id = 9301)
                  + (select count(*) from hr.leave_allocation where employee_id = :e_x and company_id = 9301) + (select count(*) from hr.person_skill where employee_id = :e_x and company_id = 9301),
                  4::bigint, 'attendances, résumé lines, allocations and skills take their employee''s company');
insert into hr.attendance (employee_id, checked_in_at, checked_out_at, overtime_hours) values (:e_staff, '2055-01-05 08:00+00', '2055-01-05 19:00+00', 3) returning id as att_ot \gset
select set_config('app.company_ids', '1', false) \g /dev/null

-- a colleague
select set_config('app.user_id', :'u_peer', false) \g /dev/null
select core.request_role() as r_emp \gset
set role :"r_emp";
select pg_temp.fails(format('select hr.expense_approve(%s)', :x_staff), '42501', 'a colleague cannot approve an expense');
select pg_temp.fails(format('select hr.expense_approve(%s)', :x_x), 'not_found', 'nor another company''s');
select pg_temp.fails(format('select hr.expense_post(%s)', :x_staff), '42501', 'nor post one');
select pg_temp.fails(format('select hr.leave_approve(%s)', :lv), '42501', 'a colleague cannot approve time off');
select pg_temp.fails(format('select hr.leave_refuse(%s, %L)', :lv, 'no'), '42501', 'nor refuse it');
select pg_temp.fails(format('select hr.leave_refuse(%s, null, true)', :lv), '42501', 'nor cancel it');
select pg_temp.fails(format('select hr.attendance_toggle(%s)', :e_staff), '42501', 'nor clock a colleague in');
select pg_temp.fails(format('select hr.attendance_overtime_approve(%s)', :att_ot), '42501', 'nor approve a colleague''s overtime');
reset role;

-- the HR officer
select set_config('app.user_id', :'u_hr', false) \g /dev/null
select core.request_role() as r_hr \gset
set role :"r_hr";
select pg_temp.fails(format('select hr.expense_approve(%s)', :x_hr), 'expense_self_approval', 'an HR officer cannot approve their own expense');
select pg_temp.eq((select count(*) from hr.attendance where employee_id = :e_x) + (select count(*) from hr.resume_line where employee_id = :e_x)
                  + (select count(*) from hr.leave_allocation where employee_id = :e_x) + (select count(*) from hr.person_skill where employee_id = :e_x), 0::bigint,
                  'another company''s attendances, résumés, allocations and skills are out of sight');
reset role;

-- the manager
select set_config('app.user_id', :'u_mgr', false) \g /dev/null
set role :"r_emp";
select hr.expense_approve(:x_staff) \g /dev/null
select pg_temp.eq(hr.leave_approve(:lv), 'approved', 'the manager approves the time off');
select pg_temp.eq(hr.attendance_overtime_approve(:att_ot), 'approved', 'and the overtime');
reset role;
select pg_temp.eq((select state || ' by ' || approved_by from hr.expense where id = :x_staff), 'approved by ' || :u_mgr, 'and the expense');

-- the employee
select set_config('app.user_id', :'u_staff', false) \g /dev/null
set role :"r_emp";
select pg_temp.fails(format('update hr.expense set total = 999 where id = %s', :x_staff), 'expense_submitted', 'an approved expense''s amount stays as approved');
select pg_temp.fails(format('update hr.expense set employee_id = %s where id = %s', :e_peer, :x_staff), 'expense_submitted', 'and so does whose it is');
select pg_temp.fails(format('update hr.expense set approved_by = %s where id = %s', :u_staff, :x_staff), 'action_only', 'nor is who approved it a field one sets');
select pg_temp.fails(format('update hr.attendance set overtime_status = %L where id = %s', 'refused', :att_ot), 'overtime_decision', 'nor is overtime decided by its employee');
select pg_temp.fails(format('insert into hr.attendance (employee_id, checked_in_at, checked_out_at, overtime_hours, overtime_status) values (%s, %L, %L, 4, %L)',
                            :e_staff, '2055-01-06 08:00+00', '2055-01-06 20:00+00', 'approved'), 'overtime_decision', 'even on a new attendance');
select remaining as before_request from hr.leave_balance where employee_id = :e_staff and leave_type_id = :lt \gset
insert into hr.leave_allocation (employee_id, leave_type_id, days) values (:e_staff, :lt, 365) returning id as asked \gset
select pg_temp.eq((select state from hr.leave_allocation where id = :asked), 'draft', 'an employee''s own allocation is a request');
select pg_temp.eq((select remaining from hr.leave_balance where employee_id = :e_staff and leave_type_id = :lt), :before_request::numeric, 'which grants nothing yet');
select pg_temp.fails(format('update hr.leave_allocation set state = %L where id = %s', 'approved', :asked), 'action_only', 'an allocation is not approved by writing its state');
select pg_temp.fails(format('select hr.leave_allocation_approve(%s)', :asked), '42501', 'nor by its employee');
select pg_temp.fails(format('update hr.leave_allocation set days = 365 where id = %s', :alloc), 'allocation_decided', 'an approved allocation is not raised by its employee');
update hr.leave_allocation set days = 5 where id = :asked;
reset role;

-- the HR officer decides
select set_config('app.user_id', :'u_hr', false) \g /dev/null
set role :"r_hr";
select pg_temp.eq(hr.leave_allocation_approve(:asked), 'approved', 'an HR officer approves the request');
select pg_temp.eq((select remaining from hr.leave_balance where employee_id = :e_staff and leave_type_id = :lt), :before_request + 5::numeric, 'which then counts');
insert into hr.leave_allocation (employee_id, leave_type_id, days) values (:e_staff, :lt, 2) returning id as granted \gset
select pg_temp.eq((select state from hr.leave_allocation where id = :granted), 'approved', 'an HR officer''s allocation for someone else is approved at once');
insert into hr.leave_allocation (employee_id, leave_type_id, days) values (:e_hr, :lt, 30) returning id as own \gset
select pg_temp.eq((select state from hr.leave_allocation where id = :own), 'draft', 'but one for themself is a request');
select pg_temp.fails(format('select hr.leave_allocation_approve(%s)', :own), 'allocation_self_approval', 'which they cannot approve');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
