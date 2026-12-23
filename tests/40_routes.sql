\set ON_ERROR_STOP 1
-- Supply routes: a need at a location takes the first rule that brings goods there, a route forced on the order line
-- first, then the product's routes, then the warehouse's. A two-step delivery (pick, then ship) chains its movements, so
-- the shipment waits for the pick and cancelling the order frees both; stock_then_order ships from the dock while it
-- holds enough; a buy rule to the customers' location buys for direct delivery (dropship), so nothing enters the
-- warehouse; a manufacture rule raises a production order for the sale; a need nobody serves and a chain that loops are
-- refused; routes belong to their company and are written by inventory users only.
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
-- the transfers and movements a sales order made
create or replace function pg_temp.transfers(p_so bigint) returns table (id bigint, transfer_type_id bigint, state text, source_location_id bigint, dest_location_id bigint)
language sql as $$ select id, transfer_type_id, state, source_location_id, dest_location_id from inventory.transfer where group_key = 'sales.sales_order:' || p_so order by id $$;
create or replace function pg_temp.movements(p_so bigint) returns table (id bigint, state text, supply_method text, rule_id bigint, source_location_id bigint, dest_location_id bigint)
language sql as $$ select id, state, supply_method, rule_id, source_location_id, dest_location_id from inventory.movement where group_key = 'sales.sales_order:' || p_so order by id $$;

-- a site of its own, with an output dock between its stock and the customers
insert into inventory.warehouse (name, code) values ('Routes site', 'RT') returning id as wh \gset
select stock_location_id as stock, root_location_id as root from inventory.warehouse where id = :wh \gset
insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Output', 'internal', :root, 1, :wh) returning id as dock \gset
select inventory.virtual_location('customer', 1) as cust \gset
select inventory.virtual_location('supplier', 1) as supp \gset
select id as t_out from inventory.transfer_type where warehouse_id = :wh and code = 'outgoing' \gset
select id as t_int from inventory.transfer_type where warehouse_id = :wh and code = 'internal' \gset
select id as default_rule from inventory.supply_rule where warehouse_id = :wh and action = 'pull' \gset
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route widget', 'goods', true, 1, 1, 10) returning id as pw \gset
select id as vw from catalog.variant where product_id = :pw \gset
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route gadget', 'goods', true, 1, 1, 20) returning id as pg \gset
select id as vg from catalog.variant where product_id = :pg \gset
select inventory.adjust(:vw, :stock, 20), inventory.adjust(:vg, :stock, 20) \g /dev/null

-- ── a two-step delivery: pick from stock to the dock, then ship from the dock; the product's route beats the warehouse's
insert into inventory.supply_route (name, selectable_on) values ('Pick then ship', '{product}') returning id as r2 \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:r2, 'Pick: Stock → Output', 'pull', :stock, :dock, :t_int, 'from_stock', 10) returning id as rule_pick \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:r2, 'Ship: Output → Customers', 'pull', :dock, :cust, :t_out, 'to_order', 20) returning id as rule_ship \gset
insert into inventory.product_supply_route values (:pw, :r2);
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so1 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so1, :vw, 5);
select sales.order_confirm(:so1) \g /dev/null
select id as pick1 from pg_temp.transfers(:so1) where transfer_type_id = :t_int \gset
select id as ship1 from pg_temp.transfers(:so1) where transfer_type_id = :t_out \gset
select pg_temp.eq((select count(*) from pg_temp.transfers(:so1)), 2::bigint, 'a two-step route makes two transfers for the order');
select pg_temp.eq((select array_agg(rule_id order by id) from pg_temp.movements(:so1)), array[:rule_ship, :rule_pick]::bigint[],
                  'the shipment took the ship rule and the need it raised at the dock took the pick rule, not the warehouse''s one-step rule');
select pg_temp.eq((select (state, supply_method) from pg_temp.movements(:so1) where rule_id = :rule_ship), ('waiting'::text, 'to_order'::text), 'the shipment waits for the pick');
select pg_temp.eq((select state from pg_temp.movements(:so1) where rule_id = :rule_pick), 'reserved', 'the pick is reserved from stock');
select pg_temp.eq((select (p.state, s.state) from inventory.transfer p, inventory.transfer s where p.id = :pick1 and s.id = :ship1), ('ready'::text, 'waiting'::text),
                  'the pick is ready and the shipment waiting');
select pg_temp.eq((select count(*) from inventory.movement_link k join inventory.movement f on f.id = k.from_movement_id join inventory.movement t on t.id = k.to_movement_id
                    where f.rule_id = :rule_pick and t.rule_id = :rule_ship and f.group_key = 'sales.sales_order:' || :so1), 1::bigint, 'the shipment is chained to the pick');
select pg_temp.eq((select reserved from inventory.available(:vw, :stock)), 5::numeric, '5 reserved in stock, none at the dock yet');
select pg_temp.eq((select delivery_status from sales.sales_order where id = :so1), 'pending', 'the order''s delivery is pending');
select inventory.transfer_validate(:pick1) \g /dev/null
select pg_temp.eq((select (on_hand, reserved) from inventory.available(:vw, :dock)), (5::numeric, 5::numeric), 'after the pick the dock holds 5, reserved for the shipment');
select pg_temp.eq((select on_hand from inventory.available(:vw, :stock)), 15::numeric, 'and stock has 15 left');
select pg_temp.eq((select (s.state, m.state) from inventory.transfer s, pg_temp.movements(:so1) m where s.id = :ship1 and m.rule_id = :rule_ship), ('ready'::text, 'reserved'::text),
                  'finishing the pick releases the shipment');
select inventory.transfer_validate(:ship1) \g /dev/null
select pg_temp.eq((select (on_hand, reserved) from inventory.available(:vw)), (15::numeric, 0::numeric), 'after shipping, 15 on hand in all and nothing reserved');
select pg_temp.eq((select bool_and(state = 'done') from pg_temp.transfers(:so1)), true, 'both transfers are done');
select pg_temp.eq((select delivery_status from sales.sales_order where id = :so1), 'full', 'and the order is delivered');

-- ── cancelling the order in the middle of the chain frees both steps
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so2 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so2, :vw, 3);
select sales.order_confirm(:so2) \g /dev/null
select pg_temp.eq((select reserved from inventory.available(:vw, :stock)), 3::numeric, 'a second order reserves its pick');
select sales.order_cancel(:so2);
select pg_temp.eq((select array_agg(distinct state) from pg_temp.transfers(:so2)), array['cancelled'], 'cancelling the order cancels the pick and the shipment');
select pg_temp.eq((select bool_and(state = 'cancelled') from pg_temp.movements(:so2)), true, 'every movement of the chain is cancelled');
select pg_temp.eq((select reserved from inventory.available(:vw, :stock)), 0::numeric, 'and the reservation is released');

-- ── a product without a route of its own takes the warehouse's one-step delivery; a route forced on the line wins over both
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so3 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so3, :vg, 2);
select sales.order_confirm(:so3) \g /dev/null
select pg_temp.eq((select count(*) from pg_temp.transfers(:so3)), 1::bigint, 'the warehouse''s default route delivers in one step');
select pg_temp.eq((select (rule_id, state, source_location_id, dest_location_id) from pg_temp.movements(:so3)), (:default_rule::bigint, 'reserved'::text, :stock::bigint, :cust::bigint),
                  'straight from stock to the customer, reserved');
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so4 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity, route_ids) values (:so4, :vg, 2, array[:r2]::bigint[]);
select sales.order_confirm(:so4) \g /dev/null
select pg_temp.eq((select array_agg(rule_id order by id) from pg_temp.movements(:so4)), array[:rule_ship, :rule_pick]::bigint[], 'a route forced on the order line is taken before the warehouse''s');

-- ── stock_then_order: ship from the dock while it holds enough, otherwise pick first
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route gizmo', 'goods', true, 1, 1, 30) returning id as pz \gset
select id as vz from catalog.variant where product_id = :pz \gset
select inventory.adjust(:vz, :stock, 20), inventory.adjust(:vz, :dock, 4) \g /dev/null
insert into inventory.supply_route (name) values ('Ship from the dock, else pick') returning id as r3 \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:r3, 'Ship: Output → Customers, from the dock first', 'pull', :dock, :cust, :t_out, 'stock_then_order', 10) returning id as rule_ship3 \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:r3, 'Pick: Stock → Output', 'pull', :stock, :dock, :t_int, 'from_stock', 20) returning id as rule_pick3 \gset
insert into inventory.product_supply_route values (:pz, :r3);
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so5 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so5, :vz, 3);
select sales.order_confirm(:so5) \g /dev/null
select pg_temp.eq((select array_agg((supply_method, state)::text order by id) from pg_temp.movements(:so5)), array['(from_stock,reserved)'], '3 wanted, 4 at the dock: shipped from the dock, no pick');
select pg_temp.eq((select state from pg_temp.transfers(:so5)), 'ready', 'the shipment is ready at once');
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so6 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so6, :vz, 10);
select sales.order_confirm(:so6) \g /dev/null
select pg_temp.eq((select array_agg((rule_id, supply_method, state)::text order by id) from pg_temp.movements(:so6)),
                  array[format('(%s,to_order,waiting)', :rule_ship3), format('(%s,from_stock,reserved)', :rule_pick3)], '10 wanted, 1 left at the dock: the shipment waits for a pick of 10');
select pg_temp.eq((select sum(demand_qty) from inventory.movement where group_key = 'sales.sales_order:' || :so6 and rule_id = :rule_pick3), 10::numeric, 'the pick is for the whole quantity');

-- ── dropship: a buy rule to the customers' location buys for direct delivery; nothing enters the warehouse
insert into inventory.transfer_type (warehouse_id, name, code, sequence_prefix, default_source_location_id, default_dest_location_id)
values (:wh, 'Dropship', 'dropship', 'RT/DS/', :supp, :cust) returning id as t_ds \gset
insert into inventory.supply_route (name) values ('Dropship') returning id as rds \gset
insert into inventory.supply_rule (route_id, name, action, dest_location_id, transfer_type_id, sequence) values (:rds, 'Buy for the customer', 'buy', :cust, :t_ds, 10);
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route drop', 'goods', true, 1, 1, 12) returning id as pd \gset
select id as vd from catalog.variant where product_id = :pd \gset
insert into inventory.product_supply_route values (:pd, :rds);
insert into catalog.supplier_price (party_id, product_id, price, currency_id) values (11, :pd, 7, 1);
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so7 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so7, :vd, 4) returning id as sol7 \gset
select sales.order_confirm(:so7) \g /dev/null
select order_id as po7 from purchasing.purchase_order_line where group_key = 'sales.sales_order:' || :so7 \gset
select pg_temp.eq((select (party_id, transfer_type_id, dest_location_id, state) from purchasing.purchase_order where id = :po7), (11::bigint, :t_ds::bigint, :cust::bigint, 'draft'::text),
                  'the sale raised a request for quotation to the vendor, of the dropship type, delivered to the customers'' location');
select pg_temp.eq((select quantity from purchasing.purchase_order_line where order_id = :po7), 4::numeric, 'for the quantity sold');
select pg_temp.eq((select count(*) from pg_temp.transfers(:so7)), 0::bigint, 'the sale has no delivery of its own');
select pg_temp.eq((select count(*) from inventory.movement where sales_order_line_id = :sol7), 0::bigint, 'and no stock movement is attributed to its line');
select purchasing.order_confirm(:po7) \g /dev/null
select id as ds7 from inventory.transfer where group_key = 'purchasing.purchase_order:' || :po7 \gset
select pg_temp.eq((select (source_location_id, dest_location_id, state) from inventory.transfer where id = :ds7), (:supp::bigint, :cust::bigint, 'ready'::text),
                  'confirming the purchase makes a transfer from the vendor straight to the customer');
select inventory.transfer_validate(:ds7) \g /dev/null
select pg_temp.eq((select (state, done_qty) from inventory.movement where transfer_id = :ds7), ('done'::text, 4::numeric), 'the vendor delivered 4');
select pg_temp.eq((select on_hand from inventory.available(:vd)), 0::numeric, 'and nothing entered the warehouse');
select pg_temp.eq((select receipt_status from purchasing.purchase_order where id = :po7), 'full', 'the purchase is received in full');

-- ── manufacture: a make-to-order route raises a production order for the sale, and the shipment waits for it
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route assembly', 'goods', true, 1, 1, 50) returning id as pa \gset
select id as va from catalog.variant where product_id = :pa \gset
insert into mfg.bom (product_id, quantity, unit_id) values (:pa, 1, 1) returning id as bom \gset
insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id) values (:bom, :vw, 2, 1);
insert into inventory.supply_route (name) values ('Make to order') returning id as rmo \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:rmo, 'Ship: Stock → Customers', 'pull', :stock, :cust, :t_out, 'to_order', 10) returning id as rule_ship_mo \gset
insert into inventory.supply_rule (route_id, name, action, dest_location_id, sequence) values (:rmo, 'Make', 'manufacture', :stock, 20);
insert into inventory.product_supply_route values (:pa, :rmo);
insert into sales.sales_order (party_id, warehouse_id) values (10, :wh) returning id as so8 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:so8, :va, 2);
select sales.order_confirm(:so8) \g /dev/null
select id as mo8 from mfg.production_order where origin = 'sales.sales_order:' || :so8 \gset
select pg_temp.eq((select (variant_id, quantity, state, dest_location_id, warehouse_id) from mfg.production_order where id = :mo8), (:va::bigint, 2::numeric, 'confirmed'::text, :stock::bigint, :wh::bigint),
                  'the sale raised a confirmed production order for 2, delivered to the site''s stock');
select pg_temp.eq((select reserved from inventory.available(:vw, :stock)), 4::numeric, 'its components are reserved: 2 widgets each');
select pg_temp.eq((select (rule_id, state) from pg_temp.movements(:so8) where dest_location_id = :cust), (:rule_ship_mo::bigint, 'waiting'::text), 'the shipment waits for production');

-- ── refusals: a need nobody serves, and a chain that loops
insert into inventory.location (name, kind, company_id) values ('Nowhere', 'internal', 1) returning id as nowhere \gset
select pg_temp.denied(format('select inventory.replenish(%s, 1, 1, %s, ''routes test'', ''routes:nowhere'')', :vw, :nowhere), 'no_rule', 'a need at a location no rule serves is refused');
insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price) values ('Route loop', 'goods', true, 1, 1, 1) returning id as pl \gset
select id as vl from catalog.variant where product_id = :pl \gset
insert into inventory.supply_route (name) values ('Loop') returning id as rloop \gset
insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
values (:rloop, 'Output → Stock, to order', 'pull', :dock, :stock, :t_int, 'to_order', 10), (:rloop, 'Stock → Output, to order', 'pull', :stock, :dock, :t_int, 'to_order', 20);
insert into inventory.product_supply_route values (:pl, :rloop);
select pg_temp.denied(format('select inventory.replenish(%s, 1, 1, %s, ''routes test'', ''routes:loop'')', :vl, :stock), 'route_loop', 'two to-order rules feeding each other are refused as a loop');
select pg_temp.eq((select count(*) from inventory.movement where group_key = 'routes:loop'), 0::bigint, 'and the refusal left no movement behind');

-- ── who sees and writes routes: an inventory user sees their company's, not another company's; an employee writes none
insert into core.party (name, kind) values ('Routes Other Co', 'company') returning id as op \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Routes Other Co', :op, 1, 1) returning id as oc \gset
insert into inventory.supply_route (name, company_id) values ('Another company''s route', :oc) returning id as ro \gset
insert into core.party (name, kind, company_id) values ('Routes Keeper', 'person', 1) returning id as kp \gset
insert into core.app_user (login, party_id, kind, company_id) values ('routes.keeper', :kp, 'internal', 1) returning id as ku \gset
insert into core.user_role (user_id, role_id) select :ku, id from core.role where code in ('employee', 'inventory_user');
insert into core.party (name, kind, company_id) values ('Routes Clerk', 'person', 1) returning id as cp \gset
insert into core.app_user (login, party_id, kind, company_id) values ('routes.clerk', :cp, 'internal', 1) returning id as cu \gset
insert into core.user_role (user_id, role_id) select :cu, id from core.role where code = 'employee';
select core.api_key_create(:ku, 'routes keeper') as kk \gset
select core.api_key_create(:cu, 'routes clerk') as kc \gset
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'kk', null) x \gset
set local role :"dbr";
select pg_temp.eq((select array_agg(id order by id) from inventory.supply_route where id in (:r2, :ro)), array[:r2]::bigint[], 'an inventory user sees their company''s route and not another company''s');
select pg_temp.eq((select count(*) from inventory.supply_rule where route_id = :r2), 2::bigint, 'with its rules');
insert into inventory.supply_route (name) values ('Keeper''s route') returning id as rk \gset
select pg_temp.eq((select company_id from inventory.supply_route where id = :rk), 1::bigint, 'and a route they create belongs to their company');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'kc', null) x \gset
set local role :"dbr";
select pg_temp.denied('insert into inventory.supply_route (name) values (''Clerk''''s route'')', '42501', 'an employee without inventory rights creates no route');
update inventory.supply_rule set active = false where id = :rule_ship;
commit;
select pg_temp.eq((select active from inventory.supply_rule where id = :rule_ship), true, 'and their update of a rule changes nothing, the rule being out of their sight');
