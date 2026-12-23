\set ON_ERROR_STOP 1
-- Hash-chained journals: entries chain in posting order whatever their ids, invoices and credit notes share one chain,
-- the chain end lives on the journal, and accounting.integrity_check finds an entry changed behind the actions' back.
-- (Postings at the same moment: tests/concurrency.py.)
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text;
begin
  begin execute p_sql; exception when sqlstate 'ERP01' then get stacked diagnostics v_detail = pg_exception_detail;
    if v_detail = p_code then raise notice 'ok  %', msg; return; end if;
    raise exception 'ASSERT % : failed with %, expected %', msg, v_detail, p_code;
  end;
  raise exception 'ASSERT % : did not fail (expected %)', msg, p_code;
end $$;

do $$
declare gj bigint; sj bigint; a bigint; b bigint; c bigint; inv1 bigint; cn bigint; inv2 bigint; v_acc bigint; v_order text;
begin
  insert into accounting.journal (company_id, code, name, type, hash_chain) values (1, 'HCM', 'Hash-chained entries', 'general', true) returning id into gj;
  insert into accounting.journal (company_id, code, name, type, default_account_id, hash_chain)
  values (1, 'HCS', 'Hash-chained sales', 'sale', (select default_account_id from accounting.journal where id = 1), true) returning id into sj;

  -- drafts posted out of creation order: the chain follows posting order
  insert into accounting.journal_entry (company_id, journal_id, type, ref) values (1, gj, 'entry', 'A') returning id into a;
  insert into accounting.journal_entry (company_id, journal_id, type, ref) values (1, gj, 'entry', 'B') returning id into b;
  insert into accounting.journal_entry (company_id, journal_id, type, ref) values (1, gj, 'entry', 'C') returning id into c;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  select x, 1, acc, 'hash chain', d, cr from unnest(array[a, b, c]) x, (values (3, 100, 0), (7, 0, 100)) v(acc, d, cr);
  perform accounting.journal_entry_post(b); perform accounting.journal_entry_post(a); perform accounting.journal_entry_post(c);
  select string_agg(ref, '' order by integrity_seq) into v_order from accounting.journal_entry where journal_id = gj;
  perform pg_temp.eq(v_order, 'BAC', 'hash chain: entries take their place in posting order');
  perform pg_temp.eq((select previous_hash from accounting.journal_entry where id = b), null::text, 'hash chain: the first entry chains from nothing');
  perform pg_temp.eq((select previous_hash from accounting.journal_entry where id = a), (select integrity_hash from accounting.journal_entry where id = b),
                     'hash chain: an older draft posted later chains from the entry posted before it');
  perform pg_temp.eq((select previous_hash from accounting.journal_entry where id = c), (select integrity_hash from accounting.journal_entry where id = a),
                     'hash chain: the next entry chains from the last one posted, not from the highest id');
  perform pg_temp.eq((select (integrity_seq, last_integrity_hash) from accounting.journal where id = gj),
                     (3::bigint, (select integrity_hash from accounting.journal_entry where id = c)), 'hash chain: the journal holds the end of its chain');
  perform pg_temp.eq((select integrity_hash from accounting.journal_entry where id = c),
                     (select accounting.integrity_hash(id, previous_hash, name, date) from accounting.journal_entry where id = c), 'hash chain: the stored hash recomputes');
  perform pg_temp.eq((select count(*) from accounting.integrity_check(gj)), 0::bigint, 'hash chain: integrity_check finds nothing wrong');

  -- invoices and credit notes have their own numbering but one chain
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (sj, 'customer_invoice', 12, current_date, 1) returning id into inv1;
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (sj, 'customer_credit_note', 12, current_date, 1) returning id into cn;
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (sj, 'customer_invoice', 12, current_date, 1) returning id into inv2;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids)
  select x, 'product', 'Service', 1, 100, '{1}' from unnest(array[inv1, cn, inv2]) x;
  perform accounting.journal_entry_post(inv1); perform accounting.journal_entry_post(cn); perform accounting.journal_entry_post(inv2);
  perform pg_temp.eq((select string_agg(left(name, 1), '' order by integrity_seq) from accounting.journal_entry where journal_id = sj), 'HRH',
                     'hash chain: a credit note sits in the same chain as the invoices');
  perform pg_temp.eq((select previous_hash from accounting.journal_entry where id = inv2), (select integrity_hash from accounting.journal_entry where id = cn),
                     'hash chain: the invoice after a credit note chains from the credit note');
  perform pg_temp.eq((select count(*) from accounting.integrity_check(sj)), 0::bigint, 'hash chain: invoices and credit notes verify as one chain');

  -- a hash cannot be rewritten directly; rewritten behind the actions' back (triggers off) it is found, and does not move the chain
  v_order := (select integrity_hash from accounting.journal_entry where id = a);
  perform pg_temp.fails(format('update accounting.journal_entry set integrity_hash = null where id = %s', a), 'action_only', 'hash chain: an entry''s hash is [action-only]');
  perform set_config('session_replication_role', 'replica', true);
  update accounting.journal_entry set integrity_hash = 'forged' where id = a;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.eq((select string_agg(problem, ',' order by problem) from accounting.integrity_check(gj)), 'broken_link,hash_mismatch',
                     'hash chain: integrity_check finds a rewritten hash, and the entry after it no longer chained from it');
  perform pg_temp.eq((select last_integrity_hash from accounting.journal where id = gj), (select integrity_hash from accounting.journal_entry where id = c),
                     'hash chain: the chain end stays with the last entry posted');
  perform set_config('session_replication_role', 'replica', true);
  update accounting.journal_entry set integrity_hash = v_order where id = a;
  perform set_config('session_replication_role', 'origin', true);
  begin
    update accounting.journal set last_integrity_hash = null, integrity_seq = 0 where id = gj;
    raise exception 'ASSERT hash chain: a journal''s chain end was reset directly';
  exception when sqlstate 'ERP01' then
    perform pg_temp.eq(sqlerrm like 'action_only:%', true, 'hash chain: a journal''s chain end is [action-only]');
  end;
end $$;

-- a line changed behind the actions' back (triggers off, as only the database owner can) is found
set session_replication_role = replica;
update accounting.journal_line set account_id = 4 where id = (select min(l.id) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                                                                where m.journal_id = (select id from accounting.journal where code = 'HCM') and m.ref = 'A' and l.debit > 0);
set session_replication_role = origin;
select pg_temp.eq((select string_agg(problem, ',') from accounting.integrity_check((select id from accounting.journal where code = 'HCM'))), 'hash_mismatch',
                  'hash chain: integrity_check finds an entry whose lines changed after it was hashed');
set session_replication_role = replica;
update accounting.journal_line set account_id = 3 where id = (select min(l.id) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                                                                where m.journal_id = (select id from accounting.journal where code = 'HCM') and m.ref = 'A' and l.debit > 0);
set session_replication_role = origin;
select pg_temp.eq((select count(*) from accounting.integrity_check((select id from accounting.journal where code = 'HCM'))), 0::bigint,
                  'hash chain: put back, the chain verifies again');
