\set ON_ERROR_STOP 1
-- Agents and the people who answer for them: an agent's principal is set by an administrator, and every change made
-- through an API key records the key and, for an agent, its principal; a posted entry records who posted it.
-- Each block runs as the gateway does: core.begin_request with the key, then the API role, in one transaction.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; if v_code = '' then v_code := sqlstate; end if; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

-- an accountant, the bookkeeping agent they answer for, an administrator, a customer contact
insert into core.party (name, kind, company_id) values ('Attr Accountant', 'person', 1), ('Attr Agent', 'person', 1), ('Attr Admin', 'person', 1), ('Attr Portal', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case name when 'Attr Agent' then 'agent' when 'Attr Portal' then 'portal' else 'internal' end, 1
  from core.party where name like 'Attr %';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login in ('attr.accountant', 'attr.agent') and r.code in ('employee', 'accountant')) or (u.login = 'attr.admin' and r.code = 'admin')
  or (u.login = 'attr.portal' and r.code = 'portal');
select id as acc from core.app_user where login = 'attr.accountant' \gset
select id as agent from core.app_user where login = 'attr.agent' \gset
select id as adm from core.app_user where login = 'attr.admin' \gset
select id as portal from core.app_user where login = 'attr.portal' \gset
select core.api_key_create(:agent, 'bookkeeping agent') as k_agent, core.api_key_create(:acc, 'accountant') as k_acc,
       core.api_key_create(:adm, 'admin') as k_adm, core.api_key_create(:portal, 'portal') as k_portal \gset
select id as c_agent from core.credential where user_id = :agent and name = 'bookkeeping agent' \gset
select id as c_acc from core.credential where user_id = :acc and name = 'accountant' \gset

-- only an administrator sets a principal, only on an agent, only to an active member of staff
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_acc', null) x \gset
set local role :"dbr";
select pg_temp.denied(format('select core.user_set_principal(%s, %s)', :agent, :acc), '42501', 'an accountant cannot name themself the agent''s principal');
commit;
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_adm', null) x \gset
set local role :"dbr";
select pg_temp.denied(format('select core.user_set_principal(%s, %s)', :acc, :adm), 'not_an_agent', 'a person has no principal');
select pg_temp.denied(format('select core.user_set_principal(%s, %s)', :agent, :portal), 'principal_invalid', 'a customer contact cannot answer for an agent');
select pg_temp.denied(format('select core.user_set_principal(%s, %s)', :agent, :agent), 'principal_invalid', 'nor can the agent answer for itself');
select pg_temp.denied(format('update core.app_user set principal_id = %s where id = %s', :acc, :agent), 'action_only', 'the principal is not written directly');
select pg_temp.eq(core.user_set_principal(:agent, :acc), :acc::bigint, 'an administrator names the accountant the agent''s principal');
commit;
select pg_temp.eq((select principal_id from core.app_user where id = :agent), :acc::bigint, 'the agent records its principal');
select pg_temp.eq((select count(*) from core.event where topic = 'core.user.principal_changed' and entity_id = :agent), 1::bigint, 'the change is an event');

-- the agent drafts and posts an entry: the key, the agent and its principal are on the record
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_agent', null) x \gset
set local role :"dbr";
select pg_temp.eq((:'ident'::jsonb ->> 'credential_id')::bigint, :c_agent::bigint, 'the agent''s identity names the key it signed in with');
select pg_temp.eq((core.credential_id(), core.principal_id()), (:c_agent::bigint, :acc::bigint), 'and the request carries the key and the principal');
insert into accounting.journal_entry (company_id, journal_id, type, ref) values (1, (select id from accounting.journal where company_id = 1 and type = 'general' order by id limit 1), 'entry', 'agent drafted') returning id as m \gset
insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit) values (:m, 1, 3, 'agent', 50, 0), (:m, 1, 7, 'agent', 0, 50);
select accounting.journal_entry_post(:m) \g /dev/null
commit;
select pg_temp.eq((select (user_id, principal_id, credential_id) from core.audit_log where entity = 'accounting.journal_entry' and entity_id = :m and operation = 'insert'),
                  (:agent::bigint, :acc::bigint, :c_agent::bigint), 'the audit trail shows the agent drafted the entry, with which key, answering to whom');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'accounting.journal_entry' and entity_id = :m
                    and (user_id, principal_id, credential_id) is distinct from (:agent::bigint, :acc::bigint, :c_agent::bigint)), 0::bigint,
                  'every change of the posting carries the same three');
select pg_temp.eq((select (posted_by, posted_principal_id) from accounting.journal_entry where id = :m), (:agent::bigint, :acc::bigint),
                  'the posted entry names the agent that posted it and its principal');

-- the accountant reverses it to draft and posts it themself: a person has no principal
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_acc', null) x \gset
set local role :"dbr";
select accounting.journal_entry_reset_to_draft(:m) \g /dev/null
select pg_temp.eq((select (posted_by, posted_principal_id) from accounting.journal_entry where id = :m), (null::bigint, null::bigint), 'back to draft, the entry no longer names who posted it');
select accounting.journal_entry_post(:m) \g /dev/null
commit;
select pg_temp.eq((select (posted_by, posted_principal_id) from accounting.journal_entry where id = :m), (:acc::bigint, null::bigint), 'posted by the accountant, it names them alone');
select pg_temp.eq((select (principal_id, credential_id) from core.audit_log where entity = 'accounting.journal_entry' and entity_id = :m order by id desc limit 1),
                  (null::bigint, :c_acc::bigint), 'and their change records their key, with no principal');

-- the principal at the time stays on the record when it changes
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_adm', null) x \gset
set local role :"dbr";
select pg_temp.eq(core.user_set_principal(:agent, null), null::bigint, 'an administrator clears the principal');
commit;
select pg_temp.eq((select principal_id from core.audit_log where entity = 'accounting.journal_entry' and entity_id = :m and operation = 'insert'), :acc::bigint,
                  'the agent''s earlier changes still name the principal of the time');
begin;
select x as ident, coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_agent', null) x \gset
set local role :"dbr";
select pg_temp.eq(core.principal_id(), null::bigint, 'an agent without a principal carries none');
commit;

-- customers never see who is behind an entry
select pg_temp.eq((select count(*) from core.field_permission fp join core.role r on r.id = fp.role_id
                    where r.code = 'portal' and fp.entity = 'accounting.journal_entry' and fp.field in ('posted_by', 'posted_principal_id') and not fp.can_read), 2::bigint,
                  'a customer contact reads neither who posted an entry nor their principal');
select pg_temp.eq((select count(*) from core.field_permission fp join core.role r on r.id = fp.role_id
                    where r.code = 'portal' and fp.entity = 'core.audit_log' and fp.field in ('principal_id', 'credential_id') and not fp.can_read), 2::bigint,
                  'nor, in a record''s history, the principal or the key behind a change');

-- jobs and maintenance have no key
select pg_temp.eq((core.credential_id(), core.principal_id()), (null::bigint, null::bigint), 'outside a request there is no key and no principal');
