-- A message template's code names one template per company; a shared template (no company) has it once for everyone.
-- comms.send_template takes the request's company's template before a shared one, and demo.seed_sales and
-- demo.seed_workflows create the company's own quotation and thank-you templates (tests/21_web_marketing.sql, tests/alive.py).

alter table comms.template drop constraint if exists template_code_key;
create unique index if not exists template_company_code_key on comms.template (company_id, code) nulls not distinct where code is not null;
drop index if exists comms.fk_comms_template_company_id;   -- the unique index leads on company_id, so the conventions' foreign-key index goes, as on a fresh load

create or replace function comms.send_template(p_template_code text, p_entity_id bigint, p_party_ids bigint[] default '{}')
returns bigint language plpgsql as $$
declare t comms.template; v_row jsonb; v_id bigint;
begin
  -- the request's company's template before a shared one of the same code
  select * into t from comms.template where code = p_template_code order by company_id = any(core.company_ids()) desc nulls last, company_id nulls last, id limit 1;
  if not found then perform core.fail('unknown_template', format('no template %s', p_template_code)); end if;
  perform core.require_row(t.entity, p_entity_id, 'write');
  execute format('select to_jsonb(r) from %s r where id = $1', t.entity::regclass) into v_row using p_entity_id;
  if v_row is null then perform core.fail('not_found', format('%s %s not found', t.entity, p_entity_id)); end if;
  if cardinality(p_party_ids) = 0 and v_row ? 'party_id' and v_row->>'party_id' is not null then
    p_party_ids := array[(v_row->>'party_id')::bigint];
  end if;
  perform core.trust_begin(); v_id := comms.post_message(t.entity, p_entity_id, comms.render(t.body, v_row),
            case t.channel when 'sms' then 'sms' else 'email_out' end, comms.render(coalesce(t.subject, ''), v_row), p_party_ids); perform core.trust_end();
  if t.channel <> 'email' then
    update comms.delivery d set channel = t.channel,
           address = case when t.channel = 'sms' then (select phone from core.party where id = d.party_id) else d.address end
     where message_id = v_id and channel = 'email';
  end if;
  return v_id;
end $$;
comment on function comms.send_template(text, bigint, bigint[]) is '@action Render a message template for one row and queue it to the given parties (default: the row''s party_id). Returns the message id.';

create or replace function demo.seed_sales(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; so bigint; d date; age int; x float; target text; cust record; v_owner bigint; inv bigint; t record; nl int; k int; v_inv_date date; v_pay_date date; amt numeric;
  v_bnk bigint := demo.journal(p_company, 'BNK'); v_lead bigint; v bigint; price numeric; v_cc text := demo.company_cc(p_company);
  v_n int := demo.n(p_blueprint, 'orders', 100); reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.sales_manager(p_company); owners bigint[];
  goods bigint[] := demo.variants(p_company, 'goods'); services bigint[] := demo.variants(p_company, 'service'); key bigint; v_home int;
  ret bigint; sm record; cn bigint; v_date date; so_r record; v_tr bigint; v_states jsonb;
begin
  perform demo.custom_field('sales.sales_order','delivery_instructions','Delivery instructions','text',null,'Shown on the delivery slip.');
  insert into comms.template (code, name, entity, channel, subject, body, recipients)
  select 'sales.quotation', 'Quotation e-mail', 'sales.sales_order', 'email', 'Your quotation {{name}}',
         '<p>Dear customer,</p><p>Please find attached our quotation {{name}} for a total of {{gross_total}}. It is valid until {{valid_until}}.</p><p>Kind regards,</p>', 'party_id'
   where not exists (select 1 from comms.template where code = 'sales.quotation' and company_id is not distinct from core.company_id());
  if cardinality(goods) = 0 or not exists (select 1 from demo.customers(p_company)) then return jsonb_build_object('orders', 0); end if;
  insert into sales.quote_template (name, company_id, validity_days, note, lines)
  select demo.st(p_blueprint, 'quote_template.name', 'Workstation starter pack'), p_company, 30, demo.st(p_blueprint, 'quote_template.note', 'Standard offer for a new workstation; installation optional.'),
         (select jsonb_agg(jsonb_build_object('variant_id', va.id, 'quantity', 1, 'name', p.name, 'is_optional', p.kind = 'service')) from (select * from demo.products(p_company) p where p.can_sell order by (p.kind = 'service'), p.sales_price desc limit 4) p join catalog.variant va on va.product_id = p.id and va.active);
  select party_id into key from demo.customers(p_company) order by idx limit 1;
  select count(*) into v_home from demo.customers(p_company) where cc = v_cc;
  owners := case when cardinality(reps) > 0 then reps || reps || reps || array[mgr, mgr, null::bigint] else array[mgr, mgr, null::bigint] end;
  for i in 1..v_n loop
    d := current_date - round(364 * power((v_n - i) / greatest(v_n - 1, 1)::numeric, 1.6))::int;
    age := current_date - d;
    x := random();
    target := case
      when age > 90 then case when x < 0.06 then 'cancelled' when x < 0.17 then 'invoiced' when x < 0.23 then 'partial' when x < 0.28 then 'delivered' else 'paid' end
      when age > 45 then case when x < 0.05 then 'cancelled' when x < 0.45 then 'paid' when x < 0.65 then 'invoiced' when x < 0.75 then 'partial' when x < 0.90 then 'delivered' else 'confirmed' end
      when age > 15 then case when x < 0.05 then 'cancelled' when x < 0.15 then 'paid' when x < 0.35 then 'invoiced' when x < 0.65 then 'delivered' when x < 0.85 then 'confirmed' else 'sent' end
      else case when x < 0.40 then 'draft' when x < 0.80 then 'sent' else 'confirmed' end end;
    if i % 12 = 5 then
      select party_id, cc into cust from demo.customers(p_company) where party_id = key;
    else
      -- mostly the home market, some export
      select o.party_id, o.cc into cust from demo.customers(p_company) o
       where o.party_id <> key and (v_home < 5 or o.cc = v_cc or (i % 10) in (3, 7)) order by md5(i::text || o.idx::text) limit 1;
    end if;
    v_owner := owners[demo.rint(1, cardinality(owners))];
    v_lead := (select id from crm.lead where party_id = cust.party_id and company_id = p_company and status = 'open' and type = 'opportunity' order by id limit 1);
    if target not in ('draft','sent') then v_lead := null; end if;
    insert into sales.sales_order (company_id, party_id, owner_id, ordered_at, valid_until, client_ref, lead_id, note, extra, promised_at)
    values (p_company, cust.party_id, v_owner, demo.ts(d), d + 30,
            case when random() < 0.45 then 'PO-' || demo.rint(240000, 269999) end, v_lead,
            case when random() < 0.3 then demo.pick(array['Prices valid for 30 days. Delivery 2–3 weeks after confirmation.',
                                                          'Installation included for orders over 5,000.', 'Framework agreement pricing applied.']) end,
            case when random() < 0.25 then jsonb_build_object('delivery_instructions', demo.pick(array['Call the facility manager 30 minutes before arrival.',
                   'Loading dock at the rear of the building, max height 3.5 m.','Deliver between 7:00 and 10:00 only.','Elevator available, 4th floor.'])) else '{}' end,
            case when random() < 0.2 then demo.ts(d + 14) end)
    returning id into so;
    perform demo.dated('sales.sales_order', so, d);
    nl := demo.rint(1, 4);
    for k in 1..nl loop
      v := demo.pickb(goods);
      price := (select p.sales_price from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v);
      insert into sales.sales_order_line (order_id, variant_id, quantity, discount, sequence)
      values (so, v, case when price > 1000 then demo.rint(1, 4) when price > 200 then demo.rint(2, 12) else demo.rint(5, 40) end,
              case when random() < 0.2 then demo.pick(array['5','10','7.5'])::numeric else 0 end, k * 10);
    end loop;
    if cardinality(services) > 0 and random() < 0.35 then
      v := demo.pickb(services);
      insert into sales.sales_order_line (order_id, variant_id, quantity, sequence)
      values (so, v, case when (select p.unit_id from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v) = demo.unit('Hour') then demo.rint(4, 24) else demo.rint(1, 5) end, 100);
    end if;

    if target = 'draft' then continue; end if;
    if target = 'sent' then perform sales.order_send(so); continue; end if;
    if target = 'cancelled' then
      if random() < 0.5 then perform sales.order_send(so); end if;
      perform sales.order_cancel(so); continue;
    end if;
    perform sales.order_confirm(so);
    if target = 'confirmed' then continue; end if;
    for t in select id from inventory.transfer where group_key = 'sales.sales_order:' || so and state not in ('done','cancelled') order by id loop
      -- short on stock: the warehouse was replenished in the meantime (booked as a count correction)
      if exists (select 1 from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                  where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved') then
        for sm in select m.id as movement_id, m.variant_id, m.source_location_id, m.demand_qty from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                   where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved' loop
          v_tr := inventory.adjust(sm.variant_id, sm.source_location_id,
                                   coalesce((select sum(q.quantity) from inventory.stock_level q where q.variant_id = sm.variant_id and q.location_id = sm.source_location_id), 0) + sm.demand_qty + demo.rint(5, 20),
                                   null, 'Replenishment count');
          if v_tr is not null then perform demo.dated('inventory.movement', v_tr, (d - 1)::date); end if;
        end loop;
        perform inventory.transfer_confirm(t.id);
      end if;
      perform inventory.transfer_validate(t.id);
    end loop;
    if target = 'delivered' then continue; end if;
    v_inv_date := least(d + demo.rint(2, 6), current_date);
    inv := sales.order_create_invoice(so, null, false);
    update accounting.journal_entry set invoiced_on = v_inv_date, date = v_inv_date where id = inv;
    perform accounting.journal_entry_post(inv);
    perform demo.dated('accounting.journal_entry', inv, v_inv_date);
    if target = 'invoiced' then continue; end if;
    v_pay_date := greatest(least(v_inv_date + demo.rint(8, 45), current_date - 1), v_inv_date);
    if target = 'partial' then
      amt := round((select gross_total from accounting.journal_entry where id = inv) * demo.pick(array['0.3','0.5'])::numeric, 2);
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, amt, v_pay_date), v_pay_date);
    else
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, null, v_pay_date), v_pay_date);
    end if;
  end loop;

  -- a customer return of one damaged unit, refunded with a credit note
  select o.id, o.company_id, o.party_id, o.currency_id, o.name, o.invoice_party_id, b.at::date as d, (select min(m.invoiced_on) from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice') as inv_date
    into so_r
    from sales.sales_order o join demo.backdate b on b.entity = 'sales.sales_order' and b.entity_id = o.id
   where o.company_id = p_company and o.state = 'confirmed' and o.invoicing_status = 'invoiced' and b.at < now() - interval '60 days'
     and exists (select 1 from inventory.transfer tr where tr.group_key = 'sales.sales_order:' || o.id and tr.state = 'done')
     and exists (select 1 from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice' and m.payment_status = 'paid')
   order by b.at desc limit 1;
  if so_r.id is not null then
    select id into v_tr from inventory.transfer where group_key = 'sales.sales_order:' || so_r.id and state = 'done' order by id limit 1;
    select m.id, m.sales_order_line_id into sm from inventory.movement m where m.transfer_id = v_tr and m.sales_order_line_id is not null order by m.id limit 1;
    ret := inventory.transfer_return(v_tr, jsonb_build_object(sm.id::text, 1));
    perform inventory.transfer_validate(ret);
    v_date := least(so_r.inv_date + 15, current_date - 1);
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, origin, ref, terms_note)
    values (p_company, demo.journal(p_company, 'INV'), 'customer_credit_note', so_r.invoice_party_id, v_date, v_date, so_r.currency_id, so_r.name, 'RMA-' || so_r.id, 'One unit returned, damaged on delivery.')
    returning id into cn;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, discount, tax_ids)
    select cn, 'product', 'Return: ' || split_part(l.name, E'\n', 1), l.variant_id, 1, l.unit_price, l.discount, l.tax_ids from sales.sales_order_line l where l.id = sm.sales_order_line_id;
    perform accounting.journal_entry_post(cn);
    perform demo.dated('accounting.journal_entry', cn, v_date);
    perform demo.dated('accounting.payment', accounting.register_payment(array[cn], v_bnk, null, least(v_date + 3, current_date - 1)), least(v_date + 3, current_date - 1));
    perform demo.dated('inventory.transfer', ret, (v_date - 2)::date);
  end if;
  select jsonb_object_agg(state, n) into v_states from (select state, count(*) n from sales.sales_order where company_id = p_company group by state) s;
  return jsonb_build_object('orders', v_n, 'by_state', v_states,
                            'invoices', (select count(*) from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted'),
                            'payments', (select count(*) from accounting.payment where company_id = p_company and counterparty_kind = 'customer'),
                            'credit_notes', case when cn is null then 0 else 1 end);
end $$;
comment on function demo.seed_sales(bigint, jsonb) is 'Demo module: quotations and orders through delivery, invoice and payment, plus a customer return with its credit note.';

create or replace function demo.seed_workflows(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_admin bigint := demo.admin(p_company); v_mgr bigint := demo.sales_manager(p_company); v_mgrs bigint[] := demo.user_ids_by_role(p_company, 'sales_manager');
  v_standalone boolean := (select parent_id is null from core.company where id = p_company);
  r_sales bigint := (select id from core.role where code = 'sales_manager'); r_acct bigint := (select id from core.role where code = 'accountant');
  r_hr bigint := (select id from core.role where code = 'hr_officer'); r_admin bigint := (select id from core.role where code = 'admin');
  wf_order bigint; wf_expense bigint; wf_onboard bigint; wf_close bigint; wf_breakdown bigint; r_mfg bigint := (select id from core.role where code = 'mfg_user'); v_dt bigint; v_run bigint; v_sr bigint; v_msg0 bigint; v_act bigint; v_due date; v_user bigint;
  o record; x record; v_exp bigint; v_ccy bigint; v_order_a bigint; v_order_b bigint; i int := 0; v_n_wf int := 0; v_n_runs int := 0;
  v_defined constant date := current_date - 120;   -- when the definitions were written
begin
  insert into comms.template (code, name, entity, channel, subject, body, recipients)
  select 'sales.thank_you', 'Thank-you note', 'sales.sales_order', 'email', 'Thank you for your order {{name}}',
         '<p>Dear customer,</p><p>Your order {{name}} has been delivered and settled. Thank you for your trust; we look forward to working with you again.</p><p>Kind regards,</p>', 'party_id'
   where not exists (select 1 from comms.template where code = 'sales.thank_you' and company_id is not distinct from core.company_id());

  -- 1. large orders: confirmed above 10,000 -> stock reserved -> sales manager -> invoice created, posted, followed until paid
  if exists (select 1 from sales.sales_order where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, trigger_filter, owner_id, company_id)
    values ('sales.sales_order', 'Large order approval',
            'Orders above 10,000 wait for their stock to be reserved, then for the sales manager. The invoice is created automatically, posted by accounting and followed until it is paid; the customer gets a thank-you note.',
            'sales.sales_order.confirmed', '{"gross_total": {"gt": 10000}}', v_admin, p_company) returning id into wf_order;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, action_args, reject_action, condition_sql, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_order, 10, 'Stock reserved', 'wait', null, null, null, '{}', null,
       $w$not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || r.id and t.state in ('draft', 'waiting'))$w$, 'inventory.transfer.done', 5, false, null, '{}'),
      (wf_order, 20, 'Sales manager approval', 'approval', 'role', r_sales, null, '{}', 'sales.order_cancel', null, null, 2, false,
       'Check the margin, the payment terms and the customer''s credit before approving. Rejecting cancels the order.', '{name,party_id,gross_total}'),
      (wf_order, 30, 'Create invoice', 'automated', null, null, 'sales.order_create_invoice', '{}', null, null, null, null, false, null, '{}'),
      (wf_order, 40, 'Post the invoice', 'action', 'role', r_acct, 'accounting.journal_entry_post', '{"p_journal_entry_id": "$result.30"}', null,
       $w$exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name) and not exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name and m.state = 'draft')$w$,
       'accounting.journal_entry.posted', 3, false, 'Check the draft invoice created from the order, then post it.', '{}'),
      (wf_order, 50, 'Paid', 'wait', null, null, null, '{}', null,
       $w$r.invoicing_status = 'invoiced' and not exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name and m.state = 'posted' and m.payment_status <> 'paid')$w$,
       'accounting.journal_entry.paid', 30, true, null, '{}'),
      (wf_order, 60, 'Thank-you note', 'automated', null, null, 'comms.send_template', '{"p_template_code": "sales.thank_you"}', null, null, null, null, false, null, '{}');
    perform demo.dated('core.workflow', wf_order, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 2. expenses: submitted -> the employee's manager (skipped when already approved) -> accounting posts -> reimbursed
  if exists (select 1 from hr.expense where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, owner_id, company_id)
    values ('hr.expense', 'Expense approval', 'A submitted expense goes to the employee''s manager, then to accounting for posting, and is followed until it is reimbursed.',
            'hr.expense.submitted', v_admin, p_company) returning id into wf_expense;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, reject_action, reject_action_args, condition_filter, skip_filter, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_expense, 10, 'Manager approval', 'approval', 'employee_manager', null, 'hr.expense_approve', 'hr.expense_refuse', '{"p_reason": "$feedback"}', null,
       '{"state": {"in": ["approved", "posted", "paid"]}}', null, 2, false, 'Approve when it is a business expense within policy; say why when you refuse.', '{name,total,date}'),
      (wf_expense, 20, 'Post to accounting', 'action', 'role', r_acct, 'hr.expense_post', null, '{}', '{"state": {"in": ["posted", "paid"]}}', null, null, 5, false,
       'Post the approved expense as a bill payable to the employee.', '{}'),
      (wf_expense, 30, 'Reimbursed', 'wait', null, null, null, null, '{}', '{"state": "paid"}', null, 'hr.expense.paid', 10, true, null, '{}');
    perform demo.dated('core.workflow', wf_expense, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 3. onboarding: every new employee -> HR prepares the contract -> IT equipment and accounts -> first-week review with the manager
  if exists (select 1 from hr.employee where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, owner_id, company_id)
    values ('hr.employee', 'New-hire onboarding', 'Every new employee gets a contract prepared by HR, equipment and accounts from IT, and a first-week review with their manager.',
            'hr.employee.created', v_admin, p_company) returning id into wf_onboard;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, due_days, instructions, capture, show_fields) values
      (wf_onboard, 10, 'Prepare contract', 'manual', 'role', r_hr, 3, 'Draft the contract from the offer, have it signed and file it under the employee.',
       '[{"key": "contract_type", "label": "Contract type", "data_type": "select", "options": ["permanent", "fixed_term", "intern"], "required": true},
         {"key": "start_date", "label": "Start date", "data_type": "date", "required": true}]', '{name,job_title,department_id}'),
      (wf_onboard, 20, 'IT equipment and access', 'manual', 'role', r_admin, 5, 'Laptop, badge and e-mail / ERP accounts ready for the first day.',
       '[{"key": "laptop", "label": "Laptop handed over", "data_type": "boolean"}, {"key": "badge", "label": "Badge issued", "data_type": "boolean"},
         {"key": "accounts", "label": "Accounts created", "data_type": "boolean", "required": true}]', '{name,work_email}'),
      (wf_onboard, 30, 'First-week review', 'manual', 'employee_manager', null, 7, 'Sit down with the new colleague at the end of the first week.',
       '[{"key": "rating", "label": "First impression", "data_type": "select", "options": ["excellent", "good", "mixed", "concerns"], "required": true},
         {"key": "notes", "label": "Notes", "data_type": "text"}]', '{name}');
    perform demo.dated('core.workflow', wf_onboard, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 4. month-end close on the company itself, started by hand: reconcile -> approved expenses posted -> revaluation -> sign-off
  if exists (select 1 from accounting.journal_entry where company_id = p_company and state = 'posted') then
    insert into core.workflow (entity, name, description, owner_id, company_id)
    values ('core.company', 'Month-end close', 'Bank statements reconciled, approved expenses posted, open foreign-currency items revalued, then signed off by the managing director. Started by hand each month.',
            v_admin, p_company) returning id into wf_close;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, assignee_user_id, action, action_args, condition_sql, wait_topic, due_days, instructions) values
      (wf_close, 10, 'Reconcile bank statements', 'manual', 'role', r_acct, null, null, '{}', null, null, 3, 'Match every statement line of the month; investigate what is left.'),
      (wf_close, 20, 'Approved expenses posted', 'wait', null, null, null, null, '{}', $w$not exists (select 1 from hr.expense x where x.company_id = r.id and x.state = 'approved')$w$, 'hr.expense.posted', 2, null),
      (wf_close, 30, 'Revalue open items', 'action', 'role', r_acct, null, 'accounting.revalue_open_items', '{"p_company_id": "$record_id"}', null, null, 2,
       'Restate open foreign-currency receivables, payables and bank balances at the closing rate.'),
      (wf_close, 40, 'Sign-off', 'approval', 'user', null, v_admin, null, '{}', null, null, 2, 'Review the month''s figures and sign off the close.');
    perform demo.dated('core.workflow', wf_close, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  if not v_standalone then return jsonb_build_object('workflows', v_n_wf, 'runs', 0, 'tasks', 0); end if;

  -- live runs. The orders and employees were created before the definitions existed, so their runs are started by
  -- hand as the person who would have (demo.as_user); one fresh expense goes through the event trigger itself. An
  -- approval is never the requester's: the orders a sales manager owns or entered are left to other examples.
  if wf_order is not null then
    -- A: waiting for the sales manager since a week, overdue
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'to_invoice'
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by (s.delivery_status = 'full'), s.id desc limit 1;
    if found then
      v_order_a := o.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id); perform demo.as_user(null);
      update core.workflow_step_run sr set due_on = core.add_work_days(core.workflow_calendar(sr.assignee_id, p_company), current_date - 7, 2)
       where sr.run_id = v_run and sr.status = 'active' and sr.activity_id is not null returning sr.activity_id, sr.due_on into v_act, v_due;
      update comms.activity set due_on = v_due where id = v_act;
      perform demo.workflow_dated(v_run, current_date - 7, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- B: approved by the sales manager, invoice created by the workflow and posted by the accountant, waiting to be paid
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'to_invoice' and s.delivery_status = 'full'
       and s.id is distinct from v_order_a
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by s.id desc limit 1;
    if found then
      v_order_b := o.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id);
      select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 20;
      if v_sr is not null then
        perform demo.as_user(v_user); perform core.workflow_step_complete(v_sr, 'approved', 'Margin and payment terms checked.');
        select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 40;
        if v_sr is not null then perform demo.as_user(v_user); perform core.workflow_run_action(v_sr, '{}'); end if;
      end if;
      perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 4, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- C: on an order already invoiced: the automated "Create invoice" step fails and the run needs attention from the initiator
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'invoiced' and s.id not in (coalesce(v_order_a, 0), coalesce(v_order_b, 0))
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by (s.owner_id = any(demo.user_ids_by_role(p_company, 'sales_user'))) desc nulls last, s.id desc limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id);
      select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 20;
      if v_sr is not null then perform demo.as_user(v_user); perform core.workflow_step_complete(v_sr, 'approved', 'Fine by me.'); end if;
      perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  if wf_expense is not null then
    select currency_id into v_ccy from core.company where id = p_company;
    -- a fresh claim submitted by someone whose manager signs in: the event starts the run
    select e.id as employee_id, e.user_id into x from hr.employee e join hr.employee m on m.id = e.manager_id
     where e.company_id = p_company and e.active and e.user_id is not null and m.user_id is not null and m.user_id <> e.user_id
     order by (e.user_id = any(demo.user_ids_by_role(p_company, 'sales_user'))) desc, e.id limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(x.user_id);
      insert into hr.expense (company_id, employee_id, name, date, total, currency_id, paid_by, note)
      values (p_company, x.employee_id, 'Train ticket – customer visit', current_date - 2, 38.60, v_ccy, 'employee', 'Return ticket, second class.') returning id into v_exp;
      perform hr.expense_submit(v_exp);
      perform demo.as_user(null);
      perform demo.dated('hr.expense', v_exp, (current_date - 2)::date);
      select id into v_run from core.workflow_run where workflow_id = wf_expense and entity_id = v_exp;
      if v_run is not null then perform demo.workflow_dated(v_run, current_date - 2, v_msg0); v_n_runs := v_n_runs + 1; end if;
    end if;
    -- one approved outside the workflow: the approval is skipped, accounting has it to post
    select id into v_exp from hr.expense where company_id = p_company and state = 'approved' order by id desc limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_expense, v_exp); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 3, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- the largest claim still waiting for its manager, sent on its way by the employee who made it
    select xp.id, coalesce(e.user_id, v_admin) as initiator into x from hr.expense xp join hr.employee e on e.id = xp.employee_id
     where xp.company_id = p_company and xp.state = 'submitted'
       and not exists (select 1 from core.workflow_run r where r.entity = 'hr.expense' and r.entity_id = xp.id) order by xp.total desc, xp.id limit 1;
    if found then
      v_exp := x.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(x.initiator); v_run := core.workflow_start(wf_expense, v_exp); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  if wf_onboard is not null then
    -- the two newest colleagues; HR is late with the contract of the earlier one
    for x in select id from hr.employee where company_id = p_company and active order by id desc limit 2 loop
      i := i + 1; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_onboard, x.id); perform demo.as_user(null);
      if i = 2 then
        update core.workflow_step_run sr set due_on = core.add_work_days(core.workflow_calendar(sr.assignee_id, p_company), current_date - 9, 3)
         where sr.run_id = v_run and sr.status = 'active' and sr.activity_id is not null returning sr.activity_id, sr.due_on into v_act, v_due;
        update comms.activity set due_on = v_due where id = v_act;
        perform demo.workflow_dated(v_run, current_date - 9, v_msg0);
      else
        perform demo.workflow_dated(v_run, current_date - 1, v_msg0);
      end if;
      v_n_runs := v_n_runs + 1;
    end loop;
  end if;

  if wf_close is not null then
    -- started for the month by the calendar, not by a person: the managing director, who signs it off, did not start it
    v_msg0 := (select coalesce(max(id), 0) from comms.message);
    v_run := core.workflow_start(wf_close, p_company);
    perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
  end if;

  -- 5. breakdowns: a station stops for a breakdown -> the maintenance request is raised at once -> a technician repairs -> the station is back
  if exists (select 1 from mfg.downtime_reason where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, trigger_sql, manual_start, owner_id, company_id)
    values ('mfg.time_log', 'Breakdown response',
            'When a work centre stops for a breakdown, the maintenance request is raised at once for the equipment that failed, a technician has a day to diagnose and repair, and the run waits for the station to report back up.',
            'mfg.downtime.started', $w$exists (select 1 from mfg.downtime_reason d where d.id = r.reason_id and d.category = 'breakdown')$w$, true, v_admin, p_company) returning id into wf_breakdown;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, action_args, condition_sql, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_breakdown, 10, 'Raise the maintenance request', 'automated', null, null, 'mfg.maintenance_request_from_downtime', '{"p_time_log_id": "$record_id"}', null, null, null, false, null, '{}'),
      (wf_breakdown, 20, 'Diagnose and repair', 'manual', 'role', r_mfg, null, '{}', null, null, 1, true,
       'Open the maintenance request raised for this breakdown, diagnose, repair or replace, and note what you found. Report the station back up from the floor (mfg.downtime_end) when it runs again.', '{work_center_id,reason,equipment_id,started_at}'),
      (wf_breakdown, 30, 'Station back up', 'wait', null, null, null, '{}', 'r.ended_at is not null', 'mfg.downtime.ended', 1, true, null, '{}');
    perform demo.dated('core.workflow', wf_breakdown, v_defined); v_n_wf := v_n_wf + 1;
    -- the breakdown open right now (seeded by the manufacturing module) gets its run: the request is raised, the technician is on it
    select t.id into v_dt from mfg.time_log t join mfg.work_center w on w.id = t.work_center_id join mfg.downtime_reason d on d.id = t.reason_id
     where w.company_id = p_company and t.ended_at is null and d.category = 'breakdown' order by t.started_at limit 1;
    if v_dt is not null then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_breakdown, v_dt); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  return jsonb_build_object('workflows', v_n_wf, 'runs', v_n_runs,
                            'tasks', (select count(*) from core.workflow_step_run sr join core.workflow_run r on r.id = sr.run_id join comms.activity a on a.id = sr.activity_id
                                       where r.company_id = p_company and a.state = 'planned'));
end $$;
comment on function demo.seed_workflows(bigint, jsonb) is 'Demo module: large-order approval, expense approval, new-hire onboarding and month-end close as workflow definitions, with live runs (waiting, approved, needing attention, overdue) for a parent or standalone company.';
