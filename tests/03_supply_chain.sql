\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare wh bigint; stock bigint; w bigint; bolt bigint; po bigint; so bigint; t bigint; bo bigint; bill bigint; inv bigint; r record; ret bigint; v_lead bigint; pid bigint;
begin
  insert into inventory.warehouse (name, code) values ('Main', 'WH') returning id, stock_location_id into wh, stock;
  select stock_location_id into stock from inventory.warehouse where id = wh;
  select id into w from catalog.variant where product_id = 1;
  select id into bolt from catalog.variant where product_id = 3;
  perform pg_temp.eq((select count(*) from inventory.transfer_type where warehouse_id = wh), 4::bigint, 'warehouse bootstrap: transfer types');
  insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days) values (11, 1, 50, 1, 0, 3), (11, 1, 45, 1, 100, 3), (11, 3, 1, 1, 0, 2);
  update catalog.product set purchase_unit_id = 2 where id = 3;  -- bolts bought by the dozen

  -- purchase: 120 widgets (qty break 45) and 10 dozen bolts
  insert into purchasing.purchase_order (party_id) values (11) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (po, w, 120), (po, bolt, 10);
  perform pg_temp.eq((select net_total from purchasing.purchase_order where id = po), 5520.00, 'PO total uses vendor price breaks');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  perform pg_temp.eq((select state from inventory.transfer where id = t), 'ready', 'receipt ready');
  -- receive 100 of 120 widgets, all bolts -> backorder for 20
  update inventory.movement_line ml set quantity = 100, picked = true from inventory.movement m where m.id = ml.movement_id and m.transfer_id = t and m.variant_id = w;
  update inventory.movement_line ml set picked = true from inventory.movement m where m.id = ml.movement_id and m.transfer_id = t and m.variant_id = bolt;
  bo := inventory.transfer_validate(t);
  perform pg_temp.eq(bo is not null, true, 'backorder created');
  perform pg_temp.eq((select on_hand from inventory.available(w)), 100::numeric, 'widgets on hand');
  perform pg_temp.eq((select on_hand from inventory.available(bolt)), 120::numeric, 'bolts on hand in units (10 dozen)');
  perform pg_temp.eq((select cost from catalog.variant where id = w), 45.000000, 'average cost from receipt');
  perform pg_temp.eq((select cost from catalog.variant where id = bolt), 1.000000, 'bolt cost per unit');
  perform pg_temp.eq((select receipt_status from purchasing.purchase_order where id = po), 'partial', 'PO receipt status');
  bill := purchasing.order_create_bill(po, 'VB-77', current_date, true);
  perform pg_temp.eq((select net_total from accounting.journal_entry where id = bill), 4620.00, 'bill for received qty only');
  perform pg_temp.eq((select bill_status from purchasing.purchase_order where id = po), 'nothing', 'PO nothing more to bill until rest received');

  -- CRM -> quotation -> order
  insert into core.stage (scope, name, sequence, is_won) values ('crm.lead','New',1,false),('crm.lead','Won',9,true);
  insert into crm.lead (name, type, contact_name, company_name, email, expected_revenue) values ('150 widgets', 'lead', 'Jane Roe', 'Roe Ltd', 'jane@roe.test', 15000) returning id into v_lead;
  pid := crm.lead_convert(v_lead);
  perform pg_temp.eq((select name from core.party where id = (select parent_id from core.party where id = pid)), 'Roe Ltd', 'lead conversion creates company + contact');
  insert into sales.sales_order (party_id, lead_id) values (pid, v_lead) returning id into so;
  insert into sales.sales_order_line (order_id, variant_id, quantity) values (so, w, 150), (so, (select id from catalog.variant where product_id = 2), 4);
  select * into r from sales.sales_order where id = so;
  perform pg_temp.eq(r.net_total, 15600.00, 'SO untaxed (list prices)');
  perform pg_temp.eq(r.gross_total, 18876.00, 'SO total with default taxes');
  perform sales.order_confirm(so);
  perform pg_temp.eq((select status from crm.lead where id = v_lead), 'won', 'opportunity won on confirmation');
  select id into t from inventory.transfer where group_key = 'sales.sales_order:' || so;
  perform pg_temp.eq((select state from inventory.transfer where id = t), 'ready', 'delivery partially reserved -> ready');
  perform pg_temp.eq((select reserved from inventory.available(w)), 100::numeric, '100 reserved of 150');
  bo := inventory.transfer_validate(t);
  perform pg_temp.eq((select delivered_qty from sales.sales_order_line where order_id = so and variant_id = w), 100::numeric, 'delivered qty follows stock movement');
  perform pg_temp.eq((select delivery_status from sales.sales_order where id = so), 'partial', 'SO delivery status');
  perform pg_temp.eq((select state from inventory.transfer where id = bo), 'waiting', 'delivery backorder waits for stock');
  -- receive the PO backorder, then the delivery backorder becomes available
  perform inventory.transfer_validate((select id from inventory.transfer where group_key = 'purchasing.purchase_order:' || po and state <> 'done'));
  perform pg_temp.eq(inventory.transfer_confirm(bo), 'ready', 'backorder ready after receipt');
  perform pg_temp.eq((select reserved from inventory.available(w)), 20::numeric, 'only 20 available to reserve');
  perform inventory.transfer_validate(bo, false);
  perform pg_temp.eq((select delivered_qty from sales.sales_order_line where order_id = so and variant_id = w), 120::numeric, 'delivered 120, rest cancelled');
  perform pg_temp.eq((select on_hand from inventory.available(w)), 0::numeric, 'stock is zero');

  -- invoice: widgets (policy order) full 150, service 4h
  inv := sales.order_create_invoice(so, null, true);
  perform pg_temp.eq((select net_total from accounting.journal_entry where id = inv), 15600.00, 'invoice from order');
  perform pg_temp.eq((select invoicing_status from sales.sales_order where id = so), 'invoiced', 'SO invoiced');
  perform accounting.register_payment(array[inv], 3);
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv), 'paid', 'invoice paid');

  -- customer return of 5 widgets, inventory adjustment, scrap
  select id into t from inventory.transfer where group_key = 'sales.sales_order:' || so and state = 'done' order by id limit 1;
  ret := inventory.transfer_return(t, jsonb_build_object((select id from inventory.movement where transfer_id = t)::text, 5));
  perform inventory.transfer_validate(ret);
  perform pg_temp.eq((select delivered_qty from sales.sales_order_line where order_id = so and variant_id = w), 115::numeric, 'return reduces delivered qty');
  perform inventory.adjust(w, stock, 8);
  perform inventory.scrap(w, 1, stock, null, 'damaged');
  perform pg_temp.eq((select on_hand from inventory.available(w)), 7::numeric, 'on hand after return, count and scrap');
  perform pg_temp.eq((select sum(quantity) from inventory.stock_on_hand where variant_id = w), 7::numeric, 'stock_on_hand view agrees');

  -- to-order purchase: route "buy to order" on bolts
  insert into inventory.supply_route (name) values ('To order') returning id into t;
  insert into inventory.supply_rule (route_id, name, action, source_location_id, dest_location_id, transfer_type_id, supply_method, sequence)
  select t, 'To order stock->customer', 'pull', stock, inventory.virtual_location('customer', 1), id, 'to_order', 1 from inventory.transfer_type where warehouse_id = wh and code = 'outgoing';
  insert into inventory.product_supply_route values (4, t);
  insert into catalog.supplier_price (party_id, product_id, price, currency_id) values (11, 4, 250, 1);
  insert into sales.sales_order (party_id) values (10) returning id into so;
  insert into sales.sales_order_line (order_id, variant_id, quantity) values (so, (select id from catalog.variant where product_id = 4), 2);
  perform sales.order_confirm(so);
  perform pg_temp.eq((select state from inventory.transfer where group_key = 'sales.sales_order:' || so), 'waiting', 'to-order delivery waits');
  select order_id into po from purchasing.purchase_order_line where group_key = 'sales.sales_order:' || so;
  perform pg_temp.eq(po is not null, true, 'to-order sale created an RFQ line');
  perform purchasing.order_confirm(po);
  perform inventory.transfer_validate((select id from inventory.transfer where group_key = 'purchasing.purchase_order:' || po));
  perform pg_temp.eq((select state from inventory.transfer where group_key = 'sales.sales_order:' || so), 'ready', 'to-order delivery ready after receipt');
end $$;

-- ---------------------------------------------------------------------
-- As API users: a confirmed purchase order stays what the vendor agreed to, stock balances change only with stock
-- movements, and stock actions stay within the request's companies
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
insert into inventory.location (name, kind, company_id) values ('Elsewhere stock', 'internal', 9301) returning id as loc_x \gset
insert into core.party (name, kind) values ('Bea Buyer', 'person') returning id as p_buyer \gset
insert into core.app_user (login, party_id, company_id) values ('bea.buyer', :p_buyer, 1) returning id as u_buyer \gset
insert into core.party (name, kind) values ('Walt Warehouse', 'person') returning id as p_store \gset
insert into core.app_user (login, party_id, company_id) values ('walt.warehouse', :p_store, 1) returning id as u_store \gset
insert into core.user_role select :u_buyer, id from core.role where code = 'purchase_user';
insert into core.user_role select :u_store, id from core.role where code = 'inventory_user';
select id as w from catalog.variant where product_id = 1 \gset
select stock_location_id as stock from inventory.warehouse where code = 'WH' \gset
insert into purchasing.purchase_order (party_id) values (11) returning id as po_c \gset
insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (:po_c, :w, 10) returning id as pol_c \gset
insert into purchasing.purchase_order (party_id) values (11) returning id as po_d \gset
insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (:po_d, :w, 10) returning id as pol_d \gset

-- the buyer
select set_config('app.user_id', :'u_buyer', false) \g /dev/null
select core.request_role() as r_buyer \gset
set role :"r_buyer";
select purchasing.order_confirm(:po_c) \g /dev/null
select pg_temp.eq((select is_locked and approved_by = :u_buyer from purchasing.purchase_order where id = :po_c), true, 'confirming a purchase order locks it and records who confirmed it');
select pg_temp.fails(format('update purchasing.purchase_order_line set unit_price = 0.01, quantity = 1000 where id = %s', :pol_c), 'order_locked', 'a locked order''s lines cannot be changed');
select pg_temp.fails(format('update purchasing.purchase_order set is_locked = false where id = %s', :po_c), 'action_only', 'the lock is not a field one clears');
select pg_temp.fails(format('update purchasing.purchase_order set approved_by = null where id = %s', :po_c), 'action_only', 'nor is who confirmed the order');
select pg_temp.fails(format('select purchasing.order_set_locked(%s, false)', :po_c), '42501', 'a buyer cannot unlock a confirmed order');
update purchasing.purchase_order_line set unit_price = 40, quantity = 12 where id = :pol_d;
select pg_temp.eq((select net_total from purchasing.purchase_order where id = :po_d), 480.00, 'an RFQ''s lines stay editable');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
select core.request_role() as r_admin \gset
set role :"r_admin";
select purchasing.order_set_locked(:po_c, false) \g /dev/null
select pg_temp.eq((select is_locked from purchasing.purchase_order where id = :po_c), false, 'an administrator unlocks it');
reset role;
select set_config('app.user_id', :'u_buyer', false) \g /dev/null
set role :"r_buyer";
select pg_temp.fails(format('update purchasing.purchase_order_line set unit_price = 0.01, quantity = 1000 where id = %s', :pol_c), 'order_confirmed', 'unlocked, a confirmed line''s price and quantity still hold');
select pg_temp.fails(format('insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (%s, %s, 1000)', :po_c, :w), 'order_confirmed', 'no line is added to a confirmed order');
select pg_temp.fails(format('delete from purchasing.purchase_order_line where id = %s', :pol_c), 'order_confirmed', 'nor taken off it');
update purchasing.purchase_order_line set name = 'Widgets, blue' where id = :pol_c;
select pg_temp.eq((select name = 'Widgets, blue' and unit_price = 50 and quantity = 10 from purchasing.purchase_order_line where id = :pol_c), true, 'its description can still be corrected');
select purchasing.order_set_locked(:po_c) \g /dev/null
select pg_temp.eq((select is_locked from purchasing.purchase_order where id = :po_c), true, 'the buyer locks it again');
reset role;

-- the warehouse
select set_config('app.user_id', :'u_store', false) \g /dev/null
select core.request_role() as r_store \gset
set role :"r_store";
select sum(quantity) as onhand from inventory.stock_level where variant_id = :w and location_id = :stock \gset
select pg_temp.fails(format('update inventory.stock_level set quantity = quantity + 1000 where variant_id = %s and location_id = %s', :w, :stock), 'action_only', 'on-hand stock is not written directly');
select pg_temp.fails(format('update inventory.stock_level set reserved_qty = reserved_qty + 5 where variant_id = %s and location_id = %s', :w, :stock), 'action_only', 'nor are reservations');
select pg_temp.fails(format('insert into inventory.stock_level (company_id, variant_id, location_id, lot_id, quantity) values (1, %s, %s, null, 1000)', :w, :loc_x), 'action_only', 'nor is a balance created holding stock');
select pg_temp.fails(format('update inventory.stock_level set location_id = %s where variant_id = %s and location_id = %s', (select id from inventory.location where name = 'Scrap' limit 1), :w, :stock),
                     'stock_level_locked', 'a balance does not move to another location');
select pg_temp.fails(format('delete from inventory.stock_level where variant_id = %s and location_id = %s', :w, :stock), 'stock_level_locked', 'nor does stock disappear with its balance');
update inventory.stock_level set counted_qty = :onhand + 3 where variant_id = :w and location_id = :stock;
select pg_temp.eq((select sum(quantity) from inventory.stock_level where variant_id = :w and location_id = :stock), :onhand::numeric, 'a count is entered without changing stock');
select inventory.adjust(:w, :stock, :onhand + 3) as adj \gset
select pg_temp.eq((select sum(quantity) from inventory.stock_level where variant_id = :w and location_id = :stock), :onhand + 3::numeric, 'the count is applied by a stock movement');
select pg_temp.eq((select state from inventory.movement where id = :adj), 'done', 'which is on record');
select pg_temp.fails(format('select inventory.adjust(%s, %s, 50)', :w, :loc_x), 'not_found', 'another company''s stock cannot be adjusted');
select pg_temp.fails(format('select inventory.scrap(%s, 1, %s)', :w, :loc_x), 'not_found', 'nor scrapped');
select pg_temp.fails(format('select inventory.count_scan(%s, %L)', :loc_x, 'SKU-NONE'), 'not_found', 'nor counted');
select pg_temp.fails('select inventory.replenish(9301)', 'not_found', 'nor replenished');
select inventory.adjust(:w, :stock, :onhand) \g /dev/null
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
select purchasing.order_cancel(id) from purchasing.purchase_order where id in (:po_c, :po_d) \g /dev/null

-- lead assignment stays within the request's companies
insert into crm.team (name, company_id, auto_assigns) values ('Elsewhere sales', 9301, true) returning id as team_x \gset
insert into crm.team_member (team_id, user_id) values (:team_x, 1);
insert into crm.lead (name, company_id, team_id) values ('Elsewhere prospect', 9301, :team_x) returning id as lead_x \gset
insert into core.party (name, kind) values ('Sol Manager', 'person') returning id as p_sm \gset
insert into core.app_user (login, party_id, company_id) values ('sol.manager', :p_sm, 1) returning id as u_sm \gset
insert into core.user_role select :u_sm, id from core.role where code = 'sales_manager';
select set_config('app.user_id', :'u_sm', false) \g /dev/null
select core.request_role() as r_sm \gset
set role :"r_sm";
select crm.assign_leads() \g /dev/null
reset role;
select pg_temp.eq((select owner_id from crm.lead where id = :lead_x), null::bigint, 'assigning leads leaves another company''s leads alone');
set role :"r_sm";
select pg_temp.fails(format('select crm.assign_leads(%s)', :team_x), 'not_found', 'nor assigns for another company''s team');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null

-- a confirmed sales order stays what the customer agreed to
insert into core.party (name, kind) values ('Sam Seller', 'person') returning id as p_sp \gset
insert into core.app_user (login, party_id, company_id) values ('sam.seller', :p_sp, 1) returning id as u_sp \gset
insert into core.user_role select :u_sp, id from core.role where code in ('employee', 'sales_user');
insert into sales.sales_order (id, party_id, owner_id, name) overriding system value values (9701, 10, :u_sp, 'S-LOCK-TEST') returning id as so_c \gset
insert into sales.sales_order_line (id, order_id, variant_id, quantity) overriding system value values (9701, :so_c, :w, 1) returning id as sol_c \gset
select set_config('app.user_id', :'u_sp', false) \g /dev/null
select core.request_role() as r_sp \gset
set role :"r_sp";
select sales.order_confirm(:so_c) \g /dev/null
select pg_temp.eq((select is_locked from sales.sales_order where id = :so_c), true, 'confirming a sales order locks it');
select pg_temp.fails(format('update sales.sales_order_line set unit_price = 1 where id = %s', :sol_c), 'order_locked', 'a locked order''s lines cannot be changed');
select pg_temp.fails(format('update sales.sales_order set is_locked = false where id = %s', :so_c), 'action_only', 'the lock is not a field one clears');
select pg_temp.fails(format('select sales.order_set_locked(%s, false)', :so_c), '42501', 'a salesperson cannot unlock a confirmed order');
reset role;
select set_config('app.user_id', :'u_sm', false) \g /dev/null
set role :"r_sm";
select sales.order_set_locked(:so_c, false) \g /dev/null
reset role;
select set_config('app.user_id', :'u_sp', false) \g /dev/null
set role :"r_sp";
select pg_temp.fails(format('update sales.sales_order_line set unit_price = 1, quantity = 50 where id = %s', :sol_c), 'order_confirmed', 'unlocked by a sales manager, a confirmed line''s price and quantity still hold');
select pg_temp.fails(format('insert into sales.sales_order_line (order_id, variant_id, quantity) values (%s, %s, 5)', :so_c, :w), 'order_confirmed', 'no line is added to a confirmed order');
select pg_temp.fails(format('delete from sales.sales_order_line where id = %s', :sol_c), 'order_confirmed', 'nor taken off it');
update sales.sales_order_line set name = 'Widget, gift wrapped' where id = :sol_c;
select pg_temp.eq((select name from sales.sales_order_line where id = :sol_c), 'Widget, gift wrapped', 'its description can still be corrected');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
select sales.order_cancel(:so_c) \g /dev/null
