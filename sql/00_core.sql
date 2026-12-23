-- =====================================================================
-- SORlean · 00_core — kernel: identity, tenancy, security, sequences,
-- attachments, audit, events, jobs, units, calendars, generic lookups.
-- Target: PostgreSQL 16+.
--
-- Conventions (the OpenAPI generator and 99_finalize.sql rely on them):
--   * every business table starts with (LIKE core._base INCLUDING ALL)
--   * enumerations are TEXT + CHECK (col IN (...))
--   * table comment  = 'Description | flags: audited'
--   * column comment containing '[action-only]' = column may only change
--     inside an action function (declared SET app.action = 'on'); read-only in the API
--   * polymorphic links use (entity text = 'schema.table', entity_id bigint);
--     such a row is visible only when the row it points to is (core.can_see)
--   * a deleted_at column means "soft delete": DELETE moves the row to the trash
--   * column comment containing '[no-audit]' = never written to core.audit_log
--   * a company_id column means "row belongs to one company" -> RLS
--   * an owner_id column means "responsible user"            -> RLS 'own' scope
-- =====================================================================
create extension if not exists citext;
create extension if not exists pg_trgm;
create extension if not exists btree_gist;
create extension if not exists pgcrypto;
create extension if not exists unaccent;

create schema core;       -- kernel
create schema comms;      -- messages, activities, channels, calendar
create schema catalog;    -- products, prices
create schema crm;        -- leads, teams
create schema sales;      -- quotations, orders, loyalty
create schema accounting; -- ledger, invoices, payments, taxes, analytics
create schema inventory;  -- warehouses, stock movements, stock levels, delivery
create schema purchasing; -- RFQs, purchase orders, agreements
create schema mfg;        -- BoMs, production, work orders, repair, maintenance
create schema hr;         -- employees, time off, attendance, expenses, recruitment, fleet
create schema project;    -- projects, tasks, timesheets
create schema pos;        -- point of sale, restaurant
create schema web;        -- websites, e-commerce, blog, forum, e-learning, surveys
create schema marketing;  -- campaigns, mailings, link tracking, events

-- API role: the HTTP layer connects, then `SET LOCAL ROLE erp_api` and sets
-- app.user_id / app.company_ids for the transaction. Direct reads and writes are
-- filtered by RLS; state changes go through action functions, which check the
-- caller's rights (core.require / core.require_row) and then run with definer rights.
do $$ begin
  if not exists (select from pg_roles where rolname = 'erp_api') then
    create role erp_api nologin;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Session context
-- ---------------------------------------------------------------------
create function core.uid() returns bigint language sql stable as
$$ select nullif(current_setting('app.user_id', true), '')::bigint $$;
comment on function core.uid() is 'Current application user id (transaction setting app.user_id).';

create function core.credential_id() returns bigint language sql stable as
$$ select nullif(current_setting('app.credential_id', true), '')::bigint $$;
comment on function core.credential_id() is 'API key the current request signed in with (transaction setting app.credential_id).';

create function core.principal_id() returns bigint language sql stable as
$$ select nullif(current_setting('app.principal_id', true), '')::bigint $$;
comment on function core.principal_id() is 'When the current user is an agent, the person who answers for it (transaction setting app.principal_id).';

create function core.company_ids() returns bigint[] language sql stable as
$$ select coalesce(string_to_array(nullif(current_setting('app.company_ids', true), ''), ',')::bigint[], '{}') $$;
comment on function core.company_ids() is 'Companies the current request may see (setting app.company_ids, comma separated). First one is the active company.';

create function core.company_id() returns bigint language sql stable as
$$ select (core.company_ids())[1] $$;

create function core.fail(p_code text, p_message text, p_hint text default null, p_field text default null) returns void
language plpgsql as $$
begin
  -- Business errors use SQLSTATE class 'ERP..'; the API maps them to HTTP 409/422
  -- and returns p_code as the machine-readable problem code (and p_field as the offending field).
  raise exception using errcode = 'ERP01', message = p_code || ': ' || p_message,
        hint = coalesce(p_hint, ''), detail = p_code, column = coalesce(p_field, '');
end $$;

create function core.in_action() returns boolean language sql stable as
$$ select coalesce(current_setting('app.action', true), '') = 'on' $$;
comment on function core.in_action() is 'True while an action function is running. Action functions are declared with SET app.action = ''on'' (scoped to the call, nesting-safe); only then may [action-only] columns change.';

-- ---------------------------------------------------------------------
-- Base columns
-- ---------------------------------------------------------------------
create table core._base (
  id          bigint generated by default as identity primary key,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  bigint default core.uid(),
  updated_by  bigint default core.uid(),
  extra       jsonb not null default '{}'
);
comment on column core._base.id is 'Primary key.';
comment on column core._base.created_at is 'Creation timestamp (server set).';
comment on column core._base.updated_at is 'Last modification timestamp (server set).';
comment on column core._base.created_by is 'User who created the row (server set).';
comment on column core._base.updated_by is 'User who last modified the row (server set).';
comment on column core._base.extra is 'Custom and country-specific fields, validated against core.custom_field.';

-- ---------------------------------------------------------------------
-- Reference data
-- ---------------------------------------------------------------------
create table core.currency (
  like core._base including all,
  code      text not null unique check (code ~ '^[A-Z]{3}$'),
  name      text not null,
  symbol    text not null,
  decimals  smallint not null default 2 check (decimals between 0 and 6),
  symbol_position text not null default 'after' check (symbol_position in ('before','after')),
  active    boolean not null default true
);
comment on table core.currency is 'ISO 4217 currency.';

create table core.country (
  like core._base including all,
  code        text not null unique check (code ~ '^[A-Z]{2}$'),
  name        text not null,
  currency_id bigint references core.currency,
  phone_code  int,
  vat_label   text,
  address_format text,
  groups      text[] not null default '{}'
);
comment on table core.country is 'ISO 3166 country. `groups` holds group codes such as EU, SEPA.';
comment on column core.country.groups is 'Country group codes (EU, SEPA, ...), used by tax regimes and price lists.';

create table core.region (
  like core._base including all,
  country_id bigint not null references core.country on delete cascade,
  code text not null,
  name text not null,
  unique (country_id, code)
);
comment on table core.region is 'State / province / region; also used for cities and districts via extra.';

create table core.language (
  like core._base including all,
  code text not null unique,
  name text not null,
  direction text not null default 'ltr' check (direction in ('ltr','rtl')),
  date_format text not null default 'YYYY-MM-DD',
  decimal_point text not null default '.',
  thousands_sep text not null default ',',
  active boolean not null default true
);
comment on table core.language is 'Installed language and its number/date formats.';

create table core.lookup (
  like core._base including all,
  scope    text not null,
  code     text not null,
  name     text not null,
  sequence int not null default 10,
  active   boolean not null default true,
  unique (scope, code)
);
comment on table core.lookup is 'Small configurable value lists, discriminated by scope (e.g. party.industry, crm.lost_reason, hr.departure_reason, inventory.scrap_reason, marketing.medium).';
comment on column core.lookup.scope is 'List identifier, conventionally domain.name (e.g. crm.lost_reason).';

create table core.stage (
  like core._base including all,
  scope     text not null,
  scope_id  bigint,
  name      text not null,
  sequence  int not null default 10,
  is_closed boolean not null default false,
  is_won    boolean not null default false,
  folded    boolean not null default false,
  mail_template_id bigint,
  active    boolean not null default true
);
comment on table core.stage is 'Kanban pipeline stage for any staged entity. scope = entity (crm.lead, project.task, hr.applicant, mfg.maintenance_request, marketing.event ...); scope_id optionally narrows to one team/project.';
create index on core.stage (scope, scope_id, sequence);

create table core.tag (
  like core._base including all,
  scope  text not null,
  name   text not null,
  color  smallint not null default 0,
  parent_id bigint references core.tag on delete cascade,
  company_id bigint default core.company_id(),
  unique nulls not distinct (company_id, scope, name)
);
comment on table core.tag is 'Free-form label, discriminated by scope (entity name).';
comment on column core.tag.company_id is 'Company whose label it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table core.tagging (
  tag_id    bigint not null references core.tag on delete cascade,
  entity    text not null,
  entity_id bigint not null,
  primary key (entity, entity_id, tag_id)
);
comment on table core.tagging is 'Attaches a tag to any row (polymorphic).';
create index on core.tagging (tag_id);

-- ---------------------------------------------------------------------
-- Parties, companies, users
-- ---------------------------------------------------------------------
create table core.party (
  like core._base including all,
  kind         text not null default 'company' check (kind in ('company','person')),
  parent_id    bigint references core.party on delete cascade,
  address_type text not null default 'contact' check (address_type in ('contact','invoice','delivery','other')),
  name         text not null,
  ref          text,
  vat          text,
  company_registry text,
  email        citext,
  phone        text,
  website      text,
  job_title    text,
  street       text,
  street2      text,
  zip          text,
  city         text,
  region_id     bigint references core.region,
  country_id   bigint references core.country,
  latitude     numeric(9,6),
  longitude    numeric(9,6),
  lang         text,
  tz           text,
  industry     text,
  is_customer  boolean not null default false,
  is_supplier  boolean not null default false,
  is_employee  boolean not null default false,
  company_id   bigint default core.company_id(),
  owner_id     bigint,
  note         text,
  barcode      text,
  active       boolean not null default true,
  account_holder_id bigint references core.party,
  additional_emails citext[] not null default '{}',
  additional_phones text[] not null default '{}',
  deleted_at   timestamptz
);
comment on table core.party is 'Any legal or natural person the business deals with: customers, suppliers, contacts, addresses (children via parent_id). | flags: audited';
comment on column core.party.parent_id is 'Parent company; a child row is a contact person or an extra address of the parent.';
comment on column core.party.account_holder_id is 'Top-most company of the hierarchy (server maintained); accounting is consolidated on it.';
comment on column core.party.company_id is 'Company the contact is seen within (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.party.owner_id is 'Salesperson / account manager (core.app_user).';
comment on column core.party.industry is 'core.lookup code, scope party.industry.';
comment on column core.party.email is 'Primary e-mail address; further addresses go in additional_emails.';
comment on column core.party.phone is 'Primary phone number; further numbers go in additional_phones.';
comment on column core.party.additional_emails is 'Secondary e-mail addresses (searchable).';
comment on column core.party.additional_phones is 'Secondary phone numbers (searchable).';
comment on column core.party.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';
create index on core.party using gin (name gin_trgm_ops);
create index on core.party (email);
create index on core.party (parent_id);
create index on core.party (account_holder_id);
create unique index on core.party (barcode) where barcode is not null;

create function core.party_set_account_holder() returns trigger language plpgsql as $$
begin
  if new.parent_id is null then
    new.account_holder_id := null;  -- NULL means "itself"; see core.account_holder()
  else
    select coalesce(p.account_holder_id, p.id) into new.account_holder_id
      from core.party p where p.id = new.parent_id;
  end if;
  return new;
end $$;
create trigger party_account_holder before insert or update of parent_id on core.party
  for each row execute function core.party_set_account_holder();

create function core.account_holder(p_party_id bigint) returns bigint language sql stable as
$$ select coalesce(account_holder_id, id) from core.party where id = p_party_id $$;
comment on function core.account_holder(bigint) is 'Accounting entity of a party (itself when it has no parent).';

create table core.company (
  like core._base including all,
  name        text not null unique,
  party_id  bigint not null references core.party,
  parent_id   bigint references core.company,
  currency_id bigint not null references core.currency,
  country_id  bigint references core.country,
  fiscal_year_end_month smallint not null default 12 check (fiscal_year_end_month between 1 and 12),
  fiscal_year_end_day   smallint not null default 31 check (fiscal_year_end_day between 1 and 31),
  books_locked_until      date,
  sales_locked_until    date,
  purchases_locked_until date,
  tax_locked_until      date,
  tax_calculation_rounding text not null default 'per_line' check (tax_calculation_rounding in ('per_line','globally')),
  settings    jsonb not null default '{}',
  active      boolean not null default true,
  ownership_percent numeric not null default 100 check (ownership_percent > 0 and ownership_percent <= 100),
  consolidation_method text not null default 'full' check (consolidation_method in ('full','equity','none')),
  investment_account_code text
);
comment on column core.company.ownership_percent is 'Share of this company its parent (parent_id) holds, in percent: under full consolidation the rest is the non-controlling interest; under the equity method, the share taken.';
comment on column core.company.consolidation_method is 'How the parent''s consolidation takes this company: full (line by line, with non-controlling interests below 100 percent), equity (an associate: one investment line, the share of its net assets and result) or none (left out).';
comment on column core.company.investment_account_code is 'Code of the parent''s account holding the investment in this company: consolidation eliminates it against the parent''s share of this company''s capital and reserves (the difference is goodwill).';
comment on table core.company is 'A legal entity that keeps its own books. Branches are companies with parent_id. Company options live in `settings` (keys documented in core.setting_definition). | flags: audited';
comment on column core.company.settings is 'Per-company options and default accounts/journals, keyed by setting code.';
comment on column core.company.books_locked_until is 'No journal entry may be posted or changed on or before this date.';
alter table core.party add foreign key (company_id) references core.company;
alter table core.tag add foreign key (company_id) references core.company;

create table core.app_user (
  like core._base including all,
  login        citext not null unique,
  party_id   bigint not null references core.party,
  kind         text not null default 'internal' check (kind in ('internal','portal','public','agent','system')),
  password_hash text,
  company_id   bigint not null references core.company,
  lang         text,
  tz           text not null default 'UTC',
  signature    text,
  notification_channel text not null default 'email' check (notification_channel in ('email','inbox')),
  preferences  jsonb not null default '{}',
  last_login_at timestamptz,
  active       boolean not null default true,
  principal_id bigint references core.app_user,
  check (principal_id is null or (kind = 'agent' and principal_id <> id))
);
comment on table core.app_user is 'Someone or something that can sign in: employee (internal), customer (portal), anonymous visitor (public), AI agent (agent) or the system itself. | flags: audited';
comment on column core.app_user.kind is 'internal = staff; portal = external customer/supplier limited to own documents; agent = AI agent acting through API keys.';
comment on column core.app_user.password_hash is 'crypt() hash; never returned by the API.';
comment on column core.app_user.principal_id is '[action-only] For an agent, the person who answers for it (core.user_set_principal): every change the agent makes records them in core.audit_log.principal_id.';
alter table core.party add foreign key (owner_id) references core.app_user;

create table core.user_company (
  user_id    bigint not null references core.app_user on delete cascade,
  company_id bigint not null references core.company on delete cascade,
  primary key (user_id, company_id)
);
comment on table core.user_company is 'Companies a user is allowed to work in.';

create table core.credential (
  like core._base including all,
  user_id    bigint not null references core.app_user on delete cascade,
  kind       text not null check (kind in ('api_key','totp','passkey','oauth','ldap')),
  name       text not null,
  secret_hash text,
  public_data jsonb not null default '{}',
  scope      text,
  expires_at timestamptz,
  last_used_at timestamptz
);
create unique index credential_api_key_hash on core.credential (secret_hash) where kind = 'api_key' and secret_hash is not null;   -- core.authenticate, every request
comment on table core.credential is 'Extra sign-in factors and API keys. Agents authenticate with kind = api_key.';
comment on column core.credential.secret_hash is 'Hash of the secret; never returned by the API.';
comment on column core.credential.scope is 'Optional restriction of an API key to listed domains and levels, e.g. "sales:write inventory:read" (write implies read; * means every domain). The key can then do at most that, and never more than its user''s roles. NULL: the user''s roles.';

create table core.role (
  like core._base including all,
  code text not null unique,
  name text not null,
  description text
);
comment on table core.role is 'Named bundle of permissions, e.g. sales_user, accountant, inventory_manager.';

create table core.role_grant (
  role_id bigint not null references core.role on delete cascade,
  domain  text not null,
  level   text not null check (level in ('read','write','admin')),
  scope   text not null default 'all' check (scope in ('all','own','party')),
  primary key (role_id, domain, level)
);
comment on table core.role_grant is 'What a role may do in one domain (= schema name, or * for all) at one level (read < write < admin) and for which rows — scope all, own (rows the user owns: owner_id / own employee) or party (rows of the user''s own company, for portal users). A role may hold e.g. read/all plus write/own in the same domain. Enforced by row-level security.';

create table core.user_role (
  user_id bigint not null references core.app_user on delete cascade,
  role_id bigint not null references core.role on delete cascade,
  primary key (user_id, role_id)
);
comment on table core.user_role is 'Roles held by a user.';

create function core.scope_allows(p_scope text, p_domain text, p_level text) returns boolean language sql immutable parallel safe as $$
  select p_scope is null or exists (
    select 1 from regexp_split_to_table(btrim(p_scope), '[\s,]+') t
     where split_part(t, ':', 1) in (p_domain, '*')
       and array_position(array['read','write','admin'], split_part(t, ':', 2)) >= array_position(array['read','write','admin'], p_level))
$$;
comment on function core.scope_allows(text, text, text) is 'True when an API key scope ("sales:write inventory:read", "*:read"; NULL = no restriction) allows the level in the domain. write implies read, admin implies both.';

-- plpgsql rather than sql: its statements' plans are cached, which matters because row-level security evaluates
-- this once per query, and core.can_see runs one query per attached row
create function core.perm_scope(p_domain text, p_level text) returns text
language plpgsql stable security definer set search_path = core, pg_temp as $$
begin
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
comment on function core.perm_scope(text, text) is 'Widest row scope (all > own > party) the current user has in a domain at the given level, within the scope of the API key in use; NULL = no access.';

create function core.my_party_id() returns bigint
language sql stable security definer set search_path = core, pg_temp as
$$ select core.account_holder(party_id) from core.app_user where id = core.uid() $$;

create function core.is_maintenance() returns boolean language sql stable as $$
  select core.uid() is null
     and coalesce((select rolsuper or rolbypassrls from pg_roles where rolname = session_user), false)
$$;
comment on function core.is_maintenance() is 'True for a privileged database session with no application user set (migrations, psql). Permission checks are skipped for it.';

create unlogged table core.trusted_call (
  xid   xid8 primary key,
  depth int not null
);
comment on table core.trusted_call is 'Internal: how many trusted inner calls the current transaction has open (core.trust_begin / core.trust_end). Only definer functions can touch it, so no caller can fake trust. | flags: internal';

create function core.trust_begin() returns void language sql as $$
  insert into core.trusted_call as t (xid, depth) values (pg_current_xact_id(), 1)
  on conflict (xid) do update set depth = t.depth + 1
$$;
create function core.trust_end() returns void language sql as $$
  update core.trusted_call set depth = depth - 1 where xid = pg_current_xact_id();
  delete from core.trusted_call where xid = pg_current_xact_id() and depth <= 0
$$;
comment on function core.trust_begin() is 'An action that has checked its caller''s right to its main row brackets each call to another action with core.trust_begin() / core.trust_end(): the inner action then acts on its behalf without re-checking the caller. An exception rolls the bracket back with everything else.';

create function core.is_trusted() returns boolean language sql stable security definer set search_path = core, pg_temp as
$$ select exists (select 1 from core.trusted_call where xid = pg_current_xact_id_if_assigned() and depth > 0) $$;
comment on function core.is_trusted() is 'True inside a core.trust_begin() / core.trust_end() bracket of the current transaction.';

create function core.require(p_domain text, p_level text) returns void language plpgsql stable as $$
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if core.perm_scope(p_domain, p_level) is null then
    raise exception using errcode = '42501', message = format('permission denied: %s access to %s required', p_level, p_domain);
  end if;
end $$;
comment on function core.require(text, text) is 'Raises 42501 unless the current user holds the given level in the domain. Called at the top of action functions.';

create function core.is_platform_admin() returns boolean language sql stable security definer set search_path = core, pg_temp as $$
  select core.is_maintenance() or core.is_trusted()
      or (core.perm_scope('core', 'admin') is not null
          and not exists (select 1 from core.company c
                           where c.active
                             and not exists (select 1 from core.app_user u where u.id = core.uid() and u.company_id = c.id)
                             and not exists (select 1 from core.user_company uc where uc.user_id = core.uid() and uc.company_id = c.id)))
$$;
comment on function core.is_platform_admin() is 'True for a core administrator who works in every active company (on a single-company installation, its administrators), and for maintenance sessions and trusted calls. Only they change what every company shares: roles and grants, field permissions, hooks, global settings, reference data.';

create table core.rls_rule (
  entity     text primary key,
  domain     text not null,
  read_level text not null,
  write_level text not null,
  read_expr  text,
  write_expr text,
  parent     text,
  parent_col text
);
comment on table core.rls_rule is 'The row-level security rule generated for each table by core.apply_conventions(): the same predicates are installed as RLS policies (for direct reads/writes) and evaluated by core.require_row (inside action functions, which run with definer rights).';

create function core.require_row(p_entity text, p_id bigint, p_level text default 'write') returns void language plpgsql stable as $$
declare r core.rls_rule; v_ok boolean; v_parent_id bigint; v_entity text := p_entity;
begin
  if core.is_maintenance() or core.is_trusted() then return; end if;
  select * into r from core.rls_rule where entity = v_entity;
  if not found then
    raise exception using errcode = '42501', message = format('permission denied: %s is not an accessible entity', p_entity);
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

create function core.can_change(p_entity text, p_id bigint) returns boolean language plpgsql stable as $$
declare r core.rls_rule; v boolean; v_parent_id bigint;
begin
  if core.is_maintenance() or core.is_trusted() then return true; end if;
  select * into r from core.rls_rule where entity = p_entity;
  if not found or p_id is null then return false; end if;
  if r.parent is not null then
    if core.perm_scope(r.domain, r.write_level) is null then return false; end if;
    execute format('select %I from %s where id = $1', r.parent_col, p_entity::regclass) into v_parent_id using p_id;
    return v_parent_id is not null and core.can_change(r.parent, v_parent_id);
  end if;
  -- runs as the caller: the row must be visible and pass the write rule of its table
  execute format('select exists (select 1 from %s where id = $1 and (%s))', p_entity::regclass, r.write_expr) into v using p_id;
  return v;
exception when undefined_column or undefined_table or invalid_text_representation then
  return false;
end $$;
comment on function core.can_change(text, bigint) is 'True when the current user may change the row p_entity/p_id under the row-level security rule of its table (through its parent for a child table). A translation is written by whoever may change the row it translates.';

-- ---------------------------------------------------------------------
-- Settings, sequences, custom fields, translations
-- ---------------------------------------------------------------------
create table core.setting (
  like core._base including all,
  key   text not null unique,
  value jsonb not null
);
comment on table core.setting is 'Global key/value configuration.';

create table core.sequence (
  like core._base including all,
  company_id bigint references core.company on delete cascade,
  code       text not null,
  prefix     text not null default '',
  padding    smallint not null default 5,
  reset      text not null default 'never' check (reset in ('never','yearly','monthly')),
  period     text not null default '',
  next_number bigint not null default 1,
  unique nulls not distinct (company_id, code, period)
);
comment on table core.sequence is 'Gapless document numbering. prefix may contain {year}, {yy}, {month}. One row per (company, code, period).';

create function core.next_number(p_code text, p_company_id bigint default core.company_id(), p_date date default current_date,
                                 p_default_prefix text default null, p_default_reset text default 'never')
returns text language plpgsql security definer set search_path = core, pg_temp as $$
declare s core.sequence; v_period text; n bigint;
begin
  select * into s from core.sequence
   where code = p_code and company_id is not distinct from p_company_id and period = ''
   for update;
  if not found then
    select * into s from core.sequence where code = p_code and company_id is null and period = '' for update;
  end if;
  if not found then
    -- first use: when two transactions create the sequence at once, the second waits for the first and takes its row
    insert into core.sequence (company_id, code, prefix, reset)
    values (p_company_id, p_code, coalesce(p_default_prefix, upper(left(split_part(p_code, '.', 2), 3)) || '/'), p_default_reset)
    on conflict (company_id, code, period) do nothing;
    select * into s from core.sequence
     where code = p_code and company_id is not distinct from p_company_id and period = ''
     for update;
  end if;
  v_period := case s.reset when 'yearly' then to_char(p_date, 'YYYY') when 'monthly' then to_char(p_date, 'YYYY-MM') else '' end;
  if v_period = '' then
    update core.sequence set next_number = next_number + 1 where id = s.id returning next_number - 1 into n;
  else
    insert into core.sequence as q (company_id, code, prefix, padding, reset, period, next_number)
    values (s.company_id, s.code, s.prefix, s.padding, s.reset, v_period, 2)
    on conflict (company_id, code, period) do update set next_number = q.next_number + 1
    returning q.next_number - 1 into n;
  end if;
  return replace(replace(replace(s.prefix, '{year}', to_char(p_date, 'YYYY')), '{yy}', to_char(p_date, 'YY')), '{month}', to_char(p_date, 'MM'))
         || lpad(n::text, s.padding, '0');
end $$;
comment on function core.next_number(text, bigint, date, text, text) is 'Returns the next gapless number for a sequence code, creating the sequence on first use. Locks the sequence row until commit.';

create table core.custom_field (
  like core._base including all,
  entity     text not null,
  key        text not null check (key ~ '^[a-z][a-z0-9_]{0,62}$'),   -- a column name once promoted; never a % or quote
  label      text not null,
  data_type  text not null check (data_type in ('text','number','boolean','date','datetime','select','multiselect','reference','json')),
  options    jsonb,
  required   boolean not null default false,
  country_id bigint references core.country,
  help       text,
  unique (entity, key)
);
comment on table core.custom_field is 'Declares a key allowed in <entity>.extra: user-defined fields and country-specific (localisation) fields. Values are type-checked on write; a field that needs indexing or heavy filtering can be promoted to a real column (core.custom_field_promote).';
comment on column core.custom_field.options is 'For select and multiselect: JSON array of the allowed values. For reference: {"entity": "schema.table"}.';
comment on column core.custom_field.required is 'The key must be present in extra (enforced for fields without a country).';

create function core.check_extra() returns trigger language plpgsql as $$
declare v_entity text := tg_table_schema || '.' || tg_table_name; k text; v jsonb; f core.custom_field; v_ok boolean;
begin
  if tg_op = 'UPDATE' and new.extra is not distinct from old.extra then return new; end if;
  if jsonb_typeof(new.extra) <> 'object' then
    perform core.fail('invalid_extra', format('%s.extra must be a JSON object', v_entity));
  end if;
  for k, v in select * from jsonb_each(new.extra) loop
    select * into f from core.custom_field where entity = v_entity and key = k;
    if not found then
      perform core.fail('unknown_custom_field', format('%s has no custom field %s', v_entity, k),
                        'Declare it first in core.custom_field (entity, key, label, data_type).', 'extra.' || k);
    end if;
    continue when v = 'null'::jsonb;
    v_ok := case f.data_type
      when 'text'        then jsonb_typeof(v) = 'string'
      when 'number'      then jsonb_typeof(v) = 'number'
      when 'boolean'     then jsonb_typeof(v) = 'boolean'
      when 'date'        then jsonb_typeof(v) = 'string' and (v #>> '{}') ~ '^\d{4}-\d{2}-\d{2}$'
      when 'datetime'    then jsonb_typeof(v) = 'string' and (v #>> '{}') ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
      when 'select'      then jsonb_typeof(v) = 'string' and (f.options is null or f.options ? (v #>> '{}'))
      when 'multiselect' then jsonb_typeof(v) = 'array' and (f.options is null or not exists
                                (select 1 from jsonb_array_elements(v) e where jsonb_typeof(e) <> 'string' or not f.options ? (e #>> '{}')))
      when 'reference'   then jsonb_typeof(v) = 'number'
      else true end;
    if not v_ok then
      perform core.fail('invalid_custom_value', format('%s.extra.%s must be a %s', v_entity, k, f.data_type),
                        case when f.options is not null and f.data_type in ('select', 'multiselect') then 'Allowed values: ' || f.options::text end, 'extra.' || k);
    end if;
  end loop;
  select * into f from core.custom_field c where c.entity = v_entity and c.required and c.country_id is null and not new.extra ? c.key limit 1;
  if found then
    perform core.fail('missing_custom_field', format('%s.extra.%s is required', v_entity, f.key), null, 'extra.' || f.key);
  end if;
  return new;
end $$;
comment on function core.check_extra() is 'Trigger: every key of extra must be declared in core.custom_field for the table, with a value of the declared type.';

create function core.custom_field_indexed() returns trigger language plpgsql as $$
declare v_tbl regclass := to_regclass(new.entity);
begin
  -- the first custom field of a table gets a GIN index so that `contains` filters on extra use it
  if v_tbl is not null and not exists (select 1 from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
                                        where i.indrelid = v_tbl and a.attname = 'extra') then
    execute format('create index %I on %s using gin (extra jsonb_path_ops)', 'gin_' || replace(new.entity, '.', '_') || '_extra', v_tbl);
  end if;
  return new;
end $$;
create trigger custom_field_indexed after insert on core.custom_field for each row execute function core.custom_field_indexed();

create function core.promote_value() returns trigger language plpgsql as $$
-- trigger argument: the key being promoted. A row written while its table is being migrated moves the value itself.
begin
  if new.extra ? tg_argv[0] then
    new := jsonb_populate_record(new, jsonb_build_object(tg_argv[0], new.extra -> tg_argv[0]));
    new.extra := new.extra - tg_argv[0];
  end if;
  return new;
end $$;

create function core.custom_field_backfill(p_field_id bigint, p_batch int default 5000) returns int language plpgsql
set app.backfill = 'on' as $$
-- moves up to p_batch rows of a field being promoted; when none are left, finishes the promotion
declare f core.custom_field; v_tbl regclass; n int; v_done boolean;
begin
  select * into f from core.custom_field where id = p_field_id;
  if not found then return 0; end if;
  v_tbl := f.entity::regclass;
  perform core.trust_begin();   -- with app.backfill: no updated_at bump and no audit entry for a change of storage
  execute format('update %s set extra = extra where id in (select id from %s where extra ? %L limit %s)', v_tbl, v_tbl, f.key, p_batch);
  get diagnostics n = row_count;
  perform core.trust_end();
  execute format('select not exists (select 1 from %s where extra ? %L)', v_tbl, f.key) into v_done;
  if v_done then   -- nothing left: the column is the only home of the value
    execute format('drop trigger if exists %I on %s', 'ab_promote_' || f.key, v_tbl);
    delete from core.custom_field where id = f.id;
    update core.job set active = false where name = 'core.promote:' || f.entity || '.' || f.key;
  end if;
  return n;
end $$;
comment on function core.custom_field_backfill(bigint, integer) is 'Moves the next batch of values of a custom field being promoted into its column; run by the job core.custom_field_promote schedules.';

create function core.custom_field_promote(p_entity text, p_key text, p_batch int default 5000) returns jsonb language plpgsql
set app.action = 'on' set lock_timeout = '2s' as $$
declare f core.custom_field; v_tbl regclass := to_regclass(p_entity); v_type text; n bigint; v_left boolean;
begin
  perform core.require('core', 'admin');
  if not core.is_platform_admin() then
    raise exception using errcode = '42501', message = 'permission denied: a column is added for every company, so only a platform administrator promotes a custom field';
  end if;
  select * into f from core.custom_field where entity = p_entity and key = p_key;
  if not found or v_tbl is null then
    perform core.fail('not_found', format('no custom field %s on %s', p_key, p_entity));
  end if;
  if exists (select 1 from pg_attribute where attrelid = v_tbl and attname = p_key and not attisdropped) then
    perform core.fail('column_exists', format('%s already has a column %s', p_entity, p_key), 'Rename the custom field first.');
  end if;
  v_type := case f.data_type when 'number' then 'numeric' when 'boolean' then 'boolean' when 'date' then 'date' when 'datetime' then 'timestamptz'
                             when 'multiselect' then 'text[]' when 'reference' then 'bigint' when 'json' then 'jsonb' else 'text' end;
  -- a nullable column without default is a catalog change: the table lock is brief, and lock_timeout makes it give up
  -- rather than queue behind long transactions (which would hold up every other query on the table meanwhile)
  execute format('alter table %s add column %I %s', v_tbl, p_key, v_type);
  execute format('comment on column %s.%I is %L', v_tbl, p_key, f.label || coalesce('. ' || f.help, ''));
  execute format('create trigger %I before insert or update on %s for each row execute function core.promote_value(%L)', 'ab_promote_' || p_key, v_tbl, p_key);
  perform core.sync_field_grants(array[p_entity]);
  insert into core.setting (key, value) values ('schema_version', to_jsonb(clock_timestamp()::text))
  on conflict (key) do update set value = excluded.value;
  -- the first batch moves now; on a big table the rest moves in batches through a job, a transaction each
  n := core.custom_field_backfill(f.id, p_batch);
  v_left := exists (select 1 from core.custom_field where id = f.id);
  if v_left then
    perform core.trust_begin();   -- schema code may schedule a command; API callers may not (core.job_command_guard)
    insert into core.job (name, command, schedule, next_run_at)
    values ('core.promote:' || p_entity || '.' || p_key, format('select core.custom_field_backfill(%s, %s)', f.id, p_batch), interval '1 minute', now())
    on conflict (name) do update set command = excluded.command, active = true, next_run_at = now();
    perform core.trust_end();
  end if;
  perform core.emit('core.custom_field.promoted', 'core.custom_field', f.id, jsonb_build_object('entity', p_entity, 'column', p_key, 'type', v_type));
  return jsonb_build_object('entity', p_entity, 'column', p_key, 'type', v_type, 'rows_migrated', n, 'status', case when v_left then 'migrating' else 'done' end);
end $$;
comment on function core.custom_field_promote(text, text, integer) is '@action Turn a custom field into a real column of its table: the column is created with the matching type and values move out of extra — up to p_batch rows at once, the rest in batches by a job (status migrating; rows written meanwhile move by themselves). Use it when a custom field is filtered, sorted or joined on often. Platform administrators only (the column is every company''s); the API picks the new column up immediately.';

create function core.schema_version() returns text language sql stable security definer set search_path = core, pg_temp as
$$ select value #>> '{}' from core.setting where key = 'schema_version' $$;
comment on function core.schema_version() is 'Changes whenever the API surface changes at run time (a custom field promoted to a column), so gateways know to reload their catalog.';

-- ---------------------------------------------------------------------
-- Search, field permissions, visibility of linked rows
-- ---------------------------------------------------------------------
create function core.is_email(p text) returns boolean language sql immutable parallel safe as
$$ select p is null or p ~ '^[^@\s<>(),;:"\[\]]+@[^@\s<>(),;:"\[\]]+\.[^@\s<>(),;:"\[\].]+$' $$;
create function core.are_emails(p text[]) returns boolean language sql immutable parallel safe as
$$ select coalesce(bool_and(core.is_email(x)), true) from unnest(p) x $$;
comment on function core.is_email(text) is 'True for a plain e-mail address (name@domain.tld) or NULL. core.apply_conventions() adds a check using it to every citext column whose name contains "email".';

create function core.unaccent_immutable(text) returns text language sql immutable parallel safe strict as
$$ select public.unaccent('public.unaccent'::regdictionary, $1) $$;

create table core.search_field (
  entity   text not null,
  field    text not null,
  weight   text not null default 'B' check (weight in ('A','B','C','D')),
  position smallint not null default 10,
  primary key (entity, field)
);
comment on table core.search_field is 'Columns that feed the full-text search document of an entity, with their weight (A = most important). The column at the lowest position is the label shown in search results. core.apply_conventions() turns these rows into a generated search_vector column with a GIN index; change the rows and re-run it.';

create function core.search_query(p_text text) returns tsquery language sql immutable parallel safe as $$
  select case when count(*) = 0 then null else to_tsquery('simple', string_agg(quote_literal(t) || ':*', ' & ')) end
    from regexp_split_to_table(lower(core.unaccent_immutable(coalesce(p_text, ''))), '[^[:alnum:]]+') t
   where t <> ''
$$;
comment on function core.search_query(text) is 'Turns user input into a prefix-matching tsquery: "acme bru" matches "Acme Brussels".';

create table core.field_permission (
  role_id    bigint not null references core.role on delete cascade,
  entity     text not null,
  field      text not null,
  can_read   boolean not null default true,
  can_update boolean not null default true,
  primary key (role_id, entity, field)
);
comment on table core.field_permission is 'Restricts one column of one entity for a role (can_read / can_update false). A user is restricted only when every role giving them access to the entity''s domain restricts the field. Enforced by the API gateway (projection and write checks); row-level security stays the database''s job.';

create function core.field_restrictions() returns jsonb language sql stable security definer set search_path = core, pg_temp as $$
  with mine as (select g.role_id, g.domain, g.level from core.user_role ur join core.role_grant g using (role_id) where ur.user_id = core.uid()),
  rules as (select distinct fp.entity, fp.field from core.field_permission fp join core.user_role ur using (role_id) where ur.user_id = core.uid()),
  judged as (
    select r.entity, r.field,
           not exists (select 1 from mine m where m.domain in (split_part(r.entity, '.', 1), '*')
                          and not exists (select 1 from core.field_permission fp where fp.role_id = m.role_id and fp.entity = r.entity and fp.field = r.field and not fp.can_read)) as hidden,
           not exists (select 1 from mine m where m.domain in (split_part(r.entity, '.', 1), '*') and m.level <> 'read'
                          and not exists (select 1 from core.field_permission fp where fp.role_id = m.role_id and fp.entity = r.entity and fp.field = r.field
                                             and not (fp.can_update and fp.can_read))) as readonly
      from rules r
  )
  select coalesce(jsonb_object_agg(entity, jsonb_build_object('hidden', h, 'readonly', ro)), '{}')
    from (select entity, coalesce(jsonb_agg(field) filter (where hidden), '[]') h, coalesce(jsonb_agg(field) filter (where readonly or hidden), '[]') ro
            from judged where hidden or readonly group by entity) x
   where (select kind from core.app_user where id = core.uid()) <> 'system'
$$;
comment on function core.field_restrictions() is 'Fields the current user may not read (hidden) or change (readonly), per entity, from core.field_permission.';

create function core.can_see(p_entity text, p_id bigint) returns boolean language plpgsql stable as $$
declare v boolean;
begin
  if p_entity is null or p_id is null then return true; end if;
  -- runs as the caller: the target table's own row-level security decides
  execute format('select exists (select 1 from %s where id = $1)', p_entity::regclass) into v using p_id;
  return v;
exception when undefined_column or undefined_table or invalid_text_representation then
  return false;
end $$;
comment on function core.can_see(text, bigint) is 'True when the current user may see the row p_entity/p_id. Messages, attachments, tags, activities, audit entries and events attached to a row are visible only through it. core.apply_conventions() replaces this body with one static branch per table.';

create table core.translation (
  entity    text not null,
  entity_id bigint not null,
  field     text not null,
  lang      text not null,
  value     text not null,
  primary key (entity, entity_id, field, lang)
);
comment on table core.translation is 'Translated value of a text column for one row and language; the base column holds the default language.';

create function core.t(p_entity text, p_id bigint, p_field text, p_default text, p_lang text default current_setting('app.lang', true))
returns text language sql stable as $$
  select coalesce((select value from core.translation
                    where entity = p_entity and entity_id = p_id and field = p_field and lang = p_lang), p_default)
$$;

-- ---------------------------------------------------------------------
-- Attachments, audit log, events, jobs, automation
-- ---------------------------------------------------------------------
create table core.attachment (
  like core._base including all,
  entity      text,
  entity_id   bigint,
  field       text,
  name        text not null,
  mime_type   text not null default 'application/octet-stream',
  size_bytes  bigint,
  sha256      text,
  storage_url text,
  storage_key text,
  content     bytea,
  is_public   boolean not null default false,
  access_token text,
  sequence    int not null default 10,
  alt_text    text,
  company_id  bigint references core.company default core.company_id()
);
comment on table core.attachment is 'A file, stored inline or in object storage, optionally attached to any row. field names a logical slot such as image or signature; core.attachment_slot holds the rules of each slot (types, size, count, public).';
comment on column core.attachment.company_id is 'Company whose file it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.attachment.content is 'Inline bytes, when the server keeps files in the database; upload/download through the dedicated endpoints (PUT and GET /core/attachments/{id}/content). NULL with no storage_key = created, content not uploaded yet.';
comment on column core.attachment.storage_key is 'Key of the object in the server''s object storage (Cloudflare R2 or another S3-compatible store), set by the upload endpoint (server set).';
comment on column core.attachment.storage_url is 'Public address of the file: set by the upload endpoint for public files when the server has a public bucket, or a link to a file stored elsewhere.';
comment on column core.attachment.is_public is 'Anyone may fetch the file without signing in (product images on the online shop). Defaults from the slot; fixed once the content is uploaded.';
comment on column core.attachment.sequence is 'Order within its record and slot: the lowest comes first (a product''s main image). core.attachments_reorder sets it.';
comment on column core.attachment.access_token is 'Secret that opens the file without signing in; never returned by the API.';
comment on column core.attachment.alt_text is 'Text alternative for an image, read aloud by screen readers and shown when the image cannot load.';
create index on core.attachment (entity, entity_id);

create table core.audit_log (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  user_id    bigint default core.uid(),
  entity     text not null,
  entity_id  bigint not null,
  operation  text not null check (operation in ('insert','update','delete')),
  changes    jsonb not null,
  company_id bigint,
  txid       bigint default txid_current(),
  cause      text default nullif(current_setting('app.cause', true), ''),
  credential_id bigint default core.credential_id(),
  principal_id bigint default core.principal_id()
);
comment on table core.audit_log is 'Append-only field-level change history written by triggers on tables flagged "audited". changes = {column: [old, new]}. Nobody writes it through the API; only core.purge_activity removes entries, once they are older than the retention period. | flags: append-only';
comment on column core.audit_log.company_id is 'Company of the changed row (the company itself for core.company), so the history is filtered by company like the rows it describes and leaves with a purged company.';
create index on core.audit_log (entity, entity_id, at desc);
create index on core.audit_log (company_id, id);
create index on core.audit_log (txid);
comment on column core.audit_log.txid is 'The database transaction the change was made in: every event and audit entry of one action shares it (what happened together).';
comment on column core.audit_log.credential_id is 'API key the change was made with (core.credential; the id stays here after the key is deleted). Empty for jobs and the database''s own maintenance.';
comment on column core.audit_log.principal_id is 'When user_id is an agent, the person who answered for it at the time (core.app_user.principal_id): the agent drafted, this person is accountable.';
comment on column core.audit_log.cause is 'Why it happened: the API action (sales.order_confirm), the direct write (POST /sales/sales_orders), the job (job:core.purge_trash) or the virtual team step (team:confirm) of the request; empty for the database''s own maintenance.';

create function core.audit() returns trigger language plpgsql security definer set search_path = core, pg_temp as $$
-- trigger arguments: columns never to log (secrets and [no-audit] columns, set by core.apply_conventions)
declare v_changes jsonb; v_entity text := tg_table_schema || '.' || tg_table_name; v_restricted text[]; v_hidden jsonb;
        v_skip text[] := coalesce(tg_argv::text[], '{}') || array['updated_at','updated_by','password_hash','content','search_vector'];
        v_row jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end);
        v_company bigint := case when v_entity = 'core.company' then (v_row->>'id')::bigint else (v_row->>'company_id')::bigint end;
begin
  -- rows without a company take the one they belong to: a run step its run's, a company's own party that company
  if v_company is null and v_entity = 'core.workflow_step_run' then
    v_company := (select company_id from core.workflow_run where id = (v_row->>'run_id')::bigint);
  elsif v_company is null and v_entity = 'core.workflow_step' then
    v_company := (select company_id from core.workflow where id = (v_row->>'workflow_id')::bigint);
  elsif v_company is null and v_entity = 'core.party' then   -- a company's own legal entity
    v_company := (select id from core.company where party_id = (v_row->>'id')::bigint);
  end if;
  if tg_op = 'UPDATE' and coalesce(current_setting('app.backfill', true), '') = 'on' and core.is_trusted() then return new; end if;
  if tg_op = 'INSERT' then
    insert into core.audit_log (entity, entity_id, operation, changes, company_id) values (v_entity, new.id, 'insert', '{}', v_company);
    return new;
  elsif tg_op = 'DELETE' then
    v_changes := to_jsonb(old) - v_skip;
  else
    select jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value)) into v_changes
      from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) o using (key)
     where n.value is distinct from o.value
       and n.key <> all (v_skip);
    if v_changes is null then return new; end if;
  end if;
  -- fields some role may not read go in an entry of their own: core.audit_readable hides that entry from those
  -- readers and leaves them the rest of the change
  select array_agg(field) into v_restricted from core.field_permission where entity = v_entity and not can_read and v_changes ? field;
  if v_restricted is not null then
    v_hidden := (select jsonb_object_agg(key, value) from jsonb_each(v_changes) where key = any(v_restricted));
    v_changes := v_changes - v_restricted;
    insert into core.audit_log (entity, entity_id, operation, changes, company_id)
    values (v_entity, (v_row->>'id')::bigint, lower(tg_op), v_hidden, v_company);
  end if;
  if v_changes <> '{}' or tg_op = 'DELETE' then
    insert into core.audit_log (entity, entity_id, operation, changes, company_id) values (v_entity, (v_row->>'id')::bigint, lower(tg_op), v_changes, v_company);
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create function core.audit_readable(p_entity text, p_changes jsonb) returns boolean language sql stable as $$
  select not exists (select 1 from jsonb_object_keys(p_changes) k
                       join pg_attribute a on a.attrelid = to_regclass(p_entity) and a.attname = k and a.attnum > 0 and not a.attisdropped
                      where not has_column_privilege(a.attrelid, a.attnum, 'SELECT'))
$$;
comment on function core.audit_readable(text, jsonb) is 'Internal: whether the current database role may read every field an audit entry records (the read policy of core.audit_log), so a record''s history never shows a value its fields hide from the reader.';

create function core.audit_log_guard() returns trigger language plpgsql as $$
begin
  if core.is_maintenance() or coalesce(current_setting('app.activity_purge', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  perform core.fail('audit_log_append_only', 'audit entries are never changed or deleted',
                    'Entries leave only through core.purge_activity, after the activity_retention_days setting.');
end $$;
create trigger audit_log_guard before update or delete on core.audit_log for each row execute function core.audit_log_guard();

create table core.event (
  id          bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  topic       text not null,
  entity      text not null,
  entity_id   bigint not null,
  company_id  bigint,
  user_id     bigint default core.uid(),
  payload     jsonb not null default '{}',
  txid        bigint default txid_current(),
  cause       text default nullif(current_setting('app.cause', true), '')
);
comment on table core.event is 'Transactional outbox of business events (topic = domain.entity.verb, e.g. sales.sales_order.confirmed). Agents poll it or subscribe through webhooks; also NOTIFYed on channel erp_event.';
create index on core.event (topic, id);
create index on core.event (entity, entity_id);
create index on core.event (company_id, id);
create index on core.event (txid);
comment on column core.event.txid is 'The database transaction it was emitted in, shared with the audit entries and other events of the same action.';
comment on column core.event.cause is 'Why it happened: the API action, direct write, job or virtual team step of the request (see core.audit_log.cause).';

create table core.hook (
  topic    text not null,
  handler  text not null,
  sequence int not null default 10,
  primary key (topic, handler)
);
comment on table core.hook is 'In-database subscribers: when an event with this topic is emitted, handler(entity_id bigint, payload jsonb) runs in the same transaction. This is how domains react to each other without hard dependencies (e.g. project creates tasks when a sales order is confirmed).';

create function core.emit(p_topic text, p_entity text, p_entity_id bigint, p_payload jsonb default '{}', p_company_id bigint default null)
returns void language plpgsql security definer set search_path = core, pg_temp as $$
declare v_id bigint; h record;
begin
  insert into core.event (topic, entity, entity_id, payload, company_id)
  values (p_topic, p_entity, p_entity_id, p_payload, coalesce(p_company_id, core.company_id())) returning id into v_id;
  -- hooks act on behalf of the action that emitted the event, which has checked its caller
  for h in select handler from core.hook where topic = p_topic order by sequence, handler loop
    perform core.trust_begin();
    execute format('select %s($1, $2)', h.handler::regproc) using p_entity_id, p_payload;
    perform core.trust_end();
  end loop;
  -- webhooks get the event in this same transaction (sql/33_operations.sql): delivered if and only if it commits
  if to_regproc('core.webhook_enqueue') is not null then
    perform core.webhook_enqueue(v_id, p_topic, coalesce(p_company_id, core.company_id()));
  end if;
  -- workflows start and advance on events (sql/19_workflow.sql); resolved at run time so this file loads on its own
  if to_regproc('core.workflow_on_event') is not null then
    perform core.trust_begin();
    execute 'select core.workflow_on_event($1, $2, $3, $4, $5)' using p_topic, p_entity, p_entity_id, p_payload, coalesce(p_company_id, core.company_id());
    perform core.trust_end();
  end if;
  perform pg_notify('erp_event', json_build_object('id', v_id, 'topic', p_topic, 'entity', p_entity, 'entity_id', p_entity_id)::text);
end $$;
comment on function core.emit(text, text, bigint, jsonb, bigint) is 'Record a business event in the outbox, queue it for matching webhooks, run in-database hooks and workflows, and NOTIFY listeners.';

-- ---------------------------------------------------------------------
-- Notifications: which business events pop up for whom
-- ---------------------------------------------------------------------
create table core.notification_rule (
  like core._base including all,
  role_id       bigint not null references core.role on delete cascade,
  topic_pattern text not null,
  active        boolean not null default true,
  unique (role_id, topic_pattern)
);
comment on table core.notification_rule is 'Business events shown as notifications to the holders of a role: topic_pattern is matched with SQL LIKE (sales.sales_order.confirmed, or sales.% for a whole domain), like webhooks. Each person can mute a kind for themselves (core.notification_mute); core.notifications_since returns what the current user is notified of.';
comment on column core.notification_rule.topic_pattern is 'Event topics this rule covers, as an SQL LIKE pattern: an exact topic (accounting.payment.posted) or a prefix with % (hr.%).';

create function core.notification_patterns() returns text[] language sql stable security definer set search_path = core, pg_temp as $$
  select coalesce(array_agg(distinct n.topic_pattern), '{}')
    from core.user_role ur join core.notification_rule n on n.role_id = ur.role_id and n.active
   where ur.user_id = core.uid()
$$;
comment on function core.notification_patterns() is 'Topic patterns the current user is notified of through their roles (before their own mutes).';

create function core.notifications_since(p_after_id bigint default null, p_limit int default 20) returns jsonb language plpgsql stable as $$
declare v_patterns text[] := core.notification_patterns();
        v_muted text[] := coalesce((select array(select jsonb_array_elements_text(preferences #> '{notifications,muted}')) from core.app_user where id = core.uid()), '{}');
        v_cursor bigint := coalesce(p_after_id, 0); v_rows jsonb;
begin
  if core.uid() is null then perform core.fail('unauthorized', 'sign in first'); end if;
  if p_after_id is null then   -- the first call starts the cursor now: nothing from the past pops up
    return jsonb_build_object('cursor', coalesce((select max(id) from core.event), 0), 'events', '[]'::jsonb, 'patterns', to_jsonb(v_patterns), 'muted', to_jsonb(v_muted));
  end if;
  select coalesce(jsonb_agg(to_jsonb(e) order by e.id), '[]'), coalesce(max(e.id), v_cursor) into v_rows, v_cursor
    from (select id, occurred_at, topic, entity, entity_id, company_id, user_id, payload from core.event e
           where e.id > p_after_id
             and exists (select 1 from unnest(v_patterns) p where e.topic like p)
             and not exists (select 1 from unnest(v_muted) m where e.topic like m)
             and e.user_id is distinct from core.uid()   -- what you did yourself is not news to you
           order by e.id limit least(greatest(coalesce(p_limit, 20), 1), 100)) e;
  -- past the rows this user may not see too, so they are not scanned again on the next call
  if jsonb_array_length(v_rows) = 0 then v_cursor := greatest(v_cursor, coalesce((select max(id) from core.event), v_cursor)); end if;
  return jsonb_build_object('cursor', v_cursor, 'events', v_rows, 'patterns', to_jsonb(v_patterns), 'muted', to_jsonb(v_muted));
end $$;
comment on function core.notifications_since(bigint, int) is '@action Read-only. The business events the current user is notified of, after an event id: those of records they may see whose topic matches a rule of one of their roles (core.notification_rule), that they have not muted and that someone else caused. Without p_after_id it returns no events and a cursor at the latest event, so a client starts from now. Poll it with the returned cursor.';

create function core.notification_mute(p_topic text, p_muted boolean default true) returns jsonb language plpgsql set app.action = 'on' as $$
declare v_muted jsonb;
begin
  if core.uid() is null then perform core.fail('unauthorized', 'sign in first'); end if;
  p_topic := nullif(btrim(p_topic), '');
  if p_topic is null or p_topic !~ '^[a-z_%.]+$' then
    perform core.fail('invalid_topic', 'give an event topic or pattern, e.g. sales.sales_order.confirmed or sales.%', null, 'p_topic');
  end if;
  select coalesce(jsonb_agg(m) filter (where m <> p_topic), '[]') into v_muted
    from jsonb_array_elements_text(coalesce((select preferences #> '{notifications,muted}' from core.app_user where id = core.uid()), '[]')) m;
  if p_muted then v_muted := v_muted || to_jsonb(p_topic); end if;
  update core.app_user set preferences = jsonb_set(coalesce(preferences, '{}') || jsonb_build_object('notifications', coalesce(preferences->'notifications', '{}')),
                                                   '{notifications,muted}', v_muted)
   where id = core.uid();
  return jsonb_build_object('muted', v_muted);
end $$;
comment on function core.notification_mute(text, boolean) is '@action Stop (or, with p_muted false, resume) notifications of one event topic or pattern for yourself only. Your roles'' rules stay as they are; the list is in your preferences (notifications.muted).';

create function core.purge_activity() returns jsonb language plpgsql set app.activity_purge = 'on' as $$
declare v_days int := coalesce((select (value #>> '{}')::int from core.setting where key = 'activity_retention_days'), 0); v_events bigint; v_audit bigint;
begin
  perform core.require('core', 'admin');
  if v_days <= 0 then return jsonb_build_object('retention_days', 0, 'events', 0, 'audit_logs', 0); end if;
  v_days := greatest(v_days, 365);   -- history is kept at least a year, whatever the setting says
  delete from core.event where occurred_at < now() - make_interval(days => v_days);
  get diagnostics v_events = row_count;
  delete from core.audit_log where at < now() - make_interval(days => v_days);
  get diagnostics v_audit = row_count;
  return jsonb_build_object('retention_days', v_days, 'events', v_events, 'audit_logs', v_audit);
end $$;
comment on function core.purge_activity() is 'Deletes business events and audit entries older than the activity_retention_days setting, at least 365 days (0 or unset: keep everything). Run daily by core.job core.purge_activity.';

create table core.webhook (
  like core._base including all,
  name        text not null,
  topic_pattern text not null,
  url         text not null,
  secret      text,
  headers     jsonb not null default '{}',
  last_event_id bigint not null default 0,
  failure_count int not null default 0,
  active      boolean not null default true,
  company_id  bigint references core.company default core.company_id()
);
comment on table core.webhook is 'Subscription delivering core.event rows whose topic matches topic_pattern (SQL LIKE) to an HTTP endpoint, signed with secret. Each event is queued for each matching webhook in the transaction that emits it (core.webhook_delivery) and sent by the worker (server/worker.py), retried with backoff until it succeeds or is dead.';
comment on column core.webhook.secret is 'Key of the HMAC-SHA256 signature sent with every delivery (header X-Sorlean-Signature); write-only, never returned by the API.';
comment on column core.webhook.last_event_id is 'Highest event id delivered so far; deliveries move it forward.';
comment on column core.webhook.failure_count is 'Failed delivery attempts since the last success; a success sets it back to 0.';
comment on column core.webhook.company_id is 'The company whose events it receives. Set to the request''s company when left empty: only the schema owner registers a webhook for every company.';

create function core.webhook_company() returns trigger language plpgsql as $$
begin
  if new.company_id is null and not core.is_maintenance() then new.company_id := core.company_id(); end if;
  return new;
end $$;
create trigger webhook_company before insert or update of company_id on core.webhook for each row execute function core.webhook_company();

create table core.automation (
  like core._base including all,
  name          text not null,
  topic_pattern text not null,
  condition     jsonb,
  action        text not null check (action in ('call_function','create_activity','send_template','webhook','update_record')),
  config        jsonb not null default '{}',
  active        boolean not null default true
);
comment on table core.automation is 'Rule "when an event matching topic_pattern occurs (and condition holds on the payload), run action".';

create table core.job (
  like core._base including all,
  name        text not null unique,
  command     text not null,
  schedule    interval,
  next_run_at timestamptz not null default now(),
  last_run_at timestamptz,
  last_status text check (last_status in ('ok','failed')),
  last_error  text,
  active      boolean not null default true
);
comment on table core.job is 'Scheduled SQL command (usually a function call), run by core.run_due_jobs() from pg_cron or any external ticker. The command is fixed: only the schema owner (the SQL files, definer functions such as core.custom_field_promote, an operator in psql) may set it; API callers can pause a job or move next_run_at, never change what it runs.';

-- A job's command runs with the privileges of whoever calls run_due_jobs (an owner session on hosted installs), so it must
-- never be writable through the API: an administrator could otherwise schedule any SQL. Commands come from the SQL files
-- (a maintenance session: an owner with no app user set, psql included) or from schema code inside a trust bracket.
create function core.job_command_guard() returns trigger language plpgsql as $$
begin
  if (tg_op = 'INSERT' or new.command is distinct from old.command)
     and not core.is_maintenance() and not core.is_trusted() then
    perform core.fail('job_command_fixed', 'a job''s command cannot be set through the API',
                      'Pause the job (active) or move next_run_at instead; commands are defined in the schema.', 'command');
  end if;
  return new;
end $$;
create trigger job_command_guard before insert or update on core.job for each row execute function core.job_command_guard();

create function core.run_due_jobs() returns int language plpgsql as $$
declare j core.job; n int := 0;
begin
  perform core.require('core', 'admin');
  for j in select * from core.job where active and next_run_at <= now() order by next_run_at for update skip locked loop
    begin
      perform set_config('app.cause', 'job:' || j.name, true);   -- what the job changes says it was this job
      execute j.command;
      update core.job set last_run_at = now(), last_status = 'ok', last_error = null,
             next_run_at = case when schedule is null then 'infinity' else now() + schedule end where id = j.id;
    exception when others then
      update core.job set last_run_at = now(), last_status = 'failed', last_error = sqlerrm,
             next_run_at = now() + coalesce(schedule, interval '1 hour') where id = j.id;
    end;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function core.run_due_jobs() is 'Runs every active job whose next_run_at has passed. Returns the number of jobs run.';

create table core.idempotency_key (
  key        text primary key,
  user_id    bigint,
  operation  text not null,
  request_hash text,
  response   jsonb,
  created_at timestamptz not null default now()
);
comment on table core.idempotency_key is 'Stored responses of mutating API calls keyed by the Idempotency-Key header so agents can retry safely. The key is claimed before the work runs, so concurrent retries wait for the first and get its response.';

-- ---------------------------------------------------------------------
-- Soft delete (tables with a deleted_at column)
-- ---------------------------------------------------------------------
create function core.soft_delete() returns trigger language plpgsql as $$
begin
  -- cascades from a parent, maintenance sessions and purges delete for real
  if pg_trigger_depth() > 1 or core.is_maintenance() then return old; end if;
  if coalesce(current_setting('app.hard_delete', true), '') = 'on' then
    if old.deleted_at is null then
      perform core.fail('not_in_trash', format('%s.%s %s must be moved to the trash first', tg_table_schema, tg_table_name, old.id),
                        'Delete it once (it goes to the trash), then delete it permanently.');
    end if;
    return old;
  end if;
  if old.deleted_at is null then
    execute format('update %I.%I set deleted_at = now() where id = $1', tg_table_schema, tg_table_name) using old.id;
  end if;
  return null;
end $$;
comment on function core.soft_delete() is 'Trigger: DELETE on a table with deleted_at moves the row to the trash instead; with app.hard_delete = on it deletes a trashed row for good.';

create function core.record_restore(p_entity text, p_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare v_tbl regclass := to_regclass(p_entity);
begin
  if v_tbl is null or not exists (select 1 from pg_attribute where attrelid = v_tbl and attname = 'deleted_at' and not attisdropped) then
    perform core.fail('no_trash', format('%s has no trash', p_entity));
  end if;
  perform core.require_row(p_entity, p_id, 'write');
  execute format('update %s set deleted_at = null where id = $1 and deleted_at is not null', v_tbl) using p_id;
  perform core.emit(p_entity || '.restored', p_entity, p_id);
end $$;
comment on function core.record_restore(text, bigint) is '@action Take a row out of the trash. Rows of tables with a deleted_at column go to the trash when deleted and are purged after the trash_retention_days setting (default 30).';

create function core.purge_trash() returns int language plpgsql as $$
declare t record; r record; n int := 0;
        v_days int := coalesce((select (value #>> '{}')::int from core.setting where key = 'trash_retention_days'), 30);
begin
  perform core.require('core', 'admin');
  perform set_config('app.hard_delete', 'on', true);
  for t in select c.oid::regclass as tbl from pg_attribute a join pg_class c on c.oid = a.attrelid
            where a.attname = 'deleted_at' and c.relkind = 'r' and not a.attisdropped loop
    for r in execute format('select id from %s where deleted_at < now() - make_interval(days => $1)', t.tbl) using v_days loop
      begin
        execute format('delete from %s where id = $1', t.tbl) using r.id;
        n := n + 1;
      exception when foreign_key_violation then null;  -- still referenced: stays in the trash
      end;
    end loop;
  end loop;
  perform set_config('app.hard_delete', '', true);
  return n;
end $$;
create function core.hard_delete_mode(p_on boolean) returns void language sql as $$
  select set_config('app.hard_delete', case when p_on then 'on' else '' end, true)
$$;
comment on function core.hard_delete_mode(boolean) is 'Gateway use (DELETE ?permanent=true): lets the next deletes in this transaction remove trashed rows for good instead of being refused. The deletes themselves still run under the caller''s policies; the setting is transaction-local.';

comment on function core.purge_trash() is 'Permanently deletes trashed rows older than the trash_retention_days setting (default 30). Rows still referenced elsewhere stay in the trash. Returns the number purged.';

-- ---------------------------------------------------------------------
-- Units of measure
-- ---------------------------------------------------------------------
create table core.unit (
  like core._base including all,
  name       text not null unique,
  reference_unit_id bigint references core.unit,
  factor     numeric not null default 1 check (factor > 0),
  rounding   numeric not null default 0.01 check (rounding > 0),
  active     boolean not null default true
);
comment on table core.unit is 'Unit of measure or packaging. 1 of this unit = factor x reference unit; units convert when they share the same root.';
comment on column core.unit.factor is 'How many reference units one of this unit contains (root units have factor 1 and no reference).';

create function core.unit_root(p_unit_id bigint, out root_id bigint, out root_factor numeric) language sql stable as $$
  with recursive up as (
    select id, reference_unit_id, factor from core.unit where id = p_unit_id
    union all
    select u.id, u.reference_unit_id, up.factor * u.factor from core.unit u join up on u.id = up.reference_unit_id
  ) select id, factor from up where reference_unit_id is null
$$;

create function core.unit_convert(p_qty numeric, p_from bigint, p_to bigint) returns numeric language plpgsql stable as $$
declare f record; t record;
begin
  if p_from = p_to or p_from is null or p_to is null then return p_qty; end if;
  select * into f from core.unit_root(p_from);
  select * into t from core.unit_root(p_to);
  if f.root_id <> t.root_id then
    perform core.fail('unit_incompatible', format('units %s and %s cannot be converted', p_from, p_to));
  end if;
  return p_qty * f.root_factor / t.root_factor;
end $$;
comment on function core.unit_convert(numeric, bigint, bigint) is 'Converts a quantity between two compatible units.';

-- ---------------------------------------------------------------------
-- Currency helpers
-- ---------------------------------------------------------------------
create table core.currency_rate (
  like core._base including all,
  currency_id bigint not null references core.currency on delete cascade,
  company_id  bigint references core.company on delete cascade,
  valid_from  date not null,
  rate        numeric not null check (rate > 0),
  unique nulls not distinct (currency_id, company_id, valid_from)
);
comment on table core.currency_rate is 'Exchange rate: units of currency per 1 unit of the company currency, valid from a date.';

create function core.rate(p_currency_id bigint, p_company_id bigint, p_date date default current_date) returns numeric language sql stable as $$
  select coalesce((select rate from core.currency_rate
                    where currency_id = p_currency_id and (company_id = p_company_id or company_id is null) and valid_from <= p_date
                    order by valid_from desc, company_id nulls last limit 1), 1)
$$;

create function core.round_cur(p_amount numeric, p_currency_id bigint) returns numeric language sql stable as
$$ select round(p_amount, (select decimals from core.currency where id = p_currency_id)) $$;

create function core.convert(p_amount numeric, p_from bigint, p_to bigint, p_company_id bigint, p_date date default current_date)
returns numeric language sql stable as $$
  select case when p_from = p_to then p_amount
              else core.round_cur(p_amount * core.rate(p_to, p_company_id, p_date) / core.rate(p_from, p_company_id, p_date), p_to) end
$$;
comment on function core.convert(numeric, bigint, bigint, bigint, date) is 'Converts an amount between currencies at the rate valid on a date, rounded to the target currency.';

-- ---------------------------------------------------------------------
-- Working time
-- ---------------------------------------------------------------------
create table core.work_calendar (
  like core._base including all,
  name          text not null,
  company_id    bigint references core.company default core.company_id(),
  tz            text not null default 'UTC',
  hours_per_day numeric not null default 8,
  flexible      boolean not null default false,
  active        boolean not null default true
);
comment on table core.work_calendar is 'Working schedule (weekly pattern) used for employees, work centres and lead-time maths.';
comment on column core.work_calendar.company_id is 'Company whose calendar it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table core.work_calendar_slot (
  like core._base including all,
  calendar_id bigint not null references core.work_calendar on delete cascade,
  weekday     smallint not null check (weekday between 1 and 7),
  from_time   time not null,
  to_time     time not null,
  week_parity smallint check (week_parity in (0,1)),
  check (to_time > from_time)
);
comment on table core.work_calendar_slot is 'One working interval of a calendar on an ISO weekday (1 = Monday).';

create table core.resource (
  like core._base including all,
  name        text not null,
  kind        text not null default 'human' check (kind in ('human','material')),
  calendar_id bigint references core.work_calendar,
  user_id     bigint references core.app_user,
  company_id  bigint references core.company default core.company_id(),
  efficiency  numeric not null default 100,
  active      boolean not null default true
);
comment on table core.resource is 'Something schedulable: a person or a machine.';
comment on column core.resource.company_id is 'Company whose resource it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table core.time_off (
  like core._base including all,
  calendar_id bigint references core.work_calendar on delete cascade,
  resource_id bigint references core.resource on delete cascade,
  company_id  bigint references core.company default core.company_id(),
  name        text,
  kind        text not null default 'leave' check (kind in ('leave','public_holiday','other')),
  period      tstzrange not null
);
comment on table core.time_off is 'Non-working period: public holiday (resource_id NULL) or absence of one resource.';
comment on column core.time_off.company_id is 'Company the period applies to (default: the request''s company); NULL = every company, kept by platform administrators.';
create index on core.time_off using gist (period);

create function core.work_hours(p_calendar_id bigint, p_from timestamptz, p_to timestamptz, p_resource_id bigint default null)
returns numeric language sql stable as $$
  with cal as (select tz from core.work_calendar where id = p_calendar_id),
  days as (select d::date as day from cal, generate_series((p_from at time zone cal.tz)::date, (p_to at time zone cal.tz)::date, interval '1 day') d),
  slots as (
    select tstzrange((day + s.from_time) at time zone cal.tz, (day + s.to_time) at time zone cal.tz) * tstzrange(p_from, p_to) as r
      from days, cal, core.work_calendar_slot s
     where s.calendar_id = p_calendar_id and s.weekday = extract(isodow from day)
       and (s.week_parity is null or s.week_parity = (extract(week from day)::int % 2))
  )
  select coalesce(sum(extract(epoch from upper(r) - lower(r)) / 3600.0
         - coalesce((select sum(extract(epoch from upper(o.period * r) - lower(o.period * r)) / 3600.0)
                       from core.time_off o
                      where o.period && r and (o.calendar_id = p_calendar_id or o.calendar_id is null)
                        and (o.resource_id is null or o.resource_id = p_resource_id)), 0)), 0)::numeric
    from slots where not isempty(r)
$$;
comment on function core.work_hours(bigint, timestamptz, timestamptz, bigint) is 'Working hours between two instants according to a calendar, minus public holidays and the resource''s own absences.';

-- ---------------------------------------------------------------------
-- Misc kernel tables
-- ---------------------------------------------------------------------
create table core.bank (
  like core._base including all,
  name text not null,
  bic  text,
  country_id bigint references core.country
);
comment on table core.bank is 'Financial institution.';

create table core.party_bank_account (
  like core._base including all,
  party_id  bigint not null references core.party on delete cascade,
  bank_id     bigint references core.bank,
  account_number text not null,
  holder_name text,
  currency_id bigint references core.currency,
  company_id  bigint references core.company,
  trusted     boolean not null default false,
  active      boolean not null default true,
  unique (account_number, party_id)
);
comment on table core.party_bank_account is 'Bank account (IBAN or local number) of a party or of the company itself. | flags: audited';
comment on column core.party_bank_account.trusted is '[action-only] Confirmed by a second person (core.party_bank_account_trust): a credit transfer only pays a confirmed account. Changing the account number, bank or party clears it.';

create table core.report_template (
  like core._base including all,
  code     text not null unique,
  name     text not null,
  entity   text not null,
  engine   text not null default 'html' check (engine in ('html','typst','xlsx','zpl')),
  body     text not null,
  paper    jsonb not null default '{"format":"A4","orientation":"portrait"}',
  company_id bigint references core.company
);
comment on table core.report_template is 'Printable document template (invoice, delivery slip, label ...) rendered by the API layer.';

create table core.saved_filter (
  like core._base including all,
  user_id bigint references core.app_user on delete cascade,
  entity  text not null,
  name    text not null,
  query   jsonb not null,
  is_default boolean not null default false
);
comment on table core.saved_filter is 'A named list query (filter/sort/fields) for an entity, private or shared (user_id NULL). Also stores dashboards definitions.';

create table core.device (
  like core._base including all,
  name text not null,
  kind text not null check (kind in ('printer','scale','scanner','display','payment_terminal','camera','iot_box','other')),
  identifier text,
  connection jsonb not null default '{}',
  company_id bigint references core.company,
  active boolean not null default true
);
comment on table core.device is 'Peripheral hardware reachable by the application.';

create table core.certificate (
  like core._base including all,
  name text not null,
  company_id bigint references core.company,
  kind text not null default 'certificate' check (kind in ('certificate','private_key','public_key')),
  pem  text not null,
  password_secret text,
  valid_from timestamptz,
  valid_to   timestamptz,
  serial_number text
);
comment on table core.certificate is 'X.509 certificates and keys used for e-invoicing and signatures.';
comment on column core.certificate.pem is 'PEM content; private keys are never returned by the API.';
