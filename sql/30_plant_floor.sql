-- =====================================================================
-- SORlean · 30_plant_floor — the physical shop floor around the
-- manufacturing model of 08_mfg: plants and production lines that work
-- centres sit on, shifts, downtime with reasons, output and scrap per
-- operation, and OEE computed from all of it. A live view of the floor.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Where things are: plant > production line > work centre > equipment
-- ---------------------------------------------------------------------
create table mfg.plant (
  like core._base including all,
  company_id   bigint not null default core.company_id() references core.company,
  name         text not null,
  code         text,
  warehouse_id bigint references inventory.warehouse,
  calendar_id  bigint references core.work_calendar,
  timezone     text not null default 'UTC',
  address      text,
  active       boolean not null default true
);
create unique index plant_code on mfg.plant (company_id, code) where code is not null;
comment on table mfg.plant is 'A production site: the building, its warehouse, its working calendar and local time zone. Production lines, shifts and work centres belong to one. | flags: audited';
comment on column mfg.plant.warehouse_id is 'The warehouse whose stock the plant consumes and produces into.';
comment on column mfg.plant.timezone is 'IANA name (Europe/Brussels): shifts and OEE days are reckoned in the plant''s local time.';
comment on column mfg.plant.company_id is 'Company the plant belongs to (default: the request''s company).';
comment on column mfg.plant.name is 'Name of the site, e.g. Antwerp plant.';
comment on column mfg.plant.code is 'Short code unique within the company, e.g. ANT; NULL = none.';
comment on column mfg.plant.calendar_id is 'Working calendar of the site; NULL = the company''s default.';
comment on column mfg.plant.address is 'Postal address of the site, as free text.';
comment on column mfg.plant.active is 'False = closed or archived, kept for history.';

create table mfg.production_line (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  plant_id    bigint not null references mfg.plant,
  name        text not null,
  code        text,
  sequence    int not null default 10,
  calendar_id bigint references core.work_calendar,
  active      boolean not null default true
);
create index on mfg.production_line (plant_id);
comment on table mfg.production_line is 'A line or cell of a plant: the ordered group of work centres a product flows through. A plant may also hold stand-alone work centres (a workshop) outside any line.';
comment on column mfg.production_line.company_id is 'Company the line belongs to (default: the request''s company); must be the plant''s.';
comment on column mfg.production_line.plant_id is 'Plant the line is in.';
comment on column mfg.production_line.name is 'Name of the line or cell, e.g. Booth line.';
comment on column mfg.production_line.code is 'Short code, e.g. L1; NULL = none.';
comment on column mfg.production_line.sequence is 'Order of the line among the plant''s lines on the floor screen: the lowest comes first.';
comment on column mfg.production_line.calendar_id is 'Working calendar of the line; NULL = the plant''s.';
comment on column mfg.production_line.active is 'False = stopped or archived, kept for history.';

alter table mfg.work_center
  add column plant_id bigint references mfg.plant on delete set null,
  add column line_id  bigint references mfg.production_line on delete set null,
  add column sequence int not null default 10;
create index on mfg.work_center (line_id);
create index on mfg.work_center (plant_id);
comment on column mfg.work_center.plant_id is 'The plant the station stands in. Set from the line when a line is given; a stand-alone station names only its plant.';
comment on column mfg.work_center.line_id is 'The production line the station belongs to, and its position on it (sequence).';
comment on column mfg.work_center.sequence is 'Position of the station on its production line, the lowest first; also the order on the floor screen.';

create function mfg.work_center_place() returns trigger language plpgsql as $$
declare l mfg.production_line;
begin
  if new.line_id is not null then
    select * into l from mfg.production_line where id = new.line_id;
    if l.company_id <> new.company_id then perform core.fail('line_of_other_company', 'the line belongs to another company', null, 'line_id'); end if;
    new.plant_id := l.plant_id;
  elsif new.plant_id is not null and exists (select 1 from mfg.plant p where p.id = new.plant_id and p.company_id <> new.company_id) then
    perform core.fail('plant_of_other_company', 'the plant belongs to another company', null, 'plant_id');
  end if;
  return new;
end $$;
create trigger work_center_place before insert or update of plant_id, line_id on mfg.work_center for each row execute function mfg.work_center_place();

-- ---------------------------------------------------------------------
-- When: shifts
-- ---------------------------------------------------------------------
create table mfg.shift (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  plant_id   bigint references mfg.plant on delete cascade,
  name       text not null,
  code       text,
  start_time time not null,
  end_time   time not null check (end_time <> start_time),
  weekdays   int[] not null default '{1,2,3,4,5}' check (weekdays <@ '{1,2,3,4,5,6,7}'),
  active     boolean not null default true
);
create index on mfg.shift (plant_id);
comment on table mfg.shift is 'A working period of a plant (or of the whole company when plant_id is empty): a name, start and end time in the plant''s time zone, and the ISO weekdays (1 = Monday) it runs on. A shift whose end is before its start crosses midnight. Time logs and OEE are attributed to the shift running when they start.';
comment on column mfg.shift.company_id is 'Company the shift belongs to (default: the request''s company).';
comment on column mfg.shift.plant_id is 'Plant the shift runs in; NULL = company-wide, used where the plant has no shift of its own.';
comment on column mfg.shift.name is 'Name of the shift, e.g. Morning.';
comment on column mfg.shift.code is 'Short code, e.g. M; NULL = none.';
comment on column mfg.shift.start_time is 'Time of day the shift starts, in the plant''s time zone.';
comment on column mfg.shift.end_time is 'Time of day the shift ends, in the plant''s time zone; earlier than start_time = the shift crosses midnight.';
comment on column mfg.shift.weekdays is 'ISO weekdays the shift runs on, 1 = Monday to 7 = Sunday (an overnight shift is attributed to the day it starts).';
comment on column mfg.shift.active is 'False = no longer run; time logs are not attributed to it.';

create function mfg.shift_at(p_at timestamptz default now(), p_plant_id bigint default null, p_company_id bigint default core.company_id())
returns bigint language sql stable as $$
  with local as (
    select p_at at time zone coalesce((select timezone from mfg.plant where id = p_plant_id), 'UTC') as t
  )
  select s.id
    from mfg.shift s, local
   where s.active and s.company_id = p_company_id and (s.plant_id = p_plant_id or s.plant_id is null)
     and case when s.start_time < s.end_time
              then local.t::time >= s.start_time and local.t::time < s.end_time and extract(isodow from local.t)::int = any(s.weekdays)
              -- an overnight shift: from its start on one of its days, or before its end on the following morning
              else (local.t::time >= s.start_time and extract(isodow from local.t)::int = any(s.weekdays))
                or (local.t::time < s.end_time and extract(isodow from local.t - interval '1 day')::int = any(s.weekdays)) end
   order by (s.plant_id is not null) desc, s.start_time
   limit 1
$$;
comment on function mfg.shift_at(timestamptz, bigint, bigint) is '@action The shift running in a plant at a moment (now by default): in that plant''s time zone, the company-wide shifts applying where the plant has none; null outside every shift. Read-only.';

-- ---------------------------------------------------------------------
-- Why a station stops: downtime reasons; what a station makes: output
-- ---------------------------------------------------------------------
create table mfg.downtime_reason (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  category   text not null default 'other' check (category in ('breakdown','setup','changeover','material','no_operator','quality','planned','other')),
  planned    boolean not null default false,
  active     boolean not null default true,
  unique (company_id, code)
);
comment on table mfg.downtime_reason is 'Why a work centre stops. Unplanned reasons (a breakdown, a changeover, waiting for material) count against availability; planned ones (scheduled maintenance, no production scheduled) are taken out of the planned time instead.';
comment on column mfg.downtime_reason.planned is 'Planned downtime is not an availability loss: the station was never expected to run.';
comment on column mfg.downtime_reason.company_id is 'Company whose reason it is (default: the request''s company).';
comment on column mfg.downtime_reason.code is 'Short code passed to mfg.downtime_start, e.g. BRK; unique within the company.';
comment on column mfg.downtime_reason.name is 'Reason as shown on the floor, e.g. Waiting for material.';
comment on column mfg.downtime_reason.category is 'Kind of stop: breakdown = equipment failure; setup = preparing the station; changeover = switching product; material = waiting for components; no_operator = nobody to run it; quality = stopped for a quality problem; planned = scheduled stop; other.';
comment on column mfg.downtime_reason.active is 'False = no longer offered when reporting a stop; past logs keep it.';

alter table mfg.time_log drop constraint time_log_loss_type_check;
alter table mfg.time_log add constraint time_log_loss_type_check check (loss_type in ('productive','performance','quality','availability','planned'));
alter table mfg.time_log
  add column shift_id     bigint references mfg.shift on delete set null,
  add column reason_id    bigint references mfg.downtime_reason on delete set null,
  add column equipment_id bigint references mfg.equipment on delete set null;
alter table mfg.time_log add constraint time_log_ends_after_start check (ended_at is null or ended_at >= started_at);
create index on mfg.time_log (work_center_id, started_at);
create index on mfg.time_log (work_center_id) where ended_at is null;
comment on column mfg.time_log.loss_type is 'productive: the station runs. availability: unplanned downtime (counts against availability). planned: scheduled downtime (outside planned time). performance and quality: lesser losses noted by hand.';
comment on column mfg.time_log.shift_id is 'The shift running when the log started (server set by the downtime and work-order actions).';
comment on column mfg.time_log.reason_id is 'For downtime: the reason, from the company''s list.';
comment on column mfg.time_log.equipment_id is 'For a breakdown: the piece of equipment that failed.';

create table mfg.output_log (
  like core._base including all,
  work_order_id  bigint not null references mfg.work_order on delete cascade,
  work_center_id bigint not null references mfg.work_center,
  user_id        bigint references core.app_user default core.uid(),
  shift_id       bigint references mfg.shift on delete set null,
  at             timestamptz not null default now(),
  good_qty       numeric not null default 0 check (good_qty >= 0),
  scrap_qty      numeric not null default 0 check (scrap_qty >= 0),
  scrap_reason_id bigint references core.lookup on delete set null,
  note           text
);
create index on mfg.output_log (work_center_id, at);
comment on table mfg.output_log is 'What an operation produced, reported from the floor: good units and scrap with its reason, by whom and on which shift. The work order''s produced and scrap quantities are the sums (mfg.work_order_output).';
comment on column mfg.output_log.scrap_reason_id is 'A core.lookup of scope inventory.scrap_reason (the same reasons the warehouse uses).';
comment on column mfg.output_log.work_order_id is 'Operation the output was reported on.';
comment on column mfg.output_log.work_center_id is 'Station that produced it (the work order''s station at the time).';
comment on column mfg.output_log.user_id is 'Operator who reported it (default: the current user).';
comment on column mfg.output_log.shift_id is 'Shift running at the station when it was reported, set by the action; NULL = outside every shift.';
comment on column mfg.output_log.at is 'When the output was reported; OEE counts it in that day and period.';
comment on column mfg.output_log.good_qty is 'Good units reported, in the production order''s unit.';
comment on column mfg.output_log.scrap_qty is 'Units rejected, in the production order''s unit; a scrap reason is required when above zero.';
comment on column mfg.output_log.note is 'Free-text note from the operator, e.g. what went wrong with the scrapped units.';

alter table mfg.work_order add column scrap_qty numeric not null default 0;
comment on column mfg.work_order.scrap_qty is 'Units rejected at this operation, reported through mfg.work_order_output (server computed).';
comment on column mfg.work_order.produced_qty is 'Good units reported at this operation through mfg.work_order_output (server computed).';

alter table mfg.maintenance_request add column downtime_log_id bigint references mfg.time_log on delete set null;
create index on mfg.maintenance_request (downtime_log_id) where downtime_log_id is not null;
comment on column mfg.maintenance_request.downtime_log_id is 'The downtime this request was raised from (mfg.maintenance_request_from_downtime), when a breakdown started it.';

-- ---------------------------------------------------------------------
-- Actions from the floor
-- ---------------------------------------------------------------------
create function mfg.downtime_start(p_work_center_id bigint, p_reason_code text, p_note text default null, p_equipment_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare wc mfg.work_center; r mfg.downtime_reason; v_id bigint;
begin
  perform core.require_row('mfg.work_center', p_work_center_id, 'write');
  select * into wc from mfg.work_center where id = p_work_center_id;
  select * into r from mfg.downtime_reason where company_id = wc.company_id and code = p_reason_code and active;
  if not found then perform core.fail('unknown_reason', format('no downtime reason %s', p_reason_code), 'Reasons are defined per company in mfg.downtime_reason.', 'reason_code'); end if;
  if p_equipment_id is not null and not exists (select 1 from mfg.equipment e where e.id = p_equipment_id and (e.company_id is null or e.company_id = wc.company_id)) then
    perform core.fail('not_found', 'equipment not found', null, 'equipment_id');
  end if;
  -- already down: the same stop, not a second one
  select id into v_id from mfg.time_log where work_center_id = wc.id and ended_at is null and loss_type in ('availability', 'planned') order by started_at limit 1;
  if found then return v_id; end if;
  -- a stopped station makes nothing: the operators' running logs close; their work orders stay in progress until they resume
  update mfg.time_log set ended_at = now() where work_center_id = wc.id and ended_at is null and loss_type = 'productive';
  insert into mfg.time_log (work_center_id, user_id, loss_type, reason, reason_id, equipment_id, shift_id)
  values (wc.id, core.uid(), case when r.planned then 'planned' else 'availability' end, coalesce(p_note, r.name), r.id, p_equipment_id, mfg.shift_at(now(), wc.plant_id, wc.company_id))
  returning id into v_id;
  perform core.emit('mfg.downtime.started', 'mfg.time_log', v_id,
                    jsonb_build_object('work_center_id', wc.id, 'reason', r.code, 'category', r.category, 'planned', r.planned, 'equipment_id', p_equipment_id), wc.company_id);
  return v_id;
end $$;
comment on function mfg.downtime_start(bigint, text, text, bigint) is '@action Report that a work centre has stopped: a breakdown, a changeover, waiting for material, planned maintenance (the reason code decides). Opens a downtime log, closes the operators'' running time logs at that station, emits mfg.downtime.started. Calling it again while the station is down returns the open log. Returns the downtime log''s id.';

create function mfg.downtime_end(p_work_center_id bigint, p_note text default null) returns int language plpgsql set app.action = 'on' as $$
declare t record; n int := 0;
begin
  perform core.require_row('mfg.work_center', p_work_center_id, 'write');
  for t in update mfg.time_log set ended_at = now(), reason = case when p_note is null then reason else reason || ' — ' || p_note end
            where work_center_id = p_work_center_id and ended_at is null and loss_type in ('availability', 'planned')
        returning id, started_at loop
    perform core.emit('mfg.downtime.ended', 'mfg.time_log', t.id,
                      jsonb_build_object('work_center_id', p_work_center_id, 'minutes', round(extract(epoch from now() - t.started_at) / 60)),
                      (select company_id from mfg.work_center where id = p_work_center_id));
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function mfg.downtime_end(bigint, text) is '@action The work centre runs again: closes its open downtime, emits mfg.downtime.ended. Returns the number of logs closed (0 when it was not down). Operators resume with mfg.work_order_start.';

create function mfg.work_order_output(p_work_order_id bigint, p_good_qty numeric, p_scrap_qty numeric default 0, p_scrap_reason_id bigint default null, p_note text default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare wo mfg.work_order; wc mfg.work_center; v_id bigint;
begin
  perform core.require_row('mfg.work_order', p_work_order_id, 'write');
  select * into wo from mfg.work_order where id = p_work_order_id for update;
  if wo.state in ('done', 'cancelled') then perform core.fail('work_order_closed', format('work order is %s', wo.state)); end if;
  if coalesce(p_good_qty, 0) < 0 or coalesce(p_scrap_qty, 0) < 0 or coalesce(p_good_qty, 0) + coalesce(p_scrap_qty, 0) = 0 then
    perform core.fail('quantity_invalid', 'report a good or a scrap quantity', null, 'good_qty');
  end if;
  if p_scrap_qty > 0 and p_scrap_reason_id is null then perform core.fail('scrap_reason_required', 'say why the units were scrapped', null, 'scrap_reason_id'); end if;
  select * into wc from mfg.work_center where id = wo.work_center_id;
  insert into mfg.output_log (work_order_id, work_center_id, shift_id, good_qty, scrap_qty, scrap_reason_id, note)
  values (wo.id, wo.work_center_id, mfg.shift_at(now(), wc.plant_id, wc.company_id), coalesce(p_good_qty, 0), coalesce(p_scrap_qty, 0), p_scrap_reason_id, p_note) returning id into v_id;
  update mfg.work_order set produced_qty = produced_qty + coalesce(p_good_qty, 0), scrap_qty = scrap_qty + coalesce(p_scrap_qty, 0) where id = wo.id;
  perform core.emit('mfg.work_order.output', 'mfg.work_order', wo.id, jsonb_build_object('good_qty', p_good_qty, 'scrap_qty', p_scrap_qty, 'output_log_id', v_id),
                    (select company_id from mfg.production_order where id = wo.production_id));
  return jsonb_build_object('output_log_id', v_id, 'produced_qty', wo.produced_qty + coalesce(p_good_qty, 0), 'scrap_qty', wo.scrap_qty + coalesce(p_scrap_qty, 0));
end $$;
comment on function mfg.work_order_output(bigint, numeric, numeric, bigint, text) is '@action Report output at an operation: good units, and scrap with its reason. Adds to the work order''s produced and scrap quantities, feeds the quality part of OEE. [when state in (ready, in_progress)]';

create function mfg.maintenance_request_from_downtime(p_time_log_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare t mfg.time_log; wc mfg.work_center; r mfg.downtime_reason; v_id bigint; v_stage bigint;
begin
  perform core.require_row('mfg.time_log', p_time_log_id, 'read');
  select * into t from mfg.time_log where id = p_time_log_id;
  if t.loss_type not in ('availability', 'planned') then perform core.fail('not_downtime', 'this time log is not a downtime'); end if;
  select id into v_id from mfg.maintenance_request where downtime_log_id = t.id;
  if found then return v_id; end if;   -- already raised (a workflow retry, a second click)
  select * into wc from mfg.work_center where id = t.work_center_id;
  perform core.require('mfg', 'write');
  select * into r from mfg.downtime_reason where id = t.reason_id;
  select id into v_stage from core.stage where scope = 'mfg.maintenance_request' and not is_closed and active order by sequence limit 1;
  insert into mfg.maintenance_request (company_id, name, equipment_id, work_center_id, kind, stage_id, priority, requested_by, downtime_log_id, description)
  values (wc.company_id, format('%s at %s', coalesce(r.name, 'Breakdown'), wc.name), t.equipment_id, wc.id, 'corrective', v_stage, 2, coalesce(t.user_id, core.uid()), t.id,
          format('Raised from downtime started %s. %s', to_char(t.started_at, 'YYYY-MM-DD HH24:MI'), coalesce(t.reason, '')))
  returning id into v_id;
  return v_id;
end $$;
comment on function mfg.maintenance_request_from_downtime(bigint) is '@action Raise a corrective maintenance request from a downtime log (the breakdown''s equipment and station, top priority, first open stage). Returns the request, the existing one if it was already raised. The breakdown-response workflow calls it as its first step.';

-- ---------------------------------------------------------------------
-- Measuring: OEE and the live floor
-- ---------------------------------------------------------------------
create function mfg.oee(p_work_center_id bigint, p_from timestamptz, p_to timestamptz) returns jsonb language sql stable as $$
  with t as (
    select loss_type, sum(extract(epoch from least(coalesce(ended_at, now()), p_to) - greatest(started_at, p_from)) / 60.0) as minutes
      from mfg.time_log
     where work_center_id = p_work_center_id and started_at < p_to and coalesce(ended_at, now()) > p_from
     group by loss_type),
  m as (
    select coalesce(sum(minutes) filter (where loss_type = 'productive'), 0) as run,
           coalesce(sum(minutes) filter (where loss_type = 'availability'), 0) as down,
           coalesce(sum(minutes) filter (where loss_type = 'planned'), 0) as planned_down
      from t),
  o as (
    -- standard minutes earned: each unit reported is worth its operation's standard time per unit
    select coalesce(sum(l.good_qty), 0) as good, coalesce(sum(l.scrap_qty), 0) as scrap,
           coalesce(sum((l.good_qty + l.scrap_qty) * wo.expected_minutes / nullif(po.quantity, 0)), 0) as standard_minutes
      from mfg.output_log l join mfg.work_order wo on wo.id = l.work_order_id join mfg.production_order po on po.id = wo.production_id
     where l.work_center_id = p_work_center_id and l.at >= p_from and l.at < p_to)
  select jsonb_build_object(
           'run_minutes', round(m.run, 1), 'downtime_minutes', round(m.down, 1), 'planned_downtime_minutes', round(m.planned_down, 1),
           'good_qty', o.good, 'scrap_qty', o.scrap,
           'availability', round(100 * m.run / nullif(m.run + m.down, 0), 1),
           'performance', case when m.run > 0 and o.standard_minutes > 0 then least(100, round(100 * o.standard_minutes / m.run, 1)) end,
           'quality', round(100 * o.good / nullif(o.good + o.scrap, 0), 1),
           'oee', case when m.run + m.down = 0 then null else   -- nothing ran and nothing stopped unplanned: no figure, not zero
                       round(m.run / (m.run + m.down)
                             * coalesce(case when m.run > 0 and o.standard_minutes > 0 then least(1, o.standard_minutes / m.run) end, 1)
                             * coalesce(o.good / nullif(o.good + o.scrap, 0), 1) * 100, 1) end)
    from m, o
$$;
comment on function mfg.oee(bigint, timestamptz, timestamptz) is '@action Overall equipment effectiveness of a work centre over a period: availability = run / (run + unplanned downtime); performance = standard minutes of the units reported / run minutes (capped at 100); quality = good / (good + scrap); oee = the product. A factor with nothing to measure counts as 100. Planned downtime is reported but not held against the station. Read-only.';

create view mfg.oee_daily with (security_invoker = true) as
  with days as (
    select distinct t.work_center_id, (t.started_at at time zone coalesce(p.timezone, 'UTC'))::date as day
      from mfg.time_log t join mfg.work_center w on w.id = t.work_center_id left join mfg.plant p on p.id = w.plant_id
     where t.started_at > now() - interval '90 days')
  select d.work_center_id, w.name as work_center, w.company_id, w.plant_id, w.line_id, d.day,
         (o ->> 'run_minutes')::numeric as run_minutes, (o ->> 'downtime_minutes')::numeric as downtime_minutes,
         (o ->> 'planned_downtime_minutes')::numeric as planned_downtime_minutes,
         (o ->> 'good_qty')::numeric as good_qty, (o ->> 'scrap_qty')::numeric as scrap_qty,
         (o ->> 'availability')::numeric as availability, (o ->> 'performance')::numeric as performance, (o ->> 'quality')::numeric as quality, (o ->> 'oee')::numeric as oee,
         w.oee_target
    from days d
    join mfg.work_center w on w.id = d.work_center_id
    left join mfg.plant p on p.id = w.plant_id
    cross join lateral mfg.oee(d.work_center_id, d.day::timestamp at time zone coalesce(p.timezone, 'UTC'), (d.day + 1)::timestamp at time zone coalesce(p.timezone, 'UTC')) o;
comment on view mfg.oee_daily is 'OEE per work centre and day (plant local time) for the last 90 days, with its three factors and the station''s target.';

create view mfg.floor_status with (security_invoker = true) as
  select w.id as work_center_id, w.name as work_center, w.code, w.company_id, w.plant_id, p.name as plant, w.line_id, l.name as line, w.sequence,
         case when d.id is not null then case when d.loss_type = 'planned' then 'planned_stop' else 'down' end
              when r.n > 0 then 'running' else 'idle' end as state,
         coalesce(d.started_at, r.since) as since,
         d.id as downtime_log_id, dr.code as downtime_reason, dr.category as downtime_category, d.equipment_id, e.name as equipment,
         r.n as operators, r.work_order_id as current_work_order_id, wo.name as current_operation, po.name as current_production,
         s.id as shift_id, s.name as shift,
         (t.o ->> 'oee')::numeric as oee_today, (t.o ->> 'availability')::numeric as availability_today, (t.o ->> 'good_qty')::numeric as good_today, (t.o ->> 'scrap_qty')::numeric as scrap_today,
         w.oee_target
    from mfg.work_center w
    left join mfg.plant p on p.id = w.plant_id
    left join mfg.production_line l on l.id = w.line_id
    left join lateral (select id, started_at, loss_type, reason_id, equipment_id from mfg.time_log where work_center_id = w.id and ended_at is null and loss_type in ('availability', 'planned') order by started_at limit 1) d on true
    left join mfg.downtime_reason dr on dr.id = d.reason_id
    left join mfg.equipment e on e.id = d.equipment_id
    left join lateral (select count(*) as n, min(started_at) as since, min(work_order_id) as work_order_id from mfg.time_log where work_center_id = w.id and ended_at is null and loss_type = 'productive') r on true
    left join mfg.work_order wo on wo.id = r.work_order_id
    left join mfg.production_order po on po.id = wo.production_id
    left join mfg.shift s on s.id = mfg.shift_at(now(), w.plant_id, w.company_id)
    cross join lateral (select mfg.oee(w.id, (now() at time zone coalesce(p.timezone, 'UTC'))::date::timestamp at time zone coalesce(p.timezone, 'UTC'), now()) as o) t
   where w.active;
comment on view mfg.floor_status is 'The floor right now, one row per active work centre: where it stands (plant, line, position), whether it is running, idle, down or in a planned stop and since when, the open downtime and its reason, the operators and operation on it, the shift, and today''s OEE against target.';

-- the 30-day OEE of the workload view now uses the full definition
create or replace view mfg.work_center_load with (security_invoker = true) as
  select w.id as work_center_id, w.name, w.company_id,
         count(wo.id) filter (where wo.state in ('pending','ready')) as open_work_orders,
         coalesce(sum(wo.expected_minutes) filter (where wo.state in ('pending','ready','in_progress')), 0) as open_minutes,
         coalesce(((select mfg.oee(w.id, now() - interval '30 days', now())) ->> 'oee')::numeric, 0)::numeric(6,2) as oee_30d
    from mfg.work_center w left join mfg.work_order wo on wo.work_center_id = w.id
   group by w.id;
comment on view mfg.work_center_load is 'Open workload and 30-day overall equipment effectiveness per work centre (see mfg.oee).';
