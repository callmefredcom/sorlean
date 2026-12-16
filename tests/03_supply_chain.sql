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
