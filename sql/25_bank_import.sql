-- =====================================================================
-- SORlean · 25_bank_import — bank statements and their import from the files banks deliver:
--   ISO 20022 camt.053 (BankToCustomerStatement), Belgian CODA 2.6 (Febelfin), SWIFT MT940,
--   OFX 1.x / 2.x, CSV with a column mapping, and the neutral JSON that bank feeds produce.
-- Every parser turns a file into one neutral shape, and one loader stores it:
--   {statements: [{account: {iban, number, currency}, reference, date, opening_balance, closing_balance,
--                  transactions: [{external_id, booking_date, value_date, amount, currency, foreign_amount, foreign_currency,
--                                  label, counterparty_name, counterparty_account, counterparty_bic,
--                                  structured_reference, details}]}],
--    skipped, warnings}
-- Amounts are signed from the account holder's side: + money in, - money out.
-- =====================================================================

create domain accounting.bank_file_format as text check (value in ('camt053', 'coda', 'mt940', 'ofx', 'csv', 'json'));
comment on domain accounting.bank_file_format is 'Format of a bank statement file: ISO 20022 camt.053, Belgian CODA, SWIFT MT940, OFX, CSV or the neutral JSON of bank feeds.';

-- ---------------------------------------------------------------------
-- Statements
-- ---------------------------------------------------------------------
create table accounting.bank_statement (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  journal_id bigint not null references accounting.journal,
  reference  text not null,
  date       date not null,
  opening_balance numeric(16,2),
  closing_balance numeric(16,2),
  currency_id bigint references core.currency,
  source_format text check (source_format in ('camt053', 'coda', 'mt940', 'ofx', 'csv', 'json')),
  file_name  text,
  attachment_id bigint references core.attachment on delete set null,
  line_count int not null default 0,
  balance_ok boolean,
  state      text not null default 'draft' check (state in ('draft', 'confirmed')),
  confirmed_at timestamptz
);
comment on table accounting.bank_statement is 'One statement of a bank or cash account: its opening and closing balances and the transactions between them (accounting.bank_statement_line.statement_id). Created by accounting.bank_statement_import from a bank file, or by hand. | flags: audited';
comment on column accounting.bank_statement.reference is 'The bank''s statement number or identifier (camt.053 Stmt/Id, CODA sequence number, MT940 :28C:), or a generated one.';
comment on column accounting.bank_statement.date is 'Date of the closing balance (end of the statement period).';
comment on column accounting.bank_statement.opening_balance is 'Balance before the first line, in the statement currency.';
comment on column accounting.bank_statement.closing_balance is 'Balance after the last line, in the statement currency.';
comment on column accounting.bank_statement.currency_id is 'Currency of the account (the journal''s currency, else the company currency).';
comment on column accounting.bank_statement.source_format is 'File format the statement was imported from. NULL = entered by hand.';
comment on column accounting.bank_statement.attachment_id is 'The imported file, kept as it was uploaded.';
comment on column accounting.bank_statement.line_count is 'Number of lines on the statement (server computed).';
comment on column accounting.bank_statement.balance_ok is 'True when opening balance + the lines = closing balance; NULL while a balance is missing (server computed).';
comment on column accounting.bank_statement.state is '[action-only] draft -> confirmed (accounting.bank_statement_confirm, which checks the balance chain).';
comment on column accounting.bank_statement.confirmed_at is 'When the statement was confirmed (server set).';
comment on column accounting.bank_statement.company_id is 'Company of the journal (default: the request''s company).';
comment on column accounting.bank_statement.journal_id is 'Bank or cash journal the statement belongs to; the statements of a journal form a chain of balances.';
comment on column accounting.bank_statement.file_name is 'Name of the imported file as uploaded (the filename given to accounting.bank_statement_import); NULL when entered by hand.';
create index on accounting.bank_statement (journal_id, date);

alter table accounting.bank_statement_line add column if not exists statement_id bigint references accounting.bank_statement on delete cascade;
alter table accounting.bank_statement_line add column if not exists structured_reference text;
comment on column accounting.bank_statement_line.statement_id is 'The statement the line belongs to. Lines of a confirmed statement keep their date and amount.';
comment on column accounting.bank_statement_line.structured_reference is 'Structured payment reference found on the transaction: a Belgian structured communication (OGM/VCS) as its 12 digits, or an ISO 11649 creditor reference (RF...) compact and upper-case. Both are checked (mod 97) before they are stored.';
comment on column accounting.bank_statement_line.company_name is 'Counterparty name as the bank reports it.';
comment on column accounting.bank_statement_line.account_number is 'Counterparty account (IBAN or local number) as the bank reports it.';
comment on column accounting.bank_statement_line.external_id is 'Bank transaction id, or "h:" + a hash of date, amount, reference and counterparty when the file has none; unique per journal, so a file imported twice adds nothing.';
create index on accounting.bank_statement_line (statement_id);

insert into core.search_field (entity, field, weight, position) values
 ('accounting.bank_statement', 'reference', 'A', 1), ('accounting.bank_statement', 'file_name', 'B', 2);

create function accounting.bank_statement_check() returns trigger language plpgsql as $$
declare j accounting.journal; v_count int; v_sum numeric;
begin
  if tg_op = 'DELETE' then
    if old.state = 'confirmed' then
      perform core.fail('statement_confirmed', format('statement %s is confirmed', old.reference), 'A confirmed statement is part of the balance chain and cannot be deleted.');
    end if;
    if exists (select 1 from accounting.bank_statement_line where statement_id = old.id and is_reconciled) then
      perform core.fail('statement_has_reconciled_lines', format('statement %s has reconciled lines', old.reference), 'Undo the reconciliation of its lines first.');
    end if;
    return old;
  end if;
  select * into j from accounting.journal where id = new.journal_id;
  if j.type not in ('bank', 'cash') then
    perform core.fail('journal_not_bank', format('journal %s is not a bank or cash journal', j.code), 'Statements belong to bank or cash journals.', 'journal_id');
  end if;
  new.company_id := j.company_id;
  new.currency_id := coalesce(new.currency_id, j.currency_id, (select currency_id from core.company where id = j.company_id));
  if tg_op = 'UPDATE' and old.state = 'confirmed' and new.state = 'confirmed'
     and (new.journal_id, new.date, new.opening_balance, new.closing_balance, new.currency_id)
         is distinct from (old.journal_id, old.date, old.opening_balance, old.closing_balance, old.currency_id) then
    perform core.fail('statement_confirmed', format('statement %s is confirmed', old.reference), 'Its balances, date and journal are final.');
  end if;
  select count(*), coalesce(sum(amount), 0) into v_count, v_sum from accounting.bank_statement_line where statement_id = new.id;
  new.line_count := v_count;
  new.balance_ok := case when new.opening_balance is null or new.closing_balance is null then null
                         else new.opening_balance + v_sum = new.closing_balance end;
  return new;
end $$;
create trigger bank_statement_check before insert or update or delete on accounting.bank_statement
  for each row execute function accounting.bank_statement_check();

create function accounting.bank_statement_line_guard() returns trigger language plpgsql as $$
declare v_state text; v_journal bigint; v_ref text;
begin
  if tg_op in ('UPDATE', 'DELETE') and old.statement_id is not null then
    select state into v_state from accounting.bank_statement where id = old.statement_id;
    if v_state = 'confirmed' and (tg_op = 'DELETE' or (new.statement_id, new.journal_id, new.date, new.amount, new.currency_id)
                                  is distinct from (old.statement_id, old.journal_id, old.date, old.amount, old.currency_id)) then
      if tg_op = 'DELETE' and not exists (select 1 from accounting.bank_statement where id = old.statement_id) then return old; end if;
      perform core.fail('statement_confirmed', 'the line belongs to a confirmed statement', 'Its date and amount are final; only its reconciliation can change.');
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if new.statement_id is not null and (tg_op = 'INSERT' or new.statement_id is distinct from old.statement_id) then
    select state, journal_id, reference into v_state, v_journal, v_ref from accounting.bank_statement where id = new.statement_id;
    if v_state = 'confirmed' then
      perform core.fail('statement_confirmed', format('statement %s is confirmed', v_ref), 'Add the line to a draft statement.', 'statement_id');
    end if;
    if v_journal <> new.journal_id then
      perform core.fail('statement_journal_mismatch', 'the line and its statement are in different journals', 'Use a statement of the line''s journal.', 'statement_id');
    end if;
    new.statement_ref := coalesce(new.statement_ref, v_ref);
  end if;
  return new;
end $$;
create trigger bank_statement_line_guard before insert or update or delete on accounting.bank_statement_line
  for each row execute function accounting.bank_statement_line_guard();

-- line count and balance check of the statements touched, once per SQL statement (an import inserts all lines at once)
create function accounting.bank_statement_line_totals() returns trigger language plpgsql as $$
begin
  if tg_op in ('INSERT', 'UPDATE') then
    update accounting.bank_statement s set line_count = s.line_count
     where s.id in (select statement_id from new_rows where statement_id is not null);
  end if;
  if tg_op in ('UPDATE', 'DELETE') then
    update accounting.bank_statement s set line_count = s.line_count
     where s.id in (select statement_id from old_rows where statement_id is not null);
  end if;
  return null;
end $$;
create trigger bank_statement_line_totals_ins after insert on accounting.bank_statement_line
  referencing new table as new_rows for each statement execute function accounting.bank_statement_line_totals();
create trigger bank_statement_line_totals_upd after update on accounting.bank_statement_line
  referencing new table as new_rows old table as old_rows for each statement execute function accounting.bank_statement_line_totals();
create trigger bank_statement_line_totals_del after delete on accounting.bank_statement_line
  referencing old table as old_rows for each statement execute function accounting.bank_statement_line_totals();

-- ---------------------------------------------------------------------
-- Value helpers: references, amounts, dates, accounts
-- ---------------------------------------------------------------------
create function accounting.bank_ogm_ok(p_digits text) returns boolean language sql immutable parallel safe as $$
  -- Belgian structured communication (Febelfin "gestructureerde mededeling / communication structurée"):
  -- 10 digits, then 2 check digits = the 10 digits mod 97, 97 when the remainder is 0.
  select coalesce(p_digits ~ '^[0-9]{12}$'
         and (case when left(p_digits, 10)::bigint % 97 = 0 then 97 else left(p_digits, 10)::bigint % 97 end) = right(p_digits, 2)::int, false)
$$;

create function accounting.bank_rf_ok(p_ref text) returns boolean language sql immutable parallel safe as $$
  -- ISO 11649 creditor reference: 'RF', 2 check digits, 1 to 21 alphanumerics; valid when ISO 7064 mod 97-10 of
  -- reference || 'RF' || check digits (letters A=10 .. Z=35) equals 1.
  select coalesce(p_ref ~ '^RF[0-9]{2}[A-Z0-9]{1,21}$' and accounting.mod97(substr(p_ref, 5) || left(p_ref, 4)) = 1, false)
$$;

create function accounting.bank_reference_extract(p text) returns text language plpgsql immutable parallel safe as $$
-- Finds a valid structured payment reference in a text: a Belgian OGM (+++ddd/dddd/ddddd+++, ***...***, or the bare
-- 12 digits when the text is nothing else), returned as its 12 digits; or an ISO 11649 RF reference, compact or printed
-- in groups of four, returned compact. NULL when none is valid.
declare v text := upper(coalesce(p, '')); m text[]; d text; r text; parts text[]; n int;
begin
  if btrim(v) = '' then return null; end if;
  m := regexp_match(v, '[+*]{3}\s*([0-9]{3})\s*/?\s*([0-9]{4})\s*/?\s*([0-9]{5})\s*[+*]{3}');
  if m is null then m := regexp_match(v, '^\s*([0-9]{3})\s*/?\s*([0-9]{4})\s*/?\s*([0-9]{5})\s*$'); end if;
  if m is not null then
    d := m[1] || m[2] || m[3];
    if accounting.bank_ogm_ok(d) then return d; end if;
  end if;
  for m in select regexp_matches(v, '(?:^|[^A-Z0-9])(RF[0-9]{2}[A-Z0-9]{1,21})(?:[^A-Z0-9]|$)', 'g') loop
    if accounting.bank_rf_ok(m[1]) then return m[1]; end if;
  end loop;
  m := regexp_match(v, '(?:^|[^A-Z0-9])RF([0-9]{2})((?: [A-Z0-9]{1,4}){1,6})');
  if m is not null then
    parts := string_to_array(btrim(m[2]), ' ');
    for n in reverse cardinality(parts) .. 1 loop
      r := 'RF' || m[1] || array_to_string(parts[1:n], '');
      if accounting.bank_rf_ok(r) then return r; end if;
    end loop;
  end if;
  return null;
end $$;
comment on function accounting.bank_reference_extract(text) is 'The structured payment reference in a text, checked: Belgian OGM as 12 digits, or an ISO 11649 RF reference compact. NULL when there is none.';

create function accounting.bank_reference_display(p_ref text) returns text language sql immutable parallel safe as $$
  -- a stored structured reference as people read it: +++ddd/dddd/ddddd+++ for an OGM, the RF reference as it is
  select case when p_ref ~ '^[0-9]{12}$' then '+++' || substr(p_ref, 1, 3) || '/' || substr(p_ref, 4, 4) || '/' || substr(p_ref, 8, 5) || '+++' else p_ref end
$$;

create function accounting.bank_amount(p text, p_decimal text default null) returns numeric language plpgsql immutable as $$
-- A bank amount as text: spaces, currency signs and thousands separators are dropped; "-12,50", "12.50-", "(12.50)" all work.
-- p_decimal is the decimal mark ('.' or ','); without it the last of '.' / ',' is the decimal mark when 1 or 2 digits follow it.
declare v text := btrim(coalesce(p, '')); v_neg boolean := false; v_dec text := p_decimal;
begin
  v := regexp_replace(v, '[\s''’\u00a0\u202f]|[A-Za-z€$£]', '', 'g');
  if v = '' then return null; end if;
  if v ~ '^\(.*\)$' then v_neg := true; v := substr(v, 2, length(v) - 2); end if;
  if v ~ '-$' then v_neg := not v_neg; v := left(v, -1); end if;
  if v ~ '^\+' then v := substr(v, 2); end if;
  if v ~ '^-' then v_neg := not v_neg; v := substr(v, 2); end if;
  if v_dec is null then
    v_dec := case when v ~ ',[0-9]{1,2}$' then ',' else '.' end;
  end if;
  if v_dec = ',' then v := replace(replace(v, '.', ''), ',', '.'); else v := replace(v, ',', ''); end if;
  if v !~ '^[0-9]*\.?[0-9]+$' and v !~ '^[0-9]+\.$' then return null; end if;
  return case when v_neg then -(v::numeric) else v::numeric end;
end $$;
comment on function accounting.bank_amount(text, text) is 'Parses an amount written the way bank files write them (decimal comma or point, thousands separators, trailing minus, parentheses). NULL when it is not a number.';

create function accounting.bank_date(p text, p_format text default null) returns date language plpgsql immutable as $$
-- ISO dates (2026-12-01, 20261201, with or without a time), day-first dates (01/12/2026, 01.12.2026, 01-12-26);
-- p_format is a PostgreSQL to_date() template for anything else, e.g. 'MM/DD/YYYY'.
declare v text := btrim(coalesce(p, '')); m text[];
begin
  if v = '' then return null; end if;
  if p_format is not null then return to_date(v, p_format); end if;
  m := regexp_match(v, '^([0-9]{4})-?([0-9]{2})-?([0-9]{2})(?:[T ].*)?$');
  if m is not null then return make_date(m[1]::int, m[2]::int, m[3]::int); end if;
  m := regexp_match(v, '^([0-9]{1,2})[/.-]([0-9]{1,2})[/.-]([0-9]{2}|[0-9]{4})(?:[T ].*)?$');
  if m is not null then
    return make_date(case when length(m[3]) = 2 then 2000 + m[3]::int else m[3]::int end, m[2]::int, m[1]::int);
  end if;
  return null;
exception when others then return null;
end $$;
comment on function accounting.bank_date(text, text) is 'Parses a date written the way bank files write them; NULL when it is not a date.';

create function accounting.bank_account_same(a text, b text) returns boolean language sql immutable parallel safe as $$
  -- the same account: equal once spaces and punctuation are removed, or one is the national number ending the other
  -- (a Belgian 12-digit number and its IBAN BEkk + the same 12 digits)
  select case when x = '' or y = '' then null
              else x = y or (length(x) >= 8 and right(y, length(x)) = x) or (length(y) >= 8 and right(x, length(y)) = y) end
    from (select upper(regexp_replace(coalesce(a, ''), '[^A-Za-z0-9]', '', 'g')) x, upper(regexp_replace(coalesce(b, ''), '[^A-Za-z0-9]', '', 'g')) y) s
$$;

create function accounting.bank_xml_text(p_node xml, p_path text, p_ns text[], p_sep text default ' ') returns text language sql immutable as $$
  -- the text of the nodes an XPath selects, joined, with the XML escapes undone and white space collapsed
  select nullif(btrim(regexp_replace(replace(replace(replace(replace(replace(
           array_to_string(xpath(p_path, p_node, p_ns)::text[], p_sep),
           '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&apos;', ''''), '&amp;', '&'), '\s+', ' ', 'g')), '')
$$;

create function accounting.bank_tx(p_external_id text, p_booking date, p_value date, p_amount numeric, p_currency text,
  p_label text, p_cp_name text, p_cp_account text, p_cp_bic text, p_reference text, p_details jsonb default '{}',
  p_foreign_amount numeric default null, p_foreign_currency text default null) returns jsonb language sql immutable as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'external_id', nullif(btrim(p_external_id), ''), 'booking_date', p_booking, 'value_date', p_value, 'amount', p_amount,
    'currency', nullif(upper(btrim(p_currency)), ''), 'foreign_amount', p_foreign_amount, 'foreign_currency', nullif(upper(btrim(p_foreign_currency)), ''),
    'label', nullif(btrim(regexp_replace(p_label, '\s+', ' ', 'g')), ''), 'counterparty_name', nullif(btrim(regexp_replace(p_cp_name, '\s+', ' ', 'g')), ''),
    'counterparty_account', nullif(upper(regexp_replace(coalesce(p_cp_account, ''), '\s', '', 'g')), ''), 'counterparty_bic', nullif(btrim(p_cp_bic), ''),
    'structured_reference', nullif(btrim(p_reference), ''), 'details', nullif(jsonb_strip_nulls(coalesce(p_details, '{}')), '{}'::jsonb)))
$$;
comment on function accounting.bank_tx(text, date, date, numeric, text, text, text, text, text, text, jsonb, numeric, text) is 'One transaction in the neutral shape every bank file parser produces.';

-- ---------------------------------------------------------------------
-- Format detection
-- ---------------------------------------------------------------------
create function accounting.bank_file_detect(p_content text, p_filename text default null) returns text language plpgsql as $$
declare v text := ltrim(coalesce(p_content, ''), E' \t\r\n\ufeff'); v_first text; v_ext text := lower(substring(coalesce(p_filename, '') from '\.([A-Za-z0-9]+)$'));
begin
  v_first := split_part(replace(v, E'\r', ''), E'\n', 1);
  if v ~ '^(\[|\{\s*("|\}))' then return 'json'; end if;
  if v ~ '^<' and v ~ 'urn:iso:std:iso:20022:tech:xsd:camt\.' then return 'camt053'; end if;
  if v ~* '^(OFXHEADER|<\?xml[^>]*\?>\s*<\?OFX|<OFX>)' or v ~* '<OFX>' then return 'ofx'; end if;
  if v_first ~ '^0000[0-9]' and length(rtrim(v_first)) between 120 and 128 then return 'coda'; end if;
  if v ~ '(^|\n|\{4:\s*)\s*:20:' and v ~ '\n:6[01][FM]?:' then return 'mt940'; end if;
  if v_ext = 'csv' or array_to_string((string_to_array(replace(left(v, 4000), E'\r', ''), E'\n'))[1:5], E'\n') ~ '[;,\t|]' then return 'csv'; end if;
  perform core.fail('bank_format_unknown', 'the format of the file is not recognised',
    'Supported formats: camt053, coda, mt940, ofx, csv, json. Pass the format explicitly if the detection is wrong.', 'format');
end $$;
comment on function accounting.bank_file_detect(text, text) is 'Recognises the format of a bank file from its content (and its file name for CSV).';

-- ---------------------------------------------------------------------
-- ISO 20022 camt.053 (BankToCustomerStatementV02 .. V08)
-- Message definitions: ISO 20022 "Bank-to-Customer Cash Management" (camt.053.001.xx), and the
-- EPC/national usage guides (Febelfin camt.053 guide, SEPA "Recommendation on Customer Reporting").
-- Document/BkToCstmrStmt/Stmt: Id, Acct/Id/IBAN, Acct/Ccy, Bal (Tp/CdOrPrtry/Cd OPBD|PRCD opening, CLBD closing;
-- Amt @Ccy, CdtDbtInd CRDT|DBIT, Dt/Dt), Ntry (Amt, CdtDbtInd, Sts BOOK, BookgDt, ValDt, AcctSvcrRef, BkTxCd,
-- NtryDtls/TxDtls: Refs, AmtDtls/InstdAmt, RltdPties Dbtr|Cdtr + DbtrAcct|CdtrAcct, RltdAgts, RmtInf Ustrd | Strd/CdtrRefInf/Ref).
-- ---------------------------------------------------------------------
create function accounting.bank_parse_camt053(p_content text) returns jsonb language plpgsql as $$
declare
  v_nsuri text; ns text[]; v_doc xml; st xml; b xml; e xml; tx xml; v_txs xml[]; n int; i int; v_split boolean;
  v_stmts jsonb := '[]'; v_lines jsonb; v_skipped int := 0; v_warn jsonb := '[]';
  v_iban text; v_other text; v_ccy text; v_open numeric; v_close numeric; v_close_date date; v_to date; v_ref text; v_msgid text;
  v_code text; v_amt numeric; v_bdate date; v_sts text; v_ind text; v_sign int; v_book date; v_val date; v_eref text; v_btc text; v_addtl text;
  v_tamt numeric; v_in boolean; v_side text; v_cpname text; v_cpacct text; v_bic text; v_ustrd text; v_strd text;
  v_instd numeric; v_instd_ccy text; v_ext text; v_e2e text; v_txid text; v_mndt text; v_entry_ccy text; v_rvsl boolean;
begin
  v_nsuri := substring(p_content from 'xmlns(?::[A-Za-z0-9_.-]+)?\s*=\s*"(urn:iso:std:iso:20022:tech:xsd:camt\.05[0-9]\.001\.[0-9]+)"');
  if v_nsuri is null then
    perform core.fail('bank_file_invalid', 'not an ISO 20022 camt document (no camt namespace)', 'Export the statement from your bank as camt.053 XML.', 'content');
  end if;
  if v_nsuri !~ 'camt\.053\.' then
    perform core.fail('bank_format_unsupported', format('%s is not an end-of-day statement', substring(v_nsuri from 'camt\.05[0-9]\.001\.[0-9]+')),
      'Import camt.053 (BkToCstmrStmt) files; camt.052 and camt.054 are intraday reports and notifications.', 'content');
  end if;
  begin
    v_doc := xmlparse(document ltrim(p_content, E'\ufeff \t\r\n'));
  exception when others then
    perform core.fail('bank_file_invalid', 'the camt.053 file is not well-formed XML: ' || sqlerrm, 'Upload the file exactly as the bank delivered it.', 'content');
  end;
  ns := array[array['c', v_nsuri]];
  v_msgid := accounting.bank_xml_text(v_doc, '/c:Document/c:BkToCstmrStmt/c:GrpHdr/c:MsgId/text()', ns);
  foreach st in array xpath('/c:Document/c:BkToCstmrStmt/c:Stmt', v_doc, ns) loop
    v_iban := accounting.bank_xml_text(st, '/*/c:Acct/c:Id/c:IBAN/text()', ns);
    v_other := accounting.bank_xml_text(st, '/*/c:Acct/c:Id/c:Othr/c:Id/text()', ns);
    v_ccy := accounting.bank_xml_text(st, '/*/c:Acct/c:Ccy/text()', ns);
    v_ref := coalesce(accounting.bank_xml_text(st, '/*/c:Id/text()', ns), accounting.bank_xml_text(st, '/*/c:ElctrncSeqNb/text()', ns), v_msgid);
    v_to := left(accounting.bank_xml_text(st, '/*/c:FrToDt/c:ToDtTm/text()', ns), 10)::date;
    v_open := null; v_close := null; v_close_date := null;
    foreach b in array xpath('/*/c:Bal', st, ns) loop
      v_code := coalesce(accounting.bank_xml_text(b, '/*/c:Tp/c:CdOrPrtry/c:Cd/text()', ns), accounting.bank_xml_text(b, '/*/c:Tp/c:CdOrPrtry/c:Prtry/text()', ns));
      v_amt := accounting.bank_xml_text(b, '/*/c:Amt/text()', ns)::numeric
             * case accounting.bank_xml_text(b, '/*/c:CdtDbtInd/text()', ns) when 'DBIT' then -1 else 1 end;
      v_bdate := coalesce(accounting.bank_xml_text(b, '/*/c:Dt/c:Dt/text()', ns), left(accounting.bank_xml_text(b, '/*/c:Dt/c:DtTm/text()', ns), 10))::date;
      v_ccy := coalesce(v_ccy, accounting.bank_xml_text(b, '/*/c:Amt/@Ccy', ns));
      if v_code = 'OPBD' or (v_code = 'PRCD' and v_open is null) then v_open := v_amt; end if;
      if v_code = 'CLBD' then v_close := v_amt; v_close_date := v_bdate; end if;
    end loop;
    v_lines := '[]';
    foreach e in array xpath('/*/c:Ntry', st, ns) loop
      v_sts := coalesce(accounting.bank_xml_text(e, '/*/c:Sts/c:Cd/text()', ns), accounting.bank_xml_text(e, '/*/c:Sts/text()', ns), 'BOOK');
      if v_sts <> 'BOOK' then v_skipped := v_skipped + 1; continue; end if;
      v_ind := accounting.bank_xml_text(e, '/*/c:CdtDbtInd/text()', ns);
      v_amt := accounting.bank_xml_text(e, '/*/c:Amt/text()', ns)::numeric;
      v_entry_ccy := accounting.bank_xml_text(e, '/*/c:Amt/@Ccy', ns);
      v_rvsl := coalesce(accounting.bank_xml_text(e, '/*/c:RvslInd/text()', ns), 'false') = 'true';
      v_book := coalesce(accounting.bank_xml_text(e, '/*/c:BookgDt/c:Dt/text()', ns), left(accounting.bank_xml_text(e, '/*/c:BookgDt/c:DtTm/text()', ns), 10))::date;
      v_val := coalesce(accounting.bank_xml_text(e, '/*/c:ValDt/c:Dt/text()', ns), left(accounting.bank_xml_text(e, '/*/c:ValDt/c:DtTm/text()', ns), 10))::date;
      v_eref := coalesce(accounting.bank_xml_text(e, '/*/c:AcctSvcrRef/text()', ns), v_ref || '/' || accounting.bank_xml_text(e, '/*/c:NtryRef/text()', ns));
      v_btc := coalesce(accounting.bank_xml_text(e, '/*/c:BkTxCd/c:Domn/c:Cd/text()', ns) || '/' || accounting.bank_xml_text(e, '/*/c:BkTxCd/c:Domn/c:Fmly/c:Cd/text()', ns)
                        || '/' || accounting.bank_xml_text(e, '/*/c:BkTxCd/c:Domn/c:Fmly/c:SubFmlyCd/text()', ns),
                        accounting.bank_xml_text(e, '/*/c:BkTxCd/c:Prtry/c:Cd/text()', ns));
      v_addtl := accounting.bank_xml_text(e, '/*/c:AddtlNtryInf/text()', ns);
      v_txs := xpath('/*/c:NtryDtls/c:TxDtls', e, ns);
      n := coalesce(array_length(v_txs, 1), 0);
      -- a batch booking with an amount per transaction is split into one line per transaction
      v_split := n > 1;
      for i in 1 .. n loop
        if accounting.bank_xml_text(v_txs[i], '/*/c:Amt/text() | /*/c:AmtDtls/c:TxAmt/c:Amt/text()', ns) is null then v_split := false; end if;
      end loop;
      for i in 1 .. case when v_split then n else 1 end loop
        tx := case when n = 1 or v_split then v_txs[i] end;
        v_tamt := v_amt; v_sign := case v_ind when 'DBIT' then -1 else 1 end;
        v_cpname := null; v_cpacct := null; v_bic := null; v_ustrd := null; v_strd := null; v_instd := null; v_instd_ccy := null;
        v_ext := null; v_e2e := null; v_txid := null; v_mndt := null;
        if tx is not null then
          if v_split then
            v_tamt := accounting.bank_xml_text(tx, '/*/c:Amt/text() | /*/c:AmtDtls/c:TxAmt/c:Amt/text()', ns)::numeric;
            v_sign := case coalesce(accounting.bank_xml_text(tx, '/*/c:CdtDbtInd/text()', ns), v_ind) when 'DBIT' then -1 else 1 end;
          end if;
          v_in := v_sign > 0;
          -- the counterparty is the debtor of money coming in and the creditor of money going out
          -- (for a reversal the roles in the message are those of the original transaction)
          v_side := case when v_in <> v_rvsl then 'Dbtr' else 'Cdtr' end;
          v_cpname := accounting.bank_xml_text(tx, format('/*/c:RltdPties/c:%1$s/c:Nm/text() | /*/c:RltdPties/c:%1$s/c:Pty/c:Nm/text()', v_side), ns);
          v_cpacct := accounting.bank_xml_text(tx, format('/*/c:RltdPties/c:%1$sAcct/c:Id/c:IBAN/text() | /*/c:RltdPties/c:%1$sAcct/c:Id/c:Othr/c:Id/text()', v_side), ns);
          v_bic := accounting.bank_xml_text(tx, format('/*/c:RltdAgts/c:%1$sAgt/c:FinInstnId/c:BIC/text() | /*/c:RltdAgts/c:%1$sAgt/c:FinInstnId/c:BICFI/text()', v_side), ns);
          v_ustrd := accounting.bank_xml_text(tx, '/*/c:RmtInf/c:Ustrd/text()', ns);
          v_strd := accounting.bank_xml_text(tx, '/*/c:RmtInf/c:Strd/c:CdtrRefInf/c:Ref/text()', ns);
          v_ext := accounting.bank_xml_text(tx, '/*/c:Refs/c:AcctSvcrRef/text()', ns);
          v_e2e := nullif(accounting.bank_xml_text(tx, '/*/c:Refs/c:EndToEndId/text()', ns), 'NOTPROVIDED');
          v_txid := accounting.bank_xml_text(tx, '/*/c:Refs/c:TxId/text()', ns);
          v_mndt := accounting.bank_xml_text(tx, '/*/c:Refs/c:MndtId/text()', ns);
          v_instd := accounting.bank_xml_text(tx, '/*/c:AmtDtls/c:InstdAmt/c:Amt/text()', ns)::numeric;
          v_instd_ccy := accounting.bank_xml_text(tx, '/*/c:AmtDtls/c:InstdAmt/c:Amt/@Ccy', ns);
          v_addtl := coalesce(accounting.bank_xml_text(tx, '/*/c:AddtlTxInf/text()', ns), v_addtl);
        end if;
        if v_instd_ccy is not null and v_instd_ccy = coalesce(v_entry_ccy, v_ccy) then v_instd := null; v_instd_ccy := null; end if;
        v_lines := v_lines || accounting.bank_tx(
          coalesce(v_ext, case when v_split then v_eref || '/' || i else v_eref end, v_txid),
          coalesce(v_book, v_val), v_val, v_sign * v_tamt, coalesce(v_entry_ccy, v_ccy),
          coalesce(v_ustrd, v_addtl, accounting.bank_reference_display(coalesce(accounting.bank_reference_extract(v_strd), v_strd)), v_cpname),
          v_cpname, v_cpacct, v_bic, v_strd,
          jsonb_build_object('bank_reference', v_eref, 'end_to_end_id', v_e2e, 'transaction_id', v_txid, 'mandate_id', v_mndt,
                             'transaction_code', v_btc, 'additional_info', v_addtl, 'reversal', nullif(v_rvsl, false)),
          case when v_instd is not null then v_sign * v_instd end, v_instd_ccy);
      end loop;
    end loop;
    v_stmts := v_stmts || jsonb_build_object(
      'account', jsonb_strip_nulls(jsonb_build_object('iban', v_iban, 'number', v_other, 'currency', v_ccy)),
      'reference', v_ref, 'date', coalesce(v_close_date, v_to), 'opening_balance', v_open, 'closing_balance', v_close, 'transactions', v_lines);
  end loop;
  if jsonb_array_length(v_stmts) = 0 then
    perform core.fail('bank_file_invalid', 'the camt.053 file holds no statement (Stmt)', 'Check that the file is a complete camt.053 export.', 'content');
  end if;
  return jsonb_build_object('statements', v_stmts, 'skipped', v_skipped, 'warnings',
    case when v_skipped > 0 then jsonb_build_array(format('%s entries that are not booked (pending or information only) were skipped', v_skipped)) else '[]' end);
end $$;
comment on function accounting.bank_parse_camt053(text) is 'Reads an ISO 20022 camt.053 statement file (versions 001.02 to 001.08) into the neutral statement shape.';

-- ---------------------------------------------------------------------
-- CODA: Febelfin "Coded statement of account (CODA)", standard version 2.6.
-- Fixed-width records of 128 characters (positions below are 1-based, as in the standard):
--   0 header     6-11 creation date DDMMYY, 128 version code (2)
--   1 old balance  2 account structure (0 Belgian number, 1 foreign number, 2 Belgian IBAN, 3 foreign IBAN),
--                3-5 paper statement number, 6-42 account and currency, 43 sign (0 credit, 1 debit),
--                44-58 balance (12 + 3 decimals), 59-64 date DDMMYY, 65-90 holder name, 126-128 CODA sequence number
--   21 movement  3-6 sequence, 7-10 detail number, 11-31 bank reference, 32 sign, 33-47 amount, 48-53 value date,
--                54-61 transaction code, 62 communication type (1 = structured), 63-115 communication
--                (structured: 63-65 type, 101/102 = OGM, 66-77 its 12 digits), 116-121 entry date, 125 globalisation code
--   22           11-63 communication (continued), 64-98 client reference, 99-109 counterparty BIC
--   23           11-44 counterparty account, 45-47 its currency, 48-82 counterparty name, 83-125 communication (continued)
--   3x, 4        information and free communication records (not transactions)
--   8 new balance  42 sign, 43-57 balance, 58-63 date
--   9 trailer    23-37 total debits, 38-52 total credits
-- ---------------------------------------------------------------------
create function accounting.bank_parse_coda(p_content text) returns jsonb language plpgsql as $$
declare
  l text; v_stmts jsonb := '[]'; v_lines jsonb := '[]'; v_tx jsonb; v_skipped int := 0; v_warn jsonb := '[]';
  v_struct text; v_acct text; v_ccy text; v_open numeric; v_close numeric; v_date date; v_paper text; v_holder text; v_in_stmt boolean := false;
  v_seq text; v_last_seq text; v_skip_cur boolean := false; v_comm text; v_ogm text; v_amt numeric; v_debit numeric := 0; v_credit numeric := 0;
  v_version text; v_cur jsonb;
begin
  foreach l in array regexp_split_to_array(replace(ltrim(p_content, E'\ufeff'), E'\r', ''), E'\n') loop
    continue when btrim(l) = '';
    l := rpad(l, 128);
    case
    when left(l, 1) = '0' then
      v_version := substr(l, 128, 1);
      if v_version <> '2' then v_warn := v_warn || to_jsonb(format('CODA version %s file read with the version 2 layout', v_version)); end if;
    when left(l, 1) = '1' then
      v_struct := substr(l, 2, 1);
      v_acct := btrim(case v_struct when '0' then substr(l, 6, 12) when '2' then substr(l, 6, 16) else substr(l, 6, 34) end);
      v_ccy := btrim(case v_struct when '0' then substr(l, 19, 3) else substr(l, 40, 3) end);
      v_open := substr(l, 44, 15)::numeric / 1000 * case substr(l, 43, 1) when '1' then -1 else 1 end;
      v_paper := substr(l, 3, 3); v_holder := btrim(substr(l, 65, 26));
      v_lines := '[]'; v_cur := null; v_last_seq := null; v_in_stmt := true;
    when left(l, 2) = '21' then
      if v_cur is not null then v_lines := v_lines || v_cur; v_cur := null; end if;
      v_seq := substr(l, 3, 4);
      -- the details of a globalised movement repeat its sequence number: the movement itself is the bank transaction
      v_skip_cur := substr(l, 7, 4) <> '0000' or v_seq = v_last_seq;
      if v_skip_cur then v_skipped := v_skipped + 1; continue; end if;
      v_last_seq := v_seq;
      v_amt := substr(l, 33, 15)::numeric / 1000 * case substr(l, 32, 1) when '1' then -1 else 1 end;
      v_ogm := null; v_comm := null;
      if substr(l, 62, 1) = '1' then
        if substr(l, 63, 3) in ('101', '102') then v_ogm := accounting.bank_reference_extract(substr(l, 66, 12)); end if;
        if v_ogm is null then v_comm := btrim(substr(l, 63, 53)); end if;
      else
        v_comm := rtrim(substr(l, 63, 53));
      end if;
      v_cur := jsonb_build_object('external_id', nullif(btrim(substr(l, 11, 21)), ''),
        'booking_date', coalesce(to_date(nullif(substr(l, 116, 6), '000000'), 'DDMMYY'), to_date(nullif(substr(l, 48, 6), '000000'), 'DDMMYY')),
        'value_date', to_date(nullif(substr(l, 48, 6), '000000'), 'DDMMYY'), 'amount', v_amt, 'currency', v_ccy,
        'structured_reference', v_ogm, 'label', v_comm,
        'details', jsonb_build_object('bank_reference', btrim(substr(l, 11, 21)), 'transaction_code', substr(l, 54, 8), 'sequence', v_seq));
      if v_amt < 0 then v_debit := v_debit - v_amt; else v_credit := v_credit + v_amt; end if;
    when left(l, 2) = '22' then
      continue when v_skip_cur or v_cur is null;
      v_cur := jsonb_set(v_cur, '{label}', to_jsonb(coalesce(v_cur ->> 'label', '') || rtrim(substr(l, 11, 53))));
      v_cur := v_cur || jsonb_strip_nulls(jsonb_build_object('counterparty_bic', nullif(btrim(substr(l, 99, 11)), '')));
      if btrim(substr(l, 64, 35)) <> '' then v_cur := jsonb_set(v_cur, '{details,client_reference}', to_jsonb(btrim(substr(l, 64, 35)))); end if;
    when left(l, 2) = '23' then
      continue when v_skip_cur or v_cur is null;
      v_cur := v_cur || jsonb_strip_nulls(jsonb_build_object('counterparty_account', nullif(btrim(substr(l, 11, 34)), ''), 'counterparty_name', nullif(btrim(substr(l, 48, 35)), '')));
      v_cur := jsonb_set(v_cur, '{label}', to_jsonb(coalesce(v_cur ->> 'label', '') || rtrim(substr(l, 83, 43))));
    when left(l, 1) = '8' then
      if v_cur is not null then v_lines := v_lines || v_cur; v_cur := null; end if;
      v_close := substr(l, 43, 15)::numeric / 1000 * case substr(l, 42, 1) when '1' then -1 else 1 end;
      v_date := to_date(nullif(substr(l, 58, 6), '000000'), 'DDMMYY');
      -- labels: the communication, else the structured reference as printed, else the counterparty
      select coalesce(jsonb_agg(accounting.bank_tx(t ->> 'external_id', (t ->> 'booking_date')::date, (t ->> 'value_date')::date, (t ->> 'amount')::numeric,
                 t ->> 'currency', coalesce(nullif(btrim(t ->> 'label'), ''),
                   accounting.bank_reference_display(t ->> 'structured_reference'),
                   t ->> 'counterparty_name'),
                 t ->> 'counterparty_name', t ->> 'counterparty_account', t ->> 'counterparty_bic', t ->> 'structured_reference', t -> 'details') order by o), '[]')
        into v_lines from jsonb_array_elements(v_lines) with ordinality x(t, o);
      v_stmts := v_stmts || jsonb_build_object('account', jsonb_strip_nulls(jsonb_build_object(
          case when v_struct in ('2', '3') then 'iban' else 'number' end, v_acct, 'currency', v_ccy)),
        'reference', to_char(coalesce(v_date, current_date), 'YYYY') || '/' || v_paper, 'date', v_date,
        'opening_balance', v_open, 'closing_balance', v_close, 'holder', v_holder, 'transactions', v_lines);
      v_lines := '[]'; v_in_stmt := false;
    when left(l, 1) = '9' then
      if (substr(l, 23, 15)::numeric / 1000, substr(l, 38, 15)::numeric / 1000) is distinct from (v_debit, v_credit) then
        v_warn := v_warn || to_jsonb(format('the CODA trailer totals (debit %s, credit %s) differ from the movements read (debit %s, credit %s)',
                                            substr(l, 23, 15)::numeric / 1000, substr(l, 38, 15)::numeric / 1000, v_debit, v_credit));
      end if;
      v_debit := 0; v_credit := 0;
    else null;   -- records 3 (information) and 4 (free communication)
    end case;
  end loop;
  if v_in_stmt then
    perform core.fail('bank_file_invalid', 'the CODA file ends without a new balance record (8)', 'Upload the complete file.', 'content');
  end if;
  if jsonb_array_length(v_stmts) = 0 then
    perform core.fail('bank_file_invalid', 'the CODA file holds no statement (record 1)', 'Upload the file exactly as the bank delivered it.', 'content');
  end if;
  return jsonb_build_object('statements', v_stmts, 'skipped', v_skipped, 'warnings',
    v_warn || case when v_skipped > 0 then jsonb_build_array(format('%s detail records of globalised movements were not imported as separate lines', v_skipped)) else '[]' end);
exception when invalid_text_representation or datetime_field_overflow or invalid_datetime_format then
  perform core.fail('bank_file_invalid', 'the CODA file has a malformed record: ' || sqlerrm, 'Each record is 128 characters with numbers and dates at fixed positions (Febelfin CODA 2.6).', 'content');
end $$;
comment on function accounting.bank_parse_coda(text) is 'Reads a Belgian CODA file (Febelfin standard 2.6) into the neutral statement shape.';

-- ---------------------------------------------------------------------
-- SWIFT MT940 "Customer Statement Message" (SWIFT Standards Category 9, MT940): tags
--   :20: transaction reference, :25: account, :28C: statement/sequence number, :60F:/:60M: opening balance
--   (D/C mark, YYMMDD, currency, amount with a decimal comma), :61: statement line (value date YYMMDD, entry date MMDD,
--   D/C/RC/RD mark, funds code, amount, type code N/F/S + 3, reference for the account owner, //bank reference,
--   supplementary details on the next line), :86: information to the account owner, :62F:/:62M: closing balance.
-- :86: is free text; the common structured layouts are read: "/TAG/value" (EREF, NAME, IBAN, REMI, CNTP ...),
-- and the German "?nn" sub-fields (DFÜ-Abkommen Anlage 3: ?20-?29 purpose, ?30 BIC, ?31 IBAN, ?32-?33 name).
-- ---------------------------------------------------------------------
create function accounting.bank_mt940_info(p text) returns jsonb language plpgsql immutable as $$
declare v text := replace(coalesce(p, ''), E'\n', ''); m text[]; v_purpose text := ''; v_name text := ''; v_iban text; v_bic text; v_label text; v_eref text; v_remi text;
        c_tags constant text := '(?:/(?:NAME|REMI|EREF|IBAN|BIC|CSID|MARF|ORDP|BENM|ULTB|ULTD|PURP|TRTP|ADDR|CNTP|SVCL|IREF|PREF|RTRN|KREF)/|$)';
begin
  if v ~ '\?[23][0-9]' then
    for m in select regexp_matches(v, '\?([0-9]{2})([^?]*)', 'g') loop
      if m[1] between '20' and '29' or m[1] between '60' and '63' then v_purpose := v_purpose || m[2];
      elsif m[1] = '30' then v_bic := m[2];
      elsif m[1] = '31' then v_iban := m[2];
      elsif m[1] in ('32', '33') then v_name := v_name || m[2];
      end if;
    end loop;
    v_eref := substring(v_purpose from 'EREF\+(.*?)(?:[A-Z]{4}\+|$)');
    v_label := coalesce(substring(v_purpose from 'SVWZ\+(.*)$'), v_purpose);
  elsif v ~ '/(NAME|REMI|EREF|IBAN|CNTP|BENM|ORDP)/' then
    v_name := substring(v from '/NAME/(.*?)' || c_tags);
    v_iban := substring(v from '/IBAN/(.*?)' || c_tags);
    v_bic := substring(v from '/BIC/(.*?)' || c_tags);
    v_eref := substring(v from '/EREF/(.*?)' || c_tags);
    v_remi := substring(v from '/REMI/(.*?)' || c_tags);
    m := regexp_match(v, '/CNTP/([^/]*)/([^/]*)/([^/]*)/');
    if m is not null then v_iban := coalesce(nullif(v_iban, ''), m[1]); v_bic := coalesce(nullif(v_bic, ''), m[2]); v_name := coalesce(nullif(v_name, ''), m[3]); end if;
    v_remi := btrim(regexp_replace(regexp_replace(coalesce(v_remi, ''), '^(USTD|STRD)?/+', ''), '/+$', ''));
    v_label := coalesce(nullif(v_remi, ''), nullif(v_name, ''), v);
  else
    v_label := btrim(regexp_replace(replace(coalesce(p, ''), E'\n', ' '), '\s+', ' ', 'g'));
    for m in select regexp_matches(upper(v_label), '\m([A-Z]{2}[0-9]{2}[A-Z0-9]{11,30})\M', 'g') loop
      if accounting.iban_check(m[1]) then v_iban := m[1]; exit; end if;
    end loop;
  end if;
  return jsonb_strip_nulls(jsonb_build_object('label', nullif(btrim(v_label), ''), 'counterparty_name', nullif(btrim(v_name), ''),
    'counterparty_account', nullif(btrim(v_iban), ''), 'counterparty_bic', nullif(btrim(v_bic), ''), 'end_to_end_id', nullif(nullif(btrim(v_eref), ''), 'NOTPROVIDED'),
    'structured_reference', accounting.bank_reference_extract(coalesce(nullif(v_remi, ''), nullif(v_purpose, ''), v))));
end $$;

create function accounting.bank_parse_mt940(p_content text) returns jsonb language plpgsql as $$
declare
  v text; l text; v_names text[] := '{}'; v_vals text[] := '{}'; i int; t text; val text; m text[];
  v_stmts jsonb := '[]'; v_lines jsonb := '[]'; v_tx jsonb; v_info jsonb; v_started boolean := false;
  v_ref20 text; v_ref28 text; v_acct text; v_ccy text; v_open numeric; v_close numeric; v_date date;
  v_vdate date; v_edate date; v_sign int; v_rest text; v_own text; v_bankref text; v_supp text;
begin
  v := replace(replace(ltrim(p_content, E'\ufeff'), E'\r\n', E'\n'), E'\r', E'\n');
  v := regexp_replace(v, '\{5:(\{[^{}]*\})*\}', '', 'g');
  v := regexp_replace(v, '\{[1-3]:([^{}]|\{[^{}]*\})*\}', '', 'g');
  v := replace(v, '{4:', E'\n');
  foreach l in array string_to_array(v, E'\n') loop
    if l ~ '^:[0-9]{2}[A-Z]?:' then
      v_names := v_names || substring(l from '^:([0-9]{2}[A-Z]?):');
      v_vals := v_vals || substring(l from '^:[0-9]{2}[A-Z]?:(.*)$');
    elsif cardinality(v_names) > 0 and btrim(l) <> '' and l !~ '^-\}?\s*$' then
      v_vals[cardinality(v_vals)] := v_vals[cardinality(v_vals)] || E'\n' || l;
    end if;
  end loop;
  for i in 1 .. cardinality(v_names) + 1 loop
    t := case when i <= cardinality(v_names) then v_names[i] else '20' end;   -- a virtual :20: closes the last statement
    val := btrim(coalesce(v_vals[i], ''), E' \n');
    if t in ('61', '62F', '62M', '20') and v_tx is not null then v_lines := v_lines || v_tx; v_tx := null; end if;
    if t = '20' then
      if v_started then
        v_stmts := v_stmts || jsonb_build_object('account', jsonb_strip_nulls(jsonb_build_object(
            case when accounting.iban_check(v_acct) then 'iban' else 'number' end, v_acct, 'currency', v_ccy)),
          'reference', coalesce(v_ref28, v_ref20), 'date', v_date, 'opening_balance', v_open, 'closing_balance', v_close, 'transactions', v_lines);
      end if;
      exit when i > cardinality(v_names);
      v_started := true; v_ref20 := val; v_ref28 := null; v_acct := null; v_ccy := null; v_open := null; v_close := null; v_date := null; v_lines := '[]';
    elsif t = '25' then
      v_acct := upper(regexp_replace(val, '\s', '', 'g'));
      if v_acct ~ '/' then v_acct := split_part(v_acct, '/', 2); end if;                       -- BIC/account
      if v_acct ~ '[A-Z]{3}$' and accounting.iban_check(left(v_acct, -3)) then v_acct := left(v_acct, -3); end if;   -- IBAN + currency
    elsif t like '28%' then
      v_ref28 := val;
    elsif t in ('60F', '60M', '62F', '62M') then
      m := regexp_match(val, '^([CD])([0-9]{6})([A-Z]{3})([0-9]+,?[0-9]*)');
      if m is null then perform core.fail('bank_file_invalid', format('MT940 balance :%s: is malformed: %s', t, val), 'A balance reads D/C mark, YYMMDD, currency, amount.', 'content'); end if;
      v_ccy := m[3];
      if t like '60%' then v_open := replace(m[4], ',', '.')::numeric * case m[1] when 'D' then -1 else 1 end;
      else v_close := replace(m[4], ',', '.')::numeric * case m[1] when 'D' then -1 else 1 end; v_date := to_date(m[2], 'YYMMDD'); end if;
    elsif t = '61' then
      m := regexp_match(split_part(val, E'\n', 1), '^([0-9]{6})([0-9]{4})?(RC|RD|C|D)([A-Z])?([0-9]+,[0-9]*)([NFS][A-Z0-9]{3})(.*)$');
      if m is null then perform core.fail('bank_file_invalid', format('MT940 statement line :61: is malformed: %s', split_part(val, E'\n', 1)), 'Check that the file is an MT940 export.', 'content'); end if;
      v_vdate := to_date(m[1], 'YYMMDD');
      v_edate := case when m[2] is null then v_vdate
                      else make_date(extract(year from v_vdate)::int + case when left(m[2], 2) = '01' and extract(month from v_vdate) = 12 then 1
                                                                          when left(m[2], 2) = '12' and extract(month from v_vdate) = 1 then -1 else 0 end,
                                     left(m[2], 2)::int, right(m[2], 2)::int) end;
      v_sign := case when m[3] in ('C', 'RD') then 1 else -1 end;
      v_rest := m[7]; v_own := nullif(nullif(btrim(split_part(v_rest, '//', 1)), ''), 'NONREF');
      v_bankref := nullif(btrim(substr(v_rest, nullif(position('//' in v_rest), 0) + 2)), '');
      v_supp := nullif(btrim(split_part(val, E'\n', 2)), '');
      v_tx := jsonb_build_object('booking_date', v_edate, 'value_date', v_vdate, 'amount', v_sign * replace(m[5], ',', '.')::numeric,
        'external_id', coalesce(v_bankref, v_own), 'details', jsonb_strip_nulls(jsonb_build_object('transaction_code', m[6], 'owner_reference', v_own,
        'bank_reference', v_bankref, 'supplementary', v_supp, 'reversal', case when m[3] like 'R%' then true end)), 'label', v_supp);
    elsif t = '86' then
      if v_tx is not null then
        v_info := accounting.bank_mt940_info(val);
        v_tx := v_tx || (v_info - 'end_to_end_id') || jsonb_build_object('label', coalesce(v_info ->> 'label', v_tx ->> 'label'));
        if v_info ? 'end_to_end_id' then v_tx := jsonb_set(v_tx, '{details,end_to_end_id}', v_info -> 'end_to_end_id'); end if;
      end if;
    end if;
  end loop;
  if jsonb_array_length(v_stmts) = 0 then
    perform core.fail('bank_file_invalid', 'the MT940 file holds no statement (:20: ... :62F:)', 'Upload the file exactly as the bank delivered it.', 'content');
  end if;
  select jsonb_agg(jsonb_set(s, '{transactions}', (
           select coalesce(jsonb_agg(accounting.bank_tx(x ->> 'external_id', (x ->> 'booking_date')::date, (x ->> 'value_date')::date, (x ->> 'amount')::numeric,
                    s #>> '{account,currency}', coalesce(x ->> 'label', x ->> 'counterparty_name', x #>> '{details,transaction_code}'), x ->> 'counterparty_name',
                    x ->> 'counterparty_account', x ->> 'counterparty_bic', x ->> 'structured_reference', x -> 'details') order by o), '[]')
             from jsonb_array_elements(s -> 'transactions') with ordinality y(x, o))) order by so)
    into v_stmts from jsonb_array_elements(v_stmts) with ordinality z(s, so);
  return jsonb_build_object('statements', v_stmts, 'skipped', 0, 'warnings', '[]'::jsonb);
exception when invalid_text_representation or datetime_field_overflow or invalid_datetime_format then
  perform core.fail('bank_file_invalid', 'the MT940 file has a malformed date or amount: ' || sqlerrm, 'Check that the file is an MT940 export.', 'content');
end $$;
comment on function accounting.bank_parse_mt940(text) is 'Reads a SWIFT MT940 statement file into the neutral statement shape.';

-- ---------------------------------------------------------------------
-- OFX: Open Financial Exchange 2.2 specification, section 11 "Banking" — STMTRS / CCSTMTRS with BANKACCTFROM
-- (BANKID, ACCTID), CURDEF, BANKTRANLIST (DTSTART, DTEND, STMTTRN*), LEDGERBAL (BALAMT, DTASOF); STMTTRN (11.4.4.1):
-- TRNTYPE, DTPOSTED, DTUSER, TRNAMT, FITID, CHECKNUM, REFNUM, NAME | PAYEE, BANKACCTTO, MEMO, CURRENCY | ORIGCURRENCY
-- (CURRATE = units of CURDEF per unit of CURSYM). OFX 1.x SGML leaves closing tags of elements out: values are read
-- up to the next tag or line end, which works for both.
-- ---------------------------------------------------------------------
create function accounting.bank_ofx_value(p_block text, p_tag text) returns text language sql immutable as $$
  select nullif(btrim(replace(replace(replace(replace(substring(p_block from '(?i)<' || p_tag || '>\s*([^<\r\n]*)'),
         '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&amp;', '&')), '')
$$;

create function accounting.bank_parse_ofx(p_content text) returns jsonb language plpgsql as $$
declare
  v_stmts jsonb := '[]'; v_lines jsonb; blk text; tx text; m text[]; v_from text; v_ledger text; v_acct text; v_ccy text; v_close numeric; v_sum numeric;
  v_amt numeric; v_rate numeric; v_famt numeric; v_fccy text; v_date date; v_end date; v_name text; v_memo text; v_blocks text[] := '{}';
begin
  for m in select regexp_matches(p_content, '(?i)<(STMTRS|CCSTMTRS)>(.*?)</(?:STMTRS|CCSTMTRS)>', 'g') loop v_blocks := v_blocks || m[2]; end loop;
  if cardinality(v_blocks) = 0 then
    perform core.fail('bank_file_invalid', 'the OFX file holds no bank statement (STMTRS)', 'Download the statement from your bank as OFX (Money/Quicken).', 'content');
  end if;
  foreach blk in array v_blocks loop
    v_from := coalesce(substring(blk from '(?i)<(?:BANK|CC)ACCTFROM>(.*?)</(?:BANK|CC)ACCTFROM>'), blk);
    v_acct := accounting.bank_ofx_value(v_from, 'ACCTID');
    v_ccy := upper(accounting.bank_ofx_value(blk, 'CURDEF'));
    v_ledger := substring(blk from '(?i)<LEDGERBAL>(.*?)</LEDGERBAL>');
    v_close := accounting.bank_amount(accounting.bank_ofx_value(v_ledger, 'BALAMT'));
    v_end := accounting.bank_date(left(accounting.bank_ofx_value(blk, 'DTEND'), 8));
    v_lines := '[]'; v_sum := 0;
    for m in select regexp_matches(blk, '(?i)<STMTTRN>(.*?)</STMTTRN>', 'g') loop
      tx := m[1];
      v_amt := accounting.bank_amount(accounting.bank_ofx_value(tx, 'TRNAMT'));
      v_rate := accounting.bank_amount(accounting.bank_ofx_value(tx, 'CURRATE'));
      v_fccy := upper(accounting.bank_ofx_value(tx, 'CURSYM')); v_famt := null;
      if v_fccy is not null and v_fccy <> v_ccy and v_rate is not null then
        if tx ~* '<ORIGCURRENCY>' then v_famt := round(v_amt / v_rate, 2);          -- amount in CURDEF, originally in CURSYM
        else v_famt := v_amt; v_amt := round(v_amt * v_rate, 2); end if;             -- amount in CURSYM, converted with CURRATE
      else v_fccy := null;
      end if;
      v_date := coalesce(accounting.bank_date(left(accounting.bank_ofx_value(tx, 'DTPOSTED'), 8)), accounting.bank_date(left(accounting.bank_ofx_value(tx, 'DTUSER'), 8)));
      v_name := accounting.bank_ofx_value(tx, 'NAME'); v_memo := accounting.bank_ofx_value(tx, 'MEMO');
      v_sum := v_sum + v_amt;
      v_lines := v_lines || accounting.bank_tx(accounting.bank_ofx_value(tx, 'FITID'), v_date, accounting.bank_date(left(accounting.bank_ofx_value(tx, 'DTUSER'), 8)),
        v_amt, v_ccy, coalesce(v_memo, v_name), v_name, coalesce(accounting.bank_ofx_value(substring(tx from '(?i)<(?:BANK|CC)ACCTTO>(.*?)</(?:BANK|CC)ACCTTO>'), 'ACCTID'), null),
        null, accounting.bank_reference_extract(coalesce(v_memo, '') || ' ' || coalesce(v_name, '')),
        jsonb_build_object('transaction_type', accounting.bank_ofx_value(tx, 'TRNTYPE'), 'check_number', accounting.bank_ofx_value(tx, 'CHECKNUM'),
                           'bank_reference', accounting.bank_ofx_value(tx, 'REFNUM'), 'payee_id', accounting.bank_ofx_value(tx, 'PAYEEID')),
        v_famt, v_fccy);
    end loop;
    v_stmts := v_stmts || jsonb_build_object('account', jsonb_strip_nulls(jsonb_build_object(
        case when accounting.iban_check(v_acct) then 'iban' else 'number' end, v_acct, 'currency', v_ccy)),
      'reference', 'OFX ' || to_char(coalesce(v_end, (select max((x ->> 'booking_date')::date) from jsonb_array_elements(v_lines) x), current_date), 'YYYY-MM-DD'),
      'date', coalesce(v_end, accounting.bank_date(left(accounting.bank_ofx_value(v_ledger, 'DTASOF'), 8))),
      'opening_balance', v_close - v_sum, 'closing_balance', v_close, 'transactions', v_lines);
  end loop;
  return jsonb_build_object('statements', v_stmts, 'skipped', 0, 'warnings', '[]'::jsonb);
end $$;
comment on function accounting.bank_parse_ofx(text) is 'Reads an OFX 1.x (SGML) or 2.x (XML) bank or card statement into the neutral statement shape. The opening balance is the ledger balance minus the transactions.';

-- ---------------------------------------------------------------------
-- CSV (RFC 4180 quoting) with a column mapping
-- ---------------------------------------------------------------------
create function accounting.bank_csv_fields(p_line text, p_delim text) returns text[] language plpgsql immutable as $$
-- splits one CSV record; fields may be quoted with "..." and "" inside quotes is a quote (RFC 4180)
declare d text := regexp_replace(p_delim, '([\^$.|?*+()\[\]{}\\])', '\\\1', 'g'); r text[] := '{}'; m text[];
begin
  for m in select regexp_matches(p_delim || p_line, d || '("(?:[^"]|"")*"|[^"' || d || ']*)', 'g') loop
    r := r || case when left(m[1], 1) = '"' and right(m[1], 1) = '"' and length(m[1]) >= 2 then replace(substr(m[1], 2, length(m[1]) - 2), '""', '"') else btrim(m[1]) end;
  end loop;
  return r;
end $$;

create function accounting.bank_csv_header_key(p text) returns text language sql immutable as
$$ select btrim(regexp_replace(lower(core.unaccent_immutable(coalesce(p, ''))), '[^a-z0-9]+', ' ', 'g')) $$;

create function accounting.bank_csv_synonyms() returns table (field text, names text[]) language sql immutable as $$
  -- header names of common bank exports (English, French, Dutch, German, Spanish, Italian), compared without case,
  -- accents or punctuation; the first column matching a field wins
  select * from (values
    ('date', array['date', 'booking date', 'transaction date', 'posting date', 'date operation', 'date comptable', 'date d execution', 'date de l operation',
                   'boekingsdatum', 'datum', 'uitvoeringsdatum', 'buchungstag', 'buchungsdatum', 'fecha', 'fecha operacion', 'data', 'data operazione', 'completed date']),
    ('value_date', array['value date', 'date valeur', 'date de valeur', 'valutadatum', 'wertstellung', 'valuta datum', 'fecha valor']),
    ('amount', array['amount', 'montant', 'bedrag', 'betrag', 'importe', 'importo', 'transaction amount', 'amount eur', 'montant eur', 'bedrag eur']),
    ('debit', array['debit', 'debet', 'soll', 'withdrawal', 'withdrawals', 'paid out', 'money out', 'debit amount', 'af']),
    ('credit', array['credit', 'haben', 'deposit', 'deposits', 'paid in', 'money in', 'credit amount', 'bij']),
    ('label', array['description', 'label', 'libelle', 'communication', 'communications', 'mededeling', 'mededelingen', 'omschrijving', 'details',
                    'memo', 'verwendungszweck', 'text', 'buchungstext', 'concepto', 'narrative', 'payment details', 'transaction details', 'causale']),
    ('counterparty_name', array['counterparty', 'counterparty name', 'name', 'payee', 'beneficiary', 'nom de la contrepartie',
                                'naam tegenpartij', 'tegenpartij', 'naam', 'naam tegenrekening', 'begunstigte', 'auftraggeber', 'empfanger',
                                'beguenstigter zahlungspflichtiger', 'nom', 'beneficiario']),
    ('counterparty_account', array['counterparty account', 'counterparty iban', 'contrepartie', 'compte contrepartie', 'compte de la contrepartie', 'rekening tegenpartij',
                                   'tegenrekening', 'iban tegenpartij', 'tegenrekening iban', 'iban', 'kontonummer iban', 'iban beneficiary']),
    ('reference', array['reference', 'structured reference', 'communication structuree', 'gestructureerde mededeling', 'payment reference', 'ref', 'referentie']),
    ('external_id', array['transaction id', 'id', 'numero de sequence', 'volgnummer', 'sequence number', 'bank reference', 'fitid', 'reference banque', 'transaktions id']),
    ('currency', array['currency', 'devise', 'devise du compte', 'munt', 'waehrung', 'wahrung', 'moneda', 'valuta code']),
    ('account', array['account', 'own account', 'compte', 'numero de compte', 'rekening', 'rekeningnummer', 'konto', 'account number', 'iban own account'])
  ) s(field, names)
$$;

create function accounting.bank_parse_csv(p_content text, p_mapping jsonb default null) returns jsonb language plpgsql as $$
-- p_mapping: {delimiter, decimal, date_format, columns: {date, value_date, amount | debit + credit, label, counterparty_name,
-- counterparty_account, reference, external_id, currency, account}, skip_rows, has_header, account, currency, reference}.
-- A column is a header name or a 1-based position. Everything is optional: the delimiter, decimal mark, date format,
-- header row and columns are recognised from common bank exports.
declare
  mp jsonb := coalesce(p_mapping, '{}'); v_raw text[]; v_recs text[] := '{}'; l text; buf text; i int; k int; f text;
  v_delim text; v_dec text := mp ->> 'decimal'; v_dfmt text := mp ->> 'date_format'; v_hdr text[]; v_keys text[]; v_start int; v_has_header boolean := coalesce((mp ->> 'has_header')::boolean, true);
  v_cols jsonb := '{}'; v_given text; v_idx int; s record; v_row text[]; v_lines jsonb := '[]'; v_skipped int := 0; v_first_bad int;
  v_date date; v_amt numeric; v_deb numeric; v_cred numeric; v_acct text; v_ccy text; v_ref text; v_label text; v_samples text[]; v_dmy text := null;
  c_fields constant text[] := array['date', 'value_date', 'amount', 'debit', 'credit', 'label', 'counterparty_name', 'counterparty_account', 'reference', 'external_id', 'currency', 'account'];
begin
  -- records: lines, rejoined where a quoted field spans a line break
  v_raw := regexp_split_to_array(replace(ltrim(p_content, E'\ufeff'), E'\r', ''), E'\n');
  foreach l in array v_raw loop
    buf := case when buf is null then l else buf || E'\n' || l end;
    if (length(buf) - length(replace(buf, '"', ''))) % 2 = 0 then v_recs := v_recs || buf; buf := null; end if;
  end loop;
  if buf is not null then v_recs := v_recs || buf; end if;
  v_delim := case mp ->> 'delimiter' when 'tab' then E'\t' when '\t' then E'\t' else mp ->> 'delimiter' end;
  -- the header row: skip_rows, else the first of the first 30 records naming a date and an amount (or debit/credit)
  v_start := case when mp ? 'skip_rows' then (mp ->> 'skip_rows')::int + 1 end;
  for i in coalesce(v_start, 1) .. least(coalesce(v_start, 30), cardinality(v_recs)) loop
    continue when btrim(v_recs[i]) = '';
    f := coalesce(v_delim, (select d from unnest(array[';', ',', E'\t', '|']) with ordinality u(d, o)
                             order by length(v_recs[i]) - length(replace(v_recs[i], d, '')) desc, o limit 1));
    v_hdr := accounting.bank_csv_fields(v_recs[i], f);
    v_keys := array(select accounting.bank_csv_header_key(h) from unnest(v_hdr) h);
    if not v_has_header or v_start is not null
       or (exists (select 1 from accounting.bank_csv_synonyms() y where y.field = 'date' and y.names && v_keys)
           and exists (select 1 from accounting.bank_csv_synonyms() y where y.field in ('amount', 'debit', 'credit') and y.names && v_keys)) then
      v_start := i; v_delim := f; exit;
    end if;
  end loop;
  if v_start is null or v_delim is null then
    perform core.fail('csv_columns_unknown', 'no header row with a date and an amount column was found in the CSV file',
      'Pass csv_mapping with columns, e.g. {"delimiter": ";", "columns": {"date": "Date", "amount": "Amount", "label": "Description"}}.', 'csv_mapping');
  end if;
  if not v_has_header then v_keys := '{}'; v_start := v_start - 1; end if;
  -- columns: the mapping's, else recognised from the header
  foreach f in array c_fields loop
    v_given := mp -> 'columns' ->> f; v_idx := null;
    if v_given ~ '^[0-9]+$' then v_idx := v_given::int;
    elsif v_given is not null then
      v_idx := array_position(v_keys, accounting.bank_csv_header_key(v_given));
      if v_idx is null then
        perform core.fail('csv_column_missing', format('the CSV file has no column "%s" (mapped to %s)', v_given, f),
          format('The header reads: %s.', array_to_string(v_hdr, ', ')), 'csv_mapping');
      end if;
    elsif v_has_header then
      select min(k2.o) into v_idx from unnest(v_keys) with ordinality k2(key, o), accounting.bank_csv_synonyms() y
       where y.field = f and k2.key = any(y.names) and k2.o::text not in (select value #>> '{}' from jsonb_each(v_cols));
    end if;
    if v_idx is not null then v_cols := v_cols || jsonb_build_object(f, v_idx); end if;
  end loop;
  if not v_cols ? 'date' or not (v_cols ? 'amount' or v_cols ? 'debit' or v_cols ? 'credit') then
    perform core.fail('csv_columns_unknown', 'the CSV columns for the date and the amount were not recognised',
      format('The header reads: %s. Pass csv_mapping.columns, e.g. {"date": "...", "amount": "..."} or {"date": 1, "debit": 4, "credit": 5}.', array_to_string(v_hdr, ', ')), 'csv_mapping');
  end if;
  -- decimal mark and day/month order, from the values of the whole file
  if v_dec is null then
    v_samples := array(select (accounting.bank_csv_fields(r, v_delim))[(v_cols ->> c)::int]
                         from unnest(v_recs[v_start + 1:]) r, unnest(array['amount', 'debit', 'credit']) c where v_cols ? c);
    v_dec := case when exists (select 1 from unnest(v_samples) a where a ~ ',[0-9]{1,2}\s*-?\)?$') then ',' else '.' end;
  end if;
  if v_dfmt is null then
    v_samples := array(select (accounting.bank_csv_fields(r, v_delim))[(v_cols ->> 'date')::int] from unnest(v_recs[v_start + 1:]) r);
    if not exists (select 1 from unnest(v_samples) a where a ~ '^(1[3-9]|2[0-9]|3[01])[/.-]')
       and exists (select 1 from unnest(v_samples) a where a ~ '^[0-9]{1,2}[/.-](1[3-9]|2[0-9]|3[01])[/.-]') then
      v_dfmt := 'MM/DD/YYYY';
    end if;
  end if;
  for i in v_start + 1 .. cardinality(v_recs) loop
    continue when btrim(replace(v_recs[i], v_delim, '')) = '';
    v_row := accounting.bank_csv_fields(v_recs[i], v_delim);
    v_date := accounting.bank_date(v_row[(v_cols ->> 'date')::int], v_dfmt);
    if v_cols ? 'amount' then v_amt := accounting.bank_amount(v_row[(v_cols ->> 'amount')::int], v_dec);
    else
      v_deb := accounting.bank_amount(v_row[(v_cols ->> 'debit')::int], v_dec); v_cred := accounting.bank_amount(v_row[(v_cols ->> 'credit')::int], v_dec);
      v_amt := case when v_deb is null and v_cred is null then null else coalesce(abs(v_cred), 0) - coalesce(abs(v_deb), 0) end;
    end if;
    if v_date is null or v_amt is null then
      v_skipped := v_skipped + 1; v_first_bad := coalesce(v_first_bad, i); continue;
    end if;
    v_acct := coalesce(v_acct, nullif(v_row[(v_cols ->> 'account')::int], ''));
    v_ccy := coalesce(v_ccy, nullif(v_row[(v_cols ->> 'currency')::int], ''));
    v_ref := nullif(v_row[(v_cols ->> 'reference')::int], '');
    v_label := nullif(v_row[(v_cols ->> 'label')::int], '');
    v_lines := v_lines || accounting.bank_tx(v_row[(v_cols ->> 'external_id')::int], v_date, accounting.bank_date(v_row[(v_cols ->> 'value_date')::int], v_dfmt),
      v_amt, v_row[(v_cols ->> 'currency')::int], coalesce(v_label, v_ref, v_row[(v_cols ->> 'counterparty_name')::int]),
      v_row[(v_cols ->> 'counterparty_name')::int], v_row[(v_cols ->> 'counterparty_account')::int], null,
      coalesce(accounting.bank_reference_extract(v_ref), accounting.bank_reference_extract(v_label)),
      jsonb_build_object('reference', v_ref, 'row', i));
  end loop;
  if jsonb_array_length(v_lines) = 0 then
    perform core.fail('bank_file_invalid', 'the CSV file has no row with a date and an amount',
      'Check the delimiter, decimal mark and date format, or pass them in csv_mapping.', 'content');
  end if;
  return jsonb_build_object('statements', jsonb_build_array(jsonb_build_object(
      'account', jsonb_strip_nulls(jsonb_build_object(case when accounting.iban_check(coalesce(mp ->> 'account', v_acct)) then 'iban' else 'number' end,
                                                       coalesce(mp ->> 'account', v_acct), 'currency', upper(coalesce(mp ->> 'currency', v_ccy)))),
      'reference', mp ->> 'reference', 'transactions', v_lines)),
    'skipped', v_skipped, 'warnings',
    case when v_skipped > 0 then jsonb_build_array(format('%s rows without a readable date or amount were skipped (the first is line %s)', v_skipped, v_first_bad)) else '[]' end);
end $$;
comment on function accounting.bank_parse_csv(text, jsonb) is 'Reads a CSV bank export with a column mapping (or a recognised header) into the neutral statement shape.';

-- ---------------------------------------------------------------------
-- The neutral JSON of bank feeds:
--   {account: {iban, currency}, statement: {reference, date, opening_balance, closing_balance} (optional),
--    transactions: [{external_id, booking_date, value_date, amount, currency, label, counterparty_name,
--                    counterparty_account, structured_reference, details, foreign_amount, foreign_currency}]}
-- amount is signed (+ money in) and in the account currency; a transaction whose currency is another one is converted
-- at the rate of its date (foreign_amount/foreign_currency keep the original).
-- ---------------------------------------------------------------------
create function accounting.bank_parse_json(p_content text) returns jsonb language plpgsql as $$
declare d jsonb; t jsonb; v_lines jsonb := '[]'; v_amt numeric; v_date date; i int := 0;
begin
  begin d := p_content::jsonb;
  exception when others then perform core.fail('bank_file_invalid', 'the JSON is not valid: ' || sqlerrm, 'Send {account, statement, transactions}.', 'content');
  end;
  if jsonb_typeof(d) <> 'object' or jsonb_typeof(d -> 'transactions') is distinct from 'array' then
    perform core.fail('bank_file_invalid', 'the JSON has no transactions array', 'Send {"account": {"iban": ..., "currency": ...}, "transactions": [...]}.', 'content');
  end if;
  for t in select x from jsonb_array_elements(d -> 'transactions') x loop
    i := i + 1;
    begin
      v_amt := (t ->> 'amount')::numeric;
      v_date := coalesce(t ->> 'booking_date', t ->> 'date', t ->> 'value_date')::date;
    exception when others then v_amt := null;
    end;
    if v_amt is null or v_date is null then
      perform core.fail('bank_file_invalid', format('transaction %s has no valid amount or booking_date', i), 'amount is a signed number, booking_date YYYY-MM-DD.', 'content');
    end if;
    v_lines := v_lines || accounting.bank_tx(t ->> 'external_id', v_date, (t ->> 'value_date')::date, v_amt, t ->> 'currency', t ->> 'label',
      t ->> 'counterparty_name', t ->> 'counterparty_account', t ->> 'counterparty_bic', t ->> 'structured_reference',
      case jsonb_typeof(t -> 'details') when 'object' then t -> 'details' when null then null else jsonb_build_object('text', t -> 'details') end,
      (t ->> 'foreign_amount')::numeric, t ->> 'foreign_currency');
  end loop;
  return jsonb_build_object('statements', jsonb_build_array(jsonb_build_object(
      'account', jsonb_strip_nulls(jsonb_build_object('iban', d #>> '{account,iban}', 'number', d #>> '{account,number}', 'currency', upper(d #>> '{account,currency}'))),
      'reference', d #>> '{statement,reference}', 'date', (d #>> '{statement,date}')::date,
      'opening_balance', (d #>> '{statement,opening_balance}')::numeric, 'closing_balance', (d #>> '{statement,closing_balance}')::numeric,
      'transactions', v_lines)),
    'skipped', 0, 'warnings', '[]'::jsonb);
end $$;
comment on function accounting.bank_parse_json(text) is 'Reads the neutral bank-feed JSON {account, statement, transactions} into the neutral statement shape.';

create function accounting.bank_file_parse(p_content text, p_format text, p_csv_mapping jsonb default null) returns jsonb language plpgsql as $$
begin
  return case p_format
    when 'camt053' then accounting.bank_parse_camt053(p_content)
    when 'coda' then accounting.bank_parse_coda(p_content)
    when 'mt940' then accounting.bank_parse_mt940(p_content)
    when 'ofx' then accounting.bank_parse_ofx(p_content)
    when 'csv' then accounting.bank_parse_csv(p_content, p_csv_mapping)
    when 'json' then accounting.bank_parse_json(p_content) end;
end $$;

-- ---------------------------------------------------------------------
-- Import and confirmation
-- ---------------------------------------------------------------------
create function accounting.bank_statement_import(p_journal_id bigint, p_content text, p_format accounting.bank_file_format default null,
  p_filename text default null, p_csv_mapping jsonb default null) returns jsonb
language plpgsql set app.action = 'on' as $$
declare
  j accounting.journal; v_jccy bigint; v_jccy_code text; v_jiban text; v_format text; v_parsed jsonb; s jsonb; v_acct text; v_fccy text;
  v_new jsonb; v_total int; v_count int; v_dup int := 0; v_imported int := 0; v_skipped int; v_warn jsonb; v_out jsonb := '[]';
  v_stmt bigint; v_att bigint; v_bytes bytea; v_open numeric; v_close numeric; v_sum_all numeric; v_sum_new numeric; v_date date; v_ref text; v_prev numeric;
  v_dec int; r accounting.bank_statement;
begin
  perform core.require_row('accounting.journal', p_journal_id, 'write');
  select * into j from accounting.journal where id = p_journal_id;
  if j.type not in ('bank', 'cash') then
    perform core.fail('journal_not_bank', format('journal %s is not a bank or cash journal', j.code), 'Import bank files into the bank journal of the account.', 'journal_id');
  end if;
  if p_content is null or btrim(p_content) = '' then
    perform core.fail('bank_file_empty', 'the file is empty', 'Upload the statement file as the bank delivered it.', 'content');
  end if;
  if octet_length(p_content) > 20 * 1024 * 1024 then
    perform core.fail('bank_file_too_large', 'the file is larger than 20 MB', 'Split the export into shorter periods.', 'content');
  end if;
  v_jccy := coalesce(j.currency_id, (select currency_id from core.company where id = j.company_id));
  select code, decimals into v_jccy_code, v_dec from core.currency where id = v_jccy;
  select ba.account_number into v_jiban from core.party_bank_account ba where ba.id = j.bank_account_id;
  v_format := coalesce(p_format, accounting.bank_file_detect(p_content, p_filename));
  v_parsed := accounting.bank_file_parse(p_content, v_format, p_csv_mapping);
  v_skipped := coalesce((v_parsed ->> 'skipped')::int, 0);
  v_warn := coalesce(v_parsed -> 'warnings', '[]');

  -- the whole file is refused before anything is written when one statement is for another account or currency
  for s in select x from jsonb_array_elements(v_parsed -> 'statements') x loop
    v_acct := coalesce(s #>> '{account,iban}', s #>> '{account,number}');
    if v_jiban is not null and v_acct is not null and not accounting.bank_account_same(v_acct, v_jiban) then
      perform core.fail('statement_account_mismatch', format('the file is for account %s, but journal %s is the bank account %s', v_acct, j.code, v_jiban),
        'Import the file into the journal of that account, or correct the bank account of the journal (journal.bank_account_id).', 'journal_id');
    end if;
    v_fccy := s #>> '{account,currency}';
    if v_fccy is not null and v_fccy <> v_jccy_code then
      perform core.fail('statement_currency_mismatch', format('the file is in %s, but journal %s is in %s', v_fccy, j.code, v_jccy_code),
        'Import it into a journal whose currency is ' || v_fccy || '.', 'journal_id');
    end if;
  end loop;
  if v_jiban is null and exists (select 1 from jsonb_array_elements(v_parsed -> 'statements') x where x #>> '{account,iban}' is not null or x #>> '{account,number}' is not null) then
    v_warn := v_warn || to_jsonb(format('journal %s has no bank account: the account in the file was not checked (set journal.bank_account_id)', j.code));
  end if;

  for s in select x from jsonb_array_elements(v_parsed -> 'statements') x loop
    -- normalise the transactions: amounts in the account currency, a transaction id (or a stable hash), the counterparty's party
    with t as (
      select o, x, (x ->> 'booking_date')::date as d, (x ->> 'amount')::numeric as amt, upper(x ->> 'currency') as ccy,
             coalesce(accounting.bank_reference_extract(x ->> 'structured_reference'), accounting.bank_reference_extract(x ->> 'label')) as sref
        from jsonb_array_elements(s -> 'transactions') with ordinality y(x, o)
    ), c as (
      select t.*, case when t.ccy is not null and t.ccy <> v_jccy_code and fc.id is not null
                       then core.convert(t.amt, fc.id, v_jccy, j.company_id, t.d) else round(t.amt, coalesce(v_dec, 2)) end as amount,
             case when t.ccy is not null and t.ccy <> v_jccy_code and fc.id is not null then t.amt else (t.x ->> 'foreign_amount')::numeric end as famt,
             (select id from core.currency where code = case when t.ccy is not null and t.ccy <> v_jccy_code and fc.id is not null then t.ccy else upper(t.x ->> 'foreign_currency') end) as fccy
        from t left join core.currency fc on fc.code = t.ccy
    ), h as (
      select c.*, coalesce(c.x ->> 'external_id', 'h:' || left(encode(sha256(convert_to(concat_ws('|', c.d, trim_scale(c.amount),
               lower(coalesce(c.sref, c.x ->> 'label', '')), lower(coalesce(c.x ->> 'counterparty_account', c.x ->> 'counterparty_name', '')),
               row_number() over (partition by c.d, c.amount, lower(coalesce(c.sref, c.x ->> 'label', '')), lower(coalesce(c.x ->> 'counterparty_account', c.x ->> 'counterparty_name', '')) order by c.o)), 'UTF8')), 'hex'), 32)) as ext
        from c where c.amount <> 0
    ), n as (
      select distinct on (h.ext) h.* from h
       where not exists (select 1 from accounting.bank_statement_line l where l.journal_id = j.id and l.external_id = h.ext)
       order by h.ext, h.o
    )
    select (select count(*) from h), (select coalesce(sum(amount), 0) from c), (select count(*) from c where amount = 0),
           (select coalesce(jsonb_agg(jsonb_build_object('o', n.o, 'date', n.d, 'amount', n.amount, 'ext', n.ext, 'sref', n.sref, 'famt', n.famt, 'fccy', n.fccy,
                     'label', coalesce(n.x ->> 'label', n.x ->> 'counterparty_name', 'Bank transaction'), 'name', n.x ->> 'counterparty_name',
                     'account', n.x ->> 'counterparty_account',
                     -- the party whose bank account it is, when exactly one account holder has that account
                     'party_id', (select case when count(distinct core.account_holder(ba.party_id)) = 1 then min(core.account_holder(ba.party_id)) end
                                    from core.party_bank_account ba
                                   where n.x ->> 'counterparty_account' is not null and ba.active
                                     and accounting.iban_normalize(ba.account_number) = accounting.iban_normalize(n.x ->> 'counterparty_account')
                                     and (ba.company_id is null or ba.company_id = j.company_id)),
                     'details', coalesce(n.x -> 'details', '{}') || jsonb_strip_nulls(jsonb_build_object('value_date', n.x -> 'value_date',
                                 'counterparty_bic', n.x -> 'counterparty_bic', 'format', v_format,
                                 'reference', case when n.sref is null then n.x -> 'structured_reference' end))) order by n.o), '[]') from n)
      into v_total, v_sum_all, v_count, v_new;
    v_skipped := v_skipped + v_count;
    v_dup := v_dup + v_total - jsonb_array_length(v_new);
    continue when jsonb_array_length(v_new) = 0;
    select coalesce(sum((x ->> 'amount')::numeric), 0) into v_sum_new from jsonb_array_elements(v_new) x;
    if jsonb_array_length(v_new) < v_total then
      v_warn := v_warn || to_jsonb(format('%s of the %s transactions of statement %s were imported before and were skipped', v_total - jsonb_array_length(v_new), v_total,
                                          coalesce(s ->> 'reference', 'in the file')));
    end if;
    -- balances: the file's; one missing is derived from the other; with neither, the previous statement's closing balance
    v_open := (s ->> 'opening_balance')::numeric; v_close := (s ->> 'closing_balance')::numeric;
    if v_open is null and v_close is not null then v_open := v_close - v_sum_all; end if;
    if v_close is null and v_open is not null then v_close := v_open + v_sum_all; end if;
    if v_open is null then
      select closing_balance into v_prev from accounting.bank_statement where journal_id = j.id and closing_balance is not null order by date desc, id desc limit 1;
      if found then v_open := v_prev; v_close := v_prev + v_sum_new; end if;
    end if;
    select max((x ->> 'date')::date) into v_date from jsonb_array_elements(v_new) x;
    v_date := coalesce((s ->> 'date')::date, v_date);
    v_ref := coalesce(nullif(btrim(s ->> 'reference'), ''),
                      upper(v_format) || ' ' || (select min((x ->> 'date')::date) from jsonb_array_elements(v_new) x) || ' – ' || v_date);
    insert into accounting.bank_statement (company_id, journal_id, reference, date, opening_balance, closing_balance, currency_id, source_format, file_name)
    values (j.company_id, j.id, v_ref, v_date, v_open, v_close, v_jccy, v_format, p_filename)
    returning id into v_stmt;
    insert into accounting.bank_statement_line (company_id, journal_id, statement_id, statement_ref, date, label, party_id, company_name, account_number,
                                                amount, currency_id, foreign_amount, foreign_currency_id, external_id, details, structured_reference)
    select j.company_id, j.id, v_stmt, v_ref, (x ->> 'date')::date, x ->> 'label', (x ->> 'party_id')::bigint, x ->> 'name', x ->> 'account',
           (x ->> 'amount')::numeric, v_jccy, (x ->> 'famt')::numeric, (x ->> 'fccy')::bigint, x ->> 'ext', x -> 'details', x ->> 'sref'
      from jsonb_array_elements(v_new) with ordinality y(x, o) order by o;
    v_imported := v_imported + jsonb_array_length(v_new);
    -- the uploaded file, kept once, on the first statement it produced
    if v_att is null then
      v_bytes := convert_to(p_content, 'UTF8');
      insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
      values ('accounting.bank_statement', v_stmt, coalesce(p_filename, 'bank-statement.' || case v_format when 'camt053' then 'xml' when 'coda' then 'cod' when 'mt940' then 'sta' else v_format end),
              case v_format when 'camt053' then 'application/xml' when 'ofx' then 'application/x-ofx' when 'csv' then 'text/csv' when 'json' then 'application/json' else 'text/plain' end,
              octet_length(v_bytes), encode(sha256(v_bytes), 'hex'), v_bytes, j.company_id)
      returning id into v_att;
    end if;
    update accounting.bank_statement set attachment_id = v_att where id = v_stmt returning * into r;
    perform core.emit('accounting.bank_statement.imported', 'accounting.bank_statement', v_stmt,
                      jsonb_build_object('reference', r.reference, 'journal_id', j.id, 'lines', r.line_count, 'format', v_format, 'file_name', p_filename), j.company_id);
    v_out := v_out || jsonb_build_object('id', r.id, 'reference', r.reference, 'date', r.date, 'lines', r.line_count,
                                         'opening_balance', r.opening_balance, 'closing_balance', r.closing_balance, 'balance_ok', r.balance_ok);
  end loop;
  return jsonb_build_object('format', v_format, 'statements', v_out, 'imported', v_imported, 'duplicates', v_dup, 'skipped', v_skipped, 'warnings', v_warn);
end $$;
comment on function accounting.bank_statement_import(bigint, text, accounting.bank_file_format, text, jsonb) is '@action Import a bank statement file into a bank journal: camt.053, CODA, MT940, OFX, CSV (with csv_mapping) or the neutral bank-feed JSON; the format is recognised when omitted. Creates a draft statement per statement in the file with its lines (label, counterparty, IBAN, structured reference, the party whose bank account matches), keeps the file as an attachment, and skips transactions imported before (same bank transaction id, else same date, amount, reference and counterparty). Refuses a file for another account or currency than the journal''s. Returns {format, statements: [{id, reference, date, lines, opening_balance, closing_balance, balance_ok}], imported, duplicates, skipped, warnings}.';

create function accounting.bank_statement_confirm(p_statement_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement; p accounting.bank_statement; v_sum numeric;
begin
  perform core.require_row('accounting.bank_statement', p_statement_id, 'write');
  select * into s from accounting.bank_statement where id = p_statement_id for update;
  if s.state <> 'draft' then perform core.fail('statement_not_draft', format('statement %s is already confirmed', s.reference)); end if;
  if s.opening_balance is null or s.closing_balance is null then
    perform core.fail('statement_balance_missing', format('statement %s has no opening or closing balance', s.reference),
      'Enter the opening and closing balances printed on the bank statement.', 'closing_balance');
  end if;
  if not s.balance_ok then
    select coalesce(sum(amount), 0) into v_sum from accounting.bank_statement_line where statement_id = s.id;
    perform core.fail('statement_balance_mismatch',
      format('opening balance %s + lines %s = %s, but the closing balance is %s', s.opening_balance, v_sum, s.opening_balance + v_sum, s.closing_balance),
      'A line is missing or wrong, or a balance was mistyped: compare the lines with the bank statement.', 'closing_balance');
  end if;
  -- the balance chain: statements are confirmed in order and each one opens where the previous one closed
  if exists (select 1 from accounting.bank_statement where journal_id = s.journal_id and state = 'draft' and id <> s.id and (date, id) < (s.date, s.id)) then
    perform core.fail('previous_statement_draft', 'an earlier statement of this journal is still a draft', 'Confirm the statements in date order.');
  end if;
  select * into p from accounting.bank_statement where journal_id = s.journal_id and state = 'confirmed' and id <> s.id and (date, id) < (s.date, s.id)
   order by date desc, id desc limit 1;
  if found and p.closing_balance <> s.opening_balance then
    perform core.fail('statement_chain_break', format('statement %s opens at %s, but the previous statement %s closed at %s', s.reference, s.opening_balance, p.reference, p.closing_balance),
      'A statement is missing between them, or the opening balance is wrong.', 'opening_balance');
  end if;
  update accounting.bank_statement set state = 'confirmed', confirmed_at = now() where id = s.id returning * into s;
  perform core.emit('accounting.bank_statement.confirmed', 'accounting.bank_statement', s.id,
                    jsonb_build_object('reference', s.reference, 'journal_id', s.journal_id, 'closing_balance', s.closing_balance), s.company_id);
  return jsonb_build_object('id', s.id, 'reference', s.reference, 'state', s.state, 'opening_balance', s.opening_balance,
                            'closing_balance', s.closing_balance, 'previous_statement_id', p.id);
end $$;
comment on function accounting.bank_statement_confirm(bigint) is '@action Confirm a bank statement: its lines must add up from the opening to the closing balance, earlier statements of the journal must be confirmed and it must open at the closing balance of the previous one. Its date, balances and lines are then final (lines can still be reconciled). Returns {id, reference, state, opening_balance, closing_balance, previous_statement_id}. [when state in (draft)]';

-- ---------------------------------------------------------------------
-- Demo data
-- ---------------------------------------------------------------------
create function demo.bank_be_iban(p_n bigint) returns text language sql immutable as $$
  -- a fictitious Belgian IBAN on bank code 999, which the National Bank of Belgium has not assigned: BBAN = 999 + a 7-digit
  -- account number + 2 check digits (the 10 digits mod 97, 97 for 0); IBAN check digits per ISO 13616 (98 - mod 97 of BBAN || 'BE00')
  select 'BE' || lpad((98 - accounting.mod97(bban || 'BE00'))::text, 2, '0') || bban
    from (select d || lpad((case when d::bigint % 97 = 0 then 97 else d::bigint % 97 end)::text, 2, '0') as bban
            from (select '999' || lpad((p_n % 10000000)::text, 7, '0') as d) a) b
$$;

create function demo.seed_bank(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
-- A camt.053 statement of the last days imported into the bank journal, as the bank would deliver it: customers paying open
-- invoices (two with the invoice's structured reference, one partly with the invoice number in the text, one with no
-- reference at all), a supplier paid by transfer and the bank's fees. The lines stay unreconciled so matching has work.
declare
  v_bnk bigint := demo.journal(p_company, 'BNK'); j accounting.journal; v_ccy bigint; v_code text; v_iban text; v_acc bigint; v_company text;
  v_open numeric; v_sum numeric := 0; v_entries text := ''; r record; i int := 0; d date; v_amt numeric; v_ref text; v_cp text; v_rmt text;
  v_xml text; v_res jsonb; v_tag text := 'DEMO' || p_company || to_char(current_date, 'YYMMDD');
begin
  if v_bnk is null or not exists (select 1 from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted') then
    return '{}';
  end if;
  select * into j from accounting.journal where id = v_bnk;
  v_ccy := coalesce(j.currency_id, (select currency_id from core.company where id = p_company));
  v_code := (select code from core.currency where id = v_ccy);
  v_company := (select name from core.company where id = p_company);
  -- the company's account on the bank journal (the collections module may have set it already); BE16999000010174 for company 1, as in the sample files
  if j.bank_account_id is null then
    insert into core.party_bank_account (party_id, account_number, holder_name, currency_id, company_id)
    values ((select party_id from core.company where id = p_company), demo.bank_be_iban(100 + p_company), v_company, v_ccy, p_company)
    on conflict (account_number, party_id) do update set active = true
    returning id into v_acc;
    perform core.party_bank_account_trust(v_acc);
    update accounting.journal set bank_account_id = v_acc where id = v_bnk;
  end if;
  v_iban := (select account_number from core.party_bank_account ba join accounting.journal jj on jj.bank_account_id = ba.id where jj.id = v_bnk);
  v_open := coalesce((select closing_balance from accounting.bank_statement where journal_id = v_bnk and closing_balance is not null order by date desc, id desc limit 1),
                     (select sum(amount) from accounting.bank_statement_line where journal_id = v_bnk), 0);

  -- 1-4. customers paying open invoices
  for r in select m.id, m.name, m.balance_due, m.payment_reference, core.account_holder(m.party_id) as holder, p.name as party_name
             from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid'
              and m.currency_id = v_ccy and m.balance_due > 0
            order by m.invoiced_on, m.id limit 4 loop
    i := i + 1; d := (current_date - (7 - i))::date;
    select account_number into v_cp from core.party_bank_account where party_id = r.holder and active order by trusted desc, id limit 1;
    if v_cp is null then
      v_cp := demo.bank_be_iban(400000 + r.holder);
      insert into core.party_bank_account (party_id, account_number, holder_name, currency_id) values (r.holder, v_cp, r.party_name, v_ccy)
      on conflict (account_number, party_id) do nothing;
    end if;
    v_amt := case i when 3 then round(r.balance_due / 2, 2) else r.balance_due end;
    v_ref := accounting.bank_reference_extract(r.payment_reference);
    v_rmt := case when i <= 2 and v_ref is not null
                  then '<Strd><CdtrRefInf><Tp><CdOrPrtry><Cd>SCOR</Cd></CdOrPrtry><Issr>' || case when v_ref like 'RF%' then 'ISO' else 'BBA' end
                       || '</Issr></Tp><Ref>' || v_ref || '</Ref></CdtrRefInf></Strd>'
                  when i = 4 then accounting.xml_el('Ustrd', 'Payment ' || r.party_name)
                  else accounting.xml_el('Ustrd', case when i = 3 then 'Part payment ' else 'Invoice ' end || r.name) end;
    v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">' || accounting.xml_amount(v_amt) || '</Amt><CdtDbtInd>CRDT</CdtDbtInd>'
      || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
      || '<BkTxCd><Domn><Cd>PMNT</Cd><Fmly><Cd>RCDT</Cd><SubFmlyCd>ESCT</SubFmlyCd></Fmly></Domn></BkTxCd>'
      || '<NtryDtls><TxDtls><Refs><EndToEndId>NOTPROVIDED</EndToEndId></Refs><Amt Ccy="' || v_code || '">' || accounting.xml_amount(v_amt) || '</Amt><CdtDbtInd>CRDT</CdtDbtInd>'
      || '<RltdPties><Dbtr><Pty>' || accounting.xml_el('Nm', upper(r.party_name)) || '</Pty></Dbtr><DbtrAcct><Id><IBAN>' || v_cp || '</IBAN></Id></DbtrAcct></RltdPties>'
      || '<RmtInf>' || v_rmt || '</RmtInf></TxDtls></NtryDtls></Ntry>';
    v_sum := v_sum + v_amt;
  end loop;
  if i = 0 then return '{}'; end if;
  -- 5. a supplier paid by transfer
  for r in select m.id, m.name, m.ref, m.balance_due, core.account_holder(m.party_id) as holder, p.name as party_name
             from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy and m.balance_due > 0
            order by m.due_on nulls last, m.id limit 1 loop
    i := i + 1; d := (current_date - 2)::date;
    select account_number into v_cp from core.party_bank_account where party_id = r.holder and active order by trusted desc, id limit 1;
    if v_cp is null then
      v_cp := demo.bank_be_iban(500000 + r.holder);
      insert into core.party_bank_account (party_id, account_number, holder_name, currency_id) values (r.holder, v_cp, r.party_name, v_ccy)
      on conflict (account_number, party_id) do nothing;
    end if;
    v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">' || accounting.xml_amount(r.balance_due) || '</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
      || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
      || '<BkTxCd><Domn><Cd>PMNT</Cd><Fmly><Cd>ICDT</Cd><SubFmlyCd>ESCT</SubFmlyCd></Fmly></Domn></BkTxCd>'
      || '<NtryDtls><TxDtls><Refs><EndToEndId>' || v_tag || 'BILL' || r.id || '</EndToEndId></Refs><Amt Ccy="' || v_code || '">' || accounting.xml_amount(r.balance_due) || '</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
      || '<RltdPties><Cdtr><Pty>' || accounting.xml_el('Nm', r.party_name) || '</Pty></Cdtr><CdtrAcct><Id><IBAN>' || v_cp || '</IBAN></Id></CdtrAcct></RltdPties>'
      || '<RmtInf>' || accounting.xml_el('Ustrd', coalesce(r.ref, r.name)) || '</RmtInf></TxDtls></NtryDtls></Ntry>';
    v_sum := v_sum - r.balance_due;
  end loop;
  -- 6. the bank's fees
  i := i + 1; d := (current_date - 1)::date;
  v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">12.40</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
    || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
    || '<BkTxCd><Domn><Cd>ACMT</Cd><Fmly><Cd>MDOP</Cd><SubFmlyCd>CHRG</SubFmlyCd></Fmly></Domn></BkTxCd>'
    || '<AddtlNtryInf>Account management fees ' || to_char(current_date, 'MM/YYYY') || '</AddtlNtryInf></Ntry>';
  v_sum := v_sum - 12.40;

  v_xml := '<?xml version="1.0" encoding="UTF-8"?>' || E'\n'
    || '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.08"><BkToCstmrStmt>'
    || '<GrpHdr><MsgId>' || v_tag || '</MsgId><CreDtTm>' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') || '</CreDtTm></GrpHdr>'
    || '<Stmt><Id>' || v_tag || '-STMT</Id><ElctrncSeqNb>' || to_char(current_date, 'DDD') || '</ElctrncSeqNb>'
    || '<CreDtTm>' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') || '</CreDtTm>'
    || '<FrToDt><FrDtTm>' || (current_date - 6) || 'T00:00:00</FrDtTm><ToDtTm>' || (current_date - 1) || 'T23:59:59</ToDtTm></FrToDt>'
    || '<Acct><Id><IBAN>' || accounting.iban_normalize(v_iban) || '</IBAN></Id><Ccy>' || v_code || '</Ccy>' || accounting.xml_wrap('Ownr', accounting.xml_el('Nm', v_company)) || '</Acct>'
    || '<Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="' || v_code || '">' || accounting.xml_amount(abs(v_open)) || '</Amt><CdtDbtInd>'
    || case when v_open < 0 then 'DBIT' else 'CRDT' end || '</CdtDbtInd><Dt><Dt>' || (current_date - 7) || '</Dt></Dt></Bal>'
    || '<Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="' || v_code || '">' || accounting.xml_amount(abs(v_open + v_sum)) || '</Amt><CdtDbtInd>'
    || case when v_open + v_sum < 0 then 'DBIT' else 'CRDT' end || '</CdtDbtInd><Dt><Dt>' || (current_date - 1) || '</Dt></Dt></Bal>'
    || v_entries || '</Stmt></BkToCstmrStmt></Document>' || E'\n';
  v_res := accounting.bank_statement_import(v_bnk, v_xml, 'camt053', 'camt053-' || to_char(current_date, 'YYYY-MM-DD') || '.xml');
  return jsonb_build_object('statements', jsonb_array_length(v_res -> 'statements'), 'lines', v_res -> 'imported',
                            'balance_ok', v_res #> '{statements,0,balance_ok}');
end $$;
comment on function demo.seed_bank(bigint, jsonb) is 'Demo module "bank": a camt.053 statement of the last days imported into the bank journal, whose lines pay open invoices (with their structured references, an invoice number, or nothing), a supplier and the bank''s fees, left unreconciled for matching.';
