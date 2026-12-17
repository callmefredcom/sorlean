# Manufacturing and the plant floor

Manufacturing in SORlean has two layers. **What to make** is the bill of materials, the production order and its work orders, one per routing step. **Where, when and how well it is made** is the plant floor: plants, lines and work centres, shifts, the stops and their reasons, the output and scrap each operation reports, and the OEE computed from all of it. Both live in the `mfg` schema, and every step on the floor is an action: the **Plant floor** screen, a script or a sensor call the same ones.

This page uses the demo's **Antwerp plant**: two lines and six stations, two shifts, a breakdown and a changeover in progress and a planned service. Sign in as **Will De Backer** and open **Plant floor** to see it live.

## The floor, in one picture

:::flow Where things are: each level belongs to the one before it
- state | Plant | A site with its warehouse, calendar and time zone (`mfg.plant`)
- state | Production line | An ordered group of stations a product flows through (`mfg.production_line`)
- state | Work centre | A station with capacity, cost and an OEE target (`mfg.work_center`)
- state | Equipment | The machines installed at the station, each with its maintenance history (`mfg.equipment`)
:::

| Table | What it holds |
|---|---|
| `mfg.plant` | The site: name, code, the warehouse it consumes from and produces into, a working calendar, a time zone and an address |
| `mfg.production_line` | A line or cell of a plant, with its position among the plant's lines |
| `mfg.work_center` | A station. `plant_id` and `line_id` say where it stands, `sequence` its position on the line. A station outside any line names only its plant (a workshop) |
| `mfg.shift` | A working period of a plant: start and end time in local time and the weekdays it runs; a shift ending before it starts crosses midnight |
| `mfg.downtime_reason` | Why stations stop: a code, a name, a category and whether the stop is planned |
| `mfg.time_log` | Every minute at a station: an operator's productive time on a work order, or downtime with its reason, equipment and shift |
| `mfg.output_log` | What an operation produced, as reported from the floor: good units and scrap with its reason, by whom, on which shift |

A station's `line_id` sets its `plant_id` (the database keeps them consistent); giving it a line of another company is refused.

## From a production order to output

:::flow The life of one operation, as the floor sees it
- person | Confirm the order | `mfg.production_confirm` reserves the components and creates one work order per routing step
- action | Start the operation | `mfg.work_order_start`: opens the operator's time log at the station; the order goes in progress
- action | Report output | `mfg.work_order_output`: good units, and scrap with its reason, as many times as needed
- action | Finish the operation | `mfg.work_order_stop` with `p_finish`: the next operation becomes ready
- auto | Receive the product | `mfg.production_done` consumes the components and receives the finished goods at actual cost
:::

Reporting output is what the quality part of OEE is made of, so operators report at the station, not at the end of the day:

```bash
# $KEY holds the operator's key; 8 good frames and 2 scrapped (reason: a core.lookup of scope inventory.scrap_reason)
curl -s -X POST https://erp.example.com/mfg/actions/work_order_output \
  -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"work_order_id": 512, "good_qty": 8, "scrap_qty": 2, "scrap_reason_id": 7, "note": "two frames bent"}'
```

The answer carries the work order's running totals (`produced_qty`, `scrap_qty`). Scrap needs a reason (`scrap_reason_required` otherwise), and nothing can be reported on a finished or cancelled operation.

## When a station stops

:::flow A stop, from the first report to the station running again
- person | Report the stop | An operator, a supervisor or a sensor calls `mfg.downtime_start` with the reason code
- auto | The station is down | The operators' running logs close; their work orders stay in progress; a downtime log opens with the shift
- event | `mfg.downtime.started` | Carries the reason, its category and the equipment; workflows and webhooks react to it
- person | Fix the cause | A changeover, a delivery, a repair
- action | Report it running | `mfg.downtime_end` closes the downtime and emits `mfg.downtime.ended`
- action | Resume | Operators call `mfg.work_order_start` again: a new productive log opens
:::

Reasons are the company's own list. The **category** says what kind of stop it is; **planned** says whether the station was expected to run at all, which is what OEE needs to know:

| Code | Name | Category | Planned | Counts against availability |
|---|---|---|---|---|
| `BRK` | Breakdown | `breakdown` | no | yes |
| `CHG` | Changeover | `changeover` | no | yes |
| `MAT` | Waiting for material | `material` | no | yes |
| `NOP` | No operator | `no_operator` | no | yes |
| `PM` | Planned maintenance | `planned` | yes | no: taken out of the planned time |

```sql
-- the demo's list, for your own company
insert into mfg.downtime_reason (code, name, category, planned) values
  ('BRK', 'Breakdown', 'breakdown', false), ('CHG', 'Changeover', 'changeover', false),
  ('MAT', 'Waiting for material', 'material', false), ('PM', 'Planned maintenance', 'planned', true);
```

```bash
# the packing station stops: the label printer (equipment 31) has failed
curl -s -X POST https://erp.example.com/mfg/actions/downtime_start -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"work_center_id": 2, "reason_code": "BRK", "note": "Label printer jams every second label", "equipment_id": 31}'
# ... and runs again
curl -s -X POST https://erp.example.com/mfg/actions/downtime_end -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"work_center_id": 2, "note": "Print head cleaned"}'
```

Reporting a stop while the station is already down returns the open downtime instead of opening a second one, so a sensor may call `downtime_start` as often as it likes. Ending a stop twice changes nothing and returns 0.

## The breakdown-response workflow

A stop is an event, so a [workflow](/docs/workflows) can answer it. The demo ships one, started by every downtime whose reason is a breakdown:

:::flow Breakdown response (the demo's `core.workflow`): three steps, no code
- event | A breakdown starts | Trigger: `mfg.downtime.started` on `mfg.time_log`, when the reason's category is `breakdown`
- auto | Raise the maintenance request | Automated step: `mfg.maintenance_request_from_downtime` creates a corrective request for the equipment that failed, top priority, first open stage
- person | Diagnose and repair | A manual task for the **Manufacturing user** role, due in one working day, escalated when late; the task shows the station, the reason and the equipment
- state | Station back up | A wait step: done when the downtime log has an `ended_at`, woken by `mfg.downtime.ended`
:::

Open **Workflows → Breakdown response** in the demo to see it, and **My work** as Will for the repair task. To define it yourself (an administrator of the `mfg` domain), the three steps are rows of `core.workflow_step`:

| Sequence | Label | Mode | Who or what | Details |
|---|---|---|---|---|
| 10 | Raise the maintenance request | `automated` | `mfg.maintenance_request_from_downtime` | `action_args`: `{"p_time_log_id": "$record_id"}` |
| 20 | Diagnose and repair | `manual` | role `mfg_user` | `due_days` 1, `escalate` true, `show_fields` `{work_center_id, reason, equipment_id, started_at}` |
| 30 | Station back up | `wait` | the database | `condition_sql` `r.ended_at is not null`, `wait_topic` `mfg.downtime.ended` |

The trigger condition is the only part written in SQL (`exists (select 1 from mfg.downtime_reason d where d.id = r.reason_id and d.category = 'breakdown')`), which core administrators may use. Without it, point the structured filter at the reason itself: `{"reason_id": {"eq": 12}}`.

`mfg.maintenance_request_from_downtime` is safe to call twice: it returns the request already raised from that downtime, so a retried workflow step never opens a second one.

## Shifts

A shift belongs to a plant (or to the whole company when `plant_id` is empty) and is read in the plant's time zone. The actions stamp the shift running at that moment on every time log and output log, so OEE and output can be read per shift.

```sql
insert into mfg.shift (plant_id, name, code, start_time, end_time) values
  (1, 'Morning', 'M', '06:00', '14:00'), (1, 'Afternoon', 'A', '14:00', '22:00');
insert into mfg.shift (plant_id, name, code, start_time, end_time, weekdays) values
  (1, 'Night', 'N', '22:00', '06:00', '{1,2,3,4}');   -- Monday to Thursday nights: ends on the following morning
select mfg.shift_at(now(), 1);                        -- the shift running now in plant 1, or null between shifts
```

A shift whose end is before its start crosses midnight: Thursday 03:00 belongs to Wednesday's night shift.

## Measuring: OEE

Overall equipment effectiveness is computed from the logs, never typed in:

| Factor | Definition | From |
|---|---|---|
| **Availability** | run time ÷ (run time + unplanned downtime) | productive and `availability` time logs; `planned` stops are left out of the planned time |
| **Performance** | standard minutes earned ÷ run time, capped at 100% | each unit reported is worth its operation's standard time per unit (`expected_minutes` ÷ the order quantity) |
| **Quality** | good ÷ (good + scrap) | the output logs |
| **OEE** | availability × performance × quality | a factor with nothing to measure counts as 100% |

A worked day at the assembly line: 360 minutes running, 90 minutes waiting for material, 60 minutes of planned maintenance. Availability = 360 ÷ (360 + 90) = **80%**. The operators reported 200 units of an operation worth 1.62 standard minutes each: 324 standard minutes ÷ 360 = **90%**. 190 were good, 10 scrapped: **95%**. OEE = 0.80 × 0.90 × 0.95 = **68.4%**, against the station's target of 85%.

Three ways to read it:

- **`mfg.oee(work_center_id, from, to)`** for any period. `POST /mfg/actions/oee {"work_center_id": 1, "from": "2026-12-01", "to": "2026-12-08"}` returns the minutes, the counts, the three factors and the OEE.
- **`mfg.oee_daily`**, a view: one row per station and day (plant local time) for the last 90 days, with the target. `GET /mfg/oee_daily?filter={"work_center_id":{"eq":1}}&order=-day`.
- **`mfg.work_center_load`** keeps its `oee_30d` column, now from the same definition.

## The floor right now

`mfg.floor_status` is one row per active station, built live from the open logs:

| Column | Meaning |
|---|---|
| `state` | `running` (an operator's productive log is open), `down` (unplanned downtime open), `planned_stop`, or `idle` |
| `since` | When that state began |
| `downtime_reason`, `downtime_category`, `equipment` | For a stopped station: why, and what failed |
| `operators`, `current_operation`, `current_production` | For a running station: how many people, on which operation of which order |
| `shift` | The shift running now at the station's plant |
| `oee_today`, `availability_today`, `good_today`, `scrap_today`, `oee_target` | Today so far, in plant local time |

The **Plant floor** screen (below) is drawn from it, and so can anything else: a dashboard of your own polls `GET /mfg/floor_status?order=plant_id,line_id,sequence`, and the assistant answers "which stations are down right now?" from the same view. Everything respects row-level security: a user without manufacturing read access sees no station.

## The Plant floor screen

**Plant floor** in the left menu is the floor live, made for a screen on the shop-floor wall as much as for a supervisor's laptop or phone. Anyone who may read manufacturing sees it; it refreshes every 30 seconds by itself (every 15 in wall mode) and pauses while the tab is hidden.

:::flow What a supervisor does from the screen
- state | See the floor | One tile per station, in line order, coloured by where it stands, with a live timer
- person | Open a station | Click its tile: why it stopped, today's OEE factors, the last 7 days, the recent stops
- action | Report a stop | Pick the reason, the equipment that failed, a note: `mfg.downtime_start`
- event | Everyone sees it | The tile turns red within seconds on every screen; a breakdown starts the response workflow
- action | Back running | One click when it is fixed, with what fixed it: `mfg.downtime_end`
:::

**Reading a tile.**

| Part | What it tells you |
|---|---|
| Colour and band | **Green** running, **red** down (the tile breathes so it is seen across the room), **amber** planned stop, **grey** idle |
| The big timer | How long the station has been in that state, counting every second |
| Under it | For a stop: the reason, its category and the equipment that failed. For a running station: the operation, its production order and how many operators |
| The ring | Today's OEE, green at or above the station's target, amber within 15 points of it, red below; the small tick marks the target |
| Good and scrap | What the station reported today |

Above the tiles, the **summary** counts the stations in each state and averages today's OEE; click a count to make the other tiles fade, click again to see all. Stations off any line (a repair bench, a workshop) close the page. With several plants, a picker shows one plant or all, and the screen remembers your choice.

**Reporting from the screen.** Users who may write manufacturing (the demo's Will) see **Report a stop** on a running or idle station and **Back running** on a stopped one. The reasons are your company's own list; planned ones are marked as not counting against availability. A stop reported while a station runs closes its operators' running time; their work order stays in progress and they restart it when the station is back up. When another screen or a sensor changes a station, the tile pulses and a notice says so.

**Wall mode.** Press **Wall mode** (or the **F** key) for the floor alone, full screen, with type sized for across the room; **Escape** or **F** leaves it. For a permanent screen, sign in on that device as a user who reads manufacturing and nothing more, open **Plant floor**, and switch the browser to dark mode for a TV.

> [!TIP]
> In the demo, sign in as Will, open **Plant floor**, report a stop on the assembly line with *Waiting for material*, then mark it running again: the tile, the summary and the station's recent stops follow at once.

## Setting up your own floor

1. **The plant.** `POST /mfg/plants {"name": "Antwerp plant", "code": "ANT", "warehouse_id": 1, "timezone": "Europe/Brussels"}`.
2. **Its lines.** `POST /mfg/production_lines {"plant_id": 1, "name": "Booth line", "code": "L1"}`.
3. **The stations on them.** `PATCH /mfg/work_centers/1 {"line_id": 1, "sequence": 10}`; a workshop outside any line gets `{"plant_id": 1}`. Point each piece of equipment at its station (`work_center_id` on `mfg.equipment`).
4. **Shifts and reasons** as above.
5. **The floor reports.** Operators start and stop work orders and report output; stops go through `downtime_start` and `downtime_end`. A breakdown-response workflow follows from the events; the **Plant floor** screen shows it all live.

## Events

| Topic | Entity | When |
|---|---|---|
| `mfg.downtime.started` | `mfg.time_log` | A station stops; payload: work centre, reason code, category, planned, equipment |
| `mfg.downtime.ended` | `mfg.time_log` | It runs again; payload: work centre and the minutes it was down |
| `mfg.work_order.output` | `mfg.work_order` | Output reported; payload: good and scrap quantities |

They drive workflows, webhooks and pollers like every other event: see [How it is built](/docs/architecture#events-hooks-and-jobs). The rest of manufacturing (bills of materials, production orders, unbuilding, repairs, maintenance) is summarised in [The business domains](/docs/modules#manufacturing).
