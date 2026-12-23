-- =====================================================================
-- SORlean · 26_bank_matching — matching bank statement lines with what
-- the books already know.
--   * structured payment references on customer invoices: Belgian OGM
--     (+++ddd/dddd/ddddd+++, mod 97) or ISO 11649 RF creditor references,
--     generated when the invoice is posted (company setting
--     payment_reference_scheme), with validators
--   * accounting.bank_match_suggestions: ranked, explained candidates for one
--     statement line (posted payments not yet on the bank, open invoices and
--     bills alone or combined, matching rules)
--   * accounting.bank_auto_reconcile: reconciles every line whose best
--     candidate is certain enough (and a daily job doing it for all journals)
--   * matching rules: a validated `match` grammar and accounting.matching_rule_apply
--   * accounting.bank_line_unreconcile: undo a statement line's reconciliation
-- =====================================================================

-- Statement lines carry the structured reference given by the bank (added by sql/25_bank_import.sql; repeated here
-- so this file loads whichever runs first).
alter table accounting.bank_statement_line add column if not exists structured_reference text;
do $$ begin
  if col_description('accounting.bank_statement_line'::regclass,
       (select attnum from pg_attribute where attrelid = 'accounting.bank_statement_line'::regclass and attname = 'structured_reference')) is null then
    comment on column accounting.bank_statement_line.structured_reference is 'Structured payment reference given by the bank: Belgian OGM (+++ddd/dddd/ddddd+++) or ISO 11649 RF creditor reference.';
  end if;
end $$;

-- Company setting (the integrator registers it in core.setting_definition, sql/99_finalize.sql):
--   ('payment_reference_scheme', 'text', 'Payment reference generated on customer invoices when they are posted:
--     ogm (Belgian structured communication +++ddd/dddd/ddddd+++), rf (ISO 11649 creditor reference) or invoice_number.
--     Default: ogm for companies in Belgium, rf elsewhere.')

-- ---------------------------------------------------------------------
-- Structured references
-- ---------------------------------------------------------------------
create function accounting.ogm_valid(p_reference text) returns boolean language plpgsql immutable parallel safe as $$
-- Belgian structured communication (OGM/VCS, Febelfin): 12 digits, written +++ddd/dddd/ddddd+++ (or with ***).
-- The last two digits are the first ten modulo 97, 97 when the remainder is 0.
declare d text := regexp_replace(coalesce(p_reference, ''), '[\s+*/.]', '', 'g'); v_check int;
begin
  if d !~ '^[0-9]{12}$' then return false; end if;
  v_check := (left(d, 10)::bigint % 97)::int;
  return case when v_check = 0 then 97 else v_check end = right(d, 2)::int;
end $$;
comment on function accounting.ogm_valid(text) is '@action Check a Belgian structured communication (OGM, +++ddd/dddd/ddddd+++): 12 digits whose last two are the first ten modulo 97 (97 for 0). Decoration (+, *, /, spaces) is ignored. Read-only.';

create function accounting.rf_valid(p_reference text) returns boolean language plpgsql immutable parallel safe as $$
-- ISO 11649 creditor reference: "RF", two check digits, 1 to 21 alphanumeric characters; moving the first four
-- characters to the end and reading letters as A=10 .. Z=35 gives a number whose remainder mod 97 is 1 (ISO 7064 MOD 97-10).
declare v text := upper(regexp_replace(coalesce(p_reference, ''), '\s', '', 'g'));
begin
  if v !~ '^RF[0-9]{2}[A-Z0-9]{1,21}$' then return false; end if;
  return accounting.mod97(substr(v, 5) || left(v, 4)) = 1;
end $$;
comment on function accounting.rf_valid(text) is '@action Check an ISO 11649 creditor reference (RF + 2 check digits + up to 21 letters or digits). Spaces are ignored. Read-only.';

create function accounting.ogm_format(p_base bigint) returns text language plpgsql immutable parallel safe as $$
declare d text := lpad((p_base % 10000000000)::text, 10, '0'); v_check int := (p_base % 10000000000 % 97)::int;
begin
  d := d || lpad(case when v_check = 0 then 97 else v_check end::text, 2, '0');
  return '+++' || substr(d, 1, 3) || '/' || substr(d, 4, 4) || '/' || substr(d, 8, 5) || '+++';
end $$;
comment on function accounting.ogm_format(bigint) is 'Belgian structured communication +++ddd/dddd/ddddd+++ built from a number (its last ten digits) and its mod-97 check digits.';

create function accounting.rf_format(p_reference text) returns text language plpgsql immutable parallel safe as $$
declare v text := upper(regexp_replace(coalesce(p_reference, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if length(v) not between 1 and 21 then return null; end if;
  return 'RF' || lpad((98 - accounting.mod97(v || 'RF00'))::text, 2, '0') || v;
end $$;
comment on function accounting.rf_format(text) is 'ISO 11649 creditor reference (electronic format, no spaces) for a reference of 1 to 21 letters or digits; other characters are dropped. Null when nothing (or too much) is left.';

create function accounting.structured_reference_normalize(p_reference text) returns text language plpgsql immutable parallel safe as $$
-- Canonical form used for comparisons: the 12 digits of a valid OGM, or a valid RF reference without spaces. Null otherwise.
declare v text := upper(regexp_replace(coalesce(p_reference, ''), '\s', '', 'g')); d text;
begin
  if v ~ '^RF[0-9]{2}[A-Z0-9]{1,21}$' and accounting.rf_valid(v) then return v; end if;
  d := regexp_replace(v, '[+*/.-]', '', 'g');
  if d ~ '^[0-9]{12}$' and accounting.ogm_valid(d) then return d; end if;
  return null;
end $$;
comment on function accounting.structured_reference_normalize(text) is 'Canonical form of a structured reference: the 12 digits of a valid OGM, or a valid RF reference without spaces; null when the text is neither.';

create function accounting.structured_reference_display(p_normalized text) returns text language sql immutable parallel safe as $$
  select case when p_normalized ~ '^[0-9]{12}$'
              then '+++' || substr(p_normalized, 1, 3) || '/' || substr(p_normalized, 4, 4) || '/' || substr(p_normalized, 8, 5) || '+++'
              else p_normalized end
$$;
comment on function accounting.structured_reference_display(text) is 'Printed form of a normalized structured reference (+++ddd/dddd/ddddd+++ for an OGM).';

create function accounting.structured_reference_find(p_text text) returns text language plpgsql immutable parallel safe as $$
-- A structured reference written somewhere in free text (a statement label): a decorated OGM, an OGM written
-- ddd/dddd/ddddd, an RF reference (possibly in groups of four), or 12 bare digits that pass the OGM check.
declare v text := upper(coalesce(p_text, '')); m text[]; c text; i int;
begin
  m := regexp_match(v, '[+*]{3}\s*([0-9]{3})\s*/?\s*([0-9]{4})\s*/?\s*([0-9]{5})\s*[+*]{3}');
  if m is null then m := regexp_match(v, '(?:^|[^0-9])([0-9]{3})/([0-9]{4})/([0-9]{5})(?:[^0-9]|$)'); end if;
  if m is not null and accounting.ogm_valid(m[1] || m[2] || m[3]) then return m[1] || m[2] || m[3]; end if;
  m := regexp_match(v, '(?:^|[^A-Z0-9])(RF[0-9]{2}(?:\s?[A-Z0-9]){1,21})');
  if m is not null then
    c := regexp_replace(m[1], '\s', '', 'g');
    for i in reverse length(c) .. 5 loop
      if accounting.rf_valid(left(c, i)) then return left(c, i); end if;
    end loop;
  end if;
  for m in select regexp_matches(v, '(?:^|[^0-9])([0-9]{12})(?=[^0-9]|$)', 'g') loop
    if accounting.ogm_valid(m[1]) then return m[1]; end if;
  end loop;
  return null;
end $$;
comment on function accounting.structured_reference_find(text) is 'Finds a structured reference (OGM or RF) in free text such as a bank statement label; returns it normalized, or null.';

create function accounting.payment_reference_generate(p_company_id bigint, p_journal_entry_id bigint, p_name text) returns text
language plpgsql stable as $$
declare v_scheme text; v_country text;
begin
  select c.settings ->> 'payment_reference_scheme', co.code into v_scheme, v_country
    from core.company c left join core.country co on co.id = c.country_id where c.id = p_company_id;
  v_scheme := coalesce(nullif(v_scheme, ''), case when v_country = 'BE' then 'ogm' else 'rf' end);
  if v_scheme not in ('ogm', 'rf', 'invoice_number') then
    perform core.fail('payment_reference_scheme_invalid', format('unknown payment reference scheme "%s"', v_scheme),
                      'Set company settings.payment_reference_scheme to ogm, rf or invoice_number.');
  end if;
  return case v_scheme
    when 'ogm' then accounting.ogm_format(p_journal_entry_id)
    when 'rf' then coalesce(accounting.rf_format(p_name), accounting.rf_format(p_journal_entry_id::text))
    else p_name
  end;
end $$;
comment on function accounting.payment_reference_generate(bigint, bigint, text) is 'Payment reference for a customer invoice following the company setting payment_reference_scheme: ogm (from the entry id), rf (from the invoice number) or invoice_number. Default ogm in Belgium, rf elsewhere.';

create function accounting.journal_entry_payment_reference() returns trigger language plpgsql as $$
begin
  if new.state = 'posted' and old.state = 'draft' and new.type = 'customer_invoice' and coalesce(new.payment_reference, '') = '' then
    new.payment_reference := accounting.payment_reference_generate(new.company_id, new.id, new.name);
  end if;
  return new;
end $$;
create trigger journal_entry_payment_reference before update of state on accounting.journal_entry
  for each row execute function accounting.journal_entry_payment_reference();
comment on function accounting.journal_entry_payment_reference() is 'Gives a customer invoice without payment_reference a structured one when it is posted (see accounting.payment_reference_generate).';

-- ---------------------------------------------------------------------
-- Name similarity (pg_trgm when installed, else shared words)
-- ---------------------------------------------------------------------
create function accounting.name_similarity(p_a text, p_b text) returns numeric language plpgsql stable as $$
declare v_schema text; v numeric; a text[]; b text[];
begin
  if coalesce(trim(p_a), '') = '' or coalesce(trim(p_b), '') = '' then return 0; end if;
  select n.nspname into v_schema from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'pg_trgm';
  if v_schema is not null then
    execute format('select %I.similarity(lower($1), lower($2))', v_schema) into v using p_a, p_b;
    return round(v::numeric, 2);
  end if;
  a := array(select distinct w from regexp_split_to_table(lower(p_a), '[^[:alnum:]]+') w where length(w) > 1);
  b := array(select distinct w from regexp_split_to_table(lower(p_b), '[^[:alnum:]]+') w where length(w) > 1);
  return round(coalesce(cardinality(array(select unnest(a) intersect select unnest(b)))::numeric
                        / nullif(cardinality(array(select unnest(a) union select unnest(b))), 0), 0), 2);
end $$;
comment on function accounting.name_similarity(text, text) is 'Similarity of two names between 0 and 1: trigram similarity (pg_trgm) when the extension is installed, else the share of words they have in common.';

-- ---------------------------------------------------------------------
-- Matching rules: the match grammar
-- ---------------------------------------------------------------------
-- match is a JSON object; every condition given must hold (an empty object matches every line):
--   label_contains        text or [text]   the label contains one of them (case-insensitive)
--   label_regex           text             the label matches this POSIX regular expression (case-insensitive)
--   amount_min, amount_max number          bounds on the signed amount (money in > 0, out < 0), inclusive
--   direction             "in" | "out"     money in (amount > 0) or out (amount < 0)
--   journal_ids           [id]             the line is on one of these bank/cash journals
--   party_ids             [id]             the line's party (or its account holder) is one of these
--   counterparty_account  text or [text]   the counterparty account (IBAN) is one of these, spaces ignored
-- lines is a JSON array of counterpart lines, applied in order by accounting.matching_rule_apply:
--   {"account_id": id, "percent": p | "amount": a, "tax_ids": [id], "label": text}
--   percent takes p % of what is still unallocated (100 = all of it); amount takes a fixed amount in the direction of
--   the line (capped at what remains). With tax_ids the amount taken includes the taxes: it is split into base and tax.
create function accounting.jsonb_text_list(p jsonb) returns text[] language sql immutable parallel safe as $$
  select case jsonb_typeof(p) when 'string' then array[p #>> '{}']
                              when 'array' then array(select jsonb_array_elements_text(p)) end
$$;
comment on function accounting.jsonb_text_list(jsonb) is 'A JSON string or array of strings as a text array.';

create function accounting.matching_rule_validate() returns trigger language plpgsql as $$
declare r record; ln jsonb; v_ids bigint[]; k text;
        v_grammar constant text := 'match keys: label_contains, label_regex, amount_min, amount_max, direction (in|out), journal_ids, party_ids, counterparty_account.';
begin
  if jsonb_typeof(new.match) is distinct from 'object' then
    perform core.fail('rule_match_invalid', 'match must be a JSON object', v_grammar, 'match');
  end if;
  for r in select key, value from jsonb_each(new.match) loop
    case r.key
      when 'label_contains', 'counterparty_account' then
        if not (jsonb_typeof(r.value) = 'string' and r.value #>> '{}' <> ''
                or jsonb_typeof(r.value) = 'array' and jsonb_array_length(r.value) > 0
                   and not exists (select 1 from jsonb_array_elements(r.value) x where jsonb_typeof(x) <> 'string' or x #>> '{}' = '')) then
          perform core.fail('rule_match_invalid', format('%s must be a non-empty text or a list of texts', r.key), v_grammar, 'match');
        end if;
      when 'label_regex' then
        if jsonb_typeof(r.value) <> 'string' then perform core.fail('rule_match_invalid', 'label_regex must be a text', v_grammar, 'match'); end if;
        begin
          perform '' ~* (r.value #>> '{}');
        exception when invalid_regular_expression then
          perform core.fail('rule_match_invalid', format('label_regex is not a valid regular expression: %s', sqlerrm), 'Use POSIX regular expression syntax.', 'match');
        end;
      when 'amount_min', 'amount_max' then
        if jsonb_typeof(r.value) <> 'number' then perform core.fail('rule_match_invalid', format('%s must be a number', r.key), v_grammar, 'match'); end if;
      when 'direction' then
        if r.value #>> '{}' not in ('in', 'out') or jsonb_typeof(r.value) <> 'string' then
          perform core.fail('rule_match_invalid', 'direction must be "in" or "out"', v_grammar, 'match');
        end if;
      when 'journal_ids', 'party_ids' then
        if jsonb_typeof(r.value) <> 'array' or jsonb_array_length(r.value) = 0
           or exists (select 1 from jsonb_array_elements(r.value) x where jsonb_typeof(x) <> 'number') then
          perform core.fail('rule_match_invalid', format('%s must be a non-empty list of ids', r.key), v_grammar, 'match');
        end if;
        v_ids := array(select distinct (x #>> '{}')::bigint from jsonb_array_elements(r.value) x);
        if r.key = 'journal_ids' and (select count(*) from accounting.journal where id = any(v_ids) and company_id = new.company_id) <> cardinality(v_ids) then
          perform core.fail('rule_match_invalid', 'journal_ids contains a journal that does not exist in this company', null, 'match');
        end if;
        if r.key = 'party_ids' and (select count(*) from core.party where id = any(v_ids)) <> cardinality(v_ids) then
          perform core.fail('rule_match_invalid', 'party_ids contains a party that does not exist', null, 'match');
        end if;
      else
        perform core.fail('rule_match_unknown_key', format('unknown condition "%s" in match', r.key), v_grammar, 'match');
    end case;
  end loop;
  if (new.match ->> 'amount_min')::numeric > (new.match ->> 'amount_max')::numeric then
    perform core.fail('rule_match_invalid', 'amount_min is greater than amount_max', null, 'match');
  end if;
  if new.trigger = 'auto_validate' and new.match = '{}' then
    perform core.fail('rule_match_empty', 'a rule that reconciles automatically needs at least one condition',
                      'Add conditions to match, or use trigger auto_suggest.', 'match');
  end if;

  if jsonb_typeof(new.lines) is distinct from 'array' then
    perform core.fail('rule_lines_invalid', 'lines must be a JSON array', 'lines: [{"account_id": id, "percent": p | "amount": a, "tax_ids": [id], "label": text}]', 'lines');
  end if;
  for ln in select x from jsonb_array_elements(new.lines) x loop
    if jsonb_typeof(ln) <> 'object' then perform core.fail('rule_lines_invalid', 'each line must be a JSON object', null, 'lines'); end if;
    for k in select jsonb_object_keys(ln) loop
      if k not in ('account_id', 'percent', 'amount', 'tax_ids', 'label') then
        perform core.fail('rule_lines_invalid', format('unknown key "%s" in a rule line', k), 'Line keys: account_id, percent or amount, tax_ids, label.', 'lines');
      end if;
    end loop;
    if jsonb_typeof(ln -> 'account_id') is distinct from 'number'
       or not exists (select 1 from accounting.account where id = (ln ->> 'account_id')::bigint and company_id = new.company_id) then
      perform core.fail('rule_lines_invalid', 'every rule line needs the account_id of an account of this company', null, 'lines');
    end if;
    if (ln ? 'percent') = (ln ? 'amount') then
      perform core.fail('rule_lines_invalid', 'every rule line needs either percent or amount', null, 'lines');
    end if;
    if ln ? 'percent' and (jsonb_typeof(ln -> 'percent') <> 'number' or (ln ->> 'percent')::numeric not between 0.0001 and 100) then
      perform core.fail('rule_lines_invalid', 'percent must be a number above 0 and up to 100', null, 'lines');
    end if;
    if ln ? 'amount' and (jsonb_typeof(ln -> 'amount') <> 'number' or (ln ->> 'amount')::numeric <= 0) then
      perform core.fail('rule_lines_invalid', 'amount must be a positive number (it follows the direction of the statement line)', null, 'lines');
    end if;
    if ln ? 'tax_ids' then
      if jsonb_typeof(ln -> 'tax_ids') <> 'array' or exists (select 1 from jsonb_array_elements(ln -> 'tax_ids') x where jsonb_typeof(x) <> 'number') then
        perform core.fail('rule_lines_invalid', 'tax_ids must be a list of tax ids', null, 'lines');
      end if;
      v_ids := array(select distinct (x #>> '{}')::bigint from jsonb_array_elements(ln -> 'tax_ids') x);
      if (select count(*) from accounting.tax where id = any(v_ids) and company_id = new.company_id) <> cardinality(v_ids) then
        perform core.fail('rule_lines_invalid', 'tax_ids contains a tax that does not exist in this company', null, 'lines');
      end if;
    end if;
    if ln ? 'label' and jsonb_typeof(ln -> 'label') <> 'string' then
      perform core.fail('rule_lines_invalid', 'label must be a text', null, 'lines');
    end if;
  end loop;
  if new.trigger = 'auto_validate' and jsonb_array_length(new.lines) = 0 then
    perform core.fail('rule_lines_empty', 'a rule that reconciles automatically needs counterpart lines', 'Add at least one line.', 'lines');
  end if;
  return new;
end $$;
create trigger matching_rule_validate before insert or update of match, lines, trigger, company_id on accounting.matching_rule
  for each row execute function accounting.matching_rule_validate();
comment on function accounting.matching_rule_validate() is 'Checks the match grammar and the counterpart lines of a matching rule (see sql/26_bank_matching.sql).';

comment on table accounting.matching_rule is 'Bank reconciliation rule. match = conditions on statement lines, all of which must hold: label_contains (text or list), label_regex, amount_min / amount_max (signed amount: money in > 0), direction (in|out), journal_ids, party_ids, counterparty_account (IBAN, text or list). lines = counterpart lines booked by accounting.matching_rule_apply, in order: [{account_id, percent (of what remains) | amount (fixed), tax_ids (amount includes them), label}]. trigger: manual (offered on request), auto_suggest (suggested), auto_validate (applied by accounting.bank_auto_reconcile).';
comment on column accounting.matching_rule.match is 'Conditions: {"label_contains": "fee" | ["fee","charges"], "label_regex": "...", "amount_min": -50, "amount_max": 0, "direction": "out", "journal_ids": [3], "party_ids": [10], "counterparty_account": "BE.."}.';
comment on column accounting.matching_rule.lines is 'Counterpart lines: [{"account_id": 42, "percent": 100, "tax_ids": [7], "label": "Bank fees"}] or with "amount" instead of "percent".';

create function accounting.matching_rule_test(p_match jsonb, p_line accounting.bank_statement_line) returns text[] language plpgsql stable as $$
-- The reasons a statement line meets the conditions of a rule, or null when one of them fails.
declare v_reasons text[] := '{}'; v_label text := lower(coalesce(p_line.label, '')); v_hit text; v_list text[];
begin
  if p_match ? 'label_contains' then
    select x into v_hit from unnest(accounting.jsonb_text_list(p_match -> 'label_contains')) x where position(lower(x) in v_label) > 0 limit 1;
    if v_hit is null then return null; end if;
    v_reasons := v_reasons || format('Label contains "%s"', v_hit);
  end if;
  if p_match ? 'label_regex' then
    if coalesce(p_line.label, '') !~* (p_match ->> 'label_regex') then return null; end if;
    v_reasons := v_reasons || format('Label matches /%s/', p_match ->> 'label_regex');
  end if;
  if p_match ? 'amount_min' and p_line.amount < (p_match ->> 'amount_min')::numeric then return null; end if;
  if p_match ? 'amount_max' and p_line.amount > (p_match ->> 'amount_max')::numeric then return null; end if;
  if p_match ? 'amount_min' or p_match ? 'amount_max' then
    v_reasons := v_reasons || format('Amount %s is between %s and %s', p_line.amount,
                                     coalesce(p_match ->> 'amount_min', '-∞'), coalesce(p_match ->> 'amount_max', '+∞'));
  end if;
  if p_match ? 'direction' then
    if (p_match ->> 'direction' = 'in') <> (p_line.amount > 0) then return null; end if;
    v_reasons := v_reasons || case p_match ->> 'direction' when 'in' then 'Money in'::text else 'Money out'::text end;
  end if;
  if p_match ? 'journal_ids' then
    if not p_line.journal_id = any(array(select (x #>> '{}')::bigint from jsonb_array_elements(p_match -> 'journal_ids') x)) then return null; end if;
    v_reasons := v_reasons || 'Journal is one of the rule''s journals'::text;
  end if;
  if p_match ? 'party_ids' then
    if p_line.party_id is null or not exists (select 1 from jsonb_array_elements(p_match -> 'party_ids') x
                                              where (x #>> '{}')::bigint in (p_line.party_id, core.account_holder(p_line.party_id))) then
      return null;
    end if;
    v_reasons := v_reasons || format('Counterparty is %s', (select name from core.party where id = p_line.party_id));
  end if;
  if p_match ? 'counterparty_account' then
    v_list := array(select accounting.iban_normalize(x) from unnest(accounting.jsonb_text_list(p_match -> 'counterparty_account')) x);
    if accounting.iban_normalize(p_line.account_number) is null or not accounting.iban_normalize(p_line.account_number) = any(v_list) then
      return null;
    end if;
    v_reasons := v_reasons || format('Counterparty account is %s', accounting.iban_normalize(p_line.account_number));
  end if;
  return v_reasons;
end $$;
comment on function accounting.matching_rule_test(jsonb, accounting.bank_statement_line) is 'Evaluates a matching rule''s conditions on a statement line: the human-readable reasons when all hold, null when one fails.';

-- ---------------------------------------------------------------------
-- Suggestions
-- ---------------------------------------------------------------------
-- Scores (capped at 100):
--   open items   structured reference = the invoice's payment_reference 60 | label mentions its number/reference 40;
--                amount = open balance 30 (partial payment 5); party (statement party or counterparty IBAN) 15,
--                else name similarity up to 15; due within 30 days of the statement date 5
--   combinations of 2 to 4 open items of the line's party (among its 12 oldest) summing exactly to the amount:
--                40 + party 15 + label mentions all of them 40 (some: 15)
--   payments     posted entries on the bank account not yet on a statement line, same amount: 50 + party 25 +
--                booked within 3 days 15 (10 days: 8) + label mentions the payment or a reference it settles 20
--   rules        auto_validate 95, auto_suggest 75, manual 50
create function accounting.bank_match_candidates(p_line_id bigint)
returns table (kind text, score numeric, reasons text[], journal_line_ids bigint[], journal_entry_id bigint, party_id bigint,
               label text, amount numeric, rule_id bigint)
language plpgsql stable as $$
declare s accounting.bank_statement_line; j accounting.journal; v_ccy bigint; v_scur bigint; v_dec int; v_party bigint; v_party_name text;
        v_party_why text; v_iban text; v_sref text; v_lnorm text; r record; v_score numeric; v_why text[]; v_sim numeric; v_n int;
        v_hits int; v_days int;
begin
  select * into s from accounting.bank_statement_line b where b.id = p_line_id;
  if not found or s.is_reconciled then return; end if;
  select * into j from accounting.journal jj where jj.id = s.journal_id;
  select c.currency_id into v_ccy from core.company c where c.id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  select decimals into v_dec from core.currency where id = v_scur;
  v_iban := accounting.iban_normalize(s.account_number);
  v_sref := coalesce(accounting.structured_reference_normalize(s.structured_reference), accounting.structured_reference_find(s.label));
  v_lnorm := regexp_replace(lower(coalesce(s.label, '')), '[^a-z0-9]', '', 'g');

  -- who pays: the line's party, else the owner of the counterparty account
  if s.party_id is not null then
    v_party := core.account_holder(s.party_id);
    select name into v_party_name from core.party where id = v_party;
    v_party_why := format('Counterparty is %s', v_party_name);
  elsif v_iban is not null then
    select core.account_holder(b.party_id), p.name into v_party, v_party_name
      from core.party_bank_account b join core.party p on p.id = b.party_id
     where accounting.iban_normalize(b.account_number) = v_iban and b.active
       and b.party_id <> (select c.party_id from core.company c where c.id = s.company_id)
     order by b.trusted desc, b.id limit 1;
    if v_party is not null then v_party_why := format('Counterparty account %s belongs to %s', v_iban, v_party_name); end if;
  end if;

  -- 1. posted payments / bank entries not yet on the bank statement
  for r in
    select l.id as line_id, m.id as entry_id, m.name, m.ref, m.date, core.account_holder(m.party_id) as holder, p.name as party_name,
           case when l.currency_id = v_scur then l.foreign_amount else core.convert(l.balance, v_ccy, v_scur, s.company_id, s.date) end as amt,
           pay.name as pay_name, pay.memo
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id
      left join accounting.payment pay on pay.journal_entry_id = m.id
      left join accounting.payment_method pm on pm.id = pay.payment_method_id
      left join accounting.account oa on oa.id = pm.outstanding_account_id
      left join core.party p on p.id = m.party_id
     where m.journal_id = s.journal_id and m.state = 'posted' and m.company_id = s.company_id
       and (l.account_id = j.default_account_id
            or (l.account_id = pm.outstanding_account_id and oa.is_reconcilable and l.balance_due <> 0))
       and m.date between s.date - 90 and s.date + 30
       and m.reversed_entry_id is null
       and not exists (select 1 from accounting.journal_entry rv where rv.reversed_entry_id = m.id and rv.state = 'posted')
       and not exists (select 1 from accounting.bank_statement_line b where b.journal_entry_id = m.id)
       and not exists (select 1 from accounting.bank_statement_link k where k.journal_entry_id = m.id)
  loop
    continue when round(r.amt, v_dec) <> s.amount;
    v_score := 50; v_why := array[format('Amount equals the payment %s', coalesce(r.pay_name, r.name))];
    if v_party is not null and r.holder = v_party then
      v_score := v_score + 25; v_why := v_why || v_party_why;
    end if;
    v_days := abs(r.date - s.date);
    if v_days <= 3 then v_score := v_score + 15; v_why := v_why || format('Booked %s day(s) from the bank date', v_days);
    elsif v_days <= 10 then v_score := v_score + 8; v_why := v_why || format('Booked %s days from the bank date', v_days);
    end if;
    if v_sref is not null and accounting.structured_reference_find(r.memo) = v_sref then
      v_score := v_score + 20; v_why := v_why || format('Structured reference %s is in the payment memo', accounting.structured_reference_display(v_sref));
    elsif exists (select 1 from unnest(array[r.pay_name, r.memo, r.ref]) x
                   where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                     and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0) then
      v_score := v_score + 20; v_why := v_why || 'Label mentions the payment'::text;
    end if;
    kind := 'payment'; score := least(v_score, 100); reasons := v_why; journal_line_ids := array[r.line_id];
    journal_entry_id := r.entry_id; party_id := r.holder; label := concat_ws(' · ', coalesce(r.pay_name, r.name), r.party_name);
    amount := s.amount; rule_id := null;
    return next;
  end loop;

  -- 2. open receivable / payable items, one document at a time
  for r in
    with open as (
      select l.id, l.journal_entry_id, l.due_on, l.date,
             case when l.currency_id = v_scur then l.foreign_balance_due
                  when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                  else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end as avail
        from accounting.journal_line l
        join accounting.account a on a.id = l.account_id
        join accounting.journal_entry m on m.id = l.journal_entry_id
       where l.company_id = s.company_id and m.state = 'posted' and a.type in ('receivable', 'payable')
         and l.balance_due <> 0 and sign(l.balance_due) = sign(s.amount))
    select m.id, m.name, m.ref, m.payment_reference, m.gross_total, core.account_holder(m.party_id) as holder, p.name as party_name,
           array_agg(o.id order by coalesce(o.due_on, o.date), o.id) as ids, round(sum(o.avail), v_dec) as open_amount,
           min(coalesce(o.due_on, o.date)) as due_on
      from open o join accounting.journal_entry m on m.id = o.journal_entry_id left join core.party p on p.id = m.party_id
     group by m.id, p.name
  loop
    v_score := 0; v_why := '{}';
    if v_sref is not null and accounting.structured_reference_normalize(r.payment_reference) = v_sref then
      v_score := 60; v_why := array[format('Structured reference %s matches %s', accounting.structured_reference_display(v_sref), coalesce(r.name, r.payment_reference))];
    elsif exists (select 1 from unnest(array[r.name, r.payment_reference, r.ref]) x
                   where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                     and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0) then
      v_score := 40; v_why := array[format('Label mentions %s', coalesce(r.name, r.ref))];
    end if;
    if r.open_amount = s.amount then
      v_score := v_score + 30; v_why := v_why || 'Amount equals the open balance'::text;
    elsif abs(s.amount) < abs(r.open_amount) then
      v_score := v_score + 5; v_why := v_why || format('Partial payment: %s of %s still open', abs(s.amount), abs(r.open_amount));
    end if;
    if v_party is not null and r.holder = v_party then
      v_score := v_score + 15; v_why := v_why || v_party_why;
    elsif v_party is null and s.company_name is not null then
      v_sim := accounting.name_similarity(s.company_name, r.party_name);
      if v_sim >= 0.45 then
        v_score := v_score + round(15 * v_sim); v_why := v_why || format('Counterparty name "%s" resembles %s', s.company_name, r.party_name);
      end if;
    end if;
    if r.due_on between s.date - 30 and s.date + 30 then
      v_score := v_score + 5; v_why := v_why || format('Due on %s', r.due_on);
    end if;
    continue when v_score < 30;
    kind := 'open_items'; score := least(v_score, 100); reasons := v_why; journal_line_ids := r.ids;
    journal_entry_id := r.id; party_id := r.holder; label := concat_ws(' · ', r.name, r.party_name);
    amount := r.open_amount; rule_id := null;
    return next;
  end loop;

  -- 3. several open items of the same party adding up to the amount (2 to 4 among its 12 oldest)
  if v_party is not null then
    for r in
      with recursive items as (
        select row_number() over (order by x.due_on, x.id) as n, x.* from (
          select m.id, m.name, m.ref, m.payment_reference, array_agg(l.id order by l.id) as ids, min(coalesce(l.due_on, l.date)) as due_on,
                 round(sum(case when l.currency_id = v_scur then l.foreign_balance_due
                                when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                                else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end), v_dec) as open_amount
            from accounting.journal_line l
            join accounting.account a on a.id = l.account_id
            join accounting.journal_entry m on m.id = l.journal_entry_id
           where l.company_id = s.company_id and m.state = 'posted' and a.type in ('receivable', 'payable')
             and l.balance_due <> 0 and sign(l.balance_due) = sign(s.amount) and core.account_holder(m.party_id) = v_party
           group by m.id order by min(coalesce(l.due_on, l.date)), m.id limit 12) x),
      combo as (
        select i.n as last_n, array[i.n] as ns, i.open_amount as total, 1 as cnt from items i
        union all
        select i.n, c.ns || i.n, c.total + i.open_amount, c.cnt + 1
          from combo c join items i on i.n > c.last_n
         where c.cnt < 4 and abs(c.total + i.open_amount) <= abs(s.amount))
      select c.ns, c.cnt,
             (select array_agg(e order by e) from items i, unnest(i.ids) e where i.n = any(c.ns)) as ids,
             (select string_agg(coalesce(i.name, i.ref), ' + ' order by i.n) from items i where i.n = any(c.ns)) as names,
             (select count(*) from items i
               where i.n = any(c.ns)
                 and (accounting.structured_reference_normalize(i.payment_reference) = v_sref
                      or exists (select 1 from unnest(array[i.name, i.payment_reference, i.ref]) x
                                  where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                                    and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0))) as hits
        from combo c where c.cnt >= 2 and c.total = s.amount
       order by c.cnt, c.ns limit 3
    loop
      v_score := 40 + 15; v_why := array[format('The %s open items add up to the amount', r.cnt), v_party_why];
      if r.hits = r.cnt then v_score := v_score + 40; v_why := v_why || 'Label mentions every one of them'::text;
      elsif r.hits > 0 then v_score := v_score + 15; v_why := v_why || format('Label mentions %s of them', r.hits);
      end if;
      kind := 'open_items'; score := least(v_score, 100); reasons := v_why; journal_line_ids := r.ids;
      journal_entry_id := null; party_id := v_party; label := concat_ws(' · ', r.names, v_party_name);
      amount := s.amount; rule_id := null;
      return next;
    end loop;
  end if;

  -- 4. matching rules whose conditions hold
  for r in select mr.* from accounting.matching_rule mr
            where mr.company_id = s.company_id and mr.active and jsonb_array_length(mr.lines) > 0
            order by mr.sequence, mr.id loop
    v_why := accounting.matching_rule_test(r.match, s);
    continue when v_why is null;
    kind := 'rule'; score := case r.trigger when 'auto_validate' then 95 when 'auto_suggest' then 75 else 50 end;
    reasons := format('Matching rule "%s" applies', r.name) || v_why; journal_line_ids := '{}';
    journal_entry_id := null; party_id := s.party_id; label := r.name; amount := s.amount; rule_id := r.id;
    return next;
  end loop;
end $$;
comment on function accounting.bank_match_candidates(bigint) is 'Every reconciliation candidate of a statement line with its score and reasons, unordered. Used by accounting.bank_match_suggestions and accounting.bank_auto_reconcile.';

create function accounting.bank_match_ranked(p_line_id bigint, p_limit int default 5)
returns table (rank int, kind text, score numeric, reasons text[], journal_line_ids bigint[], journal_entry_id bigint, party_id bigint,
               label text, amount numeric, rule_id bigint)
language sql stable as $$
  select (row_number() over (order by c.score desc, array_position(array['payment','open_items','rule'], c.kind),
                                      abs(c.amount - s.amount), cardinality(c.journal_line_ids), c.journal_entry_id, c.rule_id))::int,
         c.kind, c.score, c.reasons, c.journal_line_ids, c.journal_entry_id, c.party_id, c.label, c.amount, c.rule_id
    from accounting.bank_statement_line s, accounting.bank_match_candidates(p_line_id) c
   where s.id = p_line_id
   order by 1 limit greatest(coalesce(p_limit, 5), 0)
$$;
comment on function accounting.bank_match_ranked(bigint, int) is 'Ranked reconciliation candidates of a statement line (no rights check; see accounting.bank_match_suggestions).';

create function accounting.bank_match_suggestions(p_line_id bigint, p_limit int default 5)
returns table (rank int, kind text, score numeric, reasons text[], journal_line_ids bigint[], journal_entry_id bigint, party_id bigint,
               label text, amount numeric, rule_id bigint)
language plpgsql stable as $$
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'read');
  return query select * from accounting.bank_match_ranked(p_line_id, p_limit);
end $$;
comment on function accounting.bank_match_suggestions(bigint, integer) is '@action Ranked ways to reconcile a bank statement line, best first, each with a score from 0 to 100 and the reasons behind it: a posted payment not yet on the bank (kind payment), open invoices or bills alone or several of one party adding up to the amount (kind open_items), or a matching rule whose conditions hold (kind rule). Pass journal_line_ids to statement_line_reconcile, or rule_id to matching_rule_apply. Empty for a reconciled line. Read-only. [when is_reconciled in (false)]';

-- ---------------------------------------------------------------------
-- Matching rules: applying one
-- ---------------------------------------------------------------------
create function accounting.matching_rule_apply(p_line_id bigint, p_rule_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; j accounting.journal; mr accounting.matching_rule; v_ccy bigint; v_scur bigint; v_dec int;
        v_entry bigint; v_rest numeric; v_part numeric; v_base numeric; v_tax_sum numeric; ln jsonb; tx jsonb; v_tx jsonb;
        v_tax_ids bigint[]; v_gross numeric; v_excl numeric; v_incl numeric; v_n int; v_i int; v_parts jsonb := '[]'; p jsonb; v_bal numeric;
        v_last bigint; t accounting.tax; d accounting.tax_distribution; v_doc text; v_name text;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if s.is_reconciled then perform core.fail('already_reconciled', 'statement line is already reconciled', 'Undo it first with bank_line_unreconcile.'); end if;
  select * into mr from accounting.matching_rule where id = p_rule_id and company_id = s.company_id;
  if not found then perform core.fail('not_found', format('matching rule %s not found in the company of the statement line', p_rule_id)); end if;
  if not mr.active then perform core.fail('rule_inactive', format('matching rule "%s" is archived', mr.name)); end if;
  if jsonb_array_length(mr.lines) = 0 then
    perform core.fail('rule_lines_empty', format('matching rule "%s" has no counterpart lines', mr.name), 'Add lines to the rule.');
  end if;
  if accounting.matching_rule_test(mr.match, s) is null then
    perform core.fail('rule_not_applicable', format('the statement line does not meet the conditions of matching rule "%s"', mr.name),
                      'Check the rule''s match conditions against the line (label, amount, direction, journal, party, account).');
  end if;
  select * into j from accounting.journal where id = s.journal_id;
  select currency_id into v_ccy from core.company where id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  select decimals into v_dec from core.currency where id = v_scur;

  -- 1. what each rule line takes, in the statement currency, split into base and taxes
  v_rest := s.amount;
  for ln in select x from jsonb_array_elements(mr.lines) x loop
    exit when v_rest = 0;
    v_part := case when ln ? 'amount' then sign(s.amount) * least(round(abs((ln ->> 'amount')::numeric), v_dec), abs(v_rest))
                   else round(v_rest * (ln ->> 'percent')::numeric / 100.0, v_dec) end;
    continue when v_part = 0;
    v_rest := v_rest - v_part;
    v_name := coalesce(ln ->> 'label', mr.name);
    v_tax_ids := array(select (x #>> '{}')::bigint from jsonb_array_elements(coalesce(ln -> 'tax_ids', '[]')) x);
    if cardinality(v_tax_ids) = 0 then
      v_parts := v_parts || jsonb_build_object('account_id', ln -> 'account_id', 'amount', v_part, 'name', v_name);
      continue;
    end if;
    -- the amount includes the taxes: base = amount / (total with taxes / total without), per the rule's taxes
    v_tx := accounting.compute_taxes(v_tax_ids, 100, 1, v_scur, false, false);
    v_excl := (v_tx ->> 'total_excluded')::numeric; v_incl := (v_tx ->> 'total_included')::numeric;
    if v_excl = 0 then perform core.fail('rule_taxes_invalid', 'the taxes of the rule line leave no base'); end if;
    v_gross := v_part;
    v_base := round(v_part * v_excl / v_incl, v_dec);
    -- base report tags of the taxes (invoice tags, or refund tags when the money goes the other way)
    v_parts := v_parts || jsonb_build_object('account_id', ln -> 'account_id', 'amount', v_base, 'name', v_name, 'tax_ids', to_jsonb(v_tax_ids),
                 'tax_tags', to_jsonb(array(select distinct tag from accounting.flatten_taxes(v_tax_ids) ft join accounting.tax bt on bt.id = ft.id,
                   unnest(case when (bt.usage = 'purchase') = (s.amount < 0) or bt.usage = 'none' then bt.base_tags_invoice else bt.base_tags_refund end) tag)));
    v_tax_sum := 0; v_n := jsonb_array_length(v_tx -> 'taxes'); v_i := 0;
    for tx in select x from jsonb_array_elements(v_tx -> 'taxes') x loop
      v_i := v_i + 1;
      select * into t from accounting.tax where id = (tx ->> 'tax_id')::bigint;
      -- a purchase tax on money out (or a sales tax on money in) is an ordinary tax; the other way round, a refund
      v_doc := case when (t.usage = 'purchase') = (s.amount < 0) or t.usage = 'none' then 'invoice' else 'refund' end;
      select * into d from accounting.tax_distribution where tax_id = t.id and document_type = v_doc and account_id is not null order by id limit 1;
      -- the last tax takes what is left of the gross amount, so base + taxes = the amount taken
      v_part := case when v_i = v_n then v_gross - v_base - v_tax_sum
                     else round(v_base * (tx ->> 'amount')::numeric / v_excl, v_dec) end;
      v_tax_sum := v_tax_sum + v_part;
      continue when v_part = 0;
      v_parts := v_parts || jsonb_build_object('account_id', coalesce(d.account_id, (ln ->> 'account_id')::bigint), 'amount', v_part,
                                               'name', coalesce(t.label, t.name), 'tax_id', t.id, 'tax_base', v_base,
                                               'tax_tags', to_jsonb(coalesce(d.tags, '{}'::text[])), 'tax_distribution_id', d.id);
    end loop;
  end loop;
  if v_rest <> 0 and j.suspense_account_id is null then
    perform core.fail('amount_unmatched', format('%s of the statement line is not covered by matching rule "%s"', v_rest, mr.name),
                      'Make the last rule line take 100 percent, or set a suspense account on the journal.');
  end if;

  -- 2. the entry: the bank line, the counterpart lines (opposite sign), any remainder on the suspense account
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (s.company_id, s.journal_id, 'entry', s.date, s.party_id, v_scur, s.label) returning id into v_entry;
  v_bal := core.convert(s.amount, v_scur, v_ccy, s.company_id, s.date);
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, s.company_id, j.default_account_id, s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, s.amount);
  if v_rest <> 0 then
    v_parts := v_parts || jsonb_build_object('account_id', j.suspense_account_id, 'amount', v_rest, 'name', s.label);
  end if;
  for p in select x from jsonb_array_elements(v_parts) x loop
    v_bal := core.convert(-(p ->> 'amount')::numeric, v_scur, v_ccy, s.company_id, s.date);
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount,
                                         tax_ids, tax_id, tax_base, tax_tags, tax_distribution_id)
    values (v_entry, s.company_id, (p ->> 'account_id')::bigint, s.party_id, p ->> 'name', greatest(v_bal, 0), greatest(-v_bal, 0), v_scur,
            -(p ->> 'amount')::numeric,
            coalesce(array(select (x #>> '{}')::bigint from jsonb_array_elements(p -> 'tax_ids') x), '{}'),
            (p ->> 'tax_id')::bigint, -(p ->> 'tax_base')::numeric,
            coalesce(array(select jsonb_array_elements_text(p -> 'tax_tags')), '{}'), (p ->> 'tax_distribution_id')::bigint)
    returning id into v_last;
  end loop;
  -- conversion rounding: the last line balances the entry in company currency
  select sum(debit - credit) into v_bal from accounting.journal_line where journal_entry_id = v_entry;
  if v_bal <> 0 then
    update accounting.journal_line set debit = greatest(debit - credit - v_bal, 0), credit = greatest(credit - debit + v_bal, 0) where id = v_last;
  end if;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
  insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id) values (s.company_id, s.id, v_entry);
  perform core.emit('accounting.bank_statement_line.reconciled', 'accounting.bank_statement_line', s.id,
                    jsonb_build_object('journal_entry_id', v_entry, 'rule_id', mr.id, 'kind', 'rule'), s.company_id);
  return v_entry;
end $$;
comment on function accounting.matching_rule_apply(bigint, bigint) is '@action Reconcile a bank statement line with a matching rule: books the line against the rule''s counterpart lines (account, percent of what remains or a fixed amount, taxes included in the amount and split out, label), e.g. bank fees or interest; any remainder goes to the journal''s suspense account. Refused when the line does not meet the rule''s conditions. Returns the journal entry id. [when is_reconciled in (false)]';

-- ---------------------------------------------------------------------
-- Automatic reconciliation
-- ---------------------------------------------------------------------
create function accounting.bank_auto_reconcile(p_journal_id bigint, p_min_score numeric default 90, p_dry_run boolean default false)
returns jsonb language plpgsql set app.action = 'on' as $$
declare v_line record; x record; b record; v_found boolean; v_second numeric; v_n int := 0; v_proposed jsonb := '[]'; v_applied jsonb := '[]';
        v_failed jsonb := '[]'; v_entry bigint; v_item jsonb; v_company bigint;
begin
  perform core.require_row('accounting.journal', p_journal_id, 'write');
  select company_id into v_company from accounting.journal where id = p_journal_id and type in ('bank', 'cash', 'credit');
  if not found then perform core.fail('journal_type', 'automatic reconciliation works on bank, cash and credit-card journals'); end if;
  for v_line in select id from accounting.bank_statement_line where journal_id = p_journal_id and not is_reconciled order by date, id loop
    v_found := false; v_second := null;
    for x in select * from accounting.bank_match_ranked(v_line.id, 2) loop
      if x.rank = 1 then b := x; v_found := true; else v_second := x.score; end if;
    end loop;
    -- certain enough, and unambiguous: the runner-up is at least 10 points lower
    continue when not v_found;
    continue when b.score < p_min_score or v_second is not null and v_second > b.score - 10;
    v_item := jsonb_build_object('line_id', v_line.id, 'kind', b.kind, 'score', b.score, 'label', b.label, 'reasons', to_jsonb(b.reasons),
                                 'journal_line_ids', to_jsonb(b.journal_line_ids), 'journal_entry_id', b.journal_entry_id, 'rule_id', b.rule_id,
                                 'amount', b.amount);
    if p_dry_run then v_proposed := v_proposed || v_item; continue; end if;
    begin
      perform core.trust_begin();
      if b.kind = 'rule' then
        v_entry := accounting.matching_rule_apply(v_line.id, b.rule_id);
      else
        v_entry := accounting.statement_line_reconcile(v_line.id, b.journal_line_ids, null);
        perform core.emit('accounting.bank_statement_line.reconciled', 'accounting.bank_statement_line', v_line.id,
                          jsonb_build_object('journal_entry_id', v_entry, 'kind', b.kind, 'score', b.score, 'automatic', true), v_company);
      end if;
      perform core.trust_end();
      v_applied := v_applied || (v_item || jsonb_build_object('reconcile_entry_id', v_entry));
      v_n := v_n + 1;
    exception when others then
      v_failed := v_failed || jsonb_build_object('line_id', v_line.id, 'error', sqlerrm);
    end;
  end loop;
  return jsonb_build_object('reconciled', v_n, 'proposed', v_proposed, 'applied', v_applied, 'failed', v_failed,
                            'remaining', (select count(*) from accounting.bank_statement_line where journal_id = p_journal_id and not is_reconciled));
end $$;
comment on function accounting.bank_auto_reconcile(bigint, numeric, boolean) is '@action Reconcile every unreconciled statement line of a bank journal whose best suggestion scores at least p_min_score and is unambiguous (the runner-up scores at least 10 points less), through statement_line_reconcile or matching_rule_apply. With p_dry_run nothing is booked and proposed lists what would be. Returns {reconciled, proposed, applied, failed, remaining}.';

create function accounting.bank_auto_reconcile_due() returns int language plpgsql set app.action = 'on' as $$
declare v_journal bigint; r jsonb; n int := 0;
begin
  for v_journal in select distinct b.journal_id from accounting.bank_statement_line b join accounting.journal j on j.id = b.journal_id
                    where not b.is_reconciled and j.active and j.type in ('bank', 'cash', 'credit') order by 1 loop
    begin
      perform core.trust_begin(); r := accounting.bank_auto_reconcile(v_journal); perform core.trust_end();
      n := n + (r ->> 'reconciled')::int;
    exception when others then
      raise warning 'automatic bank reconciliation failed for journal %: %', v_journal, sqlerrm;
    end;
  end loop;
  return n;
end $$;
comment on function accounting.bank_auto_reconcile_due() is 'Daily job: runs accounting.bank_auto_reconcile (default threshold 90) on every bank, cash and credit-card journal with unreconciled statement lines. Returns the number of lines reconciled.';
insert into core.job (name, command, schedule) values ('accounting.bank_auto_reconcile', 'select accounting.bank_auto_reconcile_due()', '1 day');

-- ---------------------------------------------------------------------
-- Undoing a reconciliation
-- ---------------------------------------------------------------------
create function accounting.bank_line_unreconcile(p_line_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; m accounting.journal_entry; v_owned boolean; v_lines bigint[]; v_mode text;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if not s.is_reconciled then perform core.fail('line_not_reconciled', 'the statement line is not reconciled'); end if;
  select * into m from accounting.journal_entry where id = s.journal_entry_id;
  -- an entry booked for this line (statement_line_reconcile against open items, or matching_rule_apply): same journal,
  -- date and label, the line's amount on the bank account, and not a payment's own entry
  v_owned := m.id is not null and m.state = 'posted' and m.journal_id = s.journal_id and m.date = s.date and m.ref is not distinct from s.label
             and not exists (select 1 from accounting.payment p where p.journal_entry_id = m.id)
             and exists (select 1 from accounting.journal_line l join accounting.journal j on j.id = m.journal_id
                          where l.journal_entry_id = m.id and l.account_id = j.default_account_id and l.foreign_amount = s.amount);
  if v_owned then
    v_lines := array(select l.id from accounting.journal_line l join accounting.account a on a.id = l.account_id
                      where l.journal_entry_id = m.id and (a.is_reconcilable or a.type in ('receivable', 'payable')));
    if cardinality(v_lines) > 0 then
      perform core.trust_begin(); perform accounting.unreconcile(v_lines); perform core.trust_end();
    end if;
    begin
      -- back to draft and cancelled when the period is open and the journal is not hash-chained, else reversed today
      perform core.trust_begin(); perform accounting.journal_entry_reset_to_draft(m.id); perform accounting.journal_entry_cancel(m.id); perform core.trust_end();
      v_mode := 'cancelled';
    exception when sqlstate 'ERP01' then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(m.id, current_date, 'bank statement line unreconciled', true); perform core.trust_end();
      v_mode := 'reversed';
    end;
  else
    v_mode := 'unlinked';
  end if;
  update accounting.bank_statement_line set is_reconciled = false, journal_entry_id = null where id = s.id;
  delete from accounting.bank_statement_link where statement_line_id = s.id;
  perform core.emit('accounting.bank_statement_line.unreconciled', 'accounting.bank_statement_line', s.id,
                    jsonb_build_object('journal_entry_id', m.id, 'mode', v_mode), s.company_id);
  return v_mode;
end $$;
comment on function accounting.bank_line_unreconcile(bigint) is '@action Undo the reconciliation of a bank statement line. An entry booked for the line (against invoices, a write-off or a matching rule) is unmatched from the invoices and cancelled, or reversed when its period is locked or its journal hash-chained; a line linked to an existing payment is simply unlinked. Returns cancelled, reversed or unlinked. [when is_reconciled in (true)]';
