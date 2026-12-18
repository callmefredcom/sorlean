-- Correctness fixes found by tests/concurrency.py, and the invariant check it relies on.
--   * accounting.register_payment locks the invoices before reading what is due: clerks paying the same invoice at once
--     no longer record duplicate payments (the second gets nothing_to_pay, as a sequential retry would).
--   * catalog.generate_variants, core.workflow_new_version and accounting.fiscal_year_ensure check the caller's access
--     to the row or company they act on: an administrator of one company can no longer change another's.
--   * core.check_invariants() (sql/33_operations.sql).

create or replace function accounting.register_payment(
  p_journal_entry_ids bigint[], p_journal_id bigint, p_amount numeric default null,
  p_date date default current_date, p_memo text default null, p_payment_method_id bigint default null, p_currency_id bigint default null)
returns bigint language plpgsql as $$
declare v record; v_pay bigint; v_entry bigint; v_lines bigint[]; v_acc bigint; v_cur bigint; v_amount numeric;
        v_disc_due numeric; v_any boolean; v_inv bigint; v_de bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_entry', x, 'read') from unnest(p_journal_entry_ids) x;
  -- clerks paying the same invoice at once: the second waits here, then reads what the first left due (nothing_to_pay)
  perform 1 from accounting.journal_entry where id = any(p_journal_entry_ids) order by id for update;
  select count(distinct (m.company_id, core.account_holder(m.party_id), m.currency_id, m.type like 'customer_%' = (m.type not like '%credit_note'))) as n,
         min(m.company_id) as company_id, min(m.party_id) as party_id, min(m.currency_id) as currency_id,
         sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then m.balance_due else -m.balance_due end) as due,
         string_agg(m.name, ', ') as names, bool_and(m.state = 'posted') as all_posted,
         (array_agg(m.type))[1] as type
    into v from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
  if v.n is null or v.n = 0 then perform core.fail('not_found', 'no invoice found for the given ids'); end if;
  if v.n > 1 then perform core.fail('payment_mixed', 'invoices paid together must share company, party, currency and direction'); end if;
  if not v.all_posted then perform core.fail('entry_not_posted', 'only posted invoices can be paid'); end if;
  if v.due = 0 then perform core.fail('nothing_to_pay', 'the invoices are already fully paid'); end if;
  select array_agg(l.id), min(l.account_id) into v_lines, v_acc
    from accounting.journal_line l where l.journal_entry_id = any(p_journal_entry_ids) and l.kind = 'payment_term' and l.balance_due <> 0;
  v_cur := coalesce(p_currency_id, v.currency_id);
  -- early-payment discount: invoices still fully open, paid in their own currency on or before their discount date.
  -- It applies when the amount is omitted or equals the discounted total.
  if v_cur = v.currency_id then
    select sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then 1 else -1 end
               * case when e.ok then m.early_discount_total else m.balance_due end), bool_or(e.ok)
      into v_disc_due, v_any
      from accounting.journal_entry m
      cross join lateral (select m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total as ok) e
     where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
    if v_any and (p_amount is null or p_amount = abs(v_disc_due)) then
      for v_inv in select m.id from accounting.journal_entry m
                    where m.id = any(p_journal_entry_ids) and m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total loop
        v_de := accounting.early_discount_entry(v_inv, p_date, p_journal_id);
        v_lines := v_lines || array(select id from accounting.journal_line where journal_entry_id = v_de and account_id = v_acc);
      end loop;
      v_amount := abs(v_disc_due);
    end if;
  end if;
  v_amount := coalesce(v_amount, p_amount, core.convert(abs(v.due), v.currency_id, v_cur, v.company_id, p_date));
  insert into accounting.payment (company_id, direction, counterparty_kind, party_id, amount, currency_id, date, journal_id, payment_method_id, memo, counterpart_account_id)
  values (v.company_id, case when v.due > 0 then 'inbound' else 'outbound' end,
          case when v.type like 'customer_%' then 'customer' else 'supplier' end,
          v.party_id, v_amount, v_cur, p_date, p_journal_id, p_payment_method_id, coalesce(p_memo, v.names), v_acc)
  returning id into v_pay;
  perform core.trust_begin(); v_entry := accounting.payment_post(v_pay); perform core.trust_end();
  perform core.trust_begin(); perform accounting.reconcile(v_lines || (select array_agg(id) from accounting.journal_line where journal_entry_id = v_entry and account_id = v_acc)); perform core.trust_end();
  return v_pay;
end $$;
comment on function accounting.register_payment(bigint[], bigint, numeric, date, text, bigint, bigint) is '@action Pay one or more posted invoices/bills of the same party through a bank or cash journal: creates and posts the payment and reconciles it with the invoices. p_amount defaults to the full open amount (a smaller amount leaves the invoices partially paid). Within the early-payment discount period of the payment term, an invoice still fully open is settled by its discounted total (the default amount): the discount is booked with base and tax reduced in proportion. The payment is in the invoice currency unless p_currency_id says otherwise (another foreign currency included); exchange differences are posted automatically. Returns the payment id. [when state in (posted); payment_status in (not_paid, partial)]';

create or replace function catalog.generate_variants(p_product_id bigint) returns int language plpgsql as $$
declare v_combo bigint[]; v_key text; n int := 0; v_id bigint;
begin
  perform core.require_row('catalog.product', p_product_id, 'write');
  for v_combo in
    with recursive attrs as (
      select av.attribute_id, array_agg(av.id order by av.sequence, av.id) as vals,
             row_number() over (order by a.sequence, a.id) as rn
        from catalog.product_option pav
        join catalog.attribute_value av on av.id = pav.attribute_value_id
        join catalog.attribute a on a.id = av.attribute_id and a.variant_policy = 'always'
       where pav.product_id = p_product_id group by av.attribute_id, a.sequence, a.id),
    combos as (
      select 1::bigint as rn, array[x] as combo from attrs, unnest(vals) x where rn = 1
      union all
      select c.rn + 1, c.combo || x from combos c join attrs a on a.rn = c.rn + 1, unnest(a.vals) x)
    select combo from combos where rn = (select max(rn) from attrs)
  loop
    select string_agg(x::text, ',' order by x) into v_key from unnest(v_combo) x;
    insert into catalog.variant (product_id, combination) values (p_product_id, v_key)
    on conflict (product_id, combination) do nothing returning id into v_id;
    if v_id is not null then
      insert into catalog.variant_attribute_value select v_id, x from unnest(v_combo) x;
      n := n + 1;
    end if;
  end loop;
  -- the placeholder single variant is retired once real combinations exist
  if exists (select 1 from catalog.variant where product_id = p_product_id and combination <> '') then
    update catalog.variant set active = false where product_id = p_product_id and combination = '';
  end if;
  return n;
end $$;
comment on function catalog.generate_variants(bigint) is '@action Create the missing variants for every combination of the product''s attribute values (attributes with variant_policy = always). Returns the number of variants created.';

create or replace function core.workflow_new_version(p_workflow_id bigint) returns bigint language plpgsql set app.action = 'on' set app.workflow_copy = 'on' as $$
declare w core.workflow; v_new bigint; v_version int; s core.workflow_step; v_sid bigint; v_map jsonb := '{}';
begin
  perform core.require_row('core.workflow', p_workflow_id, 'write');   -- another company's workflow is not found
  select * into w from core.workflow where id = p_workflow_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('workflow %s not found', p_workflow_id)); end if;
  if not (core.is_maintenance() or core.is_trusted() or core.workflow_designer_of(w.id)) then
    raise exception using errcode = '42501', message = format('permission denied: admin access to %s required to edit its workflows', split_part(w.entity, '.', 1));
  end if;
  select max(version) + 1 into v_version from core.workflow where family_id = w.family_id;
  insert into core.workflow (entity, name, description, trigger_topic, trigger_filter, trigger_sql, manual_start, owner_id, company_id, active, version, family_id)
  values (w.entity, w.name, w.description, w.trigger_topic, w.trigger_filter, w.trigger_sql, w.manual_start, w.owner_id, w.company_id, true, v_version, w.family_id)
  returning id into v_new;
  for s in select * from core.workflow_step where workflow_id = w.id order by sequence, id loop
    insert into core.workflow_step (workflow_id, sequence, label, instructions, mode, assignee_kind, assignee_role_id, assignee_user_id, action, action_args,
                                    reject_action, reject_action_args, condition_filter, condition_sql, wait_topic, skip_filter, skip_sql, due_days, escalate,
                                    on_reject, reject_goto_step_id, capture, show_fields)
    values (v_new, s.sequence, s.label, s.instructions, s.mode, s.assignee_kind, s.assignee_role_id, s.assignee_user_id, s.action, s.action_args,
            s.reject_action, s.reject_action_args, s.condition_filter, s.condition_sql, s.wait_topic, s.skip_filter, s.skip_sql, s.due_days, s.escalate,
            s.on_reject, null, s.capture, s.show_fields)
    returning id into v_sid;
    v_map := v_map || jsonb_build_object(s.id::text, v_sid);
  end loop;
  update core.workflow_step n set reject_goto_step_id = (v_map ->> o.reject_goto_step_id::text)::bigint
    from core.workflow_step o where o.workflow_id = w.id and o.reject_goto_step_id is not null and n.id = (v_map ->> o.id::text)::bigint;
  update core.workflow set active = false where id = w.id;
  return v_new;
end $$;
comment on function core.workflow_new_version(bigint) is '@action Create the next version of a workflow (a copy of the definition and its steps, editable) and deactivate the current one; running runs keep the version they started with. Returns the new workflow id.';

create or replace function accounting.fiscal_year_ensure(p_company_id bigint default core.company_id(), p_date date default current_date)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_id bigint; v_end date; v_start date; v_name text;
begin
  perform core.require('accounting', 'write');
  if not exists (select 1 from core.company where id = p_company_id)
     or not (core.is_maintenance() or core.is_trusted() or p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('company %s not found or not accessible', p_company_id),
                      'Pass one of the companies of your request (header X-Company-Ids).', 'company_id');
  end if;
  select id into v_id from accounting.fiscal_year where company_id = p_company_id and p_date between starts_on and ends_on;
  if v_id is not null then return v_id; end if;
  v_end := accounting.fiscal_year_end_in(p_company_id, extract(year from p_date)::int);
  if v_end < p_date then v_end := accounting.fiscal_year_end_in(p_company_id, extract(year from p_date)::int + 1); end if;
  v_start := accounting.fiscal_year_end_in(p_company_id, extract(year from v_end)::int - 1) + 1;
  -- fit between the neighbouring years (an irregular year entered by hand stays as it is)
  select greatest(v_start, max(ends_on) + 1) into v_start from accounting.fiscal_year where company_id = p_company_id and ends_on < p_date;
  select least(v_end, min(starts_on) - 1) into v_end from accounting.fiscal_year where company_id = p_company_id and starts_on > p_date;
  v_start := coalesce(v_start, accounting.fiscal_year_end_in(p_company_id, extract(year from v_end)::int - 1) + 1);
  v_name := case when extract(year from v_start) = extract(year from v_end) then extract(year from v_end)::text
                 else extract(year from v_start)::text || '/' || extract(year from v_end)::text end;
  if exists (select 1 from accounting.fiscal_year where company_id = p_company_id and name = v_name) then
    v_name := to_char(v_start, 'YYYY-MM-DD') || '/' || to_char(v_end, 'YYYY-MM-DD');
  end if;
  insert into accounting.fiscal_year (company_id, name, starts_on, ends_on) values (p_company_id, v_name, v_start, v_end) returning id into v_id;
  return v_id;
end $$;
comment on function accounting.fiscal_year_ensure(bigint, date) is '@action Return the fiscal year containing a date, creating it from the company''s fiscal year end (fiscal_year_end_month / fiscal_year_end_day) when it does not exist yet; it is fitted between existing years. Returns the fiscal year id.';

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
$$;
comment on function core.check_invariants() is '@action Check the invariants no business state may break: posted entries balance, no line is reconciled beyond its amount, matched groups are settled, stock on hand equals the stock movements done, reservations equal what open movements hold, done transfers have nothing left to move, cancelled orders ship nothing. Returns one row per violation (none: all is well), limited to the rows you may see. Read-only.';
