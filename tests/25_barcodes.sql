\set ON_ERROR_STOP 1
-- Scanning (sql/31_barcodes.sql): one lookup for barcodes, SKUs and lots; picking a receipt and a delivery by scanning;
-- counting a location by scanning; in-store barcodes, label data, and searching a barcode finds the product.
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
declare w bigint; w2 bigint; stock bigint; shelf bigint; before numeric; wh inventory.warehouse; t bigint; d bigint; back bigint; r jsonb; v_code text; n int;
begin
  -- a product of its own, so reservations made by other tests do not count
  insert into catalog.product (name, kind, is_stocked, unit_id, sales_price) values ('Scanner test kit', 'goods', true, 1, 20);
  select v.id into w from catalog.variant v join catalog.product p on p.id = v.product_id where p.name = 'Scanner test kit';
  select id into w2 from catalog.variant where product_id = 3;
  select * into wh from inventory.warehouse where code = 'WH'; stock := wh.stock_location_id;
  update catalog.variant set barcode = '5400000000011' where id = w;     -- not a valid EAN: printed as code128
  update catalog.variant set barcode = '036000291452', sku = 'BOLT-M8' where id = w2;   -- a valid UPC-A

  -- the lookup
  perform pg_temp.eq(catalog.find_code('5400000000011') ->> 'variant_id', w::text, 'a barcode finds its variant');
  perform pg_temp.eq(catalog.find_code('0036000291452') ->> 'variant_id', w2::text, 'a UPC read as EAN-13 (leading zero) finds the same variant');
  perform pg_temp.eq(catalog.find_code(' bolt-m8 ') ->> 'matched', 'sku', 'a SKU matches too, whatever the case and spaces');
  perform pg_temp.eq(catalog.find_code('nothing-here') ->> 'kind', 'none', 'an unknown code is none');
  perform pg_temp.eq(catalog.barcode_symbology('036000291452'), 'upca', 'a valid UPC-A prints as UPC-A');
  perform pg_temp.eq(catalog.barcode_symbology('5400000000011'), 'code128', 'a wrong check digit prints as Code 128');

  -- searching the barcode finds the product, not only the variant
  perform pg_temp.eq((select count(*) from core.search('036000291452') s where s.entity = 'catalog.product' and s.id = 3), 1::bigint, 'searching a barcode finds the product');

  before := coalesce((select on_hand from inventory.available(w2, stock)), 0);
  -- a receipt of 5: two scanned, validated -> 2 in stock, 3 on a backorder
  insert into inventory.transfer (transfer_type_id, source_location_id, dest_location_id)
  values ((select id from inventory.transfer_type where warehouse_id = wh.id and code = 'incoming'), inventory.virtual_location('supplier'), stock) returning id into t;
  insert into inventory.movement (transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id)
  values (t, w2, (select unit_id from catalog.product where id = 3), 5, inventory.virtual_location('supplier'), stock);
  r := inventory.transfer_scan(t, '036000291452');
  perform pg_temp.eq(r ->> 'message', (select name from catalog.product where id = 3) || ': 1 of 5', 'a scan picks one and says where the line stands');
  r := inventory.transfer_scan(t, 'BOLT-M8');
  perform pg_temp.eq((r ->> 'done')::numeric, 2::numeric, 'scanning the SKU picks the second');
  r := inventory.transfer_scan(t, 'BOLT-M8', 2);
  r := inventory.transfer_scan(t, 'BOLT-M8', -2);
  perform pg_temp.eq((r ->> 'done')::numeric, 2::numeric, 'a negative scan takes back units scanned too many');
  perform pg_temp.denied(format('select inventory.transfer_scan(%s, %L, -5)', t, 'BOLT-M8'), 'invalid_quantity', 'not more than was scanned');
  perform pg_temp.denied(format('select inventory.transfer_scan(%s, %L)', t, '5400000000011'), 'not_on_transfer', 'a product not on the receipt is refused');
  perform pg_temp.denied(format('select inventory.transfer_scan(%s, %L)', t, 'nothing-here'), 'unknown_code', 'an unknown code is refused');
  back := inventory.transfer_validate(t);
  perform pg_temp.eq((select on_hand from inventory.available(w2, stock)) - before, 2::numeric, 'validating moves exactly what was scanned');
  perform pg_temp.eq((select demand_qty from inventory.movement where transfer_id = back), 3::numeric, 'and the rest waits on a backorder');

  -- a delivery of 3 from reserved stock: one scanned, the reservation stays right
  perform inventory.adjust(w, stock, 10);
  insert into inventory.transfer (transfer_type_id, source_location_id, dest_location_id)
  values ((select id from inventory.transfer_type where warehouse_id = wh.id and code = 'outgoing'), stock, inventory.virtual_location('customer')) returning id into d;
  insert into inventory.movement (transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id)
  values (d, w, 1, 3, stock, inventory.virtual_location('customer'));
  r := inventory.transfer_scan(d, '5400000000011');
  perform pg_temp.eq((select reserved_qty from inventory.stock_level where variant_id = w and location_id = stock), 3::numeric, 'splitting a reserved line keeps the reservation');
  perform pg_temp.eq((select count(*) from inventory.movement_line where movement_id = (select id from inventory.movement where transfer_id = d) and picked), 1::bigint, 'one picked line of one');
  back := inventory.transfer_validate(d);
  perform pg_temp.eq((select on_hand from inventory.available(w, stock)), 9::numeric, 'one left the warehouse');
  perform pg_temp.eq((select reserved_qty from inventory.stock_level where variant_id = w and location_id = stock), 2::numeric, 'the backorder holds the other two');
  perform pg_temp.denied(format('select inventory.transfer_scan(%s, %L)', d, '5400000000011'), 'transfer_closed', 'a done transfer cannot be scanned');
  -- where the product stands: 9 on hand, 2 promised on the backorder, a forecast of 7; below a minimum of 8 it is low
  perform pg_temp.eq((select on_hand || '/' || outgoing || '/' || forecast || '/' || status from inventory.stock_status where variant_id = w and warehouse_id = wh.id), '9/2/7/ok', 'stock status: on hand, outgoing, forecast');
  insert into inventory.reorder_rule (variant_id, warehouse_id, location_id, min_qty, max_qty) values (w, wh.id, stock, 8, 20);
  perform pg_temp.eq((select status from inventory.stock_status where variant_id = w and warehouse_id = wh.id), 'low', 'under the reorder minimum once orders are served: low');
  insert into inventory.transfer (transfer_type_id, source_location_id, dest_location_id)
  values ((select id from inventory.transfer_type where warehouse_id = wh.id and code = 'outgoing'), stock, inventory.virtual_location('customer')) returning id into d;
  insert into inventory.movement (transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id) values (d, w, 1, 30, stock, inventory.virtual_location('customer'));
  perform inventory.transfer_confirm(d);
  perform pg_temp.eq((select status from inventory.stock_status where variant_id = w and warehouse_id = wh.id), 'short', 'more promised than there is: short');

  -- counting by scanning, on a shelf of the warehouse: nothing changes until the count is applied
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Shelf A', 'internal', stock, wh.company_id, wh.id) returning id into shelf;
  perform inventory.adjust(w2, shelf, 2);
  perform inventory.count_scan(shelf, '036000291452'); perform inventory.count_scan(shelf, '036000291452'); perform inventory.count_scan(shelf, '036000291452', 2);
  r := inventory.count_scan(shelf, '036000291452', -1);
  perform pg_temp.eq(r ->> 'message', (select name from catalog.product where id = 3) || ': 3 counted, 2 expected', 'scans add up, a negative one corrects');
  perform pg_temp.eq((select on_hand from inventory.available(w2, shelf)), 2::numeric, 'stock is untouched while counting');
  perform pg_temp.eq(inventory.apply_count(shelf), 1, 'applying the count adjusts the counted product');
  perform pg_temp.eq((select on_hand from inventory.available(w2, shelf)), 3::numeric, 'stock now says what was counted');
  perform pg_temp.eq((select count(*) from inventory.stock_level where location_id = shelf and counted_qty is not null), 0::bigint, 'and the count is cleared');
  perform inventory.count_scan(shelf, 'BOLT-M8');
  perform pg_temp.eq(inventory.clear_count(shelf), 1, 'a count can be thrown away');
  perform pg_temp.denied(format('select inventory.count_scan(%s, %L)', inventory.virtual_location('customer'), 'BOLT-M8'), 'location_invalid', 'only internal locations are counted');

  -- in-store barcodes and labels
  update catalog.variant set barcode = null where product_id = 4;
  n := catalog.product_assign_barcodes(array[4::bigint]);
  perform pg_temp.eq(n >= 1, true, 'products without a barcode get one');
  select barcode into v_code from catalog.variant where product_id = 4 order by id limit 1;
  perform pg_temp.eq(left(v_code, 2) || '/' || catalog.barcode_symbology(v_code), '20/ean13', 'an in-store EAN-13 with prefix 20 and a valid check digit');
  perform pg_temp.eq(catalog.product_assign_barcodes(array[4::bigint]), 0, 'assigning again keeps the barcodes');
  r := catalog.product_labels(array[3::bigint, 4::bigint]);
  perform pg_temp.eq(r -> 0 ->> 'symbology', 'upca', 'the label prints the UPC as UPC');
  perform pg_temp.eq((r -> 0 ->> 'price')::numeric > 0, true, 'with the price taxes included');
end $$;
