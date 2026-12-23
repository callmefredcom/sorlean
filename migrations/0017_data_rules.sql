-- Tenancy and security of shared and administrative data (tests/23_users.sql, 11_workflow.sql, 30_activity_notifications.sql,
-- 21_web_marketing.sql, 10_platform.sql):
--   * core.is_platform_admin(): a core administrator working in every active company (or maintenance, or a trusted call).
--     Rows every company shares are theirs to write: roles, grants, field permissions (now admin-written), hooks, rls rules,
--     global settings, custom fields, reference data, notification rules, and administrators' rows with no company.
--     core.custom_field_promote is theirs too; core.company_open, called through the API, links them to the new company.
--   * core.user_company is written within the caller's companies only; core.company within them (or by a platform administrator).
--   * API keys: core.api_key_create and core.credential reads and writes cover the people of the caller's companies only
--     (core.user_manageable); accounting.load_pack acts on the caller's companies only.
--   * core.audit_log is append-only (flag): no insert, update or delete for the API roles, and a trigger refuses changes outside
--     core.purge_activity and maintenance; core.purge_activity keeps at least 365 days.
--   * Raw SQL workflow conditions run read-only as the role erp_condition (the API's rights) for the current user (or the
--     workflow's owner) within the workflow's company; their errors give a SQLSTATE, not a value. core.workflow_eval takes the
--     workflow id: the old signature is dropped.
--   * Approvals: whoever started the run or created or owns the record cannot approve it; the demo seeds its runs accordingly.
--   * Direct writes cannot remove one's own administrator role or deactivate oneself (core.own_access_guard).
--   * web.page and web.visitor get company_id (from their site); marketing.contact gets company_id and is unique per company;
--     web.page.password_hash, web.visitor.token, web.survey.access_token, web.survey_response.token and
--     core.attachment.access_token are no longer granted to the API (web.survey_invite / web.survey_link hand them over).
--   * core.app_user: kind is fixed at creation (never system) and party_id must be a contact the writer sees, for the API roles.
--   * core.llm_call is append-only. Stages, lookups, units, banks, search fields, the blocklist, activity types, aliases,
--     chatbot steps are written by platform administrators; tags and exchange rates belong to a company
--     (shared rows: platform administrators); idempotency keys and saved filters are their user's; deliveries are read
--     and written through their message. Existing tags stay shared (company NULL).
--   * core.report_company answers for the companies of the request only.
-- Data: page and visitor companies are filled from their sites. A newsletter contact subscribed to the lists of several
-- companies is split into one contact per company (its subscriptions and mailing deliveries follow); contacts without
-- a subscription take the company of their mailings, their party or their creator.

-- rows this migration fills in or locks are not changes anyone made: no updated_at bump and no audit entry (core.backfilling)
select set_config('app.backfill', 'on', true), core.trust_begin();

-- ---------------------------------------------------------------- platform administrators
create or replace function core.is_platform_admin() returns boolean language sql stable security definer set search_path = core, pg_temp as $$
  select core.is_maintenance() or core.is_trusted()
      or (core.perm_scope('core', 'admin') is not null
          and not exists (select 1 from core.company c
                           where c.active
                             and not exists (select 1 from core.app_user u where u.id = core.uid() and u.company_id = c.id)
                             and not exists (select 1 from core.user_company uc where uc.user_id = core.uid() and uc.company_id = c.id)))
$$;
comment on function core.is_platform_admin() is 'True for a core administrator who works in every active company (on a single-company installation, its administrators), and for maintenance sessions and trusted calls. Only they change what every company shares: roles and grants, field permissions, hooks, global settings, reference data.';

create or replace function core.custom_field_promote(p_entity text, p_key text, p_batch int default 5000) returns jsonb language plpgsql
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

-- ---------------------------------------------------------------- the audit log is append-only
comment on table core.audit_log is 'Append-only field-level change history written by triggers on tables flagged "audited". changes = {column: [old, new]}. Nobody writes it through the API; only core.purge_activity removes entries, once they are older than the retention period. | flags: append-only';

create or replace function core.audit_log_guard() returns trigger language plpgsql as $$
begin
  if core.is_maintenance() or coalesce(current_setting('app.activity_purge', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  perform core.fail('audit_log_append_only', 'audit entries are never changed or deleted',
                    'Entries leave only through core.purge_activity, after the activity_retention_days setting.');
end $$;

drop trigger if exists audit_log_guard on core.audit_log;
create trigger audit_log_guard before update or delete on core.audit_log for each row execute function core.audit_log_guard();

create or replace function core.purge_activity() returns jsonb language plpgsql set app.activity_purge = 'on' as $$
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

update core.setting_definition set description = 'Days business events and audit entries are kept before core.purge_activity() deletes them, at least 365 (a smaller number counts as 365; 0 or unset: kept for ever).'
 where key = 'activity_retention_days';

-- ---------------------------------------------------------------- users, keys and companies
create or replace function core.user_manageable(p_user_id bigint) returns boolean language sql stable security definer set search_path = core, pg_temp as $$
  select exists (select 1 from core.app_user u
                  where u.id = p_user_id and u.kind not in ('system', 'public')
                    and (u.company_id = any(core.company_ids())
                         or exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = any(core.company_ids()))))
$$;
comment on function core.user_manageable(bigint) is 'True when the user belongs to one of the current request''s companies (home company or a company they work in) and is a person or an agent, never the system or public user: whom an administrator may manage.';

create or replace function core.manageable_user(p_user_id bigint) returns core.app_user language plpgsql stable as $$
declare u core.app_user;
begin
  select * into u from core.app_user where id = p_user_id;
  if not found or not core.user_manageable(p_user_id) then
    perform core.fail('not_found', 'user not found', null, 'user_id');
  end if;
  return u;
end $$;
comment on function core.manageable_user(bigint) is 'The user, when the caller''s companies include theirs and they are a person or an agent (never the system or public user); not_found otherwise.';

create or replace function core.own_access_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() or core.is_trusted() or core.uid() is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_table_name = 'user_role' then
    if old.user_id = core.uid() and exists (select 1 from core.role r where r.id = old.role_id and r.code = 'admin')
       and (tg_op = 'DELETE' or new.user_id is distinct from old.user_id or new.role_id is distinct from old.role_id) then
      perform core.fail('own_admin_role', 'you cannot remove your own administrator role', 'Ask another administrator to do it.', 'role_id');
    end if;
  elsif old.id = core.uid() and old.active and (tg_op = 'DELETE' or not new.active) then
    perform core.fail('own_account', 'you cannot deactivate yourself', 'Ask another administrator to do it.', 'active');
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
comment on function core.own_access_guard() is 'Trigger: refuses removing one''s own administrator role (core.user_role) and deactivating or deleting oneself (core.app_user), outside the actions that check it themselves.';

drop trigger if exists own_access_guard on core.user_role;
drop trigger if exists own_access_guard on core.app_user;
create trigger own_access_guard before update or delete on core.user_role for each row execute function core.own_access_guard();

create trigger own_access_guard before update of active or delete on core.app_user for each row execute function core.own_access_guard();

create or replace function core.company_open(p_name text, p_country_code text, p_currency_code text default null, p_vat text default null, p_parent_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_country core.country; v_cur bigint; v_party bigint; v_id bigint; v_platform bigint[];
begin
  perform core.require('core', 'admin');
  -- opened through the API, the platform administrators (core admins working in every active company) stay so: they get
  -- the new company too; a maintenance session (the setup wizard, the first install) links whom it decides itself
  select coalesce(array_agg(u.id), '{}') into v_platform from core.app_user u
   where core.uid() is not null and u.active
     and exists (select 1 from core.user_role ur join core.role_grant g using (role_id) where ur.user_id = u.id and g.domain in ('core', '*') and g.level = 'admin')
     and not exists (select 1 from core.company c where c.active and c.id <> u.company_id
                        and not exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = c.id));
  select * into v_country from core.country where code = upper(p_country_code);
  if not found then perform core.fail('unknown_country', format('no country with ISO code %s', p_country_code)); end if;
  select id into v_cur from core.currency where code = upper(coalesce(p_currency_code, (select code from core.currency where id = v_country.currency_id)));
  if v_cur is null then perform core.fail('unknown_currency', 'currency not found'); end if;
  insert into core.party (name, kind, country_id, vat) values (p_name, 'company', v_country.id, p_vat) returning id into v_party;
  insert into core.company (name, party_id, currency_id, country_id, parent_id) values (p_name, v_party, v_cur, v_country.id, p_parent_id) returning id into v_id;
  insert into core.user_company (user_id, company_id)
  select x, v_id from unnest(v_platform || core.uid()) x where x is not null on conflict do nothing;
  perform core.emit('core.company.created', 'core.company', v_id, jsonb_build_object('country', v_country.code), v_id);
  return v_id;
end $$;
comment on function core.company_open(text, text, text, text, bigint) is '@action Create a company (legal entity) in a country: creates its party record, sets its currency (default: the country''s) and gives the calling user, and the platform administrators, access to it (in a maintenance session, nobody). Next: load a localisation pack with accounting.load_pack and create a warehouse. Returns the company id.';

create or replace function accounting.load_pack(p_company_id bigint, p_pack jsonb) returns jsonb language plpgsql set app.action = 'on' as $$
declare
  d jsonb := coalesce(p_pack -> 'defaults', '{}'); v_digits int := coalesce((p_pack ->> 'code_digits')::int, 6);
  v_country bigint; r record; v_bank bigint; v_cash bigint; v_susp bigint; v_code text;
  v_inv bigint; v_bill bigint; v_misc bigint; v_exch bigint; v_bnk bigint; v_csh bigint; v_na int; v_nt int; v_nf int;
begin
  perform core.require('accounting', 'admin');
  -- one of the companies the caller works in
  if not exists (select 1 from core.company c where c.id = p_company_id
                    and (core.is_maintenance() or core.is_trusted() or c.id = any(core.company_ids())
                         or exists (select 1 from core.app_user u where u.id = core.uid() and u.company_id = c.id)
                         or exists (select 1 from core.user_company uc where uc.user_id = core.uid() and uc.company_id = c.id))) then
    perform core.fail('not_found', 'company not found');
  end if;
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
      'asset_revaluation_reserve_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'asset_revaluation_reserve_account'),
      'asset_impairment_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'asset_impairment_account'),
      'provision_liability_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_liability_account'),
      'provision_expense_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_expense_account'),
      'provision_release_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'provision_release_account'),
      'lease_liability_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'lease_liability_account'),
      'lease_interest_account_id', (select id from accounting.account where company_id = p_company_id and code = d ->> 'lease_interest_account'),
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

create or replace function core.api_key_create(p_user_id bigint default core.uid(), p_name text default 'API key', p_expires_at timestamptz default null, p_scope text default null)
returns text language plpgsql set app.action = 'on' as $$
declare v_key text := 'sor_' || encode(gen_random_bytes(24), 'hex'); v_mine text := nullif(current_setting('app.key_scope', true), ''); t text;
begin
  if p_user_id is distinct from core.uid() then
    perform core.require('core', 'admin');
    if not (core.is_maintenance() or core.is_trusted()) then perform core.manageable_user(p_user_id); end if;   -- the people of one's own companies
  end if;
  if not exists (select 1 from core.app_user where id = p_user_id and active) then perform core.fail('not_found', 'user not found'); end if;
  p_scope := nullif(btrim(p_scope), '');
  for t in select x from regexp_split_to_table(coalesce(p_scope, ''), '[\s,]+') x where x <> '' loop
    if t !~ '^([a-z_]+|\*):(read|write|admin)$' or (split_part(t, ':', 1) <> '*' and to_regnamespace(split_part(t, ':', 1)) is null) then
      perform core.fail('invalid_scope', format('"%s" is not a scope', t), 'Write domain:level pairs separated by spaces, e.g. "sales:write inventory:read"; the levels are read, write and admin, * stands for every domain.', 'p_scope');
    end if;
    -- a scoped key cannot mint a key that may do more than itself
    if not core.scope_allows(v_mine, split_part(t, ':', 1), split_part(t, ':', 2)) then
      perform core.fail('scope_too_wide', format('the key in use may not grant %s', t), 'Ask for a key with a wider scope, or narrow this one.', 'p_scope');
    end if;
  end loop;
  if v_mine is not null and p_scope is null then
    perform core.fail('scope_too_wide', 'a scoped key can only create scoped keys', format('Pass p_scope, within "%s".', v_mine), 'p_scope');
  end if;
  insert into core.credential (user_id, kind, name, secret_hash, scope, expires_at)
  values (p_user_id, 'api_key', p_name, encode(digest(v_key, 'sha256'), 'hex'), p_scope, p_expires_at);
  return v_key;
end $$;
comment on function core.api_key_create(bigint, text, timestamptz, text) is '@action Create an API key for a user (yourself, or, if you are an administrator, a user of one of your companies). The key is returned once and only its hash is stored — keep it safe. Use a dedicated user of kind agent with narrow roles for each AI agent. p_scope narrows the key below its user''s roles: "domain:level" pairs such as "sales:write inventory:read" (write implies read, * means every domain); a key with a scope can only create keys within it.';

create or replace function core.report_company(p_company_id bigint) returns jsonb language sql stable
-- definer, narrowly: a company's letterhead (name, address, VAT, registry) is public to anyone
-- invoiced by it, but RLS hides the seller's party row from portal users
security definer set search_path = core, accounting, pg_temp as $$
  -- left joins: a caller who may see the document but not the company's party row
  -- (a portal customer) still gets the company name; address and VAT stay out then.
  select jsonb_build_object(
           'name', co.name,
           'address', core.format_address(co.party_id, false),
           'vat', p.vat,
           'registry', p.company_registry,
           'email', p.email,
           'phone', p.phone,
           'vat_label', coalesce(c.vat_label, 'VAT'))
    from core.company co
    left join core.party p on p.id = co.party_id
    left join core.country c on c.id = p.country_id
   where co.id = p_company_id
     and (co.id = any(core.company_ids()) or core.is_maintenance())   -- the companies of the request only
$$;
comment on function core.report_company(bigint) is 'Letterhead block of a company for printable documents: name, formatted address, VAT and registry numbers — the parts of it the caller may see, for the companies of the current request only (NULL otherwise).';

-- ---------------------------------------------------------------- workflows
do $$ begin
  if not exists (select from pg_roles where rolname = 'erp_condition') then
    create role erp_condition nologin in role erp_api;
  end if;
end $$;

create or replace function core.workflow_condition(p_entity text, p_entity_id bigint, p_sql text, p_payload jsonb) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare v_ok boolean;
begin
  if p_entity_id is null then   -- compile only
    execute format('select 1 from %s r, (select ''{}''::jsonb as payload) e where (%s) limit 0', p_entity::regclass, p_sql);
    return false;
  end if;
  execute format('select exists (select 1 from %s r, (select $2::jsonb as payload) e where r.id = $1 and (%s))', p_entity::regclass, p_sql)
     into v_ok using p_entity_id, coalesce(p_payload, '{}');
  return v_ok;
end $$;
comment on function core.workflow_condition(text, bigint, text, jsonb) is 'Internal: evaluates a raw SQL condition on one record (alias r; the event payload as e.payload) as the role erp_condition, so only what the API may read is read. Called by core.workflow_sql_run, which sets who it is evaluated for; NULL p_entity_id only compiles it.';

alter function core.workflow_condition(text, bigint, text, jsonb) owner to erp_condition;

revoke execute on function core.workflow_condition(text, bigint, text, jsonb) from public;

grant execute on function core.workflow_condition(text, bigint, text, jsonb) to current_user;

create or replace function core.workflow_sql_run(p_entity text, p_entity_id bigint, p_sql text, p_payload jsonb, p_user_id bigint, p_company_id bigint) returns boolean
language plpgsql as $$
-- the condition sees what p_user_id sees in p_company_id, writes nothing, and acts on nobody's trust: the identity,
-- the read-only mode and the open trust brackets are taken for the call and given back by rolling the block back
declare v_ok boolean; v_state text; v_msg text;
begin
  begin
    delete from core.trusted_call where xid = pg_current_xact_id_if_assigned();
    perform set_config('app.user_id', coalesce(p_user_id::text, ''), true), set_config('app.company_ids', coalesce(p_company_id::text, ''), true),
            set_config('transaction_read_only', 'on', true);
    v_ok := core.workflow_condition(p_entity, p_entity_id, p_sql, p_payload);
    raise exception using errcode = 'ERP0R';
  exception
    when sqlstate 'ERP0R' then null;
    when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
      -- only compiling (no record) tells the error's text, which then names no data; evaluating tells the error's code alone
      perform core.fail('invalid_condition', case when p_entity_id is null then v_msg else format('the condition failed (SQLSTATE %s)', v_state) end,
                        'Write a boolean expression over the record alias r, e.g. r.gross_total > 1000.');
  end;
  return v_ok;
end $$;
comment on function core.workflow_sql_run(text, bigint, text, jsonb, bigint, bigint) is 'Evaluates a raw SQL condition read-only, with the rights of a user within one company (core.workflow_condition). Errors are invalid_condition; only those of compiling it (NULL p_entity_id) carry their text.';

drop function if exists core.workflow_eval(text, bigint, jsonb, text, jsonb);
create or replace function core.workflow_eval(p_entity text, p_entity_id bigint, p_filter jsonb, p_sql text, p_payload jsonb default '{}', p_workflow_id bigint default null) returns boolean
language plpgsql as $$
declare v_ok boolean; w core.workflow;
begin
  if p_filter is not null and p_filter <> 'null'::jsonb then
    execute format('select exists (select 1 from %s r where r.id = $1 and (%s))', p_entity::regclass, core.filter_predicate(p_entity, p_filter))
       into v_ok using p_entity_id;
    if not v_ok then return false; end if;
  end if;
  if nullif(btrim(p_sql), '') is null then return true; end if;
  -- the raw part: with the rights of the person whose request is running (with nobody signed in, a scheduled job, the
  -- workflow's owner), within the workflow's company; with nobody to evaluate it for, it does not hold
  select * into w from core.workflow where id = p_workflow_id;
  if coalesce(core.uid(), w.owner_id) is null then return false; end if;
  return core.workflow_sql_run(p_entity, p_entity_id, p_sql, p_payload, coalesce(core.uid(), w.owner_id), coalesce(w.company_id, core.company_id()));
end $$;
comment on function core.workflow_eval(text, bigint, jsonb, text, jsonb, bigint) is 'Evaluates a structured and/or raw condition on one record (alias r; the event payload as e.payload). The structured part is compiled (core.filter_predicate); the raw part runs read-only with the current user''s rights (with nobody signed in, the workflow''s owner''s) within the workflow''s company. No condition = true.';

create or replace function core.workflow_sql_check(p_entity text, p_sql text, p_field text) returns void language plpgsql as $$
-- raw predicates: core administrators only (unless copied by core.workflow_new_version), one expression, compiled with the API's rights
declare v_msg text;
begin
  if nullif(btrim(p_sql), '') is null then return; end if;
  if coalesce(current_setting('app.workflow_copy', true), '') <> 'on' and not (core.is_maintenance() or core.perm_scope('core', 'admin') is not null) then
    perform core.fail('sql_condition_admin_only', 'raw SQL conditions may only be written by core administrators', 'Use the structured filter instead.', p_field);
  end if;
  if p_sql ~ ';' or p_sql ~* '\m(insert|update|delete|drop|alter|create|grant|revoke|truncate|copy|set_config|pg_sleep|lo_import|lo_export|pg_read_file|dblink)\M' then
    perform core.fail('invalid_condition', format('%s must be a single boolean expression', p_field), 'No statements, data changes or configuration calls.', p_field);
  end if;
  begin
    perform core.workflow_sql_run(p_entity, null, p_sql, '{}', core.uid(), core.company_id());
  exception when sqlstate 'ERP01' then
    get stacked diagnostics v_msg = message_text;
    perform core.fail('invalid_condition', format('%s does not compile: %s', p_field, regexp_replace(v_msg, '^invalid_condition: ', '')),
                      'Write a boolean expression over the record alias r, e.g. r.gross_total > 1000.', p_field);
  end;
end $$;


create or replace function core.workflow_advance(p_run_id bigint) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare r core.workflow_run; w core.workflow; sr core.workflow_step_run; s core.workflow_step;
        v_assignee bigint; v_due date; v_act bigint; v_val jsonb; v_args text;
        v_msg text; v_detail text; v_hint text; v_state text;
begin
  select * into r from core.workflow_run where id = p_run_id for update;
  if not found or r.status <> 'running' or core.workflow_is_advancing(r.id) then return; end if;
  perform core.workflow_advancing(r.id, true);
  select * into w from core.workflow where id = r.workflow_id;
  loop
    select * into sr from core.workflow_step_run where run_id = r.id and status = 'active' order by sequence, id limit 1;
    if not found then
      select * into sr from core.workflow_step_run where run_id = r.id and status = 'pending' order by sequence, id limit 1;
      if not found then
        update core.workflow_run set status = 'done', finished_at = now(), outcome = 'done' where id = r.id;
        perform core.emit('core.workflow.run.done', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'workflow_id', w.id, 'name', w.name), r.company_id);
        perform core.workflow_message(r, format('Workflow completed: %s', w.name));
        exit;
      end if;
      update core.workflow_step_run set status = 'active', started_at = now() where id = sr.id returning * into sr;
      update core.workflow_run set current_step_run_id = sr.id where id = r.id;
    end if;
    select * into s from core.workflow_step where id = sr.step_id;
    if (s.skip_filter is not null or nullif(btrim(s.skip_sql), '') is not null) and core.workflow_eval(r.entity, r.entity_id, s.skip_filter, s.skip_sql, '{}', w.id) then
      perform core.workflow_finish_step(sr.id, 'skipped', jsonb_build_object('actor', 'workflow'));
      continue;
    end if;
    if s.mode = 'automated' then
      begin
        -- trusted: the designer (an administrator) decided this runs whoever triggered it
        perform core.trust_begin();
        v_args := core.workflow_args(s, r, s.action, s.action_args, '{}');
        v_val := core.workflow_exec(s.action, v_args);
        perform core.trust_end();
        perform core.workflow_finish_step(sr.id, 'done', jsonb_build_object('value', v_val, 'actor', 'workflow', 'executed_as', core.uid()));
      exception when others then
        -- the savepoint undid the action's writes and the trust row; the run now needs a person
        get stacked diagnostics v_msg = message_text, v_detail = pg_exception_detail, v_hint = pg_exception_hint, v_state = returned_sqlstate;
        update core.workflow_step_run set status = 'failed', error_code = coalesce(nullif(v_detail, ''), v_state), error_hint = concat_ws(' ', v_msg, nullif(v_hint, '')) where id = sr.id;
        update core.workflow_run set status = 'attention' where id = r.id;
        v_assignee := core.workflow_assignee(s, r);
        if v_assignee is not null then
          perform core.trust_begin();
          v_act := comms.schedule_activity(r.entity, r.entity_id, 'todo', format('%s · %s needs attention', w.name, s.label), current_date, v_assignee,
                                           format('The automated step failed: %s. Retry it, or complete it by hand, from the Workflow panel.', v_msg));
          perform core.trust_end();
          update comms.activity set company_id = r.company_id where id = v_act;
          update core.workflow_step_run set activity_id = v_act, assignee_id = v_assignee where id = sr.id;
        end if;
        perform core.emit('core.workflow.run.attention', r.entity, r.entity_id,
                          jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'label', s.label, 'error_code', coalesce(nullif(v_detail, ''), v_state), 'error', v_msg), r.company_id);
        perform core.workflow_message(r, format('Workflow %s needs attention: step "%s" failed — %s', w.name, s.label, v_msg));
        exit;
      end;
    elsif s.mode = 'wait' then
      if core.workflow_eval(r.entity, r.entity_id, s.condition_filter, s.condition_sql, '{}', w.id) then
        perform core.workflow_finish_step(sr.id, 'done', jsonb_build_object('actor', 'workflow'));
        continue;
      end if;
      if s.due_days is not null and sr.due_on is null then
        update core.workflow_step_run set due_on = core.add_work_days(core.workflow_calendar(r.started_by, r.company_id), current_date, s.due_days) where id = sr.id;
      end if;
      exit;
    else
      -- manual, action, approval: a person gets a task (unless the step already has an open one)
      if sr.activity_id is not null and exists (select 1 from comms.activity a where a.id = sr.activity_id and a.state = 'planned') then exit; end if;
      v_assignee := core.workflow_assignee(s, r);
      if v_assignee is null then
        update core.workflow_step_run set status = 'failed', error_code = 'no_assignee', error_hint = 'No user matches the assignee rule and no fallback owner was found.' where id = sr.id;
        update core.workflow_run set status = 'attention' where id = r.id;
        perform core.emit('core.workflow.run.attention', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'label', s.label, 'error_code', 'no_assignee'), r.company_id);
        perform core.workflow_message(r, format('Workflow %s needs attention: nobody to assign step "%s" to', w.name, s.label));
        exit;
      end if;
      v_due := case when s.due_days is not null then core.add_work_days(core.workflow_calendar(v_assignee, r.company_id), current_date, s.due_days) end;
      perform core.trust_begin();
      v_act := comms.schedule_activity(r.entity, r.entity_id, case when s.mode = 'approval' then 'approval' else 'todo' end,
                                       format('%s · %s', w.name, s.label), coalesce(v_due, current_date), v_assignee, s.instructions);
      perform core.trust_end();
      update comms.activity set company_id = r.company_id where id = v_act;
      update core.workflow_step_run set activity_id = v_act, assignee_id = v_assignee, due_on = v_due,
             result = result || jsonb_build_object('snapshot', core.workflow_snapshot(s, r)) where id = sr.id;
      perform core.emit('core.workflow.task.assigned', r.entity, r.entity_id,
                        jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'activity_id', v_act, 'assignee_id', v_assignee, 'label', s.label, 'mode', s.mode, 'due_on', v_due), r.company_id);
      exit;
    end if;
  end loop;
  perform core.workflow_advancing(r.id, false);
end $$;
comment on function core.workflow_advance(bigint) is 'Moves a running run forward: activates the next step, skips, waits, runs automated steps (trusted) or assigns a task, until a person or an event is needed.';

create or replace function core.workflow_on_event(p_topic text, p_entity text, p_entity_id bigint, p_payload jsonb, p_company_id bigint) returns void
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- called by core.emit inside its trust bracket: starts workflows triggered by the topic, re-evaluates waiting steps
declare v_depth int := coalesce(nullif(current_setting('app.workflow_depth', true), '')::int, 0); w core.workflow; x record;
begin
  if p_company_id is null then return; end if;
  if v_depth >= 8 then
    perform core.fail('workflow_recursion', format('workflow events nested more than 8 deep (topic %s)', p_topic),
                      'A workflow step probably emits the event that starts or advances its own workflow.');
  end if;
  perform set_config('app.workflow_depth', (v_depth + 1)::text, true);
  for w in select * from core.workflow wf
            where wf.active and wf.deleted_at is null and wf.trigger_topic = p_topic and wf.entity = p_entity and wf.company_id = p_company_id
              and not exists (select 1 from core.workflow_run r where r.workflow_id = wf.id and r.entity = p_entity and r.entity_id = p_entity_id and r.status in ('running', 'attention'))
            order by wf.id loop
    if core.workflow_eval(p_entity, p_entity_id, w.trigger_filter, w.trigger_sql, p_payload, w.id) then
      perform core.workflow_start_internal(w, p_entity_id, p_company_id, core.uid());
    end if;
  end loop;
  for x in select sr.id as step_run_id, sr.run_id, s.condition_filter, s.condition_sql, r.entity as r_entity, r.entity_id as r_entity_id, r.workflow_id
             from core.workflow_step_run sr
             join core.workflow_step s on s.id = sr.step_id
             join core.workflow_run r on r.id = sr.run_id
            where sr.status = 'active' and r.status = 'running' and r.company_id = p_company_id and s.mode in ('wait', 'action')
              and (s.condition_filter is not null or nullif(btrim(s.condition_sql), '') is not null or s.wait_topic is not null)
              and ((s.wait_topic is null and r.entity = p_entity and r.entity_id = p_entity_id) or s.wait_topic = p_topic)
              and not core.workflow_is_advancing(r.id)
            order by sr.id loop
    if core.workflow_eval(x.r_entity, x.r_entity_id, x.condition_filter, x.condition_sql, p_payload, x.workflow_id) then
      perform core.workflow_finish_step(x.step_run_id, 'done', jsonb_build_object('actor', 'workflow', 'topic', p_topic));
      perform core.workflow_advance(x.run_id);
    end if;
  end loop;
  perform set_config('app.workflow_depth', v_depth::text, true);
end $$;
comment on function core.workflow_on_event(text, text, bigint, jsonb, bigint) is 'Event hook (run by core.emit, trusted): starts the workflows triggered by the topic for the record and advances waiting steps whose condition now holds.';

create or replace function core.workflow_recheck(p_run_id bigint) returns void language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
-- re-evaluates the condition of the current wait or action step of a running run
declare x record;
begin
  select sr.id as step_run_id, s.condition_filter, s.condition_sql, s.wait_topic, s.mode, r.entity, r.entity_id, r.workflow_id into x
    from core.workflow_run r join core.workflow_step_run sr on sr.id = r.current_step_run_id join core.workflow_step s on s.id = sr.step_id
   where r.id = p_run_id and r.status = 'running' and sr.status = 'active' and s.mode in ('wait', 'action')
     and (s.condition_filter is not null or nullif(btrim(s.condition_sql), '') is not null);
  if found and core.workflow_eval(x.entity, x.entity_id, x.condition_filter, x.condition_sql, '{}', x.workflow_id) then
    perform core.workflow_finish_step(x.step_run_id, 'done', jsonb_build_object('actor', 'workflow'));
    perform core.workflow_advance(p_run_id);
  end if;
end $$;


create or replace function core.workflow_own_request(p_run core.workflow_run) returns boolean language plpgsql as $$
-- the person who started the run, and the creator or owner of the record under approval, never approve it
declare v_rec jsonb;
begin
  if core.is_maintenance() or core.is_trusted() or core.uid() is null then return false; end if;
  if p_run.started_by = core.uid() then return true; end if;
  v_rec := core.workflow_record(p_run.entity, p_run.entity_id);
  return core.uid() in ((v_rec ->> 'created_by')::bigint, (v_rec ->> 'owner_id')::bigint, (v_rec ->> 'user_id')::bigint);
end $$;
comment on function core.workflow_own_request(core.workflow_run) is 'True when the current user started the run, or created, owns or is the user of its record: they never approve its approval steps, whoever holds the task.';

create or replace function core.workflow_step_complete(p_step_run_id bigint, p_outcome text default 'done', p_feedback text default null, p_captured jsonb default '{}') returns bigint
language plpgsql set app.action = 'on' set app.workflow = 'on' as $$
declare sr core.workflow_step_run; r core.workflow_run; s core.workflow_step; w core.workflow; v_goto int; v_val jsonb; v_result jsonb;
begin
  select * into sr from core.workflow_step_run where id = p_step_run_id;
  if not found then perform core.fail('not_found', format('workflow step run %s not found', p_step_run_id)); end if;
  select * into r from core.workflow_run where id = sr.run_id for update;
  select * into s from core.workflow_step where id = sr.step_id;
  select * into w from core.workflow where id = r.workflow_id;
  if not (sr.status = 'active' or (sr.status = 'failed' and p_outcome = 'done')) or r.status not in ('running', 'attention') then
    perform core.fail('step_not_active', format('step "%s" is %s', s.label, sr.status), 'Only the active step of a running run can be completed (a failed one with outcome done).');
  end if;
  if not core.workflow_may_act(sr, r, s) then
    raise exception using errcode = '42501', message = format('permission denied: step "%s" is assigned to someone else', s.label);
  end if;
  if s.mode = 'approval' and sr.status = 'active' then
    if p_outcome not in ('approved', 'rejected') then perform core.fail('invalid_outcome', 'an approval ends with approved or rejected', null, 'outcome'); end if;
    if p_outcome = 'approved' and core.workflow_own_request(r) then
      raise exception using errcode = '42501', message = format('permission denied: you started this workflow or own its record, so "%s" is for someone else to approve', s.label),
            hint = 'Ask the approver: holding the task does not change who may approve.';
    end if;
    if p_outcome = 'rejected' and nullif(btrim(p_feedback), '') is null then perform core.fail('feedback_required', 'say why the step is rejected', null, 'feedback'); end if;
  elsif p_outcome <> 'done' then
    perform core.fail('invalid_outcome', format('a %s step ends with outcome done', s.mode), null, 'outcome');
  end if;
  if s.mode = 'action' and sr.status = 'active' and not core.workflow_eval(r.entity, r.entity_id, s.condition_filter, s.condition_sql, '{}', w.id) then
    perform core.fail('action_not_done', format('the result of "%s" is not there yet', s.label), 'Use the step''s Run button (core.workflow_run_action), or do the action first.');
  end if;
  perform core.workflow_check_capture(s.capture, p_captured);
  v_result := jsonb_strip_nulls(jsonb_build_object('outcome', p_outcome, 'feedback', p_feedback, 'actor', core.uid())) || jsonb_build_object('captured', coalesce(p_captured, '{}'));
  perform core.workflow_advancing(r.id, true);
  if s.mode = 'approval' and sr.status = 'active' then
    if p_outcome = 'approved' and s.action is not null then
      -- with the approver's own rights: the action's checks (self-approval, manager ...) apply to them
      v_val := core.workflow_exec(s.action, core.workflow_args(s, r, s.action, s.action_args, jsonb_build_object('feedback', p_feedback)));
      v_result := v_result || jsonb_build_object('value', v_val);
    elsif p_outcome = 'rejected' then
      if s.reject_action is not null then
        v_val := core.workflow_exec(s.reject_action, core.workflow_args(s, r, s.reject_action, s.reject_action_args, jsonb_build_object('feedback', p_feedback)));
        v_result := v_result || jsonb_build_object('value', v_val);
      end if;
      perform core.workflow_message(r, format('%s: "%s" rejected — %s', w.name, s.label, p_feedback));
      if s.on_reject = 'goto' and s.reject_goto_step_id is not null then
        select sequence into v_goto from core.workflow_step where id = s.reject_goto_step_id;
        update comms.activity set state = 'done', done_at = now(), feedback = p_feedback where id = sr.activity_id and state = 'planned';
        perform core.emit('core.workflow.step.done', r.entity, r.entity_id,
                          jsonb_build_object('run_id', r.id, 'step_run_id', sr.id, 'step_id', s.id, 'label', s.label, 'status', 'done', 'outcome', 'rejected'), r.company_id);
        -- redo from the target step: those step runs start over (the last assignee stays on the row, so the people who
        -- acted keep seeing the run until the step is assigned again)
        update core.workflow_step_run set status = 'pending', activity_id = null, started_at = null, due_on = null, escalated_at = null,
               done_at = null, done_by = null, result = '{}', error_code = null, error_hint = null
         where run_id = r.id and sequence between v_goto and sr.sequence;
        perform core.workflow_advancing(r.id, false);
        perform core.workflow_advance(r.id);
        return r.id;
      end if;
      perform core.workflow_finish_step(sr.id, 'done', v_result);
      update core.workflow_run set status = 'rejected', finished_at = now(), outcome = 'rejected', note = p_feedback where id = r.id;
      perform core.emit('core.workflow.run.rejected', r.entity, r.entity_id, jsonb_build_object('run_id', r.id, 'workflow_id', w.id, 'name', w.name, 'feedback', p_feedback), r.company_id);
      perform core.workflow_advancing(r.id, false);
      return r.id;
    end if;
  end if;
  -- the action may have completed the step through its own event meanwhile (not while we hold the run, but be safe)
  select * into sr from core.workflow_step_run where id = sr.id;
  if sr.status in ('active', 'failed') then
    perform core.workflow_finish_step(sr.id, 'done', v_result);
  end if;
  perform core.workflow_message(r, format('%s: "%s" %s%s', w.name, s.label, case when sr.status = 'failed' then 'completed by hand' else p_outcome end, coalesce(' — ' || p_feedback, '')));
  if r.status = 'attention' then update core.workflow_run set status = 'running' where id = r.id; end if;
  perform core.workflow_advancing(r.id, false);
  perform core.workflow_advance(r.id);
  return r.id;
end $$;
comment on function core.workflow_step_complete(bigint, text, text, jsonb) is '@action Complete the active step of a run: outcome done for manual and action steps (the action step''s condition must hold), approved or rejected for approvals (feedback required on reject; the step''s action or reject_action then runs with your rights; whoever started the run or created or owns the record cannot approve it). A failed automated step is finished by hand with outcome done. p_captured holds the step''s capture fields. Returns the run id.';

-- the demo's approvals are never the requester's own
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
   where not exists (select 1 from comms.template where code = 'sales.thank_you');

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

-- ---------------------------------------------------------------- web pages and visitors belong to their site's company
alter table web.page add column if not exists company_id bigint references core.company;
alter table web.visitor add column if not exists company_id bigint references core.company;
comment on column web.page.password_hash is 'crypt() hash of the password of a page with visibility password; never returned by the API.';

comment on column web.page.company_id is 'Company of the page''s site (server set): the page is seen within that company only.';

comment on column web.visitor.token is 'Secret the visitor''s browser keeps: it proves the cart and the visits are theirs; never returned by the API.';

comment on column web.visitor.company_id is 'Company of the visitor''s site (server set): the visitor is seen within that company only.';

create or replace function web.site_company() returns trigger language plpgsql as $$
begin
  new.company_id := coalesce((select s.company_id from web.site s where s.id = new.site_id), new.company_id, core.company_id());
  return new;
end $$;
comment on function web.site_company() is 'Trigger: a page or visitor belongs to the company of its site.';

drop trigger if exists site_company on web.page;
drop trigger if exists site_company on web.visitor;
create trigger site_company before insert or update of site_id, company_id on web.page for each row execute function web.site_company();

create trigger site_company before insert or update of site_id, company_id on web.visitor for each row execute function web.site_company();

update web.page p set company_id = s.company_id from web.site s where s.id = p.site_id and p.company_id is null;
update web.visitor v set company_id = s.company_id from web.site s where s.id = v.site_id and v.company_id is null;

-- ---------------------------------------------------------------- newsletter contacts belong to a company
alter table marketing.contact add column if not exists company_id bigint references core.company default core.company_id();
alter table marketing.contact alter column company_id set default core.company_id();
comment on table marketing.contact is 'A newsletter contact (need not be a party), of one company: each company keeps its own audience.';

comment on column marketing.contact.company_id is 'Company whose audience the contact is (marketing.subscribe: the list''s company).';

drop index if exists marketing.contact_email_idx;
do $$
declare r record; v_new bigint;
begin
  -- the company of its first subscription's list, else of its mailings, its party or whoever created it
  update marketing.contact c set company_id = coalesce(
           (select l.company_id from marketing.subscription s join marketing.mailing_list l on l.id = s.list_id
             where s.contact_id = c.id and l.company_id is not null order by s.id limit 1),
           (select m.company_id from marketing.mailing_delivery d join marketing.mailing m on m.id = d.mailing_id
             where d.contact_id = c.id and m.company_id is not null order by d.id limit 1),
           (select p.company_id from core.party p where p.id = c.party_id),
           (select u.company_id from core.app_user u where u.id = c.created_by))
   where c.company_id is null;
  -- subscribed to another company's lists too: a contact of that company's own, with its subscriptions and deliveries
  for r in select distinct s.contact_id, l.company_id
             from marketing.subscription s join marketing.mailing_list l on l.id = s.list_id join marketing.contact c on c.id = s.contact_id
            where l.company_id is not null and l.company_id is distinct from c.company_id
            order by 1, 2 loop
    insert into marketing.contact (name, email, phone, company_name, country_id, party_id, bounce_count, company_id, created_at, created_by)
    select name, email, phone, company_name, country_id, party_id, bounce_count, r.company_id, created_at, created_by
      from marketing.contact where id = r.contact_id returning id into v_new;
    update marketing.subscription s set contact_id = v_new from marketing.mailing_list l
     where l.id = s.list_id and s.contact_id = r.contact_id and l.company_id = r.company_id;
    update marketing.mailing_delivery d set contact_id = v_new from marketing.mailing m
     where m.id = d.mailing_id and d.contact_id = r.contact_id and m.company_id = r.company_id;
  end loop;
end $$;
create unique index contact_company_email on marketing.contact (company_id, email) nulls not distinct where email is not null;

create or replace function marketing.subscribe(p_list_id bigint, p_email text, p_name text default null) returns bigint
language plpgsql security definer set search_path = marketing, core, pg_temp as $$
declare v_contact bigint; v_id bigint; v_company bigint;
begin
  if p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform core.fail('email_invalid', 'not a valid e-mail address'); end if;
  select company_id into v_company from marketing.mailing_list where id = p_list_id and active and (is_public or core.perm_scope('marketing', 'write') is not null);
  if not found then
    perform core.fail('not_found', 'mailing list not found');
  end if;
  -- the contact of the list's company: each company keeps its own audience
  insert into marketing.contact (email, name, company_id) values (p_email, p_name, v_company)
  on conflict (company_id, email) where email is not null do update set name = coalesce(marketing.contact.name, excluded.name) returning id into v_contact;
  insert into marketing.subscription (list_id, contact_id) values (p_list_id, v_contact)
  on conflict (list_id, contact_id) do update set opted_out_at = null, opt_out_reason = null returning id into v_id;
  return v_id;
end $$;
comment on function marketing.subscribe(bigint, text, text) is '@action Subscribe an e-mail address to a public mailing list (re-subscribes if previously opted out). Returns the subscription id.';

create or replace function marketing.unsubscribe(p_email text, p_list_id bigint default null, p_reason text default null) returns int
language plpgsql security definer set search_path = marketing, comms, core, pg_temp as $$
declare n int;
begin
  -- one's own address, or marketing staff: anyone else's subscriptions are not a caller's to close
  if p_email is distinct from (select p.email from core.party p where p.id = core.my_party_id()) then perform core.require('marketing', 'write'); end if;
  -- staff close the subscriptions of their own companies' audiences; the person themselves, all of theirs
  update marketing.subscription s set opted_out_at = now(), opt_out_reason = p_reason
    from marketing.contact c where c.id = s.contact_id and c.email = p_email and s.opted_out_at is null and (p_list_id is null or s.list_id = p_list_id)
     and (p_email is not distinct from (select p.email from core.party p where p.id = core.my_party_id()) or core.is_maintenance()
          or c.company_id is null or c.company_id = any(core.company_ids()));
  get diagnostics n = row_count;
  if p_list_id is null then
    insert into comms.blocklist (channel, address, reason) values ('email', p_email, coalesce(p_reason, 'unsubscribed')) on conflict do nothing;
  end if;
  return n;
end $$;
comment on function marketing.unsubscribe(text, bigint, text) is '@action Unsubscribe an address from one list, or from everything (also adds it to the global blocklist). Returns the number of subscriptions closed.';

-- ---------------------------------------------------------------- users keep their kind; shared configuration is the platform's
create or replace function core.app_user_guard() returns trigger language plpgsql stable as $$
begin
  if core.in_action() or core.is_trusted() or not pg_has_role(current_user, 'erp_api', 'member')
     or (select rolsuper or rolbypassrls from pg_roles where rolname = current_user) then
    return new;
  end if;
  if (tg_op = 'INSERT' and new.kind = 'system') or (tg_op = 'UPDATE' and new.kind is distinct from old.kind) then
    perform core.fail('user_kind_fixed', 'a user''s kind is chosen when the user is created, and is never system',
                      'Create a new user of the kind needed.', 'kind');
  end if;
  if (tg_op = 'INSERT' or new.party_id is distinct from old.party_id)
     and not exists (select 1 from core.party p where p.id = new.party_id) then   -- read with the writer's rights
    perform core.fail('party_not_found', 'the user''s person must be one of your contacts', null, 'party_id');
  end if;
  return new;
end $$;
comment on function core.app_user_guard() is 'Trigger: through the API, a user''s kind is set at creation and never to system, and their person (party_id) is a contact the writer can see.';

drop trigger if exists app_user_guard on core.app_user;
create trigger app_user_guard before insert or update of kind, party_id on core.app_user for each row execute function core.app_user_guard();

comment on table core.llm_call is 'Append-only log of the AI assistant''s language-model calls, one row per HTTP call to a provider (retries included): which feature asked, model, provider-reported token usage, latency, outcome and cost. Written only by the gateway through core.llm_log; users read their own calls, administrators everyone''s. | flags: append-only';

alter table core.tag add column if not exists company_id bigint references core.company default core.company_id();
alter table core.tag drop constraint if exists tag_scope_name_key;
alter table core.tag add constraint tag_company_id_scope_name_key unique nulls not distinct (company_id, scope, name);
comment on column core.tag.company_id is 'Company whose label it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create or replace function demo.tag(p_scope text, p_name text, p_color int default 0) returns bigint language plpgsql as $$
declare v bigint;
begin
  -- the demo's labels are shared by every demo company
  insert into core.tag (scope, name, color, company_id) values (p_scope, p_name, p_color, null) on conflict (company_id, scope, name) do nothing;
  select id into v from core.tag where scope = p_scope and name = p_name and company_id is null; return v;
end $$;

-- ---------------------------------------------------------------- tokens are handed over by their actions, never listed
comment on column core.attachment.access_token is 'Secret that opens the file without signing in; never returned by the API.';

comment on column web.survey.access_token is 'Secret of the link of a survey with access token; never returned by the API (web.survey_link gives it to those who may change the survey).';

comment on column web.survey_response.token is 'Secret the participant answers with (web.survey_submit); never returned by the API (web.survey_invite returns it once).';

create or replace function web.survey_invite(p_survey_id bigint, p_email text default null, p_party_id bigint default null, p_entity text default null, p_entity_id bigint default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare r web.survey_response;
begin
  perform core.require_row('web.survey', p_survey_id, 'write');
  insert into web.survey_response (survey_id, email, party_id, entity, entity_id) values (p_survey_id, p_email, p_party_id, p_entity, p_entity_id) returning * into r;
  return jsonb_build_object('response_id', r.id, 'token', r.token);
end $$;
comment on function web.survey_invite(bigint, text, bigint, text, bigint) is '@action Open a response to a survey for one participant (an e-mail address, a party, optionally linked to a record such as an applicant). Returns {response_id, token}: the token, which the participant answers with (web.survey_submit), is given here only.';

create or replace function web.survey_link(p_survey_id bigint) returns text language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('web.survey', p_survey_id, 'write');
  return (select access_token from web.survey where id = p_survey_id);
end $$;
comment on function web.survey_link(bigint) is '@action The access token of a survey, for the link of a survey with access token. For those who may change the survey.';

-- ---------------------------------------------------------------- conventions: grants and policies (regenerated after the migrations)
create or replace function core.sync_field_grants(p_entities text[] default null) returns int language plpgsql as $$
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

create or replace function core.request_role(p_fields jsonb default core.field_restrictions()) returns text language plpgsql as $$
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

create or replace function core.apply_conventions() returns text language plpgsql as $$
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
  c_shared_rows constant text[] := array['core.tag','core.currency_rate'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot',
        'core.notification_rule'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text; v_company_write text;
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
      v_write := format('(%s) and core.can_see(entity, entity_id)', v_write);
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

revoke insert, update, delete on core.audit_log, core.llm_call from erp_api;

-- Ledger integrity and accounting controls (tests/02_accounting.sql, 12, 13, 14, 15, 36):
--   * a journal line stays on the entry it was created on, and the balance check covers every entry a change touches;
--     a posted line only takes a new label, analytic split or due date outside an action.
--   * a posted or cancelled entry only takes changes to descriptive fields (reference, notes, salesperson ...) outside an
--     action; its integrity hash and its number are [action-only], so numbers come from the journal sequence alone.
--   * the author of an entry and of its lines is whoever created them.
--   * an invoice or bill with no product line is not posted (blocker move_empty).
--   * vendor bill approval: agents do not approve, nor does anyone approve a bill they or one of their agents entered;
--     the approval records a fingerprint of party, currency, total and product lines (approved_fingerprint).
--   * rows only actions write: reconciliations, book closings, depreciation, deferral and lease schedules, provision
--     movements, dunning history and SEPA batch lines (accounting.written_by_actions); a running deferral keeps its
--     amount, accounts and period; a SEPA batch is created and changed by its actions, and its export and completion
--     check the lines against the control sum and the payments (accounting.payment_batch_verify).
--   * a posted payment keeps its accounting fields; its journal belongs to its company and the bank account it pays to
--     belongs to its party (also checked when a credit transfer batch is made).
--   * a filed VAT return and a tax distribution booked on posted entries cannot be deleted.
--   * statement_line_reconcile links bank lines only when they add up to the statement line and no other statement line
--     holds them; a write-off goes to an active account of the company that is not a bank account. Every entry a
--     statement line stands for is recorded in accounting.bank_statement_link (filled here from the reconciled lines).
--   * an asset in service keeps its value, dates, depreciation settings and category outside its actions, and stays in
--     the register; asset_sell and asset_dispose check the buyer and the sales taxes against the request and the company.
--   * reconcile, unreconcile, register_payment, transaction_done, revalue_open_items, core.set_rates, dunning_run and
--     payment_batch_generate check every id and company against the request.
-- Draft bills approved before this migration carry no fingerprint and need approving again before they post.

-- search_vector is the last column of a searchable table (core.apply_conventions recreates it after the migrations)
alter table accounting.journal_entry drop column if exists search_vector;
alter table accounting.journal_entry add column if not exists approved_fingerprint text;

comment on column accounting.journal_entry.name is '[action-only] Document number, assigned from the journal sequence when posted; an entry put back to draft keeps it.';

comment on column accounting.journal_entry.integrity_hash is '[action-only] SHA-256 of the previous entry''s hash, the number, the date and every line (account:debit:credit), set when posted in a hash-chained journal.';

comment on column accounting.journal_entry.approved_fingerprint is '[action-only] What the approval covers (accounting.bill_fingerprint: party, currency, total and product lines): a bill changed afterwards needs approving again.';

comment on column accounting.payment.state is '[action-only] draft -> posted (accounting.payment_post) -> cancelled. Once posted, only the memo and the check number change.';

comment on column accounting.bank_statement_line.journal_entry_id is '[action-only] Entry the line is reconciled with (accounting.statement_line_reconcile, matching_rule_apply; cleared by bank_line_unreconcile).';


-- journal lines and entries

create or replace function accounting.journal_line_before() returns trigger language plpgsql as $$
declare m accounting.journal_entry; v_sign int; v_tax jsonb; v_amt numeric; v_dec int;
begin
  if tg_op = 'DELETE' then
    select * into m from accounting.journal_entry where id = old.journal_entry_id;
    if found and m.state = 'posted' then perform core.fail('entry_posted', 'lines of a posted entry cannot be deleted', 'Reset the entry to draft or reverse it.'); end if;
    return old;
  end if;
  if tg_op = 'INSERT' and core.uid() is not null then new.created_by := core.uid(); end if;
  if tg_op = 'UPDATE' and not core.is_maintenance() then
    if new.journal_entry_id is distinct from old.journal_entry_id then
      perform core.fail('line_entry_fixed', 'a journal line stays on the entry it was created on', 'Delete the line and add it to the other entry.', 'journal_entry_id');
    end if;
    new.created_by := old.created_by;
  end if;
  select * into m from accounting.journal_entry where id = new.journal_entry_id;
  if m.state = 'posted' and tg_op = 'UPDATE' then
    -- outside an action only the label, the analytic split and the due date of a posted line change; a cash-basis line
    -- whose source line is deleted loses its link
    if (to_jsonb(new) - '{name,analytic_distribution,due_on,cash_basis_line_id,balance,extra,updated_at,updated_by}'::text[])
       is distinct from
       (to_jsonb(old) - '{name,analytic_distribution,due_on,cash_basis_line_id,balance,extra,updated_at,updated_by}'::text[])
       and not core.in_action() and not core.is_maintenance() then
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

-- balanced-entry guarantee, checked at commit for every posted entry touched: the entry a line was on and the one it is on
create or replace function accounting.check_balanced() returns trigger language plpgsql as $$
declare v_entry bigint; v_diff numeric;
begin
  for v_entry in select distinct x from unnest(array[old.journal_entry_id, new.journal_entry_id]) x where x is not null loop
    select sum(l.debit - l.credit) into v_diff from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
     where l.journal_entry_id = v_entry and m.state = 'posted';
    if coalesce(v_diff, 0) <> 0 then
      perform core.fail('entry_unbalanced', format('entry %s is not balanced (difference %s)', v_entry, v_diff));
    end if;
  end loop;
  return null;
end $$;

create or replace function accounting.journal_entry_before() returns trigger language plpgsql as $$
-- what a posted or cancelled entry still takes outside an action: descriptive fields that change no amount, account or date
declare v_free constant text[] := '{ref,terms_note,incoterm,owner_id,origin,sent_at,delivered_on,due_on,party_bank_account_id,extra,updated_at,updated_by,search_vector}';
begin
  if tg_op = 'DELETE' then
    if old.state = 'posted' or old.name is not null then
      perform core.fail('entry_numbered', 'an entry that has been posted cannot be deleted', 'Cancel or reverse it instead.');
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    -- the author is whoever creates the entry (the bill approval relies on it)
    if core.uid() is not null then new.created_by := core.uid(); end if;
    if new.currency_id is null then select currency_id into new.currency_id from core.company where id = new.company_id; end if;
    if new.type <> 'entry' and new.party_id is not null and new.payment_term_id is null then
      select case when new.type like 'customer_%' then customer_payment_term_id else supplier_payment_term_id end, coalesce(new.tax_regime_id, tax_regime_id)
        into new.payment_term_id, new.tax_regime_id
        from accounting.party_terms where party_id = core.account_holder(new.party_id) and company_id = new.company_id;
    end if;
    -- the accounting date of an invoice follows its invoice date unless given explicitly
    if new.type <> 'entry' and new.invoiced_on is not null and new.date = current_date then new.date := new.invoiced_on; end if;
    if new.type <> 'entry' and new.party_id is not null and new.tax_regime_id is null then
      new.tax_regime_id := accounting.detect_tax_regime(new.company_id, new.party_id, new.shipping_party_id);
    end if;
    new.currency_rate := core.rate(new.currency_id, new.company_id, coalesce(new.invoiced_on, new.date));
    return new;
  end if;
  if not core.is_maintenance() then
    new.created_by := old.created_by;
    if old.state <> 'draft' and not core.in_action() and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
      perform core.fail('entry_posted', format('a %s entry only takes changes to its reference, notes and other descriptive fields', old.state),
                        'Reset it to draft or reverse it to change amounts, dates, party or totals.');
    end if;
  end if;
  if new.state = 'draft' and (new.currency_id, coalesce(new.invoiced_on, new.date)) is distinct from (old.currency_id, coalesce(old.invoiced_on, old.date)) then
    new.currency_rate := core.rate(new.currency_id, new.company_id, coalesce(new.invoiced_on, new.date));
  elsif old.state = 'posted' and new.state = 'posted'
        and (new.date, new.journal_id, new.party_id, new.currency_id, new.type, new.name, new.company_id)
            is distinct from (old.date, old.journal_id, old.party_id, old.currency_id, old.type, old.name, old.company_id) then
    perform core.fail('entry_posted', 'date, journal, party, currency and number of a posted entry are frozen');
  end if;
  return new;
end $$;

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
    select m.id, 3, 'move_empty', case when m.type = 'entry' then 'the entry has no lines' else 'the invoice has no product line' end,
           'Add at least one line.', 'lines'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft'
       and not exists (select 1 from accounting.journal_line l where l.journal_entry_id = m.id
                          and case when m.type = 'entry' then l.kind not in ('section','note') else l.kind = 'product' end)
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
comment on function accounting.journal_entry_blockers(bigint[]) is '@action Why draft entries, invoices or bills cannot be posted yet, each with the field to fix and how: no party, a negative total, no line (no product line on an invoice), a locked period, unbalanced lines, an archived account, and the vendor bill controls (approval, a duplicate invoice number, the three-way match with the purchase order). The same checks, in the same order, as accounting_journal_entry_post. One row per problem; none means the entry can be posted. Read-only.';

create or replace function accounting.bill_fingerprint(p_journal_entry_id bigint) returns text language sql stable as $$
  select md5(concat_ws('|', m.party_id, m.currency_id, round(m.gross_total, 6),
             (select string_agg(concat_ws(':', l.account_id, l.variant_id, l.unit_id, round(l.quantity, 6), round(l.unit_price, 6), round(l.discount, 6), l.tax_ids::text),
                                ';' order by l.id)
                from accounting.journal_line l where l.journal_entry_id = m.id and l.kind = 'product')))
    from accounting.journal_entry m where m.id = p_journal_entry_id
$$;
comment on function accounting.bill_fingerprint(bigint) is 'Fingerprint of what a bill approval covers: party, currency, total and every product line (account, product, unit, quantity, price, discount, taxes).';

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
     and (m.approved_total is distinct from m.gross_total or m.approved_fingerprint is distinct from accounting.bill_fingerprint(m.id));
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

create or replace function accounting.journal_entry_approve(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_kind text;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  perform core.require('accounting', 'admin');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state <> 'draft' or m.type not in ('vendor_bill', 'vendor_receipt') then
    perform core.fail('not_approvable', 'only draft vendor bills are approved');
  end if;
  -- segregation of duties: a person approves, and not a bill they or one of their agents entered (the system user excepted)
  select kind into v_kind from core.app_user where id = core.uid();
  if v_kind = 'agent' then
    perform core.fail('approver_agent', 'an agent cannot approve a bill', 'A member of staff with accounting admin rights approves it.');
  end if;
  if core.uid() is not null and v_kind is distinct from 'system'
     and (exists (select 1 from core.app_user a
                   where a.id in (select m.created_by union select l.created_by from accounting.journal_line l where l.journal_entry_id = m.id and l.kind = 'product')
                     and (a.id = core.uid() or (a.kind = 'agent' and a.principal_id = core.uid())))
          or exists (select 1 from core.audit_log g where g.entity = 'accounting.journal_entry' and g.entity_id = m.id and g.operation = 'insert'
                       and g.principal_id = core.uid())) then
    perform core.fail('approver_is_author', 'you or your agent entered this bill, so someone else approves it', 'Ask another approver.');
  end if;
  update accounting.journal_entry set approved_by = core.uid(), approved_at = now(), approved_total = m.gross_total,
         approved_fingerprint = accounting.bill_fingerprint(m.id) where id = m.id;
  perform core.emit('accounting.journal_entry.approved', 'accounting.journal_entry', m.id, jsonb_build_object('name', m.ref, 'gross_total', m.gross_total), m.company_id);
end $$;
comment on function accounting.journal_entry_approve(bigint) is '@action Approve a draft vendor bill for posting (needed above the company''s bill_approval_threshold). A person with accounting admin rights who did not enter the bill or its lines, directly or through one of their agents; agents do not approve. The approval covers the party, currency, total and product lines: a bill changed in any of them needs approving again. [when state in (draft)]';


-- rows only actions write, tax distributions in use, payments

-- tables whose rows only actions write (matches, schedules, batch lines ...); a row removed or unlinked by a cascade
-- from its parent (a trigger-made write, pg_trigger_depth() > 1) follows it. tg_argv[0] is the hint.
create or replace function accounting.written_by_actions() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() or (tg_op <> 'INSERT' and pg_trigger_depth() > 1) then
    return coalesce(new, old);
  end if;
  perform core.fail('written_by_actions', format('%s.%s is written by its actions only', tg_table_schema, tg_table_name), tg_argv[0]);
  return null;
end $$;
comment on function accounting.written_by_actions() is 'Trigger: refuses a direct insert, update or delete outside an action (a cascade from the parent row excepted).';

drop trigger if exists reconciliation_written_by_actions on accounting.reconciliation;
create trigger reconciliation_written_by_actions before insert or update or delete on accounting.reconciliation for each row
  execute function accounting.written_by_actions('Match lines with accounting.reconcile and undo a match with accounting.unreconcile.');


-- every entry a reconciled statement line stands for; reconciled lines keep the entry they hold
create table if not exists accounting.bank_statement_link (
  like core._base including all,
  company_id bigint not null references core.company,
  statement_line_id bigint not null references accounting.bank_statement_line on delete cascade,
  journal_entry_id bigint not null references accounting.journal_entry,
  unique (statement_line_id, journal_entry_id)
);

comment on table accounting.bank_statement_link is 'Every entry a reconciled bank statement line stands for: the payments it links (one bank debit can settle several) or the entry booked for it. An entry belongs to one statement line. Written by the reconciliation actions only.';

create index if not exists bank_statement_link_journal_entry_id_idx on accounting.bank_statement_link (journal_entry_id);

-- customers and visitors never see which staff member created or changed these rows (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, 'accounting.bank_statement_link', f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'accounting'
  cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;

drop trigger if exists bank_statement_link_written_by_actions on accounting.bank_statement_link;
create trigger bank_statement_link_written_by_actions before insert or update or delete on accounting.bank_statement_link for each row
  execute function accounting.written_by_actions('Reconcile a statement line with accounting.statement_line_reconcile and undo it with bank_line_unreconcile.');

insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id)
select company_id, id, journal_entry_id from accounting.bank_statement_line where is_reconciled and journal_entry_id is not null
on conflict do nothing;

-- a tax distribution booked on a posted or cancelled entry stays: the tax report and the cash-basis entries read it
create or replace function accounting.tax_distribution_before_delete() returns trigger language plpgsql as $$
begin
  if not core.is_maintenance() and exists (select 1 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                                            where l.tax_distribution_id = old.id and m.state <> 'draft') then
    perform core.fail('tax_distribution_used', 'this tax distribution is booked on posted entries', 'Add a new distribution row and change the tax instead of deleting this one.');
  end if;
  return old;
end $$;

drop trigger if exists tax_distribution_before_delete on accounting.tax_distribution;
create trigger tax_distribution_before_delete before delete on accounting.tax_distribution for each row execute function accounting.tax_distribution_before_delete();

-- a payment that is no longer a draft keeps its accounting fields: only its memo and check number change outside an action;
-- its journal belongs to its company and the bank account it pays to belongs to its party
create or replace function accounting.payment_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{memo,check_number,extra,updated_at,updated_by,search_vector}';
begin
  if tg_op = 'DELETE' then
    if old.state <> 'draft' and not core.in_action() and not core.is_maintenance() then
      perform core.fail('payment_not_draft', format('a %s payment cannot be deleted', old.state), 'Reverse its journal entry instead.');
    end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.state <> 'draft' and not core.in_action() and not core.is_maintenance()
     and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('payment_not_draft', format('a %s payment keeps its amount, party, accounts and dates', old.state),
                      'Only the memo and the check number change; reverse its journal entry to correct it.');
  end if;
  if tg_op = 'INSERT' or new.journal_id is distinct from old.journal_id or new.company_id is distinct from old.company_id then
    if not exists (select 1 from accounting.journal where id = new.journal_id and company_id = new.company_id) then
      perform core.fail('not_found', format('journal %s not found in the company of the payment', new.journal_id), null, 'journal_id');
    end if;
  end if;
  if new.party_bank_account_id is not null
     and (tg_op = 'INSERT' or new.party_bank_account_id is distinct from old.party_bank_account_id or new.party_id is distinct from old.party_id)
     and not exists (select 1 from core.party_bank_account ba where ba.id = new.party_bank_account_id
                       and core.account_holder(ba.party_id) = core.account_holder(new.party_id)) then
    perform core.fail('bank_account_party', 'the bank account belongs to another party', 'Use an account of the payee or of its company.', 'party_bank_account_id');
  end if;
  return new;
end $$;

drop trigger if exists payment_before on accounting.payment;
create trigger payment_before before insert or update or delete on accounting.payment for each row execute function accounting.payment_before();


-- actions: every id and company checked against the request

create or replace function accounting.reconcile(p_line_ids bigint[]) returns text language plpgsql set app.action = 'on' as $$
declare d record; c record; v_amt numeric; v_dc numeric; v_cc numeric; v_ref text; v_company bigint; v_cnt int; v_entry bigint;
        v_ccy bigint; v_dec int; v_cur numeric; v_dbal numeric; v_cbal numeric; v_diff numeric; v_exchange_entry bigint; v_cdec int;
        v_on date; v_dval numeric; v_cval numeric; v_rec bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_line', x, 'write') from unnest(p_line_ids) x;
  select count(distinct l.account_id), min(l.company_id) into v_cnt, v_company
    from accounting.journal_line l where l.id = any(p_line_ids);
  if v_cnt is distinct from 1 then perform core.fail('reconcile_accounts', 'lines to reconcile must all be on the same account'); end if;
  if exists (select 1 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
              join accounting.account a on a.id = l.account_id
             where l.id = any(p_line_ids) and (m.state <> 'posted' or not (a.is_reconcilable or a.type in ('receivable','payable')))) then
    perform core.fail('reconcile_invalid', 'only posted lines on a reconcilable account can be reconciled');
  end if;
  select co.currency_id, cu.decimals into v_ccy, v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = v_company;
  loop
    select * into d from accounting.journal_line where id = any(p_line_ids) and balance_due > 0
     order by coalesce(due_on, date), id limit 1 for update;
    exit when not found;
    select * into c from accounting.journal_line where id = any(p_line_ids) and balance_due < 0
     order by (currency_id = d.currency_id) desc, coalesce(due_on, date), id limit 1 for update;
    exit when not found;
    v_diff := 0; v_exchange_entry := null;
    if d.currency_id = c.currency_id and d.currency_id <> v_ccy and d.foreign_balance_due > 0 and c.foreign_balance_due < 0 then
      -- same foreign currency: match in that currency; each side leaves at its own booked rate, the gap is an exchange difference
      select decimals into v_cdec from core.currency where id = d.currency_id;
      v_cur := least(d.foreign_balance_due, -c.foreign_balance_due);
      v_dbal := case when v_cur = d.foreign_balance_due then d.balance_due else round(d.balance_due * v_cur / d.foreign_balance_due, v_dec) end;
      v_cbal := case when v_cur = -c.foreign_balance_due then -c.balance_due else round(-c.balance_due * v_cur / -c.foreign_balance_due, v_dec) end;
      v_amt := least(v_dbal, v_cbal); v_dc := v_cur; v_cc := v_cur;
      v_diff := v_dbal - v_cbal;
      if v_diff <> 0 then
        v_exchange_entry := accounting.exchange_entry(v_company, greatest(d.date, c.date), d.account_id, coalesce(d.party_id, c.party_id), v_diff, d.currency_id,
                                             'Exchange difference');
      end if;
      update accounting.journal_line set balance_due = balance_due - v_dbal, foreign_balance_due = foreign_balance_due - v_cur where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_cbal, foreign_balance_due = foreign_balance_due + v_cur where id = c.id;
    elsif d.currency_id <> c.currency_id and (d.currency_id <> v_ccy or c.currency_id <> v_ccy) and d.foreign_balance_due > 0 and c.foreign_balance_due < 0 then
      -- different currencies (e.g. a USD invoice paid from a GBP account): value both open amounts in company currency
      -- at the settlement date (the later of the two dates) to know how much of each side the match settles; each side
      -- then leaves at its own booked rate and the gap is the realised exchange difference
      v_on := greatest(d.date, c.date);
      v_dval := case when d.currency_id = v_ccy then d.foreign_balance_due else d.foreign_balance_due / core.rate(d.currency_id, v_company, v_on) end;
      v_cval := case when c.currency_id = v_ccy then -c.foreign_balance_due else -c.foreign_balance_due / core.rate(c.currency_id, v_company, v_on) end;
      v_dc := round(d.foreign_balance_due * least(v_cval / v_dval, 1), (select decimals from core.currency where id = d.currency_id));
      v_cc := round(-c.foreign_balance_due * least(v_dval / v_cval, 1), (select decimals from core.currency where id = c.currency_id));
      v_dbal := case when v_dc = d.foreign_balance_due then d.balance_due else round(d.balance_due * v_dc / d.foreign_balance_due, v_dec) end;
      v_cbal := case when v_cc = -c.foreign_balance_due then -c.balance_due else round(-c.balance_due * v_cc / -c.foreign_balance_due, v_dec) end;
      v_amt := least(v_dbal, v_cbal);
      v_diff := v_dbal - v_cbal;
      if v_diff <> 0 then
        v_exchange_entry := accounting.exchange_entry(v_company, v_on, d.account_id, coalesce(d.party_id, c.party_id), v_diff, d.currency_id,
                                             'Exchange difference');
      end if;
      update accounting.journal_line set balance_due = balance_due - v_dbal, foreign_balance_due = foreign_balance_due - v_dc where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_cbal, foreign_balance_due = foreign_balance_due + v_cc where id = c.id;
    else
      v_amt := least(d.balance_due, -c.balance_due);
      v_dc := case when v_amt = d.balance_due then d.foreign_balance_due
                   else round(d.foreign_balance_due * v_amt / d.balance_due, (select decimals from core.currency where id = d.currency_id)) end;
      v_cc := case when v_amt = -c.balance_due then -c.foreign_balance_due
                   else round(-c.foreign_balance_due * v_amt / -c.balance_due, (select decimals from core.currency where id = c.currency_id)) end;
      update accounting.journal_line set balance_due = balance_due - v_amt, foreign_balance_due = foreign_balance_due - v_dc where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_amt, foreign_balance_due = foreign_balance_due + v_cc where id = c.id;
    end if;
    insert into accounting.reconciliation (company_id, debit_line_id, credit_line_id, amount, debit_amount_currency, credit_amount_currency,
                                           exchange_difference, exchange_entry_id, max_date)
    values (v_company, d.id, c.id, v_amt, v_dc, v_cc, v_diff, v_exchange_entry, greatest(d.date, c.date)) returning id into v_rec;
    perform accounting.cash_basis_entry(v_rec);
  end loop;
  if not exists (select 1 from accounting.journal_line where id = any(p_line_ids) and balance_due <> 0) then
    v_ref := core.next_number('accounting.matching', v_company);
    update accounting.journal_line set matching_ref = v_ref where id = any(p_line_ids);
  end if;
  for v_entry in select distinct journal_entry_id from accounting.journal_line where id = any(p_line_ids) loop
    perform accounting.refresh_payment_state(v_entry);
  end loop;
  return v_ref;
end $$;
comment on function accounting.reconcile(bigint[]) is '@action Match open debit and credit journal lines of one account (oldest first), e.g. an invoice with a payment or a credit note. Lines in the same foreign currency are matched in that currency; lines in two different currencies (one of them foreign) are matched on their value at the settlement date; the realised exchange gain or loss is posted automatically, and so are the cash-basis tax entries of invoices with taxes due on payment. Updates residual amounts and invoice payment states. Returns the matching code when the group is fully reconciled, else null.';

create or replace function accounting.unreconcile(p_line_ids bigint[]) returns int language plpgsql set app.action = 'on' as $$
declare r accounting.reconciliation; n int := 0; v_entry bigint; v_all bigint[] := p_line_ids;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_line', x, 'write') from unnest(p_line_ids) x;
  for r in select * from accounting.reconciliation where debit_line_id = any(p_line_ids) or credit_line_id = any(p_line_ids) for update loop
    update accounting.journal_line set balance_due = balance_due + r.amount + greatest(r.exchange_difference, 0),
           foreign_balance_due = foreign_balance_due + r.debit_amount_currency, matching_ref = null where id = r.debit_line_id;
    update accounting.journal_line set balance_due = balance_due - r.amount - greatest(-r.exchange_difference, 0),
           foreign_balance_due = foreign_balance_due - r.credit_amount_currency, matching_ref = null where id = r.credit_line_id;
    v_all := v_all || r.debit_line_id || r.credit_line_id;
    delete from accounting.reconciliation where id = r.id;
    if r.exchange_entry_id is not null then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(r.exchange_entry_id, current_date, 'unreconciled', true); perform core.trust_end();
    end if;
    if r.cash_basis_entry_id is not null then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(r.cash_basis_entry_id, current_date, 'unreconciled', true); perform core.trust_end();
    end if;
    n := n + 1;
  end loop;
  for v_entry in select distinct journal_entry_id from accounting.journal_line where id = any(v_all) loop
    perform accounting.refresh_payment_state(v_entry);
  end loop;
  return n;
end $$;
comment on function accounting.unreconcile(bigint[]) is '@action Undo every reconciliation involving the given journal lines, reversing any exchange-difference and cash-basis tax entries they produced. Returns the number of matches removed.';

create or replace function accounting.register_payment(
  p_journal_entry_ids bigint[], p_journal_id bigint, p_amount numeric default null,
  p_date date default current_date, p_memo text default null, p_payment_method_id bigint default null, p_currency_id bigint default null)
returns bigint language plpgsql as $$
declare v record; v_pay bigint; v_entry bigint; v_lines bigint[]; v_acc bigint; v_cur bigint; v_amount numeric;
        v_disc_due numeric; v_any boolean; v_inv bigint; v_de bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_entry', x, 'read') from unnest(p_journal_entry_ids) x;
  -- clerks paying the same invoice at once: the second waits here, then reads what the first left due (nothing_to_pay)
  perform 1 from accounting.journal_entry where id = any(p_journal_entry_ids) order by id for update;
  select count(distinct (m.company_id, core.account_holder(m.party_id), m.currency_id, m.type like 'customer_%' = (m.type not like '%credit_note'))) as n,
         min(m.company_id) as company_id, min(m.party_id) as party_id, min(m.currency_id) as currency_id,
         sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then m.balance_due else -m.balance_due end) as due,
         string_agg(m.name, ', ') as names, bool_and(m.state = 'posted') as all_posted,
         (array_agg(m.type))[1] as type
    into v from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
  if v.n is null or v.n = 0 then perform core.fail('not_found', 'no invoice found for the given ids'); end if;
  if v.n > 1 then perform core.fail('payment_mixed', 'invoices paid together must share company, party, currency and direction'); end if;
  if not v.all_posted then perform core.fail('entry_not_posted', 'only posted invoices can be paid'); end if;
  if v.due = 0 then perform core.fail('nothing_to_pay', 'the invoices are already fully paid'); end if;
  if not exists (select 1 from accounting.journal where id = p_journal_id and company_id = v.company_id) then
    perform core.fail('not_found', format('journal %s not found in the company of the invoices', p_journal_id), null, 'journal_id');
  end if;
  if p_payment_method_id is not null and not exists (select 1 from accounting.payment_method where id = p_payment_method_id and journal_id = p_journal_id) then
    perform core.fail('not_found', format('payment method %s not found on the journal', p_payment_method_id), null, 'payment_method_id');
  end if;
  select array_agg(l.id), min(l.account_id) into v_lines, v_acc
    from accounting.journal_line l where l.journal_entry_id = any(p_journal_entry_ids) and l.kind = 'payment_term' and l.balance_due <> 0;
  v_cur := coalesce(p_currency_id, v.currency_id);
  -- early-payment discount: invoices still fully open, paid in their own currency on or before their discount date.
  -- It applies when the amount is omitted or equals the discounted total.
  if v_cur = v.currency_id then
    select sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then 1 else -1 end
               * case when e.ok then m.early_discount_total else m.balance_due end), bool_or(e.ok)
      into v_disc_due, v_any
      from accounting.journal_entry m
      cross join lateral (select m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total as ok) e
     where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
    if v_any and (p_amount is null or p_amount = abs(v_disc_due)) then
      for v_inv in select m.id from accounting.journal_entry m
                    where m.id = any(p_journal_entry_ids) and m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total loop
        v_de := accounting.early_discount_entry(v_inv, p_date, p_journal_id);
        v_lines := v_lines || array(select id from accounting.journal_line where journal_entry_id = v_de and account_id = v_acc);
      end loop;
      v_amount := abs(v_disc_due);
    end if;
  end if;
  v_amount := coalesce(v_amount, p_amount, core.convert(abs(v.due), v.currency_id, v_cur, v.company_id, p_date));
  insert into accounting.payment (company_id, direction, counterparty_kind, party_id, amount, currency_id, date, journal_id, payment_method_id, memo, counterpart_account_id)
  values (v.company_id, case when v.due > 0 then 'inbound' else 'outbound' end,
          case when v.type like 'customer_%' then 'customer' else 'supplier' end,
          v.party_id, v_amount, v_cur, p_date, p_journal_id, p_payment_method_id, coalesce(p_memo, v.names), v_acc)
  returning id into v_pay;
  perform core.trust_begin(); v_entry := accounting.payment_post(v_pay); perform core.trust_end();
  perform core.trust_begin(); perform accounting.reconcile(v_lines || (select array_agg(id) from accounting.journal_line where journal_entry_id = v_entry and account_id = v_acc)); perform core.trust_end();
  return v_pay;
end $$;
comment on function accounting.register_payment(bigint[], bigint, numeric, date, text, bigint, bigint) is '@action Pay one or more posted invoices/bills of the same party through a bank or cash journal: creates and posts the payment and reconciles it with the invoices. p_amount defaults to the full open amount (a smaller amount leaves the invoices partially paid). Within the early-payment discount period of the payment term, an invoice still fully open is settled by its discounted total (the default amount): the discount is booked with base and tax reduced in proportion. The payment is in the invoice currency unless p_currency_id says otherwise (another foreign currency included); exchange differences are posted automatically. Returns the payment id. [when state in (posted); payment_status in (not_paid, partial)]';

create or replace function accounting.statement_line_reconcile(p_line_id bigint, p_journal_line_ids bigint[] default '{}', p_writeoff_account_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; j accounting.journal; v_entry bigint; v_rest numeric; l record; v_use numeric; v_new bigint; v_pairs bigint[][] := '{}';
        v_ccy bigint; v_scur bigint; v_foreign boolean; v_avail numeric; v_bal numeric; v_sum numeric;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if s.is_reconciled then perform core.fail('already_reconciled', 'statement line is already reconciled'); end if;
  select * into j from accounting.journal where id = s.journal_id;
  if exists (select 1 from unnest(p_journal_line_ids) x
              where not exists (select 1 from accounting.journal_line jl where jl.id = x and jl.company_id = s.company_id)) then
    perform core.fail('not_found', 'some journal lines do not exist in the company of the statement line', null, 'journal_line_ids');
  end if;
  select currency_id into v_ccy from core.company where id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  v_foreign := v_scur <> v_ccy;
  -- case 1: the money movement is already booked on the bank account (posted payments): link it when the bank lines add up
  -- to the statement line and no other statement line holds them
  if exists (select 1 from accounting.journal_line where id = any(p_journal_line_ids) and account_id = j.default_account_id) then
    if exists (select 1 from accounting.journal_line jl join accounting.journal_entry m on m.id = jl.journal_entry_id
                where jl.id = any(p_journal_line_ids) and (jl.account_id <> j.default_account_id or m.state <> 'posted')) then
      perform core.fail('link_invalid', 'a statement line links to posted lines on its journal''s bank account only',
                        'Pass the bank lines of the payments it settles, or the open invoice lines to book it against.', 'journal_line_ids');
    end if;
    select sum(case when jl.currency_id = v_scur then jl.foreign_amount when v_scur = v_ccy then jl.debit - jl.credit end) into v_sum
      from accounting.journal_line jl where jl.id = any(p_journal_line_ids);
    if v_sum is distinct from s.amount then
      perform core.fail('link_amount', format('the linked lines add up to %s, the statement line is %s', coalesce(v_sum::text, 'an amount in another currency'), s.amount),
                        'Pass the bank lines whose amounts add up to the statement line.', 'journal_line_ids');
    end if;
    if exists (select 1 from accounting.journal_line jl
                where jl.id = any(p_journal_line_ids)
                  and (exists (select 1 from accounting.bank_statement_link k where k.journal_entry_id = jl.journal_entry_id and k.statement_line_id <> s.id)
                       or exists (select 1 from accounting.bank_statement_line o where o.journal_entry_id = jl.journal_entry_id and o.id <> s.id and o.is_reconciled))) then
      perform core.fail('link_used', 'a linked line is already reconciled with another statement line', 'Undo that reconciliation first (bank_line_unreconcile).', 'journal_line_ids');
    end if;
    select journal_entry_id into v_entry from accounting.journal_line where id = p_journal_line_ids[1];
    update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
    insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id)
    select distinct s.company_id, s.id, journal_entry_id from accounting.journal_line where id = any(p_journal_line_ids);
    return v_entry;
  end if;
  -- case 2: book the bank entry against open receivable/payable items (or a write-off account).
  -- Amounts are allocated in the statement currency; company-currency values use the rate of the statement date.
  if p_writeoff_account_id is not null and not exists (select 1 from accounting.account a where a.id = p_writeoff_account_id and a.company_id = s.company_id
                                                          and a.active and a.type not in ('liquidity', 'credit_card')) then
    perform core.fail('writeoff_account_invalid', format('account %s is not an active account of the company that takes a write-off', p_writeoff_account_id),
                      'Pick an active expense, income or suspense account of the company.', 'writeoff_account_id');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (s.company_id, s.journal_id, 'entry', s.date, s.party_id, v_scur, s.label) returning id into v_entry;
  v_bal := core.convert(s.amount, v_scur, v_ccy, s.company_id, s.date);
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, s.company_id, j.default_account_id, s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, s.amount);
  v_rest := s.amount;
  for l in select * from accounting.journal_line where id = any(p_journal_line_ids) order by coalesce(due_on, date), id loop
    exit when v_rest = 0;
    -- open amount valued in the statement currency at the statement date (a foreign item at its current value;
    -- accounting.reconcile then books the exchange difference against its booked value)
    v_avail := case when l.currency_id = v_scur then l.foreign_balance_due
                    when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                    else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end;
    v_use := case when s.amount > 0 then least(v_rest, greatest(v_avail, 0)) else greatest(v_rest, least(v_avail, 0)) end;
    continue when v_use = 0;
    v_bal := core.convert(v_use, v_scur, v_ccy, s.company_id, s.date);
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
    values (v_entry, s.company_id, l.account_id, l.party_id, s.label, greatest(-v_bal, 0), greatest(v_bal, 0), v_scur, -v_use) returning id into v_new;
    v_pairs := v_pairs || array[[l.id, v_new]];
    v_rest := v_rest - v_use;
  end loop;
  if v_rest <> 0 then
    if coalesce(p_writeoff_account_id, j.suspense_account_id) is null then
      perform core.fail('amount_unmatched', format('%s of the statement line is not matched', v_rest), 'Pass more open items or a write-off account.');
    end if;
    -- remainder in company currency = whatever balances the entry (absorbs rounding)
    select -sum(debit - credit) into v_bal from accounting.journal_line where journal_entry_id = v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
    values (v_entry, s.company_id, coalesce(p_writeoff_account_id, j.suspense_account_id), s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, -v_rest);
  end if;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  for i in 1 .. coalesce(array_length(v_pairs, 1), 0) loop
    perform core.trust_begin(); perform accounting.reconcile(array[v_pairs[i][1], v_pairs[i][2]]); perform core.trust_end();
  end loop;
  update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
  insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id) values (s.company_id, s.id, v_entry);
  return v_entry;
end $$;
comment on function accounting.statement_line_reconcile(bigint, bigint[], bigint) is '@action Reconcile a bank statement line: either link it to already-posted payments (pass their bank journal lines: they must add up to the statement line and not be reconciled with another one), or book it against open invoice/bill lines (pass their receivable/payable journal lines), sending any remainder to a write-off account. Works for foreign-currency bank accounts and foreign-currency invoices; exchange differences are posted automatically. Returns the journal entry id.';

create or replace function accounting.transaction_done(p_transaction_id bigint, p_provider_ref text default null) returns bigint language plpgsql set app.action = 'on' as $$
declare t accounting.payment_transaction; pr accounting.payment_provider; v_pay bigint; v_inv bigint[];
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.payment_transaction', p_transaction_id, 'write');
  select * into t from accounting.payment_transaction where id = p_transaction_id for update;
  if t.state = 'done' then return t.payment_id; end if;
  select * into pr from accounting.payment_provider where id = t.provider_id;
  if pr.journal_id is null then perform core.fail('provider_journal', 'payment provider has no journal'); end if;
  if t.entity = 'accounting.journal_entry' then v_inv := array[t.entity_id]; end if;
  if v_inv is not null and exists (select 1 from accounting.journal_entry where id = t.entity_id and state = 'posted' and balance_due > 0) then
    perform core.trust_begin(); v_pay := accounting.register_payment(v_inv, pr.journal_id, t.amount, current_date, t.reference); perform core.trust_end();
  else
    insert into accounting.payment (company_id, direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo)
    values (t.company_id, 'inbound', 'customer', t.party_id, t.amount, t.currency_id, pr.journal_id, t.reference) returning id into v_pay;
    perform core.trust_begin(); perform accounting.payment_post(v_pay); perform core.trust_end();
  end if;
  update accounting.payment set transaction_id = t.id where id = v_pay;
  update accounting.payment_transaction set state = 'done', payment_id = v_pay, provider_ref = coalesce(p_provider_ref, provider_ref) where id = t.id;
  perform core.emit('accounting.payment_transaction.done', coalesce(t.entity, 'accounting.payment_transaction'), coalesce(t.entity_id, t.id),
                    jsonb_build_object('transaction_id', t.id, 'amount', t.amount), t.company_id);
  return v_pay;
end $$;
comment on function accounting.transaction_done(bigint, text) is '@action Confirm an online payment transaction (called from the provider webhook): books the payment and, when the transaction targets a posted invoice, reconciles it. Returns the payment id.';

create or replace function accounting.revalue_open_items(p_company_id bigint default core.company_id(), p_as_of date default current_date, p_reverse boolean default true)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_ccy bigint; v_dec int; v_journal bigint; v_gain bigint; v_loss bigint; v_entry bigint; r record; v_total numeric := 0; v_rev bigint;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  select co.currency_id, cu.decimals into v_ccy, v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = p_company_id;
  v_journal := coalesce(accounting.setting_id(p_company_id, 'exchange_journal_id'), accounting.setting_id(p_company_id, 'misc_journal_id'));
  v_gain := accounting.setting_id(p_company_id, 'exchange_gain_account_id'); v_loss := accounting.setting_id(p_company_id, 'exchange_loss_account_id');
  if v_journal is null or v_gain is null or v_loss is null then
    perform core.fail('missing_account', 'exchange journal or gain/loss accounts are not configured');
  end if;
  perform accounting.check_lock_date(p_company_id, p_as_of, 'general');
  for r in
    -- open receivables/payables in foreign currency, and balances of foreign-currency liquidity accounts
    select x.account_id, x.currency_id, sum(x.cur) as cur, sum(x.bal) as bal
      from (select l.account_id, l.currency_id, l.foreign_balance_due as cur, l.balance_due as bal
              from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
              join accounting.account a on a.id = l.account_id and a.type in ('receivable','payable')
             where l.company_id = p_company_id and l.currency_id <> v_ccy and l.balance_due <> 0 and l.date <= p_as_of
            union all
            select l.account_id, a.currency_id, l.foreign_amount, l.debit - l.credit
              from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
              join accounting.account a on a.id = l.account_id and a.type in ('liquidity','credit_card') and a.currency_id is not null and a.currency_id <> v_ccy
             where l.company_id = p_company_id and l.currency_id = a.currency_id and l.date <= p_as_of) x
     group by 1, 2
    having round(sum(x.cur) / core.rate(x.currency_id, p_company_id, p_as_of), v_dec) <> sum(x.bal)
  loop
    if v_entry is null then
      insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref)
      values (p_company_id, v_journal, 'entry', p_as_of, v_ccy, 'Currency revaluation ' || p_as_of) returning id into v_entry;
    end if;
    -- adjustment brings the account to its value at the closing rate
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, currency_id, foreign_amount)
    select v_entry, p_company_id, r.account_id, 'Revaluation ' || c.code || ' @ ' || core.rate(r.currency_id, p_company_id, p_as_of),
           greatest(adj, 0), greatest(-adj, 0), r.currency_id, 0
      from core.currency c, (select round(r.cur / core.rate(r.currency_id, p_company_id, p_as_of), v_dec) - r.bal as adj) a where c.id = r.currency_id;
    v_total := v_total + round(r.cur / core.rate(r.currency_id, p_company_id, p_as_of), v_dec) - r.bal;
  end loop;
  if v_entry is null then return null; end if;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  values (v_entry, p_company_id, case when v_total > 0 then v_gain else v_loss end, 'Unrealised exchange ' || case when v_total > 0 then 'gain' else 'loss' end,
          greatest(-v_total, 0), greatest(v_total, 0));
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  -- the adjustment is provisional: it never becomes an open item, and is normally reversed the next day
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = v_entry;
  if p_reverse then
    perform core.trust_begin(); v_rev := accounting.journal_entry_reverse(v_entry, p_as_of + 1, 'automatic reversal', true); perform core.trust_end();
    update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = v_rev;
  end if;
  return v_entry;
end $$;
comment on function accounting.revalue_open_items(bigint, date, boolean) is '@action Period-end currency revaluation: restates open foreign-currency receivables/payables and foreign-currency bank balances at the rate of p_as_of, posting the unrealised gain or loss in one entry (reversed the following day unless p_reverse is false). Returns the entry id, or null when nothing needs adjusting.';

create or replace function core.set_rates(p_rates jsonb, p_date date default current_date, p_company_id bigint default null) returns int
language plpgsql set app.action = 'on' as $$
declare n int;
begin
  perform core.require('accounting', 'write');
  -- rates of one company need access to it; rates shared by every company are platform data
  if p_company_id is null then perform core.require('core', 'admin'); else perform accounting.require_company(p_company_id); end if;
  if exists (select 1 from jsonb_each_text(p_rates) e where not exists (select 1 from core.currency c where c.code = e.key)) then
    perform core.fail('unknown_currency', format('unknown currency code(s): %s',
        (select string_agg(e.key, ', ') from jsonb_each_text(p_rates) e where not exists (select 1 from core.currency c where c.code = e.key))));
  end if;
  insert into core.currency_rate (currency_id, company_id, valid_from, rate)
  select c.id, p_company_id, p_date, e.value::numeric from jsonb_each_text(p_rates) e join core.currency c on c.code = e.key
  on conflict (currency_id, company_id, valid_from) do update set rate = excluded.rate;
  get diagnostics n = row_count;
  return n;
end $$;
comment on function core.set_rates(jsonb, date, bigint) is '@action Store exchange rates valid from a date: p_rates = {"USD": 1.0842, "GBP": 0.8571} as units of each currency per 1 unit of the company (base) currency. p_company_id null = shared by all companies with that base currency (needs core admin rights). Returns the number of rates stored. Feed it daily from your rate source (e.g. the ECB reference rates).';


-- statements and close

drop trigger if exists book_closing_written_by_actions on accounting.book_closing;
create trigger book_closing_written_by_actions before insert or update or delete on accounting.book_closing for each row
  execute function accounting.written_by_actions('A book''s year is closed with accounting.book_close_year.');


-- VAT returns

-- a return filed with the tax authority stays on record; only a draft can be deleted
create or replace function accounting.vat_filing_before_delete() returns trigger language plpgsql as $$
begin
  if old.state <> 'draft' and not core.is_maintenance() then
    perform core.fail('filing_not_draft', format('the return is %s: a filed return is kept', old.state), 'Prepare an amendment (p_amendment) to correct it.');
  end if;
  return old;
end $$;

drop trigger if exists vat_filing_before_delete on accounting.vat_filing;
create trigger vat_filing_before_delete before delete on accounting.vat_filing for each row execute function accounting.vat_filing_before_delete();


-- assets, deferrals, leases, provisions

comment on table accounting.asset_depreciation is 'One line of an asset''s depreciation schedule, built by accounting.asset_confirm and posted by accounting.asset_post_depreciation. Written by the asset actions only.';

comment on table accounting.deferral_line is 'One month of a deferral''s recognition, posted by accounting.deferral_post. Written by the deferral actions only.';

comment on table accounting.lease_line is 'One month of a lease: the payment, the interest accrued on the liability and the principal repaid, posted by accounting.lease_post. Written by the lease actions only.';

comment on table accounting.provision_movement is 'A change in a provision: recognised, increased, released (no longer needed) or used (the obligation paid), with its entry. Written by the provision actions only.';

-- an asset in service keeps what its schedule and entries are built from: outside an action only its name, note, vendor
-- and analytic split change (a new value goes through accounting.asset_revalue or asset_split), and it is not deleted
create or replace function accounting.asset_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{name,note,party_id,analytic_distribution,extra,updated_at,updated_by,search_vector}';
begin
  if old.state = 'draft' or core.in_action() or core.is_maintenance() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    perform core.fail('asset_not_draft', format('a %s asset stays in the register', old.state), 'Dispose of it or sell it instead.');
  elsif (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('asset_not_draft', format('a %s asset keeps its value, dates, depreciation settings and accounts', old.state),
                      'Use accounting.asset_revalue or asset_split, or dispose of it.');
  end if;
  return new;
end $$;

drop trigger if exists asset_before on accounting.asset;
create trigger asset_before before update or delete on accounting.asset for each row execute function accounting.asset_before();

drop trigger if exists asset_depreciation_written_by_actions on accounting.asset_depreciation;
create trigger asset_depreciation_written_by_actions before insert or update or delete on accounting.asset_depreciation for each row
  execute function accounting.written_by_actions('The schedule is built by accounting.asset_confirm and posted by accounting.asset_post_depreciation; change it with the asset actions.');

create or replace function accounting.asset_dispose(p_asset_id bigint, p_date date default current_date, p_sale_amount numeric default 0, p_buyer_party_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  if p_buyer_party_id is not null then perform core.require_row('core.party', p_buyer_party_id, 'read'); end if;
  return accounting.asset_remove(p_asset_id, p_date, p_sale_amount, p_buyer_party_id);
end $$;
comment on function accounting.asset_dispose(bigint, date, numeric, bigint) is '@action Dispose of or sell a running (or paused) asset on a date: posts the depreciation due (the running period charged by days up to the date), then one entry removing the gross value and the accumulated depreciation, booking the sale price on the buyer''s receivable and the gain or loss on the category accounts. To sell it with VAT, use accounting.asset_sell. Returns the disposal entry id. [when state in (running, paused)]';

create or replace function accounting.asset_sell(p_asset_id bigint, p_buyer_party_id bigint, p_price numeric, p_date date default current_date, p_tax_ids bigint[] default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare a accounting.asset; c accounting.asset_category; v_acc bigint; v_journal bigint; v_inv bigint;
begin
  perform core.require_row('accounting.asset', p_asset_id, 'write');
  select * into a from accounting.asset where id = p_asset_id;
  if a.state not in ('running', 'paused') then perform core.fail('asset_not_running', format('asset is %s, only running or paused assets can be sold', a.state)); end if;
  if coalesce(p_price, 0) <= 0 then perform core.fail('sale_amount_negative', 'a sale needs a positive price', 'Use accounting.asset_dispose to scrap an asset.', 'price'); end if;
  if p_buyer_party_id is null then perform core.fail('party_required', 'the sale needs a buyer', null, 'buyer_party_id'); end if;
  perform core.require_row('core.party', p_buyer_party_id, 'read');
  if exists (select 1 from unnest(p_tax_ids) x where not exists (select 1 from accounting.tax t where t.id = x and t.company_id = a.company_id and t.usage in ('sale', 'none'))) then
    perform core.fail('not_found', 'some taxes are not sales taxes of the asset''s company', null, 'tax_ids');
  end if;
  select * into c from accounting.asset_category where id = a.category_id;
  -- the invoice books the price on the gain account; the disposal takes it back from there, leaving only the gain or loss
  v_acc := coalesce(c.gain_account_id, c.loss_account_id);
  if v_acc is null then perform core.fail('missing_account', 'the category has no gain or loss account', 'Set gain_account_id and loss_account_id on the asset category.'); end if;
  v_journal := coalesce(accounting.setting_id(a.company_id, 'sale_journal_id'),
                        (select id from accounting.journal where company_id = a.company_id and type = 'sale' and active order by sequence, id limit 1));
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, ref, origin)
  values (a.company_id, v_journal, 'customer_invoice', p_buyer_party_id, p_date, p_date, 'Sale of ' || a.name, 'accounting.asset:' || a.id)
  returning id into v_inv;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, quantity, unit_price, tax_ids)
  values (v_inv, 'product', 'Sale of ' || a.name, v_acc, 1, p_price, p_tax_ids);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_inv); perform core.trust_end();
  update accounting.asset set sale_invoice_id = v_inv where id = a.id;
  perform accounting.asset_remove(a.id, p_date, round((select net_total / currency_rate from accounting.journal_entry where id = v_inv), 2), p_buyer_party_id, v_acc);
  return v_inv;
end $$;
comment on function accounting.asset_sell(bigint, bigint, numeric, date, bigint[]) is '@action Sell a running (or paused) asset on a customer invoice: posts the invoice to the buyer for p_price (with p_tax_ids, else the default sale taxes) and disposes of the asset at that price (the price booked on the invoice is taken back from the gain account, so only the gain or loss stays there). Returns the invoice id. [when state in (running, paused)]';

drop trigger if exists deferral_line_written_by_actions on accounting.deferral_line;
create trigger deferral_line_written_by_actions before insert or update or delete on accounting.deferral_line for each row
  execute function accounting.written_by_actions('Recognition lines are scheduled by accounting.deferral_from_line and posted by accounting.deferral_post.');

-- a running deferral keeps what its entries are built from: outside an action only its name and analytic split change
create or replace function accounting.deferral_before_update() returns trigger language plpgsql as $$
declare v_free constant text[] := '{name,analytic_distribution,extra,updated_at,updated_by,search_vector}';
begin
  if old.state <> 'draft' and not core.in_action() and not core.is_maintenance()
     and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('deferral_running', format('a %s deferral keeps its amount, accounts and period', old.state), 'Only its name and analytic split change.');
  end if;
  return new;
end $$;

drop trigger if exists deferral_before_update on accounting.deferral;
create trigger deferral_before_update before update on accounting.deferral for each row execute function accounting.deferral_before_update();

drop trigger if exists lease_line_written_by_actions on accounting.lease_line;
create trigger lease_line_written_by_actions before insert or update or delete on accounting.lease_line for each row
  execute function accounting.written_by_actions('The schedule is built by accounting.lease_confirm and posted by accounting.lease_post.');

drop trigger if exists provision_movement_written_by_actions on accounting.provision_movement;
create trigger provision_movement_written_by_actions before insert or update or delete on accounting.provision_movement for each row
  execute function accounting.written_by_actions('Use accounting.provision_recognise, provision_adjust or provision_use.');

create or replace function accounting.provision_recognise(p_company_id bigint, p_name text, p_amount numeric, p_date date default current_date,
                                               p_liability_account_id bigint default null, p_expense_account_id bigint default null,
                                               p_party_id bigint default null, p_kind text default null, p_expected_on date default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_id bigint; v_liab bigint; v_exp bigint;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if coalesce(p_amount, 0) <= 0 then perform core.fail('provision_amount', 'a provision needs a positive amount', null, 'amount'); end if;
  v_liab := coalesce(p_liability_account_id, accounting.setting_id(p_company_id, 'provision_liability_account_id'));
  v_exp := coalesce(p_expense_account_id, accounting.setting_id(p_company_id, 'provision_expense_account_id'));
  if v_liab is null or v_exp is null then
    perform core.fail('missing_account', 'the provision''s accounts are not given or configured',
                      'Pass the liability and expense accounts, or set the company settings provision_liability_account_id and provision_expense_account_id.');
  end if;
  if not exists (select 1 from accounting.account where id = v_liab and company_id = p_company_id)
     or not exists (select 1 from accounting.account where id = v_exp and company_id = p_company_id) then
    perform core.fail('not_found', 'the provision''s accounts are not accounts of the company', null, 'liability_account_id');
  end if;
  insert into accounting.provision (company_id, name, kind, party_id, liability_account_id, expense_account_id, expected_on)
  values (p_company_id, p_name, p_kind, p_party_id, v_liab, v_exp, p_expected_on) returning id into v_id;
  perform accounting.provision_book(v_id, 'recognised', p_amount, p_date, null, null);
  return v_id;
end $$;
comment on function accounting.provision_recognise(bigint, text, numeric, date, bigint, bigint, bigint, text, date) is '@action Recognise a provision at its best estimate: posts it (expense against the provision liability; accounts given, else the company settings provision_expense_account_id and provision_liability_account_id). Returns the provision id.';


-- dunning and SEPA batches

create or replace function accounting.dunning_run(p_company_id bigint, p_as_of date default current_date) returns jsonb
language plpgsql set app.action = 'on' as $$
declare
  v_ccy bigint; v_ccy_code text; v_company_name text; v_misc bigint; h record; inv record; d accounting.dunning; lv accounting.dunning_level; v_letter accounting.dunning_level;
  v_cur_days int; v_new bigint[]; v_eid bigint; v_fee_entry bigint; v_recv bigint; v_msg bigint; v_recipient bigint; v_tpl comms.template;
  v_values jsonb; v_list text; v_kind text; v_top accounting.dunning_level; v_next int;
  n_parties int := 0; n_letters int := 0; n_moved int := 0; n_fees int := 0; v_fee_total numeric := 0; n_paused int := 0; n_cleared int := 0; n_blocked int := 0;
  v_by_level jsonb := '{}';
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  if not exists (select 1 from accounting.dunning_level where company_id = p_company_id and active) then
    perform core.fail('dunning_not_configured', 'the company has no active dunning level',
                      'Create accounting.dunning_level rows (days overdue, fee, template) first.');
  end if;
  select co.currency_id, cu.code, co.name into v_ccy, v_ccy_code, v_company_name
    from core.company co join core.currency cu on cu.id = co.currency_id where co.id = p_company_id;
  v_misc := accounting.setting_id(p_company_id, 'misc_journal_id');

  -- every account holder with overdue customer invoices (instalments past due with an open balance)
  if to_regclass('pg_temp.dunning_overdue') is null then
    create temp table dunning_overdue (id bigint, holder bigint, currency_id bigint, name text, invoiced_on date,
                                       oldest_due date, amount_cur numeric, amount_ccy numeric) on commit drop;
  else
    truncate pg_temp.dunning_overdue;
  end if;
  insert into pg_temp.dunning_overdue
  select m.id, core.account_holder(m.party_id), m.currency_id, m.name, m.invoiced_on,
         min(coalesce(l.due_on, l.date)), sum(l.foreign_balance_due), sum(l.balance_due)
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'payment_term'
   where m.company_id = p_company_id and m.type = 'customer_invoice' and m.state = 'posted'
     and l.balance_due > 0 and coalesce(l.due_on, l.date) < p_as_of
   group by m.id;

  -- parties whose invoices are all settled again leave the ladder
  update accounting.dunning d0 set level_id = null, is_blocked = false, total_overdue = 0, oldest_due_on = null, next_action_on = null, last_run_on = p_as_of
   where d0.company_id = p_company_id and (d0.level_id is not null or d0.total_overdue <> 0)
     and not exists (select 1 from pg_temp.dunning_overdue o where o.holder = d0.party_id);
  get diagnostics n_cleared = row_count;

  for h in select o.holder, sum(o.amount_ccy) as total, min(o.oldest_due) as oldest, array_agg(o.id order by o.oldest_due, o.id) as ids
             from pg_temp.dunning_overdue o group by o.holder order by o.holder loop
    n_parties := n_parties + 1;
    insert into accounting.dunning (company_id, party_id) values (p_company_id, h.holder) on conflict (company_id, party_id) do nothing;
    select * into d from accounting.dunning where company_id = p_company_id and party_id = h.holder for update;
    if d.paused_until is not null and d.paused_until >= p_as_of then
      update accounting.dunning set total_overdue = h.total, oldest_due_on = h.oldest, last_run_on = p_as_of where id = d.id;
      n_paused := n_paused + 1;
      continue;
    end if;

    -- move each overdue invoice to the level its age calls for (levels only go up)
    v_new := '{}'; v_letter := null;
    for inv in select * from pg_temp.dunning_overdue where holder = h.holder order by oldest_due, id loop
      select * into lv from accounting.dunning_level
       where company_id = p_company_id and active and days_overdue <= p_as_of - inv.oldest_due
       order by days_overdue desc limit 1;
      continue when lv.id is null;
      select max(l.days_overdue) into v_cur_days from accounting.dunning_entry e join accounting.dunning_level l on l.id = e.level_id
       where e.journal_entry_id = inv.id;
      continue when v_cur_days is not null and v_cur_days >= lv.days_overdue;
      insert into accounting.dunning_entry (dunning_id, company_id, journal_entry_id, level_id, run_on, days_overdue, amount_due, currency_id)
      values (d.id, p_company_id, inv.id, lv.id, p_as_of, p_as_of - inv.oldest_due, inv.amount_cur, inv.currency_id)
      returning id into v_eid;
      v_new := v_new || v_eid;
      n_moved := n_moved + 1;
      if v_letter.id is null or lv.days_overdue > v_letter.days_overdue then v_letter := lv; end if;
    end loop;

    if cardinality(v_new) > 0 then
      -- the reminder fee: an open receivable item of the customer, booked once per letter
      v_fee_entry := null;
      if v_letter.fee_amount > 0 then
        if v_misc is null then
          perform core.fail('missing_journal', 'a reminder fee must be booked but no miscellaneous journal is configured', 'Set company.settings.misc_journal_id.');
        end if;
        v_recv := coalesce((select receivable_account_id from accounting.party_terms where party_id = h.holder and company_id = p_company_id),
                           accounting.setting_id(p_company_id, 'receivable_account_id'));
        insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
        values (p_company_id, v_misc, 'entry', p_as_of, h.holder, v_ccy, 'Reminder fee – ' || v_letter.name)
        returning id into v_fee_entry;
        insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, due_on)
        values (v_fee_entry, p_company_id, v_recv, h.holder, 'Reminder fee – ' || v_letter.name, v_letter.fee_amount, 0, p_as_of),
               (v_fee_entry, p_company_id, v_letter.fee_account_id, h.holder, 'Reminder fee – ' || v_letter.name, 0, v_letter.fee_amount, null);
        perform core.trust_begin(); perform accounting.journal_entry_post(v_fee_entry); perform core.trust_end();
        update accounting.dunning_entry set fee_entry_id = v_fee_entry where id = v_new[1];
        n_fees := n_fees + 1; v_fee_total := v_fee_total + v_letter.fee_amount;
      end if;

      -- the letter: rendered from the level's template and posted on the party (queued as e-mail when the level says so)
      select string_agg(format('<li>%s of %s, due %s: %s %s</li>', accounting.xml_escape(coalesce(o.name, '#' || o.id)), o.invoiced_on, o.oldest_due,
                               round(o.amount_cur, 2), c.code), '' order by o.oldest_due, o.id)
        into v_list from pg_temp.dunning_overdue o join core.currency c on c.id = o.currency_id where o.holder = h.holder;
      v_values := jsonb_build_object(
        'party_name', accounting.xml_escape((select name from core.party where id = h.holder)),
        'company_name', accounting.xml_escape(v_company_name), 'level_name', accounting.xml_escape(v_letter.name),
        'as_of', p_as_of, 'total_overdue', round(h.total, 2), 'currency', v_ccy_code,
        'fee_amount', round(coalesce(v_letter.fee_amount, 0), 2),
        'fee_note', case when v_letter.fee_amount > 0 then format(', plus a reminder fee of %s %s', round(v_letter.fee_amount, 2), v_ccy_code) else '' end,
        'invoice_list', '<ul>' || coalesce(v_list, '') || '</ul>', 'oldest_due_on', h.oldest, 'days_overdue', p_as_of - h.oldest);
      select * into v_tpl from comms.template where id = v_letter.template_id;
      v_recipient := accounting.dunning_recipient(h.holder);
      v_kind := case when v_letter.send_email and v_recipient is not null then 'email_out' else 'note' end;
      perform core.trust_begin();
      v_msg := comms.post_message('core.party', h.holder,
                 comms.render(coalesce(v_tpl.body, accounting.dunning_default_body(v_letter.sequence)), v_values), v_kind,
                 comms.render(coalesce(v_tpl.subject, v_letter.name || ' – ' || v_company_name), v_values),
                 case when v_kind = 'email_out' then array[v_recipient] else '{}'::bigint[] end);
      perform core.trust_end();
      update comms.message set company_id = p_company_id where id = v_msg;
      update accounting.dunning_entry set message_id = v_msg where id = any(v_new);
      n_letters := n_letters + 1;
      v_by_level := jsonb_set(v_by_level, array[v_letter.name], to_jsonb(coalesce((v_by_level ->> v_letter.name)::int, 0) + 1));
    end if;

    -- the party's standing: highest level among its overdue invoices, and when the oldest one moves next
    select l.* into v_top from accounting.dunning_entry e join accounting.dunning_level l on l.id = e.level_id
     where e.journal_entry_id = any(h.ids) order by l.days_overdue desc limit 1;
    select min(days_overdue) into v_next from accounting.dunning_level
     where company_id = p_company_id and active and days_overdue > coalesce(v_top.days_overdue, 0);
    update accounting.dunning set level_id = v_top.id, is_blocked = coalesce(v_top.block_sales, false), total_overdue = h.total,
           oldest_due_on = h.oldest, last_run_on = p_as_of, next_action_on = h.oldest + v_next
     where id = d.id;
    if coalesce(v_top.block_sales, false) then n_blocked := n_blocked + 1; end if;
    if cardinality(v_new) > 0 then
      perform core.emit('accounting.dunning.level_reached', 'accounting.dunning', d.id,
        jsonb_build_object('party_id', h.holder, 'level_id', v_letter.id, 'level', v_letter.name, 'sequence', v_letter.sequence,
                           'invoice_ids', (select jsonb_agg(journal_entry_id) from accounting.dunning_entry where id = any(v_new)),
                           'total_overdue', round(h.total, 2), 'fee_entry_id', v_fee_entry, 'message_id', v_msg, 'as_of', p_as_of),
        p_company_id);
    end if;
  end loop;

  return jsonb_build_object('company_id', p_company_id, 'as_of', p_as_of, 'parties_overdue', n_parties, 'letters', n_letters,
                            'invoices_moved', n_moved, 'fees_posted', n_fees, 'fee_total', round(v_fee_total, 2),
                            'paused', n_paused, 'cleared', n_cleared, 'blocked', n_blocked, 'letters_by_level', v_by_level);
end $$;
comment on function accounting.dunning_run(bigint, date) is '@action Dunning run for a company as of a date: every posted customer invoice with an instalment past due moves up to the highest level its days overdue reach (never down, each level once); for each customer with invoices moving, one letter is posted on the party from the level''s template (queued as e-mail when the level says so) and the level''s fee is booked as a receivable. Paused customers are skipped and customers who paid leave the ladder. Emits accounting.dunning.level_reached. Returns a summary.';

create or replace function accounting.dunning_run_due() returns int language plpgsql set app.action = 'on' as $$
declare c bigint; n int := 0;
begin
  for c in select distinct company_id from accounting.dunning_level where active order by 1 loop
    begin
      perform core.trust_begin(); perform accounting.dunning_run(c, current_date); perform core.trust_end();
      n := n + 1;
    exception when others then
      raise warning 'dunning run failed for company %: %', c, sqlerrm;
    end;
  end loop;
  return n;
end $$;
comment on function accounting.dunning_run_due() is 'Daily job: runs accounting.dunning_run for every company that has active dunning levels. Returns the number of companies run.';

drop trigger if exists dunning_entry_written_by_actions on accounting.dunning_entry;
create trigger dunning_entry_written_by_actions before insert or update or delete on accounting.dunning_entry for each row
  execute function accounting.written_by_actions('Dunning history is written by accounting.dunning_run.');

drop trigger if exists payment_batch_line_written_by_actions on accounting.payment_batch_line;
create trigger payment_batch_line_written_by_actions before insert or update or delete on accounting.payment_batch_line for each row
  execute function accounting.written_by_actions('Batch lines are frozen by accounting.payment_batch_generate; cancel the batch (payment_batch_cancel) and generate a new one.');

-- a batch is created by accounting.payment_batch_generate; outside an action only a draft's execution date changes, and
-- only a draft or cancelled batch can be deleted
create or replace function accounting.payment_batch_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{execution_on,extra,updated_at,updated_by,search_vector}';
begin
  if core.in_action() or core.is_maintenance() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    perform core.fail('written_by_actions', 'a SEPA batch is created by accounting.payment_batch_generate', 'Call accounting.payment_batch_generate with the payments.');
  elsif tg_op = 'DELETE' then
    if old.state not in ('draft', 'cancelled') then
      perform core.fail('batch_not_deletable', format('the batch is %s and stays on record', old.state), 'Cancel an exported batch first (payment_batch_cancel).');
    end if;
    return old;
  elsif (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free)
        or (new.execution_on is distinct from old.execution_on and old.state <> 'draft') then
    perform core.fail('written_by_actions', 'a SEPA batch is changed by its actions only (its execution date while draft excepted)', 'Cancel the batch and generate a new one.');
  end if;
  return new;
end $$;

drop trigger if exists payment_batch_before on accounting.payment_batch;
create trigger payment_batch_before before insert or update or delete on accounting.payment_batch for each row execute function accounting.payment_batch_before();

-- the frozen lines still add up to the batch totals and match their payments (amount, EUR, not cancelled)
create or replace function accounting.payment_batch_verify(p_batch_id bigint) returns void language plpgsql stable as $$
declare b accounting.payment_batch; v_sum numeric; v_n int;
begin
  select * into b from accounting.payment_batch where id = p_batch_id;
  select coalesce(sum(amount), 0), count(*) into v_sum, v_n from accounting.payment_batch_line where batch_id = p_batch_id;
  if v_sum <> b.control_sum or v_n <> b.payment_count then
    perform core.fail('batch_altered', format('the batch lines add up to %s in %s payments, the batch says %s in %s', v_sum, v_n, b.control_sum, b.payment_count),
                      'Cancel the batch and generate a new one.');
  end if;
  if exists (select 1 from accounting.payment_batch_line l join accounting.payment p on p.id = l.payment_id
              where l.batch_id = p_batch_id
                and (p.amount <> l.amount or p.currency_id <> (select id from core.currency where code = 'EUR') or p.state = 'cancelled'
                     or p.company_id <> b.company_id)) then
    perform core.fail('batch_altered', 'a payment of the batch changed or was cancelled after the batch was made', 'Cancel the batch and generate a new one.');
  end if;
end $$;
comment on function accounting.payment_batch_verify(bigint) is 'Raises batch_altered unless the lines of a SEPA batch add up to its control sum and count and every payment still has the amount on its line, in EUR, not cancelled.';

create or replace function accounting.payment_batch_generate(p_company_id bigint, p_journal_id bigint, p_payment_ids bigint[]) returns bigint
language plpgsql set app.action = 'on' as $$
declare j accounting.journal; v_iban text; v_dir text; v_kind text; v_eur bigint := (select id from core.currency where code = 'EUR');
        v_batch bigint; v_name text; p record; v_acc record; v_mandate accounting.sepa_mandate; v_n int; v_dirs int;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  perform core.require_row('accounting.payment', x, 'write') from unnest(p_payment_ids) x;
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
      if p.party_bank_account_id is not null
         and not exists (select 1 from core.party_bank_account ba where ba.id = p.party_bank_account_id
                           and core.account_holder(ba.party_id) = core.account_holder(p.party_id)) then
        perform core.fail('bank_account_party', format('the bank account of the payment to %s belongs to another party', (select name from core.party where id = p.party_id)),
                          'Use an account of the payee or of its company.', 'payment_ids');
      end if;
      select ba.id, ba.account_number, b.bic, coalesce(ba.holder_name, pa.name) as holder, ba.trusted into v_acc
        from core.party_bank_account ba join core.party pa on pa.id = core.account_holder(p.party_id) left join core.bank b on b.id = ba.bank_id
       where core.account_holder(ba.party_id) = pa.id and (ba.id = p.party_bank_account_id or (p.party_bank_account_id is null and ba.active))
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

create or replace function accounting.payment_batch_export(p_batch_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare b accounting.payment_batch; v_xml text; v_bytes bytea; v_att bigint; v_file text;
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  select * into b from accounting.payment_batch where id = p_batch_id for update;
  if b.state not in ('draft','exported') then
    perform core.fail('batch_not_exportable', format('the batch is %s', b.state), 'Only draft or exported batches can be (re-)exported; the message id stays the same so a bank refuses a duplicate upload.');
  end if;
  if b.payment_count = 0 then perform core.fail('batch_empty', 'the batch has no payments'); end if;
  perform accounting.payment_batch_verify(b.id);
  v_xml := accounting.payment_batch_xml(b.id);
  v_bytes := convert_to(v_xml, 'UTF8');
  v_file := b.message_id || case b.kind when 'credit_transfer' then '.pain001.xml' else '.pain008.xml' end;
  if b.attachment_id is not null then delete from core.attachment where id = b.attachment_id; end if;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  values ('accounting.payment_batch', b.id, v_file, 'application/xml', octet_length(v_bytes), encode(sha256(v_bytes), 'hex'), v_bytes, b.company_id)
  returning id into v_att;
  update accounting.payment_batch set state = 'exported', file_name = v_file, attachment_id = v_att, exported_at = now() where id = b.id;
  perform core.emit('accounting.payment_batch.exported', 'accounting.payment_batch', b.id,
                    jsonb_build_object('name', b.name, 'file_name', v_file, 'control_sum', b.control_sum, 'count', b.payment_count), b.company_id);
  return jsonb_build_object('filename', v_file, 'content_type', 'application/xml', 'content', v_xml, 'attachment_id', v_att);
end $$;
comment on function accounting.payment_batch_export(bigint) is '@action Produce the SEPA XML file of a batch (pain.001.001.09 credit transfer or pain.008.001.08 direct debit), store it as an attachment of the batch and mark it exported. Refused (batch_altered) when the lines no longer add up to the control sum or a payment changed since the batch was made. Returns {filename, content_type, content, attachment_id}; upload the content to your bank. [when state in (draft, exported)]';

create or replace function accounting.payment_batch_done(p_batch_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare b accounting.payment_batch; v_id bigint; n int := 0;
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  select * into b from accounting.payment_batch where id = p_batch_id for update;
  if b.state not in ('exported','sent') then perform core.fail('batch_not_sent', 'only an exported or sent batch can be marked as done'); end if;
  perform accounting.payment_batch_verify(b.id);
  -- payments still in draft are booked now, with the batch's execution date
  for v_id in select p.id from accounting.payment_batch_line l join accounting.payment p on p.id = l.payment_id where l.batch_id = b.id and p.state = 'draft' loop
    update accounting.payment set date = b.execution_on where id = v_id;
    perform core.trust_begin(); perform accounting.payment_post(v_id); perform core.trust_end();
    n := n + 1;
  end loop;
  -- mandates: the first collection turns the series recurring; one-off and final collections use the mandate up
  update accounting.sepa_mandate m set last_collection_on = b.execution_on,
         sequence_type = case m.sequence_type when 'FRST' then 'RCUR' else m.sequence_type end,
         state = case when m.sequence_type in ('OOFF','FNAL') then 'used' else m.state end
   where m.id in (select mandate_id from accounting.payment_batch_line where batch_id = b.id);
  update accounting.payment_batch set state = 'done' where id = b.id;
  perform core.emit('accounting.payment_batch.done', 'accounting.payment_batch', b.id, jsonb_build_object('name', b.name, 'posted', n), b.company_id);
  return n;
end $$;
comment on function accounting.payment_batch_done(bigint) is '@action Confirm that the bank executed the batch: draft payments of the batch are posted at the execution date (after the same check as the export), and mandates move on (FRST becomes RCUR; OOFF and FNAL mandates are used up). Returns the number of payments posted. [when state in (exported, sent)]';


-- bank matching

create or replace function accounting.bank_match_candidates(p_line_id bigint)
returns table (kind text, score numeric, reasons text[], journal_line_ids bigint[], journal_entry_id bigint, party_id bigint,
               label text, amount numeric, rule_id bigint)
language plpgsql stable as $$
declare s accounting.bank_statement_line; j accounting.journal; v_ccy bigint; v_scur bigint; v_dec int; v_party bigint; v_party_name text;
        v_party_why text; v_iban text; v_sref text; v_lnorm text; r record; v_score numeric; v_why text[]; v_sim numeric; v_n int;
        v_hits int; v_days int;
begin
  select * into s from accounting.bank_statement_line b where b.id = p_line_id;
  if not found or s.is_reconciled then return; end if;
  select * into j from accounting.journal jj where jj.id = s.journal_id;
  select c.currency_id into v_ccy from core.company c where c.id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  select decimals into v_dec from core.currency where id = v_scur;
  v_iban := accounting.iban_normalize(s.account_number);
  v_sref := coalesce(accounting.structured_reference_normalize(s.structured_reference), accounting.structured_reference_find(s.label));
  v_lnorm := regexp_replace(lower(coalesce(s.label, '')), '[^a-z0-9]', '', 'g');

  -- who pays: the line's party, else the owner of the counterparty account
  if s.party_id is not null then
    v_party := core.account_holder(s.party_id);
    select name into v_party_name from core.party where id = v_party;
    v_party_why := format('Counterparty is %s', v_party_name);
  elsif v_iban is not null then
    select core.account_holder(b.party_id), p.name into v_party, v_party_name
      from core.party_bank_account b join core.party p on p.id = b.party_id
     where accounting.iban_normalize(b.account_number) = v_iban and b.active
       and b.party_id <> (select c.party_id from core.company c where c.id = s.company_id)
     order by b.trusted desc, b.id limit 1;
    if v_party is not null then v_party_why := format('Counterparty account %s belongs to %s', v_iban, v_party_name); end if;
  end if;

  -- 1. posted payments / bank entries not yet on the bank statement
  for r in
    select l.id as line_id, m.id as entry_id, m.name, m.ref, m.date, core.account_holder(m.party_id) as holder, p.name as party_name,
           case when l.currency_id = v_scur then l.foreign_amount else core.convert(l.balance, v_ccy, v_scur, s.company_id, s.date) end as amt,
           pay.name as pay_name, pay.memo
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id
      left join accounting.payment pay on pay.journal_entry_id = m.id
      left join accounting.payment_method pm on pm.id = pay.payment_method_id
      left join accounting.account oa on oa.id = pm.outstanding_account_id
      left join core.party p on p.id = m.party_id
     where m.journal_id = s.journal_id and m.state = 'posted' and m.company_id = s.company_id
       and (l.account_id = j.default_account_id
            or (l.account_id = pm.outstanding_account_id and oa.is_reconcilable and l.balance_due <> 0))
       and m.date between s.date - 90 and s.date + 30
       and m.reversed_entry_id is null
       and not exists (select 1 from accounting.journal_entry rv where rv.reversed_entry_id = m.id and rv.state = 'posted')
       and not exists (select 1 from accounting.bank_statement_line b where b.journal_entry_id = m.id)
       and not exists (select 1 from accounting.bank_statement_link k where k.journal_entry_id = m.id)
  loop
    continue when round(r.amt, v_dec) <> s.amount;
    v_score := 50; v_why := array[format('Amount equals the payment %s', coalesce(r.pay_name, r.name))];
    if v_party is not null and r.holder = v_party then
      v_score := v_score + 25; v_why := v_why || v_party_why;
    end if;
    v_days := abs(r.date - s.date);
    if v_days <= 3 then v_score := v_score + 15; v_why := v_why || format('Booked %s day(s) from the bank date', v_days);
    elsif v_days <= 10 then v_score := v_score + 8; v_why := v_why || format('Booked %s days from the bank date', v_days);
    end if;
    if v_sref is not null and accounting.structured_reference_find(r.memo) = v_sref then
      v_score := v_score + 20; v_why := v_why || format('Structured reference %s is in the payment memo', accounting.structured_reference_display(v_sref));
    elsif exists (select 1 from unnest(array[r.pay_name, r.memo, r.ref]) x
                   where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                     and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0) then
      v_score := v_score + 20; v_why := v_why || 'Label mentions the payment'::text;
    end if;
    kind := 'payment'; score := least(v_score, 100); reasons := v_why; journal_line_ids := array[r.line_id];
    journal_entry_id := r.entry_id; party_id := r.holder; label := concat_ws(' · ', coalesce(r.pay_name, r.name), r.party_name);
    amount := s.amount; rule_id := null;
    return next;
  end loop;

  -- 2. open receivable / payable items, one document at a time
  for r in
    with open as (
      select l.id, l.journal_entry_id, l.due_on, l.date,
             case when l.currency_id = v_scur then l.foreign_balance_due
                  when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                  else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end as avail
        from accounting.journal_line l
        join accounting.account a on a.id = l.account_id
        join accounting.journal_entry m on m.id = l.journal_entry_id
       where l.company_id = s.company_id and m.state = 'posted' and a.type in ('receivable', 'payable')
         and l.balance_due <> 0 and sign(l.balance_due) = sign(s.amount))
    select m.id, m.name, m.ref, m.payment_reference, m.gross_total, core.account_holder(m.party_id) as holder, p.name as party_name,
           array_agg(o.id order by coalesce(o.due_on, o.date), o.id) as ids, round(sum(o.avail), v_dec) as open_amount,
           min(coalesce(o.due_on, o.date)) as due_on
      from open o join accounting.journal_entry m on m.id = o.journal_entry_id left join core.party p on p.id = m.party_id
     group by m.id, p.name
  loop
    v_score := 0; v_why := '{}';
    if v_sref is not null and accounting.structured_reference_normalize(r.payment_reference) = v_sref then
      v_score := 60; v_why := array[format('Structured reference %s matches %s', accounting.structured_reference_display(v_sref), coalesce(r.name, r.payment_reference))];
    elsif exists (select 1 from unnest(array[r.name, r.payment_reference, r.ref]) x
                   where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                     and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0) then
      v_score := 40; v_why := array[format('Label mentions %s', coalesce(r.name, r.ref))];
    end if;
    if r.open_amount = s.amount then
      v_score := v_score + 30; v_why := v_why || 'Amount equals the open balance'::text;
    elsif abs(s.amount) < abs(r.open_amount) then
      v_score := v_score + 5; v_why := v_why || format('Partial payment: %s of %s still open', abs(s.amount), abs(r.open_amount));
    end if;
    if v_party is not null and r.holder = v_party then
      v_score := v_score + 15; v_why := v_why || v_party_why;
    elsif v_party is null and s.company_name is not null then
      v_sim := accounting.name_similarity(s.company_name, r.party_name);
      if v_sim >= 0.45 then
        v_score := v_score + round(15 * v_sim); v_why := v_why || format('Counterparty name "%s" resembles %s', s.company_name, r.party_name);
      end if;
    end if;
    if r.due_on between s.date - 30 and s.date + 30 then
      v_score := v_score + 5; v_why := v_why || format('Due on %s', r.due_on);
    end if;
    continue when v_score < 30;
    kind := 'open_items'; score := least(v_score, 100); reasons := v_why; journal_line_ids := r.ids;
    journal_entry_id := r.id; party_id := r.holder; label := concat_ws(' · ', r.name, r.party_name);
    amount := r.open_amount; rule_id := null;
    return next;
  end loop;

  -- 3. several open items of the same party adding up to the amount (2 to 4 among its 12 oldest)
  if v_party is not null then
    for r in
      with recursive items as (
        select row_number() over (order by x.due_on, x.id) as n, x.* from (
          select m.id, m.name, m.ref, m.payment_reference, array_agg(l.id order by l.id) as ids, min(coalesce(l.due_on, l.date)) as due_on,
                 round(sum(case when l.currency_id = v_scur then l.foreign_balance_due
                                when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                                else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end), v_dec) as open_amount
            from accounting.journal_line l
            join accounting.account a on a.id = l.account_id
            join accounting.journal_entry m on m.id = l.journal_entry_id
           where l.company_id = s.company_id and m.state = 'posted' and a.type in ('receivable', 'payable')
             and l.balance_due <> 0 and sign(l.balance_due) = sign(s.amount) and core.account_holder(m.party_id) = v_party
           group by m.id order by min(coalesce(l.due_on, l.date)), m.id limit 12) x),
      combo as (
        select i.n as last_n, array[i.n] as ns, i.open_amount as total, 1 as cnt from items i
        union all
        select i.n, c.ns || i.n, c.total + i.open_amount, c.cnt + 1
          from combo c join items i on i.n > c.last_n
         where c.cnt < 4 and abs(c.total + i.open_amount) <= abs(s.amount))
      select c.ns, c.cnt,
             (select array_agg(e order by e) from items i, unnest(i.ids) e where i.n = any(c.ns)) as ids,
             (select string_agg(coalesce(i.name, i.ref), ' + ' order by i.n) from items i where i.n = any(c.ns)) as names,
             (select count(*) from items i
               where i.n = any(c.ns)
                 and (accounting.structured_reference_normalize(i.payment_reference) = v_sref
                      or exists (select 1 from unnest(array[i.name, i.payment_reference, i.ref]) x
                                  where length(regexp_replace(lower(x), '[^a-z0-9]', '', 'g')) >= 5
                                    and position(regexp_replace(lower(x), '[^a-z0-9]', '', 'g') in v_lnorm) > 0))) as hits
        from combo c where c.cnt >= 2 and c.total = s.amount
       order by c.cnt, c.ns limit 3
    loop
      v_score := 40 + 15; v_why := array[format('The %s open items add up to the amount', r.cnt), v_party_why];
      if r.hits = r.cnt then v_score := v_score + 40; v_why := v_why || 'Label mentions every one of them'::text;
      elsif r.hits > 0 then v_score := v_score + 15; v_why := v_why || format('Label mentions %s of them', r.hits);
      end if;
      kind := 'open_items'; score := least(v_score, 100); reasons := v_why; journal_line_ids := r.ids;
      journal_entry_id := null; party_id := v_party; label := concat_ws(' · ', r.names, v_party_name);
      amount := s.amount; rule_id := null;
      return next;
    end loop;
  end if;

  -- 4. matching rules whose conditions hold
  for r in select mr.* from accounting.matching_rule mr
            where mr.company_id = s.company_id and mr.active and jsonb_array_length(mr.lines) > 0
            order by mr.sequence, mr.id loop
    v_why := accounting.matching_rule_test(r.match, s);
    continue when v_why is null;
    kind := 'rule'; score := case r.trigger when 'auto_validate' then 95 when 'auto_suggest' then 75 else 50 end;
    reasons := format('Matching rule "%s" applies', r.name) || v_why; journal_line_ids := '{}';
    journal_entry_id := null; party_id := s.party_id; label := r.name; amount := s.amount; rule_id := r.id;
    return next;
  end loop;
end $$;
comment on function accounting.bank_match_candidates(bigint) is 'Every reconciliation candidate of a statement line with its score and reasons, unordered. Used by accounting.bank_match_suggestions and accounting.bank_auto_reconcile.';

create or replace function accounting.matching_rule_apply(p_line_id bigint, p_rule_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; j accounting.journal; mr accounting.matching_rule; v_ccy bigint; v_scur bigint; v_dec int;
        v_entry bigint; v_rest numeric; v_part numeric; v_base numeric; v_tax_sum numeric; ln jsonb; tx jsonb; v_tx jsonb;
        v_tax_ids bigint[]; v_gross numeric; v_excl numeric; v_incl numeric; v_n int; v_i int; v_parts jsonb := '[]'; p jsonb; v_bal numeric;
        v_last bigint; t accounting.tax; d accounting.tax_distribution; v_doc text; v_name text;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if s.is_reconciled then perform core.fail('already_reconciled', 'statement line is already reconciled', 'Undo it first with bank_line_unreconcile.'); end if;
  select * into mr from accounting.matching_rule where id = p_rule_id and company_id = s.company_id;
  if not found then perform core.fail('not_found', format('matching rule %s not found in the company of the statement line', p_rule_id)); end if;
  if not mr.active then perform core.fail('rule_inactive', format('matching rule "%s" is archived', mr.name)); end if;
  if jsonb_array_length(mr.lines) = 0 then
    perform core.fail('rule_lines_empty', format('matching rule "%s" has no counterpart lines', mr.name), 'Add lines to the rule.');
  end if;
  if accounting.matching_rule_test(mr.match, s) is null then
    perform core.fail('rule_not_applicable', format('the statement line does not meet the conditions of matching rule "%s"', mr.name),
                      'Check the rule''s match conditions against the line (label, amount, direction, journal, party, account).');
  end if;
  select * into j from accounting.journal where id = s.journal_id;
  select currency_id into v_ccy from core.company where id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  select decimals into v_dec from core.currency where id = v_scur;

  -- 1. what each rule line takes, in the statement currency, split into base and taxes
  v_rest := s.amount;
  for ln in select x from jsonb_array_elements(mr.lines) x loop
    exit when v_rest = 0;
    v_part := case when ln ? 'amount' then sign(s.amount) * least(round(abs((ln ->> 'amount')::numeric), v_dec), abs(v_rest))
                   else round(v_rest * (ln ->> 'percent')::numeric / 100.0, v_dec) end;
    continue when v_part = 0;
    v_rest := v_rest - v_part;
    v_name := coalesce(ln ->> 'label', mr.name);
    v_tax_ids := array(select (x #>> '{}')::bigint from jsonb_array_elements(coalesce(ln -> 'tax_ids', '[]')) x);
    if cardinality(v_tax_ids) = 0 then
      v_parts := v_parts || jsonb_build_object('account_id', ln -> 'account_id', 'amount', v_part, 'name', v_name);
      continue;
    end if;
    -- the amount includes the taxes: base = amount / (total with taxes / total without), per the rule's taxes
    v_tx := accounting.compute_taxes(v_tax_ids, 100, 1, v_scur, false, false);
    v_excl := (v_tx ->> 'total_excluded')::numeric; v_incl := (v_tx ->> 'total_included')::numeric;
    if v_excl = 0 then perform core.fail('rule_taxes_invalid', 'the taxes of the rule line leave no base'); end if;
    v_gross := v_part;
    v_base := round(v_part * v_excl / v_incl, v_dec);
    -- base report tags of the taxes (invoice tags, or refund tags when the money goes the other way)
    v_parts := v_parts || jsonb_build_object('account_id', ln -> 'account_id', 'amount', v_base, 'name', v_name, 'tax_ids', to_jsonb(v_tax_ids),
                 'tax_tags', to_jsonb(array(select distinct tag from accounting.flatten_taxes(v_tax_ids) ft join accounting.tax bt on bt.id = ft.id,
                   unnest(case when (bt.usage = 'purchase') = (s.amount < 0) or bt.usage = 'none' then bt.base_tags_invoice else bt.base_tags_refund end) tag)));
    v_tax_sum := 0; v_n := jsonb_array_length(v_tx -> 'taxes'); v_i := 0;
    for tx in select x from jsonb_array_elements(v_tx -> 'taxes') x loop
      v_i := v_i + 1;
      select * into t from accounting.tax where id = (tx ->> 'tax_id')::bigint;
      -- a purchase tax on money out (or a sales tax on money in) is an ordinary tax; the other way round, a refund
      v_doc := case when (t.usage = 'purchase') = (s.amount < 0) or t.usage = 'none' then 'invoice' else 'refund' end;
      select * into d from accounting.tax_distribution where tax_id = t.id and document_type = v_doc and account_id is not null order by id limit 1;
      -- the last tax takes what is left of the gross amount, so base + taxes = the amount taken
      v_part := case when v_i = v_n then v_gross - v_base - v_tax_sum
                     else round(v_base * (tx ->> 'amount')::numeric / v_excl, v_dec) end;
      v_tax_sum := v_tax_sum + v_part;
      continue when v_part = 0;
      v_parts := v_parts || jsonb_build_object('account_id', coalesce(d.account_id, (ln ->> 'account_id')::bigint), 'amount', v_part,
                                               'name', coalesce(t.label, t.name), 'tax_id', t.id, 'tax_base', v_base,
                                               'tax_tags', to_jsonb(coalesce(d.tags, '{}'::text[])), 'tax_distribution_id', d.id);
    end loop;
  end loop;
  if v_rest <> 0 and j.suspense_account_id is null then
    perform core.fail('amount_unmatched', format('%s of the statement line is not covered by matching rule "%s"', v_rest, mr.name),
                      'Make the last rule line take 100 percent, or set a suspense account on the journal.');
  end if;

  -- 2. the entry: the bank line, the counterpart lines (opposite sign), any remainder on the suspense account
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (s.company_id, s.journal_id, 'entry', s.date, s.party_id, v_scur, s.label) returning id into v_entry;
  v_bal := core.convert(s.amount, v_scur, v_ccy, s.company_id, s.date);
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, s.company_id, j.default_account_id, s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, s.amount);
  if v_rest <> 0 then
    v_parts := v_parts || jsonb_build_object('account_id', j.suspense_account_id, 'amount', v_rest, 'name', s.label);
  end if;
  for p in select x from jsonb_array_elements(v_parts) x loop
    v_bal := core.convert(-(p ->> 'amount')::numeric, v_scur, v_ccy, s.company_id, s.date);
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount,
                                         tax_ids, tax_id, tax_base, tax_tags, tax_distribution_id)
    values (v_entry, s.company_id, (p ->> 'account_id')::bigint, s.party_id, p ->> 'name', greatest(v_bal, 0), greatest(-v_bal, 0), v_scur,
            -(p ->> 'amount')::numeric,
            coalesce(array(select (x #>> '{}')::bigint from jsonb_array_elements(p -> 'tax_ids') x), '{}'),
            (p ->> 'tax_id')::bigint, -(p ->> 'tax_base')::numeric,
            coalesce(array(select jsonb_array_elements_text(p -> 'tax_tags')), '{}'), (p ->> 'tax_distribution_id')::bigint)
    returning id into v_last;
  end loop;
  -- conversion rounding: the last line balances the entry in company currency
  select sum(debit - credit) into v_bal from accounting.journal_line where journal_entry_id = v_entry;
  if v_bal <> 0 then
    update accounting.journal_line set debit = greatest(debit - credit - v_bal, 0), credit = greatest(credit - debit + v_bal, 0) where id = v_last;
  end if;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
  insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id) values (s.company_id, s.id, v_entry);
  perform core.emit('accounting.bank_statement_line.reconciled', 'accounting.bank_statement_line', s.id,
                    jsonb_build_object('journal_entry_id', v_entry, 'rule_id', mr.id, 'kind', 'rule'), s.company_id);
  return v_entry;
end $$;
comment on function accounting.matching_rule_apply(bigint, bigint) is '@action Reconcile a bank statement line with a matching rule: books the line against the rule''s counterpart lines (account, percent of what remains or a fixed amount, taxes included in the amount and split out, label), e.g. bank fees or interest; any remainder goes to the journal''s suspense account. Refused when the line does not meet the rule''s conditions. Returns the journal entry id. [when is_reconciled in (false)]';

create or replace function accounting.bank_line_unreconcile(p_line_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; m accounting.journal_entry; v_owned boolean; v_lines bigint[]; v_mode text;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if not s.is_reconciled then perform core.fail('line_not_reconciled', 'the statement line is not reconciled'); end if;
  select * into m from accounting.journal_entry where id = s.journal_entry_id;
  -- an entry booked for this line (statement_line_reconcile against open items, or matching_rule_apply): same journal,
  -- date and label, the line's amount on the bank account, and not a payment's own entry
  v_owned := m.id is not null and m.state = 'posted' and m.journal_id = s.journal_id and m.date = s.date and m.ref is not distinct from s.label
             and not exists (select 1 from accounting.payment p where p.journal_entry_id = m.id)
             and exists (select 1 from accounting.journal_line l join accounting.journal j on j.id = m.journal_id
                          where l.journal_entry_id = m.id and l.account_id = j.default_account_id and l.foreign_amount = s.amount);
  if v_owned then
    v_lines := array(select l.id from accounting.journal_line l join accounting.account a on a.id = l.account_id
                      where l.journal_entry_id = m.id and (a.is_reconcilable or a.type in ('receivable', 'payable')));
    if cardinality(v_lines) > 0 then
      perform core.trust_begin(); perform accounting.unreconcile(v_lines); perform core.trust_end();
    end if;
    begin
      -- back to draft and cancelled when the period is open and the journal is not hash-chained, else reversed today
      perform core.trust_begin(); perform accounting.journal_entry_reset_to_draft(m.id); perform accounting.journal_entry_cancel(m.id); perform core.trust_end();
      v_mode := 'cancelled';
    exception when sqlstate 'ERP01' then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(m.id, current_date, 'bank statement line unreconciled', true); perform core.trust_end();
      v_mode := 'reversed';
    end;
  else
    v_mode := 'unlinked';
  end if;
  update accounting.bank_statement_line set is_reconciled = false, journal_entry_id = null where id = s.id;
  delete from accounting.bank_statement_link where statement_line_id = s.id;
  perform core.emit('accounting.bank_statement_line.unreconciled', 'accounting.bank_statement_line', s.id,
                    jsonb_build_object('journal_entry_id', m.id, 'mode', v_mode), s.company_id);
  return v_mode;
end $$;
comment on function accounting.bank_line_unreconcile(bigint) is '@action Undo the reconciliation of a bank statement line. An entry booked for the line (against invoices, a write-off or a matching rule) is unmatched from the invoices and cancelled, or reversed when its period is locked or its journal hash-chained; a line linked to an existing payment is simply unlinked. Returns cancelled, reversed or unlinked. [when is_reconciled in (true)]';


-- Controls on approvals, entitlements, confirmed sales and purchases, the till, stock balances and public files
-- (tests/03_supply_chain.sql, 05_people_services.sql, 06_retail_web.sql, 26_media.sql):
--   * hr: leave and expense decisions go through hr.require_approver (the employee's manager or designated approver, or
--     an HR officer with write access to the row; never the employee themself); hr.expense_post checks the expense's
--     company; a submitted expense keeps its amount and booking outside actions; approved_by / second_approved_by /
--     journal_entry_id are action-only; hr.attendance_toggle for someone else needs write access to that employee.
--   * hr.leave_allocation.state is action-only and starts as draft: an HR officer's allocation for someone else is
--     approved at once, any other waits for hr.leave_allocation_approve; an approved allocation is changed by HR only.
--   * hr.attendance, hr.leave_allocation, hr.resume_line and hr.person_skill carry their employee's (or applicant's)
--     company_id; overtime is decided with hr.attendance_overtime_approve (manager or HR).
--   * sales: confirming locks the order; sales.sales_order.is_locked is action-only and
--     sales.order_set_locked unlocks with sales admin rights; the lines of a confirmed sales order keep their products,
--     quantities and prices outside actions.
--   * purchasing: confirming locks the order; is_locked / approved_by / approved_at are action-only;
--     purchasing.order_set_locked locks and unlocks (unlocking: purchasing admin); the lines of a confirmed order keep
--     their products, quantities and prices outside actions.
--   * pos: the session's cash counts and entry are action-only; a paid ticket's payments and amounts change only
--     through actions; refunds are capped per line at what it sold less what was refunded; a negative quantity is
--     only a refund line.
--   * inventory: stock_level quantity / reserved_qty are action-only, a balance keeps its keys and is deleted only when
--     empty; adjust, scrap, count_scan, apply_count, clear_count, mfg.unbuild check the location (and product);
--     inventory.replenish and crm.assign_leads stay within the request's companies.
--   * core.attachment: is_public is true only for a public slot, or set by someone with web write access who may change
--     the attached record. storage_key and a public file's storage_url are written by the upload endpoint through
--     core.attachment_store; a private file may still link to a file kept elsewhere.
-- Existing confirmed sales and purchase orders are locked. Existing allocations keep their state.

-- hr: the employee's company on attendances, allocations and résumé lines
alter table hr.resume_line add column if not exists company_id bigint references core.company;
alter table hr.attendance add column if not exists company_id bigint references core.company;
alter table hr.leave_allocation add column if not exists company_id bigint references core.company;
update hr.resume_line x set company_id = e.company_id from hr.employee e where e.id = x.employee_id and x.company_id is distinct from e.company_id;
update hr.attendance x set company_id = e.company_id from hr.employee e where e.id = x.employee_id and x.company_id is distinct from e.company_id;
update hr.leave_allocation x set company_id = e.company_id from hr.employee e where e.id = x.employee_id and x.company_id is distinct from e.company_id;
alter table hr.resume_line alter column company_id set not null, alter column company_id set default core.company_id();
alter table hr.attendance alter column company_id set not null, alter column company_id set default core.company_id();
alter table hr.leave_allocation alter column company_id set not null, alter column company_id set default core.company_id();
alter table hr.leave_allocation alter column state set default 'draft';
alter table hr.person_skill add column if not exists company_id bigint references core.company;
alter table hr.person_skill alter column company_id set default core.company_id();
update hr.person_skill x set company_id = coalesce((select company_id from hr.employee where id = x.employee_id), (select company_id from hr.applicant where id = x.applicant_id))
 where x.company_id is null;
comment on column hr.person_skill.company_id is 'Company of the employee or applicant (server set).';
comment on column hr.attendance.overtime_status is 'to_approve -> approved or refused, decided by the employee''s manager or an HR officer with hr.attendance_overtime_approve.';
comment on column hr.resume_line.company_id is 'Company of the employee (server set).';
comment on column hr.attendance.company_id is 'Company of the employee (server set).';
comment on table hr.leave_allocation is 'Entitlement: days of a leave type granted to an employee for a period. An HR officer''s allocation for someone else is approved at once; any other is a request an HR officer approves (hr.leave_allocation_approve). An approved allocation is changed by HR officers only. | flags: private';
comment on column hr.leave_allocation.state is '[action-only] draft -> approved (hr.leave_allocation_approve) or refused (hr.leave_allocation_refuse). Only approved allocations count in the balance.';
comment on column hr.leave_allocation.company_id is 'Company of the employee (server set).';
comment on column hr.leave.approved_by is '[action-only] Who gave the (first) approval (hr.leave_approve).';
comment on column hr.leave.second_approved_by is '[action-only] Who gave the second approval of a double-validation type (hr.leave_approve).';
comment on column hr.expense.approved_by is '[action-only] Who approved the expense (hr.expense_approve).';
comment on column hr.expense.journal_entry_id is '[action-only] The bill the expense was posted as (hr.expense_post).';

create or replace function hr.employee_company() returns trigger language plpgsql as $$
begin
  new.company_id := (select company_id from hr.employee where id = new.employee_id);
  return new;
end $$;
drop trigger if exists employee_company on hr.attendance;
drop trigger if exists employee_company on hr.resume_line;
create trigger employee_company before insert or update of employee_id, company_id on hr.attendance for each row execute function hr.employee_company();
create trigger employee_company before insert or update of employee_id, company_id on hr.resume_line for each row execute function hr.employee_company();

create or replace function hr.person_skill_company() returns trigger language plpgsql as $$
begin
  new.company_id := coalesce((select company_id from hr.employee where id = new.employee_id), (select company_id from hr.applicant where id = new.applicant_id), new.company_id);
  return new;
end $$;
drop trigger if exists person_skill_company on hr.person_skill;
create trigger person_skill_company before insert or update of employee_id, applicant_id, company_id on hr.person_skill for each row execute function hr.person_skill_company();

create or replace function hr.require_approver(p_kind text, p_id bigint, p_employee_id bigint, p_company_id bigint) returns void language plpgsql stable as $$
declare e hr.employee;
begin
  select * into e from hr.employee where id = p_employee_id;
  if core.uid() is not null and e.user_id = core.uid() then
    perform core.fail(p_kind || '_self_approval', format('you cannot decide on your own %s', case p_kind when 'leave' then 'time off' else p_kind end),
                      'Your manager, your designated approver or HR decides on it.');
  end if;
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if not (p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('hr.%s %s not found or not accessible', p_kind, p_id));
  end if;
  if core.uid() is not null and core.uid() in (case p_kind when 'leave' then e.leave_approver_id when 'expense' then e.expense_approver_id end,
                                               (select user_id from hr.employee where id = e.manager_id)) then
    return;
  end if;
  perform core.require('hr', 'admin');
  perform core.require_row('hr.' || p_kind, p_id, 'write');
end $$;
comment on function hr.require_approver(text, bigint, bigint, bigint) is 'Raises unless the current user may approve or refuse an employee''s leave, expense or attendance overtime (p_kind): the employee''s manager or designated approver, or an HR officer (hr admin) with write access to the row. Nobody decides on their own request.';

create or replace function hr.attendance_overtime_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() then return new; end if;
  if (tg_op = 'INSERT' and new.overtime_status <> 'to_approve') or (tg_op = 'UPDATE' and new.overtime_status is distinct from old.overtime_status) then
    perform core.fail('overtime_decision', 'overtime is approved or refused by the employee''s manager or HR', 'Call hr.attendance_overtime_approve.', 'overtime_status');
  end if;
  return new;
end $$;
drop trigger if exists attendance_overtime_guard on hr.attendance;
create trigger attendance_overtime_guard before insert or update of overtime_status on hr.attendance for each row execute function hr.attendance_overtime_guard();

create or replace function hr.attendance_overtime_approve(p_attendance_id bigint, p_approve boolean default true) returns text language plpgsql set app.action = 'on' as $$
declare a hr.attendance;
begin
  select * into a from hr.attendance where id = p_attendance_id for update;
  if not found then perform core.fail('not_found', 'attendance not found'); end if;
  perform hr.require_approver('attendance', a.id, a.employee_id, a.company_id);
  update hr.attendance set overtime_status = case when p_approve then 'approved' else 'refused' end where id = a.id;
  return case when p_approve then 'approved' else 'refused' end;
end $$;
comment on function hr.attendance_overtime_approve(bigint, boolean) is '@action Approve the overtime of an attendance, or refuse it with p_approve = false (the employee''s manager or an HR officer; never one''s own). Returns the new status.';

create or replace function hr.attendance_toggle(p_employee_id bigint default null, p_mode hr.check_in_method default 'manual') returns bigint
language plpgsql set app.action = 'on' as $$
declare v_emp bigint := coalesce(p_employee_id, hr.my_employee_id()); a hr.attendance; v_sched numeric; v_cal bigint; v_day numeric;
begin
  if v_emp is null then perform core.fail('no_employee', 'no employee is linked to the current user'); end if;
  if v_emp is distinct from hr.my_employee_id() then perform core.require_row('hr.employee', v_emp, 'write'); end if;
  select * into a from hr.attendance where employee_id = v_emp and checked_out_at is null for update;
  if not found then
    insert into hr.attendance (employee_id, check_in_method) values (v_emp, p_mode) returning * into a;
    return a.id;
  end if;
  update hr.attendance set checked_out_at = now(), check_out_method = p_mode where id = a.id;
  -- overtime of the day = hours worked that day beyond the schedule
  v_cal := hr.employee_calendar(v_emp, a.checked_in_at::date);
  if v_cal is not null then
    v_sched := core.work_hours(v_cal, date_trunc('day', a.checked_in_at), date_trunc('day', a.checked_in_at) + interval '1 day',
                               (select resource_id from hr.employee where id = v_emp));
    select coalesce(sum(extract(epoch from coalesce(checked_out_at, now()) - checked_in_at) / 3600.0), 0) into v_day
      from hr.attendance where employee_id = v_emp and checked_in_at::date = a.checked_in_at::date;
    update hr.attendance set overtime_hours = greatest(round(v_day - v_sched, 2), 0) where id = a.id;
  end if;
  return a.id;
end $$;
comment on function hr.attendance_toggle(bigint, hr.check_in_method) is '@action Clock in if the employee is out, clock out if in (default: the current user''s employee; someone else''s needs write access to that employee). Computes the day''s overtime on check-out. Returns the attendance id.';

create or replace function hr.leave_approve(p_leave_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare l hr.leave; t hr.leave_type; e hr.employee; v_new text; v_off bigint;
begin
  select * into l from hr.leave where id = p_leave_id for update;
  if not found then perform core.fail('not_found', 'time-off request not found'); end if;
  if l.state not in ('requested','approved_once') then perform core.fail('leave_state', format('request is %s', l.state)); end if;
  perform hr.require_approver('leave', l.id, l.employee_id, l.company_id);
  select * into t from hr.leave_type where id = l.leave_type_id;
  select * into e from hr.employee where id = l.employee_id;
  v_new := case when t.approval = 'both' and l.state = 'requested' then 'approved_once' else 'approved' end;
  if v_new = 'approved' then
    insert into core.time_off (resource_id, company_id, name, kind, period) values (e.resource_id, l.company_id, t.name, 'leave', l.period) returning id into v_off;
  end if;
  update hr.leave set state = v_new, time_off_id = v_off,
         approved_by = case when l.state = 'requested' then core.uid() else approved_by end,
         second_approved_by = case when l.state = 'approved_once' then core.uid() end
   where id = l.id;
  perform core.emit('hr.leave.' || v_new, 'hr.leave', l.id, jsonb_build_object('employee_id', l.employee_id, 'days', l.days), l.company_id);
  return v_new;
end $$;
comment on function hr.leave_approve(bigint) is '@action Approve a time-off request (the employee''s manager or designated approver, or an HR officer; never one''s own). Types with double validation need two calls. On final approval the absence is written to the employee''s calendar. Returns the new state. [when state in (requested, approved_once)]';

create or replace function hr.leave_refuse(p_leave_id bigint, p_reason text default null, p_cancel boolean default false) returns void
language plpgsql set app.action = 'on' as $$
declare l hr.leave;
begin
  select * into l from hr.leave where id = p_leave_id for update;
  if not found then perform core.fail('not_found', 'time-off request not found'); end if;
  if p_cancel then
    if l.employee_id is distinct from hr.my_employee_id() then
      perform core.require('hr', 'admin'); perform core.require_row('hr.leave', l.id, 'write');
    end if;
    if l.state = 'approved' and lower(l.period) < now() and core.perm_scope('hr', 'admin') is null and not core.is_maintenance() then
      perform core.fail('leave_started', 'time off that already started can only be cancelled by HR');
    end if;
  else
    perform hr.require_approver('leave', l.id, l.employee_id, l.company_id);
  end if;
  if l.state in ('refused','cancelled') then perform core.fail('leave_state', format('request is already %s', l.state)); end if;
  delete from core.time_off where id = l.time_off_id;
  update hr.leave set state = case when p_cancel then 'cancelled' else 'refused' end, reason = coalesce(p_reason, reason) where id = l.id;
end $$;
comment on function hr.leave_refuse(bigint, text, boolean) is '@action Refuse a time-off request (the employee''s manager or designated approver, or an HR officer), or with p_cancel cancel it (the employee themself before it starts, or HR). Frees the calendar and the balance. [when state in (requested, approved_once, approved)]';

create or replace function hr.leave_allocation_before() returns trigger language plpgsql as $$
declare v_user bigint; v_officer boolean;
begin
  select company_id, user_id into new.company_id, v_user from hr.employee where id = new.employee_id;
  if core.in_action() then return new; end if;
  v_officer := core.is_maintenance() or (core.perm_scope('hr', 'admin') = 'all' and v_user is distinct from core.uid());
  if tg_op = 'INSERT' then
    if v_officer then new.state := 'approved'; end if;
  elsif old.state <> 'draft' and not v_officer then
    perform core.fail('allocation_decided', format('an %s allocation is changed by an HR officer', old.state), 'Request a new allocation instead.');
  end if;
  return new;
end $$;
drop trigger if exists leave_allocation_before on hr.leave_allocation;
create trigger leave_allocation_before before insert or update on hr.leave_allocation for each row execute function hr.leave_allocation_before();

create or replace function hr.leave_allocation_approve(p_allocation_id bigint, p_approve boolean default true) returns text language plpgsql set app.action = 'on' as $$
declare a hr.leave_allocation;
begin
  perform core.require('hr', 'admin');
  perform core.require_row('hr.leave_allocation', p_allocation_id, 'write');
  select * into a from hr.leave_allocation where id = p_allocation_id for update;
  if not found then perform core.fail('not_found', 'allocation not found'); end if;
  if a.state <> 'draft' then perform core.fail('allocation_state', format('the allocation is already %s', a.state)); end if;
  if core.uid() is not null and (select user_id from hr.employee where id = a.employee_id) = core.uid() then
    perform core.fail('allocation_self_approval', 'you cannot decide on your own allocation', 'Another HR officer decides on it.');
  end if;
  update hr.leave_allocation set state = case when p_approve then 'approved' else 'refused' end where id = a.id;
  perform core.emit('hr.leave_allocation.' || case when p_approve then 'approved' else 'refused' end, 'hr.leave_allocation', a.id,
                    jsonb_build_object('employee_id', a.employee_id, 'days', a.days), a.company_id);
  return case when p_approve then 'approved' else 'refused' end;
end $$;
comment on function hr.leave_allocation_approve(bigint, boolean) is '@action Approve a requested time-off allocation (HR officers, never for themselves), or refuse it with p_approve = false. Only approved allocations count in the balance. Returns the new state. [when state in (draft)]';

create or replace function hr.expense_before() returns trigger language plpgsql as $$
begin
  if old.state in ('submitted','approved','posted','paid') and not core.in_action()
     and (new.employee_id, new.company_id, new.name, new.date, new.variant_id, new.quantity, new.total, new.currency_id, new.tax_ids, new.paid_by,
          new.account_id, new.analytic_distribution, new.reinvoice_sales_order_id)
         is distinct from (old.employee_id, old.company_id, old.name, old.date, old.variant_id, old.quantity, old.total, old.currency_id, old.tax_ids, old.paid_by,
          old.account_id, old.analytic_distribution, old.reinvoice_sales_order_id) then
    perform core.fail('expense_submitted', format('a %s expense cannot be changed', old.state), 'Refuse it to send it back to the employee, who corrects it and submits it again.');
  end if;
  return new;
end $$;
drop trigger if exists expense_before on hr.expense;
create trigger expense_before before update on hr.expense for each row execute function hr.expense_before();

create or replace function hr.expense_approve(p_expense_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare x hr.expense;
begin
  select * into x from hr.expense where id = p_expense_id for update;
  if not found then perform core.fail('not_found', 'expense not found'); end if;
  perform hr.require_approver('expense', x.id, x.employee_id, x.company_id);
  if x.state is distinct from 'submitted' then perform core.fail('expense_state', 'only submitted expenses can be approved'); end if;
  update hr.expense set state = 'approved', approved_by = core.uid() where id = x.id;
  perform core.emit('hr.expense.approved', 'hr.expense', x.id, '{}', x.company_id);
end $$;
comment on function hr.expense_approve(bigint) is '@action Approve a submitted expense (the employee''s manager or designated approver, or an HR officer; never one''s own). [when state in (submitted)]';

create or replace function hr.expense_post(p_expense_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare x hr.expense; e hr.employee; v_entry bigint; v_journal bigint; v_acc bigint; v_tax jsonb; v_excl numeric;
begin
  perform core.require('accounting', 'write');
  select * into x from hr.expense where id = p_expense_id for update;
  if not found then perform core.fail('not_found', 'expense not found'); end if;
  perform accounting.require_company_access(x.company_id);
  if x.state is distinct from 'approved' then perform core.fail('expense_state', 'only approved expenses can be posted'); end if;
  select * into e from hr.employee where id = x.employee_id;
  v_journal := coalesce(accounting.setting_id(x.company_id, 'expense_journal_id'), accounting.setting_id(x.company_id, 'purchase_journal_id'));
  v_acc := coalesce(x.account_id, accounting.product_account(x.variant_id, x.company_id, 'expense'), accounting.setting_id(x.company_id, 'expense_account_id'));
  if v_journal is null or v_acc is null then perform core.fail('missing_account', 'expense journal or account is not configured'); end if;
  -- total is tax-included: back out the tax, then book as a vendor bill on the employee
  v_tax := accounting.compute_taxes(x.tax_ids, x.total, 1, x.currency_id);
  v_excl := x.total - coalesce((select sum((t ->> 'amount')::numeric) from jsonb_array_elements(v_tax -> 'taxes') t), 0) * x.total / nullif((v_tax ->> 'total_included')::numeric, 0);
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, invoiced_on, date, ref, origin)
  values (x.company_id, v_journal, 'vendor_bill', e.party_id, x.currency_id, x.date, x.date, x.name, 'hr.expense:' || x.id) returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, variant_id, quantity, unit_price, tax_ids, analytic_distribution)
  values (v_entry, 'product', x.name, v_acc, x.variant_id, 1, round(v_excl, 2), x.tax_ids, x.analytic_distribution);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update hr.expense set state = 'posted', journal_entry_id = v_entry where id = x.id;
  perform core.emit('hr.expense.posted', 'hr.expense', x.id, jsonb_build_object('journal_entry_id', v_entry), x.company_id);
  return v_entry;
end $$;
comment on function hr.expense_post(bigint) is '@action Post an approved expense to accounting as a bill payable to the employee (taxes backed out of the tax-included total). Reimburse it with accounting.register_payment. Returns the journal entry id. [when state in (approved)]';

-- sales: confirmed orders are locked and keep their lines
comment on column sales.sales_order.is_locked is '[action-only] A locked order cannot be changed. Confirming locks it; sales.order_set_locked locks or unlocks it (unlocking needs sales admin rights).';

create or replace function sales.line_before() returns trigger language plpgsql as $$
declare o sales.sales_order; p record; v_tax jsonb;
begin
  select * into o from sales.sales_order where id = new.order_id;
  -- (what other records maintain on a line, such as hours delivered from timesheets, arrives through their triggers)
  if o.is_locked and not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1 then perform core.fail('order_locked', 'the order is locked'); end if;
  if o.state = 'cancelled' and not core.in_action() then perform core.fail('order_cancelled', 'the order is cancelled'); end if;
  -- a confirmed order is what the customer agreed to: its products, quantities and prices change only through actions
  if o.state = 'confirmed' and not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1
     and (tg_op = 'INSERT' or (new.order_id, new.kind, new.variant_id, new.quantity, new.unit_id, new.unit_price, new.discount, new.tax_ids)
                              is distinct from (old.order_id, old.kind, old.variant_id, old.quantity, old.unit_id, old.unit_price, old.discount, old.tax_ids)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed order cannot be changed', 'Cancel the order and confirm a corrected one.');
  end if;
  if new.kind <> 'product' then
    new.net_amount := 0; new.tax_amount := 0; new.gross_amount := 0; new.quantity := 0; return new;
  end if;
  if new.variant_id is not null then
    select pr.name, pr.unit_id, pr.sales_description, pr.delivery_lead_days, v.cost, v.sku into p
      from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
    new.unit_id := coalesce(new.unit_id, p.unit_id);
    new.name := coalesce(new.name, concat_ws(' ', '[' || p.sku || ']', p.name) || coalesce(E'\n' || p.sales_description, ''));
    if tg_op = 'INSERT' then new.lead_days := coalesce(nullif(new.lead_days, 0), p.delivery_lead_days); end if;
    new.unit_cost := coalesce(new.unit_cost, core.unit_convert(1, new.unit_id, p.unit_id) * p.cost * o.currency_rate);
    if new.unit_price is null then
      new.unit_price := catalog.price(new.variant_id, core.unit_convert(new.quantity, new.unit_id, p.unit_id), o.price_list_id, o.ordered_at::date)
                        * core.unit_convert(1, new.unit_id, p.unit_id);
      if o.price_list_id is null then  -- list price is in company currency
        new.unit_price := round(new.unit_price * o.currency_rate, 6);
      end if;
    end if;
    if new.tax_ids is null then
      new.tax_ids := accounting.default_taxes(new.variant_id, 'sale', o.company_id, o.tax_regime_id);
    end if;
  end if;
  new.unit_price := coalesce(new.unit_price, 0);
  new.tax_ids := coalesce(new.tax_ids, '{}');
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  new.tax_amount      := new.gross_amount - new.net_amount;
  return new;
end $$;

create or replace function sales.line_delete_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and not core.is_maintenance() and pg_trigger_depth() = 1
     and exists (select 1 from sales.sales_order where id = old.order_id and (state = 'confirmed' or is_locked)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed or locked order cannot be deleted', 'Cancel the order and confirm a corrected one.');
  end if;
  return old;
end $$;
drop trigger if exists line_delete_guard on sales.sales_order_line;
create trigger line_delete_guard before delete on sales.sales_order_line
  for each row execute function sales.line_delete_guard();

create or replace function sales.order_before() returns trigger language plpgsql as $$
declare t accounting.party_terms;
begin
  if tg_op = 'INSERT' then
    select * into t from accounting.party_terms where party_id = core.account_holder(new.party_id) and company_id = new.company_id;
    new.price_list_id := coalesce(new.price_list_id, t.price_list_id);
    new.payment_term_id := coalesce(new.payment_term_id, t.customer_payment_term_id);
    new.invoice_party_id := coalesce(new.invoice_party_id,
      (select id from core.party where parent_id = core.account_holder(new.party_id) and address_type = 'invoice' and active order by id limit 1), new.party_id);
    new.shipping_party_id := coalesce(new.shipping_party_id,
      (select id from core.party where parent_id = core.account_holder(new.party_id) and address_type = 'delivery' and active order by id limit 1), new.party_id);
    new.tax_regime_id := coalesce(new.tax_regime_id, t.tax_regime_id,
                                       accounting.detect_tax_regime(new.company_id, new.party_id, new.shipping_party_id));
    if new.currency_id is null then
      new.currency_id := coalesce((select currency_id from catalog.price_list where id = new.price_list_id),
                                  (select currency_id from core.company where id = new.company_id));
    end if;
    new.currency_rate := core.rate(new.currency_id, new.company_id, new.ordered_at::date);
    new.warehouse_id := coalesce(new.warehouse_id, (select id from inventory.warehouse where company_id = new.company_id and active order by sequence, id limit 1));
    new.team_id := coalesce(new.team_id, (select team_id from crm.team_member where user_id = new.owner_id and active order by id limit 1));
    new.name := coalesce(new.name, core.next_number('sales.order', new.company_id, current_date, 'S'));
  elsif old.is_locked and new.is_locked and not core.in_action() and not core.is_maintenance() then
    perform core.fail('order_locked', 'the order is locked', 'Unlock it first (sales.order_set_locked).');
  end if;
  return new;
end $$;

create or replace function sales.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; l record; v_dest bigint; v_movement bigint; v_limit numeric; v_due numeric;
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  select * into o from sales.sales_order where id = p_order_id for update;
  if not found then perform core.fail('not_found', format('sales order %s not found', p_order_id)); end if;
  if o.state not in ('draft','sent') then perform core.fail('order_not_quotation', format('order is %s; only draft or sent quotations can be confirmed', o.state)); end if;
  if not exists (select 1 from sales.sales_order_line where order_id = o.id and kind = 'product') then
    perform core.fail('order_empty', 'the quotation has no product line');
  end if;
  if o.requires_signature and o.signed_at is null then
    perform core.fail('signature_required', 'the customer must sign the quotation first');
  end if;
  select credit_limit into v_limit from accounting.party_terms where party_id = core.account_holder(o.party_id) and company_id = o.company_id;
  if v_limit is not null then
    select coalesce(receivable, 0) into v_due from accounting.party_balance where party_id = core.account_holder(o.party_id) and company_id = o.company_id;
    if coalesce(v_due, 0) + o.gross_total / o.currency_rate > v_limit then
      perform core.fail('credit_limit', format('customer credit limit of %s would be exceeded', v_limit), 'Collect outstanding invoices or raise accounting.party_terms.credit_limit.');
    end if;
  end if;
  update sales.sales_order set state = 'confirmed', is_locked = true, ordered_at = now() where id = o.id;

  -- deliveries for goods (stock rules decide the path; consumables are moved without reservation)
  v_dest := inventory.virtual_location('customer', o.company_id);
  for l in select sl.*, p.kind as product_kind, p.service_creates
             from sales.sales_order_line sl join catalog.variant v on v.id = sl.variant_id join catalog.product p on p.id = v.product_id
            where sl.order_id = o.id and sl.kind = 'product' and sl.quantity > 0 order by sl.sequence, sl.id loop
    if l.product_kind = 'goods' and o.warehouse_id is not null then
      v_movement := inventory.replenish(l.variant_id, l.quantity, l.unit_id, v_dest, o.name, 'sales.sales_order:' || o.id, o.company_id,
                                  o.shipping_party_id, coalesce(o.promised_at, now() + make_interval(days => l.lead_days::int)),
                                  o.warehouse_id, l.route_ids,
                                  jsonb_build_object('carrier_id', o.carrier_id, 'ship_policy', o.ship_policy, 'description', l.name));
      update inventory.movement set sales_order_line_id = l.id where id = v_movement;
    end if;
  end loop;
  perform core.trust_begin(); perform inventory.transfer_confirm(t.id) from inventory.transfer t where t.group_key = 'sales.sales_order:' || o.id and t.state = 'draft'; perform core.trust_end();
  if o.lead_id is not null then
    perform core.trust_begin(); perform crm.lead_won(o.lead_id) from crm.lead where id = o.lead_id and status = 'open'; perform core.trust_end();
  end if;
  perform sales.grant_points(o.id);
  perform sales.refresh_order(o.id);
  -- other domains (project tasks, event registrations, course access ...) react to this event
  perform core.emit('sales.sales_order.confirmed', 'sales.sales_order', o.id, jsonb_build_object('name', o.name, 'party_id', o.party_id, 'gross_total', o.gross_total), o.company_id);
  return o.name;
end $$;
comment on function sales.order_confirm(bigint) is '@action Confirm a quotation into a sales order: checks credit limit and signature, creates and reserves the delivery for goods, locks the order, marks the linked opportunity won. Returns the order number. [when state in (draft, sent)]';

create or replace function sales.order_set_locked(p_order_id bigint, p_locked boolean default true) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  if not p_locked then perform core.require('sales', 'admin'); end if;
  update sales.sales_order set is_locked = p_locked where id = p_order_id and state = 'confirmed';
  if not found then perform core.fail('order_not_confirmed', 'only confirmed orders are locked or unlocked'); end if;
end $$;
comment on function sales.order_set_locked(bigint, boolean) is '@action Lock a confirmed order against changes, or unlock it (sales admin rights) to edit its header and line details. Products, quantities and prices of a confirmed order stay as confirmed either way. [when state in (confirmed)]';

select set_config('app.action', 'on', true);
update sales.sales_order set is_locked = true where state = 'confirmed' and not is_locked;
select set_config('app.action', '', true);

-- purchasing: confirmed orders are locked and keep their lines
comment on column purchasing.purchase_order.is_locked is '[action-only] A locked order cannot be changed. Confirming locks it; purchasing.order_set_locked locks or unlocks it (unlocking needs purchasing admin rights).';
comment on column purchasing.purchase_order.approved_by is '[action-only] Who confirmed the order (purchasing.order_confirm).';
comment on column purchasing.purchase_order.approved_at is '[action-only] When the order was confirmed (purchasing.order_confirm).';

create or replace function purchasing.line_before() returns trigger language plpgsql as $$
declare o purchasing.purchase_order; p record; sp catalog.supplier_price; v_tax jsonb;
begin
  select * into o from purchasing.purchase_order where id = new.order_id;
  if o.is_locked and not core.in_action() then perform core.fail('order_locked', 'the order is locked'); end if;
  -- a confirmed order is what the vendor agreed to: its products, quantities and prices change only through actions
  if o.state in ('confirmed','cancelled') and not core.in_action()
     and (tg_op = 'INSERT' or (new.order_id, new.kind, new.variant_id, new.quantity, new.unit_id, new.unit_price, new.discount, new.tax_ids)
                              is distinct from (old.order_id, old.kind, old.variant_id, old.quantity, old.unit_id, old.unit_price, old.discount, old.tax_ids)) then
    perform core.fail('order_confirmed', format('the lines of a %s order cannot be changed', o.state), 'Cancel the order and confirm a corrected one.');
  end if;
  if new.kind <> 'product' then
    new.net_amount := 0; new.tax_amount := 0; new.gross_amount := 0; new.quantity := 0; return new;
  end if;
  select pr.name, pr.unit_id, coalesce(pr.purchase_unit_id, pr.unit_id) as po_unit, pr.purchase_description, v.cost, v.sku into p
    from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
  new.unit_id := coalesce(new.unit_id, p.po_unit);
  sp := purchasing.vendor_price(new.variant_id, o.party_id, core.unit_convert(new.quantity, new.unit_id, p.unit_id), o.ordered_at::date);
  new.name := coalesce(new.name, concat_ws(' ', '[' || coalesce(sp.supplier_sku, p.sku) || ']', coalesce(sp.supplier_name, p.name)) || coalesce(E'\n' || p.purchase_description, ''));
  if new.unit_price is null then
    new.unit_price := case when sp.id is not null
                           then core.convert(sp.price * (1 - sp.discount / 100.0), sp.currency_id, o.currency_id, o.company_id, o.ordered_at::date)
                           else round(p.cost * o.currency_rate, 6) end * core.unit_convert(1, new.unit_id, p.unit_id);
  end if;
  new.planned_at := coalesce(new.planned_at, o.planned_at, o.ordered_at + make_interval(days => coalesce(sp.lead_days, 0)));
  if new.tax_ids is null then
    new.tax_ids := accounting.default_taxes(new.variant_id, 'purchase', o.company_id, o.tax_regime_id);
  end if;
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  new.tax_amount      := new.gross_amount - new.net_amount;
  return new;
end $$;

create or replace function purchasing.line_delete_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and exists (select 1 from purchasing.purchase_order where id = old.order_id and (state in ('confirmed','cancelled') or is_locked)) then
    perform core.fail('order_confirmed', 'the lines of a confirmed or locked order cannot be deleted', 'Cancel the order and confirm a corrected one.');
  end if;
  return old;
end $$;
drop trigger if exists line_delete_guard on purchasing.purchase_order_line;
create trigger line_delete_guard before delete on purchasing.purchase_order_line
  for each row execute function purchasing.line_delete_guard();

create or replace function purchasing.order_confirm(p_order_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare o purchasing.purchase_order; ot inventory.transfer_type; v_transfer bigint; l record; v_movement bigint; v_dest bigint; v_src bigint; v_ccy_dec int;
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  select * into o from purchasing.purchase_order where id = p_order_id for update;
  if not found then perform core.fail('not_found', format('purchase order %s not found', p_order_id)); end if;
  if o.state not in ('draft','sent') then perform core.fail('order_not_rfq', format('order is %s; only draft or sent RFQs can be confirmed', o.state)); end if;
  if not exists (select 1 from purchasing.purchase_order_line where order_id = o.id and kind = 'product') then
    perform core.fail('order_empty', 'the RFQ has no product line');
  end if;
  update purchasing.purchase_order set state = 'confirmed', is_locked = true, approved_by = core.uid(), approved_at = now() where id = o.id;
  select * into ot from inventory.transfer_type where id = o.transfer_type_id;
  if ot.id is not null and exists (select 1 from purchasing.purchase_order_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
                                    where pl.order_id = o.id and p.kind = 'goods') then
    v_src := inventory.virtual_location('supplier', o.company_id);
    v_dest := coalesce(o.dest_location_id, ot.default_dest_location_id);
    insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, scheduled_at, origin, group_key)
    values (o.company_id, ot.id, o.party_id, v_src, v_dest, coalesce(o.planned_at, now()), o.name, 'purchasing.purchase_order:' || o.id)
    returning id into v_transfer;
    for l in select pl.*, p.unit_id as product_unit from purchasing.purchase_order_line pl join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
              where pl.order_id = o.id and pl.kind = 'product' and p.kind = 'goods' and pl.quantity > 0 order by pl.sequence, pl.id loop
      insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, scheduled_at,
                                  origin, group_key, party_id, purchase_order_line_id, description, unit_cost)
      values (o.company_id, v_transfer, l.variant_id, l.unit_id, l.quantity, v_src, v_dest, coalesce(l.planned_at, now()),
              o.name, coalesce(l.group_key, 'purchasing.purchase_order:' || o.id), o.party_id, l.id, l.name,
              purchasing.order_unit_cost(l.id))
      returning id into v_movement;
      -- to-order supply: the stock movements waiting for this purchase are chained to the receipt
      if l.group_key is not null then
        insert into inventory.movement_link (from_movement_id, to_movement_id)
        select v_movement, d.id from inventory.movement d
         where d.group_key = l.group_key and d.variant_id = l.variant_id and d.source_location_id = v_dest
           and d.supply_method = 'to_order' and d.state not in ('done','cancelled')
        on conflict do nothing;
      end if;
    end loop;
    perform core.trust_begin(); perform inventory.transfer_confirm(v_transfer); perform core.trust_end();
  end if;
  perform purchasing.refresh_order(o.id);
  perform core.emit('purchasing.purchase_order.confirmed', 'purchasing.purchase_order', o.id, jsonb_build_object('name', o.name, 'party_id', o.party_id, 'gross_total', o.gross_total), o.company_id);
  return o.name;
end $$;
comment on function purchasing.order_confirm(bigint) is '@action Confirm an RFQ into a purchase order, lock it and create the incoming receipt for its goods. Returns the order number. [when state in (draft, sent)]';

create or replace function purchasing.order_set_locked(p_order_id bigint, p_locked boolean default true) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('purchasing.purchase_order', p_order_id, 'write');
  if not p_locked then perform core.require('purchasing', 'admin'); end if;
  update purchasing.purchase_order set is_locked = p_locked where id = p_order_id and state = 'confirmed';
  if not found then perform core.fail('order_not_confirmed', 'only confirmed purchase orders are locked or unlocked'); end if;
end $$;
comment on function purchasing.order_set_locked(bigint, boolean) is '@action Lock a confirmed purchase order against changes, or unlock it (purchasing admin rights) to edit its header and line details. Products, quantities and prices of a confirmed order stay as confirmed either way. [when state in (confirmed)]';

select set_config('app.action', 'on', true);
update purchasing.purchase_order set is_locked = true where state = 'confirmed' and not is_locked;
select set_config('app.action', '', true);

-- pos: the drawer's counts, a paid ticket's money, refunds within what was sold
comment on column pos.session.cash_opening is '[action-only] Cash counted in the drawer at opening (pos.session_open).';
comment on column pos.session.cash_closing_counted is '[action-only] Cash counted in the drawer at closing (pos.session_close).';
comment on column pos.session.cash_closing_expected is '[action-only] Cash the drawer should hold at closing: the opening count plus the cash payments (pos.session_close).';
comment on column pos.session.journal_entry_id is '[action-only] The entry that posted the session (pos.session_close).';
comment on table pos.payment is 'A payment on a POS ticket (negative amount with is_change = cash returned). The payments of a paid ticket change only through actions.';
comment on table pos.sale_line is 'Line of a POS ticket. unit_price and tax_ids default from the register''s price list and the product. prep_state drives kitchen/bar displays. A negative quantity only refunds a line of a paid ticket (refund_of_line_id, pos.sale_refund).';

create or replace function pos.refunded_qty(p_line_id bigint, p_except_line_id bigint default null) returns numeric language sql stable as $$
  select coalesce(sum(-l.quantity), 0) from pos.sale_line l join pos.sale s on s.id = l.sale_id
   where l.refund_of_line_id = p_line_id and s.state <> 'cancelled' and l.id is distinct from p_except_line_id
$$;
comment on function pos.refunded_qty(bigint, bigint) is 'Quantity of a ticket line already taken back by refund tickets that are not cancelled (leaving one refund line out).';

create or replace function pos.line_before() returns trigger language plpgsql as $$
declare o pos.sale; v_tax jsonb; p record; r pos.sale_line;
begin
  select * into o from pos.sale where id = new.sale_id;
  if o.state <> 'draft' and not core.in_action() then perform core.fail('order_not_draft', 'a paid ticket cannot be changed', 'Refund it with pos.sale_refund.'); end if;
  -- a refund line takes back what the refunded line sold, at its price, and never more than is left of it
  if new.refund_of_line_id is not null then
    select * into r from pos.sale_line where id = new.refund_of_line_id for update;
    if not found or not exists (select 1 from pos.sale where id = r.sale_id and state in ('paid','done')) then
      perform core.fail('not_found', 'the refunded line is not on a paid ticket', null, 'refund_of_line_id');
    end if;
    new.variant_id := r.variant_id; new.unit_price := r.unit_price; new.discount := r.discount; new.tax_ids := r.tax_ids;
    if new.quantity > 0 or -new.quantity > r.quantity - pos.refunded_qty(r.id, new.id) then
      perform core.fail('refund_exceeds', format('%s: %s left to refund, %s asked', r.name, trim_scale(r.quantity - pos.refunded_qty(r.id, new.id)), trim_scale(-new.quantity)),
                        'Refund at most what was sold less what was already refunded.', 'quantity');
    end if;
  elsif new.quantity < 0 then
    -- goods come back against the ticket that sold them
    perform core.fail('quantity_negative', 'a negative quantity is a refund', 'Refund the paid ticket with pos.sale_refund.', 'quantity');
  end if;
  select pr.name, pr.unit_id into p from catalog.variant v join catalog.product pr on pr.id = v.product_id where v.id = new.variant_id;
  new.name := coalesce(new.name, p.name);
  new.unit_price := coalesce(new.unit_price, catalog.price(new.variant_id, abs(new.quantity), o.price_list_id, o.ordered_at::date));
  new.tax_ids := coalesce(new.tax_ids, accounting.default_taxes(new.variant_id, 'sale', o.company_id, o.tax_regime_id));
  v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, o.currency_id);
  new.net_amount := (v_tax ->> 'total_excluded')::numeric;
  new.gross_amount    := (v_tax ->> 'total_included')::numeric;
  return new;
end $$;

drop trigger if exists payment_after_upd on pos.payment;
drop trigger if exists payment_after_del on pos.payment;
create trigger payment_after_upd after update on pos.payment referencing new table as changed for each statement execute function pos.line_after();
create trigger payment_after_del after delete on pos.payment referencing old table as changed for each statement execute function pos.line_after();

create or replace function pos.payment_guard() returns trigger language plpgsql as $$
begin
  if not core.in_action() and exists (select 1 from pos.sale where id in (old.sale_id, new.sale_id) and state <> 'draft') then
    perform core.fail('sale_paid', 'the payments of a paid ticket cannot be changed', 'Refund the ticket with pos.sale_refund.');
  end if;
  return coalesce(new, old);
end $$;
drop trigger if exists payment_guard on pos.payment;
create trigger payment_guard before insert or update or delete on pos.payment for each row execute function pos.payment_guard();

create or replace function pos.sale_guard() returns trigger language plpgsql as $$
begin
  if old.state <> 'draft' and not core.in_action()
     and (new.session_id, new.company_id, new.party_id, new.currency_id, new.price_list_id, new.tax_regime_id, new.net_total, new.tax_total, new.gross_total,
          new.paid_amount, new.tip_amount, new.to_invoice, new.invoice_id, new.refund_of_id, new.transfer_id)
         is distinct from (old.session_id, old.company_id, old.party_id, old.currency_id, old.price_list_id, old.tax_regime_id, old.net_total, old.tax_total, old.gross_total,
          old.paid_amount, old.tip_amount, old.to_invoice, old.invoice_id, old.refund_of_id, old.transfer_id) then
    perform core.fail('order_not_draft', 'a paid ticket cannot be changed', 'Refund it with pos.sale_refund.');
  end if;
  return new;
end $$;
drop trigger if exists sale_guard on pos.sale;
create trigger sale_guard before update on pos.sale for each row execute function pos.sale_guard();

create or replace function pos.session_open(p_register_id bigint, p_cash_opening numeric default 0, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_id bigint; c pos.register;
begin
  perform core.require('pos', 'write');
  perform core.require_row('pos.register', p_register_id, 'read');
  select * into c from pos.register where id = p_register_id and active;
  if not found then perform core.fail('not_found', 'register not found'); end if;
  select id into v_id from pos.session where register_id = p_register_id and state <> 'closed';
  if v_id is not null then return v_id; end if;
  insert into pos.session (company_id, register_id, cash_opening, opening_note, name)
  values (c.company_id, c.id, p_cash_opening, p_note, core.next_number('pos.session', c.company_id, current_date, 'POS/'))
  returning id into v_id;
  return v_id;
end $$;
comment on function pos.session_open(bigint, numeric, text) is '@action Open a session on a register with the counted opening cash (returns the already-open session if there is one). Returns the session id.';

create or replace function pos.sale_sync(p_session_id bigint, p_order jsonb) returns bigint language plpgsql set app.action = 'on' as $$
declare v_id bigint;
begin
  perform core.require_row('pos.session', p_session_id, 'write');
  select id into v_id from pos.sale where uuid = (p_order ->> 'uuid')::uuid;
  if v_id is not null then return v_id; end if;
  insert into pos.sale (session_id, uuid, party_id, employee_id, table_id, guests, service, source, note, to_invoice, tip_amount, ordered_at)
  values (p_session_id, coalesce((p_order ->> 'uuid')::uuid, gen_random_uuid()), (p_order ->> 'party_id')::bigint, (p_order ->> 'employee_id')::bigint,
          (p_order ->> 'table_id')::bigint, (p_order ->> 'guests')::int, coalesce(p_order ->> 'service', 'counter'), coalesce(p_order ->> 'source', 'pos'),
          p_order ->> 'note', coalesce((p_order ->> 'to_invoice')::boolean, false), coalesce((p_order ->> 'tip_amount')::numeric, 0),
          coalesce((p_order ->> 'ordered_at')::timestamptz, now()))
  returning id into v_id;
  insert into pos.sale_line (sale_id, variant_id, quantity, unit_price, discount, note, lot_names, course)
  select v_id, (x ->> 'variant_id')::bigint, coalesce((x ->> 'quantity')::numeric, 1), (x ->> 'unit_price')::numeric, coalesce((x ->> 'discount')::numeric, 0),
         x ->> 'note', coalesce((select array_agg(v) from jsonb_array_elements_text(x -> 'lot_names') v), '{}'), coalesce((x ->> 'course')::smallint, 1)
    from jsonb_array_elements(p_order -> 'lines') x;
  if p_order ? 'payments' then perform core.trust_begin(); perform pos.sale_pay(v_id, p_order -> 'payments'); perform core.trust_end(); end if;
  return v_id;
end $$;
comment on function pos.sale_sync(bigint, jsonb) is '@action Push a complete ticket from an (offline) POS client in one call: {uuid, party_id?, table_id?, service?, to_invoice?, lines:[{variant_id, quantity, unit_price?, discount?, note?, lot_names?}], payments?:[{payment_method_id, amount}]}. Idempotent on uuid. Returns the ticket id.';

create or replace function pos.sale_refund(p_sale_id bigint, p_quantities jsonb default null) returns bigint language plpgsql set app.action = 'on' as $$
declare o pos.sale; v_new bigint; v_session bigint; l record; v_qty numeric;
begin
  perform core.require_row('pos.sale', p_sale_id, 'write');
  select * into o from pos.sale where id = p_sale_id for update;
  if o.state not in ('paid','done') then perform core.fail('order_not_paid', 'only paid tickets can be refunded'); end if;
  select id into v_session from pos.session where register_id = (select register_id from pos.session where id = o.session_id) and state = 'open';
  if v_session is null then perform core.fail('session_closed', 'open a session on this register first'); end if;
  -- each line gives back at most what it sold less what earlier refunds (not cancelled) took back
  for l in select sl.*, sl.quantity - pos.refunded_qty(sl.id) as refundable from pos.sale_line sl where sl.sale_id = o.id and sl.quantity > 0 order by sl.id loop
    v_qty := coalesce((p_quantities ->> l.id::text)::numeric, case when p_quantities is null then l.refundable else 0 end);
    continue when v_qty <= 0;
    if v_qty > l.refundable then
      perform core.fail('refund_exceeds', format('%s: %s left to refund, %s asked', l.name, trim_scale(l.refundable), trim_scale(v_qty)),
                        'Refund at most what was sold less what was already refunded.', 'quantities');
    end if;
    if v_new is null then
      insert into pos.sale (session_id, party_id, refund_of_id, to_invoice, price_list_id, tax_regime_id)
      values (v_session, o.party_id, o.id, o.to_invoice, o.price_list_id, o.tax_regime_id) returning id into v_new;
    end if;
    insert into pos.sale_line (sale_id, variant_id, name, quantity, unit_price, discount, tax_ids, refund_of_line_id)
    values (v_new, l.variant_id, l.name, -v_qty, l.unit_price, l.discount, l.tax_ids, l.id);
  end loop;
  if v_new is null then perform core.fail('nothing_to_refund', 'nothing is left to refund on this ticket', 'Its lines were already refunded.'); end if;
  return v_new;
end $$;
comment on function pos.sale_refund(bigint, jsonb) is '@action Create a draft refund ticket for a paid ticket (what is left to refund of all lines, or p_quantities = {"<line_id>": qty}); a line is never refunded beyond what it sold. Pay it with pos.sale_pay using negative amounts to return the money and restock the goods. Returns the refund ticket id. [when state in (paid, done)]';

-- inventory: balances follow stock movements; stock actions check the location and the request's companies
comment on column inventory.stock_level.quantity is '[action-only] On-hand quantity, maintained by stock movements (inventory.adjust to correct a count).';
comment on column inventory.stock_level.reserved_qty is '[action-only] Part of quantity reserved for confirmed stock movements (server maintained).';

create or replace function inventory.stock_level_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    if old.quantity <> 0 or old.reserved_qty <> 0 then
      perform core.fail('stock_level_locked', 'a stock balance holding stock cannot be deleted', 'Move or adjust the stock to zero first (inventory.adjust).');
    end if;
  elsif (new.company_id, new.variant_id, new.location_id, new.lot_id, new.package_id, new.owner_id)
        is distinct from (old.company_id, old.variant_id, old.location_id, old.lot_id, old.package_id, old.owner_id) then
    perform core.fail('stock_level_locked', 'a stock balance stays on its product, location, lot, package and owner', 'Move stock with a transfer.');
  end if;
  return coalesce(new, old);
end $$;
drop trigger if exists stock_level_guard on inventory.stock_level;
create trigger stock_level_guard before update or delete on inventory.stock_level for each row execute function inventory.stock_level_guard();

create or replace function inventory.adjust(p_variant_id bigint, p_location_id bigint, p_counted_qty numeric, p_lot_id bigint default null, p_reason text default 'Inventory adjustment')
returns bigint language plpgsql set app.action = 'on' as $$
declare v_cur numeric; v_diff numeric; v_company bigint; v_loss bigint; v_movement bigint; v_unit bigint;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select company_id into v_company from inventory.location where id = p_location_id and kind = 'internal';
  if not found then perform core.fail('location_invalid', 'adjustments are only possible on internal locations'); end if;
  v_company := coalesce(v_company, core.company_id());
  select coalesce(sum(quantity), 0) into v_cur from inventory.stock_level
   where variant_id = p_variant_id and location_id = p_location_id and lot_id is not distinct from p_lot_id;
  v_diff := p_counted_qty - v_cur;
  update inventory.stock_level set counted_qty = null, count_due_on = null
   where variant_id = p_variant_id and location_id = p_location_id and lot_id is not distinct from p_lot_id;
  if v_diff = 0 then return null; end if;
  v_loss := inventory.virtual_location('inventory_loss', v_company);
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, is_inventory, reason)
  values (v_company, p_variant_id, v_unit, abs(v_diff), 'confirmed',
          case when v_diff > 0 then v_loss else p_location_id end, case when v_diff > 0 then p_location_id else v_loss end, true, p_reason)
  returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, abs(v_diff), p_lot_id,
          case when v_diff > 0 then v_loss else p_location_id end, case when v_diff > 0 then p_location_id else v_loss end);
  perform inventory.movement_done(v_movement);
  return v_movement;
end $$;
comment on function inventory.adjust(bigint, bigint, numeric, bigint, text) is '@action Set the counted on-hand quantity of a variant at an internal location (optionally one lot). Books the difference as a stock movement from/to the inventory-loss location. Returns the adjustment movement id, or null when the count matches.';

create or replace function inventory.scrap(p_variant_id bigint, p_quantity numeric, p_location_id bigint, p_lot_id bigint default null, p_reason text default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_company bigint; v_scrap bigint; v_movement bigint; v_unit bigint;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select coalesce(company_id, core.company_id()) into v_company from inventory.location where id = p_location_id;
  select id into v_scrap from inventory.location where is_scrap and company_id is not distinct from v_company limit 1;
  if v_scrap is null then
    insert into inventory.location (name, kind, company_id, is_scrap) values ('Scrap', 'inventory_loss', v_company, true) returning id into v_scrap;
  end if;
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, is_scrap, reason)
  values (v_company, p_variant_id, v_unit, p_quantity, 'confirmed', p_location_id, v_scrap, true, p_reason) returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, p_quantity, p_lot_id, p_location_id, v_scrap);
  perform inventory.movement_done(v_movement);
  return v_movement;
end $$;
comment on function inventory.scrap(bigint, numeric, bigint, bigint, text) is '@action Scrap a quantity of a variant from a location (damaged, expired). Returns the scrap movement id.';

create or replace function mfg.unbuild(p_variant_id bigint, p_quantity numeric, p_location_id bigint, p_bom_id bigint default null, p_lot_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_bom bigint; v_company bigint; v_prod bigint; v_mo bigint; c record; v_movement bigint; b mfg.bom; v_unit bigint;
begin
  perform core.require('mfg', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  select coalesce(company_id, core.company_id()) into v_company from inventory.location where id = p_location_id;
  v_bom := coalesce(p_bom_id, mfg.find_bom(p_variant_id, v_company));
  if v_bom is null then perform core.fail('no_bom', 'no bill of materials found to unbuild this product'); end if;
  select * into b from mfg.bom where id = v_bom;
  v_prod := inventory.virtual_location('production', v_company);
  insert into mfg.production_order (company_id, kind, state, variant_id, quantity, unit_id, bom_id, source_location_id, dest_location_id, lot_id, name, started_at, finished_at, produced_qty)
  values (v_company, 'unbuild', 'done', p_variant_id, p_quantity, b.unit_id, v_bom, p_location_id, p_location_id, p_lot_id,
          core.next_number('mfg.unbuild', v_company, current_date, 'UB/'), now(), now(), p_quantity) returning id into v_mo;
  select p.unit_id into v_unit from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, consumed_in_production_id)
  values (v_company, p_variant_id, b.unit_id, p_quantity, 'confirmed', p_location_id, v_prod, v_mo) returning id into v_movement;
  insert into inventory.movement_line (movement_id, company_id, variant_id, quantity, lot_id, source_location_id, dest_location_id)
  values (v_movement, v_company, p_variant_id, core.unit_convert(p_quantity, b.unit_id, v_unit), p_lot_id, p_location_id, v_prod);
  perform inventory.movement_done(v_movement);
  for c in select e.*, va.cost from mfg.explode(v_bom, p_quantity, p_variant_id) e join catalog.variant va on va.id = e.variant_id loop
    insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, state, source_location_id, dest_location_id, production_id, unit_cost)
    values (v_company, c.variant_id, c.unit_id, c.quantity, 'confirmed', v_prod, p_location_id, v_mo, c.cost) returning id into v_movement;
    if not exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = c.variant_id and p.tracking <> 'none') then
      perform inventory.movement_done(v_movement);
    end if;
  end loop;
  return v_mo;
end $$;
comment on function mfg.unbuild(bigint, numeric, bigint, bigint, bigint) is '@action Disassemble a quantity of a manufactured product back into its components at a location. Lot-tracked components are left as confirmed stock movements awaiting lot numbers. Returns the unbuild order id.';

create or replace function inventory.replenish(p_company_id bigint default null) returns int language plpgsql set app.action = 'on' as $$
declare r record; f record; v_qty numeric; n int := 0;
begin
  perform core.require('inventory', 'write');
  if p_company_id is not null then perform accounting.require_company_access(p_company_id); end if;
  -- the scheduled job runs every company's rules; a user runs those of the request's companies
  for r in select rr.*, p.unit_id from inventory.reorder_rule rr join catalog.variant v on v.id = rr.variant_id join catalog.product p on p.id = v.product_id
            where rr.active and rr.trigger = 'auto' and (rr.snoozed_until is null or rr.snoozed_until < current_date)
              and (p_company_id is null or rr.company_id = p_company_id)
              and (core.is_maintenance() or core.is_trusted() or rr.company_id = any(core.company_ids())) loop
    select * into f from inventory.available(r.variant_id, r.location_id);
    -- include quantities already requested on draft purchase orders
    f.forecast := f.forecast + coalesce((select sum(core.unit_convert(pl.quantity, pl.unit_id, r.unit_id)) from purchasing.purchase_order_line pl
                     join purchasing.purchase_order po on po.id = pl.order_id where pl.variant_id = r.variant_id and po.state in ('draft','sent') and po.company_id = r.company_id), 0);
    continue when f.forecast >= r.min_qty;
    v_qty := ceil((greatest(r.max_qty, r.min_qty) - f.forecast) / r.multiple) * r.multiple;
    continue when v_qty <= 0;
    perform inventory.replenish(r.variant_id, v_qty, r.unit_id, r.location_id, 'Reorder rule', null, r.company_id, null, now(), r.warehouse_id,
                              case when r.route_id is not null then array[r.route_id] else '{}'::bigint[] end);
    n := n + 1;
  end loop;
  perform core.trust_begin(); perform inventory.transfer_confirm(t.id) from inventory.transfer t where t.state = 'draft' and t.origin = 'Reorder rule'
                                and (p_company_id is null or t.company_id = p_company_id)
                                and (core.is_maintenance() or core.is_trusted() or t.company_id = any(core.company_ids())); perform core.trust_end();
  return n;
end $$;
comment on function inventory.replenish(bigint) is '@action Run the min/max reorder rules of the request''s companies (or of p_company_id): for every variant whose forecast is below its minimum, replenish up to the maximum through its supply route (purchase, manufacture or internal transfer). Returns the number of rules triggered. Schedule it with core.job.';

create or replace function inventory.count_scan(p_location_id bigint, p_code text, p_quantity numeric default 1) returns jsonb
language plpgsql set app.action = 'on' as $$
declare loc inventory.location; f jsonb; v_lot bigint; v_counted numeric; v_onhand numeric;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  if p_quantity is null or p_quantity = 0 then perform core.fail('invalid_quantity', 'scan a quantity', null, 'quantity'); end if;
  select * into loc from inventory.location where id = p_location_id;
  if not found or loc.kind <> 'internal' then perform core.fail('location_invalid', 'stock is counted in internal locations only'); end if;
  f := catalog.find_code(p_code);
  if f ->> 'kind' = 'none' then
    perform core.fail('unknown_code', format('no product has the code %s', btrim(p_code)), 'Check the code, or give the product this barcode.', 'code');
  end if;
  v_lot := (f ->> 'lot_id')::bigint;
  -- the product's row at this location, at zero when nothing was known to be there
  perform inventory.stock_level_add(coalesce(loc.company_id, core.company_id()), (f ->> 'variant_id')::bigint, loc.id, 0, v_lot);
  update inventory.stock_level set counted_qty = greatest(coalesce(counted_qty, 0) + p_quantity, 0), count_user_id = core.uid()
   where variant_id = (f ->> 'variant_id')::bigint and location_id = loc.id and lot_id is not distinct from v_lot and package_id is null and owner_id is null
  returning counted_qty, quantity into v_counted, v_onhand;
  return jsonb_build_object('location_id', loc.id, 'variant_id', (f ->> 'variant_id')::bigint, 'name', f ->> 'name', 'lot', f ->> 'lot',
                            'counted', trim_scale(v_counted), 'on_hand', trim_scale(v_onhand), 'difference', trim_scale(v_counted - v_onhand),
                            'message', format('%s: %s counted, %s expected', f ->> 'name', trim_scale(v_counted), trim_scale(v_onhand)));
end $$;
comment on function inventory.count_scan(bigint, text, numeric) is '@action Count stock by scanning: adds p_quantity (one by default; negative to correct a scan) to the counted quantity of the scanned product (or lot) at this location. Nothing changes in stock until inventory.apply_count. Returns {name, counted, on_hand, difference, message}.';

create or replace function inventory.apply_count(p_location_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare q record; v_n int := 0;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  for q in select distinct s.variant_id, s.location_id, s.lot_id, sum(s.counted_qty) over (partition by s.variant_id, s.location_id, s.lot_id) as counted
             from inventory.stock_level s where s.location_id in (select inventory.location_tree(p_location_id)) and s.counted_qty is not null loop
    perform core.trust_begin(); perform inventory.adjust(q.variant_id, q.location_id, q.counted, q.lot_id, 'Stock count'); perform core.trust_end();
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
comment on function inventory.apply_count(bigint) is '@action Apply the counted quantities of a location and the locations inside it: each counted product is adjusted to its count (inventory.adjust), and its count is cleared. Products that were not counted are left as they are. Returns how many were adjusted.';

create or replace function inventory.clear_count(p_location_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare v_n int;
begin
  perform core.require('inventory', 'write');
  perform core.require_row('inventory.location', p_location_id, 'write');
  update inventory.stock_level set counted_qty = null, count_user_id = null where location_id in (select inventory.location_tree(p_location_id)) and counted_qty is not null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
comment on function inventory.clear_count(bigint) is '@action Throw away the counted quantities of a location (and the locations inside it) without changing stock, to start the count again. Returns how many counts were cleared.';

create or replace function crm.assign_leads(p_team_id bigint default null) returns int language plpgsql as $$
declare l record; v_user bigint; n int := 0;
begin
  perform core.require('crm', 'write');
  if p_team_id is not null then perform core.require_row('crm.team', p_team_id, 'write'); end if;
  for l in select id, team_id from crm.lead
            where owner_id is null and status = 'open' and active and team_id is not null
              and (p_team_id is null or team_id = p_team_id)
              and (core.is_maintenance() or core.is_trusted() or company_id is null or company_id = any(core.company_ids())) order by priority desc, created_at for update skip locked loop
    select tm.user_id into v_user
      from crm.team_member tm join crm.team t on t.id = tm.team_id and t.auto_assigns
     where tm.team_id = l.team_id and tm.active
       and (select count(*) from crm.lead x where x.owner_id = tm.user_id and x.opened_at > now() - interval '30 days') < tm.assignment_max
     order by (select count(*) from crm.lead x where x.owner_id = tm.user_id and x.opened_at > now() - interval '30 days')::numeric / greatest(tm.assignment_max, 1), tm.id
     limit 1;
    continue when v_user is null;
    update crm.lead set owner_id = v_user, opened_at = now() where id = l.id;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function crm.assign_leads(bigint) is '@action Distribute the unassigned open leads of the request''s companies to team members, least-loaded first, within each member''s 30-day capacity. Returns the number of leads assigned.';

-- public files
create or replace function core.attachment_slot_check() returns trigger language plpgsql as $$
declare s core.attachment_slot; v_count int;
begin
  if tg_op = 'UPDATE' and old.storage_key is not null and new.is_public is distinct from old.is_public then
    perform core.fail('attachment_public_fixed', 'a stored file cannot change between public and private',
                      'Upload it again as a new attachment with the visibility it needs.', 'is_public');
  end if;
  if new.field is not null and new.entity is not null then
    select * into s from core.attachment_slot where entity = new.entity and field = new.field;
  end if;
  -- a file is public when its slot is (a product's images); publishing any other file takes the right to publish on the
  -- website and the right to change the record it is attached to
  if new.is_public and not coalesce(s.is_public, false) and core.uid() is not null
     and (tg_op = 'INSERT' or not old.is_public or (new.entity, new.entity_id, new.field) is distinct from (old.entity, old.entity_id, old.field)) then
    if core.perm_scope('web', 'write') is null then
      perform core.fail('attachment_not_public', 'only files of a public slot (such as product images) are public',
                        'Leave is_public false: signed-in users with access to the record fetch the file.', 'is_public');
    end if;
    if new.entity is not null then
      perform core.require_row(new.entity, new.entity_id, 'write');
    end if;
  end if;
  if s.entity is null then return new; end if;
  -- a slot's files belong to the record: changing them needs the right to change that record
  if core.uid() is not null then
    perform core.require_row(new.entity, new.entity_id, 'write');
  end if;
  if not core.mime_accepted(new.mime_type, s.accept) then
    perform core.fail('attachment_type', format('%s accepts %s, not %s', s.label, array_to_string(s.accept, ', '), new.mime_type),
                      'Convert the file to one of the accepted types.', 'mime_type');
  end if;
  if coalesce(new.size_bytes, 0) > s.max_bytes then
    perform core.fail('attachment_too_large', format('%s are limited to %s MB per file', s.label, round(s.max_bytes / 1048576.0, 1)),
                      'Reduce the file (an image of 2000 pixels on its longest side is plenty for a shop).', 'size_bytes');
  end if;
  if tg_op = 'INSERT' then
    select count(*) into v_count from core.attachment where entity = new.entity and entity_id = new.entity_id and field = new.field;
    if s.max_count is not null and v_count >= s.max_count then
      perform core.fail('attachment_slot_full', format('%s holds at most %s file%s', s.label, s.max_count, case when s.max_count = 1 then '' else 's' end),
                        'Delete one first.', 'field');
    end if;
    new.is_public := new.is_public or s.is_public;
    if new.sequence = 10 then   -- the default: after the files already there
      new.sequence := coalesce((select max(sequence) from core.attachment where entity = new.entity and entity_id = new.entity_id and field = new.field), 0) + 10;
    end if;
  end if;
  return new;
end $$;

create or replace function core.attachment_storage_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.uid() is null then return new; end if;
  if new.storage_key is not null and (tg_op = 'INSERT' or new.storage_key is distinct from old.storage_key) then
    perform core.fail('attachment_storage', 'the object key is set by uploading the file', 'PUT the bytes to /core/attachments/{id}/content.', 'storage_key');
  end if;
  if new.storage_url is not null and (tg_op = 'INSERT' or new.storage_url is distinct from old.storage_url or new.is_public is distinct from old.is_public)
     and (new.is_public or new.storage_key is not null) then
    perform core.fail('attachment_storage', 'a public file''s address is set by uploading it', 'Upload the file; only a private file links to a file kept elsewhere.', 'storage_url');
  end if;
  return new;
end $$;
drop trigger if exists ac_storage on core.attachment;
create trigger ac_storage before insert or update of storage_key, storage_url, is_public on core.attachment
  for each row execute function core.attachment_storage_guard();

create or replace function core.attachment_store(p_attachment_id bigint, p_storage_key text, p_storage_url text, p_size_bytes bigint, p_sha256 text, p_mime_type text)
returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.attachment', p_attachment_id, 'write');
  update core.attachment set content = null, storage_key = p_storage_key, storage_url = p_storage_url, size_bytes = p_size_bytes, sha256 = p_sha256, mime_type = p_mime_type
   where id = p_attachment_id;
end $$;
comment on function core.attachment_store(bigint, text, text, bigint, text, text) is 'Gateway use (PUT /core/attachments/{id}/content): records where an uploaded file was stored in object storage, its public address, size, digest and type, for a caller who may change the attachment.';
revoke all on function core.attachment_store(bigint, text, text, bigint, text, text) from public;
grant execute on function core.attachment_store(bigint, text, text, bigint, text, text) to erp_api;


select core.trust_end(), set_config('app.backfill', '', true);
