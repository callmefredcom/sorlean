-- Activity and notifications:
--   * core.audit_log.company_id: every audit entry is filed under the company of its row (the company itself for
--     core.company), so the row-level company filter applies to the history as it does to the rows. Until now an
--     administrator of one company could read every company's audit entries. Existing entries are filed by looking up
--     their row (or, for deleted rows, the company recorded in the entry); entries whose row has no company stay unfiled.
--   * A purged demo company takes its history with it, and its draft invoices and the contacts its people
--     created from leads no longer stop the purge (demo.purge_company).
--   * core.notification_rule: which business events pop up for the holders of each role, with defaults per role;
--     core.notifications_since lists them for the current user, core.notification_mute lets each person mute a kind.
--   * core.purge_activity (daily job) applies the activity_retention_days setting to events and audit entries.
--   * demo.alive_company and demo.alive_step: the state of the living company (server/alive.py).
--   * crm.lead_convert links a lead only to a contact of its own company (or a shared one), never another company's
--     with the same e-mail, and the contacts it creates belong to the lead's company instead of being shared by all.
--   * demo.seed_people numbers badges after the highest employee id: once employees had been deleted, a new demo company
--     could get a badge number already in use and fail to provision.

alter table core.audit_log add column if not exists company_id bigint;
comment on column core.audit_log.company_id is 'Company of the changed row (the company itself for core.company), so the history is filtered by company like the rows it describes and leaves with a purged company.';
create index if not exists audit_log_company_id_id_idx on core.audit_log (company_id, id);
create index if not exists event_company_id_id_idx on core.event (company_id, id);

do $$
declare t record;
begin
  update core.audit_log set company_id = entity_id where entity = 'core.company' and company_id is null;
  update core.audit_log a set company_id = c.id from core.company c where a.entity = 'core.party' and a.company_id is null and c.party_id = a.entity_id;
  update core.audit_log set company_id = (changes ->> 'company_id')::bigint where operation = 'delete' and company_id is null and changes ? 'company_id';
  update core.audit_log a set company_id = w.company_id from core.workflow_run w
   where a.entity = 'core.workflow_step_run' and a.company_id is null and w.id = coalesce((a.changes ->> 'run_id')::bigint,
         (select r.run_id from core.workflow_step_run r where r.id = a.entity_id));
  update core.audit_log a set company_id = w.company_id from core.workflow w
   where a.entity = 'core.workflow_step' and a.company_id is null and w.id = coalesce((a.changes ->> 'workflow_id')::bigint,
         (select s.workflow_id from core.workflow_step s where s.id = a.entity_id));
  for t in select distinct a.entity from core.audit_log a where a.company_id is null and to_regclass(a.entity) is not null
              and exists (select 1 from pg_attribute x where x.attrelid = to_regclass(a.entity) and x.attname = 'company_id' and not x.attisdropped) loop
    execute format('update core.audit_log a set company_id = r.company_id from %s r where a.entity = $1 and a.company_id is null and r.id = a.entity_id', t.entity) using t.entity;
  end loop;
end $$;

create or replace function core.audit() returns trigger language plpgsql security definer set search_path = core, pg_temp as $$
-- trigger arguments: columns never to log (secrets and [no-audit] columns, set by core.apply_conventions)
declare v_changes jsonb; v_entity text := tg_table_schema || '.' || tg_table_name;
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
    insert into core.audit_log (entity, entity_id, operation, changes, company_id)
    values (v_entity, old.id, 'delete', to_jsonb(old) - v_skip, v_company);
    return old;
  end if;
  select jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value)) into v_changes
    from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) o using (key)
   where n.value is distinct from o.value
     and n.key <> all (v_skip);
  if v_changes is not null then
    insert into core.audit_log (entity, entity_id, operation, changes, company_id) values (v_entity, new.id, 'update', v_changes, v_company);
  end if;
  return new;
end $$;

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

create function core.purge_activity() returns jsonb language plpgsql as $$
declare v_days int := coalesce((select (value #>> '{}')::int from core.setting where key = 'activity_retention_days'), 0); v_events bigint; v_audit bigint;
begin
  perform core.require('core', 'admin');
  if v_days <= 0 then return jsonb_build_object('retention_days', 0, 'events', 0, 'audit_logs', 0); end if;
  delete from core.event where occurred_at < now() - make_interval(days => v_days);
  get diagnostics v_events = row_count;
  delete from core.audit_log where at < now() - make_interval(days => v_days);
  get diagnostics v_audit = row_count;
  return jsonb_build_object('retention_days', v_days, 'events', v_events, 'audit_logs', v_audit);
end $$;
comment on function core.purge_activity() is 'Deletes business events and audit entries older than the activity_retention_days setting (0 or unset: keep everything). Run daily by core.job core.purge_activity.';

insert into core.setting_definition (key, level, data_type, description) values
 ('activity_retention_days', 'global', 'integer', 'Days business events and audit entries are kept before core.purge_activity() deletes them (0 or unset: kept for ever).')
on conflict (key) do nothing;
insert into core.job (name, command, schedule) values ('core.purge_activity', 'select core.purge_activity()', '1 day') on conflict (name) do nothing;

-- the conventions now know core.notification_rule (administrators write it, everyone signed in reads it)
create or replace function core.apply_conventions() returns text language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  -- core tables only administrators may write (configuration and security)
  c_admin_write constant text[] := array['core.rls_rule','core.app_user','core.user_company','core.role','core.role_grant','core.user_role','core.company','core.setting',
        'core.setting_definition','core.sequence','core.job','core.webhook','core.automation','core.hook','core.custom_field','core.currency','core.country',
        'core.region','core.language','core.certificate','core.device','core.audit_log','core.event','core.report_template',
        'core.llm_price','core.llm_call','core.workflow_run','core.workflow_step_run','core.attachment_slot','core.webhook_delivery',
        'core.notification_rule'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot',
        'core.notification_rule'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text;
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
                        v_company, v_dom, v_lw, v_own, v_party);
    end if;
    if v_tbl = any(c_public_read) then v_read := '(select core.uid()) is not null'; end if;
    -- one's own companies only: a signed-in user of one tenant never lists the others, nor their people
    if v_tbl = 'core.company' then v_read := '(select core.uid()) is not null and id = any((select core.company_ids())::bigint[])'; end if;
    if v_tbl = 'core.app_user' then v_read := '((select core.perm_scope(''core'', ''read'')) = ''all'' and (company_id is null or company_id = any((select core.company_ids())::bigint[]))) or id = (select core.uid())'; end if;
    -- language-model usage: everyone reads their own calls, administrators all calls of their companies
    if v_tbl = 'core.llm_call' then v_read := format('user_id = (select core.uid()) or ((select core.perm_scope(''core'', ''admin'')) is not null and %s)', v_company); end if;
    -- a row attached to another row (message, attachment, tag, activity, audit entry, event ...) is only visible through it
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      v_read  := format('(%s) and %s', v_read, case when v_tbl in ('core.audit_log', 'core.event')
                                                     then '((select core.perm_scope(''core'', ''admin'')) is not null or ' || v_visible || ')'
                                                     else v_visible end);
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
    execute format('revoke all on %s from erp_api; grant insert, update, delete on %s to erp_api', v_tbl, v_tbl);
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

-- customers and visitors never see which staff member created or changed a rule (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select r.id, 'core.notification_rule', f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id and g.domain = 'core' cross join (values ('created_by'), ('updated_by')) f(field)
 where r.code in ('portal', 'public')
on conflict do nothing;

-- what pops up for whom out of the box (Users > Notifications changes it): each role hears about the events of its own work
insert into core.notification_rule (role_id, topic_pattern)
select r.id, n.pattern from core.role r join (values
 ('admin','sales.sales_order.confirmed'), ('admin','purchasing.purchase_order.confirmed'), ('admin','accounting.payment.posted'),
 ('admin','crm.lead.won'), ('admin','hr.applicant.hired'), ('admin','mfg.production_order.done'),
 ('employee','core.workflow.task.assigned'),
 ('sales_user','sales.sales_order.confirmed'), ('sales_user','crm.lead.won'),
 ('sales_manager','sales.%'), ('sales_manager','crm.lead.%'),
 ('accountant','accounting.journal_entry.posted'), ('accountant','accounting.journal_entry.paid'), ('accountant','accounting.payment.posted'), ('accountant','hr.expense.submitted'),
 ('billing','accounting.payment.posted'), ('billing','accounting.journal_entry.paid'),
 ('inventory_user','inventory.transfer.done'), ('inventory_user','purchasing.purchase_order.confirmed'), ('inventory_user','mfg.production_order.confirmed'),
 ('purchase_user','purchasing.%'),
 ('mfg_user','mfg.production_order.%'),
 ('hr_officer','hr.%'),
 ('project_user','project.%'),
 ('pos_user','pos.session.closed'),
 ('marketing_user','marketing.%'), ('marketing_user','crm.lead.captured')
) as n(role, pattern) on n.role = r.code;

create or replace function demo.purge_company(p_company bigint) returns jsonb language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing','demo'];
  t record; v_pass int; v_n int; v_deleted bigint := 0; v_failed text[]; v_party bigint; v_name text; v_users int; v_err text; v_shared bigint[]; v_id bigint; v_step_runs bigint[]; v_steps bigint[];
begin
  select name, party_id into v_name, v_party from core.company where id = p_company;
  if v_name is null then return jsonb_build_object('company_id', p_company, 'status', 'missing'); end if;
  -- maintenance mode: no application user, so soft delete, action-only and permission guards step aside; FKs still hold.
  -- The whole deletion is one block: if anything in it fails, nothing of it stays and the company is deactivated instead.
  begin
    perform set_config('app.user_id', '', true), set_config('app.company_ids', p_company::text, true), set_config('client_min_messages', 'warning', true),
            set_config('app.action', 'on', true);
    -- posted entries are frozen by design; a company that no longer exists has no books to protect
    alter table accounting.journal_entry disable trigger journal_entry_before;
    alter table accounting.journal_line disable trigger journal_line_before;
    -- workflow steps and step runs have no company of their own: their ids, to take their history along at the end
    select coalesce(array_agg(r.id), '{}') into v_step_runs from core.workflow_step_run r join core.workflow_run w on w.id = r.run_id where w.company_id = p_company;
    select coalesce(array_agg(x.id), '{}') into v_steps from core.workflow_step x join core.workflow w on w.id = x.workflow_id where w.company_id = p_company;
    -- workflow runs first (step runs cascade; their tasks are activities a guard protects while the run is live), then the
    -- definitions (steps cascade) — the run -> workflow foreign key does not cascade, and neither table may hold up the rest
    delete from core.workflow_run where company_id = p_company;
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    delete from core.workflow where company_id = p_company;
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    -- draft invoices and bills before the orders they come from: deleting an order line would make a draft recompute its
    -- tax lines, with the trigger that completes new lines switched off above
    delete from accounting.journal_entry where company_id = p_company and state = 'draft';
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    -- contacts its people created without a company (a converted lead's organisation and contact person) are shared:
    -- they lose their owner so the users can go, and are deleted at the end unless another company uses them
    select coalesce(array_agg(id order by parent_id is null, id), '{}') into v_shared from core.party
     where company_id is null and owner_id in (select id from core.app_user where company_id = p_company) and id not in (select party_id from core.company);
    update core.party set owner_id = null where id = any(v_shared);
    -- company rows, a few passes so parents referenced from other company rows go once their dependants are gone
    for v_pass in 1..8 loop
      v_failed := '{}';
      for t in select c.oid::regclass as tbl from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> 'company'
                  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped)
                order by n.nspname desc, c.relname loop
        begin
          v_deleted := v_deleted + demo.purge_children(t.tbl, format('select id from %s where company_id = %s', t.tbl, p_company));
          if t.tbl = 'core.party'::regclass then   -- the legal entity's own party goes with the company row
            execute 'delete from core.party where company_id = $1 and id <> $2' using p_company, v_party;
          else
            execute format('delete from %s where company_id = $1', t.tbl) using p_company;
          end if;
          get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
        exception when foreign_key_violation or restrict_violation then
          v_failed := array_append(v_failed, t.tbl::text);
        end;
      end loop;
      exit when cardinality(v_failed) = 0;
      if v_pass >= 3 then perform demo.purge_unlink(f::regclass, p_company) from unnest(v_failed) f; end if;
    end loop;
    if cardinality(v_failed) > 0 then raise exception 'rows left in %', array_to_string(v_failed, ', '); end if;
    -- taggings and followers point at rows by (entity, entity_id): drop the ones left dangling
    for t in select distinct entity from core.tagging where to_regclass(entity) is not null loop
      execute format('delete from core.tagging where entity = $1 and not exists (select 1 from %s x where x.id = core.tagging.entity_id)', t.entity) using t.entity;
    end loop;
    for t in select distinct entity from comms.follower where to_regclass(entity) is not null loop
      execute format('delete from comms.follower where entity = $1 and not exists (select 1 from %s x where x.id = comms.follower.entity_id)', t.entity) using t.entity;
    end loop;
    -- the legal entity itself (user_company rows cascade), then its party
    delete from core.company where id = p_company;
    delete from core.party where id = v_party;
    foreach v_id in array v_shared loop   -- contact persons first, then their organisations
      begin
        delete from core.party where id = v_id;
        get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
      exception when foreign_key_violation or restrict_violation then null;   -- another company uses it: it stays
      end;
    end loop;
    -- the history of the deletions above (written by the audit triggers as they ran) goes with the company too
    delete from core.audit_log where company_id = p_company;
    delete from core.audit_log where (entity = 'core.workflow_step_run' and entity_id = any(v_step_runs)) or (entity = 'core.workflow_step' and entity_id = any(v_steps))
                                  or (entity = 'core.party' and entity_id = v_party);
    delete from core.event where company_id = p_company;
    -- the deferred balance check on journal lines queued an event per deleted line; run them now (the lines are gone,
    -- so they pass), or the triggers cannot be switched back on in this transaction
    set constraints all immediate;
    alter table accounting.journal_entry enable trigger journal_entry_before;
    alter table accounting.journal_line enable trigger journal_line_before;
  exception when others then
    v_err := sqlerrm;   -- the block's changes are rolled back, the triggers are back on
    update core.company set active = false where id = p_company;
    update core.app_user set active = false where company_id = p_company and kind <> 'public';
    get diagnostics v_users = row_count;
    update core.credential set expires_at = least(coalesce(expires_at, now()), now()) where user_id in (select id from core.app_user where company_id = p_company);
    return jsonb_build_object('company_id', p_company, 'name', v_name, 'status', 'deactivated', 'users_deactivated', v_users, 'error', left(v_err, 300));
  end;
  return jsonb_build_object('company_id', p_company, 'name', v_name, 'status', 'deleted', 'rows_deleted', v_deleted);
end $$;

-- ---------------------------------------------------------------------
-- It Is Alive: the living company (server/alive.py). A virtual team works one company through the same database path
-- as the API; it is reborn every day. These tables are the server's, read and written on the owner connection only.
-- ---------------------------------------------------------------------
create table if not exists demo.alive_company (
  company_id bigint primary key,
  born_at    timestamptz not null default now(),
  reborn_at  timestamptz not null,
  seats      jsonb not null default '[]',
  active     boolean not null default true
);
comment on table demo.alive_company is 'The living company the server runs (active), with when it was born and is reborn, and its seats: one read-only sign-in per team member for visitors, and the key the simulator acts with.';

create table if not exists demo.alive_step (
  id         bigint generated always as identity primary key,
  company_id bigint not null,
  at         timestamptz not null default now(),
  user_id    bigint,
  kind       text not null,
  ok         boolean not null default true,
  text       text not null,
  entity     text,
  entity_id  bigint,
  zone       text
);
comment on table demo.alive_step is 'What the virtual team did, one row per step (kind: quote, confirm, ship, invoice, pay, ...; zone: where in the office it happens). Deleted with the company.';
create index if not exists alive_step_company_id_id_idx on demo.alive_step (company_id, id);

create or replace function crm.lead_convert(p_lead_id bigint, p_party_id bigint default null, p_owner_id bigint default null, p_team_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare l crm.lead; v_party bigint := p_party_id; v_company bigint;
begin
  perform core.require_row('crm.lead', p_lead_id, 'write');
  select * into l from crm.lead where id = p_lead_id for update;
  if not found then perform core.fail('not_found', format('lead %s not found', p_lead_id)); end if;
  v_party := coalesce(v_party, l.party_id);
  if v_party is null and l.email is not null then
    -- a contact of the lead's own company, or a shared one: never another company's (this runs with definer rights)
    select id into v_party from core.party where email = l.email and active and (company_id is null or company_id = l.company_id)
     order by company_id nulls last, parent_id nulls first limit 1;
  end if;
  if v_party is null then
    if l.company_name is not null then
      insert into core.party (name, kind, email, phone, website, street, street2, zip, city, region_id, country_id, is_customer, owner_id, company_id)
      values (l.company_name, 'company', case when l.contact_name is null then l.email end, l.phone, l.website, l.street, l.street2, l.zip, l.city, l.region_id, l.country_id, true, l.owner_id, l.company_id)
      returning id into v_company;
    end if;
    if l.contact_name is not null or v_company is null then
      insert into core.party (name, kind, parent_id, email, phone, job_title, street, zip, city, country_id, is_customer, owner_id, company_id)
      values (coalesce(l.contact_name, l.name), 'person', v_company, l.email, l.phone, l.job_title, l.street, l.zip, l.city, l.country_id, true, l.owner_id, l.company_id)
      returning id into v_party;
    else
      v_party := v_company;
    end if;
  end if;
  update crm.lead set type = 'opportunity', party_id = v_party, converted_at = coalesce(converted_at, now()),
         opened_at = coalesce(opened_at, now()),
         owner_id = coalesce(p_owner_id, owner_id, core.uid()), team_id = coalesce(p_team_id, team_id),
         stage_id = coalesce(stage_id, (select id from core.stage where scope = 'crm.lead' and active order by sequence, id limit 1))
   where id = p_lead_id;
  perform core.emit('crm.lead.converted', 'crm.lead', p_lead_id, jsonb_build_object('party_id', v_party), l.company_id);
  return v_party;
end $$;
comment on function crm.lead_convert(bigint, bigint, bigint, bigint) is '@action Qualify a lead into an opportunity. Links it to p_party_id, or to an existing party with the same e-mail (of the lead''s company, or shared), or creates the company/contact from the lead''s details in the lead''s company. Returns the party id. [when status in (open)]';

create or replace function demo.seed_people(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_cc text := demo.company_cc(p_company); v_tz text; v_cal bigint; r record; d bigint; e bigint; j bigint; c bigint; v_start date; v_year int := extract(year from current_date)::int;
  v_prefix text := demo.prefix(p_blueprint); v_admin_emp bigint; v_hana bigint := demo.user_by_role(p_company, 'hr_officer'); v_dom text; v_n int := 0;
  v_list_cc text; v_gone bigint;
begin
  v_tz := case v_cc when 'BE' then 'Europe/Brussels' when 'FR' then 'Europe/Paris' when 'GB' then 'Europe/London' when 'NL' then 'Europe/Amsterdam'
                    when 'DE' then 'Europe/Berlin' when 'LU' then 'Europe/Luxembourg' else 'UTC' end;
  select lower(split_part(p.email::text, '@', 2)) into v_dom from core.company co join core.party p on p.id = co.party_id where co.id = p_company;
  v_dom := coalesce(nullif(v_dom, ''), demo.slug((select name from core.company where id = p_company)) || '.example');
  -- working schedule
  insert into core.work_calendar (name, company_id, tz, hours_per_day)
  values (case v_cc when 'BE' then 'Standard 38 h/week' when 'FR' then 'Horaire 35 h' when 'GB' then 'Standard 37.5 h/week' else 'Standard 40 h/week' end, p_company, v_tz,
          case v_cc when 'BE' then 7.6 when 'FR' then 7 when 'GB' then 7.5 else 8 end) returning id into v_cal;
  insert into core.work_calendar_slot (calendar_id, weekday, from_time, to_time)
  select v_cal, wd, t.f, t.t from generate_series(1, 5) wd,
        (select * from (values ('BE', '08:30'::time, '12:30'::time), ('BE', '13:00', '16:36'), ('FR', '09:00', '12:30'), ('FR', '13:30', '17:00'),
                               ('GB', '09:00', '13:00'), ('GB', '13:30', '17:00'), ('*', '09:00', '13:00'), ('*', '14:00', '18:00')) s(cc, f, t)
          where s.cc = case when v_cc in ('BE','FR','GB') then v_cc else '*' end) t;
  insert into core.time_off (calendar_id, company_id, name, kind, period)
  select v_cal, p_company, h.name, 'public_holiday', tstzrange(h.d::timestamp at time zone v_tz, (h.d + 1)::timestamp at time zone v_tz)
    from (values ('New Year''s Day', make_date(v_year, 1, 1), '*'), ('Labour Day', make_date(v_year, 5, 1), 'BE FR NL DE LU'), ('Christmas Day', make_date(v_year, 12, 25), '*'),
                 ('National Day', make_date(v_year, 7, 21), 'BE'), ('Assumption', make_date(v_year, 8, 15), 'BE FR LU'), ('All Saints'' Day', make_date(v_year, 11, 1), 'BE FR LU'),
                 ('Armistice Day', make_date(v_year, 11, 11), 'BE FR'), ('Bastille Day', make_date(v_year, 7, 14), 'FR'), ('Boxing Day', make_date(v_year, 12, 26), 'GB'),
                 ('Summer Bank Holiday', make_date(v_year, 8, 31), 'GB'), ('King''s Day', make_date(v_year, 4, 27), 'NL'), ('German Unity Day', make_date(v_year, 10, 3), 'DE'),
                 ('National Day', make_date(v_year, 6, 23), 'LU')) h(name, d, ccs)
   where h.ccs = '*' or h.ccs ~ ('\m' || v_cc || '\M');
  perform demo.lookup('hr.departure_reason', 'resigned', 'Resigned', 10); perform demo.lookup('hr.departure_reason', 'retired', 'Retired', 20);
  perform demo.lookup('hr.departure_reason', 'fired', 'Dismissed', 30);
  perform demo.custom_field('hr.employee','tshirt_size','T-shirt size','select','["S","M","L","XL","XXL"]','For team events.');
  perform demo.custom_field('hr.employee','remote_days','Remote days per week','number',null,null);

  -- the staff list: blueprint employees, else the Northwind people of this country; plus this company's own sign-in users
  drop table if exists demo_emp;
  create temp table demo_emp (name text, login text, dept text, job text, mgr text, wage numeric, started date, hourly numeric, email text, phone text, size text, remote int, id bigint) on commit drop;
  if p_blueprint ? 'employees' then
    insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
    select x ->> 'name', null, coalesce(x ->> 'department', 'General'), coalesce(x ->> 'job', 'Staff'), null, coalesce((x ->> 'wage')::numeric, 3200 + demo.rint(0, 25) * 100),
           current_date - demo.rint(200, 2900), null, demo.email_local(x ->> 'name') || '@' || v_dom, demo.phone(v_cc), demo.pick(array['S','M','L','XL']), demo.rint(0, 3)
      from jsonb_array_elements(p_blueprint -> 'employees') x;
  else
    v_list_cc := case when exists (select 1 from demo.default_employees() where cc = v_cc) then v_cc else 'BE' end;
    insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
    select name, login, dept, job, mgr, wage, started, hourly, email || '@' || v_dom, phone, size, remote from demo.default_employees() where cc = v_list_cc;
  end if;
  -- sign-in users of this company who are not in the list yet (custom lists, or a country list without logins)
  insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
  select p.name, regexp_replace(u.login::text, '^' || v_prefix, ''), case when 'admin' = any(du.roles) then 'Management' when 'sales_user' = any(du.roles) or 'sales_manager' = any(du.roles) then 'Sales'
             when 'accountant' = any(du.roles) then 'Finance' when 'hr_officer' = any(du.roles) then 'Human Resources' when 'inventory_user' = any(du.roles) then 'Operations' else 'General' end,
         coalesce(p.job_title, 'Staff'), null, case when 'admin' = any(du.roles) then 9800 else 4200 end, current_date - demo.rint(400, 2900), null, p.email, p.phone, demo.pick(array['S','M','L','XL']), demo.rint(0, 3)
    from core.app_user u join demo.users(p_company) du on du.user_id = u.id join core.party p on p.id = u.party_id
   where u.company_id = p_company and u.kind = 'internal'
     and not exists (select 1 from demo_emp x where x.login = regexp_replace(u.login::text, '^' || v_prefix, ''));
  update demo_emp set hourly = round(wage / 80, 0) where hourly is null;
  update demo_emp set mgr = (select name from demo_emp where login = 'admin') where mgr is null and login is distinct from 'admin';

  insert into hr.department (company_id, name, color)
  select p_company, x.dept, (row_number() over ())::int from (select distinct dept from demo_emp) x;
  for r in select * from demo_emp loop
    d := (select id from hr.department where name = r.dept and company_id = p_company);
    insert into hr.job (company_id, name, department_id) select p_company, r.job, d where not exists (select 1 from hr.job where name = r.job and company_id = p_company);
    j := (select id from hr.job where name = r.job and company_id = p_company);
    insert into hr.employee (company_id, name, user_id, department_id, job_id, job_title, work_email, work_phone, work_location, work_location_kind,
                             calendar_id, tz, hourly_cost, badge_code, extra)
    values (p_company, r.name, (select user_id from demo.users(p_company) where login = v_prefix || r.login and r.login is not null limit 1), d, j, r.job, r.email, r.phone,
            case when r.dept = 'Operations' then 'Warehouse' else 'Head office' end, case when r.remote >= 2 then 'home' else 'office' end,
            v_cal, v_tz, r.hourly, 'NW' || lpad((1000 + (select coalesce(max(id), 0) from hr.employee))::text, 5, '0'),
            jsonb_build_object('tshirt_size', r.size, 'remote_days', r.remote))
    returning id into e;
    update demo_emp set id = e where name = r.name and id is null;
    v_n := v_n + 1;
  end loop;
  update hr.employee em set manager_id = m.id, leave_approver_id = coalesce((select user_id from hr.employee where id = m.id), v_hana), expense_approver_id = coalesce((select user_id from hr.employee where id = m.id), v_hana)
    from demo_emp de join demo_emp m on m.name = de.mgr where em.id = de.id;
  update hr.department dp set manager_id = x.id from (
    select distinct on (e.dept) e.dept, e.id from demo_emp e order by e.dept, (e.mgr is null) desc, (e.login = 'admin') desc, e.wage desc) x where dp.name = x.dept and dp.company_id = p_company;

  -- contracts: one running version each; some people also have an expired earlier version (salary review)
  for r in select * from demo_emp loop
    -- an expired earlier version only makes sense for someone hired well before it ended (260 days ago)
    if (r.login in ('sam','sue','alex') or r.name in ('Lucas Maes','Noah Jacobs','Hugo Bernard','Amelia Clarke') or (r.login is null and p_blueprint ? 'employees' and random() < 0.3))
       and r.started < current_date - 300 then
      insert into hr.contract (company_id, employee_id, name, valid, kind, wage, wage_period, department_id, job_id, calendar_id, state)
      values (p_company, r.id, r.name || ' – ' || to_char(r.started, 'YYYY'), daterange(r.started, (current_date - 260)::date), 'permanent',
              round(r.wage / 1.06, 0), 'month', (select department_id from hr.employee where id = r.id), (select job_id from hr.employee where id = r.id), v_cal, 'expired');
      v_start := (current_date - 260)::date;
    else
      v_start := r.started;
    end if;
    insert into hr.contract (company_id, employee_id, name, valid, trial_ends_on, kind, wage, wage_period, department_id, job_id, calendar_id, state)
    values (p_company, r.id, r.name || ' – ' || to_char(v_start, 'YYYY-MM'), daterange(v_start, case when r.name = 'Chloé Petit' then (current_date + 200)::date end),
            case when v_start > current_date - 180 and v_start = r.started then (v_start + 180) end,
            case when r.name = 'Chloé Petit' then 'fixed_term' else 'permanent' end, r.wage, 'month',
            (select department_id from hr.employee where id = r.id), (select job_id from hr.employee where id = r.id), v_cal, 'running');
  end loop;

  -- skills and résumés
  insert into hr.skill_type (name) select x from unnest(array['Languages','Software','Trades']) x where not exists (select 1 from hr.skill_type where name = x);
  insert into hr.skill (type_id, name)
  select t.id, s.name from hr.skill_type t join (values ('Languages','Dutch'), ('Languages','French'), ('Languages','English'), ('Languages','German'),
       ('Software','Spreadsheets'), ('Software','ERP'), ('Software','CAD'), ('Software','SQL'), ('Trades','Forklift licence'), ('Trades','Electrical installation'), ('Trades','Ergonomics certification')) s(t, name) on s.t = t.name
   on conflict (type_id, name) do nothing;
  insert into hr.person_skill (employee_id, skill_id, progress)
  select e.id, s.id, (array[25, 50, 75, 100])[1 + (e.id + s.id) % 4] from demo_emp e cross join hr.skill s where (e.id * 7 + s.id * 3) % 4 = 0;
  insert into hr.resume_line (employee_id, kind, name, period, description)
  select e.id, x.kind, x.name, daterange((e.started - (x.years_before * 365))::date, (e.started - (x.years_before * 365) + 700)::date), x.descr
    from demo_emp e cross join (values ('experience', 'Previous position', 3, 'Similar role at a regional distributor.'), ('education', 'Bachelor degree', 7, 'Business or technical studies.')) x(kind, name, years_before, descr)
   where e.id % 3 = 0;
  -- a departure registered this quarter
  if not (p_blueprint ? 'employees') then
    insert into hr.employee (company_id, name, department_id, job_id, job_title, work_email, calendar_id, tz, hourly_cost, badge_code)
    select p_company, 'Thomas Michiels', department_id, job_id, job_title, 'thomas.michiels@' || v_dom, v_cal, v_tz, hourly_cost, 'NW' || lpad((1000 + (select coalesce(max(id), 0) from hr.employee))::text, 5, '0')
      from hr.employee where id = (select id from demo_emp where id is not null order by (dept in ('Operations','Sales','General')) desc, id desc limit 1) returning id into v_gone;
    insert into hr.contract (company_id, employee_id, name, valid, kind, wage, state, calendar_id)
    values (p_company, v_gone, 'Thomas Michiels – 2019', daterange('2019-03-04', null), 'permanent', 3100, 'running', v_cal);
    perform hr.employee_depart(v_gone, (current_date - 90)::date, 'resigned', 'Moved abroad; exit interview done.');
    v_n := v_n + 1;
  end if;
  drop table demo_emp;
  return jsonb_build_object('employees', v_n, 'departments', (select count(*) from hr.department where company_id = p_company),
                            'contracts', (select count(*) from hr.contract where company_id = p_company), 'skills', (select count(*) from hr.person_skill ps join hr.employee e on e.id = ps.employee_id where e.company_id = p_company));
end $$;
