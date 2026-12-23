-- =====================================================================
-- SORlean · 24_tax_consolidation — destination VAT for EU distance sales
-- to consumers (One-Stop Shop), and group consolidation across companies
-- that keep their books in different currencies.
--   * accounting.oss_rate: standard and reduced VAT rates of the 27 member states
--   * accounting.oss_enable: per-country sale taxes and tax regimes, switched on
--     once the EU-wide EUR 10,000 threshold is exceeded or the company opts in
--   * accounting.oss_return: base and VAT per member state and rate for a quarter
--   * accounting.consolidated_trial_balance: parent + subsidiaries in one currency
-- Cash-basis taxes, early-payment discounts, global tax rounding and
-- cross-currency settlement live in the ledger itself (03_accounting).
-- =====================================================================

-- ---------------------------------------------------------------------
-- EU VAT rates for the One-Stop Shop
-- ---------------------------------------------------------------------
create table accounting.oss_rate (
  like core._base including all,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  rate_kind  text not null check (rate_kind in ('standard','reduced','reduced_2','super_reduced')),
  rate       numeric(5,2) not null check (rate >= 0 and rate < 100),
  valid_from date not null,
  source     text,
  unique (country_code, rate_kind, valid_from)
);
comment on table accounting.oss_rate is 'VAT rates of the EU member states used for destination VAT on distance sales to consumers (One-Stop Shop): standard, reduced (lowest reduced rate of at least 5%), reduced_2 (the second reduced rate) and super_reduced (below 5%).';
comment on column accounting.oss_rate.country_code is 'ISO 3166 code of the member state (GR for Greece, which VAT documents write EL).';
comment on column accounting.oss_rate.valid_from is 'Date from which the source confirms the rate. The rate in force on a date is the row with the latest valid_from on or before it.';
comment on column accounting.oss_rate.rate_kind is 'standard: the standard rate; reduced: the lowest reduced rate of at least 5%; reduced_2: the second reduced rate; super_reduced: a rate below 5%. Not every member state has every kind.';
comment on column accounting.oss_rate.rate is 'VAT rate in percent (e.g. 21 for 21%): the mainland rate of the member state.';
comment on column accounting.oss_rate.source is 'Where the rate was taken from (publication or service, and the date it was retrieved), for audit.';

-- Source: European Commission, DG TAXUD, Taxes in Europe Database (TEDB), VAT Retrieval Service
-- (https://ec.europa.eu/taxation_customs/tedb/ws/, operation retrieveVatRates, situationOn 2026-12-01, retrieved
-- 2026-12-15). TEDB answered with its situations of 2026-07-01 (2026-01-01 for CY, GR, PT), used as valid_from.
-- The Commission's printed "VAT rates applied in the Member States of the European Union" was discontinued after
-- its "Situation at 1st January 2021" edition (Taxud.c.1(2021)), which refers readers to TEDB.
-- Mainland rates only: regional rates TEDB also lists are left out (AT 19 Jungholz/Mittelberg, GR 17 islands,
-- PT 16/22 Madeira/Azores, FR 0.9/1.05/8.5/13 Corsica and overseas departments, ES 7, LU super-reduced 8).
insert into accounting.oss_rate (country_code, rate_kind, rate, valid_from) values
('AT','standard',20,'2026-07-01'), ('AT','reduced',10,'2026-07-01'), ('AT','reduced_2',13,'2026-07-01'), ('AT','super_reduced',4.9,'2026-07-01'),
 ('BE','standard',21,'2026-07-01'), ('BE','reduced',6,'2026-07-01'), ('BE','reduced_2',12,'2026-07-01'),
 ('BG','standard',20,'2026-07-01'), ('BG','reduced',9,'2026-07-01'),
 ('CY','standard',19,'2026-01-01'), ('CY','reduced',5,'2026-01-01'), ('CY','reduced_2',9,'2026-01-01'), ('CY','super_reduced',3,'2026-01-01'),
 ('CZ','standard',21,'2026-07-01'), ('CZ','reduced',12,'2026-07-01'),
 ('DE','standard',19,'2026-07-01'), ('DE','reduced',7,'2026-07-01'),
 ('DK','standard',25,'2026-07-01'),
 ('EE','standard',24,'2026-07-01'), ('EE','reduced',9,'2026-07-01'), ('EE','reduced_2',13,'2026-07-01'),
 ('ES','standard',21,'2026-07-01'), ('ES','reduced',10,'2026-07-01'), ('ES','super_reduced',4,'2026-07-01'),
 ('FI','standard',25.5,'2026-07-01'), ('FI','reduced',10,'2026-07-01'), ('FI','reduced_2',13.5,'2026-07-01'),
 ('FR','standard',20,'2026-07-01'), ('FR','reduced',5.5,'2026-07-01'), ('FR','reduced_2',10,'2026-07-01'), ('FR','super_reduced',2.1,'2026-07-01'),
 ('GR','standard',24,'2026-01-01'), ('GR','reduced',6,'2026-01-01'), ('GR','reduced_2',13,'2026-01-01'), ('GR','super_reduced',4,'2026-01-01'),
 ('HR','standard',25,'2026-07-01'), ('HR','reduced',5,'2026-07-01'), ('HR','reduced_2',13,'2026-07-01'),
 ('HU','standard',27,'2026-07-01'), ('HU','reduced',5,'2026-07-01'), ('HU','reduced_2',18,'2026-07-01'),
 ('IE','standard',23,'2026-07-01'), ('IE','reduced',9,'2026-07-01'), ('IE','reduced_2',13.5,'2026-07-01'),
 ('IT','standard',22,'2026-07-01'), ('IT','reduced',5,'2026-07-01'), ('IT','reduced_2',10,'2026-07-01'), ('IT','super_reduced',4,'2026-07-01'),
 ('LT','standard',21,'2026-07-01'), ('LT','reduced',5,'2026-07-01'), ('LT','reduced_2',12,'2026-07-01'),
 ('LU','standard',17,'2026-07-01'), ('LU','reduced',8,'2026-07-01'), ('LU','reduced_2',14,'2026-07-01'), ('LU','super_reduced',3,'2026-07-01'),
 ('LV','standard',21,'2026-07-01'), ('LV','reduced',5,'2026-07-01'), ('LV','reduced_2',12,'2026-07-01'),
 ('MT','standard',18,'2026-07-01'), ('MT','reduced',5,'2026-07-01'), ('MT','reduced_2',7,'2026-07-01'),
 ('NL','standard',21,'2026-07-01'), ('NL','reduced',9,'2026-07-01'),
 ('PL','standard',23,'2026-07-01'), ('PL','reduced',5,'2026-07-01'), ('PL','reduced_2',8,'2026-07-01'),
 ('PT','standard',23,'2026-01-01'), ('PT','reduced',6,'2026-01-01'), ('PT','reduced_2',13,'2026-01-01'),
 ('RO','standard',21,'2026-07-01'), ('RO','reduced',11,'2026-07-01'),
 ('SE','standard',25,'2026-07-01'), ('SE','reduced',6,'2026-07-01'), ('SE','reduced_2',12,'2026-07-01'),
 ('SI','standard',22,'2026-07-01'), ('SI','reduced',5,'2026-07-01'), ('SI','reduced_2',9.5,'2026-07-01'),
 ('SK','standard',23,'2026-07-01'), ('SK','reduced',5,'2026-07-01'), ('SK','reduced_2',19,'2026-07-01');
update accounting.oss_rate set source = 'European Commission TEDB VAT Retrieval Service, situationOn 2026-12-01 (retrieved 2026-12-15)';

create function accounting.oss_rate_on(p_country_code text, p_rate_kind text, p_on date default current_date) returns numeric language sql stable as $$
  select rate from accounting.oss_rate where country_code = p_country_code and rate_kind = p_rate_kind
   order by (valid_from <= p_on) desc, case when valid_from <= p_on then valid_from end desc nulls last, valid_from limit 1
$$;
comment on function accounting.oss_rate_on(text, text, date) is 'VAT rate of a member state and rate kind in force on a date (the earliest known rate before the first valid_from).';

create function accounting.require_company_access(p_company_id bigint) returns void language plpgsql stable as $$
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if p_company_id is null or not (p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('company %s not found or not accessible', p_company_id), 'Pass one of the companies of your request.', 'company_id');
  end if;
end $$;
comment on function accounting.require_company_access(bigint) is 'Raises not_found unless the company is one of the request''s companies (skipped for maintenance sessions and trusted inner calls).';

-- ---------------------------------------------------------------------
-- Threshold: EUR 10,000 of intra-EU distance sales to consumers in the current or the previous calendar year
-- (Art. 59c of the VAT Directive 2006/112/EC). Counted from posted customer invoices and credit notes under the
-- company's "EU B2C" tax regime or one of its OSS regimes, net of tax, converted to EUR at the invoice date.
-- ---------------------------------------------------------------------
create function accounting.oss_threshold(p_company_id bigint, p_on date default current_date) returns jsonb language plpgsql stable as $$
declare v_eur bigint := (select id from core.currency where code = 'EUR'); v_ccy bigint; v_cur numeric; v_prev numeric; v_opt boolean;
begin
  perform accounting.require_company_access(p_company_id);
  select currency_id, coalesce((settings ->> 'oss_opt_in')::boolean, false) into v_ccy, v_opt from core.company where id = p_company_id;
  select coalesce(sum(x.eur) filter (where extract(year from x.date) = extract(year from p_on)), 0),
         coalesce(sum(x.eur) filter (where extract(year from x.date) = extract(year from p_on) - 1), 0)
    into v_cur, v_prev
    from (select l.date, core.convert(-(l.debit - l.credit), v_ccy, v_eur, p_company_id, l.date) as eur
            from accounting.journal_line l
            join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
            join accounting.tax_regime r on r.id = m.tax_regime_id
           where m.company_id = p_company_id and m.type in ('customer_invoice','customer_credit_note') and l.kind = 'product'
             and (r.code = 'eu_b2c' or r.code like 'oss\_b2c\_%')
             and l.date >= make_date(extract(year from p_on)::int - 1, 1, 1) and l.date <= p_on) x;
  return jsonb_build_object('threshold', 10000, 'current_year', v_cur, 'previous_year', v_prev,
                            'exceeded', v_cur > 10000 or v_prev > 10000, 'opted_in', v_opt,
                            'applies', v_opt or v_cur > 10000 or v_prev > 10000);
end $$;
comment on function accounting.oss_threshold(bigint, date) is '@action Where a company stands against the EUR 10,000 EU-wide threshold for distance sales to consumers: EUR totals of the current and previous calendar year, whether it is exceeded, whether the company opted in (settings.oss_opt_in), and whether destination VAT applies. Read-only.';

-- switches the destination-country regimes on or off according to the threshold and the opt-in
create function accounting.oss_apply(p_company_id bigint) returns boolean language plpgsql set app.action = 'on' as $$
declare v_on boolean := (accounting.oss_threshold(p_company_id) ->> 'applies')::boolean; n int;
begin
  update accounting.tax_regime set active = v_on
   where company_id = p_company_id and (code like 'oss\_b2c\_%' or code like 'oss\_b2b\_%') and active <> v_on;
  get diagnostics n = row_count;
  if n > 0 and v_on then
    perform core.emit('accounting.tax_regime.oss_activated', 'core.company', p_company_id, accounting.oss_threshold(p_company_id), p_company_id);
  end if;
  return v_on;
end $$;
comment on function accounting.oss_apply(bigint) is 'Activates the One-Stop Shop tax regimes of a company when its threshold is exceeded or it opted in, and deactivates them otherwise. Returns whether destination VAT applies.';

create function accounting.oss_threshold_check() returns int language plpgsql as $$
declare c bigint; n int := 0;
begin
  for c in select id from core.company where coalesce((settings ->> 'oss_enabled')::boolean, false) loop
    perform core.trust_begin(); perform accounting.oss_apply(c); perform core.trust_end();
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function accounting.oss_threshold_check() is 'Job: re-checks the One-Stop Shop threshold of every company that enabled it. Returns the number of companies checked.';

-- ---------------------------------------------------------------------
-- oss_enable: destination taxes and tax regimes
--   * one sale tax per other member state and rate kind ("OSS FR 20%"), booked on the company's output VAT account
--     (or p_tax_account_id), with the tags oss_base_<CC>_<kind> on the base and oss_vat_<CC>_<kind> on the tax;
--   * per member state, a regime "EU B2C (OSS) – <country>" that maps each domestic sale tax to the destination tax
--     of the same rate kind (standard -> standard, reduced -> reduced ...) and keeps the "EU B2C" account mapping;
--   * per member state, a copy of the intra-Community regime that requires a VAT number, so business customers of
--     that country keep the intra-Community treatment (country-specific regimes are detected before group ones).
-- The regimes are active only while accounting.oss_threshold says destination VAT applies; a daily job re-checks.
-- ---------------------------------------------------------------------
create function accounting.oss_enable(p_company_id bigint, p_opt_in boolean default null, p_tax_account_id bigint default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare co core.company; v_cc text; v_acc bigint; v_b2c bigint; v_b2b bigint; c record; v_reg bigint; v_guard bigint;
        v_taxes int; v_regimes int := 0; v_rules int := 0; n int; v_on boolean;
begin
  perform core.require('accounting', 'admin');
  perform accounting.require_company_access(p_company_id);
  select * into co from core.company where id = p_company_id;
  if not found then perform core.fail('not_found', format('company %s not found', p_company_id)); end if;
  select code into v_cc from core.country where id = co.country_id and 'EU' = any(groups);
  if v_cc is null then
    perform core.fail('oss_not_eu', 'the One-Stop Shop is for companies established in an EU member state',
                      'Set the company country to an EU member state (core.company.country_id).');
  end if;
  v_acc := coalesce(p_tax_account_id,
             (select d.account_id from accounting.tax_distribution d
               where d.tax_id = accounting.setting_id(p_company_id, 'default_sale_tax_id') and d.document_type = 'invoice' and d.account_id is not null
               order by d.id limit 1));
  if v_acc is null or not exists (select 1 from accounting.account where id = v_acc and company_id = p_company_id) then
    perform core.fail('missing_account', 'no output VAT account to book destination VAT on',
                      'Pass p_tax_account_id, or give the default sale tax (settings.default_sale_tax_id) an invoice distribution account.', 'tax_account_id');
  end if;
  update core.company set settings = settings || jsonb_strip_nulls(jsonb_build_object('oss_enabled', true, 'oss_opt_in', p_opt_in))
   where id = p_company_id;

  -- destination taxes, refreshed to the rates in force today
  insert into accounting.tax (company_id, code, name, label, usage, computation, amount, tax_group, country_id,
                              base_tags_invoice, base_tags_refund, legal_notes, sequence)
  select p_company_id, 'oss_' || r.country_code || '_' || r.rate_kind,
         format('OSS %s %s%% (%s)', r.country_code, rtrim(rtrim(r.rate::text, '0'), '.'), replace(r.rate_kind, '_', ' ')),
         format('VAT %s%% %s', rtrim(rtrim(r.rate::text, '0'), '.'), r.country_code),
         'sale', 'percent', r.rate, 'OSS', k.id,
         array['oss_base_' || r.country_code || '_' || r.rate_kind], array['oss_base_' || r.country_code || '_' || r.rate_kind],
         'Destination VAT of ' || k.name || ', declared through the One-Stop Shop.', 50
    from (select distinct o.country_code, o.rate_kind, accounting.oss_rate_on(o.country_code, o.rate_kind) as rate from accounting.oss_rate o) r
    join core.country k on k.code = r.country_code
   where r.country_code <> v_cc
  on conflict (company_id, code) where code is not null do update set amount = excluded.amount, name = excluded.name, label = excluded.label;
  get diagnostics v_taxes = row_count;
  insert into accounting.tax_distribution (tax_id, document_type, account_id, tags)
  select t.id, dt, v_acc, array['oss_vat_' || substr(t.code, 5)]
    from accounting.tax t cross join unnest(array['invoice','refund']) dt
   where t.company_id = p_company_id and t.code like 'oss\_%' and t.usage = 'sale'
     and not exists (select 1 from accounting.tax_distribution d where d.tax_id = t.id and d.document_type = dt);

  select id into v_b2c from accounting.tax_regime where company_id = p_company_id and code = 'eu_b2c';
  select id into v_b2b from accounting.tax_regime where company_id = p_company_id and code = 'eu_b2b';
  for c in select k.id, k.code, k.name from core.country k where 'EU' = any(k.groups) and k.code <> v_cc order by k.code loop
    insert into accounting.tax_regime (company_id, code, name, applies_automatically, requires_vat_number, country_id, note, sequence, active)
    values (p_company_id, 'oss_b2c_' || c.code, 'EU B2C (OSS) – ' || c.name, true, false, c.id,
            'Distance sales to consumers in ' || c.name || ': destination VAT, declared through the One-Stop Shop.', 5, false)
    on conflict (company_id, code) where code is not null do nothing
    returning id into v_reg;
    if v_reg is not null then v_regimes := v_regimes + 1; end if;
    select id into v_reg from accounting.tax_regime where company_id = p_company_id and code = 'oss_b2c_' || c.code;
    -- domestic sale tax -> destination tax of the same rate kind (falling back to the nearest kind the country has)
    insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
    select v_reg, 'tax', t.id,
           (select x.id from accounting.tax x
             where x.company_id = p_company_id and x.code = any(array(select 'oss_' || c.code || '_' || p from unnest(pref.kinds) p))
             order by array_position(pref.kinds, substr(x.code, 8)) limit 1)
      from accounting.tax t
      cross join lateral (select o.rate_kind from accounting.oss_rate o
                           where o.country_code = v_cc and accounting.oss_rate_on(o.country_code, o.rate_kind) = t.amount
                           order by array_position(array['standard','reduced','reduced_2','super_reduced'], o.rate_kind) limit 1) own
      cross join lateral (select case own.rate_kind
                                   when 'standard' then array['standard']
                                   when 'reduced' then array['reduced','reduced_2','standard']
                                   when 'reduced_2' then array['reduced_2','reduced','standard']
                                   else array['super_reduced','reduced','reduced_2','standard'] end as kinds) pref
     where t.company_id = p_company_id and t.usage = 'sale' and t.computation = 'percent' and not t.tax_included and t.amount > 0 and t.active
       and coalesce(t.code, '') not like 'oss\_%' and (t.country_id is null or t.country_id = co.country_id)
    on conflict do nothing;
    get diagnostics n = row_count; v_rules := v_rules + n;
    insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
    select v_reg, 'account', source_id, target_id from accounting.tax_regime_rule where tax_regime_id = v_b2c and kind = 'account'
    on conflict do nothing;
    if v_b2b is not null then
      insert into accounting.tax_regime (company_id, code, name, applies_automatically, requires_vat_number, country_id, note, sequence, active)
      select p_company_id, 'oss_b2b_' || c.code, name || ' – ' || c.name, true, true, c.id,
             'Copy of ' || name || ' for ' || c.name || ': keeps business customers of that country out of the One-Stop Shop.', 5, false
        from accounting.tax_regime where id = v_b2b
      on conflict (company_id, code) where code is not null do nothing;
      select id into v_guard from accounting.tax_regime where company_id = p_company_id and code = 'oss_b2b_' || c.code;
      insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
      select v_guard, kind, source_id, target_id from accounting.tax_regime_rule where tax_regime_id = v_b2b
      on conflict do nothing;
    end if;
  end loop;
  v_on := accounting.oss_apply(p_company_id);
  perform core.emit('accounting.tax_regime.oss_enabled', 'core.company', p_company_id, jsonb_build_object('active', v_on), p_company_id);
  return jsonb_build_object('countries', (select count(*) from core.country where 'EU' = any(groups) and code <> v_cc),
                            'taxes', v_taxes, 'tax_regimes', v_regimes, 'rules', v_rules, 'tax_account_id', v_acc,
                            'active', v_on, 'threshold', accounting.oss_threshold(p_company_id));
end $$;
comment on function accounting.oss_enable(bigint, boolean, bigint) is '@action Set a company up for the EU One-Stop Shop: creates one sale tax per other member state and rate kind (rates from accounting.oss_rate, with OSS report tags), and per member state a tax regime mapping the domestic sale taxes to that country''s rates. The regimes apply to consumers of that country once the EUR 10,000 EU-wide threshold is exceeded or the company opts in (p_opt_in, stored as settings.oss_opt_in); business customers with a VAT number keep the intra-Community regime. Safe to run again: it refreshes the rates. Returns counts, the VAT account used and the threshold status.';

-- ---------------------------------------------------------------------
-- OSS return: base and VAT per member state and rate for one calendar quarter, from the OSS tags
-- (in company currency, and in EUR at the rate of the last day of the quarter, as the return is filed in EUR)
-- ---------------------------------------------------------------------
create function accounting.oss_return(p_company_id bigint, p_quarter_start date)
returns table (country_code text, rate_kind text, rate numeric, base numeric, vat numeric, base_eur numeric, vat_eur numeric)
language plpgsql stable as $$
declare v_end date := (p_quarter_start + interval '3 months - 1 day')::date; v_ccy bigint; v_eur bigint := (select id from core.currency where code = 'EUR');
begin
  perform accounting.require_company_access(p_company_id);
  if p_quarter_start is null or p_quarter_start <> date_trunc('quarter', p_quarter_start)::date then
    perform core.fail('quarter_invalid', format('%s is not the first day of a calendar quarter', p_quarter_start),
                      'Pass 1 January, 1 April, 1 July or 1 October.', 'quarter_start');
  end if;
  select currency_id into v_ccy from core.company where id = p_company_id;
  return query
  select g.cc, g.kind, (select t.amount from accounting.tax t where t.company_id = p_company_id and t.code = 'oss_' || g.cc || '_' || g.kind),
         g.base, g.vat, core.convert(g.base, v_ccy, v_eur, p_company_id, v_end), core.convert(g.vat, v_ccy, v_eur, p_company_id, v_end)
    from (select x.m[2] as cc, x.m[3] as kind,
                 coalesce(-sum(x.bal) filter (where x.m[1] = 'base'), 0) as base, coalesce(-sum(x.bal) filter (where x.m[1] = 'vat'), 0) as vat
            from (select l.debit - l.credit as bal, regexp_match(tag, '^oss_(base|vat)_([A-Z]{2})_(.+)$') as m
                    from accounting.journal_line l
                    join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted',
                         unnest(l.tax_tags) tag
                   where l.company_id = p_company_id and l.date between p_quarter_start and v_end and tag like 'oss\_%') x
           where x.m is not null
           group by 1, 2) g
   order by 1, array_position(array['standard','reduced','reduced_2','super_reduced'], g.kind);
end $$;
comment on function accounting.oss_return(bigint, date) is '@action One-Stop Shop return of a quarter: taxable base and VAT per member state of consumption and rate kind, from posted entries carrying the OSS tags (credit notes and cash-basis releases included), in company currency and in EUR at the rate of the last day of the quarter. p_quarter_start is 1 January, 1 April, 1 July or 1 October. Read-only.';

-- ---------------------------------------------------------------------
-- Group consolidation across currencies
-- ---------------------------------------------------------------------
-- units of p_to_currency per unit of p_from_currency on a date, from the parent company's exchange rates
-- (core.rate gives units of a currency per unit of the parent's currency; the parent's own currency is 1)
create function accounting.group_rate(p_parent_company_id bigint, p_from_currency_id bigint, p_to_currency_id bigint, p_on date)
returns numeric language sql stable as $$
  select case when p_from_currency_id = p_to_currency_id then 1::numeric
              else (case when p_to_currency_id = co.currency_id then 1 else core.rate(p_to_currency_id, co.id, p_on) end)
                 / (case when p_from_currency_id = co.currency_id then 1 else core.rate(p_from_currency_id, co.id, p_on) end) end
    from core.company co where co.id = p_parent_company_id
$$;
comment on function accounting.group_rate(bigint, bigint, bigint, date) is 'Conversion factor between two currencies on a date, using the exchange rates of a group''s parent company.';

-- Translation method (current-rate method, IAS 21 style):
--   * assets and liabilities: closing balance at the closing rate (rate of p_to);
--   * income and expenses of the period: at the period-average rate (mean of the daily rates from p_from to p_to);
--   * equity, and the results of earlier periods (shown on one RETAINED line): at the historical rate of each entry's date;
--   * the cumulative translation difference (CTA line) is what makes the translated group balance.
-- Accounts are matched across companies by code: same code = same consolidated line (named after the parent's account).
-- Eliminations: lines of one group company whose party belongs to another group company (core.company.party_id and its
-- contacts) are intercompany; with p_eliminate they are taken out, and an IC-DIFF line carries any mismatch
-- (timing, currency) so that the consolidated column still balances.
create function accounting.consolidated_trial_balance(p_parent_company_id bigint, p_from date, p_to date,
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

-- ---------------------------------------------------------------------
-- Intercompany: a customer invoice of one group company to another is mirrored as a vendor bill in the other (when the
-- receiving company asks for it, setting intercompany_bills), and accounting.intercompany_check shows, for each pair of
-- group companies, what each side's books say the other owes, so differences are found before closing and consolidating.
-- ---------------------------------------------------------------------
create function accounting.group_root(p_company_id bigint) returns bigint language sql stable as $$
  with recursive up as (
    select c.id, c.parent_id, 0 as depth from core.company c where c.id = p_company_id
    union all
    select c.id, c.parent_id, up.depth + 1 from core.company c join up on c.id = up.parent_id where up.depth < 50)
  select id from up order by depth desc limit 1
$$;
comment on function accounting.group_root(bigint) is 'The top parent company of a company''s group (the company itself when it has no parent).';

create function accounting.intercompany_mirror(p_journal_entry_id bigint, p_payload jsonb default '{}') returns bigint
language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; t core.company; v_journal bigint; v_date date; v_bill bigint;
begin
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if m.type not in ('customer_invoice', 'customer_credit_note') or m.state <> 'posted' then return null; end if;
  select c.* into t from core.company c
   where c.party_id = core.account_holder(m.party_id) and c.id <> m.company_id and accounting.group_root(c.id) = accounting.group_root(m.company_id);
  if t.id is null or coalesce(t.settings ->> 'intercompany_bills', 'off') not in ('draft', 'post') then return null; end if;
  if exists (select 1 from accounting.journal_entry where intercompany_entry_id = m.id and state <> 'cancelled') then return null; end if;
  v_journal := coalesce(accounting.setting_id(t.id, 'purchase_journal_id'),
                        (select id from accounting.journal where company_id = t.id and type = 'purchase' and active order by sequence, id limit 1));
  if v_journal is null then perform core.fail('missing_journal', format('%s has no purchase journal for the intercompany bill', t.name)); end if;
  -- dated like the invoice (the first open day when the receiving company's period is locked)
  v_date := accounting.open_date(t.id, coalesce(m.invoiced_on, m.date), 'purchase');
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, ref, origin, invoiced_on, date, intercompany_entry_id)
  values (t.id, v_journal, case m.type when 'customer_invoice' then 'vendor_bill' else 'vendor_credit_note' end,
          (select party_id from core.company where id = m.company_id), m.currency_id, m.name, m.name, v_date, v_date, m.id)
  returning id into v_bill;
  -- the same goods and prices, and the VAT that was charged: each sale tax becomes the receiving company's purchase tax
  -- of the same rate (its default purchase tax first, then the product's); its own expense accounts
  insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, unit_id, quantity, unit_price, discount, sequence, tax_ids)
  select v_bill, l.kind, l.name, l.variant_id, l.unit_id, l.quantity, l.unit_price, l.discount, l.sequence,
         (select coalesce(array_agg(x.id), '{}')
            from unnest(l.tax_ids) st(tax_id) join accounting.tax s on s.id = st.tax_id
            cross join lateral (select pt.id from accounting.tax pt
                                 where pt.company_id = t.id and pt.usage = 'purchase' and pt.active and pt.amount = s.amount
                                   and pt.computation = s.computation and pt.tax_included = s.tax_included
                                 order by (pt.id = accounting.setting_id(t.id, 'default_purchase_tax_id')) desc,
                                          (pt.id = any(accounting.default_taxes(l.variant_id, 'purchase', t.id, null))) desc, pt.sequence, pt.id
                                 limit 1) x)
    from accounting.journal_line l where l.journal_entry_id = m.id and l.kind in ('product', 'section', 'note') order by l.sequence, l.id;
  if t.settings ->> 'intercompany_bills' = 'post' then
    perform core.trust_begin(); perform accounting.journal_entry_post(v_bill); perform core.trust_end();
  end if;
  perform core.emit('accounting.journal_entry.intercompany', 'accounting.journal_entry', v_bill, jsonb_build_object('invoice_id', m.id, 'invoice', m.name), t.id);
  return v_bill;
end $$;
comment on function accounting.intercompany_mirror(bigint, jsonb) is 'Hook on accounting.journal_entry.posted: when a company posts a customer invoice or credit note to another company of its group whose setting intercompany_bills is draft or post, creates the vendor bill or credit note in that company (same lines and prices; each sale tax becomes its purchase tax of the same rate, so the bill shows the VAT charged; its own expense accounts; intercompany_entry_id pointing to the invoice), posted when the setting is post. Once per invoice. Returns the bill id.';
insert into core.hook (topic, handler) values ('accounting.journal_entry.posted', 'accounting.intercompany_mirror');

create function accounting.intercompany_check(p_parent_company_id bigint, p_as_of date default current_date)
returns table (company_id bigint, company_name text, counterpart_id bigint, counterpart_name text, currency text,
               balance numeric, counterpart_balance numeric, difference numeric, draft_mirrors int)
language sql stable as $$
  -- per pair of group companies and per currency of their documents: what each side's receivables and payables say
  with recursive grp as (
    select c.id, c.name, c.party_id from core.company c where c.id = p_parent_company_id
    union all
    select c.id, c.name, c.party_id from core.company c join grp on c.parent_id = grp.id),
  bal as (
    select l.company_id as a, g2.id as b, l.currency_id, sum(l.foreign_amount) as amount
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.account acc on acc.id = l.account_id and acc.type in ('receivable', 'payable')
      join grp g1 on g1.id = l.company_id
      join grp g2 on g2.party_id = core.account_holder(l.party_id) and g2.id <> g1.id
     where l.date <= p_as_of
     group by 1, 2, 3),
  pairs as (
    select least(a, b) as x, greatest(a, b) as y, currency_id from bal group by 1, 2, 3)
  select g1.id, g1.name, g2.id, g2.name, cur.code, coalesce(ab.amount, 0), coalesce(ba.amount, 0), coalesce(ab.amount, 0) + coalesce(ba.amount, 0),
         (select count(*)::int from accounting.journal_entry d join accounting.journal_entry i on i.id = d.intercompany_entry_id
           where d.state = 'draft' and ((d.company_id = g1.id and i.company_id = g2.id) or (d.company_id = g2.id and i.company_id = g1.id)))
    from pairs p
    join grp g1 on g1.id = p.x join grp g2 on g2.id = p.y
    join core.currency cur on cur.id = p.currency_id
    left join bal ab on ab.a = p.x and ab.b = p.y and ab.currency_id = p.currency_id
    left join bal ba on ba.a = p.y and ba.b = p.x and ba.currency_id = p.currency_id
   order by g1.id, g2.id, cur.code
$$;
comment on function accounting.intercompany_check(bigint, date) is '@action Intercompany balances of a parent company''s group at a date: for each pair of group companies and each currency of their documents, what the first company''s receivables and payables say the other owes (debit positive), what the other''s say, the difference (zero when the books agree) and the mirrored bills still in draft. It covers the companies of your request. Read-only.';

-- ---------------------------------------------------------------------
-- Withholding tax: an amount kept back from what is paid (on a contractor's or a non-resident's bill, or by a customer on
-- our invoice) and paid to the tax authority instead. It is a tax with a negative rate flagged is_withholding: the bill's
-- total is what the supplier receives, the withheld amount goes to the tax's account (a liability on bills, a
-- receivable on invoices). A party's default (party_terms.withholding_tax_id) is added to its documents' lines.
-- ---------------------------------------------------------------------
alter table accounting.tax add column is_withholding boolean not null default false,
  add constraint tax_withholding_negative check (not is_withholding or (amount < 0 and computation in ('percent', 'fixed')));
comment on column accounting.tax.is_withholding is 'A withholding tax: a negative rate kept back from the amount paid and owed to the tax authority (accounting.withholding_report), not VAT.';

create function accounting.withholding_report(p_company_id bigint, p_from date, p_to date)
returns table (party_id bigint, party_name text, party_vat text, tax_id bigint, tax_name text, usage text, documents int, base numeric, withheld numeric)
language sql stable as $$
  select p.id, p.name, p.vat, t.id, t.name, t.usage, count(distinct m.id)::int,
         sum(abs(coalesce(l.tax_base, 0)) * case when m.type like '%credit_note' then -1 else 1 end),
         sum(abs(l.debit - l.credit) * case when m.type like '%credit_note' then -1 else 1 end)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.tax t on t.id = l.tax_id and t.is_withholding
    left join core.party p on p.id = core.account_holder(m.party_id)
   where l.company_id = p_company_id and l.kind = 'tax' and l.date between p_from and p_to
   group by p.id, p.name, p.vat, t.id, t.name, t.usage
   order by t.usage, p.name, t.name
$$;
comment on function accounting.withholding_report(bigint, date, date) is '@action Tax withheld in a period, per party and withholding tax: the documents, the base and the amount withheld (credit notes deducted). usage purchase: withheld from suppliers and owed to the tax authority (the basis of the withholding return and of the certificates to suppliers); usage sale: withheld by customers. Read-only.';

-- ---------------------------------------------------------------------
-- Jobs
-- ---------------------------------------------------------------------
insert into core.job (name, command, schedule) values ('accounting.oss_threshold_check', 'select accounting.oss_threshold_check()', '1 day');

-- ---------------------------------------------------------------------
-- Demo data: an early-payment discount term on two invoices (one paid in time with the discount, one still inside
-- its discount period), and the One-Stop Shop switched on (opted in) for companies established in the EU.
-- ---------------------------------------------------------------------
create function demo.seed_tax_extras(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare v_inv_j bigint := demo.journal(p_company, 'INV'); v_bnk bigint := demo.journal(p_company, 'BNK'); v_ccy bigint;
        v_term bigint; v_cust bigint[]; v_var bigint; v_price numeric; v_inv bigint; v_first bigint; d date; i int; v_pay bigint; v_oss jsonb;
begin
  if v_inv_j is null or v_bnk is null or accounting.setting_id(p_company, 'receivable_account_id') is null then return '{}'; end if;
  select array_agg(c.party_id order by c.idx) into v_cust from (select * from demo.customers(p_company) order by idx limit 2) c;
  select v.id, p.sales_price into v_var, v_price
    from demo.products(p_company) p join catalog.variant v on v.product_id = p.id and v.active
   where p.can_sell and p.sales_price > 0 order by (p.kind = 'service') desc, p.id limit 1;
  if v_cust is null or v_var is null then return '{}'; end if;
  select currency_id into v_ccy from core.company where id = p_company;

  select id into v_term from accounting.payment_term where name = '2% 10 days, net 30' and (company_id is null or company_id = p_company);
  if v_term is null then
    insert into accounting.payment_term (name, note, early_discount_percent, early_discount_days)
    values ('2% 10 days, net 30', '2% early-payment discount when paid within 10 days; otherwise due in 30 days.', 2, 10) returning id into v_term;
    insert into accounting.payment_term_line (term_id, sequence, amount, days) values (v_term, 1, 100, 30);
  end if;
  for i in 1 .. 2 loop
    d := (current_date - case i when 1 then 12 else 4 end)::date;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, payment_term_id, ref)
    values (p_company, v_inv_j, 'customer_invoice', v_cust[least(i, cardinality(v_cust))], d, d, v_ccy, v_term, 'EARLY-' || to_char(d, 'YYMMDD'))
    returning id into v_inv;
    insert into accounting.journal_line (journal_entry_id, kind, variant_id, quantity, unit_price) values (v_inv, 'product', v_var, 4, v_price);
    perform accounting.journal_entry_post(v_inv); perform demo.dated('accounting.journal_entry', v_inv, d);
    if i = 1 then v_first := v_inv; end if;
  end loop;
  -- the first one paid on day 8: inside the discount period, so the discounted total settles it
  v_pay := accounting.register_payment(array[v_first], v_bnk, null, (current_date - 4)::date);
  perform demo.dated('accounting.payment', v_pay, (current_date - 4)::date);

  if exists (select 1 from core.company co join core.country k on k.id = co.country_id where co.id = p_company and 'EU' = any(k.groups))
     and accounting.setting_id(p_company, 'default_sale_tax_id') is not null then
    v_oss := accounting.oss_enable(p_company, true);
  end if;
  return jsonb_build_object('early_discount_invoices', 2, 'discounts_taken', 1, 'oss_enabled', v_oss is not null,
                            'oss_taxes', coalesce((v_oss ->> 'taxes')::int, 0));
end $$;
comment on function demo.seed_tax_extras(bigint, jsonb) is 'Demo module: an early-payment discount payment term used on two invoices (one paid in time with the discount, one still open inside its discount period), and the EU One-Stop Shop enabled (opted in) for companies established in the EU.';
