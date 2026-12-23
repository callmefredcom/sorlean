\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;

-- accounts of this test (codes prefixed C so they never collide with other tests)
insert into accounting.account (company_id, code, name, type) values
 (1,'C230000','Test equipment - cost','fixed_asset'), (1,'C230900','Test equipment - accumulated depreciation','fixed_asset'),
 (1,'C630000','Test depreciation','depreciation'), (1,'C763000','Test gain on disposal','other_income'), (1,'C663000','Test loss on disposal','other_expense'),
 (1,'C490000','Test prepaid expenses','prepaid_expense'), (1,'C493000','Test deferred income','current_liability'),
 (1,'C610000','Test services','expense'), (1,'C700100','Test service revenue','income');
create or replace function pg_temp.acc(p_code text) returns bigint language sql as $$ select id from accounting.account where company_id = 1 and code = p_code $$;
create or replace function pg_temp.bal(p_code text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.account_id = pg_temp.acc(p_code) $$;

-- schedules, as a pure function
select pg_temp.eq((select string_agg(line_amount::text, ' ' order by line_no) from accounting.depreciation_schedule(12000, '2025-07-01', 'linear', 36, null, 'yearly', true)),
                  '2016.44 4000.00 4000.00 1983.56', 'linear yearly prorata: first year by days (184/365), last year the remainder');
select pg_temp.eq((select max(line_date) from accounting.depreciation_schedule(12000, '2025-07-01', 'linear', 36, null, 'yearly', true)), date '2028-12-31', 'linear yearly: lines dated 31 December');
select pg_temp.eq((select string_agg(line_amount::text, ' ' order by line_no) from accounting.depreciation_schedule(12000, '2026-03-16', 'linear', 12, null, 'monthly', true) where line_no in (1, 2, 13)),
                  '516.13 1000.00 483.87', 'linear monthly prorata: first month 16/31, then 1000, 13th month the remainder');
select pg_temp.eq((select count(*) || '/' || min(line_amount) || '/' || max(line_amount) || '/' || min(line_date) from accounting.depreciation_schedule(1200, '2026-03-16', 'linear', 12, null, 'monthly', false)),
                  '12/100.00/100.00/2026-03-31', 'linear monthly without prorata: full first month');
select pg_temp.eq((select string_agg(line_amount::text, ' ' order by line_no) from accounting.depreciation_schedule(10000, '2026-05-10', 'degressive', 60, 40, 'yearly', false)),
                  '4000.00 2400.00 1440.00 1080.00 1080.00', 'degressive 40% switches to linear in year 4 (2160 over 2 years > 864)');
select pg_temp.eq((select sum(line_amount) || '/' || count(*) || '/' || max(line_date) from accounting.depreciation_schedule(10000, '2026-05-10', 'degressive', 60, 40, 'monthly', true)),
                  '10000.00/61/2031-05-31', 'degressive monthly prorata: sums to the base over 61 month-ends');

-- fixed assets end to end
do $$
declare cat bigint; dcat bigint; bill bigint; ln bigint; a bigint; a2 bigint; a3 bigint; n int; e bigint; v_lock date; r record;
begin
  select books_locked_until into v_lock from core.company where id = 1;
  insert into accounting.asset_category (company_id, name, asset_account_id, accumulated_account_id, expense_account_id, gain_account_id, loss_account_id, method, duration_months, period, uses_prorata)
  values (1, 'Test equipment', pg_temp.acc('C230000'), pg_temp.acc('C230900'), pg_temp.acc('C630000'), pg_temp.acc('C763000'), pg_temp.acc('C663000'), 'linear', 36, 'monthly', false)
  returning id into cat;
  -- a bill booked on the purchases account becomes an asset
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (2, 'vendor_bill', 11, '2026-01-15', '2026-01-15', 1) returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (bill, 'product', 'Test forklift', 1, 3600, '{2}', 4) returning id into ln;
  begin
    perform accounting.asset_from_bill_line(ln, cat);
    raise exception 'asset from a draft bill';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'not_a_bill_line', 'draft bill line refused');
  end;
  perform accounting.journal_entry_post(bill);
  a := accounting.asset_from_bill_line(ln, cat);
  select * into r from accounting.asset where id = a;
  perform pg_temp.eq(r.value || '/' || r.acquired_on || '/' || r.party_id || '/' || r.state, '3600.00/2026-01-15/11/draft', 'asset from bill line: net value, date, vendor, draft');
  begin
    perform accounting.asset_from_bill_line(ln, cat);
    raise exception 'second asset from the same line';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'asset_exists', 'one asset per bill line');
  end;
  begin
    update accounting.asset set state = 'running' where id = a;
    raise exception 'state set directly';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'action_only', 'asset state is action-only');
  end;
  n := accounting.asset_confirm(a);
  perform pg_temp.eq(n, 36, 'confirm builds 36 monthly lines');
  perform pg_temp.eq((select count(*) filter (where amount = 100) || '/' || min(date) || '/' || max(book_value) from accounting.asset_depreciation where asset_id = a), '36/2026-01-31/3500.00', 'schedule: 100 a month from January, book value after each line');
  perform pg_temp.eq(pg_temp.bal('C230000'), 3600.00, 'bill line moved to the asset account');

  -- lock date: lines dated in the locked period are caught up on the first open day
  update core.company set books_locked_until = '2026-03-31' where id = 1;
  n := accounting.asset_post_depreciation(1, '2026-06-30');
  perform pg_temp.eq(n, 6, 'six months posted');
  perform pg_temp.eq((select min(m.date) || '/' || count(*) filter (where m.date <= '2026-03-31') from accounting.asset_depreciation d join accounting.journal_entry m on m.id = d.journal_entry_id where d.asset_id = a),
                     '2026-04-01/0', 'nothing posted in the locked period');
  perform pg_temp.eq(accounting.asset_post_depreciation(1, '2026-06-30'), 0, 'running again posts nothing (idempotent)');
  perform pg_temp.eq((select count(distinct journal_entry_id) from accounting.asset_depreciation where asset_id = a), 6::bigint, 'one entry per line, no double posting');
  perform pg_temp.eq(pg_temp.bal('C230900'), -600.00, 'accumulated depreciation credited');
  select * into r from accounting.asset_register(1, '2026-06-30') where asset_id = a;
  perform pg_temp.eq(r.gross_value || '/' || r.accumulated_depreciation || '/' || r.book_value, '3600.00/600.00/3000.00', 'register: gross, accumulated, net book value');
  perform pg_temp.eq((select book_value from accounting.asset_register(1, '2026-06-30') where level = 'category' and category_id = cat), 3000.00, 'register: category subtotal');
  begin
    perform accounting.asset_dispose(a, '2026-03-15', 0);
    raise exception 'disposal in a locked period';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'period_locked', 'disposal refused in the locked period');
  end;
  update core.company set books_locked_until = v_lock where id = 1;

  -- sale at a gain: July posted, August charged for 15 of 31 days (48.39), then removed from the books
  e := accounting.asset_dispose(a, '2026-08-15', 3000, 10);
  perform pg_temp.eq((select state || '/' || disposed_on from accounting.asset where id = a), 'sold/2026-08-15', 'asset sold');
  perform pg_temp.eq((select amount from accounting.asset_depreciation where asset_id = a and date = '2026-08-15'), 48.39, 'disposal month charged by days');
  perform pg_temp.eq((select count(*) from accounting.asset_depreciation where asset_id = a and journal_entry_id is null), 0::bigint, 'later lines dropped');
  perform pg_temp.eq((select sum(debit) || '/' || sum(credit) from accounting.journal_line where journal_entry_id = e), '3748.39/3748.39', 'disposal entry balanced');
  perform pg_temp.eq((select credit from accounting.journal_line where journal_entry_id = e and account_id = pg_temp.acc('C763000')), 148.39, 'gain = 3000 - (3600 - 748.39)');
  perform pg_temp.eq((select debit::numeric(16,2) || '/' || party_id from accounting.journal_line where journal_entry_id = e and account_id = 1), '3000.00/10', 'sale price receivable from the buyer');
  perform pg_temp.eq(pg_temp.bal('C230000') || '/' || pg_temp.bal('C230900'), '0.00/0.00', 'gross value and accumulated depreciation cleared');
  perform pg_temp.eq((select count(*) from accounting.asset_register(1, '2026-09-01') where asset_id = a), 0::bigint, 'sold asset leaves the register');

  -- scrapped at a loss: no price, the net book value is lost
  insert into accounting.asset (company_id, name, category_id, acquired_on, value) values (1, 'Test printer', cat, '2026-01-01', 1200) returning id into a2;
  perform accounting.asset_confirm(a2);
  e := accounting.asset_dispose(a2, '2026-02-28');
  perform pg_temp.eq((select debit from accounting.journal_line where journal_entry_id = e and account_id = pg_temp.acc('C663000')), 1133.34, 'loss = 1200 - two months (33.33 x 2)');
  perform pg_temp.eq((select state from accounting.asset where id = a2), 'disposed', 'asset disposed');

  -- per-asset override: degressive on a monthly linear category
  insert into accounting.asset (company_id, name, category_id, acquired_on, value, salvage_value, method, duration_months, degressive_rate)
  values (1, 'Test press', cat, '2026-01-01', 11000, 1000, 'degressive', 60, 40) returning id into a3;
  perform accounting.asset_confirm(a3);
  perform pg_temp.eq((select sum(amount) || '/' || count(*) || '/' || min(book_value) from accounting.asset_depreciation where asset_id = a3), '10000.00/60/1000.00', 'override: degressive monthly, salvage value never depreciated');
  perform pg_temp.eq((select sum(amount) from accounting.asset_depreciation where asset_id = a3 and date < '2027-01-01'), 4000.00, 'first year 40% of the depreciable base');
end $$;

-- deferrals
do $$
declare bill bigint; ln bigint; inv bigint; ln2 bigint; f bigint; f2 bigint; n int;
begin
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (2, 'vendor_bill', 11, '2027-01-10', '2027-01-10', 1) returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (bill, 'product', 'Test insurance 2027', 1, 1200, '{}', pg_temp.acc('C610000')) returning id into ln;
  perform accounting.journal_entry_post(bill);
  f := accounting.deferral_from_line(ln, '2027-01-01', '2027-12-31', pg_temp.acc('C490000'));
  perform pg_temp.eq((select kind || '/' || state || '/' || amount from accounting.deferral where id = f), 'expense/running/1200.00', 'prepaid expense deferral running');
  perform pg_temp.eq((select count(*) || '/' || sum(amount) from accounting.deferral_line where deferral_id = f), '12/1200.00', 'twelve monthly lines sum to the total');
  perform pg_temp.eq((select amount from accounting.deferral_line where deferral_id = f and sequence = 1), 101.92, 'January = 1200 x 31/365');
  perform pg_temp.eq(pg_temp.bal('C490000'), 1200.00, 'amount parked on the prepaid account');
  begin
    perform accounting.deferral_from_line(ln, '2027-01-01', '2027-12-31', pg_temp.acc('C490000'));
    raise exception 'line deferred twice';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'deferral_exists', 'a line is deferred once');
  end;
  n := accounting.deferral_post(1, '2027-06-30');
  perform pg_temp.eq(n, 6, 'six months recognised');
  perform pg_temp.eq(accounting.deferral_post(1, '2027-06-30'), 0, 'recognition is not posted twice');
  perform accounting.deferral_post(1, '2027-12-31');
  perform pg_temp.eq((select state from accounting.deferral where id = f), 'done', 'fully recognised deferral is done');
  perform pg_temp.eq(pg_temp.bal('C490000') || '/' || pg_temp.bal('C610000'), '0.00/1200.00', 'prepaid account cleared, expense recognised in full');

  -- deferred revenue over 89 days
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (1, 'customer_invoice', 10, '2027-02-15', '2027-02-15', 1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (inv, 'product', 'Test support contract', 1, 900, '{}', pg_temp.acc('C700100')) returning id into ln2;
  perform accounting.journal_entry_post(inv);
  f2 := accounting.deferral_from_line(ln2, '2027-02-15', '2027-05-14', pg_temp.acc('C493000'));
  perform pg_temp.eq((select kind from accounting.deferral where id = f2), 'revenue', 'income line gives deferred revenue');
  perform pg_temp.eq((select string_agg(amount::text, ' ' order by sequence) from accounting.deferral_line where deferral_id = f2), '141.57 313.48 303.37 141.58', 'revenue recognised by days per month');
  perform pg_temp.eq(pg_temp.bal('C493000'), -900.00, 'deferred income credited');
end $$;

-- budgets
do $$
declare b bigint; b2 bigint; cat bigint; prod bigint; po bigint; dim bigint; an bigint; bill bigint; r record;
begin
  insert into accounting.analytic_dimension (name) values ('Test budget dimension') returning id into dim;
  insert into accounting.analytic_account (dimension_id, name, company_id) values (dim, 'Test workshop', 1) returning id into an;
  -- a bill split 50 % to the workshop, deferred over 2027 like the one above
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (2, 'vendor_bill', 11, '2027-01-12', '2027-01-12', 1) returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id, analytic_distribution)
  values (bill, 'product', 'Test maintenance 2027', 1, 730, '{}', pg_temp.acc('C610000'), jsonb_build_object(an::text, 50));
  perform accounting.journal_entry_post(bill);
  perform accounting.deferral_from_line((select id from accounting.journal_line where journal_entry_id = bill and kind = 'product'), '2027-01-01', '2027-12-31', pg_temp.acc('C490000'));
  perform accounting.deferral_post(1, '2027-12-31');
  -- a confirmed purchase order not billed yet, planned in March, on a product whose category books to C610000
  insert into catalog.category (name) values ('Test services') returning id into cat;
  insert into accounting.category_account (category_id, company_id, expense_account_id) values (cat, 1, pg_temp.acc('C610000'));
  insert into catalog.product (name, kind, category_id, unit_id) values ('Test maintenance visit', 'service', cat, 1) returning id into prod;
  insert into purchasing.purchase_order (party_id, planned_at) values (11, '2027-03-10') returning id into po;
  insert into purchasing.purchase_order_line (order_id, variant_id, quantity, unit_price, tax_ids)
  values (po, (select id from catalog.variant where product_id = prod), 2, 250, '{}');
  perform purchasing.order_confirm(po);

  insert into accounting.budget (company_id, name, starts_on, ends_on) values (1, 'Test budget 2027', '2027-01-01', '2027-12-31') returning id into b;
  insert into accounting.budget_line (budget_id, account_id, month, amount) values (b, pg_temp.acc('C610000'), '2027-03-01', 300);
  insert into accounting.budget_line (budget_id, account_code_prefix, month, amount) values (b, 'C70', '2027-03-01', 400);
  insert into accounting.budget_line (budget_id, account_id, analytic_account_id, month, amount) values (b, pg_temp.acc('C610000'), an, '2027-03-01', 40);
  perform pg_temp.eq(accounting.budget_approve(b), 3, 'budget approved with 3 lines');
  begin
    update accounting.budget_line set amount = 1 where budget_id = b;
    raise exception 'approved line changed';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'budget_approved', 'approved budget lines are frozen');
  end;
  insert into accounting.budget (company_id, name, starts_on, ends_on) values (1, 'Empty', '2027-01-01', '2027-12-31') returning id into b2;
  begin
    perform accounting.budget_approve(b2);
    raise exception 'empty budget approved';
  exception when sqlstate 'ERP01' then perform pg_temp.eq(split_part(sqlerrm, ':', 1), 'budget_empty', 'an empty budget cannot be approved');
  end;

  -- March 2027 on C610000: 1200 x 31/365 + 730 x 31/365 = 101.92 + 62.00
  select * into r from accounting.budget_vs_actual(b, '2027-12-31') where account_id = pg_temp.acc('C610000') and analytic_account_id is null;
  perform pg_temp.eq(r.actual || '/' || r.variance || '/' || r.variance_percent, '163.92/-136.08/-45.36', 'expense actual, variance and variance %');
  perform pg_temp.eq(r.committed, 500.00, 'committed: confirmed PO not billed, planned in the month');
  select * into r from accounting.budget_vs_actual(b, '2027-12-31') where account_code_prefix = 'C70';
  perform pg_temp.eq(r.actual || '/' || r.variance || '/' || r.committed, '313.48/-86.52/0', 'revenue by code prefix, positive, no commitment');
  select * into r from accounting.budget_vs_actual(b, '2027-12-31') where analytic_account_id = an;
  perform pg_temp.eq(r.actual || '/' || r.variance, '31.00/-9.00', 'analytic line counts only the analytic share (50 % of 62.00)');
  perform pg_temp.eq((select actual from accounting.budget_vs_actual(b, '2027-03-15') where account_id = pg_temp.acc('C610000') and analytic_account_id is null), 0.00, 'actuals stop at the as-of date');
end $$;

select pg_temp.eq((select count(*) from core.job where name in ('accounting.asset_depreciation', 'accounting.deferral_recognition') and schedule = '1 month'), 2::bigint, 'monthly jobs registered');
select pg_temp.eq((select sum(debit) - sum(credit) from accounting.trial_balance(1, '2025-01-01', '2027-12-31')), 0.00, 'ledger still balanced');

-- schedules are written by their actions only: a posted depreciation or recognition line stays posted, so nothing is booked twice
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text;
begin
  begin execute p_sql; exception when sqlstate 'ERP01' then get stacked diagnostics v_detail = pg_exception_detail;
    if v_detail = p_code then raise notice 'ok  %', msg; return; end if;
    raise exception 'ASSERT % : failed with %, expected %', msg, v_detail, p_code;
  end;
  raise exception 'ASSERT % : did not fail (expected %)', msg, p_code;
end $$;
insert into accounting.account (company_id, code, name, type) values
 (1,'C231000','Test tools - cost','fixed_asset'), (1,'C231900','Test tools - accumulated depreciation','fixed_asset'), (1,'C631000','Test tools depreciation','depreciation'),
 (1,'C491000','Test prepaid licences','prepaid_expense'), (1,'C611000','Test licences','expense');
insert into core.party (name, kind, company_id) values ('Schedule Accountant', 'person', 1) returning id as sched_p \gset
insert into core.app_user (login, party_id, kind, company_id) values ('schedule.accountant', :sched_p, 'internal', 1) returning id as sched_acct \gset
insert into core.user_role (user_id, role_id) select :sched_acct, id from core.role where code = 'accountant';
insert into core.user_company (user_id, company_id) values (:sched_acct, 1) on conflict do nothing;
select set_config('app.user_id', :'sched_acct', false) \g /dev/null
insert into accounting.asset_category (company_id, name, asset_account_id, accumulated_account_id, expense_account_id, method, duration_months, period, uses_prorata)
values (1, 'Test tools', pg_temp.acc('C231000'), pg_temp.acc('C231900'), pg_temp.acc('C631000'), 'linear', 12, 'monthly', false) returning id as tools \gset
insert into accounting.asset (company_id, name, category_id, acquired_on, value) values (1, 'Test lathe', :tools, '2029-01-01', 1200) returning id as lathe \gset
select accounting.asset_confirm(:lathe) \g /dev/null
select accounting.asset_post_depreciation(1, '2029-01-31') \g /dev/null
select pg_temp.eq((select count(*) from accounting.asset_depreciation where asset_id = :lathe and journal_entry_id is not null), 1::bigint, 'schedules: January depreciation posted');
select id as jan from accounting.asset_depreciation where asset_id = :lathe and sequence = 1 \gset
select pg_temp.fails(format('update accounting.asset_depreciation set journal_entry_id = null where id = %s', :jan), 'written_by_actions', 'schedules: a posted depreciation line keeps its entry');
select pg_temp.fails(format('update accounting.asset_depreciation set amount = 1, date = %L where asset_id = %s and sequence = 2', '2029-01-31', :lathe), 'written_by_actions', 'schedules: nor can a later line be changed');
select pg_temp.fails(format('delete from accounting.asset_depreciation where asset_id = %s and sequence = 12', :lathe), 'written_by_actions', 'schedules: or dropped');
select pg_temp.fails(format('insert into accounting.asset_depreciation (asset_id, sequence, date, amount, cumulated_amount, book_value) values (%s, 13, %L, 500, 1700, -500)', :lathe, '2029-01-31'),
                     'written_by_actions', 'schedules: or added');
select accounting.asset_post_depreciation(1, '2029-02-28') \g /dev/null
select pg_temp.eq((select count(distinct journal_entry_id) from accounting.asset_depreciation where asset_id = :lathe), 2::bigint, 'schedules: February follows, January is not booked again');
select pg_temp.eq(pg_temp.bal('C631000'), 200.00, 'schedules: two months of depreciation, no more');
-- an asset in service keeps its value, settings and accounts; it is sold with the company's own sales taxes
select pg_temp.fails(format('update accounting.asset set value = 2400 where id = %s', :lathe), 'asset_not_draft', 'assets: a running asset keeps its value');
select pg_temp.fails(format('update accounting.asset set duration_months = 6, acquired_on = %L where id = %s', '2028-01-01', :lathe), 'asset_not_draft', 'assets: and its life and dates');
select pg_temp.fails(format('update accounting.asset set category_id = %s where id = %s', (select min(id) from accounting.asset_category), :lathe), 'asset_not_draft', 'assets: and its category');
select pg_temp.fails(format('delete from accounting.asset where id = %s', :lathe), 'asset_not_draft', 'assets: and stays in the register');
update accounting.asset set name = 'Test lathe (workshop 2)', note = 'Moved' where id = :lathe;
select pg_temp.eq((select name from accounting.asset where id = :lathe), 'Test lathe (workshop 2)', 'assets: its name and note still change');
select pg_temp.fails(format('select accounting.asset_sell(%s, 10, 900, %L, %L)', :lathe, '2029-03-15', '{2}'), 'not_found', 'assets: a sale takes sales taxes only');
select pg_temp.fails(format('select accounting.asset_sell(%s, 9999999, 900, %L)', :lathe, '2029-03-15'), 'not_found', 'assets: and a buyer the seller can see');

insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (2, 'vendor_bill', 11, '2029-01-05', '2029-01-05', 1) returning id as licence_bill \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (:licence_bill, 'product', 'Test licences 2029', 1, 1200, '{}', pg_temp.acc('C611000')) returning id as licence_line \gset
select accounting.journal_entry_post(:licence_bill) \g /dev/null
select accounting.deferral_from_line(:licence_line, '2029-01-01', '2029-12-31', pg_temp.acc('C491000'), 'months') as licences \gset
select accounting.deferral_post(1, '2029-01-31') \g /dev/null
select pg_temp.eq((select count(journal_entry_id) from accounting.deferral_line where deferral_id = :licences), 1::bigint, 'schedules: January recognised');
select pg_temp.fails(format('update accounting.deferral_line set journal_entry_id = null where deferral_id = %s and sequence = 1', :licences), 'written_by_actions', 'schedules: a recognised month keeps its entry');
select pg_temp.fails(format('update accounting.deferral set amount = 2400, recognition_account_id = %s where id = %s', pg_temp.acc('C631000'), :licences), 'deferral_running', 'schedules: a running deferral keeps its amount and accounts');
update accounting.deferral set name = 'Test licences (renamed)' where id = :licences;
select accounting.deferral_post(1, '2029-02-28') \g /dev/null
select pg_temp.eq((select count(distinct journal_entry_id) from accounting.deferral_line where deferral_id = :licences), 2::bigint, 'schedules: February recognised, January not again');
select pg_temp.eq(pg_temp.bal('C611000') || '/' || pg_temp.bal('C491000'), '200.00/1000.00', 'schedules: two months recognised, the rest still prepaid');
select set_config('app.user_id', '1', false) \g /dev/null
