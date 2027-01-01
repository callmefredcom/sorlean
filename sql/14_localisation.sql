-- =====================================================================
-- SORlean · 14_localisation — companies in many countries.
--   * localisation packs (chart of accounts, taxes, tax regimes,
--     defaults) loaded per company: accounting.load_pack
--   * tax regime detected from the party's country and VAT number
--   * default taxes per company, tax-report tags on base and tax lines
--   * VAT number checks and per-country address formatting
-- Packs for GB, BE, FR, LU and NL ship in packs/*.json.
-- =====================================================================

alter table accounting.tax add column code text;
comment on column accounting.tax.code is 'Stable key of the tax within its localisation pack (e.g. attn_VAT-OUT-21-L).';
create unique index tax_company_code on accounting.tax (company_id, code) where code is not null;
alter table accounting.tax_regime add column code text;
comment on column accounting.tax_regime.code is 'Stable key of the tax regime within its localisation pack.';
create unique index tax_regime_company_code on accounting.tax_regime (company_id, code) where code is not null;

-- invoice lines take the product's (or the company's default) taxes when tax_ids is omitted; send [] for "no tax"
alter table accounting.journal_line alter column tax_ids drop default;
comment on column accounting.journal_line.tax_ids is 'Taxes applied to this product line (accounting.tax ids). Omit to get the product''s default taxes mapped by the tax regime; send [] for no tax.';

-- ---------------------------------------------------------------------
-- Addresses and VAT numbers
-- ---------------------------------------------------------------------
create function core.format_address(p_party_id bigint, p_with_name boolean default true) returns text language sql stable as $$
  select regexp_replace(regexp_replace(
           case when p_with_name then coalesce(case when p.parent_id is not null and p.kind = 'person' then (select name from core.party where id = p.parent_id) || E'\n' end, '') || p.name || E'\n' else '' end
           || replace(replace(replace(replace(replace(replace(replace(replace(replace(
                coalesce(c.address_format, E'{street}\n{street2}\n{zip} {city}\n{country_name}'),
                '{street}', coalesce(p.street, '')), '{street2}', coalesce(p.street2, '')), '{zip}', coalesce(p.zip, '')), '{city}', coalesce(p.city, '')),
                '{region_code}', coalesce(s.code, '')), '{region_name}', coalesce(s.name, '')), '{country_name}', coalesce(c.name, '')),
                '{country_code}', coalesce(c.code, '')), '{company_name}', ''),
           E'[ \t]+(\n|$)', E'\\1', 'g'), E'(^|\n)[ \t,]*(?=\n|$)', '', 'g')
    from core.party p left join core.country c on c.id = p.country_id left join core.region s on s.id = p.region_id
   where p.id = p_party_id
$$;
comment on function core.format_address(bigint, boolean) is '@action Postal address of a party laid out in the format of its country (one line per row, empty lines removed). Read-only.';

create function core.vat_check(p_vat text) returns boolean language plpgsql immutable as $$
declare v text := upper(regexp_replace(coalesce(p_vat, ''), '[\s.\-]', '', 'g')); n text;
begin
  if v = '' then return true; end if;
  n := substr(v, 3);
  case left(v, 2)
    when 'BE' then  -- 10 digits, mod-97 check
      n := lpad(n, 10, '0');
      return n ~ '^[01]\d{9}$' and 97 - (left(n, 8)::bigint % 97) = right(n, 2)::int;
    when 'NL' then return n ~ '^\d{9}B\d{2}$';
    when 'LU' then return n ~ '^\d{8}$' and left(n, 6)::int % 89 = right(n, 2)::int;
    when 'FR' then return n ~ '^[0-9A-HJ-NP-Z]{2}\d{9}$';
    when 'GB', 'XI' then return n ~ '^(\d{9}|\d{12}|GD\d{3}|HA\d{3})$';
    when 'DE' then return n ~ '^\d{9}$';
    else return v ~ '^[A-Z]{2}[0-9A-Z+*]{2,13}$' or v !~ '^[A-Z]{2}';  -- other countries: shape only; local numbers without prefix are accepted
  end case;
end $$;
comment on function core.vat_check(text) is 'True when a VAT number is well formed. Full checks (length, check digits) for BE, NL, LU, FR, GB/XI and DE; shape only for other prefixes. Does not query VIES.';

create function core.party_vat() returns trigger language plpgsql as $$
begin
  new.vat := nullif(upper(regexp_replace(new.vat, '[\s.\-]', '', 'g')), '');
  if not core.vat_check(new.vat) then
    perform core.fail('vat_invalid', format('%s is not a valid VAT number', new.vat), 'Expected the country prefix followed by the national number, e.g. BE0477472701, NL123456782B90, FR40303265045, GB123456789.');
  end if;
  return new;
end $$;
create trigger party_vat before insert or update of vat on core.party for each row when (new.vat is not null) execute function core.party_vat();

-- ---------------------------------------------------------------------
-- Tax regime detection
-- ---------------------------------------------------------------------
create function accounting.detect_tax_regime(p_company_id bigint, p_party_id bigint, p_shipping_party_id bigint default null)
returns bigint language sql stable as $$
  with who as (
    -- the delivery address decides the country; the VAT number is the commercial entity's
    select coalesce(sh.country_id, pa.country_id, cp.country_id) as country_id, coalesce(pa.vat, cp.vat) as vat,
           coalesce(sh.zip, pa.zip) as zip, co.country_id as company_country
      from core.party pa
      join core.party cp on cp.id = core.account_holder(pa.id)
      left join core.party sh on sh.id = p_shipping_party_id
      join core.company co on co.id = p_company_id
     where pa.id = p_party_id)
  select fp.id
    from accounting.tax_regime fp, who
    left join core.country c on c.id = who.country_id
   where fp.company_id = p_company_id and fp.active and fp.applies_automatically and who.country_id is not null
     and (fp.country_id is null or fp.country_id = who.country_id)
     and (fp.country_group is null or fp.country_group = any(c.groups))
     and (not fp.requires_vat_number or (who.vat is not null and who.country_id is distinct from who.company_country))
     and (fp.zip_from is null or who.zip between fp.zip_from and fp.zip_to)
   order by (fp.country_id is not null) desc,
            (fp.zip_from is not null) desc,
            fp.requires_vat_number desc,
            (fp.country_group is not null) desc,
            (select count(*) from core.country x where fp.country_group = any(x.groups)),   -- smaller group = more specific
            fp.sequence, fp.id
   limit 1
$$;
comment on function accounting.detect_tax_regime(bigint, bigint, bigint) is '@action Tax regime that applies to a party for a company: matched on the delivery (else party) country, country group, zip range and — for regimes that require it, such as intra-EU B2B — a VAT number on a foreign party. Most specific match wins. Returns null when none applies. Used automatically on new orders, invoices and bills. Read-only.';

-- default taxes: product taxes, else the company default; then the tax regime
create or replace function accounting.default_taxes(p_variant_id bigint, p_usage text, p_company_id bigint, p_tax_regime_id bigint default null)
returns bigint[] language sql stable as $$
  select accounting.map_taxes(p_tax_regime_id, coalesce(
           (select array_agg(t.id order by t.sequence, t.id)
              from catalog.variant v
              join accounting.product_tax pt on pt.product_id = v.product_id
              join accounting.tax t on t.id = pt.tax_id and t.usage = p_usage and t.company_id = p_company_id and t.active
             where v.id = p_variant_id),
           (select array[t.id] from accounting.tax t
             where t.id = accounting.setting_id(p_company_id, 'default_' || p_usage || '_tax_id') and t.active),
           '{}'))
$$;

create function accounting.map_account(p_tax_regime_id bigint, p_account_id bigint) returns bigint language sql stable as $$
  select coalesce((select m.target_id from accounting.tax_regime_rule m
                    where m.tax_regime_id = p_tax_regime_id and m.kind = 'account' and m.source_id = p_account_id limit 1), p_account_id)
$$;
comment on function accounting.map_account(bigint, bigint) is 'Applies a tax regime to an account.';

-- ---------------------------------------------------------------------
-- Companies and localisation packs
-- ---------------------------------------------------------------------
create function core.company_open(p_name text, p_country_code text, p_currency_code text default null, p_vat text default null, p_parent_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_country core.country; v_cur bigint; v_party bigint; v_id bigint; v_platform bigint[];
begin
  perform core.require('core', 'admin');
  -- opened through the API, the platform administrators (core admins working in every active company) stay so: they get
  -- the new company too; a maintenance session (the setup wizard, the first install) links whom it decides itself
  select coalesce(array_agg(u.id), '{}') into v_platform from core.app_user u
   where core.uid() is not null and u.active
     and exists (select 1 from core.user_role ur join core.role_grant g using (role_id) where ur.user_id = u.id and g.domain in ('core', '*') and g.level = 'admin')
     and not exists (select 1 from core.company c where c.active and c.id is distinct from u.company_id
                        and not exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = c.id));
  select * into v_country from core.country where code = upper(p_country_code);
  if not found then perform core.fail('unknown_country', format('no country with ISO code %s', p_country_code)); end if;
  select id into v_cur from core.currency where code = upper(coalesce(p_currency_code, (select code from core.currency where id = v_country.currency_id)));
  if v_cur is null then perform core.fail('unknown_currency', 'currency not found'); end if;
  -- a company's own card is shared: every company sees who it trades with in the group
  insert into core.party (name, kind, country_id, vat, company_id) values (p_name, 'company', v_country.id, p_vat, null) returning id into v_party;
  insert into core.company (name, party_id, currency_id, country_id, parent_id) values (p_name, v_party, v_cur, v_country.id, p_parent_id) returning id into v_id;
  insert into core.user_company (user_id, company_id)
  select x, v_id from unnest(v_platform || core.uid()) x where x is not null on conflict do nothing;
  perform core.emit('core.company.created', 'core.company', v_id, jsonb_build_object('country', v_country.code), v_id);
  return v_id;
end $$;
comment on function core.company_open(text, text, text, text, bigint) is '@action Create a company (legal entity) in a country: creates its party record, sets its currency (default: the country''s) and gives the calling user, and the platform administrators, access to it (in a maintenance session, nobody). Next: load a localisation pack with accounting.load_pack and create a warehouse. Returns the company id.';

create function accounting.load_pack(p_company_id bigint, p_pack jsonb) returns jsonb language plpgsql set app.action = 'on' as $$
declare
  d jsonb := coalesce(p_pack -> 'defaults', '{}'); v_digits int := coalesce((p_pack ->> 'code_digits')::int, 6);
  v_country bigint; r record; v_bank bigint; v_cash bigint; v_susp bigint; v_code text;
  v_inv bigint; v_bill bigint; v_misc bigint; v_exch bigint; v_bnk bigint; v_csh bigint; v_na int; v_nt int; v_nf int;
begin
  perform core.require('accounting', 'admin');
  -- one of the companies the caller works in
  if not exists (select 1 from core.company c where c.id = p_company_id
                    and (core.is_maintenance() or core.is_trusted() or c.id = any(core.company_ids())
                         or exists (select 1 from core.app_user u where u.id = core.uid() and u.company_id = c.id)
                         or exists (select 1 from core.user_company uc where uc.user_id = core.uid() and uc.company_id = c.id))) then
    perform core.fail('not_found', 'company not found');
  end if;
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

-- =====================================================================
-- API gateway support: key authentication and idempotent retries.
-- The gateway logs in as erp_gateway (no special privileges, member of
-- erp_api) and can do nothing a user's key does not allow.
-- =====================================================================
do $$ begin
  if not exists (select from pg_roles where rolname = 'erp_gateway') then
    create role erp_gateway login password 'change-me' in role erp_api;
  end if;
end $$;

create function core.api_key_create(p_user_id bigint default core.uid(), p_name text default 'API key', p_expires_at timestamptz default null, p_scope text default null)
returns text language plpgsql set app.action = 'on' as $$
declare v_key text := 'sor_' || encode(gen_random_bytes(24), 'hex'); v_mine text := nullif(current_setting('app.key_scope', true), ''); t text;
begin
  if p_user_id is distinct from core.uid() then
    perform core.require('core', 'admin');
    if not (core.is_maintenance() or core.is_trusted()) then perform core.manageable_user(p_user_id); end if;   -- the people of one's own companies
  end if;
  if not exists (select 1 from core.app_user where id = p_user_id and active) then perform core.fail('not_found', 'user not found'); end if;
  p_scope := nullif(btrim(p_scope), '');
  for t in select x from regexp_split_to_table(coalesce(p_scope, ''), '[\s,]+') x where x <> '' loop
    if t !~ '^([a-z_]+|\*):(read|write|admin)$' or (split_part(t, ':', 1) <> '*' and to_regnamespace(split_part(t, ':', 1)) is null) then
      perform core.fail('invalid_scope', format('"%s" is not a scope', t), 'Write domain:level pairs separated by spaces, e.g. "sales:write inventory:read"; the levels are read, write and admin, * stands for every domain.', 'p_scope');
    end if;
    -- a scoped key cannot mint a key that may do more than itself
    if not core.scope_allows(v_mine, split_part(t, ':', 1), split_part(t, ':', 2)) then
      perform core.fail('scope_too_wide', format('the key in use may not grant %s', t), 'Ask for a key with a wider scope, or narrow this one.', 'p_scope');
    end if;
  end loop;
  if v_mine is not null and p_scope is null then
    perform core.fail('scope_too_wide', 'a scoped key can only create scoped keys', format('Pass p_scope, within "%s".', v_mine), 'p_scope');
  end if;
  insert into core.credential (user_id, kind, name, secret_hash, scope, expires_at)
  values (p_user_id, 'api_key', p_name, encode(digest(v_key, 'sha256'), 'hex'), p_scope, p_expires_at);
  return v_key;
end $$;
comment on function core.api_key_create(bigint, text, timestamptz, text) is '@action Create an API key for a user (yourself, or, if you are an administrator, a user of one of your companies). The key is returned once and only its hash is stored — keep it safe. Use a dedicated user of kind agent with narrow roles for each AI agent. p_scope narrows the key below its user''s roles: "domain:level" pairs such as "sales:write inventory:read" (write implies read, * means every domain); a key with a scope can only create keys within it.';

create function core.authenticate(p_key text) returns jsonb language plpgsql as $$
declare c core.credential; u core.app_user;
begin
  select * into c from core.credential
   where kind = 'api_key' and secret_hash = encode(digest(p_key, 'sha256'), 'hex') and (expires_at is null or expires_at > now());
  if not found then return null; end if;
  select * into u from core.app_user where id = c.user_id and active;
  if not found then return null; end if;
  update core.credential set last_used_at = now() where id = c.id and (last_used_at is null or last_used_at < now() - interval '1 minute');
  return jsonb_build_object('user_id', u.id, 'login', u.login, 'kind', u.kind, 'company_id', u.company_id, 'lang', u.lang, 'scope', c.scope,
           'credential_id', c.id, 'principal_id', u.principal_id,
           'company_ids', (select coalesce(jsonb_agg(distinct x), '[]') from (select u.company_id as x union select company_id from core.user_company where user_id = u.id) s),
           'roles', (select coalesce(jsonb_agg(r.code order by r.code), '[]') from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id),
           'permissions', (select coalesce(jsonb_agg(jsonb_build_object('domain', p.domain, 'level', p.level, 'scope', g.scope) order by p.domain, p.level), '[]')
                             from core.user_role ur join core.role_grant g on g.role_id = ur.role_id
                             -- within the key's scope: a grant on * under the key "sales:write" is sales at write
                             cross join lateral (select d.domain, (select l from unnest(array['admin','write','read']) l
                                                                    where array_position(array['read','write','admin'], l) <= array_position(array['read','write','admin'], g.level)
                                                                      and core.scope_allows(c.scope, d.domain, l) limit 1) as level
                                                   from (select g.domain where c.scope is null or core.scope_allows(c.scope, g.domain, 'read')
                                                         union select distinct split_part(t, ':', 1) from regexp_split_to_table(btrim(coalesce(c.scope, '')), '[\s,]+') t
                                                          where g.domain = '*' and t like '%:%' and split_part(t, ':', 1) <> '*') d) p
                            where ur.user_id = u.id and p.level is not null));
end $$;
comment on function core.authenticate(text) is 'Gateway use: resolves an API key to its user, the key itself, the agent''s principal, companies, roles and permissions (narrowed to the key''s scope); null when the key is unknown, expired or its user inactive.';

create function core.begin_request(p_key text, p_company_ids bigint[] default null) returns jsonb language plpgsql as $$
declare v jsonb; v_mine bigint[]; v_companies bigint[];
begin
  v := core.authenticate(p_key);
  if v is null then return null; end if;
  select array_agg(x::bigint) into v_mine from jsonb_array_elements_text(v -> 'company_ids') x;
  if p_company_ids is not null and cardinality(p_company_ids) > 0 then
    if not p_company_ids <@ v_mine then
      raise exception using errcode = '42501', message = format('permission denied: you are not a member of company %s',
            (select array_agg(c) from unnest(p_company_ids) c where c <> all (v_mine))), hint = format('Your companies: %s.', v_mine);
    end if;
    v_companies := p_company_ids;
  else
    v_companies := array[(v ->> 'company_id')::bigint] || array(select c from unnest(v_mine) c where c <> (v ->> 'company_id')::bigint);
  end if;
  perform set_config('app.user_id', v ->> 'user_id', true), set_config('app.company_ids', array_to_string(v_companies, ','), true),
          set_config('app.lang', coalesce(v ->> 'lang', ''), true), set_config('app.key_scope', coalesce(v ->> 'scope', ''), true),
          set_config('app.credential_id', v ->> 'credential_id', true), set_config('app.principal_id', coalesce(v ->> 'principal_id', ''), true);
  return v || core.user_access() || jsonb_build_object('company_ids', to_jsonb(v_companies), 'schema_version', core.schema_version(),
           'inactive_domains', (select coalesce(jsonb_agg(code order by code), '[]') from core.domain where not is_active));
end $$;
comment on function core.begin_request(text, bigint[]) is 'Gateway use, once per request: authenticates the API key, checks the requested companies, sets the transaction''s user context (user, key, agent''s principal) and key scope, and returns the identity with its field restrictions and the domains switched off on this installation. Null when the key is invalid.';

create function core.idempotency_claim(p_key text, p_operation text, p_request_hash text) returns jsonb language plpgsql as $$
declare r core.idempotency_key; v_key text := core.uid()::text || ':' || p_key;
begin
  -- a concurrent request holding the same key makes this insert wait until it commits or rolls back
  insert into core.idempotency_key (key, user_id, operation, request_hash) values (v_key, core.uid(), p_operation, p_request_hash)
  on conflict (key) do nothing;
  if found then return null; end if;
  select * into r from core.idempotency_key where key = v_key;
  if r.operation <> p_operation or r.request_hash is distinct from p_request_hash then
    perform core.fail('idempotency_key_reused', 'this Idempotency-Key was already used for a different request',
                      'Use a new key for each distinct request; reuse a key only to retry the very same call.');
  end if;
  return r.response;
end $$;
create function core.idempotency_put(p_key text, p_response jsonb) returns void language sql as $$
  update core.idempotency_key set response = p_response where key = core.uid()::text || ':' || p_key
$$;
comment on function core.idempotency_claim(text, text, text) is 'Gateway use: claims an Idempotency-Key before the work runs. Returns null when the key is new (go ahead), or the stored response of the earlier identical call.';
comment on function core.idempotency_put(text, jsonb) is 'Gateway use: stores the response for the key claimed in this transaction.';
