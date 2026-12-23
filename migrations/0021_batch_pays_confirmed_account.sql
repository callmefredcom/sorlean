-- A SEPA credit transfer pays the account the batch froze, so a correction after batching was not caught
-- (tests/15_collections_payments_einvoicing.sql):
--   * accounting.payment_batch_unconfirmed: the lines of a credit transfer batch whose IBAN is no longer a confirmed account
--     of the payee (corrected, replaced, deleted, or its confirmation cleared since the batch was made).
--   * accounting.payment_batch_verify, run by the export and by payment_batch_done, refuses such a batch (bank_account_changed):
--     cancel it, have the corrected account confirmed and generate a new one.
--   * core.check_invariants gains invariant 9 (batch_pays_unconfirmed): a credit transfer batch on its way (draft, exported,
--     sent) pays only confirmed accounts, whatever path brought it there.
-- the lines of a credit transfer batch whose IBAN is no longer a confirmed account of the payee: the account was corrected,
-- replaced, deleted or its confirmation cleared after the batch froze it, so the file would pay an account nobody stands behind
create function accounting.payment_batch_unconfirmed(p_batch_id bigint) returns setof accounting.payment_batch_line language sql stable as $$
  select l.* from accounting.payment_batch_line l join accounting.payment_batch b on b.id = l.batch_id
   where l.batch_id = p_batch_id and b.kind = 'credit_transfer'
     and not exists (select 1 from core.party_bank_account ba
                      where core.account_holder(ba.party_id) = l.party_id and ba.trusted
                        and accounting.iban_normalize(ba.account_number) = l.iban)
$$;
comment on function accounting.payment_batch_unconfirmed(bigint) is 'Lines of a credit transfer batch whose IBAN is no longer a confirmed account of the payee.';

create or replace function accounting.payment_batch_verify(p_batch_id bigint) returns void language plpgsql stable as $$
declare b accounting.payment_batch; v_sum numeric; v_n int;
begin
  select * into b from accounting.payment_batch where id = p_batch_id;
  select coalesce(sum(amount), 0), count(*) into v_sum, v_n from accounting.payment_batch_line where batch_id = p_batch_id;
  if v_sum <> b.control_sum or v_n <> b.payment_count then
    perform core.fail('batch_altered', format('the batch lines add up to %s in %s payments, the batch says %s in %s', v_sum, v_n, b.control_sum, b.payment_count),
                      'Cancel the batch and generate a new one.');
  end if;
  if exists (select 1 from accounting.payment_batch_line l join accounting.payment p on p.id = l.payment_id
              where l.batch_id = p_batch_id
                and (p.amount <> l.amount or p.currency_id <> (select id from core.currency where code = 'EUR') or p.state = 'cancelled'
                     or p.company_id <> b.company_id)) then
    perform core.fail('batch_altered', 'a payment of the batch changed or was cancelled after the batch was made', 'Cancel the batch and generate a new one.');
  end if;
  if exists (select 1 from accounting.payment_batch_unconfirmed(p_batch_id)) then
    perform core.fail('bank_account_changed', 'a payee account of the batch was corrected or is no longer confirmed since the batch was made',
                      'Cancel the batch, have the corrected account confirmed (core.party_bank_account_trust) and generate a new one.');
  end if;
end $$;
comment on function accounting.payment_batch_verify(bigint) is 'Raises batch_altered unless the lines of a SEPA batch add up to its control sum and count and every payment still has the amount on its line, in EUR, not cancelled; bank_account_changed when a credit transfer line pays an IBAN that is no longer a confirmed account of its payee.';
comment on function accounting.payment_batch_export(bigint) is '@action Produce the SEPA XML file of a batch (pain.001.001.09 credit transfer or pain.008.001.08 direct debit), store it as an attachment of the batch and mark it exported. Refused (batch_altered) when the lines no longer add up to the control sum or a payment changed since the batch was made, and (bank_account_changed) when a payee account was corrected or is no longer confirmed. Returns {filename, content_type, content, attachment_id}; upload the content to your bank. [when state in (draft, exported)]';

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
$$;
comment on function core.check_invariants() is '@action Check the invariants no business state may break: posted entries balance, no line is reconciled beyond its amount, matched groups are settled, stock on hand equals the stock movements done, reservations equal what open movements hold, done transfers have nothing left to move, cancelled orders ship nothing, perpetual stock accounts equal the stock valuation, a credit transfer on its way pays only confirmed accounts. Returns one row per violation (none: all is well), limited to the rows you may see. Read-only.';
