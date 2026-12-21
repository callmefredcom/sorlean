-- Hash-chained journals and first numbers (tests/36_hash_chain.sql, tests/concurrency.py):
--   * the end of each journal's chain is kept on the journal (last_integrity_hash, integrity_seq) and posting locks the
--     journal row, so every entry chains from the one posted before it, in posting order, one posting at a time;
--   * each entry records its position (integrity_seq) and the hash it chains from (previous_hash);
--   * accounting.integrity_hash computes an entry's hash, accounting.integrity_check verifies a journal's chain.
-- Entries hashed before this migration keep their hashes: they are placed in the chain in posting order, each with the
-- hash it was really computed from, and the chain goes on from the last one posted. accounting.integrity_check reports
-- any link between them that does not follow posting order.
-- And core.next_number: two transactions numbering the first document of a new sequence at once no longer collide
-- (the second waits for the first and takes the row it created).

alter table accounting.journal add column if not exists last_integrity_hash text,
                               add column if not exists integrity_seq bigint not null default 0;
alter table accounting.journal_entry add column if not exists integrity_seq bigint,
                                     add column if not exists previous_hash text;
comment on column accounting.journal.hash_chain is 'Chain posted entries with a SHA-256 hash (inalterability requirement in some countries). accounting.integrity_check verifies the chain.';
comment on column accounting.journal.last_integrity_hash is '[action-only] Hash of the last entry chained in this journal: the next one posted chains from it.';
comment on column accounting.journal.integrity_seq is '[action-only] How many entries the journal''s hash chain holds (the integrity_seq of the last one).';
comment on column accounting.journal_entry.integrity_hash is 'SHA-256 of the previous entry''s hash, the number, the date and every line (account:debit:credit), set when posted in a hash-chained journal.';
comment on column accounting.journal_entry.integrity_seq is '[action-only] Position of the entry in its journal''s hash chain (1 for the first), in posting order.';
comment on column accounting.journal_entry.previous_hash is '[action-only] Hash of the entry this one chains from (empty for the first of the chain).';

create function accounting.integrity_hash(p_journal_entry_id bigint, p_previous text, p_name text, p_date date) returns text language sql stable as $$
  select encode(digest(coalesce(p_previous, '') || p_name || p_date::text ||
         (select string_agg(account_id::text || ':' || debit::text || ':' || credit::text, '|' order by id) from accounting.journal_line where journal_entry_id = p_journal_entry_id),
         'sha256'), 'hex')
$$;
comment on function accounting.integrity_hash(bigint, text, text, date) is 'Hash of a journal entry in its journal''s chain: SHA-256 of the previous entry''s hash, the number, the date and every line (account:debit:credit, in line order).';

create or replace function accounting.journal_entry_post(p_journal_entry_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; j accounting.journal; v_diff numeric; v_prev text; v_hash text; v_seq bigint; v_name text; b record;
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
    -- the journal row holds the end of its chain: locking it makes every posting in the journal (invoices and credit
    -- notes alike) wait its turn, and each entry chains from the one posted before it, whatever their ids
    select last_integrity_hash, integrity_seq + 1 into v_prev, v_seq from accounting.journal where id = j.id for no key update;
    v_hash := accounting.integrity_hash(m.id, v_prev, v_name, m.date);
    update accounting.journal set last_integrity_hash = v_hash, integrity_seq = v_seq where id = j.id;
  end if;
  update accounting.journal_entry set state = 'posted', name = v_name, posted_at = now(),
         integrity_hash = v_hash, previous_hash = v_prev, integrity_seq = v_seq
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
  -- an accrual reverses itself on the day given (once: a reposted entry keeps the reversal it has)
  if m.reverse_on is not null and not exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state <> 'cancelled') then
    perform core.trust_begin(); perform accounting.journal_entry_reverse(m.id, m.reverse_on, 'automatic reversal', true); perform core.trust_end();
  end if;
  -- a monthly, quarterly or yearly entry repeats: it is the first copy of its recurring schedule (sql/22_assets_deferrals_budgets.sql)
  if m.posting_schedule in ('monthly', 'quarterly', 'yearly') and not exists (select 1 from accounting.recurring_entry where template_entry_id = m.id) then
    insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date, occurrences, last_entry_id)
    values (m.company_id, coalesce(nullif(m.ref, ''), v_name), m.id, m.posting_schedule, m.date, 1, m.id);
  end if;
  return v_name;
end $$;
comment on function accounting.journal_entry_post(bigint) is '@action Validate and post a draft journal entry, invoice or bill: checks balance and lock dates, assigns the document number, freezes the lines; an entry with reverse_on also gets its reversal posted on that date, and a monthly, quarterly or yearly posting_schedule creates its recurring schedule. Returns the number. [when state in (draft)]';

create or replace function accounting.integrity_check(p_journal_id bigint)
returns table (journal_entry_id bigint, integrity_seq bigint, name text, problem text, detail text) language sql stable as $$
  -- walks a hash-chained journal in chain order: every entry must chain from the one before it and still hash to what it was posted with
  with e as (
    select m.id, m.integrity_seq as seq, m.name, m.date, m.integrity_hash, m.previous_hash,
           lag(m.integrity_hash) over w as prior_hash, lag(m.integrity_seq) over w as prior_seq
      from accounting.journal_entry m
     where m.journal_id = p_journal_id and m.integrity_hash is not null
    window w as (order by m.integrity_seq nulls last, m.id))
  select x.* from (
    select e.id, e.seq, e.name, 'not_in_chain', 'the entry is hashed but has no position in the chain' from e where e.seq is null
    union all
    select e.id, e.seq, e.name, 'position_gap', format('position %s follows position %s', e.seq, coalesce(e.prior_seq, 0))
      from e where e.seq is not null and e.seq <> coalesce(e.prior_seq, 0) + 1
    union all
    select e.id, e.seq, e.name, 'broken_link', 'the entry does not chain from the entry before it'
      from e where e.seq is not null and e.previous_hash is distinct from e.prior_hash
    union all
    select e.id, e.seq, e.name, 'hash_mismatch', 'the number, date or lines changed after the entry was hashed'
      from e where e.integrity_hash is distinct from accounting.integrity_hash(e.id, e.previous_hash, e.name, e.date)
    union all
    select null::bigint, j.integrity_seq, j.name, 'chain_end', format('the journal''s chain ends at position %s, its last entry is at %s', j.integrity_seq, coalesce(t.seq, 0))
      from accounting.journal j left join lateral (select e.seq, e.integrity_hash from e where e.seq is not null order by e.seq desc limit 1) t on true
     where j.id = p_journal_id and (j.integrity_seq <> coalesce(t.seq, 0) or j.last_integrity_hash is distinct from t.integrity_hash)
  ) x(journal_entry_id, integrity_seq, name, problem, detail)
  order by x.integrity_seq nulls first, x.journal_entry_id
$$;
comment on function accounting.integrity_check(bigint) is '@action Verify the hash chain of a journal: one row per problem (an entry out of the chain, a gap, an entry not chained from the one before it, an entry whose number, date or lines changed after it was hashed, a journal whose chain end does not match its last entry). None means the chain is intact. Read-only.';

-- place the entries hashed so far in their journal's chain
do $$
declare j record; e record; v_seq bigint; v_last text; v_from text;
begin
  perform set_config('app.action', 'on', true);
  for j in select distinct journal_id as id from accounting.journal_entry where integrity_hash is not null and integrity_seq is null loop
    select integrity_seq, last_integrity_hash into v_seq, v_last from accounting.journal where id = j.id;
    for e in select id, name, date, integrity_hash, posted_at from accounting.journal_entry
              where journal_id = j.id and integrity_hash is not null and integrity_seq is null order by posted_at nulls first, id loop
      v_seq := v_seq + 1;
      -- the hash it was computed from: none (it started the chain), else an entry posted before it, usually the highest id
      v_from := null;
      if e.integrity_hash <> accounting.integrity_hash(e.id, null, e.name, e.date) then
        select p.integrity_hash into v_from from (
          select p.integrity_hash from accounting.journal_entry p
           where p.journal_id = j.id and p.id <> e.id and p.integrity_hash is not null
             and (p.posted_at is null or e.posted_at is null or p.posted_at <= e.posted_at)
           order by p.id desc limit 50) p
         where accounting.integrity_hash(e.id, p.integrity_hash, e.name, e.date) = e.integrity_hash limit 1;
      end if;
      update accounting.journal_entry set integrity_seq = v_seq, previous_hash = v_from where id = e.id;
      v_last := e.integrity_hash;
    end loop;
    update accounting.journal set integrity_seq = v_seq, last_integrity_hash = v_last where id = j.id;
  end loop;
  perform set_config('app.action', '', true);
end $$;

create or replace function core.next_number(p_code text, p_company_id bigint default core.company_id(), p_date date default current_date,
                                 p_default_prefix text default null, p_default_reset text default 'never')
returns text language plpgsql security definer set search_path = core, pg_temp as $$
declare s core.sequence; v_period text; n bigint;
begin
  select * into s from core.sequence
   where code = p_code and company_id is not distinct from p_company_id and period = ''
   for update;
  if not found then
    select * into s from core.sequence where code = p_code and company_id is null and period = '' for update;
  end if;
  if not found then
    -- first use: when two transactions create the sequence at once, the second waits for the first and takes its row
    insert into core.sequence (company_id, code, prefix, reset)
    values (p_company_id, p_code, coalesce(p_default_prefix, upper(left(split_part(p_code, '.', 2), 3)) || '/'), p_default_reset)
    on conflict (company_id, code, period) do nothing;
    select * into s from core.sequence
     where code = p_code and company_id is not distinct from p_company_id and period = ''
     for update;
  end if;
  v_period := case s.reset when 'yearly' then to_char(p_date, 'YYYY') when 'monthly' then to_char(p_date, 'YYYY-MM') else '' end;
  if v_period = '' then
    update core.sequence set next_number = next_number + 1 where id = s.id returning next_number - 1 into n;
  else
    insert into core.sequence as q (company_id, code, prefix, padding, reset, period, next_number)
    values (s.company_id, s.code, s.prefix, s.padding, s.reset, v_period, 2)
    on conflict (company_id, code, period) do update set next_number = q.next_number + 1
    returning q.next_number - 1 into n;
  end if;
  return replace(replace(replace(s.prefix, '{year}', to_char(p_date, 'YYYY')), '{yy}', to_char(p_date, 'YY')), '{month}', to_char(p_date, 'MM'))
         || lpad(n::text, s.padding, '0');
end $$;
comment on function core.next_number(text, bigint, date, text, text) is 'Returns the next gapless number for a sequence code, creating the sequence on first use. Locks the sequence row until commit.';
