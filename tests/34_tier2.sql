\set ON_ERROR_STOP 1
-- Cash flow statement, doubtful receivables, withholding tax, payroll import and vendor bill controls, each in a Belgian
-- company of its own.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
\set be `cat packs/be.json`
create temp table tpack (body jsonb);
insert into tpack values (:'be');
create temp table tk (key text primary key, id bigint);

create or replace function pg_temp.co(p_name text) returns bigint language plpgsql as $$
declare v bigint;
begin
  v := core.company_open(p_name, 'BE');
  perform accounting.load_pack(v, (select body from tpack));
  perform set_config('app.company_ids', v::text, false);
  return v;
end $$;
create or replace function pg_temp.acc(p_co bigint, p_code text) returns bigint language sql as
$$ select id from accounting.account where company_id = p_co and code = p_code $$;
create or replace function pg_temp.bal(p_co bigint, p_code text, p_to date default null) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
   where l.account_id = pg_temp.acc(p_co, p_code) and (p_to is null or l.date <= p_to)
$$;
create or replace function pg_temp.je(p_co bigint, p_date date, p_lines jsonb) returns bigint language plpgsql as $$
declare v_id bigint; x jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date)
  values (p_co, (select id from accounting.journal where company_id = p_co and code = 'MISC'), 'entry', p_date) returning id into v_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    insert into accounting.journal_line (journal_entry_id, kind, account_id, debit, credit)
    values (v_id, 'entry', pg_temp.acc(p_co, x ->> 0), (x ->> 1)::numeric, (x ->> 2)::numeric);
  end loop;
  perform accounting.journal_entry_post(v_id);
  return v_id;
end $$;
-- a draft invoice or bill with one line; p_taxes are tax codes
create or replace function pg_temp.doc(p_co bigint, p_type text, p_party bigint, p_date date, p_account text, p_amount numeric, p_taxes text[], p_ref text default null)
returns bigint language plpgsql as $$
declare v_id bigint;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref)
  values (p_co, (select id from accounting.journal where company_id = p_co and type = case when p_type like 'customer_%' then 'sale' else 'purchase' end order by id limit 1),
          p_type, p_party, p_date, p_date, p_ref) returning id into v_id;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (v_id, 'product', 'Line', pg_temp.acc(p_co, p_account), 1, p_amount,
          case when p_taxes is null then null else array(select id from accounting.tax where company_id = p_co and code = any(p_taxes)) end);
  return v_id;
end $$;
create or replace function pg_temp.party(p_name text, p_customer boolean default true) returns bigint language sql as $$
  insert into core.party (name, is_customer, is_supplier, country_id) values (p_name, p_customer, not p_customer, (select id from core.country where code = 'BE')) returning id
$$;

-- cash flow statement
do $$
declare co bigint := pg_temp.co('Cash Flow NV'); cust bigint := pg_temp.party('Cash Flow Customer'); sup bigint := pg_temp.party('Cash Flow Supplier', false);
        inv bigint; bill bigint; cf jsonb;
begin
  perform pg_temp.je(co, '2026-01-05', '[["550001", 10000, 0], ["100000", 0, 10000]]');      -- capital paid in
  perform pg_temp.je(co, '2026-01-10', '[["550001", 4000, 0], ["173000", 0, 4000]]');        -- bank loan
  perform pg_temp.je(co, '2026-02-01', '[["230000", 3000, 0], ["550001", 0, 3000]]');        -- a machine
  inv := pg_temp.doc(co, 'customer_invoice', cust, '2026-03-01', '700000', 5000, array['vat_sale_21']);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.je(co, '2026-03-20', '[["550001", 2000, 0], ["400000", 0, 2000]]');        -- part of it paid
  bill := pg_temp.doc(co, 'vendor_bill', sup, '2026-04-01', '613000', 1000, array['vat_purchase_21_services'], 'CF-1');
  perform accounting.journal_entry_post(bill);
  perform pg_temp.je(co, '2026-12-31', '[["630200", 600, 0], ["230900", 0, 600]]');          -- depreciation
  select jsonb_object_agg(code, amount) into cf from accounting.cash_flow_statement(co, '2026-01-01', '2026-12-31');
  perform pg_temp.eq((cf ->> 'OP-RESULT')::numeric, 3400.00, 'cash flow: result 5000 - 1000 - 600');
  perform pg_temp.eq((cf ->> 'OP-DEPR')::numeric, 600.00, 'cash flow: depreciation added back');
  perform pg_temp.eq((cf ->> 'OP-RECEIVABLES')::numeric, -4050.00, 'cash flow: receivables rose by what is still due (6050 - 2000)');
  perform pg_temp.eq((cf ->> 'OP-PAYABLES')::numeric, 1210.00, 'cash flow: the unpaid bill');
  perform pg_temp.eq((cf ->> 'OP-OTHER')::numeric, 840.00, 'cash flow: VAT owed less VAT recoverable');
  perform pg_temp.eq((cf ->> 'OPERATING')::numeric, 2000.00, 'cash flow: operating = what customers paid');
  perform pg_temp.eq((cf ->> 'INVESTING')::numeric, -3000.00, 'cash flow: investing = the machine bought');
  perform pg_temp.eq(((cf ->> 'FIN-EQUITY')::numeric, (cf ->> 'FIN-DEBT')::numeric), (10000.00, 4000.00), 'cash flow: capital and the loan');
  perform pg_temp.eq(((cf ->> 'NET-CHANGE')::numeric, (cf ->> 'CASH-OPENING')::numeric, (cf ->> 'CASH-CLOSING')::numeric), (13000.00, 0.00, 13000.00),
                     'cash flow: net change equals the bank balance');
  perform pg_temp.eq((cf ->> 'CHECK')::numeric, 0.00, 'cash flow: it reconciles');
  -- a short-term loan tagged as financing moves out of working capital
  insert into accounting.account (company_id, code, name, type, tags) values (co, '439100', 'Short-term loan', 'current_liability', '{cf_financing}');
  perform pg_temp.je(co, '2026-06-30', '[["550001", 500, 0], ["439100", 0, 500]]');
  select jsonb_object_agg(code, amount) into cf from accounting.cash_flow_statement(co, '2026-01-01', '2026-12-31');
  perform pg_temp.eq(((cf ->> 'OP-OTHER')::numeric, (cf ->> 'FIN-DEBT')::numeric, (cf ->> 'CHECK')::numeric), (840.00, 4500.00, 0.00),
                     'cash flow: an account tagged cf_financing is financing whatever its type');
  perform pg_temp.eq((select amount from accounting.cash_flow_statement(co, '2026-07-01', '2026-12-31') where code = 'CASH-OPENING'), 13500.00,
                     'cash flow: a later period opens with the cash at its start');
end $$;

-- doubtful receivables
do $$
declare co bigint := pg_temp.co('Doubtful Debts NV'); cust bigint := pg_temp.party('Slow Payer SRL'); i1 bigint; i2 bigint; i3 bigint; r jsonb;
begin
  begin
    perform accounting.bad_debt_provision(co, '2026-06-30');
    raise exception 'a provision without rules was made';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%no bad debt rules%', true, 'bad debts: rules are needed first');
  end;
  insert into accounting.bad_debt_rule (company_id, days_overdue, percent) values (co, 90, 50), (co, 180, 100);
  i1 := pg_temp.doc(co, 'customer_invoice', cust, '2025-12-31', '700000', 1000, array['vat_sale_21']); perform accounting.journal_entry_post(i1);
  i2 := pg_temp.doc(co, 'customer_invoice', cust, '2026-04-01', '700000', 500, array['vat_sale_21']); perform accounting.journal_entry_post(i2);
  i3 := pg_temp.doc(co, 'customer_invoice', cust, '2026-06-15', '700000', 800, array['vat_sale_21']); perform accounting.journal_entry_post(i3);
  perform pg_temp.eq((select string_agg(entry_name || ' ' || days_overdue || 'd ' || base || ' x ' || percent || '% = ' || provision, '; ' order by due_on)
                        from accounting.bad_debt_assessment(co, '2026-06-30')),
                     (select name from accounting.journal_entry where id = i1) || ' 181d 1000.00 x 100% = 1000.00; ' || (select name from accounting.journal_entry where id = i2) || ' 90d 500.00 x 50% = 250.00',
                     'bad debts: each overdue invoice at its rate, on the amount without VAT; the recent one is not doubtful');
  r := accounting.bad_debt_provision(co, '2026-06-30');
  perform pg_temp.eq(((r ->> 'target')::numeric, (r ->> 'adjustment')::numeric), (1250.00, 1250.00), 'bad debts: the provision is made');
  perform pg_temp.eq((pg_temp.bal(co, '634000'), pg_temp.bal(co, '409000')), (1250.00, -1250.00), 'bad debts: charged to write-downs, held on the contra account');
  perform pg_temp.eq((accounting.bad_debt_provision(co, '2026-06-30') ->> 'journal_entry_id'), null, 'bad debts: run again, nothing to adjust');
  perform accounting.bad_debt_write_off(i1, '2026-07-15', 'customer bankrupt');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = i1), 'paid', 'bad debts: the written-off invoice is settled');
  perform pg_temp.eq(pg_temp.bal(co, '642000'), 1210.00, 'bad debts: the open amount is a loss');
  r := accounting.bad_debt_provision(co, '2026-07-31');
  perform pg_temp.eq(((r ->> 'target')::numeric, (r ->> 'adjustment')::numeric), (250.00, -1000.00), 'bad debts: the provision for the written-off invoice is released');
  perform pg_temp.eq((pg_temp.bal(co, '634100'), pg_temp.bal(co, '409000')), (-1000.00, -250.00), 'bad debts: the release is credited to reversals');
end $$;

-- withholding tax
do $$
declare co bigint := pg_temp.co('Withholding NV'); sup bigint := pg_temp.party('Freelance Designer', false); wht bigint; b1 bigint; b2 bigint; x record;
begin
  insert into accounting.tax (company_id, name, code, usage, amount, is_withholding) values (co, 'Withholding 15%', 'wht_15', 'purchase', -15, true) returning id into wht;
  insert into accounting.tax_distribution (tax_id, document_type, account_id) values (wht, 'invoice', pg_temp.acc(co, '453000')), (wht, 'refund', pg_temp.acc(co, '453000'));
  begin
    insert into accounting.tax (company_id, name, usage, amount, is_withholding) values (co, 'Wrong', 'purchase', 15, true);
    raise exception 'a positive withholding rate was accepted';
  exception when check_violation then
    perform pg_temp.eq(true, true, 'withholding: the rate is negative');
  end;
  insert into accounting.party_terms (party_id, company_id, withholding_tax_id) values (sup, co, wht);
  b1 := pg_temp.doc(co, 'vendor_bill', sup, '2026-05-10', '613000', 1000, null, 'WH-1');
  perform accounting.journal_entry_post(b1);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = b1), 1060.00, 'withholding: the vendor''s default tax is added to the default VAT: 1000 + 210 - 150');
  b2 := pg_temp.doc(co, 'vendor_bill', sup, '2026-06-10', '613000', 2000, array['vat_purchase_21_services', 'wht_15'], 'WH-2');
  perform accounting.journal_entry_post(b2);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = b2), 2120.00, 'withholding: with VAT, 2000 + 420 - 300');
  perform pg_temp.eq(pg_temp.bal(co, '453000'), -450.00, 'withholding: what is kept back is owed to the tax authority');
  select * into x from accounting.withholding_report(co, '2026-01-01', '2026-12-31');
  perform pg_temp.eq((x.party_name, x.documents, x.base, x.withheld, x.usage), ('Freelance Designer'::text, 2, 3000.00, 450.00, 'purchase'::text), 'withholding: the report per supplier');
end $$;

-- payroll import
do $$
declare co bigint := pg_temp.co('Payroll NV'); a bigint; b bigint; run bigint; e bigint; v_lines jsonb;
begin
  insert into hr.employee (company_id, name, badge_code, party_id) values (co, 'An Peeters', 'PAY-A', pg_temp.party('An Peeters')) returning id into a;
  insert into hr.employee (company_id, name, badge_code, party_id) values (co, 'Bart Claes', 'PAY-B', pg_temp.party('Bart Claes')) returning id into b;
  v_lines := '[{"badge_code": "PAY-A", "gross": 4000, "employer_contributions": 1000, "employee_contributions": 523, "income_tax": 900, "other_deductions": 50, "net_pay": 2527},
               {"badge_code": "PAY-B", "gross": 3000, "employer_contributions": 750, "employee_contributions": 392.10, "income_tax": 600, "net_pay": 2007.90}]';
  begin
    perform accounting.payroll_import(co, '2026-05-01', '2026-05-31', '[{"badge_code": "PAY-A", "gross": 4000, "income_tax": 900, "net_pay": 3000}]');
    raise exception 'a payroll line that does not add up was accepted';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%line 1 (An Peeters): net pay is not gross less%', true, 'payroll: a line that does not add up is refused, naming the employee');
  end;
  begin
    perform accounting.payroll_import(co, '2026-05-01', '2026-05-31', '[{"badge_code": "NOBODY", "gross": 1, "net_pay": 1}]');
    raise exception 'an unknown employee was accepted';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%line 1: no employee NOBODY%', true, 'payroll: an unknown employee is refused');
  end;
  run := accounting.payroll_import(co, '2026-05-01', '2026-05-31', v_lines, null, 'SD Worx 2026-05');
  perform pg_temp.eq((select count(*) from accounting.payroll_line where payroll_run_id = run), 2::bigint, 'payroll: two employees imported');
  e := accounting.payroll_post(run);
  perform pg_temp.eq((select date from accounting.journal_entry where id = e), '2026-05-31'::date, 'payroll: posted at the end of the period');
  perform pg_temp.eq((pg_temp.bal(co, '620200'), pg_temp.bal(co, '621000')), (7000.00, 1750.00), 'payroll: gross pay and employer contributions are expenses');
  perform pg_temp.eq((pg_temp.bal(co, '454000'), pg_temp.bal(co, '453000')), (-2665.10, -1500.00), 'payroll: social security (both shares) and the tax withheld are owed');
  perform pg_temp.eq(pg_temp.bal(co, '455000'), -4584.90, 'payroll: net pay and other deductions are owed');
  perform pg_temp.eq((select credit from accounting.journal_line where journal_entry_id = e and name = 'Net pay'), 4534.90, 'payroll: net pay owed in total');
  perform pg_temp.eq((select count(*) from accounting.journal_line l where l.journal_entry_id = e and (l.party_id is not null or l.name ~ '(Peeters|Claes)')), 0::bigint,
                     'payroll: no journal line names an employee (salaries stay in the private payroll lines)');
  perform pg_temp.eq((select string_agg(e.name || ' ' || l.net_pay, ', ' order by e.name) from accounting.payroll_line l join hr.employee e on e.id = l.employee_id where l.payroll_run_id = run),
                     'An Peeters 2527.00, Bart Claes 2007.90', 'payroll: the payroll lines keep each employee''s pay');
  begin
    perform accounting.payroll_import(co, '2026-05-01', '2026-05-31', v_lines, null, 'SD Worx 2026-05');
    raise exception 'the same payroll was imported twice';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%already imported%', true, 'payroll: the same run is not imported twice');
  end;
  perform accounting.payroll_cancel(run);
  perform pg_temp.eq((pg_temp.bal(co, '620200'), (select state from accounting.payroll_run where id = run)), (0.00, 'cancelled'::text), 'payroll: a cancelled run is reversed');
  run := accounting.payroll_import(co, '2026-05-01', '2026-05-31', v_lines, null, 'SD Worx 2026-05');
  perform accounting.payroll_post(run);
  perform pg_temp.eq(pg_temp.bal(co, '620200'), 7000.00, 'payroll: and the corrected run is imported again');
end $$;

-- vendor bill controls
do $$
declare co bigint := pg_temp.co('Bill Controls NV'); sup bigint := pg_temp.party('Office Supplies BV', false); b bigint; b2 bigint; u bigint; cat bigint; prod bigint; po bigint; t bigint;
begin
  update core.company set settings = settings || '{"bill_approval_threshold": "1000", "bill_price_tolerance_percent": "5", "bill_quantity_tolerance_percent": "0"}' where id = co;
  -- approval
  b := pg_temp.doc(co, 'vendor_bill', sup, '2026-05-01', '612500', 900, array['vat_purchase_21_goods'], 'OS-100');
  perform pg_temp.eq((select string_agg(code, ',') from accounting.journal_entry_blockers(array[b])), 'approval_required', 'controls: a bill of 1089 needs approval');
  begin
    perform accounting.journal_entry_post(b);
    raise exception 'an unapproved bill was posted';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%needs approval%', true, 'controls: it cannot be posted before');
  end;
  perform accounting.journal_entry_approve(b);
  perform pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[b])), 0::bigint, 'controls: approved, it can be posted');
  update accounting.journal_line set unit_price = 950 where journal_entry_id = b and kind = 'product';
  perform pg_temp.eq((select string_agg(code || ': ' || hint, ',') from accounting.journal_entry_blockers(array[b])), 'approval_required: The bill changed since it was approved: approve it again.',
                     'controls: a bill changed after approval needs approving again');
  perform accounting.journal_entry_approve(b);
  perform accounting.journal_entry_post(b);
  perform pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[pg_temp.doc(co, 'vendor_bill', sup, '2026-05-02', '612500', 100, '{}', 'OS-101')])), 0::bigint,
                     'controls: below the threshold no approval is needed');
  -- segregation of duties: the person who entered it does not approve it
  insert into core.app_user (login, party_id, kind, company_id) values ('clerk@billcontrols.test', pg_temp.party('Clerk'), 'internal', co) returning id into u;
  insert into core.user_role select u, id from core.role where code = 'accountant';
  insert into core.user_company (user_id, company_id) values (u, co);
  perform set_config('app.user_id', u::text, true);
  b2 := pg_temp.doc(co, 'vendor_bill', sup, '2026-05-03', '612500', 2000, '{}', 'OS-102');
  begin
    perform accounting.journal_entry_approve(b2);
    raise exception 'the author approved their own bill';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%someone else approves it%', true, 'controls: the person who entered a bill does not approve it');
  end;
  perform set_config('app.user_id', '1', true);
  perform accounting.journal_entry_approve(b2);
  perform pg_temp.eq((select approved_by from accounting.journal_entry where id = b2), 1::bigint, 'controls: someone else does');
  -- the same invoice number from the same vendor
  b2 := pg_temp.doc(co, 'vendor_bill', sup, '2026-05-04', '612500', 100, '{}', 'os 100');
  perform pg_temp.eq((select message from accounting.journal_entry_blockers(array[b2]) where code = 'duplicate_bill'),
                     (select name from accounting.journal_entry where id = b) || ' already has invoice os 100 from this vendor', 'controls: an invoice number the vendor already used is stopped');
  perform pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[pg_temp.doc(co, 'vendor_bill', pg_temp.party('Another Vendor', false), '2026-05-04', '612500', 100, '{}', 'OS-100')])),
                     0::bigint, 'controls: another vendor may use the same number');
  -- three-way match
  insert into catalog.category (name, costing_method) values ('Bill controls', 'average') returning id into cat;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id) values ('Toner', 'goods', true, cat, (select id from core.unit where name = 'Unit')) returning id into prod;
  insert into inventory.warehouse (company_id, name, code) values (co, 'Bill controls', 'BC');
  insert into purchasing.purchase_order (company_id, party_id) values (co, sup) returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids) values (po, (select id from catalog.variant where product_id = prod), 10, 50, '{}');
  perform purchasing.order_confirm(po);
  select id into t from inventory.transfer where group_key = 'purchasing.purchase_order:' || po;
  update inventory.movement_line ml set quantity = 6, picked = true from inventory.movement m where m.id = ml.movement_id and m.transfer_id = t;
  perform inventory.transfer_validate(t);
  b2 := purchasing.order_create_bill(po, 'OS-200', '2026-05-10', false);
  perform pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[b2])), 0::bigint, 'controls: a bill for what was received, at the order price, passes');
  update accounting.journal_line set quantity = 8 where journal_entry_id = b2 and kind = 'product';
  perform pg_temp.eq((select message from accounting.journal_entry_blockers(array[b2]) where code = 'over_billed'), 'Toner: 8 billed on the order, received 6',
                     'controls: billing more than was received is stopped');
  update accounting.journal_line set quantity = 6, unit_price = 52 where journal_entry_id = b2 and kind = 'product';
  perform pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[b2])), 0::bigint, 'controls: 4% above the order price is within the tolerance');
  update accounting.journal_line set unit_price = 53 where journal_entry_id = b2 and kind = 'product';
  perform pg_temp.eq((select message from accounting.journal_entry_blockers(array[b2]) where code = 'price_above_order'), 'Toner: billed at 53.0000, ordered at 50.0000',
                     'controls: 6% above it is stopped');
end $$;
