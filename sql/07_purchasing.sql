-- =====================================================================
-- SORlean · 07_purchasing — requests for quotation, purchase orders,
-- receipts, vendor bills, blanket agreements, buy-replenishment.
-- =====================================================================

create table purchasing.agreement (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  kind       text not null default 'blanket' check (kind in ('blanket','template','call_for_tender')),
  party_id bigint references core.party,
  currency_id bigint references core.currency,
  valid      daterange not null default '(,)',
  owner_id   bigint references core.app_user,
  state      text not null default 'draft' check (state in ('draft','confirmed','done','cancelled')),
  lines      jsonb not null default '[]',
  note       text
);
comment on table purchasing.agreement is 'Long-term purchase agreement with a vendor (blanket order with agreed prices/quantities) or a purchase template. lines = [{variant_id, quantity, unit_price, unit_id}].';
comment on column purchasing.agreement.company_id is 'Company that holds the agreement (default: the request''s company).';
comment on column purchasing.agreement.name is 'Reference of the agreement.';
comment on column purchasing.agreement.kind is 'blanket = agreed prices and quantities called off by purchase orders over time; template = reusable lines for recurring orders; call_for_tender = request sent to several vendors to compare offers.';
comment on column purchasing.agreement.party_id is 'Vendor the agreement is made with; NULL for a template or a call for tender not yet awarded.';
comment on column purchasing.agreement.currency_id is 'Currency of the agreed unit prices; NULL = the company currency.';
comment on column purchasing.agreement.valid is 'Date range during which orders can be placed under the agreement; unbounded by default.';
comment on column purchasing.agreement.owner_id is 'Buyer responsible for the agreement.';
comment on column purchasing.agreement.state is 'draft = being negotiated; confirmed = in force, orders can refer to it; done = fulfilled or expired; cancelled = void.';
comment on column purchasing.agreement.lines is 'Agreed items: a JSON array of {variant_id, quantity, unit_price, unit_id} objects, prices in currency_id.';
comment on column purchasing.agreement.note is 'Terms and remarks on the agreement.';

create table purchasing.purchase_order (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  state      text not null default 'draft' check (state in ('draft','sent','confirmed','cancelled')),
  is_locked  boolean not null default false,
  party_id bigint not null references core.party,
  supplier_ref text,
  currency_id bigint not null references core.currency,
  currency_rate numeric not null default 1,
  ordered_at timestamptz not null default now(),
  planned_at timestamptz,
  payment_term_id bigint references accounting.payment_term,
  tax_regime_id bigint references accounting.tax_regime,
  owner_id   bigint default core.uid() references core.app_user,
  transfer_type_id bigint references inventory.transfer_type,
  dest_location_id  bigint references inventory.location,
  dropship_party_id bigint references core.party,
  agreement_id bigint references purchasing.agreement,
  origin     text,
  incoterm   text,
  note       text,
  net_total numeric not null default 0,
  tax_total     numeric not null default 0,
  gross_total   numeric not null default 0,
  bill_status    text not null default 'nothing' check (bill_status in ('nothing','to_bill','billed')),
  receipt_status text not null default 'nothing' check (receipt_status in ('nothing','pending','partial','full')),
  approved_by bigint references core.app_user,
  approved_at timestamptz
);
comment on table purchasing.purchase_order is 'Request for quotation (draft/sent) that becomes a purchase order when confirmed; confirmation creates the receipt. | flags: audited';
comment on column purchasing.purchase_order.state is '[action-only] draft -> sent -> confirmed, or cancelled. Use purchasing.order_confirm / order_cancel.';
comment on column purchasing.purchase_order.is_locked is '[action-only] A locked order cannot be changed. Confirming locks it; purchasing.order_set_locked locks or unlocks it (unlocking needs purchasing admin rights).';
comment on column purchasing.purchase_order.owner_id is 'Buyer.';
comment on column purchasing.purchase_order.approved_by is '[action-only] Who confirmed the order (purchasing.order_confirm).';
comment on column purchasing.purchase_order.approved_at is '[action-only] When the order was confirmed (purchasing.order_confirm).';
comment on column purchasing.purchase_order.net_total is 'Total before tax (server computed).';
comment on column purchasing.purchase_order.tax_total is 'Total tax (server computed).';
comment on column purchasing.purchase_order.gross_total is 'Total including tax (server computed).';
comment on column purchasing.purchase_order.bill_status is 'Server computed: nothing, to_bill, billed.';
comment on column purchasing.purchase_order.receipt_status is 'Server computed: nothing, pending, partial, full.';
comment on column purchasing.purchase_order.company_id is 'Company that buys (default: the request''s company).';
comment on column purchasing.purchase_order.name is 'Order number, assigned on creation.';
comment on column purchasing.purchase_order.party_id is 'Vendor the order is placed with (a company or one of its contacts); the account holder''s terms apply.';
comment on column purchasing.purchase_order.supplier_ref is 'Vendor''s own reference for the order (their quotation or order number).';
comment on column purchasing.purchase_order.currency_id is 'Currency of the order''s prices and totals; defaults from the vendor''s terms, else the company currency.';
comment on column purchasing.purchase_order.currency_rate is 'Units of document currency per 1 unit of company currency, frozen at the order date.';
comment on column purchasing.purchase_order.ordered_at is 'Date of the request for quotation / order; vendor prices and the exchange rate are taken on this date.';
comment on column purchasing.purchase_order.planned_at is 'Expected receipt date; the receipt is scheduled on it. When not given, filled in by the database with the earliest planned date of the lines.';
comment on column purchasing.purchase_order.payment_term_id is 'Payment terms carried onto the vendor bill; defaults from the vendor''s terms.';
comment on column purchasing.purchase_order.tax_regime_id is 'Tax regime deciding the taxes of the lines; defaults from the vendor''s terms, else detected from the company and the vendor.';
comment on column purchasing.purchase_order.transfer_type_id is 'Operation type of the receipt created on confirmation; defaults to the company''s first incoming type. NULL = no receipt is created.';
comment on column purchasing.purchase_order.dest_location_id is 'Location the goods are received into; NULL = the default destination of the transfer type.';
comment on column purchasing.purchase_order.dropship_party_id is 'Customer the vendor ships the goods to directly (drop-shipping); NULL = delivered to the company.';
comment on column purchasing.purchase_order.agreement_id is 'Purchase agreement the order is placed under.';
comment on column purchasing.purchase_order.origin is 'Source documents that caused the order (sales order numbers, reorder rules), comma-separated; filled in by stock rules for replenishment orders.';
comment on column purchasing.purchase_order.incoterm is 'Incoterm code agreed with the vendor (e.g. EXW, DAP): who pays transport and bears the risk.';
comment on column purchasing.purchase_order.note is 'Terms and remarks printed on the document.';
create index on purchasing.purchase_order (company_id, state, ordered_at desc);
create index on purchasing.purchase_order (party_id);

create table purchasing.purchase_order_line (
  like core._base including all,
  order_id   bigint not null references purchasing.purchase_order on delete cascade,
  sequence   int not null default 10,
  kind       text not null default 'product' check (kind in ('product','section','note')),
  variant_id bigint references catalog.variant,
  name       text,
  quantity   numeric not null default 1,
  unit_id     bigint references core.unit,
  unit_price numeric,
  discount   numeric not null default 0 check (discount between 0 and 100),
  tax_ids    bigint[],
  net_amount numeric not null default 0,
  tax_amount      numeric not null default 0,
  gross_amount    numeric not null default 0,
  planned_at timestamptz,
  received_qty numeric not null default 0,
  billed_qty   numeric not null default 0,
  received_manually boolean not null default false,
  analytic_distribution jsonb,
  group_key  text,
  check (kind <> 'product' or variant_id is not null)
);
comment on table purchasing.purchase_order_line is 'Line of an RFQ / purchase order. Give variant_id and quantity; name, unit_id, unit_price (from the vendor price list) and tax_ids default automatically.';
comment on column purchasing.purchase_order_line.net_amount is 'Amount before tax (server computed).';
comment on column purchasing.purchase_order_line.tax_amount is 'Tax amount (server computed).';
comment on column purchasing.purchase_order_line.gross_amount is 'Amount including tax (server computed).';
comment on column purchasing.purchase_order_line.received_qty is 'Received quantity from done stock movements (manual for services).';
comment on column purchasing.purchase_order_line.billed_qty is 'Quantity on non-cancelled vendor bills (server computed).';
comment on column purchasing.purchase_order_line.group_key is 'Replenishment group that triggered this line (to-order supply), if any.';
comment on column purchasing.purchase_order_line.order_id is 'RFQ / purchase order the line belongs to.';
comment on column purchasing.purchase_order_line.sequence is 'Position of the line on the document (lowest first).';
comment on column purchasing.purchase_order_line.kind is 'product = a priced product line; section = a heading; note = free text. Sections and notes carry no quantity or amount.';
comment on column purchasing.purchase_order_line.variant_id is 'Product variant bought; required on a product line.';
comment on column purchasing.purchase_order_line.name is 'Description printed on the document; defaults to the vendor''s SKU in brackets and product name (else the company''s) and the product''s purchase description.';
comment on column purchasing.purchase_order_line.quantity is 'Quantity ordered, in unit_id; 0 on sections and notes. Replenishment needs from stock for one product are merged onto one line.';
comment on column purchasing.purchase_order_line.unit_id is 'Unit of measure of the quantity; defaults to the product''s purchase unit, else its unit.';
comment on column purchasing.purchase_order_line.unit_price is 'Unit price in the order currency; defaults from the vendor price list (converted), else the product cost.';
comment on column purchasing.purchase_order_line.discount is 'Discount on the unit price, percent 0-100.';
comment on column purchasing.purchase_order_line.tax_ids is 'accounting.tax ids; default from the product''s supplier taxes and the tax regime.';
comment on column purchasing.purchase_order_line.planned_at is 'Expected receipt date of the line; defaults to the order''s planned date, else the order date plus the vendor''s lead time. The receipt movement is scheduled on it.';
comment on column purchasing.purchase_order_line.received_manually is 'The received quantity is set by hand (services) rather than from stock movements, which then leave it alone.';
comment on column purchasing.purchase_order_line.analytic_distribution is 'Share per analytic account carried onto the bill line: {"<analytic_account_id>": percent}.';
create index on purchasing.purchase_order_line (order_id);

alter table inventory.movement add column purchase_order_line_id bigint references purchasing.purchase_order_line on delete set null;
comment on column inventory.movement.purchase_order_line_id is 'Purchase order line this stock movement receives (or returns).';
create index on inventory.movement (purchase_order_line_id) where purchase_order_line_id is not null;
alter table accounting.journal_line add column purchase_order_line_id bigint references purchasing.purchase_order_line on delete set null;
comment on column accounting.journal_line.purchase_order_line_id is 'Purchase order line billed by this bill line.';
create index on accounting.journal_line (purchase_order_line_id) where purchase_order_line_id is not null;

-- =====================================================================
create function purchasing.vendor_price(p_variant_id bigint, p_party_id bigint, p_qty numeric, p_date date default current_date)
returns catalog.supplier_price language sql stable as $$
  select sp.* from catalog.supplier_price sp join catalog.variant v on v.id = p_variant_id
   where sp.product_id = v.product_id and (sp.variant_id is null or sp.variant_id = v.id)
     and (p_party_id is null or sp.party_id = core.account_holder(p_party_id) or sp.party_id = p_party_id)
     and sp.min_qty <= p_qty and sp.valid @> p_date
   order by (sp.variant_id is not null) desc, sp.sequence, sp.min_qty desc, sp.price limit 1
$$;
comment on function purchasing.vendor_price(bigint, bigint, numeric, date) is 'Best vendor price-list entry for a variant, quantity and date (for one vendor, or the preferred vendor when p_party_id is null).';

create function purchasing.line_before() returns trigger language plpgsql as $$
declare o purchasing.purchase_order; p record; sp catalog.supplier_price; v_tax jsonb;
begin
  select * into o from purchasing.purchase_order where id = new.order_id;
  if o.is_locked and not core.in_action() then perform core.fail('order_locked', 'the order is locked'); end if;
  -- a confirmed order is what the vendor agreed to: its products, quantities and prices change only through actions
  if o.state in ('confirmed','cancelled') and not core.in_action()
     and (tg_op = 'INSERT' or (new.order_id, new.kind, new.variant_id, new.quantity, new.unit_id, new.unit_price, new.discount, new.tax_ids)
                              is distinct from (old.order_id, old.kind, old.variant_id, old.quantity, old.unit_id, old.unit_price, old.discount, old.tax_ids)) then
    perform core.fail('order_confirmed', format('the lines of a %s order cannot be changed', o.state), 'Cancel the order and confirm a corrected one.');
  end if;
  if new.kind <> 'product' then
    new.net_amount := 0; new.tax_amount := 0; new.gross_amount := 0; new.quantity := 0; return new;
  end if;
  select pr.name, pr.unit_id, coalesce(pr.purchase_unit_id, pr.unit_id) as po_unit, pr.purchase_description, v.cost, v.sku into p
    from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
  new.unit_id := coalesce(new.unit_id, p.po_unit);
  sp := purchasing.vendor_price(new.variant_id, o.party_id, core.unit_convert(new.quantity, new.unit_id, p.unit_id), o.ordered_at::date);
  new.name := coalesce(new.name, concat_ws(' ', '[' || coalesce(sp.supplier_sku, p.sku) || ']', coalesce(sp.supplier_name, p.name)) || coalesce(E'\n' || p.purchase_description, ''));
  if new.unit_price is null then
    new.unit_price := case when sp.id is not null
                           then core.convert(sp.price * (1 - sp.discount / 100.0), sp.currency_id, o.currency_id, o.company_id, o.ordered_at::date)
                           else round(p.cost * o.currency_rate, 6) end * core.unit_convert(1, new.unit_id, p.unit_id);
  end if;
  new.planned_at := coalesce(new.planned_at, o.planned_at, o.ordered_at + make_interval(days => coalesce(sp.lead_days, 0)));
  if new.tax_ids is null then
    new.tax_ids := accounting.default_taxes(new.variant_id, 'purchase', o.company_id, o.tax_regime_id);
  end if;
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  new.tax_amount      := new.gross_amount - new.net_amount;
  return new;
end $$;
create trigger line_before before insert or update on purchasing.purchase_order_line
  for each row execute function purchasing.line_before();

create function purchasing.line_delete_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and exists (select 1 from purchasing.purchase_order where id = old.order_id and (state in ('confirmed','cancelled') or is_locked)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed or locked order cannot be deleted', 'Cancel the order and confirm a corrected one.');
  end if;
  return old;
end $$;
create trigger line_delete_guard before delete on purchasing.purchase_order_line
  for each row execute function purchasing.line_delete_guard();

create function purchasing.refresh_order(p_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  update purchasing.purchase_order o set
    net_total = t.untaxed, tax_total = t.tax, gross_total = t.total,
    planned_at = coalesce(o.planned_at, t.planned),
    bill_status = case when o.state <> 'confirmed' or t.n = 0 then 'nothing' when t.to_bill > 0 then 'to_bill' when t.billed = t.n then 'billed' else 'nothing' end,
    receipt_status = case when o.state <> 'confirmed' or t.goods = 0 then 'nothing' when t.goods_done = t.goods then 'full'
                          when t.goods_started > 0 then 'partial' else 'pending' end
  from (select coalesce(sum(l.net_amount), 0) as untaxed, coalesce(sum(l.tax_amount), 0) as tax, coalesce(sum(l.gross_amount), 0) as total,
               min(l.planned_at) as planned,
               count(*) filter (where l.kind = 'product') as n,
               count(*) filter (where l.kind = 'product' and purchasing.billable_qty(l, p.billing_basis) > 0) as to_bill,
               count(*) filter (where l.kind = 'product' and l.billed_qty >= l.quantity) as billed,
               count(*) filter (where p.kind = 'goods') as goods,
               count(*) filter (where p.kind = 'goods' and l.received_qty >= l.quantity) as goods_done,
               count(*) filter (where p.kind = 'goods' and l.received_qty > 0) as goods_started
          from purchasing.purchase_order_line l
          left join catalog.variant v on v.id = l.variant_id
          left join catalog.product p on p.id = v.product_id
         where l.order_id = p_order_id) t
  where o.id = p_order_id;
end $$;

create function purchasing.billable_qty(l purchasing.purchase_order_line, p_policy text) returns numeric language sql immutable as $$
  select case when l.kind <> 'product' then 0
              when coalesce(p_policy, 'receipt') = 'purchase' then l.quantity - l.billed_qty
              else l.received_qty - l.billed_qty end
$$;
comment on function purchasing.billable_qty(purchasing.purchase_order_line, text) is 'Quantity of a purchase line that can be billed now (ordered or received quantity per product bill policy).';

create function purchasing.order_unit_cost(p_line_id bigint) returns numeric language sql stable as $$
  select round(l.net_amount / nullif(l.quantity, 0) / o.currency_rate / core.unit_convert(1, l.unit_id, p.unit_id), 6)
    from purchasing.purchase_order_line l join purchasing.purchase_order o on o.id = l.order_id
    join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
   where l.id = p_line_id
$$;
comment on function purchasing.order_unit_cost(bigint) is 'Order price of a purchase line per product unit, in company currency at the order''s rate, after discount: what receipts are valued at, and what goods received not invoiced holds for each unit received or billed.';

create function purchasing.line_after() returns trigger language plpgsql as $$
declare v_id bigint;
begin
  if pg_trigger_depth() > 2 then return null; end if;
  for v_id in select distinct order_id from changed loop perform purchasing.refresh_order(v_id); end loop;
  return null;
end $$;
create trigger line_after_ins after insert on purchasing.purchase_order_line referencing new table as changed for each statement execute function purchasing.line_after();
create trigger line_after_upd after update on purchasing.purchase_order_line referencing new table as changed for each statement execute function purchasing.line_after();
create trigger line_after_del after delete on purchasing.purchase_order_line referencing old table as changed for each statement execute function purchasing.line_after();

create function purchasing.order_before() returns trigger language plpgsql as $$
declare t accounting.party_terms;
begin
  if tg_op = 'INSERT' then
    select * into t from accounting.party_terms where party_id = core.account_holder(new.party_id) and company_id = new.company_id;
    new.payment_term_id := coalesce(new.payment_term_id, t.supplier_payment_term_id);
    new.tax_regime_id := coalesce(new.tax_regime_id, t.tax_regime_id, accounting.detect_tax_regime(new.company_id, new.party_id));
    new.currency_id := coalesce(new.currency_id, t.supplier_currency_id, (select currency_id from core.company where id = new.company_id));
    new.currency_rate := core.rate(new.currency_id, new.company_id, new.ordered_at::date);
    new.transfer_type_id := coalesce(new.transfer_type_id,
      (select ot.id from inventory.transfer_type ot join inventory.warehouse w on w.id = ot.warehouse_id
        where ot.company_id = new.company_id and ot.code = 'incoming' and ot.active order by w.sequence, ot.id limit 1));
    new.name := coalesce(new.name, core.next_number('purchasing.order', new.company_id, current_date, 'P'));
  elsif old.is_locked and new.is_locked and not core.in_action() then
    perform core.fail('order_locked', 'the order is locked');
  end if;
  return new;
end $$;
create trigger order_before before insert or update on purchasing.purchase_order for each row execute function purchasing.order_before();

create function purchasing.refresh_line(p_line_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare v_order bigint;
begin
  update purchasing.purchase_order_line l set
    received_qty = case when l.received_manually then l.received_qty else coalesce((
        select sum(case when ls.kind = 'supplier' then 1 else -1 end * core.unit_convert(m.done_qty, m.unit_id, l.unit_id))
          from inventory.movement m
          join inventory.location ls on ls.id = m.source_location_id
          join inventory.location ld on ld.id = m.dest_location_id
         where m.purchase_order_line_id = l.id and m.state = 'done' and (ls.kind = 'supplier') <> (ld.kind = 'supplier')), l.received_qty) end,
    billed_qty = coalesce((
        select sum(case when mv.type = 'vendor_credit_note' then -1 else 1 end * core.unit_convert(ml.quantity, ml.unit_id, l.unit_id))
          from accounting.journal_line ml join accounting.journal_entry mv on mv.id = ml.journal_entry_id
         where ml.purchase_order_line_id = l.id and mv.state <> 'cancelled' and mv.type in ('vendor_bill','vendor_credit_note')), 0)
  where l.id = p_line_id returning order_id into v_order;
  if v_order is not null then perform purchasing.refresh_order(v_order); end if;
end $$;

create function purchasing.on_stock_movement() returns trigger language plpgsql as $$
begin
  if new.purchase_order_line_id is not null and new.state = 'done' and old.state <> 'done' then
    perform purchasing.refresh_line(new.purchase_order_line_id);
  end if;
  return null;
end $$;
create trigger purchasing_on_stock_movement after update of state on inventory.movement for each row execute function purchasing.on_stock_movement();

create function purchasing.on_bill_line() returns trigger language plpgsql as $$
begin
  if tg_op <> 'DELETE' and new.purchase_order_line_id is not null then perform purchasing.refresh_line(new.purchase_order_line_id); end if;
  if tg_op <> 'INSERT' and old.purchase_order_line_id is not null and (tg_op = 'DELETE' or new.purchase_order_line_id is distinct from old.purchase_order_line_id) then
    perform purchasing.refresh_line(old.purchase_order_line_id);
  end if;
  return null;
end $$;
create trigger purchasing_on_bill_line after insert or update of quantity, purchase_order_line_id or delete on accounting.journal_line
  for each row execute function purchasing.on_bill_line();

create function purchasing.on_bill_state() returns trigger language plpgsql as $$
begin
  perform purchasing.refresh_line(ml.purchase_order_line_id) from accounting.journal_line ml where ml.journal_entry_id = new.id and ml.purchase_order_line_id is not null;
  return null;
end $$;
create trigger purchasing_on_bill_state after update of state on accounting.journal_entry
  for each row when (old.state is distinct from new.state) execute function purchasing.on_bill_state();

-- Perpetual valuation with goods received not invoiced (GRNI, inventory.stock_account 'input'): a receipt credits GRNI at the
-- order price (inventory.movement_value), the vendor bill debits it. The bill's difference with the order price is booked when
-- the bill is posted: the share of the order's goods still on hand raises their value, the rest goes to the price difference
-- account. GRNI is then zero once everything received is billed.
create function purchasing.bill_line_account() returns trigger language plpgsql as $$
begin
  if new.purchase_order_line_id is not null and new.account_id is null and new.kind = 'product'
     and exists (select 1 from accounting.journal_entry m where m.id = new.journal_entry_id and m.type in ('vendor_bill','vendor_credit_note'))
     and exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id join catalog.category c on c.id = p.category_id
                  where v.id = new.variant_id and p.is_stocked and c.valuation = 'perpetual') then
    new.account_id := inventory.stock_account(new.variant_id, (select company_id from accounting.journal_entry where id = new.journal_entry_id), 'input');
  end if;
  return new;
end $$;
create trigger bill_line_account before insert on accounting.journal_line for each row execute function purchasing.bill_line_account();

create function purchasing.on_bill_posted(p_journal_entry_id bigint, p_payload jsonb) returns void language plpgsql set app.action = 'on' as $$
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
insert into core.hook (topic, handler) values ('accounting.journal_entry.posted', 'purchasing.on_bill_posted');

create function purchasing.bill_reset_guard() returns trigger language plpgsql as $$
begin
  if exists (select 1 from inventory.valuation_layer where bill_id = old.id) then
    perform core.fail('bill_valued', 'the bill''s price difference is part of the stock value', 'Refund the bill with a credit note (accounting.journal_entry_reverse) instead.');
  end if;
  return new;
end $$;
create trigger bill_reset_guard before update of state on accounting.journal_entry
  for each row when (old.state = 'posted' and new.state <> 'posted') execute function purchasing.bill_reset_guard();

-- =====================================================================
-- Actions
-- =====================================================================
create function purchasing.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare o purchasing.purchase_order; ot inventory.transfer_type; v_transfer bigint; l record; v_movement bigint; v_dest bigint; v_src bigint; v_ccy_dec int;
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  select * into o from purchasing.purchase_order where id = p_order_id for update;
  if not found then perform core.fail('not_found', format('purchase order %s not found', p_order_id)); end if;
  if o.state not in ('draft','sent') then perform core.fail('order_not_rfq', format('order is %s; only draft or sent RFQs can be confirmed', o.state)); end if;
  if not exists (select 1 from purchasing.purchase_order_line where order_id = o.id and kind = 'product') then
    perform core.fail('order_empty', 'the RFQ has no product line');
  end if;
  update purchasing.purchase_order set state = 'confirmed', is_locked = true, approved_by = core.uid(), approved_at = now() where id = o.id;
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
comment on function purchasing.order_confirm(bigint) is '@action Confirm an RFQ into a purchase order, lock it and create the incoming receipt for its goods. Returns the order number. [when state in (draft, sent)]';

create function purchasing.order_set_locked(p_order_id bigint, p_locked boolean default true) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  if not p_locked then perform core.require('purchasing', 'admin'); end if;
  update purchasing.purchase_order set is_locked = p_locked where id = p_order_id and state = 'confirmed';
  if not found then perform core.fail('order_not_confirmed', 'only confirmed purchase orders are locked or unlocked'); end if;
end $$;
comment on function purchasing.order_set_locked(bigint, boolean) is '@action Lock a confirmed purchase order against changes, or unlock it (purchasing admin rights) to edit its header and line details. Products, quantities and prices of a confirmed order stay as confirmed either way. [when state in (confirmed)]';

create function purchasing.order_cancel(p_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare o purchasing.purchase_order;
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  select * into o from purchasing.purchase_order where id = p_order_id for update;
  if o.state = 'cancelled' then return; end if;
  if exists (select 1 from inventory.transfer where group_key = 'purchasing.purchase_order:' || o.id and state = 'done') then
    perform core.fail('order_received', 'goods were already received', 'Return them with inventory.transfer_return first.');
  end if;
  if exists (select 1 from accounting.journal_line ml join accounting.journal_entry m on m.id = ml.journal_entry_id join purchasing.purchase_order_line pl on pl.id = ml.purchase_order_line_id
              where pl.order_id = o.id and m.state = 'posted') then
    perform core.fail('order_billed', 'the order has posted vendor bills', 'Reverse the bills first.');
  end if;
  perform core.trust_begin(); perform inventory.transfer_cancel(t.id) from inventory.transfer t where t.group_key = 'purchasing.purchase_order:' || o.id and t.state not in ('done','cancelled'); perform core.trust_end();
  update purchasing.purchase_order set state = 'cancelled', is_locked = false where id = o.id;
  perform purchasing.refresh_order(o.id);
end $$;
comment on function purchasing.order_cancel(bigint) is '@action Cancel an RFQ or purchase order and its pending receipt. Refused once goods are received or bills posted. [when state in (draft, sent, confirmed)]';

create function purchasing.order_create_bill(p_order_id bigint, p_bill_ref text default null, p_bill_date date default current_date, p_post boolean default false)
returns bigint language plpgsql set app.action = 'on' as $$
declare o purchasing.purchase_order; v_bill bigint; v_journal bigint; n int;
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  select * into o from purchasing.purchase_order where id = p_order_id for update;
  if o.state <> 'confirmed' then perform core.fail('order_not_confirmed', 'only confirmed purchase orders can be billed'); end if;
  v_journal := coalesce(accounting.setting_id(o.company_id, 'purchase_journal_id'),
                        (select id from accounting.journal where company_id = o.company_id and type = 'purchase' and active order by sequence, id limit 1));
  if v_journal is null then perform core.fail('missing_journal', 'no purchase journal configured'); end if;
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, payment_term_id, tax_regime_id, currency_id, owner_id, origin, ref, invoiced_on, date)
  values (o.company_id, v_journal, 'vendor_bill', o.party_id, o.payment_term_id, o.tax_regime_id, o.currency_id, o.owner_id, o.name, p_bill_ref, p_bill_date, p_bill_date)
  returning id into v_bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, purchase_order_line_id, sequence)
  select v_bill, 'product', l.name, l.variant_id, l.unit_id, purchasing.billable_qty(l, p.billing_basis), l.unit_price, l.discount, l.tax_ids, l.analytic_distribution, l.id, l.sequence
    from purchasing.purchase_order_line l join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
   where l.order_id = o.id and l.kind = 'product' and purchasing.billable_qty(l, p.billing_basis) <> 0
   order by l.sequence, l.id;
  get diagnostics n = row_count;
  if n = 0 then
    perform core.fail('nothing_to_bill', 'there is nothing to bill on this order', 'Products billed on receipt become billable once received.');
  end if;
  if p_post then perform core.trust_begin(); perform accounting.journal_entry_post(v_bill); perform core.trust_end(); end if;
  return v_bill;
end $$;
comment on function purchasing.order_create_bill(bigint, text, date, boolean) is '@action Create the vendor bill for everything currently billable on a confirmed purchase order (received or ordered quantities per product policy). Returns the bill (accounting.journal_entry) id, draft unless p_post. [when state in (confirmed)]';

create function purchasing.replenish(
  p_variant_id bigint, p_qty numeric, p_unit_id bigint, p_company_id bigint, p_origin text, p_group_key text,
  p_date timestamptz default now(), p_transfer_type_id bigint default null, p_location_id bigint default null)
returns bigint language plpgsql as $$
declare sp catalog.supplier_price; v_po bigint; v_line bigint; p record; v_qty numeric;
begin
  select pr.unit_id, coalesce(pr.purchase_unit_id, pr.unit_id) as po_unit, pr.name into p
    from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = p_variant_id;
  sp := purchasing.vendor_price(p_variant_id, null, core.unit_convert(p_qty, p_unit_id, p.unit_id));
  if sp.id is null then
    sp := purchasing.vendor_price(p_variant_id, null, 0);
  end if;
  if sp.id is null then
    perform core.fail('no_vendor', format('no vendor is defined for %s', p.name), 'Add a catalog.supplier_price row for this product.');
  end if;
  v_qty := core.unit_convert(p_qty, p_unit_id, p.po_unit);
  select id into v_po from purchasing.purchase_order
   where party_id = sp.party_id and company_id = p_company_id and state = 'draft'
     and transfer_type_id is not distinct from coalesce(p_transfer_type_id, transfer_type_id)
   order by id limit 1 for update;
  if v_po is null then
    insert into purchasing.purchase_order (company_id, party_id, transfer_type_id, dest_location_id, origin, planned_at, owner_id)
    values (p_company_id, sp.party_id, p_transfer_type_id, p_location_id, p_origin, p_date, null) returning id into v_po;
  else
    update purchasing.purchase_order set origin = concat_ws(', ', nullif(origin, ''), p_origin)
     where id = v_po and position(p_origin in coalesce(origin, '')) = 0;
  end if;
  -- from-stock needs are merged on one line; to-order needs keep their own line (and group)
  select id into v_line from purchasing.purchase_order_line
   where order_id = v_po and variant_id = p_variant_id and unit_id = p.po_unit and group_key is not distinct from p_group_key limit 1;
  if v_line is not null then
    update purchasing.purchase_order_line set quantity = quantity + v_qty, unit_price = null where id = v_line;
  else
    insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_id, planned_at, group_key)
    values (v_po, p_variant_id, v_qty, p.po_unit, p_date, p_group_key) returning id into v_line;
  end if;
  return v_line;
end $$;
comment on function purchasing.replenish(bigint, numeric, bigint, bigint, text, text, timestamptz, bigint, bigint) is 'Called by stock rules with action buy: adds the need to a draft RFQ for the product''s preferred vendor (creating the RFQ if needed). Returns the purchase line id.';

create view purchasing.order_analysis with (security_invoker = true) as
  select l.id, o.id as order_id, o.name, o.company_id, o.state, o.ordered_at, o.party_id, o.owner_id,
         l.variant_id, v.product_id, p.category_id, l.quantity, l.received_qty, l.billed_qty,
         round(l.net_amount / o.currency_rate, 2) as untaxed_company,
         round(l.gross_amount / o.currency_rate, 2) as total_company,
         l.planned_at,
         (select max(m.done_at) from inventory.movement m where m.purchase_order_line_id = l.id and m.state = 'done') as received_at,
         extract(epoch from (select max(m.done_at) from inventory.movement m where m.purchase_order_line_id = l.id and m.state = 'done') - l.planned_at) / 86400.0 as delay_days
    from purchasing.purchase_order_line l
    join purchasing.purchase_order o on o.id = l.order_id
    join catalog.variant v on v.id = l.variant_id
    join catalog.product p on p.id = v.product_id
   where l.kind = 'product';
comment on view purchasing.order_analysis is 'Purchase order lines flattened for analysis with amounts in company currency and vendor delivery delay.';
