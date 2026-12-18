-- Blocked invoices and a first-use race:
--   * accounting.journal_entry_blockers lists every reason a draft cannot be posted (field and how to fix it);
--     accounting.journal_entry_post refuses with the first of them, so a screen and the action always agree.
--     accounting.lock_date is the lock both use.
--   * core.request_role prepares profile roles one at a time: simultaneous first requests (after a change of field
--     permissions) no longer fail on concurrent grants.

create or replace function accounting.lock_date(p_company_id bigint, p_journal_type text) returns date language sql stable as $$
  select greatest(c.books_locked_until, case when p_journal_type = 'sale' then c.sales_locked_until end,
                  case when p_journal_type = 'purchase' then c.purchases_locked_until end)
    from core.company c where c.id = p_company_id
$$;
comment on function accounting.lock_date(bigint, text) is 'Last locked day for entries of a journal type in a company (books, plus sales or purchases); null when nothing is locked.';

create or replace function accounting.check_lock_date(p_company_id bigint, p_date date, p_journal_type text) returns void language plpgsql stable as $$
begin
  if p_date <= coalesce(accounting.lock_date(p_company_id, p_journal_type), '-infinity') then
    perform core.fail('period_locked', format('the accounting period containing %s is locked', p_date),
                      'Use a later accounting date or ask an accountant to change the lock date.');
  end if;
end $$;

create or replace function accounting.journal_entry_blockers(p_journal_entry_ids bigint[])
returns table (journal_entry_id bigint, code text, message text, hint text, field text) language sql stable as $$
  -- what stops each draft entry from being posted, in the order accounting.journal_entry_post checks it
  select x.id, x.code, x.message, x.hint, x.field from (
    select m.id, 1 as rank, 'party_required' as code, 'an invoice needs a party' as message,
           case when m.type like 'customer_%' then 'Choose the customer.' else 'Choose the vendor.' end as hint, 'party_id' as field
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.party_id is null
    union all
    select m.id, 2, 'negative_total', 'an invoice total cannot be negative', 'Create a credit note instead.', 'gross_total'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.gross_total < 0
    union all
    select m.id, 3, 'move_empty', 'the entry has no lines', 'Add at least one line.', 'lines'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft'
       and not exists (select 1 from accounting.journal_line l where l.journal_entry_id = m.id and l.kind not in ('section','note'))
    union all
    select m.id, 4, 'period_locked', format('the accounting period containing %s is locked', m.date),
           format('Use a date after %s, or ask an accountant to change the lock date.', accounting.lock_date(m.company_id, j.type)), 'date'
      from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.date <= coalesce(accounting.lock_date(m.company_id, j.type), '-infinity')
    union all
    select m.id, 5, 'entry_unbalanced', format('debits and credits differ by %s', sum(l.debit - l.credit)), 'Add or correct a line so the entry balances.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'entry' group by m.id having sum(l.debit - l.credit) <> 0
    union all
    select m.id, 6, 'account_inactive', format('the entry uses the archived account %s %s', min(a.code), min(a.name)),
           'Choose an active account on that line, or reactivate the account.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id join accounting.account a on a.id = l.account_id and not a.active
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' group by m.id
  ) x order by x.id, x.rank
$$;
comment on function accounting.journal_entry_blockers(bigint[]) is '@action Why draft entries, invoices or bills cannot be posted yet, each with the field to fix and how: no party, a negative total, no line, a locked period, unbalanced lines, an archived account. The same checks, in the same order, as accounting_journal_entry_post. One row per problem; none means the entry can be posted. Read-only.';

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
  update accounting.journal_entry set state = 'posted', name = v_name,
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

create or replace function core.request_role(p_fields jsonb default core.field_restrictions()) returns text language plpgsql as $$
-- the database role a request runs as: erp_api, or a profile role that also holds the restricted columns this user may use
declare v_read text[]; v_write text[]; v_name text; c record;
begin
  select array_agg(f.entity || '.' || f.field order by f.entity, f.field) filter (where f.r and not coalesce(p_fields -> f.entity -> 'hidden' ? f.field, false)),
         array_agg(f.entity || '.' || f.field order by f.entity, f.field) filter (where f.w and not coalesce(p_fields -> f.entity -> 'readonly' ? f.field, false))
    into v_read, v_write
    from (select entity, field, bool_or(not can_read) as r, bool_or(not (can_read and can_update)) as w
            from core.field_permission group by entity, field) f
   where to_regclass(f.entity) is not null;
  if v_read is null and v_write is null then return 'erp_api'; end if;
  v_name := 'erp_api_' || left(md5(current_database() || '|' || coalesce(v_read::text, '') || '|' || coalesce(v_write::text, '')), 16);
  if exists (select 1 from core.request_profile where name = v_name) then return v_name; end if;
  -- requests preparing profiles at the same time would grant columns of the same tables at once ("tuple concurrently
  -- updated"): one prepares its role while the others wait, then find theirs ready or prepare it in turn (rare: once per
  -- profile, after a change of field permissions)
  perform pg_advisory_xact_lock(hashtext('sorlean.request_role'));
  if exists (select 1 from core.request_profile where name = v_name) then return v_name; end if;
  if not exists (select 1 from pg_roles where rolname = v_name) then
    begin
      execute format('create role %I nologin in role erp_api', v_name);
    exception when duplicate_object then null;   -- created by a concurrent request
    end;
  end if;
  if exists (select 1 from pg_roles where rolname = 'erp_gateway') and not pg_has_role('erp_gateway', v_name, 'member') then
    execute format('grant %I to erp_gateway', v_name);
  end if;
  for c in select split_part(x, '.', 1) || '.' || split_part(x, '.', 2) as tbl, split_part(x, '.', 3) as col, 'SELECT' as priv from unnest(v_read) x
           union all
           select split_part(x, '.', 1) || '.' || split_part(x, '.', 2), split_part(x, '.', 3), p from unnest(v_write) x, unnest(array['INSERT', 'UPDATE']) p loop
    if c.priv <> 'SELECT' and (select relkind from pg_class where oid = c.tbl::regclass) <> 'r' then continue; end if;
    execute format('grant %s (%I) on %s to %I', c.priv, c.col, c.tbl::regclass, v_name);
  end loop;
  insert into core.request_profile (name) values (v_name) on conflict do nothing;
  return v_name;
end $$;
comment on function core.request_role(jsonb) is 'Gateway use (through core.begin_request): the database role to SET for this user. Profile roles are created on first use, so the schema owner needs CREATEROLE when field permissions are in use.';

