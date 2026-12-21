-- The rest of the accounting gaps (tests/34_tier2.sql):
--   * accounting.cash_flow_statement: indirect method, reconciled to the change in cash; cf_* account tags override sections.
--   * Doubtful receivables: accounting.bad_debt_rule, bad_debt_assessment, bad_debt_provision and bad_debt_write_off.
--   * Withholding tax: accounting.tax.is_withholding (a negative rate), party_terms.withholding_tax_id added to a party's
--     lines, accounting.withholding_report.
--   * Payroll import: accounting.payroll_run / payroll_line (private), payroll_import, payroll_post (in totals), payroll_cancel.
--   * Vendor bill controls in accounting.journal_entry_blockers: approval above bill_approval_threshold
--     (accounting.journal_entry_approve, by someone other than who entered the bill), an invoice number the vendor already
--     used, and the three-way match tolerances bill_quantity_tolerance_percent and bill_price_tolerance_percent.
--   * The localisation packs' bad debt and payroll accounts (new companies).

alter table accounting.party_terms add column if not exists withholding_tax_id bigint references accounting.tax;
comment on column accounting.party_terms.withholding_tax_id is 'Tax withheld on this party''s bills (a purchase withholding tax) or invoices (a sale one, withheld by the customer): added to the default taxes of each product line (see accounting.tax.is_withholding).';

-- search_vector is the last column of a searchable table (core.apply_conventions recreates it after the migrations)
alter table accounting.journal_entry drop column if exists search_vector;
alter table accounting.journal_entry add column if not exists approved_by bigint references core.app_user,
                                     add column if not exists approved_at timestamptz,
                                     add column if not exists approved_total numeric;
comment on column accounting.journal_entry.approved_by is '[action-only] Who approved the vendor bill for posting (accounting.journal_entry_approve), needed above the company''s bill_approval_threshold.';
comment on column accounting.journal_entry.approved_at is '[action-only] When the vendor bill was approved.';
comment on column accounting.journal_entry.approved_total is '[action-only] The total the approval covers: a bill changed afterwards needs approving again.';

alter table accounting.tax add column if not exists is_withholding boolean not null default false;
alter table accounting.tax drop constraint if exists tax_withholding_negative;
alter table accounting.tax add constraint tax_withholding_negative check (not is_withholding or (amount < 0 and computation in ('percent', 'fixed')));
comment on column accounting.tax.is_withholding is 'A withholding tax: a negative rate kept back from the amount paid and owed to the tax authority (accounting.withholding_report), not VAT.';

create table if not exists accounting.bad_debt_rule (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  days_overdue int not null check (days_overdue >= 0),
  percent    numeric not null check (percent > 0 and percent <= 100),
  unique (company_id, days_overdue)
);
comment on table accounting.bad_debt_rule is 'Provision rate for doubtful receivables by age: an invoice overdue by at least days_overdue is provided for at percent of its open amount without tax (the rule with the most days that applies). Used by accounting.bad_debt_provision. | flags: audited';

create table if not exists accounting.payroll_run (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  period_start date not null,
  period_end   date not null,
  date       date not null,
  source     text,
  state      text not null default 'draft' check (state in ('draft','posted','cancelled')),
  journal_entry_id bigint references accounting.journal_entry,
  check (period_end >= period_start)
);
comment on table accounting.payroll_run is 'A payroll run imported from a payroll provider for a period (accounting.payroll_import), posted as one journal entry (accounting.payroll_post). | flags: audited, private';
comment on column accounting.payroll_run.date is 'Accounting date of the entry (usually the last day of the period).';
comment on column accounting.payroll_run.source is 'Where the run comes from: the payroll provider and its reference.';
comment on column accounting.payroll_run.state is '[action-only] draft -> posted (accounting.payroll_post), or cancelled.';

create table if not exists accounting.payroll_line (
  like core._base including all,
  payroll_run_id bigint not null references accounting.payroll_run on delete cascade,
  company_id bigint not null references core.company,
  employee_id bigint not null references hr.employee,
  gross      numeric not null default 0,
  employer_contributions numeric not null default 0,
  employee_contributions numeric not null default 0,
  income_tax numeric not null default 0,
  other_deductions numeric not null default 0,
  net_pay    numeric not null,
  analytic_distribution jsonb,
  constraint payroll_line_adds_up check (net_pay = gross - employee_contributions - income_tax - other_deductions)
);
comment on table accounting.payroll_line is 'One employee''s pay in a payroll run: net pay = gross - employee contributions - income tax withheld - other deductions; the employer''s contributions come on top. | flags: private';
comment on column accounting.payroll_line.other_deductions is 'Deductions paid on the employee''s behalf to others (attachment of earnings, union fees, pension top-ups).';

create or replace function accounting.journal_line_before() returns trigger language plpgsql as $$
declare m accounting.journal_entry; v_sign int; v_tax jsonb; v_amt numeric; v_dec int;
begin
  if tg_op = 'DELETE' then
    select * into m from accounting.journal_entry where id = old.journal_entry_id;
    if found and m.state = 'posted' then perform core.fail('entry_posted', 'lines of a posted entry cannot be deleted', 'Reset the entry to draft or reverse it.'); end if;
    return old;
  end if;
  select * into m from accounting.journal_entry where id = new.journal_entry_id;
  if m.state = 'posted' and tg_op = 'UPDATE' then
    if (to_jsonb(new) - '{balance_due,foreign_balance_due,matching_ref,updated_at,updated_by,analytic_distribution,due_on,date,cash_basis_line_id,tax_distribution_id}'::text[])
       is distinct from
       (to_jsonb(old) - '{balance_due,foreign_balance_due,matching_ref,updated_at,updated_by,analytic_distribution,due_on,date,cash_basis_line_id,tax_distribution_id}'::text[])
       and not core.in_action() then
      perform core.fail('entry_posted', 'a posted journal line cannot be modified', 'Reset the entry to draft or reverse it.');
    end if;
    return new;
  elsif m.state <> 'draft' and not core.in_action() then
    perform core.fail('entry_not_draft', 'lines can only be added to a draft entry');
  end if;
  new.company_id := m.company_id;
  new.date := m.date;
  new.party_id := coalesce(new.party_id, m.party_id);
  if m.type <> 'entry' and new.kind = 'product' and new.tax_ids is null then
    new.tax_ids := accounting.default_taxes(new.variant_id, case when m.type like 'customer_%' then 'sale' else 'purchase' end, m.company_id, m.tax_regime_id)
                   -- the party's withholding tax, on its side of the document
                   || coalesce((select array_agg(t.id) from accounting.party_terms pt join accounting.tax t on t.id = pt.withholding_tax_id and t.active
                                 where pt.party_id = core.account_holder(m.party_id) and pt.company_id = m.company_id
                                   and t.usage = case when m.type like 'customer_%' then 'sale' else 'purchase' end), '{}');
  end if;
  new.tax_ids := coalesce(new.tax_ids, '{}');
  if m.type <> 'entry' and new.kind = 'product' then
    v_sign := accounting.journal_entry_sign(m.type);
    select decimals into v_dec from core.currency c join core.company co on co.currency_id = c.id where co.id = m.company_id;
    if new.account_id is null then
      new.account_id := coalesce(
        accounting.product_account(new.variant_id, m.company_id, case when m.type like 'customer_%' then 'income' else 'expense' end),
        (select default_account_id from accounting.journal where id = m.journal_id));
      new.account_id := accounting.map_account(m.tax_regime_id, new.account_id);
    end if;
    -- tax-report tags of the base amount (cash-basis taxes report their base when paid, see accounting.cash_basis_entry)
    select coalesce(array_agg(distinct tag), '{}') into new.tax_tags
      from accounting.flatten_taxes(new.tax_ids) ft join accounting.tax t on t.id = ft.id and t.tax_point <> 'payment',
           unnest(case when m.type like '%credit_note' then t.base_tags_refund else t.base_tags_invoice end) tag;
    if new.name is null and new.variant_id is not null then
      select p.name into new.name from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = new.variant_id;
    end if;
    v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, m.currency_id);
    new.net_amount := (v_tax ->> 'total_excluded')::numeric;
    new.gross_amount    := (v_tax ->> 'total_included')::numeric;
    new.currency_id := m.currency_id;
    new.foreign_amount := v_sign * new.net_amount;
    v_amt := round(new.foreign_amount / m.currency_rate, v_dec);
    new.debit := greatest(v_amt, 0); new.credit := greatest(-v_amt, 0);
  elsif new.kind in ('section','note') then
    new.debit := 0; new.credit := 0; new.foreign_amount := 0;
  elsif new.currency_id is null then
    select currency_id into new.currency_id from core.company where id = m.company_id;
    new.foreign_amount := new.debit - new.credit;
  end if;
  return new;
end $$;

create or replace function accounting.bill_control_blockers(p_journal_entry_ids bigint[])
returns table (journal_entry_id bigint, rank int, code text, message text, hint text, field text) language plpgsql stable as $$
begin
  return query
  select m.id, 7, 'approval_required',
         format('a bill of %s needs approval (threshold %s)', round(m.gross_total / m.currency_rate, 2), accounting.setting_text(m.company_id, 'bill_approval_threshold')),
         case when m.approved_at is null then 'Ask an approver to approve it (accounting.journal_entry_approve).'
              else 'The bill changed since it was approved: approve it again.' end, 'approved_by'
    from accounting.journal_entry m
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type in ('vendor_bill', 'vendor_receipt')
     and accounting.setting_text(m.company_id, 'bill_approval_threshold') is not null
     and m.gross_total / m.currency_rate >= accounting.setting_text(m.company_id, 'bill_approval_threshold')::numeric
     and m.approved_total is distinct from m.gross_total;
  return query
  select m.id, 8, 'duplicate_bill', format('%s already has invoice %s from this vendor', d.name, m.ref),
         'Check it is not the same invoice; if the vendor really reused the number, add a suffix to the reference.', 'ref'
    from accounting.journal_entry m
    join lateral (select x.id, coalesce(x.name, 'a draft bill') as name from accounting.journal_entry x
                   where x.company_id = m.company_id and x.type = m.type and x.id <> m.id and x.state <> 'cancelled'
                     and core.account_holder(x.party_id) = core.account_holder(m.party_id)
                     and upper(regexp_replace(x.ref, '[^A-Za-z0-9]', '', 'g')) = upper(regexp_replace(m.ref, '[^A-Za-z0-9]', '', 'g'))
                   order by x.id limit 1) d on true
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type in ('vendor_bill', 'vendor_credit_note')
     and regexp_replace(coalesce(m.ref, ''), '[^A-Za-z0-9]', '', 'g') <> '';
  return query
  select m.id, 9, 'over_billed',
         format('%s: %s billed on the order, %s %s', coalesce(l.name, p.name), pl.billed_qty,
                case when coalesce(p.billing_basis, 'receipt') = 'purchase' then 'ordered' else 'received' end,
                case when coalesce(p.billing_basis, 'receipt') = 'purchase' then pl.quantity else pl.received_qty end),
         'Bill what was received (or ordered), or raise the tolerance bill_quantity_tolerance_percent.', 'lines'
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'product' and l.purchase_order_line_id is not null
    join purchasing.purchase_order_line pl on pl.id = l.purchase_order_line_id
    join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'vendor_bill'
     and accounting.setting_text(m.company_id, 'bill_quantity_tolerance_percent') is not null
     and pl.billed_qty > (case when coalesce(p.billing_basis, 'receipt') = 'purchase' then pl.quantity else pl.received_qty end)
                         * (1 + accounting.setting_text(m.company_id, 'bill_quantity_tolerance_percent')::numeric / 100.0);
  return query
  select m.id, 10, 'price_above_order',
         format('%s: billed at %s, ordered at %s', coalesce(l.name, p.name), round(l.unit_price * (1 - l.discount / 100.0), 4),
                round(pl.unit_price * (1 - pl.discount / 100.0) * core.unit_convert(1, l.unit_id, pl.unit_id), 4)),
         'Check the price with the vendor, or raise the tolerance bill_price_tolerance_percent.', 'lines'
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'product' and l.purchase_order_line_id is not null
    join purchasing.purchase_order_line pl on pl.id = l.purchase_order_line_id
    join purchasing.purchase_order o on o.id = pl.order_id and o.currency_id = m.currency_id
    join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'vendor_bill'
     and accounting.setting_text(m.company_id, 'bill_price_tolerance_percent') is not null
     and l.unit_price * (1 - l.discount / 100.0)
         > pl.unit_price * (1 - pl.discount / 100.0) * core.unit_convert(1, l.unit_id, pl.unit_id)
           * (1 + accounting.setting_text(m.company_id, 'bill_price_tolerance_percent')::numeric / 100.0);
end $$;
comment on function accounting.bill_control_blockers(bigint[]) is 'The vendor bill controls of accounting.journal_entry_blockers: approval above the company''s bill_approval_threshold (in company currency, gross), an invoice number (ref, ignoring spaces and punctuation) the vendor already used on another bill, and, when the tolerances are set, bill lines billing more than was received (or ordered) or above the order price.';

create or replace function accounting.journal_entry_blockers(p_journal_entry_ids bigint[])
returns table (journal_entry_id bigint, code text, message text, hint text, field text) language sql stable as $$
  -- what stops each draft entry from being posted, in the order accounting.journal_entry_post checks it
  select x.id, x.code, x.message, x.hint, x.field from (
    select m.id, 1 as rank, 'party_required' as code, 'an invoice needs a party' as message,
           case when m.type like 'customer_%' then 'Choose the customer.' else 'Choose the vendor.' end as hint, 'party_id' as field
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.party_id is null
    union all
    select m.id, 2, 'negative_total', 'an invoice total cannot be negative', 'Create a credit note instead.', 'gross_total'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.gross_total < 0
    union all
    select m.id, 3, 'move_empty', 'the entry has no lines', 'Add at least one line.', 'lines'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft'
       and not exists (select 1 from accounting.journal_line l where l.journal_entry_id = m.id and l.kind not in ('section','note'))
    union all
    select m.id, 4, 'period_locked', format('the accounting period containing %s is locked', m.date),
           format('Use a date after %s, or ask an accountant to change the lock date.', accounting.lock_date(m.company_id, j.type)), 'date'
      from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.date <= coalesce(accounting.lock_date(m.company_id, j.type), '-infinity')
    union all
    select m.id, 5, 'entry_unbalanced', format('debits and credits differ by %s', sum(l.debit - l.credit)), 'Add or correct a line so the entry balances.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'entry' group by m.id having sum(l.debit - l.credit) <> 0
    union all
    select m.id, 6, 'account_inactive', format('the entry uses the archived account %s %s', min(a.code), min(a.name)),
           'Choose an active account on that line, or reactivate the account.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id join accounting.account a on a.id = l.account_id and not a.active
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' group by m.id
    union all
    select b.journal_entry_id, b.rank, b.code, b.message, b.hint, b.field from accounting.bill_control_blockers(p_journal_entry_ids) b
  ) x order by x.id, x.rank
$$;
comment on function accounting.journal_entry_blockers(bigint[]) is '@action Why draft entries, invoices or bills cannot be posted yet, each with the field to fix and how: no party, a negative total, no line, a locked period, unbalanced lines, an archived account, and the vendor bill controls (approval, a duplicate invoice number, the three-way match with the purchase order). The same checks, in the same order, as accounting_journal_entry_post. One row per problem; none means the entry can be posted. Read-only.';

create or replace function accounting.journal_entry_approve(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_kind text;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  perform core.require('accounting', 'admin');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state <> 'draft' or m.type not in ('vendor_bill', 'vendor_receipt') then
    perform core.fail('not_approvable', 'only draft vendor bills are approved');
  end if;
  -- segregation of duties: the person who keyed the bill in does not approve it (agents and the system excepted)
  select kind into v_kind from core.app_user where id = core.uid();
  if m.created_by = core.uid() and coalesce(v_kind, 'internal') = 'internal' then
    perform core.fail('approver_is_author', 'you entered this bill, so someone else approves it', 'Ask another approver.');
  end if;
  update accounting.journal_entry set approved_by = core.uid(), approved_at = now(), approved_total = m.gross_total where id = m.id;
  perform core.emit('accounting.journal_entry.approved', 'accounting.journal_entry', m.id, jsonb_build_object('name', m.ref, 'gross_total', m.gross_total), m.company_id);
end $$;
comment on function accounting.journal_entry_approve(bigint) is '@action Approve a draft vendor bill for posting (needed above the company''s bill_approval_threshold). Someone other than who entered it, with accounting admin rights; a bill whose total changes afterwards needs approving again. [when state in (draft)]';

create or replace function accounting.withholding_report(p_company_id bigint, p_from date, p_to date)
returns table (party_id bigint, party_name text, party_vat text, tax_id bigint, tax_name text, usage text, documents int, base numeric, withheld numeric)
language sql stable as $$
  select p.id, p.name, p.vat, t.id, t.name, t.usage, count(distinct m.id)::int,
         sum(abs(coalesce(l.tax_base, 0)) * case when m.type like '%credit_note' then -1 else 1 end),
         sum(abs(l.debit - l.credit) * case when m.type like '%credit_note' then -1 else 1 end)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.tax t on t.id = l.tax_id and t.is_withholding
    left join core.party p on p.id = core.account_holder(m.party_id)
   where l.company_id = p_company_id and l.kind = 'tax' and l.date between p_from and p_to
   group by p.id, p.name, p.vat, t.id, t.name, t.usage
   order by t.usage, p.name, t.name
$$;
comment on function accounting.withholding_report(bigint, date, date) is '@action Tax withheld in a period, per party and withholding tax: the documents, the base and the amount withheld (credit notes deducted). usage purchase: withheld from suppliers and owed to the tax authority (the basis of the withholding return and of the certificates to suppliers); usage sale: withheld by customers. Read-only.';

create or replace function accounting.cash_flow_section(p_type text, p_tags text[]) returns text language sql immutable as $$
  select case when 'cf_cash' = any(p_tags) then 'cash' when 'cf_operating' = any(p_tags) then 'operating'
              when 'cf_investing' = any(p_tags) then 'investing' when 'cf_financing' = any(p_tags) then 'financing'
              when p_type = 'liquidity' then 'cash'
              when accounting.is_result_type(p_type) then 'result'
              when p_type in ('fixed_asset', 'non_current_asset') then 'investing'
              when p_type in ('equity', 'current_year_result', 'non_current_liability', 'credit_card') then 'financing'
              when p_type = 'memorandum' then 'none'
              else 'operating' end
$$;
comment on function accounting.cash_flow_section(text, text[]) is 'The cash flow section of an account: by tag (cf_cash, cf_operating, cf_investing, cf_financing), else by type: liquidity is cash; fixed and other non-current assets investing; equity, long-term debt and credit cards financing; receivables, payables and other current items operating.';

create or replace function accounting.cash_flow_statement(p_company_id bigint, p_from date, p_to date)
returns table (section text, code text, name text, amount numeric) language sql stable as $$
  with l as (
    select l.journal_entry_id, l.date, l.debit - l.credit as amount, a.type, accounting.cash_flow_section(a.type, a.tags) as section
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.account a on a.id = l.account_id
     where l.company_id = p_company_id and l.date <= p_to
       and not exists (select 1 from accounting.fiscal_year f where f.closing_entry_id = m.id)),
  p as (select * from l where date >= p_from),
  -- depreciation and amortisation: depreciation charges booked against fixed or other non-current assets
  dep as (
    select coalesce(sum(p.amount), 0) as amount from p
     where p.type = 'depreciation'
       and exists (select 1 from accounting.journal_line x join accounting.account xa on xa.id = x.account_id
                    where x.journal_entry_id = p.journal_entry_id and accounting.cash_flow_section(xa.type, xa.tags) = 'investing')),
  v as (
    select -coalesce(sum(amount) filter (where section = 'result'), 0) as result,
           -coalesce(sum(amount) filter (where section = 'operating' and type = 'receivable'), 0) as receivables,
           -coalesce(sum(amount) filter (where section = 'operating' and type = 'payable'), 0) as payables,
           -coalesce(sum(amount) filter (where section = 'operating' and type not in ('receivable', 'payable')), 0) as other_working,
           -coalesce(sum(amount) filter (where section = 'investing'), 0) as investing,
           -coalesce(sum(amount) filter (where section = 'financing' and type in ('equity', 'current_year_result')), 0) as equity,
           -coalesce(sum(amount) filter (where section = 'financing' and type not in ('equity', 'current_year_result')), 0) as debt
      from p),
  c as (select coalesce(sum(amount) filter (where date < p_from and section = 'cash'), 0) as opening,
               coalesce(sum(amount) filter (where section = 'cash'), 0) as closing from l)
  select x.section, x.code, x.name, round(x.amount, 2)
    from v, dep, c, lateral (values
      (1, 'operating', 'OP-RESULT', 'Result of the period', v.result),
      (2, 'operating', 'OP-DEPR', 'Depreciation and amortisation', dep.amount),
      (3, 'operating', 'OP-RECEIVABLES', 'Change in trade receivables', v.receivables),
      (4, 'operating', 'OP-PAYABLES', 'Change in trade payables', v.payables),
      (5, 'operating', 'OP-OTHER', 'Change in other current assets and liabilities', v.other_working),
      (6, 'operating', 'OPERATING', 'Cash flow from operating activities', v.result + dep.amount + v.receivables + v.payables + v.other_working),
      (7, 'investing', 'INV-ASSETS', 'Purchases and sales of fixed and other non-current assets', v.investing - dep.amount),
      (8, 'investing', 'INVESTING', 'Cash flow from investing activities', v.investing - dep.amount),
      (9, 'financing', 'FIN-EQUITY', 'Capital contributions and distributions', v.equity),
      (10, 'financing', 'FIN-DEBT', 'Borrowings and repayments', v.debt),
      (11, 'financing', 'FINANCING', 'Cash flow from financing activities', v.equity + v.debt),
      (12, 'cash', 'NET-CHANGE', 'Net change in cash', v.result + v.receivables + v.payables + v.other_working + v.investing + v.equity + v.debt),
      (13, 'cash', 'CASH-OPENING', 'Cash at the start of the period', c.opening),
      (14, 'cash', 'CASH-CLOSING', 'Cash at the end of the period', c.closing),
      (15, 'cash', 'CHECK', 'Closing cash - opening cash - net change (always zero)',
           c.closing - c.opening - (v.result + v.receivables + v.payables + v.other_working + v.investing + v.equity + v.debt))
    ) as x(ord, section, code, name, amount)
   order by x.ord
$$;
comment on function accounting.cash_flow_statement(bigint, date, date) is '@action Cash flow statement of a period, indirect method: the result, depreciation and amortisation, the change in receivables, payables and other working capital (operating), purchases and sales of non-current assets (investing), capital and borrowings (financing), and the change in cash from opening to closing. An account''s section follows its type unless a tag says otherwise (cf_cash, cf_operating, cf_investing, cf_financing, e.g. cf_financing on a short-term loan). Year-end closing entries are left out. The CHECK line is always zero. Read-only.';

create or replace function accounting.bad_debt_assessment(p_company_id bigint, p_as_of date default current_date)
returns table (journal_line_id bigint, journal_entry_id bigint, entry_name text, party_id bigint, party_name text, due_on date, days_overdue int,
               open_amount numeric, base numeric, percent numeric, provision numeric)
language sql stable as $$
  select l.id, m.id, m.name, p.id, p.name, coalesce(l.due_on, l.date), (p_as_of - coalesce(l.due_on, l.date))::int, l.balance_due,
         round(l.balance_due * case when m.gross_total <> 0 then m.net_total / m.gross_total else 1 end, 2), r.percent,
         round(round(l.balance_due * case when m.gross_total <> 0 then m.net_total / m.gross_total else 1 end, 2) * r.percent / 100.0, 2)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.account a on a.id = l.account_id and a.type = 'receivable'
    left join core.party p on p.id = core.account_holder(l.party_id)
    cross join lateral (select percent from accounting.bad_debt_rule b
                         where b.company_id = p_company_id and b.days_overdue <= p_as_of - coalesce(l.due_on, l.date)
                         order by b.days_overdue desc limit 1) r
   where l.company_id = p_company_id and l.balance_due > 0 and l.date <= p_as_of
   order by p.name, coalesce(l.due_on, l.date), l.id
$$;
comment on function accounting.bad_debt_assessment(bigint, date) is '@action The doubtful receivables at a date: each open customer item overdue enough for a bad debt rule, its open amount, the base without tax, the rate and the provision it calls for. Open amounts are today''s. Read-only.';

create or replace function accounting.bad_debt_provision(p_company_id bigint, p_as_of date default current_date) returns jsonb
language plpgsql set app.action = 'on' as $$
declare v_prov bigint; v_exp bigint; v_rel bigint; v_target numeric; v_current numeric; v_adj numeric; v_entry bigint; v_date date;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if not exists (select 1 from accounting.bad_debt_rule where company_id = p_company_id) then
    perform core.fail('no_bad_debt_rules', 'the company has no bad debt rules', 'Add rows to accounting.bad_debt_rule, e.g. 90 days overdue: 50 percent.');
  end if;
  v_prov := accounting.setting_id(p_company_id, 'bad_debt_provision_account_id');
  v_exp := accounting.setting_id(p_company_id, 'bad_debt_expense_account_id');
  v_rel := coalesce(accounting.setting_id(p_company_id, 'bad_debt_release_account_id'), v_exp);
  if v_prov is null or v_exp is null then
    perform core.fail('missing_account', 'the bad debt accounts are not configured', 'Set the company settings bad_debt_provision_account_id and bad_debt_expense_account_id.');
  end if;
  select coalesce(sum(provision), 0) into v_target from accounting.bad_debt_assessment(p_company_id, p_as_of);
  select coalesce(-sum(l.debit - l.credit), 0) into v_current
    from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.account_id = v_prov and l.date <= p_as_of;
  v_adj := v_target - v_current;
  v_date := accounting.open_date(p_company_id, p_as_of);
  if v_adj <> 0 then
    v_entry := accounting.post_simple_entry(p_company_id, accounting.setting_id(p_company_id, 'misc_journal_id'), v_date,
                 'Bad debt provision ' || to_char(p_as_of, 'YYYY-MM-DD'),
                 jsonb_build_array(jsonb_build_object('account_id', case when v_adj > 0 then v_exp else v_rel end, 'debit', greatest(v_adj, 0), 'credit', greatest(-v_adj, 0)),
                                   jsonb_build_object('account_id', v_prov, 'debit', greatest(-v_adj, 0), 'credit', greatest(v_adj, 0))));
    perform core.emit('accounting.bad_debt.provisioned', 'accounting.journal_entry', v_entry, jsonb_build_object('target', v_target, 'adjustment', v_adj), p_company_id);
  end if;
  return jsonb_build_object('target', v_target, 'previous', v_current, 'adjustment', v_adj, 'journal_entry_id', v_entry, 'date', v_date);
end $$;
comment on function accounting.bad_debt_provision(bigint, date) is '@action Bring the provision for doubtful receivables to what accounting.bad_debt_assessment calls for at p_as_of: posts the difference (bad_debt_expense_account_id against bad_debt_provision_account_id, a release to bad_debt_release_account_id when it falls), dated p_as_of or the first open day. Run it at each period end. Returns {target, previous, adjustment, journal_entry_id, date}.';

create or replace function accounting.bad_debt_write_off(p_journal_entry_id bigint, p_date date default current_date, p_reason text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_loss bigint; v_open numeric; v_entry bigint; v_lines bigint[];
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state <> 'posted' or m.type not in ('customer_invoice', 'customer_receipt') then
    perform core.fail('not_writable_off', 'only posted customer invoices are written off');
  end if;
  select coalesce(sum(l.balance_due), 0), array_agg(l.id) into v_open, v_lines
    from accounting.journal_line l join accounting.account a on a.id = l.account_id and a.type = 'receivable'
   where l.journal_entry_id = m.id and l.balance_due > 0;
  if v_open <= 0 then perform core.fail('nothing_open', format('%s has nothing left to pay', m.name)); end if;
  v_loss := coalesce(accounting.setting_id(m.company_id, 'bad_debt_loss_account_id'), accounting.setting_id(m.company_id, 'bad_debt_expense_account_id'));
  if v_loss is null then
    perform core.fail('missing_account', 'the bad debt loss account is not configured', 'Set the company setting bad_debt_loss_account_id (or bad_debt_expense_account_id).');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (m.company_id, accounting.setting_id(m.company_id, 'misc_journal_id'), 'entry', accounting.open_date(m.company_id, p_date),
          (select currency_id from core.company where id = m.company_id), format('Bad debt %s%s', m.name, coalesce(': ' || p_reason, '')), m.name)
  returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit)
  select v_entry, m.company_id, v_loss, m.party_id, 'Written off: ' || m.name, v_open, 0
  union all
  select v_entry, m.company_id, l.account_id, l.party_id, 'Written off: ' || m.name, 0, l.balance_due
    from accounting.journal_line l where l.id = any(v_lines);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  perform core.trust_begin();
  perform accounting.reconcile(v_lines || array(select w.id from accounting.journal_line w where w.journal_entry_id = v_entry and w.credit > 0));
  perform core.trust_end();
  perform core.emit('accounting.bad_debt.written_off', 'accounting.journal_entry', m.id, jsonb_build_object('amount', v_open, 'entry_id', v_entry), m.company_id);
  return v_entry;
end $$;
comment on function accounting.bad_debt_write_off(bigint, date, text) is '@action Write off what is left to pay on a posted customer invoice that will not be paid: the open amount goes to bad_debt_loss_account_id (default the bad debt expense account) and the invoice is settled. The next accounting.bad_debt_provision releases what was provided for it. Recover the VAT with the tax authority''s procedure (a credit note or the bad-debt relief box of the return). Returns the entry id.';

create or replace function accounting.payroll_import(p_company_id bigint, p_period_start date, p_period_end date, p_lines jsonb,
                                          p_date date default null, p_source text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_run bigint; x jsonb; v_emp bigint; n int := 0;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if exists (select 1 from accounting.payroll_run where company_id = p_company_id and state <> 'cancelled'
              and period_start = p_period_start and period_end = p_period_end and source is not distinct from p_source) then
    perform core.fail('payroll_duplicate', format('a payroll run for %s to %s is already imported', p_period_start, p_period_end),
                      'Cancel it first (accounting.payroll_cancel) to import it again.');
  end if;
  insert into accounting.payroll_run (company_id, name, period_start, period_end, date, source)
  values (p_company_id, 'Payroll ' || to_char(p_period_end, 'YYYY-MM'), p_period_start, p_period_end, coalesce(p_date, p_period_end), p_source)
  returning id into v_run;
  for x in select * from jsonb_array_elements(p_lines) loop
    n := n + 1;
    -- the employee, by id, badge code or work e-mail
    select id into v_emp from hr.employee
     where company_id = p_company_id
       and (id = (x ->> 'employee_id')::bigint or badge_code = x ->> 'badge_code' or work_email = (x ->> 'work_email')::citext)
     order by id limit 1;
    if v_emp is null then
      perform core.fail('unknown_employee', format('line %s: no employee %s in this company', n, coalesce(x ->> 'employee_id', x ->> 'badge_code', x ->> 'work_email', '(none given)')),
                        'Give employee_id, badge_code or work_email of an employee of the company.', 'lines');
    end if;
    if round(coalesce((x ->> 'net_pay')::numeric, 0), 2) <> round(coalesce((x ->> 'gross')::numeric, 0), 2) - round(coalesce((x ->> 'employee_contributions')::numeric, 0), 2)
                                                           - round(coalesce((x ->> 'income_tax')::numeric, 0), 2) - round(coalesce((x ->> 'other_deductions')::numeric, 0), 2) then
      perform core.fail('payroll_line_unbalanced', format('line %s (%s): net pay is not gross less contributions, tax and deductions', n, (select name from hr.employee where id = v_emp)),
                        'Check the amounts the payroll provider exported.', 'lines');
    end if;
    insert into accounting.payroll_line (payroll_run_id, company_id, employee_id, gross, employer_contributions, employee_contributions, income_tax, other_deductions, net_pay, analytic_distribution)
    values (v_run, p_company_id, v_emp, round(coalesce((x ->> 'gross')::numeric, 0), 2), round(coalesce((x ->> 'employer_contributions')::numeric, 0), 2),
            round(coalesce((x ->> 'employee_contributions')::numeric, 0), 2), round(coalesce((x ->> 'income_tax')::numeric, 0), 2),
            round(coalesce((x ->> 'other_deductions')::numeric, 0), 2), round((x ->> 'net_pay')::numeric, 2), nullif(x -> 'analytic_distribution', 'null'::jsonb));
  end loop;
  if n = 0 then perform core.fail('payroll_empty', 'the payroll run has no line'); end if;
  return v_run;
end $$;
comment on function accounting.payroll_import(bigint, date, date, jsonb, date, text) is '@action Import a payroll provider''s run for a period: p_lines = [{employee_id | badge_code | work_email, gross, employer_contributions, employee_contributions, income_tax, other_deductions, net_pay, analytic_distribution}], each with net_pay = gross - employee_contributions - income_tax - other_deductions (amounts in cents). One run per period and source. Returns the run id, in draft: post it with accounting.payroll_post.';

create or replace function accounting.payroll_post(p_payroll_run_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare r accounting.payroll_run; v_wages bigint; v_charges bigint; v_social bigint; v_tax bigint; v_net bigint; v_other bigint; v_entry bigint;
begin
  perform core.require_row('accounting.payroll_run', p_payroll_run_id, 'write');
  select * into r from accounting.payroll_run where id = p_payroll_run_id for update;
  if r.state <> 'draft' then perform core.fail('payroll_not_draft', format('the payroll run is %s', r.state)); end if;
  v_wages := accounting.setting_id(r.company_id, 'payroll_wages_account_id');
  v_charges := coalesce(accounting.setting_id(r.company_id, 'payroll_employer_charges_account_id'), v_wages);
  v_social := accounting.setting_id(r.company_id, 'payroll_social_security_account_id');
  v_tax := coalesce(accounting.setting_id(r.company_id, 'payroll_tax_account_id'), v_social);
  v_net := coalesce(accounting.setting_id(r.company_id, 'payroll_net_payable_account_id'), accounting.setting_id(r.company_id, 'employee_payable_account_id'));
  v_other := coalesce(accounting.setting_id(r.company_id, 'payroll_deductions_account_id'), v_net);
  if v_wages is null or v_social is null or v_net is null then
    perform core.fail('missing_account', 'the payroll accounts are not configured',
                      'Set the company settings payroll_wages_account_id, payroll_social_security_account_id and payroll_net_payable_account_id.');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (r.company_id, accounting.setting_id(r.company_id, 'misc_journal_id'), 'entry', accounting.open_date(r.company_id, r.date),
          (select currency_id from core.company where id = r.company_id), r.name, coalesce(r.source, r.name))
  returning id into v_entry;
  -- totals only: the journal is read more widely than salaries may be, so no line names an employee (the detail stays in
  -- the private payroll lines); expenses keep their analytic distribution
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
  select v_entry, r.company_id, x.account_id, x.name, greatest(x.amount, 0), greatest(-x.amount, 0), x.distribution
    from (select v_wages as account_id, 'Gross pay' as name, sum(l.gross) as amount, l.analytic_distribution as distribution, 1 as k
            from accounting.payroll_line l where l.payroll_run_id = r.id group by l.analytic_distribution
          union all
          select v_charges, 'Employer contributions', sum(l.employer_contributions), l.analytic_distribution, 2
            from accounting.payroll_line l where l.payroll_run_id = r.id group by l.analytic_distribution
          union all
          select v_social, 'Social security contributions', -sum(l.employee_contributions + l.employer_contributions), null, 3
            from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_tax, 'Income tax withheld', -sum(l.income_tax), null, 4 from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_other, 'Other deductions', -sum(l.other_deductions), null, 5 from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_net, 'Net pay', -sum(l.net_pay), null, 6 from accounting.payroll_line l where l.payroll_run_id = r.id) x
   where x.amount <> 0
   order by x.k;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update accounting.payroll_run set state = 'posted', journal_entry_id = v_entry where id = r.id;
  perform core.emit('accounting.payroll_run.posted', 'accounting.payroll_run', r.id, jsonb_build_object('journal_entry_id', v_entry), r.company_id);
  return v_entry;
end $$;
comment on function accounting.payroll_post(bigint) is '@action Post a payroll run as one entry, dated the run''s date (or the first open day), in totals so that no journal line names an employee: gross pay and employer contributions as expenses (payroll_wages_account_id, payroll_employer_charges_account_id, per analytic distribution), social security contributions (payroll_social_security_account_id), income tax withheld (payroll_tax_account_id), other deductions (payroll_deductions_account_id) and net pay (payroll_net_payable_account_id) as liabilities. The amounts per employee stay in the private payroll lines. Returns the entry id. [when state in (draft)]';

create or replace function accounting.payroll_cancel(p_payroll_run_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare r accounting.payroll_run;
begin
  perform core.require_row('accounting.payroll_run', p_payroll_run_id, 'write');
  select * into r from accounting.payroll_run where id = p_payroll_run_id for update;
  if r.state = 'cancelled' then return; end if;
  if r.state = 'posted' then
    perform core.trust_begin(); perform accounting.journal_entry_reverse(r.journal_entry_id, accounting.open_date(r.company_id, r.date), 'payroll run cancelled', true); perform core.trust_end();
  end if;
  update accounting.payroll_run set state = 'cancelled' where id = r.id;
end $$;
comment on function accounting.payroll_cancel(bigint) is '@action Cancel a payroll run (a posted one is reversed), so the corrected run can be imported again. [when state in (draft, posted)]';

create or replace function accounting.load_pack(p_company_id bigint, p_pack jsonb) returns jsonb language plpgsql set app.action = 'on' as $$
declare
  d jsonb := coalesce(p_pack -> 'defaults', '{}'); v_digits int := coalesce((p_pack ->> 'code_digits')::int, 6);
  v_country bigint; r record; v_bank bigint; v_cash bigint; v_susp bigint; v_code text;
  v_inv bigint; v_bill bigint; v_misc bigint; v_exch bigint; v_bnk bigint; v_csh bigint; v_na int; v_nt int; v_nf int;
begin
  perform core.require('accounting', 'admin');
  if not exists (select 1 from core.company where id = p_company_id) then perform core.fail('not_found', 'company not found'); end if;
  if (select settings ? 'localisation_pack' from core.company where id = p_company_id) then
    perform core.fail('pack_loaded', format('company already uses pack %s', (select settings ->> 'localisation_pack' from core.company where id = p_company_id)),
                      'A company keeps one chart of accounts; create another company for another country.');
  end if;
  select id into v_country from core.country where code = p_pack ->> 'country';
  if v_country is null then perform core.fail('unknown_country', format('pack country %s is not in core.country', p_pack ->> 'country')); end if;

  for r in select key, value from jsonb_each(coalesce(p_pack -> 'country_groups', '{}')) loop
    update core.country set groups = array_append(groups, r.key)
     where code in (select jsonb_array_elements_text(r.value)) and not r.key = any(groups);
  end loop;

  -- chart of accounts
  insert into accounting.account (company_id, code, name, type, is_reconcilable, tags)
  select p_company_id, a ->> 'code', a ->> 'name', a ->> 'type',
         coalesce((a ->> 'is_reconcilable')::boolean, false) or a ->> 'type' in ('receivable', 'payable'),
         coalesce(array(select jsonb_array_elements_text(a -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'accounts') a
  on conflict (company_id, code) do nothing;
  get diagnostics v_na = row_count;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.account', acc.id, 'name', t.key, t.value
    from jsonb_array_elements(p_pack -> 'accounts') a join accounting.account acc on acc.company_id = p_company_id and acc.code = a ->> 'code',
         jsonb_each_text(coalesce(a -> 'translations', '{}')) t
  on conflict do nothing;

  -- taxes (names must be unique per usage: later duplicates get their key appended)
  insert into accounting.tax (company_id, code, name, label, usage, computation, amount, tax_included, affects_later_taxes, affected_by_earlier_taxes,
                              tax_group, tax_point, scope, base_tags_invoice, base_tags_refund, country_id, legal_notes, sequence, active)
  select p_company_id, x ->> 'key',
         (x ->> 'name') || case when row_number() over (partition by x ->> 'name', x ->> 'usage' order by ord) > 1 then ' (' || (x ->> 'key') || ')' else '' end,
         coalesce(x ->> 'label', x ->> 'name'), x ->> 'usage', x ->> 'computation', (x ->> 'amount')::numeric,
         coalesce((x ->> 'tax_included')::boolean, false), coalesce((x ->> 'affects_later_taxes')::boolean, false), coalesce((x ->> 'affected_by_earlier_taxes')::boolean, true),
         coalesce(x ->> 'group', 'Taxes'), coalesce(x ->> 'tax_point', 'invoice'), x ->> 'scope',
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'invoice')), '{}'),
         coalesce(array(select jsonb_array_elements_text(x -> 'base_tags' -> 'refund')), '{}'),
         v_country, x ->> 'legal_notes', coalesce((x ->> 'sequence')::int, 10), coalesce((x ->> 'active')::boolean, true)
    from jsonb_array_elements(p_pack -> 'taxes') with ordinality t(x, ord);
  get diagnostics v_nt = row_count;
  update accounting.tax t set child_tax_ids = array(select c.id from accounting.tax c, jsonb_array_elements_text(x -> 'children') k
                                                     where c.company_id = p_company_id and c.code = k)
    from jsonb_array_elements(p_pack -> 'taxes') x
   where t.company_id = p_company_id and t.code = x ->> 'key' and jsonb_array_length(coalesce(x -> 'children', '[]')) > 0;
  insert into accounting.tax_distribution (tax_id, document_type, factor_percent, account_id, tags)
  select t.id, ds ->> 'document_type', coalesce((ds ->> 'factor_percent')::numeric, 100),
         (select a.id from accounting.account a where a.company_id = p_company_id and a.code = ds ->> 'account'),
         coalesce(array(select jsonb_array_elements_text(ds -> 'tags')), '{}')
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_array_elements(coalesce(x -> 'distribution', '[]')) ds;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax', t.id, 'name', tr.key, tr.value
    from jsonb_array_elements(p_pack -> 'taxes') x join accounting.tax t on t.company_id = p_company_id and t.code = x ->> 'key',
         jsonb_each_text(coalesce(x -> 'translations', '{}')) tr
  on conflict do nothing;

  -- tax regimes and their tax / account replacements
  insert into accounting.tax_regime (company_id, code, name, applies_automatically, requires_vat_number, country_id, country_group, note, sequence)
  select p_company_id, f ->> 'key', f ->> 'name', coalesce((f ->> 'applies_automatically')::boolean, false), coalesce((f ->> 'requires_vat_number')::boolean, false),
         (select id from core.country where code = f ->> 'country'), f ->> 'country_group', f ->> 'note', coalesce((f ->> 'sequence')::int, 10)
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f;
  get diagnostics v_nf = row_count;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'tax', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_map', '[]')) m
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = m ->> 'tax_regime'
    join accounting.tax s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.tax tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into accounting.tax_regime_rule (tax_regime_id, kind, source_id, target_id)
  select fp.id, 'account', s.id, tg.id
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f
    join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_array_elements(coalesce(f -> 'account_map', '[]')) m
    join accounting.account s on s.company_id = p_company_id and s.code = m ->> 'source'
    join accounting.account tg on tg.company_id = p_company_id and tg.code = m ->> 'target'
  on conflict do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.tax_regime', fp.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'tax_regimes', '[]')) f join accounting.tax_regime fp on fp.company_id = p_company_id and fp.code = f ->> 'key',
         jsonb_each_text(coalesce(f -> 'translations', '{}')) tr
  on conflict do nothing;

  -- liquidity and suspense accounts, then the standard journals
  v_code := rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Bank', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_bank;
  v_code := rpad(coalesce(d ->> 'cash_prefix', '57'), v_digits - 1, '0') || '1';
  insert into accounting.account (company_id, code, name, type) values (p_company_id, v_code, 'Cash', 'liquidity')
  on conflict (company_id, code) do update set name = accounting.account.name returning id into v_cash;
  select id into v_susp from accounting.account where company_id = p_company_id and code = d ->> 'suspense_account';
  if v_susp is null then
    insert into accounting.account (company_id, code, name, type, is_reconcilable)
    values (p_company_id, rpad(coalesce(d ->> 'bank_prefix', '55'), v_digits - 2, '0') || '99', 'Bank suspense', 'current_asset', true)
    on conflict (company_id, code) do update set is_reconcilable = true returning id into v_susp;
  end if;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'INV', 'Customer Invoices', 'sale', (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_inv;
  insert into accounting.journal (company_id, code, name, type, default_account_id)
  values (p_company_id, 'BILL', 'Vendor Bills', 'purchase', (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bill;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'MISC', 'Miscellaneous Operations', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_misc;
  insert into accounting.journal (company_id, code, name, type) values (p_company_id, 'EXCH', 'Exchange Differences', 'general')
  on conflict (company_id, code) do update set name = excluded.name returning id into v_exch;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id,
                                  profit_account_id, loss_account_id)
  values (p_company_id, 'BNK', 'Bank', 'bank', v_bank, v_susp, null, null)
  on conflict (company_id, code) do update set name = excluded.name returning id into v_bnk;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id, profit_account_id, loss_account_id)
  values (p_company_id, 'CSH', 'Cash', 'cash', v_cash, v_susp,
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_income_account'),
          (select id from accounting.account where company_id = p_company_id and code = d ->> 'cash_difference_expense_account'))
  on conflict (company_id, code) do update set name = excluded.name returning id into v_csh;

  update core.company c set
    country_id = coalesce(c.country_id, v_country),
    settings = c.settings || jsonb_strip_nulls(jsonb_build_object(
      'localisation_pack', p_pack ->> 'code',
      'receivable_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'receivable_account'),
      'payable_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'payable_account'),
      'income_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'income_account'),
      'expense_account_id',    (select id from accounting.account where company_id = p_company_id and code = d ->> 'expense_account'),
      'exchange_gain_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_gain_account'),
      'exchange_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'exchange_loss_account'),
      'stock_valuation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_valuation_account'),
      'stock_variation_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_variation_account'),
      'stock_input_account_id',     (select id from accounting.account where company_id = p_company_id and code = d ->> 'stock_input_account'),
      'price_difference_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'price_difference_account'),
      'bad_debt_provision_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_provision_account'),
      'bad_debt_expense_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_expense_account'),
      'bad_debt_release_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_release_account'),
      'bad_debt_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'bad_debt_loss_account'),
      'payroll_wages_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_wages_account'),
      'payroll_employer_charges_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_employer_charges_account'),
      'payroll_social_security_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_social_security_account'),
      'payroll_tax_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_tax_account'),
      'payroll_net_payable_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_net_payable_account'),
      'payroll_deductions_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'payroll_deductions_account'),
      'result_account_id',      (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_account'),
      'result_loss_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'result_loss_account'),
      'default_sale_tax_id',     (select id from accounting.tax where company_id = p_company_id and code = d ->> 'sale_tax'),
      'default_purchase_tax_id', (select id from accounting.tax where company_id = p_company_id and code = d ->> 'purchase_tax'),
      'sale_journal_id', v_inv, 'purchase_journal_id', v_bill, 'misc_journal_id', v_misc, 'exchange_journal_id', v_exch, 'expense_journal_id', v_bill))
  where c.id = p_company_id;

  insert into core.custom_field (entity, key, label, data_type, options, country_id, help)
  select f ->> 'entity', f ->> 'key', f ->> 'label', f ->> 'data_type', f -> 'options', v_country, f ->> 'help'
    from jsonb_array_elements(coalesce(p_pack -> 'custom_fields', '[]')) f
  on conflict (entity, key) do nothing;

  -- one report line per tax-report tag: the grid totals of the country's VAT return
  insert into accounting.report_line (report, code, name, sequence, tax_tags, sign, country_id)
  select 'tax_grids_' || (p_pack ->> 'code'), tag, 'Grid ' || tag, (row_number() over (order by tag))::int * 10, array[tag],
         case when bool_or(usage = 'sale') then -1 else 1 end, v_country
    from (select unnest(t.base_tags_invoice || t.base_tags_refund) as tag, t.usage from accounting.tax t where t.company_id = p_company_id
          union all
          select unnest(ds.tags), t.usage from accounting.tax_distribution ds join accounting.tax t on t.id = ds.tax_id where t.company_id = p_company_id) x
   group by tag
  on conflict (report, code) do nothing;

  -- statutory balance sheet and profit-and-loss layouts (pack key report_lines), stored once per country as reports
  -- balance_sheet_<pack> and profit_loss_<pack>; evaluated by accounting.statement (sql/20_statements_close.sql)
  insert into accounting.report_line (report, code, name, parent_code, sequence, account_code_prefixes, account_types, sign, country_id)
  select (l ->> 'report') || '_' || (p_pack ->> 'code'), l ->> 'code', l ->> 'name', l ->> 'parent_code', coalesce((l ->> 'sequence')::int, 10),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_code_prefixes')), '{}'),
         coalesce(array(select jsonb_array_elements_text(l -> 'account_types')), '{}'),
         coalesce((l ->> 'sign')::smallint, 1), v_country
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
  on conflict (report, code) do nothing;
  insert into core.translation (entity, entity_id, field, lang, value)
  select 'accounting.report_line', rl.id, 'name', tr.key, tr.value
    from jsonb_array_elements(coalesce(p_pack -> 'report_lines', '[]')) l
    join accounting.report_line rl on rl.report = (l ->> 'report') || '_' || (p_pack ->> 'code') and rl.code = l ->> 'code',
         jsonb_each_text(coalesce(l -> 'translations', '{}')) tr
  on conflict do nothing;

  perform core.emit('accounting.pack.loaded', 'core.company', p_company_id, jsonb_build_object('pack', p_pack ->> 'code'), p_company_id);
  return jsonb_build_object('pack', p_pack ->> 'code', 'accounts', v_na, 'taxes', v_nt, 'tax_regimes', v_nf,
                            'journals', jsonb_build_object('sale', v_inv, 'purchase', v_bill, 'bank', v_bnk, 'cash', v_csh, 'misc', v_misc, 'exchange', v_exch));
end $$;
comment on function accounting.load_pack(bigint, jsonb) is '@action Install a localisation pack on a company: chart of accounts, taxes with their report tags, tax regimes with tax and account mappings, standard journals (INV, BILL, BNK, CSH, MISC, EXCH), default accounts and default taxes, the statutory balance sheet and profit-and-loss layouts (reports balance_sheet_<pack> and profit_loss_<pack>, read with accounting.statement) and the year-end result accounts. p_pack is the content of a packs/<country>.json file (gb, be, fr, lu, nl are provided). A company takes one pack. Returns counts and the journal ids.';

insert into core.setting_definition (key, data_type, description) values
 ('bad_debt_provision_account_id', 'accounting.account id', 'Contra-asset account holding the provision for doubtful receivables (accounting.bad_debt_provision).'),
 ('bad_debt_expense_account_id', 'accounting.account id', 'Expense account charged when the provision for doubtful receivables rises.'),
 ('bad_debt_release_account_id', 'accounting.account id', 'Account credited when the provision for doubtful receivables falls (default: the bad debt expense account).'),
 ('bad_debt_loss_account_id', 'accounting.account id', 'Expense account of receivables written off (accounting.bad_debt_write_off; default: the bad debt expense account).'),
 ('payroll_wages_account_id', 'accounting.account id', 'Expense account of gross pay (accounting.payroll_post).'),
 ('payroll_employer_charges_account_id', 'accounting.account id', 'Expense account of the employer''s social contributions (default: the wages account).'),
 ('payroll_social_security_account_id', 'accounting.account id', 'Liability for employee and employer social contributions.'),
 ('payroll_tax_account_id', 'accounting.account id', 'Liability for income tax withheld from pay (default: the social security account).'),
 ('payroll_net_payable_account_id', 'accounting.account id', 'Liability for net pay owed to employees, in total (default: employee_payable_account_id).'),
 ('payroll_deductions_account_id', 'accounting.account id', 'Liability for other deductions from pay (default: the net pay account).'),
 ('bill_approval_threshold', 'numeric', 'Vendor bills from this total (with tax, in company currency) need approval before posting (accounting.journal_entry_approve). Unset: no approval.'),
 ('bill_price_tolerance_percent', 'numeric', 'Three-way match: a bill line may exceed its purchase order price by at most this percent. Unset: prices are not checked.'),
 ('bill_quantity_tolerance_percent', 'numeric', 'Three-way match: a purchase order line may be billed for at most this percent more than was received (or ordered, for products billed on order). Unset: quantities are not checked.')
on conflict do nothing;

-- customers and visitors never see which staff member approved a bill (a column referencing core.app_user, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, 'accounting.journal_entry', 'approved_by', false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'accounting'
 where r.code in ('portal', 'public')
on conflict do nothing;

-- customers and visitors never see which staff member created or changed these rows (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, e.entity, f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'accounting'
  cross join (values ('accounting.bad_debt_rule'), ('accounting.payroll_run'), ('accounting.payroll_line')) e(entity)
  cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;
