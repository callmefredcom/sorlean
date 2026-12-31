-- =====================================================================
-- Extensions: the conventions for an add-on's own schema
-- =====================================================================
-- An add-on keeps its tables in a schema of its own (addons/<name>/migrations, see Help Docs: Extending). Its tables
-- are written like SORlean's (like core._base including all, a comment, flags), and the add-on's migration ends with
--   select core.apply_extension_conventions('<schema>');
-- which secures them the way core.apply_conventions() secures SORlean's own. The schema's name is its permission
-- domain: core.role_grant rows on that domain (or on *) decide who reads and writes its rows.

create function core.apply_extension_conventions(p_schema text) returns text language plpgsql as $$
declare
  c_core constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  c_paths constant text[] := array['api','app','assistant','auth','contact','demo','docs','embed','extensions','health','insights','mcp','me','media','openapi','s'];
  r record; col record; v_tbl text; v_entity text; v_cols text[]; v_flags text; v_parent record; v_company text; v_own text; v_party text;
  v_read text; v_write text; v_lr text; v_sel text; v_skip text; v_default text; v_missing text; v_n int := 0; v_idx int := 0;
begin
  if p_schema is null or p_schema !~ '^[a-z][a-z0-9_]*$' or p_schema ~ '^pg_' or p_schema = any(c_core)
     or p_schema in ('public', 'information_schema') then
    raise exception 'core.apply_extension_conventions: % is not an extension schema (lower-case letters, digits and _, beside SORlean''s own schemas)', coalesce(p_schema, 'null');
  end if;
  -- its tables are served at /<schema>/<table>s: the name cannot be a path the gateway serves already
  if p_schema = any(c_paths) then
    raise exception 'core.apply_extension_conventions: % is a path the gateway serves; give the schema another name', p_schema;
  end if;
  if not exists (select 1 from pg_namespace where nspname = p_schema) then
    -- an add-on that dropped its schema: its rules go with it
    delete from core.rls_rule where domain = p_schema;
    if not found then raise exception 'core.apply_extension_conventions: the schema % does not exist', p_schema; end if;
    insert into core.setting (key, value) values ('schema_version', to_jsonb(clock_timestamp()::text))
    on conflict (key) do update set value = excluded.value;
    return format('%s: schema dropped, its rules removed', p_schema);
  end if;

  for r in select c.oid, c.relname, obj_description(c.oid) as descr
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind = 'r' and n.nspname = p_schema order by c.relname loop
    v_tbl := format('%I.%I', p_schema, r.relname);
    v_entity := p_schema || '.' || r.relname;
    if r.descr is null then v_missing := concat_ws(', ', v_missing, v_tbl); continue; end if;
    -- a table that secures itself says so (flags: manual) and is left as it is
    if r.descr ~ '\| flags:.*\mmanual\M' then continue; end if;
    select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
    v_flags := coalesce(substring(r.descr from '\| flags: (.*)$'), '');
    if not ('id' = any(v_cols)) then
      raise exception '% has no id column: write it like core._base including all', v_tbl;
    end if;
    execute format('alter table %s enable row level security', v_tbl);
    for col in select policyname from pg_policies where schemaname = p_schema and tablename = r.relname
                and policyname in ('p_select', 'p_insert', 'p_update', 'p_delete') loop
      execute format('drop policy %I on %s', col.policyname, v_tbl);
    end loop;
    execute format('revoke all on %s from erp_api', v_tbl);
    -- internal tables are touched only by definer functions: no API access at all
    if v_flags ~ '\minternal\M' then
      delete from core.rls_rule where entity = v_entity;
      continue;
    end if;

    -- touch, audit, custom fields, trash, action-only guards: as on SORlean's own tables
    if 'updated_at' = any(v_cols) then
      execute format('create or replace trigger zz_touch before update on %1$s for each row execute function core.touch()', v_tbl);
    end if;
    if v_flags ~ '\maudited\M' then
      select coalesce(string_agg(quote_literal(a.attname), ', '), '') into v_skip from pg_attribute a
       where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
         and (col_description(r.oid, a.attnum) like '%never returned by the API%' or col_description(r.oid, a.attnum) like '%[no-audit]%');
      execute format('create or replace trigger zz_audit after insert or update or delete on %1$s for each row execute function core.audit(%2$s)', v_tbl, v_skip);
    end if;
    if 'extra' = any(v_cols) then
      execute format('create or replace trigger aa_check_extra before insert or update of extra on %1$s for each row execute function core.check_extra()', v_tbl);
    end if;
    if 'deleted_at' = any(v_cols) then
      if exists (select 1 from pg_constraint k where k.conrelid = r.oid and k.contype = 'u') then
        raise exception '% has a trash (deleted_at) and a UNIQUE constraint; use a unique index with "where deleted_at is null" instead so trashed rows are left out', v_tbl;
      end if;
      execute format('create or replace trigger aa_soft_delete before delete on %1$s for each row execute function core.soft_delete()', v_tbl);
      if to_regclass(format('%I.%I', p_schema, 'live_' || p_schema || '_' || r.relname)) is null then
        execute format('create index %I on %s (id) where deleted_at is null', 'live_' || p_schema || '_' || r.relname, v_tbl);
      end if;
    end if;
    for col in select a.attname, pg_get_expr(d.adbin, d.adrelid) as def
                 from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and col_description(r.oid, a.attnum) like '%[action-only]%' loop
      v_default := regexp_replace(coalesce(col.def, ''), '^''(.*)''::[a-z ]+$', '\1');
      execute format('create or replace trigger %1$I before insert or update of %3$I on %2$s for each row execute function core.guard_action_only(%3$L, %4$L)',
                     'aa_guard_' || col.attname, v_tbl, col.attname, v_default);
    end loop;

    -- row-level security: the companies of the request, then the scope the caller's roles give on the extension's domain
    v_lr := case when v_flags ~ '\mprivate\M' then 'write' else 'read' end;
    v_company := case when 'company_id' = any(v_cols) then '(company_id = any((select core.company_ids())::bigint[]))' else 'true' end;
    -- a child table (NOT NULL, ON DELETE CASCADE foreign key to a parent) is visible when its parent is
    select format('%I.%I', pn.nspname, pc.relname) as parent, a.attname as col into v_parent
      from pg_constraint k join pg_class pc on pc.oid = k.confrelid join pg_namespace pn on pn.oid = pc.relnamespace
      join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
     where k.conrelid = r.oid and k.contype = 'f' and k.confdeltype = 'c' and a.attnotnull and array_length(k.conkey, 1) = 1
       and k.confrelid <> r.oid and (pn.nspname = p_schema or pn.nspname = any(c_core))
       and not ('owner_id' = any(v_cols)) and not ('company_id' = any(v_cols)) and v_flags !~ '\mprivate\M'
     order by (pn.nspname = p_schema) desc, k.conkey[1] limit 1;
    v_own := case when 'owner_id' = any(v_cols) then '(owner_id = (select core.uid()) or owner_id is null)'
                  when 'user_id' = any(v_cols) then '(user_id = (select core.uid()))' else 'true' end;
    v_party := case when 'party_id' = any(v_cols) then '(party_id = any((select core.my_party_ids())::bigint[]))' else 'false' end;
    if v_parent.parent is not null then
      -- read with the parent row, written by whoever may change it
      v_read  := format('(select core.perm_scope(%L, %L)) is not null and exists (select 1 from %s p where p.id = %I)', p_schema, v_lr, v_parent.parent, v_parent.col);
      v_write := format('(select core.perm_scope(%L, %L)) is not null and core.can_change(%L, %I)', p_schema, 'write', replace(v_parent.parent, '"', ''), v_parent.col);
    else
      if not ('company_id' = any(v_cols)) and v_flags !~ '\mshared\M' then
        raise exception '% has no company_id, so every company would read its rows: add "company_id bigint not null default core.company_id() references core.company", or flag the table shared (comment ending in "| flags: shared")', v_tbl;
      end if;
      v_read  := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company, p_schema, v_lr, v_own, v_party);
      v_write := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company, p_schema, 'write', v_own, v_party);
    end if;
    insert into core.rls_rule (entity, domain, read_level, write_level, read_expr, write_expr, parent, parent_col)
    values (v_entity, p_schema, v_lr, 'write', v_read, v_write, null, null)   -- the parent is part of the predicates
    on conflict (entity) do update set domain = excluded.domain, read_level = excluded.read_level, write_level = excluded.write_level,
           read_expr = excluded.read_expr, write_expr = excluded.write_expr, parent = excluded.parent, parent_col = excluded.parent_col;
    execute format('create policy p_select on %s for select to erp_api using (%s)', v_tbl, v_read);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_tbl, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_tbl, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_tbl, v_write);

    -- grants: every column except secrets (comment says "never returned by the API"); append-only tables are written by the database alone
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into v_sel from pg_attribute a
     where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and coalesce(col_description(r.oid, a.attnum), '') not like '%never returned by the API%';
    execute format('grant select (%s) on %s to erp_api', v_sel, v_tbl);
    if v_flags !~ '\mappend-only\M' then execute format('grant insert, update, delete on %s to erp_api', v_tbl); end if;
    v_n := v_n + 1;
  end loop;
  if v_missing is not null then raise exception 'tables without a comment: %', v_missing; end if;
  -- rules of tables the extension no longer has
  delete from core.rls_rule x where x.domain = p_schema
     and not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind = 'r' and n.nspname || '.' || c.relname = x.entity);

  -- views read as their caller, so the rules of the tables under them apply
  for r in select format('%I.%I', n.nspname, c.relname) as v, coalesce(c.reloptions::text, '') ~ 'security_invoker=(true|on)' as invoker,
                  coalesce(obj_description(c.oid), '') ~ '\| flags:.*\minternal\M' as internal
             from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind = 'v' and n.nspname = p_schema loop
    if not r.invoker then execute format('alter view %s set (security_invoker = true)', r.v); end if;
    execute format('revoke all on %s from erp_api', r.v);
    if not r.internal then execute format('grant select on %s to erp_api', r.v); end if;
  end loop;

  -- foreign-key indexes (skipping columns that already lead an index)
  for r in select format('%I.%I', n.nspname, c.relname) as tbl, c.relname, a.attname
             from pg_constraint k join pg_class c on c.oid = k.conrelid join pg_namespace n on n.oid = c.relnamespace
             join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            where k.contype = 'f' and n.nspname = p_schema and array_length(k.conkey, 1) = 1
              and not exists (select 1 from pg_index i where i.indrelid = k.conrelid and i.indkey[0] = k.conkey[1])
            group by 1, 2, 3 loop
    execute format('create index if not exists %I on %s (%I)', 'fk_' || p_schema || '_' || r.relname || '_' || r.attname, r.tbl, r.attname);
    v_idx := v_idx + 1;
  end loop;

  execute format('grant usage on schema %I to erp_api', p_schema);
  execute format('grant usage on all sequences in schema %I to erp_api', p_schema);
  -- functions: anything that changes data runs with definer rights and a pinned search_path; only those documented
  -- as '@action' are callable by the API role, and each of those checks the caller's rights itself
  for r in select p.oid::regprocedure as sig, p.provolatile, coalesce(obj_description(p.oid), '') as descr
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = p_schema and p.prokind = 'f' loop
    if r.provolatile = 'v' then
      execute format('alter function %s security definer set search_path = pg_catalog, public, pg_temp', r.sig);
      if r.descr not like '@action%' then
        execute format('revoke execute on function %s from public', r.sig);
      end if;
    end if;
    if r.descr like '@action%' then
      execute format('grant execute on function %s to erp_api', r.sig);
    end if;
  end loop;
  -- gateways reload their catalog
  insert into core.setting (key, value) values ('schema_version', to_jsonb(clock_timestamp()::text))
  on conflict (key) do update set value = excluded.value;
  return format('%s: %s tables secured, %s foreign-key indexes created', p_schema, v_n, v_idx);
end $$;
comment on function core.apply_extension_conventions(text) is 'Applies SORlean''s conventions to the tables and functions of an add-on''s own schema (touch, audit, trash, action-only guards, row-level security by company and by the grants on the schema''s name as a domain, grants, FK indexes). Idempotent: an add-on''s migration ends with it.';

create function core.extension_schemas() returns text[] language sql stable security definer set search_path = core, pg_temp as
$$ select coalesce(array_agg(distinct domain order by domain), '{}') from core.rls_rule
    where domain <> all(array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing']) $$;
comment on function core.extension_schemas() is 'The add-on schemas core.apply_extension_conventions secured: the gateway serves their tables, views and actions like SORlean''s own domains.';
