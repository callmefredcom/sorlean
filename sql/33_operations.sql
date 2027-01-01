-- =====================================================================
-- Operations: the invariants every business must keep, whatever happened (concurrent requests, retries, failed
-- actions, upgrades). Tests run core.check_invariants() after contention and failure; operators run it after a
-- restore or an upgrade; the daily job core.check_invariants runs it for every company and core.ops_status reports
-- what it found.
-- =====================================================================

create function accounting.stock_valuation_check(p_company_id bigint, p_as_of date default null)
returns table (account_id bigint, account_code text, ledger numeric, subledger numeric, difference numeric) language sql stable as $$
  -- the stock accounts of perpetual categories against the valuation subledger (inventory.valuation_layer)
  with sub as (
    select inventory.stock_account(x.variant_id, p_company_id, 'valuation') as account_id, sum(x.value) as value
      from (select y.variant_id, sum(y.value) as value from inventory.valuation_layer y
             where y.company_id = p_company_id and (p_as_of is null or y.date <= p_as_of) group by y.variant_id) x
      join catalog.variant v on v.id = x.variant_id join catalog.product p on p.id = v.product_id
      join catalog.category c on c.id = p.category_id and c.valuation = 'perpetual'
     group by 1),
  acc as (
    select stock_valuation_account_id as id from accounting.category_account where company_id = p_company_id and stock_valuation_account_id is not null
    union select accounting.setting_id(p_company_id, 'stock_valuation_account_id')
    union select account_id from sub)
  select a.id, a.code, coalesce(g.value, 0), coalesce(s.value, 0), coalesce(g.value, 0) - coalesce(s.value, 0)
    from accounting.account a
    left join sub s on s.account_id = a.id
    left join lateral (select sum(l.debit - l.credit) as value from accounting.journal_line l
                         join accounting.journal_entry e on e.id = l.journal_entry_id and e.state = 'posted'
                        where l.account_id = a.id and (p_as_of is null or l.date <= p_as_of)) g on true
   where a.id in (select id from acc) and a.company_id = p_company_id
   order by a.code
$$;
comment on function accounting.stock_valuation_check(bigint, date) is '@action Stock valuation against the ledger (perpetual valuation), per stock account at a date (default: today): the balance of the account, the value of stock in the valuation subledger, and the difference, which must be zero. Run it before closing a period. Read-only.';

-- the rows attached to a record (core.purge_links deletes them with it): one row per link whose record is gone
create function core.dangling_references() returns table (check_name text, company_id bigint, entity text, entity_id bigint, detail text)
language plpgsql stable as $$
declare t record; e record; v_company text; v_id text;
begin
  for t in select x.tbl,
                  exists (select 1 from pg_attribute a where a.attrelid = x.tbl::regclass and a.attname = 'company_id' and not a.attisdropped) as has_company,
                  exists (select 1 from pg_attribute a where a.attrelid = x.tbl::regclass and a.attname = 'id' and not a.attisdropped) as has_id
             from unnest(array['comms.message', 'comms.follower', 'comms.activity', 'comms.rating', 'core.attachment', 'core.tagging', 'core.translation']) x(tbl) loop
    v_company := case when t.has_company then 'r.company_id' else 'null::bigint' end;
    v_id := case when t.has_id then 'r.id' else 'null::bigint' end;
    for e in execute format('select distinct entity from %s r where entity is not null and entity_id is not null', t.tbl::regclass) loop
      if to_regclass(e.entity) is null then
        return query execute format('select ''dangling_reference''::text, %s, %L::text, %s, format(''%%s %%s: no such table'', r.entity, r.entity_id) from %s r where r.entity = %L',
                                    v_company, t.tbl, v_id, t.tbl::regclass, e.entity);
      else
        return query execute format('select ''dangling_reference''::text, %s, %L::text, %s, format(''%%s %%s no longer exists'', r.entity, r.entity_id) from %s r'
                                    ' where r.entity = %L and not exists (select 1 from %s x where x.id = r.entity_id)',
                                    v_company, t.tbl, v_id, t.tbl::regclass, e.entity, e.entity::regclass);
      end if;
    end loop;
  end loop;
end $$;
comment on function core.dangling_references() is 'core.check_invariants: the notes, followers, activities, ratings, attachments, tags and translations whose record no longer exists, one row each (dangling_reference). Read-only.';

create function core.check_invariants() returns table (check_name text, company_id bigint, entity text, entity_id bigint, detail text)
language sql stable as $$
  -- 1. every posted entry balances
  select 'entry_unbalanced', m.company_id, 'accounting.journal_entry', m.id, format('%s: debits - credits = %s', m.name, sum(l.debit - l.credit))
    from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id
   where m.state = 'posted' group by m.id having sum(l.debit - l.credit) <> 0
  union all
  -- 2. a line never has more left to settle than it carries, nor the opposite sign (over-reconciled)
  select 'over_reconciled', l.company_id, 'accounting.journal_line', l.id, format('balance %s, still due %s', l.debit - l.credit, l.balance_due)
    from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.balance_due <> 0 and (sign(l.balance_due) <> sign(l.debit - l.credit) or abs(l.balance_due) > abs(l.debit - l.credit))
  union all
  -- 3. a fully matched group has nothing left due
  select 'matched_but_due', l.company_id, 'accounting.journal_line', l.id, format('matching %s but %s still due', l.matching_ref, l.balance_due)
    from accounting.journal_line l where l.matching_ref is not null and l.balance_due <> 0
  union all
  -- 4. stock on hand is the sum of the stock movements done
  select 'stock_drift', coalesce(s.company_id, n.company_id), 'inventory.stock_level', s.id,
         format('variant %s at location %s: on hand %s, movements say %s', coalesce(s.variant_id, n.variant_id), coalesce(s.location_id, n.location_id),
                coalesce(s.quantity, 0), coalesce(n.qty, 0))
    from (select q.*, coalesce(q.lot_id, 0) as k_lot, coalesce(q.package_id, 0) as k_pack, coalesce(q.owner_id, 0) as k_owner
            from inventory.stock_level q) s
    full join (select x.company_id, x.variant_id, x.location_id, coalesce(x.lot_id, 0) as k_lot, coalesce(x.package_id, 0) as k_pack,
                      coalesce(x.owner_id, 0) as k_owner, sum(x.qty) as qty
                 from (select ml.company_id, ml.variant_id, ml.source_location_id as location_id, ml.lot_id, ml.package_id, ml.owner_id, -ml.quantity as qty
                         from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state = 'done'
                       union all
                       select ml.company_id, ml.variant_id, ml.dest_location_id, ml.lot_id, coalesce(ml.result_package_id, ml.package_id), ml.owner_id, ml.quantity
                         from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state = 'done') x
                 join inventory.location lo on lo.id = x.location_id and lo.kind in ('internal', 'transit')
                 join catalog.variant v on v.id = x.variant_id join catalog.product p on p.id = v.product_id and p.is_stocked
                group by 1, 2, 3, 4, 5, 6) n
      on n.variant_id = s.variant_id and n.location_id = s.location_id and n.k_lot = s.k_lot and n.k_pack = s.k_pack and n.k_owner = s.k_owner
   where coalesce(s.quantity, 0) <> coalesce(n.qty, 0)
  union all
  -- 5. what is reserved is what open movements hold
  select 'reservation_drift', coalesce(s.company_id, r.company_id), 'inventory.stock_level', s.id,
         format('variant %s at location %s: reserved %s, open movements hold %s', coalesce(s.variant_id, r.variant_id), coalesce(s.location_id, r.location_id),
                coalesce(s.reserved_qty, 0), coalesce(r.qty, 0))
    from (select q.*, coalesce(q.lot_id, 0) as k_lot, coalesce(q.package_id, 0) as k_pack, coalesce(q.owner_id, 0) as k_owner
            from inventory.stock_level q) s
    full join (select ml.company_id, ml.variant_id, ml.source_location_id as location_id, coalesce(ml.lot_id, 0) as k_lot, coalesce(ml.package_id, 0) as k_pack,
                      coalesce(ml.owner_id, 0) as k_owner, sum(ml.quantity) as qty
                 from inventory.movement_line ml join inventory.movement m on m.id = ml.movement_id and m.state not in ('done', 'cancelled')
                where ml.is_reserved group by 1, 2, 3, 4, 5, 6) r
      on r.variant_id = s.variant_id and r.location_id = s.location_id and r.k_lot = s.k_lot and r.k_pack = s.k_pack and r.k_owner = s.k_owner
   where coalesce(s.reserved_qty, 0) <> coalesce(r.qty, 0)
  union all
  -- 6. a done transfer has nothing left to move
  select 'transfer_half_done', t.company_id, 'inventory.transfer', t.id, format('%s is done but %s of its movements are not', t.name, count(*))
    from inventory.transfer t join inventory.movement m on m.transfer_id = t.id and m.state not in ('done', 'cancelled')
   where t.state = 'done' group by t.id
  union all
  -- 7. a cancelled order ships nothing more
  select 'order_open_moves', o.company_id, 'sales.sales_order', o.id, format('%s is cancelled but movement %s is %s', o.name, m.id, m.state)
    from sales.sales_order o join inventory.transfer t on t.group_key = 'sales.sales_order:' || o.id
    join inventory.movement m on m.transfer_id = t.id and m.state not in ('done', 'cancelled')
   where o.state = 'cancelled'
  union all
  -- 8. perpetual stock: the stock accounts hold what the valuation subledger says
  select 'stock_value_drift', c.id, 'accounting.account', x.account_id, format('%s: ledger %s, stock valuation %s', x.account_code, x.ledger, x.subledger)
    from core.company c cross join lateral accounting.stock_valuation_check(c.id) x
   where x.difference <> 0
  union all
  -- 9. a credit transfer on its way pays only accounts a second person confirmed (the export refuses one; this catches a
  --    file already out, and any later path that forgets the check)
  select 'batch_pays_unconfirmed', b.company_id, 'accounting.payment_batch', b.id,
         format('%s is %s but line %s pays %s, no longer a confirmed account of %s', b.name, b.state, l.id, l.iban, l.party_name)
    from accounting.payment_batch b cross join lateral accounting.payment_batch_unconfirmed(b.id) l
   where b.kind = 'credit_transfer' and b.state in ('draft', 'exported', 'sent')
  union all
  -- 10. a note, follower, activity, rating, attachment, tag or translation hangs on a record that exists (no foreign key
  --     can say so: the record is named by entity and entity_id)
  select * from core.dangling_references()
  union all
  -- 11. a production order that is done or cancelled has consumed or released every component and received its product
  select 'production_closed_open_moves', o.company_id, 'mfg.production_order', o.id, format('%s is %s but movement %s is %s', o.name, o.state, m.id, m.state)
    from mfg.production_order o
    join inventory.movement m on (m.production_id = o.id or m.consumed_in_production_id = o.id) and m.state not in ('done', 'cancelled')
   where o.state in ('done', 'cancelled')
  union all
  -- 12. ... and no work order of it is still to do
  select 'production_closed_open_work', o.company_id, 'mfg.production_order', o.id, format('%s is %s but work order %s is %s', o.name, o.state, w.id, w.state)
    from mfg.production_order o join mfg.work_order w on w.production_id = o.id and w.state in ('pending', 'ready', 'in_progress')
   where o.state in ('done', 'cancelled')
  union all
  -- 13. no time runs on a work order that is finished
  select 'work_order_time_running', o.company_id, 'mfg.time_log', t.id, format('time still running on work order %s of %s, which is %s', w.id, o.name, w.state)
    from mfg.time_log t join mfg.work_order w on w.id = t.work_order_id and w.state in ('done', 'cancelled')
    join mfg.production_order o on o.id = w.production_id
   where t.ended_at is null
  union all
  -- 14. a posted payroll run has its posted entry
  select 'payroll_entry_missing', r.company_id, 'accounting.payroll_run', r.id, format('%s is posted but its entry %s is %s', r.name, r.journal_entry_id, coalesce(e.state, 'missing'))
    from accounting.payroll_run r left join accounting.journal_entry e on e.id = r.journal_entry_id
   where r.state = 'posted' and (e.id is null or e.state <> 'posted')
  union all
  -- 15. ... and that entry costs the company what the payroll lines say (gross pay plus employer contributions)
  select 'payroll_entry_mismatch', r.company_id, 'accounting.payroll_run', r.id, format('%s: entry %s debits %s, the lines cost %s', r.name, e.name, x.debit, x.cost)
    from accounting.payroll_run r join accounting.journal_entry e on e.id = r.journal_entry_id and e.state = 'posted'
    cross join lateral (select (select sum(l.debit) from accounting.journal_line l where l.journal_entry_id = e.id) as debit,
                               (select sum(p.gross + p.employer_contributions) from accounting.payroll_line p where p.payroll_run_id = r.id) as cost) x
   where r.state = 'posted' and x.debit <> x.cost
     and not exists (select 1 from accounting.payroll_line p where p.payroll_run_id = r.id and (p.gross < 0 or p.employer_contributions < 0))
  union all
  -- 16. a posted or paid expense has its posted entry
  select 'expense_entry_missing', x.company_id, 'hr.expense', x.id, format('%s is %s but its entry %s is %s', x.name, x.state, x.journal_entry_id, coalesce(e.state, 'missing'))
    from hr.expense x left join accounting.journal_entry e on e.id = x.journal_entry_id
   where x.state in ('posted', 'paid') and (e.id is null or e.state <> 'posted')
$$;
comment on function core.check_invariants() is '@action Check the invariants no business state may break: posted entries balance, no line is reconciled beyond its amount, matched groups are settled, stock on hand equals the stock movements done, reservations equal what open movements hold, done transfers have nothing left to move, cancelled orders ship nothing, perpetual stock accounts equal the stock valuation, a credit transfer on its way pays only confirmed accounts, every note, follower, activity, rating, attachment, tag and translation hangs on a record that exists, a done or cancelled production order has no open movement, work order or running time, a posted payroll run and a posted or paid expense have their posted entry, and the payroll entry costs what its lines say. Returns one row per violation (none: all is well), limited to the rows you may see. Read-only.';

-- the daily check: what it finds becomes an event per company, so webhooks hear of it and core.ops_status remembers it
create function core.invariants_report() returns int language plpgsql as $$
declare r record; v_total int := 0; v_job bigint;
begin
  perform core.require('core', 'admin');
  select id into v_job from core.job where name = 'core.check_invariants';
  for r in select v.company_id, sum(v.n)::int as n, jsonb_object_agg(v.check_name, v.n) as checks
             from (select i.company_id, i.check_name, count(*) as n from core.check_invariants() i group by 1, 2) v
            group by v.company_id loop
    v_total := v_total + r.n;
    -- violations on rows of no company (shared rows, links that carry none) are the platform's: reported on the job itself
    perform core.emit('core.invariants.violated', case when r.company_id is null then 'core.job' else 'core.company' end,
                      coalesce(r.company_id, v_job), jsonb_build_object('violations', r.n, 'checks', r.checks), r.company_id);
  end loop;
  return v_total;
end $$;
comment on function core.invariants_report() is 'The daily job core.check_invariants: runs core.check_invariants() over every company and emits core.invariants.violated for each company whose invariants are broken (payload: violations, checks by name; violations on rows of no company are reported on the job itself). core.ops_status shows what the last run found. Returns the number of violations.';
insert into core.job (name, command, schedule) values ('core.check_invariants', 'select core.invariants_report()', '1 day');

-- =====================================================================
-- Webhook delivery: a queue filled in the transaction that emits the event (core.emit), emptied by the worker
-- (server/worker.py) on the owner connection. At least once: a receiver deduplicates by X-Sorlean-Event-Id.
-- =====================================================================
create table core.webhook_delivery (
  like core._base including all,
  webhook_id      bigint not null references core.webhook on delete cascade,
  event_id        bigint not null references core.event on delete cascade,
  company_id      bigint references core.company,
  status          text not null default 'pending' check (status in ('pending','delivering','delivered','dead')),
  attempts        int not null default 0,
  next_attempt_at timestamptz not null default now(),
  delivered_at    timestamptz,
  last_status_code int,
  last_error      text,
  history         jsonb not null default '[]',
  unique (webhook_id, event_id)
);
comment on table core.webhook_delivery is 'One event to send to one webhook, with its attempts. pending (waiting for its next attempt) -> delivering (a worker holds it until next_attempt_at) -> delivered, or dead after the last attempt. Replay with core.webhook_replay or core.webhook_delivery_retry.';
comment on column core.webhook_delivery.status is 'pending, delivering, delivered or dead (server set).';
comment on column core.webhook_delivery.attempts is 'Attempts made so far (server set); a delivery is dead after 10.';
comment on column core.webhook_delivery.next_attempt_at is 'When it is tried next; while delivering, when the worker''s hold on it lapses (server set).';
comment on column core.webhook_delivery.last_status_code is 'HTTP status of the last attempt; empty when the endpoint could not be reached (server set).';
comment on column core.webhook_delivery.history is 'The last 20 attempts: [{at, attempt, status_code, error, ms}] (server set).';
comment on column core.webhook_delivery.webhook_id is 'Webhook the event is delivered to.';
comment on column core.webhook_delivery.event_id is 'Event delivered.';
comment on column core.webhook_delivery.company_id is 'Company of the event, so the delivery is seen with that company''s rows.';
comment on column core.webhook_delivery.delivered_at is 'When the endpoint accepted it (a 2xx answer); NULL until then.';
comment on column core.webhook_delivery.last_error is 'Error of the last attempt (connection failure, or the first 500 characters of the response); empty after a success.';
create index on core.webhook_delivery (next_attempt_at) where status in ('pending', 'delivering');
create index on core.webhook_delivery (webhook_id, status);

create function core.webhook_enqueue(p_event_id bigint, p_topic text, p_company_id bigint) returns void language sql as $$
  insert into core.webhook_delivery (webhook_id, event_id, company_id)
  select w.id, p_event_id, p_company_id from core.webhook w
   where w.active and p_topic like w.topic_pattern and (w.company_id is null or w.company_id = p_company_id)
$$;
comment on function core.webhook_enqueue(bigint, text, bigint) is 'core.emit: queue an event for every active webhook of its company whose pattern matches.';

create function core.webhook_claim(p_limit int default 20, p_hold interval default '2 minutes')
returns table (delivery_id bigint, url text, secret text, headers jsonb, attempt int, body jsonb) language plpgsql as $$
begin
  -- due deliveries, plus those a worker took and never reported on (its hold has lapsed); other workers skip the locked ones
  return query
  with due as (
    select d.id from core.webhook_delivery d join core.webhook w on w.id = d.webhook_id and w.active
     where d.status in ('pending', 'delivering') and d.next_attempt_at <= now()
     order by d.next_attempt_at, d.id limit p_limit for update of d skip locked),
  taken as (
    update core.webhook_delivery d set status = 'delivering', attempts = d.attempts + 1, next_attempt_at = now() + p_hold
      from due where d.id = due.id returning d.id, d.webhook_id, d.event_id, d.attempts)
  select t.id, w.url, w.secret, w.headers, t.attempts,
         jsonb_build_object('id', e.id, 'topic', e.topic, 'entity', e.entity, 'entity_id', e.entity_id, 'company_id', e.company_id,
                            'occurred_at', e.occurred_at, 'payload', e.payload)
    from taken t join core.webhook w on w.id = t.webhook_id join core.event e on e.id = t.event_id
   order by t.id;
end $$;
comment on function core.webhook_claim(integer, interval) is 'Worker use: take up to p_limit due deliveries for p_hold, with what to send. Safe with several workers.';

create function core.webhook_result(p_delivery_id bigint, p_status_code int, p_error text default null, p_ms int default null)
returns text language plpgsql as $$
declare d core.webhook_delivery; v_ok boolean := p_status_code between 200 and 299; v_status text;
begin
  select * into d from core.webhook_delivery where id = p_delivery_id for update;
  if not found or d.status <> 'delivering' then return null; end if;   -- its hold lapsed and another worker took it
  v_status := case when v_ok then 'delivered' when d.attempts >= 10 then 'dead' else 'pending' end;
  update core.webhook_delivery set status = v_status,
         delivered_at = case when v_ok then now() end,
         -- 1, 2, 4 ... minutes between attempts, at most 6 hours: ten attempts span about eight and a half hours
         next_attempt_at = case when v_status = 'pending' then now() + least(interval '1 minute' * power(2, d.attempts - 1), interval '6 hours') else now() end,
         last_status_code = p_status_code, last_error = left(p_error, 500),
         history = (jsonb_build_array(jsonb_build_object('at', now(), 'attempt', d.attempts, 'status_code', p_status_code, 'error', left(p_error, 200), 'ms', p_ms))
                    || d.history) - 20
   where id = d.id;
  update core.webhook set failure_count = case when v_ok then 0 else failure_count + 1 end,
         last_event_id = case when v_ok then greatest(last_event_id, d.event_id) else last_event_id end
   where id = d.webhook_id;
  return v_status;
end $$;
comment on function core.webhook_result(bigint, integer, text, integer) is 'Worker use: record an attempt. 2xx: delivered; otherwise pending again with exponential backoff, or dead after the tenth attempt. Returns the new status, or null when the worker no longer held the delivery.';

create function core.webhook_replay(p_webhook_id bigint, p_from_event_id bigint default null, p_to_event_id bigint default null)
returns int language plpgsql set app.action = 'on' as $$
declare w core.webhook; n int;
begin
  perform core.require_row('core.webhook', p_webhook_id, 'write');
  select * into w from core.webhook where id = p_webhook_id;
  if p_from_event_id is null and p_to_event_id is null then   -- what gave up: send it again
    update core.webhook_delivery set status = 'pending', attempts = 0, next_attempt_at = now() where webhook_id = w.id and status = 'dead';
  else   -- a range of events, delivered or not, or older than the webhook itself
    insert into core.webhook_delivery as d (webhook_id, event_id, company_id)
    select w.id, e.id, e.company_id from core.event e
     where e.id between coalesce(p_from_event_id, 0) and coalesce(p_to_event_id, 9223372036854775807)
       and e.topic like w.topic_pattern and (w.company_id is null or e.company_id = w.company_id)
    on conflict (webhook_id, event_id) do update set status = 'pending', attempts = 0, next_attempt_at = now() where d.status <> 'delivering';
  end if;
  get diagnostics n = row_count;
  return n;
end $$;
comment on function core.webhook_replay(bigint, bigint, bigint) is '@action Send events to a webhook again. Without a range: every dead delivery (after the endpoint is fixed). With p_from_event_id / p_to_event_id: every matching event in the range, delivered or not, including events from before the webhook existed (to rebuild a receiver). Receivers deduplicate by X-Sorlean-Event-Id. Returns the number of deliveries queued.';

create function core.webhook_delivery_retry(p_delivery_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.webhook_delivery', p_delivery_id, 'write');
  update core.webhook_delivery set status = 'pending', attempts = 0, next_attempt_at = now() where id = p_delivery_id and status <> 'delivering';
end $$;
comment on function core.webhook_delivery_retry(bigint) is '@action Try one delivery again now, from its first attempt. [when status in (pending, delivered, dead)]';

-- =====================================================================
-- E-mail delivery: the worker claims queued e-mails (state sending), hands them to the provider and records the
-- outcome. Not retried by itself: an e-mail left in sending may have reached the provider, so an operator decides.
-- =====================================================================
create function comms.mail_claim(p_limit int default 20) returns table (delivery_id bigint, address text, subject text, body text, body_format text,
  mail_from text, smtp_host text, smtp_port int, smtp_user text, smtp_security text, smtp_variable text)
language plpgsql as $$
begin
  -- reserved domains (RFC 2606: .example, .test, .invalid, .localhost; the demo's addresses) have no mailbox: cancelled
  update comms.delivery d set state = 'cancelled', failure_reason = 'reserved domain (RFC 2606): no mailbox, not sent'
   where d.channel = 'email' and d.state = 'queued' and d.scheduled_at <= now()
     and lower(coalesce(d.address, (select p.email::text from core.party p where p.id = d.party_id))) ~ '\.(example|test|invalid|localhost)\.?$';
  return query
  with due as (
    select d.id from comms.delivery d
     where d.channel = 'email' and d.state = 'queued' and d.scheduled_at <= now()
     order by d.scheduled_at, d.id limit p_limit for update skip locked),
  taken as (update comms.delivery d set state = 'sending' from due where d.id = due.id returning d.id, d.message_id, d.party_id, d.address, d.server_id)
  -- the delivery's own mail server when it is one that sends (outgoing smtp, active, password variable named);
  -- the smtp columns stay NULL for the installation's own account
  select t.id, coalesce(t.address, p.email::text), m.subject, m.body, m.body_format,
         case when s.id is not null then m.author_email::text end, s.host, case when s.id is not null then coalesce(s.port, case s.encryption when 'ssl' then 465 else 587 end) end,
         s.username, s.encryption, s.secret_variable
    from taken t left join comms.message m on m.id = t.message_id left join core.party p on p.id = t.party_id
    left join comms.mail_server s on s.id = t.server_id and s.active and s.direction = 'outgoing' and s.protocol = 'smtp'
                                 and s.secret_variable is not null and s.host is not null
   order by t.id;
end $$;
comment on function comms.mail_claim(integer) is 'Worker use: take up to p_limit queued e-mails (state sending) with their address and content, and the mail server to send through when the delivery names one that sends (smtp_* and mail_from; NULL = the installation''s own account). E-mails to reserved domains (.example, .test, .invalid, .localhost) are cancelled instead: they have no mailbox.';

create function comms.mail_result(p_delivery_id bigint, p_provider_ref text, p_error text default null) returns void language sql as $$
  update comms.delivery set state = case when p_error is null then 'sent' else 'failed' end,
         sent_at = case when p_error is null then now() end, provider_ref = p_provider_ref, failure_reason = left(p_error, 500)
   where id = p_delivery_id and state = 'sending'
$$;
comment on function comms.mail_result(bigint, text, text) is 'Worker use: the provider accepted the e-mail (sent, with its reference) or refused it (failed, with the reason).';

create function comms.delivery_retry(p_delivery_ids bigint[]) returns int language plpgsql set app.action = 'on' as $$
declare n int;
begin
  perform core.require_row('comms.delivery', x, 'write') from unnest(p_delivery_ids) x;
  update comms.delivery set state = 'queued', scheduled_at = now(), failure_reason = null
   where id = any(p_delivery_ids) and channel = 'email' and state in ('failed', 'sending');
  get diagnostics n = row_count;
  return n;
end $$;
comment on function comms.delivery_retry(bigint[]) is '@action Queue failed e-mails again, or e-mails stuck in sending after a worker stopped. A failed e-mail was refused by the provider and is safe to retry; one in sending may already have been sent: check the provider''s log first. Returns the number queued.';

-- =====================================================================
-- What an operator needs to know: queues, failures, and whether retrying is safe
-- =====================================================================
create function core.ops_status(p_with_invariants boolean default false) returns jsonb language plpgsql stable as $$
declare v jsonb; v_problems jsonb := '[]'; r record;
begin
  perform core.require('core', 'admin');
  select jsonb_build_object(
           'pending', count(*) filter (where status in ('pending', 'delivering')),
           'retrying', count(*) filter (where status = 'pending' and attempts > 0),
           'dead', count(*) filter (where status = 'dead'),
           'oldest_pending_seconds', floor(extract(epoch from now() - min(created_at) filter (where status in ('pending', 'delivering')))))
    into v from core.webhook_delivery;
  v := jsonb_build_object('checked_at', now(), 'webhooks', v);
  v := v || jsonb_build_object('mail', (select jsonb_build_object(
           'queued', count(*) filter (where state = 'queued'),
           'sending_stuck', count(*) filter (where state = 'sending' and updated_at < now() - interval '10 minutes'),
           'failed', count(*) filter (where state = 'failed'),
           'oldest_queued_seconds', floor(extract(epoch from now() - min(scheduled_at) filter (where state = 'queued'))))
         from comms.delivery where channel = 'email'));
  v := v || jsonb_build_object('jobs', (select jsonb_build_object(
           'failed', coalesce(jsonb_agg(jsonb_build_object('name', name, 'last_run_at', last_run_at, 'last_error', last_error)) filter (where last_status = 'failed'), '[]'),
           'overdue', coalesce(jsonb_agg(jsonb_build_object('name', name, 'next_run_at', next_run_at)) filter (where next_run_at < now() - greatest(coalesce(schedule, interval '0'), interval '1 hour')), '[]'))
         from core.job where active));
  v := v || jsonb_build_object('events', (select jsonb_build_object('last_id', max(id), 'last_at', max(occurred_at)) from core.event));
  -- each problem says what is wrong, whether a retry is safe, and what to do
  for r in select w.id, w.name, count(*) as n from core.webhook_delivery d join core.webhook w on w.id = d.webhook_id where d.status = 'dead' group by w.id loop
    v_problems := v_problems || jsonb_build_object('code', 'webhook_dead', 'severity', 'error', 'retry_safe', true,
      'message', format('%s deliveries to webhook %s (%s) gave up after 10 attempts', r.n, r.id, r.name),
      'action', format('Fix the endpoint (see last_error on core.webhook_delivery), then core.webhook_replay(%s). Receivers deduplicate by event id, so a replay is safe.', r.id));
  end loop;
  if (v #>> '{webhooks,oldest_pending_seconds}')::numeric > 900 then
    v_problems := v_problems || jsonb_build_object('code', 'webhook_backlog', 'severity', 'warning', 'retry_safe', true,
      'message', format('the oldest webhook delivery has waited %s minutes', round((v #>> '{webhooks,oldest_pending_seconds}')::numeric / 60)),
      'action', 'Check that the worker runs (server/worker.py, or SORLEAN_JOBS_DSN on the gateway) and that endpoints answer within 10 seconds.');
  end if;
  if (v #>> '{mail,failed}')::int > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_failed', 'severity', 'error', 'retry_safe', true,
      'message', format('%s e-mails were refused by the provider', v #>> '{mail,failed}'),
      'action', 'Read failure_reason on comms.delivery, fix the cause (address, sender domain, provider key), then comms.delivery_retry(ids). Nothing was sent, so a retry cannot duplicate.');
  end if;
  if (v #>> '{mail,sending_stuck}')::int > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_outcome_unknown', 'severity', 'error', 'retry_safe', false,
      'message', format('%s e-mails were handed to the provider by a worker that never reported back', v #>> '{mail,sending_stuck}'),
      'action', 'Look each one up in the provider''s log: retry (comms.delivery_retry) only those it never received, or the recipient gets it twice.');
  end if;
  if (v #>> '{mail,oldest_queued_seconds}')::numeric > 900 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_backlog', 'severity', 'warning', 'retry_safe', true,
      'message', format('the oldest queued e-mail has waited %s minutes', round((v #>> '{mail,oldest_queued_seconds}')::numeric / 60)),
      'action', 'Check that the worker runs and that SORLEAN_EMAIL_PROVIDER is configured.');
  end if;
  for r in select name, last_error from core.job where active and last_status = 'failed' loop
    v_problems := v_problems || jsonb_build_object('code', 'job_failed', 'severity', 'error', 'retry_safe', true,
      'message', format('job %s failed: %s', r.name, left(r.last_error, 200)),
      'action', 'A job runs in its own transaction, so the failed run changed nothing; it runs again at next_run_at. Fix the cause, or move next_run_at to now.');
  end loop;
  if jsonb_array_length(v #> '{jobs,overdue}') > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'jobs_not_running', 'severity', 'error', 'retry_safe', true,
      'message', format('%s jobs are overdue: nothing is running core.run_due_jobs()', jsonb_array_length(v #> '{jobs,overdue}')),
      'action', 'Set SORLEAN_JOBS_DSN (server/bootstrap.py serve does) or call core.run_due_jobs() from pg_cron.');
  end if;
  if p_with_invariants then
    v := v || jsonb_build_object('invariant_violations', (select count(*) from core.check_invariants()));
    if (v ->> 'invariant_violations')::int > 0 then
      v_problems := v_problems || jsonb_build_object('code', 'invariant_violated', 'severity', 'critical', 'retry_safe', false,
        'message', format('%s business invariants are broken', v ->> 'invariant_violations'),
        'action', 'Run core.check_invariants() for the rows concerned. Stop writes to them and restore or correct before going on (see /docs/operations).');
    end if;
  else
    -- what the daily check (job core.check_invariants) found last: the events of its last run
    select j.last_run_at, coalesce(sum((e.payload ->> 'violations')::int), 0) as n into r
      from core.job j left join core.event e on e.topic = 'core.invariants.violated' and e.occurred_at >= j.last_run_at
     where j.name = 'core.check_invariants' and j.last_status = 'ok' group by j.last_run_at;
    if found then
      v := v || jsonb_build_object('invariants_checked_at', r.last_run_at, 'invariant_violations', r.n);
      if r.n > 0 then
        v_problems := v_problems || jsonb_build_object('code', 'invariant_violated', 'severity', 'critical', 'retry_safe', false,
          'message', format('the daily check at %s found %s broken business invariants', to_char(r.last_run_at, 'YYYY-MM-DD HH24:MI'), r.n),
          'action', 'Run core.check_invariants() for the rows concerned. Stop writes to them and restore or correct before going on (see /docs/operations).');
      end if;
    end if;
  end if;
  return v || jsonb_build_object('status', case when exists (select 1 from jsonb_array_elements(v_problems) x where x ->> 'severity' in ('error', 'critical')) then 'failing'
                                                when jsonb_array_length(v_problems) > 0 then 'degraded' else 'ok' end,
                                 'problems', v_problems);
end $$;
comment on function core.ops_status(boolean) is '@action What an operator needs to know, for the companies of the request: webhook and e-mail queues (pending, retrying, dead, failed, oldest), failed and overdue jobs, the last event, and a list of problems, each with whether retrying is safe and what to do. status is ok, degraded or failing. Without p_with_invariants, what the daily invariant check last found (invariants_checked_at, invariant_violations); with it, core.check_invariants() runs now (slower). Administrators only; read-only.';
