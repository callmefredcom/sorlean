-- Perpetual stock valuation that keeps the stock accounts equal to the stock (the Inventory to GL acceptance test,
-- tests/31_inventory_to_gl.sql):
--   * inventory.valuation_layer: the stock valuation subledger, one row per movement in or out, landed cost and price
--     difference. Existing stock on hand gets one opening layer per variant and company, at its current cost.
--   * Goods received not invoiced (stock_input_account_id, per category or company): purchase receipts credit it and vendor
--     bills debit it at the order price; the bill's difference with the order price goes into the value of what is still on
--     hand, the rest to price_difference_account_id (purchasing.on_bill_posted). A refund of a bill keeps its order lines.
--   * Landed costs post their entry (stock, stock variation for what already left, against the bill's account).
--   * FIFO costing consumes the oldest layers; average cost is stock value / quantity on hand.
--   * inventory.transfer.accounting_date and mfg.production_order.accounting_date: stock is booked at the document's date,
--     moved to the first open day when its period is locked, never at the day it was keyed in.
--   * Standard cost: stock stays at the standard, every difference is a price difference. Negative stock is settled by the
--     next receipt: the difference with the cost the missing units left at is a correction of the period.
--   * accounting.load_pack maps the packs' stock_variation_account, stock_input_account and price_difference_account (new
--     companies; existing ones keep their settings).
--   * accounting.stock_valuation_check and invariant 8 (stock_value_drift) of core.check_invariants.

alter table accounting.category_account add column if not exists stock_input_account_id bigint references accounting.account;
comment on column accounting.category_account.stock_input_account_id is 'Goods received not invoiced (perpetual valuation): purchase receipts credit it and vendor bills debit it, at the order price. Empty: the company setting, else receipts are booked against the stock variation account.';
comment on column accounting.category_account.price_difference_account_id is 'Where a vendor bill''s difference with the order price goes when the goods are no longer in stock (perpetual valuation). Empty: the company setting, else the stock variation account.';
alter table inventory.transfer add column if not exists accounting_date date;
comment on column inventory.transfer.accounting_date is 'Date the stock value of this transfer is booked at (perpetual valuation). Empty: the day it is validated. A date in a locked period is booked on the first open day.';
alter table mfg.production_order add column if not exists accounting_date date;
comment on column mfg.production_order.accounting_date is 'Date the stock value of the consumption and the output is booked at (perpetual valuation). Empty: the day the order is completed. A date in a locked period is booked on the first open day.';
comment on column inventory.landed_cost.journal_entry_id is 'Entry booking the cost into stock (perpetual valuation), set by inventory.landed_cost_validate.';
comment on column inventory.landed_cost_line.account_id is 'Account the cost was booked to on the vendor bill (e.g. freight to allocate); credited when the cost moves into stock (perpetual valuation).';


create table if not exists inventory.valuation_layer (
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
create index if not exists valuation_layer_variant_id_company_id_date_idx on inventory.valuation_layer (variant_id, company_id, date);
create index if not exists valuation_layer_variant_id_company_id_idx on inventory.valuation_layer (variant_id, company_id) where remaining_qty <> 0;


create or replace function inventory.valuation_layer_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() then
    perform core.fail('valuation_layer_locked', 'the stock valuation subledger is written by stock actions only',
                      'Correct stock with inventory.adjust, or its value with a landed cost.');
  end if;
  return coalesce(new, old);
end $$;

drop trigger if exists valuation_layer_guard on inventory.valuation_layer;
create trigger valuation_layer_guard before update or delete on inventory.valuation_layer for each row execute function inventory.valuation_layer_guard();

create or replace function inventory.stock_account(p_variant_id bigint, p_company_id bigint, p_kind text) returns bigint language plpgsql stable as $$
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

create or replace function inventory.stock_entry(p_company_id bigint, p_date date, p_ref text, p_origin text, p_lines jsonb) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_entry bigint; l jsonb;
begin
  if not exists (select 1 from jsonb_array_elements(p_lines) x where coalesce((x ->> 'amount')::numeric, 0) <> 0) then return null; end if;
  if exists (select 1 from jsonb_array_elements(p_lines) x where coalesce((x ->> 'amount')::numeric, 0) <> 0 and x ->> 'account_id' is null) then
    perform core.fail('stock_account_missing', format('%s: a stock account is not configured', p_ref),
                      'Set the stock accounts of the product category (accounting.category_account) or the company settings stock_valuation_account_id, stock_variation_account_id and price_difference_account_id.');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (p_company_id, accounting.setting_id(p_company_id, 'misc_journal_id'), 'entry', p_date, (select currency_id from core.company where id = p_company_id), p_ref, p_origin)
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
comment on function inventory.stock_entry(bigint, date, text, text, jsonb) is 'Internal: posts a stock valuation entry in the miscellaneous journal.';

create or replace function inventory.consume_layers(p_variant_id bigint, p_company_id bigint, p_qty numeric, out value numeric, out missing numeric)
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

create or replace function inventory.refresh_cost(p_variant_id bigint, p_company_id bigint, p_fallback numeric default null) returns void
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

create or replace function inventory.movement_value(p_movement_id bigint, p_qty numeric, p_onhand numeric) returns void
language plpgsql set app.action = 'on' as $$
declare m inventory.movement; p record; v_in boolean; v_supplier boolean; v_date date; v_cost numeric; v_value numeric; v_used record; v_layer bigint;
        v_stock bigint; v_other bigint; v_order numeric; v_sign int; v_entry bigint; n record; v_left numeric; v_take numeric; v_booked numeric;
        v_actual numeric; v_covered numeric := 0; v_covered_value numeric := 0; v_correction numeric := 0;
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
  if p.valuation = 'perpetual' and accounting.setting_id(m.company_id, 'misc_journal_id') is not null then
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
                           'name', 'Negative stock settled: ' || p.name, 'variant_id', m.variant_id)));
      update inventory.movement set journal_entry_id = v_entry where id = m.id;
      update inventory.valuation_layer set journal_entry_id = v_entry where movement_id = m.id and journal_entry_id is null;
    end if;
  end if;
end $$;
comment on function inventory.movement_value(bigint, numeric, numeric) is 'Internal: values goods entering or leaving company stock (p_qty in the product unit, p_onhand before the move): writes the valuation layer, settles negative stock on receipt (the difference with the cost the missing units left at is a correction of the period), updates the cost and, for perpetual categories, posts the stock entry at the accounting date of the transfer or production order (the first open day when that period is locked).';

create or replace function inventory.movement_done(p_movement_id bigint) returns void language plpgsql set app.action = 'on' as $$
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

create or replace function inventory.landed_cost_validate(p_landed_cost_id bigint) returns void language plpgsql set app.action = 'on' as $$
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

create or replace function purchasing.order_unit_cost(p_line_id bigint) returns numeric language sql stable as $$
  select round(l.net_amount / nullif(l.quantity, 0) / o.currency_rate / core.unit_convert(1, l.unit_id, p.unit_id), 6)
    from purchasing.purchase_order_line l join purchasing.purchase_order o on o.id = l.order_id
    join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
   where l.id = p_line_id
$$;
comment on function purchasing.order_unit_cost(bigint) is 'Order price of a purchase line per product unit, in company currency at the order''s rate, after discount: what receipts are valued at, and what goods received not invoiced holds for each unit received or billed.';

create or replace function purchasing.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare o purchasing.purchase_order; ot inventory.transfer_type; v_transfer bigint; l record; v_movement bigint; v_dest bigint; v_src bigint; v_ccy_dec int;
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  select * into o from purchasing.purchase_order where id = p_order_id for update;
  if not found then perform core.fail('not_found', format('purchase order %s not found', p_order_id)); end if;
  if o.state not in ('draft','sent') then perform core.fail('order_not_rfq', format('order is %s; only draft or sent RFQs can be confirmed', o.state)); end if;
  if not exists (select 1 from purchasing.purchase_order_line where order_id = o.id and kind = 'product') then
    perform core.fail('order_empty', 'the RFQ has no product line');
  end if;
  update purchasing.purchase_order set state = 'confirmed', approved_by = core.uid(), approved_at = now() where id = o.id;
  select * into ot from inventory.transfer_type where id = o.transfer_type_id;
  if ot.id is not null and exists (select 1 from purchasing.purchase_order_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
                                    where pl.order_id = o.id and p.kind = 'goods') then
    v_src := inventory.virtual_location('supplier', o.company_id);
    v_dest := coalesce(o.dest_location_id, ot.default_dest_location_id);
    insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, scheduled_at, origin, group_key)
    values (o.company_id, ot.id, o.party_id, v_src, v_dest, coalesce(o.planned_at, now()), o.name, 'purchasing.purchase_order:' || o.id)
    returning id into v_transfer;
    for l in select pl.*, p.unit_id as product_unit from purchasing.purchase_order_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
              where pl.order_id = o.id and pl.kind = 'product' and p.kind = 'goods' and pl.quantity > 0 order by pl.sequence, pl.id loop
      insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, scheduled_at,
                                  origin, group_key, party_id, purchase_order_line_id, description, unit_cost)
      values (o.company_id, v_transfer, l.variant_id, l.unit_id, l.quantity, v_src, v_dest, coalesce(l.planned_at, now()),
              o.name, coalesce(l.group_key, 'purchasing.purchase_order:' || o.id), o.party_id, l.id, l.name,
              purchasing.order_unit_cost(l.id))
      returning id into v_movement;
      -- to-order supply: the stock movements waiting for this purchase are chained to the receipt
      if l.group_key is not null then
        insert into inventory.movement_link (from_movement_id, to_movement_id)
        select v_movement, d.id from inventory.movement d
         where d.group_key = l.group_key and d.variant_id = l.variant_id and d.source_location_id = v_dest
           and d.supply_method = 'to_order' and d.state not in ('done','cancelled')
        on conflict do nothing;
      end if;
    end loop;
    perform core.trust_begin(); perform inventory.transfer_confirm(v_transfer); perform core.trust_end();
  end if;
  perform purchasing.refresh_order(o.id);
  perform core.emit('purchasing.purchase_order.confirmed', 'purchasing.purchase_order', o.id, jsonb_build_object('name', o.name, 'party_id', o.party_id, 'gross_total', o.gross_total), o.company_id);
  return o.name;
end $$;
comment on function purchasing.order_confirm(bigint) is '@action Confirm an RFQ into a purchase order and create the incoming receipt for its goods. Returns the order number. [when state in (draft, sent)]';

create or replace function purchasing.bill_line_account() returns trigger language plpgsql as $$
begin
  if new.purchase_order_line_id is not null and new.account_id is null and new.kind = 'product'
     and exists (select 1 from accounting.journal_entry m where m.id = new.journal_entry_id and m.type in ('vendor_bill','vendor_credit_note'))
     and exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id join catalog.category c on c.id = p.category_id
                  where v.id = new.variant_id and p.is_stocked and c.valuation = 'perpetual') then
    new.account_id := inventory.stock_account(new.variant_id, (select company_id from accounting.journal_entry where id = new.journal_entry_id), 'input');
  end if;
  return new;
end $$;

drop trigger if exists bill_line_account on accounting.journal_line;
create trigger bill_line_account before insert on accounting.journal_line for each row execute function purchasing.bill_line_account();

create or replace function purchasing.on_bill_posted(p_journal_entry_id bigint, p_payload jsonb) returns void language plpgsql set app.action = 'on' as $$
declare b accounting.journal_entry; l record; lay record; v_date date; v_diff numeric; v_onhand numeric; v_kept numeric; v_left numeric; v_part numeric; v_lines jsonb := '[]'; v_entry bigint;
begin
  select * into b from accounting.journal_entry where id = p_journal_entry_id;
  if b.type not in ('vendor_bill','vendor_credit_note') then return; end if;
  v_date := accounting.open_date(b.company_id, b.date);
  for l in select ml.variant_id, ml.purchase_order_line_id, ml.account_id, ml.debit - ml.credit as amount, p.name,
                  core.unit_convert(ml.quantity, ml.unit_id, p.unit_id) as qty, c.costing_method
             from accounting.journal_line ml join catalog.variant v on v.id = ml.variant_id join catalog.product p on p.id = v.product_id
             join catalog.category c on c.id = p.category_id
            where ml.journal_entry_id = b.id and ml.kind = 'product' and ml.purchase_order_line_id is not null and p.is_stocked and c.valuation = 'perpetual'
              and ml.account_id = inventory.stock_account(ml.variant_id, b.company_id, 'input')
            order by ml.sequence, ml.id loop
    v_diff := l.amount - sign(l.amount) * round(abs(l.qty) * purchasing.order_unit_cost(l.purchase_order_line_id), 2);
    continue when v_diff = 0;
    select coalesce(sum(y.remaining_qty), 0) into v_onhand
      from inventory.valuation_layer y join inventory.movement mv on mv.id = y.movement_id
     where mv.purchase_order_line_id = l.purchase_order_line_id and y.kind = 'in' and y.remaining_qty > 0;
    -- (at standard cost, stock stays at the standard: the whole difference is a price difference)
    v_kept := case when l.qty <> 0 and l.costing_method <> 'standard' then round(v_diff * least(v_onhand, abs(l.qty)) / abs(l.qty), 2) else 0 end;
    if v_kept <> 0 then
      -- spread over the order's receipts still on hand, the last taking the rounding rest
      v_left := v_kept;
      for lay in select y.id, y.remaining_qty, row_number() over (order by y.date, y.id) = count(*) over () as is_last
                   from inventory.valuation_layer y join inventory.movement mv on mv.id = y.movement_id
                  where mv.purchase_order_line_id = l.purchase_order_line_id and y.kind = 'in' and y.remaining_qty > 0 order by y.date, y.id loop
        v_part := case when lay.is_last then v_left else round(v_kept * lay.remaining_qty / v_onhand, 2) end;
        update inventory.valuation_layer set remaining_value = remaining_value + v_part where id = lay.id;
        v_left := v_left - v_part;
      end loop;
      insert into inventory.valuation_layer (company_id, variant_id, date, kind, value, bill_id, description)
      values (b.company_id, l.variant_id, v_date, 'price_difference', v_kept, b.id, 'Price difference ' || b.name);
      perform inventory.refresh_cost(l.variant_id, b.company_id);
    end if;
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', l.account_id, 'amount', -v_diff, 'name', 'Price difference: ' || l.name, 'variant_id', l.variant_id),
      jsonb_build_object('account_id', inventory.stock_account(l.variant_id, b.company_id, 'valuation'), 'amount', v_kept, 'name', 'Price difference: ' || l.name, 'variant_id', l.variant_id),
      jsonb_build_object('account_id', inventory.stock_account(l.variant_id, b.company_id, 'price_difference'), 'amount', v_diff - v_kept, 'name', 'Price difference: ' || l.name, 'variant_id', l.variant_id));
  end loop;
  v_entry := inventory.stock_entry(b.company_id, v_date, 'Price difference ' || b.name, b.name, v_lines);
  update inventory.valuation_layer set journal_entry_id = v_entry where bill_id = b.id and journal_entry_id is null;
end $$;
comment on function purchasing.on_bill_posted(bigint, jsonb) is 'Hook on accounting.journal_entry.posted: books the difference between a vendor bill (or credit note) and the order price of the perpetual stock it bills, dated the bill''s date (or the first open day).';

insert into core.hook (topic, handler) values ('accounting.journal_entry.posted', 'purchasing.on_bill_posted') on conflict do nothing;

create or replace function purchasing.bill_reset_guard() returns trigger language plpgsql as $$
begin
  if exists (select 1 from inventory.valuation_layer where bill_id = old.id) then
    perform core.fail('bill_valued', 'the bill''s price difference is part of the stock value', 'Refund the bill with a credit note (accounting.journal_entry_reverse) instead.');
  end if;
  return new;
end $$;

drop trigger if exists bill_reset_guard on accounting.journal_entry;
create trigger bill_reset_guard before update of state on accounting.journal_entry
  for each row when (old.state = 'posted' and new.state <> 'posted') execute function purchasing.bill_reset_guard();

create or replace function accounting.journal_entry_reverse(p_journal_entry_id bigint, p_date date default current_date, p_reason text default null, p_post boolean default true)
returns bigint language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_new bigint; v_type text;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if m.state <> 'posted' then perform core.fail('entry_not_posted', 'only posted entries can be reversed'); end if;
  v_type := case m.type when 'customer_invoice' then 'customer_credit_note' when 'vendor_bill' then 'vendor_credit_note'
                        when 'customer_credit_note' then 'customer_invoice' when 'vendor_credit_note' then 'vendor_bill' else m.type end;
  insert into accounting.journal_entry (company_id, journal_id, type, date, invoiced_on, party_id, shipping_party_id, payment_term_id,
                               tax_regime_id, currency_id, ref, owner_id, origin, reversed_entry_id)
  values (m.company_id, m.journal_id, v_type, p_date, case when m.type <> 'entry' then p_date end, m.party_id, m.shipping_party_id, null,
          m.tax_regime_id, m.currency_id, format('Reversal of %s%s', m.name, coalesce(': ' || p_reason, '')), m.owner_id, m.name, m.id)
  returning id into v_new;
  if m.type = 'entry' then
    insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, party_id, name, debit, credit, currency_id, foreign_amount, analytic_distribution,
                                         tax_id, tax_base, tax_tags, tax_distribution_id, cash_basis_line_id)
    select v_new, company_id, kind, account_id, party_id, name, credit, debit, currency_id, -foreign_amount, analytic_distribution,
           tax_id, -tax_base, tax_tags, tax_distribution_id, cash_basis_line_id
      from accounting.journal_line where journal_entry_id = m.id order by id;
  else
    insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence,
                                         purchase_order_line_id)
    select v_new, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence,
           purchase_order_line_id   -- a refund of a purchase order's bill makes it billable again (sql/07_purchasing.sql)
      from accounting.journal_line where journal_entry_id = m.id and kind in ('product','section','note') order by sequence, id;
  end if;
  if p_post then
    perform core.trust_begin(); perform accounting.journal_entry_post(v_new); perform core.trust_end();
    perform core.trust_begin(); perform accounting.reconcile(array_agg(l.id)) from accounting.journal_line l join accounting.account a on a.id = l.account_id
      where l.journal_entry_id in (m.id, v_new) and a.type in ('receivable','payable') and l.balance_due <> 0
      having count(*) > 1; perform core.trust_end();
    perform accounting.refresh_payment_state(m.id);
  end if;
  return v_new;
end $$;
comment on function accounting.journal_entry_reverse(bigint, date, text, boolean) is '@action Create the reversing entry of a posted entry — a credit note for an invoice, a refund for a bill. With p_post it is posted and reconciled with the original. Returns the new entry id. [when state in (posted)]';

create or replace function accounting.stock_valuation_check(p_company_id bigint, p_as_of date default null)
returns table (account_id bigint, account_code text, ledger numeric, subledger numeric, difference numeric) language sql stable as $$
  -- the stock accounts of perpetual categories against the valuation subledger (inventory.valuation_layer)
  with sub as (
    select inventory.stock_account(x.variant_id, p_company_id, 'valuation') as account_id, sum(x.value) as value
      from (select y.variant_id, sum(y.value) as value from inventory.valuation_layer y
             where y.company_id = p_company_id and (p_as_of is null or y.date <= p_as_of) group by y.variant_id) x
      join catalog.variant v on v.id = x.variant_id join catalog.product p on p.id = v.product_id
      join catalog.category c on c.id = p.category_id and c.valuation = 'perpetual'
     group by 1),
  acc as (
    select stock_valuation_account_id as id from accounting.category_account where company_id = p_company_id and stock_valuation_account_id is not null
    union select accounting.setting_id(p_company_id, 'stock_valuation_account_id')
    union select account_id from sub)
  select a.id, a.code, coalesce(g.value, 0), coalesce(s.value, 0), coalesce(g.value, 0) - coalesce(s.value, 0)
    from accounting.account a
    left join sub s on s.account_id = a.id
    left join lateral (select sum(l.debit - l.credit) as value from accounting.journal_line l
                         join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
                        where l.account_id = a.id and (p_as_of is null or l.date <= p_as_of)) g on true
   where a.id in (select id from acc) and a.company_id = p_company_id
   order by a.code
$$;
comment on function accounting.stock_valuation_check(bigint, date) is '@action Stock valuation against the ledger (perpetual valuation), per stock account at a date (default: today): the balance of the account, the value of stock in the valuation subledger, and the difference, which must be zero. Run it before closing a period. Read-only.';

create or replace function core.check_invariants() returns table (check_name text, company_id bigint, entity text, entity_id bigint, detail text)
language sql stable as $$
  -- 1. every posted entry balances
  select 'entry_unbalanced', m.company_id, 'accounting.journal_entry', m.id, format('%s: debits - credits = %s', m.name, sum(l.debit - l.credit))
    from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id
   where m.state = 'posted' group by m.id having sum(l.debit - l.credit) <> 0
  union all
  -- 2. a line never has more left to settle than it carries, nor the opposite sign (over-reconciled)
  select 'over_reconciled', l.company_id, 'accounting.journal_line', l.id, format('balance %s, still due %s', l.debit - l.credit, l.balance_due)
    from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.balance_due <> 0 and (sign(l.balance_due) <> sign(l.debit - l.credit) or abs(l.balance_due) > abs(l.debit - l.credit))
  union all
  -- 3. a fully matched group has nothing left due
  select 'matched_but_due', l.company_id, 'accounting.journal_line', l.id, format('matching %s but %s still due', l.matching_ref, l.balance_due)
    from accounting.journal_line l where l.matching_ref is not null and l.balance_due <> 0
  union all
  -- 4. stock on hand is the sum of the stock movements done
  select 'stock_drift', coalesce(s.company_id, n.company_id), 'inventory.stock_level', s.id,
         format('variant %s at location %s: on hand %s, movements say %s', coalesce(s.variant_id, n.variant_id), coalesce(s.location_id, n.location_id),
                coalesce(s.quantity, 0), coalesce(n.qty, 0))
    from (select q.*, coalesce(q.lot_id, 0) as k_lot, coalesce(q.package_id, 0) as k_pack, coalesce(q.owner_id, 0) as k_owner
            from inventory.stock_level q) s
    full join (select x.company_id, x.variant_id, x.location_id, coalesce(x.lot_id, 0) as k_lot, coalesce(x.package_id, 0) as k_pack,
                      coalesce(x.owner_id, 0) as k_owner, sum(x.qty) as qty
                 from (select ml.company_id, ml.variant_id, ml.source_location_id as location_id, ml.lot_id, ml.package_id, ml.owner_id, -ml.quantity as qty
                         from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state = 'done'
                       union all
                       select ml.company_id, ml.variant_id, ml.dest_location_id, ml.lot_id, coalesce(ml.result_package_id, ml.package_id), ml.owner_id, ml.quantity
                         from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state = 'done') x
                 join inventory.location lo on lo.id = x.location_id and lo.kind in ('internal', 'transit')
                 join catalog.variant v on v.id = x.variant_id join catalog.product p on p.id = v.product_id and p.is_stocked
                group by 1, 2, 3, 4, 5, 6) n
      on n.variant_id = s.variant_id and n.location_id = s.location_id and n.k_lot = s.k_lot and n.k_pack = s.k_pack and n.k_owner = s.k_owner
   where coalesce(s.quantity, 0) <> coalesce(n.qty, 0)
  union all
  -- 5. what is reserved is what open movements hold
  select 'reservation_drift', coalesce(s.company_id, r.company_id), 'inventory.stock_level', s.id,
         format('variant %s at location %s: reserved %s, open movements hold %s', coalesce(s.variant_id, r.variant_id), coalesce(s.location_id, r.location_id),
                coalesce(s.reserved_qty, 0), coalesce(r.qty, 0))
    from (select q.*, coalesce(q.lot_id, 0) as k_lot, coalesce(q.package_id, 0) as k_pack, coalesce(q.owner_id, 0) as k_owner
            from inventory.stock_level q) s
    full join (select ml.company_id, ml.variant_id, ml.source_location_id as location_id, coalesce(ml.lot_id, 0) as k_lot, coalesce(ml.package_id, 0) as k_pack,
                      coalesce(ml.owner_id, 0) as k_owner, sum(ml.quantity) as qty
                 from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state not in ('done', 'cancelled')
                where ml.is_reserved group by 1, 2, 3, 4, 5, 6) r
      on r.variant_id = s.variant_id and r.location_id = s.location_id and r.k_lot = s.k_lot and r.k_pack = s.k_pack and r.k_owner = s.k_owner
   where coalesce(s.reserved_qty, 0) <> coalesce(r.qty, 0)
  union all
  -- 6. a done transfer has nothing left to move
  select 'transfer_half_done', t.company_id, 'inventory.transfer', t.id, format('%s is done but %s of its movements are not', t.name, count(*))
    from inventory.transfer t join inventory.movement m on m.transfer_id = t.id and m.state not in ('done', 'cancelled')
   where t.state = 'done' group by t.id
  union all
  -- 7. a cancelled order ships nothing more
  select 'order_open_moves', o.company_id, 'sales.sales_order', o.id, format('%s is cancelled but movement %s is %s', o.name, m.id, m.state)
    from sales.sales_order o join inventory.transfer t on t.group_key = 'sales.sales_order:' || o.id
    join inventory.movement m on m.transfer_id = t.id and m.state not in ('done', 'cancelled')
   where o.state = 'cancelled'
  union all
  -- 8. perpetual stock: the stock accounts hold what the valuation subledger says
  select 'stock_value_drift', c.id, 'accounting.account', x.account_id, format('%s: ledger %s, stock valuation %s', x.account_code, x.ledger, x.subledger)
    from core.company c cross join lateral accounting.stock_valuation_check(c.id) x
   where x.difference <> 0
$$;
comment on function core.check_invariants() is '@action Check the invariants no business state may break: posted entries balance, no line is reconciled beyond its amount, matched groups are settled, stock on hand equals the stock movements done, reservations equal what open movements hold, done transfers have nothing left to move, cancelled orders ship nothing, perpetual stock accounts equal the stock valuation. Returns one row per violation (none: all is well), limited to the rows you may see. Read-only.';

create or replace function accounting.load_pack(p_company_id bigint, p_pack jsonb) returns jsonb language plpgsql set app.action = 'on' as $$
declare
  d jsonb := coalesce(p_pack -> 'defaults', '{}'); v_digits int := coalesce((p_pack ->> 'code_digits')::int, 6);
  v_country bigint; r record; v_bank bigint; v_cash bigint; v_susp bigint; v_code text;
  v_inv bigint; v_bill bigint; v_misc bigint; v_exch bigint; v_bnk bigint; v_csh bigint; v_na int; v_nt int; v_nf int;
begin
  perform core.require('accounting', 'admin');
  if not exists (select 1 from core.company where id = p_company_id) then perform core.fail('not_found', 'company not found'); end if;
  if (select settings ? 'localisation_pack' from core.company where id = p_company_id) then
    perform core.fail('pack_loaded', format('company already uses pack %s', (select settings ->> 'localisation_pack' from core.company where id = p_company_id)),
                      'A company keeps one chart of accounts; create another company for another country.');
  end if;
  select id into v_country from core.country where code = p_pack ->> 'country';
  if v_country is null then perform core.fail('unknown_country', format('pack country %s is not in core.country', p_pack ->> 'country')); end if;

  for r in select key, value from jsonb_each(coalesce(p_pack -> 'country_groups', '{}')) loop
    update core.country set groups = array_append(groups, r.key)
     where code in (select jsonb_array_elements_text(r.value)) and not r.key = any(groups);
  end loop;

  -- chart of accounts
  insert into accounting.account (company_id, code, name, type, is_reconcilable, tags)
  select p_company_id, a ->> 'code', a ->> 'name', a ->> 'type',
         coalesce((a ->> 'is_reconcilable')::boolean, false) or a ->> 'type' in ('receivable', 'payable'),
         coalesce(array(select jsonb_array_elements_text(a -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'accounts') a
  on conflict (company_id, code) do nothing;
  get diagnostics v_na = row_count;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.account', acc.id, 'name', t.key, t.value
    from jsonb_array_elements(p_pack -> 'accounts') a join accounting.account acc on acc.company_id = p_company_id and acc.code = a ->> 'code',
         jsonb_each_text(coalesce(a -> 'translations', '{}')) t
  on conflict do nothing;

  -- taxes (names must be unique per usage: later duplicates get their key appended)
  insert into accounting.tax (company_id, code, name, label, usage, computation, amount, tax_included, affects_later_taxes, affected_by_earlier_taxes,
                              tax_group, tax_point, scope, base_tags_invoice, base_tags_refund, country_id, legal_notes, sequence, active)
  select p_company_id, x ->> 'key',
         (x ->> 'name') || case when row_number() over (partition by x ->> 'name', x ->> 'usage' order by ord) > 1 then ' (' || (x ->> 'key') || ')' else '' end,
         coalesce(x ->> 'label', x ->> 'name'), x ->> 'usage', x ->> 'computation', (x ->> 'amount')::numeric,
         coalesce((x ->> 'tax_included')::boolean, false), coalesce((x ->> 'affects_later_taxes')::boolean, false), coalesce((x ->> 'affected_by_earlier_taxes')::boolean, true),
         coalesce(x ->> 'group', 'Taxes'), coalesce(x ->> 'tax_point', 'invoice'), x ->> 'scope',
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'invoice')), '{}'),
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'refund')), '{}'),
         v_country, x ->> 'legal_notes', coalesce((x ->> 'sequence')::int, 10), coalesce((x ->> 'active')::boolean, true)
    from jsonb_array_elements(p_pack -> 'taxes') with ordinality t(x, ord);
  get diagnostics v_nt = row_count;
  update accounting.tax t set child_tax_ids = array(select c.id from accounting.tax c, jsonb_array_elements_text(x -> 'children') k
                                                     where c.company_id = p_company_id and c.code = k)
    from jsonb_array_elements(p_pack -> 'taxes') x
   where t.company_id = p_company_id and t.code = x ->> 'key' and jsonb_array_length(coalesce(x -> 'children', '[]')) > 0;
  insert into accounting.tax_distribution (tax_id, document_type, factor_percent, account_id, tags)
  select t.id, ds ->> 'document_type', coalesce((ds ->> 'factor_percent')::numeric, 100),
         (select a.id from accounting.account a where a.company_id = p_company_id and a.code = ds ->> 'account'),
         coalesce(array(select jsonb_array_elements_text(ds -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_array_elements(coalesce(x -> 'distribution', '[]')) ds;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax', t.id, 'name', tr.key, tr.value
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_each_text(coalesce(x -> 'translations', '{}')) tr
  on conflict do nothing;

  -- tax regimes and their tax / account replacements
  insert into accounting.tax_regime (company_id, code, name, applies_automatically, requires_vat_number, country_id, country_group, note, sequence)
  select p_company_id, f ->> 'key', f ->> 'name', coalesce((f ->> 'applies_automatically')::boolean, false), coalesce((f ->> 'requires_vat_number')::boolean, false),
         (select id from core.country where code = f ->> 'country'), f ->> 'country_group', f ->> 'note', coalesce((f ->> 'sequence')::int, 10)
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f;
  get diagnostics v_nf = row_count;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'tax', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_map', '[]')) m
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = m ->> 'tax_regime'
    join accounting.tax s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.tax tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'account', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_array_elements(coalesce(f -> 'account_map', '[]')) m
    join accounting.account s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.account tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax_regime', fp.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_each_text(coalesce(f -> 'translations', '{}')) tr
  on conflict do nothing;

  -- liquidity and suspense accounts, then the standard journals
  v_code := rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Bank', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_bank;
  v_code := rpad(coalesce(d ->> 'cash_prefix', '57'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Cash', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_cash;
  select id into v_susp from accounting.account where company_id = p_company_id and code = d ->> 'suspense_account';
  if v_susp is null then
    insert into accounting.account (company_id, code, name, type, is_reconcilable)
    values (p_company_id, rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 2, '0') || '99', 'Bank suspense', 'current_asset', true)
    on conflict (company_id, code) do update set is_reconcilable = true returning id into v_susp;
  end if;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'INV', 'Customer Invoices', 'sale', (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_inv;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'BILL', 'Vendor Bills', 'purchase', (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bill;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'MISC', 'Miscellaneous Operations', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_misc;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'EXCH', 'Exchange Differences', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_exch;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id,
                                  profit_account_id, loss_account_id)
  values (p_company_id, 'BNK', 'Bank', 'bank', v_bank, v_susp, null, null)
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bnk;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id, profit_account_id, loss_account_id)
  values (p_company_id, 'CSH', 'Cash', 'cash', v_cash, v_susp,
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_income_account'),
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_csh;

  update core.company c set
    country_id = coalesce(c.country_id, v_country),
    settings = c.settings || jsonb_strip_nulls(jsonb_build_object(
      'localisation_pack', p_pack ->> 'code',
      'receivable_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'receivable_account'),
      'payable_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'payable_account'),
      'income_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'),
      'expense_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'),
      'exchange_gain_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_gain_account'),
      'exchange_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_loss_account'),
      'stock_valuation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_valuation_account'),
      'stock_variation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_variation_account'),
      'stock_input_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_input_account'),
      'price_difference_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'price_difference_account'),
      'result_account_id',      (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_account'),
      'result_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_loss_account'),
      'default_sale_tax_id',     (select id from accounting.tax where company_id = p_company_id and code = d ->> 'sale_tax'),
      'default_purchase_tax_id', (select id from accounting.tax where company_id = p_company_id and code = d ->> 'purchase_tax'),
      'sale_journal_id', v_inv, 'purchase_journal_id', v_bill, 'misc_journal_id', v_misc, 'exchange_journal_id', v_exch, 'expense_journal_id', v_bill))
  where c.id = p_company_id;

  insert into core.custom_field (entity, key, label, data_type, options, country_id, help)
  select f ->> 'entity', f ->> 'key', f ->> 'label', f ->> 'data_type', f -> 'options', v_country, f ->> 'help'
    from jsonb_array_elements(coalesce(p_pack -> 'custom_fields', '[]')) f
  on conflict (entity, key) do nothing;

  -- one report line per tax-report tag: the grid totals of the country's VAT return
  insert into accounting.report_line (report, code, name, sequence, tax_tags, sign, country_id)
  select 'tax_grids_' || (p_pack ->> 'code'), tag, 'Grid ' || tag, (row_number() over (order by tag))::int * 10, array[tag],
         case when bool_or(usage = 'sale') then -1 else 1 end, v_country
    from (select unnest(t.base_tags_invoice || t.base_tags_refund) as tag, t.usage from accounting.tax t where t.company_id = p_company_id
          union all
          select unnest(ds.tags), t.usage from accounting.tax_distribution ds join accounting.tax t on t.id = ds.tax_id where t.company_id = p_company_id) x
   group by tag
  on conflict (report, code) do nothing;

  -- statutory balance sheet and profit-and-loss layouts (pack key report_lines), stored once per country as reports
  -- balance_sheet_<pack> and profit_loss_<pack>; evaluated by accounting.statement (sql/20_statements_close.sql)
  insert into accounting.report_line (report, code, name, parent_code, sequence, account_code_prefixes, account_types, sign, country_id)
  select (l ->> 'report') || '_' || (p_pack ->> 'code'), l ->> 'code', l ->> 'name', l ->> 'parent_code', coalesce((l ->> 'sequence')::int, 10),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_code_prefixes')), '{}'),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_types')), '{}'),
         coalesce((l ->> 'sign')::smallint, 1), v_country
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
  on conflict (report, code) do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.report_line', rl.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
    join accounting.report_line rl on rl.report = (l ->> 'report') || '_' || (p_pack ->> 'code') and rl.code = l ->> 'code',
         jsonb_each_text(coalesce(l -> 'translations', '{}')) tr
  on conflict do nothing;

  perform core.emit('accounting.pack.loaded', 'core.company', p_company_id, jsonb_build_object('pack', p_pack ->> 'code'), p_company_id);
  return jsonb_build_object('pack', p_pack ->> 'code', 'accounts', v_na, 'taxes', v_nt, 'tax_regimes', v_nf,
                            'journals', jsonb_build_object('sale', v_inv, 'purchase', v_bill, 'bank', v_bnk, 'cash', v_csh, 'misc', v_misc, 'exchange', v_exch));
end $$;
comment on function accounting.load_pack(bigint, jsonb) is '@action Install a localisation pack on a company: chart of accounts, taxes with their report tags, tax regimes with tax and account mappings, standard journals (INV, BILL, BNK, CSH, MISC, EXCH), default accounts and default taxes, the statutory balance sheet and profit-and-loss layouts (reports balance_sheet_<pack> and profit_loss_<pack>, read with accounting.statement) and the year-end result accounts. p_pack is the content of a packs/<country>.json file (gb, be, fr, lu, nl are provided). A company takes one pack. Returns counts and the journal ids.';

insert into core.setting_definition (key, data_type, description) values
 ('stock_input_account_id', 'accounting.account id', 'Goods received not invoiced (perpetual valuation): purchase receipts credit it and vendor bills debit it, at the order price. Unset: receipts are booked against the stock variation account.'),
 ('price_difference_account_id', 'accounting.account id', 'Where a vendor bill''s difference with the order price goes when the goods are no longer in stock (perpetual valuation; default: the stock variation account).')
on conflict do nothing;

update core.custom_field set help = 'Landed costs allocated to this receipt (inventory.landed_cost_validate).' where entity = 'inventory.movement' and key = 'landed_cost';

-- customers and visitors never see which staff member created or changed a layer (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, 'inventory.valuation_layer', f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'inventory' cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;

-- stock on hand before valuation layers: one opening layer per variant and company, at the current cost
insert into inventory.valuation_layer (company_id, variant_id, date, kind, quantity, value, remaining_qty, remaining_value, description)
select q.company_id, q.variant_id, current_date, 'opening', q.qty, round(q.qty * v.cost, 2), q.qty, round(q.qty * v.cost, 2), 'Stock on hand when valuation layers were introduced'
  from (select s.company_id, s.variant_id, sum(s.quantity) as qty from inventory.stock_level s join inventory.location lo on lo.id = s.location_id and lo.kind = 'internal'
         group by 1, 2 having sum(s.quantity) > 0) q
  join catalog.variant v on v.id = q.variant_id join catalog.product p on p.id = v.product_id and p.is_stocked
 where not exists (select 1 from inventory.valuation_layer y where y.company_id = q.company_id and y.variant_id = q.variant_id);
