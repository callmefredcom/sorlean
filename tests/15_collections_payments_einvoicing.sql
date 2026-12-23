-- Collections, payments and e-invoicing (sql/23_collections_payments_einvoicing.sql): dunning levels, fees, pause and
-- sales block; IBAN / BIC / creditor id checks; SEPA pain.001 / pain.008 files; Peppol UBL and CII e-invoices and the queue.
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

-- account checks: ISO 13616 IBAN, ISO 9362 BIC, EPC creditor identifier
select pg_temp.eq(accounting.iban_check('BE16 9990 0001 0174'), true, 'IBAN with spaces is valid');
select pg_temp.eq(accounting.iban_check('GB82WEST12345698765432'), true, 'IBAN registry example is valid');
select pg_temp.eq(accounting.iban_check('BE16999000010175'), false, 'IBAN with a wrong check digit is refused');
select pg_temp.eq(accounting.iban_check('BE1699900001017'), false, 'IBAN with the wrong length for its country is refused');
select pg_temp.eq(accounting.bic_check('LERPBEB0') and accounting.bic_check('lerpbeb0xxx') and not accounting.bic_check('LERP1EB0'), true, 'BIC format');
select pg_temp.eq(accounting.sepa_creditor_id_check('DE98ZZZ09999999999') and not accounting.sepa_creditor_id_check('DE97ZZZ09999999999'), true, 'creditor identifier check digits');

-- shared set-up: the company with VAT, address and a bank account; a customer; levels with fees
update core.party set vat = 'BE0477472701', street = 'Rue de la Loi 1', zip = '1000', city = 'Brussels', email = 'billing@acme.test' where id = 1;
insert into core.bank (id, name, bic, country_id) overriding system value values (900, 'Test Bank', 'LERPBEB0', 1);
insert into core.party_bank_account (id, party_id, bank_id, account_number, company_id) overriding system value values (900, 1, 900, 'BE16999000010174', 1);
update accounting.journal set bank_account_id = 900 where id = 3;
insert into core.party (id, name, is_customer, email, country_id, vat, street, zip, city) overriding system value
values (900, 'Dunning Customer NV', true, 'ap@dunning.test', 1, 'BE0403170701', 'Meir 10', '2000', 'Antwerp');
insert into accounting.account (id, code, name, type, company_id) overriding system value values (900, 'D75490', 'Reminder fees (dunning test)', 'other_income', 1);
insert into accounting.dunning_level (id, company_id, sequence, name, days_overdue, fee_amount, fee_account_id, send_email, block_sales) overriding system value values
  (901, 1, 1, 'Friendly reminder', 7, 0, null, true, false),
  (902, 1, 2, 'Second reminder', 21, 15, 900, true, false),
  (903, 1, 3, 'Formal notice', 45, 40, 900, false, true);
select pg_temp.fails($$insert into accounting.dunning_level (company_id, sequence, name, days_overdue) values (1, 4, 'Too early', 30)$$, 'dunning_level_order', 'a higher level needs more days overdue');

do $$
declare inv_a bigint; inv_b bigint; r jsonb; d accounting.dunning; v_fees int; so bigint; v_letter jsonb;
begin
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 900, '2026-09-01', 1) returning id into inv_a;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv_a, 'product', 'Audit', 1, 100, '{1}');
  perform accounting.journal_entry_post(inv_a);
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id) values (1, 'customer_invoice', 900, '2026-09-20', 1) returning id into inv_b;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, tax_ids) values (inv_b, 'product', 'Follow-up', 2, 100, '{1}');
  perform accounting.journal_entry_post(inv_b);

  r := accounting.dunning_run(1, '2026-09-05');
  perform pg_temp.eq((r ->> 'letters')::int, 0, 'dunning: 4 days late is below the first level');
  r := accounting.dunning_run(1, '2026-09-10');
  perform pg_temp.eq((r ->> 'letters')::int || '/' || (r ->> 'invoices_moved'), '1/1', 'dunning: 9 days late reaches level 1 (one letter, one invoice)');
  select * into d from accounting.dunning where company_id = 1 and party_id = 900;
  perform pg_temp.eq(d.level_id, 901::bigint, 'dunning: party at level 1');
  perform pg_temp.eq((select count(*) from comms.delivery dl join accounting.dunning_entry e on e.message_id = dl.message_id
                       where e.journal_entry_id = inv_a and dl.channel = 'email' and dl.address = 'ap@dunning.test'), 1::bigint, 'dunning: letter queued as e-mail to the customer');
  r := accounting.dunning_run(1, '2026-09-10');
  perform pg_temp.eq((r ->> 'letters')::int, 0, 'dunning: a second run the same day sends nothing');

  r := accounting.dunning_run(1, '2026-09-25');
  perform pg_temp.eq((r ->> 'fees_posted')::int || '/' || (r ->> 'fee_total'), '1/15.00', 'dunning: 24 days late reaches level 2 with its fee');
  select * into d from accounting.dunning where company_id = 1 and party_id = 900;
  perform pg_temp.eq(d.level_id || '/' || d.next_action_on, '902/2026-10-16', 'dunning: level 2, next step when the oldest invoice is 45 days late');
  perform pg_temp.eq((select sum(l.balance_due) from accounting.dunning_entry e join accounting.journal_line l on l.journal_entry_id = e.fee_entry_id
                       where e.dunning_id = d.id and l.account_id = 1), 15.00, 'dunning: fee is an open receivable of the customer');
  r := accounting.dunning_run(1, '2026-09-26');
  r := accounting.dunning_run(1, '2026-10-01');   -- invoice B reaches level 1: a letter, but no new fee
  perform pg_temp.eq((r ->> 'letters')::int || '/' || (r ->> 'fees_posted'), '1/0', 'dunning: second invoice reaches level 1 without fee');
  select count(distinct fee_entry_id) into v_fees from accounting.dunning_entry where dunning_id = d.id;
  perform pg_temp.eq(v_fees, 1, 'dunning: the level 2 fee was posted exactly once');
  perform pg_temp.eq((select level_id from accounting.dunning where id = d.id), 902::bigint, 'dunning: party stays at its highest level');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.dunning.level_reached' and entity_id = d.id), 3::bigint, 'dunning: level_reached emitted per letter');

  -- pause, then resume and reach the blocking level
  perform accounting.dunning_pause(900, current_date + 30);
  r := accounting.dunning_run(1, '2026-10-20');
  perform pg_temp.eq((r ->> 'paused')::int || '/' || (select level_id from accounting.dunning where id = d.id), '1/902', 'dunning: paused party is skipped');
  perform accounting.dunning_pause(900, null);
  r := accounting.dunning_run(1, '2026-10-20');
  select * into d from accounting.dunning where id = d.id;
  perform pg_temp.eq(d.level_id || '/' || d.is_blocked || '/' || (r ->> 'fees_posted'), '903/true/1', 'dunning: level 3 reached, sales blocked, its fee posted');
  v_letter := accounting.dunning_letter_data(d.id);
  perform pg_temp.eq(jsonb_array_length(v_letter -> 'invoices') || '/' || (v_letter #>> '{totals,fees}') || '/' || (v_letter #>> '{doc,label}'),
                     '2/55.00/Formal notice', 'dunning: letter data lists both invoices and the open fees');
  insert into sales.sales_order (party_id) values (900) returning id into so;
  insert into sales.sales_order_line (order_id, variant_id, quantity) values (so, (select id from catalog.variant where product_id = 2), 1);
  begin
    perform sales.order_confirm(so);
    raise exception 'ASSERT blocked customer could confirm an order';
  exception when sqlstate 'ERP01' then
    perform pg_temp.eq(sqlerrm like 'party_dunning_blocked%', true, 'dunning: a blocked customer cannot have orders confirmed');
  end;

  -- the customer pays: it leaves the ladder
  perform accounting.register_payment(array[inv_a, inv_b], 3);
  r := accounting.dunning_run(1, '2026-10-21');
  select * into d from accounting.dunning where id = d.id;
  perform pg_temp.eq((r ->> 'cleared')::int || '/' || coalesce(d.level_id::text, 'none') || '/' || d.is_blocked, '1/none/false', 'dunning: paid customer is cleared and unblocked');
end $$;
select pg_temp.fails($$select accounting.dunning_pause(900, current_date - 1)$$, 'pause_in_past', 'dunning: a pause cannot end in the past');
select pg_temp.eq(exists (select 1 from core.job where name = 'accounting.dunning_run' and active), true, 'dunning: daily job registered');

-- SEPA credit transfer (pain.001.001.09)
insert into core.party (id, name, is_supplier, country_id) overriding system value values (901, 'Bad Account BV', true, 1), (902, 'Good Supplier BV', true, 1);
insert into core.party_bank_account (party_id, bank_id, account_number) values (902, 900, 'NL40LERP0000000101'), (901, null, 'BE16999000010175');
insert into accounting.payment (id, direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo) overriding system value values
  (900, 'outbound', 'supplier', 902, 300.10, 1, 3, 'Bill 2026/0042 & co'),
  (901, 'outbound', 'supplier', 902, 1250.45, 1, 3, 'Bill 2026/0043'),
  (902, 'outbound', 'supplier', 901, 10, 1, 3, null),
  (903, 'outbound', 'supplier', 902, 10, 2, 3, null);
select pg_temp.fails($$select accounting.payment_batch_generate(1, 3, '{902}')$$, 'iban_invalid', 'sepa: a payee with an invalid IBAN is refused');
select pg_temp.fails($$select accounting.payment_batch_generate(1, 3, '{903}')$$, 'sepa_currency', 'sepa: only EUR payments');
select pg_temp.fails($$select accounting.payment_batch_generate(1, 2, '{900}')$$, 'journal_type', 'sepa: the journal must be a bank journal');

-- payee accounts: a credit transfer pays only an account a second person confirmed
insert into core.party (name, kind, company_id) values ('Pay Clerk', 'person', 1), ('Pay Accountant', 'person', 1), ('Pay Agent', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case name when 'Pay Agent' then 'agent' else 'internal' end, 1 from core.party where name like 'Pay %' and kind = 'person';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on r.code in ('employee', 'accountant') where u.login like 'pay.%';
insert into core.user_company (user_id, company_id) select id, 1 from core.app_user where login like 'pay.%' on conflict do nothing;
select id as clerk from core.app_user where login = 'pay.clerk' \gset
select id as acct from core.app_user where login = 'pay.accountant' \gset
select id as agent from core.app_user where login = 'pay.agent' \gset
select id as nl_acc from core.party_bank_account where party_id = 902 \gset
select pg_temp.fails($$select accounting.payment_batch_generate(1, 3, '{900}')$$, 'bank_account_untrusted', 'sepa: an unconfirmed payee account is refused');
select pg_temp.fails(format('update core.party_bank_account set trusted = true where id = %s', :nl_acc), 'action_only', 'sepa: trusted cannot be set directly');
select set_config('app.user_id', :'clerk', false) \g /dev/null
update core.party_bank_account set account_number = 'BE68539007547034' where id = :nl_acc;
update core.party_bank_account set account_number = 'NL40LERP0000000101' where id = :nl_acc;
select pg_temp.fails(format('select core.party_bank_account_trust(%s)', :nl_acc), 'trust_own_change', 'sepa: whoever changed the IBAN cannot confirm it');
select set_config('app.user_id', :'agent', false) \g /dev/null
select pg_temp.fails(format('select core.party_bank_account_trust(%s)', :nl_acc), 'trust_agent', 'sepa: an agent cannot confirm an account');
select set_config('app.user_id', :'acct', false) \g /dev/null
select core.party_bank_account_trust(:nl_acc) \g /dev/null
select pg_temp.eq((select trusted from core.party_bank_account where id = :nl_acc), true, 'sepa: a second person confirms the account');
select set_config('app.user_id', '1', false) \g /dev/null
do $$
declare b bigint; b2 bigint; x jsonb; doc xml; ns text[] := array[array['p', 'urn:iso:std:iso:20022:tech:xsd:pain.001.001.09']]; bt accounting.payment_batch;
begin
  b := accounting.payment_batch_generate(1, 3, '{900,901}');
  select * into bt from accounting.payment_batch where id = b;
  perform pg_temp.eq(bt.kind || '/' || bt.payment_count || '/' || bt.control_sum, 'credit_transfer/2/1550.55', 'sepa: credit transfer batch with count and control sum');
  perform pg_temp.fails(format('select accounting.payment_batch_generate(1, 3, %L)', '{900}'), 'payment_batched', 'sepa: a payment goes in one batch only');
  x := accounting.payment_batch_export(b);
  doc := xmlparse(document x ->> 'content');
  perform pg_temp.eq((xpath('/p:Document/p:CstmrCdtTrfInitn/p:GrpHdr/p:CtrlSum/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/p:Document/p:CstmrCdtTrfInitn/p:GrpHdr/p:NbOfTxs/text()', doc, ns))[1]::text, '1550.55/2', 'sepa: pain.001 is well-formed with control sum and count');
  perform pg_temp.eq(round((xpath('sum(//p:CdtTrfTxInf/p:Amt/p:InstdAmt)', doc, ns))[1]::text::numeric, 2), 1550.55, 'sepa: transaction amounts add up to the control sum');
  perform pg_temp.eq((xpath('//p:GrpHdr/p:MsgId/text()', doc, ns))[1]::text = bt.message_id
                     and (xpath('//p:DbtrAcct/p:Id/p:IBAN/text()', doc, ns))[1]::text = 'BE16999000010174'
                     and (xpath('//p:CdtTrfTxInf[1]/p:CdtrAcct/p:Id/p:IBAN/text()', doc, ns))[1]::text = 'NL40LERP0000000101'
                     and (xpath('//p:CdtTrfTxInf[1]/p:RmtInf/p:Ustrd/text()', doc, ns))[1]::text = 'Bill 2026/0042 co', true, 'sepa: message id, accounts and SEPA-safe remittance text');
  perform pg_temp.eq((select state from accounting.payment_batch where id = b) || '/' || (select count(*) from core.attachment where entity = 'accounting.payment_batch' and entity_id = b),
                     'exported/1', 'sepa: exported and stored as an attachment');
  perform accounting.payment_batch_mark_sent(b);
  perform pg_temp.eq(accounting.payment_batch_done(b), 2, 'sepa: done posts the draft payments');
  perform pg_temp.eq((select count(*) from accounting.payment where id in (900, 901) and state = 'posted'), 2::bigint, 'sepa: payments posted');
end $$;
update core.party_bank_account set holder_name = 'Good Supplier B.V.' where id = :nl_acc;
select pg_temp.eq((select trusted from core.party_bank_account where id = :nl_acc), true, 'sepa: renaming the holder keeps the confirmation');

-- batch lines are frozen by payment_batch_generate: the file is built from them and checked against the batch and its payments
insert into accounting.payment (id, direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo) overriding system value values
  (914, 'outbound', 'supplier', 902, 410, 1, 3, 'Bill 2026/0044');
select set_config('app.user_id', :'acct', false) \g /dev/null
select accounting.payment_batch_generate(1, 3, '{914}') as frozen_batch \gset
select pg_temp.fails(format('update accounting.payment_batch_line set iban = %L where batch_id = %s', 'BE68539007547034', :frozen_batch), 'written_by_actions', 'sepa: a batch line''s IBAN cannot be changed');
select pg_temp.fails(format('update accounting.payment_batch_line set amount = 1 where batch_id = %s', :frozen_batch), 'written_by_actions', 'sepa: nor its amount');
select pg_temp.fails(format('delete from accounting.payment_batch_line where batch_id = %s', :frozen_batch), 'written_by_actions', 'sepa: nor a line removed');
select pg_temp.fails(format('update accounting.payment_batch set control_sum = 1 where id = %s', :frozen_batch), 'written_by_actions', 'sepa: nor the control sum');
update accounting.payment set amount = 4100 where id = 914;
select pg_temp.fails(format('select accounting.payment_batch_export(%s)', :frozen_batch), 'batch_altered', 'sepa: a payment changed after batching is not exported');
update accounting.payment set amount = 410 where id = 914;
update accounting.payment_batch set execution_on = current_date + 3 where id = :frozen_batch;
select pg_temp.eq((select accounting.payment_batch_export(:frozen_batch) ->> 'filename') like '%.pain001.xml', true, 'sepa: as batched, it exports, a draft''s execution date moved');
select pg_temp.fails(format('delete from accounting.payment_batch where id = %s', :frozen_batch), 'batch_not_deletable', 'sepa: an exported batch is kept');
select accounting.payment_batch_cancel(:frozen_batch) \g /dev/null
select pg_temp.eq((select count(*) from accounting.payment_batch_line where batch_id = :frozen_batch), 0::bigint, 'sepa: cancelling the batch releases its payments');

-- a payee account corrected after batching: the frozen line would still pay the old account, so the export refuses until the
-- batch is remade, and the invariants name a batch on its way to an account nobody confirmed, whatever path got it there
select accounting.payment_batch_generate(1, 3, '{914}') as changed_batch \gset
update core.party_bank_account set account_number = 'NL91ABNA0417164300' where id = :nl_acc;
select pg_temp.fails(format('select accounting.payment_batch_export(%s)', :changed_batch), 'bank_account_changed', 'sepa: a payee account corrected after batching is not exported');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'batch_pays_unconfirmed' and entity_id = :changed_batch), 1::bigint, 'sepa: the invariants name a batch on its way to an unconfirmed account');
update core.party_bank_account set account_number = 'NL40LERP0000000101' where id = :nl_acc;
select pg_temp.fails(format('select accounting.payment_batch_export(%s)', :changed_batch), 'bank_account_changed', 'sepa: nor once restored, until a second person confirms it again');
select accounting.payment_batch_cancel(:changed_batch) \g /dev/null
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'batch_pays_unconfirmed'), 0::bigint, 'sepa: a cancelled batch pays nothing');
select set_config('app.user_id', '1', false) \g /dev/null

-- another company's accountant reaches none of this company's ledger, batches, dunning or rates
insert into core.party (name, kind, company_id) values ('Other Accountant', 'person', 2) returning id as other_p \gset
insert into core.app_user (login, party_id, kind, company_id) values ('other.accountant', :other_p, 'internal', 2) returning id as other_acct \gset
insert into core.user_role (user_id, role_id) select :other_acct, id from core.role where code = 'accountant';
insert into core.user_company (user_id, company_id) values (:other_acct, 2) on conflict do nothing;
select array_agg(id) as acme_lines from (select l.id from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                                          where l.company_id = 1 and m.state = 'posted' and l.account_id = 1 order by l.id limit 2) x \gset
select set_config('app.user_id', :'other_acct', false), set_config('app.company_ids', '2', false) \g /dev/null
select pg_temp.fails(format('select accounting.reconcile(%L)', :'acme_lines'), 'not_found', 'companies: lines of another company are not reconciled');
select pg_temp.fails(format('select accounting.unreconcile(%L)', :'acme_lines'), 'not_found', 'companies: nor unreconciled');
select pg_temp.fails($$select accounting.payment_batch_generate(1, 3, '{914}')$$, 'not_found', 'companies: nor batched');
select pg_temp.fails($$select accounting.dunning_run(1, '2026-10-21')$$, 'not_found', 'companies: nor dunned');
select pg_temp.fails($$select core.set_rates('{"USD": 9}', '2026-10-21', 1)$$, 'not_found', 'companies: nor given exchange rates');
select pg_temp.fails($$select accounting.revalue_open_items(1, '2026-10-21')$$, 'not_found', 'companies: nor revalued');
select pg_temp.fails($$select accounting.transaction_done(1001)$$, 'not_found', 'companies: nor their online payments confirmed');
select set_config('app.user_id', '1', false), set_config('app.company_ids', '1', false) \g /dev/null
update core.party_bank_account set account_number = 'BE68539007547034' where id = :nl_acc;
select pg_temp.eq((select trusted from core.party_bank_account where id = :nl_acc), false, 'sepa: a changed IBAN must be confirmed again');

-- SEPA direct debit (pain.008.001.08) under a mandate
update core.company set settings = settings || '{"sepa_creditor_id": "DE98ZZZ09999999999"}' where id = 1;
insert into core.party_bank_account (id, party_id, account_number) overriding system value values (901, 900, 'BE78999000040486');
select pg_temp.fails($$insert into accounting.sepa_mandate (party_id, party_bank_account_id, reference, signed_on) values (900, 901, 'MANDATE#1', current_date)$$,
                     'mandate_reference_invalid', 'sepa: mandate reference outside the SEPA character set is refused');
insert into accounting.sepa_mandate (id, party_id, party_bank_account_id, reference, signed_on, scheme) overriding system value values (900, 900, 901, 'MNDT-900-001', '2026-01-15', 'CORE');
insert into accounting.payment (id, direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo) overriding system value values
  (904, 'inbound', 'customer', 900, 99.99, 1, 3, 'Subscription December'),
  (905, 'inbound', 'customer', 10, 50, 1, 3, null);
select pg_temp.fails($$select accounting.payment_batch_generate(1, 3, '{905}')$$, 'mandate_missing', 'sepa: direct debit needs an active mandate');
do $$
declare b bigint; x jsonb; doc xml; ns text[] := array[array['p', 'urn:iso:std:iso:20022:tech:xsd:pain.008.001.08']];
begin
  b := accounting.payment_batch_generate(1, 3, '{904}');
  x := accounting.payment_batch_export(b);
  doc := xmlparse(document x ->> 'content');
  perform pg_temp.eq((xpath('//p:PmtTpInf/p:LclInstrm/p:Cd/text()', doc, ns))[1]::text || '/' || (xpath('//p:PmtTpInf/p:SeqTp/text()', doc, ns))[1]::text || '/' ||
                     (xpath('//p:MndtRltdInf/p:MndtId/text()', doc, ns))[1]::text || '/' || (xpath('//p:CdtrSchmeId//p:Othr/p:Id/text()', doc, ns))[1]::text || '/' ||
                     (xpath('//p:DrctDbtTxInf/p:InstdAmt/text()', doc, ns))[1]::text,
                     'CORE/FRST/MNDT-900-001/DE98ZZZ09999999999/99.99', 'sepa: pain.008 carries scheme, sequence, mandate, creditor id and amount');
  perform accounting.payment_batch_done(b);
  perform pg_temp.eq((select sequence_type from accounting.sepa_mandate where id = 900), 'RCUR', 'sepa: first collection turns the mandate recurring');
end $$;

-- e-invoicing: Peppol BIS 3.0 UBL and CII
insert into accounting.tax (id, name, usage, amount, legal_notes) overriding system value values
  (900, '0% EU G', 'sale', 0, 'Intra-Community supply of goods exempt from VAT (Article 138 of Directive 2006/112/EC).');
do $$
declare inv bigint; cn bigint; x jsonb; doc xml; e bigint; e2 bigint; v_draft bigint;
        ns text[] := array[array['i', 'urn:oasis:names:specification:ubl:schema:xsd:Invoice-2'],
                           array['cac', 'urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2'],
                           array['cbc', 'urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2'],
                           array['c', 'urn:oasis:names:specification:ubl:schema:xsd:CreditNote-2'],
                           array['rsm', 'urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100'],
                           array['ram', 'urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100']];
begin
  insert into accounting.journal_entry (journal_id, type, party_id, invoiced_on, currency_id, ref) values (1, 'customer_invoice', 900, '2026-11-02', 1, 'PO-7781') returning id into inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, quantity, unit_price, discount, tax_ids, unit_id) values
    (inv, 'product', 'Consulting', 2, 100, 0, '{1}', 3), (inv, 'product', 'Spare part', 1, 62.5, 20, '{900}', 1);
  select id into v_draft from accounting.journal_entry where id = inv;
  perform pg_temp.fails(format('select accounting.einvoice_ubl(%s)', inv), 'einvoice_not_posted', 'einvoice: a draft cannot be sent');
  perform accounting.journal_entry_post(inv);
  x := accounting.einvoice_ubl(inv);
  doc := xmlparse(document x ->> 'content');
  perform pg_temp.eq((xpath('/i:Invoice/cbc:CustomizationID/text()', doc, ns))[1]::text, 'urn:cen.eu:en16931:2017#compliant#urn:fdc:peppol.eu:2017:poacc:billing:3.0', 'einvoice: Peppol BIS 3.0 customization id');
  perform pg_temp.eq((xpath('/i:Invoice/cac:LegalMonetaryTotal/cbc:TaxExclusiveAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:TaxTotal/cbc:TaxAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:LegalMonetaryTotal/cbc:PayableAmount/text()', doc, ns))[1]::text, '250.00/42.00/292.00', 'einvoice: UBL totals');
  perform pg_temp.eq((xpath('count(/i:Invoice/cac:TaxTotal/cac:TaxSubtotal)', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:TaxTotal/cac:TaxSubtotal[cac:TaxCategory/cbc:ID="S"]/cbc:TaxableAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:TaxTotal/cac:TaxSubtotal[cac:TaxCategory/cbc:ID="K"]/cbc:TaxableAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:TaxTotal/cac:TaxSubtotal[cac:TaxCategory/cbc:ID="K"]/cac:TaxCategory/cbc:TaxExemptionReasonCode/text()', doc, ns))[1]::text,
                     '2/200.00/50.00/VATEX-EU-IC', 'einvoice: tax subtotals S 21% and K with exemption code');
  perform pg_temp.eq((xpath('/i:Invoice/cac:AccountingCustomerParty/cac:Party/cbc:EndpointID/@schemeID', doc, ns))[1]::text || ':' ||
                     (xpath('/i:Invoice/cac:AccountingCustomerParty/cac:Party/cbc:EndpointID/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:AccountingSupplierParty/cac:Party/cac:PartyTaxScheme/cbc:CompanyID/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:PaymentMeans/cac:PayeeFinancialAccount/cbc:ID/text()', doc, ns))[1]::text,
                     '0208:0403170701/BE0477472701/BE16999000010174', 'einvoice: endpoint ids, seller VAT and IBAN');
  perform pg_temp.eq((xpath('count(/i:Invoice/cac:InvoiceLine)', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:InvoiceLine[1]/cbc:InvoicedQuantity/@unitCode', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cac:InvoiceLine[2]/cac:Price/cbc:PriceAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/i:Invoice/cbc:BuyerReference/text()', doc, ns))[1]::text,
                     '2/HUR/50/PO-7781', 'einvoice: lines with unit code, net price after discount, buyer reference');
  -- credit note
  cn := accounting.journal_entry_reverse(inv, '2026-11-05', 'returned');
  doc := xmlparse(document accounting.einvoice_ubl(cn) ->> 'content');
  perform pg_temp.eq((xpath('/c:CreditNote/cbc:CreditNoteTypeCode/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/c:CreditNote/cac:BillingReference/cac:InvoiceDocumentReference/cbc:ID/text()', doc, ns))[1]::text || '/' ||
                     (xpath('/c:CreditNote/cac:LegalMonetaryTotal/cbc:TaxInclusiveAmount/text()', doc, ns))[1]::text,
                     '381/' || (select name from accounting.journal_entry where id = inv) || '/292.00', 'einvoice: credit note references the invoice');
  -- CII (Factur-X EN 16931)
  doc := xmlparse(document accounting.einvoice_cii(inv) ->> 'content');
  perform pg_temp.eq((xpath('//rsm:ExchangedDocument/ram:TypeCode/text()', doc, ns))[1]::text || '/' ||
                     (xpath('//ram:SpecifiedTradeSettlementHeaderMonetarySummation/ram:GrandTotalAmount/text()', doc, ns))[1]::text || '/' ||
                     (xpath('count(//ram:ApplicableHeaderTradeSettlement/ram:ApplicableTradeTax)', doc, ns))[1]::text || '/' ||
                     (xpath('//rsm:ExchangedDocumentContext/ram:GuidelineSpecifiedDocumentContextParameter/ram:ID/text()', doc, ns))[1]::text,
                     '380/292.00/2/urn:cen.eu:en16931:2017', 'einvoice: CII type, grand total, VAT breakdown and EN 16931 guideline');
  -- the queue
  e := accounting.einvoice_queue(inv, 'peppol_bis3');
  perform pg_temp.eq((select state || '/' || format from accounting.edi_document where id = e), 'to_send/peppol_bis3', 'einvoice: queued in edi_document');
  -- by now the credit note settled the invoice: the payload shows it as prepaid, nothing left to pay
  perform pg_temp.eq((select convert_from(a.content, 'UTF8') like '%<cbc:TaxInclusiveAmount currencyID="EUR">292.00</cbc:TaxInclusiveAmount><cbc:PrepaidAmount currencyID="EUR">292.00</cbc:PrepaidAmount><cbc:PayableAmount currencyID="EUR">0.00</cbc:PayableAmount>%'
                        from accounting.edi_document d join core.attachment a on a.id = d.attachment_id where d.id = e), true, 'einvoice: payload stored as an attachment, settled amount as prepaid');
  e2 := accounting.einvoice_queue(inv, 'peppol_bis3');
  perform pg_temp.eq(e2 = e and (select count(*) from core.attachment where entity = 'accounting.journal_entry' and entity_id = inv and mime_type = 'application/xml') = 1,
                     true, 'einvoice: queueing again regenerates the same document');
  update accounting.edi_document set state = 'sent' where id = e;
  perform pg_temp.fails(format('select accounting.einvoice_queue(%s)', inv), 'einvoice_already_sent', 'einvoice: a transmitted invoice is not queued again');
  perform pg_temp.fails(format('select accounting.einvoice_ubl(%s)', (select id from accounting.journal_entry where type = 'vendor_bill' and state = 'posted' limit 1)),
                        'einvoice_type', 'einvoice: vendor bills are not e-invoiced');
end $$;
