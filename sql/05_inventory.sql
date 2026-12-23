-- =====================================================================
-- SORlean · 05_inventory — warehouses, locations, stock movements (the ledger),
-- stock levels (the balance, maintained by the database), lots, packages,
-- supply routes/rules, replenishment, delivery carriers, landed costs.
-- =====================================================================

create table inventory.warehouse (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  code       text not null,
  party_id bigint references core.party,
  receipt_steps smallint not null default 1 check (receipt_steps between 1 and 3),
  delivery_steps  smallint not null default 1 check (delivery_steps between 1 and 3),
  root_location_id  bigint,
  stock_location_id bigint,
  input_location_id bigint,
  output_location_id bigint,
  resupplies_by_purchase boolean not null default true,
  resupplies_by_manufacturing boolean not null default true,
  sequence   int not null default 10,
  active     boolean not null default true,
  stock_journal_id bigint references accounting.journal,
  unique (company_id, code)
);
comment on table inventory.warehouse is 'A physical site holding stock. Creating one also creates its locations, transfer types and default supply route (inventory.warehouse_setup).';
comment on column inventory.warehouse.stock_journal_id is 'General journal of the stock valuation entries of the site (inventory.stock_journal): sites with their own journal number and post their stock entries without waiting for each other. Empty: the company setting stock_journal_id, else misc_journal_id.';
comment on column inventory.warehouse.company_id is 'Company operating the site (default: the request''s company).';
comment on column inventory.warehouse.name is 'Name of the site as shown to users (Main warehouse, Antwerp depot).';
comment on column inventory.warehouse.code is 'Short code of the site, unique per company; names its root location and prefixes its transfer numbers (WH/IN/, WH/OUT/).';
comment on column inventory.warehouse.party_id is 'Party carrying the postal address of the site, used on delivery documents; NULL = the company''s own address.';
comment on column inventory.warehouse.receipt_steps is 'Steps goods go through on receipt: 1 straight into stock, 2 through the input location, 3 through input and quality control. Declares the flow; the supply rules of the site carry it out.';
comment on column inventory.warehouse.delivery_steps is 'Steps goods go through on delivery: 1 shipped from stock, 2 picked to the output location then shipped, 3 picked, packed and shipped. Declares the flow; the supply rules of the site carry it out.';
comment on column inventory.warehouse.root_location_id is 'Group location named after the code that holds every location of the site; created with the site.';
comment on column inventory.warehouse.stock_location_id is 'Main internal location where goods are stored and where receipts and deliveries start by default; created with the site.';
comment on column inventory.warehouse.input_location_id is 'Location where goods arrive before being put away, for sites receiving in 2 or 3 steps; NULL = receipts go straight into stock.';
comment on column inventory.warehouse.output_location_id is 'Dock location where picked goods wait to be shipped, for sites delivering in 2 or 3 steps; NULL = deliveries ship from stock.';
comment on column inventory.warehouse.resupplies_by_purchase is 'Needs in the site''s stock may raise purchase orders: a Buy rule is added to its default supply route when the site is created.';
comment on column inventory.warehouse.resupplies_by_manufacturing is 'Needs in the site''s stock may raise production orders. Declares the policy; a manufacture rule on one of its routes carries it out.';
comment on column inventory.warehouse.sequence is 'Display order among the company''s sites (lower first).';
comment on column inventory.warehouse.active is 'False = the site is archived: hidden from lists and choices, its history kept.';

create function inventory.warehouse_stock_journal() returns trigger language plpgsql as $$
begin
  if new.stock_journal_id is not null and not exists (select 1 from accounting.journal where id = new.stock_journal_id and company_id = new.company_id and type = 'general') then
    perform core.fail('stock_journal_invalid', 'a site''s stock journal is a general journal of its company',
                      'Choose a journal of type general of the same company, or leave it empty to use the company''s.', 'stock_journal_id');
  end if;
  return new;
end $$;
create trigger warehouse_stock_journal before insert or update of stock_journal_id, company_id on inventory.warehouse
  for each row execute function inventory.warehouse_stock_journal();

create table inventory.location (
  like core._base including all,
  name       text not null,
  parent_id  bigint references inventory.location,
  path       text not null default '',
  kind       text not null default 'internal' check (kind in ('group','internal','supplier','customer','inventory_loss','production','transit')),
  company_id bigint references core.company default core.company_id(),
  warehouse_id bigint references inventory.warehouse on delete cascade,
  barcode    text unique,
  is_scrap   boolean not null default false,
  removal_strategy text check (removal_strategy in ('fifo','lifo','fefo','closest','least_packages')),
  storage_category_id bigint,
  count_frequency_days int,
  last_counted_on date,
  active     boolean not null default true
);
comment on table inventory.location is 'A place stock can be: shelf (internal), or a virtual counterpart — supplier, customer, inventory loss, production, transit. Moving stock between locations is the only way quantities change.';
comment on column inventory.location.company_id is 'Company whose location it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.location.is_scrap is 'Goods moved here are written off. [label: Scrap location]';
comment on column inventory.location.path is 'Full name from the root, e.g. WH/Stock/Shelf A (server maintained).';
comment on column inventory.location.kind is 'internal = owned stock counted in on-hand; view = grouping node; others are virtual.';
comment on column inventory.location.name is 'Short name of this level (Stock, Shelf A); the full path is kept in path.';
comment on column inventory.location.parent_id is 'Location this one is inside; NULL for a root (a site''s group location or a virtual location). Stock of a location includes its descendants.';
comment on column inventory.location.warehouse_id is 'Site the location belongs to; NULL for the virtual locations (vendors, customers, inventory loss, production, transit), which belong to the company.';
comment on column inventory.location.barcode is 'Code printed on the location''s label and scanned to point at it; unique across locations.';
comment on column inventory.location.removal_strategy is 'Which stock is reserved first from this location: fifo oldest received first, lifo newest first, fefo earliest expiry date first, closest and least_packages are declared but reserve as fifo. NULL = the product category''s strategy, else fifo.';
comment on column inventory.location.storage_category_id is 'Capacity class of the location (maximum weight, mixing policy, capacities).';
comment on column inventory.location.count_frequency_days is 'How often the location is to be counted, in days; NULL = no counting schedule.';
comment on column inventory.location.last_counted_on is 'Date the location was last counted in full, entered by the operator.';
comment on column inventory.location.active is 'False = the location is archived: no longer offered as a source or destination, its history kept.';
create index on inventory.location (parent_id);
alter table inventory.warehouse
  add foreign key (root_location_id) references inventory.location,
  add foreign key (stock_location_id) references inventory.location,
  add foreign key (input_location_id) references inventory.location,
  add foreign key (output_location_id) references inventory.location;

create function inventory.location_path() returns trigger language plpgsql as $$
begin
  new.path := coalesce((select path || '/' from inventory.location where id = new.parent_id), '') || new.name;
  return new;
end $$;
create trigger location_path before insert or update of name, parent_id on inventory.location
  for each row execute function inventory.location_path();

create function inventory.location_tree(p_location_id bigint) returns setof bigint language sql stable as $$
  with recursive t as (select id from inventory.location where id = p_location_id
                       union all select l.id from inventory.location l join t on l.parent_id = t.id)
  select id from t
$$;
comment on function inventory.location_tree(bigint) is 'A location and all its descendants.';

create function inventory.virtual_location(p_kind text, p_company_id bigint default core.company_id()) returns bigint
language plpgsql as $$
declare v_id bigint;
begin
  select id into v_id from inventory.location where kind = p_kind and company_id is not distinct from p_company_id and parent_id is null and not is_scrap order by id limit 1;
  if v_id is null then
    insert into inventory.location (name, kind, company_id)
    values (case p_kind when 'supplier' then 'Vendors' when 'customer' then 'Customers' when 'inventory_loss' then 'Inventory adjustment'
                        when 'production' then 'Production' when 'transit' then 'Transit' else initcap(p_kind) end, p_kind, p_company_id)
    returning id into v_id;
  end if;
  return v_id;
end $$;
comment on function inventory.virtual_location(text, bigint) is 'Get or create the company''s virtual location of a kind (supplier, customer, inventory_loss, production, transit).';

create table inventory.transfer_type (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  warehouse_id bigint references inventory.warehouse on delete cascade,
  name       text not null,
  code       text not null check (code in ('incoming','outgoing','internal','manufacturing','repair','dropship')),
  sequence_prefix text not null,
  default_source_location_id bigint references inventory.location,
  default_dest_location_id   bigint references inventory.location,
  reservation_timing text not null default 'at_confirm' check (reservation_timing in ('at_confirm','manual','by_date')),
  backorder_policy   text not null default 'ask' check (backorder_policy in ('ask','always','never')),
  creates_lots    boolean not null default false,
  uses_existing_lots  boolean not null default true,
  return_type_id bigint references inventory.transfer_type,
  active     boolean not null default true
);
comment on table inventory.transfer_type is 'Kind of stock operation of a warehouse (Receipts, Delivery Orders, Internal Transfers, Manufacturing ...) with default locations and numbering.';
comment on column inventory.transfer_type.company_id is 'Company whose operation type it is (default: the request''s company).';
comment on column inventory.transfer_type.warehouse_id is 'Site the operation type belongs to; deleted with it. NULL = not tied to a site.';
comment on column inventory.transfer_type.name is 'Name shown to operators (Receipts, Delivery Orders, Internal Transfers).';
comment on column inventory.transfer_type.code is 'Nature of the operation: incoming goods received from vendors, outgoing goods delivered to customers, internal moves between the company''s own locations, manufacturing production moves, repair parts of repair orders, dropship vendor to customer without entering stock.';
comment on column inventory.transfer_type.sequence_prefix is 'Prefix of the transfer numbers of this type, e.g. WH/OUT/; each type numbers its transfers on its own, from the prefix, when they are confirmed.';
comment on column inventory.transfer_type.default_source_location_id is 'Location transfers of this type take goods from unless the document says otherwise (vendors for receipts, stock for deliveries).';
comment on column inventory.transfer_type.default_dest_location_id is 'Location transfers of this type bring goods to unless the document says otherwise (stock for receipts, customers for deliveries).';
comment on column inventory.transfer_type.reservation_timing is 'When stock is reserved for transfers of this type: at_confirm as soon as the transfer is confirmed, by_date likewise (meant to wait until the scheduled date nears), manual only when an operator checks availability.';
comment on column inventory.transfer_type.backorder_policy is 'What becomes of quantities not moved when a transfer is validated: ask the operator, always put them on a backorder, never (they are cancelled). Guides the p_create_backorder choice of inventory.transfer_validate.';
comment on column inventory.transfer_type.creates_lots is 'Operators may enter new lot or serial numbers on transfers of this type (lot_name on the lines): receipts and production, not deliveries.';
comment on column inventory.transfer_type.uses_existing_lots is 'Operators may pick from lots already in stock on transfers of this type.';
comment on column inventory.transfer_type.return_type_id is 'Operation type given to a return of a transfer of this type (a delivery returns as a receipt and vice versa); NULL = the same type.';
comment on column inventory.transfer_type.active is 'False = the operation type is archived: no new transfers of this type, existing ones kept.';

create table inventory.lot (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  variant_id bigint not null references catalog.variant,
  name       text not null,
  ref        text,
  expires_on date,
  best_before date,
  note       text,
  unique nulls not distinct (variant_id, name, company_id)
);
comment on table inventory.lot is 'Lot or serial number of a tracked variant.';
comment on column inventory.lot.company_id is 'Company whose lot it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.lot.variant_id is 'Product variant the lot or serial number belongs to; the number is unique per variant and company.';
comment on column inventory.lot.name is 'The lot or serial number itself, as printed on the goods; what is scanned or typed to find it.';
comment on column inventory.lot.ref is 'Reference of the lot outside the company, such as the vendor''s or manufacturer''s batch number.';
comment on column inventory.lot.expires_on is 'Date after which the goods of the lot may no longer be used or sold; the fefo removal strategy reserves the earliest first. NULL = does not expire.';
comment on column inventory.lot.best_before is 'Date up to which the goods keep their full quality, earlier than the expiry date; shown to operators, not used for reservation.';
comment on column inventory.lot.note is 'Free remarks about the lot (quality, origin, inspection).';

create table inventory.package_type (
  like core._base including all,
  name text not null,
  length numeric, width numeric, height numeric,
  base_weight numeric, max_weight numeric,
  barcode text,
  carrier_code text
);
comment on table inventory.package_type is 'Kind of container (pallet, box) with dimensions and capacity.';
comment on column inventory.package_type.name is 'Name of the kind of container (Euro pallet, Carton box).';
comment on column inventory.package_type.length is 'Outer length of the container, in centimetres.';
comment on column inventory.package_type.width is 'Outer width of the container, in centimetres.';
comment on column inventory.package_type.height is 'Outer height of the container, in centimetres.';
comment on column inventory.package_type.base_weight is 'Weight of the empty container, in kilograms.';
comment on column inventory.package_type.max_weight is 'Heaviest load the container may carry, in kilograms; NULL = no limit.';
comment on column inventory.package_type.barcode is 'Code printed on containers of this kind and scanned to identify the kind.';
comment on column inventory.package_type.carrier_code is 'Code the shipping carrier uses for this kind of packaging, sent when a shipment is declared to a provider; NULL = none.';

create table inventory.package (
  like core._base including all,
  name       text not null unique,
  package_type_id bigint references inventory.package_type,
  parent_id  bigint references inventory.package,
  location_id bigint references inventory.location,
  company_id bigint references core.company default core.company_id(),
  shipping_weight numeric,
  tracking_ref text
);
comment on table inventory.package is 'A physical container holding stock (may be nested).';
comment on column inventory.package.company_id is 'Company whose package it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.package.name is 'Identifier of the package as printed on its label and scanned; unique across packages.';
comment on column inventory.package.package_type_id is 'Kind of container (pallet, box) the package is; NULL = unspecified.';
comment on column inventory.package.parent_id is 'Package this one is packed inside (a box on a pallet); NULL = top-level package.';
comment on column inventory.package.location_id is 'Location where the package currently is; NULL = unknown or shipped.';
comment on column inventory.package.shipping_weight is 'Weight of the package as declared to the carrier, contents included, in kilograms; NULL = not weighed.';
comment on column inventory.package.tracking_ref is 'Tracking number the carrier gave this parcel; NULL = not shipped by a carrier.';

create table inventory.stock_level (
  like core._base including all,
  company_id  bigint not null references core.company,
  variant_id  bigint not null references catalog.variant,
  location_id bigint not null references inventory.location,
  lot_id      bigint references inventory.lot,
  package_id  bigint references inventory.package,
  owner_id    bigint references core.party,
  quantity    numeric not null default 0,
  reserved_qty numeric not null default 0 check (reserved_qty >= 0),
  received_at     timestamptz not null default now(),
  counted_qty numeric,
  count_due_on date,
  count_user_id bigint references core.app_user,
  unique nulls not distinct (variant_id, location_id, lot_id, package_id, owner_id)
);
comment on table inventory.stock_level is 'Current stock balance: quantity of a variant at a location (per lot/package/owner), in the product''s unit. Maintained by stock movements — never write quantity directly; use inventory.adjust to correct a count.';
comment on column inventory.stock_level.quantity is '[action-only] On-hand quantity, maintained by stock movements (inventory.adjust to correct a count).';
comment on column inventory.stock_level.reserved_qty is '[action-only] Part of quantity reserved for confirmed stock movements (server maintained).';
comment on column inventory.stock_level.owner_id is 'Party owning the goods when held in consignment; NULL = the company.';
comment on column inventory.stock_level.counted_qty is 'Quantity entered during a stock count, applied by inventory.apply_count.';
comment on column inventory.stock_level.company_id is 'Company whose stock the balance is.';
comment on column inventory.stock_level.variant_id is 'Product variant counted by the balance.';
comment on column inventory.stock_level.location_id is 'Internal or transit location holding the stock; one balance per variant, location, lot, package and owner.';
comment on column inventory.stock_level.lot_id is 'Lot or serial number of the stock; NULL for untracked products.';
comment on column inventory.stock_level.package_id is 'Package the stock is in; NULL = loose stock.';
comment on column inventory.stock_level.received_at is 'When this balance was opened (first receipt of the variant, lot and package at the location); orders fifo and lifo reservation.';
comment on column inventory.stock_level.count_due_on is 'Date the next count of this balance is due; cleared when the count is applied (inventory.adjust). NULL = none planned.';
comment on column inventory.stock_level.count_user_id is 'Operator who last scanned a count on this balance (inventory.count_scan); cleared when the count is applied or thrown away.';
create index on inventory.stock_level (location_id);

create table inventory.supply_route (
  like core._base including all,
  name       text not null,
  company_id bigint references core.company default core.company_id(),
  selectable_on text[] not null default '{product}',
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table inventory.supply_route is 'A named chain of rules describing how goods flow (deliver in 2 steps, buy, manufacture, dropship, to-order ...).';
comment on column inventory.supply_route.company_id is 'Company whose route it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.supply_route.name is 'Name of the route as shown when choosing it (Pick then ship, Dropship, Make to order).';
comment on column inventory.supply_route.selectable_on is 'Where the route can be chosen: product (switched on per product, inventory.product_supply_route), warehouse (a default route of a site, inventory.warehouse_supply_route). A route can also be forced on a sales order line.';
comment on column inventory.supply_route.sequence is 'Display order (lower first); which rule serves a need is decided by the rules'' own sequence.';
comment on column inventory.supply_route.active is 'False = the route is switched off: its rules are ignored when a need is replenished.';

create table inventory.supply_rule (
  like core._base including all,
  route_id   bigint not null references inventory.supply_route on delete cascade,
  name       text not null,
  action     text not null check (action in ('pull','push','buy','manufacture')),
  source_location_id bigint references inventory.location,
  dest_location_id   bigint not null references inventory.location,
  transfer_type_id  bigint references inventory.transfer_type,
  supply_method text not null default 'from_stock' check (supply_method in ('from_stock','to_order','stock_then_order')),
  delay_days int not null default 0,
  auto_validate boolean not null default false,
  warehouse_id bigint references inventory.warehouse on delete cascade,
  company_id bigint references core.company,
  sequence   int not null default 20,
  active     boolean not null default true
);
comment on table inventory.supply_rule is 'One step of a supply route. pull: a need at dest_location is served by a stock movement from source_location (from_stock = take from stock, to_order = trigger a further need at the source). buy / manufacture: the need creates a purchase order / production order. push: goods arriving at source_location are forwarded to dest_location.';
comment on column inventory.supply_rule.route_id is 'Supply route the rule is a step of; deleted with it.';
comment on column inventory.supply_rule.name is 'Name describing the step (WH: Stock → Customers, Buy, Make).';
comment on column inventory.supply_rule.action is 'What serves the need: pull a stock movement from source_location to dest_location, buy a purchase order delivered to dest_location, manufacture a production order for dest_location, push forward goods arriving at source_location (declared; push rules are not applied yet).';
comment on column inventory.supply_rule.source_location_id is 'Location a pull rule takes the goods from, where a to-order need is raised in turn; NULL for buy and manufacture rules.';
comment on column inventory.supply_rule.dest_location_id is 'Location the rule brings goods to; the rule serves a need at this location or at any location inside it.';
comment on column inventory.supply_rule.transfer_type_id is 'Operation type of the transfer a pull rule creates, or of the receipt of the purchase order a buy rule raises (a dropship type delivers to the customer directly).';
comment on column inventory.supply_rule.supply_method is 'Where a pull rule finds the goods: from_stock reserves what the source holds; to_order raises a further need at the source and the movement waits for it; stock_then_order takes from stock while the source has enough available, else to order.';
comment on column inventory.supply_rule.delay_days is 'Lead time of the step, in days: its movement is scheduled that many days before the date the need is wanted.';
comment on column inventory.supply_rule.auto_validate is 'The transfer this rule creates is meant to be validated as soon as it is ready. Declared on the rule; the database does not validate it on its own yet.';
comment on column inventory.supply_rule.warehouse_id is 'Site the rule belongs to; deleted with it. NULL = not tied to a site.';
comment on column inventory.supply_rule.company_id is 'Company whose rule it is; NULL = shared by every company.';
comment on column inventory.supply_rule.sequence is 'Order in which candidate rules are tried for a need (lower first), after routes forced on the line and the product''s routes have had priority over the site''s.';
comment on column inventory.supply_rule.active is 'False = the rule is switched off and never serves a need.';

create table inventory.product_supply_route (
  product_id bigint not null references catalog.product on delete cascade,
  route_id   bigint not null references inventory.supply_route on delete cascade,
  primary key (product_id, route_id)
);
comment on table inventory.product_supply_route is 'Supply routes enabled on a product (in addition to its warehouse''s default supply routes).';
comment on column inventory.product_supply_route.product_id is 'Product the route is switched on for; its rules are tried before the site''s default routes.';
comment on column inventory.product_supply_route.route_id is 'Supply route enabled on the product.';

create table inventory.warehouse_supply_route (
  warehouse_id bigint not null references inventory.warehouse on delete cascade,
  route_id     bigint not null references inventory.supply_route on delete cascade,
  primary key (warehouse_id, route_id)
);
comment on table inventory.warehouse_supply_route is 'Default supply routes of a warehouse.';
comment on column inventory.warehouse_supply_route.warehouse_id is 'Site the route is a default of; needs in the site fall back to it when no forced or product route serves them.';
comment on column inventory.warehouse_supply_route.route_id is 'Default supply route of the site.';

create table inventory.carrier (
  like core._base including all,
  name       text not null,
  company_id bigint references core.company default core.company_id(),
  pricing    text not null default 'fixed' check (pricing in ('fixed','rules','provider')),
  provider   text,
  provider_config jsonb not null default '{}',
  variant_id bigint references catalog.variant,
  fixed_price numeric not null default 0,
  margin_percent numeric not null default 0,
  free_above  numeric,
  country_ids bigint[] not null default '{}',
  zip_prefixes text[] not null default '{}',
  max_weight numeric,
  tracking_url text,
  is_pickup  boolean not null default false,
  is_published boolean not null default false,
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table inventory.carrier is 'Shipping method and how its price is computed: fixed, by rules (carrier_rate) or by an external provider (DHL, UPS, FedEx, Sendcloud ...). variant_id is the service product invoiced.';
comment on column inventory.carrier.company_id is 'Company whose carrier it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.carrier.is_pickup is 'The customer collects the order; nothing is shipped. [label: In-store pickup]';
comment on column inventory.carrier.name is 'Name of the shipping method as shown to customers and operators (Standard delivery, Express courier).';
comment on column inventory.carrier.pricing is 'How the shipping price is found: fixed the fixed_price, rules the first matching carrier_rate, provider asked from the external provider (inventory.carrier_price then returns NULL).';
comment on column inventory.carrier.provider is 'External shipping provider the method is integrated with (DHL, UPS, FedEx, Sendcloud ...) when pricing is provider; NULL when priced internally.';
comment on column inventory.carrier.provider_config is 'Account and connection settings of the external provider, as a JSON object; empty when there is none.';
comment on column inventory.carrier.variant_id is 'Service product put on the order as the delivery line and invoiced; required to set a carrier on a sales order.';
comment on column inventory.carrier.fixed_price is 'Price of one shipment when pricing is fixed, in the company''s currency, before margin_percent.';
comment on column inventory.carrier.margin_percent is 'Percentage (0-100) added to the computed price, fixed or by rules: price x (1 + margin / 100).';
comment on column inventory.carrier.free_above is 'Order total, taxes included and in the company''s currency, from which shipping costs nothing; NULL = never free.';
comment on column inventory.carrier.country_ids is 'Countries the method ships to; empty = everywhere.';
comment on column inventory.carrier.zip_prefixes is 'Beginnings of the postcodes the method ships to (1000, 20, B-); empty = every postcode.';
comment on column inventory.carrier.max_weight is 'Heaviest shipment the method takes, in kilograms; NULL = no limit. Declared for choosing a carrier, not checked by the price computation.';
comment on column inventory.carrier.tracking_url is 'Web address of the carrier''s parcel tracking page, into which the transfer''s tracking_ref is put to build the link shown to the customer; NULL = no tracking.';
comment on column inventory.carrier.is_published is 'Offered to customers at the website checkout; unpublished methods are chosen by staff only.';
comment on column inventory.carrier.sequence is 'Order in which shipping methods are offered (lower first).';
comment on column inventory.carrier.active is 'False = the method is archived: no longer offered, past shipments kept.';

create table inventory.carrier_rate (
  like core._base including all,
  carrier_id bigint not null references inventory.carrier on delete cascade,
  sequence   int not null default 10,
  variable   text not null default 'weight' check (variable in ('weight','volume','price','quantity')),
  max_value  numeric not null,
  base_price numeric not null default 0,
  factor     numeric not null default 0,
  factor_variable text not null default 'weight' check (factor_variable in ('weight','volume','price','quantity'))
);
comment on table inventory.carrier_rate is 'Rate rule: when variable <= max_value, price = base_price + factor x factor_variable. First matching rule by sequence applies.';
comment on column inventory.carrier_rate.carrier_id is 'Shipping method the rate rule belongs to; deleted with it.';
comment on column inventory.carrier_rate.sequence is 'Order in which the rules of the method are tried (lower first); the first whose variable is within max_value gives the price.';
comment on column inventory.carrier_rate.variable is 'Measure of the shipment compared with max_value: weight in kilograms, volume in the unit product volumes are kept in, price the order total taxes included, quantity the number of units.';
comment on column inventory.carrier_rate.max_value is 'The rule applies while the shipment''s variable is at most this, in that variable''s unit.';
comment on column inventory.carrier_rate.base_price is 'Fixed part of the price, in the company''s currency, before the method''s margin.';
comment on column inventory.carrier_rate.factor is 'Price per unit of factor_variable, in the company''s currency, added to base_price; 0 = flat price.';
comment on column inventory.carrier_rate.factor_variable is 'Measure the factor multiplies: weight in kilograms, volume, price the order total, or quantity the number of units.';

create table inventory.batch (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  kind       text not null default 'batch' check (kind in ('batch','wave')),
  owner_id   bigint references core.app_user,
  transfer_type_id bigint references inventory.transfer_type,
  scheduled_at timestamptz,
  state      text not null default 'draft' check (state in ('draft','in_progress','done','cancelled')),
  vehicle_id bigint,
  dock       text
);
comment on table inventory.batch is 'Group of transfers processed together by one operator (batch or wave processing).';
comment on column inventory.batch.company_id is 'Company whose batch it is (default: the request''s company).';
comment on column inventory.batch.name is 'Name or number of the batch as given to the operator.';
comment on column inventory.batch.kind is 'batch: whole transfers handed together to one operator; wave: the lines of several transfers grouped for one pass through the warehouse.';
comment on column inventory.batch.owner_id is 'Operator the batch is assigned to.';
comment on column inventory.batch.transfer_type_id is 'Operation type of the transfers grouped (deliveries, internal transfers); NULL = mixed.';
comment on column inventory.batch.scheduled_at is 'When the batch is planned to be processed.';
comment on column inventory.batch.state is 'draft being put together, in_progress handed to the operator, done every transfer processed, or cancelled. Set by the operator; the transfers keep their own states.';
comment on column inventory.batch.vehicle_id is 'Company vehicle that takes the goods of the batch on its round; NULL = none.';
comment on column inventory.batch.dock is 'Loading dock or door where the batch is prepared or loaded.';

create table inventory.transfer (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  transfer_type_id bigint not null references inventory.transfer_type,
  state      text not null default 'draft' check (state in ('draft','waiting','ready','done','cancelled')),
  party_id bigint references core.party,
  source_location_id bigint not null references inventory.location,
  dest_location_id   bigint not null references inventory.location,
  scheduled_at timestamptz not null default now(),
  deadline_at  timestamptz,
  done_at      timestamptz,
  origin     text,
  group_key  text,
  priority   smallint not null default 0 check (priority in (0,1)),
  ship_policy text not null default 'partial' check (ship_policy in ('partial','complete')),
  backorder_of_id bigint references inventory.transfer,
  return_of_id    bigint references inventory.transfer,
  owner_id   bigint references core.app_user,
  batch_id   bigint references inventory.batch on delete set null,
  carrier_id bigint references inventory.carrier,
  tracking_ref text,
  shipping_weight numeric,
  carrier_price numeric,
  note       text,
  signed_by  text,
  accounting_date date
);
comment on column inventory.transfer.accounting_date is 'Date the stock value of this transfer is booked at (perpetual valuation). Empty: the day it is validated. A date in a locked period is booked on the first open day.';
comment on table inventory.transfer is 'A stock operation document: receipt, delivery order, internal transfer. Holds stock movements; validated as a whole. | flags: audited';
comment on column inventory.transfer.state is '[action-only] draft -> waiting (stock missing) / ready (reserved) -> done, or cancelled. Use inventory.transfer_confirm / transfer_validate / transfer_cancel.';
comment on column inventory.transfer.group_key is 'Replenishment group: stock movements created for the same source document share it.';
comment on column inventory.transfer.owner_id is 'Responsible operator.';
comment on column inventory.transfer.company_id is 'Company whose stock operation it is (default: the request''s company).';
comment on column inventory.transfer.name is 'Number of the transfer (WH/OUT/00012), taken from the operation type''s prefix when it is confirmed; NULL while draft.';
comment on column inventory.transfer.transfer_type_id is 'Operation type: receipt, delivery, internal transfer, manufacturing ... with its defaults and numbering.';
comment on column inventory.transfer.party_id is 'Customer the goods go to or vendor they come from; NULL for internal operations.';
comment on column inventory.transfer.source_location_id is 'Location the goods leave; lines may name an exact location inside it.';
comment on column inventory.transfer.dest_location_id is 'Location the goods go to; lines may name an exact location inside it (putaway).';
comment on column inventory.transfer.scheduled_at is 'When the operation is planned; for a replenishment, the date the goods are wanted less the rule''s delay.';
comment on column inventory.transfer.deadline_at is 'Latest moment the operation must be done by, promised to the customer or needed by production; NULL = none.';
comment on column inventory.transfer.done_at is 'When the transfer was validated; NULL until then.';
comment on column inventory.transfer.origin is 'Reference of the document that caused the transfer (sales order, purchase order, production order number, Return of ...).';
comment on column inventory.transfer.priority is '0 normal, 1 urgent: shown first to operators.';
comment on column inventory.transfer.ship_policy is 'partial: ready as soon as part of the goods is reserved, the rest can follow on a backorder; complete: ready only when every movement is fully reserved, so everything ships at once.';
comment on column inventory.transfer.backorder_of_id is 'Transfer this one carries the remaining quantities of, created when that transfer was validated in part.';
comment on column inventory.transfer.return_of_id is 'Done transfer this one sends back (customer return or return to vendor), created by inventory.transfer_return.';
comment on column inventory.transfer.batch_id is 'Batch or wave the transfer is processed in; NULL = on its own.';
comment on column inventory.transfer.carrier_id is 'Shipping method the goods are sent with; NULL = none or collected.';
comment on column inventory.transfer.tracking_ref is 'Tracking number the carrier gave the shipment, shown to the customer through the carrier''s tracking page.';
comment on column inventory.transfer.shipping_weight is 'Weight of the shipment as declared to the carrier, in kilograms; NULL = not weighed.';
comment on column inventory.transfer.carrier_price is 'What the carrier charges for this shipment, a total in the company''s currency, as quoted or invoiced; entered by the operator.';
comment on column inventory.transfer.note is 'Free remarks for the operators or printed on the delivery slip.';
comment on column inventory.transfer.signed_by is 'Name of the person who signed for the goods on delivery; NULL = not signed.';
create index on inventory.transfer (company_id, state, scheduled_at);
create index on inventory.transfer (group_key);

create table inventory.movement (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  transfer_id bigint references inventory.transfer on delete cascade,
  variant_id bigint not null references catalog.variant,
  unit_id     bigint not null references core.unit,
  demand_qty numeric not null default 0 check (demand_qty >= 0),
  done_qty   numeric not null default 0,
  state      text not null default 'draft' check (state in ('draft','waiting','confirmed','partially_reserved','reserved','done','cancelled')),
  source_location_id bigint not null references inventory.location,
  dest_location_id   bigint not null references inventory.location,
  scheduled_at timestamptz not null default now(),
  done_at    timestamptz,
  description text,
  origin     text,
  group_key  text,
  party_id bigint references core.party,
  supply_method text not null default 'from_stock' check (supply_method in ('from_stock','to_order')),
  rule_id    bigint references inventory.supply_rule,
  unit_cost  numeric,
  value      numeric,
  is_scrap   boolean not null default false,
  is_inventory boolean not null default false,
  returned_movement_id bigint references inventory.movement,
  reason     text,
  journal_entry_id bigint references accounting.journal_entry
);
comment on table inventory.movement is 'Planned or executed movement of one variant between two locations — the stock ledger. state done rows are immutable history; stock levels are derived from them.';
comment on column inventory.movement.is_inventory is 'The movement corrects stock after a count. [label: Inventory adjustment]';
comment on column inventory.movement.is_scrap is 'The movement writes goods off. [label: Scrapped]';
comment on column inventory.movement.state is '[action-only] draft -> confirmed/waiting -> partially_reserved/reserved -> done, or cancelled.';
comment on column inventory.movement.demand_qty is 'Quantity to move, in unit_id.';
comment on column inventory.movement.done_qty is 'Quantity actually moved, in unit_id (server computed from movement lines when done).';
comment on column inventory.movement.unit_cost is 'Unit cost in company currency for valuation (incoming: purchase price; outgoing: variant cost at that time).';
comment on column inventory.movement.value is 'Stock value moved in company currency (server computed).';
comment on column inventory.movement.company_id is 'Company whose stock moves (default: the request''s company).';
comment on column inventory.movement.transfer_id is 'Transfer the movement is a line of; deleted with it. NULL for movements done on their own: adjustments, scrap, production.';
comment on column inventory.movement.variant_id is 'Product variant moved.';
comment on column inventory.movement.unit_id is 'Unit of demand_qty and done_qty, the document''s unit; stock itself is kept in the product unit.';
comment on column inventory.movement.source_location_id is 'Location the goods leave; lines give the exact location inside it.';
comment on column inventory.movement.dest_location_id is 'Location the goods go to; lines give the exact location inside it after putaway.';
comment on column inventory.movement.scheduled_at is 'When the movement is planned; for a replenishment, the date the goods are wanted less the rule''s delay.';
comment on column inventory.movement.done_at is 'When the movement was executed; NULL until done.';
comment on column inventory.movement.description is 'Text shown for the movement, usually the line of the source document (sales order line, component).';
comment on column inventory.movement.origin is 'Reference of the document that caused the movement (order or production order number, Reorder rule).';
comment on column inventory.movement.group_key is 'Replenishment group: movements created for the same source document share it (sales.sales_order:12), and chained needs find each other by it.';
comment on column inventory.movement.party_id is 'Customer the goods go to or vendor they come from; NULL for internal movements.';
comment on column inventory.movement.supply_method is 'from_stock: reserves what the source location holds; to_order: a further need was raised at the source and this movement waits for it to be done.';
comment on column inventory.movement.rule_id is 'Supply rule that created the movement through a route; NULL when made by hand, by an adjustment or by a return.';
comment on column inventory.movement.returned_movement_id is 'Done movement this one sends back, on a return transfer; the quantity returned may not exceed what that movement moved.';
comment on column inventory.movement.reason is 'Why stock was adjusted or scrapped, given to inventory.adjust or inventory.scrap (Stock count, damaged, expired).';
comment on column inventory.movement.journal_entry_id is 'Stock valuation entry the movement posted (perpetual valuation); NULL for moves inside the company or periodic categories.';
create index on inventory.movement (transfer_id);
create index on inventory.movement (variant_id, state);
create index on inventory.movement (group_key);

create table inventory.movement_link (
  from_movement_id bigint not null references inventory.movement on delete cascade,
  to_movement_id   bigint not null references inventory.movement on delete cascade,
  primary key (from_movement_id, to_movement_id)
);
comment on table inventory.movement_link is 'Chains stock movements of a multi-step flow: to_movement waits for from_movement to be done.';
comment on column inventory.movement_link.from_movement_id is 'Upstream step that must be done first (the pick before the shipment).';
comment on column inventory.movement_link.to_movement_id is 'Downstream step that waits; its reservation is attempted again when the upstream movement is done.';

create table inventory.movement_line (
  like core._base including all,
  movement_id    bigint not null references inventory.movement on delete cascade,
  company_id bigint not null references core.company,
  variant_id bigint not null references catalog.variant,
  quantity   numeric not null check (quantity >= 0),
  lot_id     bigint references inventory.lot,
  lot_name   text,
  package_id bigint references inventory.package,
  result_package_id bigint references inventory.package,
  owner_id   bigint references core.party,
  source_location_id bigint not null references inventory.location,
  dest_location_id   bigint not null references inventory.location,
  picked     boolean not null default false,
  is_reserved boolean not null default false,
  done_at    timestamptz
);
comment on table inventory.movement_line is 'Detail of a stock movement: which lot/package from which exact location to which exact location, in the product''s unit. Created by reservation; operators set picked or add lines. lot_name creates the lot on validation.';
comment on column inventory.movement_line.quantity is 'Quantity in the product unit.';
comment on column inventory.movement_line.is_reserved is 'Server set: this line holds a reservation on the source stock level.';
comment on column inventory.movement_line.movement_id is 'Stock movement the line details; deleted with it.';
comment on column inventory.movement_line.company_id is 'Company whose stock the line moves.';
comment on column inventory.movement_line.variant_id is 'Product variant moved, the movement''s.';
comment on column inventory.movement_line.lot_id is 'Lot or serial number taken or received; NULL for untracked products or until lot_name creates it.';
comment on column inventory.movement_line.lot_name is 'Lot or serial number typed by the operator for goods received or produced; the lot is created with this name when the movement is done.';
comment on column inventory.movement_line.package_id is 'Package the goods are taken from at the source; NULL = loose stock.';
comment on column inventory.movement_line.result_package_id is 'Package the goods are put into at the destination; NULL = they stay in package_id, or loose.';
comment on column inventory.movement_line.owner_id is 'Party owning the goods when held in consignment; NULL = the company.';
comment on column inventory.movement_line.source_location_id is 'Exact location the goods are taken from, inside the movement''s source.';
comment on column inventory.movement_line.dest_location_id is 'Exact location the goods are put, inside the movement''s destination, chosen by the putaway rules.';
comment on column inventory.movement_line.picked is 'The operator confirmed this line (scanned or ticked); when any line of a movement is picked, validating moves the picked lines only and drops the others.';
comment on column inventory.movement_line.done_at is 'When the line was moved, set when the movement is done; NULL until then.';
create index on inventory.movement_line (movement_id);
create index on inventory.movement_line (lot_id);

create table inventory.reorder_rule (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  variant_id  bigint not null references catalog.variant,
  warehouse_id bigint not null references inventory.warehouse,
  location_id bigint not null references inventory.location,
  min_qty     numeric not null default 0,
  max_qty     numeric not null default 0,
  multiple    numeric not null default 1 check (multiple > 0),
  trigger     text not null default 'auto' check (trigger in ('auto','manual')),
  route_id    bigint references inventory.supply_route,
  supplier_price_id bigint references catalog.supplier_price,
  snoozed_until date,
  active      boolean not null default true,
  unique (variant_id, location_id)
);
comment on table inventory.reorder_rule is 'Min/max replenishment rule: when the forecast at location drops below min_qty, replenish up to max_qty (inventory.replenish).';
comment on column inventory.reorder_rule.company_id is 'Company whose rule it is (default: the request''s company).';
comment on column inventory.reorder_rule.variant_id is 'Product variant kept in stock by the rule; one rule per variant and location.';
comment on column inventory.reorder_rule.warehouse_id is 'Site the rule replenishes; its default routes serve the need when the rule names no route.';
comment on column inventory.reorder_rule.location_id is 'Location whose forecast is watched (with the locations inside it) and where the goods are brought.';
comment on column inventory.reorder_rule.min_qty is 'Forecast quantity, in the product unit, below which the rule replenishes.';
comment on column inventory.reorder_rule.max_qty is 'Quantity, in the product unit, the forecast is brought back up to; at least min_qty.';
comment on column inventory.reorder_rule.multiple is 'The replenished quantity is rounded up to a multiple of this, in the product unit (pack of 12 = 12).';
comment on column inventory.reorder_rule.trigger is 'auto: run by the scheduled job inventory.replenish(); manual: skipped by the scheduler, replenished by hand.';
comment on column inventory.reorder_rule.route_id is 'Supply route forced for the replenishment; NULL = the product''s routes, then the site''s default routes.';
comment on column inventory.reorder_rule.supplier_price_id is 'Preferred vendor price to buy from. Recorded on the rule; purchasing.replenish currently picks the vendor with purchasing.vendor_price.';
comment on column inventory.reorder_rule.snoozed_until is 'The scheduler ignores the rule up to and including this date; NULL = not snoozed.';
comment on column inventory.reorder_rule.active is 'False = the rule is switched off and never replenishes.';

create table inventory.putaway_rule (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  in_location_id  bigint not null references inventory.location,
  out_location_id bigint not null references inventory.location,
  variant_id  bigint references catalog.variant,
  category_id bigint references catalog.category,
  package_type_id bigint references inventory.package_type,
  storage_category_id bigint,
  sequence    int not null default 10
);
comment on table inventory.putaway_rule is 'Where to store incoming goods: products of a variant/category arriving at in_location go to out_location.';
comment on column inventory.putaway_rule.company_id is 'Company whose rule it is (default: the request''s company).';
comment on column inventory.putaway_rule.in_location_id is 'Location goods arrive at: the rule applies to movement lines whose destination is this location.';
comment on column inventory.putaway_rule.out_location_id is 'Location the goods are actually stored in, written on the movement line instead.';
comment on column inventory.putaway_rule.variant_id is 'Product variant the rule applies to; NULL = any. A variant rule beats a category rule, which beats a generic one.';
comment on column inventory.putaway_rule.category_id is 'Product category the rule applies to; NULL = any.';
comment on column inventory.putaway_rule.package_type_id is 'Kind of package the rule is meant for; declared, not yet used to pick the rule.';
comment on column inventory.putaway_rule.storage_category_id is 'Capacity class the goods are meant for; declared, not yet used to pick the rule.';
comment on column inventory.putaway_rule.sequence is 'Order among rules of equal specificity (lower first).';

create table inventory.storage_category (
  like core._base including all,
  name text not null,
  max_weight numeric,
  mixing text not null default 'mixed' check (mixing in ('empty','same','mixed')),
  capacities jsonb not null default '[]'
);
comment on table inventory.storage_category is 'Capacity class of locations: maximum weight, mixing policy and per-product or per-package-type capacities.';
comment on column inventory.storage_category.name is 'Name of the capacity class (Heavy pallets, Small parts).';
comment on column inventory.storage_category.max_weight is 'Heaviest total load a location of this class may hold, in kilograms; NULL = no limit.';
comment on column inventory.storage_category.mixing is 'What may share a location of this class: empty only goods put in an empty location, same only one product at a time, mixed anything together.';
comment on column inventory.storage_category.capacities is 'JSON array of what fits in one location of this class, per product variant or package type (a variant_id or package_type_id with a quantity); empty = no limit. Declared; not checked when stock is put away.';
alter table inventory.location add foreign key (storage_category_id) references inventory.storage_category;
alter table inventory.putaway_rule add foreign key (storage_category_id) references inventory.storage_category;

create table inventory.landed_cost (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  date       date not null default current_date,
  state      text not null default 'draft' check (state in ('draft','done','cancelled')),
  transfer_ids bigint[] not null default '{}',
  vendor_bill_id bigint references accounting.journal_entry,
  journal_entry_id bigint references accounting.journal_entry
);
comment on table inventory.landed_cost is 'Extra costs (freight, duties, insurance) spread over received goods to raise their stock value.';
comment on column inventory.landed_cost.state is '[action-only] draft -> done (inventory.landed_cost_validate).';
comment on column inventory.landed_cost.company_id is 'Company whose stock takes the costs (default: the request''s company).';
comment on column inventory.landed_cost.name is 'Number of the landed cost (LC/...), given when it is validated; NULL while draft.';
comment on column inventory.landed_cost.date is 'Date the costs are booked at; moved to the first open day when that period is locked.';
comment on column inventory.landed_cost.transfer_ids is 'Receipts whose done stock movements share the costs.';
comment on column inventory.landed_cost.vendor_bill_id is 'Vendor bill (freight, duties, insurance) the costs come from; NULL when entered without a bill.';

create table inventory.landed_cost_line (
  like core._base including all,
  landed_cost_id bigint not null references inventory.landed_cost on delete cascade,
  name       text not null,
  variant_id bigint references catalog.variant,
  amount     numeric not null,
  allocation_basis text not null default 'by_value' check (allocation_basis in ('equal','by_quantity','by_value','by_weight','by_volume')),
  account_id bigint references accounting.account
);
comment on table inventory.landed_cost_line is 'One cost to allocate and the key used to split it across the received stock movements.';
comment on column inventory.landed_cost.journal_entry_id is 'Entry booking the cost into stock (perpetual valuation), set by inventory.landed_cost_validate.';
comment on column inventory.landed_cost_line.account_id is 'Account the cost was booked to on the vendor bill (e.g. freight to allocate); credited when the cost moves into stock (perpetual valuation).';
comment on column inventory.landed_cost_line.landed_cost_id is 'Landed cost the line belongs to; deleted with it.';
comment on column inventory.landed_cost_line.name is 'What the cost is (Freight and insurance, Import duties), shown on the valuation layers and the entry.';
comment on column inventory.landed_cost_line.variant_id is 'Service product the cost was bought as, e.g. the freight product of the vendor bill; NULL = none.';
comment on column inventory.landed_cost_line.amount is 'Total amount to spread over the received goods, in the company''s currency.';
comment on column inventory.landed_cost_line.allocation_basis is 'How the amount is split across the movements: equal the same share each, by_quantity in proportion to the quantity received, by_value to the stock value received, by_weight to quantity x product weight, by_volume to quantity x product volume.';

create table inventory.valuation_layer (
  like core._base including all,
  company_id bigint not null references core.company,
  variant_id bigint not null references catalog.variant,
  date       date not null,
  kind       text not null check (kind in ('in','out','landed_cost','price_difference','opening')),
  quantity   numeric not null default 0,
  value      numeric not null,
  remaining_qty   numeric not null default 0,
  remaining_value numeric not null default 0,
  movement_id      bigint references inventory.movement,
  landed_cost_id   bigint references inventory.landed_cost,
  bill_id          bigint references accounting.journal_entry,
  journal_entry_id bigint references accounting.journal_entry,
  description text
);
comment on table inventory.valuation_layer is 'The stock valuation subledger: every change in the value of a company''s stock, one row per movement in or out, landed cost and vendor-bill price difference. The value of stock at a date is the sum of value up to that date; accounting.stock_valuation_check compares it with the stock accounts. Written by the stock actions only.';
comment on column inventory.valuation_layer.date is 'Accounting date of the change (the transfer''s or production order''s accounting date, moved to the first open day when its period is locked).';
comment on column inventory.valuation_layer.kind is 'in: goods entering company stock; out: goods leaving it; landed_cost and price_difference: value added to goods still on hand; opening: stock on hand when valuation layers were introduced.';
comment on column inventory.valuation_layer.quantity is 'Quantity in the product unit: positive in, negative out, zero for a value-only change.';
comment on column inventory.valuation_layer.value is '[action-only] Value in company currency: positive raises stock value, negative lowers it.';
comment on column inventory.valuation_layer.remaining_qty is 'For layers in: quantity of this layer still on hand, consumed oldest first.';
comment on column inventory.valuation_layer.remaining_value is 'For layers in: value of what is still on hand (the cost of the next units out under FIFO).';
comment on column inventory.valuation_layer.bill_id is 'Vendor bill or credit note whose difference with the order price this layer books.';
comment on column inventory.valuation_layer.journal_entry_id is 'Entry booking this change in the stock account (perpetual valuation).';
comment on column inventory.valuation_layer.company_id is 'Company whose stock value changes.';
comment on column inventory.valuation_layer.variant_id is 'Product variant whose value changes.';
comment on column inventory.valuation_layer.movement_id is 'Stock movement that caused the change (goods in or out, or the receipt a landed cost is spread on); NULL for an opening or vendor-bill price difference.';
comment on column inventory.valuation_layer.landed_cost_id is 'Landed cost whose share this layer adds to goods still on hand; NULL for other kinds.';
comment on column inventory.valuation_layer.description is 'What the change is: the origin document or product name, Negative stock settled, or the landed cost line.';
create index on inventory.valuation_layer (variant_id, company_id, date);
create index on inventory.valuation_layer (variant_id, company_id) where remaining_qty <> 0;

create table inventory.barcode_rule (
  like core._base including all,
  name     text not null,
  pattern  text not null,
  type     text not null check (type in ('product','lot','package','location','weight','price','quantity','gs1','coupon','cashier','client','discount')),
  encoding text not null default 'any',
  alias    text,
  sequence int not null default 10
);
comment on table inventory.barcode_rule is 'How to interpret scanned barcodes (regex pattern -> meaning), incl. GS1 application identifiers and weight/price-embedded codes.';
comment on column inventory.barcode_rule.name is 'Name of the rule (Weighted product, Price-embedded, Customer card).';
comment on column inventory.barcode_rule.pattern is 'Regular expression a scanned code must match for the rule to apply; its groups capture the embedded value (weight, price, quantity).';
comment on column inventory.barcode_rule.type is 'What a matching code means: product, lot, package or location identify one; weight, price or quantity carry that value in the code (scale labels); gs1 a GS1 code with application identifiers; coupon or discount a promotion code; cashier a cashier badge; client a customer card.';
comment on column inventory.barcode_rule.encoding is 'Symbology the rule applies to (ean13, ean8, upca, code128 ...); any = whatever symbology the code was read in.';
comment on column inventory.barcode_rule.alias is 'Code the matched code stands for, looked up instead of it; NULL = none.';
comment on column inventory.barcode_rule.sequence is 'Order in which rules are tried (lower first); the first match applies.';

-- =====================================================================
-- Warehouse bootstrap
-- =====================================================================
create function inventory.warehouse_setup() returns trigger language plpgsql as $$
declare v_view bigint; v_stock bigint; v_route bigint; v_in bigint; v_out bigint; v_int bigint;
begin
  insert into inventory.location (name, kind, company_id, warehouse_id) values (new.code, 'group', new.company_id, new.id) returning id into v_view;
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Stock', 'internal', v_view, new.company_id, new.id) returning id into v_stock;
  update inventory.warehouse set root_location_id = v_view, stock_location_id = v_stock where id = new.id;
  insert into inventory.transfer_type (company_id, warehouse_id, name, code, sequence_prefix, default_source_location_id, default_dest_location_id, creates_lots)
  values (new.company_id, new.id, 'Receipts', 'incoming', new.code || '/IN/', inventory.virtual_location('supplier', new.company_id), v_stock, true) returning id into v_in;
  insert into inventory.transfer_type (company_id, warehouse_id, name, code, sequence_prefix, default_source_location_id, default_dest_location_id)
  values (new.company_id, new.id, 'Delivery Orders', 'outgoing', new.code || '/OUT/', v_stock, inventory.virtual_location('customer', new.company_id)) returning id into v_out;
  insert into inventory.transfer_type (company_id, warehouse_id, name, code, sequence_prefix, default_source_location_id, default_dest_location_id)
  values (new.company_id, new.id, 'Internal Transfers', 'internal', new.code || '/INT/', v_stock, v_stock) returning id into v_int;
  insert into inventory.transfer_type (company_id, warehouse_id, name, code, sequence_prefix, default_source_location_id, default_dest_location_id, creates_lots)
  values (new.company_id, new.id, 'Manufacturing', 'manufacturing', new.code || '/MO/', v_stock, v_stock, true);
  update inventory.transfer_type set return_type_id = v_in where id = v_out;
  update inventory.transfer_type set return_type_id = v_out where id = v_in;
  insert into inventory.supply_route (name, company_id, selectable_on) values (new.name || ': default', new.company_id, '{warehouse}') returning id into v_route;
  insert into inventory.warehouse_supply_route values (new.id, v_route);
  insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, warehouse_id, company_id, sequence)
  values (v_route, new.code || ': Stock → Customers', 'pull', v_stock, inventory.virtual_location('customer', new.company_id), v_out, new.id, new.company_id, 10);
  if new.resupplies_by_purchase then
    insert into inventory.supply_rule (route_id, name, action, dest_location_id, transfer_type_id, warehouse_id, company_id, sequence)
    values (v_route, new.code || ': Buy', 'buy', v_stock, v_in, new.id, new.company_id, 30);
  end if;
  return null;
end $$;
create trigger warehouse_setup after insert on inventory.warehouse for each row execute function inventory.warehouse_setup();

-- =====================================================================
-- Stock level maintenance and availability
-- =====================================================================
create function inventory.stock_level_add(p_company_id bigint, p_variant_id bigint, p_location_id bigint, p_qty numeric,
                                    p_lot_id bigint default null, p_package_id bigint default null, p_owner_id bigint default null,
                                    p_reserved_delta numeric default 0)
returns void language plpgsql as $$
begin
  if not exists (select 1 from inventory.location where id = p_location_id and kind in ('internal','transit')) then return; end if;
  insert into inventory.stock_level as q (company_id, variant_id, location_id, lot_id, package_id, owner_id, quantity, reserved_qty)
  values (p_company_id, p_variant_id, p_location_id, p_lot_id, p_package_id, p_owner_id, p_qty, greatest(p_reserved_delta, 0))
  on conflict (variant_id, location_id, lot_id, package_id, owner_id)
  do update set quantity = q.quantity + p_qty, reserved_qty = greatest(q.reserved_qty + p_reserved_delta, 0);
end $$;

-- a balance is what the stock movements made it: outside actions only its count can be entered, and only an empty
-- balance can go
create function inventory.stock_level_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    if old.quantity <> 0 or old.reserved_qty <> 0 then
      perform core.fail('stock_level_locked', 'a stock balance holding stock cannot be deleted', 'Move or adjust the stock to zero first (inventory.adjust).');
    end if;
  elsif (new.company_id, new.variant_id, new.location_id, new.lot_id, new.package_id, new.owner_id)
        is distinct from (old.company_id, old.variant_id, old.location_id, old.lot_id, old.package_id, old.owner_id) then
    perform core.fail('stock_level_locked', 'a stock balance stays on its product, location, lot, package and owner', 'Move stock with a transfer.');
  end if;
  return coalesce(new, old);
end $$;
create trigger stock_level_guard before update or delete on inventory.stock_level for each row execute function inventory.stock_level_guard();

create function inventory.available(p_variant_id bigint, p_location_id bigint default null, p_lot_id bigint default null)
returns table (on_hand numeric, reserved numeric, available numeric, incoming numeric, outgoing numeric, forecast numeric)
language sql stable as $$
  with loc as (select id from inventory.location l
                where l.kind = 'internal' and (p_location_id is null or l.id in (select inventory.location_tree(p_location_id)))),
  q as (select coalesce(sum(quantity), 0) as on_hand, coalesce(sum(reserved_qty), 0) as reserved
          from inventory.stock_level where variant_id = p_variant_id and location_id in (select id from loc)
           and (p_lot_id is null or lot_id = p_lot_id)),
  m as (select coalesce(sum(core.unit_convert(mv.demand_qty, mv.unit_id, p.unit_id)) filter (where mv.dest_location_id in (select id from loc) and mv.source_location_id not in (select id from loc)), 0) as incoming,
               coalesce(sum(core.unit_convert(mv.demand_qty, mv.unit_id, p.unit_id)) filter (where mv.source_location_id in (select id from loc) and mv.dest_location_id not in (select id from loc)), 0) as outgoing
          from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id
         where mv.variant_id = p_variant_id and mv.state in ('waiting','confirmed','partially_reserved','reserved'))
  select q.on_hand, q.reserved, q.on_hand - q.reserved, m.incoming, m.outgoing, q.on_hand + m.incoming - m.outgoing from q, m
$$;
comment on function inventory.available(bigint, bigint, bigint) is '@action Stock position of a variant (optionally within a location subtree or for one lot): on hand, reserved, available to promise, incoming, outgoing and forecast, in the product unit. Read-only.';

create view inventory.stock_on_hand with (security_invoker = true) as
  select q.company_id, q.variant_id, v.product_id, l.warehouse_id, q.location_id, l.path as location, q.lot_id, q.package_id, q.owner_id,
         q.quantity, q.reserved_qty, q.quantity - q.reserved_qty as available_quantity,
         round(q.quantity * v.cost, 2) as value, q.received_at
    from inventory.stock_level q
    join inventory.location l on l.id = q.location_id and l.kind = 'internal'
    join catalog.variant v on v.id = q.variant_id
   where q.quantity <> 0;
comment on view inventory.stock_on_hand is 'On-hand stock per variant, location, lot and package with its value at current cost.';

-- where each product stands in each warehouse: on hand, promised, coming, and whether it is running low
create view inventory.stock_status with (security_invoker = true) as
  with onhand as (
    select q.company_id, l.warehouse_id, q.variant_id, sum(q.quantity) as on_hand, sum(q.reserved_qty) as reserved
      from inventory.stock_level q join inventory.location l on l.id = q.location_id and l.kind = 'internal'
     where l.warehouse_id is not null group by 1, 2, 3),
  moving as (
    select m.company_id, coalesce(ld.warehouse_id, ls.warehouse_id) as warehouse_id, m.variant_id,
           sum(core.unit_convert(m.demand_qty, m.unit_id, p.unit_id)) filter (where ld.kind = 'internal' and ls.kind <> 'internal') as incoming,
           sum(core.unit_convert(m.demand_qty, m.unit_id, p.unit_id)) filter (where ls.kind = 'internal' and ld.kind <> 'internal') as outgoing
      from inventory.movement m
      join inventory.location ls on ls.id = m.source_location_id join inventory.location ld on ld.id = m.dest_location_id
      join catalog.variant v on v.id = m.variant_id join catalog.product p on p.id = v.product_id
     where m.state not in ('done', 'cancelled', 'draft') and coalesce(ld.warehouse_id, ls.warehouse_id) is not null
     group by 1, 2, 3),
  rules as (
    select company_id, warehouse_id, variant_id, sum(min_qty) as min_qty, sum(max_qty) as max_qty from inventory.reorder_rule where active group by 1, 2, 3),
  k as (select company_id, warehouse_id, variant_id from onhand union select company_id, warehouse_id, variant_id from moving union select company_id, warehouse_id, variant_id from rules)
  select k.company_id, k.warehouse_id, w.name as warehouse, k.variant_id, v.product_id, p.name as product, v.sku, v.barcode,
         trim_scale(coalesce(o.on_hand, 0)) as on_hand, trim_scale(coalesce(o.reserved, 0)) as reserved, trim_scale(coalesce(o.on_hand, 0) - coalesce(o.reserved, 0)) as available,
         trim_scale(coalesce(mv.incoming, 0)) as incoming, trim_scale(coalesce(mv.outgoing, 0)) as outgoing,
         trim_scale(coalesce(o.on_hand, 0) + coalesce(mv.incoming, 0) - coalesce(mv.outgoing, 0)) as forecast,
         trim_scale(r.min_qty) as min_qty, trim_scale(r.max_qty) as max_qty,
         case when coalesce(o.on_hand, 0) + coalesce(mv.incoming, 0) - coalesce(mv.outgoing, 0) < 0 then 'short'
              when coalesce(o.on_hand, 0) <= 0 then 'out'
              when r.min_qty is not null and coalesce(o.on_hand, 0) + coalesce(mv.incoming, 0) - coalesce(mv.outgoing, 0) < r.min_qty then 'low'
              else 'ok' end as status
    from k
    join inventory.warehouse w on w.id = k.warehouse_id
    join catalog.variant v on v.id = k.variant_id join catalog.product p on p.id = v.product_id
    left join onhand o on o.company_id = k.company_id and o.warehouse_id = k.warehouse_id and o.variant_id = k.variant_id
    left join moving mv on mv.company_id = k.company_id and mv.warehouse_id = k.warehouse_id and mv.variant_id = k.variant_id
    left join rules r on r.company_id = k.company_id and r.warehouse_id = k.warehouse_id and r.variant_id = k.variant_id
   where p.is_stocked and p.deleted_at is null;
comment on view inventory.stock_status is 'Where each stocked product stands in each warehouse: on hand, reserved, available, incoming and outgoing on open transfers, the forecast, its reorder rule, and a status: short (the forecast is below zero: orders cannot all be served), out (nothing on hand), low (the forecast is under the reorder minimum) or ok.';

create view inventory.movement_history with (security_invoker = true) as
  select ml.id, m.company_id, m.done_at, m.variant_id, ml.lot_id, ml.package_id, ml.quantity,
         ml.source_location_id, ls.path as source, ml.dest_location_id, ld.path as dest,
         m.transfer_id, t.name as transfer, m.origin, m.party_id, m.unit_cost, m.is_scrap, m.is_inventory
    from inventory.movement_line ml
    join inventory.movement m on m.id = ml.movement_id and m.state = 'done'
    join inventory.location ls on ls.id = ml.source_location_id
    join inventory.location ld on ld.id = ml.dest_location_id
    left join inventory.transfer t on t.id = m.transfer_id;
comment on view inventory.movement_history is 'Completed stock movements, one row per lot/package detail — traceability upstream and downstream.';
comment on column inventory.movement_history.is_scrap is 'The movement wrote goods off. [label: Scrapped]';
comment on column inventory.movement_history.is_inventory is 'The movement corrected stock after a count. [label: Inventory adjustment]';

-- =====================================================================
-- Stock movement life cycle
-- =====================================================================
create function inventory.movement_reserve(p_movement_id bigint) returns numeric language plpgsql set app.action = 'on' as $$
declare m inventory.movement; p record; v_need numeric; v_have numeric; q record; v_take numeric; v_strategy text;
begin
  select * into m from inventory.movement where id = p_movement_id for update;
  if m.state not in ('confirmed','waiting','partially_reserved') then return 0; end if;
  select pr.unit_id, pr.is_stocked, pr.tracking, c.removal_strategy into p
    from catalog.variant v join catalog.product pr on pr.id = v.product_id left join catalog.category c on c.id = pr.category_id where v.id = m.variant_id;
  -- upstream stock movements not finished yet: wait
  if exists (select 1 from inventory.movement_link k join inventory.movement u on u.id = k.from_movement_id where k.to_movement_id = m.id and u.state not in ('done','cancelled')) then
    update inventory.movement set state = 'waiting' where id = m.id; return 0;
  end if;
  v_need := core.unit_convert(m.demand_qty, m.unit_id, p.unit_id)
            - coalesce((select sum(quantity) from inventory.movement_line where movement_id = m.id), 0);
  if v_need <= 0 then update inventory.movement set state = 'reserved' where id = m.id; return 0; end if;
  if not p.is_stocked or not exists (select 1 from inventory.location where id = m.source_location_id and kind in ('internal','transit')) then
    -- nothing to reserve against a virtual source or for non-stored products
    insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, source_location_id, dest_location_id)
    values (m.id, m.company_id, m.variant_id, v_need, m.source_location_id, inventory.putaway(m.variant_id, m.dest_location_id));
    update inventory.movement set state = 'reserved' where id = m.id;
    return v_need;
  end if;
  v_strategy := coalesce((select removal_strategy from inventory.location where id = m.source_location_id), p.removal_strategy, 'fifo');
  v_have := 0;
  for q in select qu.* from inventory.stock_level qu left join inventory.lot lo on lo.id = qu.lot_id
            where qu.variant_id = m.variant_id and qu.location_id in (select inventory.location_tree(m.source_location_id))
              and qu.quantity - qu.reserved_qty > 0
            order by case v_strategy when 'fefo' then lo.expires_on end nulls last,
                     case when v_strategy = 'lifo' then qu.received_at end desc nulls last, qu.received_at, qu.id
            for update of qu loop
    exit when v_need <= 0;
    v_take := least(q.quantity - q.reserved_qty, v_need);
    update inventory.stock_level set reserved_qty = reserved_qty + v_take where id = q.id;
    insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, package_id, owner_id, source_location_id, dest_location_id, is_reserved)
    values (m.id, m.company_id, m.variant_id, v_take, q.lot_id, q.package_id, q.owner_id, q.location_id, inventory.putaway(m.variant_id, m.dest_location_id), true);
    v_need := v_need - v_take; v_have := v_have + v_take;
  end loop;
  update inventory.movement set state = case when v_need <= 0 then 'reserved'
                                         when exists (select 1 from inventory.movement_line where movement_id = m.id) then 'partially_reserved'
                                         else 'confirmed' end where id = m.id;
  return v_have;
end $$;
comment on function inventory.movement_reserve(bigint) is 'Reserve available stock for a confirmed stock movement following the removal strategy (FIFO/LIFO/FEFO). Returns the quantity newly reserved.';

create function inventory.putaway(p_variant_id bigint, p_location_id bigint) returns bigint language sql stable as $$
  select coalesce((select r.out_location_id from inventory.putaway_rule r
                    where r.in_location_id = p_location_id
                      and (r.variant_id = p_variant_id
                           or r.category_id = (select p.category_id from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id)
                           or (r.variant_id is null and r.category_id is null))
                    order by (r.variant_id is not null) desc, (r.category_id is not null) desc, r.sequence limit 1), p_location_id)
$$;

create function inventory.movement_copy(p_movement_id bigint, p_overrides jsonb) returns bigint language plpgsql as $$
declare v_id bigint := nextval(pg_get_serial_sequence('inventory.movement', 'id'));
begin
  -- copies every column (including link columns added by other domains), then applies overrides
  insert into inventory.movement
  select (jsonb_populate_record(null::inventory.movement,
            to_jsonb(m) - '{created_at,updated_at,done_at,journal_entry_id,value}'::text[]
            || jsonb_build_object('id', v_id, 'done_qty', 0, 'created_at', now(), 'updated_at', now()) || p_overrides)).*
    from inventory.movement m where m.id = p_movement_id;
  return v_id;
end $$;
comment on function inventory.movement_copy(bigint, jsonb) is 'Duplicate a stock movement with column overrides (used for backorders and returns).';

create function inventory.transfer_refresh_state(p_transfer_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare v_state text; t inventory.transfer;
begin
  select * into t from inventory.transfer where id = p_transfer_id;
  if t.state in ('done','cancelled') then return t.state; end if;
  select case when count(*) = 0 then 'draft'
              when bool_and(state = 'cancelled') then 'cancelled'
              when bool_and(state in ('done','cancelled')) then 'done'
              when bool_or(state = 'draft') then 'draft'
              when (t.ship_policy = 'complete' and bool_and(state in ('reserved','done','cancelled')))
                or (t.ship_policy = 'partial' and bool_or(state in ('reserved','partially_reserved'))) then 'ready'
              else 'waiting' end
    into v_state from inventory.movement where transfer_id = p_transfer_id;
  update inventory.transfer set state = v_state where id = p_transfer_id and state <> v_state;
  return v_state;
end $$;

create function inventory.transfer_confirm(p_transfer_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare t inventory.transfer; ot inventory.transfer_type; v_movement bigint;
begin
  perform core.require_row('inventory.transfer', p_transfer_id, 'write');
  select * into t from inventory.transfer where id = p_transfer_id for update;
  if not found then perform core.fail('not_found', format('transfer %s not found', p_transfer_id)); end if;
  if t.state in ('done','cancelled') then perform core.fail('transfer_closed', format('transfer is %s', t.state)); end if;
  if not exists (select 1 from inventory.movement where transfer_id = t.id) then perform core.fail('transfer_empty', 'add at least one stock movement'); end if;
  select * into ot from inventory.transfer_type where id = t.transfer_type_id;
  if t.name is null then
    update inventory.transfer set name = core.next_number('inventory.' || ot.sequence_prefix, t.company_id, current_date, ot.sequence_prefix) where id = t.id;
  end if;
  update inventory.movement set state = 'confirmed' where transfer_id = t.id and state = 'draft';
  if ot.reservation_timing <> 'manual' then
    for v_movement in select id from inventory.movement where transfer_id = t.id and state in ('confirmed','waiting','partially_reserved') order by id loop
      perform inventory.movement_reserve(v_movement);
    end loop;
  end if;
  return inventory.transfer_refresh_state(t.id);
end $$;
comment on function inventory.transfer_confirm(bigint) is '@action Confirm a transfer and try to reserve stock for it ("check availability"; safe to call again). Returns the new state: ready when stock is reserved, waiting otherwise. [when state in (draft, waiting, ready)]';

-- =====================================================================
-- Stock valuation: the subledger (inventory.valuation_layer) and the stock accounts
-- =====================================================================
create function inventory.valuation_layer_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() then
    perform core.fail('valuation_layer_locked', 'the stock valuation subledger is written by stock actions only',
                      'Correct stock with inventory.adjust, or its value with a landed cost.');
  end if;
  return coalesce(new, old);
end $$;
create trigger valuation_layer_guard before update or delete on inventory.valuation_layer for each row execute function inventory.valuation_layer_guard();

create function inventory.stock_account(p_variant_id bigint, p_company_id bigint, p_kind text) returns bigint language plpgsql stable as $$
declare v_col text := case p_kind when 'valuation' then 'stock_valuation_account_id' when 'variation' then 'stock_variation_account_id'
                                  when 'input' then 'stock_input_account_id' when 'price_difference' then 'price_difference_account_id' end;
        v_id bigint;
begin
  with recursive c as (
    select k.id, k.parent_id, 0 as depth from catalog.variant v join catalog.product p on p.id = v.product_id
      join catalog.category k on k.id = p.category_id where v.id = p_variant_id
    union all select k.id, k.parent_id, c.depth + 1 from catalog.category k join c on k.id = c.parent_id)
  select (to_jsonb(ca) ->> v_col)::bigint into v_id
    from c join accounting.category_account ca on ca.category_id = c.id and ca.company_id = p_company_id
   where to_jsonb(ca) ->> v_col is not null order by c.depth limit 1;
  v_id := coalesce(v_id, accounting.setting_id(p_company_id, v_col));
  if v_id is null and p_kind = 'price_difference' then v_id := inventory.stock_account(p_variant_id, p_company_id, 'variation'); end if;
  return v_id;
end $$;
comment on function inventory.stock_account(bigint, bigint, text) is 'Stock account of a variant in a company, p_kind valuation, variation, input (goods received not invoiced) or price_difference: the nearest category''s (accounting.category_account), else the company setting of the same name; price_difference falls back to variation.';

create function inventory.stock_journal(p_company_id bigint, p_warehouse_id bigint default null) returns bigint language sql stable as $$
  select coalesce((select stock_journal_id from inventory.warehouse where id = p_warehouse_id and company_id = p_company_id),
                  accounting.setting_id(p_company_id, 'stock_journal_id'), accounting.setting_id(p_company_id, 'misc_journal_id'))
$$;
comment on function inventory.stock_journal(bigint, bigint) is 'Journal of the stock valuation entries of a site: its stock_journal_id, else the company setting stock_journal_id, else misc_journal_id.';

-- posts a stock entry from [{account_id, amount (debit positive), name, variant_id, quantity}]; zero lines are left out, null when nothing is left
create function inventory.stock_entry(p_company_id bigint, p_date date, p_ref text, p_origin text, p_lines jsonb, p_warehouse_id bigint default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_entry bigint; l jsonb;
begin
  if not exists (select 1 from jsonb_array_elements(p_lines) x where coalesce((x ->> 'amount')::numeric, 0) <> 0) then return null; end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x where coalesce((x ->> 'amount')::numeric, 0) <> 0 and x ->> 'account_id' is null) then
    perform core.fail('stock_account_missing', format('%s: a stock account is not configured', p_ref),
                      'Set the stock accounts of the product category (accounting.category_account) or the company settings stock_valuation_account_id, stock_variation_account_id and price_difference_account_id.');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (p_company_id, inventory.stock_journal(p_company_id, p_warehouse_id), 'entry', p_date, (select currency_id from core.company where id = p_company_id), p_ref, p_origin)
  returning id into v_entry;
  for l in select * from jsonb_array_elements(p_lines) loop
    continue when coalesce((l ->> 'amount')::numeric, 0) = 0;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, variant_id, quantity, debit, credit)
    values (v_entry, p_company_id, (l ->> 'account_id')::bigint, coalesce(l ->> 'name', p_ref), (l ->> 'variant_id')::bigint, coalesce((l ->> 'quantity')::numeric, 0),
            greatest((l ->> 'amount')::numeric, 0), greatest(-(l ->> 'amount')::numeric, 0));
  end loop;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  return v_entry;
end $$;
comment on function inventory.stock_entry(bigint, date, text, text, jsonb, bigint) is 'Internal: posts a stock valuation entry in the stock journal of the site (inventory.stock_journal), the company''s when no site is given.';

-- takes p_qty out of the oldest layers still on hand: their value is the FIFO cost of what leaves, missing what no layer covered
create function inventory.consume_layers(p_variant_id bigint, p_company_id bigint, p_qty numeric, out value numeric, out missing numeric)
language plpgsql set app.action = 'on' as $$
declare l record; v_take numeric; v_part numeric;
begin
  value := 0; missing := p_qty;
  for l in select id, remaining_qty, remaining_value from inventory.valuation_layer
            where variant_id = p_variant_id and company_id = p_company_id and remaining_qty > 0 order by date, id for update loop
    exit when missing <= 0;
    v_take := least(l.remaining_qty, missing);
    v_part := case when v_take = l.remaining_qty then l.remaining_value else round(l.remaining_value * v_take / l.remaining_qty, 2) end;
    update inventory.valuation_layer set remaining_qty = remaining_qty - v_take, remaining_value = remaining_value - v_part where id = l.id;
    value := value + v_part; missing := missing - v_take;
  end loop;
end $$;
comment on function inventory.consume_layers(bigint, bigint, numeric) is 'Internal: consumes stock valuation layers oldest first (FIFO); returns their value and the quantity no layer covered.';

create function inventory.refresh_cost(p_variant_id bigint, p_company_id bigint, p_fallback numeric default null) returns void
language plpgsql set app.action = 'on' as $$
declare v_method text; v_qty numeric; v_value numeric;
begin
  select coalesce(c.costing_method, 'standard') into v_method
    from catalog.variant v join catalog.product p on p.id = v.product_id left join catalog.category c on c.id = p.category_id where v.id = p_variant_id;
  if v_method = 'standard' then return; end if;
  if v_method = 'fifo' then
    select sum(remaining_qty), sum(remaining_value) into v_qty, v_value
      from inventory.valuation_layer where variant_id = p_variant_id and company_id = p_company_id and remaining_qty > 0;
  else
    select sum(q.quantity) into v_qty from inventory.stock_level q join inventory.location lo on lo.id = q.location_id and lo.kind = 'internal'
     where q.variant_id = p_variant_id and q.company_id = p_company_id;
    select sum(value) into v_value from inventory.valuation_layer where variant_id = p_variant_id and company_id = p_company_id;
  end if;
  update catalog.variant set cost = case when coalesce(v_qty, 0) > 0 then round(coalesce(v_value, 0) / v_qty, 6) else coalesce(p_fallback, cost) end
   where id = p_variant_id;
end $$;
comment on function inventory.refresh_cost(bigint, bigint, numeric) is 'Internal: sets the cost of a variant from its valuation layers: average = stock value / quantity on hand, FIFO = value of the units still on hand / their quantity; standard cost is never changed.';

create function inventory.has_valued_stock(p_variant_ids bigint[]) returns boolean language sql stable security definer
set search_path = inventory, pg_temp as $$
  select exists (select 1 from inventory.valuation_layer where variant_id = any(p_variant_ids)
                  group by variant_id, company_id having coalesce(sum(quantity), 0) <> 0 or sum(value) <> 0)
$$;
comment on function inventory.has_valued_stock(bigint[]) is 'True when any of the variants has stock with a value in some company (valuation layers that do not net to zero).';

-- how stock is valued changes through its movements: the cost of an average or FIFO variant, the costing method and
-- valuation of a category, and the category of a product hold still while stock is valued under them
create function inventory.valuation_guard() returns trigger language plpgsql as $$
declare v_old record; v_new record;
begin
  if core.in_action() or core.is_maintenance() or core.is_trusted() then return new; end if;
  if tg_table_name = 'variant' then
    if new.cost is distinct from old.cost
       and (select coalesce(c.costing_method, 'standard') from catalog.product p left join catalog.category c on c.id = p.category_id where p.id = new.product_id) <> 'standard'
       and inventory.has_valued_stock(array[new.id]) then
      perform core.fail('cost_follows_stock', 'the cost of an average or FIFO product follows the value of its stock',
                        'Receive, adjust or add a landed cost to change it; set it directly only while none is in stock.', 'cost');
    end if;
  elsif tg_table_name = 'category' then
    if (new.costing_method, new.valuation) is distinct from (old.costing_method, old.valuation)
       and inventory.has_valued_stock(array(select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.category_id = new.id)) then
      perform core.fail('category_has_stock', 'products of this category have stock valued by its costing method',
                        'Change the costing method or valuation while none of its products is in stock, or use a new category.', 'costing_method');
    end if;
  elsif tg_table_name = 'product' then
    select coalesce(costing_method, 'standard') as m, coalesce(valuation, 'periodic') as v into v_old from catalog.category where id = old.category_id;
    select coalesce(costing_method, 'standard') as m, coalesce(valuation, 'periodic') as v into v_new from catalog.category where id = new.category_id;
    if (coalesce(v_old.m, 'standard'), coalesce(v_old.v, 'periodic')) is distinct from (coalesce(v_new.m, 'standard'), coalesce(v_new.v, 'periodic'))
       and inventory.has_valued_stock(array(select id from catalog.variant where product_id = new.id)) then
      perform core.fail('category_has_stock', 'this product has stock valued by the costing method of its category',
                        'Move it to a category valued the same way, or while none is in stock.', 'category_id');
    end if;
  end if;
  return new;
end $$;
comment on function inventory.valuation_guard() is 'Keeps how stock is valued in step with its valuation layers: refuses a direct change to the cost of an average or FIFO variant, to a category''s costing method or valuation, or to a product''s category (to one valued differently) while stock is valued.';
create trigger ab_valuation_guard before update of cost on catalog.variant for each row execute function inventory.valuation_guard();
create trigger ab_valuation_guard before update of costing_method, valuation on catalog.category for each row execute function inventory.valuation_guard();
create trigger ab_valuation_guard before update of category_id on catalog.product for each row execute function inventory.valuation_guard();

create function inventory.movement_value(p_movement_id bigint, p_qty numeric, p_onhand numeric) returns void
language plpgsql set app.action = 'on' as $$
declare m inventory.movement; p record; v_in boolean; v_supplier boolean; v_date date; v_cost numeric; v_value numeric; v_used record; v_layer bigint;
        v_stock bigint; v_other bigint; v_order numeric; v_sign int; v_entry bigint; n record; v_left numeric; v_take numeric; v_booked numeric;
        v_actual numeric; v_covered numeric := 0; v_covered_value numeric := 0; v_correction numeric := 0; v_site bigint;
begin
  select * into m from inventory.movement where id = p_movement_id;
  select pr.name, v.cost, coalesce(c.costing_method, 'standard') as costing_method, coalesce(c.valuation, 'periodic') as valuation
    into p from catalog.variant v join catalog.product pr on pr.id = v.product_id left join catalog.category c on c.id = pr.category_id where v.id = m.variant_id;
  select kind in ('internal','transit') into v_in from inventory.location where id = m.dest_location_id;
  v_supplier := exists (select 1 from inventory.location where id in (m.source_location_id, m.dest_location_id) and kind = 'supplier');
  -- the business date of the document, moved to the first open day when its period is locked: history never changes
  v_date := accounting.open_date(m.company_id, coalesce((select accounting_date from inventory.transfer where id = m.transfer_id),
                                                        (select accounting_date from mfg.production_order where id = coalesce(m.production_id, m.consumed_in_production_id)),
                                                        current_date));
  if v_in then
    -- in: at the standard cost, else at the movement's cost (order price, production cost)
    v_cost := case when p.costing_method = 'standard' then p.cost else coalesce(m.unit_cost, p.cost) end;
    v_value := round(p_qty * v_cost, 2);
    -- units that left before they arrived (negative stock) are settled first: the difference between the cost they left
    -- at and what they cost is a correction of the period, so what is on hand keeps its own cost
    v_left := p_qty;
    for n in select id, remaining_qty, remaining_value from inventory.valuation_layer
              where variant_id = m.variant_id and company_id = m.company_id and remaining_qty < 0 order by date, id for update loop
      exit when v_left <= 0;
      v_take := least(-n.remaining_qty, v_left);
      v_booked := case when v_take = -n.remaining_qty then -n.remaining_value else round(-n.remaining_value * v_take / -n.remaining_qty, 2) end;
      v_actual := case when v_take = p_qty then v_value else round(v_take * v_cost, 2) end;
      update inventory.valuation_layer set remaining_qty = remaining_qty + v_take, remaining_value = remaining_value + v_booked where id = n.id;
      v_left := v_left - v_take; v_covered := v_covered + v_take; v_covered_value := v_covered_value + v_actual;
      v_correction := v_correction + v_actual - v_booked;
    end loop;
    insert into inventory.valuation_layer (company_id, variant_id, date, kind, quantity, value, remaining_qty, remaining_value, movement_id, description)
    values (m.company_id, m.variant_id, v_date, 'in', p_qty, v_value, p_qty - v_covered, v_value - v_covered_value, m.id, coalesce(m.origin, p.name)) returning id into v_layer;
    if v_correction <> 0 then
      insert into inventory.valuation_layer (company_id, variant_id, date, kind, value, movement_id, description)
      values (m.company_id, m.variant_id, v_date, 'out', -v_correction, m.id, 'Negative stock settled: ' || coalesce(m.origin, p.name));
    end if;
  else
    -- out: FIFO takes the oldest layers' value; average and standard take the current cost, and the last unit takes what value is left;
    -- what no layer covers (negative stock) leaves at the current cost and stays open until the next receipt settles it
    select * into v_used from inventory.consume_layers(m.variant_id, m.company_id, p_qty);
    v_value := case when p.costing_method = 'fifo' then v_used.value + round(v_used.missing * p.cost, 2)
                    when p.costing_method = 'average' and p_qty = p_onhand
                    then (select coalesce(sum(value), 0) from inventory.valuation_layer where variant_id = m.variant_id and company_id = m.company_id)
                    else round(p_qty * p.cost, 2) end;
    insert into inventory.valuation_layer (company_id, variant_id, date, kind, quantity, value, remaining_qty, remaining_value, movement_id, description)
    values (m.company_id, m.variant_id, v_date, 'out', -p_qty, -v_value, -v_used.missing, -round(v_used.missing * p.cost, 2), m.id, coalesce(m.origin, p.name))
    returning id into v_layer;
  end if;
  update inventory.movement set unit_cost = round(v_value / p_qty, 6), value = v_value where id = m.id;
  perform inventory.refresh_cost(m.variant_id, m.company_id, case when v_in then v_cost end);

  -- perpetual valuation: the stock account against goods received not invoiced (purchases and returns of a purchase
  -- order, at the order price, any difference to price difference) or the stock variation account (everything else)
  -- the site whose stock changes: its stock journal takes the entry
  v_site := (select warehouse_id from inventory.location where id = case when v_in then m.dest_location_id else m.source_location_id end);
  if p.valuation = 'perpetual' and inventory.stock_journal(m.company_id, v_site) is not null then
    v_stock := inventory.stock_account(m.variant_id, m.company_id, 'valuation');
    v_other := case when v_supplier and m.purchase_order_line_id is not null then inventory.stock_account(m.variant_id, m.company_id, 'input') end;
    v_order := case when v_other is not null then round(p_qty * purchasing.order_unit_cost(m.purchase_order_line_id), 2) else v_value end;
    v_other := coalesce(v_other, inventory.stock_account(m.variant_id, m.company_id, 'variation'));
    v_sign := case when v_in then 1 else -1 end;
    if v_stock is not null and v_other is not null then
      v_entry := inventory.stock_entry(m.company_id, v_date, 'Stock: ' || p.name, m.origin, jsonb_build_array(
        jsonb_build_object('account_id', v_stock, 'amount', v_sign * v_value - v_correction, 'name', p.name, 'variant_id', m.variant_id, 'quantity', p_qty),
        jsonb_build_object('account_id', v_other, 'amount', -v_sign * v_order, 'name', p.name, 'variant_id', m.variant_id, 'quantity', p_qty),
        jsonb_build_object('account_id', inventory.stock_account(m.variant_id, m.company_id, 'price_difference'), 'amount', v_sign * (v_order - v_value),
                           'name', 'Price difference: ' || p.name, 'variant_id', m.variant_id),
        jsonb_build_object('account_id', inventory.stock_account(m.variant_id, m.company_id, 'variation'), 'amount', v_correction,
                           'name', 'Negative stock settled: ' || p.name, 'variant_id', m.variant_id)), v_site);
      update inventory.movement set journal_entry_id = v_entry where id = m.id;
      update inventory.valuation_layer set journal_entry_id = v_entry where movement_id = m.id and journal_entry_id is null;
    end if;
  end if;
end $$;
comment on function inventory.movement_value(bigint, numeric, numeric) is 'Internal: values goods entering or leaving company stock (p_qty in the product unit, p_onhand before the move): writes the valuation layer, settles negative stock on receipt (the difference with the cost the missing units left at is a correction of the period), updates the cost and, for perpetual categories, posts the stock entry at the accounting date of the transfer or production order (the first open day when that period is locked).';

create function inventory.movement_done(p_movement_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m inventory.movement; p record; l record; v_qty numeric := 0; v_lot bigint; v_src_int boolean; v_dst_int boolean; v_onhand numeric; v_cost numeric;
begin
  select * into m from inventory.movement where id = p_movement_id for update;
  if m.state in ('done','cancelled') then return; end if;
  select pr.id as product_id, pr.unit_id, pr.is_stocked, pr.tracking, pr.name, v.cost, c.costing_method, c.valuation, pr.category_id
    into p from catalog.variant v join catalog.product pr on pr.id = v.product_id left join catalog.category c on c.id = pr.category_id where v.id = m.variant_id;
  -- if the operator picked specific lines only those count; otherwise everything prepared is moved
  if exists (select 1 from inventory.movement_line where movement_id = m.id and picked) then
    for l in select * from inventory.movement_line where movement_id = m.id and not picked loop
      if l.is_reserved then
        update inventory.stock_level set reserved_qty = greatest(reserved_qty - l.quantity, 0)
         where variant_id = l.variant_id and location_id = l.source_location_id and lot_id is not distinct from l.lot_id
           and package_id is not distinct from l.package_id and owner_id is not distinct from l.owner_id;
      end if;
      delete from inventory.movement_line where id = l.id;
    end loop;
  end if;
  if not exists (select 1 from inventory.movement_line where movement_id = m.id) then
    insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, source_location_id, dest_location_id)
    values (m.id, m.company_id, m.variant_id, core.unit_convert(m.demand_qty, m.unit_id, p.unit_id), m.source_location_id, inventory.putaway(m.variant_id, m.dest_location_id));
  end if;
  select kind in ('internal','transit') into v_src_int from inventory.location where id = m.source_location_id;
  select kind in ('internal','transit') into v_dst_int from inventory.location where id = m.dest_location_id;
  select coalesce(sum(quantity), 0) into v_onhand from inventory.stock_level qu join inventory.location lo on lo.id = qu.location_id and lo.kind = 'internal'
   where qu.variant_id = m.variant_id and qu.company_id = m.company_id;

  for l in select * from inventory.movement_line where movement_id = m.id and quantity > 0 loop
    v_lot := l.lot_id;
    if v_lot is null and l.lot_name is not null then
      insert into inventory.lot (company_id, variant_id, name) values (m.company_id, m.variant_id, l.lot_name)
      on conflict (variant_id, name, company_id) do update set name = excluded.name returning id into v_lot;
      update inventory.movement_line set lot_id = v_lot where id = l.id;
    end if;
    if p.is_stocked and p.tracking <> 'none' and v_lot is null and (v_src_int or v_dst_int) then
      perform core.fail('lot_required', format('%s is tracked by %s: give a lot_id or lot_name on each movement line', p.name, p.tracking));
    end if;
    if p.tracking = 'serial' and l.quantity <> 1 then
      perform core.fail('serial_quantity', format('%s is tracked by serial number: one unit per movement line', p.name));
    end if;
    if p.is_stocked then
      perform inventory.stock_level_add(m.company_id, m.variant_id, l.source_location_id, -l.quantity, v_lot, l.package_id, l.owner_id,
                                  case when l.is_reserved then -l.quantity else 0 end);
      perform inventory.stock_level_add(m.company_id, m.variant_id, l.dest_location_id, l.quantity, v_lot, coalesce(l.result_package_id, l.package_id), l.owner_id);
    end if;
    v_qty := v_qty + l.quantity;
  end loop;
  update inventory.movement_line set done_at = now(), is_reserved = false where movement_id = m.id;

  -- moves inside the company keep their value; goods entering or leaving company stock are valued by inventory.movement_value
  v_cost := case when not v_src_int and v_dst_int then coalesce(m.unit_cost, p.cost) else p.cost end;
  update inventory.movement set state = 'done', done_at = now(), done_qty = core.unit_convert(v_qty, p.unit_id, m.unit_id),
         unit_cost = v_cost, value = round(v_qty * v_cost, 2) where id = m.id;
  if p.is_stocked and v_src_int <> v_dst_int and v_qty <> 0 then
    perform inventory.movement_value(m.id, v_qty, v_onhand);
  end if;

  -- release the next step of the chain, or push onward
  perform inventory.movement_reserve(k.to_movement_id) from inventory.movement_link k where k.from_movement_id = m.id;
  perform inventory.transfer_refresh_state(x.transfer_id)
     from (select distinct d.transfer_id from inventory.movement_link k join inventory.movement d on d.id = k.to_movement_id where k.from_movement_id = m.id and d.transfer_id is not null) x;
  perform core.emit('inventory.movement.done', 'inventory.movement', m.id,
          jsonb_build_object('variant_id', m.variant_id, 'quantity', v_qty, 'source_location_id', m.source_location_id, 'dest_location_id', m.dest_location_id), m.company_id);
end $$;
comment on function inventory.movement_done(bigint) is 'Execute one stock movement: updates stock levels, creates lots, values the movement (inventory.movement_value) and releases chained movements.';

create function inventory.transfer_validate(p_transfer_id bigint, p_create_backorder boolean default true) returns bigint
language plpgsql set app.action = 'on' as $$
declare t inventory.transfer; m record; v_done numeric; v_back bigint; v_rest numeric; v_unit bigint;
begin
  perform core.require_row('inventory.transfer', p_transfer_id, 'write');
  select * into t from inventory.transfer where id = p_transfer_id for update;
  if not found then perform core.fail('not_found', format('transfer %s not found', p_transfer_id)); end if;
  if t.state in ('done','cancelled') then perform core.fail('transfer_closed', format('transfer is already %s', t.state)); end if;
  if t.state = 'draft' then perform core.trust_begin(); perform inventory.transfer_confirm(t.id); perform core.trust_end(); end if;
  for m in select mv.*, p.unit_id as product_unit_id from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id
            where mv.transfer_id = t.id and mv.state not in ('done','cancelled') order by mv.id loop
    -- quantity that will be processed, in the movement's unit
    select core.unit_convert(coalesce(sum(quantity) filter (where picked), sum(quantity)), m.product_unit_id, m.unit_id) into v_done
      from inventory.movement_line where movement_id = m.id;
    if v_done is null then  -- nothing prepared: outgoing from real stock needs a reservation, others are moved in full
      if exists (select 1 from inventory.location where id = m.source_location_id and kind = 'internal')
         and exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = m.variant_id and p.is_stocked) then
        v_done := 0;
      else
        v_done := m.demand_qty;
      end if;
    end if;
    v_rest := m.demand_qty - v_done;
    if v_rest > 0 then
      if v_done = 0 then
        -- carry entirely to the backorder (or cancel it)
        if p_create_backorder then
          if v_back is null then
            insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, scheduled_at, origin, group_key, backorder_of_id, carrier_id, ship_policy)
            values (t.company_id, t.transfer_type_id, t.party_id, t.source_location_id, t.dest_location_id, t.scheduled_at, t.origin, t.group_key, t.id, t.carrier_id, t.ship_policy)
            returning id into v_back;
          end if;
          update inventory.movement set transfer_id = v_back where id = m.id;
        else
          update inventory.movement set state = 'cancelled' where id = m.id;
        end if;
        continue;
      end if;
      if p_create_backorder then
        if v_back is null then
          insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, scheduled_at, origin, group_key, backorder_of_id, carrier_id, ship_policy)
          values (t.company_id, t.transfer_type_id, t.party_id, t.source_location_id, t.dest_location_id, t.scheduled_at, t.origin, t.group_key, t.id, t.carrier_id, t.ship_policy)
          returning id into v_back;
        end if;
        perform inventory.movement_copy(m.id, jsonb_build_object('transfer_id', v_back, 'demand_qty', v_rest, 'state', 'confirmed'));
      end if;
      update inventory.movement set demand_qty = v_done where id = m.id;
    end if;
    perform inventory.movement_done(m.id);
  end loop;
  if not exists (select 1 from inventory.movement where transfer_id = t.id and state = 'done') then
    perform core.fail('nothing_to_move', 'no quantity is available or picked on this transfer',
                      'Reserve stock with inventory.transfer_confirm, or set quantities on movement lines.');
  end if;
  update inventory.transfer set state = 'done', done_at = now() where id = t.id;
  if v_back is not null then perform core.trust_begin(); perform inventory.transfer_confirm(v_back); perform core.trust_end(); end if;
  perform core.emit('inventory.transfer.done', 'inventory.transfer', t.id, jsonb_build_object('backorder_id', v_back, 'origin', t.origin), t.company_id);
  return v_back;
end $$;
comment on function inventory.transfer_validate(bigint, boolean) is '@action Execute a transfer: moves the picked (or, if nothing is marked picked, all reserved/prepared) quantities, updating stock. Remaining quantities go to a backorder transfer (returned id) unless p_create_backorder is false, in which case they are cancelled. [when state in (draft, waiting, ready)]';

create function inventory.transfer_cancel(p_transfer_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare l record;
begin
  perform core.require_row('inventory.transfer', p_transfer_id, 'write');
  if exists (select 1 from inventory.transfer where id = p_transfer_id and state = 'done') then
    perform core.fail('transfer_done', 'a done transfer cannot be cancelled', 'Create a return with inventory.transfer_return.');
  end if;
  for l in select ml.* from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id
            where m.transfer_id = p_transfer_id and ml.is_reserved and m.state <> 'done' loop
    update inventory.stock_level set reserved_qty = greatest(reserved_qty - l.quantity, 0)
     where variant_id = l.variant_id and location_id = l.source_location_id and lot_id is not distinct from l.lot_id
       and package_id is not distinct from l.package_id and owner_id is not distinct from l.owner_id;
  end loop;
  delete from inventory.movement_line where movement_id in (select id from inventory.movement where transfer_id = p_transfer_id and state <> 'done');
  update inventory.movement set state = 'cancelled' where transfer_id = p_transfer_id and state <> 'done';
  update inventory.transfer set state = 'cancelled' where id = p_transfer_id;
end $$;
comment on function inventory.transfer_cancel(bigint) is '@action Cancel a transfer that is not done and release its reservations. [when state in (draft, waiting, ready)]';

create function inventory.transfer_return(p_transfer_id bigint, p_quantities jsonb default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare t inventory.transfer; ot inventory.transfer_type; v_new bigint; m record; v_qty numeric;
begin
  perform core.require_row('inventory.transfer', p_transfer_id, 'write');
  select * into t from inventory.transfer where id = p_transfer_id;
  if t.state is distinct from 'done' then perform core.fail('transfer_not_done', 'only done transfers can be returned'); end if;
  select * into ot from inventory.transfer_type where id = t.transfer_type_id;
  insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, group_key, return_of_id)
  values (t.company_id, coalesce(ot.return_type_id, ot.id), t.party_id, t.dest_location_id, t.source_location_id, 'Return of ' || t.name, t.group_key, t.id)
  returning id into v_new;
  for m in select * from inventory.movement where transfer_id = t.id and state = 'done' loop
    v_qty := coalesce((p_quantities ->> m.id::text)::numeric, case when p_quantities is null then m.done_qty else 0 end);
    continue when v_qty <= 0;
    if v_qty > m.done_qty - coalesce((select sum(demand_qty) from inventory.movement where returned_movement_id = m.id and state <> 'cancelled'), 0) then
      perform core.fail('return_too_much', format('cannot return more than was moved for stock movement %s', m.id));
    end if;
    perform inventory.movement_copy(m.id, jsonb_build_object('transfer_id', v_new, 'demand_qty', v_qty, 'state', 'draft', 'returned_movement_id', m.id,
              'source_location_id', m.dest_location_id, 'dest_location_id', m.source_location_id, 'rule_id', null, 'supply_method', 'from_stock'));
  end loop;
  perform core.trust_begin(); perform inventory.transfer_confirm(v_new); perform core.trust_end();
  return v_new;
end $$;
comment on function inventory.transfer_return(bigint, jsonb) is '@action Create the reverse transfer of a done transfer (customer return or return to vendor). p_quantities = {"<movement_id>": qty} to return part; omit to return everything. Returns the new transfer id (confirmed, to be validated on reception). [when state in (done)]';

create function inventory.adjust(p_variant_id bigint, p_location_id bigint, p_counted_qty numeric, p_lot_id bigint default null, p_reason text default 'Inventory adjustment')
returns bigint language plpgsql set app.action = 'on' as $$
declare v_cur numeric; v_diff numeric; v_company bigint; v_loss bigint; v_movement bigint; v_unit bigint;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select company_id into v_company from inventory.location where id = p_location_id and kind = 'internal';
  if not found then perform core.fail('location_invalid', 'adjustments are only possible on internal locations'); end if;
  v_company := coalesce(v_company, core.company_id());
  select coalesce(sum(quantity), 0) into v_cur from inventory.stock_level
   where variant_id = p_variant_id and location_id = p_location_id and lot_id is not distinct from p_lot_id;
  v_diff := p_counted_qty - v_cur;
  update inventory.stock_level set counted_qty = null, count_due_on = null
   where variant_id = p_variant_id and location_id = p_location_id and lot_id is not distinct from p_lot_id;
  if v_diff = 0 then return null; end if;
  v_loss := inventory.virtual_location('inventory_loss', v_company);
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, is_inventory, reason)
  values (v_company, p_variant_id, v_unit, abs(v_diff), 'confirmed',
          case when v_diff > 0 then v_loss else p_location_id end, case when v_diff > 0 then p_location_id else v_loss end, true, p_reason)
  returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, abs(v_diff), p_lot_id,
          case when v_diff > 0 then v_loss else p_location_id end, case when v_diff > 0 then p_location_id else v_loss end);
  perform inventory.movement_done(v_movement);
  return v_movement;
end $$;
comment on function inventory.adjust(bigint, bigint, numeric, bigint, text) is '@action Set the counted on-hand quantity of a variant at an internal location (optionally one lot). Books the difference as a stock movement from/to the inventory-loss location. Returns the adjustment movement id, or null when the count matches.';

create function inventory.scrap(p_variant_id bigint, p_quantity numeric, p_location_id bigint, p_lot_id bigint default null, p_reason text default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_company bigint; v_scrap bigint; v_movement bigint; v_unit bigint;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select coalesce(company_id, core.company_id()) into v_company from inventory.location where id = p_location_id;
  select id into v_scrap from inventory.location where is_scrap and company_id is not distinct from v_company limit 1;
  if v_scrap is null then
    insert into inventory.location (name, kind, company_id, is_scrap) values ('Scrap', 'inventory_loss', v_company, true) returning id into v_scrap;
  end if;
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, is_scrap, reason)
  values (v_company, p_variant_id, v_unit, p_quantity, 'confirmed', p_location_id, v_scrap, true, p_reason) returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, p_quantity, p_lot_id, p_location_id, v_scrap);
  perform inventory.movement_done(v_movement);
  return v_movement;
end $$;
comment on function inventory.scrap(bigint, numeric, bigint, bigint, text) is '@action Scrap a quantity of a variant from a location (damaged, expired). Returns the scrap movement id.';

-- =====================================================================
-- Replenishment: turn a need at a location into stock movements / purchases / production
-- =====================================================================
create function inventory.find_rule(p_variant_id bigint, p_location_id bigint, p_warehouse_id bigint default null, p_route_ids bigint[] default '{}')
returns inventory.supply_rule language sql stable as $$
  select r.* from inventory.supply_rule r
    join inventory.supply_route rt on rt.id = r.route_id and rt.active
   where r.active and r.action <> 'push'
     and r.dest_location_id in (with recursive up as (select id, parent_id from inventory.location where id = p_location_id
                                                      union all select l.id, l.parent_id from inventory.location l join up on l.id = up.parent_id) select id from up)
     and (r.route_id = any(p_route_ids)
          or r.route_id in (select route_id from inventory.product_supply_route pr join catalog.variant v on v.product_id = pr.product_id where v.id = p_variant_id)
          or r.route_id in (select route_id from inventory.warehouse_supply_route where p_warehouse_id is null or warehouse_id = p_warehouse_id))
   order by (r.route_id = any(p_route_ids)) desc,
            (r.route_id in (select route_id from inventory.product_supply_route pr join catalog.variant v on v.product_id = pr.product_id where v.id = p_variant_id)) desc,
            r.sequence, r.id
   limit 1
$$;

create function inventory.replenish(
  p_variant_id bigint, p_qty numeric, p_unit_id bigint, p_location_id bigint, p_origin text, p_group_key text,
  p_company_id bigint default core.company_id(), p_party_id bigint default null, p_date timestamptz default now(),
  p_warehouse_id bigint default null, p_route_ids bigint[] default '{}', p_values jsonb default '{}', p_depth int default 0)
returns bigint language plpgsql set app.action = 'on' as $$
declare r inventory.supply_rule; v_transfer bigint; v_movement bigint; ot inventory.transfer_type; v_up bigint; v_method text; v_avail numeric;
begin
  if p_depth > 8 then perform core.fail('route_loop', 'supply rules form a loop'); end if;
  r := inventory.find_rule(p_variant_id, p_location_id, p_warehouse_id, p_route_ids);
  if r.id is null then
    perform core.fail('no_rule', format('no replenishment rule brings variant %s to location %s', p_variant_id, p_location_id),
                      'Add a supply route with a pull, buy or manufacture rule for this location.');
  end if;
  if r.action = 'buy' then
    return purchasing.replenish(p_variant_id, p_qty, p_unit_id, p_company_id, p_origin, p_group_key, p_date, r.transfer_type_id, p_location_id);
  elsif r.action = 'manufacture' then
    return mfg.replenish(p_variant_id, p_qty, p_unit_id, p_company_id, p_origin, p_group_key, p_date, p_location_id);
  end if;
  select * into ot from inventory.transfer_type where id = r.transfer_type_id;
  select id into v_transfer from inventory.transfer
   where group_key = p_group_key and transfer_type_id = r.transfer_type_id and state in ('draft','waiting','ready')
     and source_location_id = r.source_location_id and dest_location_id = p_location_id limit 1;
  if v_transfer is null then
    insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, scheduled_at, origin, group_key, carrier_id, ship_policy)
    values (p_company_id, r.transfer_type_id, p_party_id, r.source_location_id, p_location_id, p_date - make_interval(days => r.delay_days), p_origin, p_group_key,
            (p_values ->> 'carrier_id')::bigint, coalesce(p_values ->> 'ship_policy', 'partial'))
    returning id into v_transfer;
  end if;
  v_method := r.supply_method;
  if v_method = 'stock_then_order' then
    select available into v_avail from inventory.available(p_variant_id, r.source_location_id);
    v_method := case when v_avail >= core.unit_convert(p_qty, p_unit_id, (select p.unit_id from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id))
                     then 'from_stock' else 'to_order' end;
  end if;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, scheduled_at,
                              origin, group_key, party_id, supply_method, rule_id, description, extra)
  values (p_company_id, v_transfer, p_variant_id, p_unit_id, p_qty, r.source_location_id, p_location_id, p_date - make_interval(days => r.delay_days),
          p_origin, p_group_key, p_party_id, v_method, r.id, p_values ->> 'description', coalesce(p_values -> 'links', '{}'))
  returning id into v_movement;
  if v_method = 'to_order' then
    v_up := inventory.replenish(p_variant_id, p_qty, p_unit_id, r.source_location_id, p_origin, p_group_key, p_company_id, p_party_id,
                              p_date - make_interval(days => r.delay_days), p_warehouse_id, p_route_ids, p_values, p_depth + 1);
    insert into inventory.movement_link (from_movement_id, to_movement_id)
    select u.id, v_movement from inventory.movement u where u.group_key = p_group_key and u.variant_id = p_variant_id
       and u.dest_location_id = r.source_location_id and u.state not in ('done','cancelled') and u.id <> v_movement
    on conflict do nothing;
  end if;
  return v_movement;
end $$;
comment on function inventory.replenish(bigint, numeric, bigint, bigint, text, text, bigint, bigint, timestamptz, bigint, bigint[], jsonb, int) is 'Satisfy a need for a variant at a location by applying the first matching supply rule: creates a stock movement (grouped into a transfer per group_key), and chains further needs for to-order supply, or creates purchase / production orders. Returns the id of the movement (or of the purchase line / production order) created. Used by sales, production and replenishment; p_values.links is copied to movement.extra (e.g. {"sales_order_line_id": 1}).';

create function inventory.landed_cost_validate(p_landed_cost_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare lc inventory.landed_cost; l record; v_total numeric; m record; v_share numeric; v_rest numeric; v_kept numeric; v_date date; v_lines jsonb := '[]'; v_entry bigint;
begin
  perform core.require_row('inventory.landed_cost', p_landed_cost_id, 'write');
  select * into lc from inventory.landed_cost where id = p_landed_cost_id for update;
  if lc.state <> 'draft' then perform core.fail('landed_cost_done', 'landed cost is already validated'); end if;
  v_date := accounting.open_date(lc.company_id, lc.date);
  for l in select * from inventory.landed_cost_line where landed_cost_id = lc.id order by id loop
    select sum(case l.allocation_basis when 'equal' then 1 when 'by_quantity' then mv.done_qty when 'by_weight' then mv.done_qty * coalesce(v.weight, p.weight, 0)
                                       when 'by_volume' then mv.done_qty * coalesce(v.volume, p.volume, 0) else coalesce(mv.value, 0) end)
      into v_total from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id
     where mv.transfer_id = any(lc.transfer_ids) and mv.state = 'done';
    if coalesce(v_total, 0) = 0 then perform core.fail('landed_cost_base', format('cannot split "%s": allocation base is zero', l.name)); end if;
    v_rest := l.amount;
    for m in select mv.id, mv.company_id, mv.variant_id, mv.done_qty, mv.value, coalesce(v.weight, p.weight, 0) as w, coalesce(v.volume, p.volume, 0) as vol,
                    p.unit_id, mv.unit_id as munit, p.name, coalesce(c.valuation, 'periodic') as valuation, coalesce(c.costing_method, 'standard') as costing_method,
                    row_number() over (order by mv.id) = count(*) over () as is_last
               from inventory.movement mv join catalog.variant v on v.id = mv.variant_id join catalog.product p on p.id = v.product_id
               left join catalog.category c on c.id = p.category_id
              where mv.transfer_id = any(lc.transfer_ids) and mv.state = 'done' order by mv.id loop
      -- the last movement takes the rounding rest, so the whole cost is allocated to the cent
      v_share := case when m.is_last then v_rest
                      else round(l.amount * (case l.allocation_basis when 'equal' then 1 when 'by_quantity' then m.done_qty when 'by_weight' then m.done_qty * m.w
                                               when 'by_volume' then m.done_qty * m.vol else coalesce(m.value, 0) end) / v_total, 2) end;
      v_rest := v_rest - v_share;
      update inventory.movement set value = coalesce(value, 0) + v_share,
             unit_cost = (coalesce(value, 0) + v_share) / nullif(core.unit_convert(done_qty, m.munit, m.unit_id), 0),
             extra = extra || jsonb_build_object('landed_cost', coalesce((extra ->> 'landed_cost')::numeric, 0) + v_share)
       where id = m.id;
      -- what is still on hand of this receipt takes its share into stock; the share of what already left is a cost of the period
      -- (at standard cost, stock stays at the standard: all of it is a price difference)
      select round(v_share * greatest(remaining_qty, 0) / quantity, 2) into v_kept
        from inventory.valuation_layer where movement_id = m.id and kind = 'in' and quantity > 0 and m.costing_method <> 'standard';
      v_kept := coalesce(v_kept, 0);
      if v_kept <> 0 then
        update inventory.valuation_layer set remaining_value = remaining_value + v_kept where movement_id = m.id and kind = 'in';
        insert into inventory.valuation_layer (company_id, variant_id, date, kind, value, movement_id, landed_cost_id, description)
        values (m.company_id, m.variant_id, v_date, 'landed_cost', v_kept, m.id, lc.id, l.name);
        perform inventory.refresh_cost(m.variant_id, m.company_id);
      end if;
      if m.valuation = 'perpetual' then
        if l.account_id is null then
          perform core.fail('landed_cost_account', format('"%s" needs the account the cost was booked to', l.name),
                            'Set account_id on the landed cost line (the account of the vendor bill line, e.g. freight to allocate).', 'account_id');
        end if;
        v_lines := v_lines || jsonb_build_array(
          jsonb_build_object('account_id', inventory.stock_account(m.variant_id, m.company_id, 'valuation'), 'amount', v_kept, 'name', l.name || ': ' || m.name, 'variant_id', m.variant_id),
          jsonb_build_object('account_id', inventory.stock_account(m.variant_id, m.company_id, case when m.costing_method = 'standard' then 'price_difference' else 'variation' end),
                             'amount', v_share - v_kept, 'name', l.name || ': ' || m.name, 'variant_id', m.variant_id),
          jsonb_build_object('account_id', l.account_id, 'amount', -v_share, 'name', l.name));
      end if;
    end loop;
  end loop;
  update inventory.landed_cost set state = 'done', name = coalesce(name, core.next_number('inventory.landed_cost', lc.company_id, lc.date, 'LC/')) where id = lc.id
  returning name into lc.name;
  v_entry := inventory.stock_entry(lc.company_id, v_date, 'Landed cost ' || lc.name, lc.name, v_lines);
  update inventory.landed_cost set journal_entry_id = v_entry where id = lc.id;
  update inventory.valuation_layer set journal_entry_id = v_entry where landed_cost_id = lc.id;
end $$;
comment on function inventory.landed_cost_validate(bigint) is '@action Allocate the landed-cost lines over the done stock movements of the listed transfers (by value, quantity, weight, volume or equally). The share of goods still on hand raises their value and unit cost; the share of goods already gone is a cost of the period, as is all of it at standard cost (price difference). For perpetual categories it posts the entry (dated the landed cost''s date, or the first open day): stock and stock variation against each line''s account. [when state in (draft)]';

create function inventory.carrier_price(p_carrier_id bigint, p_weight numeric, p_volume numeric, p_order_total numeric, p_quantity numeric)
returns numeric language plpgsql stable as $$
declare c inventory.carrier; r inventory.carrier_rate; v numeric;
begin
  select * into c from inventory.carrier where id = p_carrier_id;
  if c.free_above is not null and p_order_total >= c.free_above then return 0; end if;
  if c.pricing = 'fixed' then return round(c.fixed_price * (1 + c.margin_percent / 100.0), 2); end if;
  if c.pricing = 'provider' then return null; end if;
  for r in select * from inventory.carrier_rate where carrier_id = c.id order by sequence, id loop
    v := case r.variable when 'weight' then p_weight when 'volume' then p_volume when 'price' then p_order_total else p_quantity end;
    if v <= r.max_value then
      return round((r.base_price + r.factor * case r.factor_variable when 'weight' then p_weight when 'volume' then p_volume when 'price' then p_order_total else p_quantity end)
                   * (1 + c.margin_percent / 100.0), 2);
    end if;
  end loop;
  perform core.fail('carrier_no_rate', 'no rate rule of this carrier matches the shipment');
end $$;
comment on function inventory.carrier_price(bigint, numeric, numeric, numeric, numeric) is '@action Shipping price of a carrier for a shipment (weight, volume, order total, quantity). Returns null for provider-priced carriers (ask the provider API). Read-only.';
