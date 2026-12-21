\set ON_ERROR_STOP 1
-- Recurring and auto-reversing entries, and intercompany: a month-end accrual made every month and reversed the next
-- day, a quarterly invoice, a schedule catching up a closed period; a group whose invoices to each other become bills in
-- the other company, and the check that both sides agree.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
\set be `cat packs/be.json`
create temp table rpack (body jsonb);
insert into rpack values (:'be');
create temp table rk (key text primary key, id bigint);

create or replace function pg_temp.bal(p_co bigint, p_code text, p_to date) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
    join accounting.account a on a.id = l.account_id where a.company_id = p_co and a.code = p_code and l.date <= p_to
$$;
-- a draft manual entry (a model): p_lines = [[account code, debit, credit], ...]
create or replace function pg_temp.model(p_co bigint, p_date date, p_lines jsonb, p_ref text) returns bigint language plpgsql as $$
declare v_id bigint; x jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date, ref)
  values (p_co, (select id from accounting.journal where company_id = p_co and code = 'MISC'), 'entry', p_date, p_ref) returning id into v_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    insert into accounting.journal_line (journal_entry_id, kind, account_id, debit, credit)
    values (v_id, 'entry', (select id from accounting.account where company_id = p_co and code = x ->> 0), (x ->> 1)::numeric, (x ->> 2)::numeric);
  end loop;
  return v_id;
end $$;

-- recurring and auto-reversing entries
do $$
declare co bigint; t bigint; r bigint; e bigint; cust bigint; inv bigint; n int;
begin
  co := core.company_open('Recurring Entries BV', 'BE');
  perform accounting.load_pack(co, (select body from rpack));
  perform set_config('app.company_ids', co::text, false);
  insert into rk values ('co', co);

  -- an accrual: fees of the month, invoiced the month after
  t := pg_temp.model(co, '2026-01-31', '[["613000", 500, 0], ["492000", 0, 500]]', 'Accrued fees');
  insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date, end_date, reverse)
  values (co, 'Accrued accountancy fees', t, 'monthly', '2026-01-31', '2026-04-30', true) returning id into r;
  perform pg_temp.eq((select next_date from accounting.recurring_entry where id = r), '2026-01-31'::date, 'a schedule starts on its start date');
  n := accounting.recurring_entry_generate(r, '2026-03-31');
  perform pg_temp.eq(n, 3, 'three months due: three copies');
  perform pg_temp.eq((select string_agg(e.date::text || ' ' || e.state, ', ' order by e.date) from accounting.journal_entry e where e.origin = 'Accrued accountancy fees'),
                     '2026-01-31 posted, 2026-02-28 posted, 2026-03-31 posted', 'copies fall on each month end, posted');
  perform pg_temp.eq((select string_agg(v.date::text, ', ' order by v.date) from accounting.journal_entry v
                       join accounting.journal_entry e on e.id = v.reversed_entry_id where e.origin = 'Accrued accountancy fees' and v.state = 'posted'),
                     '2026-02-01, 2026-03-01, 2026-04-01', 'each accrual is reversed on the next day');
  perform pg_temp.eq(pg_temp.bal(co, '492000', '2026-03-31'), -500.00, 'at a month end only that month''s accrual is open');
  perform pg_temp.eq(pg_temp.bal(co, '492000', '2026-04-01'), 0.00, 'and it is reversed the next day');
  perform pg_temp.eq(pg_temp.bal(co, '613000', '2026-03-31'), 500.00, 'the fees of the quarter are counted once, not three times');
  perform pg_temp.eq((select (next_date, occurrences) from accounting.recurring_entry where id = r), ('2026-04-30'::date, 3), 'the schedule moves on');
  perform pg_temp.eq(accounting.recurring_entry_generate(r, '2026-03-31'), 0, 'generating again makes nothing twice');
  perform pg_temp.eq(accounting.recurring_entry_generate(r, '2026-12-31'), 1, 'the last copy, up to the end date');
  perform pg_temp.eq((select next_date from accounting.recurring_entry where id = r), null::date, 'a finished schedule has no next date');
  perform pg_temp.eq((select state from accounting.journal_entry where id = t), 'draft', 'the model itself is never posted');

  e := (select id from accounting.journal_entry where origin = 'Accrued accountancy fees' and date = '2026-01-31');
  begin
    perform accounting.journal_entry_reset_to_draft(e);
    raise exception 'an accrual whose reversal is posted was reset';
  exception when others then
    perform pg_temp.eq(sqlerrm like '%the entry''s automatic reversal is posted', true, 'an accrual whose reversal is posted is not reset to draft');
  end;
  begin
    insert into accounting.journal_entry (company_id, journal_id, type, date, reverse_on)
    values (co, (select id from accounting.journal where company_id = co and code = 'MISC'), 'entry', '2026-05-31', '2026-05-31');
    raise exception 'a reversal on the same day was accepted';
  exception when check_violation then
    perform pg_temp.eq(true, true, 'a reversal must come after the entry''s date');
  end;

  -- an entry reversing itself, without a schedule
  e := pg_temp.model(co, '2026-06-30', '[["611000", 900, 0], ["492000", 0, 900]]', 'June rent accrual');
  update accounting.journal_entry set reverse_on = '2026-07-01' where id = e;
  perform accounting.journal_entry_post(e);
  perform pg_temp.eq((select date from accounting.journal_entry where reversed_entry_id = e and state = 'posted'), '2026-07-01'::date, 'reverse_on posts the reversal on that day');
  perform accounting.journal_entry_reverse((select id from accounting.journal_entry where reversed_entry_id = e), '2026-07-02', null, true);
  perform pg_temp.eq((select count(*) from accounting.journal_entry where reversed_entry_id = e and state = 'posted'), 1::bigint, 'only one automatic reversal');

  -- a quarterly customer invoice, taxes computed on each copy
  insert into core.party (name, is_customer, country_id) values ('Tenant SRL', true, (select country_id from core.company where id = co)) returning id into cust;
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref)
  values (co, (select id from accounting.journal where company_id = co and code = 'INV'), 'customer_invoice', cust, '2026-01-01', '2026-01-01', 'Office rent')
  returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (inv, 'product', 'Office rent', (select id from accounting.account where company_id = co and code = '700000'), 1, 1000,
          array[(select id from accounting.tax where company_id = co and code = 'vat_sale_21')]);
  insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date) values (co, 'Quarterly rent', inv, 'quarterly', '2026-01-01') returning id into r;
  perform pg_temp.eq(accounting.recurring_entry_generate(r, '2026-07-01'), 3, 'a quarterly schedule: January, April, July');
  perform pg_temp.eq((select string_agg(invoiced_on || ' ' || gross_total || ' ' || state, ', ' order by date) from accounting.journal_entry where origin = 'Quarterly rent'),
                     '2026-01-01 1210.00 posted, 2026-04-01 1210.00 posted, 2026-07-01 1210.00 posted', 'each invoice dated on its quarter, taxes computed, posted');
  perform pg_temp.eq((select ref from accounting.journal_entry where origin = 'Quarterly rent' and date = '2026-04-01'), 'Office rent 2026-04', 'the copy says which period it is');

  -- a period closed before the schedule ran: the copy is made on the first open day; a schedule to review leaves drafts
  update core.company set books_locked_until = '2026-08-31' where id = co;
  insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date, post)
  values (co, 'Software subscription', pg_temp.model(co, '2026-08-15', '[["613500", 50, 0], ["499000", 0, 50]]', 'Software'), 'monthly', '2026-08-15', false) returning id into r;
  perform pg_temp.eq(accounting.recurring_entry_generate(r, '2026-09-20'), 2, 'August and September due');
  perform pg_temp.eq((select string_agg(date || ' ' || state, ', ' order by id) from accounting.journal_entry where origin = 'Software subscription'),
                     '2026-09-01 draft, 2026-09-15 draft', 'the copy due in the closed August is made on the first open day; drafts to review');

  -- the daily job
  insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date)
  values (co, 'Bank fees', pg_temp.model(co, current_date, '[["657000", 5, 0], ["550000", 0, 5]]', 'Bank fees'), 'monthly', current_date - 1);
  perform pg_temp.eq(accounting.recurring_entry_run_due() >= 1, true, 'the daily job makes what is due');
  perform pg_temp.eq((select count(*) from accounting.journal_entry where origin = 'Bank fees' and state = 'posted'), 1::bigint, 'the bank fees of yesterday are booked');
end $$;

-- intercompany
do $$
declare p bigint; s bigint; o bigint; inv bigint; bill bigint; cn bigint; x record; v_fy bigint;
begin
  p := core.company_open('Intercompany Parent NV', 'BE');
  perform accounting.load_pack(p, (select body from rpack));
  s := core.company_open('Intercompany Subsidiary BV', 'BE', null, null, p);
  perform accounting.load_pack(s, (select body from rpack));
  o := core.company_open('Intercompany Outsider NV', 'BE');
  perform accounting.load_pack(o, (select body from rpack));
  perform set_config('app.company_ids', p || ',' || s || ',' || o, false);
  update core.company set settings = settings || '{"intercompany_bills": "post"}' where id = s;
  insert into rk values ('p', p), ('s', s);

  -- the parent invoices management fees to its subsidiary
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date)
  values (p, (select id from accounting.journal where company_id = p and code = 'INV'), 'customer_invoice', (select party_id from core.company where id = s), '2026-03-31', '2026-03-31')
  returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (inv, 'product', 'Management fees Q1', (select id from accounting.account where company_id = p and code = '700000'), 1, 3000,
          array[(select id from accounting.tax where company_id = p and code = 'vat_sale_21')]);
  perform accounting.journal_entry_post(inv);
  select * into x from accounting.journal_entry where intercompany_entry_id = inv;
  perform pg_temp.eq((x.company_id, x.type, x.state, x.party_id), (s, 'vendor_bill'::text, 'posted'::text, (select party_id from core.company where id = p)),
                     'the invoice becomes a posted vendor bill of the subsidiary, from the parent');
  perform pg_temp.eq((x.date, x.ref, x.net_total, x.gross_total), ('2026-03-31'::date, (select name from accounting.journal_entry where id = inv), 3000.00, 3630.00),
                     'dated like the invoice, its number as reference, the same amounts and VAT');
  perform pg_temp.eq((select t.code from accounting.journal_line l join accounting.tax t on t.id = l.tax_ids[1] where l.journal_entry_id = x.id and l.kind = 'product'),
                     'vat_purchase_21_goods', 'the VAT charged becomes the subsidiary''s purchase tax of the same rate');
  perform pg_temp.eq((select string_agg(currency || ' ' || balance || ' ' || counterpart_balance || ' ' || difference, '; ') from accounting.intercompany_check(p, '2026-12-31')),
                     'EUR 3630.00 -3630.00 0.00', 'intercompany check: the parent''s receivable and the subsidiary''s payable agree');

  -- posting it again makes no second bill; an invoice outside the group makes none
  perform accounting.journal_entry_reset_to_draft(inv);
  perform accounting.journal_entry_post(inv);
  perform pg_temp.eq((select count(*) from accounting.journal_entry where intercompany_entry_id = inv), 1::bigint, 'one bill per invoice, however often it is posted');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date)
  values (o, (select id from accounting.journal where company_id = o and code = 'INV'), 'customer_invoice', (select party_id from core.company where id = s), '2026-03-31', '2026-03-31')
  returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (bill, 'product', 'Consulting', (select id from accounting.account where company_id = o and code = '700000'), 1, 100, '{}');
  perform accounting.journal_entry_post(bill);
  perform pg_temp.eq((select count(*) from accounting.journal_entry where intercompany_entry_id = bill), 0::bigint, 'a company outside the group gets an ordinary invoice, no mirror');

  -- a credit note, and a subsidiary that reviews mirrored bills in draft
  cn := accounting.journal_entry_reverse(inv, '2026-04-15', 'fee reduction', false);
  update accounting.journal_line set unit_price = 500 where journal_entry_id = cn and kind = 'product';
  update core.company set settings = settings || '{"intercompany_bills": "draft"}' where id = s;
  perform accounting.journal_entry_post(cn);
  perform pg_temp.eq((select type || ' ' || state || ' ' || gross_total from accounting.journal_entry where intercompany_entry_id = cn), 'vendor_credit_note draft 605.00',
                     'a credit note becomes a vendor credit note, left in draft to review');
  select * into x from accounting.intercompany_check(p, '2026-12-31');
  perform pg_temp.eq((x.balance, x.counterpart_balance, x.difference, x.draft_mirrors), (3025.00, -3630.00, -605.00, 1),
                     'intercompany check: the draft credit note is a difference until it is posted');
  v_fy := accounting.fiscal_year_ensure(s, '2026-06-30');
  perform pg_temp.eq((accounting.fiscal_year_prepare_close(v_fy) ->> 'intercompany_differences')::int, 1, 'the closing checklist lists the intercompany difference');
  perform accounting.journal_entry_post((select id from accounting.journal_entry where intercompany_entry_id = cn));
  perform pg_temp.eq((select (difference, draft_mirrors) from accounting.intercompany_check(p, '2026-12-31')), (0.00, 0), 'once posted, both sides agree');
  perform pg_temp.eq((accounting.fiscal_year_prepare_close(v_fy) ->> 'intercompany_differences')::int, 0, 'and the closing checklist is clear');
end $$;

-- posting_schedule: drafts posted on their date one by one, and monthly / quarterly / yearly entries that repeat
do $$
declare co bigint := (select id from rk where key = 'co'); ok_e bigint; bad bigint; m bigint; q bigint; r accounting.recurring_entry; n int;
begin
  perform set_config('app.company_ids', co::text, true);
  ok_e := pg_temp.model(co, current_date - 2, '[["612000", 80, 0], ["550000", 0, 80]]', 'Electricity');
  bad := pg_temp.model(co, current_date - 2, '[["612000", 80, 0], ["550000", 0, 70]]', 'Unbalanced');
  m := pg_temp.model(co, current_date - 1, '[["611000", 1200, 0], ["550000", 0, 1200]]', 'Warehouse rent');
  update accounting.journal_entry set posting_schedule = 'at_date' where id in (ok_e, bad);
  update accounting.journal_entry set posting_schedule = 'monthly' where id = m;
  n := accounting.posting_schedule_run();
  perform pg_temp.eq(n, 2, 'the job posts the drafts whose date has come');
  perform pg_temp.eq((select string_agg(ref || ' ' || state, ', ' order by id) from accounting.journal_entry where id in (ok_e, bad, m)),
                     'Electricity posted, Unbalanced draft, Warehouse rent posted', 'a draft that cannot be posted stays in draft and holds up nothing');
  perform pg_temp.eq((select payload ->> 'error' like '%debits and credits differ%' from core.event where topic = 'accounting.journal_entry.posting_failed' and entity_id = bad),
                     true, 'and says why (accounting.journal_entry.posting_failed)');
  select * into r from accounting.recurring_entry where template_entry_id = m;
  perform pg_temp.eq((r.name, r.frequency, r.start_date, r.occurrences, r.next_date), ('Warehouse rent'::text, 'monthly'::text, current_date - 1, 1, (current_date - 1 + interval '1 month')::date),
                     'a monthly entry, once posted, is the first copy of its recurring schedule');
  perform pg_temp.eq(accounting.recurring_entry_generate(r.id, (current_date - 1 + interval '1 month')::date), 1, 'and repeats a month later');
  perform pg_temp.eq((select count(*) from accounting.recurring_entry where template_entry_id = m), 1::bigint, 'one schedule per entry');

  q := pg_temp.model(co, '2026-10-31', '[["616000", 300, 0], ["550000", 0, 300]]', 'Insurance');
  update accounting.journal_entry set posting_schedule = 'quarterly' where id = q;
  perform accounting.journal_entry_post(q);
  perform pg_temp.eq((select next_date from accounting.recurring_entry where template_entry_id = q), '2027-01-31'::date, 'posted by hand, a quarterly entry repeats too');
end $$;
