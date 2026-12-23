-- =====================================================================
-- SORlean · 08_mfg — bills of materials, production orders, work orders,
-- repair, equipment maintenance, and the replenishment scheduler.
-- =====================================================================

create table mfg.work_center (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  code       text,
  resource_id bigint references core.resource,
  calendar_id bigint references core.work_calendar,
  capacity   numeric not null default 1 check (capacity > 0),
  efficiency_percent numeric not null default 100,
  cost_per_hour numeric not null default 0,
  setup_minutes   numeric not null default 0,
  cleanup_minutes numeric not null default 0,
  oee_target numeric not null default 90,
  alternative_ids bigint[] not null default '{}',
  active     boolean not null default true
);
comment on table mfg.work_center is 'Machine or work station where operations are performed, with capacity and hourly cost.';
comment on column mfg.work_center.alternative_ids is 'Work centres that can take over when this one is busy. [label: Alternative work centres] [references mfg.work_center]';
comment on column mfg.work_center.company_id is 'Company the work centre belongs to (default: the request''s company).';
comment on column mfg.work_center.name is 'Name of the machine or station.';
comment on column mfg.work_center.code is 'Short code shown on the floor screen and in schedules; NULL = none.';
comment on column mfg.work_center.resource_id is 'Schedulable resource (core.resource) the station is planned as; NULL = not scheduled as a resource.';
comment on column mfg.work_center.calendar_id is 'Working hours of the station; NULL = the company''s default calendar.';
comment on column mfg.work_center.capacity is 'How many BoM batches the station processes at once: an operation''s expected time is its duration x ceil(batches / capacity).';
comment on column mfg.work_center.efficiency_percent is 'Speed against the standard, percent: expected minutes are scaled by 100 / efficiency_percent (100 = standard, 50 = twice as long).';
comment on column mfg.work_center.cost_per_hour is 'Hourly cost of the station in company currency; the work-order time x this rate goes into the actual production cost.';
comment on column mfg.work_center.setup_minutes is 'Minutes added to every work order at this station before the operation starts.';
comment on column mfg.work_center.cleanup_minutes is 'Minutes added to every work order at this station after the operation ends.';
comment on column mfg.work_center.oee_target is 'Target overall equipment effectiveness, percent (0-100), shown against the measured OEE on the floor screen.';
comment on column mfg.work_center.active is 'False = archived: no longer planned on, kept for history.';

create table mfg.bom (
  like core._base including all,
  company_id bigint references core.company,
  product_id bigint not null references catalog.product on delete cascade,
  variant_id bigint references catalog.variant on delete cascade,
  code       text,
  type       text not null default 'manufacture' check (type in ('manufacture','kit','subcontract')),
  quantity   numeric not null default 1 check (quantity > 0),
  unit_id     bigint not null references core.unit,
  consumption text not null default 'warning' check (consumption in ('strict','warning','flexible')),
  ready_when text not null default 'all_available' check (ready_when in ('all_available','first_operation')),
  lead_days  numeric not null default 0,
  subcontractor_ids bigint[] not null default '{}',
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table mfg.bom is 'Bill of materials: recipe to make `quantity` of a product (or one variant). kit = sold as its components; subcontract = made by a vendor from supplied components.';
comment on column mfg.bom.subcontractor_ids is 'Suppliers who may make the product under this bill of materials. [references core.party]';
comment on column mfg.bom.company_id is 'Company whose bill of materials it is; NULL = usable by every company.';
comment on column mfg.bom.product_id is 'Product the bill of materials makes.';
comment on column mfg.bom.variant_id is 'Variant it makes; NULL = every variant of the product (a variant-specific bill is preferred when one exists).';
comment on column mfg.bom.code is 'Reference of the bill of materials, e.g. BOM-BOOTH; NULL = none.';
comment on column mfg.bom.type is 'manufacture = made in-house by a production order; kit = never stocked, sold and delivered as its components; subcontract = made by a vendor from components we supply.';
comment on column mfg.bom.quantity is 'Quantity of the product one batch of the bill produces, in unit_id; component quantities are per this batch.';
comment on column mfg.bom.unit_id is 'Unit of quantity.';
comment on column mfg.bom.consumption is 'How far the components actually consumed may differ from the bill: strict = not at all; warning = allowed with a warning; flexible = freely. Not enforced by the production actions yet.';
comment on column mfg.bom.ready_when is 'When the work orders may start: all_available = once every component is reserved; first_operation = once the first operation''s components are. Not applied by the production actions yet.';
comment on column mfg.bom.lead_days is 'Manufacturing lead time in days: a production order created by replenishment is planned to start this many days before the need.';
comment on column mfg.bom.sequence is 'Order of preference among the product''s bills of materials: the lowest is picked when none is given.';
comment on column mfg.bom.active is 'False = archived: no longer picked for production, kept for history.';

create table mfg.bom_operation (
  like core._base including all,
  bom_id     bigint not null references mfg.bom on delete cascade,
  name       text not null,
  work_center_id bigint not null references mfg.work_center,
  sequence   int not null default 10,
  duration_minutes numeric not null default 60,
  duration_mode text not null default 'manual' check (duration_mode in ('manual','from_history')),
  instructions text,
  blocked_by_ids bigint[] not null default '{}'
);
comment on table mfg.bom_operation is 'Routing step of a BoM: an operation at a work centre with its standard duration for one BoM batch.';
comment on column mfg.bom_operation.blocked_by_ids is 'Operations that must finish before this one starts. [references mfg.bom_operation]';
comment on column mfg.bom_operation.bom_id is 'Bill of materials the routing step belongs to.';
comment on column mfg.bom_operation.name is 'Name of the operation, e.g. Assembly, copied to the work orders.';
comment on column mfg.bom_operation.work_center_id is 'Station where the operation is performed.';
comment on column mfg.bom_operation.sequence is 'Order of the operations: the lowest is the first work order to become ready.';
comment on column mfg.bom_operation.duration_minutes is 'Standard minutes to perform the operation for one batch of the bill, before the station''s setup, cleanup, capacity and efficiency.';
comment on column mfg.bom_operation.duration_mode is 'manual = duration_minutes is typed; from_history = meant to be computed from the actual time of past work orders (not computed yet).';
comment on column mfg.bom_operation.instructions is 'Work instructions shown to the operator on the work order; NULL = none.';

create table mfg.bom_line (
  like core._base including all,
  bom_id     bigint not null references mfg.bom on delete cascade,
  variant_id bigint not null references catalog.variant,
  quantity   numeric not null default 1,
  unit_id     bigint not null references core.unit,
  sequence   int not null default 10,
  operation_id bigint references mfg.bom_operation on delete set null,
  only_for_attribute_value_ids bigint[] not null default '{}',
  cost_share numeric
);
comment on table mfg.bom_line is 'Component of a BoM. only_for_attribute_value_ids restricts the line to finished variants having those attribute values.';
comment on column mfg.bom_line.only_for_attribute_value_ids is 'The component is used only for variants having these attribute values. [label: Only for variants with] [references catalog.attribute_value]';
comment on column mfg.bom_line.bom_id is 'Bill of materials the component belongs to.';
comment on column mfg.bom_line.variant_id is 'Component variant consumed; a variant with a kit bill is exploded into its own components.';
comment on column mfg.bom_line.quantity is 'Quantity consumed per batch of the bill (mfg.bom.quantity), in unit_id.';
comment on column mfg.bom_line.unit_id is 'Unit of quantity.';
comment on column mfg.bom_line.sequence is 'Order of the components on the bill and on the production order: the lowest comes first.';
comment on column mfg.bom_line.operation_id is 'Routing step that consumes the component; NULL = consumed by the order as a whole.';
comment on column mfg.bom_line.cost_share is 'Weight of the component when a cost is apportioned over the components; NULL = none. Not used by mfg.bom_cost or mfg.production_done, which value components at their variant cost.';

create table mfg.bom_byproduct (
  like core._base including all,
  bom_id     bigint not null references mfg.bom on delete cascade,
  variant_id bigint not null references catalog.variant,
  quantity   numeric not null default 1,
  unit_id     bigint not null references core.unit,
  cost_share_percent numeric not null default 0 check (cost_share_percent between 0 and 100)
);
comment on table mfg.bom_byproduct is 'Secondary output of a BoM and the share of production cost it absorbs.';
comment on column mfg.bom_byproduct.bom_id is 'Bill of materials producing the by-product.';
comment on column mfg.bom_byproduct.variant_id is 'By-product variant received when the order is completed.';
comment on column mfg.bom_byproduct.quantity is 'Quantity produced per batch of the bill (mfg.bom.quantity), in unit_id.';
comment on column mfg.bom_byproduct.unit_id is 'Unit of quantity.';
comment on column mfg.bom_byproduct.cost_share_percent is 'Share of the actual production cost booked on the by-product, 0-100; the finished product takes the rest.';

create table mfg.production_order (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  kind       text not null default 'manufacture' check (kind in ('manufacture','unbuild','subcontract')),
  state      text not null default 'draft' check (state in ('draft','confirmed','in_progress','done','cancelled')),
  variant_id bigint not null references catalog.variant,
  quantity   numeric not null check (quantity > 0),
  unit_id     bigint references core.unit,
  produced_qty numeric not null default 0,
  bom_id     bigint references mfg.bom,
  warehouse_id bigint references inventory.warehouse,
  source_location_id bigint references inventory.location,
  dest_location_id   bigint references inventory.location,
  planned_start timestamptz not null default now(),
  planned_end   timestamptz,
  deadline_at   timestamptz,
  started_at    timestamptz,
  finished_at   timestamptz,
  owner_id   bigint references core.app_user,
  origin     text,
  group_key  text,
  lot_id     bigint references inventory.lot,
  priority   smallint not null default 0 check (priority in (0,1)),
  subcontractor_id bigint references core.party,
  backorder_of_id bigint references mfg.production_order,
  extra_cost numeric not null default 0,
  unit_cost  numeric,
  note       text,
  accounting_date date
);
comment on column mfg.production_order.accounting_date is 'Date the stock value of the consumption and the output is booked at (perpetual valuation). Empty: the day the order is completed. A date in a locked period is booked on the first open day.';
comment on table mfg.production_order is 'Manufacturing order: produce a quantity of a variant from a BoM. Confirmation creates component stock movements and work orders; completion consumes components and receives the finished product at its real cost. | flags: audited';
comment on column mfg.production_order.state is '[action-only] draft -> confirmed -> in_progress -> done, or cancelled. Use mfg.production_confirm / production_done / production_cancel.';
comment on column mfg.production_order.unit_cost is 'Actual cost per unit produced (components + work centre time + extra), set on completion.';
comment on column mfg.production_order.company_id is 'Company producing (default: the request''s company).';
comment on column mfg.production_order.name is 'Order number (WH/MO/...), assigned when the order is confirmed; unbuild orders are numbered UB/.';
comment on column mfg.production_order.kind is 'manufacture = make the product from its components; unbuild = take a product apart into its components (mfg.unbuild); subcontract = made by a vendor from supplied components.';
comment on column mfg.production_order.variant_id is 'Variant to produce (or to unbuild).';
comment on column mfg.production_order.quantity is 'Quantity to produce, in unit_id. On completion it becomes the quantity actually made; the remainder goes to a backorder.';
comment on column mfg.production_order.unit_id is 'Unit of quantity and produced_qty; NULL until confirmation, when the bill''s unit is taken.';
comment on column mfg.production_order.produced_qty is 'Quantity produced so far, in unit_id: set to the quantity made when the order is completed.';
comment on column mfg.production_order.bom_id is 'Bill of materials used; NULL = the product''s preferred bill is picked at confirmation.';
comment on column mfg.production_order.warehouse_id is 'Warehouse producing; NULL = the company''s first active warehouse, set at confirmation.';
comment on column mfg.production_order.source_location_id is 'Location the components are taken from; NULL = the warehouse''s stock location, set at confirmation.';
comment on column mfg.production_order.dest_location_id is 'Location the finished product and by-products are received into; NULL = the warehouse''s stock location, set at confirmation.';
comment on column mfg.production_order.planned_start is 'When production is planned to start; components are scheduled for this moment.';
comment on column mfg.production_order.planned_end is 'When production is planned to end; NULL until confirmation, when it is computed from the operations'' durations.';
comment on column mfg.production_order.deadline_at is 'When the product is needed by (the demand date, for replenishment orders); NULL = none.';
comment on column mfg.production_order.started_at is 'When the first work order was started; NULL = not started.';
comment on column mfg.production_order.finished_at is 'When the order was completed; NULL = not finished.';
comment on column mfg.production_order.owner_id is 'Person responsible for the order.';
comment on column mfg.production_order.origin is 'Source document or replenishment group that asked for it; the finished-product movement is linked to the to-order demand carrying this key. NULL = created by hand.';
comment on column mfg.production_order.group_key is 'Replenishment group shared by the order''s stock movements; set at confirmation when empty.';
comment on column mfg.production_order.lot_id is 'Lot or serial the finished product is received into; set on completion when a new lot is created. NULL = none.';
comment on column mfg.production_order.priority is '0 = normal, 1 = urgent (shown first on the floor).';
comment on column mfg.production_order.subcontractor_id is 'Vendor making the product when kind = subcontract.';
comment on column mfg.production_order.backorder_of_id is 'Order this one continues: created for the remainder when that order was completed for less than its quantity.';
comment on column mfg.production_order.extra_cost is 'Additional cost (tooling, energy, subcontracting fee) added to the actual production cost, in company currency.';
comment on column mfg.production_order.note is 'Free-text note for the production team.';
create index on mfg.production_order (company_id, state, planned_start);

create table mfg.work_order (
  like core._base including all,
  production_id bigint not null references mfg.production_order on delete cascade,
  operation_id  bigint references mfg.bom_operation on delete set null,
  name       text not null,
  work_center_id bigint not null references mfg.work_center,
  sequence   int not null default 10,
  state      text not null default 'pending' check (state in ('pending','ready','in_progress','done','cancelled')),
  expected_minutes numeric not null default 0,
  actual_minutes   numeric not null default 0,
  planned    tstzrange,
  started_at  timestamptz,
  finished_at timestamptz,
  produced_qty numeric not null default 0
);
comment on table mfg.work_order is 'One operation of a production order to perform at a work centre.';
comment on column mfg.work_order.state is '[action-only] pending -> ready -> in_progress -> done. Use mfg.work_order_start / work_order_stop / work_order_finish.';
comment on column mfg.work_order.actual_minutes is 'Sum of logged time (server computed).';
comment on column mfg.work_order.production_id is 'Production order the operation belongs to.';
comment on column mfg.work_order.operation_id is 'Routing step of the bill it was created from; NULL = added by hand or the step was deleted.';
comment on column mfg.work_order.name is 'Name of the operation, copied from the routing step.';
comment on column mfg.work_order.work_center_id is 'Station performing it.';
comment on column mfg.work_order.sequence is 'Order of the operations in the production order: the lowest comes first.';
comment on column mfg.work_order.expected_minutes is 'Standard minutes for the whole order, computed at confirmation: setup + cleanup + duration x ceil(batches / capacity) x 100 / efficiency of the station.';
comment on column mfg.work_order.planned is 'Planned time window of the operation; NULL = not scheduled. Set by hand or by a scheduler, not by the production actions.';
comment on column mfg.work_order.started_at is 'When an operator first started it; NULL = not started.';
comment on column mfg.work_order.finished_at is 'When it was finished; NULL = not finished.';

create table mfg.time_log (
  like core._base including all,
  work_order_id  bigint references mfg.work_order on delete cascade,
  work_center_id bigint not null references mfg.work_center,
  user_id    bigint references core.app_user,
  started_at timestamptz not null default now(),
  ended_at   timestamptz,
  loss_type  text not null default 'productive' check (loss_type in ('productive','performance','quality','availability')),
  reason     text
);
comment on table mfg.time_log is 'Time spent (or lost) at a work centre, the basis for work-order duration, labour cost and OEE.';
comment on column mfg.time_log.work_order_id is 'Work order the time was spent on; NULL for downtime of the station as a whole.';
comment on column mfg.time_log.work_center_id is 'Station where the time was spent or lost.';
comment on column mfg.time_log.user_id is 'Operator working, or the person who reported the stop; NULL = unknown.';
comment on column mfg.time_log.started_at is 'When the work or the stop began.';
comment on column mfg.time_log.ended_at is 'When it ended; NULL = still running (the operator is working, or the station is still down).';
comment on column mfg.time_log.reason is 'Free-text reason of a lost-time log: for downtime the reason''s name or the note given, with the note given when it ended appended.';

alter table inventory.movement
  add column production_id bigint references mfg.production_order on delete cascade,
  add column consumed_in_production_id bigint references mfg.production_order on delete cascade,
  add column bom_line_id bigint references mfg.bom_line on delete set null,
  add column repair_order_id bigint,
  add column repair_part_action text check (repair_part_action in ('add','remove','recycle'));
comment on column inventory.movement.production_id is 'Production order whose output (finished or by-product) this stock movement receives.';
comment on column inventory.movement.consumed_in_production_id is 'Production order consuming this component stock movement.';
comment on column inventory.movement.bom_line_id is 'Bill of materials line this component movement was made from; NULL when the component was added by hand or the line was deleted.';
comment on column inventory.movement.repair_order_id is 'Repair order the movement is a part of; deleted with it. NULL outside repairs.';
comment on column inventory.movement.repair_part_action is 'What the part does in the repair: add a part fitted and consumed, remove a part taken out of the repaired product, recycle a part taken out and returned to stock.';
create index on inventory.movement (production_id) where production_id is not null;
create index on inventory.movement (consumed_in_production_id) where consumed_in_production_id is not null;

create table mfg.repair_order (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  state      text not null default 'draft' check (state in ('draft','confirmed','under_repair','done','cancelled')),
  party_id bigint references core.party,
  variant_id bigint references catalog.variant,
  lot_id     bigint references inventory.lot,
  quantity   numeric not null default 1,
  location_id bigint references inventory.location,
  under_warranty boolean not null default false,
  sales_order_id bigint references sales.sales_order,
  owner_id   bigint references core.app_user,
  scheduled_at timestamptz,
  note       text
);
comment on table mfg.repair_order is 'Repair of a customer''s or own product. Parts are stock movements with repair_order_id (add = consumed, remove = taken out, recycle = returned to stock); labour is invoiced through the linked sales order.';
comment on column mfg.repair_order.state is '[action-only] draft -> confirmed -> under_repair -> done, or cancelled. Use mfg.repair_set_state.';
comment on column mfg.repair_order.company_id is 'Company doing the repair (default: the request''s company).';
comment on column mfg.repair_order.name is 'Repair number (RO/...), assigned when the order is confirmed.';
comment on column mfg.repair_order.party_id is 'Customer whose product is repaired; NULL = own stock.';
comment on column mfg.repair_order.variant_id is 'Product being repaired.';
comment on column mfg.repair_order.lot_id is 'Lot or serial number of the unit repaired; NULL = none.';
comment on column mfg.repair_order.quantity is 'Units repaired, in the product unit.';
comment on column mfg.repair_order.location_id is 'Location the repaired product is held at and parts are taken from.';
comment on column mfg.repair_order.under_warranty is 'Repair covered by warranty: parts and labour are not charged.';
comment on column mfg.repair_order.sales_order_id is 'Sales order through which the repair is invoiced; NULL = not invoiced.';
comment on column mfg.repair_order.owner_id is 'Technician responsible for the repair.';
comment on column mfg.repair_order.scheduled_at is 'When the repair is planned to take place; NULL = not scheduled.';
comment on column mfg.repair_order.note is 'Description of the fault and the work done.';
alter table inventory.movement add foreign key (repair_order_id) references mfg.repair_order on delete cascade;

create table mfg.equipment (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  category   text,
  serial_no  text,
  model      text,
  work_center_id bigint references mfg.work_center,
  owner_id   bigint references core.app_user,
  technician_id bigint references core.app_user,
  team       text,
  vendor_id  bigint references core.party,
  vendor_ref text,
  location   text,
  cost       numeric,
  effective_on date,
  warranty_until date,
  scrapped_on date,
  expected_mtbf_days int,
  note       text,
  active     boolean not null default true
);
comment on table mfg.equipment is 'Maintainable asset: machine, tool, vehicle, IT device.';
comment on column mfg.equipment.company_id is 'Company whose equipment it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column mfg.equipment.name is 'Name of the machine, tool, vehicle or device.';
comment on column mfg.equipment.category is 'Free-text class, e.g. Machine, Vehicle, Computer.';
comment on column mfg.equipment.serial_no is 'Manufacturer''s serial number.';
comment on column mfg.equipment.model is 'Manufacturer''s model or type designation.';
comment on column mfg.equipment.work_center_id is 'Station the equipment is installed at; breakdowns reported on the floor name it. NULL = not on a station.';
comment on column mfg.equipment.owner_id is 'User responsible for the equipment.';
comment on column mfg.equipment.technician_id is 'Default technician for its maintenance requests.';
comment on column mfg.equipment.team is 'Maintenance team in charge, as free text.';
comment on column mfg.equipment.vendor_id is 'Supplier the equipment was bought from.';
comment on column mfg.equipment.vendor_ref is 'The supplier''s reference (quote, invoice or asset number).';
comment on column mfg.equipment.location is 'Where the equipment stands, as free text.';
comment on column mfg.equipment.cost is 'Purchase cost in company currency.';
comment on column mfg.equipment.effective_on is 'Date the equipment was put into service.';
comment on column mfg.equipment.warranty_until is 'Last day of the manufacturer''s warranty; NULL = none or unknown.';
comment on column mfg.equipment.scrapped_on is 'Date the equipment was scrapped; NULL = still in service.';
comment on column mfg.equipment.expected_mtbf_days is 'Expected mean time between failures in days, used to plan preventive maintenance; not computed from the requests.';
comment on column mfg.equipment.note is 'Free-text notes.';
comment on column mfg.equipment.active is 'False = archived, kept for history.';

create table mfg.maintenance_request (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  equipment_id bigint references mfg.equipment on delete cascade,
  work_center_id bigint references mfg.work_center,
  kind       text not null default 'corrective' check (kind in ('corrective','preventive')),
  stage_id   bigint references core.stage,
  priority   smallint not null default 0 check (priority between 0 and 3),
  owner_id   bigint references core.app_user,
  requested_by bigint references core.app_user default core.uid(),
  team       text,
  scheduled_at timestamptz,
  duration_hours numeric,
  closed_at  timestamptz,
  rrule      text,
  description text,
  active     boolean not null default true
);
comment on table mfg.maintenance_request is 'Request to fix (corrective) or service (preventive, optionally recurring via RRULE) a piece of equipment. Stages are core.stage rows with scope mfg.maintenance_request.';
comment on column mfg.maintenance_request.company_id is 'Company whose request it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column mfg.maintenance_request.name is 'Subject of the request, e.g. Breakdown at Assembly line.';
comment on column mfg.maintenance_request.equipment_id is 'Equipment to fix or service; NULL = the request concerns a station as a whole.';
comment on column mfg.maintenance_request.work_center_id is 'Station affected; set from the downtime when the request is raised from one.';
comment on column mfg.maintenance_request.kind is 'corrective = fix something that broke; preventive = scheduled service, possibly recurring (rrule).';
comment on column mfg.maintenance_request.stage_id is 'Pipeline stage (core.stage with scope mfg.maintenance_request); a closed stage ends the request.';
comment on column mfg.maintenance_request.priority is '0 (lowest) to 3 (highest); a request raised from a breakdown gets 2.';
comment on column mfg.maintenance_request.owner_id is 'Technician the request is assigned to.';
comment on column mfg.maintenance_request.requested_by is 'User who raised the request (default: the current user).';
comment on column mfg.maintenance_request.team is 'Maintenance team in charge, as free text.';
comment on column mfg.maintenance_request.scheduled_at is 'When the intervention is planned; NULL = not scheduled.';
comment on column mfg.maintenance_request.duration_hours is 'Planned duration of the intervention in hours; NULL = unknown.';
comment on column mfg.maintenance_request.closed_at is 'When the request was closed; NULL = still open.';
comment on column mfg.maintenance_request.rrule is 'iCalendar recurrence rule (RRULE) of a recurring preventive service; NULL = one-off. Occurrences are not generated by the database.';
comment on column mfg.maintenance_request.description is 'What is wrong or what the service consists of.';
comment on column mfg.maintenance_request.active is 'False = archived, kept for history.';

-- =====================================================================
create function mfg.find_bom(p_variant_id bigint, p_company_id bigint default core.company_id(), p_types text[] default '{manufacture,subcontract}')
returns bigint language sql stable as $$
  select b.id from mfg.bom b join catalog.variant v on v.id = p_variant_id
   where b.active and b.product_id = v.product_id and (b.variant_id is null or b.variant_id = v.id)
     and (b.company_id is null or b.company_id = p_company_id) and b.type = any(p_types)
   order by (b.variant_id is not null) desc, b.sequence, b.id limit 1
$$;
comment on function mfg.find_bom(bigint, bigint, text[]) is 'The BoM that applies to a variant (variant-specific first, then by sequence).';

create function mfg.explode(p_bom_id bigint, p_qty numeric, p_variant_id bigint default null, p_depth int default 0)
returns table (variant_id bigint, quantity numeric, unit_id bigint, bom_line_id bigint) language plpgsql stable as $$
declare b mfg.bom; l record; v_factor numeric; v_kit bigint;
begin
  if p_depth > 10 then perform core.fail('bom_loop', 'bill of materials is recursive'); end if;
  select * into b from mfg.bom where id = p_bom_id;
  v_factor := p_qty / b.quantity;
  for l in select bl.* from mfg.bom_line bl where bl.bom_id = p_bom_id
            and (cardinality(bl.only_for_attribute_value_ids) = 0 or p_variant_id is null
                 or exists (select 1 from catalog.variant_attribute_value vav where vav.variant_id = p_variant_id and vav.attribute_value_id = any(bl.only_for_attribute_value_ids)))
            order by bl.sequence, bl.id loop
    v_kit := mfg.find_bom(l.variant_id, b.company_id, '{kit}');
    if v_kit is not null then
      return query select * from mfg.explode(v_kit, core.unit_convert(l.quantity * v_factor, l.unit_id, (select k.unit_id from mfg.bom k where k.id = v_kit)), l.variant_id, p_depth + 1);
    else
      variant_id := l.variant_id; quantity := l.quantity * v_factor; unit_id := l.unit_id; bom_line_id := l.id;
      return next;
    end if;
  end loop;
end $$;
comment on function mfg.explode(bigint, numeric, bigint, int) is '@action Components needed to produce a quantity with a BoM, with kit sub-assemblies expanded. Read-only.';

create function mfg.bom_cost(p_bom_id bigint) returns numeric language sql stable as $$
  select round((coalesce((select sum(core.unit_convert(e.quantity, e.unit_id, p.unit_id) * v.cost)
                            from mfg.explode(p_bom_id, b.quantity) e join catalog.variant v on v.id = e.variant_id join catalog.product p on p.id = v.product_id), 0)
              + coalesce((select sum((o.duration_minutes + w.setup_minutes + w.cleanup_minutes) / 60.0 * w.cost_per_hour)
                            from mfg.bom_operation o join mfg.work_center w on w.id = o.work_center_id where o.bom_id = p_bom_id), 0)) / b.quantity, 4)
    from mfg.bom b where b.id = p_bom_id
$$;
comment on function mfg.bom_cost(bigint) is '@action Standard unit cost of a BoM: components at current cost plus work-centre time. Read-only.';

create function mfg.production_confirm(p_production_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare mo mfg.production_order; b mfg.bom; wh inventory.warehouse; v_prod bigint; c record; v_movement bigint; v_name text; v_punit bigint; v_batches numeric;
begin
  perform core.require_row('mfg.production_order', p_production_id, 'write');
  select * into mo from mfg.production_order where id = p_production_id for update;
  if not found then perform core.fail('not_found', format('production order %s not found', p_production_id)); end if;
  if mo.state <> 'draft' then perform core.fail('production_not_draft', format('production order is %s', mo.state)); end if;
  mo.bom_id := coalesce(mo.bom_id, mfg.find_bom(mo.variant_id, mo.company_id));
  if mo.bom_id is null then perform core.fail('no_bom', 'no bill of materials found for this product', 'Create an mfg.bom for the product or pass bom_id.'); end if;
  select * into b from mfg.bom where id = mo.bom_id;
  select p.unit_id into v_punit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = mo.variant_id;
  mo.unit_id := coalesce(mo.unit_id, b.unit_id);
  select * into wh from inventory.warehouse where id = coalesce(mo.warehouse_id, (select id from inventory.warehouse where company_id = mo.company_id and active order by sequence, id limit 1));
  if wh.id is null then perform core.fail('no_warehouse', 'no warehouse available for production'); end if;
  mo.source_location_id := coalesce(mo.source_location_id, wh.stock_location_id);
  mo.dest_location_id := coalesce(mo.dest_location_id, wh.stock_location_id);
  v_prod := inventory.virtual_location('production', mo.company_id);
  v_name := coalesce(mo.name, core.next_number('mfg.production', mo.company_id, current_date, wh.code || '/MO/'));
  v_batches := core.unit_convert(mo.quantity, mo.unit_id, b.unit_id) / b.quantity;
  update mfg.production_order set state = 'confirmed', name = v_name, bom_id = mo.bom_id, unit_id = mo.unit_id, warehouse_id = wh.id,
         source_location_id = mo.source_location_id, dest_location_id = mo.dest_location_id,
         group_key = coalesce(group_key, 'mfg.production_order:' || id),
         planned_end = coalesce(planned_end, planned_start + make_interval(mins => coalesce((select sum(duration_minutes) from mfg.bom_operation where bom_id = b.id), 0)::int * ceil(v_batches)::int))
   where id = mo.id returning group_key into mo.group_key;
  -- components
  for c in select * from mfg.explode(mo.bom_id, core.unit_convert(mo.quantity, mo.unit_id, b.unit_id), mo.variant_id) loop
    insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, scheduled_at,
                                origin, group_key, consumed_in_production_id, bom_line_id)
    values (mo.company_id, c.variant_id, c.unit_id, c.quantity, 'confirmed', mo.source_location_id, v_prod, mo.planned_start, v_name, mo.group_key, mo.id, c.bom_line_id)
    returning id into v_movement;
    perform inventory.movement_reserve(v_movement);
  end loop;
  -- finished product and by-products
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, scheduled_at, origin, group_key, production_id)
  values (mo.company_id, mo.variant_id, mo.unit_id, mo.quantity, 'confirmed', v_prod, mo.dest_location_id, coalesce(mo.planned_end, mo.planned_start), v_name, mo.group_key, mo.id)
  returning id into v_movement;
  insert into inventory.movement_link (from_movement_id, to_movement_id)
  select v_movement, d.id from inventory.movement d
   where mo.origin is not null and d.group_key = mo.origin and d.variant_id = mo.variant_id and d.source_location_id = mo.dest_location_id
     and d.supply_method = 'to_order' and d.state not in ('done','cancelled')
  on conflict do nothing;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, scheduled_at, origin, group_key, production_id, extra)
  select mo.company_id, bp.variant_id, bp.unit_id, bp.quantity * v_batches, 'confirmed', v_prod, mo.dest_location_id, mo.planned_start, v_name, mo.group_key, mo.id,
         jsonb_build_object('cost_share_percent', bp.cost_share_percent)
    from mfg.bom_byproduct bp where bp.bom_id = mo.bom_id;
  -- work orders
  insert into mfg.work_order (production_id, operation_id, name, work_center_id, sequence, expected_minutes, state)
  select mo.id, o.id, o.name, o.work_center_id, o.sequence,
         w.setup_minutes + w.cleanup_minutes + o.duration_minutes * ceil(v_batches / w.capacity) * 100.0 / nullif(w.efficiency_percent, 0),
         case when row_number() over (order by o.sequence, o.id) = 1 then 'ready' else 'pending' end
    from mfg.bom_operation o join mfg.work_center w on w.id = o.work_center_id where o.bom_id = mo.bom_id;
  perform core.emit('mfg.production_order.confirmed', 'mfg.production_order', mo.id, jsonb_build_object('name', v_name), mo.company_id);
  return v_name;
end $$;
comment on function mfg.production_confirm(bigint) is '@action Confirm a draft production order: picks the BoM, creates and reserves component stock movements, the finished-product movement and the work orders. Returns the order number. [when state in (draft)]';

create function mfg.production_availability(p_production_id bigint)
returns table (variant_id bigint, needed numeric, reserved numeric, missing numeric) language sql stable as $$
  select m.variant_id, sum(core.unit_convert(m.demand_qty, m.unit_id, p.unit_id)),
         coalesce(sum((select sum(ml.quantity) from inventory.movement_line ml where ml.movement_id = m.id)), 0),
         sum(core.unit_convert(m.demand_qty, m.unit_id, p.unit_id)) - coalesce(sum((select sum(ml.quantity) from inventory.movement_line ml where ml.movement_id = m.id)), 0)
    from inventory.movement m join catalog.variant v on v.id = m.variant_id join catalog.product p on p.id = v.product_id
   where m.consumed_in_production_id = p_production_id and m.state <> 'cancelled'
   group by m.variant_id
$$;
comment on function mfg.production_availability(bigint) is '@action Component availability of a production order: needed, reserved and missing quantity per component (product unit). Read-only.';

create function mfg.production_done(p_production_id bigint, p_quantity numeric default null, p_lot_name text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare mo mfg.production_order; v_qty numeric; v_ratio numeric; m record; v_cost numeric := 0; v_work numeric; v_fin bigint; v_back bigint; v_punit bigint; v_bp_share numeric := 0; v_qty_pu numeric;
begin
  perform core.require_row('mfg.production_order', p_production_id, 'write');
  select * into mo from mfg.production_order where id = p_production_id for update;
  if mo.state not in ('confirmed','in_progress') then perform core.fail('production_state', format('production order is %s; confirm it first', mo.state)); end if;
  v_qty := coalesce(p_quantity, mo.quantity);
  if v_qty <= 0 or v_qty > mo.quantity then perform core.fail('production_quantity', 'quantity must be positive and at most the ordered quantity'); end if;
  v_ratio := v_qty / mo.quantity;
  -- a partial completion splits the remainder into a backorder
  if v_ratio < 1 then
    insert into mfg.production_order (company_id, kind, variant_id, quantity, unit_id, bom_id, warehouse_id, source_location_id, dest_location_id,
                                      planned_start, deadline_at, owner_id, origin, backorder_of_id, priority)
    values (mo.company_id, mo.kind, mo.variant_id, mo.quantity - v_qty, mo.unit_id, mo.bom_id, mo.warehouse_id, mo.source_location_id, mo.dest_location_id,
            now(), mo.deadline_at, mo.owner_id, mo.origin, mo.id, mo.priority) returning id into v_back;
  end if;
  -- consume components (proportionally), releasing what is not needed
  for m in select * from inventory.movement where consumed_in_production_id = mo.id and state not in ('done','cancelled') loop
    if v_ratio < 1 then
      perform inventory.unreserve(m.id);
      update inventory.movement set demand_qty = round(m.demand_qty * v_ratio, 6), state = 'confirmed' where id = m.id;
      perform inventory.movement_reserve(m.id);
    end if;
    if exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = m.variant_id and p.is_stocked)
       and coalesce((select sum(quantity) from inventory.movement_line where movement_id = m.id), 0)
           < (select core.unit_convert(mv.demand_qty, mv.unit_id, p.unit_id) from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id where mv.id = m.id) then
      -- consume anyway from the source location (stock may go negative) so production is never blocked by a count error
      insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, source_location_id, dest_location_id)
      select mv.id, mv.company_id, mv.variant_id,
             core.unit_convert(mv.demand_qty, mv.unit_id, p.unit_id) - coalesce((select sum(quantity) from inventory.movement_line where movement_id = mv.id), 0),
             mv.source_location_id, mv.dest_location_id
        from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id where mv.id = m.id;
    end if;
    perform inventory.movement_done(m.id);
  end loop;
  select coalesce(sum(value), 0) into v_cost from inventory.movement where consumed_in_production_id = mo.id and state = 'done';
  select coalesce(sum(greatest(wo.actual_minutes, case when wo.actual_minutes = 0 then wo.expected_minutes * v_ratio else 0 end) / 60.0 * w.cost_per_hour), 0)
    into v_work from mfg.work_order wo join mfg.work_center w on w.id = wo.work_center_id where wo.production_id = mo.id and wo.state <> 'cancelled';
  v_cost := v_cost + v_work + mo.extra_cost;
  -- by-products take their cost share, the finished product the rest
  for m in select * from inventory.movement where production_id = mo.id and variant_id <> mo.variant_id and state not in ('done','cancelled') loop
    update inventory.movement set demand_qty = round(m.demand_qty * v_ratio, 6),
           unit_cost = round(v_cost * coalesce((m.extra ->> 'cost_share_percent')::numeric, 0) / 100.0 / nullif(m.demand_qty * v_ratio, 0), 6) where id = m.id;
    v_bp_share := v_bp_share + coalesce((m.extra ->> 'cost_share_percent')::numeric, 0);
    perform inventory.movement_done(m.id);
  end loop;
  select id into v_fin from inventory.movement where production_id = mo.id and variant_id = mo.variant_id and state not in ('done','cancelled') limit 1;
  select p.unit_id into v_punit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = mo.variant_id;
  v_qty_pu := core.unit_convert(v_qty, mo.unit_id, v_punit);
  update inventory.movement set demand_qty = v_qty, unit_cost = round(v_cost * (100 - v_bp_share) / 100.0 / v_qty_pu, 6) where id = v_fin;
  delete from inventory.movement_line where movement_id = v_fin;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_name, lot_id, source_location_id, dest_location_id)
  select v_fin, mo.company_id, mo.variant_id, v_qty_pu, p_lot_name, case when p_lot_name is null then mo.lot_id end, source_location_id, dest_location_id
    from inventory.movement where id = v_fin;
  perform inventory.movement_done(v_fin);
  update mfg.work_order set state = 'done', finished_at = coalesce(finished_at, now()), produced_qty = v_qty
   where production_id = mo.id and state not in ('done','cancelled');
  update mfg.time_log set ended_at = now() where ended_at is null and work_order_id in (select id from mfg.work_order where production_id = mo.id);
  update mfg.production_order set state = 'done', quantity = v_qty, produced_qty = v_qty, finished_at = now(), started_at = coalesce(started_at, now()),
         unit_cost = round(v_cost * (100 - v_bp_share) / 100.0 / v_qty_pu, 6),
         lot_id = coalesce((select lot_id from inventory.movement_line where movement_id = v_fin limit 1), lot_id)
   where id = mo.id;
  if v_back is not null then perform core.trust_begin(); perform mfg.production_confirm(v_back); perform core.trust_end(); end if;
  perform core.emit('mfg.production_order.done', 'mfg.production_order', mo.id, jsonb_build_object('quantity', v_qty, 'backorder_id', v_back), mo.company_id);
  return v_back;
end $$;
comment on function mfg.production_done(bigint, numeric, text) is '@action Complete a production order: consumes the components, receives the finished product (p_lot_name creates its lot/serial) valued at actual cost (components + work-centre time + extra cost, minus by-product share). Producing less than ordered creates a backorder order, whose id is returned. [when state in (confirmed, in_progress)]';

create function inventory.unreserve(p_movement_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare l record;
begin
  for l in select * from inventory.movement_line where movement_id = p_movement_id and done_at is null loop
    if l.is_reserved then
      update inventory.stock_level set reserved_qty = greatest(reserved_qty - l.quantity, 0)
       where variant_id = l.variant_id and location_id = l.source_location_id and lot_id is not distinct from l.lot_id
         and package_id is not distinct from l.package_id and owner_id is not distinct from l.owner_id;
    end if;
    delete from inventory.movement_line where id = l.id;
  end loop;
  update inventory.movement set state = 'confirmed' where id = p_movement_id and state in ('reserved','partially_reserved');
end $$;
comment on function inventory.unreserve(bigint) is 'Release the reservations of a stock movement that is not done.';

create function mfg.production_cancel(p_production_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m record;
begin
  perform core.require_row('mfg.production_order', p_production_id, 'write');
  if exists (select 1 from mfg.production_order where id = p_production_id and state = 'done') then
    perform core.fail('production_done', 'a completed production order cannot be cancelled', 'Use mfg.unbuild to reverse it.');
  end if;
  for m in select id from inventory.movement where (production_id = p_production_id or consumed_in_production_id = p_production_id) and state not in ('done','cancelled') loop
    perform inventory.unreserve(m.id);
    update inventory.movement set state = 'cancelled' where id = m.id;
  end loop;
  update mfg.work_order set state = 'cancelled' where production_id = p_production_id and state <> 'done';
  update mfg.production_order set state = 'cancelled' where id = p_production_id;
end $$;
comment on function mfg.production_cancel(bigint) is '@action Cancel a production order that is not done, releasing component reservations. [when state in (draft, confirmed, in_progress)]';

create function mfg.work_order_start(p_work_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare wo mfg.work_order;
begin
  perform core.require_row('mfg.work_order', p_work_order_id, 'write');
  select * into wo from mfg.work_order where id = p_work_order_id for update;
  if wo.state in ('done','cancelled') then perform core.fail('work_order_closed', format('work order is %s', wo.state)); end if;
  if exists (select 1 from mfg.time_log where work_order_id = wo.id and user_id is not distinct from core.uid() and ended_at is null) then return; end if;
  insert into mfg.time_log (work_order_id, work_center_id, user_id) values (wo.id, wo.work_center_id, core.uid());
  update mfg.work_order set state = 'in_progress', started_at = coalesce(started_at, now()) where id = wo.id;
  update mfg.production_order set state = 'in_progress', started_at = coalesce(started_at, now()) where id = wo.production_id and state = 'confirmed';
end $$;
comment on function mfg.work_order_start(bigint) is '@action Start (or resume) working on a work order: opens a time log for the current user. [when state in (pending, ready, in_progress)]';

create function mfg.work_order_stop(p_work_order_id bigint, p_finish boolean default false) returns numeric language plpgsql set app.action = 'on' as $$
declare v_min numeric;
begin
  perform core.require_row('mfg.work_order', p_work_order_id, 'write');
  update mfg.time_log set ended_at = now() where work_order_id = p_work_order_id and ended_at is null and (p_finish or user_id is not distinct from core.uid());
  select coalesce(sum(extract(epoch from ended_at - started_at) / 60.0), 0) into v_min from mfg.time_log where work_order_id = p_work_order_id and loss_type = 'productive';
  update mfg.work_order set actual_minutes = round(v_min, 2),
         state = case when p_finish then 'done' else state end, finished_at = case when p_finish then now() else finished_at end
   where id = p_work_order_id;
  if p_finish then
    update mfg.work_order n set state = 'ready'
      from mfg.work_order cur where cur.id = p_work_order_id and n.production_id = cur.production_id and n.state = 'pending'
       and n.id = (select id from mfg.work_order x where x.production_id = cur.production_id and x.state = 'pending' order by sequence, id limit 1);
  end if;
  return round(v_min, 2);
end $$;
comment on function mfg.work_order_stop(bigint, boolean) is '@action Pause the current user''s work on a work order, or finish the work order (p_finish) which makes the next operation ready. Returns total productive minutes logged.';

create function mfg.replenish(p_variant_id bigint, p_qty numeric, p_unit_id bigint, p_company_id bigint, p_origin text, p_group_key text,
                            p_date timestamptz default now(), p_location_id bigint default null)
returns bigint language plpgsql as $$
declare v_id bigint; v_bom bigint; v_lead numeric;
begin
  v_bom := mfg.find_bom(p_variant_id, p_company_id);
  if v_bom is null then perform core.fail('no_bom', format('no bill of materials to manufacture variant %s', p_variant_id)); end if;
  select lead_days into v_lead from mfg.bom where id = v_bom;
  insert into mfg.production_order (company_id, variant_id, quantity, unit_id, bom_id, dest_location_id, source_location_id, planned_start, deadline_at, origin, warehouse_id)
  select p_company_id, p_variant_id, p_qty, p_unit_id, v_bom, p_location_id, p_location_id, p_date - make_interval(days => v_lead::int), p_date, p_group_key,
         (select warehouse_id from inventory.location where id = p_location_id)
  returning id into v_id;
  perform core.trust_begin(); perform mfg.production_confirm(v_id); perform core.trust_end();
  return v_id;
end $$;
comment on function mfg.replenish(bigint, numeric, bigint, bigint, text, text, timestamptz, bigint) is 'Called by stock rules with action manufacture: creates and confirms a production order for the need. Returns its id.';

create function mfg.unbuild(p_variant_id bigint, p_quantity numeric, p_location_id bigint, p_bom_id bigint default null, p_lot_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_bom bigint; v_company bigint; v_prod bigint; v_mo bigint; c record; v_movement bigint; b mfg.bom; v_unit bigint;
begin
  perform core.require('mfg', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select coalesce(company_id, core.company_id()) into v_company from inventory.location where id = p_location_id;
  v_bom := coalesce(p_bom_id, mfg.find_bom(p_variant_id, v_company));
  if v_bom is null then perform core.fail('no_bom', 'no bill of materials found to unbuild this product'); end if;
  select * into b from mfg.bom where id = v_bom;
  v_prod := inventory.virtual_location('production', v_company);
  insert into mfg.production_order (company_id, kind, state, variant_id, quantity, unit_id, bom_id, source_location_id, dest_location_id, lot_id, name, started_at, finished_at, produced_qty)
  values (v_company, 'unbuild', 'done', p_variant_id, p_quantity, b.unit_id, v_bom, p_location_id, p_location_id, p_lot_id,
          core.next_number('mfg.unbuild', v_company, current_date, 'UB/'), now(), now(), p_quantity) returning id into v_mo;
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, consumed_in_production_id)
  values (v_company, p_variant_id, b.unit_id, p_quantity, 'confirmed', p_location_id, v_prod, v_mo) returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, core.unit_convert(p_quantity, b.unit_id, v_unit), p_lot_id, p_location_id, v_prod);
  perform inventory.movement_done(v_movement);
  for c in select e.*, va.cost from mfg.explode(v_bom, p_quantity, p_variant_id) e join catalog.variant va on va.id = e.variant_id loop
    insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, production_id, unit_cost)
    values (v_company, c.variant_id, c.unit_id, c.quantity, 'confirmed', v_prod, p_location_id, v_mo, c.cost) returning id into v_movement;
    if not exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = c.variant_id and p.tracking <> 'none') then
      perform inventory.movement_done(v_movement);
    end if;
  end loop;
  return v_mo;
end $$;
comment on function mfg.unbuild(bigint, numeric, bigint, bigint, bigint) is '@action Disassemble a quantity of a manufactured product back into its components at a location. Lot-tracked components are left as confirmed stock movements awaiting lot numbers. Returns the unbuild order id.';

create domain mfg.repair_target_state as text check (value in ('confirmed', 'under_repair', 'done', 'cancelled'));
comment on domain mfg.repair_target_state is 'The states a repair order can be moved to by mfg.repair_set_state.';

create function mfg.repair_set_state(p_repair_id bigint, p_state mfg.repair_target_state) returns void language plpgsql set app.action = 'on' as $$
declare r mfg.repair_order; m record; v_prod bigint; v_wh inventory.warehouse;
begin
  perform core.require_row('mfg.repair_order', p_repair_id, 'write');
  select * into r from mfg.repair_order where id = p_repair_id for update;
  if not found then perform core.fail('not_found', 'repair order not found'); end if;
  if (r.state, p_state) not in (('draft','confirmed'),('confirmed','under_repair'),('under_repair','done'),('confirmed','done'),
                                ('draft','cancelled'),('confirmed','cancelled'),('under_repair','cancelled')) then
    perform core.fail('repair_transition', format('cannot go from %s to %s', r.state, p_state));
  end if;
  if p_state = 'confirmed' then
    update mfg.repair_order set name = coalesce(name, core.next_number('mfg.repair', r.company_id, current_date, 'RO/')) where id = r.id;
    for m in select id from inventory.movement where repair_order_id = r.id and state = 'draft' loop
      update inventory.movement set state = 'confirmed' where id = m.id;
      perform inventory.movement_reserve(m.id);
    end loop;
  elsif p_state = 'done' then
    for m in select id from inventory.movement where repair_order_id = r.id and state not in ('done','cancelled') loop
      update inventory.movement set state = 'confirmed' where id = m.id and state = 'draft';
      perform inventory.movement_done(m.id);
    end loop;
  elsif p_state = 'cancelled' then
    for m in select id from inventory.movement where repair_order_id = r.id and state not in ('done','cancelled') loop
      perform inventory.unreserve(m.id);
      update inventory.movement set state = 'cancelled' where id = m.id;
    end loop;
  end if;
  update mfg.repair_order set state = p_state where id = r.id;
  perform core.emit('mfg.repair_order.' || p_state, 'mfg.repair_order', r.id, '{}', r.company_id);
end $$;
comment on function mfg.repair_set_state(bigint, mfg.repair_target_state) is '@action Advance a repair order: confirmed (reserves parts), under_repair, done (consumes/returns parts), or cancelled.';

create view mfg.work_center_load with (security_invoker = true) as
  select w.id as work_center_id, w.name, w.company_id,
         count(wo.id) filter (where wo.state in ('pending','ready')) as open_work_orders,
         coalesce(sum(wo.expected_minutes) filter (where wo.state in ('pending','ready','in_progress')), 0) as open_minutes,
         coalesce((select sum(extract(epoch from coalesce(t.ended_at, now()) - t.started_at)) filter (where t.loss_type = 'productive')
                        / nullif(sum(extract(epoch from coalesce(t.ended_at, now()) - t.started_at)), 0) * 100
                     from mfg.time_log t where t.work_center_id = w.id and t.started_at > now() - interval '30 days'), 0)::numeric(6,2) as oee_30d
    from mfg.work_center w left join mfg.work_order wo on wo.work_center_id = w.id
   group by w.id;
comment on view mfg.work_center_load is 'Open workload and 30-day overall equipment effectiveness per work centre.';

-- =====================================================================
-- Replenishment scheduler (min/max rules) — run from core.job
-- =====================================================================
create function inventory.replenish(p_company_id bigint default null) returns int language plpgsql set app.action = 'on' as $$
declare r record; f record; v_qty numeric; n int := 0;
begin
  perform core.require('inventory', 'write');
  if p_company_id is not null then perform accounting.require_company_access(p_company_id); end if;
  -- the scheduled job runs every company's rules; a user runs those of the request's companies
  for r in select rr.*, p.unit_id from inventory.reorder_rule rr join catalog.variant v on v.id = rr.variant_id join catalog.product p on p.id = v.product_id
            where rr.active and rr.trigger = 'auto' and (rr.snoozed_until is null or rr.snoozed_until < current_date)
              and (p_company_id is null or rr.company_id = p_company_id)
              and (core.is_maintenance() or core.is_trusted() or rr.company_id = any(core.company_ids())) loop
    select * into f from inventory.available(r.variant_id, r.location_id);
    -- include quantities already requested on draft purchase orders
    f.forecast := f.forecast + coalesce((select sum(core.unit_convert(pl.quantity, pl.unit_id, r.unit_id)) from purchasing.purchase_order_line pl
                     join purchasing.purchase_order po on po.id = pl.order_id where pl.variant_id = r.variant_id and po.state in ('draft','sent') and po.company_id = r.company_id), 0);
    continue when f.forecast >= r.min_qty;
    v_qty := ceil((greatest(r.max_qty, r.min_qty) - f.forecast) / r.multiple) * r.multiple;
    continue when v_qty <= 0;
    perform inventory.replenish(r.variant_id, v_qty, r.unit_id, r.location_id, 'Reorder rule', null, r.company_id, null, now(), r.warehouse_id,
                              case when r.route_id is not null then array[r.route_id] else '{}'::bigint[] end);
    n := n + 1;
  end loop;
  perform core.trust_begin(); perform inventory.transfer_confirm(t.id) from inventory.transfer t where t.state = 'draft' and t.origin = 'Reorder rule'
                                and (p_company_id is null or t.company_id = p_company_id)
                                and (core.is_maintenance() or core.is_trusted() or t.company_id = any(core.company_ids())); perform core.trust_end();
  return n;
end $$;
comment on function inventory.replenish(bigint) is '@action Run the min/max reorder rules of the request''s companies (or of p_company_id): for every variant whose forecast is below its minimum, replenish up to the maximum through its supply route (purchase, manufacture or internal transfer). Returns the number of rules triggered. Schedule it with core.job.';
