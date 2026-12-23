\set ON_ERROR_STOP 1
-- Official VAT returns (BE, GB, FR, NL layouts), the filing lifecycle, export files and VIES verification records.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text; v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_detail = pg_exception_detail, v_state = returned_sqlstate; end;
  if coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success') <> p_code then
    raise exception 'ASSERT % : expected %, got %', msg, p_code, coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success');
  end if;
  raise notice 'ok  %', msg;
end $$;
-- one invoice, bill or credit note with a single product line, posted; p_tax: a tax code of the pack, or null for the default
create or replace function pg_temp.doc(p_company bigint, p_type text, p_party bigint, p_on date, p_price numeric, p_tax text default null) returns bigint language plpgsql as $$
declare v bigint;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id)
  values (p_company, (select id from accounting.journal where company_id = p_company and code = case when p_type like 'customer%' then 'INV' else 'BILL' end),
          p_type, p_party, p_on, p_on, (select currency_id from core.company where id = p_company)) returning id into v;
  if p_tax is null then
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price) values (v, 'product', 'Item', 1, p_price);
  else
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids)
    values (v, 'product', 'Item', 1, p_price, array[(select id from accounting.tax where company_id = p_company and code = p_tax)]);
  end if;
  perform accounting.journal_entry_post(v);
  return v;
end $$;
create or replace function pg_temp.box(r jsonb, p_code text) returns numeric language sql as $$ select (r -> 'values' ->> p_code)::numeric $$;

create temp table pack (code text primary key, body jsonb);
\set be `cat packs/be.json`
\set gb `cat packs/gb.json`
\set fr `cat packs/fr.json`
\set nl `cat packs/nl.json`
insert into pack values ('be', :'be'), ('gb', :'gb'), ('fr', :'fr'), ('nl', :'nl');
create temp table vco (code text primary key, id bigint);
do $$
declare r record; v bigint;
begin
  for r in select * from (values ('be','VAT Test BV','BE','BE0477472701'), ('gb','VAT Test Ltd','GB','GB999999973'),
                                 ('fr','VAT Test SAS','FR','FR40303265045'), ('nl','VAT Test NL BV','NL','NL123456782B90')) x(code, name, cc, vat) loop
    v := core.company_open(r.name, r.cc, null, r.vat);
    perform accounting.load_pack(v, (select body from pack where code = r.code));
    insert into vco values (r.code, v);
  end loop;
  update core.party set street = 'Rue de la Loi 16', zip = '1000', city = 'Bruxelles', email = 'vat@example.be'
   where id = (select party_id from core.company where id = (select id from vco where code = 'be'));
end $$;
select set_config('app.company_ids', (select string_agg(id::text, ',' order by code) from vco) || ',1', false) \g /dev/null

select pg_temp.eq((select string_agg(country_code || ':' || n, ' ' order by country_code) from (select country_code, count(*) n from accounting.vat_return_box group by 1) x),
                  'BE:33 FR:52 GB:10 LU:58 NL:26', 'VAT return layouts seeded for five countries');
select pg_temp.fails($$insert into accounting.vat_return_box (country_code, code, label, source, formula) values ('BE', 'zz', 'bad', 'formula', '{71}; drop table x')$$,
                     '23514', 'a layout formula outside the expression grammar is refused');

-- ===================================================================== Belgium, Q2 2031
do $$
declare be bigint := (select id from vco where code = 'be'); c_be bigint; c_fr bigint; s_be bigint; s_de bigint; r jsonb; f bigint; f2 bigint; x jsonb; doc xml;
        ns text[] := array[array['ns2', 'http://www.minfin.fgov.be/VATConsignment'], array['c', 'http://www.minfin.fgov.be/InputCommon']];
begin
  insert into core.party (name, country_id, vat) values ('Client Bruxelles', (select id from core.country where code = 'BE'), 'BE0477472701') returning id into c_be;
  insert into core.party (name, country_id, vat) values ('Client Paris', (select id from core.country where code = 'FR'), 'FR40303265045') returning id into c_fr;
  insert into core.party (name, country_id) values ('Fournisseur Liège', (select id from core.country where code = 'BE')) returning id into s_be;
  insert into core.party (name, country_id, vat) values ('Lieferant Köln', (select id from core.country where code = 'DE'), 'DE123456789') returning id into s_de;

  perform pg_temp.doc(be, 'customer_invoice', c_be, '2031-04-10', 1000);                       -- 21%
  perform pg_temp.doc(be, 'customer_invoice', c_be, '2031-04-11', 500, 'vat_sale_6');          -- 6%
  perform pg_temp.doc(be, 'customer_invoice', c_fr, '2031-05-02', 2000);                       -- intra-EU supply (regime)
  perform pg_temp.doc(be, 'customer_credit_note', c_be, '2031-05-20', 100);                    -- credit note issued
  perform pg_temp.doc(be, 'vendor_bill', s_be, '2031-05-05', 800);                             -- domestic purchase 21%
  perform pg_temp.doc(be, 'vendor_bill', s_de, '2031-06-01', 1000);                            -- intra-EU acquisition, reverse charge
  perform pg_temp.doc(be, 'vendor_credit_note', s_be, '2031-06-15', 50);                       -- credit note received
  perform pg_temp.doc(be, 'customer_invoice', c_be, '2031-07-01', 999);                        -- next quarter: ignored

  r := accounting.vat_return(be, '2031-04-01', '2031-06-30');
  perform pg_temp.eq(r ->> 'period', '2031-Q2', 'BE return period label');
  perform pg_temp.eq(pg_temp.box(r, '03') || '/' || pg_temp.box(r, '01') || '/' || pg_temp.box(r, '54'), '1000.00/500.00/240.00', 'BE grids 03, 01 and VAT due 54');
  perform pg_temp.eq(pg_temp.box(r, '46'), 2000.00, 'BE intra-Community supply in grid 46');
  perform pg_temp.eq(pg_temp.box(r, '49') || '/' || pg_temp.box(r, '64'), '100.00/21.00', 'BE credit note issued: grids 49 and 64, positive');
  perform pg_temp.eq(pg_temp.box(r, '81') || '/' || pg_temp.box(r, '86') || '/' || pg_temp.box(r, '55'), '800.00/1000.00/210.00', 'BE purchases 81, acquisition 86, reverse-charge VAT due 55');
  perform pg_temp.eq(pg_temp.box(r, '59'), 378.00, 'BE deductible VAT 59 = domestic 168 + reverse charge 210');
  -- the ledger side of the reverse charge: deductible VAT debited, VAT due credited (not the other way round)
  perform pg_temp.eq((select sum(l.debit - l.credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                       join accounting.account a on a.id = l.account_id where m.company_id = be and m.party_id = s_de and m.type = 'vendor_bill' and a.code = '411000')
                     || '/' || (select sum(l.credit - l.debit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                       join accounting.account a on a.id = l.account_id where m.company_id = be and m.party_id = s_de and m.type = 'vendor_bill' and a.code = '451000'),
                     '210.00/210.00', 'BE reverse charge books 210 deductible (debit 411000) and 210 due (credit 451000)');
  perform pg_temp.eq(pg_temp.box(r, '85') || '/' || pg_temp.box(r, '63'), '50.00/10.50', 'BE credit note received: grids 85 and 63');
  perform pg_temp.eq(pg_temp.box(r, 'XX') || '/' || pg_temp.box(r, 'YY'), '460.50/399.00', 'BE totals XX (54..63) and YY (59+62+64)');
  perform pg_temp.eq(pg_temp.box(r, '71') || '/' || pg_temp.box(r, '72') || '/' || (r ->> 'net_due'), '61.50/0.00/61.50', 'BE grid 71 = XX - YY, grid 72 empty, net due');
  perform pg_temp.eq((select count(*) from jsonb_array_elements(r -> 'checks') e where not (e ->> 'passed')::boolean), 0::bigint, 'BE consistency checks all pass');
  perform pg_temp.eq((r ->> 'passed')::boolean, true, 'BE return passes');
  perform pg_temp.eq((select count(*) from jsonb_array_elements(r -> 'boxes') e where e ->> 'code' = 'net'), 0::bigint, 'internal net box not listed among boxes');
  perform pg_temp.fails(format($q$select accounting.vat_return(%s, '2031-04-01', '2031-06-30', '{"54": 5}')$q$, be), 'vat_box_not_manual', 'only manual boxes take an amount');
  perform pg_temp.eq(pg_temp.box(accounting.vat_return(be, '2031-04-01', '2031-06-30', '{"91": 120}'), '91'), 120.00, 'manual grid 91 taken from p_manual');

  -- filing lifecycle
  f := accounting.vat_filing_prepare(be, '2031-04-01', '2031-06-30');
  perform pg_temp.eq((select state || '/' || name || '/' || net_due from accounting.vat_filing where id = f), 'draft/VAT 2031-Q2/61.50', 'filing prepared as a draft');
  perform pg_temp.doc(be, 'customer_invoice', c_be, '2031-06-20', 100);
  perform pg_temp.eq(accounting.vat_filing_prepare(be, '2031-04-01', '2031-06-30'), f, 'preparing again refreshes the same draft');
  perform pg_temp.eq((select (amounts ->> '03') || '/' || net_due from accounting.vat_filing where id = f), '1100.00/82.50', 'refreshed amounts');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.vat_filing.prepared' and entity_id = f), 2::bigint, 'prepared event emitted');

  x := accounting.vat_return_file(f);
  perform pg_temp.eq(x ->> 'content_type', 'application/xml', 'BE export is XML');
  doc := xmlparse(document (x ->> 'content'));
  perform pg_temp.eq(xml_is_well_formed_document(x ->> 'content'), true, 'Intervat XML is well formed');
  perform pg_temp.eq((xpath('/ns2:VATConsignment/ns2:VATDeclaration/ns2:Declarant/c:VATNumber/text()', doc, ns))[1]::text, '0477472701', 'Intervat declarant VAT number');
  perform pg_temp.eq((xpath('//ns2:Period/ns2:Quarter/text()', doc, ns))[1]::text || '/' || (xpath('//ns2:Period/ns2:Year/text()', doc, ns))[1]::text, '2/2031', 'Intervat quarter and year');
  perform pg_temp.eq((xpath('//ns2:Data/ns2:Amount[@GridNumber="3"]/text()', doc, ns))[1]::text, '1100.00', 'Intervat grid 3');
  perform pg_temp.eq((xpath('//ns2:Data/ns2:Amount[@GridNumber="71"]/text()', doc, ns))[1]::text, '82.50', 'Intervat grid 71');
  perform pg_temp.eq(cardinality(xpath('//ns2:Data/ns2:Amount[@GridNumber="72"]', doc, ns)), 0, 'empty grids are left out');
  perform pg_temp.eq(cardinality(xpath('//ns2:Amount[@GridNumber="0"]', doc, ns)) + cardinality(xpath('//ns2:Amount[not(@GridNumber)]', doc, ns)), 0, 'no subtotal (XX/YY) in the file');
  perform pg_temp.eq(x ->> 'filename', 'vat-return-BE-0477472701-2031-Q2.xml', 'Intervat file name');
  perform pg_temp.eq(((accounting.vat_return_file(f, 'json') ->> 'content')::jsonb ->> 'form') = '625', true, 'BE structured JSON on request');

  perform pg_temp.eq(accounting.vat_filing_mark_submitted(f, 'INTERVAT-123'), 'VAT 2031-Q2', 'filing marked submitted');
  perform pg_temp.eq((select state || '/' || reference || '/' || (submitted_at is not null)::text from accounting.vat_filing where id = f), 'submitted/INTERVAT-123/true', 'submission recorded');
  perform pg_temp.eq((select tax_locked_until from core.company where id = be), date '2031-06-30', 'tax lock moved to the end of the period');
  perform pg_temp.fails(format($q$select pg_temp.doc(%s, 'customer_invoice', %s, '2031-06-25', 10)$q$, be, c_be), 'tax_period_locked', 'taxed entry in a submitted period refused');
  perform pg_temp.fails(format($q$select accounting.vat_filing_prepare(%s, '2031-04-01', '2031-06-30')$q$, be), 'vat_period_filed', 're-preparing a submitted period needs the amendment flag');
  perform pg_temp.fails(format($q$select accounting.vat_filing_prepare(%s, '2031-05-01', '2031-07-31')$q$, be), 'vat_period_overlap', 'overlapping period refused');
  perform pg_temp.fails(format($q$select accounting.vat_filing_mark_submitted(%s)$q$, f), 'filing_not_draft', 'a submitted return cannot be submitted again');
  perform pg_temp.fails(format($q$update accounting.vat_filing set net_due = 0 where id = %s$q$, f), 'action_only', 'frozen amounts cannot be edited directly');
  f2 := accounting.vat_filing_prepare(be, '2031-04-01', '2031-06-30', true);
  perform pg_temp.eq((select is_amendment::text || '/' || (amends_filing_id = f)::text || '/' || state || '/' || name from accounting.vat_filing where id = f2),
                     'true/true/draft/VAT 2031-Q2 (amendment)', 'amendment prepared and linked to the submitted return');
  perform pg_temp.eq(accounting.vat_filing_mark_accepted(f, 'ACK-9'), 'VAT 2031-Q2', 'submitted return accepted');
  perform pg_temp.eq((select state || '/' || reference from accounting.vat_filing where id = f), 'accepted/ACK-9', 'acceptance recorded');
  perform pg_temp.fails(format($q$select accounting.vat_filing_mark_accepted(%s)$q$, f2), 'filing_not_submitted', 'a draft cannot be accepted');
  perform pg_temp.fails(format('delete from accounting.vat_filing where id = %s', f), 'filing_not_draft', 'an accepted return cannot be deleted');
  delete from accounting.vat_filing where id = f2;
  perform pg_temp.eq((select count(*) from accounting.vat_filing where id = f2), 0::bigint, 'a draft return can be deleted');
  perform pg_temp.doc(be, 'customer_invoice', c_be, '2031-07-02', 10);
  perform pg_temp.eq(true, true, 'entries after the tax lock date still post');
end $$;

-- ===================================================================== United Kingdom, Q2 2031
do $$
declare gb bigint := (select id from vco where code = 'gb'); c bigint; s bigint; r jsonb; f bigint; x jsonb; body jsonb;
begin
  insert into core.party (name, country_id) values ('Leeds Retail', (select id from core.country where code = 'GB')) returning id into c;
  insert into core.party (name, country_id) values ('Bristol Supplies', (select id from core.country where code = 'GB')) returning id into s;
  perform pg_temp.doc(gb, 'customer_invoice', c, '2031-04-03', 1000.70);
  perform pg_temp.doc(gb, 'customer_credit_note', c, '2031-04-20', 100);
  perform pg_temp.doc(gb, 'vendor_bill', s, '2031-05-03', 500);
  perform pg_temp.doc(gb, 'vendor_bill', s, '2031-06-03', 300, 'vat_purchase_20_reverse_charge_services');
  r := accounting.vat_return(gb, '2031-04-01', '2031-06-30');
  perform pg_temp.eq(pg_temp.box(r, '1') || '/' || pg_temp.box(r, '2') || '/' || pg_temp.box(r, '3'), '240.14/0.00/240.14', 'GB box 1 (sales 200.14 - credit note 20 + reverse charge 60), box 3 = 1 + 2');
  perform pg_temp.eq(pg_temp.box(r, '4') || '/' || pg_temp.box(r, '5'), '160.00/80.14', 'GB box 4 and box 5 = 3 - 4');
  perform pg_temp.eq(pg_temp.box(r, '6') || '/' || pg_temp.box(r, '7'), '1200/800', 'GB boxes 6 and 7 in whole pounds rounded down (1200.70 -> 1200)');
  perform pg_temp.eq(r ->> 'net_due', '80.14', 'GB net due');
  f := accounting.vat_filing_prepare(gb, '2031-04-01', '2031-06-30');
  perform pg_temp.fails(format('select accounting.vat_return_file(%s)', f), 'period_key_required', 'HMRC body needs the period key');
  update accounting.vat_filing set period_key = '31A2' where id = f;
  x := accounting.vat_return_file(f);
  body := (x ->> 'content')::jsonb;
  perform pg_temp.eq(body ->> 'periodKey' || '/' || (body ->> 'vatDueSales') || '/' || (body ->> 'totalVatDue') || '/' || (body ->> 'netVatDue'), '31A2/240.14/240.14/80.14', 'HMRC body: period key and VAT boxes');
  perform pg_temp.eq((body ->> 'totalValueSalesExVAT') || '/' || (body ->> 'totalAcquisitionsExVAT') || '/' || (body ->> 'finalised'), '1200/0/true', 'HMRC body: values and finalised');
  perform pg_temp.eq((select count(*) from jsonb_object_keys(body)), 11::bigint, 'HMRC body has the 11 fields of the API');
  perform pg_temp.fails(format($q$select accounting.vat_return_file(%s, 'intervat_xml')$q$, f), 'format_not_available', 'Intervat XML is for Belgium only');
end $$;

-- ===================================================================== France and the Netherlands
do $$
declare fr bigint := (select id from vco where code = 'fr'); nl bigint := (select id from vco where code = 'nl'); c bigint; r jsonb; f bigint; body jsonb;
begin
  insert into core.party (name, country_id) values ('Client Lyon', (select id from core.country where code = 'FR')) returning id into c;
  perform pg_temp.doc(fr, 'customer_invoice', c, '2031-05-04', 1000);
  perform pg_temp.doc(fr, 'customer_credit_note', c, '2031-05-24', 100);
  r := accounting.vat_return(fr, '2031-05-01', '2031-05-31');
  perform pg_temp.eq(pg_temp.box(r, 'A1') || '/' || pg_temp.box(r, 'B5') || '/' || pg_temp.box(r, '08_base') || '/' || pg_temp.box(r, '08_tax'), '1000/100/1000/200',
                     'FR CA3: sales in A1 and 08, the credit note in B5, never negative');
  perform pg_temp.eq(pg_temp.box(r, '21') || '/' || pg_temp.box(r, '16') || '/' || pg_temp.box(r, '23'), '20/200/20', 'FR CA3: VAT of the credit note deducted on line 21; totals 16 and 23');
  perform pg_temp.eq(pg_temp.box(r, 'TD') || '/' || pg_temp.box(r, '28') || '/' || pg_temp.box(r, '32') || '/' || pg_temp.box(r, '25'), '180/180/180/0', 'FR CA3: TD, 28 and 32 computed, no credit on 25');

  insert into core.party (name, country_id) values ('Klant Utrecht', (select id from core.country where code = 'NL')) returning id into c;
  perform pg_temp.doc(nl, 'customer_invoice', c, '2031-05-04', 1000.60);
  perform pg_temp.doc(nl, 'vendor_bill', c, '2031-05-05', 100.10);
  r := accounting.vat_return(nl, '2031-04-01', '2031-06-30');
  perform pg_temp.eq(pg_temp.box(r, '1a_base') || '/' || pg_temp.box(r, '1a_tax') || '/' || pg_temp.box(r, '5b'), '1000/210/22', 'NL rubrieken in whole euros rounded in the declarant''s favour');
  perform pg_temp.eq(pg_temp.box(r, '5a') || '/' || pg_temp.box(r, '5c') || '/' || pg_temp.box(r, '5g'), '210/188/188', 'NL 5a, 5c = 5a - 5b and 5g');
  f := accounting.vat_filing_prepare(nl, '2031-04-01', '2031-06-30', false, '{"5d": 8}');
  perform pg_temp.eq((select (amounts ->> '5g') || '/' || net_due from accounting.vat_filing where id = f), '180/180.00', 'NL KOR reduction (manual 5d) lowers 5g');
  body := (accounting.vat_return_file(f) ->> 'content')::jsonb;
  perform pg_temp.eq((body ->> 'form') || '/' || (body -> 'period' ->> 'label') || '/' ||
                     (select e ->> 'amount' from jsonb_array_elements(body -> 'boxes') e where e ->> 'code' = '1a_tax'), 'aangifte omzetbelasting/2031-Q2/210', 'NL structured JSON with the official codes');
end $$;

-- ===================================================================== rights
do $$
declare u bigint; be bigint := (select id from vco where code = 'be');
begin
  insert into core.party (name, kind) values ('Vera Viewer', 'person') returning id into u;
  insert into core.app_user (login, party_id, kind, company_id) values ('vat_viewer', u, 'internal', be) returning id into u;
  insert into core.user_role select u, id from core.role where code = 'employee';
  insert into core.user_company (user_id, company_id) values (u, be) on conflict do nothing;
  perform set_config('app.user_id', u::text, true);
  perform pg_temp.fails(format($q$select accounting.vat_return(%s, '2031-04-01', '2031-06-30')$q$, be), '42501', 'VAT return needs accounting rights');
  perform pg_temp.fails(format($q$select accounting.vat_filing_prepare(%s, '2031-01-01', '2031-03-31')$q$, be), '42501', 'preparing a filing needs accounting write rights');
  perform set_config('app.user_id', '1', true);
  perform pg_temp.fails(format($q$select accounting.vat_return(%s, '2031-04-01', '2031-06-30')$q$, 999999), 'not_found', 'unknown company refused');
end $$;

-- ===================================================================== VIES verification records
do $$
declare p bigint; p2 bigint; p3 bigint; x jsonb;
begin
  insert into core.party (name, country_id, vat) values ('Verified SA', (select id from core.country where code = 'BE'), 'BE0477472701') returning id into p;
  x := core.party_vat_lookup(p);
  perform pg_temp.eq((x ->> 'country_code') || '/' || (x ->> 'number'), 'BE/0477472701', 'VIES lookup splits the VAT number');
  perform pg_temp.eq(core.party_vat_verify(p, true, 'VERIFIED SA', 'Rue de la Loi 16, 1000 Bruxelles', '2031-01-02 10:00+00'), 'BE0477472701', 'VIES outcome recorded');
  perform pg_temp.eq((select vat_valid::text || '/' || vat_registered_name || '/' || (vat_checked_at = '2031-01-02 10:00+00')::text from core.party where id = p),
                     'true/VERIFIED SA/true', 'party carries the VIES result');
  perform pg_temp.eq((select count(*) from core.event where topic = 'core.party.vat_verified' and entity_id = p), 1::bigint, 'vat_verified event emitted');
  perform pg_temp.fails(format('update core.party set vat_valid = false where id = %s', p), 'action_only', 'VIES columns are action-only');
  update core.party set vat = 'FR40303265045' where id = p;
  perform pg_temp.eq((select vat_valid is null and vat_checked_at is null and vat_registered_name is null from core.party where id = p), true, 'changing the VAT number clears the verification');
  insert into core.party (name) values ('No VAT Ltd') returning id into p2;
  perform pg_temp.fails(format('select core.party_vat_lookup(%s)', p2), 'vat_missing', 'VIES lookup needs a VAT number');
  insert into core.party (name, vat) values ('London Ltd', 'GB999999973') returning id into p3;
  perform pg_temp.fails(format('select core.party_vat_lookup(%s)', p3), 'vies_not_applicable', 'GB numbers are not in VIES');
  perform pg_temp.eq(core.party_vat_verify(p3, false), 'GB999999973', 'a negative outcome is recorded too');
end $$;

-- demo seed: guarded on data, prepares the last closed quarter
select pg_temp.eq(demo.seed_vat((select id from vco where code = 'gb'), '{}'), '{}'::jsonb, 'demo seed returns {} when the last quarter has no taxed entries');
