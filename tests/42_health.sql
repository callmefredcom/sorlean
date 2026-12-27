\set ON_ERROR_STOP 1
-- The health of a build: every table carries the conventions core.apply_conventions() promises (sql/99_finalize.sql), the
-- invariants cover links, manufacturing, payroll and expenses, and the daily check reports what it finds (sql/33_operations.sql).
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.code(q text) returns text language plpgsql as $$
declare d text;
begin execute q; return null;
exception when others then get stacked diagnostics d = pg_exception_detail; return coalesce(nullif(d, ''), split_part(sqlerrm, ':', 1)); end $$;

-- 1. the conventions, on every table of the SORlean schemas
create temp view health_table as
  select c.oid, n.nspname || '.' || c.relname as tbl, coalesce(obj_description(c.oid), '') as descr, c.relrowsecurity,
         coalesce(obj_description(c.oid), '') ~ '\| flags:.*\minternal\M' as is_internal,
         array(select a.attname::text from pg_attribute a where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped) as cols
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind = 'r' and c.relname <> '_base'
     and n.nspname in ('core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing');
create temp view health_trigger as select tgrelid, tgname from pg_trigger where not tgisinternal;
select pg_temp.eq((select count(*) from health_table where descr = ''), 0::bigint, 'every table has a comment');
select pg_temp.eq((select count(*) from health_table where not is_internal and not relrowsecurity), 0::bigint, 'row-level security is on for every table the API reaches');
select pg_temp.eq((select count(*) from health_table t where not is_internal
                    and (select count(*) from pg_policy p where p.polrelid = t.oid and p.polname in ('p_select','p_insert','p_update','p_delete')) < 4),
                  0::bigint, 'and each of them has its four policies');
select pg_temp.eq((select count(*) from health_table t where is_internal and has_table_privilege('erp_api', t.oid, 'select')), 0::bigint,
                  'an internal table is out of the API role''s reach');
select pg_temp.eq((select count(*) from health_table t where not is_internal and descr ~ '\| flags:.*\maudited\M'
                    and not exists (select 1 from health_trigger g where g.tgrelid = t.oid and g.tgname = 'zz_audit')), 0::bigint, 'every audited table has its audit trigger');
select pg_temp.eq((select count(*) from health_table t where not is_internal and 'updated_at' = any(cols)
                    and not exists (select 1 from health_trigger g where g.tgrelid = t.oid and g.tgname = 'zz_touch')), 0::bigint, 'every table with updated_at is touched');
select pg_temp.eq((select count(*) from health_table t where not is_internal and 'deleted_at' = any(cols)
                    and not exists (select 1 from health_trigger g where g.tgrelid = t.oid and g.tgname = 'aa_soft_delete')), 0::bigint, 'every table with a trash soft-deletes');
select pg_temp.eq((select count(*) from health_table t where not is_internal and 'entity' = any(cols) and 'entity_id' = any(cols)
                    and not exists (select 1 from health_trigger g where g.tgrelid = t.oid and g.tgname = 'aa_check_entity')), 0::bigint, 'every polymorphic link checks its entity');
select pg_temp.eq((select count(*) from health_table t where not is_internal and 'entity' = any(cols) and 'entity_id' = any(cols)
                    and not exists (select 1 from core.rls_rule r where r.entity = t.tbl and r.read_expr like '%entity_id%')), 0::bigint,
                  'and is only visible through the record it hangs on');
select pg_temp.eq((select count(*) from pg_constraint k join health_table t on t.oid = k.conrelid
                    where k.contype = 'f' and array_length(k.conkey, 1) = 1 and k.confdeltype in ('c', 'n')
                      and not exists (select 1 from pg_index i where i.indrelid = k.conrelid and i.indkey[0] = k.conkey[1])), 0::bigint,
                  'every cascading foreign key is indexed');
select pg_temp.eq((select count(*) from health_table t where not is_internal and not exists (select 1 from core.rls_rule r where r.entity = t.tbl)), 0::bigint,
                  'every table the API reaches has its access rule');
-- functions: anything that writes runs as the owner with a pinned search_path; the API role calls actions and the gateway's plumbing, nothing else
create temp view health_function as
  select p.oid, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig, p.provolatile, p.prosecdef, p.proconfig,
         coalesce(obj_description(p.oid), '') like '@action%' as is_action, p.prorettype = 'trigger'::regtype as is_trigger
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
     and n.nspname in ('core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing');
select pg_temp.eq((select count(*) from health_function where provolatile = 'v' and not prosecdef), 0::bigint, 'every function that writes runs as the owner');
select pg_temp.eq((select count(*) from health_function where provolatile = 'v' and not exists (select 1 from unnest(proconfig) c where c like 'search_path=%')), 0::bigint,
                  'with a pinned search_path');
select pg_temp.eq((select string_agg(sig, ', ' order by sig) from health_function
                    where provolatile = 'v' and not is_action and not is_trigger and has_function_privilege('erp_api', oid, 'execute')
                      and split_part(sig, '(', 1) not in ('core.attachment_store', 'core.authenticate', 'core.begin_request', 'core.fail', 'core.hard_delete_mode',
                                                           'core.idempotency_claim', 'core.idempotency_put', 'core.insight_share_snapshot', 'core.llm_log', 'core.signin_consume',
                                                           'core.signin_start', 'web.enquiry_submit')),
                  null::text, 'the API role executes no writing function but the actions and the gateway''s plumbing');
select pg_temp.eq((select count(*) from health_function where is_action and not has_function_privilege('erp_api', oid, 'execute')), 0::bigint, 'and every action');
select pg_temp.eq((select count(*) from health_function where provolatile = 'v' and not is_trigger and not is_action and has_function_privilege('erp_api', oid, 'execute')
                    and (select count(*) from core.job j where j.command like '%' || split_part(sig, '(', 1) || '(%') > 0), 0::bigint,
                  'a job''s function is an action or out of the API role''s reach');
select pg_temp.eq((select count(*) from core.job j where command like 'select %'
                    and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                     where n.nspname || '.' || p.proname = substring(j.command from 'select ([a-z_]+\.[a-z_]+)\('))), 0::bigint,
                  'every job calls a function that exists');

-- 2. the invariants: the links no foreign key can check, manufacturing, payroll and expenses
-- the suites before this one leave the demo's sales account doubling as a stock account (a stock_value_drift): the counts below start from what they left
select count(*) as before from core.check_invariants() \gset
select count(*) as before_co1 from core.check_invariants() where company_id = 1 \gset
select pg_temp.eq((select count(*) from core.check_invariants() where check_name in ('dangling_reference', 'production_closed_open_moves', 'production_closed_open_work',
                    'work_order_time_running', 'payroll_entry_missing', 'payroll_entry_mismatch', 'expense_entry_missing')), 0::bigint,
                  'the suites before this one left the new invariants intact');
do $$
declare v_wc bigint; v_po bigint; v_wo bigint; v_var bigint := (select id from catalog.variant order by id limit 1);
        v_emp bigint := (select id from hr.employee order by id limit 1); v_party bigint := (select id from core.party order by id limit 1);
begin
  perform set_config('app.action', 'on', true);   -- states are action-only: stand in for the actions to leave the rows half done
  insert into mfg.work_center (name, company_id) values ('Health bench', 1) returning id into v_wc;
  insert into mfg.production_order (company_id, variant_id, quantity, state, name) values (1, v_var, 1, 'done', 'MO/HEALTH') returning id into v_po;
  insert into mfg.work_order (production_id, name, work_center_id, state) values (v_po, 'Still to do', v_wc, 'pending');
  insert into mfg.work_order (production_id, name, work_center_id, state) values (v_po, 'Finished', v_wc, 'done') returning id into v_wo;
  insert into mfg.time_log (work_order_id, work_center_id) values (v_wo, v_wc);
  insert into accounting.payroll_run (company_id, name, period_start, period_end, date, state) values (1, 'PAY/HEALTH', '2026-11-01', '2026-11-30', '2026-11-30', 'posted');
  insert into hr.expense (company_id, employee_id, name, total, currency_id, state) values (1, v_emp, 'Health taxi', 10, (select currency_id from core.company where id = 1), 'posted');
  insert into comms.follower (entity, entity_id, party_id, topics) values ('sales.sales_order', 987654321, v_party, '{}');
  insert into core.translation (entity, entity_id, field, lang, value) values ('catalog.product', 987654321, 'name', 'fr', 'Fantôme');
end $$;
select id as po from mfg.production_order where name = 'MO/HEALTH' \gset
select id as run from accounting.payroll_run where name = 'PAY/HEALTH' \gset
select id as expense from hr.expense where name = 'Health taxi' \gset
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'production_closed_open_work' and entity_id = :po), 1::bigint,
                  'a done production order with a work order still to do is reported');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'work_order_time_running' and detail like '%MO/HEALTH%'), 1::bigint,
                  'time running on a finished work order is reported');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'payroll_entry_missing' and entity_id = :run), 1::bigint,
                  'a posted payroll run without its entry is reported');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'expense_entry_missing' and entity_id = :expense), 1::bigint,
                  'a posted expense without its entry is reported');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'dangling_reference' and entity in ('comms.follower', 'core.translation') and detail like '% 987654321 no longer exists'),
                  2::bigint, 'a follower and a translation of a record that is gone are reported, with the record');
select pg_temp.eq((select count(*) from core.check_invariants() where check_name = 'dangling_reference' and company_id is null), 2::bigint, 'a link that carries no company is nobody''s');
select pg_temp.eq((select count(*) from core.check_invariants()), (:before + 6)::bigint, 'and nothing else');

-- 3. the daily check: an event per company, remembered by ops_status until a clean run
select coalesce(max(id), 0) as ev0 from core.event \gset
select core.invariants_report() as found \gset
select pg_temp.eq(:found, :before + 6, 'the report counts every violation');
select pg_temp.eq((select count(*) from core.event where id > :ev0 and topic = 'core.invariants.violated' and entity = 'core.company' and entity_id = 1 and company_id = 1
                    and (payload ->> 'violations')::int = :before_co1 + 4
                    and payload -> 'checks' @> '{"payroll_entry_missing": 1, "expense_entry_missing": 1, "work_order_time_running": 1, "production_closed_open_work": 1}'),
                  1::bigint, 'the company gets one event with its violations by check');
select pg_temp.eq((select count(*) from core.event where id > :ev0 and topic = 'core.invariants.violated' and entity = 'core.job'
                    and entity_id = (select id from core.job where name = 'core.check_invariants') and payload -> 'checks' = '{"dangling_reference": 2}'),
                  1::bigint, 'violations of no company are reported on the job itself');
update core.job set next_run_at = now() + interval '1 day' where name <> 'core.check_invariants' and next_run_at <= now();   -- only ours runs at this tick
update core.job set next_run_at = now() where name = 'core.check_invariants';
select pg_temp.eq(core.run_due_jobs(), 1, 'the daily job is due');
select pg_temp.eq((select last_status from core.job where name = 'core.check_invariants'), 'ok', 'and ran');
select core.ops_status() as status \gset
select pg_temp.eq((:'status'::jsonb -> 'problems') @> '[{"code": "invariant_violated", "severity": "critical", "retry_safe": false}]', true, 'ops_status reports what the daily check found');
select pg_temp.eq((:'status'::jsonb ->> 'invariant_violations')::int, :before + 6, 'with the count');
select pg_temp.eq(:'status'::jsonb ->> 'status', 'failing', 'the installation is failing');
-- the rows are put right: the next run clears the problem
do $$ begin
  perform set_config('app.action', 'on', true); perform set_config('app.hard_delete', 'on', true);
  delete from comms.follower where entity_id = 987654321; delete from core.translation where entity_id = 987654321;
  delete from hr.expense where name = 'Health taxi'; delete from accounting.payroll_run where name = 'PAY/HEALTH';
  delete from mfg.production_order where name = 'MO/HEALTH'; delete from mfg.work_center where name = 'Health bench';
end $$;
select pg_temp.eq((select count(*) from core.check_invariants()), :before::bigint, 'all is as it was again');
select pg_temp.eq(core.invariants_report(), :before, 'a clean run reports nothing new');
update core.job set next_run_at = now() where name = 'core.check_invariants';
select pg_temp.eq(core.run_due_jobs(), 1, 'the daily job runs again');
select core.ops_status() as status \gset
select pg_temp.eq((:'status'::jsonb -> 'problems') @> '[{"code": "invariant_violated"}]', :before > 0, 'ops_status reports violations only while there are some');
select pg_temp.eq((:'status'::jsonb ->> 'invariant_violations')::int, :before, 'and counts what is left');

-- 4. the API role cannot run the daily check itself
set role erp_api;
select pg_temp.eq(pg_temp.code('select core.invariants_report()') like 'permission denied%', true, 'the daily check is not an action: the API role cannot call it');
reset role;
