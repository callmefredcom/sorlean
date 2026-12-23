-- sales.order_confirm attributes an order line to a stock movement of the order's own group only: a buy or manufacture
-- rule answers a need with a purchase line or a production order, which has no movement to attribute (tests/40_routes.sql).
create or replace function sales.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; l record; v_dest bigint; v_movement bigint; v_limit numeric; v_due numeric;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  if not found then perform core.fail('not_found', format('sales order %s not found', p_order_id)); end if;
  if o.state not in ('draft','sent') then perform core.fail('order_not_quotation', format('order is %s; only draft or sent quotations can be confirmed', o.state)); end if;
  if not exists (select 1 from sales.sales_order_line where order_id = o.id and kind = 'product') then
    perform core.fail('order_empty', 'the quotation has no product line');
  end if;
  if o.requires_signature and o.signed_at is null then
    perform core.fail('signature_required', 'the customer must sign the quotation first');
  end if;
  select credit_limit into v_limit from accounting.party_terms where party_id = core.account_holder(o.party_id) and company_id = o.company_id;
  if v_limit is not null then
    select coalesce(receivable, 0) into v_due from accounting.party_balance where party_id = core.account_holder(o.party_id) and company_id = o.company_id;
    if coalesce(v_due, 0) + o.gross_total / o.currency_rate > v_limit then
      perform core.fail('credit_limit', format('customer credit limit of %s would be exceeded', v_limit), 'Collect outstanding invoices or raise accounting.party_terms.credit_limit.');
    end if;
  end if;
  update sales.sales_order set state = 'confirmed', is_locked = true, ordered_at = now() where id = o.id;

  -- deliveries for goods (stock rules decide the path; consumables are moved without reservation)
  v_dest := inventory.virtual_location('customer', o.company_id);
  for l in select sl.*, p.kind as product_kind, p.service_creates
             from sales.sales_order_line sl join catalog.variant v on v.id = sl.variant_id join catalog.product p on p.id = v.product_id
            where sl.order_id = o.id and sl.kind = 'product' and sl.quantity > 0 order by sl.sequence, sl.id loop
    if l.product_kind = 'goods' and o.warehouse_id is not null then
      v_movement := inventory.replenish(l.variant_id, l.quantity, l.unit_id, v_dest, o.name, 'sales.sales_order:' || o.id, o.company_id,
                                  o.shipping_party_id, coalesce(o.promised_at, now() + make_interval(days => l.lead_days::int)),
                                  o.warehouse_id, l.route_ids,
                                  jsonb_build_object('carrier_id', o.carrier_id, 'ship_policy', o.ship_policy, 'description', l.name));
      -- a buy or manufacture rule answers with a purchase line or a production order: only a movement of the order's own group is attributed
      update inventory.movement set sales_order_line_id = l.id where id = v_movement and group_key = 'sales.sales_order:' || o.id;
    end if;
  end loop;
  perform core.trust_begin(); perform inventory.transfer_confirm(t.id) from inventory.transfer t where t.group_key = 'sales.sales_order:' || o.id and t.state = 'draft'; perform core.trust_end();
  if o.lead_id is not null then
    perform core.trust_begin(); perform crm.lead_won(o.lead_id) from crm.lead where id = o.lead_id and status = 'open'; perform core.trust_end();
  end if;
  perform sales.grant_points(o.id);
  perform sales.refresh_order(o.id);
  -- other domains (project tasks, event registrations, course access ...) react to this event
  perform core.emit('sales.sales_order.confirmed', 'sales.sales_order', o.id, jsonb_build_object('name', o.name, 'party_id', o.party_id, 'gross_total', o.gross_total), o.company_id);
  return o.name;
end $$;
comment on function sales.order_confirm(bigint) is '@action Confirm a quotation into a sales order: checks credit limit and signature, creates and reserves the delivery for goods, locks the order, marks the linked opportunity won. Returns the order number. [when state in (draft, sent)]';
