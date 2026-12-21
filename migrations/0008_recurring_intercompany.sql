-- Recurring and auto-reversing entries, and intercompany (tests/33_recurring_intercompany.sql):
--   * accounting.journal_entry.reverse_on: posting an entry also posts its reversal on that date (accruals); an accrual
--     whose reversal is posted is not put back to draft.
--   * accounting.recurring_entry: a model entry, invoice or bill copied every month, quarter or year
--     (accounting.recurring_entry_generate, and the daily job accounting.recurring_entries).
--   * accounting.journal_entry.intercompany_entry_id and accounting.intercompany_mirror: a customer invoice to another
--     company of the group becomes a vendor bill there, when that company's setting intercompany_bills asks for it.
--   * accounting.intercompany_check, also counted in the closing checklist (accounting.fiscal_year_prepare_close).
--   * posting_schedule: the job posts due drafts one by one (accounting.posting_schedule_run): one that fails stays in
--     draft and emits accounting.journal_entry.posting_failed, which accountants are notified of; monthly, quarterly
--     and yearly now repeat, posting creates the entry's recurring schedule.

-- search_vector is the last column of a searchable table (core.apply_conventions recreates it after the migrations)
alter table accounting.journal_entry drop column if exists search_vector;
alter table accounting.journal_entry add column if not exists reverse_on date,
                                     add column if not exists intercompany_entry_id bigint references accounting.journal_entry;
alter table accounting.journal_entry drop constraint if exists journal_entry_reverse_on_check;
alter table accounting.journal_entry add constraint journal_entry_reverse_on_check check (reverse_on is null or (type = 'entry' and reverse_on > date));
comment on column accounting.journal_entry.posting_schedule is 'Post a draft automatically: at_date posts it on its date (the daily job accounting.posting_schedule); monthly, quarterly and yearly do the same and then repeat it, posting creates its recurring schedule (accounting.recurring_entry) with this entry as the model and first copy. no: posted by hand.';
comment on column accounting.journal_entry.reverse_on is 'Accrual: posting the entry also posts its reversal on this date (after the entry''s own date; manual entries only). [label: Reverse on]';
comment on column accounting.journal_entry.intercompany_entry_id is 'The customer invoice or credit note of another company of the group this vendor bill or credit note mirrors (accounting.intercompany_mirror). [label: Intercompany invoice]';


create table if not exists accounting.recurring_entry (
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
  if m.reverse_on is not null and exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted') then
    perform core.fail('reversal_posted', 'the entry''s automatic reversal is posted',
                      format('Reset and cancel its reversal %s first, or reverse the entry instead.',
                             (select name from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted' limit 1)));
  end if;
  delete from accounting.analytic_entry where journal_line_id in (select id from accounting.journal_line where journal_entry_id = m.id);
  update accounting.journal_entry set state = 'draft', posted_at = null where id = m.id;
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = m.id;
end $$;
comment on function accounting.journal_entry_reset_to_draft(bigint) is '@action Put a posted or cancelled entry back to draft so it can be corrected. Refused when reconciled, locked or hash-chained. [when state in (posted, cancelled); payment_status in (not_paid)]';

create or replace function accounting.fiscal_year_prepare_close(p_fiscal_year_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare fy accounting.fiscal_year; v_drafts int; v_open_lines int;
begin
  perform core.require_row('accounting.fiscal_year', p_fiscal_year_id, 'write');
  select * into fy from accounting.fiscal_year where id = p_fiscal_year_id for update;
  if fy.state = 'closed' then perform core.fail('fiscal_year_closed', format('fiscal year %s is already closed', fy.name), 'Reopen it first.'); end if;
  update accounting.fiscal_year set state = 'closing' where id = fy.id;
  select count(*) into v_drafts from accounting.journal_entry where company_id = fy.company_id and state = 'draft' and date between fy.starts_on and fy.ends_on;
  select count(*) into v_open_lines from accounting.bank_statement_line where company_id = fy.company_id and not is_reconciled and date between fy.starts_on and fy.ends_on;
  return jsonb_build_object('fiscal_year_id', fy.id, 'state', 'closing', 'draft_entries', v_drafts, 'unreconciled_statement_lines', v_open_lines,
                            'result', accounting.period_result(fy.company_id, fy.starts_on, fy.ends_on),
                            'previous_years_open', (select count(*) from accounting.fiscal_year where company_id = fy.company_id and ends_on < fy.starts_on and state <> 'closed'),
                            'intercompany_differences', (select count(*) from accounting.intercompany_check(accounting.group_root(fy.company_id), fy.ends_on) x
                                                          where fy.company_id in (x.company_id, x.counterpart_id) and (x.difference <> 0 or x.draft_mirrors > 0)));
end $$;
comment on function accounting.fiscal_year_prepare_close(bigint) is '@action Mark a fiscal year as being closed (year-end adjustments in progress) and return the checklist: draft entries and unreconciled bank statement lines in the year, open earlier years, intercompany balances that do not agree with another group company (accounting.intercompany_check), and the result so far. Nothing is locked yet. [when state in (open, closing)]';

create or replace function accounting.recurring_date(p_start date, p_frequency text, p_n int) returns date language sql immutable as $$
  -- counted from the start each time, so a schedule starting on the 31st keeps month ends (31 Jan, 28 Feb, 31 Mar ...)
  select (p_start + p_n * case p_frequency when 'quarterly' then interval '3 months' when 'yearly' then interval '1 year' else interval '1 month' end)::date
$$;
comment on function accounting.recurring_date(date, text, int) is 'Date of copy p_n (0 = the first) of a schedule.';

create or replace function accounting.recurring_entry_before() returns trigger language plpgsql as $$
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

drop trigger if exists recurring_entry_before on accounting.recurring_entry;
create trigger recurring_entry_before before insert or update on accounting.recurring_entry for each row execute function accounting.recurring_entry_before();

create or replace function accounting.recurring_entry_generate(p_recurring_entry_id bigint, p_up_to date default current_date) returns int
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

create or replace function accounting.recurring_entry_run_due() returns int language plpgsql as $$
declare r bigint; n int := 0;
begin
  for r in select id from accounting.recurring_entry where active and next_date <= current_date order by next_date, id loop
    perform core.trust_begin(); n := n + accounting.recurring_entry_generate(r); perform core.trust_end();
  end loop;
  return n;
end $$;
comment on function accounting.recurring_entry_run_due() is 'Job: makes the copies due of every active recurring entry. Returns the number of copies made.';

insert into core.job (name, command, schedule) values ('accounting.recurring_entries', 'select accounting.recurring_entry_run_due()', '1 day') on conflict (name) do nothing;

create or replace function accounting.posting_schedule_run() returns int language plpgsql as $$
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
update core.job set command = 'select accounting.posting_schedule_run()' where name = 'accounting.posting_schedule';
insert into core.notification_rule (role_id, topic_pattern)
select id, 'accounting.journal_entry.posting_failed' from core.role where code = 'accountant'
on conflict do nothing;

create or replace function accounting.group_root(p_company_id bigint) returns bigint language sql stable as $$
  with recursive up as (
    select c.id, c.parent_id, 0 as depth from core.company c where c.id = p_company_id
    union all
    select c.id, c.parent_id, up.depth + 1 from core.company c join up on c.id = up.parent_id where up.depth < 50)
  select id from up order by depth desc limit 1
$$;
comment on function accounting.group_root(bigint) is 'The top parent company of a company''s group (the company itself when it has no parent).';

create or replace function accounting.intercompany_mirror(p_journal_entry_id bigint, p_payload jsonb default '{}') returns bigint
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

insert into core.hook (topic, handler) values ('accounting.journal_entry.posted', 'accounting.intercompany_mirror') on conflict do nothing;

create or replace function accounting.intercompany_check(p_parent_company_id bigint, p_as_of date default current_date)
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

insert into core.setting_definition (key, data_type, description) values
 ('intercompany_bills', 'text', 'Customer invoices from another company of the group become vendor bills in this company (accounting.intercompany_mirror): draft, post, or unset (off).')
on conflict do nothing;

-- customers and visitors never see which staff member created or changed a schedule (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, 'accounting.recurring_entry', f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'accounting' cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;
