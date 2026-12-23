-- =====================================================================
-- SORlean · 06_sales — quotations, sales orders, invoicing from orders,
-- loyalty / coupons / gift cards.
-- =====================================================================

create table sales.quote_template (
  like core._base including all,
  name       text not null,
  company_id bigint references core.company default core.company_id(),
  validity_days int,
  note       text,
  requires_signature boolean not null default false,
  prepayment_percent numeric,
  lines      jsonb not null default '[]',
  active     boolean not null default true
);
comment on table sales.quote_template is 'Reusable quotation skeleton. lines = [{variant_id, quantity, name, is_optional}] copied onto a new quotation.';
comment on column sales.quote_template.company_id is 'Company whose template it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column sales.quote_template.name is 'Template name, shown when choosing a template for a quotation.';
comment on column sales.quote_template.validity_days is 'Days a quotation made from the template stays valid, used to fill its valid_until; NULL = no expiry.';
comment on column sales.quote_template.note is 'Terms and conditions copied into the quotation''s note.';
comment on column sales.quote_template.requires_signature is 'Quotations made from the template must be signed by the customer before confirmation.';
comment on column sales.quote_template.prepayment_percent is 'Down payment asked on quotations made from the template, as a percentage (0-100) of the untaxed total; NULL = none.';
comment on column sales.quote_template.lines is 'Lines put on a new quotation: a JSON array of {variant_id, quantity, name, is_optional} objects.';
comment on column sales.quote_template.active is 'False archives the template: no longer offered for new quotations.';

create table sales.sales_order (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  state      text not null default 'draft' check (state in ('draft','sent','confirmed','cancelled')),
  is_locked  boolean not null default false,
  party_id bigint not null references core.party,
  invoice_party_id  bigint references core.party,
  shipping_party_id bigint references core.party,
  ordered_at timestamptz not null default now(),
  valid_until date,
  promised_at timestamptz,
  price_list_id bigint references catalog.price_list,
  currency_id bigint not null references core.currency,
  currency_rate numeric not null default 1,
  payment_term_id bigint references accounting.payment_term,
  tax_regime_id bigint references accounting.tax_regime,
  owner_id   bigint default core.uid() references core.app_user,
  team_id    bigint references crm.team,
  lead_id    bigint references crm.lead,
  campaign_id bigint references marketing.campaign,
  source     text,
  medium     text,
  warehouse_id bigint references inventory.warehouse,
  ship_policy text not null default 'partial' check (ship_policy in ('partial','complete')),
  carrier_id bigint references inventory.carrier,
  client_ref text,
  origin     text,
  note       text,
  template_id bigint references sales.quote_template,
  requires_signature boolean not null default false,
  signed_by  text,
  signed_at  timestamptz,
  prepayment_percent numeric,
  analytic_account_id bigint references accounting.analytic_account,
  net_total numeric not null default 0,
  tax_total     numeric not null default 0,
  gross_total   numeric not null default 0,
  invoicing_status  text not null default 'nothing' check (invoicing_status in ('nothing','to_invoice','invoiced','upsell')),
  delivery_status text not null default 'nothing' check (delivery_status in ('nothing','pending','partial','full')),
  access_token text default encode(gen_random_bytes(16), 'hex')
);
create unique index sales_order_access_token on sales.sales_order (access_token) where access_token is not null;   -- web.order_view
comment on table sales.sales_order is 'Quotation (state draft/sent) that becomes a sales order when confirmed. Confirmation reserves and ships storable goods and creates tasks for services. | flags: audited';
comment on column sales.sales_order.state is '[action-only] draft -> sent -> confirmed, or cancelled. Use sales.order_confirm / order_cancel / order_send.';
comment on column sales.sales_order.name is 'Order number, assigned on creation.';
comment on column sales.sales_order.owner_id is 'Salesperson.';
comment on column sales.sales_order.net_total is 'Total before tax (server computed).';
comment on column sales.sales_order.tax_total is 'Total tax (server computed).';
comment on column sales.sales_order.gross_total is 'Total including tax (server computed).';
comment on column sales.sales_order.invoicing_status is 'Server computed: nothing, to_invoice, invoiced, upsell (delivered more than ordered).';
comment on column sales.sales_order.delivery_status is 'Server computed: nothing, pending, partial, full.';
comment on column sales.sales_order.is_locked is '[action-only] A locked order cannot be changed. Confirming locks it; sales.order_set_locked locks or unlocks it (unlocking needs sales admin rights).';
comment on column sales.sales_order.company_id is 'Company that issues the quotation / order (default: the request''s company).';
comment on column sales.sales_order.party_id is 'Customer the order is for (a company or one of its contacts); the account holder''s terms, credit limit and loyalty card apply.';
comment on column sales.sales_order.invoice_party_id is 'Party the invoice is addressed to; defaults to the customer''s invoice address, else the customer.';
comment on column sales.sales_order.shipping_party_id is 'Party / address the goods are delivered to; defaults to the customer''s delivery address, else the customer. Used to detect the tax regime.';
comment on column sales.sales_order.ordered_at is 'Date of the quotation, set to the confirmation time by sales.order_confirm; prices and the exchange rate are taken on this date.';
comment on column sales.sales_order.valid_until is 'Last day the quotation can be accepted, printed on the document; NULL = no expiry.';
comment on column sales.sales_order.promised_at is 'Delivery date promised to the customer; the delivery is scheduled on it, else on each line''s lead time.';
comment on column sales.sales_order.price_list_id is 'Price list the lines are priced with; defaults from the customer''s terms. NULL = the products'' list price in the company currency.';
comment on column sales.sales_order.currency_id is 'Currency of the document''s prices and totals; defaults from the price list, else the company currency.';
comment on column sales.sales_order.currency_rate is 'Units of document currency per 1 unit of company currency, frozen at the order date.';
comment on column sales.sales_order.payment_term_id is 'Payment terms carried onto the invoice; defaults from the customer''s terms.';
comment on column sales.sales_order.tax_regime_id is 'Tax regime deciding the taxes of the lines; defaults from the customer''s terms, else detected from the company and the delivery address.';
comment on column sales.sales_order.team_id is 'Sales team credited with the sale; defaults to the salesperson''s team.';
comment on column sales.sales_order.lead_id is 'Opportunity the quotation answers; confirming the order marks it won.';
comment on column sales.sales_order.campaign_id is 'Marketing campaign the sale is attributed to.';
comment on column sales.sales_order.source is 'Where the sale came from, a core.lookup code with scope marketing.source (e.g. website, referral).';
comment on column sales.sales_order.medium is 'Channel the sale came through, a core.lookup code with scope marketing.medium (e.g. email, organic).';
comment on column sales.sales_order.warehouse_id is 'Warehouse the goods are delivered from; defaults to the company''s first warehouse. NULL = no delivery is created.';
comment on column sales.sales_order.ship_policy is 'partial = deliver what is available and back-order the rest; complete = deliver everything at once, when all of it is reserved.';
comment on column sales.sales_order.carrier_id is 'Shipping method; sales.order_set_delivery sets it and adds the delivery charge line.';
comment on column sales.sales_order.client_ref is 'Customer''s own reference (their purchase order number); copied onto the invoice as its reference.';
comment on column sales.sales_order.origin is 'Source document the order comes from, for traceability.';
comment on column sales.sales_order.note is 'Terms and conditions or remarks printed on the document.';
comment on column sales.sales_order.template_id is 'Quotation template the quotation was started from.';
comment on column sales.sales_order.requires_signature is 'The customer must sign the quotation before it can be confirmed.';
comment on column sales.sales_order.signed_by is 'Name of the person who signed the quotation; cleared when it is reset to draft.';
comment on column sales.sales_order.signed_at is 'When the customer signed the quotation; NULL = not signed. Cleared when it is reset to draft.';
comment on column sales.sales_order.prepayment_percent is 'Down payment asked of the customer, as a percentage (0-100) of the untaxed total; NULL = none. Invoice it with sales.order_create_invoice and that percentage.';
comment on column sales.sales_order.analytic_account_id is 'Analytic account the whole order is booked on; invoice lines without their own distribution get 100% of it.';
comment on column sales.sales_order.access_token is 'Secret of the customer''s link to the order (web.order_view), generated on creation.';
create index on sales.sales_order (company_id, state, ordered_at desc);
create index on sales.sales_order (party_id);

create table sales.sales_order_line (
  like core._base including all,
  order_id   bigint not null references sales.sales_order on delete cascade,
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
  unit_cost  numeric,
  lead_days  numeric not null default 0,
  delivered_qty numeric not null default 0,
  invoiced_qty  numeric not null default 0,
  delivered_manually boolean not null default false,
  is_downpayment boolean not null default false,
  is_delivery    boolean not null default false,
  is_optional    boolean not null default false,
  is_reward      boolean not null default false,
  linked_line_id bigint references sales.sales_order_line on delete cascade,
  route_ids  bigint[] not null default '{}',
  analytic_distribution jsonb,
  check (kind <> 'product' or variant_id is not null or is_downpayment)
);
comment on table sales.sales_order_line is 'Line of a quotation / sales order. Give variant_id and quantity; name, unit_id, unit_price (from the price list) and tax_ids (from the product and tax regime) default automatically when omitted.';
comment on column sales.sales_order_line.is_reward is 'The line was added by a loyalty or promotion reward. [label: Reward line]';
comment on column sales.sales_order_line.is_downpayment is 'The line is a down payment invoiced in advance. [label: Down payment]';
comment on column sales.sales_order_line.is_delivery is 'The line charges the delivery of the order. [label: Delivery charge]';
comment on column sales.sales_order_line.route_ids is 'Supply routes forced for this line. [label: Supply routes] [references inventory.supply_route]';
comment on column sales.sales_order_line.unit_price is 'Unit price in order currency; defaults from the order price list.';
comment on column sales.sales_order_line.tax_ids is 'accounting.tax ids; default from the product''s customer taxes.';
comment on column sales.sales_order_line.net_amount is 'Amount before tax (server computed).';
comment on column sales.sales_order_line.tax_amount is 'Tax amount (server computed).';
comment on column sales.sales_order_line.gross_amount is 'Amount including tax (server computed).';
comment on column sales.sales_order_line.delivered_qty is 'Delivered quantity: from done stock movements for goods, from timesheets/milestones or manual for services.';
comment on column sales.sales_order_line.invoiced_qty is 'Quantity on non-cancelled invoices (server computed).';
comment on column sales.sales_order_line.unit_cost is 'Cost at the time of sale, for margin.';
comment on column sales.sales_order_line.order_id is 'Quotation / order the line belongs to.';
comment on column sales.sales_order_line.sequence is 'Position of the line on the document (lowest first).';
comment on column sales.sales_order_line.kind is 'product = a priced product line; section = a heading; note = free text. Sections and notes carry no quantity or amount.';
comment on column sales.sales_order_line.variant_id is 'Product variant sold; required on a product line unless it is a down payment.';
comment on column sales.sales_order_line.name is 'Description printed on the document; defaults to the SKU in brackets, the product name and the product''s sales description.';
comment on column sales.sales_order_line.quantity is 'Quantity ordered, in unit_id; 0 on sections, notes and down-payment lines.';
comment on column sales.sales_order_line.unit_id is 'Unit of measure of the quantity; defaults to the product''s unit.';
comment on column sales.sales_order_line.discount is 'Discount on the unit price, percent 0-100.';
comment on column sales.sales_order_line.lead_days is 'Days between confirmation and the planned delivery of the line; defaults to the product''s delivery lead time. The order''s promised date takes precedence.';
comment on column sales.sales_order_line.delivered_manually is 'The delivered quantity is set by hand or by timesheets and milestones rather than from stock movements; set by them when they update it.';
comment on column sales.sales_order_line.is_optional is 'The line is an option the customer may add; printed as such on the quotation.';
comment on column sales.sales_order_line.linked_line_id is 'Line this one is an option or add-on of; deleted with it.';
comment on column sales.sales_order_line.analytic_distribution is 'Share per analytic account carried onto the invoice line: {"<analytic_account_id>": percent}; NULL = the order''s analytic account.';
create index on sales.sales_order_line (order_id);

alter table inventory.movement add column sales_order_line_id bigint references sales.sales_order_line on delete set null;
comment on column inventory.movement.sales_order_line_id is 'Sales order line this stock movement delivers (or returns).';
create index on inventory.movement (sales_order_line_id) where sales_order_line_id is not null;
alter table accounting.journal_line add column sales_order_line_id bigint references sales.sales_order_line on delete set null;
comment on column accounting.journal_line.sales_order_line_id is 'Sales order line invoiced by this invoice line.';
create index on accounting.journal_line (sales_order_line_id) where sales_order_line_id is not null;

-- ---------------------------------------------------------------------
-- Loyalty, coupons, gift cards, promotions
-- ---------------------------------------------------------------------
create table sales.loyalty_program (
  like core._base including all,
  name       text not null,
  type       text not null check (type in ('loyalty','coupon','promotion','promo_code','gift_card','ewallet','buy_x_get_y','next_order_coupon')),
  trigger    text not null default 'auto' check (trigger in ('auto','with_code')),
  company_id bigint references core.company default core.company_id(),
  currency_id bigint references core.currency,
  valid      daterange not null default '(,)',
  max_usage  int,
  usage_count int not null default 0,
  channels   text[] not null default '{sales,pos,web}',
  price_list_ids bigint[] not null default '{}',
  points_label text not null default 'points',
  active     boolean not null default true
);
comment on table sales.loyalty_program is 'Promotion engine program: loyalty points, coupons, promo codes, automatic promotions, gift cards, e-wallets. Rules say how points are earned; rewards say what points buy.';
comment on column sales.loyalty_program.company_id is 'Company whose program it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column sales.loyalty_program.name is 'Programme name; the reward line carries it when the reward has no description.';
comment on column sales.loyalty_program.type is 'loyalty = points earned on orders and spent on rewards; coupon = single-use codes handed out; promotion = automatic discount; promo_code = discount unlocked by a code; gift_card and ewallet = prepaid money spent as payment; buy_x_get_y = free product with a purchase; next_order_coupon = code issued for the next purchase.';
comment on column sales.loyalty_program.trigger is 'auto = applies on its own when its rules are met; with_code = the customer enters a rule''s code or a card code (sales.apply_code).';
comment on column sales.loyalty_program.currency_id is 'Currency the money-valued points of gift cards and e-wallets are counted in; NULL = the company currency.';
comment on column sales.loyalty_program.valid is 'Date range during which the programme can be used; unbounded by default.';
comment on column sales.loyalty_program.max_usage is 'Maximum number of times the programme can be applied in total; NULL = unlimited.';
comment on column sales.loyalty_program.usage_count is 'Times the programme has been applied so far; increased by sales.apply_code.';
comment on column sales.loyalty_program.channels is 'Sales channels the programme applies to, among sales (quotations and orders), pos (tills) and web (online shop).';
comment on column sales.loyalty_program.price_list_ids is 'Price lists the programme is restricted to; empty = any price list.';
comment on column sales.loyalty_program.points_label is 'Word used for the points in front of customers, e.g. points, stamps, euros.';
comment on column sales.loyalty_program.active is 'False suspends the programme: its codes and cards are refused.';

create table sales.loyalty_rule (
  like core._base including all,
  program_id bigint not null references sales.loyalty_program on delete cascade,
  code       text unique,
  min_qty numeric not null default 1,
  min_amount   numeric not null default 0,
  product_ids  bigint[] not null default '{}',
  category_id  bigint references catalog.category,
  points_mode  text not null default 'per_order' check (points_mode in ('per_order','per_money','per_unit')),
  points       numeric not null default 1
);
comment on table sales.loyalty_rule is 'Earning condition: when the order meets the minimums on matching products (optionally unlocked by a promo code), grant points.';
comment on column sales.loyalty_rule.program_id is 'Programme the rule earns points for.';
comment on column sales.loyalty_rule.code is 'Promo code that unlocks the rule (sales.apply_code), unique across programmes; NULL = the rule applies without a code.';
comment on column sales.loyalty_rule.min_qty is 'Minimum quantity of matching products the order must contain for the rule to apply.';
comment on column sales.loyalty_rule.min_amount is 'Minimum order total including tax, in the order currency, for the rule to apply; 0 = none.';
comment on column sales.loyalty_rule.product_ids is 'Products the rule counts; empty = every product.';
comment on column sales.loyalty_rule.category_id is 'Product category the rule counts; NULL = every category.';
comment on column sales.loyalty_rule.points_mode is 'per_order = points granted once per order; per_money = points per unit of company currency spent; per_unit = points per product unit bought.';
comment on column sales.loyalty_rule.points is 'Points granted per order, per unit of currency or per unit bought, as points_mode says.';

create table sales.loyalty_reward (
  like core._base including all,
  program_id bigint not null references sales.loyalty_program on delete cascade,
  type       text not null default 'discount' check (type in ('discount','product','shipping')),
  required_points numeric not null default 1,
  discount   numeric not null default 0,
  discount_mode text not null default 'percent' check (discount_mode in ('percent','per_point','per_order')),
  discount_scope text not null default 'order' check (discount_scope in ('order','cheapest','specific')),
  discount_product_ids bigint[] not null default '{}',
  max_discount numeric,
  reward_variant_id bigint references catalog.variant,
  reward_qty numeric not null default 1,
  line_variant_id bigint references catalog.variant,
  description text
);
comment on table sales.loyalty_reward is 'What points can be exchanged for: a discount, a free product or free shipping. line_variant_id is the service product used for the discount line.';
comment on column sales.loyalty_reward.discount_product_ids is 'Products the reward''s discount applies to; empty = the whole order. [references catalog.product]';
comment on column sales.loyalty_reward.program_id is 'Programme whose points buy the reward.';
comment on column sales.loyalty_reward.type is 'discount = an amount or percentage off; product = a free product added to the order; shipping = free delivery.';
comment on column sales.loyalty_reward.required_points is 'Points debited from the card to claim the reward once; a code applies the programme''s cheapest reward.';
comment on column sales.loyalty_reward.discount is 'Size of the discount as discount_mode says: a percentage (0-100), an amount per point, or a fixed amount in the order currency.';
comment on column sales.loyalty_reward.discount_mode is 'percent = discount is a percentage of the untaxed total; per_point = discount is an amount per point on the card; per_order = discount is a fixed amount.';
comment on column sales.loyalty_reward.discount_scope is 'order = the whole order; cheapest = the cheapest line only; specific = the products in discount_product_ids.';
comment on column sales.loyalty_reward.max_discount is 'Cap on the discount amount, in the order currency; NULL = no cap.';
comment on column sales.loyalty_reward.reward_variant_id is 'Variant given away by a product reward.';
comment on column sales.loyalty_reward.reward_qty is 'Quantity of the free product added by a product reward.';
comment on column sales.loyalty_reward.line_variant_id is 'Service variant the discount line is booked on (its income account and taxes).';
comment on column sales.loyalty_reward.description is 'Text of the reward line on the order; NULL = the programme name.';

create table sales.loyalty_card (
  like core._base including all,
  program_id bigint not null references sales.loyalty_program on delete cascade,
  party_id bigint references core.party,
  code       text not null unique default upper(encode(gen_random_bytes(8), 'hex')),
  points     numeric not null default 0,
  expires_on date,
  active     boolean not null default true
);
comment on table sales.loyalty_card is 'A customer''s balance in a program: loyalty card, single coupon, gift card or e-wallet (points = money for the last two).';
comment on column sales.loyalty_card.program_id is 'Programme the card belongs to.';
comment on column sales.loyalty_card.party_id is 'Customer (account holder) the card belongs to; NULL = anonymous card, usable by whoever enters its code.';
comment on column sales.loyalty_card.code is 'Code the customer enters to use the card (sales.apply_code); a random 16-character hex string unless given.';
comment on column sales.loyalty_card.points is 'Current balance: points for loyalty programmes, money in the company currency for gift cards and e-wallets. Raised by sales.grant_points, lowered by sales.apply_code.';
comment on column sales.loyalty_card.expires_on is 'Last day the card can be used; NULL = never expires.';
comment on column sales.loyalty_card.active is 'False blocks the card: its code is refused.';

create table sales.loyalty_history (
  like core._base including all,
  card_id   bigint not null references sales.loyalty_card on delete cascade,
  entity    text,
  entity_id bigint,
  issued    numeric not null default 0,
  used      numeric not null default 0,
  description text
);
comment on table sales.loyalty_history is 'Ledger of points earned and spent on a card, per source document.';
comment on column sales.loyalty_history.card_id is 'Card the points moved on.';
comment on column sales.loyalty_history.entity is 'Kind of document that earned or spent the points, as schema.table (e.g. sales.sales_order).';
comment on column sales.loyalty_history.entity_id is 'Id of that document.';
comment on column sales.loyalty_history.issued is 'Points credited to the card by the document.';
comment on column sales.loyalty_history.used is 'Points debited from the card by the document.';
comment on column sales.loyalty_history.description is 'Reference of the document, e.g. the order number.';

-- =====================================================================
-- Line and order maintenance
-- =====================================================================
create function sales.line_before() returns trigger language plpgsql as $$
declare o sales.sales_order; p record; v_tax jsonb;
begin
  select * into o from sales.sales_order where id = new.order_id;
  -- (what other records maintain on a line, such as hours delivered from timesheets, arrives through their triggers)
  if o.is_locked and not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1 then perform core.fail('order_locked', 'the order is locked'); end if;
  if o.state = 'cancelled' and not core.in_action() then perform core.fail('order_cancelled', 'the order is cancelled'); end if;
  -- a confirmed order is what the customer agreed to: its products, quantities and prices change only through actions
  if o.state = 'confirmed' and not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1
     and (tg_op = 'INSERT' or (new.order_id, new.kind, new.variant_id, new.quantity, new.unit_id, new.unit_price, new.discount, new.tax_ids)
                              is distinct from (old.order_id, old.kind, old.variant_id, old.quantity, old.unit_id, old.unit_price, old.discount, old.tax_ids)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed order cannot be changed', 'Cancel the order and confirm a corrected one.');
  end if;
  if new.kind <> 'product' then
    new.net_amount := 0; new.tax_amount := 0; new.gross_amount := 0; new.quantity := 0; return new;
  end if;
  if new.variant_id is not null then
    select pr.name, pr.unit_id, pr.sales_description, pr.delivery_lead_days, v.cost, v.sku into p
      from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
    new.unit_id := coalesce(new.unit_id, p.unit_id);
    new.name := coalesce(new.name, concat_ws(' ', '[' || p.sku || ']', p.name) || coalesce(E'\n' || p.sales_description, ''));
    if tg_op = 'INSERT' then new.lead_days := coalesce(nullif(new.lead_days, 0), p.delivery_lead_days); end if;
    new.unit_cost := coalesce(new.unit_cost, core.unit_convert(1, new.unit_id, p.unit_id) * p.cost * o.currency_rate);
    if new.unit_price is null then
      new.unit_price := catalog.price(new.variant_id, core.unit_convert(new.quantity, new.unit_id, p.unit_id), o.price_list_id, o.ordered_at::date)
                        * core.unit_convert(1, new.unit_id, p.unit_id);
      if o.price_list_id is null then  -- list price is in company currency
        new.unit_price := round(new.unit_price * o.currency_rate, 6);
      end if;
    end if;
    if new.tax_ids is null then
      new.tax_ids := accounting.default_taxes(new.variant_id, 'sale', o.company_id, o.tax_regime_id);
    end if;
  end if;
  new.unit_price := coalesce(new.unit_price, 0);
  new.tax_ids := coalesce(new.tax_ids, '{}');
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  new.tax_amount      := new.gross_amount - new.net_amount;
  return new;
end $$;
create trigger line_before before insert or update on sales.sales_order_line
  for each row execute function sales.line_before();

create function sales.line_delete_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1
     and exists (select 1 from sales.sales_order where id = old.order_id and (state = 'confirmed' or is_locked)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed or locked order cannot be deleted', 'Cancel the order and confirm a corrected one.');
  end if;
  return old;
end $$;
create trigger line_delete_guard before delete on sales.sales_order_line
  for each row execute function sales.line_delete_guard();

create function sales.refresh_order(p_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  update sales.sales_order o set
    net_total = t.untaxed, tax_total = t.tax, gross_total = t.total,
    invoicing_status = case when o.state <> 'confirmed' then 'nothing'
                          when t.to_invoice > 0 then 'to_invoice'
                          when t.n > 0 and t.fully_invoiced then 'invoiced'
                          when t.upsell then 'upsell' else 'nothing' end
  from (select coalesce(sum(l.net_amount), 0) as untaxed, coalesce(sum(l.tax_amount), 0) as tax, coalesce(sum(l.gross_amount), 0) as total,
               count(*) filter (where l.kind = 'product') as n,
               count(*) filter (where l.kind = 'product' and sales.invoiceable_qty(l, p.invoicing_basis) > 0) as to_invoice,
               coalesce(bool_and(l.invoiced_qty >= l.quantity) filter (where l.kind = 'product'), false) as fully_invoiced,
               coalesce(bool_or(l.delivered_qty > l.quantity) filter (where l.kind = 'product'), false) as upsell
          from sales.sales_order_line l
          left join catalog.variant v on v.id = l.variant_id
          left join catalog.product p on p.id = v.product_id
         where l.order_id = p_order_id) t
  where o.id = p_order_id;
  -- delivery progress over goods lines
  update sales.sales_order o set delivery_status = case
           when x.goods = 0 then 'nothing' when x.done = x.goods then 'full' when x.started > 0 then 'partial' else 'pending' end
    from (select count(*) filter (where p.kind = 'goods' and not l.is_delivery) as goods,
                 count(*) filter (where p.kind = 'goods' and not l.is_delivery and l.delivered_qty >= l.quantity) as done,
                 count(*) filter (where p.kind = 'goods' and not l.is_delivery and l.delivered_qty > 0) as started
            from sales.sales_order_line l join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
           where l.order_id = p_order_id) x
   where o.id = p_order_id and o.state = 'confirmed';
  update sales.sales_order set delivery_status = 'nothing' where id = p_order_id and state <> 'confirmed' and delivery_status <> 'nothing';
end $$;

create function sales.invoiceable_qty(l sales.sales_order_line, p_policy text) returns numeric language sql immutable as $$
  select case when l.kind <> 'product' then 0
              when l.is_downpayment then 0
              when coalesce(p_policy, 'order') = 'order' then l.quantity - l.invoiced_qty
              else l.delivered_qty - l.invoiced_qty end
$$;
comment on function sales.invoiceable_qty(sales.sales_order_line, text) is 'Quantity of a line that can be invoiced now given the product invoicing policy (order = ordered quantity, delivery = delivered quantity).';

create function sales.line_after() returns trigger language plpgsql as $$
declare v_id bigint;
begin
  if pg_trigger_depth() > 2 then return null; end if;
  for v_id in select distinct order_id from changed loop
    perform sales.refresh_order(v_id);
  end loop;
  return null;
end $$;
create trigger line_after_ins after insert on sales.sales_order_line referencing new table as changed for each statement execute function sales.line_after();
create trigger line_after_upd after update on sales.sales_order_line referencing new table as changed for each statement execute function sales.line_after();
create trigger line_after_del after delete on sales.sales_order_line referencing old table as changed for each statement execute function sales.line_after();

create function sales.order_before() returns trigger language plpgsql as $$
declare t accounting.party_terms;
begin
  if tg_op = 'INSERT' then
    select * into t from accounting.party_terms where party_id = core.account_holder(new.party_id) and company_id = new.company_id;
    new.price_list_id := coalesce(new.price_list_id, t.price_list_id);
    new.payment_term_id := coalesce(new.payment_term_id, t.customer_payment_term_id);
    new.invoice_party_id := coalesce(new.invoice_party_id,
      (select id from core.party where parent_id = core.account_holder(new.party_id) and address_type = 'invoice' and active order by id limit 1), new.party_id);
    new.shipping_party_id := coalesce(new.shipping_party_id,
      (select id from core.party where parent_id = core.account_holder(new.party_id) and address_type = 'delivery' and active order by id limit 1), new.party_id);
    new.tax_regime_id := coalesce(new.tax_regime_id, t.tax_regime_id,
                                       accounting.detect_tax_regime(new.company_id, new.party_id, new.shipping_party_id));
    if new.currency_id is null then
      new.currency_id := coalesce((select currency_id from catalog.price_list where id = new.price_list_id),
                                  (select currency_id from core.company where id = new.company_id));
    end if;
    new.currency_rate := core.rate(new.currency_id, new.company_id, new.ordered_at::date);
    new.warehouse_id := coalesce(new.warehouse_id, (select id from inventory.warehouse where company_id = new.company_id and active order by sequence, id limit 1));
    new.team_id := coalesce(new.team_id, (select team_id from crm.team_member where user_id = new.owner_id and active order by id limit 1));
    new.name := coalesce(new.name, core.next_number('sales.order', new.company_id, current_date, 'S'));
  elsif old.is_locked and new.is_locked and not core.in_action() and not core.is_maintenance() then
    perform core.fail('order_locked', 'the order is locked', 'Unlock it first (sales.order_set_locked).');
  end if;
  return new;
end $$;
create trigger order_before before insert or update on sales.sales_order for each row execute function sales.order_before();

-- delivered / invoiced quantities follow stock movements and invoice lines
create function sales.refresh_line(p_line_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare v_order bigint;
begin
  update sales.sales_order_line l set
    delivered_qty = case when l.delivered_manually then l.delivered_qty else coalesce((
        select sum(case when ld.kind = 'customer' then 1 else -1 end * core.unit_convert(m.done_qty, m.unit_id, l.unit_id))
          from inventory.movement m
          join inventory.location ls on ls.id = m.source_location_id
          join inventory.location ld on ld.id = m.dest_location_id
         where m.sales_order_line_id = l.id and m.state = 'done' and (ld.kind = 'customer') <> (ls.kind = 'customer')), l.delivered_qty) end,
    invoiced_qty = coalesce((
        select sum(case when mv.type = 'customer_credit_note' then -1 else 1 end * core.unit_convert(ml.quantity, ml.unit_id, l.unit_id))
          from accounting.journal_line ml join accounting.journal_entry mv on mv.id = ml.journal_entry_id
         where ml.sales_order_line_id = l.id and mv.state <> 'cancelled' and mv.type in ('customer_invoice','customer_credit_note')), 0)
  where l.id = p_line_id returning order_id into v_order;
  if v_order is not null then perform sales.refresh_order(v_order); end if;
end $$;

create function sales.on_stock_movement() returns trigger language plpgsql as $$
begin
  if new.sales_order_line_id is not null and new.state = 'done' and old.state <> 'done' then
    perform sales.refresh_line(new.sales_order_line_id);
  end if;
  return null;
end $$;
create trigger sales_on_stock_movement after update of state on inventory.movement for each row execute function sales.on_stock_movement();

create function sales.on_invoice_line() returns trigger language plpgsql as $$
begin
  if tg_op <> 'DELETE' and new.sales_order_line_id is not null then perform sales.refresh_line(new.sales_order_line_id); end if;
  if tg_op <> 'INSERT' and old.sales_order_line_id is not null and (tg_op = 'DELETE' or new.sales_order_line_id is distinct from old.sales_order_line_id) then
    perform sales.refresh_line(old.sales_order_line_id);
  end if;
  return null;
end $$;
create trigger sales_on_invoice_line after insert or update of quantity, sales_order_line_id or delete on accounting.journal_line
  for each row execute function sales.on_invoice_line();

create function sales.on_invoice_state() returns trigger language plpgsql as $$
begin
  perform sales.refresh_line(ml.sales_order_line_id) from accounting.journal_line ml where ml.journal_entry_id = new.id and ml.sales_order_line_id is not null;
  return null;
end $$;
create trigger sales_on_invoice_state after update of state on accounting.journal_entry
  for each row when (old.state is distinct from new.state) execute function sales.on_invoice_state();

-- =====================================================================
-- Actions
-- =====================================================================
create function sales.order_send(p_order_id bigint, p_template_code text default 'sales.quotation') returns void
language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  update sales.sales_order set state = 'sent' where id = p_order_id and state = 'draft';
  if exists (select 1 from comms.template where code = p_template_code) then
    perform core.trust_begin(); perform comms.send_template(p_template_code, p_order_id); perform core.trust_end();
  end if;
end $$;
comment on function sales.order_send(bigint, text) is '@action Mark a quotation as sent and e-mail it to the customer using a message template (if the template exists). [when state in (draft)]';

create function sales.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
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

create function sales.order_cancel(p_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare o sales.sales_order;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  if o.state = 'cancelled' then return; end if;
  if exists (select 1 from accounting.journal_line ml join accounting.journal_entry m on m.id = ml.journal_entry_id join sales.sales_order_line sl on sl.id = ml.sales_order_line_id
              where sl.order_id = o.id and m.state = 'posted') then
    perform core.fail('order_invoiced', 'the order has posted invoices', 'Reverse the invoices first.');
  end if;
  if exists (select 1 from inventory.transfer where group_key = 'sales.sales_order:' || o.id and state = 'done') then
    perform core.fail('order_delivered', 'goods were already delivered', 'Create a return with inventory.transfer_return, then cancel.');
  end if;
  perform core.trust_begin(); perform inventory.transfer_cancel(t.id) from inventory.transfer t where t.group_key = 'sales.sales_order:' || o.id and t.state not in ('done','cancelled'); perform core.trust_end();
  update accounting.journal_entry m set state = 'cancelled' from accounting.journal_line ml join sales.sales_order_line sl on sl.id = ml.sales_order_line_id
   where ml.journal_entry_id = m.id and sl.order_id = o.id and m.state = 'draft';
  update sales.sales_order set state = 'cancelled', is_locked = false where id = o.id;
  perform sales.refresh_order(o.id);
  perform core.emit('sales.sales_order.cancelled', 'sales.sales_order', o.id, '{}', o.company_id);
end $$;
comment on function sales.order_cancel(bigint) is '@action Cancel a quotation or order: cancels open deliveries and draft invoices. Refused once goods are delivered or invoices posted. [when state in (draft, sent, confirmed)]';

create function sales.order_reset_to_draft(p_order_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  update sales.sales_order set state = 'draft', signed_by = null, signed_at = null where id = p_order_id and state in ('cancelled','sent');
  if not found then perform core.fail('order_state', 'only cancelled or sent quotations can be reset to draft'); end if;
end $$;
comment on function sales.order_reset_to_draft(bigint) is '@action Turn a cancelled or sent quotation back into a draft. [when state in (cancelled, sent)]';

create function sales.order_set_locked(p_order_id bigint, p_locked boolean default true) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  if not p_locked then perform core.require('sales', 'admin'); end if;
  update sales.sales_order set is_locked = p_locked where id = p_order_id and state = 'confirmed';
  if not found then perform core.fail('order_not_confirmed', 'only confirmed orders are locked or unlocked'); end if;
end $$;
comment on function sales.order_set_locked(bigint, boolean) is '@action Lock a confirmed order against changes, or unlock it (sales admin rights) to edit its header and line details. Products, quantities and prices of a confirmed order stay as confirmed either way. [when state in (confirmed)]';

create function sales.order_create_invoice(p_order_id bigint, p_downpayment_percent numeric default null, p_post boolean default false)
returns bigint language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; v_inv bigint; v_journal bigint; n int; v_dp numeric;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  if o.state <> 'confirmed' then perform core.fail('order_not_confirmed', 'only confirmed orders can be invoiced'); end if;
  v_journal := coalesce(accounting.setting_id(o.company_id, 'sale_journal_id'),
                        (select id from accounting.journal where company_id = o.company_id and type = 'sale' and active order by sequence, id limit 1));
  if v_journal is null then perform core.fail('missing_journal', 'no sales journal configured'); end if;
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, shipping_party_id, payment_term_id, tax_regime_id, currency_id,
                               owner_id, origin, ref, invoiced_on)
  values (o.company_id, v_journal, 'customer_invoice', o.invoice_party_id, o.shipping_party_id, o.payment_term_id, o.tax_regime_id, o.currency_id,
          o.owner_id, o.name, o.client_ref, current_date)
  returning id into v_inv;
  if p_downpayment_percent is not null then
    v_dp := round(o.net_total * p_downpayment_percent / 100.0, 2);
    with dp as (
      insert into sales.sales_order_line (order_id, sequence, kind, name, quantity, unit_price, tax_ids, is_downpayment)
      select o.id, 9990, 'product', format('Down payment %s%%', p_downpayment_percent), 0, v_dp,
             coalesce((select array_agg(distinct t) from sales.sales_order_line x, unnest(x.tax_ids) t where x.order_id = o.id and x.kind = 'product' and not x.is_downpayment), '{}'), true
      returning id, name, unit_price, tax_ids)
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, sales_order_line_id)
    select v_inv, 'product', name, 1, unit_price, tax_ids, id from dp;
  else
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sales_order_line_id, sequence)
    select v_inv, l.kind, l.name, l.variant_id, l.unit_id,
           case when l.kind = 'product' then sales.invoiceable_qty(l, p.invoicing_basis) else 1 end,
           coalesce(l.unit_price, 0), l.discount, coalesce(l.tax_ids, '{}'),
           coalesce(l.analytic_distribution, case when o.analytic_account_id is not null then jsonb_build_object(o.analytic_account_id::text, 100) end),
           l.id, l.sequence
      from sales.sales_order_line l
      left join catalog.variant v on v.id = l.variant_id
      left join catalog.product p on p.id = v.product_id
     where l.order_id = o.id and not l.is_downpayment
       and (l.kind in ('section','note') or sales.invoiceable_qty(l, p.invoicing_basis) <> 0)
     order by l.sequence, l.id;
    -- deduct down payments already invoiced
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, sales_order_line_id, sequence)
    select v_inv, 'product', l.name || ' (deduction)', -1, l.unit_price, l.tax_ids, l.id, 9990
      from sales.sales_order_line l
     where l.order_id = o.id and l.is_downpayment and l.invoiced_qty > 0
       and not exists (select 1 from accounting.journal_line ml join accounting.journal_entry m on m.id = ml.journal_entry_id
                        where ml.sales_order_line_id = l.id and ml.quantity < 0 and m.state <> 'cancelled');
  end if;
  select count(*) into n from accounting.journal_line where journal_entry_id = v_inv and kind = 'product';
  if n = 0 then
    perform core.fail('nothing_to_invoice', 'there is nothing to invoice on this order',
                      'Products invoiced on delivery become invoiceable once delivered.');
  end if;
  if p_post then perform core.trust_begin(); perform accounting.journal_entry_post(v_inv); perform core.trust_end(); end if;
  return v_inv;
end $$;
comment on function sales.order_create_invoice(bigint, numeric, boolean) is '@action Create a customer invoice for everything currently invoiceable on a confirmed order (ordered or delivered quantities per product policy), deducting earlier down payments. With p_downpayment_percent, create a down-payment invoice instead. Returns the invoice (accounting.journal_entry) id, draft unless p_post. [when state in (confirmed)]';

create function sales.order_set_delivery(p_order_id bigint, p_carrier_id bigint) returns numeric language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; c inventory.carrier; v_price numeric; t record;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  select * into c from inventory.carrier where id = p_carrier_id;
  if not found then perform core.fail('not_found', 'carrier not found'); end if;
  delete from sales.sales_order_line where order_id = o.id and is_delivery;
  select coalesce(sum(l.quantity * coalesce(v.weight, p.weight, 0)), 0) as weight, coalesce(sum(l.quantity * coalesce(v.volume, p.volume, 0)), 0) as volume,
         coalesce(sum(l.gross_amount), 0) as total, coalesce(sum(l.quantity), 0) as qty
    into t from sales.sales_order_line l join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id
   where l.order_id = o.id and l.kind = 'product' and p.kind = 'goods';
  v_price := coalesce(inventory.carrier_price(c.id, t.weight, t.volume, t.total, t.qty), 0);
  if c.variant_id is null then perform core.fail('carrier_product', 'the carrier has no delivery product (variant_id)'); end if;
  insert into sales.sales_order_line (order_id, sequence, variant_id, name, quantity, unit_price, is_delivery)
  values (o.id, 9000, c.variant_id, c.name, 1, v_price * o.currency_rate, true);
  update sales.sales_order set carrier_id = c.id where id = o.id;
  return v_price;
end $$;
comment on function sales.order_set_delivery(bigint, bigint) is '@action Choose the shipping method of an order: computes the price from the carrier''s rules and adds (or replaces) the delivery line. Returns the shipping price in company currency.';

create function sales.apply_code(p_order_id bigint, p_code text) returns bigint language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; pr sales.loyalty_program; card sales.loyalty_card; rw sales.loyalty_reward; v_amount numeric; v_line bigint; v_rule sales.loyalty_rule;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  if o.state not in ('draft','sent') then perform core.fail('order_not_quotation', 'codes can only be applied to quotations'); end if;
  select * into card from sales.loyalty_card where code = p_code and active and (expires_on is null or expires_on >= current_date);
  if found then
    select * into pr from sales.loyalty_program where id = card.program_id;
  else
    select * into v_rule from sales.loyalty_rule where code = p_code;
    if not found then perform core.fail('code_invalid', 'this code does not exist or has expired'); end if;
    select * into pr from sales.loyalty_program where id = v_rule.program_id;
    if o.gross_total < v_rule.min_amount then perform core.fail('code_minimum', format('order must reach %s to use this code', v_rule.min_amount)); end if;
  end if;
  if not pr.active or not pr.valid @> current_date or (pr.max_usage is not null and pr.usage_count >= pr.max_usage) then
    perform core.fail('code_invalid', 'this program is not active');
  end if;
  select * into rw from sales.loyalty_reward where program_id = pr.id order by required_points limit 1;
  if pr.type in ('gift_card','ewallet') then
    v_amount := least(card.points * o.currency_rate, o.gross_total);
  elsif rw.type = 'discount' then
    if card.id is not null and card.points < rw.required_points then perform core.fail('code_points', 'not enough points on this card'); end if;
    v_amount := case rw.discount_mode when 'percent' then o.net_total * rw.discount / 100.0
                                      when 'per_point' then rw.discount * coalesce(card.points, 1) else rw.discount end;
    v_amount := least(v_amount, coalesce(rw.max_discount, v_amount), o.net_total);
  elsif rw.type = 'product' then
    insert into sales.sales_order_line (order_id, sequence, variant_id, quantity, unit_price, is_reward, name)
    select o.id, 9500, rw.reward_variant_id, rw.reward_qty, 0, true, 'Free product - ' || p.name
      from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = rw.reward_variant_id
    returning id into v_line;
  else
    perform core.fail('reward_unsupported', 'free-shipping rewards are applied by sales.order_set_delivery');
  end if;
  if v_amount is not null and v_amount > 0 then
    insert into sales.sales_order_line (order_id, sequence, variant_id, name, quantity, unit_price, is_reward, tax_ids)
    values (o.id, 9500, rw.line_variant_id, coalesce(rw.description, pr.name), 1, -round(v_amount, 2), true,
            case when pr.type in ('gift_card','ewallet') then '{}'::bigint[]
                 else coalesce((select tax_ids from sales.sales_order_line where order_id = o.id and kind = 'product' and not is_reward order by net_amount desc limit 1), '{}') end)
    returning id into v_line;
  end if;
  if card.id is not null then
    update sales.loyalty_card set points = points - case when pr.type in ('gift_card','ewallet') then round(v_amount / o.currency_rate, 2) else rw.required_points end where id = card.id;
    insert into sales.loyalty_history (card_id, entity, entity_id, used, description)
    values (card.id, 'sales.sales_order', o.id, case when pr.type in ('gift_card','ewallet') then round(v_amount / o.currency_rate, 2) else rw.required_points end, o.name);
  end if;
  update sales.loyalty_program set usage_count = usage_count + 1 where id = pr.id;
  return v_line;
end $$;
comment on function sales.apply_code(bigint, text) is '@action Apply a promo code, coupon, loyalty card or gift card to a quotation: adds the reward line (discount, free product or gift-card payment) and debits the card. Returns the id of the line added. [when state in (draft, sent)]';

create function sales.grant_points(p_order_id bigint) returns numeric language plpgsql as $$
declare o sales.sales_order; r record; v_pts numeric; v_total numeric := 0; v_card bigint;
begin
  select * into o from sales.sales_order where id = p_order_id;
  for r in select ru.*, pr.id as pid from sales.loyalty_rule ru join sales.loyalty_program pr on pr.id = ru.program_id
            where pr.active and pr.type = 'loyalty' and pr.valid @> current_date and 'sales' = any(pr.channels)
              and (pr.company_id is null or pr.company_id = o.company_id) and o.gross_total >= ru.min_amount loop
    v_pts := case r.points_mode when 'per_money' then r.points * o.gross_total / o.currency_rate
                                when 'per_unit' then r.points * (select coalesce(sum(quantity), 0) from sales.sales_order_line where order_id = o.id and kind = 'product' and not is_reward)
                                else r.points end;
    select id into v_card from sales.loyalty_card where program_id = r.pid and party_id = core.account_holder(o.party_id) limit 1;
    if v_card is null then
      insert into sales.loyalty_card (program_id, party_id) values (r.pid, core.account_holder(o.party_id)) returning id into v_card;
    end if;
    update sales.loyalty_card set points = points + v_pts where id = v_card;
    insert into sales.loyalty_history (card_id, entity, entity_id, issued, description) values (v_card, 'sales.sales_order', o.id, v_pts, o.name);
    v_total := v_total + v_pts;
  end loop;
  return v_total;
end $$;
comment on function sales.grant_points(bigint) is 'Credit loyalty points earned by a confirmed order to the customer''s card (creating the card if needed).';

create view sales.order_analysis with (security_invoker = true) as
  select l.id, o.id as order_id, o.name, o.company_id, o.state, o.ordered_at, o.party_id, core.account_holder(o.party_id) as account_holder_id,
         o.owner_id, o.team_id, o.campaign_id, o.source, o.medium, o.warehouse_id, pa.country_id,
         l.variant_id, v.product_id, p.category_id, l.quantity, l.delivered_qty, l.invoiced_qty,
         round(l.net_amount / o.currency_rate, 2) as untaxed_company,
         round(l.gross_amount / o.currency_rate, 2) as total_company,
         round((l.net_amount - coalesce(l.unit_cost, 0) * l.quantity) / o.currency_rate, 2) as margin_company,
         round(sales.invoiceable_qty(l, p.invoicing_basis) * l.unit_price * (1 - l.discount / 100.0) / o.currency_rate, 2) as untaxed_to_invoice_company
    from sales.sales_order_line l
    join sales.sales_order o on o.id = l.order_id
    left join catalog.variant v on v.id = l.variant_id
    left join catalog.product p on p.id = v.product_id
    left join core.party pa on pa.id = o.party_id
   where l.kind = 'product';
comment on view sales.order_analysis is 'Sales order lines flattened for analysis, amounts in company currency with margin and amount still to invoice.';
