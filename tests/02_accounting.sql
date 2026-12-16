\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;

-- tax engine
select pg_temp.eq((accounting.compute_taxes('{1}', 100, 2)->>'total_included')::numeric, 242.00, 'tax excl 21% on 2x100');
select pg_temp.eq((accounting.compute_taxes('{3}', 106, 1)->>'total_excluded')::numeric, 100.00, 'tax incl 6% base');
select pg_temp.eq((accounting.compute_taxes('{3}', 9.99, 3)->>'total_included')::numeric, 29.97, 'tax incl keeps total');

do $$
declare inv bigint; n text; pay bigint; cn bigint; r record; bill bigint; sl bigint; je bigint;
begin
  -- customer invoice with payment term in 2 instalments
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, payment_term_id, currency_id) values (1,'customer_invoice',10,'2026-12-01',1,1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, variant_id, quantity, unit_price, tax_ids, analytic_distribution)
  values (inv,'product',(select id from catalog.variant where product_id=1),3,100,'{1}',null),
         (inv,'product',(select id from catalog.variant where product_id=2),2,150,'{1}',null);
  select * into r from accounting.journal_entry where id = inv;
  perform pg_temp.eq(r.net_total, 600.00, 'invoice untaxed');
  perform pg_temp.eq(r.tax_total, 126.00, 'invoice tax');
  perform pg_temp.eq(r.gross_total, 726.00, 'invoice total');
  perform pg_temp.eq((select count(*) from accounting.journal_line where journal_entry_id=inv and kind='payment_term'), 2::bigint, 'two instalments');
  perform pg_temp.eq(r.due_on, date '2026-12-31', 'due date');
  update accounting.journal_line set discount = 10 where journal_entry_id = inv and unit_price = 100;
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id=inv), 689.70, 'total after discount');
  n := accounting.journal_entry_post(inv);
  perform pg_temp.eq(n, 'INV/2026/00001', 'invoice number');
  begin
    update accounting.journal_line set unit_price = 1 where journal_entry_id = inv and kind='product';
    raise exception 'posted line was modifiable';
  exception when sqlstate 'ERP01' then raise notice 'ok  posted lines are frozen'; end;
  -- partial payment then rest
  pay := accounting.register_payment(array[inv], 3, 200);
  perform pg_temp.eq((select payment_status||'/'||balance_due from accounting.journal_entry where id=inv), 'partial/489.70', 'partial payment');
  pay := accounting.register_payment(array[inv], 3);
  perform pg_temp.eq((select payment_status||'/'||balance_due from accounting.journal_entry where id=inv), 'paid/0.00', 'paid in full');
  perform pg_temp.eq((select count(distinct matching_ref) from accounting.journal_line where journal_entry_id=inv and kind='payment_term'), 1::bigint, 'matching ref set');

  -- vendor bill in USD, then credit note
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (2,'vendor_bill',11,'2026-12-02',2) returning id into bill;
  insert into accounting.journal_line (journal_entry_id, kind, variant_id, quantity, unit_price, tax_ids) values (bill,'product',(select id from catalog.variant where product_id=3),1000,2,'{2}');
  perform accounting.journal_entry_post(bill);
  perform pg_temp.eq((select gross_total from accounting.journal_entry where id=bill), 2420.00, 'bill total USD');
  perform pg_temp.eq((select sum(credit) from accounting.journal_line where journal_entry_id=bill), 1936.00, 'bill in company currency at 1.25');
  cn := accounting.journal_entry_reverse(bill, '2026-12-03', 'wrong goods');
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id=bill), 'reversed', 'bill reversed by refund');

  -- bank statement line matched against a new invoice
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1,'customer_invoice',12,'2026-12-05',1) returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv,'product','Service',1,1000,'{1}');
  perform accounting.journal_entry_post(inv);
  insert into accounting.bank_statement_line (journal_id, date, label, party_id, amount) values (3,'2026-12-06','GLOBEX INV',10,1210) returning id into sl;
  je := accounting.statement_line_reconcile(sl, (select array_agg(id) from accounting.journal_line where journal_entry_id=inv and kind='payment_term'));
  perform pg_temp.eq((select payment_status from accounting.journal_entry where id=inv), 'paid', 'invoice paid from bank statement');

  -- unbalanced manual entry is refused
  begin
    insert into accounting.journal_entry (journal_id, type, currency_id) values (4,'entry',1) returning id into je;
    insert into accounting.journal_line (journal_entry_id, account_id, debit) values (je, 7, 50);
    insert into accounting.journal_line (journal_entry_id, account_id, credit) values (je, 3, 40);
    perform accounting.journal_entry_post(je);
    raise exception 'unbalanced entry was posted';
  exception when sqlstate 'ERP01' then raise notice 'ok  unbalanced entry refused'; end;
end $$;
select pg_temp.eq((select sum(debit)-sum(credit) from accounting.trial_balance(1,'2026-01-01','2026-12-31')), 0.00, 'trial balance balanced');
select pg_temp.eq((select closing from accounting.trial_balance(1,'2026-01-01','2026-12-31') where code='550000'), 1899.70, 'bank balance');
select pg_temp.eq((select count(*) from accounting.aged_balance(1,'receivable','2027-01-31')), 0::bigint, 'nothing receivable');
