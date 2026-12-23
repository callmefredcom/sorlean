-- =====================================================================
-- SORlean · 21_vat_return — official VAT returns.
--   * accounting.vat_return_box / vat_return_check: the box layout and the
--     consistency checks of each country's periodic VAT return, as data
--     (BE, FR, LU, NL, GB), fed by the tax-report tags the localisation
--     packs put on taxes (base_tags_invoice/refund, tax_distribution.tags)
--   * accounting.vat_return: the boxes of a period with their amounts and checks
--   * accounting.vat_filing: a prepared / submitted / accepted return with
--     its amounts frozen, and the export payloads (Intervat XML for BE,
--     the HMRC MTD JSON body for GB, structured JSON for FR, LU and NL)
--   * the tax lock: submitting a return locks the period's taxed entries
--   * VIES: core.party_vat_lookup / core.party_vat_verify record the outcome of
--     a check made by the gateway (server/vies.py, POST /accounting/vat_check)
--
-- Sources of the layouts (amounts per box, computed boxes, rounding):
--   BE  SPF Finances, periodic VAT return (form 625) and its explanatory notice, grids 00-91:
--       https://finances.belgium.be/fr/entreprises/tva/declaration/declaration_periodique
--       Intervat XML (VATConsignment schema, namespaces http://www.minfin.fgov.be/VATConsignment and
--       http://www.minfin.fgov.be/InputCommon): https://eservices.minfin.fgov.be/intervat/static/help/FR/schemas_xml.htm
--   FR  DGFiP, notice n° 3310-NOT-CA3-SD (cerfa 50449#29) for form 3310-CA3-SD (2026):
--       https://www.impots.gouv.fr/formulaire/3310-ca3-sd/tva-et-taxes-assimilees-regime-du-reel-normal
--       ("La base imposable et le montant de l'impôt sont arrondis à l'euro le plus proche"; "ne jamais
--       indiquer de sommes négatives": credit notes go to lines B5/F8 (bases) and 21/15 (tax)).
--   LU  AED / Single Window for Logistics, "Comment remplir sa déclaration TVA au Luxembourg" (3rd ed., Sept. 2020):
--       https://logistics.public.lu/dam-assets/publications/vat/guide-swl-remplir-declaration-tva.pdf
--       (codes of the monthly/quarterly eCDF return; 103 total tax due, 104 total input tax, 105 balance).
--   NL  Belastingdienst, aangifte omzetbelasting, rubrieken 1a-5g:
--       https://www.belastingdienst.nl/wps/wcm/connect/nl/btw/content/ik-moet-btw-aangifte-doen-hoe-vul-ik-die-in
--       (whole euros; rounding in the declarant's favour).
--   GB  HMRC VAT Notice 700/12 "How to fill in and submit your VAT Return", section 3 (boxes 1-9; boxes 6-9
--       in whole pounds): https://www.gov.uk/guidance/how-to-fill-in-and-submit-your-vat-return-vat-notice-70012
--       and the VAT (MTD) API v1.0, POST /organisations/vat/{vrn}/returns:
--       https://developer.service.hmrc.gov.uk/api-documentation/docs/api/service/vat-api/1.0
-- =====================================================================

-- ---------------------------------------------------------------------
-- Layouts
-- ---------------------------------------------------------------------
create table accounting.vat_return_box (
  like core._base including all,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  code       text not null,
  label      text not null,
  section    text,
  sequence   int not null default 10,
  kind       text not null default 'box' check (kind in ('box','subtotal','internal')),
  source     text not null default 'tags' check (source in ('tags','formula','manual')),
  tags       text[] not null default '{}',
  documents  text not null default 'all' check (documents in ('all','invoices','credit_notes')),
  sign       smallint not null default 1 check (sign in (-1, 1)),
  formula    text,
  rounding   text not null default 'cent' check (rounding in ('cent','unit','unit_down','unit_up')),
  export_code text,
  note       text,
  unique (country_code, code),
  check ((source = 'formula') = (formula is not null)),
  constraint vat_return_box_formula_safe check (formula is null or (formula ~ '^(\s|[0-9.+*/(),<>=-]|\{[A-Za-z0-9_]+\}|greatest|least|abs)*$' and formula !~ '--|/\*'))
);
comment on table accounting.vat_return_box is 'One box (grid, line, rubriek) of a country''s periodic VAT return. source tags: the sum of posted journal lines carrying one of the tax-report tags; formula: computed from other boxes; manual: entered when the return is prepared. Evaluated by accounting.vat_return.';
comment on column accounting.vat_return_box.country_code is 'ISO 3166-1 alpha-2 code of the country whose return this box belongs to (the company''s country).';
comment on column accounting.vat_return_box.code is 'Box code as printed on the official form, with _base / _tax when the form has a base and a tax column (e.g. 03, 1a_tax, 08_base, box 5 = 5).';
comment on column accounting.vat_return_box.kind is 'box: an official box (exported); subtotal: printed on the form but not transmitted (BE XX and YY); internal: helper not shown (net = amount to pay, negative = to recover).';
comment on column accounting.vat_return_box.tags is 'Tax-report tags (journal_line.tax_tags) summed into this box.';
comment on column accounting.vat_return_box.documents is 'Which documents count: all, invoices (everything but credit notes) or credit_notes only.';
comment on column accounting.vat_return_box.sign is 'Multiplies the document amount. Document amount: positive for invoices and bills, negative for credit notes (debit positive on free entries); boxes that collect credit notes only use -1 to report them as positive amounts.';
comment on column accounting.vat_return_box.formula is 'Expression over other boxes, written {code}, with + - * / ( ) and greatest/least/abs, e.g. greatest({XX} - {YY}, 0). Boxes are computed in sequence order.';
comment on column accounting.vat_return_box.rounding is 'cent (2 decimals), unit (nearest whole unit), unit_down (whole unit towards zero), unit_up (whole unit away from zero).';
comment on column accounting.vat_return_box.export_code is 'Identifier in the electronic format: Intervat GridNumber (BE), HMRC API field (GB).';
comment on column accounting.vat_return_box.label is 'Wording of the box as the official form prints it, shown next to the amount.';
comment on column accounting.vat_return_box.section is 'Frame or part of the form the box sits in (e.g. II Outgoing transactions); NULL for internal boxes and forms without frames.';
comment on column accounting.vat_return_box.sequence is 'Order of the boxes on the form; formula boxes are evaluated in this order, so a formula may only use boxes computed before it.';
comment on column accounting.vat_return_box.source is 'tags: the sum of posted journal lines carrying one of tags; formula: computed from other boxes (formula required); manual: entered when the return is prepared (p_manual).';
comment on column accounting.vat_return_box.note is 'Free note for whoever maintains the layout: what the box collects, the official instruction it follows.';

create table accounting.vat_return_check (
  like core._base including all,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  code       text not null,
  label      text not null,
  expression text not null,
  severity   text not null default 'error' check (severity in ('error','warning')),
  sequence   int not null default 10,
  unique (country_code, code),
  constraint vat_return_check_expression_safe check (expression ~ '^(\s|[0-9.+*/(),<>=-]|\{[A-Za-z0-9_]+\}|greatest|least|abs|and|or|not)*$' and expression !~ '--|/\*')
);
comment on table accounting.vat_return_check is 'Consistency rule of a country''s VAT return: a condition over boxes ({code}) that must hold. A failed error blocks accounting.vat_filing_mark_submitted; a failed warning is reported only.';
comment on column accounting.vat_return_check.country_code is 'ISO 3166-1 alpha-2 code of the country whose return the check belongs to.';
comment on column accounting.vat_return_check.code is 'Short identifier of the rule, unique per country (e.g. grid_55_base, box_8_within_6), reported with each check result.';
comment on column accounting.vat_return_check.label is 'What the rule verifies, in words shown with the result (e.g. Grid 55 needs a base in grid 86 or 88).';
comment on column accounting.vat_return_check.expression is 'Condition over the boxes, written {code}, with numbers, + - * / ( ), comparisons, and, or, not, greatest, least and abs, e.g. {55} = 0 or {86} + {88} > 0. The check passes when it is true.';
comment on column accounting.vat_return_check.severity is 'error: a failed check blocks accounting.vat_filing_mark_submitted; warning: a failed check is only reported.';
comment on column accounting.vat_return_check.sequence is 'Order the checks are evaluated and listed in.';

-- ---------------------------------------------------------------------
-- Filed returns
-- ---------------------------------------------------------------------
create table accounting.vat_filing (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  country_code text,
  date_from  date not null,
  date_to    date not null,
  state      text not null default 'draft' check (state in ('draft','submitted','accepted')),
  is_amendment boolean not null default false,
  amends_filing_id bigint references accounting.vat_filing,
  amounts    jsonb not null default '{}',
  checks     jsonb not null default '[]',
  manual_amounts jsonb not null default '{}',
  net_due    numeric(16,2) not null default 0,
  currency_id bigint references core.currency,
  prepared_at  timestamptz,
  submitted_at timestamptz,
  accepted_at  timestamptz,
  reference  text,
  period_key text,
  note       text,
  check (date_to >= date_from)
);
comment on table accounting.vat_filing is 'A periodic VAT return of a company: prepared from the books (accounting.vat_filing_prepare), then marked submitted and accepted. amounts freezes the boxes at preparation; accounting.vat_return_file renders the file to transmit. | flags: audited';
comment on column accounting.vat_filing.name is 'Server set by accounting.vat_filing_prepare: label, e.g. VAT 2027-Q2.';
comment on column accounting.vat_filing.country_code is 'Server set by accounting.vat_filing_prepare: country of the return layout used.';
comment on column accounting.vat_filing.date_from is 'Server set by accounting.vat_filing_prepare: first day of the period.';
comment on column accounting.vat_filing.date_to is 'Server set by accounting.vat_filing_prepare: last day of the period.';
comment on column accounting.vat_filing.state is '[action-only] draft -> submitted (accounting.vat_filing_mark_submitted) -> accepted (accounting.vat_filing_mark_accepted).';
comment on column accounting.vat_filing.is_amendment is '[action-only] A corrective return for a period already submitted (accounting.vat_filing_prepare with p_amendment). [label: Amended return]';
comment on column accounting.vat_filing.amends_filing_id is 'Server set by accounting.vat_filing_prepare: the submitted return this one corrects.';
comment on column accounting.vat_filing.amounts is '[action-only] Snapshot {box code: amount} taken when the return was prepared (internal box net included).';
comment on column accounting.vat_filing.checks is '[action-only] Result of the consistency checks at preparation: [{code, label, severity, passed}].';
comment on column accounting.vat_filing.manual_amounts is '[action-only] Amounts entered for manual boxes at preparation, {box code: amount}.';
comment on column accounting.vat_filing.net_due is '[action-only] VAT to pay for the period (negative = to recover), company currency.';
comment on column accounting.vat_filing.prepared_at is 'Server set: when the amounts were last computed.';
comment on column accounting.vat_filing.submitted_at is 'Server set by accounting.vat_filing_mark_submitted: when the return was filed.';
comment on column accounting.vat_filing.accepted_at is 'Server set by accounting.vat_filing_mark_accepted: when the tax authority''s acceptance was recorded.';
comment on column accounting.vat_filing.reference is 'Server set by accounting.vat_filing_mark_submitted / mark_accepted: receipt or reference given by the tax authority (Intervat receipt, HMRC formBundleNumber ...).';
comment on column accounting.vat_filing.period_key is 'HMRC period key of the obligation (GB, from GET /organisations/vat/{vrn}/obligations); required for the HMRC export.';
comment on column accounting.vat_filing.company_id is 'Company filing the return (default: the request''s company); its country picks the layout.';
comment on column accounting.vat_filing.currency_id is 'Currency of the amounts and of net_due: the company currency, set by accounting.vat_filing_prepare.';
comment on column accounting.vat_filing.note is 'Free note kept with the return (payment of the VAT due, exchanges with the tax authority ...).';
create index on accounting.vat_filing (company_id, date_from, date_to);

-- Columns without a default cannot use the [action-only] marker (its guard compares with the default), so the
-- columns below are guarded here the same way: only an action (app.action = on) may set or change them.
create function core.guard_set_by_action() returns trigger language plpgsql as $$
declare c text;
begin
  if core.in_action() then return new; end if;
  foreach c in array tg_argv loop
    if (tg_op = 'INSERT' and to_jsonb(new) ->> c is not null)
       or (tg_op = 'UPDATE' and (to_jsonb(new) ->> c) is distinct from (to_jsonb(old) ->> c)) then
      perform core.fail('action_only', format('%s.%s.%s can only be set by an action', tg_table_schema, tg_table_name, c),
                        'See the column description for the action to call.');
    end if;
  end loop;
  return new;
end $$;
comment on function core.guard_set_by_action() is 'Trigger: refuses a direct insert or change of the columns named as trigger arguments outside an action.';
create trigger vat_filing_guard before insert or update on accounting.vat_filing for each row
  execute function core.guard_set_by_action('name', 'country_code', 'date_from', 'date_to', 'amends_filing_id', 'prepared_at', 'submitted_at', 'accepted_at', 'reference');

-- a return filed with the tax authority stays on record; only a draft can be deleted
create function accounting.vat_filing_before_delete() returns trigger language plpgsql as $$
begin
  if old.state <> 'draft' and not core.is_maintenance() then
    perform core.fail('filing_not_draft', format('the return is %s: a filed return is kept', old.state), 'Prepare an amendment (p_amendment) to correct it.');
  end if;
  return old;
end $$;
create trigger vat_filing_before_delete before delete on accounting.vat_filing for each row execute function accounting.vat_filing_before_delete();

-- ---------------------------------------------------------------------
-- VIES verification of parties (set by core.party_vat_verify only)
-- ---------------------------------------------------------------------
alter table core.party add column vat_valid boolean;
alter table core.party add column vat_checked_at timestamptz;
alter table core.party add column vat_registered_name text;
alter table core.party add column vat_registered_address text;
comment on column core.party.vat_valid is 'Server set by core.party_vat_verify: outcome of the last VIES check of vat (POST /accounting/vat_check): true = registered, false = not registered, null = never checked or VAT number changed since.';
comment on column core.party.vat_checked_at is 'Server set by core.party_vat_verify: when the VAT number was last checked in VIES.';
comment on column core.party.vat_registered_name is 'Server set by core.party_vat_verify: name registered for the VAT number, as returned by VIES (when the member state discloses it).';
comment on column core.party.vat_registered_address is 'Server set by core.party_vat_verify: address registered for the VAT number, as returned by VIES (when the member state discloses it).';

-- guard first (name order), then the reset of a changed VAT number
create trigger party_vat_guard before insert or update on core.party for each row
  execute function core.guard_set_by_action('vat_valid', 'vat_checked_at', 'vat_registered_name', 'vat_registered_address');

create function core.party_vat_unverify() returns trigger language plpgsql as $$
begin
  if new.vat is distinct from old.vat then
    new.vat_valid := null; new.vat_checked_at := null; new.vat_registered_name := null; new.vat_registered_address := null;
  end if;
  return new;
end $$;
create trigger party_vat_unverify before update of vat on core.party for each row execute function core.party_vat_unverify();

create function core.party_vat_lookup(p_party_id bigint) returns jsonb language plpgsql stable as $$
declare v text;
begin
  perform core.require_row('core.party', p_party_id, 'write');
  select vat into v from core.party where id = p_party_id;
  if v is null then
    perform core.fail('vat_missing', 'the party has no VAT number', 'Set core.party.vat first, e.g. BE0477472701.', 'vat');
  end if;
  -- the member states of VIES (Greece is EL) and Northern Ireland (XI)
  if left(v, 2) <> all (array['AT','BE','BG','CY','CZ','DE','DK','EE','EL','ES','FI','FR','HR','HU','IE','IT','LT','LU','LV','MT','NL','PL','PT','RO','SE','SI','SK','XI']) then
    perform core.fail('vies_not_applicable', format('%s is not an EU VAT number', v),
                      'VIES checks VAT numbers of EU member states (prefix EL for Greece) and Northern Ireland (XI) only.', 'vat');
  end if;
  return jsonb_build_object('party_id', p_party_id, 'vat', v, 'country_code', left(v, 2), 'number', substr(v, 3));
end $$;
comment on function core.party_vat_lookup(bigint) is '@action The VAT number of a party split for a VIES query ({party_id, vat, country_code, number}), after checking you may change the party. Fails vat_missing or vies_not_applicable. Used by POST /accounting/vat_check. Read-only.';

create function core.party_vat_verify(p_party_id bigint, p_valid boolean, p_name text default null, p_address text default null, p_checked_at timestamptz default now())
returns text language plpgsql set app.action = 'on' as $$
declare v_vat text; v_company bigint;
begin
  perform core.require_row('core.party', p_party_id, 'write');
  if p_valid is null then perform core.fail('valid_required', 'p_valid must be true or false', null, 'valid'); end if;
  update core.party set vat_valid = p_valid, vat_checked_at = coalesce(p_checked_at, now()),
         vat_registered_name = nullif(btrim(p_name), ''), vat_registered_address = nullif(btrim(p_address), '')
   where id = p_party_id returning vat, company_id into v_vat, v_company;
  if v_vat is null then perform core.fail('vat_missing', 'the party has no VAT number', 'Set core.party.vat first.', 'vat'); end if;
  perform core.emit('core.party.vat_verified', 'core.party', p_party_id, jsonb_build_object('vat', v_vat, 'valid', p_valid), v_company);
  return v_vat;
end $$;
comment on function core.party_vat_verify(bigint, boolean, text, text, timestamptz) is '@action Record the outcome of a VIES check of a party''s VAT number: valid flag, registered name and address, check time. Normally called by POST /accounting/vat_check, which queries VIES. Returns the VAT number.';

-- ---------------------------------------------------------------------
-- Evaluation
-- ---------------------------------------------------------------------
create function accounting.vat_round(p_amount numeric, p_rule text) returns numeric language sql immutable as $$
  select case p_rule when 'unit' then round(p_amount, 0)
                     when 'unit_down' then trunc(p_amount)
                     when 'unit_up' then sign(p_amount) * ceil(abs(p_amount))
                     else round(p_amount, 2) end
$$;
comment on function accounting.vat_round(numeric, text) is 'Rounds a VAT return amount by the box''s rounding rule.';

-- {code} placeholders replaced by the amounts; the expression grammar is enforced by the table constraints and again here
create function accounting.vat_expression_sql(p_expr text, p_values jsonb) returns text language plpgsql immutable as $$
declare v_sql text := p_expr; m text[];
begin
  if p_expr !~ '^(\s|[0-9.+*/(),<>=-]|\{[A-Za-z0-9_]+\}|greatest|least|abs|and|or|not)*$' or p_expr ~ '--|/\*' then
    perform core.fail('vat_layout_invalid', format('unsupported VAT return expression: %s', p_expr));
  end if;
  for m in select regexp_matches(p_expr, '\{([A-Za-z0-9_]+)\}', 'g') loop
    if not p_values ? m[1] then
      perform core.fail('vat_layout_invalid', format('expression %s refers to box %s, which is not computed before it', p_expr, m[1]),
                        'A formula may only use boxes of a lower sequence.');
    end if;
    v_sql := replace(v_sql, '{' || m[1] || '}', '(' || ((p_values ->> m[1])::numeric)::text || ')');
  end loop;
  return v_sql;
end $$;

create function accounting.vat_formula_value(p_expr text, p_values jsonb) returns numeric language plpgsql stable as $$
declare v numeric;
begin
  execute 'select (' || accounting.vat_expression_sql(p_expr, p_values) || ')::numeric' into v;
  return coalesce(v, 0);
end $$;

create function accounting.vat_check_passes(p_expr text, p_values jsonb) returns boolean language plpgsql stable as $$
declare v boolean;
begin
  execute 'select (' || accounting.vat_expression_sql(p_expr, p_values) || ')::boolean' into v;
  return coalesce(v, false);
end $$;

-- Posted journal lines with tax-report tags in a period, with their document amount (company currency):
-- positive on invoices and bills, negative on credit notes; tax lines of a distribution with a negative
-- factor (the deductible half of a reverse charge) count positive too. Free entries: debit positive.
create function accounting.vat_tagged_lines(p_company_id bigint, p_from date, p_to date)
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

create function accounting.vat_period_label(p_from date, p_to date) returns text language sql immutable as $$
  select case
    when p_from = date_trunc('month', p_from)::date and p_to = (date_trunc('month', p_from) + interval '1 month - 1 day')::date then to_char(p_from, 'YYYY-MM')
    when p_from = date_trunc('quarter', p_from)::date and p_to = (date_trunc('quarter', p_from) + interval '3 months - 1 day')::date then to_char(p_from, 'YYYY-"Q"Q')
    when p_from = date_trunc('year', p_from)::date and p_to = (date_trunc('year', p_from) + interval '1 year - 1 day')::date then to_char(p_from, 'YYYY')
    else p_from::text || '..' || p_to::text end
$$;

create function accounting.vat_return(p_company_id bigint, p_from date, p_to date, p_manual jsonb default '{}')
returns jsonb language plpgsql stable as $$
declare v_cc text; v_cur text; v_vals jsonb; b record; c record; k text; v_boxes jsonb; v_checks jsonb := '[]'; v_ok boolean; v_passed boolean := true;
begin
  perform core.require('accounting', 'read');
  if p_company_id is null or not p_company_id = any(core.company_ids()) then
    perform core.fail('not_found', format('company %s not found or not accessible', p_company_id), 'Pass one of the companies of the request (X-Company-Ids).', 'company_id');
  end if;
  if p_from is null or p_to is null or p_to < p_from then
    perform core.fail('period_invalid', 'the period must have a start and an end on or after it', null, 'to');
  end if;
  select co.code, cu.code into v_cc, v_cur
    from core.company cmp left join core.country co on co.id = cmp.country_id left join core.currency cu on cu.id = cmp.currency_id
   where cmp.id = p_company_id;
  if not exists (select 1 from accounting.vat_return_box where country_code = v_cc) then
    perform core.fail('vat_layout_missing', format('no VAT return layout for country %s', coalesce(v_cc, '(none)')),
                      'Layouts exist for BE, FR, LU, NL and GB; add rows to accounting.vat_return_box for another country.');
  end if;
  for k in select jsonb_object_keys(coalesce(p_manual, '{}')) loop
    if not exists (select 1 from accounting.vat_return_box where country_code = v_cc and code = k and source = 'manual') then
      perform core.fail('vat_box_not_manual', format('box %s of the %s return is not entered by hand', k, v_cc),
                        'Only boxes with source manual take an amount; the others come from the books or a formula.', 'manual');
    end if;
    if jsonb_typeof(p_manual -> k) <> 'number' then
      perform core.fail('vat_amount_invalid', format('the amount of box %s must be a number', k), null, 'manual');
    end if;
  end loop;

  -- boxes fed by tags or entered by hand
  with t as (select * from accounting.vat_tagged_lines(p_company_id, p_from, p_to))
  select coalesce(jsonb_object_agg(x.code, accounting.vat_round(coalesce(
           case x.source when 'manual' then (p_manual ->> x.code)::numeric
                else x.sign * (select sum(t.amount) from t where t.tags && x.tags and (x.documents = 'all' or x.documents = t.documents)) end, 0), x.rounding)), '{}')
    into v_vals
    from accounting.vat_return_box x where x.country_code = v_cc and x.source <> 'formula';
  -- computed boxes, in sequence order
  for b in select * from accounting.vat_return_box where country_code = v_cc and source = 'formula' order by sequence, code loop
    v_vals := v_vals || jsonb_build_object(b.code, accounting.vat_round(accounting.vat_formula_value(b.formula, v_vals), b.rounding));
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('code', code, 'label', label, 'section', section, 'kind', kind, 'source', source,
                                               'amount', v_vals -> code) order by sequence, code), '[]')
    into v_boxes from accounting.vat_return_box where country_code = v_cc and kind <> 'internal';
  for c in select * from accounting.vat_return_check where country_code = v_cc order by sequence, code loop
    v_ok := accounting.vat_check_passes(c.expression, v_vals);
    v_passed := v_passed and (v_ok or c.severity = 'warning');
    v_checks := v_checks || jsonb_build_array(jsonb_build_object('code', c.code, 'label', c.label, 'severity', c.severity, 'passed', v_ok));
  end loop;
  return jsonb_build_object('company_id', p_company_id, 'country', v_cc, 'date_from', p_from, 'date_to', p_to,
                            'period', accounting.vat_period_label(p_from, p_to), 'currency', v_cur,
                            'boxes', v_boxes, 'values', v_vals, 'net_due', coalesce(v_vals -> 'net', '0'::jsonb),
                            'checks', v_checks, 'passed', v_passed);
end $$;
comment on function accounting.vat_return(bigint, date, date, jsonb) is '@action The periodic VAT return of a company for a period, laid out as its country''s official form (BE grids, FR CA3 lines, LU eCDF codes, NL rubrieken, GB VAT100 boxes): every box with its amount, the computed totals, net_due (to pay; negative = to recover) and the consistency checks. Amounts come from posted entries dated in the period, through the tax-report tags of their taxes. p_manual gives amounts for boxes entered by hand, e.g. {"22": 150}. Read-only.';

-- ---------------------------------------------------------------------
-- Filing lifecycle
-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- Pro rata of deduction: a business with both taxed and exempt sales deducts only that share of its input VAT. The rest
-- is a cost. accounting.vat_prorata_adjust books it for a period: a provisional rate during the year, the definitive one
-- over the whole year at its end, each run booking only the difference with what earlier runs in the period booked.
-- ---------------------------------------------------------------------
create table accounting.vat_prorata (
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
comment on column accounting.vat_prorata.company_id is 'Company the run belongs to (default: the request''s company).';
comment on column accounting.vat_prorata.date_from is 'First day of the period whose input VAT the run adjusts.';
comment on column accounting.vat_prorata.date_to is 'Last day of the period (on or after date_from); the entry is dated here, or on the first open day after it.';
comment on column accounting.vat_prorata.percent is 'Deductible share of the input VAT, 0-100: the pro rata of deduction the run applies (provisional during the year, definitive at year end).';
comment on column accounting.vat_prorata.non_deductible is 'Input VAT of the period that is not deductible at percent, in total and in company currency; the entry books only the difference with earlier runs inside the period.';
comment on column accounting.vat_prorata.journal_entry_id is 'Posted entry moving the non-deductible VAT to the cost account (setting vat_non_deductible_account_id); NULL when the run had nothing to book.';

create function accounting.vat_prorata_adjust(p_company_id bigint, p_from date, p_to date, p_percent numeric) returns jsonb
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

create function accounting.vat_filing_prepare(p_company_id bigint, p_from date, p_to date, p_amendment boolean default false, p_manual jsonb default '{}')
returns bigint language plpgsql set app.action = 'on' as $$
declare r jsonb; f accounting.vat_filing; v_id bigint; v_label text; v_exists boolean;
begin
  perform core.require('accounting', 'write');
  r := accounting.vat_return(p_company_id, p_from, p_to, coalesce(p_manual, '{}'));   -- checks company, period and layout
  perform pg_advisory_xact_lock(hashtext('accounting.vat_filing'), p_company_id::int);
  if exists (select 1 from accounting.vat_filing x where x.company_id = p_company_id and x.state <> 'draft'
               and daterange(x.date_from, x.date_to, '[]') && daterange(p_from, p_to, '[]')
               and (x.date_from, x.date_to) <> (p_from, p_to)) then
    perform core.fail('vat_period_overlap', 'the period overlaps a return already submitted for a different period',
                      'Prepare the return for exactly the submitted period, or for a period that does not overlap it.');
  end if;
  select * into f from accounting.vat_filing x where x.company_id = p_company_id and x.date_from = p_from and x.date_to = p_to
   order by (x.state = 'draft') desc, x.id desc limit 1;
  v_exists := found;
  if v_exists and f.state <> 'draft' and not coalesce(p_amendment, false) then
    perform core.fail('vat_period_filed', format('the return for %s is already %s', accounting.vat_period_label(p_from, p_to), f.state),
                      'Pass p_amendment true to prepare a corrective return for that period.');
  end if;
  v_label := 'VAT ' || accounting.vat_period_label(p_from, p_to);
  if v_exists and f.state = 'draft' then
    update accounting.vat_filing set amounts = r -> 'values', checks = r -> 'checks', manual_amounts = coalesce(p_manual, '{}'),
           net_due = (r ->> 'net_due')::numeric, country_code = r ->> 'country', prepared_at = now()
     where id = f.id;
    v_id := f.id;
  else
    insert into accounting.vat_filing (company_id, name, country_code, date_from, date_to, is_amendment, amends_filing_id,
                                       amounts, checks, manual_amounts, net_due, currency_id, prepared_at)
    values (p_company_id, v_label || case when v_exists then ' (amendment)' else '' end, r ->> 'country', p_from, p_to,
            v_exists, case when v_exists then f.id end, r -> 'values', r -> 'checks', coalesce(p_manual, '{}'), (r ->> 'net_due')::numeric,
            (select currency_id from core.company where id = p_company_id), now())
    returning id into v_id;
  end if;
  perform core.emit('accounting.vat_filing.prepared', 'accounting.vat_filing', v_id,
                    jsonb_build_object('period', accounting.vat_period_label(p_from, p_to), 'net_due', r -> 'net_due', 'passed', r -> 'passed'), p_company_id);
  return v_id;
end $$;
comment on function accounting.vat_filing_prepare(bigint, date, date, boolean, jsonb) is '@action Prepare the VAT return of a period: computes it (accounting.vat_return) and freezes the amounts and checks in a draft accounting.vat_filing. Preparing again refreshes the draft. A period already submitted is refused unless p_amendment is true, which creates a corrective return linked to it. p_manual gives amounts for boxes entered by hand. Returns the filing id.';

create function accounting.vat_filing_mark_submitted(p_vat_filing_id bigint, p_reference text default null)
returns text language plpgsql set app.action = 'on' as $$
declare f accounting.vat_filing; v_failed text;
begin
  perform core.require_row('accounting.vat_filing', p_vat_filing_id, 'write');
  select * into f from accounting.vat_filing where id = p_vat_filing_id for update;
  if f.state <> 'draft' then
    perform core.fail('filing_not_draft', format('the return is already %s', f.state), 'Prepare an amendment (p_amendment) to correct a submitted return.');
  end if;
  select string_agg(e ->> 'code', ', ') into v_failed from jsonb_array_elements(f.checks) e
   where e ->> 'severity' = 'error' and not (e ->> 'passed')::boolean;
  if v_failed is not null then
    perform core.fail('vat_checks_failed', format('the return fails consistency check(s) %s', v_failed),
                      'Correct the entries (or the manual amounts), prepare the return again, then submit it.');
  end if;
  update accounting.vat_filing set state = 'submitted', submitted_at = now(), reference = nullif(btrim(p_reference), '') where id = f.id;
  -- the taxed entries of the period are now locked (see accounting.vat_period_lock)
  update core.company set tax_locked_until = greatest(coalesce(tax_locked_until, f.date_to), f.date_to) where id = f.company_id;
  perform core.emit('accounting.vat_filing.submitted', 'accounting.vat_filing', f.id,
                    jsonb_build_object('period', accounting.vat_period_label(f.date_from, f.date_to), 'net_due', f.net_due, 'reference', p_reference), f.company_id);
  return f.name;
end $$;
comment on function accounting.vat_filing_mark_submitted(bigint, text) is '@action Record that a prepared VAT return was filed with the tax authority, with its receipt reference. Refused when an error-level consistency check failed. Moves the company''s tax_locked_until to the end of the period: entries with VAT tags dated on or before it can no longer be posted or reset. Returns the filing name. [when state in (draft)]';

create function accounting.vat_filing_mark_accepted(p_vat_filing_id bigint, p_reference text default null)
returns text language plpgsql set app.action = 'on' as $$
declare f accounting.vat_filing;
begin
  perform core.require_row('accounting.vat_filing', p_vat_filing_id, 'write');
  select * into f from accounting.vat_filing where id = p_vat_filing_id for update;
  if f.state <> 'submitted' then
    perform core.fail('filing_not_submitted', format('the return is %s; only a submitted return can be accepted', f.state));
  end if;
  update accounting.vat_filing set state = 'accepted', accepted_at = now(), reference = coalesce(nullif(btrim(p_reference), ''), reference) where id = f.id;
  perform core.emit('accounting.vat_filing.accepted', 'accounting.vat_filing', f.id, jsonb_build_object('reference', coalesce(p_reference, f.reference)), f.company_id);
  return f.name;
end $$;
comment on function accounting.vat_filing_mark_accepted(bigint, text) is '@action Record that the tax authority accepted a submitted VAT return (optionally with its final reference). Returns the filing name. [when state in (submitted)]';

-- the tax lock: posting, resetting or cancelling an entry with VAT tags on or before tax_locked_until is refused
create function accounting.vat_period_lock() returns trigger language plpgsql as $$
declare v_until date;
begin
  if core.is_maintenance() or new.state is not distinct from old.state or 'posted' not in (new.state, old.state) then return new; end if;
  select tax_locked_until into v_until from core.company where id = new.company_id;
  if v_until is not null and new.date <= v_until
     and exists (select 1 from accounting.journal_line where journal_entry_id = new.id and cardinality(tax_tags) > 0) then
    perform core.fail('tax_period_locked', format('the VAT return covering %s has been submitted', new.date),
                      'Date the entry after the tax lock date, or have an accountant move core.company.tax_locked_until back and prepare an amendment.');
  end if;
  return new;
end $$;
create trigger vat_period_lock before update of state on accounting.journal_entry for each row execute function accounting.vat_period_lock();

-- ---------------------------------------------------------------------
-- Export payloads
-- ---------------------------------------------------------------------
create domain accounting.vat_file_format as text check (value in ('intervat_xml', 'hmrc_json', 'json'));
comment on domain accounting.vat_file_format is 'Export format of a VAT return: Intervat XML (Belgium), the HMRC MTD return body (UK) or the official box codes as JSON.';

create function accounting.vat_return_file(p_vat_filing_id bigint, p_format accounting.vat_file_format default null)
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

-- ---------------------------------------------------------------------
-- Layout data. Columns: country, sequence, code, kind, source, tags or formula, documents, sign, rounding, export code, section, label
-- ---------------------------------------------------------------------
insert into accounting.vat_return_box (country_code, sequence, code, kind, source, tags, formula, documents, sign, rounding, export_code, section, label)
select cc, seq, code, kind, src, case when src = 'tags' then spec::text[] else '{}' end, case when src = 'formula' then spec end,
       docs, sgn, rnd, exp, sect, lbl
  from (values
  -- Belgium: periodic VAT return (SPF Finances form 625), grids in euros and cents
  ('BE', 10, '00', 'box', 'tags', '{00}', 'all',  1, 'cent', '0',  'II Outgoing transactions', 'Transactions subject to a special scheme (0%, exempt)'),
  ('BE', 20, '01', 'box', 'tags', '{01}', 'all',  1, 'cent', '1',  'II Outgoing transactions', 'Transactions at 6%'),
  ('BE', 30, '02', 'box', 'tags', '{02}', 'all',  1, 'cent', '2',  'II Outgoing transactions', 'Transactions at 12%'),
  ('BE', 40, '03', 'box', 'tags', '{03}', 'all',  1, 'cent', '3',  'II Outgoing transactions', 'Transactions at 21%'),
  ('BE', 50, '44', 'box', 'tags', '{44}', 'all',  1, 'cent', '44', 'II Outgoing transactions', 'Services to EU taxable persons (customer liable, art. 21 §2)'),
  ('BE', 60, '45', 'box', 'tags', '{45}', 'all',  1, 'cent', '45', 'II Outgoing transactions', 'Transactions where VAT is due by the co-contractor'),
  ('BE', 70, '46', 'box', 'tags', '{46}', 'all',  1, 'cent', '46', 'II Outgoing transactions', 'Exempt intra-Community supplies and ABC sales'),
  ('BE', 80, '47', 'box', 'tags', '{47}', 'all',  1, 'cent', '47', 'II Outgoing transactions', 'Other exempt transactions and transactions abroad'),
  ('BE', 90, '48', 'box', 'tags', '{48}', 'all', -1, 'cent', '48', 'II Outgoing transactions', 'Credit notes issued on transactions in grids 44 and 46'),
  ('BE',100, '49', 'box', 'tags', '{49}', 'all', -1, 'cent', '49', 'II Outgoing transactions', 'Credit notes issued on other transactions of frame II'),
  ('BE',110, '81', 'box', 'tags', '{81}', 'all',  1, 'cent', '81', 'III Incoming transactions', 'Trade goods, raw materials and consumables'),
  ('BE',120, '82', 'box', 'tags', '{82}', 'all',  1, 'cent', '82', 'III Incoming transactions', 'Miscellaneous goods and services'),
  ('BE',130, '83', 'box', 'tags', '{83}', 'all',  1, 'cent', '83', 'III Incoming transactions', 'Capital goods'),
  ('BE',140, '84', 'box', 'tags', '{84}', 'all', -1, 'cent', '84', 'III Incoming transactions', 'Credit notes received on transactions in grids 86 and 88'),
  ('BE',150, '85', 'box', 'tags', '{85}', 'all', -1, 'cent', '85', 'III Incoming transactions', 'Credit notes received on other transactions of frame III'),
  ('BE',160, '86', 'box', 'tags', '{86}', 'all',  1, 'cent', '86', 'III Incoming transactions', 'Intra-Community acquisitions of goods and ABC sales'),
  ('BE',170, '87', 'box', 'tags', '{87}', 'all',  1, 'cent', '87', 'III Incoming transactions', 'Other incoming transactions where VAT is due by the declarant'),
  ('BE',180, '88', 'box', 'tags', '{88}', 'all',  1, 'cent', '88', 'III Incoming transactions', 'Intra-Community services where VAT is due by the declarant'),
  ('BE',190, '54', 'box', 'tags', '{54}', 'all',  1, 'cent', '54', 'IV VAT due', 'VAT on transactions in grids 01, 02 and 03'),
  ('BE',200, '55', 'box', 'tags', '{55}', 'all',  1, 'cent', '55', 'IV VAT due', 'VAT on transactions in grids 86 and 88'),
  ('BE',210, '56', 'box', 'tags', '{56}', 'all',  1, 'cent', '56', 'IV VAT due', 'VAT on transactions in grid 87, except imports with reverse charge'),
  ('BE',220, '57', 'box', 'tags', '{57}', 'all',  1, 'cent', '57', 'IV VAT due', 'VAT on imports with reverse charge'),
  ('BE',230, '61', 'box', 'tags', '{61}', 'all',  1, 'cent', '61', 'IV VAT due', 'Miscellaneous VAT adjustments in favour of the State'),
  ('BE',240, '63', 'box', 'tags', '{63}', 'all', -1, 'cent', '63', 'IV VAT due', 'VAT to repay on credit notes received'),
  ('BE',250, 'XX', 'subtotal', 'formula', '{54} + {55} + {56} + {57} + {61} + {63}', 'all', 1, 'cent', null, 'IV VAT due', 'Total of grids 54 to 63'),
  ('BE',260, '59', 'box', 'tags', '{59}', 'all',  1, 'cent', '59', 'V Deductible VAT', 'Deductible VAT'),
  ('BE',270, '62', 'box', 'tags', '{62}', 'all',  1, 'cent', '62', 'V Deductible VAT', 'Miscellaneous VAT adjustments in favour of the declarant'),
  ('BE',280, '64', 'box', 'tags', '{64}', 'all', -1, 'cent', '64', 'V Deductible VAT', 'VAT to recover on credit notes issued'),
  ('BE',290, 'YY', 'subtotal', 'formula', '{59} + {62} + {64}', 'all', 1, 'cent', null, 'V Deductible VAT', 'Total of grids 59, 62 and 64'),
  ('BE',300, '71', 'box', 'formula', 'greatest({XX} - {YY}, 0)', 'all', 1, 'cent', '71', 'VI Balance', 'Tax due to the State (XX - YY)'),
  ('BE',310, '72', 'box', 'formula', 'greatest({YY} - {XX}, 0)', 'all', 1, 'cent', '72', 'VI Balance', 'Amount due by the State (YY - XX)'),
  ('BE',320, '91', 'box', 'manual', null, 'all', 1, 'cent', '91', 'VII Advance', 'December advance (monthly filers, December return only)'),
  ('BE',900, 'net', 'internal', 'formula', '{71} - {72}', 'all', 1, 'cent', null, null, 'VAT to pay (negative = to recover)'),

  -- France: 3310-CA3-SD, amounts rounded to the nearest euro; credit notes are reported in B5/F8 and lines 21/15, never as negatives
  ('FR', 10, 'A1', 'box', 'tags', '{A1}', 'invoices', 1, 'unit', null, 'A Taxable transactions', 'Sales and services'),
  ('FR', 20, 'A2', 'box', 'manual', null, 'all', 1, 'unit', null, 'A Taxable transactions', 'Other taxable transactions'),
  ('FR', 30, 'A3', 'box', 'tags', '{A3}', 'invoices', 1, 'unit', null, 'A Taxable transactions', 'Services bought from suppliers not established in France (reverse charge)'),
  ('FR', 40, 'A4', 'box', 'tags', '{A4}', 'invoices', 1, 'unit', null, 'A Taxable transactions', 'Imports (other than petroleum products)'),
  ('FR', 50, 'A5', 'box', 'manual', null, 'all', 1, 'unit', null, 'A Taxable transactions', 'Exits from a suspensive tax scheme'),
  ('FR', 60, 'B2', 'box', 'tags', '{B2}', 'invoices', 1, 'unit', null, 'A Taxable transactions', 'Intra-Community acquisitions'),
  ('FR', 70, 'B4', 'box', 'tags', '{B4}', 'invoices', 1, 'unit', null, 'A Taxable transactions', 'Goods or services bought from a taxable person not established in France (art. 283-1)'),
  ('FR', 80, 'B5', 'box', 'tags', '{A1,A3,A4,B2,B4}', 'credit_notes', -1, 'unit', null, 'A Taxable transactions', 'Adjustments (credit notes on taxable transactions)'),
  ('FR', 90, 'E1', 'box', 'tags', '{E1}', 'invoices', 1, 'unit', null, 'A Non-taxable transactions', 'Exports outside the EU'),
  ('FR',100, 'E2', 'box', 'tags', '{E2}', 'invoices', 1, 'unit', null, 'A Non-taxable transactions', 'Other non-taxable transactions'),
  ('FR',110, 'E3', 'box', 'manual', null, 'all', 1, 'unit', null, 'A Non-taxable transactions', 'Distance sales taxable in another member state'),
  ('FR',120, 'F2', 'box', 'tags', '{F2}', 'invoices', 1, 'unit', null, 'A Non-taxable transactions', 'Intra-Community supplies to a taxable person'),
  ('FR',130, 'F8', 'box', 'tags', '{E1,E2,F2}', 'credit_notes', -1, 'unit', null, 'A Non-taxable transactions', 'Adjustments (credit notes on non-taxable transactions)'),
  ('FR',140, '08_base', 'box', 'tags', '{08_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Standard rate 20% - base'),
  ('FR',150, '08_tax',  'box', 'tags', '{08_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Standard rate 20% - VAT'),
  ('FR',160, '09_base', 'box', 'tags', '{09_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Reduced rate 5.5% - base'),
  ('FR',170, '09_tax',  'box', 'tags', '{09_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Reduced rate 5.5% - VAT'),
  ('FR',180, '9B_base', 'box', 'tags', '{9B_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Reduced rate 10% - base'),
  ('FR',190, '9B_tax',  'box', 'tags', '{9B_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Reduced rate 10% - VAT'),
  ('FR',200, 'T6_base', 'box', 'tags', '{T6_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Rate 2.1% (mainland France) - base'),
  ('FR',210, 'T6_tax',  'box', 'tags', '{T6_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Rate 2.1% (mainland France) - VAT'),
  ('FR',220, 'I1_base', 'box', 'tags', '{I1_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 20% - base'),
  ('FR',230, 'I1_tax',  'box', 'tags', '{I1_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 20% - VAT'),
  ('FR',240, 'I2_base', 'box', 'tags', '{I2_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 10% - base'),
  ('FR',250, 'I2_tax',  'box', 'tags', '{I2_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 10% - VAT'),
  ('FR',260, 'I4_base', 'box', 'tags', '{I4_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 5.5% - base'),
  ('FR',270, 'I4_tax',  'box', 'tags', '{I4_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 5.5% - VAT'),
  ('FR',280, 'I5_base', 'box', 'tags', '{I5_base}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 2.1% - base'),
  ('FR',290, 'I5_tax',  'box', 'tags', '{I5_tax}',  'invoices', 1, 'unit', null, 'B Gross VAT', 'Imports at 2.1% - VAT'),
  ('FR',300, '15', 'box', 'tags', '{19,20}', 'credit_notes', -1, 'unit', null, 'B Gross VAT', 'VAT previously deducted to repay (credit notes received)'),
  ('FR',310, '5B', 'box', 'manual', null, 'all', 1, 'unit', null, 'B Gross VAT', 'Amounts to add, including holiday-pay instalment'),
  ('FR',320, '16', 'box', 'formula', '{08_tax} + {09_tax} + {9B_tax} + {T6_tax} + {I1_tax} + {I2_tax} + {I4_tax} + {I5_tax} + {15} + {5B}', 'all', 1, 'unit', null, 'B Gross VAT', 'Total gross VAT due (lines 08 to 5B)'),
  ('FR',330, '17', 'box', 'tags', '{17}', 'invoices', 1, 'unit', null, 'B Gross VAT', 'of which VAT on intra-Community acquisitions'),
  ('FR',340, '19', 'box', 'tags', '{19}', 'invoices', 1, 'unit', null, 'B Deductible VAT', 'Fixed assets'),
  ('FR',350, '20', 'box', 'tags', '{20}', 'invoices', 1, 'unit', null, 'B Deductible VAT', 'Other goods and services'),
  ('FR',360, '21', 'box', 'tags', '{08_tax,09_tax,9B_tax,T6_tax,I1_tax,I2_tax,I4_tax,I5_tax}', 'credit_notes', -1, 'unit', null, 'B Deductible VAT', 'Other VAT to deduct (credit notes issued)'),
  ('FR',370, '22', 'box', 'manual', null, 'all', 1, 'unit', null, 'B Deductible VAT', 'Credit carried forward from line 27 of the previous return'),
  ('FR',380, '2C', 'box', 'manual', null, 'all', 1, 'unit', null, 'B Deductible VAT', 'Amounts to set off, including holiday-pay instalment'),
  ('FR',390, '23', 'box', 'formula', '{19} + {20} + {21} + {22} + {2C}', 'all', 1, 'unit', null, 'B Deductible VAT', 'Total deductible VAT (lines 19 to 2C)'),
  ('FR',400, '24', 'box', 'tags', '{24}', 'invoices', 1, 'unit', null, 'B Deductible VAT', 'of which deductible VAT on imports'),
  ('FR',410, 'TD', 'box', 'formula', 'greatest({16} - {23}, 0)', 'all', 1, 'unit', null, 'B VAT due', 'VAT due (line 16 - line 23)'),
  ('FR',420, '25', 'box', 'formula', 'greatest({23} - {16}, 0)', 'all', 1, 'unit', null, 'C VAT credit', 'VAT credit (line 23 - line 16)'),
  ('FR',430, '26', 'box', 'manual', null, 'all', 1, 'unit', null, 'C VAT credit', 'Refund requested on form 3519'),
  ('FR',440, 'AA', 'box', 'manual', null, 'all', 1, 'unit', null, 'C VAT credit', 'Credit transferred to the head of a VAT payment group'),
  ('FR',450, '27', 'box', 'formula', '{25} - {26} - {AA}', 'all', 1, 'unit', null, 'C VAT credit', 'Credit to carry forward (line 25 - line 26 - AA)'),
  ('FR',460, 'X5', 'box', 'manual', null, 'all', 1, 'unit', null, 'D Amount to pay', 'Energy excise credit set off against VAT due'),
  ('FR',470, '28', 'box', 'formula', 'greatest({TD} - {X5}, 0)', 'all', 1, 'unit', null, 'D Amount to pay', 'Net VAT due (line TD - line X5)'),
  ('FR',480, '29', 'box', 'manual', null, 'all', 1, 'unit', null, 'D Amount to pay', 'Assimilated taxes (annex 3310-A)'),
  ('FR',490, 'Z5', 'box', 'manual', null, 'all', 1, 'unit', null, 'D Amount to pay', 'Energy excise to pay'),
  ('FR',500, 'AB', 'box', 'manual', null, 'all', 1, 'unit', null, 'D Amount to pay', 'Total paid by the head of a VAT payment group'),
  ('FR',510, '32', 'box', 'formula', '{28} + {29} + {Z5} - {AB}', 'all', 1, 'unit', null, 'D Amount to pay', 'Total to pay (lines 28 + 29 + Z5 - AB)'),
  ('FR',900, 'net', 'internal', 'formula', '{32} - {25}', 'all', 1, 'unit', null, null, 'VAT to pay (negative = credit)'),

  -- Luxembourg: monthly / quarterly eCDF return (TVA_DECM / TVA_DECT), main codes, euros and cents
  ('LU', 10, '012', 'box', 'tags', '{012}', 'all', 1, 'cent', null, 'I Turnover', 'Overall turnover'),
  ('LU', 20, '014', 'box', 'tags', '{014}', 'all', 1, 'cent', null, 'I Turnover', 'Exports'),
  ('LU', 30, '457', 'box', 'tags', '{457}', 'all', 1, 'cent', null, 'I Turnover', 'Intra-Community supplies of goods'),
  ('LU', 40, '423', 'box', 'tags', '{423}', 'all', 1, 'cent', null, 'I Turnover', 'Services to EU taxable persons (customer liable)'),
  ('LU', 50, '019', 'box', 'tags', '{019}', 'all', 1, 'cent', null, 'I Turnover', 'Supplies carried out abroad'),
  ('LU', 60, '016', 'box', 'tags', '{016}', 'all', 1, 'cent', null, 'I Turnover', 'Other exempt supplies'),
  ('LU', 70, '021', 'subtotal', 'formula', '{014} + {457} + {423} + {019} + {016}', 'all', 1, 'cent', null, 'I Turnover', 'Exemptions and turnover not taxable in Luxembourg'),
  ('LU', 80, '022', 'box', 'formula', '{012} - {021}', 'all', 1, 'cent', null, 'I Turnover', 'Taxable turnover'),
  ('LU', 90, '701', 'box', 'tags', '{701}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 17% - base'),
  ('LU',100, '702', 'box', 'tags', '{702}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 17% - VAT'),
  ('LU',110, '703', 'box', 'tags', '{703}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 14% - base'),
  ('LU',120, '704', 'box', 'tags', '{704}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 14% - VAT'),
  ('LU',130, '705', 'box', 'tags', '{705}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 8% - base'),
  ('LU',140, '706', 'box', 'tags', '{706}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 8% - VAT'),
  ('LU',150, '031', 'box', 'tags', '{031}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 3% - base'),
  ('LU',160, '040', 'box', 'tags', '{040}', 'all', 1, 'cent', null, 'II Tax due', 'Supplies at 3% - VAT'),
  ('LU',170, '711', 'box', 'tags', '{711}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 17% - base'),
  ('LU',180, '712', 'box', 'tags', '{712}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 17% - VAT'),
  ('LU',190, '713', 'box', 'tags', '{713}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 14% - base'),
  ('LU',200, '714', 'box', 'tags', '{714}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 14% - VAT'),
  ('LU',210, '715', 'box', 'tags', '{715}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 8% - base'),
  ('LU',220, '716', 'box', 'tags', '{716}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 8% - VAT'),
  ('LU',230, '049', 'box', 'tags', '{049}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 3% - base'),
  ('LU',240, '054', 'box', 'tags', '{054}', 'all', 1, 'cent', null, 'II Tax due', 'Intra-Community acquisitions at 3% - VAT'),
  ('LU',250, '721', 'box', 'tags', '{721}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 17% - base'),
  ('LU',260, '722', 'box', 'tags', '{722}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 17% - VAT'),
  ('LU',270, '723', 'box', 'tags', '{723}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 14% - base'),
  ('LU',280, '724', 'box', 'tags', '{724}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 14% - VAT'),
  ('LU',290, '725', 'box', 'tags', '{725}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 8% - base'),
  ('LU',300, '726', 'box', 'tags', '{726}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 8% - VAT'),
  ('LU',310, '059', 'box', 'tags', '{059}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 3% - base'),
  ('LU',320, '068', 'box', 'tags', '{068}', 'all', 1, 'cent', null, 'II Tax due', 'Imports at 3% - VAT'),
  ('LU',330, '741', 'box', 'tags', '{741}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 17% (reverse charge) - base'),
  ('LU',340, '742', 'box', 'tags', '{742}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 17% (reverse charge) - VAT'),
  ('LU',350, '743', 'box', 'tags', '{743}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 14% - base'),
  ('LU',360, '744', 'box', 'tags', '{744}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 14% - VAT'),
  ('LU',370, '745', 'box', 'tags', '{745}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 8% - base'),
  ('LU',380, '746', 'box', 'tags', '{746}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 8% - VAT'),
  ('LU',390, '431', 'box', 'tags', '{431}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 3% - base'),
  ('LU',400, '432', 'box', 'tags', '{432}', 'all', 1, 'cent', null, 'II Tax due', 'Services from EU suppliers at 3% - VAT'),
  ('LU',410, '751', 'box', 'tags', '{751}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 17% (reverse charge) - base'),
  ('LU',420, '752', 'box', 'tags', '{752}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 17% (reverse charge) - VAT'),
  ('LU',430, '753', 'box', 'tags', '{753}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 14% - base'),
  ('LU',440, '754', 'box', 'tags', '{754}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 14% - VAT'),
  ('LU',450, '755', 'box', 'tags', '{755}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 8% - base'),
  ('LU',460, '756', 'box', 'tags', '{756}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 8% - VAT'),
  ('LU',470, '441', 'box', 'tags', '{441}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 3% - base'),
  ('LU',480, '442', 'box', 'tags', '{442}', 'all', 1, 'cent', null, 'II Tax due', 'Services from non-EU suppliers at 3% - VAT'),
  ('LU',490, '761', 'box', 'tags', '{761}', 'all', 1, 'cent', null, 'II Tax due', 'Domestic supplies with reverse charge (art. 61) - base'),
  ('LU',500, '762', 'box', 'tags', '{762}', 'all', 1, 'cent', null, 'II Tax due', 'Domestic supplies with reverse charge (art. 61) - VAT'),
  ('LU',510, '103', 'box', 'formula', '{702} + {704} + {706} + {040} + {712} + {714} + {716} + {054} + {722} + {724} + {726} + {068} + {742} + {744} + {746} + {432} + {752} + {754} + {756} + {442} + {762}', 'all', 1, 'cent', null, 'IV Balance', 'Total tax due'),
  ('LU',520, '458', 'box', 'tags', '{458}', 'all', 1, 'cent', null, 'III Input tax', 'Input VAT invoiced by other taxable persons'),
  ('LU',530, '459', 'box', 'tags', '{459}', 'all', 1, 'cent', null, 'III Input tax', 'Input VAT due on intra-Community acquisitions'),
  ('LU',540, '460', 'box', 'tags', '{460}', 'all', 1, 'cent', null, 'III Input tax', 'Input VAT paid or due on imports'),
  ('LU',550, '461', 'box', 'tags', '{461}', 'all', 1, 'cent', null, 'III Input tax', 'Input VAT due as recipient (reverse charge)'),
  ('LU',560, '104', 'box', 'formula', '{458} + {459} + {460} + {461}', 'all', 1, 'cent', null, 'IV Balance', 'Total input tax'),
  ('LU',570, '105', 'box', 'formula', '{103} - {104}', 'all', 1, 'cent', null, 'IV Balance', 'Balance: VAT to pay (negative = excess to recover)'),
  ('LU',900, 'net', 'internal', 'formula', '{105}', 'all', 1, 'cent', null, null, 'VAT to pay (negative = to recover)'),

  -- Netherlands: aangifte omzetbelasting, whole euros rounded in the declarant's favour
  ('NL', 10, '1a_base', 'box', 'tags', '{1a_base}', 'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1a Supplies/services at the standard rate - turnover'),
  ('NL', 20, '1a_tax',  'box', 'tags', '{1a_tax}',  'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1a Supplies/services at the standard rate - VAT'),
  ('NL', 30, '1b_base', 'box', 'tags', '{1b_base}', 'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1b Supplies/services at the reduced rate - turnover'),
  ('NL', 40, '1b_tax',  'box', 'tags', '{1b_tax}',  'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1b Supplies/services at the reduced rate - VAT'),
  ('NL', 50, '1c_base', 'box', 'tags', '{1c_base}', 'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1c Supplies/services at other rates, except 0% - turnover'),
  ('NL', 60, '1c_tax',  'box', 'tags', '{1c_tax}',  'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1c Supplies/services at other rates, except 0% - VAT'),
  ('NL', 70, '1d_base', 'box', 'tags', '{1d_base}', 'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1d Private use - turnover'),
  ('NL', 80, '1d_tax',  'box', 'tags', '{1d_tax}',  'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1d Private use - VAT'),
  ('NL', 90, '1e_base', 'box', 'tags', '{1e_base}', 'all', 1, 'unit_down', null, '1 Supplies in the Netherlands', '1e Supplies/services at 0% or not taxed with you - turnover'),
  ('NL',100, '2a_base', 'box', 'tags', '{2a_base}', 'all', 1, 'unit_down', null, '2 Domestic reverse charge', '2a Supplies/services with VAT reverse-charged to you - turnover'),
  ('NL',110, '2a_tax',  'box', 'tags', '{2a_tax}',  'all', 1, 'unit_down', null, '2 Domestic reverse charge', '2a Supplies/services with VAT reverse-charged to you - VAT'),
  ('NL',120, '3a_base', 'box', 'tags', '{3a_base}', 'all', 1, 'unit_down', null, '3 Supplies to other countries', '3a Supplies to countries outside the EU (exports) - turnover'),
  ('NL',130, '3b_base', 'box', 'tags', '{3b_base}', 'all', 1, 'unit_down', null, '3 Supplies to other countries', '3b Supplies/services to countries within the EU - turnover'),
  ('NL',140, '3c_base', 'box', 'tags', '{3c_base}', 'all', 1, 'unit_down', null, '3 Supplies to other countries', '3c Installation or distance sales within the EU - turnover'),
  ('NL',150, '4a_base', 'box', 'tags', '{4a_base}', 'all', 1, 'unit_down', null, '4 Supplies from abroad', '4a Supplies/services from countries outside the EU - turnover'),
  ('NL',160, '4a_tax',  'box', 'tags', '{4a_tax}',  'all', 1, 'unit_down', null, '4 Supplies from abroad', '4a Supplies/services from countries outside the EU - VAT'),
  ('NL',170, '4b_base', 'box', 'tags', '{4b_base}', 'all', 1, 'unit_down', null, '4 Supplies from abroad', '4b Supplies/services from countries within the EU - turnover'),
  ('NL',180, '4b_tax',  'box', 'tags', '{4b_tax}',  'all', 1, 'unit_down', null, '4 Supplies from abroad', '4b Supplies/services from countries within the EU - VAT'),
  ('NL',190, '5a', 'box', 'formula', '{1a_tax} + {1b_tax} + {1c_tax} + {1d_tax} + {2a_tax} + {4a_tax} + {4b_tax}', 'all', 1, 'unit', null, '5 Calculation', '5a VAT due (rubrieken 1a to 4b)'),
  ('NL',200, '5b', 'box', 'tags', '{5b}', 'all', 1, 'unit_up', null, '5 Calculation', '5b Input tax'),
  ('NL',210, '5c', 'box', 'formula', '{5a} - {5b}', 'all', 1, 'unit', null, '5 Calculation', '5c Subtotal (5a - 5b)'),
  ('NL',220, '5d', 'box', 'manual', null, 'all', 1, 'unit', null, '5 Calculation', '5d Reduction under the small business scheme (KOR)'),
  ('NL',230, '5e', 'box', 'manual', null, 'all', 1, 'unit', null, '5 Calculation', '5e Estimate of previous return(s) (with a permit only)'),
  ('NL',240, '5f', 'box', 'manual', null, 'all', 1, 'unit', null, '5 Calculation', '5f Estimate of this return (with a permit only)'),
  ('NL',250, '5g', 'box', 'formula', '{5c} - {5d} + {5e} + {5f}', 'all', 1, 'unit', null, '5 Calculation', '5g Total to pay (negative = to reclaim)'),
  ('NL',900, 'net', 'internal', 'formula', '{5g}', 'all', 1, 'unit', null, null, 'VAT to pay (negative = to recover)'),

  -- United Kingdom: VAT100 / MTD VAT return, boxes 1-5 in pounds and pence, 6-9 in whole pounds rounded down
  ('GB', 10, '1', 'box', 'tags', '{box1}', 'all', 1, 'cent', 'vatDueSales', 'VAT', 'VAT due on sales and other outputs'),
  ('GB', 20, '2', 'box', 'tags', '{box2}', 'all', 1, 'cent', 'vatDueAcquisitions', 'VAT', 'VAT due on acquisitions of goods from the EU (Northern Ireland)'),
  ('GB', 30, '3', 'box', 'formula', '{1} + {2}', 'all', 1, 'cent', 'totalVatDue', 'VAT', 'Total VAT due (box 1 + box 2)'),
  ('GB', 40, '4', 'box', 'tags', '{box4}', 'all', 1, 'cent', 'vatReclaimedCurrPeriod', 'VAT', 'VAT reclaimed on purchases and other inputs'),
  ('GB', 50, '5', 'box', 'formula', 'abs({3} - {4})', 'all', 1, 'cent', 'netVatDue', 'VAT', 'Net VAT to pay to HMRC or reclaim (difference between box 3 and box 4)'),
  ('GB', 60, '6', 'box', 'tags', '{box6}', 'all', 1, 'unit_down', 'totalValueSalesExVAT', 'Values', 'Total value of sales and all other outputs excluding VAT'),
  ('GB', 70, '7', 'box', 'tags', '{box7}', 'all', 1, 'unit_down', 'totalValuePurchasesExVAT', 'Values', 'Total value of purchases and all other inputs excluding VAT'),
  ('GB', 80, '8', 'box', 'tags', '{box8}', 'all', 1, 'unit_down', 'totalValueGoodsSuppliedExVAT', 'Values', 'Total value of supplies of goods to the EU (Northern Ireland) excluding VAT'),
  ('GB', 90, '9', 'box', 'tags', '{box9}', 'all', 1, 'unit_down', 'totalAcquisitionsExVAT', 'Values', 'Total value of acquisitions of goods from the EU (Northern Ireland) excluding VAT'),
  ('GB',900, 'net', 'internal', 'formula', '{3} - {4}', 'all', 1, 'cent', null, null, 'VAT to pay (negative = to reclaim)')
) v(cc, seq, code, kind, src, spec, docs, sgn, rnd, exp, sect, lbl);

insert into accounting.vat_return_check (country_code, sequence, code, label, expression, severity) values
  -- BE: SPF Finances consistency controls on the periodic return
  ('BE', 10, 'grid_54_rates', 'Grid 54 matches 6% of grid 01 + 12% of grid 02 + 21% of grid 03',
         'abs({54} - ({01} * 0.06 + {02} * 0.12 + {03} * 0.21)) <= greatest(1, ({01} + {02} + {03}) * 0.005)', 'warning'),
  ('BE', 20, 'grid_55_base', 'Grid 55 needs a base in grid 86 or 88', '{55} = 0 or {86} + {88} > 0', 'error'),
  ('BE', 30, 'grid_56_57_base', 'Grids 56 and 57 need a base in grid 87', '{56} + {57} = 0 or {87} > 0', 'error'),
  ('BE', 40, 'grid_63_max', 'Grid 63 is at most 21% of grid 85', '{63} <= {85} * 0.21 + 0.01', 'error'),
  ('BE', 50, 'grid_64_max', 'Grid 64 is at most 21% of grid 49', '{64} <= {49} * 0.21 + 0.01', 'error'),
  ('BE', 60, 'grid_71_72', 'Grids 71 and 72 are not both filled', 'not ({71} > 0 and {72} > 0)', 'error'),
  ('BE', 70, 'no_negative', 'No grid is negative', 'least({00}, {01}, {02}, {03}, {44}, {45}, {46}, {47}, {48}, {49}, {81}, {82}, {83}, {84}, {85}, {86}, {87}, {88}, {54}, {55}, {56}, {57}, {59}, {61}, {62}, {63}, {64}) >= 0', 'error'),
  -- FR: amounts are never negative; line 17 is part of line 16
  ('FR', 10, 'no_negative', 'No line is negative (credit notes go to B5, F8, 15 and 21)', 'least({A1}, {A3}, {A4}, {B2}, {B4}, {E1}, {E2}, {F2}, {08_base}, {08_tax}, {09_base}, {09_tax}, {9B_base}, {9B_tax}, {T6_base}, {T6_tax}, {19}, {20}) >= 0', 'error'),
  ('FR', 20, 'line_17_within_16', 'Line 17 (VAT on intra-Community acquisitions) is within line 16', '{17} <= {16}', 'error'),
  ('FR', 30, 'b2_has_tax', 'Intra-Community acquisitions (B2) carry VAT on line 17', '{B2} = 0 or {17} > 0', 'warning'),
  ('FR', 40, 'line_08_rate', 'Line 08 VAT is 20% of its base', 'abs({08_tax} - {08_base} * 0.20) <= greatest(2, {08_base} * 0.005)', 'warning'),
  -- LU
  ('LU', 10, 'taxable_turnover', 'Taxable turnover (022) is not negative', '{022} >= 0', 'warning'),
  ('LU', 20, 'rate_17', 'Code 702 is 17% of code 701', 'abs({702} - {701} * 0.17) <= greatest(1, {701} * 0.005)', 'warning'),
  -- NL
  ('NL', 10, 'rate_1a', 'Rubriek 1a VAT is 21% of its turnover', 'abs({1a_tax} - {1a_base} * 0.21) <= greatest(2, {1a_base} * 0.005)', 'warning'),
  ('NL', 20, 'rate_1b', 'Rubriek 1b VAT is 9% of its turnover', 'abs({1b_tax} - {1b_base} * 0.09) <= greatest(2, {1b_base} * 0.005)', 'warning'),
  ('NL', 30, 'acquisitions_taxed', 'Acquisitions from the EU (4b) carry VAT', '{4b_base} = 0 or {4b_tax} <> 0', 'warning'),
  -- GB: HMRC VAT Notice 700/12
  ('GB', 10, 'box_8_within_6', 'Box 8 (goods to the EU) is included in box 6', '{8} <= greatest({6}, 0)', 'warning'),
  ('GB', 20, 'box_9_within_7', 'Box 9 (acquisitions from the EU) is included in box 7', '{9} <= greatest({7}, 0)', 'warning'),
  ('GB', 30, 'box_4_has_purchases', 'VAT reclaimed (box 4) comes with purchases (box 7)', '{4} = 0 or {7} <> 0', 'warning'),
  ('GB', 40, 'box_1_has_sales', 'VAT on sales (box 1) comes with sales (box 6)', '{1} = 0 or {6} <> 0', 'warning');

-- ---------------------------------------------------------------------
-- Demo: a VAT return prepared for the last closed quarter
-- ---------------------------------------------------------------------
create function demo.seed_vat(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare v_cc text; v_from date := (date_trunc('quarter', current_date) - interval '3 months')::date; v_to date := (date_trunc('quarter', current_date) - interval '1 day')::date; v_id bigint;
begin
  select co.code into v_cc from core.company cmp join core.country co on co.id = cmp.country_id where cmp.id = p_company;
  if not exists (select 1 from accounting.vat_return_box where country_code = v_cc)
     or not exists (select 1 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
                     where l.company_id = p_company and l.date between v_from and v_to and cardinality(l.tax_tags) > 0)
     or exists (select 1 from accounting.vat_filing where company_id = p_company and date_from = v_from and date_to = v_to) then
    return '{}';
  end if;
  v_id := accounting.vat_filing_prepare(p_company, v_from, v_to);
  return jsonb_build_object('vat_filings', 1, 'vat_filing_id', v_id);
end $$;
comment on function demo.seed_vat(bigint, jsonb) is 'Demo module vat: prepares (draft) the VAT return of the last closed quarter when the company has taxed entries in it. Returns {} when there is nothing to declare.';
