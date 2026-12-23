-- Payee bank accounts need a second person (tests/15_collections_payments_einvoicing.sql):
--   * core.party_bank_account.trusted becomes action-only: only core.party_bank_account_trust sets it, and it refuses
--     whoever created the account or changed its number, bank or party, and agents. The table is now audited.
--   * changing an account's number, bank or party clears trusted.
--   * accounting.payment_batch_generate refuses a credit transfer to an account that is not trusted (bank_account_untrusted).
--   * the demo seeds confirm their accounts through the action.
-- Existing accounts keep their trusted value: review the trusted ones once, since anyone could set the flag before.

comment on table core.party_bank_account is 'Bank account (IBAN or local number) of a party or of the company itself. | flags: audited';
comment on column core.party_bank_account.trusted is '[action-only] Confirmed by a second person (core.party_bank_account_trust): a credit transfer only pays a confirmed account. Changing the account number, bank or party clears it.';

-- Payee accounts: a credit transfer pays only an account a second person confirmed, so whoever enters or changes an IBAN
-- (a person, an import or an agent) cannot also send money to it.
create or replace function core.party_bank_account_trust(p_account_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.party_bank_account', p_account_id, 'write');
  if core.uid() is not null then
    if (select kind from core.app_user where id = core.uid()) = 'agent' then
      perform core.fail('trust_agent', 'an agent cannot confirm a bank account', 'A member of staff confirms it.');
    end if;
    if exists (select 1 from core.party_bank_account where id = p_account_id and created_by = core.uid())
       or exists (select 1 from core.audit_log where entity = 'core.party_bank_account' and entity_id = p_account_id and user_id = core.uid()
                    and (operation = 'insert' or changes ?| array['account_number', 'bank_id', 'party_id'])) then
      perform core.fail('trust_own_change', 'you entered or changed this bank account, so someone else confirms it', 'Ask a colleague to check the account with the party and confirm it.');
    end if;
  end if;
  update core.party_bank_account set trusted = true where id = p_account_id and not trusted;
end $$;
comment on function core.party_bank_account_trust(bigint) is '@action Confirm a bank account after checking it with its owner: credit transfers can then pay it. Refused to whoever created it or changed its account number, bank or party, and to agents. [when trusted in (false)]';

create or replace function core.party_bank_account_untrust() returns trigger language plpgsql as $$
begin
  new.trusted := false;
  return new;
end $$;
drop trigger if exists party_bank_account_untrust on core.party_bank_account;
create trigger party_bank_account_untrust before update of account_number, bank_id, party_id on core.party_bank_account
  for each row when (old.account_number is distinct from new.account_number or old.bank_id is distinct from new.bank_id or old.party_id is distinct from new.party_id)
  execute function core.party_bank_account_untrust();

create or replace function accounting.payment_batch_generate(p_company_id bigint, p_journal_id bigint, p_payment_ids bigint[]) returns bigint
language plpgsql set app.action = 'on' as $$
declare j accounting.journal; v_iban text; v_dir text; v_kind text; v_eur bigint := (select id from core.currency where code = 'EUR');
        v_batch bigint; v_name text; p record; v_acc record; v_mandate accounting.sepa_mandate; v_n int; v_dirs int;
begin
  perform core.require('accounting', 'write');
  if coalesce(cardinality(p_payment_ids), 0) = 0 then perform core.fail('batch_empty', 'give at least one payment', null, 'payment_ids'); end if;
  select * into j from accounting.journal where id = p_journal_id and company_id = p_company_id;
  if not found or j.type <> 'bank' then
    perform core.fail('journal_type', 'a SEPA batch needs a bank journal of the company', null, 'journal_id');
  end if;
  select account_number into v_iban from core.party_bank_account where id = j.bank_account_id;
  if not accounting.iban_check(v_iban) then
    perform core.fail('journal_iban_missing', format('bank journal %s has no valid IBAN', j.code), 'Set journal.bank_account_id to a company bank account with a valid IBAN.', 'journal_id');
  end if;
  select count(*), min(direction), count(distinct direction) into v_n, v_dir, v_dirs
    from accounting.payment where id = any(p_payment_ids) and company_id = p_company_id;
  if v_n <> cardinality(p_payment_ids) then
    perform core.fail('not_found', 'some payments do not exist in this company', null, 'payment_ids');
  end if;
  if v_dirs > 1 then perform core.fail('batch_mixed', 'payments of one batch all go out (credit transfer) or all come in (direct debit)', null, 'payment_ids'); end if;
  v_kind := case v_dir when 'outbound' then 'credit_transfer' else 'direct_debit' end;
  if exists (select 1 from accounting.payment where id = any(p_payment_ids) and (currency_id <> v_eur or amount <= 0 or state = 'cancelled')) then
    perform core.fail('sepa_currency', 'SEPA payments must be positive amounts in EUR and not cancelled', null, 'payment_ids');
  end if;
  if exists (select 1 from accounting.payment_batch_line where payment_id = any(p_payment_ids)) then
    perform core.fail('payment_batched', 'some payments are already in a batch', 'Cancel that batch first or leave those payments out.', 'payment_ids');
  end if;
  if v_kind = 'direct_debit' and not accounting.sepa_creditor_id_check(accounting.setting_text(p_company_id, 'sepa_creditor_id')) then
    perform core.fail('creditor_id_missing', 'direct debits need the company''s SEPA creditor identifier',
                      'Set company.settings.sepa_creditor_id (e.g. BE68ZZZ0123456789, issued by your bank).');
  end if;
  v_name := core.next_number('accounting.payment_batch', p_company_id, current_date, 'SEPA/{year}/', 'yearly');
  insert into accounting.payment_batch (company_id, name, journal_id, kind, execution_on, message_id)
  values (p_company_id, v_name, p_journal_id, v_kind,
          greatest(case v_kind when 'direct_debit' then current_date + 2 else current_date end,
                   (select max(date) from accounting.payment where id = any(p_payment_ids))),
          accounting.sepa_id(replace(v_name, '/', '-') || '-' || to_char(clock_timestamp(), 'YYMMDDHH24MISS')))
  returning id into v_batch;
  for p in select * from accounting.payment where id = any(p_payment_ids) order by id loop
    v_mandate := null;
    if v_kind = 'credit_transfer' then
      -- the vendor's account: the one on the payment, else its confirmed active account; an unconfirmed account is refused
      select ba.id, ba.account_number, b.bic, coalesce(ba.holder_name, pa.name) as holder, ba.trusted into v_acc
        from core.party_bank_account ba join core.party pa on pa.id = core.account_holder(p.party_id) left join core.bank b on b.id = ba.bank_id
       where (ba.id = p.party_bank_account_id or (p.party_bank_account_id is null and core.account_holder(ba.party_id) = pa.id and ba.active))
       order by (ba.id = p.party_bank_account_id) desc, ba.trusted desc, ba.id desc limit 1;
    else
      select * into v_mandate from accounting.sepa_mandate
       where company_id = p_company_id and party_id = core.account_holder(p.party_id) and state = 'active' and signed_on <= current_date
       order by signed_on desc, id desc limit 1;
      if v_mandate.id is null then
        perform core.fail('mandate_missing', format('%s has no active direct debit mandate', (select name from core.party where id = p.party_id)),
                          'Record the signed mandate in accounting.sepa_mandate first.', 'payment_ids');
      end if;
      select ba.id, ba.account_number, b.bic, coalesce(ba.holder_name, pa.name) as holder into v_acc
        from core.party_bank_account ba join core.party pa on pa.id = v_mandate.party_id left join core.bank b on b.id = ba.bank_id
       where ba.id = v_mandate.party_bank_account_id;
    end if;
    if v_acc.id is null or not accounting.iban_check(v_acc.account_number) then
      perform core.fail('iban_invalid', format('%s has no bank account with a valid IBAN', (select name from core.party where id = p.party_id)),
                        'Add the IBAN in core.party_bank_account (checked with mod 97).', 'payment_ids');
    end if;
    if v_acc.bic is not null and not accounting.bic_check(v_acc.bic) then
      perform core.fail('bic_invalid', format('%s is not a valid BIC', v_acc.bic), 'Correct the BIC of the bank (core.bank.bic).', 'payment_ids');
    end if;
    if v_kind = 'credit_transfer' and not v_acc.trusted then
      perform core.fail('bank_account_untrusted', format('the account %s of %s has not been confirmed', v_acc.account_number, (select name from core.party where id = p.party_id)),
                        'A second person checks it with the supplier and confirms it (core.party_bank_account_trust).', 'payment_ids');
    end if;
    insert into accounting.payment_batch_line (batch_id, payment_id, end_to_end_id, amount, party_id, party_name, iban, bic, mandate_id, sequence_type, remittance)
    values (v_batch, p.id, accounting.sepa_id(coalesce(p.name, 'PAY-' || p.id)), p.amount, core.account_holder(p.party_id),
            accounting.sepa_text(v_acc.holder, 70), accounting.iban_normalize(v_acc.account_number), upper(nullif(trim(v_acc.bic), '')),
            v_mandate.id, v_mandate.sequence_type, accounting.sepa_text(coalesce(p.memo, p.name, 'Payment ' || p.id), 140));
  end loop;
  update accounting.payment_batch set control_sum = (select sum(amount) from accounting.payment_batch_line where batch_id = v_batch),
         payment_count = (select count(*) from accounting.payment_batch_line where batch_id = v_batch)
   where id = v_batch;
  perform core.emit('accounting.payment_batch.created', 'accounting.payment_batch', v_batch, jsonb_build_object('name', v_name, 'kind', v_kind, 'count', cardinality(p_payment_ids)), p_company_id);
  return v_batch;
end $$;
comment on function accounting.payment_batch_generate(bigint, bigint, bigint[]) is '@action Group EUR payments not yet batched into a SEPA batch on a bank journal: outbound vendor payments make a credit transfer batch, inbound customer payments a direct debit batch (each customer needs an active mandate). Every counterparty IBAN is checked (mod 97) and BICs by format; amounts and accounts are frozen on the batch lines. A credit transfer only pays a confirmed account (core.party_bank_account_trust). Returns the batch id.';

create or replace function demo.seed_collections(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
-- Dunning levels and a run as of today, a direct debit mandate, an exported credit transfer batch and a queued Peppol
-- invoice. The IBANs are fictitious (bank code 999 / LERP) but carry correct ISO 13616 check digits; the BICs use
-- location code "x0", which ISO 9362 reserves for test BICs.
declare
  v_ccy bigint; v_eur bigint := (select id from core.currency where code = 'EUR'); v_bnk bigint := demo.journal(p_company, 'BNK'); v_cc text := demo.company_cc(p_company);
  v_fee_acc bigint; t1 bigint; t2 bigint; t3 bigint; v_bank bigint; v_acc bigint; v_run jsonb; r record; i int := 0; v_pay bigint; v_pays bigint[] := '{}';
  v_batch bigint; v_export jsonb; v_mandate bigint; v_edi bigint; v_cust bigint;
  c_ibans constant text[] := array['BE69999000020278', 'BE25999000030382', 'NL40LERP0000000101', 'DE12999999990000000101', 'LU919990000000000101'];
begin
  if not exists (select 1 from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted') or v_bnk is null then
    return '{}';
  end if;
  select currency_id into v_ccy from core.company where id = p_company;
  insert into core.bank (name, bic, country_id) values ('SORlean Demo Bank (fictitious)', 'LERP' || coalesce(v_cc, 'BE') || 'B0', (select country_id from core.company where id = p_company))
  returning id into v_bank;

  -- 1. dunning ladder: reminder, second reminder with a fee, formal notice with a higher fee
  v_fee_acc := coalesce(demo.account(p_company, 'other_income'), demo.account(p_company, 'income', '%other%'), accounting.setting_id(p_company, 'income_account_id'));
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Payment reminder', 'accounting.dunning', 'email', 'Payment reminder – {{company_name}}',
     '<p>Dear {{party_name}},</p><p>Perhaps it slipped through: the following invoices are past their due date.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>. If you have paid in the meantime, thank you and please ignore this message.</p><p>Kind regards,<br>{{company_name}}</p>', p_company)
  returning id into t1;
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Second payment reminder', 'accounting.dunning', 'email', 'Second reminder: {{total_overdue}} {{currency}} overdue',
     '<p>Dear {{party_name}},</p><p>We have not yet received payment for the invoices below, {{days_overdue}} days after the first due date.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>, plus a reminder fee of {{fee_amount}} {{currency}}. Please pay within 8 days.</p><p>{{company_name}}</p>', p_company)
  returning id into t2;
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Formal notice', 'accounting.dunning', 'email', 'Formal notice of default – {{company_name}}',
     '<p>Dear {{party_name}},</p><p>Despite two reminders the invoices below remain unpaid. This letter is a formal notice of default.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>, plus a fee of {{fee_amount}} {{currency}}. Without payment within 15 days we will pass the file to a collection agency.</p><p>{{company_name}}</p>', p_company)
  returning id into t3;
  -- no level blocks sales in the demo, so the modules seeded after this one can still confirm orders
  insert into accounting.dunning_level (company_id, sequence, name, days_overdue, fee_amount, fee_account_id, template_id, send_email, block_sales) values
    (p_company, 1, 'Friendly reminder', 7, 0, null, t1, true, false),
    (p_company, 2, 'Second reminder', 21, 10, v_fee_acc, t2, true, false),
    (p_company, 3, 'Formal notice', 45, 40, v_fee_acc, t3, false, false);
  v_run := accounting.dunning_run(p_company, current_date);

  -- 2. bank accounts: the company's on the bank journal, and the main suppliers'
  if (select bank_account_id from accounting.journal where id = v_bnk) is null then
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id, company_id)
    values ((select party_id from core.company where id = p_company), v_bank, 'BE16999000010174', (select name from core.company where id = p_company), v_eur, p_company)
    returning id into v_acc;
    perform core.party_bank_account_trust(v_acc);
    update accounting.journal set bank_account_id = v_acc where id = v_bnk;
  end if;
  for r in select s.party_id from demo.suppliers(p_company) s order by s.idx limit 5 loop
    i := i + 1;
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id)
    values (r.party_id, v_bank, c_ibans[i], (select name from core.party where id = r.party_id), v_eur)
    on conflict (account_number, party_id) do nothing;
    -- in the demo, the accounts are taken as checked with the suppliers
    perform core.party_bank_account_trust(id) from core.party_bank_account where party_id = r.party_id and account_number = c_ibans[i];
  end loop;

  -- 3. a credit transfer batch paying two open EUR vendor bills, exported as pain.001
  if v_ccy = v_eur then
    for r in select m.id from accounting.journal_entry m
              where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_eur
                and exists (select 1 from core.party_bank_account ba where ba.party_id = core.account_holder(m.party_id) and ba.active and ba.trusted)
              order by m.due_on nulls last, m.id limit 2 loop
      v_pay := accounting.register_payment(array[r.id], v_bnk, null, current_date, null,
                 (select id from accounting.payment_method where journal_id = v_bnk and code = 'sepa_ct' and direction = 'outbound' limit 1));
      v_pays := v_pays || v_pay;
    end loop;
    if cardinality(v_pays) > 0 then
      v_batch := accounting.payment_batch_generate(p_company, v_bnk, v_pays);
      v_export := accounting.payment_batch_export(v_batch);
    end if;
  end if;

  -- 4. a direct debit mandate signed by the key account
  select c.party_id into v_cust from demo.customers(p_company) c order by c.idx limit 1;
  if v_cust is not null then
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id)
    values (v_cust, v_bank, 'BE78999000040486', (select name from core.party where id = v_cust), v_eur)
    on conflict (account_number, party_id) do nothing;
    perform core.party_bank_account_trust(id) from core.party_bank_account where party_id = v_cust and account_number = 'BE78999000040486';
    if accounting.setting_text(p_company, 'sepa_creditor_id') is null then
      update core.company set settings = settings || '{"sepa_creditor_id": "BE63ZZZ0999999901"}' where id = p_company;
    end if;
    insert into accounting.sepa_mandate (company_id, party_id, party_bank_account_id, reference, signed_on, scheme, sequence_type)
    values (p_company, v_cust, (select id from core.party_bank_account where party_id = v_cust and account_number = 'BE78999000040486'),
            'MNDT-' || p_company || '-' || v_cust || '-001', current_date - 60, 'CORE', 'RCUR')
    returning id into v_mandate;
  end if;

  -- 5. one posted customer invoice queued for Peppol (the first one the e-invoice rules accept)
  for r in select m.id from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and p.vat is not null
            order by m.invoiced_on desc, m.id desc limit 15 loop
    begin
      v_edi := accounting.einvoice_queue(r.id, 'peppol_bis3');
      exit;
    exception when sqlstate 'ERP01' then null;
    end;
  end loop;

  return jsonb_build_object('dunning_levels', 3, 'dunning', v_run, 'credit_transfer_batch', v_export ->> 'filename',
                            'mandates', (v_mandate is not null)::int, 'peppol_queued', (v_edi is not null)::int);
end $$;
comment on function demo.seed_collections(bigint, jsonb) is 'Demo module "collections": dunning levels and a dunning run as of today, fictitious checksum-valid IBANs for the bank journal and suppliers, an exported SEPA credit transfer batch, a direct debit mandate and one Peppol invoice in the e-invoicing queue.';

create or replace function demo.seed_bank(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
-- A camt.053 statement of the last days imported into the bank journal, as the bank would deliver it: customers paying open
-- invoices (two with the invoice's structured reference, one partly with the invoice number in the text, one with no
-- reference at all), a supplier paid by transfer and the bank's fees. The lines stay unreconciled so matching has work.
declare
  v_bnk bigint := demo.journal(p_company, 'BNK'); j accounting.journal; v_ccy bigint; v_code text; v_iban text; v_acc bigint; v_company text;
  v_open numeric; v_sum numeric := 0; v_entries text := ''; r record; i int := 0; d date; v_amt numeric; v_ref text; v_cp text; v_rmt text;
  v_xml text; v_res jsonb; v_tag text := 'DEMO' || p_company || to_char(current_date, 'YYMMDD');
begin
  if v_bnk is null or not exists (select 1 from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted') then
    return '{}';
  end if;
  select * into j from accounting.journal where id = v_bnk;
  v_ccy := coalesce(j.currency_id, (select currency_id from core.company where id = p_company));
  v_code := (select code from core.currency where id = v_ccy);
  v_company := (select name from core.company where id = p_company);
  -- the company's account on the bank journal (the collections module may have set it already); BE16999000010174 for company 1, as in the sample files
  if j.bank_account_id is null then
    insert into core.party_bank_account (party_id, account_number, holder_name, currency_id, company_id)
    values ((select party_id from core.company where id = p_company), demo.bank_be_iban(100 + p_company), v_company, v_ccy, p_company)
    on conflict (account_number, party_id) do update set active = true
    returning id into v_acc;
    perform core.party_bank_account_trust(v_acc);
    update accounting.journal set bank_account_id = v_acc where id = v_bnk;
  end if;
  v_iban := (select account_number from core.party_bank_account ba join accounting.journal jj on jj.bank_account_id = ba.id where jj.id = v_bnk);
  v_open := coalesce((select closing_balance from accounting.bank_statement where journal_id = v_bnk and closing_balance is not null order by date desc, id desc limit 1),
                     (select sum(amount) from accounting.bank_statement_line where journal_id = v_bnk), 0);

  -- 1-4. customers paying open invoices
  for r in select m.id, m.name, m.balance_due, m.payment_reference, core.account_holder(m.party_id) as holder, p.name as party_name
             from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid'
              and m.currency_id = v_ccy and m.balance_due > 0
            order by m.invoiced_on, m.id limit 4 loop
    i := i + 1; d := (current_date - (7 - i))::date;
    select account_number into v_cp from core.party_bank_account where party_id = r.holder and active order by trusted desc, id limit 1;
    if v_cp is null then
      v_cp := demo.bank_be_iban(400000 + r.holder);
      insert into core.party_bank_account (party_id, account_number, holder_name, currency_id) values (r.holder, v_cp, r.party_name, v_ccy)
      on conflict (account_number, party_id) do nothing;
    end if;
    v_amt := case i when 3 then round(r.balance_due / 2, 2) else r.balance_due end;
    v_ref := accounting.bank_reference_extract(r.payment_reference);
    v_rmt := case when i <= 2 and v_ref is not null
                  then '<Strd><CdtrRefInf><Tp><CdOrPrtry><Cd>SCOR</Cd></CdOrPrtry><Issr>' || case when v_ref like 'RF%' then 'ISO' else 'BBA' end
                       || '</Issr></Tp><Ref>' || v_ref || '</Ref></CdtrRefInf></Strd>'
                  when i = 4 then accounting.xml_el('Ustrd', 'Payment ' || r.party_name)
                  else accounting.xml_el('Ustrd', case when i = 3 then 'Part payment ' else 'Invoice ' end || r.name) end;
    v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">' || accounting.xml_amount(v_amt) || '</Amt><CdtDbtInd>CRDT</CdtDbtInd>'
      || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
      || '<BkTxCd><Domn><Cd>PMNT</Cd><Fmly><Cd>RCDT</Cd><SubFmlyCd>ESCT</SubFmlyCd></Fmly></Domn></BkTxCd>'
      || '<NtryDtls><TxDtls><Refs><EndToEndId>NOTPROVIDED</EndToEndId></Refs><Amt Ccy="' || v_code || '">' || accounting.xml_amount(v_amt) || '</Amt><CdtDbtInd>CRDT</CdtDbtInd>'
      || '<RltdPties><Dbtr><Pty>' || accounting.xml_el('Nm', upper(r.party_name)) || '</Pty></Dbtr><DbtrAcct><Id><IBAN>' || v_cp || '</IBAN></Id></DbtrAcct></RltdPties>'
      || '<RmtInf>' || v_rmt || '</RmtInf></TxDtls></NtryDtls></Ntry>';
    v_sum := v_sum + v_amt;
  end loop;
  if i = 0 then return '{}'; end if;
  -- 5. a supplier paid by transfer
  for r in select m.id, m.name, m.ref, m.balance_due, core.account_holder(m.party_id) as holder, p.name as party_name
             from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy and m.balance_due > 0
            order by m.due_on nulls last, m.id limit 1 loop
    i := i + 1; d := (current_date - 2)::date;
    select account_number into v_cp from core.party_bank_account where party_id = r.holder and active order by trusted desc, id limit 1;
    if v_cp is null then
      v_cp := demo.bank_be_iban(500000 + r.holder);
      insert into core.party_bank_account (party_id, account_number, holder_name, currency_id) values (r.holder, v_cp, r.party_name, v_ccy)
      on conflict (account_number, party_id) do nothing;
    end if;
    v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">' || accounting.xml_amount(r.balance_due) || '</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
      || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
      || '<BkTxCd><Domn><Cd>PMNT</Cd><Fmly><Cd>ICDT</Cd><SubFmlyCd>ESCT</SubFmlyCd></Fmly></Domn></BkTxCd>'
      || '<NtryDtls><TxDtls><Refs><EndToEndId>' || v_tag || 'BILL' || r.id || '</EndToEndId></Refs><Amt Ccy="' || v_code || '">' || accounting.xml_amount(r.balance_due) || '</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
      || '<RltdPties><Cdtr><Pty>' || accounting.xml_el('Nm', r.party_name) || '</Pty></Cdtr><CdtrAcct><Id><IBAN>' || v_cp || '</IBAN></Id></CdtrAcct></RltdPties>'
      || '<RmtInf>' || accounting.xml_el('Ustrd', coalesce(r.ref, r.name)) || '</RmtInf></TxDtls></NtryDtls></Ntry>';
    v_sum := v_sum - r.balance_due;
  end loop;
  -- 6. the bank's fees
  i := i + 1; d := (current_date - 1)::date;
  v_entries := v_entries || '<Ntry><NtryRef>' || i || '</NtryRef><Amt Ccy="' || v_code || '">12.40</Amt><CdtDbtInd>DBIT</CdtDbtInd>'
    || '<Sts><Cd>BOOK</Cd></Sts><BookgDt><Dt>' || d || '</Dt></BookgDt><ValDt><Dt>' || d || '</Dt></ValDt><AcctSvcrRef>' || v_tag || lpad(i::text, 4, '0') || '</AcctSvcrRef>'
    || '<BkTxCd><Domn><Cd>ACMT</Cd><Fmly><Cd>MDOP</Cd><SubFmlyCd>CHRG</SubFmlyCd></Fmly></Domn></BkTxCd>'
    || '<AddtlNtryInf>Account management fees ' || to_char(current_date, 'MM/YYYY') || '</AddtlNtryInf></Ntry>';
  v_sum := v_sum - 12.40;

  v_xml := '<?xml version="1.0" encoding="UTF-8"?>' || E'\n'
    || '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.08"><BkToCstmrStmt>'
    || '<GrpHdr><MsgId>' || v_tag || '</MsgId><CreDtTm>' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') || '</CreDtTm></GrpHdr>'
    || '<Stmt><Id>' || v_tag || '-STMT</Id><ElctrncSeqNb>' || to_char(current_date, 'DDD') || '</ElctrncSeqNb>'
    || '<CreDtTm>' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') || '</CreDtTm>'
    || '<FrToDt><FrDtTm>' || (current_date - 6) || 'T00:00:00</FrDtTm><ToDtTm>' || (current_date - 1) || 'T23:59:59</ToDtTm></FrToDt>'
    || '<Acct><Id><IBAN>' || accounting.iban_normalize(v_iban) || '</IBAN></Id><Ccy>' || v_code || '</Ccy>' || accounting.xml_wrap('Ownr', accounting.xml_el('Nm', v_company)) || '</Acct>'
    || '<Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="' || v_code || '">' || accounting.xml_amount(abs(v_open)) || '</Amt><CdtDbtInd>'
    || case when v_open < 0 then 'DBIT' else 'CRDT' end || '</CdtDbtInd><Dt><Dt>' || (current_date - 7) || '</Dt></Dt></Bal>'
    || '<Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="' || v_code || '">' || accounting.xml_amount(abs(v_open + v_sum)) || '</Amt><CdtDbtInd>'
    || case when v_open + v_sum < 0 then 'DBIT' else 'CRDT' end || '</CdtDbtInd><Dt><Dt>' || (current_date - 1) || '</Dt></Dt></Bal>'
    || v_entries || '</Stmt></BkToCstmrStmt></Document>' || E'\n';
  v_res := accounting.bank_statement_import(v_bnk, v_xml, 'camt053', 'camt053-' || to_char(current_date, 'YYYY-MM-DD') || '.xml');
  return jsonb_build_object('statements', jsonb_array_length(v_res -> 'statements'), 'lines', v_res -> 'imported',
                            'balance_ok', v_res #> '{statements,0,balance_ok}');
end $$;
comment on function demo.seed_bank(bigint, jsonb) is 'Demo module "bank": a camt.053 statement of the last days imported into the bank journal, whose lines pay open invoices (with their structured references, an invoice number, or nothing), a supplier and the bank''s fees, left unreconciled for matching.';
