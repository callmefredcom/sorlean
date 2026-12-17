\set ON_ERROR_STOP 1
-- The plant floor (sql/30_plant_floor.sql): plants, lines and stations; shifts in local time; downtime that pauses the
-- operators and raises a maintenance request through a workflow; output and scrap; OEE from all of it.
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

do $$
declare v_plant bigint; v_line bigint; wc bigint; wc2 bigint; v_shift bigint; v_night bigint; v_eq bigint; v_scrap bigint;
        g bigint; w bigint; bolt bigint; stock bigint; b bigint; mo bigint; wo bigint; d bigint; r jsonb; wf bigint; run bigint; mr bigint; t0 timestamptz;
begin
  -- where: a plant in Brussels time, a line, two stations on it (one at a time), equipment at the first
  insert into mfg.plant (name, code, timezone) values ('Antwerp plant', 'ANT', 'Europe/Brussels') returning id into v_plant;
  insert into mfg.production_line (plant_id, name, code) values (v_plant, 'Booth line', 'L1') returning id into v_line;
  insert into mfg.work_center (name, cost_per_hour, line_id, sequence) values ('Frame station', 60, v_line, 10) returning id into wc;
  insert into mfg.work_center (name, cost_per_hour, plant_id) values ('Workshop', 40, v_plant) returning id into wc2;
  perform pg_temp.eq((select plant_id from mfg.work_center where id = wc), v_plant, 'a station on a line stands in the line''s plant');
  perform pg_temp.eq((select plant_id from mfg.work_center where id = wc2), v_plant, 'a stand-alone station names its plant');
  insert into mfg.equipment (company_id, name, work_center_id) values (1, 'Press 1', wc) returning id into v_eq;

  -- when: a day shift and an overnight shift, read in the plant's local time
  insert into mfg.shift (plant_id, name, code, start_time, end_time) values (v_plant, 'Morning', 'M', '06:00', '14:00') returning id into v_shift;
  insert into mfg.shift (plant_id, name, code, start_time, end_time, weekdays) values (v_plant, 'Night', 'N', '22:00', '06:00', '{1,2,3,4}') returning id into v_night;
  perform pg_temp.eq(mfg.shift_at('2026-06-10 07:30+02'::timestamptz, v_plant), v_shift, 'a Wednesday 07:30 in Brussels is the morning shift');
  perform pg_temp.eq(mfg.shift_at('2026-06-10 23:00+02'::timestamptz, v_plant), v_night, 'Wednesday 23:00 is the night shift');
  perform pg_temp.eq(mfg.shift_at('2026-06-11 03:00+02'::timestamptz, v_plant), v_night, 'Thursday 03:00 still is: the night shift crosses midnight');
  perform pg_temp.eq(mfg.shift_at('2026-06-13 03:00+02'::timestamptz, v_plant), null::bigint, 'Saturday 03:00 is not: Friday has no night shift');
  perform pg_temp.eq(mfg.shift_at('2026-06-10 16:00+02'::timestamptz, v_plant), null::bigint, 'and 16:00 is between shifts');

  -- an operation running at the station
  select stock_location_id into stock from inventory.warehouse where code = 'WH';
  select id into w from catalog.variant where product_id = 1; select id into bolt from catalog.variant where product_id = 3; select id into g from catalog.variant where product_id = 4;
  perform inventory.adjust(w, stock, 40); perform inventory.adjust(bolt, stock, 500);
  insert into mfg.bom (product_id, quantity, unit_id) values (4, 1, 1) returning id into b;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id) values (b, w, 2, 1);
  insert into mfg.bom_operation (bom_id, name, work_center_id, duration_minutes) values (b, 'Press frame', wc, 60);
  insert into mfg.production_order (variant_id, quantity, bom_id) values (g, 10, b) returning id into mo;
  perform mfg.production_confirm(mo);
  select id into wo from mfg.work_order where production_id = mo;
  perform mfg.work_order_start(wo);
  perform pg_temp.eq((select count(*) from mfg.time_log where work_order_id = wo and ended_at is null), 1::bigint, 'the operator''s time log is open');

  -- why it stops: reasons, then a breakdown
  insert into mfg.downtime_reason (code, name, category) values ('BRK', 'Breakdown', 'breakdown'), ('CHG', 'Changeover', 'changeover');
  insert into mfg.downtime_reason (code, name, category, planned) values ('PM', 'Planned maintenance', 'planned', true);
  perform pg_temp.denied(format('select mfg.downtime_start(%s, ''NOPE'')', wc), 'unknown_reason', 'a downtime needs one of the company''s reasons');
  -- a workflow that answers breakdowns: raise the maintenance request, have a technician repair, wait for the station
  insert into core.workflow (entity, name, trigger_topic, trigger_sql, manual_start)
  values ('mfg.time_log', 'Breakdown response', 'mfg.downtime.started',
          $w$exists (select 1 from mfg.downtime_reason d where d.id = r.reason_id and d.category = 'breakdown')$w$, false) returning id into wf;
  insert into core.workflow_step (workflow_id, sequence, label, mode, action, action_args) values (wf, 10, 'Raise the maintenance request', 'automated', 'mfg.maintenance_request_from_downtime', '{"p_time_log_id": "$record_id"}');
  insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, due_days) values (wf, 20, 'Diagnose and repair', 'manual', 'role', (select id from core.role where code = 'mfg_user'), 1);
  insert into core.workflow_step (workflow_id, sequence, label, mode, condition_sql, wait_topic) values (wf, 30, 'Station back up', 'wait', 'r.ended_at is not null', 'mfg.downtime.ended');

  d := mfg.downtime_start(wc, 'BRK', 'Press hydraulics lost pressure', v_eq);
  perform pg_temp.eq((select loss_type from mfg.time_log where id = d), 'availability', 'a breakdown is unplanned downtime');
  perform pg_temp.eq((select count(*) from mfg.time_log where work_order_id = wo and ended_at is null), 0::bigint, 'the operator''s log closed when the station went down');
  perform pg_temp.eq((select state from mfg.work_order where id = wo), 'in_progress', 'but the work order stays in progress');
  perform pg_temp.eq(mfg.downtime_start(wc, 'CHG'), d, 'reporting a stop while down returns the same downtime');
  perform pg_temp.eq((select state from mfg.floor_status where work_center_id = wc), 'down', 'the floor shows the station down');
  perform pg_temp.eq((select downtime_reason from mfg.floor_status where work_center_id = wc), 'BRK', 'with its reason');
  select id into run from core.workflow_run where workflow_id = wf and entity_id = d;
  perform pg_temp.eq(run is not null, true, 'the breakdown started the response workflow');
  select id into mr from mfg.maintenance_request where downtime_log_id = d;
  perform pg_temp.eq(mr is not null, true, 'which raised a maintenance request at once');
  perform pg_temp.eq((select equipment_id from mfg.maintenance_request where id = mr), v_eq, 'for the equipment that failed');
  perform pg_temp.eq(mfg.maintenance_request_from_downtime(d), mr, 'raising it again returns the same request');
  perform pg_temp.eq((select status from core.workflow_step_run where run_id = run and sequence = 20), 'active', 'and the technician has the task');

  -- the station runs again: downtime ends, the workflow waits no more, the operator resumes
  perform mfg.downtime_end(wc, 'Seal replaced');
  perform pg_temp.eq((select state from mfg.floor_status where work_center_id = wc), 'idle', 'the floor shows the station idle');
  perform pg_temp.eq(mfg.downtime_end(wc), 0, 'ending a stop twice changes nothing');
  perform core.workflow_step_complete((select id from core.workflow_step_run where run_id = run and sequence = 20));
  perform pg_temp.eq((select status from core.workflow_run where id = run), 'done', 'repaired and back up: the run is done');
  perform mfg.work_order_start(wo);
  perform pg_temp.eq((select state from mfg.floor_status where work_center_id = wc), 'running', 'the floor shows it running');

  -- what it made: output and scrap
  select id into v_scrap from core.lookup where scope = 'inventory.scrap_reason' limit 1;
  if v_scrap is null then insert into core.lookup (scope, code, name) values ('inventory.scrap_reason', 'damaged', 'Damaged') returning id into v_scrap; end if;
  perform pg_temp.denied(format('select mfg.work_order_output(%s, 0, 2)', wo), 'scrap_reason_required', 'scrap needs a reason');
  r := mfg.work_order_output(wo, 8, 2, v_scrap, 'two frames bent');
  perform pg_temp.eq((select produced_qty || '/' || scrap_qty from mfg.work_order where id = wo), '8/2', 'the work order sums the reported output');
  perform pg_temp.eq((select count(*) from mfg.output_log where work_order_id = wo), 1::bigint, 'as one output log');

  -- the numbers: a controlled day for a fresh station
  t0 := date_trunc('day', now()) + interval '8 hours';
  insert into mfg.time_log (work_center_id, started_at, ended_at, loss_type) values (wc2, t0, t0 + interval '6 hours', 'productive');
  insert into mfg.time_log (work_center_id, started_at, ended_at, loss_type) values (wc2, t0 + interval '6 hours', t0 + interval '8 hours', 'availability');
  insert into mfg.time_log (work_order_id, work_center_id, started_at, ended_at, loss_type) values (null, wc2, t0 + interval '8 hours', t0 + interval '9 hours', 'planned');
  r := mfg.oee(wc2, t0, t0 + interval '10 hours');
  perform pg_temp.eq((r ->> 'availability')::numeric, 75.0, 'availability: 6 h run of 8 h planned (the planned hour does not count)');
  perform pg_temp.eq((r ->> 'performance')::numeric, null::numeric, 'no output reported: no performance figure');
  perform pg_temp.eq((r ->> 'oee')::numeric, 75.0, 'so OEE is the availability alone');
  perform pg_temp.eq((select count(*) from mfg.oee_daily where work_center_id = wc2 and day = (t0 at time zone 'Europe/Brussels')::date), 1::bigint, 'and the day appears in the daily view');
end $$;

-- the floor view is visible to who may read manufacturing, and scoped to one's companies
select set_config('app.user_id','501',false), set_config('app.company_ids','1',false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from mfg.floor_status), 0::bigint, 'a salesperson (no manufacturing read access) sees no station');
reset role;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
