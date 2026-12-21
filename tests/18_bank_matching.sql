-- Bank matching (sql/26_bank_matching.sql): structured payment references (OGM, RF), ranked and explained match
-- suggestions, matching rules (grammar, apply), automatic reconciliation and undoing a statement line's reconciliation.
\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text;
begin
  begin execute p_sql; exception when sqlstate 'ERP01' then get stacked diagnostics v_detail = pg_exception_detail;
    if v_detail = p_code then raise notice 'ok  %', msg; return; end if;
    raise exception 'ASSERT % : failed with %, expected %', msg, v_detail, p_code;
  end;
  raise exception 'ASSERT % : did not fail (expected %)', msg, p_code;
end $$;
-- a posted document without taxes, so its total is exactly p_amount
create or replace function pg_temp.doc(p_party bigint, p_amount numeric, p_on date, p_type text default 'customer_invoice', p_ref text default null) returns bigint language plpgsql as $$
declare v bigint;
begin
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, payment_reference)
  values (case when p_type like 'customer_%' then 1 else 2 end, p_type, p_party, p_on, 1, p_ref) returning id into v;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (v, 'product', 'Services', 1, p_amount, '{}');
  perform accounting.journal_entry_post(v);
  return v;
end $$;

-- structured references: Belgian OGM (mod 97) and ISO 11649 RF
select pg_temp.eq(accounting.ogm_valid('+++090/9337/55493+++') and accounting.ogm_valid('***090/9337/55493***') and accounting.ogm_valid('090933755493'), true, 'OGM accepted with +++, *** or bare digits');
select pg_temp.eq(accounting.ogm_valid('+++090/9337/55494+++') or accounting.ogm_valid('+++090/9337/5549+++'), false, 'OGM with a wrong check or length refused');
select pg_temp.eq(accounting.ogm_format(97), '+++000/0000/09797+++', 'OGM check digits are 97 when the remainder is 0');
select pg_temp.eq(accounting.rf_valid('RF18 5390 0754 7034') and not accounting.rf_valid('RF19 5390 0754 7034'), true, 'RF creditor reference check digits (ISO 11649 example)');
select pg_temp.eq(accounting.rf_format('5390 0754 7034'), 'RF18539007547034', 'RF reference built from a reference');
select pg_temp.eq(accounting.structured_reference_find('VIR EUROPEEN +++090/9337/55493+++ MERCI') || ' ' || accounting.structured_reference_find('pay RF18 5390 0754 7034 thx')
                  || ' ' || coalesce(accounting.structured_reference_find('order 123456789012'), 'none'),
                  '090933755493 RF18539007547034 none', 'structured references found in labels (12 digits only when the OGM check passes)');

-- set-up: two bank journals of their own, customers (one with a known IBAN), a supplier, a fees account
insert into accounting.account (id, code, name, type, company_id) overriding system value values
  (9801, 'G550100', 'Matching bank', 'liquidity', 1), (9802, 'G656000', 'Bank charges', 'expense', 1), (9803, 'G550200', 'Matching bank 2', 'liquidity', 1);
insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id, company_id) overriding system value values
  (9801, 'GBK', 'Matching bank', 'bank', 9801, 8, 1), (9802, 'GBK2', 'Matching bank 2', 'bank', 9803, 8, 1);
insert into core.party (id, name, is_customer, is_supplier, country_id) overriding system value values
  (9801, 'Brasserie Lumière SA', true, false, 1), (9802, 'Atelier Verhaegen BV', true, false, 1), (9803, 'Papeterie Moderne', false, true, 1),
  (9804, 'Hooli Ltd', true, false, 1), (9805, 'Twin Peaks Ltd', true, false, 1);
insert into core.party_bank_account (party_id, account_number) values (9802, 'BE71096123456769');
-- rows added later (by later suites too) get ids past these fixed ones
select setval(pg_get_serial_sequence(t, 'id'), greatest((select last_value from pg_sequences where schemaname || '.' || sequencename = pg_get_serial_sequence(t, 'id')), 9900))
  from unnest(array['accounting.account', 'accounting.journal', 'core.party']) t \g /dev/null

-- matching rule grammar
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"label_like": "fee"}', '[]')$$, 'rule_match_unknown_key', 'rule: unknown condition refused');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"label_regex": "(("}', '[]')$$, 'rule_match_invalid', 'rule: invalid regular expression refused');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"direction": "sideways"}', '[]')$$, 'rule_match_invalid', 'rule: direction must be in or out');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"amount_min": 10, "amount_max": 5}', '[]')$$, 'rule_match_invalid', 'rule: amount_min above amount_max refused');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"label_contains": "fee"}', '[{"account_id": 9802}]')$$, 'rule_lines_invalid', 'rule: a line needs percent or amount');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, match, lines) values (1, 'x', '{"label_contains": "fee"}', '[{"account_id": 999999, "percent": 100}]')$$, 'rule_lines_invalid', 'rule: a line needs an account of the company');
select pg_temp.fails($$insert into accounting.matching_rule (company_id, name, trigger, match, lines) values (1, 'x', 'auto_validate', '{}', '[{"account_id": 9802, "percent": 100}]')$$, 'rule_match_empty', 'rule: automatic rule without conditions refused');
insert into accounting.matching_rule (id, company_id, name, trigger, match, lines, sequence) overriding system value values
  (9801, 1, 'Bank fees', 'auto_validate', '{"label_contains": ["frais", "fees"], "direction": "out", "amount_min": -50, "journal_ids": [9801]}',
   '[{"account_id": 9802, "percent": 100, "tax_ids": [2], "label": "Bank fees"}]', 1),
  (9802, 1, 'Interest', 'manual', '{"label_regex": "interest|intérêts", "direction": "in"}',
   '[{"account_id": 9802, "amount": 1.5, "label": "Handling"}, {"account_id": 3, "percent": 50, "label": "Interest"}]', 2);

do $$
declare inv_a bigint; inv_b bigint; inv_c1 bigint; inv_c2 bigint; inv_c3 bigint; inv_d bigint; bill bigint; t1 bigint; t2 bigint;
        l1 bigint; l2 bigint; l3 bigint; l4 bigint; l5 bigint; l6 bigint; l7 bigint; l8 bigint; v_pay bigint; v_pay_entry bigint;
        r record; res jsonb; v_entry bigint; v_ref text; v_names text;
begin
  -- payment references generated when customer invoices are posted
  inv_a := pg_temp.doc(9801, 1234.56, '2032-03-01');
  select payment_reference into v_ref from accounting.journal_entry where id = inv_a;
  perform pg_temp.eq(v_ref ~ '^\+\+\+[0-9]{3}/[0-9]{4}/[0-9]{5}\+\+\+$' and accounting.ogm_valid(v_ref), true, 'Belgian company: posted invoice gets a valid OGM');
  perform pg_temp.eq(v_ref, accounting.ogm_format(inv_a), 'OGM built from the entry id');
  update core.company set settings = settings || '{"payment_reference_scheme": "rf"}' where id = 1;
  inv_b := pg_temp.doc(9802, 870, '2032-03-01');
  select payment_reference, name into v_ref, v_names from accounting.journal_entry where id = inv_b;
  perform pg_temp.eq(accounting.rf_valid(v_ref) and v_ref = accounting.rf_format(v_names), true, 'scheme rf: RF reference built from the invoice number');
  update core.company set settings = settings || '{"payment_reference_scheme": "invoice_number"}' where id = 1;
  inv_c1 := pg_temp.doc(9804, 100, '2032-02-01');
  perform pg_temp.eq((select payment_reference = name from accounting.journal_entry where id = inv_c1), true, 'scheme invoice_number: the number itself');
  update core.company set settings = settings || '{"payment_reference_scheme": "bogus"}' where id = 1;
  perform pg_temp.fails($q$select pg_temp.doc(9804, 1, '2032-02-01')$q$, 'payment_reference_scheme_invalid', 'unknown scheme refused at posting');
  update core.company set settings = settings - 'payment_reference_scheme' where id = 1;
  inv_c2 := pg_temp.doc(9804, 250, '2032-02-05', 'customer_invoice', 'OWN-REF-1');
  perform pg_temp.eq((select payment_reference from accounting.journal_entry where id = inv_c2), 'OWN-REF-1', 'a reference given by the user is kept');
  inv_c3 := pg_temp.doc(9804, 400, '2032-02-10');
  bill := pg_temp.doc(9803, 99, '2032-03-01', 'vendor_bill');
  perform pg_temp.eq((select payment_reference from accounting.journal_entry where id = bill), null::text, 'vendor bills get no generated reference');
  inv_d := pg_temp.doc(9801, 432.10, '2032-03-02');
  v_pay := accounting.register_payment(array[inv_d], 9801, null, '2032-03-11');
  select journal_entry_id into v_pay_entry from accounting.payment where id = v_pay;
  t1 := pg_temp.doc(9805, 300, '2032-03-01'); t2 := pg_temp.doc(9805, 300, '2032-03-02');

  -- the bank statement
  insert into accounting.bank_statement_line (journal_id, date, label, company_name, amount, structured_reference)
  values (9801, '2032-03-10', 'VIREMENT EUROPEEN', 'BRASSERIE LUMIERE', 1234.56, (select payment_reference from accounting.journal_entry where id = inv_a)) returning id into l1;
  insert into accounting.bank_statement_line (journal_id, date, label, company_name, account_number, amount)
  values (9801, '2032-03-10', 'Payment ' || (select name from accounting.journal_entry where id = inv_b), 'ATELIER VERHAEGEN', 'BE71 0961 2345 6769', 870) returning id into l2;
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (9801, '2032-03-11', 'Hooli settlement', 9804, 650) returning id into l3;
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (9801, '2032-03-12', 'BRASSERIE LUMIERE', 9801, 432.10) returning id into l4;
  insert into accounting.bank_statement_line (journal_id, date, label, amount) values (9801, '2032-03-13', 'FRAIS DE TENUE DE COMPTE', -12.10) returning id into l5;
  insert into accounting.bank_statement_line (journal_id, date, label, amount) values (9801, '2032-03-14', 'Mystery transfer', 77.77) returning id into l6;
  insert into accounting.bank_statement_line (journal_id, date, label, amount) values (9801, '2032-03-15', 'Credit interest Q1', 20) returning id into l7;
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (9802, '2032-03-15', 'TWIN PEAKS', 9805, 300) returning id into l8;
  insert into accounting.bank_statement_line (journal_id, date, label, amount) values (9802, '2032-03-01', 'Unknown sender', 55.55);

  -- suggestions, explained
  select * into r from accounting.bank_match_suggestions(l1) where rank = 1;
  perform pg_temp.eq(r.kind || ' ' || r.journal_entry_id || ' ' || r.score, 'open_items ' || inv_a || ' 100', 'structured reference: the invoice first, score 100');
  perform pg_temp.eq(r.reasons[1] like 'Structured reference +++%+++ matches INV/%' and 'Amount equals the open balance' = any(r.reasons), true, 'structured reference: reasons explain the match');
  perform pg_temp.eq(r.journal_line_ids, array(select id from accounting.journal_line where journal_entry_id = inv_a and kind = 'payment_term' order by id), 'suggestion carries the receivable lines to reconcile');
  select * into r from accounting.bank_match_suggestions(l2) where rank = 1;
  perform pg_temp.eq(r.journal_entry_id || ' ' || r.score, inv_b || ' 90', 'invoice number in the label + amount + IBAN owner + due date = 90');
  perform pg_temp.eq('Counterparty account BE71096123456769 belongs to Atelier Verhaegen BV' = any(r.reasons) and r.reasons[1] like 'Label mentions %', true, 'party found through the counterparty IBAN');
  select * into r from accounting.bank_match_suggestions(l3) where rank = 1;
  perform pg_temp.eq(r.kind || ' ' || coalesce(r.journal_entry_id::text, 'combined') || ' ' || r.amount, 'open_items combined 650', 'combination of a party''s open invoices adding up to the amount');
  perform pg_temp.eq(r.journal_line_ids, array(select id from accounting.journal_line where journal_entry_id in (inv_c2, inv_c3) and kind = 'payment_term' order by id), 'combination: the 250 and 400 invoices');
  select * into r from accounting.bank_match_suggestions(l4) where rank = 1;
  perform pg_temp.eq(r.kind || ' ' || r.journal_entry_id || ' ' || r.score, 'payment ' || v_pay_entry || ' 90', 'posted payment not yet on the bank: amount, party, date');
  select * into r from accounting.bank_match_suggestions(l5) where rank = 1;
  perform pg_temp.eq(r.kind || ' ' || r.rule_id || ' ' || r.score, 'rule 9801 95', 'matching rule suggested (auto_validate scores 95)');
  perform pg_temp.eq('Label contains "frais"' = any(r.reasons), true, 'rule reasons name the condition that held');
  perform pg_temp.eq((select count(*) from accounting.bank_match_suggestions(l6)), 0::bigint, 'nothing plausible: no suggestion');
  perform pg_temp.eq((select count(*) from accounting.bank_match_suggestions(l1, 1)), 1::bigint, 'p_limit bounds the list');
  perform pg_temp.fails(format('select accounting.matching_rule_apply(%s, 9801)', l6), 'rule_not_applicable', 'a rule whose conditions fail cannot be applied');

  -- automatic reconciliation: dry run, then for real
  res := accounting.bank_auto_reconcile(9801, 90, true);
  perform pg_temp.eq((res ->> 'reconciled') || '/' || jsonb_array_length(res -> 'proposed') || '/' || (res ->> 'remaining'), '0/4/7', 'dry run proposes 4 lines and books nothing');
  perform pg_temp.eq((select array_agg((p ->> 'line_id')::bigint order by (p ->> 'line_id')::bigint) from jsonb_array_elements(res -> 'proposed') p), array[l1, l2, l4, l5], 'dry run: the certain lines only');
  res := accounting.bank_auto_reconcile(9801);
  perform pg_temp.eq((res ->> 'reconciled') || '/' || (res ->> 'remaining') || '/' || jsonb_array_length(res -> 'failed'), '4/3/0', 'auto reconcile: 4 reconciled, 3 left');
  perform pg_temp.eq((select string_agg(payment_status, ',' order by id) from accounting.journal_entry where id in (inv_a, inv_b)), 'paid,paid', 'invoices paid by the automatic run');
  perform pg_temp.eq((select journal_entry_id from accounting.bank_statement_line where id = l4), v_pay_entry, 'payment line linked to the payment''s entry');
  select journal_entry_id into v_entry from accounting.bank_statement_line where id = l5;
  perform pg_temp.eq((select string_agg(account_id || ':' || (debit - credit)::numeric(16,2), ' ' order by account_id) from accounting.journal_line where journal_entry_id = v_entry),
                     '6:2.10 9801:-12.10 9802:10.00', 'rule with VAT: 10.00 fees + 2.10 deductible VAT against the bank');
  perform pg_temp.eq((select tax_tags from accounting.journal_line where journal_entry_id = v_entry and account_id = 6), '{+59}'::text[], 'rule VAT line carries the tax report tags');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.bank_statement_line.reconciled' and entity_id in (l1, l2, l4, l5)), 4::bigint, 'one reconciled event per line');

  -- ambiguous: two equal invoices of the same party, nothing to tell them apart
  res := accounting.bank_auto_reconcile(9802, 40);
  perform pg_temp.eq((res ->> 'reconciled')::int, 0, 'ambiguous best match is not reconciled automatically');
  perform pg_temp.eq((select array_agg(score order by rank) from accounting.bank_match_suggestions(l8)), array[50, 50]::numeric[], 'both twins suggested with the same score');

  -- manual choices: the combination, and a rule with a fixed amount, a percentage and a remainder
  select journal_line_ids into r from accounting.bank_match_suggestions(l3) where rank = 1;
  perform accounting.statement_line_reconcile(l3, r.journal_line_ids);
  perform pg_temp.eq((select string_agg(payment_status, ',' order by id) from accounting.journal_entry where id in (inv_c1, inv_c2, inv_c3)), 'not_paid,paid,paid', 'combination reconciled: two invoices paid');
  v_entry := accounting.matching_rule_apply(l7, 9802);
  perform pg_temp.eq((select string_agg(account_id || ':' || (debit - credit)::numeric(16,2), ' ' order by account_id) from accounting.journal_line where journal_entry_id = v_entry),
                     '3:-9.25 8:-9.25 9801:20.00 9802:-1.50', 'rule lines: fixed 1.50, 50% of the rest, remainder to suspense');

  -- undoing
  perform pg_temp.eq(accounting.bank_line_unreconcile(l1), 'cancelled', 'unreconcile a booked line: its entry is cancelled');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv_a) || ' ' || (select is_reconciled from accounting.bank_statement_line where id = l1),
                     'not_paid false', 'invoice open again, line unreconciled');
  perform pg_temp.eq((select journal_entry_id from accounting.bank_match_suggestions(l1) where rank = 1), inv_a, 'the invoice is suggested again');
  perform pg_temp.eq(accounting.bank_line_unreconcile(l4), 'unlinked', 'unreconcile a payment line: only the link goes');
  perform pg_temp.eq((select state from accounting.payment where id = v_pay) || ' ' || (select kind from accounting.bank_match_suggestions(l4) where rank = 1), 'posted payment', 'payment kept and suggested again');
  perform pg_temp.eq(accounting.bank_line_unreconcile(l5), 'cancelled', 'unreconcile a rule line');
  perform pg_temp.fails(format('select accounting.bank_line_unreconcile(%s)', l5), 'line_not_reconciled', 'a line that is not reconciled cannot be unreconciled');
  perform pg_temp.eq((select count(*) from accounting.bank_match_suggestions(l2)), 0::bigint, 'a reconciled line has no suggestions');
end $$;

select pg_temp.eq((select command from core.job where name = 'accounting.bank_auto_reconcile'), 'select accounting.bank_auto_reconcile_due()', 'daily automatic reconciliation job registered');
