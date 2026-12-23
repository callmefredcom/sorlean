-- Shared calendars and catalog rows, translations and stock valuation (tests/23_users.sql, 31_inventory_to_gl.sql):
--   * Work calendars, time off, resources, products, price lists, vendor prices and combo choice groups belong to the
--     request's company by default; a row without a company is shared by every company and kept by platform
--     administrators, and so is every row that hangs off it (a shared calendar's slots, a shared product's variants,
--     units and options, a shared price list's rules, a shared choice group's items).
--   * core.can_change(entity, id): whether the caller may change a row under its table's rule. A translation is written
--     by whoever may change the row it translates.
--   * The cost of an average or FIFO variant, the costing method and valuation of a category, and the category of a
--     product (to one valued another way) change directly only while no stock is valued under them
--     (inventory.valuation_guard).
-- Data: on a single-company installation, the rows above without a company become that company's, so the people who
-- keep them today keep doing so. With several companies they stay shared.

-- rows this migration fills in are not changes anyone made: no updated_at bump and no audit entry (core.backfilling)
select set_config('app.backfill', 'on', true), core.trust_begin();

-- ---------------------------------------------------------------- translations follow the row they translate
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

-- ---------------------------------------------------------------- a company's own rows by default
alter table core.work_calendar alter column company_id set default core.company_id();
alter table core.time_off alter column company_id set default core.company_id();
alter table core.resource alter column company_id set default core.company_id();
alter table catalog.product alter column company_id set default core.company_id();
alter table catalog.price_list alter column company_id set default core.company_id();
alter table catalog.supplier_price alter column company_id set default core.company_id();
alter table catalog.combo alter column company_id set default core.company_id();
comment on column core.work_calendar.company_id is 'Company whose calendar it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.resource.company_id is 'Company whose resource it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.time_off.company_id is 'Company the period applies to (default: the request''s company); NULL = every company, kept by platform administrators.';
comment on column catalog.product.company_id is 'Company whose product it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.combo.company_id is 'Company whose choice group it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.price_list.company_id is 'Company whose price list it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.supplier_price.company_id is 'Company whose vendor price it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.variant.cost is 'Unit cost in company currency: manual for standard costing, maintained by inventory for average/FIFO (set directly only while none is in stock).';

do $$
declare v_company bigint;
begin
  if (select count(*) from core.company) = 1 then
    select id into v_company from core.company;
    update core.work_calendar set company_id = v_company where company_id is null;
    update core.time_off set company_id = v_company where company_id is null;
    update core.resource set company_id = v_company where company_id is null;
    update catalog.product set company_id = v_company where company_id is null;
    update catalog.price_list set company_id = v_company where company_id is null;
    update catalog.supplier_price set company_id = v_company where company_id is null;
    update catalog.combo set company_id = v_company where company_id is null;
  end if;
end $$;

-- ---------------------------------------------------------------- stock valuation changes through its movements
create function inventory.has_valued_stock(p_variant_ids bigint[]) returns boolean language sql stable security definer
set search_path = inventory, pg_temp as $$
  select exists (select 1 from inventory.valuation_layer where variant_id = any(p_variant_ids)
                  group by variant_id, company_id having coalesce(sum(quantity), 0) <> 0 or sum(value) <> 0)
$$;
comment on function inventory.has_valued_stock(bigint[]) is 'True when any of the variants has stock with a value in some company (valuation layers that do not net to zero).';

-- how stock is valued changes through its movements: the cost of an average or FIFO variant, the costing method and
-- valuation of a category, and the category of a product hold still while stock is valued under them
create function inventory.valuation_guard() returns trigger language plpgsql as $$
declare v_old record; v_new record;
begin
  if core.in_action() or core.is_maintenance() or core.is_trusted() then return new; end if;
  if tg_table_name = 'variant' then
    if new.cost is distinct from old.cost
       and (select coalesce(c.costing_method, 'standard') from catalog.product p left join catalog.category c on c.id = p.category_id where p.id = new.product_id) <> 'standard'
       and inventory.has_valued_stock(array[new.id]) then
      perform core.fail('cost_follows_stock', 'the cost of an average or FIFO product follows the value of its stock',
                        'Receive, adjust or add a landed cost to change it; set it directly only while none is in stock.', 'cost');
    end if;
  elsif tg_table_name = 'category' then
    if (new.costing_method, new.valuation) is distinct from (old.costing_method, old.valuation)
       and inventory.has_valued_stock(array(select v.id from catalog.variant v join catalog.product p on p.id = v.product_id where p.category_id = new.id)) then
      perform core.fail('category_has_stock', 'products of this category have stock valued by its costing method',
                        'Change the costing method or valuation while none of its products is in stock, or use a new category.', 'costing_method');
    end if;
  elsif tg_table_name = 'product' then
    select coalesce(costing_method, 'standard') as m, coalesce(valuation, 'periodic') as v into v_old from catalog.category where id = old.category_id;
    select coalesce(costing_method, 'standard') as m, coalesce(valuation, 'periodic') as v into v_new from catalog.category where id = new.category_id;
    if (coalesce(v_old.m, 'standard'), coalesce(v_old.v, 'periodic')) is distinct from (coalesce(v_new.m, 'standard'), coalesce(v_new.v, 'periodic'))
       and inventory.has_valued_stock(array(select id from catalog.variant where product_id = new.id)) then
      perform core.fail('category_has_stock', 'this product has stock valued by the costing method of its category',
                        'Move it to a category valued the same way, or while none is in stock.', 'category_id');
    end if;
  end if;
  return new;
end $$;
comment on function inventory.valuation_guard() is 'Keeps how stock is valued in step with its valuation layers: refuses a direct change to the cost of an average or FIFO variant, to a category''s costing method or valuation, or to a product''s category (to one valued differently) while stock is valued.';
create trigger ab_valuation_guard before update of cost on catalog.variant for each row execute function inventory.valuation_guard();
create trigger ab_valuation_guard before update of costing_method, valuation on catalog.category for each row execute function inventory.valuation_guard();
create trigger ab_valuation_guard before update of category_id on catalog.product for each row execute function inventory.valuation_guard();

-- ---------------------------------------------------------------- policies: shared rows and what hangs off them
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
  c_shared_rows constant text[] := array['core.tag','core.currency_rate','core.work_calendar','core.time_off','core.resource',
        'catalog.product','catalog.price_list','catalog.supplier_price','catalog.combo'];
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

select core.trust_end(), set_config('app.backfill', '', true);
