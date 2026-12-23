-- Health of a build: core.check_invariants() also checks the links that no foreign key can (notes, followers, activities,
-- ratings, attachments, tags and translations whose record is gone), manufacturing (a done or cancelled production order
-- with an open movement, work order or running time) and people (a posted payroll run or a posted or paid expense without
-- its posted entry, a payroll entry that does not cost what its lines say). A daily job, core.check_invariants, runs it
-- for every company and emits core.invariants.violated per company with broken invariants; core.ops_status reports what
-- that run found until a clean one. Functions only, plus the job row: no business table changes.

-- the rows attached to a record (core.purge_links deletes them with it): one row per link whose record is gone
create or replace function core.dangling_references() returns table (check_name text, company_id bigint, entity text, entity_id bigint, detail text)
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

create or replace function core.check_invariants() returns table (check_name text, company_id bigint, entity text, entity_id bigint, detail text)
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
create or replace function core.invariants_report() returns int language plpgsql as $$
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
insert into core.job (name, command, schedule) values ('core.check_invariants', 'select core.invariants_report()', '1 day')
  on conflict (name) do nothing;

create or replace function core.ops_status(p_with_invariants boolean default false) returns jsonb language plpgsql stable as $$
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
