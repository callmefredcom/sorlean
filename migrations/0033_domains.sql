-- Domains switched on and off (sql/37_domains.sql): core.domain lists SORlean's business domains and whether each is on
-- for this installation, with the actions core.domain_activate, core.domain_deactivate and core.domain_keep. core.perm_scope,
-- core.require and core.require_row close a domain that is off, and core.begin_request names the domains that are off.
-- Every domain starts switched on, so an existing installation behaves as before. New table and functions; no existing
-- data changes.

create table core.domain (
  like core._base including all,
  code         text not null unique,
  name         text not null,
  description  text not null,
  requires     text[] not null default '{}',
  is_always_on boolean not null default false,
  is_active    boolean not null default true,
  check (is_active or not is_always_on)
);
comment on table core.domain is 'The business domains of SORlean (one per schema: sales, inventory, hr ...) and whether each is switched on for this installation. A domain that is off keeps its tables and rows and is closed to every user, administrators included: its screens, endpoints and actions answer as if nobody held a grant on it. A platform administrator switches domains with core.domain_activate, core.domain_deactivate and core.domain_keep. | flags: audited, append-only';
comment on column core.domain.code is 'The domain''s schema name (sales, hr), as core.role_grant.domain names it.';
comment on column core.domain.name is 'Name shown to people.';
comment on column core.domain.description is 'What the domain covers, in a sentence a business owner can choose from.';
comment on column core.domain.requires is 'Codes of the domains this one needs switched on to work (sales needs catalog and accounting). Switching it on switches them on too.';
comment on column core.domain.is_always_on is 'True for the domains every installation runs on (core, comms): they stay on.';
comment on column core.domain.is_active is 'Whether the domain is switched on, set by core.domain_activate, core.domain_deactivate and core.domain_keep. Off closes it to every user and leaves its data untouched.';

create function core.domain_is_active(p_domain text) returns boolean
language sql stable security definer set search_path = core, pg_temp as
$$ select coalesce((select is_active from core.domain where code = p_domain), true) $$;
comment on function core.domain_is_active(text) is 'False for a domain switched off on this installation (core.domain); true for every other domain name, an extension''s included.';

create or replace function core.perm_scope(p_domain text, p_level text) returns text
language plpgsql stable security definer set search_path = core, pg_temp as $$
begin
  if not core.domain_is_active(p_domain) then return null; end if;   -- switched off for this installation: closed to everyone
  -- a scoped API key narrows its user's roles, whatever they are (set by core.begin_request for the transaction)
  if not core.scope_allows(nullif(current_setting('app.key_scope', true), ''), p_domain, p_level) then return null; end if;
  if (select kind from core.app_user where id = core.uid()) = 'system' then return 'all'; end if;
  return (select g.scope
            from core.user_role ur
            join core.role_grant g using (role_id)
           where ur.user_id = core.uid()
             and g.domain in (p_domain, '*')
             and array_position(array['read','write','admin'], g.level)
                 >= array_position(array['read','write','admin'], p_level)
           order by array_position(array['all','own','party'], g.scope)
           limit 1);
end $$;
comment on function core.perm_scope(text, text) is 'Widest row scope (all > own > party) the current user has in a domain at the given level, within the scope of the API key in use; NULL = no access. A domain that is switched off (core.domain) gives no access to anyone.';

create or replace function core.require(p_domain text, p_level text) returns void language plpgsql stable as $$
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if not core.domain_is_active(p_domain) then
    perform core.fail('domain_inactive', format('the %s domain is switched off on this installation', p_domain),
                      'A platform administrator switches it on with core.domain_activate (POST /core/actions/domain_activate).');
  end if;
  if core.perm_scope(p_domain, p_level) is null then
    raise exception using errcode = '42501', message = format('permission denied: %s access to %s required', p_level, p_domain);
  end if;
end $$;
comment on function core.require(text, text) is 'Raises 42501 unless the current user holds the given level in the domain. Called at the top of action functions.';

create or replace function core.require_row(p_entity text, p_id bigint, p_level text default 'write') returns void language plpgsql stable as $$
declare r core.rls_rule; v_ok boolean; v_parent_id bigint; v_entity text := p_entity;
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  select * into r from core.rls_rule where entity = v_entity;
  if not found then
    raise exception using errcode = '42501', message = format('permission denied: %s is not an accessible entity', p_entity);
  end if;
  if not core.domain_is_active(r.domain) then
    perform core.fail('domain_inactive', format('the %s domain is switched off on this installation', r.domain),
                      'A platform administrator switches it on with core.domain_activate (POST /core/actions/domain_activate).');
  end if;
  if r.parent is not null then
    perform core.require(r.domain, case p_level when 'read' then r.read_level else r.write_level end);
    execute format('select %I from %s where id = $1', r.parent_col, v_entity::regclass) into v_parent_id using p_id;
    if v_parent_id is null then
      raise exception using errcode = 'ERP01', message = format('not_found: %s %s not found', p_entity, p_id), detail = 'not_found';
    end if;
    perform core.require_row(r.parent, v_parent_id, p_level);
    return;
  end if;
  execute format('select exists (select 1 from %s where id = $1 and (%s))', v_entity::regclass,
                 case p_level when 'read' then r.read_expr else r.write_expr end) into v_ok using p_id;
  if not v_ok and p_level <> 'read' then
    -- visible but not writable: say so plainly
    execute format('select exists (select 1 from %s where id = $1 and (%s))', v_entity::regclass, r.read_expr) into v_ok using p_id;
    if v_ok then
      raise exception using errcode = '42501', message = format('permission denied: you can read %s %s but not change it', p_entity, p_id);
    end if;
  end if;
  if not v_ok then
    -- deliberately the same answer whether the row is missing or hidden
    raise exception using errcode = 'ERP01', message = format('not_found: %s %s not found or not accessible', p_entity, p_id), detail = 'not_found',
          hint = format('Check the id and that you have %s access to it.', p_level);
  end if;
end $$;
comment on function core.require_row(text, bigint, text) is 'Raises unless the current user may read/write that row under the row-level security rule of its table. Action functions call it for their main row before doing work with definer rights.';

create or replace function core.begin_request(p_key text, p_company_ids bigint[] default null) returns jsonb language plpgsql as $$
declare v jsonb; v_mine bigint[]; v_companies bigint[];
begin
  v := core.authenticate(p_key);
  if v is null then return null; end if;
  select array_agg(x::bigint) into v_mine from jsonb_array_elements_text(v -> 'company_ids') x;
  if p_company_ids is not null and cardinality(p_company_ids) > 0 then
    if not p_company_ids <@ v_mine then
      raise exception using errcode = '42501', message = format('permission denied: you are not a member of company %s',
            (select array_agg(c) from unnest(p_company_ids) c where c <> all (v_mine))), hint = format('Your companies: %s.', v_mine);
    end if;
    v_companies := p_company_ids;
  else
    v_companies := array[(v ->> 'company_id')::bigint] || array(select c from unnest(v_mine) c where c <> (v ->> 'company_id')::bigint);
  end if;
  perform set_config('app.user_id', v ->> 'user_id', true), set_config('app.company_ids', array_to_string(v_companies, ','), true),
          set_config('app.lang', coalesce(v ->> 'lang', ''), true), set_config('app.key_scope', coalesce(v ->> 'scope', ''), true),
          set_config('app.credential_id', v ->> 'credential_id', true), set_config('app.principal_id', coalesce(v ->> 'principal_id', ''), true);
  return v || core.user_access() || jsonb_build_object('company_ids', to_jsonb(v_companies), 'schema_version', core.schema_version(),
           'inactive_domains', (select coalesce(jsonb_agg(code order by code), '[]') from core.domain where not is_active));
end $$;
comment on function core.begin_request(text, bigint[]) is 'Gateway use, once per request: authenticates the API key, checks the requested companies, sets the transaction''s user context (user, key, agent''s principal) and key scope, and returns the identity with its field restrictions and the domains switched off on this installation. Null when the key is invalid.';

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

-- customers and visitors never see which staff member created or changed a row (as sql/99_finalize.sql does for every
-- table at load); core.apply_conventions then sets the column privileges from these rows
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, 'core.domain', f, false, false
  from core.role r
  join core.role_grant g on g.role_id = r.id and g.domain = 'core'
 cross join unnest(array['created_by', 'updated_by']) f
 where r.code in ('portal', 'public')
on conflict do nothing;
