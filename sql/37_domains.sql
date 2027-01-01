-- =====================================================================
-- SORlean — Domains switched on and off (core.domain, created in 00_core.sql with the check core.perm_scope makes)
-- Every installation holds the whole schema. A company that sells services has no use for manufacturing or the
-- point of sale: a platform administrator switches those domains off, and they close for every user, screen,
-- endpoint and agent until they are switched on again. Nothing is dropped and no row changes.
-- =====================================================================

insert into core.domain (code, name, description, requires, is_always_on) values
  ('core',       'Platform',        'Companies, users, roles, parties (customers, suppliers, contacts), currencies, settings, workflows and insights: what every other domain stands on.', '{}', true),
  ('comms',      'Conversations',   'Messages and notes on every record, planned activities, the calendar, channels, and the mail going in and out.', '{}', true),
  ('catalog',    'Catalogue',       'Products and services, variants, units, price lists and supplier prices.', '{}', false),
  ('accounting', 'Accounting',      'Invoices and bills, payments, bank statements and reconciliation, the ledger, taxes and returns, assets, budgets and reports.', '{catalog}', false),
  ('sales',      'Sales',           'Quotations and sales orders through to the invoice, with price rules, quote templates and loyalty programmes.', '{catalog,accounting}', false),
  ('purchasing', 'Purchasing',      'Requests for quotation, purchase orders and purchase agreements through to the supplier bill.', '{catalog,accounting}', false),
  ('inventory',  'Inventory',       'Warehouses and locations, stock levels, receipts, deliveries and internal transfers, lots, replenishment and stock valuation.', '{catalog}', false),
  ('mfg',        'Manufacturing',   'Bills of materials, production orders and work orders, work centres, the plant floor, repairs and maintenance.', '{catalog,inventory}', false),
  ('crm',        'CRM',             'Leads and opportunities in a pipeline, and the sales teams that work them.', '{}', false),
  ('hr',         'People',          'Employees, contracts, departments, time off, attendance, expenses, recruitment, skills and vehicles.', '{}', false),
  ('project',    'Projects',        'Projects, milestones and tasks, with their dependencies and status updates.', '{}', false),
  ('pos',        'Point of sale',   'Registers, sessions and tickets for a shop or a restaurant, posted to the books.', '{catalog,accounting}', false),
  ('web',        'Website',         'The website and its pages, the online shop, the blog, the forum, courses and surveys.', '{catalog,accounting,sales}', false),
  ('marketing',  'Marketing',       'Mailing lists and mailings, campaigns, tracked links and events with their registrations.', '{}', false);

create function core.domain_closure(p_codes text[]) returns text[] language sql stable as $$
  with recursive need(code) as (
    select unnest(p_codes)
    union
    select r from need n join core.domain d on d.code = n.code cross join unnest(d.requires) r)
  select coalesce(array_agg(code order by code), '{}') from need
$$;
comment on function core.domain_closure(text[]) is 'The given domain codes plus every domain they need, directly or through another one.';

create function core.domain_records(p_code text) returns text[] language plpgsql stable as $$
-- the tables of a domain that hold rows a user entered (created_by set; rows loaded at installation have none)
declare r record; v_has boolean; v_out text[] := '{}';
begin
  for r in select c.oid::regclass as tbl
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = p_code and c.relkind = 'r'
              and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'created_by' and not a.attisdropped)
            order by c.relname loop
    execute format('select exists (select 1 from %s where created_by is not null)', r.tbl) into v_has;
    if v_has then v_out := v_out || r.tbl::text; end if;
  end loop;
  return v_out;
end $$;
comment on function core.domain_records(text) is 'Tables of a domain holding rows a user entered, as schema.table names; empty when the domain only holds what the installation loaded.';

create function core.domain_switch(p_codes text[], p_active boolean, p_hide_records boolean) returns void language plpgsql as $$
-- internal: the one place is_active changes, with the checks of switching off
declare d core.domain; v_tables text[];
begin
  for d in select * from core.domain where code = any(p_codes) and is_active is distinct from p_active order by code loop
    if not p_active then
      if d.is_always_on then
        perform core.fail('domain_always_on', format('the %s domain stays on: every installation runs on it', d.code), 'Leave it out of the domains to switch off.');
      end if;
      v_tables := core.domain_records(d.code);
      if cardinality(v_tables) > 0 and not p_hide_records then
        perform core.fail('domain_holds_records', format('people have entered records in the %s domain (%s%s)', d.code, array_to_string(v_tables[1:5], ', '),
                            case when cardinality(v_tables) > 5 then format(' and %s more tables', cardinality(v_tables) - 5) else '' end),
                          'Switching it off hides them from everyone and deletes nothing. Pass p_hide_records true to go ahead, or keep the domain on.', 'p_hide_records');
      end if;
    end if;
    update core.domain set is_active = p_active where id = d.id;
    perform core.emit(case when p_active then 'core.domain.activated' else 'core.domain.deactivated' end, 'core.domain', d.id, jsonb_build_object('code', d.code));
  end loop;
end $$;
comment on function core.domain_switch(text[], boolean, boolean) is 'Internal: switches the given domains on or off, refusing to switch off one that stays on or holds entered records, and emits core.domain.activated / core.domain.deactivated.';

create function core.domain_require_admin() returns void language plpgsql stable as $$
begin
  perform core.require('core', 'admin');
  if not core.is_platform_admin() then
    raise exception using errcode = '42501', message = 'permission denied: domains are switched for every company, so only a platform administrator does it';
  end if;
end $$;
comment on function core.domain_require_admin() is 'Raises unless the caller is a platform administrator: the domains are the same for every company of the installation.';

create function core.domain_activate(p_domain_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare d core.domain; v_before text[]; v_need text[];
begin
  perform core.domain_require_admin();
  select * into d from core.domain where id = p_domain_id for update;
  if not found then perform core.fail('not_found', format('no domain %s', p_domain_id), 'List them with GET /core/domains.'); end if;
  select array_agg(code) into v_before from core.domain where is_active;
  v_need := core.domain_closure(array[d.code]);
  perform core.domain_switch(v_need, true, false);
  return jsonb_build_object('activated', (select coalesce(jsonb_agg(c order by c), '[]') from unnest(v_need) c where c <> all (v_before)),
                            'active', (select jsonb_agg(code order by code) from core.domain where is_active));
end $$;
comment on function core.domain_activate(bigint) is '@action Switch a domain on for this installation, with the domains it needs. Its screens, endpoints and actions open to the roles that hold a grant on it, and the rows it held before come back as they were. Returns the domains this switched on and the full list now active. [when is_active in (false)]';

create function core.domain_deactivate(p_domain_id bigint, p_hide_records boolean default false) returns jsonb language plpgsql set app.action = 'on' as $$
declare d core.domain; v_users text[];
begin
  perform core.domain_require_admin();
  select * into d from core.domain where id = p_domain_id for update;
  if not found then perform core.fail('not_found', format('no domain %s', p_domain_id), 'List them with GET /core/domains.'); end if;
  select array_agg(code order by code) into v_users from core.domain where is_active and d.code = any(requires);
  if v_users is not null then
    perform core.fail('domain_needed', format('%s needs the %s domain', array_to_string(v_users, ', '), d.code),
                      format('Switch off %s first, or set the whole list at once with core.domain_keep.', array_to_string(v_users, ', ')));
  end if;
  perform core.domain_switch(array[d.code], false, p_hide_records);
  return jsonb_build_object('deactivated', jsonb_build_array(d.code), 'active', (select jsonb_agg(code order by code) from core.domain where is_active));
end $$;
comment on function core.domain_deactivate(bigint, boolean) is '@action Switch a domain off for this installation: it closes to every user, administrators and agents included, and its tables and rows stay as they are until it is switched on again. Refused for a domain every installation runs on, for one another active domain needs, and, unless p_hide_records is true, for one in which people have entered records. [when is_active in (true)]';

create function core.domain_keep(p_codes text[], p_hide_records boolean default false) returns jsonb language plpgsql set app.action = 'on' as $$
declare v_unknown text[]; v_keep text[]; v_before text[]; v_off text[];
begin
  perform core.domain_require_admin();
  select array_agg(c order by c) into v_unknown from unnest(coalesce(p_codes, '{}')) c where not exists (select 1 from core.domain where code = c);
  if v_unknown is not null then
    perform core.fail('unknown_domain', format('no domain named %s', array_to_string(v_unknown, ', ')),
                      format('The domains are: %s.', (select string_agg(code, ', ' order by code) from core.domain)), 'p_codes');
  end if;
  perform 1 from core.domain order by id for update;
  select array_agg(code) into v_before from core.domain where is_active;
  v_keep := core.domain_closure(coalesce(p_codes, '{}') || array(select code from core.domain where is_always_on));
  select coalesce(array_agg(code order by code), '{}') into v_off from core.domain where is_active and code <> all (v_keep);
  perform core.domain_switch(v_off, false, p_hide_records);
  perform core.domain_switch(v_keep, true, false);
  return jsonb_build_object(
    'active', to_jsonb(v_keep),
    'added_as_needed', (select coalesce(jsonb_agg(c order by c), '[]') from unnest(v_keep) c
                         where c <> all (coalesce(p_codes, '{}')) and not exists (select 1 from core.domain where code = c and is_always_on)),
    'activated', (select coalesce(jsonb_agg(c order by c), '[]') from unnest(v_keep) c where c <> all (v_before)),
    'deactivated', to_jsonb(v_off));
end $$;
comment on function core.domain_keep(text[], boolean) is '@action Set the domains this installation uses in one call: the codes given stay on with the domains they need and the ones every installation runs on, and every other domain is switched off. Send it with Prefer: dry-run to see the result first. Returns the active list, what was added because another domain needs it, and what this switched on and off. Refused, unless p_hide_records is true, when a domain to switch off holds records people entered.';
