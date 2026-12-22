-- Stock journals per site (tests/39_stock_journals.sql, tests/concurrency.py):
--   * inventory.warehouse.stock_journal_id and the company setting stock_journal_id: stock valuation entries go to the
--     site's journal, else the company's stock journal, else the miscellaneous journal as before (inventory.stock_journal).
--     Each journal numbers its entries on its own row, so sites with their own journals post without waiting for each
--     other, and stock postings stop waiting on the miscellaneous journal's other entries.
-- Nothing changes until a journal is set: existing entries stay where they are.

alter table inventory.warehouse add column if not exists stock_journal_id bigint references accounting.journal;
comment on column inventory.warehouse.stock_journal_id is 'General journal of the stock valuation entries of the site (inventory.stock_journal): sites with their own journal number and post their stock entries without waiting for each other. Empty: the company setting stock_journal_id, else misc_journal_id.';

create or replace function inventory.warehouse_stock_journal() returns trigger language plpgsql as $$
begin
  if new.stock_journal_id is not null and not exists (select 1 from accounting.journal where id = new.stock_journal_id and company_id = new.company_id and type = 'general') then
    perform core.fail('stock_journal_invalid', 'a site''s stock journal is a general journal of its company',
                      'Choose a journal of type general of the same company, or leave it empty to use the company''s.', 'stock_journal_id');
  end if;
  return new;
end $$;
drop trigger if exists warehouse_stock_journal on inventory.warehouse;
create trigger warehouse_stock_journal before insert or update of stock_journal_id, company_id on inventory.warehouse
  for each row execute function inventory.warehouse_stock_journal();

insert into core.setting_definition (key, data_type, description) values
('stock_journal_id', 'accounting.journal id', 'Journal for stock valuation entries (default: misc_journal_id); a warehouse''s own stock_journal_id comes first.')
on conflict do nothing;

create or replace function inventory.stock_journal(p_company_id bigint, p_warehouse_id bigint default null) returns bigint language sql stable as $$
  select coalesce((select stock_journal_id from inventory.warehouse where id = p_warehouse_id and company_id = p_company_id),
                  accounting.setting_id(p_company_id, 'stock_journal_id'), accounting.setting_id(p_company_id, 'misc_journal_id'))
$$;

comment on function inventory.stock_journal(bigint, bigint) is 'Journal of the stock valuation entries of a site: its stock_journal_id, else the company setting stock_journal_id, else misc_journal_id.';

drop function if exists inventory.stock_entry(bigint, date, text, text, jsonb);
create or replace function inventory.stock_entry(p_company_id bigint, p_date date, p_ref text, p_origin text, p_lines jsonb, p_warehouse_id bigint default null) returns bigint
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

create or replace function inventory.movement_value(p_movement_id bigint, p_qty numeric, p_onhand numeric) returns void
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
