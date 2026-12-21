-- General ledger, partner ledger and the French audit file (FEC, article A47 A-1 LPF), tests/32_ledgers_fec.sql:
--   * accounting.journal_entry.posted_at: when an entry was posted (the FEC's ValidDate), stamped by
--     accounting.journal_entry_post and cleared by a reset to draft. Entries posted before this migration take the time
--     the audit log recorded their posting; the few the log never saw keep it empty (the FEC then uses their date).
--   * accounting.general_ledger and accounting.partner_ledger: opening balance, posted lines and running balance.
--   * accounting.fec_lines, accounting.fec_checks and accounting.fec_export: the file, with its opening balances, and
--     what an auditor's tool would flag (numbering gaps, entries out of order, a missing SIREN).

-- search_vector is the last column of a searchable table (core.apply_conventions adds it, and recreates it after the
-- migrations): dropped first, so posted_at takes its place in the same order as a fresh install
alter table accounting.journal_entry drop column if exists search_vector;
alter table accounting.journal_entry add column if not exists posted_at timestamptz;
comment on column accounting.journal_entry.posted_at is '[action-only] When the entry was posted (validated): the ValidDate of the French audit file. Cleared when it is put back to draft.';
-- the backfill changes nothing else: no touch of updated_at, no audit entry
alter table accounting.journal_entry disable trigger user;
update accounting.journal_entry e set posted_at = a.at
  from (select entity_id, max(at) as at from core.audit_log
         where entity = 'accounting.journal_entry' and operation = 'update' and changes -> 'state' ->> 1 = 'posted' group by entity_id) a
 where a.entity_id = e.id and e.state = 'posted' and e.posted_at is null;
alter table accounting.journal_entry enable trigger user;


create or replace function accounting.journal_entry_post(p_journal_entry_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; j accounting.journal; v_diff numeric; v_prev text; v_name text; b record;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if not found then perform core.fail('not_found', format('journal entry %s not found', p_journal_entry_id)); end if;
  if m.state <> 'draft' then perform core.fail('entry_not_draft', format('entry is %s, only draft entries can be posted', m.state)); end if;
  select * into j from accounting.journal where id = m.journal_id;
  -- the checks are accounting.journal_entry_blockers, so a screen can list every problem before anyone posts
  select * into b from accounting.journal_entry_blockers(array[m.id]) x where x.code = 'party_required';
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  if m.type <> 'entry' then
    if m.invoiced_on is null then
      update accounting.journal_entry set invoiced_on = current_date where id = m.id;
    end if;
    perform accounting.journal_entry_sync(m.id);
    select * into m from accounting.journal_entry where id = p_journal_entry_id;
  end if;
  select * into b from accounting.journal_entry_blockers(array[m.id]) x limit 1;
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  select sum(debit - credit) into v_diff from accounting.journal_line where journal_entry_id = m.id;
  if v_diff <> 0 then perform core.fail('entry_unbalanced', format('debits and credits differ by %s', v_diff)); end if;   -- an invoice whose lines do not balance after syncing

  v_name := coalesce(m.name, core.next_number('accounting.' || j.code || case when m.type like '%credit_note' then '.refund' else '' end, m.company_id, m.date,
                 case when m.type like '%credit_note' then 'R' else '' end || j.code || '/{year}/', 'yearly'));
  if j.hash_chain then
    select integrity_hash into v_prev from accounting.journal_entry
     where journal_id = j.id and integrity_hash is not null order by id desc limit 1;
  end if;
  update accounting.journal_entry set state = 'posted', name = v_name, posted_at = now(),
         integrity_hash = case when j.hash_chain then encode(digest(coalesce(v_prev, '') || v_name || m.date::text ||
              (select string_agg(account_id::text || ':' || debit::text || ':' || credit::text, '|' order by id) from accounting.journal_line where journal_entry_id = m.id), 'sha256'), 'hex') end
   where id = m.id;
  update accounting.journal_line l set
         date = m.date,
         balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.debit - l.credit else 0 end,
         foreign_balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.foreign_amount else 0 end
    from accounting.account a where a.id = l.account_id and l.journal_entry_id = m.id;
  -- analytic entries from distributions
  insert into accounting.analytic_entry (account_id, company_id, date, name, amount, quantity, unit_id, party_id, variant_id, journal_line_id, category)
  select d.key::bigint, m.company_id, m.date, coalesce(l.name, v_name), round(-(l.debit - l.credit) * d.value::numeric / 100.0, 2),
         l.quantity * d.value::numeric / 100.0, l.unit_id, l.party_id, l.variant_id, l.id,
         case when m.type like 'customer_%' then 'invoice' when m.type like 'vendor_%' then 'vendor_bill' else 'other' end
    from accounting.journal_line l, jsonb_each_text(l.analytic_distribution) d
   where l.journal_entry_id = m.id and l.analytic_distribution is not null;
  perform core.emit('accounting.journal_entry.posted', 'accounting.journal_entry', m.id, jsonb_build_object('name', v_name, 'type', m.type, 'gross_total', m.gross_total), m.company_id);
  return v_name;
end $$;
comment on function accounting.journal_entry_post(bigint) is '@action Validate and post a draft journal entry, invoice or bill: checks balance and lock dates, assigns the document number, freezes the lines. Returns the number. [when state in (draft)]';

create or replace function accounting.journal_entry_reset_to_draft(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state not in ('posted','cancelled') then perform core.fail('entry_not_posted', 'only posted or cancelled entries can be reset to draft'); end if;
  if m.integrity_hash is not null then perform core.fail('entry_hashed', 'entries of a hash-chained journal can only be reversed'); end if;
  perform accounting.check_lock_date(m.company_id, m.date, (select type from accounting.journal where id = m.journal_id));
  if exists (select 1 from accounting.reconciliation r join accounting.journal_line l on l.id in (r.debit_line_id, r.credit_line_id) where l.journal_entry_id = m.id) then
    perform core.fail('entry_reconciled', 'the entry is reconciled', 'Call accounting.unreconcile on its lines first.');
  end if;
  delete from accounting.analytic_entry where journal_line_id in (select id from accounting.journal_line where journal_entry_id = m.id);
  update accounting.journal_entry set state = 'draft', posted_at = null where id = m.id;
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = m.id;
end $$;
comment on function accounting.journal_entry_reset_to_draft(bigint) is '@action Put a posted or cancelled entry back to draft so it can be corrected. Refused when reconciled, locked or hash-chained. [when state in (posted, cancelled); payment_status in (not_paid)]';

create or replace function accounting.general_ledger(p_company_id bigint, p_from date, p_to date, p_account_code text default null)
returns table (account_id bigint, account_code text, account_name text, date date, journal_code text, journal_entry_id bigint, entry_name text, ref text,
               party_id bigint, party_name text, label text, debit numeric, credit numeric, balance numeric, matching_ref text, journal_line_id bigint)
language sql stable as $$
  with opening as (
    select a.id, a.code, a.name, sum(l.debit - l.credit) as amount
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.account a on a.id = l.account_id
     where l.company_id = p_company_id and l.date < p_from and (p_account_code is null or a.code like p_account_code || '%')
     group by a.id having sum(l.debit - l.credit) <> 0),
  moves as (
    select a.id, a.code, a.name, l.date, j.code as journal_code, m.id as entry_id, m.name as entry_name, m.ref, l.party_id, p.name as party_name,
           coalesce(nullif(l.name, ''), m.ref, m.name) as label, l.debit, l.credit, l.matching_ref, l.id as line_id
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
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
comment on function accounting.general_ledger(bigint, date, date, text) is '@action General ledger: per account, the opening balance at p_from (a first row with no entry) and every posted line from p_from to p_to with its journal, entry, partner and label, and the running balance (debit positive). p_account_code keeps the accounts whose code starts with it. Read-only.';

create or replace function accounting.partner_ledger(p_company_id bigint, p_from date, p_to date, p_kind accounting.ledger_side default 'receivable', p_party_id bigint default null)
returns table (party_id bigint, party_name text, date date, journal_code text, journal_entry_id bigint, entry_name text, ref text, label text, due_on date,
               debit numeric, credit numeric, balance numeric, matching_ref text, open_amount numeric, journal_line_id bigint)
language sql stable as $$
  with l as (
    select core.account_holder(l.party_id) as holder, l.*, m.name as entry_name, m.ref as entry_ref, j.code as journal_code
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.journal j on j.id = m.journal_id
      join accounting.account a on a.id = l.account_id and a.type = case p_kind when 'payable' then 'payable' else 'receivable' end
     where l.company_id = p_company_id and l.date <= p_to and (l.debit <> 0 or l.credit <> 0)),
  opening as (
    select holder, sum(debit - credit) as amount from l where date < p_from and (p_party_id is null or holder = core.account_holder(p_party_id))
     group by holder having sum(debit - credit) <> 0)
  select x.holder, p.name, x.date, x.journal_code, x.entry_id, x.entry_name, x.ref, x.label, x.due_on, x.debit, x.credit,
         coalesce((select o.amount from opening o where o.holder is not distinct from x.holder), 0)
           + sum(x.debit - x.credit) over (partition by x.holder order by x.sort, x.date, x.entry_name, x.line_id),
         x.matching_ref, x.open_amount, x.line_id
    from (select o.holder, p_from as date, null::text as journal_code, null::bigint as entry_id, null::text as entry_name, null::text as ref,
                 'Opening balance' as label, null::date as due_on, 0::numeric as debit, 0::numeric as credit, null::text as matching_ref,
                 null::numeric as open_amount, null::bigint as line_id, 0 as sort from opening o
          union all
          select l.holder, l.date, l.journal_code, l.journal_entry_id, l.entry_name, l.entry_ref, coalesce(nullif(l.name, ''), l.entry_ref, l.entry_name),
                 l.due_on, l.debit, l.credit, l.matching_ref, l.balance_due, l.id, 1
            from l where l.date >= p_from and (p_party_id is null or l.holder = core.account_holder(p_party_id))) x
    left join core.party p on p.id = x.holder
   order by p.name, x.holder, x.sort, x.date, x.entry_name, x.line_id
$$;
comment on function accounting.partner_ledger(bigint, date, date, accounting.ledger_side, bigint) is '@action Customer (p_kind receivable) or vendor (payable) statement: per partner (or only p_party_id), the opening balance at p_from (a first row with no entry) and every posted receivable or payable line to p_to, with its due date, matching code, the amount still open on it, and the running balance (debit positive). Read-only.';

create or replace function accounting.fec_text(p_text text) returns text language sql immutable as
$$ select nullif(btrim(regexp_replace(coalesce(p_text, ''), '[\t\r\n]+', ' ', 'g')), '') $$;
comment on function accounting.fec_text(text) is 'A text field of the French audit file: tabs and line breaks (the file''s separators) become spaces.';

create or replace function accounting.fec_siren(p_company_id bigint) returns text language sql stable as $$
  select coalesce(substring(regexp_replace(coalesce(p.company_registry, ''), '\D', '', 'g') from '^\d{9}'),
                  substring(upper(regexp_replace(coalesce(p.vat, ''), '\s', '', 'g')) from '^FR[0-9A-Z]{2}(\d{9})$'))
    from core.company c join core.party p on p.id = c.party_id where c.id = p_company_id
$$;
comment on function accounting.fec_siren(bigint) is 'The SIREN of a company (9 digits): from its registry number (SIRET or SIREN), else from its French VAT number.';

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
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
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
      join accounting.journal j on j.id = m.journal_id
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

create or replace function accounting.fec_checks(p_company_id bigint, p_from date, p_to date)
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

create or replace function accounting.fec_export(p_company_id bigint, p_from date, p_to date) returns jsonb language sql stable as $$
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
