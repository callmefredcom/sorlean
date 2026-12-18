\set ON_ERROR_STOP 1
-- Blocked invoices: accounting.journal_entry_blockers lists every reason a draft cannot be posted, with the field to fix
-- and how; accounting.journal_entry_post refuses with the first of them, so the list and the action always agree.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.code(p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v = pg_exception_detail; return v; end;
  return 'success';
end $$;

-- a draft bill with no vendor, dated in a locked period, one line on an account archived since
insert into accounting.account (code, name, type, active) values ('609999', 'Old purchases', 'expense', true) returning id as old_acc \gset
insert into accounting.journal_entry (journal_id, type, invoiced_on, date, currency_id) values (2, 'vendor_bill', '2026-03-10', '2026-03-10', 1) returning id as bill \gset
insert into accounting.journal_line (journal_entry_id, kind, account_id, quantity, unit_price, name) values (:bill, 'product', :old_acc, 1, 80, 'Shelving');
update accounting.account set active = false where id = :old_acc;
update core.company set purchases_locked_until = '2026-03-31' where id = 1;
-- an empty draft entry, and a clean invoice
insert into accounting.journal_entry (journal_id, type, currency_id, date) values (4, 'entry', 1, '2026-06-01') returning id as empty \gset
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 10, '2026-06-01', 1) returning id as clean \gset
insert into accounting.journal_line (journal_entry_id, kind, variant_id, quantity, unit_price, tax_ids) values (:clean, 'product', (select id from catalog.variant where product_id = 2), 1, 150, '{1}');

select pg_temp.eq((select string_agg(code, ',') from accounting.journal_entry_blockers(array[:bill]::bigint[])), 'party_required,period_locked,account_inactive',
                  'a bill lists every reason it is blocked, in the order posting checks them');
select pg_temp.eq((select field || ': ' || hint from accounting.journal_entry_blockers(array[:bill]::bigint[]) where code = 'period_locked'),
                  'date: Use a date after 2026-03-31, or ask an accountant to change the lock date.', 'each says which field to fix and how, with the lock date');
select pg_temp.eq((select string_agg(journal_entry_id::text || ':' || code, ',') from accounting.journal_entry_blockers(array[:empty, :clean]::bigint[])),
                  :empty || ':move_empty', 'an empty entry is blocked, a complete invoice is not');
select pg_temp.eq(pg_temp.code(format('select accounting.journal_entry_post(%s)', :bill)), 'party_required', 'posting refuses with the first reason listed');

-- fixing them one by one, the list shrinks and posting follows it
update accounting.journal_entry set party_id = 11 where id = :bill;
select pg_temp.eq(pg_temp.code(format('select accounting.journal_entry_post(%s)', :bill)), 'period_locked', 'with a vendor, the locked period comes next');
update accounting.journal_entry set date = '2026-04-02', invoiced_on = '2026-04-02' where id = :bill;
select pg_temp.eq(pg_temp.code(format('select accounting.journal_entry_post(%s)', :bill)), 'account_inactive', 'then the archived account');
update accounting.journal_line set account_id = 4 where journal_entry_id = :bill and kind = 'product';
select pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[:bill]::bigint[])), 0::bigint, 'nothing blocks it any more');
select pg_temp.eq(pg_temp.code(format('select accounting.journal_entry_post(%s)', :bill)), 'success', 'and it posts');
select pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[:bill]::bigint[])), 0::bigint, 'a posted entry is no longer a draft to unblock');
update core.company set purchases_locked_until = null where id = 1;

-- only what the caller may see
insert into core.party (name, kind) values ('Blocked Viewer', 'person') returning id as bv_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('blocked.viewer', :bv_party, 'internal', 1) returning id as bv \gset
insert into core.user_role select :bv, id from core.role where code = 'employee';
select set_config('app.user_id', :'bv', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from accounting.journal_entry_blockers(array[:empty]::bigint[])), 0::bigint, 'someone without accounting access learns nothing about the entry');
reset role;
select set_config('app.user_id','1',false) \g /dev/null
