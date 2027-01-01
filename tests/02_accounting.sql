\set ON_ERROR_STOP 1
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
select pg_temp.eq((select sum(debit)-sum(credit) from accounting.trial_balance(1,'2026-01-01',current_date)), 0.00, 'trial balance balanced');
select pg_temp.eq((select closing from accounting.trial_balance(1,'2026-01-01',current_date) where code='550000'), 1899.70, 'bank balance');
select pg_temp.eq((select count(*) from accounting.aged_balance(1,'receivable',current_date + 31)), 0::bigint, 'nothing receivable');

-- posted entries, numbering, matches and payments, worked as staff with stock roles: a billing clerk, an accountant and
-- the accountant's agent
insert into core.party (name, kind, company_id) values ('Ledger Clerk', 'person', 1), ('Ledger Approver', 'person', 1), ('Ledger Agent', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case name when 'Ledger Agent' then 'agent' else 'internal' end, 1 from core.party where name like 'Ledger %' and kind = 'person';
insert into core.user_role (user_id, role_id)
select u.id, r.id from core.app_user u join core.role r on r.code = case u.login when 'ledger.clerk' then 'billing' else 'accountant' end where u.login like 'ledger.%';
insert into core.user_company (user_id, company_id) select id, 1 from core.app_user where login like 'ledger.%' on conflict do nothing;
select id as clerk from core.app_user where login = 'ledger.clerk' \gset
select id as approver from core.app_user where login = 'ledger.approver' \gset
select id as agent from core.app_user where login = 'ledger.agent' \gset
select core.user_set_principal(:agent, :approver) \g /dev/null
insert into core.party (name, is_supplier, country_id) values ('Ledger Supplies BV', true, 1) returning id as supplier \gset
insert into core.party_bank_account (party_id, account_number) values (:supplier, 'BE68539007547034') returning id as supplier_acc \gset

select set_config('app.user_id', :'clerk', false) \g /dev/null
-- numbering: invoice numbers come from the journal sequence only
select pg_temp.fails($$insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, name) values (1, 'customer_invoice', 10, '2026-12-10', 1, 'INV/2026/00777')$$,
                     'action_only', 'numbering: a new invoice takes no number of its own');
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 10, '2026-12-10', 1) returning id as posted \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (:posted, 'product', 'Audit', 1, 500, '{1}');
select accounting.journal_entry_post(:posted) \g /dev/null
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 10, '2026-12-11', 1) returning id as draft \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (:draft, 'product', 'Audit follow-up', 1, 100, '{1}');
select pg_temp.fails(format('update accounting.journal_entry set name = %L where id = %s', 'INV/2026/00777', :draft), 'action_only', 'numbering: a draft invoice takes no number directly');
select pg_temp.eq(right(accounting.journal_entry_post(:draft), 5)::int, right((select name from accounting.journal_entry where id = :posted), 5)::int + 1,
                  'numbering: the next invoice posted takes the next number');

-- a posted entry keeps its lines, amounts, totals, payment state and hash
select pg_temp.fails(format('update accounting.journal_line set journal_entry_id = %s where journal_entry_id = %s and kind = %L', :draft, :posted, 'product'),
                     'line_entry_fixed', 'a posted line cannot be moved to another entry');
insert into accounting.journal_entry (journal_id, type, currency_id) values (4, 'entry', 1) returning id as manual \gset
insert into accounting.journal_line (journal_entry_id, account_id, debit) values (:manual, 7, 50) returning id as manual_line \gset
select pg_temp.fails(format('update accounting.journal_line set journal_entry_id = %s where id = %s', :posted, :manual_line),
                     'line_entry_fixed', 'nor can a draft line join a posted entry');
select pg_temp.fails(format('update accounting.journal_entry set payment_status = %L, balance_due = 0 where id = %s', 'paid', :posted), 'entry_posted', 'a posted invoice cannot be marked paid directly');
select pg_temp.fails(format('update accounting.journal_entry set currency_rate = 2 where id = %s', :posted), 'entry_posted', 'its rate is frozen');
select pg_temp.fails(format('update accounting.journal_entry set gross_total = 1, invoiced_on = %L where id = %s', '2026-01-01', :posted), 'entry_posted', 'so are its totals and invoice date');
select pg_temp.fails(format('update accounting.journal_entry set integrity_hash = %L where id = %s', 'x', :posted), 'action_only', 'its hash is set by posting only');
select pg_temp.fails(format('update accounting.journal_line set balance_due = 0 where journal_entry_id = %s', :posted), 'entry_posted', 'a posted line keeps its open amount');
update accounting.journal_entry set ref = 'PO 4711', terms_note = 'Thank you for your business' where id = :posted;
select pg_temp.eq((select ref || ' / ' || terms_note from accounting.journal_entry where id = :posted), 'PO 4711 / Thank you for your business', 'a posted invoice still takes its reference and notes');

-- an invoice with no product line is not posted
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 10, '2026-12-12', 1) returning id as empty \gset
select pg_temp.fails(format('select accounting.journal_entry_post(%s)', :empty), 'move_empty', 'an invoice with no product line is not posted');

-- matches are made and undone by actions only
select accounting.register_payment(array[:posted], 3) as pay \gset
select pg_temp.fails(format('delete from accounting.reconciliation where debit_line_id in (select id from accounting.journal_line where journal_entry_id = %s)', :posted),
                     'written_by_actions', 'a match cannot be deleted directly');
select pg_temp.fails(format('update accounting.reconciliation set amount = 1 where debit_line_id in (select id from accounting.journal_line where journal_entry_id = %s)', :posted),
                     'written_by_actions', 'nor changed');
select pg_temp.fails($$insert into accounting.reconciliation (company_id, debit_line_id, credit_line_id, amount) select 1, min(id), max(id), 1 from accounting.journal_line$$,
                     'written_by_actions', 'nor made');
select pg_temp.eq((select payment_status from accounting.journal_entry where id = :posted), 'paid', 'the invoice stays paid');

-- a posted payment keeps its amount; the account it pays to belongs to its party
select pg_temp.fails(format('update accounting.payment set amount = 1 where id = %s', :pay), 'payment_not_draft', 'a posted payment keeps its amount');
select pg_temp.fails(format('delete from accounting.payment where id = %s', :pay), 'payment_not_draft', 'and is not deleted');
update accounting.payment set memo = 'Paid by transfer' where id = :pay;
select pg_temp.eq((select memo from accounting.payment where id = :pay), 'Paid by transfer', 'its memo still changes');
select pg_temp.fails(format('insert into accounting.payment (direction, counterparty_kind, party_id, amount, currency_id, journal_id, party_bank_account_id) values (%L, %L, 11, 10, 1, 3, %s)',
                            'outbound', 'supplier', :supplier_acc), 'bank_account_party', 'a payment cannot pay to another party''s account');
insert into accounting.payment (direction, counterparty_kind, party_id, amount, currency_id, journal_id, party_bank_account_id)
values ('outbound', 'supplier', :supplier, 10, 1, 3, :supplier_acc) returning id as supplier_pay \gset
select pg_temp.fails(format('update accounting.payment set party_id = 11 where id = %s', :supplier_pay), 'bank_account_party', 'nor move to another party with the account');
delete from accounting.payment where id = :supplier_pay;

-- a statement line links to bank lines that add up to it and that no other statement line holds
select id as pay_bank_line from accounting.journal_line where journal_entry_id = (select journal_entry_id from accounting.payment where id = :pay) and account_id = 7 \gset
insert into accounting.bank_statement_line (journal_id, date, label, amount) values (3, '2026-12-13', 'Unrelated debit', -9800) returning id as sl_wrong \gset
select pg_temp.fails(format('select accounting.statement_line_reconcile(%s, array[%s])', :sl_wrong, :pay_bank_line), 'link_amount', 'a payment of 605 does not reconcile a debit of 9800');
insert into accounting.bank_statement_line (journal_id, date, label, amount) values (3, '2026-12-13', 'Globex audit', 605) returning id as sl_right \gset
select pg_temp.eq(accounting.statement_line_reconcile(:sl_right, array[:pay_bank_line]), (select journal_entry_id from accounting.payment where id = :pay), 'the matching statement line links to the payment');
insert into accounting.bank_statement_line (journal_id, date, label, amount) values (3, '2026-12-14', 'Globex audit again', 605) returning id as sl_again \gset
select pg_temp.fails(format('select accounting.statement_line_reconcile(%s, array[%s])', :sl_again, :pay_bank_line), 'link_used', 'a bank line reconciles one statement line');
select pg_temp.fails(format('select accounting.statement_line_reconcile(%s, %L, 11)', :sl_wrong, '{}'), 'writeoff_account_invalid', 'a write-off does not go to a bank account');
-- one bank credit for two payments links both; neither can then be linked by another statement line until it is undone
insert into accounting.payment (direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo) values ('inbound', 'customer', 10, 100, 1, 3, 'Deposit A') returning id as dep_a \gset
insert into accounting.payment (direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo) values ('inbound', 'customer', 10, 200, 1, 3, 'Deposit B') returning id as dep_b \gset
select accounting.payment_post(:dep_a) \g /dev/null
select accounting.payment_post(:dep_b) \g /dev/null
select array_agg(l.id order by p.id) as dep_lines from accounting.payment p join accounting.journal_line l on l.journal_entry_id = p.journal_entry_id and l.account_id = 7 where p.id in (:dep_a, :dep_b) \gset
select (:'dep_lines'::bigint[])[2] as dep_b_line \gset
insert into accounting.bank_statement_line (journal_id, date, label, amount) values (3, '2026-12-15', 'Two deposits', 300) returning id as sl_both \gset
select accounting.statement_line_reconcile(:sl_both, :'dep_lines') \g /dev/null
select pg_temp.eq((select count(*) from accounting.bank_statement_link where statement_line_id = :sl_both), 2::bigint, 'a statement line records every entry it links');
insert into accounting.bank_statement_line (journal_id, date, label, amount) values (3, '2026-12-16', 'Deposit B', 200) returning id as sl_b \gset
select pg_temp.fails(format('select accounting.statement_line_reconcile(%s, array[%s])', :sl_b, :dep_b_line), 'link_used', 'the second payment of a combined credit is held too');
select pg_temp.fails(format('delete from accounting.bank_statement_link where statement_line_id = %s', :sl_both), 'written_by_actions', 'links are written by the actions only');
select pg_temp.eq(accounting.bank_line_unreconcile(:sl_both), 'unlinked', 'undoing the combined credit unlinks both payments');
select pg_temp.eq(accounting.statement_line_reconcile(:sl_b, array[:dep_b_line]), (select journal_entry_id from accounting.payment where id = :dep_b), 'then the payment links on its own');
select pg_temp.fails(format('update accounting.bank_statement_line set journal_entry_id = null where id = %s', :sl_right), 'action_only', 'the reconciled entry is set by the actions');

-- a tax distribution booked on posted entries stays
select pg_temp.fails($$delete from accounting.tax_distribution where tax_id = 1 and document_type = 'invoice'$$, 'tax_distribution_used', 'a tax distribution in use cannot be deleted');
insert into accounting.tax_distribution (tax_id, document_type, account_id, factor_percent) values (1, 'invoice', 5, 0) returning id as spare_distribution \gset
delete from accounting.tax_distribution where id = :spare_distribution;
select pg_temp.eq((select count(*) from accounting.tax_distribution where id = :spare_distribution), 0::bigint, 'an unused one can');

-- vendor bill approval: by a person, not the author nor the person an author agent answers to; it covers party, currency,
-- lines and total
select set_config('app.user_id', '1', false) \g /dev/null
update core.company set settings = settings || '{"bill_approval_threshold": "1000"}' where id = 1;
select set_config('app.user_id', :'agent', false) \g /dev/null
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, ref) values (2, 'vendor_bill', :supplier, '2026-12-15', 1, 'LS-1') returning id as agent_bill \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (:agent_bill, 'product', 'Shelving', 1, 2000, '{}', 4);
select pg_temp.fails(format('select accounting.journal_entry_approve(%s)', :agent_bill), 'approver_agent', 'approval: an agent does not approve, its own bill included');
select set_config('app.user_id', :'approver', false) \g /dev/null
select pg_temp.fails(format('select accounting.journal_entry_approve(%s)', :agent_bill), 'approver_is_author', 'approval: nor does the person the agent answers to');
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, ref, created_by) values (2, 'vendor_bill', :supplier, '2026-12-15', 1, 'LS-2', :clerk) returning id as own_bill \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (:own_bill, 'product', 'Racking', 1, 3000, '{}', 4);
select pg_temp.fails(format('select accounting.journal_entry_approve(%s)', :own_bill), 'approver_is_author', 'approval: nor the approver''s own bill, whoever it claims to be from');
select set_config('app.user_id', :'clerk', false) \g /dev/null
insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, ref) values (2, 'vendor_bill', :supplier, '2026-12-16', 1, 'LS-3') returning id as clerk_bill \gset
insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids, account_id) values (:clerk_bill, 'product', 'Ladders', 2, 750, '{}', 4);
select set_config('app.user_id', :'approver', false) \g /dev/null
select accounting.journal_entry_approve(:clerk_bill) \g /dev/null
select pg_temp.eq((select approved_by from accounting.journal_entry where id = :clerk_bill), :approver::bigint, 'approval: another person approves the clerk''s bill');
select set_config('app.user_id', :'clerk', false) \g /dev/null
update accounting.journal_entry set party_id = 11 where id = :clerk_bill;
select pg_temp.eq((select string_agg(code, ',') from accounting.journal_entry_blockers(array[:clerk_bill])), 'approval_required', 'approval: a bill moved to another vendor needs approving again');
update accounting.journal_entry set party_id = :supplier where id = :clerk_bill;
update accounting.journal_line set quantity = 1, unit_price = 1500 where journal_entry_id = :clerk_bill and kind = 'product';
select pg_temp.eq((select string_agg(code, ',') from accounting.journal_entry_blockers(array[:clerk_bill])), 'approval_required', 'approval: so does a bill whose lines changed, even at the same total');
select pg_temp.fails(format('select accounting.journal_entry_post(%s)', :clerk_bill), 'approval_required', 'approval: and it is not posted before');
select set_config('app.user_id', :'approver', false) \g /dev/null
select accounting.journal_entry_approve(:clerk_bill) \g /dev/null
select pg_temp.eq(accounting.journal_entry_post(:clerk_bill) like 'BILL/2026/%', true, 'approval: approved again, it posts');
select set_config('app.user_id', '1', false) \g /dev/null
update core.company set settings = settings - 'bill_approval_threshold' where id = 1;
-- the drafts and statement lines of this section go, so later suites start from the same books
delete from accounting.journal_entry where id in (:agent_bill, :own_bill, :empty, :manual);
delete from accounting.bank_statement_line where id in (:sl_wrong, :sl_again, :sl_both);
