-- =====================================================================
-- SORlean · 11_pos — point of sale: registers, sessions, tickets,
-- payments, restaurant floors. Offline-first clients push whole sales
-- with pos.sale_sync (idempotent on the sale uuid).
-- =====================================================================

create table pos.payment_method (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  kind       text not null default 'bank' check (kind in ('cash','bank','pay_later','online')),
  journal_id bigint references accounting.journal,
  terminal   text,
  terminal_config jsonb not null default '{}',
  split_transactions boolean not null default false,
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table pos.payment_method is 'Way of paying at the register: cash, card terminal, customer account (pay_later), online. journal_id receives the money.';
comment on column pos.payment_method.company_id is 'Company whose registers offer this way of paying.';
comment on column pos.payment_method.name is 'Name shown on the till and on the receipt (Cash, Card, Customer account ...).';
comment on column pos.payment_method.kind is '''cash'' = money in the drawer, gives the change and is counted at closing; ''bank'' = card terminal or other bank-settled payment; ''pay_later'' = put on the customer''s account, so the ticket needs a customer; ''online'' = paid through an online payment provider.';
comment on column pos.payment_method.journal_id is 'Journal that receives the money: its default account takes the takings at session close and settles invoiced tickets. A cash journal needs profit and loss accounts for cash differences. Not needed for pay_later, which goes to the customer''s receivable account.';
comment on column pos.payment_method.terminal is 'Card terminal integration this method drives, when the till talks to one (its provider or model code); NULL = the cashier types the amount.';
comment on column pos.payment_method.terminal_config is 'Connection settings of that terminal (address, merchant id, keys), in the form the integration expects; {} = none.';
comment on column pos.payment_method.split_transactions is 'Whether each payment made with this method is settled as its own transaction with the terminal or provider, instead of one amount per ticket.';
comment on column pos.payment_method.sequence is 'Order of the methods on the till (lowest first); the first cash method in that order returns the change and books cash differences.';
comment on column pos.payment_method.active is 'An inactive method is no longer offered on the till; its past payments are kept.';

create table pos.category (
  like core._base including all,
  name      text not null,
  parent_id bigint references pos.category,
  sequence  int not null default 10,
  color     smallint not null default 0,
  available_hours numrange
);
comment on table pos.category is 'Product category shown on the POS screen (catalog.product.pos_category_ids).';
comment on column pos.category.name is 'Label of the chip on the till (Coffee, Pastries, Gifts ...).';
comment on column pos.category.parent_id is 'Category this one is filed under, for a hierarchy of chips; NULL = top level.';
comment on column pos.category.sequence is 'Order of the chips on the till (lowest first).';
comment on column pos.category.color is 'Colour of the chip and of its product tiles, as an index in the till''s palette; 0 = the default colour.';
comment on column pos.category.available_hours is 'Hours of the day during which the category is sold, as a range of hours (7 to 11.5 for a breakfast menu); NULL = all day.';

create table pos.register (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  warehouse_id bigint references inventory.warehouse,
  price_list_id bigint references catalog.price_list,
  sale_journal_id bigint references accounting.journal,
  payment_method_ids bigint[] not null default '{}',
  team_id    bigint references crm.team,
  default_party_id bigint references core.party,
  tax_regime_id bigint references accounting.tax_regime,
  is_restaurant boolean not null default false,
  self_order_mode text not null default 'none' check (self_order_mode in ('none','qr_menu','mobile','kiosk')),
  receipt_header text,
  receipt_footer text,
  settings   jsonb not null default '{}',
  active     boolean not null default true
);
comment on table pos.register is 'A register / shop: its warehouse, price list, payment methods and behaviour options (settings: tips, presets, printers, cash rounding, bills & coins ...).';
comment on column pos.register.is_restaurant is 'Tables, courses and kitchen tickets on the till. [label: Restaurant mode]';
comment on column pos.register.company_id is 'Company the register sells for; its sessions and tickets belong to it.';
comment on column pos.register.name is 'Name of the register or shop, shown in the overview and as the receipt heading when there is no receipt_header.';
comment on column pos.register.warehouse_id is 'Warehouse the goods leave when a ticket is paid (and return to on a refund); NULL = nothing moves in stock.';
comment on column pos.register.price_list_id is 'Price list the till prices with, which also gives the ticket currency; NULL = list prices in the company currency.';
comment on column pos.register.sale_journal_id is 'Sales journal of the session close entries and of invoiced tickets; NULL = the company''s default sales journal.';
comment on column pos.register.payment_method_ids is 'Payment methods offered on this till; the first cash one (by sequence) returns the change.';
comment on column pos.register.team_id is 'Sales team the register''s sales are reported under.';
comment on column pos.register.default_party_id is 'Customer to use for tickets on which the cashier names none (a walk-in customer party); NULL = such tickets stay anonymous.';
comment on column pos.register.tax_regime_id is 'Tax regime that picks the default taxes of the lines; NULL = the company''s default regime.';
comment on column pos.register.self_order_mode is 'How customers order by themselves: ''none'' = the cashier takes every order; ''qr_menu'' = a QR code shows the menu, the order is taken at the counter; ''mobile'' = customers order and pay from their phone; ''kiosk'' = a self-service screen takes the order.';
comment on column pos.register.receipt_header is 'Text printed at the top of the receipt (shop name, address, VAT number); NULL = the register''s name.';
comment on column pos.register.receipt_footer is 'Text printed at the bottom of the receipt (thanks, return policy); NULL = nothing.';
comment on column pos.register.settings is 'Behaviour options of the till: tips (true/false), cash_rounding (0.05), bills (the notes the till suggests for cash, default 5, 10, 20, 50, 100), print_receipt, presets, printers.';
comment on column pos.register.active is 'An inactive register cannot open a session; it is kept for its history.';

create table pos.session (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  register_id  bigint not null references pos.register,
  name       text,
  user_id    bigint not null default core.uid() references core.app_user,
  state      text not null default 'open' check (state in ('open','closing','closed')),
  opened_at  timestamptz not null default now(),
  closed_at  timestamptz,
  cash_opening numeric not null default 0,
  cash_closing_counted  numeric,
  cash_closing_expected numeric,
  opening_note text,
  closing_note text,
  journal_entry_id bigint references accounting.journal_entry
);
comment on table pos.session is 'A cashier shift on a register, from opening count to closing; closing posts one summarised journal entry.';
comment on column pos.session.state is '[action-only] open -> closed. Use pos.session_open / pos.session_close.';
comment on column pos.session.cash_opening is '[action-only] Cash counted in the drawer at opening (pos.session_open).';
comment on column pos.session.cash_closing_counted is '[action-only] Cash counted in the drawer at closing (pos.session_close).';
comment on column pos.session.cash_closing_expected is '[action-only] Cash the drawer should hold at closing: the opening count plus the cash payments (pos.session_close).';
comment on column pos.session.journal_entry_id is '[action-only] The entry that posted the session (pos.session_close).';
comment on column pos.session.company_id is 'Company of the register, set when the session is opened; copied to its tickets.';
comment on column pos.session.register_id is 'Register the shift is on; only one session per register can be open.';
comment on column pos.session.name is 'Session number (POS/ sequence), given when the session is opened.';
comment on column pos.session.user_id is 'Cashier who opened the session.';
comment on column pos.session.opened_at is 'When the session was opened.';
comment on column pos.session.closed_at is 'When the session was closed; NULL while it is open.';
comment on column pos.session.opening_note is 'Cashier''s remark at opening (who counted the float, anything unusual).';
comment on column pos.session.closing_note is 'Cashier''s remark at closing, e.g. the reason for a cash difference.';
create unique index session_one_open on pos.session (register_id) where state <> 'closed';

create table pos.floor (
  like core._base including all,
  register_id bigint not null references pos.register on delete cascade,
  name     text not null,
  sequence int not null default 10,
  background text
);
comment on table pos.floor is 'Restaurant room layout.';
comment on column pos.floor.register_id is 'Restaurant register the floor plan belongs to; deleted with it.';
comment on column pos.floor.name is 'Name of the room or area (Main room, Terrace).';
comment on column pos.floor.sequence is 'Order of the floors on the till (lowest first).';
comment on column pos.floor.background is 'Background drawn behind the tables on the plan: a colour or the address of an image; NULL = plain.';

create table pos.dining_table (
  like core._base including all,
  floor_id bigint not null references pos.floor on delete cascade,
  name     text not null,
  seats    int not null default 2,
  shape    text not null default 'square' check (shape in ('square','round')),
  layout   jsonb not null default '{}',
  active   boolean not null default true
);
comment on table pos.dining_table is 'Table of a restaurant floor (layout = position and size on the plan).';
comment on column pos.dining_table.floor_id is 'Floor the table stands on; deleted with it.';
comment on column pos.dining_table.name is 'Number or name of the table as the staff call it.';
comment on column pos.dining_table.seats is 'Number of covers the table seats; the usual number of guests of its tickets.';
comment on column pos.dining_table.shape is 'How the table is drawn on the plan: ''square'' or ''round''.';
comment on column pos.dining_table.layout is 'Position and size of the table on the floor plan, as {x, y, width, height} in plan units; {} = not placed yet.';
comment on column pos.dining_table.active is 'An inactive table is hidden from the plan but kept for the tickets it served.';

create table pos.sale (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  session_id bigint not null references pos.session,
  uuid       uuid not null unique default gen_random_uuid(),
  name       text,
  state      text not null default 'draft' check (state in ('draft','paid','done','cancelled')),
  ordered_at timestamptz not null default now(),
  party_id bigint references core.party,
  user_id    bigint default core.uid() references core.app_user,
  employee_id bigint references hr.employee,
  price_list_id bigint references catalog.price_list,
  tax_regime_id bigint references accounting.tax_regime,
  currency_id bigint not null references core.currency,
  net_total numeric not null default 0,
  tax_total     numeric not null default 0,
  gross_total   numeric not null default 0,
  paid_amount    numeric not null default 0,
  tip_amount     numeric not null default 0,
  to_invoice boolean not null default false,
  invoice_id bigint references accounting.journal_entry,
  table_id   bigint references pos.dining_table,
  guests     int,
  service    text not null default 'counter' check (service in ('counter','dine_in','takeaway','delivery')),
  source     text not null default 'pos' check (source in ('pos','mobile','kiosk','web')),
  refund_of_id bigint references pos.sale,
  tracking_number text,
  note       text,
  transfer_id bigint references inventory.transfer
);
comment on table pos.sale is 'A POS ticket. uuid is generated by the client so that syncing the same sale twice is harmless.';
comment on column pos.sale.state is '[action-only] draft -> paid (pos.sale_pay) -> done (session closed or invoiced), or cancelled.';
comment on column pos.sale.gross_total is 'Total including tax (server computed).';
comment on column pos.sale.paid_amount is 'Sum of payments (server computed).';
comment on column pos.sale.company_id is 'Company of the session''s register, set from the session when the ticket is created.';
comment on column pos.sale.session_id is 'Cashier session the ticket was rung up in; it must be open.';
comment on column pos.sale.uuid is 'Identifier made by the till, so that a ticket pushed twice (pos.sale_sync) is stored once.';
comment on column pos.sale.name is 'Ticket number, numbered per register (POS<register>/ sequence) when the ticket is created.';
comment on column pos.sale.ordered_at is 'When the order was taken; an offline till sends its own time when it syncs later.';
comment on column pos.sale.party_id is 'Customer, when known: needed to pay on account or to invoice the ticket; NULL = anonymous sale.';
comment on column pos.sale.user_id is 'Cashier who rang up the ticket.';
comment on column pos.sale.employee_id is 'Employee who served the ticket (the waiter), when that is not the signed-in cashier.';
comment on column pos.sale.price_list_id is 'Price list the lines are priced with; the register''s unless the till says otherwise.';
comment on column pos.sale.tax_regime_id is 'Tax regime that picks the lines'' default taxes; the register''s unless the till says otherwise.';
comment on column pos.sale.currency_id is 'Currency of the amounts: the price list''s, else the company''s.';
comment on column pos.sale.net_total is 'Sum of the lines before tax, in the ticket currency. Kept current by the database from the lines.';
comment on column pos.sale.tax_total is 'Total tax of the lines, in the ticket currency. Kept current by the database from the lines.';
comment on column pos.sale.tip_amount is 'Tip left by the customer, in the ticket currency; added to the total including tax and booked as tip income at session close.';
comment on column pos.sale.to_invoice is 'Whether paying the ticket also creates and settles a customer invoice (needs a customer); otherwise the ticket is part of the session''s summarised entry.';
comment on column pos.sale.invoice_id is 'Customer invoice (or credit note for a refund) created when a ticket to invoice was paid; set by the action.';
comment on column pos.sale.table_id is 'Restaurant table the ticket is served at.';
comment on column pos.sale.guests is 'Number of covers at the table.';
comment on column pos.sale.service is 'How the order is served: ''counter'' = handed over at the counter; ''dine_in'' = eaten at a table; ''takeaway'' = packed to go; ''delivery'' = delivered to the customer.';
comment on column pos.sale.source is 'Where the order was taken: ''pos'' = the cashier''s till; ''mobile'' = the customer''s phone; ''kiosk'' = a self-service screen; ''web'' = the website.';
comment on column pos.sale.refund_of_id is 'For a refund ticket: the paid ticket whose goods come back (pos.sale_refund).';
comment on column pos.sale.tracking_number is 'Short order number given to the customer to follow a takeaway or delivery order (called out or shown on a pick-up screen); NULL = none.';
comment on column pos.sale.note is 'Remark on the ticket (gift wrapping, allergy); the reason of a cancellation is appended to it.';
comment on column pos.sale.transfer_id is 'Stock transfer that moved the goods out when the ticket was paid, or back in for a refund; set by the action. NULL when nothing moved in stock.';
create index on pos.sale (session_id);
create index on pos.sale (party_id);

create table pos.sale_line (
  like core._base including all,
  sale_id   bigint not null references pos.sale on delete cascade,
  variant_id bigint not null references catalog.variant,
  name       text,
  quantity   numeric not null default 1,
  unit_price numeric,
  discount   numeric not null default 0 check (discount between 0 and 100),
  tax_ids    bigint[],
  net_amount numeric not null default 0,
  gross_amount    numeric not null default 0,
  note       text,
  lot_names  text[] not null default '{}',
  combo_parent_id bigint references pos.sale_line on delete cascade,
  refund_of_line_id bigint references pos.sale_line,
  course     smallint not null default 1,
  prep_state text not null default 'none' check (prep_state in ('none','to_prepare','preparing','ready','served','cancelled')),
  is_reward  boolean not null default false
);
comment on table pos.sale_line is 'Line of a POS ticket. unit_price and tax_ids default from the register''s price list and the product. prep_state drives kitchen/bar displays. A negative quantity only refunds a line of a paid ticket (refund_of_line_id, pos.sale_refund).';
comment on column pos.sale_line.is_reward is 'The line was added by a loyalty or promotion reward. [label: Reward line]';
comment on column pos.sale_line.net_amount is 'Amount before tax (server computed).';
comment on column pos.sale_line.gross_amount is 'Amount including tax (server computed).';
comment on column pos.sale_line.sale_id is 'Ticket the line is on; deleted with it.';
comment on column pos.sale_line.variant_id is 'Product variant sold.';
comment on column pos.sale_line.name is 'Description printed on the receipt; the product name unless given.';
comment on column pos.sale_line.quantity is 'Quantity sold, in the product''s unit; negative only on a refund line.';
comment on column pos.sale_line.unit_price is 'Unit price before tax and discount, in the ticket currency; filled in by a trigger from the ticket''s price list for the quantity when not given.';
comment on column pos.sale_line.discount is 'Discount on the line, as a percentage of the unit price (0-100).';
comment on column pos.sale_line.tax_ids is 'Taxes applied to the line; filled in by a trigger from the product and the ticket''s tax regime when not given.';
comment on column pos.sale_line.note is 'Instruction for the kitchen or the counter (no onions, gift wrap).';
comment on column pos.sale_line.lot_names is 'Lot or serial numbers of the goods sold; written on the stock movement when the ticket is paid.';
comment on column pos.sale_line.combo_parent_id is 'For a component of a combo (menu deal): the line of the combo product it is part of; deleted with it.';
comment on column pos.sale_line.refund_of_line_id is 'For a refund line: the line of the paid ticket it takes back; variant, price, discount and taxes are copied from it.';
comment on column pos.sale_line.course is 'Course of the meal the line belongs to (1 = first course, 2 = mains ...), so the kitchen fires dishes in order.';
comment on column pos.sale_line.prep_state is 'Progress in the kitchen or at the bar: ''none'' = not sent (no preparation, or ticket unpaid); ''to_prepare'' = sent when the ticket is paid on a restaurant register; ''preparing''; ''ready'' = to be served; ''served''; ''cancelled''.';
create index on pos.sale_line (sale_id);

create table pos.payment (
  like core._base including all,
  sale_id   bigint not null references pos.sale on delete cascade,
  payment_method_id bigint not null references pos.payment_method,
  amount     numeric not null,
  paid_at    timestamptz not null default now(),
  is_change  boolean not null default false,
  transaction_ref text,
  card_info  jsonb
);
comment on table pos.payment is 'A payment on a POS ticket (negative amount with is_change = cash returned). The payments of a paid ticket change only through actions.';
comment on column pos.payment.is_change is 'Cash handed back to the customer (a negative amount). [label: Change given]';
comment on column pos.payment.sale_id is 'Ticket the payment settles; deleted with it.';
comment on column pos.payment.payment_method_id is 'How the customer paid.';
comment on column pos.payment.amount is 'Amount paid, in the ticket currency; negative when money goes back to the customer (change, refund).';
comment on column pos.payment.paid_at is 'When the payment was taken.';
comment on column pos.payment.transaction_ref is 'Reference of the card or online transaction, from the terminal or the provider; shown on the ticket.';
comment on column pos.payment.card_info is 'What the terminal returned about the card (brand, last four digits, authorisation code), as the terminal gave it; NULL = not a card payment.';

-- =====================================================================
create function pos.refunded_qty(p_line_id bigint, p_except_line_id bigint default null) returns numeric language sql stable as $$
  select coalesce(sum(-l.quantity), 0) from pos.sale_line l join pos.sale s on s.id = l.sale_id
   where l.refund_of_line_id = p_line_id and s.state <> 'cancelled' and l.id is distinct from p_except_line_id
$$;
comment on function pos.refunded_qty(bigint, bigint) is 'Quantity of a ticket line already taken back by refund tickets that are not cancelled (leaving one refund line out).';

create function pos.line_before() returns trigger language plpgsql as $$
declare o pos.sale; v_tax jsonb; p record; r pos.sale_line;
begin
  select * into o from pos.sale where id = new.sale_id;
  if o.state <> 'draft' and not core.in_action() then perform core.fail('order_not_draft', 'a paid ticket cannot be changed', 'Refund it with pos.sale_refund.'); end if;
  -- a refund line takes back what the refunded line sold, at its price, and never more than is left of it
  if new.refund_of_line_id is not null then
    select * into r from pos.sale_line where id = new.refund_of_line_id for update;
    if not found or not exists (select 1 from pos.sale where id = r.sale_id and state in ('paid','done')) then
      perform core.fail('not_found', 'the refunded line is not on a paid ticket', null, 'refund_of_line_id');
    end if;
    new.variant_id := r.variant_id; new.unit_price := r.unit_price; new.discount := r.discount; new.tax_ids := r.tax_ids;
    if new.quantity > 0 or -new.quantity > r.quantity - pos.refunded_qty(r.id, new.id) then
      perform core.fail('refund_exceeds', format('%s: %s left to refund, %s asked', r.name, trim_scale(r.quantity - pos.refunded_qty(r.id, new.id)), trim_scale(-new.quantity)),
                        'Refund at most what was sold less what was already refunded.', 'quantity');
    end if;
  elsif new.quantity < 0 then
    -- goods come back against the ticket that sold them
    perform core.fail('quantity_negative', 'a negative quantity is a refund', 'Refund the paid ticket with pos.sale_refund.', 'quantity');
  end if;
  select pr.name, pr.unit_id into p from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
  new.name := coalesce(new.name, p.name);
  new.unit_price := coalesce(new.unit_price, catalog.price(new.variant_id, abs(new.quantity), o.price_list_id, o.ordered_at::date));
  new.tax_ids := coalesce(new.tax_ids, accounting.default_taxes(new.variant_id, 'sale', o.company_id, o.tax_regime_id));
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  return new;
end $$;
create trigger line_before before insert or update on pos.sale_line for each row execute function pos.line_before();

create function pos.refresh_sale(p_sale_id bigint) returns void language sql as $$
  update pos.sale o set
    net_total = coalesce((select sum(net_amount) from pos.sale_line where sale_id = o.id), 0),
    gross_total   = coalesce((select sum(gross_amount) from pos.sale_line where sale_id = o.id), 0) + o.tip_amount,
    tax_total     = coalesce((select sum(gross_amount - net_amount) from pos.sale_line where sale_id = o.id), 0),
    paid_amount    = coalesce((select sum(amount) from pos.payment where sale_id = o.id), 0)
  where o.id = p_sale_id
$$;

create function pos.line_after() returns trigger language plpgsql as $$
declare v_id bigint;
begin
  for v_id in select distinct sale_id from changed loop perform pos.refresh_sale(v_id); end loop;
  return null;
end $$;
create trigger line_after_ins after insert on pos.sale_line referencing new table as changed for each statement execute function pos.line_after();
create trigger line_after_upd after update on pos.sale_line referencing new table as changed for each statement execute function pos.line_after();
create trigger line_after_del after delete on pos.sale_line referencing old table as changed for each statement execute function pos.line_after();
create trigger payment_after_ins after insert on pos.payment referencing new table as changed for each statement execute function pos.line_after();
create trigger payment_after_upd after update on pos.payment referencing new table as changed for each statement execute function pos.line_after();
create trigger payment_after_del after delete on pos.payment referencing old table as changed for each statement execute function pos.line_after();

-- the money of a paid ticket is settled: its payments (and what the session close sums from them) change only through actions
create function pos.payment_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and exists (select 1 from pos.sale where id in (old.sale_id, new.sale_id) and state <> 'draft') then
    perform core.fail('sale_paid', 'the payments of a paid ticket cannot be changed', 'Refund the ticket with pos.sale_refund.');
  end if;
  return coalesce(new, old);
end $$;
create trigger payment_guard before insert or update or delete on pos.payment for each row execute function pos.payment_guard();

create function pos.sale_guard() returns trigger language plpgsql as $$
begin
  if old.state <> 'draft' and not core.in_action()
     and (new.session_id, new.company_id, new.party_id, new.currency_id, new.price_list_id, new.tax_regime_id, new.net_total, new.tax_total, new.gross_total,
          new.paid_amount, new.tip_amount, new.to_invoice, new.invoice_id, new.refund_of_id, new.transfer_id)
         is distinct from (old.session_id, old.company_id, old.party_id, old.currency_id, old.price_list_id, old.tax_regime_id, old.net_total, old.tax_total, old.gross_total,
          old.paid_amount, old.tip_amount, old.to_invoice, old.invoice_id, old.refund_of_id, old.transfer_id) then
    perform core.fail('order_not_draft', 'a paid ticket cannot be changed', 'Refund it with pos.sale_refund.');
  end if;
  return new;
end $$;
create trigger sale_guard before update on pos.sale for each row execute function pos.sale_guard();

create function pos.sale_before() returns trigger language plpgsql as $$
declare s pos.session; c pos.register;
begin
  select * into s from pos.session where id = new.session_id;
  if s.state <> 'open' then perform core.fail('session_closed', 'the POS session is not open'); end if;
  select * into c from pos.register where id = s.register_id;
  new.company_id := s.company_id;
  new.price_list_id := coalesce(new.price_list_id, c.price_list_id);
  new.tax_regime_id := coalesce(new.tax_regime_id, c.tax_regime_id);
  new.currency_id := coalesce(new.currency_id, (select currency_id from catalog.price_list where id = new.price_list_id), (select currency_id from core.company where id = s.company_id));
  new.name := coalesce(new.name, core.next_number('pos.order.' || c.id, s.company_id, current_date, 'POS' || c.id || '/'));
  return new;
end $$;
create trigger sale_before before insert on pos.sale for each row execute function pos.sale_before();

create function pos.session_open(p_register_id bigint, p_cash_opening numeric default 0, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_id bigint; c pos.register;
begin
  perform core.require('pos', 'write');
  perform core.require_row('pos.register', p_register_id, 'read');
  select * into c from pos.register where id = p_register_id and active;
  if not found then perform core.fail('not_found', 'register not found'); end if;
  select id into v_id from pos.session where register_id = p_register_id and state <> 'closed';
  if v_id is not null then return v_id; end if;
  insert into pos.session (company_id, register_id, cash_opening, opening_note, name)
  values (c.company_id, c.id, p_cash_opening, p_note, core.next_number('pos.session', c.company_id, current_date, 'POS/'))
  returning id into v_id;
  return v_id;
end $$;
comment on function pos.session_open(bigint, numeric, text) is '@action Open a session on a register with the counted opening cash (returns the already-open session if there is one). Returns the session id.';

create function pos.sale_pay(p_sale_id bigint, p_payments jsonb) returns text language plpgsql set app.action = 'on' as $$
declare o pos.sale; c pos.register; s pos.session; v_paid numeric; l record; v_wh inventory.warehouse; v_transfer bigint; v_movement bigint;
        v_cust bigint; v_cash bigint; pm record; v_inv bigint; v_lot text; v_out bigint;
begin
  perform core.require_row('pos.sale', p_sale_id, 'write');
  select * into o from pos.sale where id = p_sale_id for update;
  if not found then perform core.fail('not_found', 'ticket not found'); end if;
  if o.state <> 'draft' then return o.state; end if;
  select * into s from pos.session where id = o.session_id;
  select * into c from pos.register where id = s.register_id;
  if not exists (select 1 from pos.sale_line where sale_id = o.id) then perform core.fail('sale_empty', 'the ticket has no line'); end if;
  insert into pos.payment (sale_id, payment_method_id, amount, transaction_ref, card_info)
  select o.id, (x ->> 'payment_method_id')::bigint, (x ->> 'amount')::numeric, x ->> 'transaction_ref', x -> 'card_info'
    from jsonb_array_elements(coalesce(p_payments, '[]')) x;
  perform pos.refresh_sale(o.id);
  select * into o from pos.sale where id = p_sale_id;
  if exists (select 1 from pos.payment p join pos.payment_method m on m.id = p.payment_method_id where p.sale_id = o.id and m.kind = 'pay_later') and o.party_id is null then
    perform core.fail('party_required', 'a customer is required to pay on account');
  end if;
  if o.paid_amount < o.gross_total then
    perform core.fail('payment_insufficient', format('paid %s of %s', o.paid_amount, o.gross_total), 'Add payments covering the total.');
  end if;
  -- change is given back in cash
  if o.paid_amount > o.gross_total then
    select m.id into v_cash from pos.payment_method m where m.id = any(c.payment_method_ids) and m.kind = 'cash' order by m.sequence limit 1;
    if v_cash is null then perform core.fail('no_cash_method', 'overpayment needs a cash payment method to return change'); end if;
    insert into pos.payment (sale_id, payment_method_id, amount, is_change) values (o.id, v_cash, o.gross_total - o.paid_amount, true);
  end if;
  -- stock leaves immediately
  select * into v_wh from inventory.warehouse where id = c.warehouse_id;
  if v_wh.id is not null and exists (select 1 from pos.sale_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
                                      where pl.sale_id = o.id and p.kind = 'goods') then
    v_cust := inventory.virtual_location('customer', o.company_id);
    select id into v_out from inventory.transfer_type where warehouse_id = v_wh.id and code = 'outgoing' limit 1;
    insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, group_key, state)
    values (o.company_id, v_out, o.party_id, v_wh.stock_location_id, v_cust, o.name, 'pos.sale:' || o.id, 'draft') returning id into v_transfer;
    for l in select pl.*, p.unit_id, p.tracking from pos.sale_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
              where pl.sale_id = o.id and p.kind = 'goods' and pl.quantity <> 0 loop
      insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, origin, group_key, party_id)
      values (o.company_id, v_transfer, l.variant_id, l.unit_id, abs(l.quantity), 'confirmed',
              case when l.quantity > 0 then v_wh.stock_location_id else v_cust end, case when l.quantity > 0 then v_cust else v_wh.stock_location_id end,
              o.name, 'pos.sale:' || o.id, o.party_id) returning id into v_movement;
      if cardinality(l.lot_names) > 0 then
        foreach v_lot in array l.lot_names loop
          insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_name, source_location_id, dest_location_id)
          select v_movement, o.company_id, l.variant_id, case when l.tracking = 'serial' then 1 else abs(l.quantity) / cardinality(l.lot_names) end, v_lot, source_location_id, dest_location_id
            from inventory.movement where id = v_movement;
        end loop;
      end if;
      perform inventory.movement_done(v_movement);
    end loop;
    update inventory.transfer set state = 'done', done_at = now(),
           name = core.next_number('inventory.' || v_wh.code || '/POS/', o.company_id, current_date, v_wh.code || '/POS/') where id = v_transfer;
  end if;
  update pos.sale set state = 'paid', transfer_id = v_transfer where id = o.id;
  update pos.sale_line set prep_state = 'to_prepare' where sale_id = o.id and prep_state = 'none' and c.is_restaurant;
  -- invoiced tickets get a real invoice, paid through the payment methods' journals
  if o.to_invoice then
    if o.party_id is null then perform core.fail('party_required', 'a customer is required to invoice a ticket'); end if;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, invoiced_on, origin, tax_regime_id)
    values (o.company_id, coalesce(c.sale_journal_id, accounting.setting_id(o.company_id, 'sale_journal_id')),
            case when o.gross_total < 0 then 'customer_credit_note' else 'customer_invoice' end, o.party_id, o.currency_id, current_date, o.name, o.tax_regime_id)
    returning id into v_inv;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, discount, tax_ids)
    select v_inv, 'product', name, variant_id, abs(quantity), unit_price, discount, tax_ids from pos.sale_line where sale_id = o.id order by id;
    perform core.trust_begin(); perform accounting.journal_entry_post(v_inv); perform core.trust_end();
    for pm in select m.journal_id, sum(p.amount) as amount from pos.payment p join pos.payment_method m on m.id = p.payment_method_id
               where p.sale_id = o.id and m.kind <> 'pay_later' group by m.journal_id having sum(p.amount) <> 0 loop
      perform core.trust_begin(); perform accounting.register_payment(array[v_inv], pm.journal_id, abs(pm.amount), current_date, o.name); perform core.trust_end();
    end loop;
    update pos.sale set invoice_id = v_inv, state = 'done' where id = o.id;
  end if;
  perform core.emit('pos.sale.paid', 'pos.sale', o.id, jsonb_build_object('gross_total', o.gross_total, 'party_id', o.party_id), o.company_id);
  return case when o.to_invoice then 'done' else 'paid' end;
end $$;
comment on function pos.sale_pay(bigint, jsonb) is '@action Pay a POS ticket. p_payments = [{payment_method_id, amount, transaction_ref?}]. Checks the total is covered, returns change in cash, moves the goods out of stock at once and, if to_invoice, creates and settles the customer invoice. Idempotent: an already-paid ticket returns its state. [when state in (draft)]';

create function pos.sale_sync(p_session_id bigint, p_order jsonb) returns bigint language plpgsql set app.action = 'on' as $$
declare v_id bigint;
begin
  perform core.require_row('pos.session', p_session_id, 'write');
  select id into v_id from pos.sale where uuid = (p_order ->> 'uuid')::uuid;
  if v_id is not null then return v_id; end if;
  insert into pos.sale (session_id, uuid, party_id, employee_id, table_id, guests, service, source, note, to_invoice, tip_amount, ordered_at)
  values (p_session_id, coalesce((p_order ->> 'uuid')::uuid, gen_random_uuid()), (p_order ->> 'party_id')::bigint, (p_order ->> 'employee_id')::bigint,
          (p_order ->> 'table_id')::bigint, (p_order ->> 'guests')::int, coalesce(p_order ->> 'service', 'counter'), coalesce(p_order ->> 'source', 'pos'),
          p_order ->> 'note', coalesce((p_order ->> 'to_invoice')::boolean, false), coalesce((p_order ->> 'tip_amount')::numeric, 0),
          coalesce((p_order ->> 'ordered_at')::timestamptz, now()))
  returning id into v_id;
  insert into pos.sale_line (sale_id, variant_id, quantity, unit_price, discount, note, lot_names, course)
  select v_id, (x ->> 'variant_id')::bigint, coalesce((x ->> 'quantity')::numeric, 1), (x ->> 'unit_price')::numeric, coalesce((x ->> 'discount')::numeric, 0),
         x ->> 'note', coalesce((select array_agg(v) from jsonb_array_elements_text(x -> 'lot_names') v), '{}'), coalesce((x ->> 'course')::smallint, 1)
    from jsonb_array_elements(p_order -> 'lines') x;
  if p_order ? 'payments' then perform core.trust_begin(); perform pos.sale_pay(v_id, p_order -> 'payments'); perform core.trust_end(); end if;
  return v_id;
end $$;
comment on function pos.sale_sync(bigint, jsonb) is '@action Push a complete ticket from an (offline) POS client in one call: {uuid, party_id?, table_id?, service?, to_invoice?, lines:[{variant_id, quantity, unit_price?, discount?, note?, lot_names?}], payments?:[{payment_method_id, amount}]}. Idempotent on uuid. Returns the ticket id.';

create function pos.sale_refund(p_sale_id bigint, p_quantities jsonb default null) returns bigint language plpgsql set app.action = 'on' as $$
declare o pos.sale; v_new bigint; v_session bigint; l record; v_qty numeric;
begin
  perform core.require_row('pos.sale', p_sale_id, 'write');
  select * into o from pos.sale where id = p_sale_id for update;
  if o.state not in ('paid','done') then perform core.fail('order_not_paid', 'only paid tickets can be refunded'); end if;
  select id into v_session from pos.session where register_id = (select register_id from pos.session where id = o.session_id) and state = 'open';
  if v_session is null then perform core.fail('session_closed', 'open a session on this register first'); end if;
  -- each line gives back at most what it sold less what earlier refunds (not cancelled) took back
  for l in select sl.*, sl.quantity - pos.refunded_qty(sl.id) as refundable from pos.sale_line sl where sl.sale_id = o.id and sl.quantity > 0 order by sl.id loop
    v_qty := coalesce((p_quantities ->> l.id::text)::numeric, case when p_quantities is null then l.refundable else 0 end);
    continue when v_qty <= 0;
    if v_qty > l.refundable then
      perform core.fail('refund_exceeds', format('%s: %s left to refund, %s asked', l.name, trim_scale(l.refundable), trim_scale(v_qty)),
                        'Refund at most what was sold less what was already refunded.', 'quantities');
    end if;
    if v_new is null then
      insert into pos.sale (session_id, party_id, refund_of_id, to_invoice, price_list_id, tax_regime_id)
      values (v_session, o.party_id, o.id, o.to_invoice, o.price_list_id, o.tax_regime_id) returning id into v_new;
    end if;
    insert into pos.sale_line (sale_id, variant_id, name, quantity, unit_price, discount, tax_ids, refund_of_line_id)
    values (v_new, l.variant_id, l.name, -v_qty, l.unit_price, l.discount, l.tax_ids, l.id);
  end loop;
  if v_new is null then perform core.fail('nothing_to_refund', 'nothing is left to refund on this ticket', 'Its lines were already refunded.'); end if;
  return v_new;
end $$;
comment on function pos.sale_refund(bigint, jsonb) is '@action Create a draft refund ticket for a paid ticket (what is left to refund of all lines, or p_quantities = {"<line_id>": qty}); a line is never refunded beyond what it sold. Pay it with pos.sale_pay using negative amounts to return the money and restock the goods. Returns the refund ticket id. [when state in (paid, done)]';

create function pos.sale_cancel(p_sale_id bigint, p_reason text default null) returns text language plpgsql set app.action = 'on' as $$
declare o pos.sale;
begin
  perform core.require_row('pos.sale', p_sale_id, 'write');
  select * into o from pos.sale where id = p_sale_id for update;
  if o.state = 'cancelled' then return o.state; end if;
  if o.state <> 'draft' then perform core.fail('order_not_draft', 'only an unpaid ticket can be cancelled', 'Refund a paid ticket with pos.sale_refund.'); end if;
  update pos.sale set state = 'cancelled', note = nullif(concat_ws(' — ', note, p_reason), '') where id = o.id;
  perform core.emit('pos.sale.cancelled', 'pos.sale', o.id, jsonb_build_object('gross_total', o.gross_total), o.company_id);
  return 'cancelled';
end $$;
comment on function pos.sale_cancel(bigint, text) is '@action Cancel an unpaid (draft) ticket, e.g. a parked ticket the customer left; nothing was paid or taken from stock. Idempotent. [when state in (draft)]';

-- the till's assortment is the shop's business: a cashier puts products on the till without editing the catalogue
create function pos.product_set_till(p_product_ids bigint[], p_available boolean default null, p_category_ids bigint[] default null) returns int
language plpgsql set app.action = 'on' as $$
declare v_n int;
begin
  perform core.require('pos', 'write');
  if p_available is null and p_category_ids is null then
    perform core.fail('nothing_to_change', 'say whether the products are on the till, or which POS categories they have', null, 'available');
  end if;
  if p_category_ids is not null and exists (select 1 from unnest(p_category_ids) c where not exists (select 1 from pos.category pc where pc.id = c)) then
    perform core.fail('not_found', 'unknown POS category', 'Categories are pos.category rows.', 'category_ids');
  end if;
  update catalog.product p set is_pos_available = coalesce(p_available, p.is_pos_available),
                               pos_category_ids = coalesce((select array_agg(distinct c order by c) from unnest(p_category_ids) c), case when p_category_ids is not null then '{}'::bigint[] end, p.pos_category_ids)
   where p.id = any(p_product_ids) and p.deleted_at is null and (p.company_id is null or p.company_id = any(core.company_ids()));
  get diagnostics v_n = row_count;
  return v_n;
end $$;
comment on function pos.product_set_till(bigint[], boolean, bigint[]) is '@action Put products on the till or take them off (p_available), and/or set their POS categories (p_category_ids replaces them; an empty array clears them). For cashiers: needs point-of-sale write access, not catalogue editing. Products of the user''s companies (and shared ones) only. Returns how many products changed.';

-- what a till needs before anything is sold: the register's products with their prices, taxes included
create function pos.till_catalog(p_register_id bigint) returns jsonb language sql stable as $$
  with c as (select r.*, coalesce((select currency_id from catalog.price_list where id = r.price_list_id), (select currency_id from core.company where id = r.company_id)) as ccy
               from pos.register r where r.id = p_register_id),
  items as (
    select v.id as variant_id, p.id as product_id, p.name, p.kind, v.barcode, v.sku, p.pos_category_ids, cat.name as category,
           (select string_agg(av.name, ', ' order by av.id) from catalog.variant_attribute_value vav join catalog.attribute_value av on av.id = vav.attribute_value_id where vav.variant_id = v.id) as label,
           catalog.price(v.id, 1, c.price_list_id, current_date) as unit_price, accounting.default_taxes(v.id, 'sale', c.company_id, c.tax_regime_id) as tax_ids, c.ccy, p.sequence
      from c join catalog.product p on p.is_pos_available and p.active and p.can_sell and p.deleted_at is null and (p.company_id is null or p.company_id = c.company_id)
      join catalog.variant v on v.product_id = p.id and v.active
      left join catalog.category cat on cat.id = p.category_id)
  select jsonb_build_object(
    'currency', (select code from core.currency where id = (select ccy from c)),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', pc.id, 'name', pc.name, 'color', pc.color) order by pc.sequence, pc.name) from pos.category pc
                              where exists (select 1 from items i where pc.id = any(i.pos_category_ids))), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('variant_id', i.variant_id, 'product_id', i.product_id, 'name', i.name, 'label', i.label, 'kind', i.kind,
                                                           'barcode', i.barcode, 'sku', i.sku, 'categories', to_jsonb(i.pos_category_ids), 'category', i.category, 'unit_price', i.unit_price,
                                                           'price', (accounting.compute_taxes(i.tax_ids, i.unit_price, 1, i.ccy) ->> 'total_included')::numeric)
                                        order by i.sequence, i.name, i.label nulls first) from items i), '[]'))
$$;
comment on function pos.till_catalog(bigint) is '@action What a register sells, for a till screen: the products available in POS with their variants, screen categories, barcode, the register''s price and the price taxes included, and the currency. Read-only.';

-- the ticket a till is building, priced exactly as pos.sale_line will price it, without writing anything
create function pos.price_preview(p_register_id bigint, p_lines jsonb) returns jsonb language sql stable as $$
  with c as (select r.*, coalesce((select currency_id from catalog.price_list where id = r.price_list_id), (select currency_id from core.company where id = r.company_id)) as ccy
               from pos.register r where r.id = p_register_id),
  l as (select (x ->> 'variant_id')::bigint as variant_id, coalesce((x ->> 'quantity')::numeric, 1) as quantity, coalesce((x ->> 'discount')::numeric, 0) as discount,
               (x ->> 'unit_price')::numeric as given, ord
          from jsonb_array_elements(coalesce(p_lines, '[]')) with ordinality t(x, ord)),
  priced as (select l.*, coalesce(l.given, catalog.price(l.variant_id, abs(l.quantity), c.price_list_id, current_date)) as unit_price,
                    accounting.default_taxes(l.variant_id, 'sale', c.company_id, c.tax_regime_id) as tax_ids, c.ccy
               from l cross join c),
  t as (select p.*, accounting.compute_taxes(p.tax_ids, p.unit_price * (1 - p.discount / 100.0), p.quantity, p.ccy) as tx from priced p)
  select jsonb_build_object(
    'lines', coalesce(jsonb_agg(jsonb_build_object('variant_id', variant_id, 'quantity', quantity, 'discount', discount, 'unit_price', unit_price,
                                                   'net', (tx ->> 'total_excluded')::numeric, 'gross', (tx ->> 'total_included')::numeric) order by ord), '[]'),
    'net', coalesce(sum((tx ->> 'total_excluded')::numeric), 0),
    'tax', coalesce(sum((tx ->> 'total_included')::numeric - (tx ->> 'total_excluded')::numeric), 0),
    'gross', coalesce(sum((tx ->> 'total_included')::numeric), 0))
  from t
$$;
comment on function pos.price_preview(bigint, jsonb) is '@action Price a ticket being built on a register before it exists: p_lines = [{variant_id, quantity, discount?, unit_price?}]. Returns each line''s unit price, amount before and after tax, and the totals, computed as pos.sale_line will compute them. Read-only.';

create function pos.session_close(p_session_id bigint, p_cash_counted numeric default null, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare s pos.session; c pos.register; v_entry bigint; v_expected numeric; v_diff numeric; r record; v_ccy bigint; v_journal bigint; v_recv bigint; v_cash_journal accounting.journal; v_total numeric := 0;
begin
  perform core.require_row('pos.session', p_session_id, 'write');
  select * into s from pos.session where id = p_session_id for update;
  if s.state = 'closed' then return s.journal_entry_id; end if;
  select * into c from pos.register where id = s.register_id;
  if exists (select 1 from pos.sale where session_id = s.id and state = 'draft') then
    perform core.fail('session_draft_orders', 'there are unpaid tickets in this session', 'Pay or cancel them first.');
  end if;
  select currency_id into v_ccy from core.company where id = s.company_id;
  v_journal := coalesce(c.sale_journal_id, accounting.setting_id(s.company_id, 'sale_journal_id'));
  v_recv := accounting.setting_id(s.company_id, 'receivable_account_id');
  select s.cash_opening + coalesce(sum(p.amount), 0) into v_expected
    from pos.payment p join pos.sale o on o.id = p.sale_id join pos.payment_method m on m.id = p.payment_method_id
   where o.session_id = s.id and m.kind = 'cash';
  if exists (select 1 from pos.sale where session_id = s.id and state = 'paid') then
    insert into accounting.journal_entry (company_id, journal_id, type, currency_id, ref) values (s.company_id, v_journal, 'entry', v_ccy, s.name) returning id into v_entry;
    -- revenue per income account
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
    select v_entry, s.company_id, x.account_id, 'Sales ' || s.name, greatest(-x.amount, 0), greatest(x.amount, 0)
      from (select coalesce(accounting.product_account(l.variant_id, s.company_id, 'income'), (select default_account_id from accounting.journal where id = v_journal)) as account_id,
                   sum(l.net_amount) as amount
              from pos.sale_line l join pos.sale o on o.id = l.sale_id where o.session_id = s.id and o.state = 'paid' group by 1) x
     where x.amount <> 0;
    -- taxes per tax
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, tax_id, tax_tags, debit, credit)
    select v_entry, s.company_id, coalesce(d.account_id, (select default_account_id from accounting.journal where id = v_journal)), t.name, t.id, coalesce(d.tags, '{}'),
           greatest(-x.amount, 0), greatest(x.amount, 0)
      from (select (e ->> 'tax_id')::bigint as tax_id, sum((e ->> 'amount')::numeric) as amount
              from pos.sale_line l join pos.sale o on o.id = l.sale_id,
                   jsonb_array_elements(accounting.compute_taxes(l.tax_ids, l.unit_price * (1 - l.discount / 100.0), l.quantity, o.currency_id) -> 'taxes') e
             where o.session_id = s.id and o.state = 'paid' group by 1) x
      join accounting.tax t on t.id = x.tax_id
      left join accounting.tax_distribution d on d.tax_id = t.id and d.document_type = 'invoice'
     where x.amount <> 0;
    -- tips
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, credit)
    select v_entry, s.company_id, (select default_account_id from accounting.journal where id = v_journal), 'Tips ' || s.name, sum(tip_amount)
      from pos.sale where session_id = s.id and state = 'paid' having sum(tip_amount) > 0;
    -- money received per payment method (customer account for pay-later)
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit)
    select v_entry, s.company_id, case when m.kind = 'pay_later' then v_recv else j.default_account_id end,
           case when m.kind = 'pay_later' then o.party_id end, m.name || ' ' || s.name, greatest(sum(p.amount), 0), greatest(-sum(p.amount), 0)
      from pos.payment p join pos.sale o on o.id = p.sale_id join pos.payment_method m on m.id = p.payment_method_id
      left join accounting.journal j on j.id = m.journal_id
     where o.session_id = s.id and o.state = 'paid'
     group by m.id, m.kind, m.name, j.default_account_id, case when m.kind = 'pay_later' then o.party_id end
    having sum(p.amount) <> 0;
    if exists (select 1 from accounting.journal_line where journal_entry_id = v_entry and account_id is null) then
      perform core.fail('missing_account', 'a POS payment method has no journal with a default account');
    end if;
  end if;
  -- cash difference between the count and the expected drawer
  v_diff := coalesce(p_cash_counted, v_expected) - v_expected;
  if v_diff <> 0 then
    select j.* into v_cash_journal from pos.payment_method m join accounting.journal j on j.id = m.journal_id
     where m.id = any(c.payment_method_ids) and m.kind = 'cash' order by m.sequence limit 1;
    if v_cash_journal.id is null or coalesce(case when v_diff > 0 then v_cash_journal.profit_account_id else v_cash_journal.loss_account_id end, v_cash_journal.suspense_account_id) is null then
      perform core.fail('cash_difference_account', format('cash differs by %s but the cash journal has no profit/loss account', v_diff));
    end if;
    if v_entry is null then
      insert into accounting.journal_entry (company_id, journal_id, type, currency_id, ref) values (s.company_id, v_journal, 'entry', v_ccy, s.name) returning id into v_entry;
    end if;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
    values (v_entry, s.company_id, v_cash_journal.default_account_id, 'Cash difference ' || s.name, greatest(v_diff, 0), greatest(-v_diff, 0)),
           (v_entry, s.company_id, coalesce(case when v_diff > 0 then v_cash_journal.profit_account_id else v_cash_journal.loss_account_id end, v_cash_journal.suspense_account_id),
            'Cash difference ' || s.name, greatest(-v_diff, 0), greatest(v_diff, 0));
  end if;
  if v_entry is not null then perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end(); end if;
  update pos.sale set state = 'done' where session_id = s.id and state = 'paid';
  update pos.session set state = 'closed', closed_at = now(), cash_closing_counted = coalesce(p_cash_counted, v_expected), cash_closing_expected = v_expected,
         closing_note = p_note, journal_entry_id = v_entry where id = s.id;
  perform core.emit('pos.session.closed', 'pos.session', s.id, jsonb_build_object('cash_difference', v_diff), s.company_id);
  return v_entry;
end $$;
comment on function pos.session_close(bigint, numeric, text) is '@action Close a POS session: posts one journal entry summarising the non-invoiced tickets (revenue by account, taxes, tips, money per payment method, pay-later on customer accounts) plus any cash difference versus p_cash_counted. Returns the journal entry id.';

create view pos.sale_analysis with (security_invoker = true) as
  select l.id, o.id as sale_id, o.company_id, o.session_id, s.register_id, o.ordered_at, o.state, o.party_id, o.user_id, o.service, o.source,
         l.variant_id, v.product_id, p.category_id, l.quantity, l.net_amount, l.gross_amount, l.discount,
         l.net_amount - l.quantity * v.cost as margin
    from pos.sale_line l join pos.sale o on o.id = l.sale_id join pos.session s on s.id = o.session_id
    join catalog.variant v on v.id = l.variant_id join catalog.product p on p.id = v.product_id;
comment on view pos.sale_analysis is 'POS ticket lines flattened for sales analysis.';
