\set ON_ERROR_STOP 1
-- General ledger, partner ledger and the French audit file (FEC, article A47 A-1 LPF): a French company with a closed
-- 2025 and a 2026 of invoices, a paid invoice, a bill in US dollars and manual entries. The ledgers must agree with the
-- trial balance; the FEC must carry the opening balances, every posted line in the 18 columns, the matching of paid items,
-- the foreign currency and the validation date, and its checks must catch a numbering gap and an entry out of order.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
\set fr `cat packs/fr.json`
create temp table fpack (body jsonb);
insert into fpack values (:'fr');
create temp table fk (key text primary key, id bigint);

-- a posted manual entry in the MISC journal: p_lines = [[account code, debit, credit], ...]
create or replace function pg_temp.je(p_co bigint, p_date date, p_lines jsonb, p_ref text default null) returns bigint language plpgsql as $$
declare v_id bigint; x jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date, ref)
  values (p_co, (select id from accounting.journal where company_id = p_co and code = 'MISC'), 'entry', p_date, p_ref) returning id into v_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    insert into accounting.journal_line (journal_entry_id, kind, account_id, debit, credit)
    values (v_id, 'entry', (select id from accounting.account where company_id = p_co and code = x ->> 0), (x ->> 1)::numeric, (x ->> 2)::numeric);
  end loop;
  perform accounting.journal_entry_post(v_id);
  return v_id;
end $$;
-- a customer invoice or vendor bill with one line on an account, no tax
create or replace function pg_temp.doc(p_co bigint, p_type text, p_party bigint, p_date date, p_account text, p_amount numeric, p_ccy text default null) returns bigint language plpgsql as $$
declare v_id bigint;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref, currency_id)
  values (p_co, (select id from accounting.journal where company_id = p_co and type = case when p_type like 'customer_%' then 'sale' else 'purchase' end order by id limit 1),
          p_type, p_party, p_date, p_date, case when p_type like 'vendor_%' then 'SUP-' || to_char(p_date, 'MMDD') end,
          coalesce((select id from core.currency where code = p_ccy), (select currency_id from core.company where id = p_co)))
  returning id into v_id;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (v_id, 'product', 'Services', (select id from accounting.account where company_id = p_co and code = p_account), 1, p_amount, '{}');
  perform accounting.journal_entry_post(v_id);
  return v_id;
end $$;

-- 2025: capital paid in, a sale, rent; the year is closed. 2026: two invoices (one paid), a bill in USD, an adjustment.
do $$
declare co bigint; cust bigint; cust2 bigint; sup bigint; inv bigint; fy bigint; bank bigint;
begin
  co := core.company_open('Ledgers et FEC SAS', 'FR');
  perform accounting.load_pack(co, (select body from fpack));
  perform set_config('app.company_ids', co::text, false);
  update core.party set company_registry = '732 829 320 00074' where id = (select party_id from core.company where id = co);
  perform core.set_rates('{"USD": 1.25}', '2026-01-01', co);
  insert into core.party (name, ref, is_customer, country_id) values ('Boulangerie Martin', 'C-MARTIN', true, (select country_id from core.company where id = co)) returning id into cust;
  insert into core.party (name, ref, is_customer, country_id) values ('Atelier Dubois', 'C-DUBOIS', true, (select country_id from core.company where id = co)) returning id into cust2;
  insert into core.party (name, ref, is_supplier, country_id) values ('Acme Software Inc', 'S-ACME', true, (select id from core.country where code = 'US')) returning id into sup;
  select id into bank from accounting.journal where company_id = co and code = 'BNK';

  perform pg_temp.je(co, '2025-01-10', '[["512000", 10000, 0], ["101300", 0, 10000]]', 'Capital');
  inv := pg_temp.doc(co, 'customer_invoice', cust, '2025-03-01', '706000', 1500);       -- left open at year end
  perform pg_temp.je(co, '2025-06-30', '[["613200", 400, 0], ["512000", 0, 400]]', 'Loyer');
  fy := accounting.fiscal_year_ensure(co, '2025-06-30');
  perform accounting.fiscal_year_ensure(co, '2026-06-30');
  insert into fk values ('co', co), ('cust', cust), ('cust2', cust2), ('sup', sup), ('fy2025', fy), ('inv2025', inv);
  -- the 2026 FEC before 2025 is closed: 2025's result is carried on the result account
  create temp table an_before as select * from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where journal_code = 'AN';
  perform accounting.fiscal_year_close(fy);

  inv := pg_temp.doc(co, 'customer_invoice', cust, '2026-02-01', '706000', 600);
  perform accounting.register_payment(array[inv], bank, null, '2026-02-20');
  insert into fk values ('inv_paid', inv);
  perform pg_temp.doc(co, 'customer_invoice', cust2, '2026-03-05', '706000', 250);
  insert into fk values ('bill_usd', pg_temp.doc(co, 'vendor_bill', sup, '2026-04-01', '626000', 100, 'USD'));
  perform pg_temp.je(co, '2026-05-31', '[["613200", 420, 0], ["512000", 0, 420]]', E'Loyer\tmai\r\n');
end $$;

-- the ledgers agree with the trial balance
do $$
declare co bigint := (select id from fk where key = 'co'); cust bigint := (select id from fk where key = 'cust');
begin
  perform set_config('app.company_ids', co::text, true);
  perform pg_temp.eq((select count(*) from (
                        select distinct on (account_id) account_id, balance from accounting.general_ledger(co, '2026-01-01', '2026-12-31')
                         order by account_id, date desc, journal_line_id desc nulls last) g
                        full join (select account_id, closing from accounting.trial_balance(co, '2026-01-01', '2026-12-31') where closing <> 0 or opening <> 0) t using (account_id)
                       where g.balance is distinct from t.closing), 0::bigint,
                     'general ledger: each account ends on its trial balance closing');
  perform pg_temp.eq((select balance from accounting.general_ledger(co, '2026-01-01', '2026-12-31', '411') where journal_entry_id is null), 1500.00,
                     'general ledger: the receivables open with the 2025 invoice still due');
  perform pg_temp.eq((select count(*) from accounting.general_ledger(co, '2026-01-01', '2026-12-31', '7')), 2::bigint,
                     'general ledger: income opens at zero after the closing (no opening row) and lists the 2026 invoices');
  perform pg_temp.eq((select string_agg(coalesce(entry_name, 'opening') || ' ' || debit || ' ' || credit || ' ' || balance, ' | ' order by date, journal_line_id nulls first)
                        from accounting.partner_ledger(co, '2026-01-01', '2026-12-31', 'receivable', cust)),
                     'opening 0 0 1500.00 | ' || (select name from accounting.journal_entry where id = (select id from fk where key = 'inv_paid')) || ' 600.00 0 2100.00 | '
                       || (select distinct e.name from accounting.journal_entry e join accounting.journal_line l on l.journal_entry_id = e.id
                            where l.company_id = co and l.matching_ref = (select matching_ref from accounting.journal_line where journal_entry_id = (select id from fk where key = 'inv_paid') and matching_ref is not null)
                              and e.id <> (select id from fk where key = 'inv_paid')) || ' 0 600.00 1500.00',
                     'partner ledger: opening, the invoice and its payment, with the running balance');
  perform pg_temp.eq((select open_amount from accounting.partner_ledger(co, '2026-01-01', '2026-12-31', 'receivable', cust) where journal_entry_id = (select id from fk where key = 'inv_paid')),
                     0.00, 'partner ledger: the paid invoice has nothing left open');
  perform pg_temp.eq((select count(distinct party_id) from accounting.partner_ledger(co, '2026-01-01', '2026-12-31')), 2::bigint, 'partner ledger: both customers');
  perform pg_temp.eq((select sum(balance) from (select distinct on (party_id) party_id, balance from accounting.partner_ledger(co, '2026-01-01', '2026-12-31')
                                                   order by party_id, date desc, journal_line_id desc nulls last) x),
                     (select sum(receivable) from accounting.party_balance where company_id = co), 'partner ledger: closing balances equal what customers owe');
  perform pg_temp.eq((select -balance from accounting.partner_ledger(co, '2026-01-01', '2026-12-31', 'payable') order by date desc limit 1), 80.00,
                     'partner ledger: the vendor side, the USD bill at its euro value (100 USD at 1.25 per euro)');
end $$;

-- the FEC
do $$
declare co bigint := (select id from fk where key = 'co'); f jsonb; v_lines text[]; v_hdr text; x record; v_pay text;
begin
  perform set_config('app.company_ids', co::text, true);
  f := accounting.fec_export(co, '2026-01-01', '2026-12-31');
  perform pg_temp.eq(f ->> 'filename', '732829320FEC20261231.txt', 'FEC file name: SIREN, FEC, closing date');
  perform pg_temp.eq(f -> 'checks', '[]'::jsonb, 'FEC checks: a clean file');
  v_lines := string_to_array(rtrim(f ->> 'content', E'\r\n'), E'\r\n');
  v_hdr := v_lines[1];
  perform pg_temp.eq(v_hdr, 'JournalCode	JournalLib	EcritureNum	EcritureDate	CompteNum	CompteLib	CompAuxNum	CompAuxLib	PieceRef	PieceDate	EcritureLib	Debit	Credit	EcritureLet	DateLet	ValidDate	Montantdevise	Idevise',
                     'FEC header: the 18 columns, tab-separated');
  perform pg_temp.eq((select count(*) from unnest(v_lines) l where array_length(string_to_array(l, E'\t'), 1) <> 18), 0::bigint, 'FEC: every line has 18 fields');
  perform pg_temp.eq(array_length(v_lines, 1) - 1, (f ->> 'lines')::int, 'FEC: one line per row after the header');
  perform pg_temp.eq((f ->> 'debit')::numeric, (f ->> 'credit')::numeric, 'FEC: debits equal credits');
  perform pg_temp.eq((select count(*) from unnest(v_lines[2:]) l where split_part(l, E'\t', 4) !~ '^\d{8}$' or split_part(l, E'\t', 12) !~ '^\d+,\d{2}$'), 0::bigint,
                     'FEC: dates as YYYYMMDD and amounts with a decimal comma');
  perform pg_temp.eq((select string_agg(compte_num || ' ' || coalesce(comp_aux_num, '-') || ' ' || debit || ' ' || credit, ', ' order by compte_num)
                        from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where journal_code = 'AN'),
                     '101300 - 0.00 10000.00, 120000 - 0.00 1100.00, 411000 C-MARTIN 1500.00 0.00, 512000 - 9600.00 0.00',
                     'FEC opening (AN): balance-sheet accounts, the customer by partner, the 2025 result on the result account');
  perform pg_temp.eq((select count(*) from (select * from an_before except select * from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where journal_code = 'AN') d), 0::bigint,
                     'FEC opening: the same before and after 2025 is closed (unclosed results go to the result account)');
  perform pg_temp.eq((select count(*) from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where journal_code = 'AN' and ecriture_date = '2026-01-01' and ecriture_num = 'AN-20260101'), 4::bigint,
                     'FEC opening: dated the first day, one entry number');
  select * into x from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where compte_num = '411000' and ecriture_num = (select name from accounting.journal_entry where id = (select id from fk where key = 'inv_paid'));
  perform pg_temp.eq(x.comp_aux_num || ' ' || x.comp_aux_lib, 'C-MARTIN Boulangerie Martin', 'FEC: a receivable line carries its customer (CompAuxNum, CompAuxLib)');
  perform pg_temp.eq((x.ecriture_let is not null, x.date_let), (true, '2026-02-20'::date), 'FEC: a paid invoice carries its matching code and the date it was settled');
  perform pg_temp.eq(x.valid_date, current_date, 'FEC: ValidDate is the day the entry was posted');
  perform pg_temp.eq(x.compte_lib, 'Clients', 'FEC: account labels in French');
  perform pg_temp.eq((select string_agg(distinct idevise || ' ' || abs(montant_devise), ',') from accounting.fec_lines(co, '2026-01-01', '2026-12-31')
                       where ecriture_num = (select name from accounting.journal_entry where id = (select id from fk where key = 'bill_usd'))), 'USD 100.00',
                     'FEC: the USD bill carries its currency amount (Montantdevise, Idevise)');
  perform pg_temp.eq((select count(*) from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where idevise is not null and ecriture_num not in
                       (select name from accounting.journal_entry where id = (select id from fk where key = 'bill_usd'))), 0::bigint, 'FEC: euro lines leave the currency empty');
  perform pg_temp.eq((select count(*) from unnest(v_lines) l where l like '%	Loyer mai	%'), 2::bigint, 'FEC: a label with a tab and a line break stays in its field on both lines of its entry');
  perform pg_temp.eq((select count(*) from accounting.fec_lines(co, '2026-01-01', '2026-12-31') where ecriture_date < '2026-01-01' or (journal_code <> 'AN' and ecriture_date > '2026-12-31')),
                     0::bigint, 'FEC: only the period''s entries after the opening');
end $$;

-- posted_at, and the checks catching a numbering gap and an entry out of order
do $$
declare co bigint := (select id from fk where key = 'co'); e bigint; v_name text; c jsonb;
begin
  perform set_config('app.company_ids', co::text, true);
  e := pg_temp.je(co, '2026-06-30', '[["613200", 10, 0], ["512000", 0, 10]]', 'Erreur');
  perform pg_temp.eq((select posted_at is not null from accounting.journal_entry where id = e), true, 'posting stamps posted_at');
  perform accounting.journal_entry_reset_to_draft(e);
  perform pg_temp.eq((select posted_at from accounting.journal_entry where id = e), null::timestamptz, 'a reset to draft clears posted_at');
  perform accounting.journal_entry_cancel(e);
  select name into v_name from accounting.journal_entry where id = e;
  perform pg_temp.je(co, '2026-07-31', '[["613200", 30, 0], ["512000", 0, 30]]', 'Juillet');
  perform pg_temp.je(co, '2026-07-15', '[["613200", 20, 0], ["512000", 0, 20]]', 'Mi-juillet');
  c := accounting.fec_export(co, '2026-01-01', '2026-12-31') -> 'checks';
  perform pg_temp.eq((select string_agg(x ->> 'code', ',' order by x ->> 'code') from jsonb_array_elements(c) x), 'not_chronological,number_not_posted',
                     'FEC checks: a cancelled number and an entry dated before an earlier number');
  perform pg_temp.eq((select x ->> 'message' from jsonb_array_elements(c) x where x ->> 'code' = 'number_not_posted'),
                     v_name || ' is numbered but cancelled: the sequence has a gap in the file', 'FEC checks: the gap names the entry');
  update core.party set company_registry = null where id = (select party_id from core.company where id = co);
  perform pg_temp.eq((select count(*) from accounting.fec_checks(co, '2026-01-01', '2026-12-31') where code = 'siren_missing'), 1::bigint, 'FEC checks: a missing SIREN');
  update core.party set vat = 'FR44732829320' where id = (select party_id from core.company where id = co);
  perform pg_temp.eq(accounting.fec_export(co, '2026-01-01', '2026-12-31') ->> 'filename', '732829320FEC20261231.txt', 'FEC: the SIREN can come from the French VAT number');
end $$;
