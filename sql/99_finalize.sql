-- =====================================================================
-- SORlean · 99_finalize — cross-cutting behaviour applied to every table
-- by convention, so no table has to repeat it:
--   1. updated_at / updated_by maintenance
--   2. audit trail on tables flagged "audited"
--   3. [action-only] column guards
--   4. polymorphic link validation and cleanup
--   5. indexes on foreign keys that cascade or are commonly filtered on
--   6. row-level security from core.role_grant, and grants to erp_api;
--      rows linked by (entity, entity_id) follow the visibility of their target
--   7. definer rights and execute privileges of functions
--   8. custom-field validation, soft delete, full-text search columns
-- Re-run core.apply_conventions() after adding tables in a migration.
-- =====================================================================

create table core.setting_definition (
  key        text primary key,
  level      text not null default 'company' check (level in ('company','global')),
  data_type  text not null,
  description text not null
);
comment on table core.setting_definition is 'Catalogue of the keys understood in core.company.settings (level company) and core.setting (level global), so options are discoverable.';
comment on column core.setting_definition.key is 'Setting code, as used in core.company.settings or core.setting.key.';
comment on column core.setting_definition.level is 'company (a per-company option, in core.company.settings) or global (one value for the installation, in core.setting).';
comment on column core.setting_definition.data_type is 'Type of the value: text, boolean, integer, numeric, or the referenced table for an id (accounting.account id).';
comment on column core.setting_definition.description is 'What the setting does, and its default when unset.';
insert into core.setting_definition (key, data_type, description) values
 ('receivable_account_id', 'accounting.account id', 'Default customer receivable account.'),
 ('payable_account_id', 'accounting.account id', 'Default vendor payable account.'),
 ('income_account_id', 'accounting.account id', 'Default income account for products without category setting.'),
 ('expense_account_id', 'accounting.account id', 'Default expense account for products without category setting.'),
 ('sale_journal_id', 'accounting.journal id', 'Journal for customer invoices.'),
 ('purchase_journal_id', 'accounting.journal id', 'Journal for vendor bills.'),
 ('misc_journal_id', 'accounting.journal id', 'Journal for miscellaneous entries (stock valuation ...).'),
 ('stock_journal_id', 'accounting.journal id', 'Journal for stock valuation entries (default: misc_journal_id); a warehouse''s own stock_journal_id comes first.'),
 ('expense_journal_id', 'accounting.journal id', 'Journal for employee expenses.'),
 ('exchange_journal_id', 'accounting.journal id', 'Journal for exchange-difference and revaluation entries (default: misc_journal_id).'),
 ('exchange_gain_account_id', 'accounting.account id', 'Income account for exchange gains.'),
 ('exchange_loss_account_id', 'accounting.account id', 'Expense account for exchange losses.'),
 ('default_sale_tax_id', 'accounting.tax id', 'Sales tax applied to products that define none.'),
 ('default_purchase_tax_id', 'accounting.tax id', 'Purchase tax applied to products that define none.'),
 ('localisation_pack', 'text', 'Code of the localisation pack loaded for this company (see accounting.load_pack).'),
 ('stock_valuation_account_id', 'accounting.account id', 'Balance-sheet account holding inventory value (perpetual valuation).'),
 ('stock_variation_account_id', 'accounting.account id', 'Counterpart account for inventory value changes (perpetual valuation).'),
 ('stock_input_account_id', 'accounting.account id', 'Goods received not invoiced (perpetual valuation): purchase receipts credit it and vendor bills debit it, at the order price. Unset: receipts are booked against the stock variation account.'),
 ('price_difference_account_id', 'accounting.account id', 'Where a vendor bill''s difference with the order price goes when the goods are no longer in stock (perpetual valuation; default: the stock variation account).'),
 ('deferred_expense_account_id', 'accounting.account id', 'Balance-sheet account for prepaid expenses spread by accounting.deferral_from_line.'),
 ('deferred_revenue_account_id', 'accounting.account id', 'Balance-sheet account for deferred revenue spread by accounting.deferral_from_line.'),
 ('result_account_id', 'accounting.account id', 'Equity account receiving the year''s result at closing (accounting.fiscal_year_close).'),
 ('result_loss_account_id', 'accounting.account id', 'Equity account receiving a loss at closing, where the chart separates losses carried forward.'),
 ('early_payment_discount_loss_account_id', 'accounting.account id', 'Expense account for early-payment discounts granted to customers (default: the invoice''s income accounts).'),
 ('early_payment_discount_gain_account_id', 'accounting.account id', 'Income account for early-payment discounts received from vendors (default: the bill''s expense accounts).'),
 ('tax_cash_basis_journal_id', 'accounting.journal id', 'Journal for cash-basis tax release entries (default: misc_journal_id).'),
 ('oss_enabled', 'boolean', 'EU One-Stop Shop destination VAT is active (set by accounting.oss_enable or the threshold job).'),
 ('oss_opt_in', 'boolean', 'Apply destination VAT on EU distance sales from the first euro, without waiting for the EUR 10,000 threshold.'),
 ('payment_reference_scheme', 'text', 'Structured payment reference put on customer invoices when they are posted: ogm (Belgian +++ddd/dddd/ddddd+++), rf (ISO 11649) or invoice_number. Default: ogm for Belgian companies, rf otherwise.'),
 ('sepa_creditor_id', 'text', 'SEPA creditor identifier used in direct-debit files (accounting.payment_batch_export).'),
 ('peppol_endpoint', 'text', 'The company''s own Peppol endpoint as "scheme:id" (e.g. 0208:0123456789), used in e-invoices.'),
 ('intercompany_bills', 'text', 'Customer invoices from another company of the group become vendor bills in this company (accounting.intercompany_mirror): draft, post, or unset (off).'),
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
 ('bill_quantity_tolerance_percent', 'numeric', 'Three-way match: a purchase order line may be billed for at most this percent more than was received (or ordered, for products billed on order). Unset: quantities are not checked.'),
 ('asset_revaluation_reserve_account_id', 'accounting.account id', 'Equity account credited when an asset is revalued upwards (accounting.asset_revalue).'),
 ('asset_impairment_account_id', 'accounting.account id', 'Expense account of asset impairments (accounting.asset_revalue; default: the asset category''s depreciation expense account).'),
 ('vat_non_deductible_account_id', 'accounting.account id', 'Expense account receiving the input VAT made non-deductible by the pro rata of deduction (accounting.vat_prorata_adjust).'),
 ('provision_liability_account_id', 'accounting.account id', 'Default liability account of provisions (accounting.provision_recognise).'),
 ('provision_expense_account_id', 'accounting.account id', 'Default expense account charged when a provision is recognised or increased.'),
 ('provision_release_account_id', 'accounting.account id', 'Default account credited when a provision is released (default: the provision''s expense account).'),
 ('lease_liability_account_id', 'accounting.account id', 'Default lease liability account (accounting.lease, IFRS 16).'),
 ('lease_interest_account_id', 'accounting.account id', 'Default interest expense account of leases.');
insert into core.setting_definition (key, level, data_type, description) values
 ('trash_retention_days', 'global', 'integer', 'Days a deleted row stays in the trash before core.purge_trash() removes it for good (default 30).'),
 ('activity_retention_days', 'global', 'integer', 'Days business events and audit entries are kept before core.purge_activity() deletes them, at least 365 (a smaller number counts as 365; 0 or unset: kept for ever).');

-- keys the application itself writes into extra
insert into core.custom_field (entity, key, label, data_type, help) values
 ('inventory.movement', 'landed_cost', 'Landed cost', 'number', 'Landed costs allocated to this receipt (inventory.landed_cost_validate).'),
 ('inventory.movement', 'cost_share_percent', 'Cost share (%)', 'number', 'Share of the production cost carried by this by-product.');

-- what feeds full-text search (the first field of each entity is the result label)
insert into core.search_field (entity, field, weight, position) values
 ('core.party', 'name', 'A', 1), ('core.party', 'email', 'B', 2), ('core.party', 'ref', 'B', 3), ('core.party', 'vat', 'B', 4),
 ('core.party', 'additional_emails', 'C', 5), ('core.party', 'phone', 'C', 6), ('core.party', 'additional_phones', 'C', 7), ('core.party', 'city', 'D', 8),
 ('catalog.product', 'name', 'A', 1), ('catalog.product', 'sales_description', 'D', 2), ('catalog.product', 'codes', 'A', 3),
 ('catalog.variant', 'sku', 'A', 1), ('catalog.variant', 'barcode', 'A', 2),
 ('crm.lead', 'name', 'A', 1), ('crm.lead', 'company_name', 'B', 2), ('crm.lead', 'contact_name', 'B', 3), ('crm.lead', 'email', 'B', 4),
 ('sales.sales_order', 'name', 'A', 1), ('sales.sales_order', 'client_ref', 'B', 2),
 ('purchasing.purchase_order', 'name', 'A', 1), ('purchasing.purchase_order', 'supplier_ref', 'B', 2),
 ('accounting.journal_entry', 'name', 'A', 1), ('accounting.journal_entry', 'ref', 'B', 2), ('accounting.journal_entry', 'payment_reference', 'B', 3),
 ('project.project', 'name', 'A', 1), ('project.task', 'name', 'A', 1), ('project.task', 'description', 'D', 2),
 ('hr.employee', 'name', 'A', 1), ('hr.employee', 'job_title', 'B', 2), ('hr.employee', 'work_email', 'B', 3);

create function core.join_words(text[]) returns text language sql immutable parallel safe as
$$ select array_to_string($1, ' ') $$;
comment on function core.join_words(text[]) is 'array_to_string for text arrays, declared immutable so generated search columns can use it.';

create function core.search_expression(p_table regclass) returns text language sql stable as $$
  select string_agg(format('setweight(to_tsvector(''simple'', core.unaccent_immutable(%s)), %L)',
           format('coalesce(%1$s, '''') || '' '' || translate(coalesce(%1$s, ''''), ''@.-_/'', ''     '')',
                  case when a.attndims > 0 or format_type(a.atttypid, null) like '%[]' then format('core.join_words(%I::text[])', a.attname)
                       else format('%I::text', a.attname) end), s.weight), ' || ' order by s.position, s.field)
    from core.search_field s
    join pg_attribute a on a.attrelid = p_table and a.attname = s.field and not a.attisdropped
   where s.entity = (select n.nspname || '.' || c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.oid = p_table)
$$;

create function core.search(p_query text, p_entities text[] default null, p_limit int default 20)
returns table (entity text, id bigint, label text, rank real) language plpgsql stable as $$
declare t record; v_sql text := ''; v_q tsquery := core.search_query(p_query);
begin
  if v_q is null then return; end if;
  for t in select s.entity, (array_agg(s.field order by s.position, s.field))[1] as label_col
             from core.search_field s
            where (p_entities is null or s.entity = any(p_entities))
              and exists (select 1 from pg_attribute a where a.attrelid = to_regclass(s.entity) and a.attname = 'search_vector')
            group by s.entity loop
    v_sql := v_sql || case when v_sql = '' then '' else ' union all ' end
          || format('(select %L::text, x.id, x.%I::text, ts_rank(x.search_vector, $1) from %s x where x.search_vector @@ $1 %s order by 4 desc limit $2)',
                    t.entity, t.label_col, t.entity::regclass,
                    case when exists (select 1 from pg_attribute a where a.attrelid = to_regclass(t.entity) and a.attname = 'deleted_at') then 'and x.deleted_at is null' else '' end);
  end loop;
  if v_sql = '' then return; end if;
  return query execute 'select * from (' || v_sql || ') r order by 4 desc, 1, 2 limit $2' using v_q, least(greatest(coalesce(p_limit, 20), 1), 100);
end $$;
comment on function core.search(text, text[], integer) is '@action Search every searchable entity at once (parties, products, leads, orders, invoices, tasks, employees ...) by name, reference, e-mail or phone, prefix-matching each word. Returns the best matches you may see, with their entity, id and label. p_entities narrows the search, e.g. {core.party,crm.lead}.';

-- flags that are easier to state in one place than in each table comment
do $$
declare t text;
begin
  foreach t in array array['hr.contract','hr.expense','hr.leave','hr.leave_allocation','hr.attendance','hr.applicant','hr.person_skill',
                           'hr.resume_line','hr.lunch_order','hr.lunch_topup','comms.activity','comms.delivery','core.credential','core.saved_filter'] loop
    execute format('comment on table %s is %L', t, obj_description(t::regclass) || case when obj_description(t::regclass) like '% | flags:%' then ', private' else ' | flags: private' end);
  end loop;
  -- event-driven rules are now core.workflow with a single automated step; the table stays for its data
  execute format('comment on table core.automation is %L', replace(obj_description('core.automation'::regclass), '.', '. Superseded: event-driven rules are now core.workflow with a single automated step.'));
end $$;

create function core.my_party_ids() returns bigint[] language plpgsql stable security definer set search_path = core, pg_temp as $$
declare v_company bigint := core.my_party_id(); v_self bigint := (select party_id from core.app_user where id = core.uid());
begin
  return coalesce((select array_agg(p.id) from core.party p
                    where p.id in (v_company, v_self) or p.account_holder_id = v_company), '{}');
end $$;
comment on function core.my_party_ids() is 'The current user''s party, its company and all contacts of that company — the rows a portal user may see.';

create function core.backfilling() returns boolean language sql stable as
$$ select coalesce(current_setting('app.backfill', true), '') = 'on' and core.is_trusted() $$;
comment on function core.backfilling() is 'True while core.custom_field_backfill moves values between storage forms: not a change anyone made, so updated_at and the audit log leave it out. Needs both the setting and an open trust bracket, which callers cannot fake.';

create function core.touch() returns trigger language plpgsql as $$
begin
  if core.backfilling() then return new; end if;
  new.updated_at := now();
  new.updated_by := coalesce(core.uid(), new.updated_by);
  return new;
end $$;

create function core.guard_action_only() returns trigger language plpgsql as $$
declare v_col text := tg_argv[0]; v_new text := to_jsonb(new) ->> v_col;
begin
  if core.in_action() then return new; end if;
  if tg_op = 'INSERT' then
    if v_new is distinct from nullif(tg_argv[1], '') then   -- no default: the column must start empty (NULL)
      perform core.fail('action_only', format('%s.%s.%s cannot be set directly (it starts as %s)', tg_table_schema, tg_table_name, v_col, tg_argv[1]),
                        'Create the row without it, then call the matching action.');
    end if;
  elsif v_new is distinct from (to_jsonb(old) ->> v_col) then
    perform core.fail('action_only', format('%s.%s.%s can only be changed by an action', tg_table_schema, tg_table_name, v_col),
                      'See the column description for the action to call.');
  end if;
  return new;
end $$;

create function core.check_entity() returns trigger language plpgsql as $$
begin
  if new.entity is not null and to_regclass(new.entity) is null then
    perform core.fail('unknown_entity', format('%s is not an entity', new.entity), 'Use schema.table, e.g. sales.sales_order.');
  end if;
  return new;
end $$;

create function core.purge_links() returns trigger language plpgsql security definer set search_path = core, comms, pg_temp as $$
declare v_entity text := tg_table_schema || '.' || tg_table_name;
begin
  perform core.workflow_record_deleted(v_entity, old.id);   -- active workflow runs on the record end (outcome record_deleted)
  delete from comms.message  where entity = v_entity and entity_id = old.id;
  delete from comms.follower where entity = v_entity and entity_id = old.id;
  delete from comms.activity where entity = v_entity and entity_id = old.id;
  delete from comms.rating   where entity = v_entity and entity_id = old.id;
  delete from core.attachment where entity = v_entity and entity_id = old.id;
  delete from core.tagging   where entity = v_entity and entity_id = old.id;
  delete from core.translation where entity = v_entity and entity_id = old.id;
  return null;
end $$;

-- ---------------------------------------------------------------------
-- Column privileges: secrets and core.field_permission, enforced by PostgreSQL
-- ---------------------------------------------------------------------
create function core.sync_field_grants(p_entities text[] default null) returns int language plpgsql as $$
-- erp_api gets every column except secrets and columns some role is restricted on; a user allowed to read or write
-- restricted columns works through a profile role (core.request_role) that adds exactly those columns
declare r record; v_read text; v_write text; v_all text; n int := 0;
begin
  for r in select c.oid, c.relkind, format('%I.%I', ns.nspname, c.relname) as tbl, ns.nspname || '.' || c.relname as entity
             from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
            where c.relkind in ('r', 'v') and ns.nspname in ('core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing')
              and c.relname <> '_base' and coalesce(obj_description(c.oid), '') !~ '\| flags:.*\minternal\M'
              and (p_entities is null or ns.nspname || '.' || c.relname = any(p_entities)) loop
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum),
           string_agg(quote_ident(a.attname), ', ' order by a.attnum) filter (
             where coalesce(col_description(r.oid, a.attnum), '') not like '%never returned by the API%'
               and not exists (select 1 from core.field_permission f where f.entity = r.entity and f.field = a.attname and not f.can_read)),
           string_agg(quote_ident(a.attname), ', ' order by a.attnum) filter (
             where not exists (select 1 from core.field_permission f where f.entity = r.entity and f.field = a.attname and not (f.can_read and f.can_update)))
      into v_all, v_read, v_write
      from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped;
    execute format('revoke select on %s from erp_api', r.tbl);
    if v_read = v_all then execute format('grant select on %s to erp_api', r.tbl);
    elsif v_read is not null then execute format('grant select (%s) on %s to erp_api', v_read, r.tbl); end if;
    if r.relkind = 'r' then
      execute format('revoke insert, update on %s from erp_api', r.tbl);
      if coalesce(obj_description(r.oid), '') ~ '\| flags:.*\mappend-only\M' then v_write := null; end if;   -- written by the database alone
      if v_write = v_all then execute format('grant insert, update on %s to erp_api', r.tbl);
      elsif v_write is not null then execute format('grant insert (%2$s), update (%2$s) on %1$s to erp_api', r.tbl, v_write); end if;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function core.sync_field_grants(text[]) is 'Sets erp_api''s column privileges from the secret columns and core.field_permission. Run by core.apply_conventions() and whenever a field permission changes.';

create function core.field_permission_changed() returns trigger language plpgsql as $$
begin
  perform core.sync_field_grants(array_remove(array[case when tg_op <> 'INSERT' then old.entity end, case when tg_op <> 'DELETE' then new.entity end], null));
  return null;
end $$;
create trigger field_permission_changed after insert or update or delete on core.field_permission
  for each row execute function core.field_permission_changed();

create table core.request_profile (
  name       text primary key,
  created_at timestamptz not null default now()
);
comment on table core.request_profile is 'Internal: profile roles (core.request_role) whose column privileges are in place in this database. | flags: internal';
comment on column core.request_profile.name is 'Name of the profile role (erp_api_ followed by a hash of its column set).';

create function core.request_role(p_fields jsonb default core.field_restrictions()) returns text language plpgsql as $$
-- the database role a request runs as: erp_api, or a profile role that also holds the restricted columns this user may use
declare v_read text[]; v_write text[]; v_name text; c record;
begin
  select array_agg(f.entity || '.' || f.field order by f.entity, f.field) filter (where f.r and not coalesce(p_fields -> f.entity -> 'hidden' ? f.field, false)),
         array_agg(f.entity || '.' || f.field order by f.entity, f.field) filter (where f.w and not coalesce(p_fields -> f.entity -> 'readonly' ? f.field, false))
    into v_read, v_write
    from (select entity, field, bool_or(not can_read) as r, bool_or(not (can_read and can_update)) as w
            from core.field_permission group by entity, field) f
   where to_regclass(f.entity) is not null;
  if v_read is null and v_write is null then return 'erp_api'; end if;
  v_name := 'erp_api_' || left(md5(current_database() || '|' || coalesce(v_read::text, '') || '|' || coalesce(v_write::text, '')), 16);
  if exists (select 1 from core.request_profile where name = v_name) then return v_name; end if;
  -- requests preparing profiles at the same time would grant columns of the same tables at once ("tuple concurrently
  -- updated"): one prepares its role while the others wait, then find theirs ready or prepare it in turn (rare: once per
  -- profile, after a change of field permissions)
  perform pg_advisory_xact_lock(hashtext('sorlean.request_role'));
  if exists (select 1 from core.request_profile where name = v_name) then return v_name; end if;
  if not exists (select 1 from pg_roles where rolname = v_name) then
    begin
      execute format('create role %I nologin in role erp_api', v_name);
    exception when duplicate_object then null;   -- created by a concurrent request
    end;
  end if;
  if exists (select 1 from pg_roles where rolname = 'erp_gateway') and not pg_has_role('erp_gateway', v_name, 'member') then
    execute format('grant %I to erp_gateway', v_name);
  end if;
  for c in select split_part(x, '.', 1) || '.' || split_part(x, '.', 2) as tbl, split_part(x, '.', 3) as col, 'SELECT' as priv from unnest(v_read) x
           union all
           select split_part(x, '.', 1) || '.' || split_part(x, '.', 2), split_part(x, '.', 3), p from unnest(v_write) x, unnest(array['INSERT', 'UPDATE']) p loop
    if c.priv <> 'SELECT' and ((select relkind from pg_class where oid = c.tbl::regclass) <> 'r'
                               or coalesce(obj_description(c.tbl::regclass), '') ~ '\| flags:.*\mappend-only\M') then continue; end if;
    execute format('grant %s (%I) on %s to %I', c.priv, c.col, c.tbl::regclass, v_name);
  end loop;
  insert into core.request_profile (name) values (v_name) on conflict do nothing;
  return v_name;
end $$;
comment on function core.request_role(jsonb) is 'Gateway use (through core.begin_request): the database role to SET for this user. Profile roles are created on first use, so the schema owner needs CREATEROLE when field permissions are in use.';

-- what begin_request derives from a user's roles, cached until any role, grant or field permission changes
create table core.access_version (
  one boolean primary key default true check (one),
  n   bigint not null default 0
);
insert into core.access_version default values;
comment on table core.access_version is 'Internal: bumped (in the same transaction) by every change to roles, role grants, user roles, field permissions or user kinds, so cached access never outlives the permissions it was computed from. | flags: internal';
comment on column core.access_version.one is 'Always true: keeps the table to its single row.';
comment on column core.access_version.n is 'Counter bumped by every change to roles, role grants, user roles, field permissions or user kinds.';

create table core.access_cache (
  user_id bigint primary key,
  version bigint not null,
  fields  jsonb not null,
  db_role text not null
);
comment on table core.access_cache is 'Internal: per user, the field restrictions and database role computed by core.user_access for an access_version. | flags: internal';
comment on column core.access_cache.user_id is 'User the entry is for.';
comment on column core.access_cache.version is 'core.access_version.n the entry was computed at; when the current version differs the entry is recomputed.';
comment on column core.access_cache.fields is 'The user''s field restrictions as core.field_restrictions returns them: per entity, the hidden columns and the read-only columns.';
comment on column core.access_cache.db_role is 'Database role the user''s requests run as: erp_api, or a profile role adding the restricted columns they may use.';

create function core.access_changed() returns trigger language plpgsql as $$
begin
  update core.access_version set n = n + 1;
  return null;
end $$;
create trigger access_changed after insert or update or delete or truncate on core.user_role for each statement execute function core.access_changed();
create trigger access_changed after insert or update or delete or truncate on core.role_grant for each statement execute function core.access_changed();
create trigger access_changed after insert or update or delete or truncate on core.field_permission for each statement execute function core.access_changed();
create trigger access_changed after update of kind or delete on core.app_user for each statement execute function core.access_changed();

create function core.user_access() returns jsonb language plpgsql as $$
-- {fields, db_role} for the current user, from the cache when it is current
declare v_version bigint := (select n from core.access_version); c core.access_cache;
begin
  select * into c from core.access_cache where user_id = core.uid() and version = v_version;
  if not found then
    c := row(core.uid(), v_version, core.field_restrictions(), null);
    c.db_role := core.request_role(c.fields);
    insert into core.access_cache values (c.*)
    on conflict (user_id) do update set version = excluded.version, fields = excluded.fields, db_role = excluded.db_role;
  end if;
  return jsonb_build_object('fields', c.fields, 'db_role', c.db_role);
end $$;
comment on function core.user_access() is 'Gateway use (through core.begin_request): the current user''s field restrictions and database role, cached per access version.';

create function core.public_entities() returns text[] language sql stable security definer set search_path = core, pg_temp as
$$ select coalesce(array_agg(entity order by entity), '{}') from core.rls_rule where read_expr = '(select core.uid()) is not null' or entity = 'core.app_user' $$;
comment on function core.public_entities() is 'Tables every signed-in user may read whatever their roles (reference data, and their own user row). Lists elsewhere need a read grant on the domain.';

create function core.apply_conventions() returns text language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  -- core tables only administrators may write (configuration and security)
  c_admin_write constant text[] := array['core.rls_rule','core.app_user','core.user_company','core.role','core.role_grant','core.user_role','core.company','core.setting',
        'core.setting_definition','core.sequence','core.job','core.webhook','core.automation','core.hook','core.custom_field','core.currency','core.country',
        'core.region','core.language','core.certificate','core.device','core.audit_log','core.event','core.report_template',
        'core.llm_price','core.llm_call','core.workflow_run','core.workflow_step_run','core.attachment_slot','core.webhook_delivery',
        'core.notification_rule','core.field_permission'];
  -- tables every company shares (security, global configuration, reference data): platform administrators only
  c_platform_write constant text[] := array['core.rls_rule','core.role','core.role_grant','core.setting','core.setting_definition','core.job',
        'core.automation','core.hook','core.custom_field','core.currency','core.country','core.region','core.language','core.llm_price',
        'core.attachment_slot','core.notification_rule','core.field_permission','core.lookup','core.stage','core.unit','core.search_field',
        'core.bank','comms.blocklist','comms.activity_type','comms.alias','comms.chatbot_step'];
  -- tables whose rows belong to a company or, without one, are shared: the shared rows are the platform administrators'
  c_shared_rows constant text[] := array['core.tag','core.currency_rate','core.work_calendar','core.time_off','core.resource',
        'catalog.product','catalog.price_list','catalog.supplier_price','catalog.combo','core.party','core.attachment',
        'accounting.payment_term','accounting.analytic_account','accounting.analytic_rule','comms.template','comms.channel','comms.mail_server',
        'comms.activity','comms.calendar_event','comms.message','crm.team','hr.department','hr.job','hr.leave_type','hr.lunch_supplier',
        'hr.applicant','hr.vehicle','inventory.carrier','inventory.location','inventory.supply_route','inventory.lot','inventory.package',
        'marketing.mailing_list','marketing.campaign','mfg.equipment','mfg.maintenance_request','project.task','sales.loyalty_program',
        'sales.quote_template','web.page','web.visitor','catalog.category','catalog.attribute'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot',
        'core.notification_rule'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text; v_company_write text; v_chain record; v_from text; v_root text; v_i int;
begin
  -- visibility of attached rows: for the main business tables (audited or searchable) a set-based test that the
  -- planner turns into one hashed or indexed lookup per query; any other target goes through core.can_see per row
  select 'case entity ' || coalesce(string_agg(format('when %L then entity_id in (select id from %I.%I)', n.nspname || '.' || c.relname, n.nspname, c.relname), ' '
                                               order by n.nspname, c.relname) || ' ', '') || 'else core.can_see(entity, entity_id) end'
    into v_visible
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind = 'r' and n.nspname = any(c_schemas)
     and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped)
     and not exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'entity_id' and not a.attisdropped)
     -- the workflow tables are left to core.can_see: a run's own policy uses this expression, and a static branch
     -- back to the run's children would make the policies recursive
     and n.nspname || '.' || c.relname not like 'core.workflow%'
     and (obj_description(c.oid) ~ '\| flags:.*\maudited\M' or exists (select 1 from core.search_field s where s.entity = n.nspname || '.' || c.relname));
  for r in select c.oid, n.nspname, c.relname, obj_description(c.oid) as descr
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> '_base' order by 1 loop
    v_tbl := format('%I.%I', r.nspname, r.relname);
    if r.descr is null then v_missing := concat_ws(', ', v_missing, v_tbl); continue; end if;
    select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
    v_flags := coalesce(substring(r.descr from '\| flags: (.*)$'), '');
    v_dom := r.nspname;
    -- internal tables are touched only by definer functions: no API access at all
    if v_flags ~ '\minternal\M' then
      v_internal := array_append(v_internal, v_tbl);
      continue;
    end if;

    -- 1. touch
    if 'updated_at' = any(v_cols) then
      execute format('drop trigger if exists zz_touch on %s; create trigger zz_touch before update on %s for each row execute function core.touch()', v_tbl, v_tbl);
    end if;
    -- 2. audit (secret and [no-audit] columns are passed as arguments so they are never logged)
    if v_flags ~ '\maudited\M' then
      select coalesce(string_agg(quote_literal(a.attname), ', '), '') into v_skip from pg_attribute a
       where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
         and (col_description(r.oid, a.attnum) like '%never returned by the API%' or col_description(r.oid, a.attnum) like '%[no-audit]%');
      execute format('drop trigger if exists zz_audit on %s; create trigger zz_audit after insert or update or delete on %s for each row execute function core.audit(%s)', v_tbl, v_tbl, v_skip);
    end if;
    -- 8. custom fields, soft delete, search
    if 'extra' = any(v_cols) then
      execute format('drop trigger if exists aa_check_extra on %s; create trigger aa_check_extra before insert or update of extra on %s for each row execute function core.check_extra()', v_tbl, v_tbl);
      if exists (select 1 from core.custom_field where entity = r.nspname || '.' || r.relname)
         and not exists (select 1 from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0] where i.indrelid = r.oid and a.attname = 'extra') then
        execute format('create index %I on %s using gin (extra jsonb_path_ops)', 'gin_' || r.nspname || '_' || r.relname || '_extra', v_tbl);
      end if;
    end if;
    if 'deleted_at' = any(v_cols) then
      execute format('drop trigger if exists aa_soft_delete on %s; create trigger aa_soft_delete before delete on %s for each row execute function core.soft_delete()', v_tbl, v_tbl);
      execute format('create index if not exists %I on %s (id) where deleted_at is null', 'live_' || r.nspname || '_' || r.relname, v_tbl);
      -- a row in the trash does not hold on to its unique values (barcode, code ...)
      for col in select i.indexrelid::regclass as idx, pg_get_indexdef(i.indexrelid) as def, pg_get_expr(i.indpred, i.indrelid) as pred
                   from pg_index i where i.indrelid = r.oid and i.indisunique and not i.indisprimary
                    and not exists (select 1 from pg_constraint k where k.conindid = i.indexrelid)
                    and coalesce(pg_get_expr(i.indpred, i.indrelid), '') !~ 'deleted_at' loop
        execute format('drop index %s', col.idx);
        execute case when col.pred is null then col.def || ' WHERE deleted_at IS NULL'
                     else replace(col.def, ' WHERE ' || col.pred, ' WHERE ((' || col.pred || ') AND deleted_at IS NULL)') end;
      end loop;
      if exists (select 1 from pg_constraint k where k.conrelid = r.oid and k.contype = 'u') then
        raise exception '% has a trash (deleted_at) and a UNIQUE constraint; use a unique index instead so trashed rows are left out', v_tbl;
      end if;
    end if;
    -- e-mail addresses are checked where they are stored (constraint <column>_format)
    for col in select a.attname, a.attndims > 0 or format_type(a.atttypid, null) like '%[]' as is_array from pg_attribute a
                where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.attname ~ 'email'
                  and (a.atttypid = 'citext'::regtype or format_type(a.atttypid, null) = 'citext[]')
                  and not exists (select 1 from pg_constraint k where k.conrelid = r.oid and k.conname = a.attname || '_format') loop
      execute format('alter table %s add constraint %I check (%s)', v_tbl, col.attname || '_format',
                     case when col.is_array then format('core.are_emails(%I::text[])', col.attname)
                          else format('core.is_email(%I::text)', col.attname) end);
    end loop;
    v_search := core.search_expression(r.oid::regclass);
    if v_search is distinct from (select col_description(r.oid, a.attnum) from pg_attribute a where a.attrelid = r.oid and a.attname = 'search_vector' and not a.attisdropped) then
      execute format('alter table %s drop column if exists search_vector', v_tbl);
      if v_search is not null then
        execute format('alter table %s add column search_vector tsvector generated always as (%s) stored', v_tbl, v_search);
        execute format('comment on column %s.search_vector is %L', v_tbl, v_search);
        execute format('create index %I on %s using gin (search_vector)', 'fts_' || r.nspname || '_' || r.relname, v_tbl);
      end if;
      select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
    end if;
    -- 3. action-only columns
    for col in select a.attname, pg_get_expr(d.adbin, d.adrelid) as def
                 from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and col_description(r.oid, a.attnum) like '%[action-only]%' loop
      v_default := regexp_replace(coalesce(col.def, ''), '^''(.*)''::[a-z ]+$', '\1');
      execute format('drop trigger if exists %I on %s; create trigger %I before insert or update of %I on %s for each row execute function core.guard_action_only(%L, %L)',
                     'aa_guard_' || col.attname, v_tbl, 'aa_guard_' || col.attname, col.attname, v_tbl, col.attname, v_default);
    end loop;
    -- 4. polymorphic links
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      execute format('drop trigger if exists aa_check_entity on %s; create trigger aa_check_entity before insert or update of entity on %s for each row execute function core.check_entity()', v_tbl, v_tbl);
    end if;
    if 'id' = any(v_cols) and 'extra' = any(v_cols) and v_tbl not in ('comms.message','comms.activity','comms.rating','core.attachment') then
      execute format('drop trigger if exists zz_purge_links on %s; create trigger zz_purge_links after delete on %s for each row execute function core.purge_links()', v_tbl, v_tbl);
    end if;

    -- 6. row-level security ------------------------------------------------
    execute format('alter table %s enable row level security', v_tbl);
    execute format('drop policy if exists p_select on %s; drop policy if exists p_insert on %s; drop policy if exists p_update on %s; drop policy if exists p_delete on %s', v_tbl, v_tbl, v_tbl, v_tbl);
    v_lr := case when v_tbl = any(c_admin_read) then 'admin' else 'read' end;
    v_lw := case when v_tbl = any(c_admin_write) or v_tbl = any(c_admin_read) then 'admin' else 'write' end;
    -- "private" tables are read with the same scope as they are written (e.g. employees: own rows only)
    if v_flags ~ '\mprivate\M' then v_lr := 'write'; end if;

    v_company := case when 'company_id' = any(v_cols) and v_tbl <> 'core.user_company'
                      then '(company_id is null or company_id = any((select core.company_ids())::bigint[]))' else 'true' end;
    -- administrators' tables: a row shared by every company (no company) is the platform administrators' to change
    v_company_write := case when 'company_id' = any(v_cols) and (v_tbl = any(c_admin_write) or v_tbl = any(c_shared_rows)) and v_tbl <> 'core.user_company'
                            then '(company_id = any((select core.company_ids())::bigint[]) or (company_id is null and (select core.is_platform_admin())))'
                            else v_company end;
    -- a child table (NOT NULL, ON DELETE CASCADE foreign key to a parent) is visible when its parent is
    select format('%I.%I', pn.nspname, pc.relname) as parent, a.attname as col into v_parent
      from pg_constraint k join pg_class pc on pc.oid = k.confrelid join pg_namespace pn on pn.oid = pc.relnamespace
      join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
     where k.conrelid = r.oid and k.contype = 'f' and k.confdeltype = 'c' and a.attnotnull and array_length(k.conkey, 1) = 1
       and k.confrelid <> r.oid and pn.nspname = any(c_schemas)
       and not ('owner_id' = any(v_cols)) and not (v_flags ~ '\mprivate\M')
       and not ('company_id' = any(v_cols) and 'party_id' = any(v_cols))
     order by (pn.nspname = r.nspname) desc, k.conkey[1] limit 1;

    v_own := case when 'owner_id' = any(v_cols) then '(owner_id = (select core.uid()) or owner_id is null)'
                  when v_tbl = 'hr.employee' then '(user_id = (select core.uid()))'
                  when 'employee_id' = any(v_cols) and r.nspname in ('hr','project','accounting') then '(employee_id = (select hr.my_employee_id()))'
                  when 'user_id' = any(v_cols) then '(user_id = (select core.uid()))'
                  else 'true' end;
    v_party := case when v_tbl = 'core.party' then '(id = any((select core.my_party_ids())::bigint[]))'
                      when v_tbl = 'comms.message' then '(kind <> ''note'' and exists (select 1 from comms.follower f where f.entity = message.entity and f.entity_id = message.entity_id and f.party_id = any((select core.my_party_ids())::bigint[])))'
                      when 'party_id' = any(v_cols) then '(party_id = any((select core.my_party_ids())::bigint[]))'
                      when (r.nspname in ('catalog','web') and v_tbl <> 'catalog.supplier_price') or v_tbl = any(c_public_read) then 'true'
                      else 'false' end;
    if v_parent.parent is not null then
      v_read  := format('(select core.perm_scope(%L, %L)) is not null and exists (select 1 from %s p where p.id = %I)', v_dom, v_lr, v_parent.parent, v_parent.col);
      v_write := format('(select core.perm_scope(%L, %L)) is not null and exists (select 1 from %s p where p.id = %I)', v_dom, v_lw, v_parent.parent, v_parent.col);
    else
      v_read  := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company, v_dom, v_lr, v_own, v_party);
      v_write := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company_write, v_dom, v_lw, v_own, v_party);
    end if;
    if v_tbl = any(c_platform_write) then v_write := format('(%s) and (select core.is_platform_admin())', v_write); end if;
    -- a child row (a company's exchange rate under its currency) still keeps to the companies of its company_id
    if v_tbl = any(c_shared_rows) and v_parent.parent is not null then v_write := format('(%s) and %s', v_write, v_company_write); end if;
    -- per-user rows: one's own; saved filters shared by everyone (no user) are read by all and kept by platform administrators
    if v_tbl = 'core.idempotency_key' then
      v_read := '(user_id = (select core.uid()))'; v_write := v_read;
    elsif v_tbl = 'core.saved_filter' then
      v_read  := '(select core.perm_scope(''core'', ''read'')) is not null and (user_id = (select core.uid()) or user_id is null)';
      v_write := '(select core.perm_scope(''core'', ''write'')) is not null and (user_id = (select core.uid()) or (user_id is null and (select core.is_platform_admin())))';
    -- message deliveries are read and written through their message
    elsif v_tbl = 'comms.delivery' then
      v_read  := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_read);
      v_write := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_write);
    end if;
    -- a company's own row, and links of users to companies, are written within one's own companies only
    if v_tbl = 'core.company' then v_write := format('(%s) and (id = any((select core.company_ids())::bigint[]) or (select core.is_platform_admin()))', v_write); end if;
    if v_tbl = 'core.user_company' then v_write := format('(%s) and company_id = any((select core.company_ids())::bigint[])', v_write); end if;
    -- sign-in factors and API keys: one's own, and an administrator's for the people of their companies
    if v_tbl = 'core.credential' then
      v_read  := '((select core.perm_scope(''core'', ''read'')) is not null and user_id = (select core.uid()))'
                 || ' or ((select core.perm_scope(''core'', ''admin'')) is not null and core.user_manageable(user_id))';
      v_write := format('(%s) and core.user_manageable(user_id)', v_write);
    end if;
    -- a company's own card (shared, so the group sees who it trades with) is kept by that company's people
    if v_tbl = 'core.party' then
      v_write := format('(%s) or ((select core.perm_scope(''core'', ''write'')) = ''all'' and company_id is null and id in (select c.party_id from core.company c where c.id = any((select core.company_ids())::bigint[])))', v_write);
      -- and a person sees their own card in every company they work in
      v_read  := format('(%s) or id = (select u.party_id from core.app_user u where u.id = (select core.uid()))', v_read);
    end if;
    -- a party's bank accounts are seen and kept by those who see the party
    if v_tbl = 'core.party_bank_account' then
      v_read  := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_read);
      v_write := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_write);
    end if;
    if v_tbl = any(c_public_read) then v_read := '(select core.uid()) is not null'; end if;
    if v_tbl = 'core.tag' then v_read := '(select core.uid()) is not null and (company_id is null or company_id = any((select core.company_ids())::bigint[]))'; end if;
    -- one's own companies only: a signed-in user of one tenant never lists the others, nor their people
    if v_tbl = 'core.company' then v_read := '(select core.uid()) is not null and id = any((select core.company_ids())::bigint[])'; end if;
    if v_tbl = 'core.app_user' then v_read := '((select core.perm_scope(''core'', ''read'')) = ''all'' and (company_id is null or company_id = any((select core.company_ids())::bigint[]))) or id = (select core.uid())'; end if;
    -- language-model usage: everyone reads their own calls, administrators all calls of their companies
    if v_tbl = 'core.llm_call' then v_read := format('user_id = (select core.uid()) or ((select core.perm_scope(''core'', ''admin'')) is not null and %s)', v_company); end if;
    -- a row attached to another row (message, attachment, tag, activity, audit entry, event ...) is only visible through it
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      v_read  := format('(%s) and %s', v_read, case when v_tbl in ('core.audit_log', 'core.event')
                                                     then '((select core.perm_scope(''core'', ''admin'')) is not null or ' || v_visible || ')'
                                                     else v_visible end)
                 || case when v_tbl = 'core.audit_log' then ' and core.audit_readable(entity, changes)' else '' end;   -- history shows no field hidden from the reader
      -- a translation is changed by whoever may change the row it translates (a shared row: a platform administrator)
      v_write := format('(%s) and %s', v_write, case when v_tbl = 'core.translation' then 'core.can_change(entity, entity_id)' else 'core.can_see(entity, entity_id)' end);
    end if;
    -- workflows: definitions are read by whoever may read the entity's domain and written by its designers (admin level
    -- in that domain); a run is seen through its record or by the people involved in it (initiator, task holders);
    -- a task (activity) is always seen by its owner, even when the record is hidden from them
    if v_tbl = 'core.workflow' then
      v_read  := format('%s and (select core.perm_scope(split_part(entity, ''.'', 1), ''read'')) is not null', v_company);
      v_write := format('%s and core.workflow_designer(entity)', v_company);
    elsif v_tbl = 'core.workflow_step' then
      v_write := 'core.workflow_designer_of(workflow_id)';
    elsif v_tbl = 'core.workflow_run' then
      v_read  := format('%s and (%s or core.workflow_involved(id))', v_company, v_visible);
    elsif v_tbl = 'comms.activity' then
      v_read  := format('(%s) or owner_id = (select core.uid())', v_read);
    end if;
    -- insights (the company's own people and agents: a portal reader's party scope is not enough): questions and boards
    -- are their owner's until shared with the company, then kept by curators too; cards and
    -- filters are changed by whoever may change their board; definitions are written by curators; subscriptions and
    -- alerts belong to who set them up and who receives them; shares to who made them; deliveries are read by their recipient
    if v_tbl in ('core.insight_question', 'core.insight_board') then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or is_shared)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or (is_shared and (select core.insight_is_curator())))', v_company);
    elsif v_tbl in ('core.insight_board_card', 'core.insight_board_filter') then
      v_write := format('(select core.perm_scope(''core'', ''write'')) is not null and core.can_change(''core.insight_board'', board_id)');
    elsif v_tbl = 'core.insight_definition' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'')', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (select core.insight_is_curator())', v_company);
    elsif v_tbl in ('core.insight_subscription', 'core.insight_alert') then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
    elsif v_tbl = 'core.insight_chat_destination' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'')', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''admin'')) is not null', v_company);
    elsif v_tbl = 'core.insight_share' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
    elsif v_tbl = 'core.insight_delivery' then
      v_read  := format('%s and (recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
    end if;
    insert into core.rls_rule (entity, domain, read_level, write_level, read_expr, write_expr, parent, parent_col)
    values (r.nspname || '.' || r.relname, v_dom, v_lr, v_lw, v_read, v_write, replace(v_parent.parent, '"', ''), v_parent.col)
    on conflict (entity) do update set domain = excluded.domain, read_level = excluded.read_level, write_level = excluded.write_level,
           read_expr = excluded.read_expr, write_expr = excluded.write_expr, parent = excluded.parent, parent_col = excluded.parent_col;
    execute format('create policy p_select on %s for select to erp_api using (%s)', v_tbl, v_read);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_tbl, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_tbl, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_tbl, v_write);

    -- grants: everything except secret columns (comment says "never returned by the API")
    select string_agg(quote_ident(a.attname), ', ') into v_sel from pg_attribute a
     where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and coalesce(col_description(r.oid, a.attnum), '') not like '%never returned by the API%';
    execute format('revoke all on %s from erp_api', v_tbl);
    -- append-only tables are written by the database alone (triggers and definer functions)
    if v_flags !~ '\mappend-only\M' then execute format('grant insert, update, delete on %s to erp_api', v_tbl); end if;
    v_n := v_n + 1;
  end loop;
  if v_missing is not null then raise exception 'tables without a comment: %', v_missing; end if;
  -- a child of a shared row (a shared product's variants, a shared calendar's slots), at any depth, is the platform
  -- administrators' too: its write rule follows its parents up to the table whose rows carry the company
  for v_chain in select entity, parent, parent_col from core.rls_rule where parent is not null order by entity loop
    v_from := format('%s a0', v_chain.parent::regclass); v_root := v_chain.parent; v_i := 0;
    while not v_root = any(c_shared_rows) loop
      select parent, parent_col into r from core.rls_rule where entity = v_root;
      exit when r.parent is null;
      v_i := v_i + 1;
      v_from := v_from || format(' join %s a%s on a%s.id = a%s.%I', r.parent::regclass, v_i, v_i, v_i - 1, r.parent_col);
      v_root := r.parent;
    end loop;
    continue when not v_root = any(c_shared_rows);
    v_write := format('(%s) and exists (select 1 from %s where a0.id = %I and (a%s.company_id is not null or (select core.is_platform_admin())))',
                      (select write_expr from core.rls_rule where entity = v_chain.entity), v_from, v_chain.parent_col, v_i);
    update core.rls_rule set write_expr = v_write where entity = v_chain.entity;
    execute format('drop policy p_insert on %1$s; drop policy p_update on %1$s; drop policy p_delete on %1$s', v_chain.entity::regclass);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_chain.entity::regclass, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_chain.entity::regclass, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_chain.entity::regclass, v_write);
  end loop;

  -- 5. foreign-key indexes (skipping columns that already lead an index)
  for r in select format('%I.%I', n.nspname, c.relname) as tbl, a.attname
             from pg_constraint k join pg_class c on c.oid = k.conrelid join pg_namespace n on n.oid = c.relnamespace
             join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            where k.contype = 'f' and n.nspname = any(c_schemas) and array_length(k.conkey, 1) = 1
              -- needed for fast cascades, plus the columns lists are commonly filtered on
              and (k.confdeltype in ('c', 'n') or a.attname in ('company_id','party_id','variant_id','product_id','employee_id','owner_id','project_id','task_id','account_id','journal_id','location_id','lot_id','stage_id'))
              and not exists (select 1 from pg_index i where i.indrelid = k.conrelid and i.indkey[0] = k.conkey[1])
            group by 1, 2 loop
    execute format('create index if not exists %I on %s (%I)', 'fk_' || replace(replace(r.tbl, '.', '_'), '"', '') || '_' || r.attname, r.tbl, r.attname);
    v_idx := v_idx + 1;
  end loop;

  execute format('grant usage on schema %s to erp_api', array_to_string(c_schemas, ', '));
  for r in select unnest(c_schemas) as s loop
    execute format('grant usage on all sequences in schema %I to erp_api; grant select on all tables in schema %I to erp_api', r.s, r.s);
  end loop;
  for r in select unnest(v_internal) as t loop
    execute format('revoke all on %s from erp_api', r.t);
  end loop;
  -- core.can_see with one static branch per table: plpgsql caches each branch's plan, so the check costs an index
  -- probe per row instead of planning a dynamic query per row
  select string_agg(format('    when %L then return exists (select 1 from %I.%I where id = p_id);', n.nspname || '.' || c.relname, n.nspname, c.relname),
                    E'\n' order by n.nspname, c.relname) into v_sel
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> '_base'
     and format('%I.%I', n.nspname, c.relname) <> all (v_internal)
     and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped);
  execute format($f$create or replace function core.can_see(p_entity text, p_id bigint) returns boolean language plpgsql stable as $b$
begin
  if p_entity is null or p_id is null then return true; end if;
  -- runs as the caller: the target table's own row-level security decides
  case p_entity
%s
    else return false;
  end case;
end $b$ $f$, v_sel);
  -- column privileges (secrets, field permissions) on top of the blanket grants above
  perform core.sync_field_grants();
  -- 7. functions. Anything that changes data runs with definer rights (so one action can touch several
  --    domains) and a pinned search_path; only functions documented as '@action' stay callable by erp_api,
  --    and each of those checks the caller's rights itself. Read-only (STABLE) functions run as the caller,
  --    so RLS applies to what they return.
  for r in select p.oid::regprocedure as sig, p.provolatile, p.prosecdef, coalesce(obj_description(p.oid), '') as descr
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = any(c_schemas) and p.prokind = 'f'
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    if r.provolatile = 'v' then
      execute format('alter function %s security definer set search_path = pg_catalog, public, pg_temp', r.sig);
      if r.descr not like '@action%' then
        execute format('revoke execute on function %s from public', r.sig);
      end if;
    end if;
  end loop;
  grant execute on function core.fail(text, text, text, text) to erp_api;
  grant execute on function core.hard_delete_mode(boolean) to erp_api;   -- DELETE ?permanent=true (the deletes stay policy-checked)
  grant execute on function core.authenticate(text), core.begin_request(text, bigint[]),
                              core.idempotency_claim(text, text, text), core.idempotency_put(text, jsonb),
                              core.llm_log(text, text, text, int, int, int, text, text) to erp_api;
  return format('%s tables secured, %s foreign-key indexes created', v_n, v_idx);
end $$;
comment on function core.apply_conventions() is 'Applies the cross-cutting conventions (touch, audit, action-only guards, link cleanup, FK indexes, RLS policies, grants) to every table. Idempotent; run after each migration.';

select core.apply_conventions();

-- The request's identity lives in settings (app.user_id, app.company_ids, read by every policy). Only the schema
-- owner's code may change them: every function that calls set_config runs as definer, so the API role never needs
-- it, and a SELECT run on a caller's behalf (the assistant's read-only sandbox, a report) cannot switch identity.
revoke execute on function pg_catalog.set_config(text, text, boolean) from public;
-- the demo library (seeding, purging visitor companies) is the owner's: the wizard and the jobs run it on the owner connection
revoke execute on all functions in schema demo from public;
grant execute on function pg_catalog.set_config(text, text, boolean) to current_user;

-- ---------------------------------------------------------------------
-- Reference data every installation needs
-- ---------------------------------------------------------------------
insert into core.role (code, name, description) values
 ('admin',            'Administrator',       'Everything, including configuration and security.'),
 ('employee',         'Employee',            'Baseline for staff: contacts, messaging, own HR records, own tasks.'),
 ('sales_user',       'Salesperson',         'Own leads, quotations and orders.'),
 ('sales_manager',    'Sales manager',       'All leads and orders, price lists, teams; designs sales and CRM workflows.'),
 ('accountant',       'Accountant',          'Full accounting.'),
 ('billing',          'Billing clerk',       'Invoices and payments.'),
 ('inventory_user',   'Warehouse operator',  'Transfers, counts, lots.'),
 ('purchase_user',    'Buyer',               'RFQs and purchase orders.'),
 ('mfg_user',         'Manufacturing user',  'Production orders, work orders, maintenance.'),
 ('hr_officer',       'HR officer',          'Employees, contracts, time off, expenses, recruitment.'),
 ('project_user',     'Project user',        'Projects, tasks, timesheets.'),
 ('pos_user',         'Cashier',             'Point of sale.'),
 ('marketing_user',   'Marketer',            'Campaigns, mailings, events, website content.'),
 ('portal',           'Portal customer',     'External user limited to documents of their own company.'),
 ('public',           'Public visitor',      'Anonymous website visitor.'),
 ('agent_readonly',   'Read-only agent',     'AI agent that may read everything and change nothing.');

insert into core.role_grant (role_id, domain, level, scope)
select r.id, g.domain, g.level, g.scope from core.role r join (values
 ('admin','*','admin','all'),
 ('agent_readonly','*','read','all'),
 ('employee','core','write','all'), ('employee','comms','write','all'), ('employee','catalog','read','all'),
 ('employee','hr','read','all'), ('employee','hr','write','own'), ('employee','project','read','all'), ('employee','project','write','own'),
 ('employee','web','read','all'),
 ('sales_user','crm','write','own'), ('sales_user','sales','write','own'), ('sales_user','inventory','read','all'), ('sales_user','accounting','read','own'),
 ('sales_user','marketing','read','all'),
 ('sales_manager','crm','admin','all'), ('sales_manager','sales','admin','all'), ('sales_manager','catalog','write','all'), ('sales_manager','inventory','read','all'),   -- admin: designs crm/sales workflows
 ('sales_manager','accounting','read','all'), ('sales_manager','marketing','read','all'),
 ('accountant','accounting','admin','all'), ('accountant','sales','read','all'), ('accountant','purchasing','read','all'), ('accountant','inventory','read','all'),
 ('accountant','hr','read','all'), ('accountant','pos','read','all'),
 ('billing','accounting','write','all'), ('billing','sales','read','all'), ('billing','purchasing','read','all'),
 ('inventory_user','inventory','write','all'), ('inventory_user','catalog','read','all'), ('inventory_user','sales','read','all'), ('inventory_user','purchasing','read','all'), ('inventory_user','mfg','read','all'),
 ('purchase_user','purchasing','write','all'), ('purchase_user','inventory','read','all'), ('purchase_user','catalog','write','all'), ('purchase_user','accounting','read','all'),
 ('mfg_user','mfg','write','all'), ('mfg_user','inventory','write','all'), ('mfg_user','catalog','read','all'),
 ('hr_officer','hr','admin','all'),
 ('project_user','project','write','all'), ('project_user','sales','read','all'), ('project_user','accounting','read','own'),
 ('pos_user','pos','write','all'), ('pos_user','catalog','read','all'), ('pos_user','inventory','read','all'), ('pos_user','sales','read','all'),
 ('marketing_user','marketing','write','all'), ('marketing_user','web','write','all'), ('marketing_user','crm','read','all'),
 ('portal','core','read','party'), ('portal','sales','read','party'), ('portal','accounting','read','party'), ('portal','project','read','party'),
 ('portal','inventory','read','party'), ('portal','purchasing','read','party'), ('portal','comms','write','party'),
 ('portal','catalog','read','party'), ('portal','web','read','party'), ('portal','marketing','read','party'),
 ('public','catalog','read','party'), ('public','web','read','party')
) as g(role, domain, level, scope) on g.role = r.code;

-- what pops up for whom out of the box (Users > Notifications changes it): each role hears about the events of its own work
insert into core.notification_rule (role_id, topic_pattern)
select r.id, n.pattern from core.role r join (values
 ('admin','sales.sales_order.confirmed'), ('admin','purchasing.purchase_order.confirmed'), ('admin','accounting.payment.posted'),
 ('admin','crm.lead.won'), ('admin','hr.applicant.hired'), ('admin','mfg.production_order.done'),
 ('employee','core.workflow.task.assigned'),
 ('sales_user','sales.sales_order.confirmed'), ('sales_user','crm.lead.won'),
 ('sales_manager','sales.%'), ('sales_manager','crm.lead.%'),
 ('accountant','accounting.journal_entry.posted'), ('accountant','accounting.journal_entry.paid'), ('accountant','accounting.journal_entry.posting_failed'), ('accountant','accounting.payment.posted'), ('accountant','hr.expense.submitted'),
 ('billing','accounting.payment.posted'), ('billing','accounting.journal_entry.paid'),
 ('inventory_user','inventory.transfer.done'), ('inventory_user','purchasing.purchase_order.confirmed'), ('inventory_user','mfg.production_order.confirmed'),
 ('purchase_user','purchasing.%'),
 ('mfg_user','mfg.production_order.%'),
 ('hr_officer','hr.%'),
 ('project_user','project.%'),
 ('pos_user','pos.session.closed'),
 ('marketing_user','marketing.%'), ('marketing_user','crm.lead.captured')
) as n(role, pattern) on n.role = r.code;

insert into comms.activity_type (code, name, category, default_delay, sequence) values
 ('todo', 'To-do', 'todo', '0 days', 10), ('call', 'Call', 'call', '2 days', 20), ('email', 'E-mail', 'email', '0 days', 30),
 ('meeting', 'Meeting', 'meeting', '0 days', 40), ('upload', 'Upload document', 'upload', '5 days', 50), ('approval', 'Approval', 'approval', '0 days', 60);

insert into core.job (name, command, schedule) values
 ('inventory.replenish', 'select inventory.replenish()', '1 day'),
 ('hr.accrue_leaves', 'select hr.accrue_leaves()', '1 day'),
 ('accounting.posting_schedule', 'select accounting.posting_schedule_run()', '1 day'),
 ('hr.expire_contracts', $$update hr.contract set state = 'expired' where state = 'running' and upper(valid) <= current_date$$, '1 day'),
 ('core.purge_idempotency_keys', $$delete from core.idempotency_key where created_at < now() - interval '2 days'$$, '1 day'),
 ('core.purge_trash', 'select core.purge_trash()', '1 day'),
 ('core.purge_activity', 'select core.purge_activity()', '1 day');

-- column restrictions per role (see core.field_permission): customers, visitors and cashiers never see product
-- costs; staff see colleagues in the directory but not their hourly cost; salespeople read but cannot set win probability
-- (copies of a cost, e.g. on order lines and stock movements, are restricted with it)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select r.id, f.entity, f.field, f.can_read, f.can_update from core.role r join (values
 ('portal',     'catalog.variant',         'cost',           false, false),
 ('portal',     'sales.sales_order_line',   'unit_cost',      false, false),
 ('portal',     'inventory.movement',          'unit_cost',      false, false),
 ('portal',     'inventory.movement_history',  'unit_cost',      false, false),
 ('portal',     'sales.order_analysis',    'margin_company', false, false),
 ('public',     'catalog.variant',         'cost',           false, false),
 ('pos_user',   'catalog.variant',         'cost',           false, false),
 ('pos_user',   'pos.sale_analysis',      'margin',         false, false),
 ('employee',   'catalog.variant',         'cost',           false, false),
 ('employee',   'hr.employee',             'hourly_cost',    false, false),
 ('employee',   'project.timesheet',       'cost',           false, false),
 ('employee',   'project.profitability',   'costs',          false, false),
 ('employee',   'project.profitability',   'margin',         false, false),
 ('sales_user', 'sales.sales_order_line',   'unit_cost',      false, false),
 ('sales_user', 'sales.order_analysis',    'margin_company', false, false),
 ('sales_user', 'crm.lead',                'probability',    true,  false)
) as f(role, entity, field, can_read, can_update) on f.role = r.code;

-- customers and visitors never see which staff member created, changed or handles a row
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, n.nspname || '.' || c.relname, a.attname, false, false
  from core.role r
  join core.role_grant g on g.role_id = r.id
  join pg_namespace n on n.nspname = g.domain
  join pg_class c on c.relnamespace = n.oid and c.relkind in ('r', 'v') and c.relname <> '_base'
  join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where r.code in ('portal', 'public')
   and coalesce(obj_description(c.oid), '') !~ '\| flags:.*\minternal\M'
   and (a.attname in ('created_by', 'updated_by')
        or exists (select 1 from pg_constraint k where k.conrelid = c.oid and k.contype = 'f' and k.conkey = array[a.attnum] and k.confrelid = 'core.app_user'::regclass)
        or (n.nspname || '.' || c.relname = 'core.audit_log' and a.attname in ('principal_id', 'credential_id')))
on conflict do nothing;
