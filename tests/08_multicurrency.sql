\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare inv bigint; pay bigint; x record; gain bigint; loss bigint; usdbank bigint; usdj bigint; sl bigint; je bigint; rv bigint; pl bigint; so bigint; n int; bal0 numeric;
begin
  insert into accounting.account (code, name, type) values ('754000','Exchange gains','other_income') returning id into gain;
  insert into accounting.account (code, name, type) values ('654000','Exchange losses','other_expense') returning id into loss;
  update core.company set settings = settings || jsonb_build_object('exchange_gain_account_id', gain, 'exchange_loss_account_id', loss) where id = 1;
  perform pg_temp.eq(core.set_rates('{"USD": 1.25}', '2027-01-01'), 1, 'rates stored by code');
  perform core.set_rates('{"USD": 1.00}', '2027-02-01');
  perform core.set_rates('{"USD": 1.60}', '2027-03-01');

  -- USD invoice at 1.25 (1000 USD = 800 EUR), paid in USD at 1.00 (= 1000 EUR): 200 gain
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (1,'customer_invoice',10,'2027-01-10','2027-01-10',2) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv,'product','Export service',1,1000);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select sum(debit) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'), 800.00, 'USD invoice booked at 1.25');
  pay := accounting.register_payment(array[inv], 3, 400, '2027-02-10');
  perform pg_temp.eq((select payment_status||'/'||balance_due from accounting.journal_entry where id = inv), 'partial/600.00', 'partial payment tracked in USD');
  perform pg_temp.eq((select sum(credit) - sum(debit) from accounting.journal_line where account_id = gain), 80.00, 'exchange gain on the part paid (400 USD: 400 - 320)');
  pay := accounting.register_payment(array[inv], 3, null, '2027-03-10');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv), 'paid', 'USD invoice fully paid');
  perform pg_temp.eq((select sum(debit) - sum(credit) from accounting.journal_line where account_id = loss), 105.00, 'exchange loss on the rest (600 USD: 480 booked, 375 received)');
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id where m.state = 'posted' and l.account_id = 1 and l.party_id = 10 and l.date >= '2027-01-01'), 0.00, 'receivable account nets to zero in company currency');
  perform pg_temp.eq((select count(*) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term' and (balance_due <> 0 or foreign_balance_due <> 0)), 0::bigint, 'no balance due left in either currency');

  -- unreconcile reverses the exchange entries
  select sum(l.debit - l.credit) into bal0 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' where l.account_id in (gain, loss);
  n := accounting.unreconcile((select array_agg(id) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'));
  perform pg_temp.eq(n, 2, 'two matches undone');
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' where l.account_id in (gain, loss)), 0.00, 'exchange entries reversed');
  perform pg_temp.eq((select payment_status||'/'||balance_due from accounting.journal_entry where id = inv), 'not_paid/1000.00', 'invoice open again for 1000 USD');
  perform pg_temp.eq((select balance_due from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'), 800.00, 'company-currency balance due restored');

  -- revaluation at 1.60: 1000 USD receivable worth 625, booked 800 -> 175 unrealised loss... and the two USD payments now open on the credit side
  rv := accounting.revalue_open_items(1, '2027-03-31', true);
  perform pg_temp.eq(rv is not null, true, 'revaluation entry posted');
  perform pg_temp.eq((select count(*) from accounting.journal_entry where reversed_entry_id = rv and date = '2027-04-01' and state = 'posted'), 1::bigint, 'revaluation reversed next day');
  perform pg_temp.eq((select sum(debit) - sum(credit) from accounting.trial_balance(1, '2027-01-01', '2027-12-31')), 0.00, 'books balanced after multi-currency operations');

  -- USD bank account: statement line in USD settles a USD invoice
  insert into accounting.account (code, name, type, currency_id) values ('550200','Bank USD','liquidity',2) returning id into usdbank;
  insert into accounting.journal (code, name, type, default_account_id, suspense_account_id, currency_id) values ('BUSD','Bank USD','bank',usdbank,8,2) returning id into usdj;
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, date, currency_id) values (1,'customer_invoice',10,'2027-01-15','2027-01-15',2) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv,'product','Export 2',1,500);
  perform accounting.journal_entry_post(inv);
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (usdj,'2027-02-15','USD wire',10,500) returning id into sl;
  je := accounting.statement_line_reconcile(sl, (select array_agg(id) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'));
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv), 'paid', 'USD statement line pays USD invoice');
  perform pg_temp.eq((select debit||'/'||foreign_amount from accounting.journal_line where journal_entry_id = je and account_id = usdbank), '500.00/500', 'USD bank debited 500 USD = 500 EUR at 1.00');

  -- price list in USD
  insert into catalog.price_list (name, currency_id) values ('USD list', 2) returning id into pl;
  perform pg_temp.eq(catalog.price((select id from catalog.variant where product_id = 1), 1, pl, '2027-01-15'), 125.000000::numeric, 'list price 100 EUR -> 125 USD on a USD price list');
  insert into catalog.price_rule (price_list_id, product_id, method, percent) values (pl, 1, 'discount', 10);
  perform pg_temp.eq(round(catalog.price((select id from catalog.variant where product_id = 1), 1, pl, '2027-01-15'), 2), 112.50, '10% off in USD');
end $$;
