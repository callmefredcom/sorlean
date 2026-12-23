-- =====================================================================
-- SORlean · 18_demo_wizard — what the setup wizard needs beyond the seed
-- library: visitor companies (core.company.settings -> 'demo' holds the
-- blueprint and an expires_at) are purged once expired. demo.purge_company
-- deletes a company's rows table by table (children first, through the
-- foreign-key graph) in maintenance mode, so soft-delete and action guards
-- are skipped but referential integrity is kept. Whatever cannot be
-- deleted cleanly leaves the company and its users deactivated (their keys
-- stop authenticating), and the report says so.
-- =====================================================================

-- rows of tables without company_id that hang off a parent row by foreign key: deleted before the parent.
-- p_rows is a query selecting the ids of the parent rows about to go.
create function demo.purge_children(p_table regclass, p_rows text, p_depth int default 0) returns int language plpgsql as $$
declare c record; n int := 0; v_n int; v_rows text;
begin
  if p_depth > 6 then return 0; end if;
  for c in select k.conrelid::regclass as child, a.attname as col,
                  exists (select 1 from pg_attribute x where x.attrelid = k.conrelid and x.attname = 'id' and not x.attisdropped) as has_id
             from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            where k.contype = 'f' and k.confrelid = p_table and array_length(k.conkey, 1) = 1 and k.confdeltype <> 'c'
              and not exists (select 1 from pg_attribute x where x.attrelid = k.conrelid and x.attname = 'company_id' and not x.attisdropped)
              and k.conrelid <> p_table loop
    v_rows := format('select id from %s where %I in (%s)', c.child, c.col, p_rows);
    -- the child's own children first (work orders under production orders, time logs under work orders ...)
    if c.has_id then n := n + demo.purge_children(c.child, v_rows, p_depth + 1); end if;
    execute format('delete from %s where %I in (%s)', c.child, c.col, p_rows);
    get diagnostics v_n = row_count; n := n + v_n;
  end loop;
  return n;
end $$;
comment on function demo.purge_children(regclass, text, int) is 'demo.purge_company helper: deletes the rows of company-less child tables that reference the p_table rows selected by the p_rows query.';

-- a reference cycle between two company tables (party.owner_id -> app_user, app_user.party_id -> party):
-- nullable foreign keys of the company's rows that point at p_table are cleared so one side can go first
create function demo.purge_unlink(p_table regclass, p_company bigint) returns int language plpgsql as $$
declare c record; n int := 0; v_n int;
begin
  for c in select k.conrelid::regclass as child, a.attname as col
             from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            where k.contype = 'f' and k.confrelid = p_table and array_length(k.conkey, 1) = 1 and not a.attnotnull
              and exists (select 1 from pg_attribute x where x.attrelid = k.conrelid and x.attname = 'company_id' and not x.attisdropped) loop
    execute format('update %s set %I = null where company_id = $1 and %I in (select id from %s where company_id = $1)', c.child, c.col, c.col, p_table) using p_company;
    get diagnostics v_n = row_count; n := n + v_n;
  end loop;
  return n;
end $$;
comment on function demo.purge_unlink(regclass, bigint) is 'demo.purge_company helper: clears the nullable foreign keys of a company''s rows that still point at p_table, breaking reference cycles.';

create function demo.purge_company(p_company bigint) returns jsonb language plpgsql set app.activity_purge = 'on' as $$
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
comment on function demo.purge_company(bigint) is 'Removes a demo company and everything it owns, children before parents through the foreign keys, all or nothing. If something cannot be deleted the company and its users are deactivated instead (API keys die). Returns a report.';

create function demo.purge_expired() returns jsonb language plpgsql as $$
declare r record; v_out jsonb := '[]';
begin
  for r in select id from core.company where (settings #>> '{demo,expires_at}')::timestamptz < now() order by id loop
    v_out := v_out || demo.purge_company(r.id);
  end loop;
  return v_out;
end $$;
comment on function demo.purge_expired() is 'Purges the visitor companies created by the setup wizard once their settings.demo.expires_at has passed (core.job demo.purge_expired, hourly).';

insert into core.job (name, command, schedule) values ('demo.purge_expired', 'select demo.purge_expired()', '1 hour');

-- ---------------------------------------------------------------------
-- It Is Alive: the living company (server/alive.py). A virtual team works one company through the same database path
-- as the API; it is reborn every day. These tables are the server's, read and written on the owner connection only.
-- ---------------------------------------------------------------------
create table demo.alive_company (
  company_id bigint primary key,
  born_at    timestamptz not null default now(),
  reborn_at  timestamptz not null,
  seats      jsonb not null default '[]',
  active     boolean not null default true
);
comment on table demo.alive_company is 'The living company the server runs (active), with when it was born and is reborn, and its seats: one read-only sign-in per team member for visitors, and the key the simulator acts with.';

create table demo.alive_step (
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
create index on demo.alive_step (company_id, id);

create table demo.alive_guest (
  user_id    bigint primary key,
  company_id bigint not null,
  login      text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
comment on table demo.alive_guest is 'Visitors lending a hand in the living company: a temporary user with a writable seat (the team keeps working around them). Deleted with the company.';

create table demo.webhook_inspector (
  token      text primary key,
  company_id bigint not null,
  webhook_id bigint,
  topic_pattern text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
comment on table demo.webhook_inspector is 'Webhooks a visitor registered on the living company to watch deliveries arrive (GET /demo/hooks/<token>); they expire after half an hour.';

create table demo.webhook_catch (
  id          bigint generated always as identity primary key,
  token       text not null,
  received_at timestamptz not null default now(),
  headers     jsonb not null,
  body        text not null
);
comment on table demo.webhook_catch is 'Deliveries received by the webhook inspector (POST /demo/hooks/<token>), shown to the visitor who registered it; purged with the inspector.';
create index on demo.webhook_catch (token, id);
