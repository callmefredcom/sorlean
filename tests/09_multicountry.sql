\set ON_ERROR_STOP 1
-- Five companies in five countries, each with its localisation pack (packs/*.json).
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create temp table pack (code text primary key, body jsonb);
\set gb `cat packs/gb.json`
\set be `cat packs/be.json`
\set fr `cat packs/fr.json`
\set lu `cat packs/lu.json`
\set nl `cat packs/nl.json`
insert into pack values ('gb', :'gb'), ('be', :'be'), ('fr', :'fr'), ('lu', :'lu'), ('nl', :'nl');
create temp table co (code text primary key, id bigint);
do $$
declare r record; v_id bigint; res jsonb;
begin
  for r in select * from (values ('gb','Acme UK Ltd','GB','GB123456789'),('be','Acme Belgium SRL','BE','BE0477472701'),('fr','Acme France SAS','FR','FR40303265045'),
                                 ('lu','Acme Luxembourg SARL','LU','LU26375245'),('nl','Acme Nederland BV','NL','NL123456782B90')) v(code, name, cc, vat) loop
    v_id := core.company_open(r.name, r.cc, null, r.vat);
    res := accounting.load_pack(v_id, (select body from pack where code = r.code));
    insert into co values (r.code, v_id);
    raise notice 'ok  % pack loaded: % accounts, % taxes, % tax regimes', r.code, res->>'accounts', res->>'taxes', res->>'tax_regimes';
  end loop;
end $$;
select pg_temp.eq((select c.code from core.company co join core.currency c on c.id = co.currency_id where co.id = (select id from co where code = 'gb')), 'GBP', 'UK company keeps its books in GBP');
select pg_temp.eq((select count(*) from co c join core.company k on k.id = c.id where k.settings ?& array['receivable_account_id','payable_account_id','income_account_id','expense_account_id','default_sale_tax_id','default_purchase_tax_id','exchange_gain_account_id','exchange_loss_account_id']), 5::bigint, 'all five companies have default accounts, taxes and exchange accounts');
select pg_temp.eq((select count(*) from co c join core.company k on k.id = c.id
                    join accounting.account a on a.id = (k.settings ->> 'stock_input_account_id')::bigint and a.type = 'current_liability' and not a.is_reconcilable
                   where k.settings ?& array['stock_valuation_account_id','stock_variation_account_id','price_difference_account_id']), 5::bigint,
                  'all five companies have stock accounts for perpetual valuation, goods received not invoiced on a non-reconcilable liability');
select pg_temp.eq((select string_agg(c.code || ':' || t.amount::text, ' ' order by c.code) from co c join core.company k on k.id = c.id join accounting.tax t on t.id = (k.settings->>'default_sale_tax_id')::bigint),
                  'be:21.0 fr:20.0 gb:20.0 lu:17.0 nl:21.0', 'standard VAT rate per country');

do $$
declare be bigint := (select id from co where code = 'be'); fr bigint := (select id from co where code = 'fr'); gb bigint := (select id from co where code = 'gb');
        nl bigint := (select id from co where code = 'nl'); lu bigint := (select id from co where code = 'lu');
        p_be bigint; p_fr_b2b bigint; p_fr_b2c bigint; p_us bigint; p_gb bigint; inv bigint; fp text; x record; so bigint; pay bigint; v_bnk bigint;
begin
  begin
    insert into core.party (name, vat) values ('Bad VAT', 'BE0477472702');
    raise exception 'bad VAT accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  invalid Belgian VAT number refused (check digits)'; end;
  insert into core.party (name, country_id, vat, street, zip, city) values ('Brussels Client', (select id from core.country where code='BE'), 'be 0477.472.701', 'Rue de la Loi 16', '1000', 'Bruxelles') returning id into p_be;
  insert into core.party (name, country_id, vat, is_customer) values ('Paris B2B', (select id from core.country where code='FR'), 'FR40303265045', true) returning id into p_fr_b2b;
  insert into core.party (name, country_id, kind) values ('Paris Consumer', (select id from core.country where code='FR'), 'person') returning id into p_fr_b2c;
  insert into core.party (name, country_id, street, city, zip, region_id) values ('NY Corp', (select id from core.country where code='US'), '1 Main St', 'New York', '10001', null) returning id into p_us;
  insert into core.party (name, country_id, vat) values ('London Ltd', (select id from core.country where code='GB'), 'GB999999973') returning id into p_gb;
  perform pg_temp.eq((select vat from core.party where id = p_be), 'BE0477472701', 'VAT number normalised');
  perform pg_temp.eq(core.format_address(p_be), E'Brussels Client\nRue de la Loi 16\n1000 Bruxelles\nBelgium', 'Belgian address format');
  perform pg_temp.eq(core.format_address(p_us, false) like E'1 Main St\nNew York%10001\nUnited States', true, 'US address format puts city before zip');

  -- Belgian company: tax regime by customer
  perform set_config('app.company_ids', be::text, true);
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_be)), 'Domestic', 'BE -> BE customer: domestic');
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_fr_b2b)), 'Intra-Community', 'BE -> FR business with VAT: intra-community');
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_fr_b2c)), 'EU B2C', 'BE -> FR consumer: EU B2C');
  perform pg_temp.eq((select name from accounting.tax_regime where id = accounting.detect_tax_regime(be, p_us)), 'Extra-Community', 'BE -> US: extra-community');

  -- domestic invoice: 21% by default, booked on Belgian accounts with tax-grid tags
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, currency_id)
  values (be, (select id from accounting.journal where company_id = be and code = 'INV'), 'customer_invoice', p_be, '2027-05-03', (select id from core.currency where code='EUR')) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Consulting', 1, 1000);
  perform accounting.journal_entry_post(inv);
  select * into x from accounting.journal_entry where id = inv;
  perform pg_temp.eq(x.gross_total, 1210.00, 'BE domestic invoice: 21% VAT applied by default');
  perform pg_temp.eq((select string_agg(a.code, ',' order by a.code) from accounting.journal_line l join accounting.account a on a.id = l.account_id where l.journal_entry_id = inv),
                     '400000,451000,700000', 'booked on PCMN accounts 400 / 451 / 7000');
  perform pg_temp.eq((select string_agg(code || '=' || amount::text, ' ' order by code) from accounting.financial_report('tax_grids_be', be, '2027-05-01', '2027-05-31') where amount <> 0),
                     '03=1000.00 54=210.00', 'Belgian VAT return grids 03 (base) and 54 (VAT due)');

  -- intra-community B2B: tax replaced by the 0% intra-community tax
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, currency_id)
  values (be, (select id from accounting.journal where company_id = be and code = 'INV'), 'customer_invoice', p_fr_b2b, '2027-05-04', (select id from core.currency where code='EUR')) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Consulting', 1, 1000);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = inv), 1000.00, 'BE -> FR B2B invoice: no VAT charged');
  perform pg_temp.eq((select t.amount::text || '/' || (t.code like '%EU%')::text from accounting.journal_line l join accounting.tax t on t.id = l.tax_ids[1] where l.journal_entry_id = inv and l.kind = 'product'),
                     '0.0/true', 'mapped to the 0% EU tax of the pack');

  -- UK company invoicing a US customer in USD, paid in USD at a different rate
  perform set_config('app.company_ids', gb::text, true);
  perform core.set_rates('{"USD": 1.30, "EUR": 1.17}', '2027-05-01', gb);
  perform core.set_rates('{"USD": 1.25}', '2027-06-01', gb);
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id)
  values (gb, (select id from accounting.journal where company_id = gb and code = 'INV'), 'customer_invoice', p_gb, '2027-05-10', '2027-05-10', (select id from core.currency where code='GBP')) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Domestic sale', 1, 100);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id = inv), 120.00, 'UK domestic invoice: 20% VAT in GBP');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id)
  values (gb, (select id from accounting.journal where company_id = gb and code = 'INV'), 'customer_invoice', p_us, '2027-05-10', '2027-05-10', (select id from core.currency where code='USD')) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (inv, 'product', 'Export', 1, 1300);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select gross_total::text || '/' || (select sum(debit) from accounting.journal_line where journal_entry_id = inv)::text from accounting.journal_entry where id = inv), '1300.00/1000.00', 'UK export in USD: zero-rated, 1300 USD = 1000 GBP');
  select id into v_bnk from accounting.journal where company_id = gb and code = 'BNK';
  pay := accounting.register_payment(array[inv], v_bnk, null, '2027-06-10');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id = inv), 'paid', 'USD invoice of the UK company paid');
  perform pg_temp.eq((select sum(l.credit - l.debit) from accounting.journal_line l join accounting.journal j on j.id = (select journal_id from accounting.journal_entry where id = l.journal_entry_id)
                       where j.company_id = gb and j.code = 'EXCH' and l.account_id = (select (settings->>'exchange_gain_account_id')::bigint from core.company where id = gb)), 40.00,
                     'exchange gain of 40 GBP booked in the UK books (1300 USD: 1000 booked, 1040 received)');

  -- every company's books balance independently
  perform pg_temp.eq((select count(*) from co c where (select sum(debit) - sum(credit) from accounting.trial_balance(c.id, '2027-01-01', '2027-12-31')) <> 0), 0::bigint, 'each company''s trial balance balances');
  perform pg_temp.eq((select count(distinct company_id) from accounting.journal_entry where company_id in (select id from co)), 2::bigint, 'entries stay in their own company');
end $$;
