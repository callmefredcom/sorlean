-- =====================================================================
-- SORlean · 31_barcodes — scanning. One lookup for every scanned code
-- (barcode, SKU or lot), picking a transfer by scanning its products,
-- counting a location by scanning what is on the shelf, in-store
-- barcodes for products that have none, and what a product label shows.
-- Clients only call these actions: a scan box, a camera and a printer.
-- =====================================================================

-- a product is found by the codes of its variants: searching a barcode finds the product
alter table catalog.product add column codes text[] not null default '{}';
comment on column catalog.product.codes is 'Barcodes and SKUs of the product''s active variants, so that searching a code finds the product (server maintained). [label: Codes]';

create function catalog.product_codes_refresh() returns trigger language plpgsql as $$
begin
  update catalog.product p
     set codes = coalesce((select array_agg(distinct c order by c) from catalog.variant v, unnest(array[v.barcode, v.sku]) c
                            where v.product_id = p.id and v.active and coalesce(c, '') <> ''), '{}')
   where p.id in (case when tg_op <> 'INSERT' then old.product_id end, case when tg_op <> 'DELETE' then new.product_id end);
  return null;
end $$;
create trigger variant_codes after insert or delete or update of barcode, sku, active, product_id on catalog.variant
  for each row execute function catalog.product_codes_refresh();

-- ---------------------------------------------------------------------
-- barcodes
-- ---------------------------------------------------------------------
create function catalog.ean_check_digit(p_digits text) returns text language sql immutable parallel safe as $$
  -- GS1 check digit of 7, 11 or 12 digits (EAN-8, UPC-A, EAN-13): weights 3 and 1 from the right
  select ((10 - (sum(substr(r, i, 1)::int * case when i % 2 = 1 then 3 else 1 end) % 10)) % 10)::text
    from (select reverse(p_digits) as r) x, generate_series(1, length(p_digits)) i
$$;
comment on function catalog.ean_check_digit(text) is 'GS1 check digit for the digits of an EAN-8, UPC-A or EAN-13 code without its last digit.';

create function catalog.barcode_symbology(p_code text) returns text language sql immutable parallel safe as $$
  select case
    when p_code is null or p_code = '' then null
    when p_code ~ '^\d{13}$' and right(p_code, 1) = catalog.ean_check_digit(left(p_code, 12)) then 'ean13'
    when p_code ~ '^\d{12}$' and right(p_code, 1) = catalog.ean_check_digit(left(p_code, 11)) then 'upca'
    when p_code ~ '^\d{8}$' and right(p_code, 1) = catalog.ean_check_digit(left(p_code, 7)) then 'ean8'
    when p_code ~ '^[\x20-\x7e]{1,48}$' then 'code128'
  end
$$;
comment on function catalog.barcode_symbology(text) is 'How a code is printed as bars: ean13, upca or ean8 when it is a valid GS1 number, else code128 for printable text; null when it cannot be printed.';

create function catalog.variant_label(p_variant_id bigint) returns text language sql stable as $$
  select string_agg(av.name, ', ' order by av.id)
    from catalog.variant_attribute_value vav join catalog.attribute_value av on av.id = vav.attribute_value_id where vav.variant_id = p_variant_id
$$;
comment on function catalog.variant_label(bigint) is 'The attribute values that tell a variant apart (Red, XL), or null for a product with one variant.';

-- the one lookup every scanner uses: till, transfers, counts, labels, search
create function catalog.find_code(p_code text) returns jsonb language plpgsql stable as $$
declare c text := nullif(btrim(p_code), ''); r jsonb;
begin
  if c is null then return jsonb_build_object('kind', 'none', 'code', p_code); end if;
  -- a barcode (a 12-digit UPC also matches the same code read as EAN-13 with a leading zero), then a SKU
  select jsonb_build_object('kind', 'variant', 'matched', m.how, 'variant_id', v.id, 'product_id', p.id, 'name', p.name, 'label', catalog.variant_label(v.id),
                            'barcode', v.barcode, 'sku', v.sku, 'lot_id', null, 'lot', null)
    into r
    from catalog.variant v join catalog.product p on p.id = v.product_id
    cross join lateral (select case when v.barcode in (c, '0' || c) or '0' || v.barcode = c then 'barcode' when lower(v.sku) = lower(c) then 'sku' end as how) m
   where v.active and p.active and p.deleted_at is null and m.how is not null and (p.company_id is null or p.company_id = any(core.company_ids()))
     and (v.barcode in (c, '0' || c) or '0' || v.barcode = c or lower(v.sku) = lower(c))
   order by m.how = 'barcode' desc, v.id limit 1;
  if r is not null then return r; end if;
  -- a lot or serial number
  select jsonb_build_object('kind', 'lot', 'matched', 'lot', 'variant_id', v.id, 'product_id', p.id, 'name', p.name, 'label', catalog.variant_label(v.id),
                            'barcode', v.barcode, 'sku', v.sku, 'lot_id', l.id, 'lot', l.name)
    into r
    from inventory.lot l join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
   where l.name = c and p.deleted_at is null and (l.company_id is null or l.company_id = any(core.company_ids())) order by l.id desc limit 1;
  return coalesce(r, jsonb_build_object('kind', 'none', 'code', c));
end $$;
comment on function catalog.find_code(text) is '@action What a scanned or typed code is: a product variant by its barcode (UPC and EAN-13 alike) or SKU, or a lot/serial number with its product. Returns {kind: variant | lot | none, variant_id, product_id, name, label, barcode, sku, lot_id, lot, matched}. Read-only.';

create function catalog.product_assign_barcodes(p_product_ids bigint[]) returns int language plpgsql set app.action = 'on' as $$
declare v record; v_code text; v_n int := 0;
begin
  perform core.require('catalog', 'write');
  for v in select va.id from catalog.variant va join catalog.product p on p.id = va.product_id
            where p.id = any(p_product_ids) and va.active and coalesce(va.barcode, '') = '' and p.deleted_at is null
              and (p.company_id is null or p.company_id = any(core.company_ids())) order by va.id loop
    -- GS1 prefix 20-29 is for numbers used inside one company: 20 + the variant id on 10 digits + the check digit
    v_code := '20' || lpad(v.id::text, 10, '0');
    v_code := v_code || catalog.ean_check_digit(v_code);
    continue when exists (select 1 from catalog.variant where barcode = v_code);
    update catalog.variant set barcode = v_code where id = v.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
comment on function catalog.product_assign_barcodes(bigint[]) is '@action Give the variants of these products that have no barcode an in-store EAN-13 (prefix 20, reserved by GS1 for use inside a company), so they can be labelled and scanned. Existing barcodes are kept. Returns how many variants got one.';

create function catalog.product_labels(p_product_ids bigint[]) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'variant_id', v.id, 'product_id', p.id, 'name', p.name, 'label', catalog.variant_label(v.id), 'sku', v.sku,
           'code', coalesce(nullif(v.barcode, ''), v.sku), 'symbology', catalog.barcode_symbology(coalesce(nullif(v.barcode, ''), v.sku)),
           'price', (accounting.compute_taxes(accounting.default_taxes(v.id, 'sale', coalesce(p.company_id, core.company_id())), p.sales_price + v.extra_price, 1, x.ccy) ->> 'total_included')::numeric,
           'currency', (select code from core.currency where id = x.ccy))
         order by array_position(p_product_ids, p.id), v.id), '[]')
    from catalog.product p join catalog.variant v on v.product_id = p.id and v.active
    cross join lateral (select currency_id as ccy from core.company where id = coalesce(p.company_id, core.company_id())) x
   where p.id = any(p_product_ids) and p.deleted_at is null
$$;
comment on function catalog.product_labels(bigint[]) is '@action What goes on the labels of these products, one entry per variant: name, variant, price taxes included with its currency, and the code to print as bars (the barcode, else the SKU) with its symbology (ean13, upca, ean8, code128; null when there is nothing to print). Read-only. [labels]';

-- ---------------------------------------------------------------------
-- picking a transfer by scanning
-- ---------------------------------------------------------------------
create function inventory.transfer_scan(p_transfer_id bigint, p_code text, p_quantity numeric default 1) returns jsonb
language plpgsql set app.action = 'on' as $$
declare t inventory.transfer; f jsonb; m inventory.movement; l record; v numeric := p_quantity; v_lot bigint; v_unit bigint; v_done numeric; v_demand numeric; v_line bigint;
begin
  perform core.require_row('inventory.transfer', p_transfer_id, 'write');
  if p_quantity is null or p_quantity = 0 then perform core.fail('invalid_quantity', 'scan a quantity', null, 'quantity'); end if;
  select * into t from inventory.transfer where id = p_transfer_id for update;
  if t.state in ('done', 'cancelled') then perform core.fail('transfer_closed', format('%s is already %s', t.name, t.state)); end if;
  if t.state = 'draft' then perform core.trust_begin(); perform inventory.transfer_confirm(t.id); perform core.trust_end(); end if;
  f := catalog.find_code(p_code);
  if f ->> 'kind' = 'none' then
    perform core.fail('unknown_code', format('no product has the code %s', btrim(p_code)), 'Check the code, or give the product this barcode.', 'code');
  end if;
  v_lot := (f ->> 'lot_id')::bigint;
  select * into m from inventory.movement where transfer_id = t.id and variant_id = (f ->> 'variant_id')::bigint and state not in ('done', 'cancelled') order by id limit 1;
  if not found then
    perform core.fail('not_on_transfer', format('%s is not on %s', f ->> 'name', t.name), 'Set it aside: it is not part of this transfer.', 'code');
  end if;
  select p.unit_id into v_unit from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = m.variant_id;
  -- a negative quantity takes back what was scanned too many: picked lines become prepared again, newest first
  if v < 0 then
    v := -v;
    if v > coalesce((select sum(quantity) from inventory.movement_line where movement_id = m.id and picked and (v_lot is null or lot_id = v_lot)), 0) then
      perform core.fail('invalid_quantity', format('only %s of %s were scanned', trim_scale(coalesce((select sum(quantity) from inventory.movement_line where movement_id = m.id and picked), 0)), f ->> 'name'), null, 'quantity');
    end if;
    for l in select * from inventory.movement_line where movement_id = m.id and picked and (v_lot is null or lot_id = v_lot) order by id desc loop
      exit when v <= 0;
      if l.quantity <= v then
        update inventory.movement_line set picked = false where id = l.id;
        v := v - l.quantity;
      else
        update inventory.movement_line set quantity = quantity - v where id = l.id;
        insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, lot_name, package_id, result_package_id, owner_id, source_location_id, dest_location_id, picked, is_reserved)
        values (l.movement_id, l.company_id, l.variant_id, v, l.lot_id, l.lot_name, l.package_id, l.result_package_id, l.owner_id, l.source_location_id, l.dest_location_id, false, l.is_reserved);
        v := 0;
      end if;
    end loop;
  end if;
  -- what was prepared comes first (the scanned lot's lines, then lines without a lot); a line is split when only part of it is scanned
  for l in select * from inventory.movement_line where movement_id = m.id and not picked and (v_lot is null or lot_id = v_lot or lot_id is null)
            order by (lot_id is not distinct from v_lot) desc, id loop
    exit when v <= 0;
    if l.quantity <= v then
      update inventory.movement_line set picked = true, lot_id = coalesce(lot_id, v_lot) where id = l.id;
      v := v - l.quantity;
    else
      insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, lot_name, package_id, result_package_id, owner_id, source_location_id, dest_location_id, picked, is_reserved)
      values (l.movement_id, l.company_id, l.variant_id, v, coalesce(l.lot_id, v_lot), l.lot_name, l.package_id, l.result_package_id, l.owner_id, l.source_location_id, l.dest_location_id, true, l.is_reserved);
      update inventory.movement_line set quantity = quantity - v where id = l.id;
      v := 0;
    end if;
  end loop;
  -- more than was prepared: onto the picked line (of that lot), or a new one
  if v > 0 then
    update inventory.movement_line set quantity = quantity + v
     where id = (select id from inventory.movement_line where movement_id = m.id and picked and lot_id is not distinct from v_lot order by id limit 1)
    returning id into v_line;
    if v_line is null then
      insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id, picked)
      values (m.id, m.company_id, m.variant_id, v, v_lot, m.source_location_id, inventory.putaway(m.variant_id, m.dest_location_id), true);
    end if;
  end if;
  select coalesce(sum(quantity), 0) into v_done from inventory.movement_line where movement_id = m.id and picked;
  v_demand := core.unit_convert(m.demand_qty, m.unit_id, v_unit);
  return jsonb_build_object('transfer_id', t.id, 'movement_id', m.id, 'variant_id', m.variant_id, 'name', f ->> 'name', 'lot', f ->> 'lot',
                            'done', trim_scale(v_done), 'demand', trim_scale(v_demand), 'complete', v_done >= v_demand, 'over', v_done > v_demand,
                            'message', format('%s: %s of %s%s', f ->> 'name', trim_scale(v_done), trim_scale(v_demand),
                                              case when v_done > v_demand then ' (more than expected)' when v_done = v_demand then ' ✓' else '' end));
end $$;
comment on function inventory.transfer_scan(bigint, text, numeric) is '@action Scan a product (barcode, SKU or lot) on a receipt, delivery or internal transfer: adds p_quantity (one by default; negative to take back units scanned too many) to what is picked for that product, taking prepared quantities first. Validating the transfer then moves exactly what was scanned, the rest going to a backorder. Fails with not_on_transfer when the product is not on it. Returns {name, done, demand, complete, over, message}. [when state in (draft, waiting, ready)]';

-- ---------------------------------------------------------------------
-- counting a location by scanning
-- ---------------------------------------------------------------------
create function inventory.count_scan(p_location_id bigint, p_code text, p_quantity numeric default 1) returns jsonb
language plpgsql set app.action = 'on' as $$
declare loc inventory.location; f jsonb; v_lot bigint; v_counted numeric; v_onhand numeric;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  if p_quantity is null or p_quantity = 0 then perform core.fail('invalid_quantity', 'scan a quantity', null, 'quantity'); end if;
  select * into loc from inventory.location where id = p_location_id;
  if not found or loc.kind <> 'internal' then perform core.fail('location_invalid', 'stock is counted in internal locations only'); end if;
  f := catalog.find_code(p_code);
  if f ->> 'kind' = 'none' then
    perform core.fail('unknown_code', format('no product has the code %s', btrim(p_code)), 'Check the code, or give the product this barcode.', 'code');
  end if;
  v_lot := (f ->> 'lot_id')::bigint;
  -- the product's row at this location, at zero when nothing was known to be there
  perform inventory.stock_level_add(coalesce(loc.company_id, core.company_id()), (f ->> 'variant_id')::bigint, loc.id, 0, v_lot);
  update inventory.stock_level set counted_qty = greatest(coalesce(counted_qty, 0) + p_quantity, 0), count_user_id = core.uid()
   where variant_id = (f ->> 'variant_id')::bigint and location_id = loc.id and lot_id is not distinct from v_lot and package_id is null and owner_id is null
  returning counted_qty, quantity into v_counted, v_onhand;
  return jsonb_build_object('location_id', loc.id, 'variant_id', (f ->> 'variant_id')::bigint, 'name', f ->> 'name', 'lot', f ->> 'lot',
                            'counted', trim_scale(v_counted), 'on_hand', trim_scale(v_onhand), 'difference', trim_scale(v_counted - v_onhand),
                            'message', format('%s: %s counted, %s expected', f ->> 'name', trim_scale(v_counted), trim_scale(v_onhand)));
end $$;
comment on function inventory.count_scan(bigint, text, numeric) is '@action Count stock by scanning: adds p_quantity (one by default; negative to correct a scan) to the counted quantity of the scanned product (or lot) at this location. Nothing changes in stock until inventory.apply_count. Returns {name, counted, on_hand, difference, message}.';

create function inventory.apply_count(p_location_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare q record; v_n int := 0;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  for q in select distinct s.variant_id, s.location_id, s.lot_id, sum(s.counted_qty) over (partition by s.variant_id, s.location_id, s.lot_id) as counted
             from inventory.stock_level s where s.location_id in (select inventory.location_tree(p_location_id)) and s.counted_qty is not null loop
    perform core.trust_begin(); perform inventory.adjust(q.variant_id, q.location_id, q.counted, q.lot_id, 'Stock count'); perform core.trust_end();
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
comment on function inventory.apply_count(bigint) is '@action Apply the counted quantities of a location and the locations inside it: each counted product is adjusted to its count (inventory.adjust), and its count is cleared. Products that were not counted are left as they are. Returns how many were adjusted.';

create function inventory.clear_count(p_location_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare v_n int;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  update inventory.stock_level set counted_qty = null, count_user_id = null where location_id in (select inventory.location_tree(p_location_id)) and counted_qty is not null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
comment on function inventory.clear_count(bigint) is '@action Throw away the counted quantities of a location (and the locations inside it) without changing stock, to start the count again. Returns how many counts were cleared.';
