-- =====================================================================
-- SORlean · 22_assets_deferrals_budgets — fixed assets with depreciation
-- schedules, disposal and an asset register; deferrals (prepaid expenses
-- and deferred revenue) recognised month by month; budgets compared with
-- posted actuals and with purchase commitments.
-- Every amount is in company currency. Every posting goes through
-- accounting.journal_entry_post, so lock dates, balance and numbering
-- rules are the ledger's own.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------
create function accounting.require_company(p_company_id bigint) returns void language plpgsql stable as $$
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if p_company_id is null or not (p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('company %s not found or not accessible', p_company_id),
                      'Pass one of the companies of your request (header X-Company-Ids).', 'company_id');
  end if;
end $$;
comment on function accounting.require_company(bigint) is 'Raises not_found unless the company is one of the request''s companies (skipped for maintenance sessions and trusted inner calls).';

create function accounting.open_date(p_company_id bigint, p_date date, p_journal_type text default 'general') returns date language sql stable as $$
  select greatest(p_date,
                  coalesce(c.books_locked_until + 1, p_date),
                  case p_journal_type when 'sale' then coalesce(c.sales_locked_until + 1, p_date)
                                      when 'purchase' then coalesce(c.purchases_locked_until + 1, p_date) else p_date end)
    from core.company c where c.id = p_company_id
$$;
comment on function accounting.open_date(bigint, date, text) is 'The date itself when its period is open, else the first day after the lock dates that apply to the journal type. Scheduled postings (depreciation, deferral recognition) that fall in a locked period are caught up on that day.';

create function accounting.month_end(p_date date) returns date language sql immutable as
$$ select (date_trunc('month', p_date) + interval '1 month - 1 day')::date $$;
create function accounting.year_end(p_date date) returns date language sql immutable as
$$ select (date_trunc('year', p_date) + interval '1 year - 1 day')::date $$;
-- fiscal years ending on a given month and day (31 December by default)
create function accounting.fiscal_year_end_of(p_date date, p_month int default 12, p_day int default 31) returns date language plpgsql immutable as $$
declare y int := extract(year from p_date)::int; v date;
begin
  v := make_date(y, p_month, least(p_day, extract(day from (make_date(y, p_month, 1) + interval '1 month - 1 day'))::int));
  if v < p_date then
    v := make_date(y + 1, p_month, least(p_day, extract(day from (make_date(y + 1, p_month, 1) + interval '1 month - 1 day'))::int));
  end if;
  return v;
end $$;
comment on function accounting.fiscal_year_end_of(date, int, int) is 'Last day of the fiscal year containing a date, for fiscal years ending on p_month/p_day (the last day of the month when shorter).';
create function accounting.fiscal_year_start_of(p_date date, p_month int default 12, p_day int default 31) returns date language sql immutable as
$$ select accounting.fiscal_year_end_of((accounting.fiscal_year_end_of(p_date, p_month, p_day) - interval '1 year')::date, p_month, p_day) + 1 $$;
comment on function accounting.fiscal_year_start_of(date, int, int) is 'First day of the fiscal year containing a date.';

-- posts a two-line (or more) entry built by the caller; returns the entry id
create function accounting.post_simple_entry(p_company_id bigint, p_journal_id bigint, p_date date, p_ref text, p_lines jsonb)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_entry bigint; l jsonb;
begin
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref)
  values (p_company_id, p_journal_id, 'entry', p_date, (select currency_id from core.company where id = p_company_id), p_ref)
  returning id into v_entry;
  for l in select * from jsonb_array_elements(p_lines) loop
    continue when coalesce((l ->> 'debit')::numeric, 0) = 0 and coalesce((l ->> 'credit')::numeric, 0) = 0;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, analytic_distribution)
    values (v_entry, p_company_id, (l ->> 'account_id')::bigint, (l ->> 'party_id')::bigint, coalesce(l ->> 'name', p_ref),
            coalesce((l ->> 'debit')::numeric, 0), coalesce((l ->> 'credit')::numeric, 0), nullif(l -> 'analytic_distribution', 'null'::jsonb));
  end loop;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  return v_entry;
end $$;
comment on function accounting.post_simple_entry(bigint, bigint, date, text, jsonb) is 'Internal: creates and posts a miscellaneous entry from [{account_id, debit, credit, name, party_id, analytic_distribution}] (zero lines skipped).';

-- =====================================================================
-- Fixed assets
-- =====================================================================
create table accounting.asset_category (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  asset_account_id       bigint not null references accounting.account,
  accumulated_account_id bigint not null references accounting.account,
  expense_account_id     bigint not null references accounting.account,
  gain_account_id        bigint references accounting.account,
  loss_account_id        bigint references accounting.account,
  journal_id bigint references accounting.journal,
  method     text not null default 'linear' check (method in ('linear','degressive')),
  duration_months int not null default 60 check (duration_months > 0),
  degressive_rate numeric check (degressive_rate > 0 and degressive_rate <= 100),
  period     text not null default 'monthly' check (period in ('monthly','yearly')),
  uses_prorata boolean not null default true,
  active     boolean not null default true,
  unique (company_id, name)
);
comment on table accounting.asset_category is 'A class of fixed assets (IT equipment, vehicles, buildings ...): the accounts, the depreciation method and duration, and whether the schedule runs monthly or yearly. | flags: audited';
comment on column accounting.asset_category.asset_account_id is 'Balance-sheet account holding the gross value (acquisition cost) of the assets.';
comment on column accounting.asset_category.accumulated_account_id is 'Contra-asset account holding the accumulated depreciation.';
comment on column accounting.asset_category.expense_account_id is 'Expense account charged with each depreciation.';
comment on column accounting.asset_category.gain_account_id is 'Account credited with a gain on disposal (sale price above net book value).';
comment on column accounting.asset_category.loss_account_id is 'Account debited with a loss on disposal (net book value above sale price).';
comment on column accounting.asset_category.journal_id is 'Journal of depreciation and disposal entries (default: the company''s miscellaneous journal, setting misc_journal_id).';
comment on column accounting.asset_category.method is 'linear = equal charges over the duration; degressive = declining balance at degressive_rate per year, switching to linear as soon as linear gives the larger charge.';
comment on column accounting.asset_category.duration_months is 'Useful life in months.';
comment on column accounting.asset_category.degressive_rate is 'Declining-balance rate in percent per year (degressive method), e.g. 40 for 2 x the 20 % linear rate of a 5-year life.';
comment on column accounting.asset_category.period is 'Depreciation entries per month (dated month end) or per fiscal year (dated the fiscal year end).';
comment on column accounting.asset_category.uses_prorata is 'Prorata temporis: depreciation starts on the acquisition date and the first period is charged by days. Without it, the first period is charged in full.';
comment on column accounting.asset_category.company_id is 'Company whose category it is (default: the request''s company).';
comment on column accounting.asset_category.name is 'Name of the class (IT equipment, vehicles, buildings ...), unique per company.';
comment on column accounting.asset_category.active is 'False = the category is no longer used for new assets; its existing assets are not affected.';

create table accounting.asset (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  category_id bigint not null references accounting.asset_category,
  acquired_on date not null default current_date,
  value      numeric(16,2) not null check (value >= 0),
  salvage_value numeric(16,2) not null default 0 check (salvage_value >= 0),
  method     text check (method in ('linear','degressive')),
  duration_months int check (duration_months > 0),
  degressive_rate numeric check (degressive_rate > 0 and degressive_rate <= 100),
  party_id   bigint references core.party,
  journal_line_id bigint references accounting.journal_line,
  acquisition_entry_id bigint references accounting.journal_entry,
  analytic_distribution jsonb,
  state      text not null default 'draft' check (state in ('draft','running','paused','disposed','sold')),
  disposed_on date,
  sale_amount numeric(16,2),
  buyer_party_id bigint references core.party,
  disposal_entry_id bigint references accounting.journal_entry,
  note       text,
  check (salvage_value <= value),
  paused_on  date,
  sale_invoice_id bigint references accounting.journal_entry
);
comment on column accounting.asset.paused_on is 'Last day depreciated before the asset was paused (server set; empty while it runs).';
comment on column accounting.asset.sale_invoice_id is 'Customer invoice the asset was sold on (accounting.asset_sell).';
comment on table accounting.asset is 'A fixed asset: its gross value, salvage value and depreciation settings (the category''s unless overridden), the vendor-bill line it came from and its life cycle draft -> running -> disposed or sold. | flags: audited';
comment on column accounting.asset.acquired_on is 'Acquisition (or commissioning) date: depreciation starts here when the category uses prorata temporis.';
comment on column accounting.asset.value is 'Gross value: acquisition cost in company currency.';
comment on column accounting.asset.salvage_value is 'Residual value at the end of the useful life; it is never depreciated.';
comment on column accounting.asset.method is 'Overrides the category method when set.';
comment on column accounting.asset.duration_months is 'Overrides the category useful life when set.';
comment on column accounting.asset.degressive_rate is 'Overrides the category declining-balance rate when set.';
comment on column accounting.asset.party_id is 'Vendor the asset was bought from.';
comment on column accounting.asset.journal_line_id is 'Vendor-bill line the asset was created from (accounting.asset_from_bill_line).';
comment on column accounting.asset.acquisition_entry_id is 'Entry that moved the bill line to the asset account when the bill was booked elsewhere (server set by accounting.asset_confirm).';
comment on column accounting.asset.analytic_distribution is 'Analytic split carried by each depreciation charge: {"<analytic_account_id>": percent}.';
comment on column accounting.asset.state is '[action-only] draft -> running (accounting.asset_confirm) <-> paused (accounting.asset_pause / asset_resume) -> disposed or sold (accounting.asset_dispose, accounting.asset_sell).';
comment on column accounting.asset.disposed_on is 'Date of disposal or sale (server set).';
comment on column accounting.asset.sale_amount is 'Sale price booked on disposal (server set).';
comment on column accounting.asset.disposal_entry_id is 'Entry removing the asset from the books (server set).';
comment on column accounting.asset.company_id is 'Company that owns the asset (default: the request''s company); the category must belong to it.';
comment on column accounting.asset.name is 'Name of the asset as it appears in the register and in the depreciation entries.';
comment on column accounting.asset.category_id is 'Asset category giving the accounts, journal, depreciation method, duration and period, unless the asset overrides them.';
comment on column accounting.asset.buyer_party_id is 'Party the asset was sold to, set by accounting.asset_dispose or asset_sell; NULL when scrapped or still in service.';
comment on column accounting.asset.note is 'Free note; still editable once the asset is running.';
create unique index asset_journal_line_uq on accounting.asset (journal_line_id) where journal_line_id is not null;

-- an asset in service keeps what its schedule and entries are built from: outside an action only its name, note, vendor
-- and analytic split change (a new value goes through accounting.asset_revalue or asset_split), and it is not deleted
create function accounting.asset_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{name,note,party_id,analytic_distribution,extra,updated_at,updated_by,search_vector}';
begin
  if old.state = 'draft' or core.in_action() or core.is_maintenance() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    perform core.fail('asset_not_draft', format('a %s asset stays in the register', old.state), 'Dispose of it or sell it instead.');
  elsif (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('asset_not_draft', format('a %s asset keeps its value, dates, depreciation settings and accounts', old.state),
                      'Use accounting.asset_revalue or asset_split, or dispose of it.');
  end if;
  return new;
end $$;
create trigger asset_before before update or delete on accounting.asset for each row execute function accounting.asset_before();
create index on accounting.asset (company_id, state);

create table accounting.asset_depreciation (
  like core._base including all,
  asset_id   bigint not null references accounting.asset on delete cascade,
  sequence   int not null,
  date       date not null,
  amount     numeric(16,2) not null,
  cumulated_amount numeric(16,2) not null,
  book_value numeric(16,2) not null,
  journal_entry_id bigint references accounting.journal_entry,
  unique (asset_id, sequence),
  kind       text not null default 'depreciation' check (kind in ('depreciation','impairment'))
);
comment on column accounting.asset_depreciation.kind is 'depreciation: a scheduled charge; impairment: a write-down to a lower value (accounting.asset_revalue).';
comment on table accounting.asset_depreciation is 'One line of an asset''s depreciation schedule, built by accounting.asset_confirm and posted by accounting.asset_post_depreciation. Written by the asset actions only.';
comment on column accounting.asset_depreciation.date is 'Scheduled date: the end of the month or year the charge belongs to.';
comment on column accounting.asset_depreciation.cumulated_amount is 'Depreciation cumulated up to and including this line (server computed).';
comment on column accounting.asset_depreciation.book_value is 'Net book value after this line: gross value minus cumulated depreciation (server computed).';
comment on column accounting.asset_depreciation.journal_entry_id is 'Posted depreciation entry; NULL = not posted yet (server set).';
comment on column accounting.asset_depreciation.asset_id is 'Asset the schedule line belongs to.';
comment on column accounting.asset_depreciation.sequence is 'Position of the line in the asset''s schedule (1 = first charge), unique per asset.';
comment on column accounting.asset_depreciation.amount is 'Charge of this line in company currency: the expense debited and the accumulated depreciation credited when it is posted.';
create index on accounting.asset_depreciation (date) where journal_entry_id is null;
create trigger asset_depreciation_written_by_actions before insert or update or delete on accounting.asset_depreciation for each row
  execute function accounting.written_by_actions('The schedule is built by accounting.asset_confirm and posted by accounting.asset_post_depreciation; change it with the asset actions.');

insert into core.search_field (entity, field, weight, position) values
  ('accounting.asset', 'name', 'A', 1), ('accounting.asset', 'note', 'D', 2),
  ('accounting.asset_category', 'name', 'A', 1);

-- The depreciation schedule, as a pure function.
--   Start: the acquisition date with prorata temporis, else the first day of the period that contains it
--   (1st of the month for monthly categories, the first day of the fiscal year for yearly ones). Life ends p_months later.
--   Linear: each full period gets base x period months / life months; with prorata the first period is
--   charged by days (days left in the period / days in the period); the last period takes the remainder.
--   Degressive (declining balance), computed per fiscal year on the net depreciable value NDV at the
--   start of the year: the charge is the larger of
--     (a) NDV x rate x (days of the year in the life / days in the year), and
--     (b) NDV spread evenly over the remaining life: NDV x days of the year in the life / days of life left;
--   (b) overtakes (a) once the remaining life is shorter than 1 / rate, and from then on the asset is
--   depreciated straight-line to zero; the last year takes the remainder. Monthly categories spread each
--   year's charge over its months in proportion to the share of each month inside the life.
-- Amounts are rounded to p_decimals; the last line always takes what is left, so the lines sum to p_base.
create function accounting.depreciation_schedule(p_base numeric, p_acquired_on date, p_method text, p_months int, p_rate numeric,
                                                 p_period text, p_prorata boolean, p_decimals int default 2, p_fy_month int default 12, p_fy_day int default 31)
returns table (line_no int, line_date date, line_amount numeric) language plpgsql immutable as $$
declare
  v_from date; v_life_end date; v_rest numeric := p_base; v_per numeric; v_start date; v_end date; v_frac numeric; v_amt numeric;
  v_n int := 0; v_year_amt numeric; v_deg numeric; v_lin numeric; v_m date; v_w numeric; v_wsum numeric; v_month_rest numeric; v_mstart date; v_mend date;
begin
  if p_base is null or p_base <= 0 then return; end if;
  v_from := case when p_prorata then p_acquired_on
                 when p_period = 'monthly' then date_trunc('month', p_acquired_on)::date
                 else accounting.fiscal_year_start_of(p_acquired_on, p_fy_month, p_fy_day) end;
  v_life_end := (v_from + make_interval(months => p_months))::date - 1;
  if p_method = 'linear' then
    v_per := p_base * (case when p_period = 'monthly' then 1 else 12 end) / p_months;
    v_start := v_from;
    while v_rest > 0 and v_n < 2000 loop
      v_end := case when p_period = 'monthly' then accounting.month_end(v_start) else accounting.fiscal_year_end_of(v_start, p_fy_month, p_fy_day) end;
      v_frac := case when v_n = 0 and p_prorata
                     then (v_end - v_start + 1)::numeric / (v_end - (case when p_period = 'monthly' then date_trunc('month', v_start)::date
                                                                          else accounting.fiscal_year_start_of(v_start, p_fy_month, p_fy_day) end) + 1)
                     else 1 end;
      v_amt := round(v_per * v_frac, p_decimals);
      if v_amt >= v_rest or v_end >= v_life_end then v_amt := v_rest; end if;
      v_n := v_n + 1; line_no := v_n; line_date := v_end; line_amount := v_amt; return next;
      v_rest := v_rest - v_amt; v_start := v_end + 1;
    end loop;
    return;
  end if;
  -- degressive, fiscal year by fiscal year
  v_start := v_from;
  while v_rest > 0 and v_start <= v_life_end loop
    v_end := least(accounting.fiscal_year_end_of(v_start, p_fy_month, p_fy_day), v_life_end);
    v_deg := v_rest * p_rate / 100.0 * (v_end - v_start + 1)
             / (accounting.fiscal_year_end_of(v_start, p_fy_month, p_fy_day) - accounting.fiscal_year_start_of(v_start, p_fy_month, p_fy_day) + 1);
    v_lin := v_rest * (v_end - v_start + 1) / (v_life_end - v_start + 1);
    v_year_amt := round(greatest(v_deg, v_lin), p_decimals);
    if v_year_amt >= v_rest or v_end >= v_life_end then v_year_amt := v_rest; end if;
    if p_period = 'yearly' then
      v_n := v_n + 1; line_no := v_n; line_date := accounting.fiscal_year_end_of(v_start, p_fy_month, p_fy_day); line_amount := v_year_amt; return next;
    else
      -- month weights: the share of each month that lies inside [v_start, v_end]
      v_wsum := 0; v_m := date_trunc('month', v_start)::date;
      while v_m <= v_end loop
        v_wsum := v_wsum + (least(accounting.month_end(v_m), v_end) - greatest(v_m, v_start) + 1)::numeric / (accounting.month_end(v_m) - v_m + 1);
        v_m := (v_m + interval '1 month')::date;
      end loop;
      v_month_rest := v_year_amt; v_m := date_trunc('month', v_start)::date;
      while v_m <= v_end loop
        v_mstart := greatest(v_m, v_start); v_mend := least(accounting.month_end(v_m), v_end);
        v_w := (v_mend - v_mstart + 1)::numeric / (accounting.month_end(v_m) - v_m + 1);
        v_amt := case when accounting.month_end(v_m) >= v_end then v_month_rest else least(round(v_year_amt * v_w / v_wsum, p_decimals), v_month_rest) end;
        if v_amt > 0 then
          v_n := v_n + 1; line_no := v_n; line_date := accounting.month_end(v_m); line_amount := v_amt; return next;
        end if;
        v_month_rest := v_month_rest - v_amt;
        v_m := (v_m + interval '1 month')::date;
      end loop;
    end if;
    v_rest := v_rest - v_year_amt; v_start := v_end + 1;
  end loop;
end $$;
comment on function accounting.depreciation_schedule(numeric, date, text, int, numeric, text, boolean, int, int, int) is 'Computes a depreciation schedule (line number, date, amount) for a depreciable base: linear with prorata temporis by days in the first period, or degressive (declining balance) switching to linear when linear gives the larger charge. Yearly periods and degressive years follow the fiscal year (ending on p_fy_month/p_fy_day). Used by accounting.asset_confirm.';

-- the effective settings of an asset (asset overrides, else category)
create function accounting.asset_settings(p_asset_id bigint)
returns table (method text, duration_months int, degressive_rate numeric, period text, uses_prorata boolean, journal_id bigint, start_on date)
language sql stable as $$
  select coalesce(a.method, c.method), coalesce(a.duration_months, c.duration_months), coalesce(a.degressive_rate, c.degressive_rate), c.period, c.uses_prorata,
         coalesce(c.journal_id, accounting.setting_id(a.company_id, 'misc_journal_id')),
         case when c.uses_prorata then a.acquired_on when c.period = 'monthly' then date_trunc('month', a.acquired_on)::date
              else accounting.fiscal_year_start_of(a.acquired_on, co.fiscal_year_end_month, co.fiscal_year_end_day) end
    from accounting.asset a join accounting.asset_category c on c.id = a.category_id join core.company co on co.id = a.company_id where a.id = p_asset_id
$$;
comment on function accounting.asset_settings(bigint) is 'Effective depreciation settings of an asset: its own overrides, else its category''s; start_on is the first day depreciation runs.';

create function accounting.asset_confirm(p_asset_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; s record; l accounting.journal_line; v_dec int; v_cum numeric := 0; r record; n int := 0;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state <> 'draft' then perform core.fail('asset_not_draft', format('asset is %s, only draft assets can be confirmed', a.state)); end if;
  select * into c from accounting.asset_category where id = a.category_id;
  if c.company_id <> a.company_id then perform core.fail('asset_category_company', 'the category belongs to another company', null, 'category_id'); end if;
  select * into s from accounting.asset_settings(a.id);
  if s.method = 'degressive' and s.degressive_rate is null then
    perform core.fail('degressive_rate_required', 'the degressive method needs a declining-balance rate', 'Set degressive_rate on the asset or its category.', 'degressive_rate');
  end if;
  if a.value <= 0 then perform core.fail('asset_value', 'an asset needs a positive gross value', null, 'value'); end if;
  if s.journal_id is null then perform core.fail('missing_journal', 'no journal for depreciation entries', 'Set journal_id on the category or company setting misc_journal_id.'); end if;
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = a.company_id;
  -- an asset taken from a bill booked on another account is moved to the asset account first
  if a.journal_line_id is not null and a.acquisition_entry_id is null then
    select * into l from accounting.journal_line where id = a.journal_line_id;
    if l.account_id <> c.asset_account_id then
      update accounting.asset set acquisition_entry_id = accounting.post_simple_entry(a.company_id, s.journal_id,
               accounting.open_date(a.company_id, l.date, (select type from accounting.journal where id = s.journal_id)), 'Asset acquisition: ' || a.name,
               jsonb_build_array(jsonb_build_object('account_id', c.asset_account_id, 'debit', a.value, 'party_id', a.party_id),
                                 jsonb_build_object('account_id', l.account_id, 'credit', a.value, 'party_id', a.party_id, 'analytic_distribution', l.analytic_distribution)))
       where id = a.id;
    end if;
  end if;
  delete from accounting.asset_depreciation where asset_id = a.id;
  for r in select * from accounting.depreciation_schedule(a.value - a.salvage_value, a.acquired_on, s.method, s.duration_months, s.degressive_rate,
                                                          s.period, s.uses_prorata, coalesce(v_dec, 2),
                                                          (select fiscal_year_end_month from core.company where id = a.company_id),
                                                          (select fiscal_year_end_day from core.company where id = a.company_id)) loop
    v_cum := v_cum + r.line_amount;
    insert into accounting.asset_depreciation (asset_id, sequence, date, amount, cumulated_amount, book_value)
    values (a.id, r.line_no, r.line_date, r.line_amount, v_cum, a.value - v_cum);
    n := n + 1;
  end loop;
  update accounting.asset set state = 'running' where id = a.id;
  perform core.emit('accounting.asset.confirmed', 'accounting.asset', a.id, jsonb_build_object('name', a.name, 'value', a.value, 'lines', n), a.company_id);
  return n;
end $$;
comment on function accounting.asset_confirm(bigint) is '@action Start depreciating a draft asset: builds its depreciation schedule (linear with prorata temporis, or degressive switching to linear) and, for an asset taken from a bill booked on another account, posts the entry moving it to the asset account. Returns the number of schedule lines. [when state in (draft)]';

-- posts one schedule line (internal; the caller has checked rights and state)
create function accounting.asset_post_line(p_line_id bigint, p_date date default null) returns bigint language plpgsql set app.action = 'on' as $$
declare d accounting.asset_depreciation; a accounting.asset; c accounting.asset_category; s record; v_entry bigint; v_total int;
begin
  select * into d from accounting.asset_depreciation where id = p_line_id for update;
  if d.journal_entry_id is not null then return d.journal_entry_id; end if;
  select * into a from accounting.asset where id = d.asset_id;
  select * into c from accounting.asset_category where id = a.category_id;
  select * into s from accounting.asset_settings(a.id);
  select max(sequence) into v_total from accounting.asset_depreciation where asset_id = a.id;
  v_entry := accounting.post_simple_entry(a.company_id, s.journal_id,
               accounting.open_date(a.company_id, coalesce(p_date, d.date), (select type from accounting.journal where id = s.journal_id)),
               format('Depreciation %s (%s/%s)', a.name, d.sequence, v_total),
               jsonb_build_array(jsonb_build_object('account_id', c.expense_account_id, 'debit', d.amount, 'analytic_distribution', a.analytic_distribution),
                                 jsonb_build_object('account_id', c.accumulated_account_id, 'credit', d.amount)));
  update accounting.asset_depreciation set journal_entry_id = v_entry where id = d.id;
  return v_entry;
end $$;
comment on function accounting.asset_post_line(bigint, date) is 'Internal: posts one depreciation line (expense debit, accumulated depreciation credit), on its date or the first open day after the lock dates.';

create function accounting.asset_post_depreciation(p_company_id bigint default core.company_id(), p_up_to date default current_date)
returns int language plpgsql set app.action = 'on' as $$
declare r record; n int := 0; v_asset bigint; v_cnt int; v_sum numeric;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  for v_asset in select a.id from accounting.asset a where a.company_id = p_company_id and a.state = 'running'
                    and exists (select 1 from accounting.asset_depreciation d where d.asset_id = a.id and d.journal_entry_id is null and d.date <= p_up_to)
                  order by a.id for update skip locked loop
    v_cnt := 0; v_sum := 0;
    for r in select d.id, d.amount from accounting.asset_depreciation d
              where d.asset_id = v_asset and d.journal_entry_id is null and d.date <= p_up_to order by d.sequence loop
      perform accounting.asset_post_line(r.id);
      v_cnt := v_cnt + 1; v_sum := v_sum + r.amount;
    end loop;
    n := n + v_cnt;
    perform core.emit('accounting.asset.depreciation_posted', 'accounting.asset', v_asset, jsonb_build_object('entries', v_cnt, 'amount', v_sum, 'up_to', p_up_to), p_company_id);
  end loop;
  return n;
end $$;
comment on function accounting.asset_post_depreciation(bigint, date) is '@action Post every depreciation line of the company''s running assets dated on or before p_up_to (each line once: posted lines are skipped, so running it twice posts nothing new). A line that falls in a locked period is posted on the first open day. Runs monthly as the job accounting.asset_depreciation. Returns the number of entries posted.';

-- posts what is due up to p_date: the scheduled lines, and the running period charged by days up to it; later lines are dropped
create function accounting.asset_charge_to(p_asset_id bigint, p_date date) returns void language plpgsql set app.action = 'on' as $$
declare a accounting.asset; s record; d accounting.asset_depreciation; v_prev date; v_part numeric; v_dec int;
begin
  select * into a from accounting.asset where id = p_asset_id;
  select * into s from accounting.asset_settings(a.id);
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = a.company_id;
  for d in select * from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is null and date <= p_date order by sequence loop
    perform accounting.asset_post_line(d.id);
  end loop;
  select * into d from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is null order by sequence limit 1;
  if found then
    select coalesce(max(date) + 1, s.start_on) into v_prev from accounting.asset_depreciation where asset_id = a.id and sequence < d.sequence;
    if p_date >= v_prev then
      v_part := round(d.amount * (p_date - v_prev + 1) / (d.date - v_prev + 1), coalesce(v_dec, 2));
      if v_part > 0 then
        update accounting.asset_depreciation set amount = v_part, date = p_date, cumulated_amount = cumulated_amount - amount + v_part,
               book_value = book_value + amount - v_part where id = d.id;
        perform accounting.asset_post_line(d.id, p_date);
      end if;
    end if;
    delete from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is null;
  end if;
end $$;
comment on function accounting.asset_charge_to(bigint, date) is 'Internal: posts an asset''s depreciation due up to a date (the running period charged by days up to it) and drops the later lines.';

-- months of useful life left after a date
create function accounting.asset_months_left(p_asset_id bigint, p_after date) returns int language sql stable as $$
  select greatest(1, (extract(year from x.a) * 12 + extract(month from x.a) + case when extract(day from x.a) > 0 then 1 else 0 end)::int)
    from (select age((s.start_on + make_interval(months => s.duration_months))::date, p_after + 1) as a
            from accounting.asset_settings(p_asset_id) s) x
$$;
comment on function accounting.asset_months_left(bigint, date) is 'Whole months of an asset''s useful life left after a date (at least 1).';

-- a new schedule for what is left to depreciate, from p_from over p_months (linear or degressive per the asset), after the posted lines
create function accounting.asset_reschedule(p_asset_id bigint, p_from date, p_months int) returns int language plpgsql set app.action = 'on' as $$
declare a accounting.asset; s record; v_dec int; v_cum numeric; v_seq int; r record; n int := 0;
begin
  select * into a from accounting.asset where id = p_asset_id;
  select * into s from accounting.asset_settings(a.id);
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = a.company_id;
  delete from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is null;
  select coalesce(sum(amount), 0), coalesce(max(sequence), 0) into v_cum, v_seq from accounting.asset_depreciation where asset_id = a.id;
  for r in select * from accounting.depreciation_schedule(a.value - a.salvage_value - v_cum, p_from, s.method, p_months, s.degressive_rate, s.period, true, coalesce(v_dec, 2),
                                                          (select fiscal_year_end_month from core.company where id = a.company_id),
                                                          (select fiscal_year_end_day from core.company where id = a.company_id)) loop
    v_cum := v_cum + r.line_amount; n := n + 1;
    insert into accounting.asset_depreciation (asset_id, sequence, date, amount, cumulated_amount, book_value)
    values (a.id, v_seq + n, r.line_date, r.line_amount, v_cum, a.value - v_cum);
  end loop;
  return n;
end $$;
comment on function accounting.asset_reschedule(bigint, date, int) is 'Internal: replaces an asset''s unposted lines by a schedule of what is left to depreciate (value - salvage - posted), from p_from over p_months.';

-- removes the asset from the books: the price goes to the buyer's receivable, or to p_proceeds_account_id when an invoice booked it
create function accounting.asset_remove(p_asset_id bigint, p_date date, p_sale_amount numeric, p_buyer_party_id bigint, p_proceeds_account_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; s record; v_cum numeric; v_nbv numeric; v_result numeric; v_entry bigint; v_recv bigint; v_jtype text;
begin
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets can be disposed of', a.state)); end if;
  if coalesce(p_sale_amount, 0) < 0 then perform core.fail('sale_amount_negative', 'the sale amount cannot be negative', null, 'sale_amount'); end if;
  if p_date < a.acquired_on then perform core.fail('disposal_before_acquisition', 'an asset cannot be disposed of before it was acquired', null, 'date'); end if;
  select * into c from accounting.asset_category where id = a.category_id;
  select * into s from accounting.asset_settings(a.id);
  select type into v_jtype from accounting.journal where id = s.journal_id;
  perform accounting.check_lock_date(a.company_id, p_date, v_jtype);
  -- depreciation due up to the disposal date (a paused asset has none)
  if a.state = 'running' then perform accounting.asset_charge_to(a.id, p_date); end if;
  delete from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is null;
  -- the asset leaves the books; the difference between price and net book value is the gain or loss
  select coalesce(sum(amount), 0) into v_cum from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is not null;
  v_nbv := a.value - v_cum;
  v_result := coalesce(p_sale_amount, 0) - v_nbv;
  if v_result > 0 and c.gain_account_id is null or v_result < 0 and c.loss_account_id is null then
    perform core.fail('missing_account', format('the disposal makes a %s but the category has no %s account', case when v_result > 0 then 'gain' else 'loss' end, case when v_result > 0 then 'gain' else 'loss' end),
                      'Set gain_account_id and loss_account_id on the asset category.');
  end if;
  if coalesce(p_sale_amount, 0) > 0 then
    v_recv := coalesce(p_proceeds_account_id,
                       (select receivable_account_id from accounting.party_terms where party_id = core.account_holder(p_buyer_party_id) and company_id = a.company_id),
                       accounting.setting_id(a.company_id, 'receivable_account_id'));
    if v_recv is null then perform core.fail('missing_account', 'no receivable account for the sale', 'Set company setting receivable_account_id.'); end if;
  end if;
  v_entry := accounting.post_simple_entry(a.company_id, s.journal_id, p_date,
               format('%s of asset %s', case when coalesce(p_sale_amount, 0) > 0 then 'Sale' else 'Disposal' end, a.name),
               jsonb_build_array(
                 jsonb_build_object('account_id', c.accumulated_account_id, 'debit', v_cum),
                 jsonb_build_object('account_id', v_recv, 'debit', coalesce(p_sale_amount, 0), 'party_id', case when p_proceeds_account_id is null then p_buyer_party_id end,
                                    'name', case when p_proceeds_account_id is not null then 'Sale price invoiced: ' || a.name end),
                 jsonb_build_object('account_id', c.loss_account_id, 'debit', greatest(-v_result, 0), 'name', 'Loss on disposal of ' || a.name),
                 jsonb_build_object('account_id', c.asset_account_id, 'credit', a.value),
                 jsonb_build_object('account_id', c.gain_account_id, 'credit', greatest(v_result, 0), 'name', 'Gain on disposal of ' || a.name)));
  update accounting.asset set state = case when coalesce(p_sale_amount, 0) > 0 then 'sold' else 'disposed' end, disposed_on = p_date, paused_on = null,
         sale_amount = coalesce(p_sale_amount, 0), buyer_party_id = p_buyer_party_id, disposal_entry_id = v_entry where id = a.id;
  perform core.emit('accounting.asset.disposed', 'accounting.asset', a.id,
                    jsonb_build_object('name', a.name, 'sold', coalesce(p_sale_amount, 0) > 0, 'sale_amount', coalesce(p_sale_amount, 0), 'book_value', v_nbv, 'result', v_result), a.company_id);
  return v_entry;
end $$;
comment on function accounting.asset_remove(bigint, date, numeric, bigint, bigint) is 'Internal: the disposal of accounting.asset_dispose and accounting.asset_sell.';

create function accounting.asset_dispose(p_asset_id bigint, p_date date default current_date, p_sale_amount numeric default 0, p_buyer_party_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  if p_buyer_party_id is not null then perform core.require_row('core.party', p_buyer_party_id, 'read'); end if;
  return accounting.asset_remove(p_asset_id, p_date, p_sale_amount, p_buyer_party_id);
end $$;
comment on function accounting.asset_dispose(bigint, date, numeric, bigint) is '@action Dispose of or sell a running (or paused) asset on a date: posts the depreciation due (the running period charged by days up to the date), then one entry removing the gross value and the accumulated depreciation, booking the sale price on the buyer''s receivable and the gain or loss on the category accounts. To sell it with VAT, use accounting.asset_sell. Returns the disposal entry id. [when state in (running, paused)]';

create function accounting.asset_sell(p_asset_id bigint, p_buyer_party_id bigint, p_price numeric, p_date date default current_date, p_tax_ids bigint[] default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; v_acc bigint; v_journal bigint; v_inv bigint;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets can be sold', a.state)); end if;
  if coalesce(p_price, 0) <= 0 then perform core.fail('sale_amount_negative', 'a sale needs a positive price', 'Use accounting.asset_dispose to scrap an asset.', 'price'); end if;
  if p_buyer_party_id is null then perform core.fail('party_required', 'the sale needs a buyer', null, 'buyer_party_id'); end if;
  perform core.require_row('core.party', p_buyer_party_id, 'read');
  if exists (select 1 from unnest(p_tax_ids) x where not exists (select 1 from accounting.tax t where t.id = x and t.company_id = a.company_id and t.usage in ('sale', 'none'))) then
    perform core.fail('not_found', 'some taxes are not sales taxes of the asset''s company', null, 'tax_ids');
  end if;
  select * into c from accounting.asset_category where id = a.category_id;
  -- the invoice books the price on the gain account; the disposal takes it back from there, leaving only the gain or loss
  v_acc := coalesce(c.gain_account_id, c.loss_account_id);
  if v_acc is null then perform core.fail('missing_account', 'the category has no gain or loss account', 'Set gain_account_id and loss_account_id on the asset category.'); end if;
  v_journal := coalesce(accounting.setting_id(a.company_id, 'sale_journal_id'),
                        (select id from accounting.journal where company_id = a.company_id and type = 'sale' and active order by sequence, id limit 1));
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref, origin)
  values (a.company_id, v_journal, 'customer_invoice', p_buyer_party_id, p_date, p_date, 'Sale of ' || a.name, 'accounting.asset:' || a.id)
  returning id into v_inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (v_inv, 'product', 'Sale of ' || a.name, v_acc, 1, p_price, p_tax_ids);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_inv); perform core.trust_end();
  update accounting.asset set sale_invoice_id = v_inv where id = a.id;
  perform accounting.asset_remove(a.id, p_date, round((select net_total / currency_rate from accounting.journal_entry where id = v_inv), 2), p_buyer_party_id, v_acc);
  return v_inv;
end $$;
comment on function accounting.asset_sell(bigint, bigint, numeric, date, bigint[]) is '@action Sell a running (or paused) asset on a customer invoice: posts the invoice to the buyer for p_price (with p_tax_ids, else the default sale taxes) and disposes of the asset at that price (the price booked on the invoice is taken back from the gain account, so only the gain or loss stays there). Returns the invoice id. [when state in (running, paused)]';

create function accounting.asset_pause(p_asset_id bigint, p_date date default current_date) returns void language plpgsql set app.action = 'on' as $$
declare a accounting.asset;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state <> 'running' then perform core.fail('asset_not_running', format('asset is %s, only running assets are paused', a.state)); end if;
  perform accounting.asset_charge_to(a.id, p_date);
  update accounting.asset set state = 'paused', paused_on = p_date where id = a.id;
  perform core.emit('accounting.asset.paused', 'accounting.asset', a.id, jsonb_build_object('date', p_date), a.company_id);
end $$;
comment on function accounting.asset_pause(bigint, date) is '@action Stop depreciating an asset (out of use, under repair) after a date: posts what is due up to it, then nothing more until accounting.asset_resume. [when state in (running)]';

create function accounting.asset_resume(p_asset_id bigint, p_date date default current_date) returns int language plpgsql set app.action = 'on' as $$
declare a accounting.asset; s record; v_used int; n int;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state <> 'paused' then perform core.fail('asset_not_paused', format('asset is %s, only paused assets are resumed', a.state)); end if;
  if p_date <= a.paused_on then perform core.fail('period_invalid', 'an asset resumes after the day it was paused', null, 'date'); end if;
  select * into s from accounting.asset_settings(a.id);
  -- the life left when it was paused, counted from the day it resumes: the pause moves the end of life
  v_used := s.duration_months - accounting.asset_months_left(a.id, a.paused_on);
  n := accounting.asset_reschedule(a.id, p_date, greatest(s.duration_months - v_used, 1));
  update accounting.asset set state = 'running', paused_on = null where id = a.id;
  perform core.emit('accounting.asset.resumed', 'accounting.asset', a.id, jsonb_build_object('date', p_date, 'lines', n), a.company_id);
  return n;
end $$;
comment on function accounting.asset_resume(bigint, date) is '@action Start depreciating a paused asset again from a date, over the useful life it had left when it was paused (the pause moves the end of its life). Returns the number of new schedule lines. [when state in (paused)]';

create function accounting.asset_revalue(p_asset_id bigint, p_book_value numeric, p_date date default current_date, p_reason text default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; s record; v_cum numeric; v_delta numeric; v_entry bigint; v_acc bigint; v_seq int;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets are revalued', a.state)); end if;
  if p_book_value is null or p_book_value < 0 then perform core.fail('asset_value', 'the new book value cannot be negative', null, 'book_value'); end if;
  select * into c from accounting.asset_category where id = a.category_id;
  select * into s from accounting.asset_settings(a.id);
  if a.state = 'running' then perform accounting.asset_charge_to(a.id, p_date); end if;
  select coalesce(sum(amount), 0), coalesce(max(sequence), 0) into v_cum, v_seq from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is not null;
  v_delta := p_book_value - (a.value - v_cum);
  if v_delta > 0 then
    -- upward: the gross value rises, against the revaluation reserve in equity
    v_acc := accounting.setting_id(a.company_id, 'asset_revaluation_reserve_account_id');
    if v_acc is null then perform core.fail('missing_account', 'no revaluation reserve account', 'Set the company setting asset_revaluation_reserve_account_id.'); end if;
    v_entry := accounting.post_simple_entry(a.company_id, s.journal_id, accounting.open_date(a.company_id, p_date),
                 format('Revaluation of %s%s', a.name, coalesce(': ' || p_reason, '')),
                 jsonb_build_array(jsonb_build_object('account_id', c.asset_account_id, 'debit', v_delta),
                                   jsonb_build_object('account_id', v_acc, 'credit', v_delta)));
    update accounting.asset set value = value + v_delta where id = a.id;
  elsif v_delta < 0 then
    -- downward: an impairment charged to the result, on the accumulated depreciation
    v_acc := coalesce(accounting.setting_id(a.company_id, 'asset_impairment_account_id'), c.expense_account_id);
    v_entry := accounting.post_simple_entry(a.company_id, s.journal_id, accounting.open_date(a.company_id, p_date),
                 format('Impairment of %s%s', a.name, coalesce(': ' || p_reason, '')),
                 jsonb_build_array(jsonb_build_object('account_id', v_acc, 'debit', -v_delta, 'analytic_distribution', a.analytic_distribution),
                                   jsonb_build_object('account_id', c.accumulated_account_id, 'credit', -v_delta)));
    insert into accounting.asset_depreciation (asset_id, sequence, date, amount, cumulated_amount, book_value, journal_entry_id, kind)
    values (a.id, v_seq + 1, p_date, -v_delta, v_cum - v_delta, p_book_value, v_entry, 'impairment');
    update accounting.asset set salvage_value = least(salvage_value, p_book_value) where id = a.id;
  end if;
  -- what is left is depreciated over the life left
  if a.state = 'running' then perform accounting.asset_reschedule(a.id, p_date + 1, accounting.asset_months_left(a.id, p_date)); end if;
  perform core.emit('accounting.asset.revalued', 'accounting.asset', a.id, jsonb_build_object('book_value', p_book_value, 'change', v_delta, 'entry_id', v_entry), a.company_id);
  return v_entry;
end $$;
comment on function accounting.asset_revalue(bigint, numeric, date, text) is '@action Bring an asset to a new net book value on a date: posts the depreciation due, then an upward revaluation (gross value against asset_revaluation_reserve_account_id, in equity) or an impairment (asset_impairment_account_id, else the category''s expense account, against accumulated depreciation), and depreciates the new value over the life left. Returns the entry id (null when the value does not change). [when state in (running, paused)]';

create function accounting.asset_split(p_asset_id bigint, p_value numeric, p_name text default null, p_date date default current_date) returns bigint
language plpgsql set app.action = 'on' as $$
declare a accounting.asset; v_new bigint; v_f numeric; v_salvage numeric; d record; v_part numeric; v_cum_new numeric := 0; v_cum_old numeric := 0; v_months int;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id for update;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets are split', a.state)); end if;
  if p_value is null or p_value <= 0 or p_value >= a.value then
    perform core.fail('split_value', 'the part split off needs a value between zero and the asset''s gross value', null, 'value');
  end if;
  if a.state = 'running' then perform accounting.asset_charge_to(a.id, p_date); end if;
  v_f := p_value / a.value;
  v_salvage := round(a.salvage_value * v_f, 2);
  insert into accounting.asset (company_id, name, category_id, acquired_on, value, salvage_value, method, duration_months, degressive_rate, party_id,
                                analytic_distribution, state, paused_on, note)
  values (a.company_id, coalesce(p_name, a.name || ' (part)'), a.category_id, a.acquired_on, p_value, v_salvage, a.method, a.duration_months, a.degressive_rate,
          a.party_id, a.analytic_distribution, a.state, a.paused_on, format('Split from %s on %s', a.name, p_date))
  returning id into v_new;
  -- its share of each posted charge, on the same entries: the books do not move, the register splits (shares follow the
  -- running total, so the part split off carries exactly its share of what was depreciated)
  for d in select * from accounting.asset_depreciation where asset_id = a.id and journal_entry_id is not null order by sequence loop
    v_cum_old := v_cum_old + d.amount;
    v_part := round(v_cum_old * v_f, 2) - v_cum_new;
    v_cum_new := v_cum_new + v_part;
    update accounting.asset_depreciation set amount = amount - v_part where id = d.id;
    insert into accounting.asset_depreciation (asset_id, sequence, date, amount, cumulated_amount, book_value, journal_entry_id, kind)
    values (v_new, d.sequence, d.date, v_part, v_cum_new, p_value - v_cum_new, d.journal_entry_id, d.kind);
  end loop;
  update accounting.asset set value = value - p_value, salvage_value = salvage_value - v_salvage where id = a.id;
  update accounting.asset_depreciation x set cumulated_amount = s.cum, book_value = (select value from accounting.asset where id = a.id) - s.cum
    from (select id, sum(amount) over (order by sequence) as cum from accounting.asset_depreciation where asset_id = a.id) s where s.id = x.id;
  if a.state = 'running' then
    v_months := accounting.asset_months_left(a.id, p_date);
    perform accounting.asset_reschedule(a.id, p_date + 1, v_months);
    perform accounting.asset_reschedule(v_new, p_date + 1, v_months);
  end if;
  perform core.emit('accounting.asset.split', 'accounting.asset', a.id, jsonb_build_object('new_asset_id', v_new, 'value', p_value), a.company_id);
  return v_new;
end $$;
comment on function accounting.asset_split(bigint, numeric, text, date) is '@action Split part of an asset off as a new asset on a date (one of several machines bought together, sold or scrapped separately): the new asset takes p_value of the gross value and the same share of the salvage value and of each posted charge, and both are depreciated over the life left. No entry: the books do not change, the register does. Returns the new asset id. [when state in (running, paused)]';

create function accounting.asset_from_bill_line(p_journal_line_id bigint, p_category_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare l accounting.journal_line; m accounting.journal_entry; c accounting.asset_category; v_id bigint;
begin
  select * into l from accounting.journal_line where id = p_journal_line_id;
  if not found then perform core.fail('not_found', format('journal line %s not found', p_journal_line_id)); end if;
  perform core.require_row('accounting.journal_entry', l.journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = l.journal_entry_id;
  if m.type <> 'vendor_bill' or m.state <> 'posted' or l.kind <> 'product' then
    perform core.fail('not_a_bill_line', 'assets are created from product lines of posted vendor bills', 'Post the bill first.', 'journal_line_id');
  end if;
  if l.debit <= 0 then perform core.fail('asset_value', 'the bill line has no positive amount', null, 'journal_line_id'); end if;
  if exists (select 1 from accounting.asset where journal_line_id = l.id) then
    perform core.fail('asset_exists', 'an asset was already created from this bill line');
  end if;
  select * into c from accounting.asset_category where id = p_category_id and company_id = m.company_id and active;
  if not found then perform core.fail('not_found', format('asset category %s not found in the bill''s company', p_category_id), null, 'category_id'); end if;
  insert into accounting.asset (company_id, name, category_id, acquired_on, value, party_id, journal_line_id, analytic_distribution)
  values (m.company_id, coalesce(nullif(l.name, ''), m.ref, m.name), c.id, coalesce(m.invoiced_on, m.date), l.debit, m.party_id, l.id, l.analytic_distribution)
  returning id into v_id;
  perform core.emit('accounting.asset.created', 'accounting.asset', v_id, jsonb_build_object('journal_line_id', l.id, 'bill', m.name), m.company_id);
  return v_id;
end $$;
comment on function accounting.asset_from_bill_line(bigint, bigint) is '@action Create a draft asset from a product line of a posted vendor bill: name, vendor, acquisition date (invoice date), gross value (the line''s amount before tax, in company currency) and analytic split come from the line. Confirm it with accounting.asset_confirm. Returns the asset id.';

create function accounting.asset_register(p_company_id bigint default core.company_id(), p_as_of date default current_date)
returns table (level text, category_id bigint, category_name text, asset_id bigint, asset_name text, state text, acquired_on date,
               gross_value numeric, accumulated_depreciation numeric, book_value numeric)
language sql stable as $$
  with x as (
    select a.id, a.name, a.state, a.acquired_on, a.category_id, c.name as category_name, a.value,
           coalesce((select sum(d.amount) from accounting.asset_depreciation d join accounting.journal_entry m on m.id = d.journal_entry_id
                      where d.asset_id = a.id and m.state = 'posted' and m.date <= p_as_of), 0) as accumulated
      from accounting.asset a join accounting.asset_category c on c.id = a.category_id
     where a.company_id = p_company_id and a.state <> 'draft' and a.acquired_on <= p_as_of
       and (a.disposed_on is null or a.disposed_on > p_as_of))
  select case when grouping(x.category_id) = 1 then 'total' when grouping(x.id) = 1 then 'category' else 'asset' end,
         x.category_id, case when grouping(x.category_id) = 0 then min(x.category_name) end, x.id,
         case when grouping(x.id) = 0 then min(x.name) end, case when grouping(x.id) = 0 then min(x.state) end, case when grouping(x.id) = 0 then min(x.acquired_on) end,
         sum(x.value), sum(x.accumulated), sum(x.value - x.accumulated)
    from x
   group by rollup (x.category_id, x.id)
   order by grouping(x.category_id), min(x.category_name), grouping(x.id), min(x.name)
$$;
comment on function accounting.asset_register(bigint, date) is '@action Fixed-asset register at a date: gross value, accumulated depreciation (posted) and net book value per asset (level asset), per category (level category) and in total (level total). Assets disposed of on or before the date are left out. Read-only.';

-- =====================================================================
-- Deferrals: prepaid expenses and deferred revenue
-- =====================================================================
create table accounting.deferral (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  kind       text not null check (kind in ('expense','revenue')),
  journal_line_id bigint references accounting.journal_line,
  amount     numeric(16,2) not null check (amount > 0),
  start_on   date not null,
  end_on     date not null,
  deferral_account_id    bigint not null references accounting.account,
  recognition_account_id bigint not null references accounting.account,
  journal_id bigint references accounting.journal,
  party_id   bigint references core.party,
  analytic_distribution jsonb,
  transfer_entry_id bigint references accounting.journal_entry,
  state      text not null default 'draft' check (state in ('draft','running','done')),
  check (end_on >= start_on),
  spread     text not null default 'days' check (spread in ('days','months'))
);
comment on table accounting.deferral is 'A prepaid expense (kind expense) or deferred revenue (kind revenue): the amount of a bill or invoice line parked on a balance-sheet account and recognised month by month between start_on and end_on, by days or in equal months. Created by accounting.deferral_from_line. | flags: audited';
comment on column accounting.deferral.spread is 'How the amount is spread over the months: days (each month in proportion to its days inside the period) or months (an equal amount for every month the period touches).';
comment on column accounting.deferral.journal_line_id is 'Bill or invoice line that was deferred.';
comment on column accounting.deferral.deferral_account_id is 'Balance-sheet account holding the deferred amount (prepaid expenses, or deferred income).';
comment on column accounting.deferral.recognition_account_id is 'Expense or income account the amount is recognised on: the source line''s account.';
comment on column accounting.deferral.transfer_entry_id is 'Entry moving the amount from the source account to the deferral account (server set).';
comment on column accounting.deferral.state is '[action-only] draft -> running (accounting.deferral_from_line) -> done once every line is posted.';
comment on column accounting.deferral.company_id is 'Company of the deferred line (default: the request''s company).';
comment on column accounting.deferral.name is 'Name of the deferral, taken from the source line''s label (else the document''s reference); the recognition entries are named after it.';
comment on column accounting.deferral.kind is 'expense: a prepaid expense (the deferred line was a debit); revenue: deferred revenue (a credit). Decided from the line by accounting.deferral_from_line.';
comment on column accounting.deferral.amount is 'Amount deferred, in company currency: the line''s balance without tax, recognised in full by the schedule lines.';
comment on column accounting.deferral.start_on is 'First day of the period the amount covers; recognition starts in this month.';
comment on column accounting.deferral.end_on is 'Last day of the period (on or after start_on); the last recognition line is dated here.';
comment on column accounting.deferral.journal_id is 'Journal of the transfer and recognition entries: the company''s miscellaneous journal (setting misc_journal_id).';
comment on column accounting.deferral.party_id is 'Customer or vendor of the source line, carried on every entry of the deferral.';
comment on column accounting.deferral.analytic_distribution is 'Analytic split carried by each recognition entry, {"<analytic_account_id>": percent}; copied from the source line and still editable.';
create unique index deferral_journal_line_uq on accounting.deferral (journal_line_id) where journal_line_id is not null;

create table accounting.deferral_line (
  like core._base including all,
  deferral_id bigint not null references accounting.deferral on delete cascade,
  sequence   int not null,
  date       date not null,
  amount     numeric(16,2) not null,
  journal_entry_id bigint references accounting.journal_entry,
  unique (deferral_id, sequence)
);
comment on table accounting.deferral_line is 'One month of a deferral''s recognition, posted by accounting.deferral_post. Written by the deferral actions only.';
comment on column accounting.deferral_line.date is 'Recognition date: the end of the month, or the deferral end date in its last month.';
comment on column accounting.deferral_line.journal_entry_id is 'Posted recognition entry; NULL = not posted yet (server set).';
comment on column accounting.deferral_line.deferral_id is 'Deferral the line belongs to.';
comment on column accounting.deferral_line.sequence is 'Position of the line in the schedule (1 = first month), unique per deferral.';
comment on column accounting.deferral_line.amount is 'Share recognised by this line, in company currency; the last line takes the remainder so the lines add up to the deferral amount.';
create index on accounting.deferral_line (date) where journal_entry_id is null;
create trigger deferral_line_written_by_actions before insert or update or delete on accounting.deferral_line for each row
  execute function accounting.written_by_actions('Recognition lines are scheduled by accounting.deferral_from_line and posted by accounting.deferral_post.');

-- a running deferral keeps what its entries are built from: outside an action only its name and analytic split change
create function accounting.deferral_before_update() returns trigger language plpgsql as $$
declare v_free constant text[] := '{name,analytic_distribution,extra,updated_at,updated_by,search_vector}';
begin
  if old.state <> 'draft' and not core.in_action() and not core.is_maintenance()
     and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('deferral_running', format('a %s deferral keeps its amount, accounts and period', old.state), 'Only its name and analytic split change.');
  end if;
  return new;
end $$;
create trigger deferral_before_update before update on accounting.deferral for each row execute function accounting.deferral_before_update();

insert into core.search_field (entity, field, weight, position) values ('accounting.deferral', 'name', 'A', 1);

create function accounting.deferral_from_line(p_journal_line_id bigint, p_start date, p_end date, p_deferral_account_id bigint default null, p_spread text default 'days')
returns bigint language plpgsql set app.action = 'on' as $$
declare l accounting.journal_line; m accounting.journal_entry; acc accounting.account; v_kind text; v_amount numeric; v_def bigint; v_journal bigint;
        v_id bigint; v_dec int; v_days int; v_m date; v_seg_start date; v_seg_end date; v_amt numeric; v_rest numeric; n int := 0; v_months int;
begin
  if coalesce(p_spread, 'days') not in ('days', 'months') then perform core.fail('spread_unknown', format('unknown spread %s', p_spread), 'Use days or months.', 'spread'); end if;
  select * into l from accounting.journal_line where id = p_journal_line_id;
  if not found then perform core.fail('not_found', format('journal line %s not found', p_journal_line_id)); end if;
  perform core.require_row('accounting.journal_entry', l.journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = l.journal_entry_id;
  select * into acc from accounting.account where id = l.account_id;
  if m.state <> 'posted' or l.kind not in ('product','entry') or l.debit = l.credit then
    perform core.fail('line_not_deferrable', 'only amount lines of posted entries can be deferred', 'Post the bill or invoice first.', 'journal_line_id');
  end if;
  if acc.is_reconcilable or acc.type in ('receivable','payable','liquidity','credit_card') then
    perform core.fail('line_not_deferrable', 'receivable, payable and liquidity lines cannot be deferred', 'Pick the expense or income line.', 'journal_line_id');
  end if;
  if p_start is null or p_end is null or p_end < p_start then
    perform core.fail('period_invalid', 'the deferral needs a start date on or before its end date', null, 'end');
  end if;
  if exists (select 1 from accounting.deferral where journal_line_id = l.id) then
    perform core.fail('deferral_exists', 'this line is already deferred');
  end if;
  v_kind := case when l.debit > 0 then 'expense' else 'revenue' end;
  v_amount := abs(l.debit - l.credit);
  v_def := coalesce(p_deferral_account_id, accounting.setting_id(m.company_id, case v_kind when 'expense' then 'deferred_expense_account_id' else 'deferred_revenue_account_id' end));
  if v_def is null then
    perform core.fail('missing_account', 'no deferral account given or configured',
                      'Pass deferral_account_id, or set company setting deferred_expense_account_id / deferred_revenue_account_id.', 'deferral_account_id');
  end if;
  if not exists (select 1 from accounting.account where id = v_def and company_id = m.company_id and active) then
    perform core.fail('not_found', format('account %s not found in the company', v_def), null, 'deferral_account_id');
  end if;
  v_journal := accounting.setting_id(m.company_id, 'misc_journal_id');
  if v_journal is null then perform core.fail('missing_journal', 'no miscellaneous journal configured', 'Set company setting misc_journal_id.'); end if;
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = m.company_id;
  insert into accounting.deferral (company_id, name, kind, journal_line_id, amount, start_on, end_on, deferral_account_id, recognition_account_id,
                                   journal_id, party_id, analytic_distribution, spread)
  values (m.company_id, coalesce(nullif(l.name, ''), m.ref, m.name), v_kind, l.id, v_amount, p_start, p_end, v_def, l.account_id,
          v_journal, l.party_id, l.analytic_distribution, coalesce(p_spread, 'days'))
  returning id into v_id;
  -- the amount leaves the expense/income account for the balance sheet
  update accounting.deferral set state = 'running', transfer_entry_id = accounting.post_simple_entry(m.company_id, v_journal,
           accounting.open_date(m.company_id, l.date), 'Deferral: ' || coalesce(nullif(l.name, ''), m.name),
           jsonb_build_array(jsonb_build_object('account_id', v_def, 'debit', case v_kind when 'expense' then v_amount else 0 end,
                                                'credit', case v_kind when 'revenue' then v_amount else 0 end, 'party_id', l.party_id),
                             jsonb_build_object('account_id', l.account_id, 'debit', case v_kind when 'revenue' then v_amount else 0 end,
                                                'credit', case v_kind when 'expense' then v_amount else 0 end, 'party_id', l.party_id,
                                                'analytic_distribution', l.analytic_distribution)))
   where id = v_id;
  -- recognition month by month, in proportion to the days of each month inside the period, or equally per month
  v_days := p_end - p_start + 1; v_rest := v_amount; v_m := date_trunc('month', p_start)::date;
  v_months := (extract(year from p_end) * 12 + extract(month from p_end) - extract(year from p_start) * 12 - extract(month from p_start))::int + 1;
  while v_m <= p_end loop
    v_seg_start := greatest(v_m, p_start); v_seg_end := least(accounting.month_end(v_m), p_end);
    v_amt := case when v_seg_end = p_end then v_rest
                  when p_spread = 'months' then round(v_amount / v_months, coalesce(v_dec, 2))
                  else round(v_amount * (v_seg_end - v_seg_start + 1) / v_days, coalesce(v_dec, 2)) end;
    n := n + 1;
    insert into accounting.deferral_line (deferral_id, sequence, date, amount) values (v_id, n, v_seg_end, v_amt);
    v_rest := v_rest - v_amt; v_m := (v_m + interval '1 month')::date;
  end loop;
  perform core.emit('accounting.deferral.created', 'accounting.deferral', v_id, jsonb_build_object('kind', v_kind, 'amount', v_amount, 'lines', n), m.company_id);
  return v_id;
end $$;
comment on function accounting.deferral_from_line(bigint, date, date, bigint, text) is '@action Defer a posted expense line (prepaid expense) or income line (deferred revenue): posts the move of its amount to the deferral account (given, else company setting deferred_expense_account_id / deferred_revenue_account_id) and schedules monthly recognition between p_start and p_end, by days (p_spread days, the default) or in equal months (months). Post the recognition with accounting.deferral_post. Returns the deferral id.';

create function accounting.deferral_post(p_company_id bigint default core.company_id(), p_up_to date default current_date)
returns int language plpgsql set app.action = 'on' as $$
declare f accounting.deferral; r record; n int := 0; v_cnt int; v_total int;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  for f in select * from accounting.deferral d where d.company_id = p_company_id and d.state = 'running'
              and exists (select 1 from accounting.deferral_line x where x.deferral_id = d.id and x.journal_entry_id is null and x.date <= p_up_to)
            order by d.id for update skip locked loop
    v_cnt := 0;
    select max(sequence) into v_total from accounting.deferral_line where deferral_id = f.id;
    for r in select * from accounting.deferral_line where deferral_id = f.id and journal_entry_id is null and date <= p_up_to order by sequence for update loop
      update accounting.deferral_line set journal_entry_id = accounting.post_simple_entry(f.company_id, f.journal_id,
               accounting.open_date(f.company_id, r.date), format('Deferral %s (%s/%s)', f.name, r.sequence, v_total),
               jsonb_build_array(jsonb_build_object('account_id', f.recognition_account_id, 'debit', case f.kind when 'expense' then r.amount else 0 end,
                                                    'credit', case f.kind when 'revenue' then r.amount else 0 end, 'party_id', f.party_id,
                                                    'analytic_distribution', f.analytic_distribution),
                                 jsonb_build_object('account_id', f.deferral_account_id, 'debit', case f.kind when 'revenue' then r.amount else 0 end,
                                                    'credit', case f.kind when 'expense' then r.amount else 0 end, 'party_id', f.party_id)))
       where id = r.id;
      v_cnt := v_cnt + 1;
    end loop;
    n := n + v_cnt;
    if not exists (select 1 from accounting.deferral_line where deferral_id = f.id and journal_entry_id is null) then
      update accounting.deferral set state = 'done' where id = f.id;
    end if;
    perform core.emit('accounting.deferral.recognised', 'accounting.deferral', f.id, jsonb_build_object('entries', v_cnt, 'up_to', p_up_to), f.company_id);
  end loop;
  return n;
end $$;
comment on function accounting.deferral_post(bigint, date) is '@action Post every deferral recognition line of the company dated on or before p_up_to (each once; a line in a locked period is posted on the first open day). Deferrals fully recognised become done. Runs as the job accounting.deferral_recognition. Returns the number of entries posted.';

-- =====================================================================
-- Leases (IFRS 16): a right-of-use asset and a lease liability at the present value of the payments; each period the
-- liability accrues interest and the payment reduces it, the asset depreciates over the lease term.
-- =====================================================================
create table accounting.lease (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  party_id   bigint not null references core.party,
  start_on   date not null,
  months     int not null check (months > 0),
  payment    numeric(16,2) not null check (payment > 0),
  in_advance boolean not null default true,
  rate       numeric not null default 0 check (rate >= 0),
  asset_category_id bigint not null references accounting.asset_category,
  liability_account_id bigint references accounting.account,
  interest_account_id bigint references accounting.account,
  invoiced   boolean not null default false,
  state      text not null default 'draft' check (state in ('draft','running','ended')),
  initial_value numeric(16,2),
  asset_id   bigint references accounting.asset,
  recognition_entry_id bigint references accounting.journal_entry,
  note       text
);
comment on table accounting.lease is 'A lease (IFRS 16) of an asset from a lessor: monthly payments over a term, discounted at the rate implicit in the lease (or the incremental borrowing rate). accounting.lease_confirm recognises the right-of-use asset (an accounting.asset of asset_category_id, depreciated over the term) and the lease liability; accounting.lease_post books each period. | flags: audited';
comment on column accounting.lease.payment is 'Payment per month, without VAT.';
comment on column accounting.lease.in_advance is 'Payments at the start of each month (true) or at its end.';
comment on column accounting.lease.rate is 'Annual discount rate in percent.';
comment on column accounting.lease.liability_account_id is 'Lease liability account (default: company setting lease_liability_account_id).';
comment on column accounting.lease.interest_account_id is 'Interest expense account (default: company setting lease_interest_account_id).';
comment on column accounting.lease.invoiced is 'The lessor sends invoices (book them on the lease liability account): each period then books only the interest. Otherwise each period also books the payment owed to the lessor.';
comment on column accounting.lease.state is '[action-only] draft -> running (accounting.lease_confirm) -> ended once every period is booked.';
comment on column accounting.lease.initial_value is 'Present value of the payments: the right-of-use asset and the lease liability at the start (server set).';
comment on column accounting.lease.company_id is 'Company that is the lessee (default: the request''s company).';
comment on column accounting.lease.name is 'Name of the lease (e.g. Delivery van); the right-of-use asset and the entries are named after it.';
comment on column accounting.lease.party_id is 'The lessor: the party the payments are owed to.';
comment on column accounting.lease.start_on is 'Commencement date: the right-of-use asset is recognised and depreciated from here, and the first payment falls on it when payments are in advance.';
comment on column accounting.lease.months is 'Lease term in months: the number of payments and the depreciation life of the right-of-use asset.';
comment on column accounting.lease.asset_category_id is 'Asset category of the right-of-use asset created at confirmation (its accounts and journal); the asset is depreciated linearly over the term whatever the category''s method.';
comment on column accounting.lease.asset_id is 'The right-of-use asset, created and started by accounting.lease_confirm.';
comment on column accounting.lease.recognition_entry_id is 'Entry posted by accounting.lease_confirm: the right-of-use asset against the lease liability, at the present value of the payments.';
comment on column accounting.lease.note is 'Free note (contract reference, options, index clause ...).';

create table accounting.lease_line (
  like core._base including all,
  lease_id   bigint not null references accounting.lease on delete cascade,
  sequence   int not null,
  date       date not null,
  payment    numeric(16,2) not null,
  interest   numeric(16,2) not null,
  principal  numeric(16,2) not null,
  liability_after numeric(16,2) not null,
  journal_entry_id bigint references accounting.journal_entry,
  unique (lease_id, sequence)
);
comment on table accounting.lease_line is 'One month of a lease: the payment, the interest accrued on the liability and the principal repaid, posted by accounting.lease_post. Written by the lease actions only.';
comment on column accounting.lease_line.lease_id is 'Lease the month belongs to.';
comment on column accounting.lease_line.sequence is 'Month number within the term (1 = first), unique per lease.';
comment on column accounting.lease_line.date is 'Payment date of the month: the start date plus whole months when payments are in advance, else the last day of each month. The entry is dated here or on the first open day after it.';
comment on column accounting.lease_line.payment is 'Monthly payment in company currency: interest plus principal (the last month absorbs the rounding).';
comment on column accounting.lease_line.interest is 'Interest accrued on the liability for the month at the lease rate; 0 for the first payment when payments are in advance.';
comment on column accounting.lease_line.principal is 'Part of the payment that repays the lease liability.';
comment on column accounting.lease_line.liability_after is 'Lease liability remaining after this payment; 0 on the last line.';
comment on column accounting.lease_line.journal_entry_id is 'Posted entry of the month (the interest, and the payment owed to the lessor unless the lessor invoices); NULL = not posted yet (accounting.lease_post).';
create trigger lease_line_written_by_actions before insert or update or delete on accounting.lease_line for each row
  execute function accounting.written_by_actions('The schedule is built by accounting.lease_confirm and posted by accounting.lease_post.');

create function accounting.lease_confirm(p_lease_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare l accounting.lease; c accounting.asset_category; r numeric; v_pv numeric := 0; v_liab numeric; v_int numeric; v_prin numeric; k int;
        v_acc bigint; v_journal bigint; v_asset bigint; v_entry bigint; v_date date;
begin
  perform core.require_row('accounting.lease', p_lease_id, 'write');
  select * into l from accounting.lease where id = p_lease_id for update;
  if l.state <> 'draft' then perform core.fail('lease_not_draft', format('lease is %s', l.state)); end if;
  select * into c from accounting.asset_category where id = l.asset_category_id and company_id = l.company_id;
  if not found then perform core.fail('not_found', 'asset category not found in the lease''s company', null, 'asset_category_id'); end if;
  v_acc := coalesce(l.liability_account_id, accounting.setting_id(l.company_id, 'lease_liability_account_id'));
  if v_acc is null or coalesce(l.interest_account_id, accounting.setting_id(l.company_id, 'lease_interest_account_id')) is null then
    perform core.fail('missing_account', 'the lease liability or interest account is not configured',
                      'Set liability_account_id and interest_account_id on the lease, or the company settings lease_liability_account_id and lease_interest_account_id.');
  end if;
  r := l.rate / 1200.0;
  -- present value of the payments
  for k in 1..l.months loop
    v_pv := v_pv + l.payment / power(1 + r, case when l.in_advance then k - 1 else k end);
  end loop;
  v_pv := round(v_pv, 2);
  -- the schedule: each month the liability accrues interest and the payment repays it; the last month takes what is left
  delete from accounting.lease_line where lease_id = l.id;
  v_liab := v_pv;
  for k in 1..l.months loop
    v_date := case when l.in_advance then (l.start_on + make_interval(months => k - 1))::date else (l.start_on + make_interval(months => k))::date - 1 end;
    v_int := case when l.in_advance and k = 1 then 0
                  when l.in_advance then round((v_liab) * r, 2)
                  else round(v_liab * r, 2) end;
    v_prin := case when k = l.months then v_liab else l.payment - v_int end;
    v_liab := v_liab - v_prin;
    insert into accounting.lease_line (lease_id, sequence, date, payment, interest, principal, liability_after)
    values (l.id, k, v_date, v_prin + v_int, v_int, v_prin, v_liab);
  end loop;
  -- the right-of-use asset, depreciated over the term, and the liability
  insert into accounting.asset (company_id, name, category_id, acquired_on, value, method, duration_months, party_id, note)
  values (l.company_id, 'Right of use: ' || l.name, c.id, l.start_on, v_pv, 'linear', l.months, l.party_id, 'Lease ' || l.name)
  returning id into v_asset;
  perform core.trust_begin(); perform accounting.asset_confirm(v_asset); perform core.trust_end();
  v_journal := coalesce(c.journal_id, accounting.setting_id(l.company_id, 'misc_journal_id'));
  v_entry := accounting.post_simple_entry(l.company_id, v_journal, accounting.open_date(l.company_id, l.start_on), 'Lease ' || l.name || ': right of use',
               jsonb_build_array(jsonb_build_object('account_id', c.asset_account_id, 'debit', v_pv, 'party_id', l.party_id),
                                 jsonb_build_object('account_id', v_acc, 'credit', v_pv, 'party_id', l.party_id)));
  update accounting.lease set state = 'running', initial_value = v_pv, asset_id = v_asset, recognition_entry_id = v_entry,
         liability_account_id = v_acc, interest_account_id = coalesce(l.interest_account_id, accounting.setting_id(l.company_id, 'lease_interest_account_id'))
   where id = l.id;
  perform core.emit('accounting.lease.confirmed', 'accounting.lease', l.id, jsonb_build_object('value', v_pv, 'asset_id', v_asset), l.company_id);
  return l.months;
end $$;
comment on function accounting.lease_confirm(bigint) is '@action Start a draft lease: computes the present value of its payments at its rate, builds the monthly schedule (interest on the liability, principal repaid, the last month taking the rounding), creates and starts the right-of-use asset (depreciated linearly over the term by the asset module) and posts the recognition: asset against lease liability. Returns the number of months. [when state in (draft)]';

create function accounting.lease_post(p_company_id bigint default core.company_id(), p_up_to date default current_date) returns int language plpgsql set app.action = 'on' as $$
declare l accounting.lease; d accounting.lease_line; n int := 0; v_payable bigint; v_lines jsonb;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  for l in select * from accounting.lease where company_id = p_company_id and state = 'running' order by id for update skip locked loop
    v_payable := coalesce((select payable_account_id from accounting.party_terms where party_id = core.account_holder(l.party_id) and company_id = l.company_id),
                          accounting.setting_id(l.company_id, 'payable_account_id'));
    for d in select * from accounting.lease_line where lease_id = l.id and journal_entry_id is null and date <= p_up_to order by sequence loop
      v_lines := jsonb_build_array(jsonb_build_object('account_id', l.interest_account_id, 'debit', d.interest, 'name', 'Interest ' || l.name),
                                   jsonb_build_object('account_id', l.liability_account_id, 'credit', d.interest, 'party_id', l.party_id, 'name', 'Interest ' || l.name));
      if not l.invoiced then
        v_lines := v_lines || jsonb_build_array(
          jsonb_build_object('account_id', l.liability_account_id, 'debit', d.payment, 'party_id', l.party_id, 'name', 'Payment ' || l.name),
          jsonb_build_object('account_id', v_payable, 'credit', d.payment, 'party_id', l.party_id, 'name', 'Payment ' || l.name));
      end if;
      update accounting.lease_line set journal_entry_id = accounting.post_simple_entry(l.company_id, accounting.setting_id(l.company_id, 'misc_journal_id'),
               accounting.open_date(l.company_id, d.date), format('Lease %s (%s/%s)', l.name, d.sequence, l.months), v_lines)
       where id = d.id;
      n := n + 1;
    end loop;
    if not exists (select 1 from accounting.lease_line where lease_id = l.id and journal_entry_id is null) then
      update accounting.lease set state = 'ended' where id = l.id;
    end if;
  end loop;
  return n;
end $$;
comment on function accounting.lease_post(bigint, date) is '@action Post every lease month of the company dated on or before p_up_to: the interest (interest account against the lease liability) and, unless the lessor invoices, the payment owed to the lessor (lease liability against its payable). A month in a locked period is posted on the first open day. Runs monthly as the job accounting.lease_posting. Returns the number of months posted.';

create function accounting.lease_job() returns int language plpgsql as $$
declare c bigint; n int := 0;
begin
  for c in select distinct company_id from accounting.lease where state = 'running' loop
    perform core.trust_begin(); n := n + accounting.lease_post(c, current_date); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.lease_job() is 'Job: posts the lease months due in every company. Returns the number posted.';
insert into core.job (name, command, schedule, next_run_at) values
 ('accounting.lease_posting', 'select accounting.lease_job()', '1 month', date_trunc('month', now()) + interval '1 month');

-- =====================================================================
-- Provisions (IAS 37): a liability of uncertain timing or amount (a lawsuit, warranties, a restructuring), recognised,
-- adjusted at each closing, used when it is settled and released when no longer needed.
-- =====================================================================
create table accounting.provision (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  kind       text,
  party_id   bigint references core.party,
  liability_account_id bigint not null references accounting.account,
  expense_account_id   bigint not null references accounting.account,
  release_account_id   bigint references accounting.account,
  amount     numeric(16,2) not null default 0,
  state      text not null default 'open' check (state in ('open','settled')),
  expected_on date,
  note       text
);
comment on table accounting.provision is 'A provision (IAS 37): a present obligation of uncertain timing or amount, carried at the best estimate of what it will cost. Recognised by accounting.provision_recognise, adjusted by accounting.provision_adjust, used by accounting.provision_use. | flags: audited';
comment on column accounting.provision.amount is '[action-only] The amount carried now.';
comment on column accounting.provision.state is '[action-only] open -> settled once nothing is left.';
comment on column accounting.provision.release_account_id is 'Account credited when the provision falls (default: company setting provision_release_account_id, else the expense account).';
comment on column accounting.provision.company_id is 'Company carrying the obligation (default: the request''s company).';
comment on column accounting.provision.name is 'Name of the provision (e.g. Warranty claims 2027); the entries are named after it.';
comment on column accounting.provision.kind is 'Free category of the obligation (lawsuit, warranties, restructuring, onerous contract ...), as given to accounting.provision_recognise; NULL = unclassified.';
comment on column accounting.provision.party_id is 'Counterparty of the obligation when there is one (the claimant, the customer under warranty); carried on the entries.';
comment on column accounting.provision.liability_account_id is 'Balance-sheet account carrying the provision (default: company setting provision_liability_account_id).';
comment on column accounting.provision.expense_account_id is 'Expense account charged when the provision is recognised or increased (default: company setting provision_expense_account_id).';
comment on column accounting.provision.expected_on is 'Date the obligation is expected to be settled, as estimated; NULL = unknown.';
comment on column accounting.provision.note is 'Free note (the facts behind the estimate, references to the file).';

create table accounting.provision_movement (
  like core._base including all,
  provision_id bigint not null references accounting.provision on delete cascade,
  date       date not null,
  kind       text not null check (kind in ('recognised','increased','released','used')),
  amount     numeric(16,2) not null,
  journal_entry_id bigint references accounting.journal_entry,
  note       text
);
comment on table accounting.provision_movement is 'A change in a provision: recognised, increased, released (no longer needed) or used (the obligation paid), with its entry. Written by the provision actions only.';
comment on column accounting.provision_movement.provision_id is 'Provision the movement changes.';
comment on column accounting.provision_movement.date is 'Date of the movement; the entry is dated here or on the first open day after it.';
comment on column accounting.provision_movement.kind is 'recognised: the first booking of the provision; increased: a higher estimate; released: a lower estimate, the surplus no longer needed; used: the obligation paid against the provision.';
comment on column accounting.provision_movement.amount is 'Amount of the movement, always positive, in company currency; recognised and increased raise the provision, released and used lower it.';
comment on column accounting.provision_movement.journal_entry_id is 'Posted entry of the movement: the expense or release account against the liability account, or the account paid from when used.';
comment on column accounting.provision_movement.note is 'Reason given with the adjustment or use (p_note), also quoted in the entry reference.';
create trigger provision_movement_written_by_actions before insert or update or delete on accounting.provision_movement for each row
  execute function accounting.written_by_actions('Use accounting.provision_recognise, provision_adjust or provision_use.');

create function accounting.provision_book(p_provision_id bigint, p_kind text, p_amount numeric, p_date date, p_counter_account_id bigint, p_note text)
returns bigint language plpgsql set app.action = 'on' as $$
declare v accounting.provision; v_entry bigint; v_other bigint;
begin
  select * into v from accounting.provision where id = p_provision_id for update;
  v_other := case p_kind when 'released' then coalesce(v.release_account_id, accounting.setting_id(v.company_id, 'provision_release_account_id'), v.expense_account_id)
                         when 'used' then p_counter_account_id else v.expense_account_id end;
  v_entry := accounting.post_simple_entry(v.company_id, accounting.setting_id(v.company_id, 'misc_journal_id'), accounting.open_date(v.company_id, p_date),
               format('Provision %s: %s%s', v.name, p_kind, coalesce(' (' || p_note || ')', '')),
               case when p_kind in ('recognised', 'increased')
                    then jsonb_build_array(jsonb_build_object('account_id', v_other, 'debit', p_amount, 'party_id', v.party_id),
                                           jsonb_build_object('account_id', v.liability_account_id, 'credit', p_amount, 'party_id', v.party_id))
                    else jsonb_build_array(jsonb_build_object('account_id', v.liability_account_id, 'debit', p_amount, 'party_id', v.party_id),
                                           jsonb_build_object('account_id', v_other, 'credit', p_amount, 'party_id', v.party_id)) end);
  insert into accounting.provision_movement (provision_id, date, kind, amount, journal_entry_id, note) values (v.id, p_date, p_kind, p_amount, v_entry, p_note);
  update accounting.provision set amount = amount + case when p_kind in ('recognised', 'increased') then p_amount else -p_amount end,
         state = case when amount + case when p_kind in ('recognised', 'increased') then p_amount else -p_amount end = 0 then 'settled' else 'open' end
   where id = v.id;
  perform core.emit('accounting.provision.' || p_kind, 'accounting.provision', v.id, jsonb_build_object('amount', p_amount, 'entry_id', v_entry), v.company_id);
  return v_entry;
end $$;
comment on function accounting.provision_book(bigint, text, numeric, date, bigint, text) is 'Internal: posts one provision movement and updates the amount carried.';

create function accounting.provision_recognise(p_company_id bigint, p_name text, p_amount numeric, p_date date default current_date,
                                               p_liability_account_id bigint default null, p_expense_account_id bigint default null,
                                               p_party_id bigint default null, p_kind text default null, p_expected_on date default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_id bigint; v_liab bigint; v_exp bigint;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if coalesce(p_amount, 0) <= 0 then perform core.fail('provision_amount', 'a provision needs a positive amount', null, 'amount'); end if;
  v_liab := coalesce(p_liability_account_id, accounting.setting_id(p_company_id, 'provision_liability_account_id'));
  v_exp := coalesce(p_expense_account_id, accounting.setting_id(p_company_id, 'provision_expense_account_id'));
  if v_liab is null or v_exp is null then
    perform core.fail('missing_account', 'the provision''s accounts are not given or configured',
                      'Pass the liability and expense accounts, or set the company settings provision_liability_account_id and provision_expense_account_id.');
  end if;
  if not exists (select 1 from accounting.account where id = v_liab and company_id = p_company_id)
     or not exists (select 1 from accounting.account where id = v_exp and company_id = p_company_id) then
    perform core.fail('not_found', 'the provision''s accounts are not accounts of the company', null, 'liability_account_id');
  end if;
  insert into accounting.provision (company_id, name, kind, party_id, liability_account_id, expense_account_id, expected_on)
  values (p_company_id, p_name, p_kind, p_party_id, v_liab, v_exp, p_expected_on) returning id into v_id;
  perform accounting.provision_book(v_id, 'recognised', p_amount, p_date, null, null);
  return v_id;
end $$;
comment on function accounting.provision_recognise(bigint, text, numeric, date, bigint, bigint, bigint, text, date) is '@action Recognise a provision at its best estimate: posts it (expense against the provision liability; accounts given, else the company settings provision_expense_account_id and provision_liability_account_id). Returns the provision id.';

create function accounting.provision_adjust(p_provision_id bigint, p_amount numeric, p_date date default current_date, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v accounting.provision;
begin
  perform core.require_row('accounting.provision', p_provision_id, 'write');
  select * into v from accounting.provision where id = p_provision_id;
  if v.state <> 'open' then perform core.fail('provision_settled', 'the provision is settled'); end if;
  if p_amount is null or p_amount < 0 then perform core.fail('provision_amount', 'the new estimate cannot be negative', null, 'amount'); end if;
  if p_amount = v.amount then return null; end if;
  return accounting.provision_book(v.id, case when p_amount > v.amount then 'increased' else 'released' end, abs(p_amount - v.amount), p_date, null, p_note);
end $$;
comment on function accounting.provision_adjust(bigint, numeric, date, text) is '@action Bring a provision to a new best estimate at a closing: an increase is charged to its expense account, a decrease released to its release account; a new estimate of zero settles it. Returns the entry id (null when nothing changes). [when state in (open)]';

create function accounting.provision_use(p_provision_id bigint, p_amount numeric, p_account_id bigint, p_date date default current_date, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v accounting.provision;
begin
  perform core.require_row('accounting.provision', p_provision_id, 'write');
  select * into v from accounting.provision where id = p_provision_id;
  if v.state <> 'open' then perform core.fail('provision_settled', 'the provision is settled'); end if;
  if coalesce(p_amount, 0) <= 0 or p_amount > v.amount then
    perform core.fail('provision_amount', format('the amount used is between zero and the %s carried', v.amount), 'Adjust the provision first when the obligation costs more.', 'amount');
  end if;
  if not exists (select 1 from accounting.account where id = p_account_id and company_id = v.company_id) then
    perform core.fail('not_found', 'the account paid from is not an account of the company', null, 'account_id');
  end if;
  return accounting.provision_book(v.id, 'used', p_amount, p_date, p_account_id, p_note);
end $$;
comment on function accounting.provision_use(bigint, numeric, bigint, date, text) is '@action Use a provision for the obligation it was made for: the provision liability against p_account_id (the bank, or the payable it is settled through). What is left stays provided; release it with accounting.provision_adjust when it is no longer needed. Returns the entry id. [when state in (open)]';

create function accounting.provision_register(p_company_id bigint, p_from date, p_to date)
returns table (provision_id bigint, name text, kind text, opening numeric, recognised numeric, increased numeric, released numeric, used numeric, closing numeric)
language sql stable as $$
  select v.id, v.name, v.kind,
         coalesce(sum(case when m.kind in ('recognised', 'increased') then m.amount else -m.amount end) filter (where m.date < p_from), 0),
         coalesce(sum(m.amount) filter (where m.kind = 'recognised' and m.date between p_from and p_to), 0),
         coalesce(sum(m.amount) filter (where m.kind = 'increased' and m.date between p_from and p_to), 0),
         coalesce(sum(m.amount) filter (where m.kind = 'released' and m.date between p_from and p_to), 0),
         coalesce(sum(m.amount) filter (where m.kind = 'used' and m.date between p_from and p_to), 0),
         coalesce(sum(case when m.kind in ('recognised', 'increased') then m.amount else -m.amount end) filter (where m.date <= p_to), 0)
    from accounting.provision v left join accounting.provision_movement m on m.provision_id = v.id
   where v.company_id = p_company_id
   group by v.id, v.name, v.kind
  having coalesce(sum(case when m.kind in ('recognised', 'increased') then m.amount else -m.amount end) filter (where m.date < p_from), 0) <> 0
      or count(*) filter (where m.date between p_from and p_to) > 0
   order by v.name
$$;
comment on function accounting.provision_register(bigint, date, date) is '@action The provisions of a period, as the notes to the accounts show them: per provision the opening amount, what was recognised, increased, released and used, and the closing amount. Read-only.';

-- =====================================================================
-- Analytic allocation runs: the costs gathered on one analytic account (IT, the building, management) spread over
-- others by fixed shares at a period end. Analytic only: the general ledger does not change.
-- =====================================================================
create table accounting.allocation_rule (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  source_analytic_account_id bigint not null references accounting.analytic_account,
  account_code_prefix text,
  targets    jsonb not null,
  active     boolean not null default true
);
comment on table accounting.allocation_rule is 'How the costs on one analytic account are spread over others: targets = {"<analytic_account_id>": percent, ...} adding up to 100; account_code_prefix keeps only the costs on accounts whose code starts with it. Run by accounting.allocation_rule_run. | flags: audited';
comment on column accounting.allocation_rule.targets is 'The shares: {"<analytic_account_id>": percent}, adding up to 100.';
comment on column accounting.allocation_rule.company_id is 'Company whose rule it is (default: the request''s company).';
comment on column accounting.allocation_rule.name is 'Name of the rule (e.g. IT costs by headcount); the analytic entries it makes are named after it.';
comment on column accounting.allocation_rule.source_analytic_account_id is 'Analytic account whose costs are spread: what it carries in the period is taken off it and given to the targets.';
comment on column accounting.allocation_rule.account_code_prefix is 'When set, only costs booked on general accounts whose code starts with it are spread (e.g. 61); NULL = every account.';
comment on column accounting.allocation_rule.active is 'Inactive rules cannot be run.';

create table accounting.allocation_run (
  like core._base including all,
  company_id bigint not null references core.company,
  rule_id    bigint not null references accounting.allocation_rule,
  date_from  date not null,
  date_to    date not null,
  amount     numeric(16,2) not null default 0,
  state      text not null default 'done' check (state in ('done','cancelled'))
);
comment on table accounting.allocation_run is 'One allocation of a rule for a period: the amount spread and its analytic entries (accounting.analytic_entry.allocation_run_id).';
comment on column accounting.allocation_run.state is '[action-only] done -> cancelled (accounting.allocation_run_cancel).';
comment on column accounting.allocation_run.company_id is 'Company of the rule, copied when the run is made.';
comment on column accounting.allocation_run.rule_id is 'Allocation rule the run applied.';
comment on column accounting.allocation_run.date_from is 'First day of the period whose costs were spread.';
comment on column accounting.allocation_run.date_to is 'Last day of the period; the analytic entries of the run are dated here.';
comment on column accounting.allocation_run.amount is 'Amount taken off the source analytic account and spread over the targets, in company currency; costs are positive (the analytic sign reversed). 0 when the source carried nothing.';

alter table accounting.analytic_entry add column allocation_run_id bigint references accounting.allocation_run on delete cascade;
comment on column accounting.analytic_entry.allocation_run_id is 'The allocation run that made this entry (category allocation).';

create function accounting.allocation_rule_run(p_rule_id bigint, p_from date, p_to date) returns bigint language plpgsql set app.action = 'on' as $$
declare r accounting.allocation_rule; v_total numeric; v_run bigint; t record; v_left numeric; v_part numeric; v_dec int;
begin
  perform core.require_row('accounting.allocation_rule', p_rule_id, 'write');
  select * into r from accounting.allocation_rule where id = p_rule_id;
  if not r.active then perform core.fail('rule_inactive', 'the allocation rule is inactive'); end if;
  if (select coalesce(sum(value::numeric), 0) from jsonb_each_text(r.targets)) <> 100 then
    perform core.fail('targets_not_100', 'the target shares of the rule do not add up to 100', null, 'targets');
  end if;
  if exists (select 1 from accounting.allocation_run where rule_id = r.id and state = 'done' and daterange(date_from, date_to, '[]') && daterange(p_from, p_to, '[]')) then
    perform core.fail('allocation_overlap', 'the rule was already run for part of this period', 'Cancel that run first (accounting.allocation_run_cancel).');
  end if;
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = r.company_id;
  -- what the source carries in the period (its own allocations left out), on the accounts the rule covers
  select coalesce(sum(e.amount), 0) into v_total
    from accounting.analytic_entry e left join accounting.journal_line l on l.id = e.journal_line_id left join accounting.account a on a.id = l.account_id
   where e.account_id = r.source_analytic_account_id and e.company_id = r.company_id and e.date between p_from and p_to
     and (r.account_code_prefix is null or a.code like r.account_code_prefix || '%')
     and not exists (select 1 from accounting.allocation_run x where x.id = e.allocation_run_id and x.rule_id = r.id);
  insert into accounting.allocation_run (company_id, rule_id, date_from, date_to, amount) values (r.company_id, r.id, p_from, p_to, -v_total) returning id into v_run;
  if v_total <> 0 then
    insert into accounting.analytic_entry (account_id, company_id, date, name, amount, category, allocation_run_id)
    values (r.source_analytic_account_id, r.company_id, p_to, 'Allocated: ' || r.name, -v_total, 'allocation', v_run);
    v_left := v_total;
    for t in select key::bigint as account_id, value::numeric as pct, row_number() over (order by key::bigint) = count(*) over () as is_last
               from jsonb_each_text(r.targets) order by key::bigint loop
      v_part := case when t.is_last then v_left else round(v_total * t.pct / 100.0, coalesce(v_dec, 2)) end;
      v_left := v_left - v_part;
      insert into accounting.analytic_entry (account_id, company_id, date, name, amount, category, allocation_run_id)
      values (t.account_id, r.company_id, p_to, 'Allocation: ' || r.name, v_part, 'allocation', v_run);
    end loop;
  end if;
  perform core.emit('accounting.allocation_run.done', 'accounting.allocation_run', v_run, jsonb_build_object('rule', r.name, 'amount', -v_total), r.company_id);
  return v_run;
end $$;
comment on function accounting.allocation_rule_run(bigint, date, date) is '@action Run an allocation rule for a period: what its source analytic account carries in the period (on the rule''s accounts, its own earlier allocations left out) is taken off the source and spread over the targets by their shares, as analytic entries dated p_to (category allocation). The general ledger does not change. A period is allocated once. Returns the run id.';

create function accounting.allocation_run_cancel(p_run_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.allocation_run', p_run_id, 'write');
  delete from accounting.analytic_entry where allocation_run_id = p_run_id;
  update accounting.allocation_run set state = 'cancelled' where id = p_run_id and state = 'done';
  if not found then perform core.fail('allocation_cancelled', 'the run is already cancelled'); end if;
end $$;
comment on function accounting.allocation_run_cancel(bigint) is '@action Cancel an allocation run: its analytic entries are removed, so the period can be allocated again. [when state in (done)]';

-- =====================================================================
-- Recurring entries: a model entry, invoice or bill copied on a schedule (rent, subscriptions, month-end accruals)
-- =====================================================================
create table accounting.recurring_entry (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  template_entry_id bigint not null references accounting.journal_entry,
  frequency  text not null default 'monthly' check (frequency in ('monthly','quarterly','yearly')),
  start_date date not null,
  end_date   date,
  next_date  date,
  occurrences int not null default 0,
  post       boolean not null default true,
  reverse    boolean not null default false,
  active     boolean not null default true,
  last_entry_id bigint references accounting.journal_entry,
  check (end_date is null or end_date >= start_date)
);
comment on table accounting.recurring_entry is 'A schedule that copies a model journal entry, customer invoice or vendor bill (template_entry_id) every month, quarter or year from start_date, to end_date when given. accounting.recurring_entry_generate makes what is due (the daily job does it for every schedule); an accrual (reverse) reverses itself the next day. | flags: audited';
comment on column accounting.recurring_entry.template_entry_id is 'The entry, invoice or bill copied each time: its lines, party, journal, currency and reference. Taxes and totals of a copied invoice are computed again. [references accounting.journal_entry]';
comment on column accounting.recurring_entry.start_date is 'Date of the first copy; the next ones fall on the same day of the month (the last day of a shorter month).';
comment on column accounting.recurring_entry.next_date is 'Server computed: date of the next copy, empty once end_date is passed.';
comment on column accounting.recurring_entry.occurrences is '[action-only] Copies made so far.';
comment on column accounting.recurring_entry.post is 'Post each copy; otherwise it is left in draft to review.';
comment on column accounting.recurring_entry.reverse is 'Accrual: each copy (a manual entry) reverses itself on the next day.';
comment on column accounting.recurring_entry.last_entry_id is 'The latest copy.';
comment on column accounting.recurring_entry.company_id is 'Company of the schedule (default: the request''s company); the model entry must belong to it.';
comment on column accounting.recurring_entry.name is 'Name of the schedule (e.g. Office rent): the origin of every copy, and their reference when the model has none.';
comment on column accounting.recurring_entry.frequency is 'How often a copy is made: monthly, quarterly (every 3 months) or yearly, counted from start_date.';
comment on column accounting.recurring_entry.end_date is 'Last date a copy may be made (on or after start_date); NULL = no end.';
comment on column accounting.recurring_entry.active is 'False pauses the schedule: accounting.recurring_entry_generate and the daily job make nothing until it is active again.';

create function accounting.recurring_date(p_start date, p_frequency text, p_n int) returns date language sql immutable as $$
  -- counted from the start each time, so a schedule starting on the 31st keeps month ends (31 Jan, 28 Feb, 31 Mar ...)
  select (p_start + p_n * case p_frequency when 'quarterly' then interval '3 months' when 'yearly' then interval '1 year' else interval '1 month' end)::date
$$;
comment on function accounting.recurring_date(date, text, int) is 'Date of copy p_n (0 = the first) of a schedule.';

create function accounting.recurring_entry_before() returns trigger language plpgsql as $$
declare t accounting.journal_entry;
begin
  select * into t from accounting.journal_entry where id = new.template_entry_id;
  if t.company_id <> new.company_id then
    perform core.fail('template_company', 'the model entry belongs to another company', 'Pick an entry of the same company.', 'template_entry_id');
  end if;
  if new.reverse and t.type <> 'entry' then
    perform core.fail('reverse_entry_only', 'only manual entries can reverse themselves', 'Use a manual journal entry as the model of an accrual.', 'reverse');
  end if;
  new.next_date := accounting.recurring_date(new.start_date, new.frequency, new.occurrences);
  if new.end_date is not null and new.next_date > new.end_date then new.next_date := null; end if;
  return new;
end $$;
create trigger recurring_entry_before before insert or update on accounting.recurring_entry for each row execute function accounting.recurring_entry_before();

create function accounting.recurring_entry_generate(p_recurring_entry_id bigint, p_up_to date default current_date) returns int
language plpgsql set app.action = 'on' as $$
declare r accounting.recurring_entry; t accounting.journal_entry; v_date date; v_new bigint; n int := 0;
begin
  perform core.require_row('accounting.recurring_entry', p_recurring_entry_id, 'write');
  select * into r from accounting.recurring_entry where id = p_recurring_entry_id for update;
  if not found then perform core.fail('not_found', format('recurring entry %s not found', p_recurring_entry_id)); end if;
  if not r.active then return 0; end if;
  select * into t from accounting.journal_entry where id = r.template_entry_id;
  loop
    v_date := accounting.recurring_date(r.start_date, r.frequency, r.occurrences);
    exit when v_date > p_up_to or (r.end_date is not null and v_date > r.end_date);
    -- a copy due in a locked period is made on the first open day
    v_date := accounting.open_date(r.company_id, v_date, (select type from accounting.journal where id = t.journal_id));
    insert into accounting.journal_entry (company_id, journal_id, type, date, invoiced_on, party_id, shipping_party_id, payment_term_id, tax_regime_id,
                                          currency_id, ref, owner_id, origin, reverse_on)
    values (t.company_id, t.journal_id, t.type, v_date, case when t.type <> 'entry' then v_date end, t.party_id, t.shipping_party_id, t.payment_term_id,
            t.tax_regime_id, t.currency_id, concat_ws(' ', coalesce(nullif(t.ref, ''), r.name), to_char(v_date, 'YYYY-MM')), t.owner_id, r.name,
            case when r.reverse then v_date + 1 end)
    returning id into v_new;
    if t.type = 'entry' then
      insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, party_id, name, debit, credit, currency_id, foreign_amount, analytic_distribution)
      select v_new, company_id, kind, account_id, party_id, name, debit, credit, currency_id, foreign_amount, analytic_distribution
        from accounting.journal_line where journal_entry_id = t.id order by sequence, id;
    else
      insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence)
      select v_new, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence
        from accounting.journal_line where journal_entry_id = t.id and kind in ('product','section','note') order by sequence, id;
    end if;
    if r.post then perform core.trust_begin(); perform accounting.journal_entry_post(v_new); perform core.trust_end(); end if;
    r.occurrences := r.occurrences + 1;
    update accounting.recurring_entry set occurrences = r.occurrences, last_entry_id = v_new where id = r.id;
    perform core.emit('accounting.recurring_entry.generated', 'accounting.recurring_entry', r.id, jsonb_build_object('journal_entry_id', v_new, 'date', v_date), r.company_id);
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function accounting.recurring_entry_generate(bigint, date) is '@action Make the copies of a recurring entry due up to p_up_to (default today), catching up any missed ones: each is dated on its schedule (the first open day when that period is locked), posted unless the schedule says to review it in draft, and reverses itself the next day for an accrual. Returns the number of copies made.';

create function accounting.recurring_entry_run_due() returns int language plpgsql as $$
declare r bigint; n int := 0;
begin
  for r in select id from accounting.recurring_entry where active and next_date <= current_date order by next_date, id loop
    perform core.trust_begin(); n := n + accounting.recurring_entry_generate(r); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.recurring_entry_run_due() is 'Job: makes the copies due of every active recurring entry. Returns the number of copies made.';
insert into core.job (name, command, schedule) values ('accounting.recurring_entries', 'select accounting.recurring_entry_run_due()', '1 day');

create function accounting.posting_schedule_run() returns int language plpgsql as $$
declare e record; n int := 0;
begin
  -- each draft on its own: one that cannot be posted stays in draft, says why, and does not hold up the others
  for e in select id, company_id, name, ref from accounting.journal_entry
            where state = 'draft' and posting_schedule <> 'no' and date <= current_date order by date, id loop
    begin
      perform core.trust_begin(); perform accounting.journal_entry_post(e.id); perform core.trust_end();
      n := n + 1;
    exception when others then
      perform core.emit('accounting.journal_entry.posting_failed', 'accounting.journal_entry', e.id,
                        jsonb_build_object('ref', e.ref, 'error', sqlerrm), e.company_id);
    end;
  end loop;
  return n;
end $$;
comment on function accounting.posting_schedule_run() is 'Job: posts the drafts whose posting_schedule is not no and whose date has come, one by one. A draft that cannot be posted stays in draft and emits accounting.journal_entry.posting_failed with the reason. Returns the number posted.';

-- =====================================================================
-- Budgets
-- =====================================================================
create table accounting.budget (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  starts_on  date not null,
  ends_on    date not null,
  state      text not null default 'draft' check (state in ('draft','approved')),
  approved_by bigint references core.app_user,
  approved_at timestamptz,
  note       text,
  check (ends_on >= starts_on),
  kind       text not null default 'budget' check (kind in ('budget','forecast')),
  version    int not null default 1,
  based_on_id bigint references accounting.budget
);
comment on column accounting.budget.kind is 'budget: the plan; forecast: the plan revised during the period (accounting.budget_forecast: actuals for the months gone, the plan for the rest).';
comment on column accounting.budget.version is 'Version within the family of budgets copied from one another (accounting.budget_copy).';
comment on column accounting.budget.based_on_id is 'The budget this version was copied from.';
comment on table accounting.budget is 'A budget for a period (usually a fiscal year): amounts per account (or account code prefix), optionally per analytic account, per month. Compared with posted actuals by accounting.budget_vs_actual. | flags: audited';
comment on column accounting.budget.state is '[action-only] draft -> approved (accounting.budget_approve); back to draft with accounting.budget_reset_to_draft. Lines of an approved budget are frozen.';
comment on column accounting.budget.approved_by is 'Who approved the budget (server set).';
comment on column accounting.budget.approved_at is 'When the budget was approved (server set).';
comment on column accounting.budget.company_id is 'Company whose budget it is (default: the request''s company).';
comment on column accounting.budget.name is 'Name of the budget (e.g. Budget 2027); a copy or forecast gets its own name.';
comment on column accounting.budget.starts_on is 'First day of the budgeted period (usually the fiscal year); every line''s month must fall inside the period for the budget to be approved.';
comment on column accounting.budget.ends_on is 'Last day of the budgeted period (on or after starts_on).';
comment on column accounting.budget.note is 'Free note (assumptions, who prepared it ...).';

create table accounting.budget_line (
  like core._base including all,
  budget_id  bigint not null references accounting.budget on delete cascade,
  name       text,
  account_id bigint references accounting.account,
  account_code_prefix text,
  analytic_account_id bigint references accounting.analytic_account,
  month      date not null,
  amount     numeric(16,2) not null default 0,
  check ((account_id is null) <> (account_code_prefix is null)),
  check (month = date_trunc('month', month)::date)
);
comment on table accounting.budget_line is 'Budgeted amount of one month for one account, or for every account whose code starts with account_code_prefix, optionally restricted to an analytic account. Amounts are positive in the account''s natural direction: expenses as costs, income as revenue.';
comment on column accounting.budget_line.account_code_prefix is 'Alternative to account_id: covers every account whose code starts with it (e.g. 61 for services and other goods).';
comment on column accounting.budget_line.analytic_account_id is 'When set, actuals count only the analytic share of that analytic account.';
comment on column accounting.budget_line.month is 'First day of the budgeted month.';
comment on column accounting.budget_line.budget_id is 'Budget the line belongs to.';
comment on column accounting.budget_line.name is 'Label of the line in reports; NULL = the account code and name, or the code prefix followed by *.';
comment on column accounting.budget_line.account_id is 'The one account budgeted; NULL when account_code_prefix is used instead (exactly one of the two is set).';
comment on column accounting.budget_line.amount is 'Budgeted amount of the month in company currency, positive in the account''s natural direction (a cost or a revenue).';
create index on accounting.budget_line (budget_id, month);

insert into core.search_field (entity, field, weight, position) values ('accounting.budget', 'name', 'A', 1);

create function accounting.budget_line_before() returns trigger language plpgsql as $$
begin
  if core.in_action() then return coalesce(new, old); end if;
  if exists (select 1 from accounting.budget where id in (coalesce(new.budget_id, old.budget_id), coalesce(old.budget_id, new.budget_id)) and state = 'approved') then
    perform core.fail('budget_approved', 'the lines of an approved budget cannot be changed', 'Reset the budget to draft first (accounting.budget_reset_to_draft).');
  end if;
  return coalesce(new, old);
end $$;
create trigger budget_line_before before insert or update or delete on accounting.budget_line
  for each row execute function accounting.budget_line_before();

create function accounting.budget_approve(p_budget_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare b accounting.budget; n int;
begin
  perform core.require_row('accounting.budget', p_budget_id, 'write');
  select * into b from accounting.budget where id = p_budget_id for update;
  if b.state <> 'draft' then perform core.fail('budget_not_draft', 'only draft budgets can be approved'); end if;
  select count(*) into n from accounting.budget_line where budget_id = b.id;
  if n = 0 then perform core.fail('budget_empty', 'the budget has no lines'); end if;
  if exists (select 1 from accounting.budget_line where budget_id = b.id and (month < date_trunc('month', b.starts_on)::date or month > b.ends_on)) then
    perform core.fail('budget_line_outside', 'some lines fall outside the budget period', 'Fix the month of those lines or widen the period.');
  end if;
  if exists (select 1 from accounting.budget_line bl join accounting.account a on a.id = bl.account_id where bl.budget_id = b.id and a.company_id <> b.company_id) then
    perform core.fail('budget_line_company', 'some lines use an account of another company');
  end if;
  update accounting.budget set state = 'approved', approved_by = core.uid(), approved_at = now() where id = b.id;
  perform core.emit('accounting.budget.approved', 'accounting.budget', b.id, jsonb_build_object('name', b.name, 'lines', n,
                    'total', (select sum(amount) from accounting.budget_line where budget_id = b.id)), b.company_id);
  return n;
end $$;
comment on function accounting.budget_approve(bigint) is '@action Approve a draft budget: checks it has lines, all inside its period and on the company''s accounts, then freezes them. Returns the number of lines. [when state in (draft)]';

create function accounting.budget_reset_to_draft(p_budget_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.budget', p_budget_id, 'write');
  update accounting.budget set state = 'draft', approved_by = null, approved_at = null where id = p_budget_id and state = 'approved';
  if not found then perform core.fail('budget_not_approved', 'only approved budgets can be reset to draft'); end if;
end $$;
comment on function accounting.budget_reset_to_draft(bigint) is '@action Put an approved budget back to draft so its lines can be revised. [when state in (approved)]';

create function accounting.budget_copy(p_budget_id bigint, p_name text default null, p_kind text default null) returns bigint language plpgsql set app.action = 'on' as $$
declare b accounting.budget; v_root bigint; v_new bigint;
begin
  perform core.require_row('accounting.budget', p_budget_id, 'write');
  select * into b from accounting.budget where id = p_budget_id;
  if coalesce(p_kind, b.kind) not in ('budget', 'forecast') then perform core.fail('budget_kind', 'kind is budget or forecast', null, 'kind'); end if;
  -- the family: every version copied, directly or not, from the same first budget
  with recursive up as (select id, based_on_id from accounting.budget where id = b.id
                        union all select x.id, x.based_on_id from accounting.budget x join up on x.id = up.based_on_id)
  select id into v_root from up where based_on_id is null;
  insert into accounting.budget (company_id, name, starts_on, ends_on, note, kind, version, based_on_id)
  values (b.company_id, coalesce(p_name, b.name), b.starts_on, b.ends_on, b.note, coalesce(p_kind, b.kind),
          (with recursive down as (select id, version from accounting.budget where id = v_root
                                   union all select x.id, x.version from accounting.budget x join down on x.based_on_id = down.id)
           select max(version) + 1 from down), b.id)
  returning id into v_new;
  insert into accounting.budget_line (budget_id, name, account_id, account_code_prefix, analytic_account_id, month, amount)
  select v_new, name, account_id, account_code_prefix, analytic_account_id, month, amount from accounting.budget_line where budget_id = b.id;
  perform core.emit('accounting.budget.copied', 'accounting.budget', v_new, jsonb_build_object('from', b.id), b.company_id);
  return v_new;
end $$;
comment on function accounting.budget_copy(bigint, text, text) is '@action Copy a budget, with its lines, as the next version of its family (draft, based_on_id pointing to it): revise it and approve it while the original stays as it was. p_kind forecast makes it a forecast. Returns the new budget id.';

create function accounting.budget_forecast(p_budget_id bigint, p_as_of date default current_date, p_name text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_new bigint;
begin
  v_new := accounting.budget_copy(p_budget_id, p_name, 'forecast');
  -- the months already closed take the actuals; the months to come keep the plan
  update accounting.budget_line nl set amount = x.actual
    from (select v.month, v.account_id, v.account_code_prefix, v.analytic_account_id, v.actual
            from accounting.budget_vs_actual(p_budget_id, p_as_of) v where accounting.month_end(v.month) <= p_as_of) x
   where nl.budget_id = v_new and nl.month = x.month and nl.account_id is not distinct from x.account_id
     and nl.account_code_prefix is not distinct from x.account_code_prefix and nl.analytic_account_id is not distinct from x.analytic_account_id;
  update accounting.budget set note = concat_ws(' ', note, format('Actuals to %s, plan after.', p_as_of)) where id = v_new;
  return v_new;
end $$;
comment on function accounting.budget_forecast(bigint, date, text) is '@action A forecast from a budget at a date: a new version (kind forecast) whose months ended by p_as_of hold the actuals and whose later months keep the budget, so its total is the year''s expected outcome. Returns the forecast id.';

create function accounting.budget_compare(p_budget_id bigint, p_other_budget_id bigint)
returns table (month date, account_id bigint, account_code_prefix text, analytic_account_id bigint, label text, amount numeric, other_amount numeric, difference numeric)
language sql stable as $$
  with a as (select * from accounting.budget_line where budget_id = p_budget_id),
       b as (select * from accounting.budget_line where budget_id = p_other_budget_id)
  select coalesce(a.month, b.month), coalesce(a.account_id, b.account_id), coalesce(a.account_code_prefix, b.account_code_prefix),
         coalesce(a.analytic_account_id, b.analytic_account_id),
         coalesce(a.name, b.name, (select ac.code || ' ' || ac.name from accounting.account ac where ac.id = coalesce(a.account_id, b.account_id)),
                  coalesce(a.account_code_prefix, b.account_code_prefix) || '*'),
         coalesce(a.amount, 0), coalesce(b.amount, 0), coalesce(b.amount, 0) - coalesce(a.amount, 0)
    from a full join b on a.month = b.month and a.account_id is not distinct from b.account_id
                      and a.account_code_prefix is not distinct from b.account_code_prefix and a.analytic_account_id is not distinct from b.analytic_account_id
   order by 1, 3, 2
$$;
comment on function accounting.budget_compare(bigint, bigint) is '@action Two budget versions (or a budget and its forecast) line by line: the amount in each and the difference (the other less the first). Read-only.';

-- sign that turns debit - credit into the account's natural direction (costs and assets debit, revenue and liabilities credit)
create function accounting.natural_sign(p_type text) returns int language sql immutable as $$
  select case when p_type in ('income','other_income','payable','credit_card','current_liability','non_current_liability','equity','current_year_result') then -1 else 1 end
$$;

create function accounting.budget_vs_actual(p_budget_id bigint, p_as_of date default current_date)
returns table (budget_line_id bigint, month date, account_id bigint, account_code_prefix text, analytic_account_id bigint, label text,
               budget numeric, actual numeric, variance numeric, variance_percent numeric, committed numeric)
language sql stable as $$
  with bl as (
    select l.*, b.company_id, least(accounting.month_end(l.month), p_as_of) as upto
      from accounting.budget_line l join accounting.budget b on b.id = l.budget_id
     where l.budget_id = p_budget_id),
  acc as (
    select bl.id as line_id, a.id as acc_id, a.type, accounting.natural_sign(a.type) as sgn
      from bl join accounting.account a on a.company_id = bl.company_id
       and (a.id = bl.account_id or (bl.account_id is null and a.code like bl.account_code_prefix || '%'))),
  act as (
    select bl.id as line_id,
           coalesce((select sum(acc.sgn * (jl.debit - jl.credit))
                       from accounting.journal_line jl join acc on acc.line_id = bl.id and acc.acc_id = jl.account_id
                       join accounting.journal_entry m on m.id = jl.journal_entry_id and m.state = 'posted'
                      where bl.analytic_account_id is null and jl.company_id = bl.company_id and jl.date between bl.month and bl.upto), 0)
         + coalesce((select sum(acc.sgn * -ae.amount)
                       from accounting.analytic_entry ae join accounting.journal_line jl on jl.id = ae.journal_line_id
                       join acc on acc.line_id = bl.id and acc.acc_id = jl.account_id
                      where bl.analytic_account_id is not null and ae.account_id = bl.analytic_account_id and ae.date between bl.month and bl.upto), 0) as actual,
           -- confirmed purchase orders not billed yet, on expense accounts, by planned month
           coalesce((select sum(round((pl.quantity - pl.billed_qty) * coalesce(pl.unit_price, 0) * (1 - pl.discount / 100.0) / po.currency_rate, 2)
                               * case when bl.analytic_account_id is null then 1
                                      else coalesce((pl.analytic_distribution ->> bl.analytic_account_id::text)::numeric, 0) / 100.0 end)
                       from purchasing.purchase_order_line pl join purchasing.purchase_order po on po.id = pl.order_id
                       join acc on acc.line_id = bl.id and acc.type in ('expense','other_expense','cost_of_sales','depreciation')
                        and acc.acc_id = accounting.map_account(po.tax_regime_id, coalesce(accounting.product_account(pl.variant_id, po.company_id, 'expense'),
                                         (select j.default_account_id from accounting.journal j where j.id = accounting.setting_id(po.company_id, 'purchase_journal_id'))))
                      where po.company_id = bl.company_id and po.state = 'confirmed' and pl.kind = 'product' and pl.quantity > pl.billed_qty
                        and po.ordered_at::date <= p_as_of
                        and date_trunc('month', coalesce(pl.planned_at, po.planned_at, po.ordered_at))::date = bl.month), 0) as committed
      from bl)
  select bl.id, bl.month, bl.account_id, bl.account_code_prefix, bl.analytic_account_id,
         coalesce(bl.name, (select a.code || ' ' || a.name from accounting.account a where a.id = bl.account_id), bl.account_code_prefix || '*'),
         bl.amount, act.actual, act.actual - bl.amount,
         case when bl.amount <> 0 then round((act.actual - bl.amount) / abs(bl.amount) * 100, 2) end,
         act.committed
    from bl join act on act.line_id = bl.id
   order by bl.month, coalesce(bl.account_code_prefix, (select a.code from accounting.account a where a.id = bl.account_id)), bl.id
$$;
comment on function accounting.budget_vs_actual(bigint, date) is '@action Budget against actuals: one row per budget line (account or code prefix, optional analytic account, month) with the budget, the actual from posted entries up to p_as_of in the account''s natural direction (costs and revenue both positive), the variance (actual - budget), the variance in percent of the budget, and the amount committed on confirmed purchase orders not yet billed (expense accounts, by planned month). Read-only.';

-- =====================================================================
-- Periodic jobs (run by core.run_due_jobs): every company, on the 1st of each month
-- =====================================================================
create function accounting.asset_depreciation_job() returns int language plpgsql as $$
declare c bigint; n int := 0;
begin
  for c in select id from core.company order by id loop
    perform core.trust_begin(); n := n + accounting.asset_post_depreciation(c, current_date); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.asset_depreciation_job() is 'Job: posts the depreciation due in every company. Returns the number of entries posted.';

create function accounting.deferral_job() returns int language plpgsql as $$
declare c bigint; n int := 0;
begin
  for c in select id from core.company order by id loop
    perform core.trust_begin(); n := n + accounting.deferral_post(c, current_date); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.deferral_job() is 'Job: posts the deferral recognition due in every company. Returns the number of entries posted.';

insert into core.job (name, command, schedule, next_run_at) values
 ('accounting.asset_depreciation', 'select accounting.asset_depreciation_job()', '1 month', date_trunc('month', now()) + interval '1 month'),
 ('accounting.deferral_recognition', 'select accounting.deferral_job()', '1 month', date_trunc('month', now()) + interval '1 month');

-- =====================================================================
-- Demo: asset categories, equipment bought on vendor bills and depreciated
-- to date, a prepaid subscription deferred over twelve months, and an
-- approved budget for the current year. Registered in demo.modules() by the
-- integrator; returns '{}' when the company lacks what it needs.
-- =====================================================================
create function demo.seed_assets(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_purchase bigint := coalesce(accounting.setting_id(p_company, 'purchase_journal_id'), demo.journal(p_company, 'BILL'));
  v_sup bigint[]; acc_dep_exp bigint; acc_gain bigint; acc_loss bigint; acc_prepaid bigint; acc_exp bigint; acc_income bigint; acc_rent bigint;
  r record; v_cat bigint; v_cats jsonb := '{}'; v_bill bigint; v_line bigint; v_asset bigint; v_assets int := 0; v_posted int; v_def bigint; v_budget bigint;
  v_ops bigint; d date; i int; v_y date := date_trunc('year', current_date)::date; v_rent numeric;
begin
  if v_purchase is null or accounting.setting_id(p_company, 'misc_journal_id') is null then return '{}'; end if;
  select array_agg(party_id order by idx) into v_sup from demo.suppliers(p_company);
  if v_sup is null then return '{}'; end if;
  acc_dep_exp := coalesce(demo.account(p_company, 'depreciation', '%tangible%'), demo.account(p_company, 'depreciation', '%depreciation%'), demo.account(p_company, 'depreciation'));
  if acc_dep_exp is null or demo.account(p_company, 'fixed_asset') is null then return '{}'; end if;
  acc_gain := coalesce(demo.account(p_company, 'other_income', '%disposal%'), demo.account(p_company, 'income', '%disposal%'), accounting.setting_id(p_company, 'exchange_gain_account_id'), accounting.setting_id(p_company, 'income_account_id'));
  acc_loss := coalesce(demo.account(p_company, 'other_expense', '%disposal%'), demo.account(p_company, 'expense', '%disposal%'), accounting.setting_id(p_company, 'exchange_loss_account_id'), accounting.setting_id(p_company, 'expense_account_id'));
  acc_exp := accounting.setting_id(p_company, 'expense_account_id');
  select id into v_ops from accounting.analytic_account where company_id = p_company and code = 'OPS' limit 1;

  -- categories: the gross-value and accumulated-depreciation accounts of the pack, matched by keyword
  for r in select * from (values
      ('IT equipment',           array['%computer%','%office%equipment%','%it equipment%','%equipment%','%machinery%'], 'linear',     36, null::numeric, 'monthly', true,  1),
      ('Furniture and fittings', array['%furniture%','%fittings%','%fixtures%','%office equipment%','%other tangible%'],                     'linear',     120, null,         'yearly',  true,  2),
      ('Machinery',              array['%machinery%','%plant%','%industrial%','%equipment%'],                           'degressive', 60, 40,            'yearly',  false, 3)
    ) c(name, pats, method, months, rate, period, prorata, seq) order by seq loop
    insert into accounting.asset_category (company_id, name, asset_account_id, accumulated_account_id, expense_account_id, gain_account_id, loss_account_id,
                                           method, duration_months, degressive_rate, period, uses_prorata)
    select p_company, r.name,
           coalesce((select a.id from accounting.account a, unnest(r.pats) with ordinality p(pat, o) where a.company_id = p_company and a.active and a.type = 'fixed_asset'
                      and a.name ilike p.pat and a.name not ilike '%depreciation%' and a.name not ilike '%amorti%' order by p.o, a.code limit 1),
                    (select a.id from accounting.account a where a.company_id = p_company and a.active and a.type = 'fixed_asset'
                      and a.name not ilike '%depreciation%' and a.name not ilike '%amorti%' order by a.code limit 1)),
           coalesce((select a.id from accounting.account a, unnest(r.pats) with ordinality p(pat, o) where a.company_id = p_company and a.active and a.type = 'fixed_asset'
                      and a.name ilike p.pat and (a.name ilike '%depreciation%' or a.name ilike '%amorti%') order by p.o, a.code limit 1),
                    (select a.id from accounting.account a where a.company_id = p_company and a.active and a.type = 'fixed_asset'
                      and (a.name ilike '%depreciation%' or a.name ilike '%amorti%') order by a.code limit 1),
                    (select a.id from accounting.account a where a.company_id = p_company and a.active and a.type = 'fixed_asset' order by a.code desc limit 1)),
           acc_dep_exp, acc_gain, acc_loss, r.method, r.months, r.rate, r.period, r.prorata
    returning id into v_cat;
    v_cats := v_cats || jsonb_build_object(r.name, v_cat);
  end loop;

  -- equipment bought on vendor bills, made assets, depreciated to date
  for r in select * from (values
      ('Laptops for the sales team (6 x 1,450)',  'IT equipment',           8700.00, 290, 1, true),
      ('Open-plan office furniture',              'Furniture and fittings', 14200.00, 200, 2, false),
      ('Pallet wrapping machine',                 'Machinery',              23800.00, 430, 3, false)
    ) b(name, cat, amount, ago, sup, on_asset_account) loop
    d := (current_date - r.ago)::date;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, ref)
    values (p_company, v_purchase, 'vendor_bill', v_sup[1 + (r.sup - 1) % cardinality(v_sup)], d, d, (select currency_id from core.company where id = p_company),
            'FA-' || to_char(d, 'YYMM') || '-' || r.sup)
    returning id into v_bill;
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, account_id, analytic_distribution)
    values (v_bill, 'product', r.name, 1, r.amount,
            case when r.on_asset_account then (select asset_account_id from accounting.asset_category where id = (v_cats ->> r.cat)::bigint) else acc_exp end,
            case when v_ops is not null and r.cat = 'Machinery' then jsonb_build_object(v_ops::text, 100) end)
    returning id into v_line;
    perform accounting.journal_entry_post(v_bill); perform demo.dated('accounting.journal_entry', v_bill, d);
    v_asset := accounting.asset_from_bill_line(v_line, (v_cats ->> r.cat)::bigint);
    perform accounting.asset_confirm(v_asset);
    v_assets := v_assets + 1;
  end loop;
  v_posted := accounting.asset_post_depreciation(p_company, current_date);

  -- a software subscription paid a year ahead, recognised month by month
  acc_prepaid := demo.account(p_company, 'prepaid_expense', '%prepa%');
  if acc_prepaid is null then acc_prepaid := coalesce(demo.account(p_company, 'prepaid_expense', '%deferred%'), demo.account(p_company, 'prepaid_expense')); end if;
  if acc_prepaid is not null then
    d := (date_trunc('month', current_date) - interval '4 months')::date;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, ref)
    values (p_company, v_purchase, 'vendor_bill', v_sup[1 + 3 % cardinality(v_sup)], d, d, (select currency_id from core.company where id = p_company), 'SUB-' || to_char(d, 'YYYY'))
    returning id into v_bill;
    insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, account_id)
    values (v_bill, 'product', 'ERP and office software, annual subscription', 1, 4800, acc_exp) returning id into v_line;
    perform accounting.journal_entry_post(v_bill); perform demo.dated('accounting.journal_entry', v_bill, d);
    v_def := accounting.deferral_from_line(v_line, d, (d + interval '1 year - 1 day')::date, acc_prepaid);
    perform accounting.deferral_post(p_company, current_date);
  end if;

  -- this year's budget: rent, depreciation and sales, month by month
  acc_rent := coalesce(demo.account(p_company, 'expense', '%rent%'), acc_exp);
  acc_income := accounting.setting_id(p_company, 'income_account_id');
  insert into accounting.budget (company_id, name, starts_on, ends_on, note)
  values (p_company, 'Budget ' || extract(year from current_date), v_y, (v_y + interval '1 year - 1 day')::date, 'Operating budget approved by the board in January.')
  returning id into v_budget;
  for i in 0..11 loop
    d := (v_y + make_interval(months => i))::date;
    insert into accounting.budget_line (budget_id, name, account_id, month, amount) values
      (v_budget, 'Office rent', acc_rent, d, 2500),
      (v_budget, 'Depreciation', acc_dep_exp, d, 900),
      (v_budget, 'Sales', acc_income, d, 40000 + 2500 * (i % 4));
  end loop;
  perform accounting.budget_approve(v_budget);

  return jsonb_build_object('asset_categories', 3, 'assets', v_assets, 'depreciation_entries', v_posted, 'deferrals', (v_def is not null)::int, 'budgets', 1);
end $$;
comment on function demo.seed_assets(bigint, jsonb) is 'Demo module: asset categories (linear monthly, linear yearly, degressive), equipment bought on vendor bills turned into assets and depreciated to date, a prepaid annual subscription deferred over twelve months, and an approved budget for the current year.';
