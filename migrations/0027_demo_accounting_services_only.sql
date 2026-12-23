-- demo.seed_accounting bills its foreign-currency invoice with goods first and a service when the business sells only
-- services, so the setup wizard provisions an agency or consultancy with accounting instead of stopping at move_empty.
-- Demo data only: no business table changes.
create or replace function demo.seed_accounting(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_ccy bigint; v_misc bigint := demo.journal(p_company, 'MISC'); v_bnk bigint := demo.journal(p_company, 'BNK'); v_bank_acc bigint; v_entry bigint; v_plan bigint;
  a_admin bigint; a_sales bigint; a_ops bigint; acc_rent bigint; acc_accrued bigint; acc_asset bigint; acc_dep bigint; acc_depexp bigint; acc_fees bigint; acc_recv bigint;
  r record; i int; v_line bigint; v_entries int := 0; v_lines int := 0; v_rec int := 0; v_ref text; v_fx bigint; v_fx_ccy bigint; v_cust bigint; v_reval bigint; d date;
  v_alex bigint := coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company));
begin
  select currency_id into v_ccy from core.company where id = p_company;
  select default_account_id into v_bank_acc from accounting.journal where id = v_bnk;
  acc_recv := accounting.setting_id(p_company, 'receivable_account_id');
  insert into accounting.payment_method (journal_id, code, name, direction, sequence) values (v_bnk, 'manual', 'Manual transfer', 'inbound', 10), (v_bnk, 'manual', 'Manual transfer', 'outbound', 20), (v_bnk, 'sepa_ct', 'SEPA credit transfer', 'outbound', 30);
  -- analytic dimension: departments
  select id into v_plan from accounting.analytic_dimension where name = 'Departments';
  if v_plan is null then insert into accounting.analytic_dimension (name) values ('Departments') returning id into v_plan; end if;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Administration', 'ADM', p_company) returning id into a_admin;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Sales', 'SAL', p_company) returning id into a_sales;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Operations', 'OPS', p_company) returning id into a_ops;

  -- accounts by type, with the pack's names when they exist
  acc_rent := coalesce(demo.account(p_company, 'expense', '%rent%'), accounting.setting_id(p_company, 'expense_account_id'));
  acc_accrued := coalesce(demo.account(p_company, 'current_liability', '%accru%'), demo.account(p_company, 'current_liability', '%outstanding%'), demo.account(p_company, 'current_liability'));
  acc_asset := coalesce(demo.account(p_company, 'fixed_asset', '%vehicle%'), demo.account(p_company, 'fixed_asset', '%car%'), demo.account(p_company, 'fixed_asset', '%transport%'), demo.account(p_company, 'fixed_asset'));
  acc_dep := coalesce(demo.account(p_company, 'fixed_asset', '%depreciation%'), demo.account(p_company, 'fixed_asset', '%amort%'), acc_asset);
  acc_depexp := coalesce(demo.account(p_company, 'depreciation', '%tangible%'), demo.account(p_company, 'depreciation'), demo.account(p_company, 'expense', '%depreciation%'), acc_rent);
  acc_fees := coalesce(demo.account(p_company, 'expense', '%bank%'), demo.account(p_company, 'other_expense', '%bank%'), accounting.setting_id(p_company, 'expense_account_id'));

  -- monthly office rent, with an analytic split, for the last three months
  for i in 1..3 loop
    d := (date_trunc('month', current_date) - make_interval(months => i))::date;
    insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, owner_id) values (p_company, v_misc, 'entry', d, v_ccy, 'Office rent ' || to_char(d, 'Mon YYYY'), v_alex) returning id into v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
    values (v_entry, p_company, acc_rent, 'Office rent ' || to_char(d, 'Mon YYYY'), 2400, 0, jsonb_build_object(a_admin::text, 40, a_sales::text, 35, a_ops::text, 25)),
           (v_entry, p_company, acc_accrued, 'Office rent ' || to_char(d, 'Mon YYYY'), 0, 2400, null);
    perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  end loop;
  -- a delivery van bought from the bank account, depreciated monthly
  d := (current_date - 150)::date;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, terms_note, owner_id)
  values (p_company, v_misc, 'entry', d, v_ccy, 'Delivery van – acquisition', 'Second-hand panel van for the installation team, 5-year straight-line depreciation.', v_alex) returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  values (v_entry, p_company, acc_asset, 'Delivery van', 28500, 0), (v_entry, p_company, v_bank_acc, 'Delivery van', 0, 28500);
  perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  for i in reverse 4..1 loop
    d := (date_trunc('month', current_date) - make_interval(months => i) + interval '1 month - 1 day')::date;
    insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, owner_id) values (p_company, v_misc, 'entry', d, v_ccy, 'Depreciation delivery van ' || to_char(d, 'Mon YYYY'), v_alex) returning id into v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
    values (v_entry, p_company, acc_depexp, 'Depreciation delivery van', 475, 0, jsonb_build_object(a_ops::text, 100)), (v_entry, p_company, acc_dep, 'Depreciation delivery van', 0, 475, null);
    perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  end loop;

  -- the bank statement of the last weeks
  v_ref := 'BNK/' || to_char(current_date, 'YYYY/MM');
  -- 1. receipts already booked as payments: the statement line is linked to the payment
  for r in select p.id, p.amount, p.date, p.party_id, p.journal_entry_id, p.memo from accounting.payment p
            where p.company_id = p_company and p.journal_id = v_bnk and p.direction = 'inbound' and p.state = 'posted' and p.date >= current_date - 45 order by p.date desc, p.id limit 8 loop
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, r.date, 'Transfer ' || coalesce(r.memo, ''), r.party_id, (select name from core.party where id = r.party_id), r.amount, v_ccy, 'TRX-' || r.id)
    returning id into v_line;
    perform accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.journal_entry_id and account_id = v_bank_acc));
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 2. receipts for open invoices: reconciled against the receivable lines, the invoices become paid
  for r in select m.id, m.name, m.party_id, m.balance_due, m.due_on from accounting.journal_entry m
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy and m.invoiced_on < current_date - 20
            order by m.invoiced_on limit 3 loop
    d := least(coalesce(r.due_on, current_date) + 3, current_date - 2);
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, d, 'Payment ' || r.name, r.party_id, (select name from core.party where id = r.party_id), r.balance_due, v_ccy, 'TRX-INV-' || r.id)
    returning id into v_line;
    perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.id and kind = 'payment_term' and balance_due <> 0)), d);
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 3. a supplier paid by transfer, matched to its bill
  for r in select m.id, m.name, m.ref, m.party_id, m.balance_due from accounting.journal_entry m
            where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy order by m.invoiced_on limit 1 loop
    d := (current_date - 6)::date;
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, d, 'Supplier payment ' || coalesce(r.ref, r.name), r.party_id, (select name from core.party where id = r.party_id), -r.balance_due, v_ccy, 'TRX-BILL-' || r.id)
    returning id into v_line;
    perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.id and kind = 'payment_term' and balance_due <> 0)), d);
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 4. bank fees, written off to the fees account
  d := (date_trunc('month', current_date))::date;
  insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, amount, currency_id, external_id)
  values (p_company, v_bnk, v_ref, d, 'Account management fees', -18.50, v_ccy, 'TRX-FEES-' || to_char(d, 'YYYYMM')) returning id into v_line;
  perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, '{}', acc_fees), d);
  v_lines := v_lines + 1; v_rec := v_rec + 1;
  -- 5. two lines the accountant still has to look at
  insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, company_name, amount, currency_id, external_id) values
    (p_company, v_bnk, v_ref, current_date - 3, 'Transfer without reference', 'BROUWERIJ DE KLOK', 1250.00, v_ccy, 'TRX-UNK-1'),
    (p_company, v_bnk, v_ref, current_date - 1, 'Direct debit – insurance premium', 'AG INSURANCE', -89.90, v_ccy, 'TRX-UNK-2');
  v_lines := v_lines + 2;
  insert into accounting.matching_rule (company_id, name, trigger, match, lines)
  values (p_company, 'Bank charges', 'auto_suggest', '{"label_contains": "fees", "amount_max": 0}', jsonb_build_array(jsonb_build_object('account_id', acc_fees, 'percent', 100, 'label', 'Bank charges')));

  -- a foreign-currency invoice (a customer abroad) and the month-end revaluation of open items
  select cr.currency_id into v_fx_ccy from core.currency_rate cr where (cr.company_id = p_company or cr.company_id is null) and cr.currency_id <> v_ccy order by cr.valid_from desc, cr.currency_id limit 1;
  if v_fx_ccy is not null and acc_recv is not null and exists (select 1 from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind in ('goods', 'service')) then
    select c.party_id into v_cust from demo.customers(p_company) c join core.country co on co.code = c.cc
     where co.currency_id = v_fx_ccy order by c.idx limit 1;
    if v_cust is null then select party_id into v_cust from demo.customers(p_company) order by idx desc limit 1; end if;
    d := (current_date - 25)::date;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, invoiced_on, date, ref, terms_note, owner_id)
    values (p_company, demo.journal(p_company, 'INV'), 'customer_invoice', v_cust, v_fx_ccy, d, d, 'EXPORT-' || to_char(d, 'YYMM'), 'Invoiced in the customer''s currency at the agreed rate.', demo.sales_manager(p_company))
    returning id into v_fx;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, tax_ids)
    select v_fx, 'product', p.name, va.id, 6, round(p.sales_price * core.rate(v_fx_ccy, p_company, d), 2), '{}'
      from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind in ('goods', 'service')
     order by p.kind = 'goods' desc, p.sales_price desc limit 2;   -- goods first; a business that sells only services bills a service
    perform accounting.journal_entry_post(v_fx); perform demo.dated('accounting.journal_entry', v_fx, d);
    if accounting.setting_id(p_company, 'exchange_gain_account_id') is not null and accounting.setting_id(p_company, 'exchange_loss_account_id') is not null then
      v_reval := accounting.revalue_open_items(p_company, (current_date - 1)::date, true);
      if v_reval is not null then perform demo.dated('accounting.journal_entry', v_reval, (current_date - 1)::date); end if;
    end if;
  end if;
  return jsonb_build_object('manual_entries', v_entries, 'statement_lines', v_lines, 'reconciled', v_rec, 'analytic_accounts', 3,
                            'foreign_invoice', v_fx is not null, 'revaluation', v_reval is not null);
end $$;
