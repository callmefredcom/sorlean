-- =====================================================================
-- SORlean · 20_statements_close — financial statements and year-end
-- closing.
--   * accounting.statement: balance sheet or profit and loss in the
--     statutory layout of the company's localisation pack (report lines
--     balance_sheet_<pack> / profit_loss_<pack>, loaded by
--     accounting.load_pack), else in the generic layout below; totals,
--     comparatives and a balance check
--   * accounting.fiscal_year: the company's financial years, created from
--     its fiscal_year_end_month / fiscal_year_end_day
--   * fiscal_year_prepare_close / fiscal_year_close / fiscal_year_reopen
--   * demo.seed_closing
-- =====================================================================

-- ---------------------------------------------------------------------
-- Layouts. A report line with account code prefixes, account types or
-- account tags is a detail line: it sums the posted balances of the
-- accounts assigned to it. A line with none of them is a total of its
-- children (parent_code). Each account belongs to one line per report:
-- the line with the longest matching code prefix, else an account tag,
-- else the account type; ties go to the line shown first (sequence).
-- Amounts are added up as debit - credit and shown multiplied by the
-- line's sign, so a total of income and expense lines is right whatever
-- the signs its children are shown with.
-- ---------------------------------------------------------------------

-- Generic layouts (no country), used when the company's pack ships none: grouped by account type.
insert into accounting.report_line (report, code, name, parent_code, sequence, account_types, sign) values
  ('balance_sheet', 'non_current_assets', 'Non-current assets', 'assets', 10, '{fixed_asset,non_current_asset}', 1),
  ('balance_sheet', 'current_assets', 'Current assets', 'assets', 20, '{receivable,current_asset,prepaid_expense}', 1),
  ('balance_sheet', 'cash', 'Cash and cash equivalents', 'assets', 30, '{liquidity}', 1),
  ('balance_sheet', 'assets', 'Total assets', null, 40, '{}', 1),
  ('balance_sheet', 'capital_reserves', 'Capital and reserves', 'equity', 50, '{equity}', -1),
  ('balance_sheet', 'result', 'Result for the year (unallocated)', 'equity', 60, '{current_year_result}', -1),
  ('balance_sheet', 'equity', 'Equity', 'liabilities_equity', 70, '{}', -1),
  ('balance_sheet', 'non_current_liabilities', 'Non-current liabilities', 'liabilities_equity', 80, '{non_current_liability}', -1),
  ('balance_sheet', 'current_liabilities', 'Current liabilities', 'liabilities_equity', 90, '{payable,current_liability,credit_card}', -1),
  ('balance_sheet', 'liabilities_equity', 'Total equity and liabilities', null, 100, '{}', -1),
  ('profit_loss', 'revenue', 'Revenue', 'gross_profit', 10, '{income}', -1),
  ('profit_loss', 'cost_of_sales', 'Cost of sales', 'gross_profit', 20, '{cost_of_sales}', 1),
  ('profit_loss', 'gross_profit', 'Gross profit', 'operating_result', 30, '{}', -1),
  ('profit_loss', 'operating_expenses', 'Operating expenses', 'operating_result', 40, '{expense}', 1),
  ('profit_loss', 'depreciation', 'Depreciation and amortisation', 'operating_result', 50, '{depreciation}', 1),
  ('profit_loss', 'operating_result', 'Operating result', 'profit', 60, '{}', -1),
  ('profit_loss', 'other_income', 'Other income', 'profit', 70, '{other_income}', -1),
  ('profit_loss', 'other_expenses', 'Other expenses', 'profit', 80, '{other_expense}', 1),
  ('profit_loss', 'profit', 'Profit or loss for the period', null, 90, '{}', -1)
on conflict (report, code) do nothing;

create function accounting.is_result_type(p_type text) returns boolean language sql immutable as
$$ select p_type in ('income','other_income','expense','other_expense','depreciation','cost_of_sales') $$;
comment on function accounting.is_result_type(text) is 'True for the account types of the profit and loss account (income and expenses), whose balances the year-end closing transfers to equity.';

create function accounting.report_layout(p_company_id bigint, p_report text) returns text language sql stable as $$
  select coalesce((select r.report from accounting.report_line r join core.company c on c.id = p_company_id
                    where r.report = p_report || '_' || (c.settings ->> 'localisation_pack') limit 1), p_report)
$$;
comment on function accounting.report_layout(bigint, text) is 'Report key of the layout a company uses for a statement: <report>_<pack> when its localisation pack ships one (e.g. balance_sheet_be), else the generic <report>.';

create function accounting.report_account_map(p_company_id bigint, p_report text)
returns table (account_id bigint, line_code text) language sql stable as $$
  select distinct on (a.id) a.id, r.code
    from accounting.account a
    join accounting.report_line r on r.report = p_report
    cross join lateral (select greatest(
             case when a.tags && r.account_tags then 1000 else 0 end,
             coalesce((select 100 + max(length(x)) from unnest(r.account_code_prefixes) x where left(a.code, length(x)) = x), 0),
             case when a.type = any(r.account_types) then 1 else 0 end) as score) s
   where a.company_id = p_company_id and s.score > 0
   order by a.id, s.score desc, r.sequence, r.code
$$;
comment on function accounting.report_account_map(bigint, text) is 'The detail line of a report each account of a company belongs to: account tag first, then the longest matching code prefix, then the account type; ties go to the line shown first.';

-- ---------------------------------------------------------------------
-- Fiscal years
-- ---------------------------------------------------------------------
create table accounting.fiscal_year (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  starts_on  date not null,
  ends_on    date not null,
  state      text not null default 'open' check (state in ('open','closing','closed')),
  closing_entry_id bigint references accounting.journal_entry,
  result_account_id bigint references accounting.account,
  result     numeric,
  locked_until_before date,
  closed_at  timestamptz,
  closed_by  bigint references core.app_user,
  check (ends_on > starts_on),
  constraint fiscal_year_no_overlap exclude using gist (company_id with =, daterange(starts_on, ends_on, '[]') with &&)
);
comment on table accounting.fiscal_year is 'Financial year of a company: the period its annual accounts cover. Created from the company''s fiscal year end (accounting.fiscal_year_ensure) or directly for an irregular first or last year; closed with accounting.fiscal_year_close. | flags: audited';
comment on column accounting.fiscal_year.name is 'Label, e.g. 2026 or 2025/2026 when the year straddles two calendar years.';
comment on column accounting.fiscal_year.state is '[action-only] open -> closing (accounting.fiscal_year_prepare_close, year-end adjustments in progress) -> closed (accounting.fiscal_year_close); back to open with accounting.fiscal_year_reopen.';
comment on column accounting.fiscal_year.closing_entry_id is '[action-only] Journal entry that transferred the income and expense balances of the year to equity. The profit-and-loss statement leaves it out.';
comment on column accounting.fiscal_year.result_account_id is '[action-only] Equity account that received the year''s result at closing.';
comment on column accounting.fiscal_year.result is '[action-only] Profit (positive) or loss (negative) of the year, in company currency, transferred at closing.';
comment on column accounting.fiscal_year.locked_until_before is '[action-only] The company''s books_locked_until before the closing, restored by accounting.fiscal_year_reopen.';
comment on column accounting.fiscal_year.closed_at is '[action-only] When the year was closed (server set).';
comment on column accounting.fiscal_year.closed_by is '[action-only] Who closed the year (server set).';
comment on column accounting.fiscal_year.company_id is 'Company whose financial year it is (default: the request''s company).';
comment on column accounting.fiscal_year.starts_on is 'First day of the year. Frozen with ends_on once the year is closing or closed; the years of a company never overlap.';
comment on column accounting.fiscal_year.ends_on is 'Last day of the year (after starts_on): the closing entry is dated here and the books are locked up to it when the year is closed.';
create unique index fiscal_year_company_name on accounting.fiscal_year (company_id, name);
insert into core.search_field (entity, field, weight, position) values ('accounting.fiscal_year', 'name', 'A', 1);

create function accounting.fiscal_year_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    if old.state <> 'open' then perform core.fail('fiscal_year_closed', format('fiscal year %s is %s and cannot be deleted', old.name, old.state), 'Reopen it first.'); end if;
    return old;
  end if;
  if old.state <> 'open' and (new.starts_on, new.ends_on, new.company_id) is distinct from (old.starts_on, old.ends_on, old.company_id) then
    perform core.fail('fiscal_year_closed', format('the dates of fiscal year %s are frozen while it is %s', old.name, old.state), 'Reopen it first.');
  end if;
  return new;
end $$;
create trigger fiscal_year_guard before update or delete on accounting.fiscal_year
  for each row execute function accounting.fiscal_year_guard();

-- the lock date cannot be moved back into a closed year: reopening the year is the way back in
create function accounting.company_lock_guard() returns trigger language plpgsql as $$
declare v_end date;
begin
  if core.in_action() then return new; end if;
  select max(ends_on) into v_end from accounting.fiscal_year where company_id = new.id and state = 'closed';
  if v_end is not null and coalesce(new.books_locked_until, '-infinity') < v_end then
    perform core.fail('fiscal_year_closed', format('the books are closed until %s (fiscal year end)', v_end),
                      'Reopen the fiscal year with accounting.fiscal_year_reopen to post in it again.', 'books_locked_until');
  end if;
  return new;
end $$;
create trigger company_lock_guard before update of books_locked_until on core.company
  for each row execute function accounting.company_lock_guard();

-- last day of the fiscal year ending in calendar year p_year (a 31st becomes the month's last day)
create function accounting.fiscal_year_end_in(p_company_id bigint, p_year int) returns date language sql stable as $$
  select make_date(p_year, c.fiscal_year_end_month,
                   least(c.fiscal_year_end_day, extract(day from (make_date(p_year, c.fiscal_year_end_month, 1) + interval '1 month - 1 day'))::int))
    from core.company c where c.id = p_company_id
$$;

create function accounting.fiscal_year_ensure(p_company_id bigint default core.company_id(), p_date date default current_date)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_id bigint; v_end date; v_start date; v_name text;
begin
  perform core.require('accounting', 'write');
  if not exists (select 1 from core.company where id = p_company_id)
     or not (core.is_maintenance() or core.is_trusted() or p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('company %s not found or not accessible', p_company_id),
                      'Pass one of the companies of your request (header X-Company-Ids).', 'company_id');
  end if;
  select id into v_id from accounting.fiscal_year where company_id = p_company_id and p_date between starts_on and ends_on;
  if v_id is not null then return v_id; end if;
  v_end := accounting.fiscal_year_end_in(p_company_id, extract(year from p_date)::int);
  if v_end < p_date then v_end := accounting.fiscal_year_end_in(p_company_id, extract(year from p_date)::int + 1); end if;
  v_start := accounting.fiscal_year_end_in(p_company_id, extract(year from v_end)::int - 1) + 1;
  -- fit between the neighbouring years (an irregular year entered by hand stays as it is)
  select greatest(v_start, max(ends_on) + 1) into v_start from accounting.fiscal_year where company_id = p_company_id and ends_on < p_date;
  select least(v_end, min(starts_on) - 1) into v_end from accounting.fiscal_year where company_id = p_company_id and starts_on > p_date;
  v_start := coalesce(v_start, accounting.fiscal_year_end_in(p_company_id, extract(year from v_end)::int - 1) + 1);
  v_name := case when extract(year from v_start) = extract(year from v_end) then extract(year from v_end)::text
                 else extract(year from v_start)::text || '/' || extract(year from v_end)::text end;
  if exists (select 1 from accounting.fiscal_year where company_id = p_company_id and name = v_name) then
    v_name := to_char(v_start, 'YYYY-MM-DD') || '/' || to_char(v_end, 'YYYY-MM-DD');
  end if;
  insert into accounting.fiscal_year (company_id, name, starts_on, ends_on) values (p_company_id, v_name, v_start, v_end) returning id into v_id;
  return v_id;
end $$;
comment on function accounting.fiscal_year_ensure(bigint, date) is '@action Return the fiscal year containing a date, creating it from the company''s fiscal year end (fiscal_year_end_month / fiscal_year_end_day) when it does not exist yet; it is fitted between existing years. Returns the fiscal year id.';

-- the company's profit (positive) or loss over a period, from posted entries, leaving out year-end closing entries
create table accounting.book_closing (
  like core._base including all,
  book_id    bigint not null references accounting.book on delete cascade,
  fiscal_year_id bigint not null references accounting.fiscal_year on delete cascade,
  journal_entry_id bigint not null references accounting.journal_entry,
  unique (book_id, fiscal_year_id)
);
comment on table accounting.book_closing is 'The closing of a fiscal year in an adjustment book (accounting.book_close_year): the entry moving the book''s results of the year to equity.';
comment on column accounting.book_closing.book_id is 'Adjustment book whose year is closed.';
comment on column accounting.book_closing.fiscal_year_id is 'Fiscal year closed in the book.';
comment on column accounting.book_closing.journal_entry_id is 'Posted entry, dated the year end in the book''s journal, moving the book''s income and expense balances of the year to the result account.';
create trigger book_closing_written_by_actions before insert or update or delete on accounting.book_closing for each row
  execute function accounting.written_by_actions('A book''s year is closed with accounting.book_close_year.');

create function accounting.is_closing_entry(p_journal_entry_id bigint) returns boolean language sql stable as $$
  select exists (select 1 from accounting.fiscal_year f where f.closing_entry_id = p_journal_entry_id)
      or exists (select 1 from accounting.book_closing b where b.journal_entry_id = p_journal_entry_id)
$$;
comment on function accounting.is_closing_entry(bigint) is 'Whether an entry closes a fiscal year (the statutory closing or a book''s): such entries are left out of profit and loss figures.';

create function accounting.period_result(p_company_id bigint, p_from date, p_to date) returns numeric language sql stable as $$
  select coalesce(-sum(l.debit - l.credit), 0)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
    join accounting.account a on a.id = l.account_id and accounting.is_result_type(a.type)
   where l.company_id = p_company_id and l.date between p_from and p_to
     and not accounting.is_closing_entry(m.id)
$$;

create function accounting.fiscal_year_prepare_close(p_fiscal_year_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare fy accounting.fiscal_year; v_drafts int; v_open_lines int;
begin
  perform core.require_row('accounting.fiscal_year', p_fiscal_year_id, 'write');
  select * into fy from accounting.fiscal_year where id = p_fiscal_year_id for update;
  if fy.state = 'closed' then perform core.fail('fiscal_year_closed', format('fiscal year %s is already closed', fy.name), 'Reopen it first.'); end if;
  update accounting.fiscal_year set state = 'closing' where id = fy.id;
  select count(*) into v_drafts from accounting.journal_entry where company_id = fy.company_id and state = 'draft' and date between fy.starts_on and fy.ends_on;
  select count(*) into v_open_lines from accounting.bank_statement_line where company_id = fy.company_id and not is_reconciled and date between fy.starts_on and fy.ends_on;
  return jsonb_build_object('fiscal_year_id', fy.id, 'state', 'closing', 'draft_entries', v_drafts, 'unreconciled_statement_lines', v_open_lines,
                            'result', accounting.period_result(fy.company_id, fy.starts_on, fy.ends_on),
                            'previous_years_open', (select count(*) from accounting.fiscal_year where company_id = fy.company_id and ends_on < fy.starts_on and state <> 'closed'),
                            'intercompany_differences', (select count(*) from accounting.intercompany_check(accounting.group_root(fy.company_id), fy.ends_on) x
                                                          where fy.company_id in (x.company_id, x.counterpart_id) and (x.difference <> 0 or x.draft_mirrors > 0)));
end $$;
comment on function accounting.fiscal_year_prepare_close(bigint) is '@action Mark a fiscal year as being closed (year-end adjustments in progress) and return the checklist: draft entries and unreconciled bank statement lines in the year, open earlier years, intercompany balances that do not agree with another group company (accounting.intercompany_check), and the result so far. Nothing is locked yet. [when state in (open, closing)]';

-- Year-end closing. The closing entry, dated the last day of the year in the miscellaneous journal, moves every income
-- and expense account balance to the result account (the pack's result_account, or result_loss_account for a loss),
-- so the next year's profit and loss starts at zero. No opening entry is needed: balance-sheet accounts are read
-- cumulatively (every statement and the trial balance sum all posted lines up to the date), so their balances carry
-- into the next year by themselves, and an opening entry would count them twice. Balances left by years that were
-- never closed (books migrated without fiscal years) are swept into this closing as well.
create function accounting.closing_balances(p_company_id bigint, p_to date) returns table (account_id bigint, balance numeric) language sql stable as $$
  select l.account_id, sum(l.debit - l.credit)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
    join accounting.account a on a.id = l.account_id and accounting.is_result_type(a.type)
   where l.company_id = p_company_id and l.date <= p_to
   group by l.account_id having sum(l.debit - l.credit) <> 0
$$;
comment on function accounting.closing_balances(bigint, date) is 'Debit-minus-credit balance of each income and expense account of a company up to a date (posted statutory entries): what a year-end closing transfers.';

create function accounting.fiscal_year_close(p_fiscal_year_id bigint, p_result_account_id bigint default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare fy accounting.fiscal_year; c core.company; v_n int; v_total numeric; v_result numeric; v_acc bigint; v_journal bigint; v_entry bigint; v_name text;
begin
  perform core.require_row('accounting.fiscal_year', p_fiscal_year_id, 'write');
  select * into fy from accounting.fiscal_year where id = p_fiscal_year_id for update;
  if fy.state = 'closed' then perform core.fail('fiscal_year_closed', format('fiscal year %s is already closed', fy.name)); end if;
  select * into c from core.company where id = fy.company_id for update;
  if exists (select 1 from accounting.fiscal_year where company_id = fy.company_id and ends_on < fy.starts_on and state <> 'closed') then
    perform core.fail('previous_year_open', 'an earlier fiscal year is still open', 'Close the fiscal years in order.');
  end if;
  select count(*) into v_n from accounting.journal_entry where company_id = fy.company_id and state = 'draft' and date between fy.starts_on and fy.ends_on;
  if v_n > 0 then
    perform core.fail('draft_entries', format('%s draft journal entries are dated in fiscal year %s', v_n, fy.name), 'Post or cancel them before closing the year.');
  end if;

  -- income and expense balances up to the year end
  select count(*), coalesce(sum(b.balance), 0) into v_n, v_total from accounting.closing_balances(fy.company_id, fy.ends_on) b;
  v_result := -v_total;

  v_acc := coalesce(p_result_account_id,
                    case when v_result < 0 then (c.settings ->> 'result_loss_account_id')::bigint end,
                    (c.settings ->> 'result_account_id')::bigint);
  if v_acc is null then
    perform core.fail('result_account_required', 'no account to receive the result of the year',
                      'Pass p_result_account_id (an equity account), or load a localisation pack that sets result_account_id.', 'result_account_id');
  end if;
  if not exists (select 1 from accounting.account where id = v_acc and company_id = fy.company_id and type in ('equity','current_year_result')) then
    perform core.fail('result_account_invalid', 'the result account must be an equity or current-year-result account of the company', null, 'result_account_id');
  end if;

  if v_n > 0 then
    v_journal := coalesce((c.settings ->> 'misc_journal_id')::bigint,
                          (select id from accounting.journal where company_id = fy.company_id and type = 'general' and active order by sequence, id limit 1));
    if v_journal is null then perform core.fail('journal_required', 'the company has no miscellaneous (general) journal for the closing entry'); end if;
    insert into accounting.journal_entry (company_id, journal_id, type, date, ref, origin, currency_id)
    values (fy.company_id, v_journal, 'entry', fy.ends_on, format('Year-end closing %s', fy.name), 'fiscal_year:' || fy.id, c.currency_id)
    returning id into v_entry;
    insert into accounting.journal_line (journal_entry_id, kind, account_id, name, debit, credit)
    select v_entry, 'entry', b.account_id, format('Closing %s', fy.name), greatest(-b.balance, 0), greatest(b.balance, 0)
      from accounting.closing_balances(fy.company_id, fy.ends_on) b join accounting.account a on a.id = b.account_id order by a.code;
    if v_total <> 0 then
      insert into accounting.journal_line (journal_entry_id, kind, account_id, name, debit, credit)
      values (v_entry, 'entry', v_acc, format('Result of the year %s', fy.name), greatest(v_total, 0), greatest(-v_total, 0));
    end if;
    -- the closing entry belongs to the last day of the year, even when the books are already locked up to it
    if c.books_locked_until >= fy.ends_on then
      update core.company set books_locked_until = fy.ends_on - 1 where id = c.id;
    end if;
    perform core.trust_begin(); v_name := accounting.journal_entry_post(v_entry); perform core.trust_end();
  end if;
  update core.company set books_locked_until = greatest(c.books_locked_until, fy.ends_on) where id = c.id;
  update accounting.fiscal_year set state = 'closed', closing_entry_id = v_entry, result_account_id = v_acc, result = v_result,
         locked_until_before = c.books_locked_until, closed_at = now(), closed_by = core.uid()
   where id = fy.id;
  perform core.emit('accounting.fiscal_year.closed', 'accounting.fiscal_year', fy.id,
                    jsonb_build_object('name', fy.name, 'result', v_result, 'closing_entry_id', v_entry, 'locked_until', fy.ends_on), fy.company_id);
  return jsonb_build_object('fiscal_year_id', fy.id, 'closing_entry_id', v_entry, 'closing_entry', v_name, 'result', v_result,
                            'result_account_id', v_acc, 'books_locked_until', greatest(c.books_locked_until, fy.ends_on));
end $$;
comment on function accounting.fiscal_year_close(bigint, bigint) is '@action Close a fiscal year: refuses while earlier years are open or draft entries are dated in it, posts the closing entry that transfers every income and expense balance to the result account (default: the pack''s result account; p_result_account_id overrides it), locks the books up to the year end and marks the year closed. No opening entry is needed: balance-sheet balances are cumulative. Returns {closing_entry_id, result, books_locked_until}. [when state in (open, closing)]';

create function accounting.fiscal_year_reopen(p_fiscal_year_id bigint, p_reason text default null) returns jsonb language plpgsql set app.action = 'on' as $$
declare fy accounting.fiscal_year; v_lock date; v_rev bigint;
begin
  perform core.require('accounting', 'admin');
  perform core.require_row('accounting.fiscal_year', p_fiscal_year_id, 'write');
  select * into fy from accounting.fiscal_year where id = p_fiscal_year_id for update;
  if fy.state = 'open' then perform core.fail('fiscal_year_open', format('fiscal year %s is open', fy.name)); end if;
  if fy.state = 'closing' then
    update accounting.fiscal_year set state = 'open' where id = fy.id;
    return jsonb_build_object('fiscal_year_id', fy.id, 'state', 'open');
  end if;
  if exists (select 1 from accounting.fiscal_year where company_id = fy.company_id and starts_on > fy.ends_on and state = 'closed') then
    perform core.fail('next_year_closed', 'a later fiscal year is closed', 'Reopen the later years first, latest first.');
  end if;
  -- the lock date before the closing comes back, but never past the start of the reopened year
  v_lock := case when fy.locked_until_before >= fy.ends_on then fy.starts_on - 1 else fy.locked_until_before end;
  update core.company set books_locked_until = v_lock where id = fy.company_id;
  if fy.closing_entry_id is not null then
    -- the reversal, dated the same day, cancels the closing; once the year no longer points at the closing entry both
    -- count in its profit and loss and net to zero
    perform core.trust_begin();
    v_rev := accounting.journal_entry_reverse(fy.closing_entry_id, fy.ends_on, coalesce(p_reason, 'fiscal year reopened'), true);
    perform core.trust_end();
  end if;
  update accounting.fiscal_year set state = 'open', closing_entry_id = null, result_account_id = null, result = null,
         locked_until_before = null, closed_at = null, closed_by = null
   where id = fy.id;
  perform core.emit('accounting.fiscal_year.reopened', 'accounting.fiscal_year', fy.id,
                    jsonb_build_object('name', fy.name, 'reversal_entry_id', v_rev, 'reason', p_reason), fy.company_id);
  return jsonb_build_object('fiscal_year_id', fy.id, 'state', 'open', 'reversal_entry_id', v_rev, 'books_locked_until', v_lock);
end $$;
comment on function accounting.fiscal_year_reopen(bigint, text) is '@action Reopen a closed fiscal year (administrators; refused while a later year is closed): reverses the closing entry on the year end, restores the lock date from before the closing (at most up to the day before the year starts) and sets the year back to open. A year being prepared (closing) just goes back to open. [when state in (closing, closed)]';

-- ---------------------------------------------------------------------
-- Statements
-- ---------------------------------------------------------------------
create domain accounting.statement_kind as text check (value in ('balance_sheet', 'profit_loss'));
comment on domain accounting.statement_kind is 'A statutory statement: the balance sheet or the profit and loss.';

create function accounting.statement(p_company_id bigint, p_report accounting.statement_kind, p_from date, p_to date,
                                     p_compare_from date default null, p_compare_to date default null, p_book text default null)
returns table (code text, name text, level int, parent_code text, kind text, amount numeric, comparative_amount numeric, sequence int)
language plpgsql stable as $$
#variable_conflict use_column
declare v_layout text; v_result_line text; v_bs boolean := p_report = 'balance_sheet'; v_cmp boolean := p_compare_to is not null;
        v_lang text := current_setting('app.lang', true);
begin
  perform core.require('accounting', 'read');
  if p_report is null or p_report not in ('balance_sheet','profit_loss') then
    perform core.fail('report_unknown', format('unknown statement %s', p_report), 'Use balance_sheet or profit_loss.', 'report');
  end if;
  if p_to is null or (not v_bs and p_from is null) then
    perform core.fail('period_required', 'give the period: p_to (balance sheet), p_from and p_to (profit and loss)', null, 'to');
  end if;
  if p_from > p_to or p_compare_from > p_compare_to then perform core.fail('period_invalid', 'a period ends before it starts', null, 'from'); end if;
  if v_cmp and not v_bs and p_compare_from is null then
    perform core.fail('period_required', 'a profit and loss comparison needs p_compare_from and p_compare_to', null, 'compare_from');
  end if;
  if not exists (select 1 from core.company where id = p_company_id) then perform core.fail('not_found', format('company %s not found', p_company_id)); end if;
  v_layout := accounting.report_layout(p_company_id, p_report);
  -- the balance-sheet line that shows the year's result until it is closed
  select r.code into v_result_line from accounting.report_line r
   where r.report = v_layout and 'current_year_result' = any(r.account_types) order by r.sequence limit 1;

  return query
  with recursive lines as (
    select r.* from accounting.report_line r where r.report = v_layout
  ), tree as (
    select l.code, 0 as depth from lines l where l.parent_code is null
    union all
    select l.code, t.depth + 1 from lines l join tree t on l.parent_code = t.code
  ), closure as (
    select l.code as anc, l.code as des from lines l
    union all
    select c.anc, l.code from closure c join lines l on l.parent_code = c.des
  ), bal as (
    -- balance-sheet amounts are cumulative to the end date; profit and loss is the period, without closing entries
    select l.account_id,
           sum(l.debit - l.credit) filter (where case when v_bs then l.date <= p_to else l.date between p_from and p_to end) as cur,
           sum(l.debit - l.credit) filter (where v_cmp and case when v_bs then l.date <= p_compare_to else l.date between p_compare_from and p_compare_to end) as cmp
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
     where l.company_id = p_company_id and l.date <= greatest(p_to, p_compare_to)
       and (v_bs or not accounting.is_closing_entry(m.id))
     group by l.account_id
  ), placed as (
    -- each account on its line; on the balance sheet, income and expenses not yet closed go to the result line
    select coalesce(mp.line_code, case when v_bs and (accounting.is_result_type(a.type) or a.type = 'current_year_result') then v_result_line end) as line_code,
           a.type, b.cur, b.cmp
      from bal b join accounting.account a on a.id = b.account_id
      left join accounting.report_account_map(p_company_id, v_layout) mp on mp.account_id = b.account_id
  ), own as (
    select p.line_code, sum(p.cur) as cur, sum(p.cmp) as cmp from placed p where p.line_code is not null group by p.line_code
  ), raw as (
    select c.anc as code, sum(o.cur) as cur, sum(o.cmp) as cmp from closure c join own o on o.line_code = c.des group by c.anc
  ), chk as (
    -- balance sheet: assets minus equity and liabilities; profit and loss: result of accounts on no line. Zero when right.
    select case when v_bs then coalesce(sum(p.cur) filter (where p.line_code is not null), 0)
                else -coalesce(sum(p.cur) filter (where p.line_code is null and accounting.is_result_type(p.type)), 0) end as cur,
           case when v_bs then coalesce(sum(p.cmp) filter (where p.line_code is not null), 0)
                else -coalesce(sum(p.cmp) filter (where p.line_code is null and accounting.is_result_type(p.type)), 0) end as cmp
      from placed p
  )
  select l.code,
         core.t('accounting.report_line', l.id, 'name', core.t('accounting.report_line', l.id, 'name', l.name, split_part(v_lang, '_', 1)), v_lang),
         t.depth, l.parent_code,
         case when cardinality(l.account_code_prefixes) + cardinality(l.account_types) + cardinality(l.account_tags) + cardinality(l.tax_tags) = 0
              then 'total' else 'line' end,
         round(l.sign * coalesce(r.cur, 0), 2),
         case when v_cmp then round(l.sign * coalesce(r.cmp, 0), 2) end,
         l.sequence
    from lines l join tree t on t.code = l.code left join raw r on r.code = l.code
  union all
  select 'check',
         case when v_bs then 'Balance check: assets minus equity and liabilities (0 when balanced)'
              else 'Check: result of accounts on no line (0 when complete)' end,
         0, null, 'check', round(k.cur, 2), case when v_cmp then round(k.cmp, 2) end, 2147483647
    from chk k
  order by 8, 1;
end $$;
comment on function accounting.statement(bigint, accounting.statement_kind, date, date, date, date, text) is '@action Balance sheet (p_report balance_sheet, cumulative to p_to; the unclosed result of the year sits in equity) or profit and loss (profit_loss, from p_from to p_to, without year-end closing entries) in the statutory layout of the company''s localisation pack, else a generic layout. One row per line in display order with its depth (level), kind (line, total or check) and amount, plus the same for the comparison period when p_compare_to is given. The last row (code check) is assets minus equity and liabilities, or the result of accounts the layout misses: 0 when the statement is complete. p_book (a book code, e.g. IFRS) adds that book''s adjustments to the statutory figures. Read-only.';

create function accounting.book_close_year(p_book_id bigint, p_fiscal_year_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare b accounting.book; fy accounting.fiscal_year; v_journal bigint; v_acc bigint; v_entry bigint; v_total numeric;
begin
  perform core.require_row('accounting.book', p_book_id, 'write');
  select * into b from accounting.book where id = p_book_id;
  select * into fy from accounting.fiscal_year where id = p_fiscal_year_id and company_id = b.company_id;
  if not found then perform core.fail('not_found', 'fiscal year not found in the book''s company', null, 'fiscal_year_id'); end if;
  if exists (select 1 from accounting.book_closing where book_id = b.id and fiscal_year_id = fy.id) then
    perform core.fail('fiscal_year_closed', format('%s is already closed in book %s', fy.name, b.code));
  end if;
  select id into v_journal from accounting.journal where book_id = b.id and active order by sequence, id limit 1;
  if v_journal is null then perform core.fail('missing_journal', format('book %s has no journal', b.code), 'Create a journal with book_id set to the book.'); end if;
  v_acc := coalesce(fy.result_account_id, accounting.setting_id(b.company_id, 'result_account_id'));
  if v_acc is null then perform core.fail('missing_account', 'no result account', 'Set the company setting result_account_id.'); end if;
  -- the book's own income and expenses up to the year end (earlier book closings have zeroed the years before)
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref)
  values (b.company_id, v_journal, 'entry', fy.ends_on, (select currency_id from core.company where id = b.company_id), format('Closing %s, book %s', fy.name, b.code))
  returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  select v_entry, b.company_id, x.account_id, 'Closing ' || fy.name, greatest(-x.bal, 0), greatest(x.bal, 0)
    from (select l.account_id, sum(l.debit - l.credit) as bal
            from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
            join accounting.journal j on j.id = m.journal_id and j.book_id = b.id
            join accounting.account a on a.id = l.account_id and accounting.is_result_type(a.type)
           where l.company_id = b.company_id and l.date <= fy.ends_on
           group by l.account_id having sum(l.debit - l.credit) <> 0) x;
  select coalesce(sum(debit - credit), 0) into v_total from accounting.journal_line where journal_entry_id = v_entry;
  if not exists (select 1 from accounting.journal_line where journal_entry_id = v_entry) then
    delete from accounting.journal_entry where id = v_entry;
    return null;
  end if;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  values (v_entry, b.company_id, v_acc, format('Result %s, book %s', fy.name, b.code), greatest(-v_total, 0), greatest(v_total, 0));
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  insert into accounting.book_closing (book_id, fiscal_year_id, journal_entry_id) values (b.id, fy.id, v_entry);
  return v_entry;
end $$;
comment on function accounting.book_close_year(bigint, bigint) is '@action Close a fiscal year in an adjustment book: one entry in the book''s journal, on the year end, moves the book''s own income and expense adjustments of the year to the result account, so the book''s next year starts from its own retained earnings. The statutory closing (accounting.fiscal_year_close) is separate. Returns the entry id (null when the book has no result in the year).';

-- ---------------------------------------------------------------------
-- Cash flow statement, indirect method (IAS 7): the period's result, adjusted for depreciation and the change in working
-- capital, then investing and financing, adding up to the change in cash. Every balance-sheet account falls in one
-- section by its type, or by a tag that overrides it (cf_cash, cf_operating, cf_investing, cf_financing); year-end closing
-- entries are left out, so the statement reconciles to the change in cash by construction (line check, always zero).
-- ---------------------------------------------------------------------
create function accounting.cash_flow_section(p_type text, p_tags text[]) returns text language sql immutable as $$
  select case when 'cf_cash' = any(p_tags) then 'cash' when 'cf_operating' = any(p_tags) then 'operating'
              when 'cf_investing' = any(p_tags) then 'investing' when 'cf_financing' = any(p_tags) then 'financing'
              when p_type = 'liquidity' then 'cash'
              when accounting.is_result_type(p_type) then 'result'
              when p_type in ('fixed_asset', 'non_current_asset') then 'investing'
              when p_type in ('equity', 'current_year_result', 'non_current_liability', 'credit_card') then 'financing'
              when p_type = 'memorandum' then 'none'
              else 'operating' end
$$;
comment on function accounting.cash_flow_section(text, text[]) is 'The cash flow section of an account: by tag (cf_cash, cf_operating, cf_investing, cf_financing), else by type: liquidity is cash; fixed and other non-current assets investing; equity, long-term debt and credit cards financing; receivables, payables and other current items operating.';

create function accounting.cash_flow_statement(p_company_id bigint, p_from date, p_to date, p_book text default null)
returns table (section text, code text, name text, amount numeric) language sql stable as $$
  with l as (
    select l.journal_entry_id, l.date, l.debit - l.credit as amount, a.type, accounting.cash_flow_section(a.type, a.tags) as section
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
      join accounting.account a on a.id = l.account_id
     where l.company_id = p_company_id and l.date <= p_to
       and not accounting.is_closing_entry(m.id)),
  p as (select * from l where date >= p_from),
  -- depreciation and amortisation: depreciation charges booked against fixed or other non-current assets
  dep as (
    select coalesce(sum(p.amount), 0) as amount from p
     where p.type = 'depreciation'
       and exists (select 1 from accounting.journal_line x join accounting.account xa on xa.id = x.account_id
                    where x.journal_entry_id = p.journal_entry_id and accounting.cash_flow_section(xa.type, xa.tags) = 'investing')),
  v as (
    select -coalesce(sum(amount) filter (where section = 'result'), 0) as result,
           -coalesce(sum(amount) filter (where section = 'operating' and type = 'receivable'), 0) as receivables,
           -coalesce(sum(amount) filter (where section = 'operating' and type = 'payable'), 0) as payables,
           -coalesce(sum(amount) filter (where section = 'operating' and type not in ('receivable', 'payable')), 0) as other_working,
           -coalesce(sum(amount) filter (where section = 'investing'), 0) as investing,
           -coalesce(sum(amount) filter (where section = 'financing' and type in ('equity', 'current_year_result')), 0) as equity,
           -coalesce(sum(amount) filter (where section = 'financing' and type not in ('equity', 'current_year_result')), 0) as debt
      from p),
  c as (select coalesce(sum(amount) filter (where date < p_from and section = 'cash'), 0) as opening,
               coalesce(sum(amount) filter (where section = 'cash'), 0) as closing from l)
  select x.section, x.code, x.name, round(x.amount, 2)
    from v, dep, c, lateral (values
      (1, 'operating', 'OP-RESULT', 'Result of the period', v.result),
      (2, 'operating', 'OP-DEPR', 'Depreciation and amortisation', dep.amount),
      (3, 'operating', 'OP-RECEIVABLES', 'Change in trade receivables', v.receivables),
      (4, 'operating', 'OP-PAYABLES', 'Change in trade payables', v.payables),
      (5, 'operating', 'OP-OTHER', 'Change in other current assets and liabilities', v.other_working),
      (6, 'operating', 'OPERATING', 'Cash flow from operating activities', v.result + dep.amount + v.receivables + v.payables + v.other_working),
      (7, 'investing', 'INV-ASSETS', 'Purchases and sales of fixed and other non-current assets', v.investing - dep.amount),
      (8, 'investing', 'INVESTING', 'Cash flow from investing activities', v.investing - dep.amount),
      (9, 'financing', 'FIN-EQUITY', 'Capital contributions and distributions', v.equity),
      (10, 'financing', 'FIN-DEBT', 'Borrowings and repayments', v.debt),
      (11, 'financing', 'FINANCING', 'Cash flow from financing activities', v.equity + v.debt),
      (12, 'cash', 'NET-CHANGE', 'Net change in cash', v.result + v.receivables + v.payables + v.other_working + v.investing + v.equity + v.debt),
      (13, 'cash', 'CASH-OPENING', 'Cash at the start of the period', c.opening),
      (14, 'cash', 'CASH-CLOSING', 'Cash at the end of the period', c.closing),
      (15, 'cash', 'CHECK', 'Closing cash - opening cash - net change (always zero)',
           c.closing - c.opening - (v.result + v.receivables + v.payables + v.other_working + v.investing + v.equity + v.debt))
    ) as x(ord, section, code, name, amount)
   order by x.ord
$$;
comment on function accounting.cash_flow_statement(bigint, date, date, text) is '@action Cash flow statement of a period, indirect method: the result, depreciation and amortisation, the change in receivables, payables and other working capital (operating), purchases and sales of non-current assets (investing), capital and borrowings (financing), and the change in cash from opening to closing. An account''s section follows its type unless a tag says otherwise (cf_cash, cf_operating, cf_investing, cf_financing, e.g. cf_financing on a short-term loan). Year-end closing entries are left out; p_book adds a book''s adjustments. The CHECK line is always zero. Read-only.';

-- ---------------------------------------------------------------------
-- French audit file (fichier des écritures comptables, FEC: article A47 A-1 of the Livre des procédures fiscales):
-- every posted line of a period, with the opening balances (à-nouveaux) first, in the 18 columns the tax
-- administration reads. accounting.fec_checks lists what an auditor's tool would flag; accounting.fec_export renders the file.
-- ---------------------------------------------------------------------
create function accounting.fec_text(p_text text) returns text language sql immutable as
$$ select nullif(btrim(regexp_replace(coalesce(p_text, ''), '[\t\r\n]+', ' ', 'g')), '') $$;
comment on function accounting.fec_text(text) is 'A text field of the French audit file: tabs and line breaks (the file''s separators) become spaces.';

create function accounting.fec_siren(p_company_id bigint) returns text language sql stable as $$
  select coalesce(substring(regexp_replace(coalesce(p.company_registry, ''), '\D', '', 'g') from '^\d{9}'),
                  substring(upper(regexp_replace(coalesce(p.vat, ''), '\s', '', 'g')) from '^FR[0-9A-Z]{2}(\d{9})$'))
    from core.company c join core.party p on p.id = c.party_id where c.id = p_company_id
$$;
comment on function accounting.fec_siren(bigint) is 'The SIREN of a company (9 digits): from its registry number (SIRET or SIREN), else from its French VAT number.';

create function accounting.fec_lines(p_company_id bigint, p_from date, p_to date)
returns table (journal_code text, journal_lib text, ecriture_num text, ecriture_date date, compte_num text, compte_lib text,
               comp_aux_num text, comp_aux_lib text, piece_ref text, piece_date date, ecriture_lib text, debit numeric, credit numeric,
               ecriture_let text, date_let date, valid_date date, montant_devise numeric, idevise text)
language sql stable as $$
  with c as (
    select co.id, co.currency_id, (co.settings ->> 'result_account_id')::bigint as result_account_id,
           coalesce((select f.starts_on from accounting.fiscal_year f where f.company_id = co.id and p_from between f.starts_on and f.ends_on), p_from) as fy_start
      from core.company co where co.id = p_company_id),
  -- opening balances: balance-sheet accounts to the day before p_from, receivables and payables per partner; income and
  -- expenses of earlier fiscal years not yet closed go to the result account, those of this year before p_from stay on theirs
  bal as (
    select case when accounting.is_result_type(a.type) and l.date < c.fy_start then coalesce(c.result_account_id, a.id) else a.id end as account_id,
           case when a.type in ('receivable', 'payable') then core.account_holder(l.party_id) end as party_id,
           sum(l.debit - l.credit) as amount
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
      join accounting.account a on a.id = l.account_id
      cross join c
     where l.company_id = p_company_id and l.date < p_from
     group by 1, 2 having sum(l.debit - l.credit) <> 0),
  opening as (
    select 'AN'::text as journal_code, 'A-nouveaux'::text as journal_lib, 'AN-' || to_char(p_from, 'YYYYMMDD') as ecriture_num, p_from as ecriture_date,
           a.id as account_id, b.party_id, 'AN-' || to_char(p_from, 'YYYYMMDD') as piece_ref, p_from as piece_date, 'A-nouveaux' as ecriture_lib,
           greatest(b.amount, 0) as debit, greatest(-b.amount, 0) as credit, null::text as ecriture_let, null::date as date_let, p_from as valid_date,
           null::numeric as montant_devise, null::text as idevise, 0 as sort, null::bigint as line_id
      from bal b join accounting.account a on a.id = b.account_id),
  moves as (
    select j.code, j.name, m.name, l.date, a.id, case when a.type in ('receivable', 'payable') then core.account_holder(l.party_id) end,
           coalesce(nullif(m.ref, ''), m.name), coalesce(m.invoiced_on, m.date),
           coalesce(nullif(l.name, ''), nullif(m.ref, ''), m.name), l.debit, l.credit,
           l.matching_ref,
           case when l.matching_ref is not null then (select max(r.max_date) from accounting.reconciliation r where l.id in (r.debit_line_id, r.credit_line_id)) end,
           coalesce(m.posted_at::date, m.date),
           case when l.currency_id is distinct from c.currency_id then l.foreign_amount end,
           case when l.currency_id is distinct from c.currency_id then (select code from core.currency where id = l.currency_id) end,
           1, l.id
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.journal j on j.id = m.journal_id and j.book_id is null
      join accounting.account a on a.id = l.account_id
      cross join c
     where l.company_id = p_company_id and l.date between p_from and p_to and (l.debit <> 0 or l.credit <> 0))
  select x.journal_code, x.journal_lib, x.ecriture_num, x.ecriture_date, a.code,
         coalesce((select t.value from core.translation t where t.entity = 'accounting.account' and t.entity_id = a.id and t.field = 'name' and t.lang = 'fr'), a.name),
         coalesce(p.ref, p.id::text), p.name, x.piece_ref, x.piece_date, x.ecriture_lib, round(x.debit, 2), round(x.credit, 2),
         x.ecriture_let, x.date_let, x.valid_date, round(x.montant_devise, 2), x.idevise
    from (select * from opening union all select * from moves) x
    join accounting.account a on a.id = x.account_id
    left join core.party p on p.id = x.party_id
   order by x.sort, x.ecriture_date, x.journal_code, x.ecriture_num, x.line_id, a.code
$$;
comment on function accounting.fec_lines(bigint, date, date) is '@action The lines of the French audit file (FEC) for a period: the opening balances first (journal AN, à-nouveaux: balance-sheet accounts, receivables and payables per partner, earlier unclosed results on the result account), then every posted line from p_from to p_to, in the 18 columns of article A47 A-1 LPF. accounting.fec_export renders them as the file. Read-only.';

create function accounting.fec_checks(p_company_id bigint, p_from date, p_to date)
returns table (code text, journal_entry_id bigint, message text) language sql stable as $$
  -- the numbering of each sequence (an entry name less its trailing number): continuous, and in date order
  with n as (
    select m.id, m.name, m.state, m.date, regexp_replace(m.name, '\d+$', '') as prefix, substring(m.name from '(\d+)$')::bigint as num
      from accounting.journal_entry m
     where m.company_id = p_company_id and m.name ~ '\d+$'
       and m.date between p_from and p_to),
  s as (select n.*, lag(num) over w as prev_num, max(date) over (partition by prefix order by num rows between unbounded preceding and 1 preceding) as max_before
          from n window w as (partition by prefix order by num))
  select 'number_not_posted', id, format('%s is numbered but %s: the sequence has a gap in the file', name, state) from s where state <> 'posted'
  union all
  select 'number_missing', id, format('%s follows number %s: %s missing', name, prev_num,
                                      case when num - prev_num = 2 then (prev_num + 1)::text else format('%s to %s', prev_num + 1, num - 1) end)
    from s where num - prev_num > 1
  union all
  select 'not_chronological', id, format('%s is dated %s, before an earlier number of its sequence (%s)', name, date, max_before)
    from s where date < max_before and state = 'posted'
  union all
  select 'siren_missing', null::bigint, 'the company has no SIREN: set its registry number (company_registry) or its French VAT number'
   where accounting.fec_siren(p_company_id) is null
  union all
  select 'unbalanced', null::bigint, format('the file does not balance: debits %s, credits %s', sum(debit), sum(credit))
    from accounting.fec_lines(p_company_id, p_from, p_to) having sum(debit) <> sum(credit)
$$;
comment on function accounting.fec_checks(bigint, date, date) is '@action What a tax auditor''s tool would flag in the French audit file (FEC) of a period: numbered entries that are not posted (a gap in the file), missing numbers and entries dated before an earlier number of their sequence, a missing SIREN, a file that does not balance. None: the file is clean. Read-only.';


create function accounting.fec_export(p_company_id bigint, p_from date, p_to date) returns jsonb language sql stable as $$
  -- tab-separated, header line first, dates YYYYMMDD, amounts with a decimal comma and no thousands separator, CRLF
  with r as (
    select concat_ws(E'\t', journal_code, journal_lib, ecriture_num, to_char(ecriture_date, 'YYYYMMDD'), compte_num, compte_lib,
                     coalesce(comp_aux_num, ''), coalesce(comp_aux_lib, ''), piece_ref, to_char(piece_date, 'YYYYMMDD'), ecriture_lib,
                     replace(to_char(debit, 'FM999999999990.00'), '.', ','), replace(to_char(credit, 'FM999999999990.00'), '.', ','),
                     coalesce(ecriture_let, ''), coalesce(to_char(date_let, 'YYYYMMDD'), ''), to_char(valid_date, 'YYYYMMDD'),
                     coalesce(replace(to_char(montant_devise, 'FM999999999990.00'), '.', ','), ''), coalesce(idevise, '')) as line,
           debit, credit, ord
      from (select journal_code, accounting.fec_text(journal_lib) as journal_lib, accounting.fec_text(ecriture_num) as ecriture_num, ecriture_date,
                   compte_num, accounting.fec_text(compte_lib) as compte_lib, accounting.fec_text(comp_aux_num) as comp_aux_num,
                   accounting.fec_text(comp_aux_lib) as comp_aux_lib, accounting.fec_text(piece_ref) as piece_ref, piece_date,
                   accounting.fec_text(ecriture_lib) as ecriture_lib, debit, credit, ecriture_let, date_let, valid_date, montant_devise, idevise, ord
              from accounting.fec_lines(p_company_id, p_from, p_to) with ordinality f(journal_code, journal_lib, ecriture_num, ecriture_date, compte_num, compte_lib,
                     comp_aux_num, comp_aux_lib, piece_ref, piece_date, ecriture_lib, debit, credit, ecriture_let, date_let, valid_date, montant_devise, idevise, ord)) x)
  select jsonb_build_object(
    'filename', coalesce(accounting.fec_siren(p_company_id), '') || 'FEC' || to_char(p_to, 'YYYYMMDD') || '.txt',
    'content_type', 'text/plain; charset=utf-8',
    'content', concat_ws(E'\r\n', 'JournalCode' || E'\t' || 'JournalLib' || E'\t' || 'EcritureNum' || E'\t' || 'EcritureDate' || E'\t' || 'CompteNum' || E'\t' ||
                                  'CompteLib' || E'\t' || 'CompAuxNum' || E'\t' || 'CompAuxLib' || E'\t' || 'PieceRef' || E'\t' || 'PieceDate' || E'\t' ||
                                  'EcritureLib' || E'\t' || 'Debit' || E'\t' || 'Credit' || E'\t' || 'EcritureLet' || E'\t' || 'DateLet' || E'\t' ||
                                  'ValidDate' || E'\t' || 'Montantdevise' || E'\t' || 'Idevise',
                         (select string_agg(line, E'\r\n' order by ord) from r)) || E'\r\n',
    'lines', (select count(*) from r),
    'debit', (select coalesce(sum(debit), 0) from r),
    'credit', (select coalesce(sum(credit), 0) from r),
    'checks', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'journal_entry_id', journal_entry_id, 'message', message)), '[]')
                 from accounting.fec_checks(p_company_id, p_from, p_to)))
$$;
comment on function accounting.fec_export(bigint, date, date) is '@action The French audit file (FEC) of a period, usually a fiscal year: {filename (SIREN + FEC + closing date), content_type, content, lines, debit, credit, checks}. content is the file: tab-separated, UTF-8, a header line, the opening balances then every posted line (accounting.fec_lines). checks is accounting.fec_checks: hand the file over when it is empty. Nothing is sent. Read-only.';


-- ---------------------------------------------------------------------
-- Demo: fiscal years for the current and the previous year; the previous
-- year is closed when it holds posted entries and no drafts. demo.seed_dates
-- back-dates documents after the modules have run, so call this after it
-- (e.g. at the end of demo.seed_close) for the closing to cover the demo data.
-- ---------------------------------------------------------------------
create function demo.seed_closing(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare v_cur bigint; v_prev bigint; fy accounting.fiscal_year; v_res jsonb; v_closed text;
begin
  if not exists (select 1 from accounting.journal where company_id = p_company) then return '{}'; end if;
  v_cur := accounting.fiscal_year_ensure(p_company, current_date);
  select * into fy from accounting.fiscal_year where id = v_cur;
  v_prev := accounting.fiscal_year_ensure(p_company, fy.starts_on - 1);
  select * into fy from accounting.fiscal_year where id = v_prev;
  if fy.state <> 'closed'
     and exists (select 1 from accounting.journal_entry where company_id = p_company and state = 'posted' and date between fy.starts_on and fy.ends_on)
     and not exists (select 1 from accounting.journal_entry where company_id = p_company and state = 'draft' and date between fy.starts_on and fy.ends_on)
     and not exists (select 1 from accounting.fiscal_year where company_id = p_company and ends_on < fy.starts_on and state <> 'closed') then
    v_res := accounting.fiscal_year_close(v_prev);
    v_closed := fy.name;
  end if;
  return jsonb_build_object('fiscal_years', (select count(*) from accounting.fiscal_year where company_id = p_company),
                            'closed', v_closed, 'result', v_res -> 'result');
end $$;
comment on function demo.seed_closing(bigint, jsonb) is 'Demo module: fiscal years for the current and previous year, and the previous year closed (closing entry, lock date) when it holds posted entries and no drafts.';
