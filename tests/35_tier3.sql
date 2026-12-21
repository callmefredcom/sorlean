\set ON_ERROR_STOP 1
-- Depth and edge cases: assets on non-calendar fiscal years, paused, revalued, split and sold on an invoice; deferrals in
-- equal months; budget versions and forecasts; cash-basis VAT on the return, the pro rata of deduction and the
-- Luxembourg annual return; an IFRS adjustment book; leases (IFRS 16); provisions (IAS 37); minority interests and
-- associates in consolidation; analytic allocation runs.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
\set be `cat packs/be.json`
\set lu `cat packs/lu.json`
create temp table t3pack (code text primary key, body jsonb);
insert into t3pack values ('be', :'be'), ('lu', :'lu');
create temp table t3 (key text primary key, id bigint);

create or replace function pg_temp.co(p_name text, p_pack text default 'be', p_parent bigint default null) returns bigint language plpgsql as $$
declare v bigint;
begin
  v := core.company_open(p_name, upper(p_pack), null, null, p_parent);
  perform accounting.load_pack(v, (select body from t3pack where code = p_pack));
  perform set_config('app.company_ids', v::text, false);
  return v;
end $$;
create or replace function pg_temp.acc(p_co bigint, p_code text) returns bigint language sql as
$$ select id from accounting.account where company_id = p_co and code = p_code $$;
create or replace function pg_temp.bal(p_co bigint, p_code text, p_to date default null) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
   where l.account_id = pg_temp.acc(p_co, p_code) and (p_to is null or l.date <= p_to)
$$;
create or replace function pg_temp.je(p_co bigint, p_date date, p_lines jsonb, p_journal text default 'MISC') returns bigint language plpgsql as $$
declare v_id bigint; x jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date)
  values (p_co, (select id from accounting.journal where company_id = p_co and code = p_journal), 'entry', p_date) returning id into v_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    insert into accounting.journal_line (journal_entry_id, kind, account_id, debit, credit, analytic_distribution)
    values (v_id, 'entry', pg_temp.acc(p_co, x ->> 0), (x ->> 1)::numeric, (x ->> 2)::numeric, x -> 3);
  end loop;
  perform accounting.journal_entry_post(v_id);
  return v_id;
end $$;
create or replace function pg_temp.party(p_name text) returns bigint language sql as $$
  insert into core.party (name, is_customer, is_supplier, country_id) values (p_name, true, true, (select id from core.country where code = 'BE')) returning id
$$;
create or replace function pg_temp.cat(p_co bigint, p_name text, p_months int, p_period text, p_method text default 'linear', p_rate numeric default null) returns bigint language sql as $$
  insert into accounting.asset_category (company_id, name, asset_account_id, accumulated_account_id, expense_account_id, gain_account_id, loss_account_id,
                                         method, duration_months, period, degressive_rate)
  values (p_co, p_name, pg_temp.acc(p_co, '230000'), pg_temp.acc(p_co, '230900'), pg_temp.acc(p_co, '630200'), pg_temp.acc(p_co, '763000'),
          pg_temp.acc(p_co, '663000'), p_method, p_months, p_period, p_rate) returning id
$$;
create or replace function pg_temp.asset(p_co bigint, p_cat bigint, p_name text, p_on date, p_value numeric) returns bigint language plpgsql as $$
declare v bigint;
begin
  insert into accounting.asset (company_id, name, category_id, acquired_on, value) values (p_co, p_name, p_cat, p_on, p_value) returning id into v;
  perform accounting.asset_confirm(v);
  return v;
end $$;

-- fixed assets
do $$
declare co bigint := pg_temp.co('Tier Three Assets NV'); yc bigint; mc bigint; a bigint; b bigint; n bigint; buyer bigint := pg_temp.party('Asset Buyer BV'); inv bigint;
begin
  -- a fiscal year ending on 30 June
  update core.company set fiscal_year_end_month = 6, fiscal_year_end_day = 30 where id = co;
  yc := pg_temp.cat(co, 'Machines (yearly)', 36, 'yearly');
  a := pg_temp.asset(co, yc, 'Press', '2026-07-01', 3600);
  perform pg_temp.eq((select string_agg(date || ' ' || amount, ', ' order by sequence) from accounting.asset_depreciation where asset_id = a),
                     '2027-06-30 1200.00, 2028-06-30 1200.00, 2029-06-30 1200.00', 'assets: yearly charges fall on the fiscal year end (30 June)');
  a := pg_temp.asset(co, yc, 'Lathe', '2026-10-01', 3600);
  perform pg_temp.eq((select string_agg(date || ' ' || amount, ', ' order by sequence) from accounting.asset_depreciation where asset_id = a),
                     '2027-06-30 897.53, 2028-06-30 1200.00, 2029-06-30 1200.00, 2030-06-30 302.47', 'assets: prorata by days in the first fiscal year');
  update core.company set fiscal_year_end_month = 12, fiscal_year_end_day = 31 where id = co;

  -- pause and resume: the pause moves the end of life
  mc := pg_temp.cat(co, 'Equipment (monthly)', 12, 'monthly');
  a := pg_temp.asset(co, mc, 'Forklift', '2026-01-01', 1200);
  perform accounting.asset_post_depreciation(co, '2026-03-31');
  perform accounting.asset_pause(a, '2026-03-31');
  perform pg_temp.eq((select (state, paused_on) from accounting.asset where id = a), ('paused'::text, '2026-03-31'::date), 'assets: paused after three months');
  perform pg_temp.eq(accounting.asset_post_depreciation(co, '2026-05-31'), 0, 'assets: nothing is charged while paused');
  perform accounting.asset_resume(a, '2026-06-01');
  perform pg_temp.eq((select count(*) || ' ' || min(date) || ' ' || max(date) || ' ' || sum(amount) from accounting.asset_depreciation where asset_id = a and journal_entry_id is null),
                     '9 2026-06-30 2027-02-28 900.00', 'assets: resumed over the nine months it had left, ending later');

  -- revaluation: an impairment, then an upward revaluation
  b := pg_temp.asset(co, mc, 'Server', '2026-01-01', 1200);
  perform pg_temp.eq(accounting.asset_revalue(b, 600, '2026-06-30', 'obsolete'), null::bigint, 'assets: revalued at the book value it has, nothing is booked');
  perform pg_temp.eq((select count(*) || ' ' || sum(amount) from accounting.asset_depreciation where asset_id = b and journal_entry_id is not null), '6 600.00',
                     'assets: but the depreciation due is posted first');
  perform accounting.asset_revalue(b, 500, '2026-06-30', 'obsolete');
  perform pg_temp.eq((select amount from accounting.asset_depreciation where asset_id = b and kind = 'impairment' and amount > 0), 100.00, 'assets: an impairment to the lower value');
  perform pg_temp.eq((select sum(amount) from accounting.asset_depreciation where asset_id = b and journal_entry_id is null), 500.00, 'assets: the new value depreciated over the life left');
  update core.company set settings = settings || jsonb_build_object('asset_revaluation_reserve_account_id', pg_temp.acc(co, '121000')) where id = co;
  perform accounting.asset_revalue(b, 700, '2026-07-31');
  perform pg_temp.eq((pg_temp.bal(co, '121000'), (select value from accounting.asset where id = b)), (-283.33, 1483.33), 'assets: an upward revaluation raises the gross value against the reserve');

  -- split: two machines bought together, one sold
  a := pg_temp.asset(co, mc, 'Two drills', '2026-01-01', 1000);
  perform accounting.asset_post_depreciation(co, '2026-03-31');
  n := accounting.asset_split(a, 400, 'Drill B', '2026-03-31');
  perform pg_temp.eq((select string_agg(x.v, ' | ') from (select asset_name || ' ' || gross_value || ' ' || accumulated_depreciation as v
                        from accounting.asset_register(co, '2026-03-31') where asset_id in (a, n) order by asset_id) x),
                     'Two drills 600.00 149.99 | Drill B 400.00 100.00', 'assets: the split carries its share of value and of the posted charges (3 x 83.33)');
  perform pg_temp.eq((select sum(amount) from accounting.asset_depreciation where asset_id in (a, n) and journal_entry_id is not null), 249.99, 'assets: the books did not move');

  -- sold on an invoice, with VAT
  inv := accounting.asset_sell(n, buyer, 500, '2026-04-30', array[(select id from accounting.tax where company_id = co and code = 'vat_sale_21')]);
  perform pg_temp.eq((select type || ' ' || gross_total from accounting.journal_entry where id = inv), 'customer_invoice 605.00', 'assets: the sale is invoiced with VAT');
  perform pg_temp.eq((select state from accounting.asset where id = n), 'sold', 'assets: and the asset is sold');
  perform pg_temp.eq(pg_temp.bal(co, '763000', '2026-04-30'), -233.33, 'assets: only the gain stays on the gain account (500 - net book value 266.67)');
end $$;

-- deferrals in equal months, budget versions and forecasts
do $$
declare co bigint := pg_temp.co('Tier Three Plans NV'); e bigint; f bigint; b bigint; b2 bigint; fc bigint;
begin
  e := pg_temp.je(co, '2026-01-15', '[["613000", 1200, 0], ["550001", 0, 1200]]');
  f := accounting.deferral_from_line((select id from accounting.journal_line where journal_entry_id = e and debit > 0), '2026-01-15', '2026-12-14', pg_temp.acc(co, '490000'), 'months');
  perform pg_temp.eq((select count(*) || ' x ' || min(amount) || '..' || max(amount) || ', last ' || max(date) from accounting.deferral_line where deferral_id = f),
                     '12 x 100.00..100.00, last 2026-12-14', 'deferrals: equal months, a partial first and last month count in full');
  perform pg_temp.eq((select spread from accounting.deferral where id = f), 'months', 'deferrals: the spread is recorded');

  insert into accounting.budget (company_id, name, starts_on, ends_on) values (co, 'Plan 2026', '2026-01-01', '2026-12-31') returning id into b;
  insert into accounting.budget_line (budget_id, account_id, month, amount)
  select b, pg_temp.acc(co, '611000'), m::date, 1000 from generate_series('2026-01-01'::date, '2026-03-01', interval '1 month') m;
  perform pg_temp.je(co, '2026-01-20', '[["611000", 800, 0], ["550001", 0, 800]]');
  perform pg_temp.je(co, '2026-02-20', '[["611000", 1200, 0], ["550001", 0, 1200]]');
  b2 := accounting.budget_copy(b, 'Plan 2026 revised');
  perform pg_temp.eq((select (version, based_on_id, kind, state) from accounting.budget where id = b2), (2, b, 'budget'::text, 'draft'::text), 'budgets: a copy is the next version, in draft');
  fc := accounting.budget_forecast(b2, '2026-02-28');
  perform pg_temp.eq((select (version, kind) from accounting.budget where id = fc), (3, 'forecast'::text), 'budgets: a forecast is the version after');
  perform pg_temp.eq((select string_agg(amount::text, ', ' order by month) from accounting.budget_line where budget_id = fc), '800.00, 1200.00, 1000.00',
                     'budgets: the months gone hold the actuals, the rest the plan');
  perform pg_temp.eq((select string_agg(difference::text, ', ' order by month) from accounting.budget_compare(b, fc)), '-200.00, 200.00, 0.00',
                     'budgets: the plan against the forecast, month by month');
end $$;

-- VAT: cash basis on the return, the pro rata of deduction, the Luxembourg annual return
do $$
declare co bigint := pg_temp.co('Tier Three VAT NV'); cust bigint := pg_temp.party('Cash Basis Customer'); sup bigint := pg_temp.party('Mixed Use Supplier'); cb bigint; inv bigint; bill bigint; r jsonb;
        lu bigint; fil bigint;
begin
  insert into accounting.tax (company_id, name, code, usage, amount, tax_point, transition_account_id, base_tags_invoice, base_tags_refund)
  values (co, 'VAT 21% on payment', 'cb21', 'sale', 21, 'payment', pg_temp.acc(co, '499000'), '{03}', '{49}') returning id into cb;
  insert into accounting.tax_distribution (tax_id, document_type, account_id, tags) values (cb, 'invoice', pg_temp.acc(co, '451000'), '{54}'), (cb, 'refund', pg_temp.acc(co, '451000'), '{64}');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date) values
    (co, (select id from accounting.journal where company_id = co and code = 'INV'), 'customer_invoice', cust, '2026-01-20', '2026-01-20') returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids) values (inv, 'product', 'Services', pg_temp.acc(co, '700000'), 1, 1000, array[cb]);
  perform accounting.journal_entry_post(inv);
  perform accounting.register_payment(array[inv], (select id from accounting.journal where company_id = co and code = 'BNK'), null, '2026-02-10');
  r := accounting.vat_return(co, '2026-01-01', '2026-01-31');
  perform pg_temp.eq(((r -> 'values' ->> '03')::numeric, (r -> 'values' ->> '54')::numeric), (0.00, 0.00), 'cash basis: nothing in the month of the invoice');
  r := accounting.vat_return(co, '2026-02-01', '2026-02-28');
  perform pg_temp.eq(((r -> 'values' ->> '03')::numeric, (r -> 'values' ->> '54')::numeric), (1000.00, 210.00), 'cash basis: turnover and VAT due, positive, in the month it is paid');

  -- pro rata: 80 % provisional in the first quarter, 75 % definitive over the year
  update core.company set settings = settings || jsonb_build_object('vat_non_deductible_account_id', pg_temp.acc(co, '643000')) where id = co;
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref) values
    (co, (select id from accounting.journal where company_id = co and code = 'BILL'), 'vendor_bill', sup, '2026-02-15', '2026-02-15', 'MU-1') returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (bill, 'product', 'Supplies', pg_temp.acc(co, '612500'), 1, 1000, array[(select id from accounting.tax where company_id = co and code = 'vat_purchase_21_goods')]);
  perform accounting.journal_entry_post(bill);
  r := accounting.vat_prorata_adjust(co, '2026-01-01', '2026-03-31', 80);
  perform pg_temp.eq((r ->> 'non_deductible')::numeric, 42.00, 'pro rata: 20 % of 210 is not deductible');
  perform pg_temp.eq((accounting.vat_return(co, '2026-01-01', '2026-03-31') -> 'values' ->> '59')::numeric, 168.00, 'pro rata: the deductible VAT reported falls to 168');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref) values
    (co, (select id from accounting.journal where company_id = co and code = 'BILL'), 'vendor_bill', sup, '2026-05-15', '2026-05-15', 'MU-2') returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (bill, 'product', 'Supplies', pg_temp.acc(co, '612500'), 1, 1000, array[(select id from accounting.tax where company_id = co and code = 'vat_purchase_21_goods')]);
  perform accounting.journal_entry_post(bill);
  r := accounting.vat_prorata_adjust(co, '2026-01-01', '2026-12-31', 75);
  perform pg_temp.eq((r ->> 'non_deductible')::numeric, 105.00, 'pro rata: definitive, 25 % of the year''s 420');
  perform pg_temp.eq(pg_temp.bal(co, '643000'), 105.00, 'pro rata: the year-end run books only the difference with the first quarter''s');
  perform pg_temp.eq((accounting.vat_return(co, '2026-01-01', '2026-12-31') -> 'values' ->> '59')::numeric, 315.00, 'pro rata: 75 % of the input VAT reported for the year');

  -- Luxembourg: the annual return
  lu := pg_temp.co('Tier Three Luxembourg SA', 'lu');
  fil := accounting.vat_filing_prepare(lu, '2026-01-01', '2026-12-31');
  perform pg_temp.eq((accounting.vat_return_file(fil, 'json') ->> 'content')::jsonb ->> 'form', 'TVA_DECA', 'Luxembourg: a return for the year is the annual return (TVA_DECA)');
end $$;

-- an IFRS adjustment book
do $$
declare co bigint := pg_temp.co('Tier Three Books NV'); bk bigint; fy bigint; cl bigint;
begin
  insert into accounting.book (company_id, code, name) values (co, 'IFRS', 'IFRS adjustments') returning id into bk;
  insert into accounting.journal (company_id, code, name, type, book_id) values (co, 'IFRS', 'IFRS adjustments', 'general', bk);
  perform pg_temp.je(co, '2026-03-01', '[["400000", 1000, 0], ["700000", 0, 1000]]');
  perform pg_temp.je(co, '2026-03-31', '[["700000", 200, 0], ["493000", 0, 200]]', 'IFRS');
  perform pg_temp.eq((select closing from accounting.trial_balance(co, '2026-01-01', '2026-12-31') where code = '700000'), -1000.00, 'books: the statutory trial balance leaves the IFRS adjustment out');
  perform pg_temp.eq((select closing from accounting.trial_balance(co, '2026-01-01', '2026-12-31', 'IFRS') where code = '700000'), -800.00, 'books: the IFRS trial balance adds it');
  perform pg_temp.eq((select count(*) from accounting.general_ledger(co, '2026-01-01', '2026-12-31', '493', 'IFRS')), 1::bigint, 'books: and so does the IFRS general ledger');
  perform pg_temp.eq((select count(*) from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where journal_code = 'IFRS'), 0::bigint, 'books: the French audit file never sees it');
  perform pg_temp.eq((select amount from accounting.cash_flow_statement(co, '2026-01-01', '2026-12-31', 'IFRS') where code = 'OP-RESULT'), 800.00, 'books: the IFRS result');
  fy := accounting.fiscal_year_ensure(co, '2026-06-30');
  cl := accounting.book_close_year(bk, fy);
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                       join accounting.journal j on j.id = m.journal_id and j.book_id = bk join accounting.account a on a.id = l.account_id and a.code = '700000'), 0.00,
                     'books: closing the year moves the book''s own results to equity');
  perform pg_temp.eq((select amount from accounting.cash_flow_statement(co, '2026-01-01', '2026-12-31', 'IFRS') where code = 'OP-RESULT'), 800.00, 'books: the closing entry is left out of the year''s result');
  perform accounting.fiscal_year_close(fy);
  perform pg_temp.eq((select balance from accounting.journal_line where journal_entry_id = (select closing_entry_id from accounting.fiscal_year where id = fy)
                       and account_id = pg_temp.acc(co, '700000')), 1000.00, 'books: the statutory closing transfers the statutory result only');
end $$;

-- leases and provisions
do $$
declare co bigint := pg_temp.co('Tier Three Leases NV'); lessor bigint := pg_temp.party('Car Lease NV'); cat bigint; l accounting.lease; v_pv numeric; p bigint; x record;
begin
  insert into accounting.asset_category (company_id, name, asset_account_id, accumulated_account_id, expense_account_id, method, duration_months, period)
  values (co, 'Right of use: vehicles', pg_temp.acc(co, '252000'), pg_temp.acc(co, '252900'), pg_temp.acc(co, '630200'), 'linear', 12, 'monthly') returning id into cat;
  insert into accounting.lease (company_id, name, party_id, start_on, months, payment, in_advance, rate, asset_category_id)
  values (co, 'Delivery van', lessor, '2026-01-01', 12, 1000, true, 6, cat) returning * into l;
  perform accounting.lease_confirm(l.id);
  select * into l from accounting.lease where id = l.id;
  select round(sum(1000 / power(1.005, k)), 2) into v_pv from generate_series(0, 11) k;
  perform pg_temp.eq(l.initial_value, v_pv, 'leases: the right of use and the liability at the present value of the payments');
  perform pg_temp.eq((pg_temp.bal(co, '252000'), pg_temp.bal(co, '172000')), (v_pv, -v_pv), 'leases: recognised at the start');
  perform pg_temp.eq((select (sum(principal), min(liability_after), count(*)) from accounting.lease_line where lease_id = l.id), (v_pv, 0.00, 12::bigint),
                     'leases: twelve months repay the liability exactly');
  perform pg_temp.eq((select (state, value, duration_months) from accounting.asset where id = l.asset_id), ('running'::text, v_pv, 12), 'leases: the right of use depreciates over the term');
  perform pg_temp.eq(accounting.lease_post(co, '2026-03-31'), 3, 'leases: three months posted');
  perform pg_temp.eq(pg_temp.bal(co, '172000'), -(select liability_after from accounting.lease_line where lease_id = l.id and sequence = 3), 'leases: the liability follows the schedule');
  perform pg_temp.eq(pg_temp.bal(co, '650000'), (select sum(interest) from accounting.lease_line where lease_id = l.id and sequence <= 3), 'leases: the interest is an expense');
  perform pg_temp.eq(pg_temp.bal(co, '440000'), -3000.00, 'leases: the payments are owed to the lessor');

  p := accounting.provision_recognise(co, 'Customer lawsuit', 5000, '2026-03-31', null, pg_temp.acc(co, '643000'), lessor, 'litigation');
  perform pg_temp.eq(pg_temp.bal(co, '164000'), -5000.00, 'provisions: recognised on the provision account (pack default)');
  perform accounting.provision_adjust(p, 6000, '2026-06-30', 'expert report');
  perform accounting.provision_use(p, 4000, pg_temp.acc(co, '550001'), '2026-09-30', 'settlement paid');
  perform accounting.provision_adjust(p, 0, '2026-12-31', 'case closed');
  select * into x from accounting.provision_register(co, '2026-01-01', '2026-12-31');
  perform pg_temp.eq((x.recognised, x.increased, x.used, x.released, x.closing), (5000.00, 1000.00, 4000.00, 2000.00, 0.00), 'provisions: the register of the year');
  perform pg_temp.eq((select (state, amount) from accounting.provision where id = p), ('settled'::text, 0.00), 'provisions: settled');
  perform pg_temp.eq((pg_temp.bal(co, '164000'), pg_temp.bal(co, '643000')), (0.00, 4000.00), 'provisions: what it cost in the end is the expense');
end $$;

-- consolidation: a subsidiary held at 80 %, an associate at 30 %
do $$
declare p bigint; s bigint; a bigint; r jsonb;
begin
  p := pg_temp.co('Tier Three Holding NV');
  s := pg_temp.co('Tier Three Subsidiary NV', 'be', p);
  a := pg_temp.co('Tier Three Associate NV', 'be', p);
  update core.company set ownership_percent = 80, investment_account_code = '280000' where id = s;
  update core.company set ownership_percent = 30, consolidation_method = 'equity', investment_account_code = '282000' where id = a;
  perform set_config('app.company_ids', concat_ws(',', p, s, a), false);
  perform pg_temp.je(p, '2026-01-01', '[["550001", 5000, 0], ["100000", 0, 5000]]');
  perform pg_temp.je(p, '2026-01-02', '[["280000", 900, 0], ["550001", 0, 900]]');
  perform pg_temp.je(p, '2026-01-02', '[["282000", 600, 0], ["550001", 0, 600]]');
  perform pg_temp.je(s, '2026-01-02', '[["550001", 1000, 0], ["100000", 0, 1000]]');
  perform pg_temp.je(s, '2026-06-30', '[["550001", 500, 0], ["700000", 0, 500]]');
  perform pg_temp.je(a, '2026-01-02', '[["550001", 2000, 0], ["100000", 0, 2000]]');
  perform pg_temp.je(a, '2026-06-30', '[["550001", 300, 0], ["700000", 0, 300]]');
  select jsonb_object_agg(code, consolidated) into r from accounting.consolidated_trial_balance(p, '2026-01-01', '2026-12-31');
  perform pg_temp.eq(((r ->> 'NCI')::numeric, (r ->> 'NCI-RESULT')::numeric), (-300.00, 100.00), 'consolidation: 20 % of the subsidiary''s equity and result belong to the minority');
  perform pg_temp.eq((r ->> 'GOODWILL')::numeric, 100.00, 'consolidation: the 900 paid for 80 % of a capital of 1000 leaves goodwill of 100');
  perform pg_temp.eq(((r ->> '280000')::numeric, (r ->> '282000')::numeric, (r ->> '100000')::numeric), (0.00, 0.00, -5000.00),
                     'consolidation: the investments are eliminated, only the holding''s capital stays');
  perform pg_temp.eq(((r ->> 'ASSOC')::numeric, (r ->> 'ASSOC-RESULT')::numeric, (r ->> 'ASSOC-RESERVES')::numeric), (690.00, -90.00, 0.00),
                     'consolidation: the associate is 30 % of its net assets, with 30 % of its result');
  perform pg_temp.eq((r ->> '700000')::numeric, -500.00, 'consolidation: the associate''s revenue is not added line by line');
  perform pg_temp.eq((select sum(consolidated) from accounting.consolidated_trial_balance(p, '2026-01-01', '2026-12-31')), 0.00, 'consolidation: it balances');
end $$;

-- analytic allocation runs
do $$
declare co bigint := pg_temp.co('Tier Three Analytics NV'); dim bigint; it bigint; sales bigint; ops bigint; rule bigint; run bigint;
begin
  insert into accounting.analytic_dimension (name) values ('Cost centres T3') returning id into dim;
  insert into accounting.analytic_account (dimension_id, name, company_id) values (dim, 'IT', co) returning id into it;
  insert into accounting.analytic_account (dimension_id, name, company_id) values (dim, 'Sales', co) returning id into sales;
  insert into accounting.analytic_account (dimension_id, name, company_id) values (dim, 'Operations', co) returning id into ops;
  perform pg_temp.je(co, '2026-03-15', jsonb_build_array(jsonb_build_array('613500', 1000, 0, jsonb_build_object(it::text, 100)), jsonb_build_array('550001', 0, 1000)));
  insert into accounting.allocation_rule (company_id, name, source_analytic_account_id, targets) values (co, 'IT costs', it, jsonb_build_object(sales::text, 60, ops::text, 50))
  returning id into rule;
  begin
    perform accounting.allocation_rule_run(rule, '2026-01-01', '2026-03-31');
    raise exception 'shares above 100 were accepted';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%do not add up to 100%', true, 'allocation: the shares add up to 100');
  end;
  update accounting.allocation_rule set targets = jsonb_build_object(sales::text, 60, ops::text, 40) where id = rule;
  run := accounting.allocation_rule_run(rule, '2026-01-01', '2026-03-31');
  perform pg_temp.eq((select string_agg(an.name || ' ' || coalesce((select sum(e.amount) from accounting.analytic_entry e where e.account_id = an.id), 0), ', ' order by an.id)
                        from accounting.analytic_account an where an.dimension_id = dim),
                     'IT 0.00, Sales -600.00, Operations -400.00', 'allocation: the IT costs move to sales and operations, 60/40');
  perform pg_temp.eq(pg_temp.bal(co, '613500'), 1000.00, 'allocation: the general ledger does not change');
  begin
    perform accounting.allocation_rule_run(rule, '2026-03-01', '2026-03-31');
    raise exception 'a period was allocated twice';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%already run%', true, 'allocation: a period is allocated once');
  end;
  perform accounting.allocation_run_cancel(run);
  perform pg_temp.eq((select sum(amount) from accounting.analytic_entry where account_id = it), -1000.00, 'allocation: a cancelled run is undone');
end $$;
