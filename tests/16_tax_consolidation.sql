\set ON_ERROR_STOP 1
-- Tax engine and consolidation: cascading price-included taxes, global rounding, cash-basis taxes, early-payment
-- discounts, cross-currency settlement, EU One-Stop Shop, multi-currency consolidation, demo seed.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
-- signed total of posted lines carrying a report tag
create or replace function pg_temp.tagged(p_tag text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where p_tag = any(l.tax_tags) $$;
create or replace function pg_temp.on_account(p_account bigint) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.account_id = p_account $$;

-- 1. price-included taxes that affect later taxes: the base is solved exactly through the cascade
do $$
declare eco bigint; vat bigint; fx bigint; vat21 bigint; e1 bigint; e2 bigint; r jsonb; inv bigint; x record;
begin
  insert into accounting.tax (name, usage, amount, tax_included, affects_later_taxes, sequence) values ('Eco 10% incl','sale',10,true,true,1) returning id into eco;
  insert into accounting.tax (name, usage, amount, tax_included, sequence) values ('VAT 20% incl','sale',20,true,2) returning id into vat;
  r := accounting.compute_taxes(array[eco, vat], 132);
  perform pg_temp.eq((r->>'total_excluded')::numeric, 100.00, 'cascade incl: 132 = B + 10%B + 20%(B + 10%B) gives B = 100');
  perform pg_temp.eq((r->'taxes'->0->>'amount')::numeric || '/' || (r->'taxes'->1->>'base')::numeric || '/' || (r->'taxes'->1->>'amount')::numeric,
                     '10.00/110.00/22.00', 'cascade incl: eco 10, VAT on 110 = 22');
  perform pg_temp.eq((r->>'total_included')::numeric, 132.00, 'cascade incl: total equals the price');
  insert into accounting.tax (name, usage, computation, amount, tax_included, affects_later_taxes, sequence) values ('Levy 2 incl','sale','fixed',2,true,true,1) returning id into fx;
  insert into accounting.tax (name, usage, amount, tax_included, sequence) values ('VAT 21% incl after levy','sale',21,true,2) returning id into vat21;
  r := accounting.compute_taxes(array[fx, vat21], 123.42, 2);
  perform pg_temp.eq((r->>'total_excluded')::numeric || '/' || (r->'taxes'->0->>'amount')::numeric || '/' || (r->'taxes'->1->>'amount')::numeric,
                     '200.00/4.00/42.84', 'fixed levy in the VAT base, both included: B = (246.84 - 4 - 0.84) / 1.21');
  insert into accounting.tax (name, usage, amount, affects_later_taxes, sequence) values ('Eco 10%','sale',10,true,1) returning id into e1;
  insert into accounting.tax (name, usage, amount, sequence) values ('VAT 20% after eco','sale',20,2) returning id into e2;
  perform pg_temp.eq((accounting.compute_taxes(array[e1, e2], 100)->>'total_included')::numeric, 132.00, 'excluded cascade unchanged: 100 + 10 + 22');
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-01-10',1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Appliance',1,132,array[eco, vat]);
  select * into x from accounting.journal_entry where id = inv;
  perform pg_temp.eq(x.net_total || '/' || x.tax_total || '/' || x.gross_total, '100.00/32.00/132.00', 'invoice with cascaded included taxes: net 100, tax 32, total = price');
end $$;

-- 2. company rounding "globally": each tax rounded once over the document
do $$
declare a bigint; b bigint;
begin
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-01-11',1) returning id into a;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (a,'product','Clip',1,0.55,'{1}'),(a,'product','Clip',1,0.55,'{1}'),(a,'product','Clip',1,0.55,'{1}');
  perform pg_temp.eq((select tax_total from accounting.journal_entry where id = a), 0.36, 'per line: 3 x round(0.1155) = 0.36');
  update core.company set tax_calculation_rounding = 'globally' where id = 1;
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-01-11',1) returning id into b;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (b,'product','Clip',1,0.55,'{1}'),(b,'product','Clip',1,0.55,'{1}'),(b,'product','Clip',1,0.55,'{1}');
  perform pg_temp.eq((select tax_total || '/' || gross_total from accounting.journal_entry where id = b), '0.35/2.00', 'globally: round(0.3465) = 0.35, one cent less');
  perform pg_temp.eq((accounting.compute_taxes('{1}', 0.55, 1, 1, false, false)->'taxes'->0->>'amount')::numeric, 0.1155, 'unrounded amount when p_round is false');
  update core.company set tax_calculation_rounding = 'per_line' where id = 1;
end $$;

-- 3. cash-basis taxes: booked on a transition account, released to the tax account (with tags) as payments come in
do $$
declare tr bigint; cb bigint; bad bigint; inv bigint; pay1 bigint; pay2 bigint; n int; v_line bigint;
begin
  insert into accounting.account (code, name, type) values ('451900','VAT on payment (waiting)','current_liability') returning id into tr;
  insert into accounting.tax (name, usage, amount, tax_point, transition_account_id, base_tags_invoice, base_tags_refund)
  values ('VAT 21% on payment','sale',21,'payment',tr,'{cb_base}','{cb_base}') returning id into cb;
  insert into accounting.tax_distribution (tax_id, document_type, account_id, tags) values (cb,'invoice',5,'{cb_vat}'),(cb,'refund',5,'{cb_vat}');
  insert into accounting.tax (name, usage, amount, tax_point) values ('VAT on payment, no transition','sale',21,'payment') returning id into bad;
  begin
    insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-02-01',1) returning id into inv;
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,100,array[bad]);
    raise exception 'cash-basis tax without transition account accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  cash-basis tax without a transition account refused';
  end;
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-02-01',1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,array[cb]);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq(pg_temp.on_account(tr), -210.00, 'invoice: tax waits on the transition account');
  perform pg_temp.eq(pg_temp.tagged('cb_vat') || '/' || pg_temp.tagged('cb_base'), '0/0', 'invoice: nothing reported yet (tax and base tags held back)');
  pay1 := accounting.register_payment(array[inv], 3, 605, '2029-02-10');
  perform pg_temp.eq(pg_temp.tagged('cb_vat') || '/' || pg_temp.tagged('cb_base') || '/' || pg_temp.on_account(tr), '-105.00/-500.00/-105.00',
                     'half paid: half of tax and base reported, half still waiting');
  perform pg_temp.eq((select count(*) from accounting.reconciliation r join accounting.journal_line l on l.id = r.debit_line_id
                       where l.journal_entry_id = inv and r.cash_basis_entry_id is not null), 1::bigint, 'the match points to its cash-basis entry');
  pay2 := accounting.register_payment(array[inv], 3, null, '2029-02-20');
  perform pg_temp.eq(pg_temp.tagged('cb_vat') || '/' || pg_temp.tagged('cb_base') || '/' || pg_temp.on_account(tr), '-210.00/-1000.00/0.00',
                     'fully paid: all tax and base reported, transition account cleared');
  select l.id into v_line from accounting.payment p join accounting.journal_line l on l.journal_entry_id = p.journal_entry_id and l.account_id = 1 where p.id = pay2;
  n := accounting.unreconcile(array[v_line]);
  perform pg_temp.eq(pg_temp.tagged('cb_vat') || '/' || pg_temp.on_account(tr) || '/' || (select payment_status from accounting.journal_entry where id = inv),
                     '-105.00/-105.00/partial', 'unreconciling the second payment reverses its cash-basis entry');
  perform pg_temp.eq((select count(*) >= 2 from core.event where topic = 'accounting.journal_entry.cash_basis_released'), true, 'cash_basis_released events emitted');
  perform pg_temp.eq((select sum(debit) - sum(credit) from accounting.trial_balance(1, '2029-01-01', '2029-12-31')), 0.00, 'books balanced after cash-basis entries');
end $$;

-- 4. early-payment discounts (EU method: base and tax reduced in proportion)
do $$
declare disc bigint; term bigint; inv bigint; pay bigint; de bigint; x record; bill bigint; cb bigint; tr bigint; vat0 numeric; base0 numeric;
begin
  insert into accounting.account (code, name, type) values ('653000','Discounts granted','expense') returning id into disc;
  update core.company set settings = settings || jsonb_build_object('early_payment_discount_loss_account_id', disc) where id = 1;
  insert into accounting.payment_term (name, early_discount_percent, early_discount_days) values ('2/10 net 30', 2, 10) returning id into term;
  insert into accounting.payment_term_line (term_id, amount, days) values (term, 100, 30);
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_term_id) values (1,'customer_invoice',10,'2029-03-01',1,term) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,'{1}');
  select * into x from accounting.journal_entry where id = inv;
  perform pg_temp.eq(x.gross_total || '/' || x.early_discount_total || '/' || x.early_discount_on || '/' || x.due_on, '1210.00/1185.80/2029-03-11/2029-03-31',
                     'invoice stores the discounted total (1210 - 2% of 1000 - 2% of 210) and the discount date');
  perform accounting.journal_entry_post(inv);
  pay := accounting.register_payment(array[inv], 3, null, '2029-03-08');
  perform pg_temp.eq((select amount from accounting.payment where id = pay), 1185.80, 'paid in time: the payment defaults to the discounted total');
  perform pg_temp.eq((select payment_status || '/' || balance_due from accounting.journal_entry where id = inv), 'paid/0.00', 'discounted payment settles the invoice in full');
  select id into de from accounting.journal_entry where ref = 'Early payment discount on ' || x.name || '' or ref = 'Early payment discount on ' || (select name from accounting.journal_entry where id = inv);
  perform pg_temp.eq((select string_agg(a.code || ':' || (l.debit - l.credit) || ':' || array_to_string(l.tax_tags, ','), ' ' order by a.code)
                        from accounting.journal_line l join accounting.account a on a.id = l.account_id where l.journal_entry_id = de),
                     '400000:-24.20: 451000:4.20:-54 653000:20.00:', 'discount entry: 20 on the discount account, 4.20 of VAT taken back with the refund tag');
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l where l.journal_entry_id in (inv, de) and l.account_id = 5), -205.80,
                     'VAT due becomes 21% of the discounted base 980');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.journal_entry.early_discount_applied' and entity_id = inv), 1::bigint, 'early_discount_applied event');

  -- too late: the full amount is due
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_term_id) values (1,'customer_invoice',10,'2029-03-01',1,term) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,'{1}');
  perform accounting.journal_entry_post(inv);
  pay := accounting.register_payment(array[inv], 3, null, '2029-03-20');
  perform pg_temp.eq((select amount from accounting.payment where id = pay)::text || '/' || (select payment_status from accounting.journal_entry where id = inv), '1210.00/paid', 'after the discount date the full 1210 is paid');
  -- a partial payment inside the period forfeits the discount
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_term_id) values (1,'customer_invoice',10,'2029-03-01',1,term) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,'{1}');
  perform accounting.journal_entry_post(inv);
  perform accounting.register_payment(array[inv], 3, 500, '2029-03-05');
  pay := accounting.register_payment(array[inv], 3, null, '2029-03-06');
  perform pg_temp.eq((select amount from accounting.payment where id = pay)::text || '/' || (select payment_status from accounting.journal_entry where id = inv), '710.00/paid', 'partly paid invoice: no discount on the rest');

  -- vendor bill: the discount received reduces the expense (no discount account set for purchases)
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_term_id) values (2,'vendor_bill',11,'2029-03-01',1,term) returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (bill,'product','Supplies',1,1000,'{2}',4);
  perform accounting.journal_entry_post(bill);
  pay := accounting.register_payment(array[bill], 3, null, '2029-03-05');
  perform pg_temp.eq((select direction || '/' || amount from accounting.payment where id = pay) || '/' || (select payment_status from accounting.journal_entry where id = bill),
                     'outbound/1185.80/paid', 'vendor bill paid in time at the discounted total');
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                       where l.account_id = 4 and m.state = 'posted' and (m.id = bill or m.ref = 'Early payment discount on ' || (select name from accounting.journal_entry where id = bill))), 980.00,
                     'purchase expense reduced to 980');

  -- cash-basis tax and early discount together: the transition account still clears
  select id, transition_account_id into cb, tr from accounting.tax where name = 'VAT 21% on payment';
  vat0 := pg_temp.tagged('cb_vat'); base0 := pg_temp.on_account(tr);
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_term_id) values (1,'customer_invoice',10,'2029-03-01',1,term) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,array[cb]);
  perform accounting.journal_entry_post(inv);
  perform accounting.register_payment(array[inv], 3, null, '2029-03-09');
  perform pg_temp.eq((pg_temp.tagged('cb_vat') - vat0) || '/' || (pg_temp.on_account(tr) - base0), '-205.80/0.00', 'cash basis + discount: 205.80 VAT reported, transition cleared');
end $$;

-- 5. cross-currency settlement: a USD invoice paid from a GBP account
do $$
declare gain bigint; loss bigint; gbp_acc bigint; gbpj bigint; inv bigint; pay bigint; g0 numeric; sl bigint; je bigint; n int;
begin
  insert into accounting.account (code, name, type) values ('754100','Realised exchange gains','other_income') returning id into gain;
  insert into accounting.account (code, name, type) values ('654100','Realised exchange losses','other_expense') returning id into loss;
  update core.company set settings = settings || jsonb_build_object('exchange_gain_account_id', gain, 'exchange_loss_account_id', loss) where id = 1;
  perform core.set_rates('{"USD": 1.25, "GBP": 0.80}', '2029-04-01', 1);
  perform core.set_rates('{"USD": 1.00, "GBP": 0.80}', '2029-05-01', 1);
  insert into accounting.account (code, name, type, currency_id) values ('550300','Bank GBP','liquidity',(select id from core.currency where code = 'GBP')) returning id into gbp_acc;
  insert into accounting.journal (code, name, type, default_account_id, suspense_account_id, currency_id) values ('BGBP','Bank GBP','bank',gbp_acc,8,(select id from core.currency where code = 'GBP')) returning id into gbpj;

  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-04-01',2) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Export',1,1000,'{}');
  perform accounting.journal_entry_post(inv);
  pay := accounting.register_payment(array[inv], gbpj, null, '2029-05-01', null, null, (select id from core.currency where code = 'GBP'));
  perform pg_temp.eq((select amount from accounting.payment where id = pay), 800.00, '1000 USD due = 800 GBP on the payment date');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv), 'paid', 'USD invoice settled by the GBP payment');
  perform pg_temp.eq((select count(*) from accounting.journal_line l join accounting.payment p on p.journal_entry_id = l.journal_entry_id
                       where p.id = pay and l.account_id = 1 and (l.balance_due <> 0 or l.foreign_balance_due <> 0)), 0::bigint, 'nothing left open on the GBP payment either');
  perform pg_temp.eq(-pg_temp.on_account(gain), 200.00, 'realised gain 200 EUR: booked 800, received 1000');

  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-04-01',2) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Export',1,1000,'{}');
  perform accounting.journal_entry_post(inv);
  pay := accounting.register_payment(array[inv], gbpj, 400, '2029-05-01', null, null, (select id from core.currency where code = 'GBP'));
  perform pg_temp.eq((select payment_status || '/' || balance_due from accounting.journal_entry where id = inv), 'partial/500.00', '400 GBP (= 500 USD that day) settles half the USD invoice');
  perform pg_temp.eq(-pg_temp.on_account(gain), 300.00, 'gain on the settled half: 400 booked, 500 received');
  n := accounting.unreconcile((select array_agg(id) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'));
  perform pg_temp.eq((select payment_status || '/' || balance_due from accounting.journal_entry where id = inv) || '/' || -pg_temp.on_account(gain), 'not_paid/1000.00/200.00',
                     'unreconcile restores the USD balance and reverses the gain');

  -- a company-currency bank line paying a USD invoice: valued at the statement date, gain booked, no write-off
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',10,'2029-04-01',2) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Export',1,1000,'{}');
  perform accounting.journal_entry_post(inv);
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (3,'2029-05-02','GLOBEX USD INVOICE',10,1000) returning id into sl;
  je := accounting.statement_line_reconcile(sl, (select array_agg(id) from accounting.journal_line where journal_entry_id = inv and kind = 'payment_term'));
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv) || '/' || (select count(*) from accounting.journal_line where journal_entry_id = je) || '/' || -pg_temp.on_account(gain),
                     'paid/2/400.00', 'EUR statement line settles the USD invoice in full with a 200 gain');
  perform pg_temp.eq((select sum(debit) - sum(credit) from accounting.trial_balance(1, '2029-01-01', '2029-12-31')), 0.00, 'books balanced after cross-currency settlements');
end $$;

-- 6. EU One-Stop Shop
\set be `cat packs/be.json`
create temp table e_pack as select :'be'::jsonb as body;
do $$
declare be bigint; gb bigint; res jsonb; p_fr bigint; p_fr_b2b bigint; inv bigint; fr bigint; v_q date := date_trunc('quarter', current_date)::date; x record;
begin
  perform pg_temp.eq((select count(distinct country_code) from accounting.oss_rate), 27::bigint, 'OSS rates for the 27 member states');
  perform pg_temp.eq(accounting.oss_rate_on('FR','standard') || '/' || accounting.oss_rate_on('FR','reduced') || '/' || accounting.oss_rate_on('DE','reduced')
                     || '/' || accounting.oss_rate_on('FI','standard') || '/' || accounting.oss_rate_on('HU','standard'), '20.00/5.50/7.00/25.50/27.00', 'official rates seeded');
  be := core.company_open('OSS Test SRL', 'BE');
  gb := core.company_open('OSS Test Ltd', 'GB');
  perform set_config('app.company_ids', '1,' || be || ',' || gb, true);
  perform accounting.load_pack(be, (select body from e_pack));
  begin
    perform accounting.oss_enable(gb);
    raise exception 'OSS enabled for a non-EU company';
  exception when sqlstate 'ERP01' then raise notice 'ok  OSS refused for a company outside the EU';
  end;
  res := accounting.oss_enable(be);
  perform pg_temp.eq((res->>'countries')::int || '/' || (res->>'taxes')::int || '/' || (res->>'active'),
                     '26/' || (select count(*) from (select distinct country_code, rate_kind from accounting.oss_rate where country_code <> 'BE') s) || '/false',
                     'one tax per other member state and rate kind; inactive below the threshold');
  perform pg_temp.eq((select count(*) from accounting.tax_regime where company_id = be and code like 'oss\_b2c\_%' and not active), 26::bigint, '26 destination regimes, waiting');
  insert into core.party (name, country_id, kind, is_customer) values ('Lyon Consumer', (select id from core.country where code = 'FR'), 'person', true) returning id into p_fr;
  insert into core.party (name, country_id, vat, is_customer) values ('Paris Business', (select id from core.country where code = 'FR'), 'FR40303265045', true) returning id into p_fr_b2b;
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_fr)), 'EU B2C', 'below the threshold: seller''s VAT (EU B2C)');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, currency_id)
  values (be, (select id from accounting.journal where company_id = be and code = 'INV'), 'customer_invoice', p_fr, current_date, 1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Furniture', 1, 10500);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = inv), 12705.00, 'sale under the threshold charged at Belgian 21%');
  perform pg_temp.eq((accounting.oss_threshold(be)->>'current_year')::numeric || '/' || (accounting.oss_threshold(be)->>'exceeded'), '10500.00/true', 'EUR 10,000 threshold exceeded');
  perform pg_temp.eq(accounting.oss_threshold_check() >= 1, true, 'threshold job runs');
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_fr)), 'EU B2C (OSS) – France', 'over the threshold: French consumer -> OSS France');
  perform pg_temp.eq((select requires_vat_number::text || '/' || code from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_fr_b2b)), 'true/oss_b2b_FR',
                     'French business with a VAT number keeps the intra-Community treatment');
  select id into fr from accounting.tax_regime where company_id = be and code = 'oss_b2c_FR';
  perform pg_temp.eq((select string_agg(t.code, ',' order by t.code) from unnest(accounting.map_taxes(fr, array[(select id from accounting.tax where company_id = be and code = 'vat_sale_6'),
                                                                                                (select id from accounting.tax where company_id = be and code = 'vat_sale_12')])) m
                       join accounting.tax t on t.id = m), 'oss_FR_reduced,oss_FR_reduced_2', 'reduced rates map by kind: 6% -> 5.5%, 12% -> 10%');
  perform pg_temp.eq((select t.code from accounting.tax_regime_rule r join accounting.tax t on t.id = r.target_id
                       where r.tax_regime_id = (select id from accounting.tax_regime where company_id = be and code = 'oss_b2c_DK')
                         and r.source_id = (select id from accounting.tax where company_id = be and code = 'vat_sale_6')), 'oss_DK_standard',
                     'Denmark has no reduced rate: falls back to its standard rate');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, currency_id)
  values (be, (select id from accounting.journal where company_id = be and code = 'INV'), 'customer_invoice', p_fr, current_date, 1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Lamp', 1, 1000);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = inv)::text || '/' ||
                     (select string_agg(array_to_string(tax_tags, ','), ';' order by kind) from accounting.journal_line where journal_entry_id = inv and kind in ('product','tax')),
                     '1200.00/oss_base_FR_standard;oss_vat_FR_standard', 'French consumer invoiced at French 20% with OSS tags');
  select * into x from accounting.oss_return(be, v_q) where country_code = 'FR';
  perform pg_temp.eq(x.rate_kind || '/' || x.rate || '/' || x.base || '/' || x.vat || '/' || x.base_eur, 'standard/20.00/1000.00/200.00/1000.00', 'OSS return: France, 20%, base 1000, VAT 200');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.tax_regime.oss_activated' and entity_id = be), 1::bigint, 'oss_activated event');
  begin
    perform * from accounting.oss_return(be, '2026-02-01');
    raise exception 'bad quarter accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  OSS return needs a quarter start';
  end;
  -- demo seed: guarded on data presence, then two discounted-term invoices and OSS opted in
  perform pg_temp.eq(demo.seed_tax_extras(gb, '{}'), '{}'::jsonb, 'demo seed skipped for a company without journals');
  insert into core.party (name, country_id, is_customer) values ('Ghent Retail NV', 1, true) returning id into p_fr;
  insert into accounting.party_terms (party_id, company_id) values (p_fr, be);
  insert into catalog.product (name, kind, sales_price, unit_id, company_id) values ('OSS consulting', 'service', 250, (select id from core.unit where name = 'Unit'), be);
  res := demo.seed_tax_extras(be, '{}');
  perform pg_temp.eq((res->>'early_discount_invoices') || '/' || (res->>'oss_enabled'), '2/true', 'demo seed: discount term invoices and OSS');
  perform pg_temp.eq((select count(*) from accounting.journal_entry where company_id = be and ref like 'Early payment discount on %' and state = 'posted'), 1::bigint, 'demo: one discount taken');
  perform pg_temp.eq((select (settings->>'oss_opt_in')::boolean from core.company where id = be), true, 'demo: OSS opted in');
end $$;

-- 7. consolidation of a EUR parent and a USD subsidiary
do $$
declare par bigint; sub bigint; j_par bigint; j_sub bigint; e bigint; acc jsonb; r record; v text;
begin
  par := core.company_open('Group Parent NV', 'BE');
  sub := core.company_open('Group US Inc', 'US', 'USD', null, par);
  perform set_config('app.company_ids', '1,' || par || ',' || sub, true);
  insert into accounting.account (company_id, code, name, type, is_reconcilable)
  select c, x.code, x.name, x.type, x.type in ('receivable','payable')
    from unnest(array[par, sub]) c,
         (values ('100000','Capital','equity'),('400000','Customers','receivable'),('440000','Suppliers','payable'),
                 ('550000','Bank','liquidity'),('600000','Purchases','expense'),('700000','Sales','income')) x(code, name, type);
  insert into accounting.journal (company_id, code, name, type) values (par, 'MISC', 'Misc', 'general') returning id into j_par;
  insert into accounting.journal (company_id, code, name, type) values (sub, 'MISC', 'Misc', 'general') returning id into j_sub;
  perform core.set_rates('{"USD": 1.25}', '2028-01-01', par);
  perform core.set_rates('{"USD": 2.00}', '2028-03-31', par);
  -- (company, date, party, debit code, credit code, amount)
  create temp table e_moves (co bigint, d date, party bigint, dr text, cr text, amt numeric) on commit drop;
  insert into e_moves values
      (par, '2028-01-01', null, '550000', '100000', 2000),
      (sub, '2028-01-01', null, '550000', '100000', 1000),
      (sub, '2028-01-15', 10, '400000', '700000', 100),
      (sub, '2028-03-30', 10, '400000', '700000', 500),
      (par, '2028-03-30', (select party_id from core.company where id = sub), '400000', '700000', 200),
      (sub, '2028-03-30', (select party_id from core.company where id = par), '600000', '440000', 400);
  for r in select * from e_moves loop
    insert into accounting.journal_entry (company_id, journal_id, type, date, party_id) values (r.co, case when r.co = par then j_par else j_sub end, 'entry', r.d, r.party) returning id into e;
    insert into accounting.journal_line (journal_entry_id, account_id, debit, credit)
    values (e, (select id from accounting.account where company_id = r.co and code = r.dr), r.amt, 0),
           (e, (select id from accounting.account where company_id = r.co and code = r.cr), 0, r.amt);
    perform accounting.journal_entry_post(e);
  end loop;
  select string_agg(code || '=' || balance || '/' || eliminated || '/' || consolidated, ' ') into v from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31');
  perform pg_temp.eq(v, '100000=-2800.00/0.00/-2800.00 400000=500.00/200.00/300.00 440000=-200.00/-200.00/0.00 550000=2500.00/0.00/2500.00 '
                        || '600000=260.00/260.00/0.00 700000=-525.00/-200.00/-325.00 RETAINED=-80.00/0.00/-80.00 CTA=345.00/0/345.00 IC-DIFF=0/-60.00/60.00',
                     'balance sheet at closing (0.5), P&L at average (0.65), capital and prior results at historical (0.8), CTA, eliminations');
  perform pg_temp.eq((select sum(consolidated) from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31')), 0.00, 'consolidated trial balance balances');
  perform pg_temp.eq((select companies from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31') where code = '550000'), 2, 'accounts matched by code across companies');
  perform pg_temp.eq((select count(*) || '/' || sum(eliminated) from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31', null, false)), '8/0.00',
                     'without elimination: no IC-DIFF line, nothing eliminated');
  perform pg_temp.eq((select balance || '/' || (select sum(consolidated) from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31', 2))
                        from accounting.consolidated_trial_balance(par, '2028-03-30', '2028-03-31', 2) where code = '550000'),
                     '5000.00/0.00', 'presented in USD: parent bank 2000 EUR x 2.00 + 1000 USD, still balanced');
end $$;
