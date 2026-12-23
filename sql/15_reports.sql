-- =====================================================================
-- SORlean · 15_reports — data behind the printable PDF documents
-- (GET /{domain}/{resource}/{id}/pdf, rendered by reports/*.typ).
-- One STABLE jsonb function per document. They run AS CALLER — no
-- security definer — so row-level security and the caller's column
-- grants decide what is visible: an invisible row raises not_found,
-- and restricted columns (costs, staff references) are never selected.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Shared blocks: the issuing company, a party address, the currency
-- ---------------------------------------------------------------------
create function core.report_company(p_company_id bigint) returns jsonb language sql stable
-- definer, narrowly: a company's letterhead (name, address, VAT, registry) is public to anyone
-- invoiced by it, but RLS hides the seller's party row from portal users
security definer set search_path = core, accounting, pg_temp as $$
  -- left joins: a caller who may see the document but not the company's party row
  -- (a portal customer) still gets the company name; address and VAT stay out then.
  select jsonb_build_object(
           'name', co.name,
           'address', core.format_address(co.party_id, false),
           'vat', p.vat,
           'registry', p.company_registry,
           'email', p.email,
           'phone', p.phone,
           'vat_label', coalesce(c.vat_label, 'VAT'))
    from core.company co
    left join core.party p on p.id = co.party_id
    left join core.country c on c.id = p.country_id
   where co.id = p_company_id
     and (co.id = any(core.company_ids()) or core.is_maintenance())   -- the companies of the request only
$$;
comment on function core.report_company(bigint) is 'Letterhead block of a company for printable documents: name, formatted address, VAT and registry numbers — the parts of it the caller may see, for the companies of the current request only (NULL otherwise).';

create function core.report_party(p_party_id bigint) returns jsonb language sql stable as $$
  select jsonb_build_object('name', p.name, 'address', core.format_address(p.id, true), 'vat', p.vat)
    from core.party p where p.id = p_party_id
$$;
comment on function core.report_party(bigint) is 'Address block of a party for printable documents (NULL when the party is not visible to the caller).';

create function core.report_currency(p_currency_id bigint) returns jsonb language sql stable as $$
  select jsonb_build_object('code', code, 'symbol', symbol, 'decimals', decimals, 'position', symbol_position)
    from core.currency where id = p_currency_id
$$;
comment on function core.report_currency(bigint) is 'How to print amounts of a currency: code, symbol, decimals, symbol position.';

create function accounting.report_tax_labels(p_tax_ids bigint[]) returns text language sql stable as $$
  select string_agg(coalesce(t.label, t.name), ' + ' order by t.sequence, t.id)
    from accounting.tax t where t.id = any(p_tax_ids)
$$;
comment on function accounting.report_tax_labels(bigint[]) is 'Short display label of the taxes applied to a document line ("21%", "21% + Recupel").';

-- ---------------------------------------------------------------------
-- Customer invoice / credit note / vendor bill (reports/invoice.typ)
-- ---------------------------------------------------------------------
create function accounting.document_data(p_journal_entry_id bigint) returns jsonb language plpgsql stable as $$
declare m record;
begin
  select id, company_id, type, state, name, ref, date, invoiced_on, due_on,
         party_id, shipping_party_id, payment_term_id, currency_id,
         net_total, tax_total, gross_total, balance_due, payment_status,
         payment_reference, origin, terms_note
    into m
    from accounting.journal_entry where id = p_journal_entry_id;
  if not found then
    perform core.fail('not_found', format('accounting.journal_entry %s not found or not accessible', p_journal_entry_id));
  end if;
  if m.type not in ('customer_invoice', 'customer_credit_note', 'vendor_bill', 'vendor_credit_note') then
    perform core.fail('not_found', format('accounting.journal_entry %s is not an invoice, credit note or bill', p_journal_entry_id),
                      'Only types customer_invoice, customer_credit_note, vendor_bill and vendor_credit_note print as PDF.');
  end if;
  return jsonb_build_object(
    'doc', jsonb_build_object(
      'label', case m.type when 'customer_invoice' then 'Invoice'       when 'customer_credit_note' then 'Credit note'
                           when 'vendor_bill'  then 'Vendor bill'   when 'vendor_credit_note'  then 'Vendor credit note' end,
      'party_label', case when m.type like 'customer_%' then 'Bill to' else 'Vendor' end,
      'name', coalesce(m.name, 'Draft'), 'state', m.state, 'ref', m.ref, 'origin', m.origin, 'note', m.terms_note),
    'company',  core.report_company(m.company_id),
    'party',  core.report_party(m.party_id),
    'shipping', case when m.shipping_party_id is not null and m.shipping_party_id <> m.party_id
                     then core.report_party(m.shipping_party_id) end,
    'currency', core.report_currency(m.currency_id),
    'dates', jsonb_build_object('document', coalesce(m.invoiced_on, m.date), 'due', m.due_on),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', l.kind, 'name', l.name, 'quantity', l.quantity, 'unit', u.name,
               'unit_price', l.unit_price, 'discount', l.discount,
               'taxes', accounting.report_tax_labels(l.tax_ids),
               'subtotal', l.net_amount) order by l.sequence, l.id)
        from accounting.journal_line l
        left join core.unit u on u.id = l.unit_id
       where l.journal_entry_id = m.id and l.kind in ('product', 'section', 'note')), '[]'),
    'taxes', coalesce((
      select jsonb_agg(jsonb_build_object('label', x.label, 'base', x.base, 'amount', x.amount) order by x.label)
        from (select coalesce(t.label, t.name) as label,
                     sum(l.tax_base) as base,
                     sum(l.foreign_amount) * accounting.journal_entry_sign(m.type) as amount
                from accounting.journal_line l
                join accounting.tax t on t.id = l.tax_id
               where l.journal_entry_id = m.id and l.kind = 'tax'
               group by 1) x), '[]'),
    'totals', jsonb_build_object(
      'untaxed', m.net_total, 'tax', m.tax_total, 'total', m.gross_total,
      'paid', core.round_cur(m.gross_total - m.balance_due, m.currency_id),
      'residual', m.balance_due, 'payment_status', m.payment_status),
    'payment', jsonb_build_object(
      'term', (select name from accounting.payment_term where id = m.payment_term_id),
      'reference', m.payment_reference));
end $$;
comment on function accounting.document_data(bigint) is 'Everything reports/invoice.typ needs to print one invoice, credit note or vendor bill, as JSON. Runs as the caller: rows and columns the caller may not see are not included.';

-- ---------------------------------------------------------------------
-- Quotation / order confirmation (reports/sale_order.typ)
-- ---------------------------------------------------------------------
create function sales.document_data(p_order_id bigint) returns jsonb language plpgsql stable as $$
declare m record; v_invoice_to bigint;
begin
  select id, company_id, name, state, party_id, invoice_party_id, shipping_party_id,
         ordered_at::date as ordered_on, valid_until, client_ref, origin, note,
         currency_id, payment_term_id, net_total, tax_total, gross_total
    into m
    from sales.sales_order where id = p_order_id;
  if not found then
    perform core.fail('not_found', format('sales.sales_order %s not found or not accessible', p_order_id));
  end if;
  v_invoice_to := coalesce(m.invoice_party_id, m.party_id);
  return jsonb_build_object(
    'doc', jsonb_build_object(
      'label', case when m.state in ('draft', 'sent') then 'Quotation' else 'Order confirmation' end,
      'name', coalesce(m.name, 'Draft'), 'state', m.state,
      'client_ref', m.client_ref, 'origin', m.origin, 'note', m.note),
    'company',  core.report_company(m.company_id),
    'party',  core.report_party(v_invoice_to),
    'shipping', case when m.shipping_party_id is not null and m.shipping_party_id <> v_invoice_to
                     then core.report_party(m.shipping_party_id) end,
    'currency', core.report_currency(m.currency_id),
    'dates', jsonb_build_object('document', m.ordered_on, 'valid_until', m.valid_until),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', l.kind, 'name', l.name, 'quantity', l.quantity, 'unit', u.name,
               'unit_price', l.unit_price, 'discount', l.discount,
               'taxes', accounting.report_tax_labels(l.tax_ids),
               'subtotal', l.net_amount, 'optional', l.is_optional) order by l.sequence, l.id)
        from sales.sales_order_line l
        left join core.unit u on u.id = l.unit_id
       where l.order_id = m.id), '[]'),
    'taxes', coalesce((
      select jsonb_agg(jsonb_build_object('label', x.label, 'base', x.base, 'amount', x.amount) order by x.label)
        from (select accounting.report_tax_labels(l.tax_ids) as label,
                     sum(l.net_amount) as base, sum(l.tax_amount) as amount
                from sales.sales_order_line l
               where l.order_id = m.id and l.kind = 'product' and cardinality(l.tax_ids) > 0
               group by l.tax_ids) x), '[]'),
    'totals', jsonb_build_object('untaxed', m.net_total, 'tax', m.tax_total, 'total', m.gross_total),
    'payment', jsonb_build_object('term', (select name from accounting.payment_term where id = m.payment_term_id)));
end $$;
comment on function sales.document_data(bigint) is 'Everything reports/sale_order.typ needs to print one quotation or order confirmation, as JSON. Runs as the caller and never selects restricted columns (unit_cost).';

-- ---------------------------------------------------------------------
-- RFQ / purchase order (reports/purchase_order.typ)
-- ---------------------------------------------------------------------
create function purchasing.document_data(p_order_id bigint) returns jsonb language plpgsql stable as $$
declare m record;
begin
  select id, company_id, name, state, party_id, supplier_ref, ordered_at::date as ordered_on,
         planned_at::date as planned_on, origin, note, currency_id, payment_term_id,
         net_total, tax_total, gross_total
    into m
    from purchasing.purchase_order where id = p_order_id;
  if not found then
    perform core.fail('not_found', format('purchasing.purchase_order %s not found or not accessible', p_order_id));
  end if;
  return jsonb_build_object(
    'doc', jsonb_build_object(
      'label', case when m.state in ('draft', 'sent') then 'Request for quotation' else 'Purchase order' end,
      'name', coalesce(m.name, 'Draft'), 'state', m.state,
      'supplier_ref', m.supplier_ref, 'origin', m.origin, 'note', m.note),
    'company',  core.report_company(m.company_id),
    'party',  core.report_party(m.party_id),
    'currency', core.report_currency(m.currency_id),
    'dates', jsonb_build_object('document', m.ordered_on, 'planned', m.planned_on),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', l.kind, 'name', l.name, 'quantity', l.quantity, 'unit', u.name,
               'unit_price', l.unit_price, 'discount', l.discount,
               'taxes', accounting.report_tax_labels(l.tax_ids),
               'subtotal', l.net_amount) order by l.sequence, l.id)
        from purchasing.purchase_order_line l
        left join core.unit u on u.id = l.unit_id
       where l.order_id = m.id), '[]'),
    'taxes', coalesce((
      select jsonb_agg(jsonb_build_object('label', x.label, 'base', x.base, 'amount', x.amount) order by x.label)
        from (select accounting.report_tax_labels(l.tax_ids) as label,
                     sum(l.net_amount) as base, sum(l.tax_amount) as amount
                from purchasing.purchase_order_line l
               where l.order_id = m.id and l.kind = 'product' and cardinality(l.tax_ids) > 0
               group by l.tax_ids) x), '[]'),
    'totals', jsonb_build_object('untaxed', m.net_total, 'tax', m.tax_total, 'total', m.gross_total),
    'payment', jsonb_build_object('term', (select name from accounting.payment_term where id = m.payment_term_id)));
end $$;
comment on function purchasing.document_data(bigint) is 'Everything reports/purchase_order.typ needs to print one RFQ or purchase order, as JSON. Runs as the caller.';

-- ---------------------------------------------------------------------
-- Delivery slip (reports/delivery_slip.typ) — quantities only, no prices
-- ---------------------------------------------------------------------
create function inventory.document_data(p_transfer_id bigint) returns jsonb language plpgsql stable as $$
declare m record;
begin
  select t.id, t.company_id, t.name, t.state, t.party_id, t.scheduled_at::date as scheduled_on,
         t.done_at::date as done_on, t.origin, t.tracking_ref, t.note,
         (select name from inventory.carrier c where c.id = t.carrier_id) as carrier
    into m
    from inventory.transfer t where t.id = p_transfer_id;
  if not found then
    perform core.fail('not_found', format('inventory.transfer %s not found or not accessible', p_transfer_id));
  end if;
  -- deliberately no prices and no costs: a delivery slip shows what moved, not what it is worth
  return jsonb_build_object(
    'doc', jsonb_build_object(
      'label', 'Delivery slip', 'name', coalesce(m.name, 'Draft'), 'state', m.state,
      'origin', m.origin, 'tracking', m.tracking_ref, 'carrier', m.carrier, 'note', m.note),
    'company', core.report_company(m.company_id),
    'party', core.report_party(m.party_id),
    'dates', jsonb_build_object('scheduled', m.scheduled_on, 'done', m.done_on),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'sku', v.sku, 'name', coalesce(mv.description, pr.name), 'unit', u.name,
               'demand', mv.demand_qty, 'done', mv.done_qty) order by mv.id)
        from inventory.movement mv
        join catalog.variant v on v.id = mv.variant_id
        join catalog.product pr on pr.id = v.product_id
        left join core.unit u on u.id = mv.unit_id
       where mv.transfer_id = m.id and mv.state <> 'cancelled'), '[]'));
end $$;
comment on function inventory.document_data(bigint) is 'Everything reports/delivery_slip.typ needs to print one transfer, as JSON: descriptions and quantities only, never prices or costs. Runs as the caller.';
