\set ON_ERROR_STOP 1
-- Statutory balance sheet and profit and loss (BE and GB packs), fiscal years, year-end closing and reopening.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create temp table stpack (code text primary key, body jsonb);
\set be `cat packs/be.json`
\set gb `cat packs/gb.json`
insert into stpack values ('be', :'be'), ('gb', :'gb');
create temp table stco (code text primary key, id bigint);

-- a posted manual entry: p_lines = [[account code, debit, credit], ...]
create or replace function pg_temp.je(p_company bigint, p_date date, p_lines jsonb, p_post boolean default true) returns bigint language plpgsql as $$
declare v_id bigint; x jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date)
  values (p_company, (select id from accounting.journal where company_id = p_company and code = 'MISC'), 'entry', p_date) returning id into v_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    insert into accounting.journal_line (journal_entry_id, kind, account_id, debit, credit)
    values (v_id, 'entry', (select id from accounting.account where company_id = p_company and code = x ->> 0), (x ->> 1)::numeric, (x ->> 2)::numeric);
  end loop;
  if p_post then perform accounting.journal_entry_post(v_id); end if;
  return v_id;
end $$;
create or replace function pg_temp.amt(p_company bigint, p_report text, p_from date, p_to date, p_code text) returns numeric language sql as
$$ select amount from accounting.statement(p_company, p_report, p_from, p_to) where code = p_code $$;

do $$
declare v_be bigint; v_gb bigint;
begin
  v_be := core.company_open('Statements Belgium SRL', 'BE', null, null);
  perform accounting.load_pack(v_be, (select body from stpack where code = 'be'));
  v_gb := core.company_open('Statements UK Ltd', 'GB', null, null);
  perform accounting.load_pack(v_gb, (select body from stpack where code = 'gb'));
  insert into stco values ('be', v_be), ('gb', v_gb);
  perform pg_temp.eq((select count(*) from accounting.report_line where report in ('balance_sheet_be', 'profit_loss_be')), 53::bigint, 'BE pack loads its 53 statutory statement lines');
  perform pg_temp.eq((select r.name || ' / ' || t.value from accounting.report_line r join core.translation t on t.entity = 'accounting.report_line' and t.entity_id = r.id and t.lang = 'nl'
                       where r.report = 'balance_sheet_be' and r.code = '10/15'), 'Equity / EIGEN VERMOGEN', 'statement line names are translated like accounts');
  perform pg_temp.eq(accounting.report_layout(v_be, 'balance_sheet') || ' ' || accounting.report_layout(1, 'balance_sheet'), 'balance_sheet_be balance_sheet',
                     'a company uses its pack layout, else the generic one');
  perform pg_temp.eq((select a.code from core.company c join accounting.account a on a.id = (c.settings ->> 'result_account_id')::bigint where c.id = v_be), '140000',
                     'pack default result account (BE: 140 profit carried forward)');
end $$;

-- Belgian company: 2025 and 2026 activity
do $$
declare be bigint := (select id from stco where code = 'be'); x record;
begin
  perform set_config('app.company_ids', be::text, true);
  perform pg_temp.je(be, '2025-01-10', '[["550001", 10000, 0], ["100000", 0, 10000]]');            -- capital paid in
  perform pg_temp.je(be, '2025-03-01', '[["400000", 1210, 0], ["700000", 0, 1000], ["451000", 0, 210]]'); -- sale with VAT
  perform pg_temp.je(be, '2025-06-30', '[["611000", 300, 0], ["550001", 0, 300]]');                -- rent
  perform pg_temp.je(be, '2025-09-30', '[["650000", 40, 0], ["550001", 0, 40]]');                  -- bank interest
  perform pg_temp.je(be, '2026-02-01', '[["400000", 500, 0], ["700000", 0, 500]]');                -- 2026 sale

  select * into x from accounting.statement(be, 'balance_sheet', null, '2025-12-31') where code = 'check';
  perform pg_temp.eq(x.amount, 0.00, 'BE balance sheet balances (assets = equity + liabilities)');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '20/58'), 10870.00, 'BE total assets 20/58');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '10/49'), 10870.00, 'BE total liabilities 10/49 equal total assets');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '54/58') || ' ' || pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '40/41')
                     || ' ' || pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '42/48'), '9660.00 1210.00 210.00', 'BE cash, receivables and VAT payable on their statutory lines');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '14'), 660.00, 'unclosed result of the year shown in equity (line 14)');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '10/15'), 10660.00, 'equity total rolls up capital and result');
  perform pg_temp.eq((select string_agg(code || ':' || level || ':' || kind, ' ' order by sequence) from accounting.statement(be, 'balance_sheet', null, '2025-12-31') where code in ('20/58','29/58','40/41','check')),
                     '29/58:1:total 40/41:2:line 20/58:0:total check:0:check', 'levels, kinds and display order (totals after their lines, check last)');
  perform pg_temp.eq(pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '70') || ' ' || pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '60/61')
                     || ' ' || pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '9900') || ' ' || pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '65/66B'),
                     '1000.00 300.00 700.00 40.00', 'BE P&L: turnover, purchases, gross margin 9900 and financial charges');
  perform pg_temp.eq(pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '9905') || ' ' || pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', 'check'),
                     '660.00 0.00', 'BE P&L totals roll up to 9905 and every account is on a line');
  select * into x from accounting.statement(be, 'profit_loss', '2026-01-01', '2026-12-31', '2025-01-01', '2025-12-31') where code = '70';
  perform pg_temp.eq(x.amount || ' / ' || x.comparative_amount, '500.00 / 1000.00', 'comparative period beside the current one');
  select * into x from accounting.statement(be, 'balance_sheet', null, '2026-12-31', null, '2025-12-31') where code = '14';
  perform pg_temp.eq(x.amount || ' / ' || x.comparative_amount, '1160.00 / 660.00', 'balance sheet comparative is cumulative to the comparison date');
  perform set_config('app.lang', 'fr_BE', true);
  perform pg_temp.eq((select name from accounting.statement(be, 'balance_sheet', null, '2025-12-31') where code = '20/58'), 'TOTAL DE L''ACTIF', 'line names in the user''s language');
  perform set_config('app.lang', '', true);
  begin
    perform accounting.statement(be, 'cash_flow', null, '2025-12-31');
    raise exception 'unknown report accepted';
  exception when check_violation then raise notice 'ok  unknown statement refused (the parameter only takes balance_sheet or profit_loss)'; end;
end $$;

-- fiscal years and closing
do $$
declare be bigint := (select id from stco where code = 'be'); y25 bigint; y26 bigint; v_draft bigint; res jsonb; fy accounting.fiscal_year; v_rev bigint;
begin
  perform set_config('app.company_ids', be::text, true);
  y25 := accounting.fiscal_year_ensure(be, '2025-06-15');
  y26 := accounting.fiscal_year_ensure(be, '2026-03-01');
  select * into fy from accounting.fiscal_year where id = y25;
  perform pg_temp.eq(fy.name || ' ' || fy.starts_on || ' ' || fy.ends_on || ' ' || fy.state, '2025 2025-01-01 2025-12-31 open', 'fiscal year created from the company''s year end');
  perform pg_temp.eq(accounting.fiscal_year_ensure(be, '2025-12-31'), y25, 'fiscal_year_ensure returns the existing year');
  begin
    perform accounting.fiscal_year_close(y26);
    raise exception 'closing out of order accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  a year cannot be closed while an earlier one is open'; end;
  v_draft := pg_temp.je(be, '2025-12-20', '[["611000", 10, 0], ["550001", 0, 10]]', false);
  begin
    perform accounting.fiscal_year_close(y25);
    raise exception 'closing with drafts accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  closing refused while draft entries are dated in the year'; end;
  perform accounting.journal_entry_cancel(v_draft);
  perform accounting.fiscal_year_prepare_close(y25);
  perform pg_temp.eq((select state from accounting.fiscal_year where id = y25), 'closing', 'prepare_close marks the year as closing');

  res := accounting.fiscal_year_close(y25);
  perform pg_temp.eq((res ->> 'result')::numeric, 660.00, 'closing returns the result of the year');
  perform pg_temp.eq((select coalesce(sum(l.debit - l.credit), 0) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
                       join accounting.account a on a.id = l.account_id where l.company_id = be and l.date <= '2025-12-31' and accounting.is_result_type(a.type)), 0::numeric,
                     'closing entry zeroes every income and expense account');
  perform pg_temp.eq((select sum(l.credit - l.debit) from accounting.journal_line l join accounting.account a on a.id = l.account_id
                       where l.journal_entry_id = (res ->> 'closing_entry_id')::bigint and a.code = '140000'), 660.00, 'result lands on 140 (profit carried forward)');
  select * into fy from accounting.fiscal_year where id = y25;
  perform pg_temp.eq(fy.state || ' ' || (fy.closing_entry_id is not null) || ' ' || (select books_locked_until from core.company where id = be), 'closed true 2025-12-31', 'year closed and books locked to its end');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.fiscal_year.closed' and entity_id = y25), 1::bigint, 'accounting.fiscal_year.closed emitted');
  perform pg_temp.eq(pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '9905'), 660.00, 'P&L of a closed year leaves out the closing entry');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', '14') || ' ' || pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', 'check'), '660.00 0.00',
                     'after closing the result sits on 14 and the balance sheet still balances');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2026-12-31', '14') || ' ' || pg_temp.amt(be, 'profit_loss', '2026-01-01', '2026-12-31', '9905'), '1160.00 500.00',
                     'next year: closed result plus the new year''s unallocated result');
  begin
    perform pg_temp.je(be, '2025-11-30', '[["611000", 5, 0], ["550001", 0, 5]]');
    raise exception 'posting in a closed year accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  posting in a closed year refused (period locked)'; end;
  begin
    update core.company set books_locked_until = '2025-06-30' where id = be;
    raise exception 'lock moved back into a closed year';
  exception when sqlstate 'ERP01' then raise notice 'ok  lock date cannot move back into a closed year'; end;

  -- reopen, correct, close again
  res := accounting.fiscal_year_reopen(y25, 'late supplier invoice');
  v_rev := (res ->> 'reversal_entry_id')::bigint;
  perform pg_temp.eq((select state from accounting.fiscal_year where id = y25) || ' ' || coalesce((select books_locked_until::text from core.company where id = be), 'none') || ' ' || (v_rev is not null),
                     'open none true', 'reopen reverses the closing and restores the lock date');
  perform pg_temp.eq(pg_temp.amt(be, 'profit_loss', '2025-01-01', '2025-12-31', '9905') || ' ' || pg_temp.amt(be, 'balance_sheet', null, '2025-12-31', 'check'), '660.00 0.00',
                     'after reopening the closing and its reversal net out');
  perform pg_temp.je(be, '2025-11-30', '[["611000", 60, 0], ["550001", 0, 60]]');
  res := accounting.fiscal_year_close(y25);
  perform pg_temp.eq((res ->> 'result')::numeric, 600.00, 'closing again picks up the correction');
  perform accounting.fiscal_year_close(y26);
  perform pg_temp.eq((select string_agg(name || ':' || state, ' ' order by starts_on) from accounting.fiscal_year where company_id = be), '2025:closed 2026:closed', 'both years closed in order');
  perform pg_temp.eq(pg_temp.amt(be, 'balance_sheet', null, '2026-12-31', '14') || ' ' || pg_temp.amt(be, 'balance_sheet', null, '2026-12-31', 'check'), '1100.00 0.00',
                     'two closings accumulate on 140 and the balance sheet balances');
  begin
    perform accounting.fiscal_year_reopen(y25);
    raise exception 'reopen with a later closed year accepted';
  exception when sqlstate 'ERP01' then raise notice 'ok  reopen refused while a later year is closed'; end;
end $$;

-- UK company: Companies Act format 1
do $$
declare gb bigint := (select id from stco where code = 'gb');
begin
  perform set_config('app.company_ids', gb::text, true);
  perform pg_temp.je(gb, '2026-01-05', '[["120001", 1000, 0], ["300000", 0, 1000]]');
  perform pg_temp.je(gb, '2026-02-10', '[["110000", 2400, 0], ["400000", 0, 2000], ["220000", 0, 400]]');
  perform pg_temp.je(gb, '2026-03-10', '[["500000", 500, 0], ["210000", 0, 500]]');
  perform pg_temp.je(gb, '2026-04-01', '[["610000", 200, 0], ["120001", 0, 200]]');
  perform pg_temp.je(gb, '2026-12-31', '[["800000", 100, 0], ["223000", 0, 100]]');
  perform pg_temp.je(gb, '2026-06-30', '[["230000", 0, 3000], ["120001", 3000, 0]]');
  perform pg_temp.eq(pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'check'), 0.00, 'GB balance sheet balances');
  perform pg_temp.eq(pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'net_assets') || ' ' || pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'K'), '2200.00 2200.00',
                     'GB net assets equal capital and reserves');
  perform pg_temp.eq(pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'F') || ' ' || pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'G')
                     || ' ' || pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'H'), '5200.00 5200.00 3000.00', 'GB net current assets, total assets less current liabilities, long-term creditors');
  perform pg_temp.eq(pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'K.V'), 1200.00, 'GB profit and loss account reserve holds the unclosed result');
  perform pg_temp.eq(pg_temp.amt(gb, 'profit_loss', '2026-01-01', '2026-12-31', '3') || ' ' || pg_temp.amt(gb, 'profit_loss', '2026-01-01', '2026-12-31', '14')
                     || ' ' || pg_temp.amt(gb, 'profit_loss', '2026-01-01', '2026-12-31', '16'), '1500.00 1200.00 1200.00', 'GB format 1: gross profit, after tax, for the year');
  -- an account the layout does not know shows up in the check
  insert into accounting.account (company_id, code, name, type) values (gb, '990000', 'Unclassified', 'memorandum');
  perform pg_temp.je(gb, '2026-12-31', '[["990000", 50, 0], ["120001", 0, 50]]');
  perform pg_temp.eq(pg_temp.amt(gb, 'balance_sheet', null, '2026-12-31', 'check'), -50.00, 'balance check reveals balances on accounts outside the layout');
end $$;

-- generic layout for a company without a pack layout
select pg_temp.eq((select amount from accounting.statement(1, 'balance_sheet', null, '2100-12-31') where code = 'check'), 0.00, 'generic layout: the test company''s balance sheet balances');
select pg_temp.eq((select count(*) from accounting.statement(1, 'profit_loss', '2000-01-01', '2100-12-31') where code = 'profit'), 1::bigint, 'generic profit and loss layout');
select pg_temp.eq((select count(*) from accounting.financial_report('balance_sheet_be', (select id from stco where code = 'be'), '2026-01-01', '2026-12-31')), 26::bigint,
                  'accounting.financial_report still evaluates report lines');
-- demo seed (in the company it seeds: fiscal years are only created in the request's companies)
select set_config('app.company_ids', (select id from stco where code = 'gb')::text, false) \g /dev/null
select pg_temp.eq((demo.seed_closing((select id from stco where code = 'gb'), '{}') ->> 'fiscal_years')::int, 2, 'demo.seed_closing creates the current and previous fiscal years');
select set_config('app.company_ids', '1', false) \g /dev/null
do $$ declare v_code text; begin
  begin perform accounting.fiscal_year_ensure((select id from stco where code = 'gb'), '2030-06-30');
  exception when others then get stacked diagnostics v_code = pg_exception_detail; end;
  perform pg_temp.eq(v_code, 'not_found', 'no fiscal year is created in a company outside the request''s');
end $$;

-- a book's closing is recorded by accounting.book_close_year only: a row made directly would hide an entry from profit and loss
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text;
begin
  begin execute p_sql; exception when sqlstate 'ERP01' then get stacked diagnostics v_detail = pg_exception_detail;
    if v_detail = p_code then raise notice 'ok  %', msg; return; end if;
    raise exception 'ASSERT % : failed with %, expected %', msg, v_detail, p_code;
  end;
  raise exception 'ASSERT % : did not fail (expected %)', msg, p_code;
end $$;
do $$
declare gb bigint := (select id from stco where code = 'gb'); bk bigint; fy bigint; e bigint;
begin
  perform set_config('app.company_ids', gb::text, true);
  insert into accounting.book (company_id, code, name) values (gb, 'MGMT', 'Management adjustments') returning id into bk;
  fy := accounting.fiscal_year_ensure(gb, current_date);   -- the open year: demo.seed_closing above closed and locked the one before
  e := pg_temp.je(gb, current_date, '[["800000", 10, 0], ["223000", 0, 10]]');
  perform pg_temp.fails(format('insert into accounting.book_closing (book_id, fiscal_year_id, journal_entry_id) values (%s, %s, %s)', bk, fy, e),
                        'written_by_actions', 'a book closing cannot be recorded directly');
  perform pg_temp.eq(accounting.is_closing_entry(e), false, 'so the entry still counts in profit and loss');
end $$;
