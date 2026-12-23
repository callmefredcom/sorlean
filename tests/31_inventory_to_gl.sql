\set ON_ERROR_STOP 1
-- Acceptance test: Inventory to GL (client/public/docs/acceptance-inventory-to-gl.md). A purchase received in two parts
-- across a closed period, billed at another price, with freight allocated as a landed cost, consumed by a two-level bill
-- of materials: the stock accounts must equal the stock valuation after every step, goods received not invoiced must
-- clear, closed periods must not move, and every entry must be explained.
-- Policy: perpetual valuation at average cost; receipts credit goods received not invoiced at the order price; a bill's
-- difference with the order price, and a landed cost, raise the value of what is still on hand (the share of what already
-- left goes to price difference / stock variation); late costs are dated on their own document, never in a locked period.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
\set be `cat packs/be.json`
create temp table igpack (body jsonb);
insert into igpack values (:'be');
create temp table ig (key text primary key, id bigint);
create temp table ig_march (lines text, stock numeric);

-- posted balance of an account (by code) of the company, up to a date
create or replace function pg_temp.bal(p_co bigint, p_code text, p_to date default null) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
    join accounting.account a on a.id = l.account_id where a.company_id = p_co and a.code = p_code and (p_to is null or l.date <= p_to)
$$;
-- invariant a: the stock account equals on-hand quantity times unit value, and the valuation subledger, to the cent
create or replace function pg_temp.stock_ok(p_co bigint, p_msg text) returns void language plpgsql as $$
begin
  perform pg_temp.eq(pg_temp.bal(p_co, '300000'),
                     (select round(coalesce(sum(q.quantity * v.cost), 0), 2) from inventory.stock_level q join inventory.location lo on lo.id = q.location_id and lo.kind = 'internal'
                        join catalog.variant v on v.id = q.variant_id where q.company_id = p_co),
                     'a. stock account = on hand x unit value ' || p_msg);
  perform pg_temp.eq((select count(*) from accounting.stock_valuation_check(p_co) where difference <> 0), 0::bigint, 'a. stock account = valuation subledger ' || p_msg);
end $$;
-- the journal lines of the company dated up to the end of March, as text
create or replace function pg_temp.march_lines(p_co bigint) returns text language sql as $$
  select coalesce(string_agg(format('%s|%s|%s|%s|%s', l.journal_entry_id, l.date, l.account_id, l.debit, l.credit), ';' order by l.id), '')
    from accounting.journal_line l where l.company_id = p_co and l.date <= '2026-03-31'
$$;

-- fixtures: a Belgian company with perpetual valuation, its accounts, a supplier, R (bought), S (from 3 R) and F (from 1 S + 2 R)
do $$
declare co bigint; cat bigint; sup bigint; car bigint; v_unit bigint; r bigint; s bigint; f bigint; wh bigint; b bigint;
begin
  co := core.company_open('Inventory to GL NV', 'BE');
  perform accounting.load_pack(co, (select body from igpack));
  perform set_config('app.company_ids', co::text, false);
  perform pg_temp.eq((select string_agg(a.code || ' ' || a.type || ' ' || a.is_reconcilable, ', ' order by x.o)
                        from unnest(array['stock_valuation_account_id','stock_variation_account_id','stock_input_account_id','price_difference_account_id']) with ordinality x(k, o)
                        join core.company c on c.id = co join accounting.account a on a.id = (c.settings ->> x.k)::bigint),
                     '340000 current_asset false, 609400 cost_of_sales false, 444900 current_liability false, 604000 cost_of_sales false',
                     'the Belgian pack sets the stock accounts, with goods received not invoiced on its own, non-reconcilable account');
  insert into accounting.account (company_id, code, name, type) values
    (co, '608900', 'Purchase price differences', 'cost_of_sales'),
    (co, '499100', 'Freight to allocate', 'current_liability');
  insert into catalog.category (name, costing_method, valuation) values ('Inventory to GL', 'average', 'perpetual') returning id into cat;
  insert into accounting.category_account (category_id, company_id, stock_valuation_account_id, stock_variation_account_id, stock_input_account_id, price_difference_account_id)
  select cat, co, (select id from accounting.account where company_id = co and code = '300000'), (select id from accounting.account where company_id = co and code = '609000'),
         (select id from accounting.account where company_id = co and code = '444900'), (select id from accounting.account where company_id = co and code = '608900');
  insert into core.party (name, is_supplier, country_id) values ('Raw Materials BV', true, (select country_id from core.company where id = co)) returning id into sup;
  insert into core.party (name, is_supplier, country_id) values ('Freight Lines NV', true, (select country_id from core.company where id = co)) returning id into car;
  select id into v_unit from core.unit where name = 'Unit';
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('R raw material', 'goods', true, cat, v_unit) returning id into r;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('S sub-assembly', 'goods', true, cat, v_unit) returning id into s;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('F finished product', 'goods', true, cat, v_unit) returning id into f;
  insert into mfg.bom (company_id, product_id, quantity, unit_id) values (co, s, 1, v_unit) returning id into b;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id) select b, id, 3, v_unit from catalog.variant where product_id = r;
  insert into mfg.bom (company_id, product_id, quantity, unit_id) values (co, f, 1, v_unit) returning id into b;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id)
  select b, (select id from catalog.variant where product_id = s), 1, v_unit union all select b, (select id from catalog.variant where product_id = r), 2, v_unit;
  insert into inventory.warehouse (company_id, name, code) values (co, 'Inventory to GL', 'IG') returning id into wh;
  insert into ig values ('co', co), ('sup', sup), ('car', car), ('wh', wh),
    ('r', (select id from catalog.variant where product_id = r)), ('s', (select id from catalog.variant where product_id = s)), ('f', (select id from catalog.variant where product_id = f));
end $$;

-- 1 March: purchase order for 100 R at 10.00. 20 March: 60 received, 40 on backorder. 31 March: books locked.
do $$
declare co bigint := (select id from ig where key = 'co'); r bigint := (select id from ig where key = 'r'); po bigint; t bigint; bo bigint;
begin
  perform set_config('app.company_ids', co::text, true);
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, r, 100, 10, '{}');
  perform purchasing.order_confirm(po);
  perform pg_temp.stock_ok(co, 'after the order (nothing received)');
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.transfer set accounting_date = '2026-03-20' where id = t;
  update inventory.movement_line ml set quantity = 60, picked = true from inventory.movement m where m.id = ml.movement_id and m.transfer_id = t;
  bo := inventory.transfer_validate(t);
  perform pg_temp.eq(bo is not null, true, 'partial receipt leaves a backorder of 40');
  perform pg_temp.stock_ok(co, 'after the receipt of 60');
  perform pg_temp.eq(pg_temp.bal(co, '300000'), 600.00, 'stock 60 x 10.00');
  perform pg_temp.eq(pg_temp.bal(co, '444900'), -600.00, 'goods received not invoiced holds the receipt at the order price');
  perform pg_temp.eq((select date from accounting.journal_entry where id = (select journal_entry_id from inventory.movement where transfer_id = t)), '2026-03-20'::date,
                     'the receipt is booked at its business date, not the day it was keyed in');
  update core.company set books_locked_until = '2026-03-31' where id = co;
  insert into ig values ('po', po), ('t1', t), ('t2', bo);
  insert into ig_march select pg_temp.march_lines(co), (select sum(ledger) from accounting.stock_valuation_check(co, '2026-03-31'));
end $$;

-- 5 April: the 40 on backorder. 8 April: bill for the first 60 at 10.50. 10 April: 120.00 freight on the first receipt.
do $$
declare co bigint := (select id from ig where key = 'co'); r bigint := (select id from ig where key = 'r'); po bigint := (select id from ig where key = 'po');
        bill bigint; fb bigint; lc bigint;
begin
  perform set_config('app.company_ids', co::text, true);
  update inventory.transfer set accounting_date = '2026-04-05' where id = (select id from ig where key = 't2');
  perform inventory.transfer_validate((select id from ig where key = 't2'));
  perform pg_temp.stock_ok(co, 'after the receipt of 40');
  perform pg_temp.eq(pg_temp.bal(co, '444900'), -1000.00, 'goods received not invoiced: 100 x 10.00');

  bill := purchasing.order_create_bill(po, 'RM-0408', '2026-04-08', false);
  update accounting.journal_line set quantity = 60, unit_price = 10.50 where journal_entry_id = bill and kind = 'product';
  perform accounting.journal_entry_post(bill);
  perform pg_temp.eq((select a.code from accounting.journal_line l join accounting.account a on a.id = l.account_id where l.journal_entry_id = bill and l.kind = 'product'),
                     '444900', 'the bill of perpetual stock clears goods received not invoiced');
  perform pg_temp.stock_ok(co, 'after the bill at 10.50');
  perform pg_temp.eq(pg_temp.bal(co, '444900'), -400.00, 'goods received not invoiced: the 40 not billed yet');
  perform pg_temp.eq(pg_temp.bal(co, '300000'), 1030.00, 'the price variance of 30.00 is in the value of the R still on hand');
  perform pg_temp.eq((select cost from catalog.variant where id = r), 10.300000, 'average cost of R includes the price variance');
  perform pg_temp.eq((select count(*) from inventory.valuation_layer where bill_id = bill and kind = 'price_difference' and value = 30.00 and date = '2026-04-08'), 1::bigint,
                     'the price variance is a valuation layer of the bill, dated the bill''s date');
  begin
    perform accounting.journal_entry_reset_to_draft(bill);
    raise exception 'a bill whose price variance is in stock was reset to draft';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%price difference is part of the stock value%', true, 'a valued bill is refunded, not reset to draft');
  end;

  insert into accounting.journal_entry (company_id, journal_id, type, party_id, ref, invoiced_on, date)
  values (co, (select (settings ->> 'purchase_journal_id')::bigint from core.company where id = co), 'vendor_bill', (select id from ig where key = 'car'), 'FL-77', '2026-04-10', '2026-04-10')
  returning id into fb;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (fb, 'product', 'Freight', (select id from accounting.account where company_id = co and code = '499100'), 1, 120, '{}');
  perform accounting.journal_entry_post(fb);
  insert into inventory.landed_cost (company_id, date, transfer_ids, vendor_bill_id) values (co, '2026-04-10', array[(select id from ig where key = 't1')], fb) returning id into lc;
  insert into inventory.landed_cost_line (landed_cost_id, name, amount, allocation_basis, account_id)
  values (lc, 'Freight', 120, 'by_quantity', (select id from accounting.account where company_id = co and code = '499100'));
  perform inventory.landed_cost_validate(lc);
  perform pg_temp.stock_ok(co, 'after the freight');
  perform pg_temp.eq(pg_temp.bal(co, '499100'), 0.00, 'the freight moved from the bill into stock');
  perform pg_temp.eq(pg_temp.bal(co, '300000'), 1150.00, 'stock 1000 + 30 variance + 120 freight');
  perform pg_temp.eq((select cost from catalog.variant where id = r), 11.500000, 'average cost of R includes the freight');
  perform pg_temp.eq((select date from accounting.journal_entry where id = (select journal_entry_id from inventory.landed_cost where id = lc)), '2026-04-10'::date,
                     'the landed cost is booked at its date, after the receipt''s closed period');
  insert into ig values ('bill1', bill), ('lc', lc);
end $$;

-- 15 April: produce 10 S (3 R each), then 5 F (1 S and 2 R each), at actual cost. 2 May: bill for the last 40 at 10.00.
do $$
declare co bigint := (select id from ig where key = 'co'); r bigint := (select id from ig where key = 'r'); s bigint := (select id from ig where key = 's');
        f bigint := (select id from ig where key = 'f'); mo bigint; v_r numeric; v_s numeric; bill bigint;
begin
  perform set_config('app.company_ids', co::text, true);
  insert into mfg.production_order (company_id, variant_id, quantity, warehouse_id, accounting_date) values (co, s, 10, (select id from ig where key = 'wh'), '2026-04-15') returning id into mo;
  perform mfg.production_confirm(mo); perform mfg.production_done(mo);
  perform pg_temp.stock_ok(co, 'after producing 10 S');
  perform pg_temp.eq((select sum(value) from inventory.movement where consumed_in_production_id = mo), 345.00, 'd. the 30 R consumed leave stock at their carried value (11.50)');
  perform pg_temp.eq((select unit_cost from mfg.production_order where id = mo), 34.500000, 'd. S costs 3 R at actual cost');
  select cost into v_r from catalog.variant where id = r; select cost into v_s from catalog.variant where id = s;
  insert into mfg.production_order (company_id, variant_id, quantity, warehouse_id, accounting_date) values (co, f, 5, (select id from ig where key = 'wh'), '2026-04-15') returning id into mo;
  perform mfg.production_confirm(mo); perform mfg.production_done(mo);
  perform pg_temp.stock_ok(co, 'after producing 5 F');
  perform pg_temp.eq((select unit_cost from mfg.production_order where id = mo), v_s + 2 * v_r, 'd. F costs 1 S + 2 R at the value they were carried at');
  perform pg_temp.eq((select unit_cost from mfg.production_order where id = mo), 57.500000, 'd. F costs 57.50 (34.50 + 2 x 11.50)');
  perform pg_temp.eq((select count(*) from accounting.journal_entry e join inventory.movement m on m.journal_entry_id = e.id
                       where m.consumed_in_production_id = mo or m.production_id = mo), 3::bigint, 'production books its consumption and output');
  perform pg_temp.eq((select bool_and(e.date = '2026-04-15') from accounting.journal_entry e join inventory.movement m on m.journal_entry_id = e.id
                       where m.consumed_in_production_id = mo or m.production_id = mo), true, 'production is booked at the order''s accounting date');

  bill := purchasing.order_create_bill((select id from ig where key = 'po'), 'RM-0502', '2026-05-02', true);
  perform pg_temp.stock_ok(co, 'after the last bill');
  perform pg_temp.eq(pg_temp.bal(co, '444900'), 0.00, 'b. goods received not invoiced is zero once everything is billed');
  perform pg_temp.eq(pg_temp.bal(co, '608900'), 0.00, 'b. the variance stayed in stock (all of it was on hand when billed)');
  perform pg_temp.eq(pg_temp.bal(co, '499100'), 0.00, 'b. the freight is fully accounted');
  perform pg_temp.eq(pg_temp.bal(co, '300000'), 1150.00, 'b. stock holds the purchase, the variance and the freight');
  perform pg_temp.eq((select sum(value) from inventory.valuation_layer where company_id = co), 1150.00, 'b. so does the valuation subledger');
  perform pg_temp.eq((select count(*) from inventory.valuation_layer where bill_id = bill), 0::bigint, 'a bill at the order price books no price difference');
end $$;

-- invariants c and e
do $$
declare co bigint := (select id from ig where key = 'co');
begin
  perform set_config('app.company_ids', co::text, true);
  perform pg_temp.eq(pg_temp.march_lines(co), (select lines from ig_march), 'c. every journal line dated in March is unchanged after the April and May events');
  perform pg_temp.eq((select sum(ledger) from accounting.stock_valuation_check(co, '2026-03-31')), (select stock from ig_march), 'c. the stock account at 31 March is unchanged');
  perform pg_temp.eq((select sum(value) from inventory.valuation_layer where company_id = co and date <= '2026-03-31'), 600.00, 'c. the valuation at 31 March is unchanged');
  perform pg_temp.eq((select count(*) from accounting.journal_entry where company_id = co and state <> 'posted'), 0::bigint, 'e. every entry is posted');
  perform pg_temp.eq((select count(*) from (select e.id from accounting.journal_entry e join accounting.journal_line l on l.journal_entry_id = e.id
                                             where e.company_id = co group by e.id having sum(l.debit - l.credit) <> 0) x), 0::bigint, 'e. every entry balances');
  perform pg_temp.eq((select count(*) from accounting.journal_entry e where e.company_id = co
                        and e.type <> 'vendor_bill'
                        and not exists (select 1 from inventory.movement m where m.journal_entry_id = e.id)
                        and not exists (select 1 from inventory.valuation_layer y where y.journal_entry_id = e.id)
                        and not exists (select 1 from inventory.landed_cost x where x.journal_entry_id = e.id)), 0::bigint,
                     'e. every entry is a bill or traceable to its movement, landed cost or price difference');
  perform pg_temp.eq((select count(*) from accounting.journal_entry where company_id = co and date not in ('2026-03-20','2026-04-05','2026-04-08','2026-04-10','2026-04-15','2026-05-02')),
                     0::bigint, 'e. every entry is dated on the business date of its document');
  perform pg_temp.eq((select count(*) from core.check_invariants() where company_id = co), 0::bigint, 'the company keeps every operational invariant');
end $$;

-- a stock document dated in the closed period lands on the first open day
do $$
declare co bigint := (select id from ig where key = 'co'); po bigint; t bigint;
begin
  perform set_config('app.company_ids', co::text, true);
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, (select id from ig where key = 'r'), 5, 10, '{}');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.transfer set accounting_date = '2026-03-25' where id = t;
  perform inventory.transfer_validate(t);
  perform pg_temp.eq((select date from accounting.journal_entry where id = (select journal_entry_id from inventory.movement where transfer_id = t)), '2026-04-01'::date,
                     'c. a receipt dated in a locked period is booked on the first open day');
  perform pg_temp.eq(pg_temp.march_lines(co), (select lines from ig_march), 'c. the closed period still has not moved');
  perform pg_temp.stock_ok(co, 'after the late receipt');
end $$;

-- FIFO, and costs that arrive after part of the goods has left: X is received at 5.00 then 7.00, 15 are scrapped, then the
-- two bills arrive above the order price and freight is added to the second receipt. A refund of a bill reopens what it cleared.
do $$
declare co bigint := (select id from ig where key = 'co'); cat bigint; x bigint; po1 bigint; po2 bigint; t bigint; b2 bigint; cn bigint; lc bigint;
begin
  perform set_config('app.company_ids', co::text, true);
  insert into catalog.category (name, costing_method, valuation) values ('Inventory to GL FIFO', 'fifo', 'perpetual') returning id into cat;
  insert into accounting.category_account (category_id, company_id, stock_valuation_account_id, stock_variation_account_id, stock_input_account_id, price_difference_account_id)
  select cat, co, stock_valuation_account_id, stock_variation_account_id, stock_input_account_id, price_difference_account_id
    from accounting.category_account where company_id = co and category_id = (select id from catalog.category where name = 'Inventory to GL');
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('X spare part', 'goods', true, cat, (select id from core.unit where name = 'Unit')) returning id into x;
  select id into x from catalog.variant where product_id = x;
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po1;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po1, x, 10, 5, '{}');
  perform purchasing.order_confirm(po1);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po1;
  update inventory.transfer set accounting_date = '2026-05-03' where id = t; perform inventory.transfer_validate(t);
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po2;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po2, x, 10, 7, '{}');
  perform purchasing.order_confirm(po2);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po2;
  update inventory.transfer set accounting_date = '2026-05-04' where id = t; perform inventory.transfer_validate(t);
  perform pg_temp.eq((select cost from catalog.variant where id = x), 6.000000, 'FIFO cost of X: value of what is on hand / quantity');

  perform inventory.scrap(x, 15, (select stock_location_id from inventory.warehouse where id = (select id from ig where key = 'wh')));
  perform pg_temp.eq((select value from inventory.movement where variant_id = x and is_scrap), 85.00, 'FIFO: the 15 out take the first 10 at 5.00 and 5 at 7.00');
  perform pg_temp.eq((select cost from catalog.variant where id = x), 7.000000, 'FIFO: the 5 left cost 7.00');
  perform pg_temp.stock_ok(co, 'after the FIFO scrap');

  perform purchasing.order_create_bill(po1, 'RM-X1', '2026-05-10', false);
  update accounting.journal_line set unit_price = 6 where journal_entry_id = (select max(id) from accounting.journal_entry where ref = 'RM-X1') and kind = 'product';
  perform accounting.journal_entry_post((select max(id) from accounting.journal_entry where ref = 'RM-X1'));
  perform pg_temp.eq(pg_temp.bal(co, '608900'), 10.00, 'a variance on goods all gone is a price difference of the period');
  perform pg_temp.eq((select cost from catalog.variant where id = x), 7.000000, 'and leaves the cost of what is on hand alone');

  b2 := purchasing.order_create_bill(po2, 'RM-X2', '2026-05-10', false);
  update accounting.journal_line set unit_price = 7.7 where journal_entry_id = b2 and kind = 'product';
  perform accounting.journal_entry_post(b2);
  perform pg_temp.eq(pg_temp.bal(co, '608900'), 13.50, 'half of the second receipt is gone: half its variance is a price difference');
  perform pg_temp.eq((select cost from catalog.variant where id = x), 7.700000, 'the other half raises the 5 on hand to 7.70');
  perform pg_temp.eq(pg_temp.bal(co, '444900'), -50.00, 'goods received not invoiced: only the late receipt of 5 R, not billed');
  perform pg_temp.stock_ok(co, 'after the bills above the order price');

  insert into inventory.landed_cost (company_id, date, transfer_ids) values (co, '2026-05-11', array[t]) returning id into lc;
  insert into inventory.landed_cost_line (landed_cost_id, name, amount, allocation_basis, account_id)
  values (lc, 'Freight', 10, 'by_quantity', (select id from accounting.account where company_id = co and code = '499100'));
  perform inventory.landed_cost_validate(lc);
  perform pg_temp.eq((select sum(credit - debit) from accounting.journal_line l join accounting.account a on a.id = l.account_id
                       where l.journal_entry_id = (select journal_entry_id from inventory.landed_cost where id = lc) and a.code = '609000'), -5.00,
                     'freight on goods already gone is a cost of the period (stock variation)');
  perform pg_temp.eq((select cost from catalog.variant where id = x), 8.700000, 'freight on the 5 on hand raises them to 8.70');
  perform pg_temp.stock_ok(co, 'after freight on a partly consumed receipt');

  cn := accounting.journal_entry_reverse(b2, '2026-05-12', 'Refund', true);
  perform pg_temp.eq(pg_temp.bal(co, '444900'), -120.00, 'a refund of the bill reopens goods received not invoiced at the order price (70 + the late 50)');
  perform pg_temp.eq((select billed_qty from purchasing.purchase_order_line where order_id = po2), 0::numeric, 'and makes the order billable again');
  perform pg_temp.eq((select cost from catalog.variant where id = x), 8.000000, 'and takes the variance back out of the stock on hand');
  perform pg_temp.stock_ok(co, 'after the refund');
end $$;

-- standard cost: stock stays at the standard, every difference is a price difference. Negative stock: units that left
-- before they arrived are settled by the next receipt, so what is on hand keeps its own cost (FIFO and average).
do $$
declare co bigint := (select id from ig where key = 'co'); stock bigint := (select stock_location_id from inventory.warehouse where id = (select id from ig where key = 'wh'));
        cat bigint; y bigint; z bigint; w bigint; po bigint; t bigint; bill bigint; lc bigint; v_pd numeric;
begin
  perform set_config('app.company_ids', co::text, true);
  insert into catalog.category (name, costing_method, valuation) values ('Inventory to GL standard', 'standard', 'perpetual') returning id into cat;
  insert into accounting.category_account (category_id, company_id, stock_valuation_account_id, stock_variation_account_id, stock_input_account_id, price_difference_account_id)
  select cat, co, stock_valuation_account_id, stock_variation_account_id, stock_input_account_id, price_difference_account_id
    from accounting.category_account where company_id = co and category_id = (select id from catalog.category where name = 'Inventory to GL');
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('Y standard part', 'goods', true, cat, (select id from core.unit where name = 'Unit')) returning id into y;
  select id into y from catalog.variant where product_id = y;
  update catalog.variant set cost = 10 where id = y;
  v_pd := pg_temp.bal(co, '608900');
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, y, 10, 11, '{}');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.transfer set accounting_date = '2026-05-20' where id = t; perform inventory.transfer_validate(t);
  perform pg_temp.eq((select value from inventory.movement where transfer_id = t), 100.00, 'standard: received at the standard cost');
  perform pg_temp.eq(pg_temp.bal(co, '608900') - v_pd, 10.00, 'standard: the order price above standard is a price difference at receipt');
  bill := purchasing.order_create_bill(po, 'RM-Y', '2026-05-21', false);
  update accounting.journal_line set unit_price = 12 where journal_entry_id = bill and kind = 'product';
  perform accounting.journal_entry_post(bill);
  insert into inventory.landed_cost (company_id, date, transfer_ids) values (co, '2026-05-22', array[t]) returning id into lc;
  insert into inventory.landed_cost_line (landed_cost_id, name, amount, allocation_basis, account_id)
  values (lc, 'Freight', 5, 'by_quantity', (select id from accounting.account where company_id = co and code = '499100'));
  perform inventory.landed_cost_validate(lc);
  perform pg_temp.eq(pg_temp.bal(co, '608900') - v_pd, 25.00, 'standard: the bill above the order price and the freight are price differences too');
  perform pg_temp.eq((select cost from catalog.variant where id = y), 10.000000, 'standard: the cost stays the standard');
  perform pg_temp.stock_ok(co, 'after standard-cost receipt, bill and freight');

  -- FIFO: 5 Z leave at 10.00 before any is received; 10 arrive at 12.00
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('Z fifo part', 'goods', true,
         (select id from catalog.category where name = 'Inventory to GL FIFO'), (select id from core.unit where name = 'Unit')) returning id into z;
  select id into z from catalog.variant where product_id = z;
  update catalog.variant set cost = 10 where id = z;
  perform inventory.scrap(z, 5, stock);
  perform pg_temp.eq((select on_hand from inventory.available(z)), -5::numeric, 'negative stock: 5 left before any arrived');
  perform pg_temp.stock_ok(co, 'with negative FIFO stock');
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, z, 10, 12, '{}');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.transfer set accounting_date = '2026-05-23' where id = t; perform inventory.transfer_validate(t);
  perform pg_temp.eq((select cost from catalog.variant where id = z), 12.000000, 'FIFO: the 5 on hand cost what they were bought at');
  perform pg_temp.eq((select sum(value) from inventory.valuation_layer where variant_id = z), 60.00, 'FIFO: stock value is 5 x 12.00');
  perform pg_temp.eq((select -value from inventory.valuation_layer where variant_id = z and description like 'Negative stock settled%'), 10.00,
                     'FIFO: the 5 that left at 10.00 cost 12.00, a correction of 10.00');
  perform pg_temp.stock_ok(co, 'after negative FIFO stock is settled');

  -- average: the same with W
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('W average part', 'goods', true,
         (select id from catalog.category where name = 'Inventory to GL'), (select id from core.unit where name = 'Unit')) returning id into w;
  select id into w from catalog.variant where product_id = w;
  update catalog.variant set cost = 10 where id = w;
  perform inventory.scrap(w, 5, stock);
  insert into purchasing.purchase_order (company_id, party_id) values (co, (select id from ig where key = 'sup')) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, w, 10, 12, '{}');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.transfer set accounting_date = '2026-05-23' where id = t; perform inventory.transfer_validate(t);
  perform pg_temp.eq((select cost from catalog.variant where id = w), 12.000000, 'average: the 5 on hand cost what they were bought at');
  perform pg_temp.stock_ok(co, 'after negative average stock is settled');

  -- with stock valued, how it is valued changes only through its movements
  begin
    update catalog.variant set cost = 1 where id = w;
    raise exception 'average cost changed directly';
  exception when sqlstate 'ERP01' then
    perform pg_temp.eq(sqlerrm like 'cost_follows_stock:%', true, 'average: the cost of a part in stock is not set directly');
  end;
  begin
    update catalog.category set costing_method = 'standard' where name = 'Inventory to GL';
    raise exception 'costing method changed with stock';
  exception when sqlstate 'ERP01' then
    perform pg_temp.eq(sqlerrm like 'category_has_stock:%', true, 'nor the costing method of its category');
  end;
  begin
    update catalog.product set category_id = (select id from catalog.category where name = 'Inventory to GL standard') where id = (select product_id from catalog.variant where id = w);
    raise exception 'product moved to a standard category with stock';
  exception when sqlstate 'ERP01' then
    perform pg_temp.eq(sqlerrm like 'category_has_stock:%', true, 'nor is the part moved to a category valued another way');
  end;
  update catalog.variant set cost = 3 where id = y;
  perform pg_temp.eq((select cost from catalog.variant where id = y), 3::numeric, 'a standard cost is still set directly');
end $$;
