\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare stock bigint; w bigint; bolt bigint; g bigint; wc bigint; b bigint; mo bigint; bo bigint; wo bigint; n int;
begin
  select stock_location_id into stock from inventory.warehouse where code = 'WH';
  select id into w from catalog.variant where product_id = 1; select id into bolt from catalog.variant where product_id = 3; select id into g from catalog.variant where product_id = 4;
  perform inventory.adjust(w, stock, 20); perform inventory.adjust(bolt, stock, 500);
  -- fixture: the parts are in stock, so their cost is set as schema code would
  perform core.trust_begin(); update catalog.variant set cost = 50 where id = w; update catalog.variant set cost = 1 where id = bolt; perform core.trust_end();
  insert into mfg.work_center (name, cost_per_hour) values ('Assembly', 60) returning id into wc;
  insert into mfg.bom (product_id, quantity, unit_id) values (4, 1, 1) returning id into b;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id) values (b, w, 2, 1), (b, bolt, 1, 2);
  insert into mfg.bom_operation (bom_id, name, work_center_id, duration_minutes) values (b, 'Assemble', wc, 30);
  perform pg_temp.eq(mfg.bom_cost(b), 142.0000, 'BoM standard cost: 2x50 + 12x1 + 0.5h x 60');
  insert into mfg.production_order (variant_id, quantity) values (g, 4) returning id into mo;
  perform mfg.production_confirm(mo);
  perform pg_temp.eq((select sum(missing) from mfg.production_availability(mo)), 0::numeric, 'components reserved');
  perform pg_temp.eq((select reserved from inventory.available(bolt)), 48::numeric, '4 dozen bolts reserved');
  select id into wo from mfg.work_order where production_id = mo;
  perform mfg.work_order_start(wo);
  perform pg_temp.eq((select state from mfg.production_order where id = mo), 'in_progress', 'MO in progress after starting work order');
  bo := mfg.production_done(mo, 3, 'G-LOT-1');
  perform pg_temp.eq((select quantity from mfg.production_order where id = bo), 1::numeric, 'backorder MO for the remaining unit');
  perform pg_temp.eq((select on_hand from inventory.available(g)), 5::numeric, 'finished goods received (2 bought earlier + 3)');
  perform pg_temp.eq((select on_hand from inventory.available(w)), 14::numeric, 'widgets consumed 6');
  perform pg_temp.eq((select round(unit_cost, 2) from mfg.production_order where id = mo), 142.00, 'actual unit cost = components 112 + standard work time 30');
  perform pg_temp.eq((select name from inventory.lot where variant_id = g), 'G-LOT-1', 'lot created for finished product');
  -- reorder rule triggers a purchase
  insert into inventory.reorder_rule (variant_id, warehouse_id, location_id, min_qty, max_qty) select w, id, stock_location_id, 50, 100 from inventory.warehouse where code = 'WH';
  n := inventory.replenish();
  perform pg_temp.eq(n, 1, 'one reorder rule triggered');
  perform pg_temp.eq((select sum(pl.quantity) from purchasing.purchase_order_line pl join purchasing.purchase_order po on po.id = pl.order_id where po.state = 'draft' and pl.variant_id = w), 88::numeric, 'RFQ for max - forecast (100 - (14 - 2 reserved for backorder))');
  perform pg_temp.eq(inventory.replenish(), 0, 'replenish is idempotent while RFQ is open');
end $$;
