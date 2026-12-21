-- Depth and edge cases (tests/35_tier3.sql):
--   * Assets: depreciation by fiscal year (core.company fiscal year end), pause and resume, revaluation and impairment,
--     split, sale on a customer invoice (accounting.asset_pause/resume/revalue/split/sell).
--   * Deferrals spread in equal months; budget versions and forecasts (accounting.budget_copy/forecast/compare).
--   * VAT: cash-basis releases reported with the sign of their invoice (turnover and VAT due were negative), the pro rata
--     of deduction (accounting.vat_prorata_adjust), the Luxembourg annual return form.
--   * Adjustment books (accounting.book, journal.book_id): IFRS next to the statutory books; reports take p_book, the
--     statutory closing, VAT return, FEC and consolidation never see them; accounting.book_close_year.
--   * Leases (IFRS 16) and provisions (IAS 37).
--   * Consolidation: ownership, the equity method, non-controlling interests and goodwill (core.company columns).
--   * Analytic allocation runs.

-- companies: how the group consolidates them
alter table core.company add column if not exists ownership_percent numeric not null default 100 check (ownership_percent > 0 and ownership_percent <= 100),
                         add column if not exists consolidation_method text not null default 'full' check (consolidation_method in ('full','equity','none')),
                         add column if not exists investment_account_code text;

comment on column core.company.ownership_percent is 'Share of this company its parent (parent_id) holds, in percent: under full consolidation the rest is the non-controlling interest; under the equity method, the share taken.';
comment on column core.company.consolidation_method is 'How the parent''s consolidation takes this company: full (line by line, with non-controlling interests below 100 percent), equity (an associate: one investment line, the share of its net assets and result) or none (left out).';
comment on column core.company.investment_account_code is 'Code of the parent''s account holding the investment in this company: consolidation eliminates it against the parent''s share of this company''s capital and reserves (the difference is goodwill).';

alter table accounting.journal add column if not exists book_id bigint;
comment on column accounting.journal.book_id is 'Adjustment book the journal belongs to (accounting.book): its entries only count in that book''s reports, never in the statutory books. Empty: a statutory journal.';

create table if not exists accounting.book (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  description text,
  unique (company_id, code)
);
comment on table accounting.book is 'An adjustment book (e.g. IFRS): its journals (accounting.journal.book_id) hold the adjustments that turn the statutory figures into this book''s. Reports given p_book show statutory entries plus that book''s. | flags: audited';

alter table accounting.journal drop constraint if exists journal_book_id_fkey;
alter table accounting.journal add constraint journal_book_id_fkey foreign key (book_id) references accounting.book;

alter table accounting.analytic_entry drop constraint if exists analytic_entry_category_check;
alter table accounting.analytic_entry add constraint analytic_entry_category_check check (category in ('other','invoice','vendor_bill','timesheet','manufacturing','expense','allocation'));

-- search_vector is the last column of a searchable table (core.apply_conventions recreates it after the migrations)
alter table accounting.asset drop column if exists search_vector;
alter table accounting.asset drop constraint if exists asset_state_check;
alter table accounting.asset add constraint asset_state_check check (state in ('draft','running','paused','disposed','sold'));
alter table accounting.asset add column if not exists paused_on date, add column if not exists sale_invoice_id bigint references accounting.journal_entry;

comment on column accounting.asset.paused_on is 'Last day depreciated before the asset was paused (server set; empty while it runs).';
comment on column accounting.asset.sale_invoice_id is 'Customer invoice the asset was sold on (accounting.asset_sell).';
comment on column accounting.asset.state is '[action-only] draft -> running (accounting.asset_confirm) <-> paused (accounting.asset_pause / asset_resume) -> disposed or sold (accounting.asset_dispose, accounting.asset_sell).';

comment on column accounting.asset_category.period is 'Depreciation entries per month (dated month end) or per fiscal year (dated the fiscal year end).';

alter table accounting.asset_depreciation add column if not exists kind text not null default 'depreciation' check (kind in ('depreciation','impairment'));
comment on column accounting.asset_depreciation.kind is 'depreciation: a scheduled charge; impairment: a write-down to a lower value (accounting.asset_revalue).';

alter table accounting.deferral drop column if exists search_vector;
alter table accounting.deferral add column if not exists spread text not null default 'days' check (spread in ('days','months'));

comment on column accounting.deferral.spread is 'How the amount is spread over the months: days (each month in proportion to its days inside the period) or months (an equal amount for every month the period touches).';
comment on table accounting.deferral is 'A prepaid expense (kind expense) or deferred revenue (kind revenue): the amount of a bill or invoice line parked on a balance-sheet account and recognised month by month between start_on and end_on, by days or in equal months. Created by accounting.deferral_from_line. | flags: audited';

alter table accounting.budget drop column if exists search_vector;
alter table accounting.budget add column if not exists kind text not null default 'budget' check (kind in ('budget','forecast')),
                              add column if not exists version int not null default 1,
                              add column if not exists based_on_id bigint references accounting.budget;

comment on column accounting.budget.kind is 'budget: the plan; forecast: the plan revised during the period (accounting.budget_forecast: actuals for the months gone, the plan for the rest).';
comment on column accounting.budget.version is 'Version within the family of budgets copied from one another (accounting.budget_copy).';
comment on column accounting.budget.based_on_id is 'The budget this version was copied from.';

create table if not exists accounting.book_closing (
  like core._base including all,
  book_id    bigint not null references accounting.book on delete cascade,
  fiscal_year_id bigint not null references accounting.fiscal_year on delete cascade,
  journal_entry_id bigint not null references accounting.journal_entry,
  unique (book_id, fiscal_year_id)
);
comment on table accounting.book_closing is 'The closing of a fiscal year in an adjustment book (accounting.book_close_year): the entry moving the book''s results of the year to equity.';

create table if not exists accounting.vat_prorata (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  date_from  date not null,
  date_to    date not null,
  percent    numeric not null check (percent between 0 and 100),
  non_deductible numeric not null default 0,
  journal_entry_id bigint references accounting.journal_entry,
  check (date_to >= date_from)
);
comment on table accounting.vat_prorata is 'A pro rata of deduction run (accounting.vat_prorata_adjust): the period, the deductible percentage, the input VAT it made non-deductible in total and the entry booking the difference with earlier runs. | flags: audited';

create table if not exists accounting.lease (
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

create table if not exists accounting.lease_line (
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
comment on table accounting.lease_line is 'One month of a lease: the payment, the interest accrued on the liability and the principal repaid, posted by accounting.lease_post.';

create table if not exists accounting.provision (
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

create table if not exists accounting.provision_movement (
  like core._base including all,
  provision_id bigint not null references accounting.provision on delete cascade,
  date       date not null,
  kind       text not null check (kind in ('recognised','increased','released','used')),
  amount     numeric(16,2) not null,
  journal_entry_id bigint references accounting.journal_entry,
  note       text
);
comment on table accounting.provision_movement is 'A change in a provision: recognised, increased, released (no longer needed) or used (the obligation paid), with its entry.';

create table if not exists accounting.allocation_rule (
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

create table if not exists accounting.allocation_run (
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

alter table accounting.analytic_entry add column if not exists allocation_run_id bigint references accounting.allocation_run on delete cascade;
comment on column accounting.analytic_entry.allocation_run_id is 'The allocation run that made this entry (category allocation).';

-- functions whose arguments changed
drop function if exists accounting.depreciation_schedule(numeric, date, text, int, numeric, text, boolean, int);
drop function if exists accounting.deferral_from_line(bigint, date, date, bigint);
drop function if exists accounting.trial_balance(bigint, date, date);
drop function if exists accounting.general_ledger(bigint, date, date, text);
drop function if exists accounting.statement(bigint, accounting.statement_kind, date, date, date, date);
drop function if exists accounting.cash_flow_statement(bigint, date, date);

create or replace function accounting.fiscal_year_end_of(p_date date, p_month int default 12, p_day int default 31) returns date language plpgsql immutable as $$
declare y int := extract(year from p_date)::int; v date;
begin
  v := make_date(y, p_month, least(p_day, extract(day from (make_date(y, p_month, 1) + interval '1 month - 1 day'))::int));
  if v < p_date then
    v := make_date(y + 1, p_month, least(p_day, extract(day from (make_date(y + 1, p_month, 1) + interval '1 month - 1 day'))::int));
  end if;
  return v;
end $$;
comment on function accounting.fiscal_year_end_of(date, int, int) is 'Last day of the fiscal year containing a date, for fiscal years ending on p_month/p_day (the last day of the month when shorter).';

create or replace function accounting.fiscal_year_start_of(p_date date, p_month int default 12, p_day int default 31) returns date language sql immutable as
$$ select accounting.fiscal_year_end_of((accounting.fiscal_year_end_of(p_date, p_month, p_day) - interval '1 year')::date, p_month, p_day) + 1 $$;
comment on function accounting.fiscal_year_start_of(date, int, int) is 'First day of the fiscal year containing a date.';

create or replace function accounting.depreciation_schedule(p_base numeric, p_acquired_on date, p_method text, p_months int, p_rate numeric,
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

create or replace function accounting.asset_settings(p_asset_id bigint)
returns table (method text, duration_months int, degressive_rate numeric, period text, uses_prorata boolean, journal_id bigint, start_on date)
language sql stable as $$
  select coalesce(a.method, c.method), coalesce(a.duration_months, c.duration_months), coalesce(a.degressive_rate, c.degressive_rate), c.period, c.uses_prorata,
         coalesce(c.journal_id, accounting.setting_id(a.company_id, 'misc_journal_id')),
         case when c.uses_prorata then a.acquired_on when c.period = 'monthly' then date_trunc('month', a.acquired_on)::date
              else accounting.fiscal_year_start_of(a.acquired_on, co.fiscal_year_end_month, co.fiscal_year_end_day) end
    from accounting.asset a join accounting.asset_category c on c.id = a.category_id join core.company co on co.id = a.company_id where a.id = p_asset_id
$$;
comment on function accounting.asset_settings(bigint) is 'Effective depreciation settings of an asset: its own overrides, else its category''s; start_on is the first day depreciation runs.';

create or replace function accounting.asset_confirm(p_asset_id bigint) returns int language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.asset_charge_to(p_asset_id bigint, p_date date) returns void language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.asset_months_left(p_asset_id bigint, p_after date) returns int language sql stable as $$
  select greatest(1, (extract(year from x.a) * 12 + extract(month from x.a) + case when extract(day from x.a) > 0 then 1 else 0 end)::int)
    from (select age((s.start_on + make_interval(months => s.duration_months))::date, p_after + 1) as a
            from accounting.asset_settings(p_asset_id) s) x
$$;
comment on function accounting.asset_months_left(bigint, date) is 'Whole months of an asset''s useful life left after a date (at least 1).';

create or replace function accounting.asset_reschedule(p_asset_id bigint, p_from date, p_months int) returns int language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.asset_remove(p_asset_id bigint, p_date date, p_sale_amount numeric, p_buyer_party_id bigint, p_proceeds_account_id bigint default null)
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

create or replace function accounting.asset_dispose(p_asset_id bigint, p_date date default current_date, p_sale_amount numeric default 0, p_buyer_party_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  return accounting.asset_remove(p_asset_id, p_date, p_sale_amount, p_buyer_party_id);
end $$;
comment on function accounting.asset_dispose(bigint, date, numeric, bigint) is '@action Dispose of or sell a running (or paused) asset on a date: posts the depreciation due (the running period charged by days up to the date), then one entry removing the gross value and the accumulated depreciation, booking the sale price on the buyer''s receivable and the gain or loss on the category accounts. To sell it with VAT, use accounting.asset_sell. Returns the disposal entry id. [when state in (running, paused)]';

create or replace function accounting.asset_sell(p_asset_id bigint, p_buyer_party_id bigint, p_price numeric, p_date date default current_date, p_tax_ids bigint[] default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; v_acc bigint; v_journal bigint; v_inv bigint;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets can be sold', a.state)); end if;
  if coalesce(p_price, 0) <= 0 then perform core.fail('sale_amount_negative', 'a sale needs a positive price', 'Use accounting.asset_dispose to scrap an asset.', 'price'); end if;
  if p_buyer_party_id is null then perform core.fail('party_required', 'the sale needs a buyer', null, 'buyer_party_id'); end if;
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

create or replace function accounting.asset_pause(p_asset_id bigint, p_date date default current_date) returns void language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.asset_resume(p_asset_id bigint, p_date date default current_date) returns int language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.asset_revalue(p_asset_id bigint, p_book_value numeric, p_date date default current_date, p_reason text default null)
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

create or replace function accounting.asset_split(p_asset_id bigint, p_value numeric, p_name text default null, p_date date default current_date) returns bigint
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

create or replace function accounting.deferral_from_line(p_journal_line_id bigint, p_start date, p_end date, p_deferral_account_id bigint default null, p_spread text default 'days')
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

create or replace function accounting.budget_copy(p_budget_id bigint, p_name text default null, p_kind text default null) returns bigint language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.budget_forecast(p_budget_id bigint, p_as_of date default current_date, p_name text default null) returns bigint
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

create or replace function accounting.budget_compare(p_budget_id bigint, p_other_budget_id bigint)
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

create or replace function accounting.in_book(p_journal_id bigint, p_company_id bigint, p_book text) returns boolean language sql stable as $$
  -- statutory journals count everywhere; a book's journals only in that book's reports
  select j.book_id is null or (p_book is not null and j.book_id = (select b.id from accounting.book b where b.company_id = p_company_id and b.code = p_book))
    from accounting.journal j where j.id = p_journal_id
$$;
comment on function accounting.in_book(bigint, bigint, text) is 'Whether a journal''s entries count in the reports of a book: statutory journals always, a book''s journals only for that book (p_book, its code; null = the statutory books).';

create or replace function accounting.trial_balance(p_company_id bigint, p_from date, p_to date, p_book text default null)
returns table (account_id bigint, code text, name text, type text, opening numeric, debit numeric, credit numeric, closing numeric)
language sql stable as $$
  select a.id, a.code, a.name, a.type,
         coalesce(sum(l.debit - l.credit) filter (where l.date < p_from), 0),
         coalesce(sum(l.debit) filter (where l.date >= p_from), 0),
         coalesce(sum(l.credit) filter (where l.date >= p_from), 0),
         coalesce(sum(l.debit - l.credit), 0)
    from accounting.account a
    left join (accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
               and accounting.in_book(m.journal_id, m.company_id, p_book))
           on l.account_id = a.id and l.date <= p_to
   where a.company_id = p_company_id
   group by a.id order by a.code
$$;
comment on function accounting.trial_balance(bigint, date, date, text) is '@action Trial balance: opening balance, period debit/credit and closing balance per account from posted entries. p_book (a book code, e.g. IFRS) adds that book''s adjustments to the statutory figures. Read-only.';

create or replace function accounting.general_ledger(p_company_id bigint, p_from date, p_to date, p_account_code text default null, p_book text default null)
returns table (account_id bigint, account_code text, account_name text, date date, journal_code text, journal_entry_id bigint, entry_name text, ref text,
               party_id bigint, party_name text, label text, debit numeric, credit numeric, balance numeric, matching_ref text, journal_line_id bigint)
language sql stable as $$
  with opening as (
    select a.id, a.code, a.name, sum(l.debit - l.credit) as amount
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
      join accounting.account a on a.id = l.account_id
     where l.company_id = p_company_id and l.date < p_from and (p_account_code is null or a.code like p_account_code || '%')
     group by a.id having sum(l.debit - l.credit) <> 0),
  moves as (
    select a.id, a.code, a.name, l.date, j.code as journal_code, m.id as entry_id, m.name as entry_name, m.ref, l.party_id, p.name as party_name,
           coalesce(nullif(l.name, ''), m.ref, m.name) as label, l.debit, l.credit, l.matching_ref, l.id as line_id
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
      join accounting.journal j on j.id = m.journal_id
      join accounting.account a on a.id = l.account_id
      left join core.party p on p.id = l.party_id
     where l.company_id = p_company_id and l.date between p_from and p_to and (l.debit <> 0 or l.credit <> 0)
       and (p_account_code is null or a.code like p_account_code || '%'))
  select x.id, x.code, x.name, x.date, x.journal_code, x.entry_id, x.entry_name, x.ref, x.party_id, x.party_name, x.label, x.debit, x.credit,
         coalesce((select o.amount from opening o where o.id = x.id), 0)
           + sum(x.debit - x.credit) over (partition by x.id order by x.sort, x.date, x.entry_name, x.line_id),
         x.matching_ref, x.line_id
    from (select o.id, o.code, o.name, p_from as date, null::text as journal_code, null::bigint as entry_id, null::text as entry_name, null::text as ref,
                 null::bigint as party_id, null::text as party_name, 'Opening balance' as label, 0::numeric as debit, 0::numeric as credit,
                 null::text as matching_ref, null::bigint as line_id, 0 as sort from opening o
          union all
          select mv.id, mv.code, mv.name, mv.date, mv.journal_code, mv.entry_id, mv.entry_name, mv.ref, mv.party_id, mv.party_name, mv.label, mv.debit, mv.credit,
                 mv.matching_ref, mv.line_id, 1 from moves mv) x
   order by x.code, x.sort, x.date, x.entry_name, x.line_id
$$;
comment on function accounting.general_ledger(bigint, date, date, text, text) is '@action General ledger: per account, the opening balance at p_from (a first row with no entry) and every posted line from p_from to p_to with its journal, entry, partner and label, and the running balance (debit positive). p_account_code keeps the accounts whose code starts with it; p_book adds a book''s adjustments. Read-only.';

create or replace function accounting.financial_report(p_report text, p_company_id bigint, p_from date, p_to date)
returns table (code text, name text, parent_code text, sequence int, amount numeric) language sql stable as $$
  select r.code, r.name, r.parent_code, r.sequence,
         r.sign * coalesce((select sum(l.debit - l.credit)
              from accounting.journal_line l
              join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
              join accounting.account a on a.id = l.account_id
             where l.company_id = p_company_id and l.date <= p_to
               -- balance-sheet lines are cumulative; tax-grid lines are always for the period
               and (l.date >= p_from or (cardinality(r.tax_tags) = 0 and a.type not in ('income', 'other_income', 'expense', 'other_expense', 'depreciation', 'cost_of_sales')))
               and (a.type = any(r.account_types)
                    or exists (select 1 from unnest(r.account_code_prefixes) x where a.code like x || '%')
                    or a.tags && r.account_tags
                    or l.tax_tags && r.tax_tags)), 0)
    from accounting.report_line r
   where r.report = p_report
   order by r.sequence, r.code
$$;
comment on function accounting.financial_report(text, bigint, date, date) is '@action Evaluate a configured financial statement (balance_sheet, profit_loss, tax_return ...) for a period: one amount per report line. Balance-sheet account types are cumulative to p_to. Read-only.';

create or replace function accounting.is_closing_entry(p_journal_entry_id bigint) returns boolean language sql stable as $$
  select exists (select 1 from accounting.fiscal_year f where f.closing_entry_id = p_journal_entry_id)
      or exists (select 1 from accounting.book_closing b where b.journal_entry_id = p_journal_entry_id)
$$;
comment on function accounting.is_closing_entry(bigint) is 'Whether an entry closes a fiscal year (the statutory closing or a book''s): such entries are left out of profit and loss figures.';

create or replace function accounting.period_result(p_company_id bigint, p_from date, p_to date) returns numeric language sql stable as $$
  select coalesce(-sum(l.debit - l.credit), 0)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
    join accounting.account a on a.id = l.account_id and accounting.is_result_type(a.type)
   where l.company_id = p_company_id and l.date between p_from and p_to
     and not accounting.is_closing_entry(m.id)
$$;

create or replace function accounting.closing_balances(p_company_id bigint, p_to date) returns table (account_id bigint, balance numeric) language sql stable as $$
  select l.account_id, sum(l.debit - l.credit)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
    join accounting.account a on a.id = l.account_id and accounting.is_result_type(a.type)
   where l.company_id = p_company_id and l.date <= p_to
   group by l.account_id having sum(l.debit - l.credit) <> 0
$$;
comment on function accounting.closing_balances(bigint, date) is 'Debit-minus-credit balance of each income and expense account of a company up to a date (posted statutory entries): what a year-end closing transfers.';

create or replace function accounting.statement(p_company_id bigint, p_report accounting.statement_kind, p_from date, p_to date,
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

create or replace function accounting.cash_flow_statement(p_company_id bigint, p_from date, p_to date, p_book text default null)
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

create or replace function accounting.fec_lines(p_company_id bigint, p_from date, p_to date)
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

create or replace function accounting.book_close_year(p_book_id bigint, p_fiscal_year_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.vat_tagged_lines(p_company_id bigint, p_from date, p_to date)
returns table (journal_line_id bigint, tags text[], documents text, amount numeric) language sql stable as $$
  -- a cash-basis release (accounting.cash_basis_entry) is reported as the invoice or bill it comes from, on its payment date
  select l.id, l.tax_tags,
         case when x.type like '%credit_note' then 'credit_notes' else 'invoices' end,
         l.balance * accounting.journal_entry_sign(x.type) * case when x.type like '%credit_note' then -1 else 1 end
           * coalesce((select sign(d.factor_percent)
                         from accounting.tax_distribution d
                        where l.tax_id is not null and d.tax_id = l.tax_id and d.tags = l.tax_tags
                          and d.document_type = case when x.type like '%credit_note' then 'refund' else 'invoice' end
                        order by (d.account_id is not distinct from l.account_id) desc, d.id limit 1), 1)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.journal j on j.id = m.journal_id and j.book_id is null
    cross join lateral (select coalesce((select om.type from accounting.journal_line ol join accounting.journal_entry om on om.id = ol.journal_entry_id
                                          where ol.id = l.cash_basis_line_id), m.type) as type) x
   where l.company_id = p_company_id and l.date between p_from and p_to and cardinality(l.tax_tags) > 0
$$;
comment on function accounting.vat_tagged_lines(bigint, date, date) is 'Posted lines with VAT return tags in a period, signed as documents (credit notes negative); cash-basis releases count as the invoice or bill they come from. Statutory books only (no adjustment book). Used by accounting.vat_return.';

create or replace function accounting.vat_return_file(p_vat_filing_id bigint, p_format accounting.vat_file_format default null)
returns jsonb language plpgsql stable as $$
declare
  f accounting.vat_filing; p core.party; v_format text; v_label text; v_month boolean; v_quarter boolean; v_xml xml; v_doc jsonb; v_vat text;
begin
  perform core.require_row('accounting.vat_filing', p_vat_filing_id, 'read');
  select * into f from accounting.vat_filing where id = p_vat_filing_id;
  select pa.* into p from core.company k join core.party pa on pa.id = k.party_id where k.id = f.company_id;
  v_format := coalesce(p_format, case f.country_code when 'BE' then 'intervat_xml' when 'GB' then 'hmrc_json' else 'json' end);
  v_label := accounting.vat_period_label(f.date_from, f.date_to);

  if v_format = 'intervat_xml' then
    if f.country_code <> 'BE' then perform core.fail('format_not_available', 'Intervat XML is the Belgian return format', 'Use json.', 'format'); end if;
    v_vat := regexp_replace(coalesce(p.vat, ''), '^BE', '');
    if v_vat !~ '^[01][0-9]{9}$' then
      perform core.fail('company_vat_missing', 'the company has no Belgian VAT number', 'Set the VAT number (BE0123456749) on the company''s party.');
    end if;
    v_month := f.date_from = date_trunc('month', f.date_from)::date and f.date_to = (date_trunc('month', f.date_from) + interval '1 month - 1 day')::date;
    v_quarter := f.date_from = date_trunc('quarter', f.date_from)::date and f.date_to = (date_trunc('quarter', f.date_from) + interval '3 months - 1 day')::date;
    if not (v_month or v_quarter) then
      perform core.fail('period_not_supported', 'an Intervat return covers one calendar month or quarter', 'Prepare the return for a month or a quarter.');
    end if;
    v_xml := xmlelement(name "ns2:VATConsignment",
               xmlattributes('http://www.minfin.fgov.be/InputCommon' as "xmlns", 'http://www.minfin.fgov.be/VATConsignment' as "xmlns:ns2", 1 as "VATDeclarationsNbr"),
               xmlelement(name "ns2:VATDeclaration", xmlattributes(1 as "SequenceNumber", left(coalesce(f.name, v_label), 50) as "DeclarantReference"),
                 xmlelement(name "ns2:Declarant",
                   xmlelement(name "VATNumber", v_vat), xmlelement(name "Name", p.name),
                   xmlforest(p.street as "Street", p.zip as "PostCode", p.city as "City"),
                   xmlelement(name "CountryCode", 'BE'),
                   xmlforest(p.email::text as "EmailAddress", p.phone as "Phone")),
                 xmlelement(name "ns2:Period",
                   case when v_month then xmlelement(name "ns2:Month", extract(month from f.date_from)::int)
                        else xmlelement(name "ns2:Quarter", extract(quarter from f.date_from)::int) end,
                   xmlelement(name "ns2:Year", extract(year from f.date_from)::int)),
                 xmlelement(name "ns2:Data",
                   (select xmlagg(xmlelement(name "ns2:Amount", xmlattributes(b.export_code as "GridNumber"), to_char((f.amounts ->> b.code)::numeric, 'FM9999999999990.00'))
                                  order by b.export_code::int)
                      from accounting.vat_return_box b
                     where b.country_code = 'BE' and b.kind = 'box' and b.export_code is not null
                       and ((f.amounts ->> b.code)::numeric <> 0 or (b.code = '71' and (f.amounts ->> '72')::numeric = 0)))),
                 xmlelement(name "ns2:ClientListingNihil", 'NO'),
                 xmlelement(name "ns2:Ask", xmlattributes('NO' as "Restitution", 'NO' as "Payment"))));
    return jsonb_build_object('filename', format('vat-return-BE-%s-%s.xml', v_vat, v_label), 'content_type', 'application/xml',
                              'content', '<?xml version="1.0" encoding="UTF-8"?>' || chr(10) || v_xml::text);

  elsif v_format = 'hmrc_json' then
    if f.country_code <> 'GB' then perform core.fail('format_not_available', 'the HMRC MTD body is the UK return format', 'Use json.', 'format'); end if;
    if f.period_key is null then
      perform core.fail('period_key_required', 'the filing has no HMRC period key',
                        'Set period_key on the filing from the open obligation (GET /organisations/vat/{vrn}/obligations), e.g. 24A1.', 'period_key');
    end if;
    select jsonb_object_agg(b.export_code, (f.amounts ->> b.code)::numeric) into v_doc
      from accounting.vat_return_box b where b.country_code = 'GB' and b.kind = 'box' and b.export_code is not null;
    v_doc := jsonb_build_object('periodKey', f.period_key) || v_doc || jsonb_build_object('finalised', true);
    return jsonb_build_object('filename', format('vat-return-GB-%s.json', f.period_key), 'content_type', 'application/json',
                              'content', jsonb_pretty(v_doc));

  elsif v_format = 'json' then
    select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'label', b.label, 'amount', (f.amounts ->> b.code)::numeric) order by b.sequence, b.code), '[]')
      into v_doc from accounting.vat_return_box b where b.country_code = f.country_code and b.kind <> 'internal';
    v_doc := jsonb_build_object(
      'country', f.country_code,
      'form', case f.country_code when 'BE' then '625' when 'FR' then '3310-CA3-SD' when 'NL' then 'aangifte omzetbelasting' when 'GB' then 'VAT100'
                                  when 'LU' then case when f.date_to - f.date_from < 40 then 'TVA_DECM' when f.date_to - f.date_from < 100 then 'TVA_DECT' else 'TVA_DECA' end else 'VAT' end,
      'declarant', jsonb_build_object('name', p.name, 'vat', p.vat),
      'period', jsonb_build_object('from', f.date_from, 'to', f.date_to, 'label', v_label),
      'currency', (select code from core.currency where id = f.currency_id),
      'is_amendment', f.is_amendment, 'state', f.state, 'net_due', f.net_due,
      'boxes', v_doc);
    return jsonb_build_object('filename', format('vat-return-%s-%s.json', f.country_code, v_label), 'content_type', 'application/json',
                              'content', jsonb_pretty(v_doc));
  end if;
  perform core.fail('format_unknown', format('unknown format %s', v_format), 'Use intervat_xml (BE), hmrc_json (GB) or json.', 'format');
  return null;
end $$;
comment on function accounting.vat_return_file(bigint, accounting.vat_file_format) is '@action The file to transmit for a prepared VAT return, from its frozen amounts: {filename, content_type, content}. p_format intervat_xml (default for BE: Intervat VATConsignment XML, monthly or quarterly), hmrc_json (default for GB: the body of HMRC MTD POST /organisations/vat/{vrn}/returns; needs period_key) or json (default for FR, LU, NL: the official box codes and amounts). Nothing is sent: you upload or post it yourself. Read-only.';

create or replace function accounting.vat_prorata_adjust(p_company_id bigint, p_from date, p_to date, p_percent numeric) returns jsonb
language plpgsql set app.action = 'on' as $$
declare v_acc bigint; v_target numeric := 0; v_entry bigint; v_lines jsonb := '[]'; g record; v_id bigint; v_dec int;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if p_percent is null or p_percent < 0 or p_percent > 100 then perform core.fail('percent_invalid', 'the deductible percentage is between 0 and 100', null, 'percent'); end if;
  v_acc := accounting.setting_id(p_company_id, 'vat_non_deductible_account_id');
  if v_acc is null then perform core.fail('missing_account', 'no account for non-deductible VAT', 'Set the company setting vat_non_deductible_account_id.'); end if;
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = p_company_id;
  -- deductible input VAT of the period: tax lines of purchase taxes on vendor documents, on a positive distribution
  -- (the deductible side; the self-assessed side of a reverse charge is left alone), per account, tax and tags
  for g in
    select l.account_id, l.tax_id, l.tax_tags, sum(l.debit - l.credit) as vat,
           -- what earlier runs inside the period already took off this account, tax and tags
           coalesce((select sum(p.debit - p.credit) from accounting.journal_line p
                       join accounting.journal_entry pm on pm.id = p.journal_entry_id and pm.state = 'posted'
                       join accounting.vat_prorata vp on vp.journal_entry_id = pm.id and vp.company_id = p_company_id
                      where p.account_id = l.account_id and p.tax_id is not distinct from l.tax_id and p.tax_tags = l.tax_tags
                        and vp.date_from >= p_from and vp.date_to <= p_to), 0) as earlier
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.tax t on t.id = l.tax_id and t.usage = 'purchase' and not t.is_withholding
      join accounting.tax_distribution d on d.id = l.tax_distribution_id and d.factor_percent > 0
     where l.company_id = p_company_id and l.kind = 'tax' and m.type like 'vendor_%' and l.date between p_from and p_to
     group by l.account_id, l.tax_id, l.tax_tags
  loop
    v_target := v_target + round(g.vat * (100 - p_percent) / 100.0, coalesce(v_dec, 2));
    -- this run books what is non-deductible at p_percent, less what earlier runs booked (a negative amount on the VAT account)
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('account_id', g.account_id, 'tax_id', g.tax_id, 'tax_tags', g.tax_tags,
                                                               'amount', -round(g.vat * (100 - p_percent) / 100.0, coalesce(v_dec, 2)) - g.earlier));
  end loop;
  insert into accounting.vat_prorata (company_id, date_from, date_to, percent, non_deductible) values (p_company_id, p_from, p_to, p_percent, v_target)
  returning id into v_id;
  if exists (select 1 from jsonb_array_elements(v_lines) x where (x ->> 'amount')::numeric <> 0) then
    insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref)
    values (p_company_id, accounting.setting_id(p_company_id, 'misc_journal_id'), 'entry', accounting.open_date(p_company_id, p_to),
            (select currency_id from core.company where id = p_company_id), format('VAT pro rata %s%% %s..%s', p_percent, p_from, p_to))
    returning id into v_entry;
    -- the input VAT account and its return box go down; the cost goes up
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, tax_id, tax_tags)
    select v_entry, p_company_id, (x ->> 'account_id')::bigint, 'Non-deductible VAT (pro rata)',
           greatest((x ->> 'amount')::numeric, 0), greatest(-(x ->> 'amount')::numeric, 0), (x ->> 'tax_id')::bigint,
           array(select jsonb_array_elements_text(x -> 'tax_tags'))
      from jsonb_array_elements(v_lines) x where (x ->> 'amount')::numeric <> 0;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
    select v_entry, p_company_id, v_acc, 'Non-deductible VAT (pro rata)', greatest(-sum((x ->> 'amount')::numeric), 0), greatest(sum((x ->> 'amount')::numeric), 0)
      from jsonb_array_elements(v_lines) x;
    perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
    update accounting.vat_prorata set journal_entry_id = v_entry where id = v_id;
  end if;
  return jsonb_build_object('vat_prorata_id', v_id, 'non_deductible', v_target, 'journal_entry_id', v_entry);
end $$;
comment on function accounting.vat_prorata_adjust(bigint, date, date, numeric) is '@action Apply the pro rata of deduction to a period: of the input VAT booked on vendor documents dated in it, only p_percent stays deductible; the rest moves to vat_non_deductible_account_id (a cost), with the tags of its VAT return box so the deductible VAT reported falls with it. Run it with the provisional rate each period and with the definitive rate over the whole year: each run books only the difference with the runs inside its period. Returns {vat_prorata_id, non_deductible, journal_entry_id}.';

create or replace function accounting.consolidated_trial_balance(p_parent_company_id bigint, p_from date, p_to date,
                                                      p_currency_id bigint default null, p_eliminate boolean default true)
returns table (code text, name text, type text, companies int, balance numeric, eliminated numeric, consolidated numeric)
language plpgsql stable as $$
declare v_cur bigint; v_dec int;
begin
  perform accounting.require_company_access(p_parent_company_id);
  select coalesce(p_currency_id, c.currency_id) into v_cur from core.company c where c.id = p_parent_company_id;
  if v_cur is null then perform core.fail('not_found', format('company %s not found', p_parent_company_id)); end if;
  if p_from > p_to then perform core.fail('period_invalid', 'p_from is after p_to'); end if;
  select decimals into v_dec from core.currency where id = v_cur;
  return query
  with recursive grp as (
    -- the group: companies consolidated in full, any depth, with the share the parent holds through the chain; associates
    -- (equity method) hang off them; companies left out (none), and what is below an associate, are not consolidated
    select c.id, c.currency_id, c.party_id, c.parent_id, 'full'::text as method, 1::numeric as share, null::text as inv_code, true as is_root
      from core.company c where c.id = p_parent_company_id
    union all
    select c.id, c.currency_id, c.party_id, c.parent_id, c.consolidation_method, grp.share * c.ownership_percent / 100.0, c.investment_account_code, false
      from core.company c join grp on c.parent_id = grp.id
     where grp.method = 'full' and c.consolidation_method <> 'none'),
  fx as (
    select g.id as company_id, g.currency_id,
           accounting.group_rate(p_parent_company_id, g.currency_id, v_cur, p_to) as closing,
           (select avg(accounting.group_rate(p_parent_company_id, g.currency_id, v_cur, d::date))
              from generate_series(p_from, p_to, interval '1 day') d) as average
      from grp g),
  ln as (
    select l.company_id, a.code, a.name, a.type, l.date,
           case when a.type in ('income','other_income','expense','other_expense','depreciation','cost_of_sales')
                then case when l.date >= p_from then 'pl' else 'prior' end
                when a.type in ('equity','current_year_result') then 'equity' else 'bs' end as cls,
           coalesce(p_eliminate and core.account_holder(l.party_id) in (select g.party_id from grp g where g.id <> l.company_id and g.method = 'full'), false) as ic,
           sum(l.debit - l.credit) as bal
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
      join accounting.account a on a.id = l.account_id
     where l.company_id in (select g.id from grp g) and l.date <= p_to
     group by 1, 2, 3, 4, 5, 6, 7),
  tr0 as (
    select ln.company_id, ln.code, ln.name, ln.type, ln.cls, ln.ic, g.method, g.share, g.is_root, g.inv_code,
           ln.bal * case ln.cls when 'bs' then fx.closing when 'pl' then fx.average
                                else accounting.group_rate(p_parent_company_id, fx.currency_id, v_cur, ln.date) end as amt
      from ln join fx on fx.company_id = ln.company_id join grp g on g.id = ln.company_id),
  -- the parent's investment in a subsidiary or associate, on the account its investment_account_code names
  inv as (
    select t.company_id, t.code, t.cls, sub.id as sub_id, sub.method as sub_method, t.amt
      from tr0 t join grp sub on sub.parent_id = t.company_id and sub.inv_code = t.code and t.cls = 'bs'
     where p_eliminate),
  tr as (
    select case when t.cls = 'prior' then 'RETAINED' else t.code end as code,
           case when t.cls = 'prior' then 'Results of prior periods' when t.is_root then t.name end as parent_name,
           case when t.cls = 'prior' then 'Results of prior periods' else t.name end as any_name,
           case when t.cls = 'prior' then 'equity' else t.type end as type,
           t.company_id, t.amt,
           case when t.ic then t.amt else 0 end as ic_elim,
           -- the minority share of a subsidiary's equity and earlier results goes to non-controlling interests
           case when p_eliminate and not t.is_root and t.cls in ('equity', 'prior') then (1 - t.share) * t.amt else 0 end
           -- the group's share of its capital and reserves is eliminated against the parent's investment
           + case when p_eliminate and not t.is_root and t.cls = 'equity' and t.inv_code is not null then t.share * t.amt else 0 end
           -- and so is the investment itself
           + case when t.cls = 'bs' and exists (select 1 from inv i where i.company_id = t.company_id and i.code = t.code) then t.amt else 0 end as other_elim
      from tr0 t where t.method = 'full'),
  acc as (
    select tr.code, coalesce(max(tr.parent_name), min(tr.any_name)) as name, min(tr.type) as type, count(distinct tr.company_id)::int as companies,
           round(sum(tr.amt), v_dec) as balance, round(sum(tr.ic_elim), v_dec) as ic_eliminated, round(sum(tr.ic_elim + tr.other_elim), v_dec) as eliminated
      from tr group by tr.code),
  sub as (
    select g.id, g.share, g.inv_code,
           coalesce(sum(t.amt) filter (where t.cls in ('equity', 'prior', 'pl')), 0) as equity_and_results,
           coalesce(sum(t.amt) filter (where t.cls = 'pl'), 0) as result,
           coalesce(sum(t.amt) filter (where t.cls = 'equity'), 0) as capital,
           coalesce(sum(t.amt) filter (where t.cls = 'bs'), 0) as net_assets
      from grp g left join tr0 t on t.company_id = g.id
     where not g.is_root group by g.id, g.share, g.inv_code),
  extra as (
    select 'CTA'::text as code, 'Cumulative translation difference'::text as name, 'equity'::text as type,
           (select count(*)::int from grp where method = 'full') as companies, -coalesce((select sum(a.balance) from acc a), 0) as balance, 0::numeric as eliminated
    union all
    select 'IC-DIFF', 'Intercompany elimination difference', 'current_liability', 0, 0::numeric, -coalesce((select sum(a.ic_eliminated) from acc a), 0)
     where p_eliminate
    union all  -- full consolidation below 100 percent: the minority's share of equity and results, and of the period's result
    select 'NCI', 'Non-controlling interests', 'equity', 0, 0::numeric,
           -round(coalesce((select sum((1 - s.share) * s.equity_and_results) from sub s join grp g on g.id = s.id and g.method = 'full'), 0), v_dec)
     where p_eliminate and exists (select 1 from grp where method = 'full' and share < 1)
    union all
    select 'NCI-RESULT', 'Result attributable to non-controlling interests', 'expense', 0, 0::numeric,
           round(coalesce((select sum((1 - s.share) * s.result) from sub s join grp g on g.id = s.id and g.method = 'full'), 0), v_dec)
     where p_eliminate and exists (select 1 from grp where method = 'full' and share < 1)
    union all  -- the investments eliminated against the share of capital and reserves: the difference is goodwill
    select 'GOODWILL', 'Goodwill on consolidation', 'non_current_asset', 0, 0::numeric,
           -round(coalesce((select sum(i.amt) from inv i where i.sub_method = 'full'), 0)
                  + coalesce((select sum(s.share * s.capital) from sub s join grp g on g.id = s.id and g.method = 'full' where s.inv_code is not null), 0), v_dec)
     where p_eliminate and exists (select 1 from inv where sub_method = 'full')
    union all  -- associates: one line for the share of their net assets, one for the share of their result
    select 'ASSOC', 'Investments in associates (equity method)', 'non_current_asset', count(*)::int,
           round(sum(s.share * s.net_assets), v_dec), 0::numeric
      from sub s join grp g on g.id = s.id and g.method = 'equity' having count(*) > 0
    union all
    select 'ASSOC-RESULT', 'Share of the result of associates', 'other_income', count(*)::int, round(sum(s.share * s.result), v_dec), 0::numeric
      from sub s join grp g on g.id = s.id and g.method = 'equity' having count(*) > 0
    union all
    select 'ASSOC-RESERVES', 'Share of the reserves of associates', 'equity', count(*)::int,
           -round(sum(s.share * s.net_assets), v_dec) - round(sum(s.share * s.result), v_dec),
           -round(coalesce((select sum(i.amt) from inv i where i.sub_method = 'equity'), 0), v_dec)
      from sub s join grp g on g.id = s.id and g.method = 'equity' having count(*) > 0)
  select x.code, x.name, x.type, x.companies, x.balance, x.eliminated, x.balance - x.eliminated
    from (select a.code, a.name, a.type, a.companies, a.balance, a.eliminated, 0 as ord from acc a
          union all select e.code, e.name, e.type, e.companies, e.balance, e.eliminated, 1 from extra e) x
   order by x.ord, x.code;
end $$;
comment on function accounting.consolidated_trial_balance(bigint, date, date, bigint, boolean) is '@action Consolidated trial balance of a parent company and its group (core.company.parent_id, any depth) in one currency (default: the parent''s), using the parent''s exchange rates: assets and liabilities at the closing rate of p_to, income and expenses of the period at the period-average rate, equity and earlier results (RETAINED line) at historical rates, with the cumulative translation difference on the CTA line. Companies are taken by their consolidation_method: full (accounts matched by code), equity (associates: ASSOC, ASSOC-RESULT and ASSOC-RESERVES lines for the group''s share of their net assets and result) or none (left out). With p_eliminate: balances between fully consolidated companies are eliminated (mismatches on IC-DIFF); below 100 percent ownership the minority''s share of equity and results moves to NCI, with NCI-RESULT showing its share of the period''s result; a parent''s investment (investment_account_code) is eliminated against its share of capital and reserves, the difference on GOODWILL. Statutory books only. Columns: balance (translated), eliminated, consolidated = balance - eliminated. Read-only.';

create or replace function accounting.lease_confirm(p_lease_id bigint) returns int language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.lease_post(p_company_id bigint default core.company_id(), p_up_to date default current_date) returns int language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.lease_job() returns int language plpgsql as $$
declare c bigint; n int := 0;
begin
  for c in select distinct company_id from accounting.lease where state = 'running' loop
    perform core.trust_begin(); n := n + accounting.lease_post(c, current_date); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.lease_job() is 'Job: posts the lease months due in every company. Returns the number posted.';

create or replace function accounting.provision_book(p_provision_id bigint, p_kind text, p_amount numeric, p_date date, p_counter_account_id bigint, p_note text)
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

create or replace function accounting.provision_recognise(p_company_id bigint, p_name text, p_amount numeric, p_date date default current_date,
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
  insert into accounting.provision (company_id, name, kind, party_id, liability_account_id, expense_account_id, expected_on)
  values (p_company_id, p_name, p_kind, p_party_id, v_liab, v_exp, p_expected_on) returning id into v_id;
  perform accounting.provision_book(v_id, 'recognised', p_amount, p_date, null, null);
  return v_id;
end $$;
comment on function accounting.provision_recognise(bigint, text, numeric, date, bigint, bigint, bigint, text, date) is '@action Recognise a provision at its best estimate: posts it (expense against the provision liability; accounts given, else the company settings provision_expense_account_id and provision_liability_account_id). Returns the provision id.';

create or replace function accounting.provision_adjust(p_provision_id bigint, p_amount numeric, p_date date default current_date, p_note text default null) returns bigint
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

create or replace function accounting.provision_use(p_provision_id bigint, p_amount numeric, p_account_id bigint, p_date date default current_date, p_note text default null) returns bigint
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

create or replace function accounting.provision_register(p_company_id bigint, p_from date, p_to date)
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

create or replace function accounting.allocation_rule_run(p_rule_id bigint, p_from date, p_to date) returns bigint language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.allocation_run_cancel(p_run_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.allocation_run', p_run_id, 'write');
  delete from accounting.analytic_entry where allocation_run_id = p_run_id;
  update accounting.allocation_run set state = 'cancelled' where id = p_run_id and state = 'done';
  if not found then perform core.fail('allocation_cancelled', 'the run is already cancelled'); end if;
end $$;
comment on function accounting.allocation_run_cancel(bigint) is '@action Cancel an allocation run: its analytic entries are removed, so the period can be allocated again. [when state in (done)]';

create or replace function accounting.load_pack(p_company_id bigint, p_pack jsonb) returns jsonb language plpgsql set app.action = 'on' as $$
declare
  d jsonb := coalesce(p_pack -> 'defaults', '{}'); v_digits int := coalesce((p_pack ->> 'code_digits')::int, 6);
  v_country bigint; r record; v_bank bigint; v_cash bigint; v_susp bigint; v_code text;
  v_inv bigint; v_bill bigint; v_misc bigint; v_exch bigint; v_bnk bigint; v_csh bigint; v_na int; v_nt int; v_nf int;
begin
  perform core.require('accounting', 'admin');
  if not exists (select 1 from core.company where id = p_company_id) then perform core.fail('not_found', 'company not found'); end if;
  if (select settings ? 'localisation_pack' from core.company where id = p_company_id) then
    perform core.fail('pack_loaded', format('company already uses pack %s', (select settings ->> 'localisation_pack' from core.company where id = p_company_id)),
                      'A company keeps one chart of accounts; create another company for another country.');
  end if;
  select id into v_country from core.country where code = p_pack ->> 'country';
  if v_country is null then perform core.fail('unknown_country', format('pack country %s is not in core.country', p_pack ->> 'country')); end if;

  for r in select key, value from jsonb_each(coalesce(p_pack -> 'country_groups', '{}')) loop
    update core.country set groups = array_append(groups, r.key)
     where code in (select jsonb_array_elements_text(r.value)) and not r.key = any(groups);
  end loop;

  -- chart of accounts
  insert into accounting.account (company_id, code, name, type, is_reconcilable, tags)
  select p_company_id, a ->> 'code', a ->> 'name', a ->> 'type',
         coalesce((a ->> 'is_reconcilable')::boolean, false) or a ->> 'type' in ('receivable', 'payable'),
         coalesce(array(select jsonb_array_elements_text(a -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'accounts') a
  on conflict (company_id, code) do nothing;
  get diagnostics v_na = row_count;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.account', acc.id, 'name', t.key, t.value
    from jsonb_array_elements(p_pack -> 'accounts') a join accounting.account acc on acc.company_id = p_company_id and acc.code = a ->> 'code',
         jsonb_each_text(coalesce(a -> 'translations', '{}')) t
  on conflict do nothing;

  -- taxes (names must be unique per usage: later duplicates get their key appended)
  insert into accounting.tax (company_id, code, name, label, usage, computation, amount, tax_included, affects_later_taxes, affected_by_earlier_taxes,
                              tax_group, tax_point, scope, base_tags_invoice, base_tags_refund, country_id, legal_notes, sequence, active)
  select p_company_id, x ->> 'key',
         (x ->> 'name') || case when row_number() over (partition by x ->> 'name', x ->> 'usage' order by ord) > 1 then ' (' || (x ->> 'key') || ')' else '' end,
         coalesce(x ->> 'label', x ->> 'name'), x ->> 'usage', x ->> 'computation', (x ->> 'amount')::numeric,
         coalesce((x ->> 'tax_included')::boolean, false), coalesce((x ->> 'affects_later_taxes')::boolean, false), coalesce((x ->> 'affected_by_earlier_taxes')::boolean, true),
         coalesce(x ->> 'group', 'Taxes'), coalesce(x ->> 'tax_point', 'invoice'), x ->> 'scope',
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'invoice')), '{}'),
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'refund')), '{}'),
         v_country, x ->> 'legal_notes', coalesce((x ->> 'sequence')::int, 10), coalesce((x ->> 'active')::boolean, true)
    from jsonb_array_elements(p_pack -> 'taxes') with ordinality t(x, ord);
  get diagnostics v_nt = row_count;
  update accounting.tax t set child_tax_ids = array(select c.id from accounting.tax c, jsonb_array_elements_text(x -> 'children') k
                                                     where c.company_id = p_company_id and c.code = k)
    from jsonb_array_elements(p_pack -> 'taxes') x
   where t.company_id = p_company_id and t.code = x ->> 'key' and jsonb_array_length(coalesce(x -> 'children', '[]')) > 0;
  insert into accounting.tax_distribution (tax_id, document_type, factor_percent, account_id, tags)
  select t.id, ds ->> 'document_type', coalesce((ds ->> 'factor_percent')::numeric, 100),
         (select a.id from accounting.account a where a.company_id = p_company_id and a.code = ds ->> 'account'),
         coalesce(array(select jsonb_array_elements_text(ds -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_array_elements(coalesce(x -> 'distribution', '[]')) ds;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax', t.id, 'name', tr.key, tr.value
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_each_text(coalesce(x -> 'translations', '{}')) tr
  on conflict do nothing;

  -- tax regimes and their tax / account replacements
  insert into accounting.tax_regime (company_id, code, name, applies_automatically, requires_vat_number, country_id, country_group, note, sequence)
  select p_company_id, f ->> 'key', f ->> 'name', coalesce((f ->> 'applies_automatically')::boolean, false), coalesce((f ->> 'requires_vat_number')::boolean, false),
         (select id from core.country where code = f ->> 'country'), f ->> 'country_group', f ->> 'note', coalesce((f ->> 'sequence')::int, 10)
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f;
  get diagnostics v_nf = row_count;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'tax', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_map', '[]')) m
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = m ->> 'tax_regime'
    join accounting.tax s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.tax tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'account', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_array_elements(coalesce(f -> 'account_map', '[]')) m
    join accounting.account s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.account tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax_regime', fp.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_each_text(coalesce(f -> 'translations', '{}')) tr
  on conflict do nothing;

  -- liquidity and suspense accounts, then the standard journals
  v_code := rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Bank', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_bank;
  v_code := rpad(coalesce(d ->> 'cash_prefix', '57'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Cash', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_cash;
  select id into v_susp from accounting.account where company_id = p_company_id and code = d ->> 'suspense_account';
  if v_susp is null then
    insert into accounting.account (company_id, code, name, type, is_reconcilable)
    values (p_company_id, rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 2, '0') || '99', 'Bank suspense', 'current_asset', true)
    on conflict (company_id, code) do update set is_reconcilable = true returning id into v_susp;
  end if;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'INV', 'Customer Invoices', 'sale', (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_inv;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'BILL', 'Vendor Bills', 'purchase', (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bill;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'MISC', 'Miscellaneous Operations', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_misc;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'EXCH', 'Exchange Differences', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_exch;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id,
                                  profit_account_id, loss_account_id)
  values (p_company_id, 'BNK', 'Bank', 'bank', v_bank, v_susp, null, null)
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bnk;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id, profit_account_id, loss_account_id)
  values (p_company_id, 'CSH', 'Cash', 'cash', v_cash, v_susp,
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_income_account'),
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_csh;

  update core.company c set
    country_id = coalesce(c.country_id, v_country),
    settings = c.settings || jsonb_strip_nulls(jsonb_build_object(
      'localisation_pack', p_pack ->> 'code',
      'receivable_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'receivable_account'),
      'payable_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'payable_account'),
      'income_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'),
      'expense_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'),
      'exchange_gain_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_gain_account'),
      'exchange_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_loss_account'),
      'stock_valuation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_valuation_account'),
      'stock_variation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_variation_account'),
      'stock_input_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_input_account'),
      'price_difference_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'price_difference_account'),
      'bad_debt_provision_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_provision_account'),
      'bad_debt_expense_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_expense_account'),
      'bad_debt_release_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_release_account'),
      'bad_debt_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_loss_account'),
      'payroll_wages_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_wages_account'),
      'payroll_employer_charges_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_employer_charges_account'),
      'payroll_social_security_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_social_security_account'),
      'payroll_tax_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_tax_account'),
      'payroll_net_payable_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_net_payable_account'),
      'payroll_deductions_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_deductions_account'),
      'asset_revaluation_reserve_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'asset_revaluation_reserve_account'),
      'asset_impairment_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'asset_impairment_account'),
      'provision_liability_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_liability_account'),
      'provision_expense_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_expense_account'),
      'provision_release_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_release_account'),
      'lease_liability_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'lease_liability_account'),
      'lease_interest_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'lease_interest_account'),
      'result_account_id',      (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_account'),
      'result_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_loss_account'),
      'default_sale_tax_id',     (select id from accounting.tax where company_id = p_company_id and code = d ->> 'sale_tax'),
      'default_purchase_tax_id', (select id from accounting.tax where company_id = p_company_id and code = d ->> 'purchase_tax'),
      'sale_journal_id', v_inv, 'purchase_journal_id', v_bill, 'misc_journal_id', v_misc, 'exchange_journal_id', v_exch, 'expense_journal_id', v_bill))
  where c.id = p_company_id;

  insert into core.custom_field (entity, key, label, data_type, options, country_id, help)
  select f ->> 'entity', f ->> 'key', f ->> 'label', f ->> 'data_type', f -> 'options', v_country, f ->> 'help'
    from jsonb_array_elements(coalesce(p_pack -> 'custom_fields', '[]')) f
  on conflict (entity, key) do nothing;

  -- one report line per tax-report tag: the grid totals of the country's VAT return
  insert into accounting.report_line (report, code, name, sequence, tax_tags, sign, country_id)
  select 'tax_grids_' || (p_pack ->> 'code'), tag, 'Grid ' || tag, (row_number() over (order by tag))::int * 10, array[tag],
         case when bool_or(usage = 'sale') then -1 else 1 end, v_country
    from (select unnest(t.base_tags_invoice || t.base_tags_refund) as tag, t.usage from accounting.tax t where t.company_id = p_company_id
          union all
          select unnest(ds.tags), t.usage from accounting.tax_distribution ds join accounting.tax t on t.id = ds.tax_id where t.company_id = p_company_id) x
   group by tag
  on conflict (report, code) do nothing;

  -- statutory balance sheet and profit-and-loss layouts (pack key report_lines), stored once per country as reports
  -- balance_sheet_<pack> and profit_loss_<pack>; evaluated by accounting.statement (sql/20_statements_close.sql)
  insert into accounting.report_line (report, code, name, parent_code, sequence, account_code_prefixes, account_types, sign, country_id)
  select (l ->> 'report') || '_' || (p_pack ->> 'code'), l ->> 'code', l ->> 'name', l ->> 'parent_code', coalesce((l ->> 'sequence')::int, 10),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_code_prefixes')), '{}'),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_types')), '{}'),
         coalesce((l ->> 'sign')::smallint, 1), v_country
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
  on conflict (report, code) do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.report_line', rl.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
    join accounting.report_line rl on rl.report = (l ->> 'report') || '_' || (p_pack ->> 'code') and rl.code = l ->> 'code',
         jsonb_each_text(coalesce(l -> 'translations', '{}')) tr
  on conflict do nothing;

  perform core.emit('accounting.pack.loaded', 'core.company', p_company_id, jsonb_build_object('pack', p_pack ->> 'code'), p_company_id);
  return jsonb_build_object('pack', p_pack ->> 'code', 'accounts', v_na, 'taxes', v_nt, 'tax_regimes', v_nf,
                            'journals', jsonb_build_object('sale', v_inv, 'purchase', v_bill, 'bank', v_bnk, 'cash', v_csh, 'misc', v_misc, 'exchange', v_exch));
end $$;
comment on function accounting.load_pack(bigint, jsonb) is '@action Install a localisation pack on a company: chart of accounts, taxes with their report tags, tax regimes with tax and account mappings, standard journals (INV, BILL, BNK, CSH, MISC, EXCH), default accounts and default taxes, the statutory balance sheet and profit-and-loss layouts (reports balance_sheet_<pack> and profit_loss_<pack>, read with accounting.statement) and the year-end result accounts. p_pack is the content of a packs/<country>.json file (gb, be, fr, lu, nl are provided). A company takes one pack. Returns counts and the journal ids.';

insert into core.job (name, command, schedule, next_run_at) values
 ('accounting.lease_posting', 'select accounting.lease_job()', '1 month', date_trunc('month', now()) + interval '1 month')
on conflict (name) do nothing;

insert into core.setting_definition (key, data_type, description) values
 ('asset_revaluation_reserve_account_id', 'accounting.account id', 'Equity account credited when an asset is revalued upwards (accounting.asset_revalue).'),
 ('asset_impairment_account_id', 'accounting.account id', 'Expense account of asset impairments (accounting.asset_revalue; default: the asset category''s depreciation expense account).'),
 ('vat_non_deductible_account_id', 'accounting.account id', 'Expense account receiving the input VAT made non-deductible by the pro rata of deduction (accounting.vat_prorata_adjust).'),
 ('provision_liability_account_id', 'accounting.account id', 'Default liability account of provisions (accounting.provision_recognise).'),
 ('provision_expense_account_id', 'accounting.account id', 'Default expense account charged when a provision is recognised or increased.'),
 ('provision_release_account_id', 'accounting.account id', 'Default account credited when a provision is released (default: the provision''s expense account).'),
 ('lease_liability_account_id', 'accounting.account id', 'Default lease liability account (accounting.lease, IFRS 16).'),
 ('lease_interest_account_id', 'accounting.account id', 'Default interest expense account of leases.')
on conflict do nothing;

-- customers and visitors never see which staff member created or changed these rows (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, e.entity, f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'accounting'
  cross join (values ('accounting.book'), ('accounting.book_closing'), ('accounting.vat_prorata'), ('accounting.lease'), ('accounting.lease_line'),
                     ('accounting.provision'), ('accounting.provision_movement'), ('accounting.allocation_rule'), ('accounting.allocation_run')) e(entity)
  cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;
