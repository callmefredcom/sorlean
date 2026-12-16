-- Bank statement import (sql/25_bank_import.sql): format detection, camt.053 / CODA / MT940 / OFX / CSV / JSON parsing,
-- structured references, duplicates, account and currency checks, statements and their balance chain.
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

\set camt `cat client/public/assets/samples/bank/camt053.xml`
\set coda `cat client/public/assets/samples/bank/coda.cod`
\set mt940 `cat client/public/assets/samples/bank/mt940.sta`
\set ofx `cat client/public/assets/samples/bank/ofx.ofx`
\set csv `cat client/public/assets/samples/bank/statement.csv`
\set feed `cat client/public/assets/samples/bank/feed.json`
select set_config('t.camt', :'camt', false), set_config('t.coda', :'coda', false), set_config('t.mt940', :'mt940', false),
       set_config('t.ofx', :'ofx', false), set_config('t.csv', :'csv', false), set_config('t.feed', :'feed', false) \g /dev/null

-- value helpers: structured references (OGM mod 97, ISO 11649 RF), amounts, dates, demo IBANs
select pg_temp.eq(accounting.bank_reference_extract('Invoice +++202/6000/01206+++ thanks'), '202600001206', 'OGM found in a text, stored as 12 digits');
select pg_temp.eq(accounting.bank_reference_extract('+++202/6000/01207+++'), null::text, 'OGM with a wrong check digit is ignored');
select pg_temp.eq(accounting.bank_reference_extract('ref RF42 INV2 0260 0031 paid'), 'RF42INV202600031', 'RF reference printed in groups is found and compacted');
select pg_temp.eq(accounting.bank_reference_extract('RF43INV202600031'), null::text, 'RF reference with wrong check digits is ignored');
select pg_temp.eq(accounting.bank_reference_display('202600001206'), '+++202/6000/01206+++', 'OGM displayed with its separators');
select pg_temp.eq(array[accounting.bank_amount('1.234,56'), accounting.bank_amount('-12,40'), accounting.bank_amount('(5.00)'), accounting.bank_amount('12.50-'), accounting.bank_amount('€ 1,234.56')],
                  array[1234.56, -12.40, -5.00, -12.50, 1234.56]::numeric[], 'amounts with decimal comma or point, signs, parentheses');
select pg_temp.eq(array[accounting.bank_date('15/12/2026'), accounting.bank_date('2026-12-15T10:00:00'), accounting.bank_date('20261215'), accounting.bank_date('12/15/2026', 'MM/DD/YYYY')],
                  array['2026-12-15', '2026-12-15', '2026-12-15', '2026-12-15']::date[], 'dates: day first, ISO, compact, explicit template');
select pg_temp.eq(demo.bank_be_iban(101) = 'BE16999000010174' and accounting.iban_check(demo.bank_be_iban(400102)), true, 'fictitious demo IBANs carry valid check digits');
select pg_temp.eq(array[accounting.bank_file_detect(:'camt'), accounting.bank_file_detect(:'coda'), accounting.bank_file_detect(:'mt940'),
                        accounting.bank_file_detect(:'ofx'), accounting.bank_file_detect(:'csv'), accounting.bank_file_detect(:'feed')],
                  array['camt053', 'coda', 'mt940', 'ofx', 'csv', 'json'], 'each sample file is recognised');

-- a bank journal linked to the company's account; Globex holds the account De Klok pays from, and shares another with Initech
insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id) overriding system value values
  (950, 'BIMP', 'Bank import', 'bank', 7, 8), (951, 'BOTH', 'Other bank', 'bank', 7, 8), (952, 'BFX', 'Bank feeds', 'bank', 7, 8), (953, 'BCSV', 'Bank CSV', 'bank', 7, 8);
insert into core.party_bank_account (party_id, account_number, company_id) values (1, 'BE16999000010174', 1) on conflict (account_number, party_id) do update set active = true;
insert into core.party_bank_account (party_id, account_number, company_id) values (1, 'BE71096123456769', 1) on conflict (account_number, party_id) do nothing;
insert into core.party_bank_account (party_id, account_number) values (10, 'BE22999040010247'), (10, 'BE97999040010449'), (11, 'BE97999040010449')
  on conflict (account_number, party_id) do update set active = true;
update accounting.journal set bank_account_id = (select id from core.party_bank_account where party_id = 1 and account_number = 'BE16999000010174') where id = 950;
update accounting.journal set bank_account_id = (select id from core.party_bank_account where party_id = 1 and account_number = 'BE71096123456769') where id = 951;

do $$
declare r jsonb; s accounting.bank_statement; l accounting.bank_statement_line;
begin
  r := accounting.bank_statement_import(950, current_setting('t.camt'), null, 'camt053.xml');
  perform pg_temp.eq(r ->> 'format', 'camt053', 'camt.053 import: format reported');
  perform pg_temp.eq((r ->> 'imported')::int, 6, 'camt.053 import: six transactions');
  perform pg_temp.eq(r -> 'warnings', '[]'::jsonb, 'camt.053 import: no warning when the journal account matches');
  select * into s from accounting.bank_statement where id = (r #>> '{statements,0,id}')::bigint;
  perform pg_temp.eq((s.reference, s.date, s.opening_balance, s.closing_balance, s.line_count, s.balance_ok, s.state, s.source_format),
                     ('2026-12-15-287'::text, '2026-12-15'::date, 48215.37::numeric(16,2), 51989.47::numeric(16,2), 6, true, 'draft'::text, 'camt053'::text),
                     'statement: reference, date, balances, line count, balance check, draft');
  perform pg_temp.eq((r #> '{statements,0}') - 'id', jsonb_build_object('reference', '2026-12-15-287', 'date', '2026-12-15', 'lines', 6,
                     'opening_balance', 48215.37, 'closing_balance', 51989.47, 'balance_ok', true), 'result shape of a statement');
  select * into l from accounting.bank_statement_line where statement_id = s.id and amount = 1512.50;
  perform pg_temp.eq((l.structured_reference, l.company_name, l.account_number, l.external_id, l.label, l.statement_ref),
                     ('202600001206'::text, 'GLOBEX CORPORATION'::text, 'BE78999000040486'::text, 'LERP26120100001'::text, '+++202/6000/01206+++'::text, '2026-12-15-287'::text),
                     'line: OGM, counterparty name and IBAN, bank transaction id, label, statement ref');
  perform pg_temp.eq((select (structured_reference, party_id) from accounting.bank_statement_line where statement_id = s.id and amount = 726),
                     ('RF42INV202600031'::text, 10::bigint), 'line: RF creditor reference, party found by its IBAN');
  perform pg_temp.eq((select party_id from accounting.bank_statement_line where statement_id = s.id and amount = 1000), null::bigint, 'an IBAN held by two parties sets no party');
  perform pg_temp.eq((select company_name || ' ' || amount from accounting.bank_statement_line where statement_id = s.id and amount < -100), 'Kempen Steel Works -2840.00', 'outgoing transfer: the creditor is the counterparty');
  perform pg_temp.eq((select (a.entity, a.name, a.mime_type, a.sha256 is not null) from core.attachment a where a.id = s.attachment_id),
                     ('accounting.bank_statement'::text, 'camt053.xml'::text, 'application/xml'::text, true), 'the uploaded file is kept as an attachment of the statement');
  perform pg_temp.eq((select count(*)::int from core.event where topic = 'accounting.bank_statement.imported' and entity_id = s.id), 1, 'event accounting.bank_statement.imported');

  -- duplicates: the same file again, then the same transactions in CODA (same bank transaction ids)
  r := accounting.bank_statement_import(950, current_setting('t.camt'));
  perform pg_temp.eq((r ->> 'imported', r ->> 'duplicates', jsonb_array_length(r -> 'statements')), ('0'::text, '6'::text, 0), 'the same file twice imports nothing');
  r := accounting.bank_statement_import(950, current_setting('t.coda'), 'coda');
  perform pg_temp.eq((r ->> 'imported')::int + (r ->> 'duplicates')::int * 10, 60, 'CODA with the same bank references: all duplicates');

  -- confirmation and the balance chain
  r := accounting.bank_statement_confirm(s.id);
  perform pg_temp.eq((select state from accounting.bank_statement where id = s.id), 'confirmed', 'statement confirmed');
  perform pg_temp.eq((select count(*)::int from core.event where topic = 'accounting.bank_statement.confirmed' and entity_id = s.id), 1, 'event accounting.bank_statement.confirmed');
  perform pg_temp.fails(format('select accounting.bank_statement_confirm(%s)', s.id), 'statement_not_draft', 'a confirmed statement cannot be confirmed again');
  perform pg_temp.fails(format('update accounting.bank_statement_line set amount = 1 where id = %s', l.id), 'statement_confirmed', 'lines of a confirmed statement keep their amount');
  perform pg_temp.fails(format('delete from accounting.bank_statement where id = %s', s.id), 'statement_confirmed', 'a confirmed statement cannot be deleted');
  update accounting.bank_statement_line set label = 'Globex December' where id = l.id;
  perform pg_temp.eq((select label from accounting.bank_statement_line where id = l.id), 'Globex December', 'the label of a confirmed line can still be corrected');
end $$;

-- refusals: another account, another currency, not a bank journal, empty or unknown files, intraday camt
select pg_temp.fails($$select accounting.bank_statement_import(951, current_setting('t.camt'))$$, 'statement_account_mismatch', 'a file for another account is refused');
select pg_temp.fails($$select accounting.bank_statement_import(952, '{"account": {"iban": "BE16999000010174", "currency": "USD"}, "transactions": []}')$$,
                     'statement_currency_mismatch', 'a file in another currency than the journal is refused');
select pg_temp.fails($$select accounting.bank_statement_import(1, current_setting('t.camt'))$$, 'journal_not_bank', 'only bank and cash journals take bank files');
select pg_temp.fails($$select accounting.bank_statement_import(952, '   ')$$, 'bank_file_empty', 'an empty file is refused');
select pg_temp.fails($$select accounting.bank_statement_import(952, 'hello world')$$, 'bank_format_unknown', 'an unknown format is refused');
select pg_temp.fails($$select accounting.bank_statement_import(952, '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.054.001.08"/>')$$,
                     'bank_format_unsupported', 'camt.054 notifications are not statements');
select pg_temp.fails($$select accounting.bank_statement_import(952, 'not a value', 'json')$$, 'bank_file_invalid', 'malformed JSON is refused with a code');

-- the other sample formats read the same six transactions (OFX, MT940, CSV, JSON in fresh journals)
do $$
declare j int := 960; f text; r jsonb;
begin
  foreach f in array array['t.mt940', 't.ofx', 't.csv', 't.feed', 't.coda'] loop
    j := j + 1;
    insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id) overriding system value values (j, 'BS' || j, 'Sample ' || f, 'bank', 7, 8);
    r := accounting.bank_statement_import(j, current_setting(f));
    perform pg_temp.eq((select (count(*), sum(amount), count(structured_reference), count(*) filter (where amount = 726 and party_id = 10))::text from accounting.bank_statement_line where journal_id = j),
                       '(6,3774.10,2,1)', format('%s sample: 6 lines, same total, 2 structured references, the party found', r ->> 'format'));
  end loop;
  perform pg_temp.eq((select string_agg(coalesce(balance_ok::text, 'null'), ',' order by journal_id) from accounting.bank_statement where journal_id between 961 and 965),
                     'true,true,null,true,true', 'balances: MT940, OFX (derived opening), JSON and CODA check; CSV has none');
end $$;

-- camt.053 v08: an instructed amount in another currency, a batch split per transaction, a pending entry skipped
do $$
declare r jsonb;
begin
  r := accounting.bank_statement_import(952, $x$<?xml version="1.0" encoding="UTF-8"?>
<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.08"><BkToCstmrStmt><GrpHdr><MsgId>T1</MsgId><CreDtTm>2027-02-01T08:00:00</CreDtTm></GrpHdr>
<Stmt><Id>FX-1</Id><Acct><Id><IBAN>BE16999000010174</IBAN></Id><Ccy>EUR</Ccy></Acct>
<Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">1380.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><Dt><Dt>2027-02-01</Dt></Dt></Bal>
<Ntry><Amt Ccy="EUR">80.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>2027-02-01</Dt></BookgDt><AcctSvcrRef>FX-A</AcctSvcrRef>
 <NtryDtls><TxDtls><AmtDtls><InstdAmt><Amt Ccy="USD">100.00</Amt></InstdAmt></AmtDtls><RltdPties><Dbtr><Pty><Nm>Acme Inc &amp; Co</Nm></Pty></Dbtr></RltdPties>
 <RmtInf><Ustrd>USD payment</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
<Ntry><Amt Ccy="EUR">300.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>2027-02-01</Dt></BookgDt><AcctSvcrRef>BATCH-1</AcctSvcrRef>
 <NtryDtls><TxDtls><Amt Ccy="EUR">100.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><RmtInf><Ustrd>first</Ustrd></RmtInf></TxDtls>
 <TxDtls><Amt Ccy="EUR">200.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><RmtInf><Ustrd>second</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
<Ntry><Amt Ccy="EUR">5.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><Sts><Cd>PDNG</Cd></Sts><BookgDt><Dt>2027-02-01</Dt></BookgDt></Ntry>
</Stmt></BkToCstmrStmt></Document>$x$);
  perform pg_temp.eq((r ->> 'imported', r ->> 'skipped', r #>> '{statements,0,opening_balance}', r #>> '{statements,0,balance_ok}'), ('3'::text, '1'::text, '1000.00'::text, 'true'::text),
                     'camt v08: 3 lines, pending entry skipped, opening derived from the closing balance');
  perform pg_temp.eq((select string_agg(external_id, ',' order by external_id) from accounting.bank_statement_line where journal_id = 952), 'BATCH-1/1,BATCH-1/2,FX-A', 'batch booking split per transaction');
  perform pg_temp.eq((select (company_name, foreign_amount, foreign_currency_id) from accounting.bank_statement_line where external_id = 'FX-A' and journal_id = 952),
                     ('Acme Inc & Co'::text, 100.00::numeric, 2::bigint), 'instructed amount in USD kept as the foreign amount; XML escapes undone');
  -- the neutral JSON: a transaction in another currency is converted at the rate of its date (1 EUR = 1.25 USD)
  insert into core.currency_rate (currency_id, valid_from, rate, company_id) values (2, '2027-02-03', 1.25, 1);
  r := accounting.bank_statement_import(952, '{"account": {"iban": "BE16 9990 0001 0174", "currency": "EUR"}, "transactions": [{"booking_date": "2027-02-03", "amount": 50, "currency": "USD", "label": "card refund"}]}');
  perform pg_temp.eq((select (amount, foreign_amount, foreign_currency_id) from accounting.bank_statement_line where journal_id = 952 and label = 'card refund'),
                     (40.00::numeric, 50::numeric, 2::bigint), 'JSON: USD transaction converted to EUR, original kept');
  perform pg_temp.eq((r #>> '{statements,0,opening_balance}')::numeric, 1380.00, 'without balances a statement opens at the previous closing balance');
  perform pg_temp.eq((select external_id like 'h:%' from accounting.bank_statement_line where journal_id = 952 and label = 'card refund'), true, 'no transaction id: a hash is the duplicate key');
end $$;

-- MT940 with German ?-subfields in :86:
do $$
declare r jsonb;
begin
  insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id) overriding system value values (954, 'BMT', 'MT940 bank', 'bank', 7, 8);
  r := accounting.bank_statement_import(954, E':20:STARTUMS\n:25:10020030/1234567\n:28C:1/1\n:60F:C270101EUR1000,00\n:61:2701020102D25,50NDDTNONREF\n:86:105?00SEPA-LASTSCHRIFT?20EREF+INV-77?21SVWZ+Rechnung 77 Januar?30DEUTDEFFXXX\n?31DE89370400440532013000?32Stadtwerke Musterstadt\n:62F:C270102EUR974,50\n-');
  perform pg_temp.eq((select (amount, label, company_name, account_number, details ->> 'end_to_end_id') from accounting.bank_statement_line where journal_id = 954),
                     (-25.50::numeric, 'Rechnung 77 Januar'::text, 'Stadtwerke Musterstadt'::text, 'DE89370400440532013000'::text, 'INV-77'::text), 'MT940 ?-subfields: purpose, name, IBAN, end-to-end id');
  perform pg_temp.eq(r #>> '{statements,0,balance_ok}', 'true', 'MT940 balances 60F + lines = 62F');
end $$;

-- CSV: explicit mapping (debit/credit columns, decimal comma, date template, a title row), identical rows, auto-detection
do $$
declare r jsonb; c text := E'Kontoauszug\nBuchungstag;Text;Soll;Haben;Empfänger\n15.01.2027;Miete Januar;1.200,00;;Hausverwaltung Meier\n16.01.2027;Kaffee;3,50;;Café\n16.01.2027;Kaffee;3,50;;Café\n17.01.2027;Gutschrift;;250,00;Kunde X\n';
begin
  r := accounting.bank_statement_import(953, c, 'csv', 'konto.csv', '{"delimiter": ";", "decimal": ",", "date_format": "DD.MM.YYYY", "skip_rows": 1,
     "columns": {"date": "Buchungstag", "label": "Text", "debit": "Soll", "credit": "Haben", "counterparty_name": "Empfänger"}}');
  perform pg_temp.eq((r ->> 'imported', (select sum(amount) from accounting.bank_statement_line where journal_id = 953)::text), ('4'::text, '-957.00'::text), 'CSV mapping: 4 rows, debit and credit columns');
  r := accounting.bank_statement_import(953, c, 'csv', 'konto.csv');
  perform pg_temp.eq((r ->> 'imported', r ->> 'duplicates'), ('0'::text, '4'::text), 'CSV re-import: identical rows keep distinct hashes, all four are duplicates');
  insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id) overriding system value values (955, 'BCS2', 'CSV auto', 'bank', 7, 8);
  r := accounting.bank_statement_import(955, c);
  perform pg_temp.eq((r ->> 'format', r ->> 'imported', (select min(date) from accounting.bank_statement_line where journal_id = 955)::text), ('csv'::text, '4'::text, '2027-01-15'::text),
                     'CSV without mapping: header, delimiter, decimal comma and day-first dates recognised');
  perform pg_temp.fails($q$select accounting.bank_statement_import(955, E'Date;Amount\n2027-01-01;5\n', 'csv', null, '{"columns": {"date": "Booking day"}}')$q$,
                        'csv_column_missing', 'a mapped column missing from the header is named');
  perform pg_temp.fails($q$select accounting.bank_statement_import(955, E'Foo;Bar\n1;2\n', 'csv')$q$, 'csv_columns_unknown', 'unrecognised CSV columns ask for a mapping');
end $$;

-- statements without balances, mismatches, the chain, and deleting a draft
do $$
declare r jsonb; s2 bigint; s3 bigint; s4 bigint; v_feed text := '{"account": {"iban": "BE16999000010174", "currency": "EUR"}, "statement": %s, "transactions": [%s]}';
begin
  -- the next statement of journal 950 opens at a wrong balance
  r := accounting.bank_statement_import(950, format(v_feed, '{"reference": "S2", "date": "2026-12-31", "opening_balance": 51000, "closing_balance": 51100}',
                                                    '{"external_id": "S2-1", "booking_date": "2026-12-20", "amount": 100, "label": "Deposit"}'));
  s2 := (r #>> '{statements,0,id}')::bigint;
  perform pg_temp.fails(format('select accounting.bank_statement_confirm(%s)', s2), 'statement_chain_break', 'a statement must open at the previous closing balance');
  update accounting.bank_statement set opening_balance = 51989.47, closing_balance = 52089.47 where id = s2;
  perform pg_temp.eq((accounting.bank_statement_confirm(s2) ->> 'state'), 'confirmed', 'corrected balances: the chain holds');
  r := accounting.bank_statement_import(950, format(v_feed, '{"reference": "S3", "date": "2027-01-15", "opening_balance": 52089.47, "closing_balance": 52000}',
                                                    '{"external_id": "S3-1", "booking_date": "2027-01-10", "amount": 50, "label": "Deposit"}'));
  s3 := (r #>> '{statements,0,id}')::bigint;
  perform pg_temp.eq(r #>> '{statements,0,balance_ok}', 'false', 'balance_ok is false when the lines do not add up');
  perform pg_temp.fails(format('select accounting.bank_statement_confirm(%s)', s3), 'statement_balance_mismatch', 'a statement whose lines do not add up is not confirmed');
  r := accounting.bank_statement_import(950, format(v_feed, '{"reference": "S4", "date": "2027-01-31", "opening_balance": 52139.47, "closing_balance": 52140.47}',
                                                    '{"external_id": "S4-1", "booking_date": "2027-01-20", "amount": 1, "label": "Interest"}'));
  s4 := (r #>> '{statements,0,id}')::bigint;
  perform pg_temp.fails(format('select accounting.bank_statement_confirm(%s)', s4), 'previous_statement_draft', 'statements are confirmed in date order');
  -- a line removed from a draft statement updates its count and check; deleting the draft removes its lines
  delete from accounting.bank_statement_line where statement_id = s4;
  perform pg_temp.eq((select (line_count, balance_ok) from accounting.bank_statement where id = s4), (0, false), 'line count and balance check follow the lines');
  delete from accounting.bank_statement where id = s3;
  perform pg_temp.eq((select count(*)::int from accounting.bank_statement_line where external_id = 'S3-1'), 0, 'deleting a draft statement deletes its lines');
  -- a statement with no balance at all (first CSV of a journal) cannot be confirmed
  perform pg_temp.fails(format('select accounting.bank_statement_confirm(%s)', (select id from accounting.bank_statement where journal_id = 963)), 'statement_balance_missing',
                        'a statement without balances is not confirmed');
end $$;
