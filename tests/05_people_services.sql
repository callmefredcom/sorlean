\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare cal bigint; emp bigint; mgr bigint; lt bigint; lv bigint; ex bigint; je bigint; so bigint; proj bigint; v_task bigint; t2 bigint; ts bigint; inv bigint; app bigint; att bigint; u2 bigint; p2 bigint;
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
    insert into hr.leave (employee_id, leave_type_id, period) values (emp, lt, '[2026-12-14 00:00+00,2026-12-17 00:00+00)');
    raise exception 'leave without allocation accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  leave refused without allocation'; end;
  insert into hr.leave_allocation (employee_id, leave_type_id, days) values (emp, lt, 20);
  insert into hr.leave (employee_id, leave_type_id, period) values (emp, lt, '[2026-12-14 00:00+00,2026-12-17 00:00+00)') returning id into lv;
  perform pg_temp.eq((select days from hr.leave where id = lv), 3.00, 'leave days from schedule');
  perform pg_temp.eq(hr.leave_approve(lv), 'approved', 'leave approved');
  perform pg_temp.eq((select remaining from hr.leave_balance where employee_id = emp and leave_type_id = lt), 17.00, 'leave balance');
  perform pg_temp.eq(core.work_hours(cal, '2026-12-14 00:00+00', '2026-12-21 00:00+00', (select resource_id from hr.employee where id = emp)), 16::numeric, 'approved leave removes working hours');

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
