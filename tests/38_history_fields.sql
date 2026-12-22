\set ON_ERROR_STOP 1
-- A record's history shows no field hidden from its reader: a field some role may not read is written in an audit entry
-- of its own, and core.audit_log's read policy hides an entry recording a field the reader's database role cannot select.
-- Each block runs as the gateway does: core.begin_request with the key, then the user's profile role, in one transaction.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;

-- a member of staff (the employee role may not read hourly_cost) and an HR officer (who may)
insert into core.party (name, kind, company_id) values ('Hist Staff', 'person', 1), ('Hist HR', 'person', 1);
insert into core.app_user (login, party_id, kind, company_id) select lower(replace(name, ' ', '.')), id, 'internal', 1 from core.party where name like 'Hist %';
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login in ('hist.staff', 'hist.hr') and r.code = 'employee') or (u.login = 'hist.hr' and r.code = 'hr_officer');
select core.api_key_create((select id from core.app_user where login = 'hist.staff'), 'history') as k_staff,
       core.api_key_create((select id from core.app_user where login = 'hist.hr'), 'history') as k_hr \gset

-- a colleague whose title and hourly cost change in one update, and another who leaves the company
insert into hr.employee (name, company_id, hourly_cost, job_title) values ('Hist Colleague', 1, 50, 'Analyst') returning id as e \gset
update hr.employee set job_title = 'Senior analyst', hourly_cost = 87.5 where id = :e;
insert into hr.employee (name, company_id, hourly_cost) values ('Hist Leaver', 1, 40) returning id as gone \gset
delete from hr.employee where id = :gone;
select pg_temp.eq((select count(*) from core.audit_log where entity = 'hr.employee' and entity_id = :e and operation = 'update'), 2::bigint,
                  'one update is written as two entries: the restricted field apart');
select pg_temp.eq((select changes -> 'hourly_cost' from core.audit_log where entity = 'hr.employee' and entity_id = :e and operation = 'update' and changes ? 'hourly_cost'),
                  '[50, 87.5]'::jsonb, 'the restricted entry holds the hourly cost alone, in full');
select pg_temp.eq((select string_agg(case when changes ? 'hourly_cost' then 'cost' else 'rest' end || ':' || (changes ? 'name')::text, ',' order by id)
                     from core.audit_log where entity = 'hr.employee' and entity_id = :gone and operation = 'delete'), 'cost:false,rest:true',
                  'a deleted row is recorded the same way: its hourly cost apart from its other fields');

begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from hr.employee where id = :e), 1::bigint, 'the member of staff sees their colleague');
select pg_temp.eq((select changes -> 'job_title' from core.audit_log where entity = 'hr.employee' and entity_id = :e and operation = 'update'),
                  '["Analyst", "Senior analyst"]'::jsonb, 'and the change of title in its history');
select pg_temp.eq((select count(*) from core.audit_log where changes ? 'hourly_cost'), 0::bigint, 'but no hourly cost anywhere in the history');
commit;

begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_hr', null) x \gset
set local role :"dbr";
select pg_temp.eq((select changes -> 'hourly_cost' from core.audit_log where entity = 'hr.employee' and entity_id = :e and changes ? 'hourly_cost'),
                  '[50, 87.5]'::jsonb, 'the HR officer reads the change of hourly cost');
commit;

-- a field restricted later hides what the history already recorded of it
insert into core.field_permission (role_id, entity, field, can_read, can_update) select id, 'hr.employee', 'job_title', false, false from core.role where code = 'employee';
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_staff', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from core.audit_log where changes ? 'job_title'), 0::bigint, 'once the title is restricted, its past changes leave the staff''s view');
commit;
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k_hr', null) x \gset
set local role :"dbr";
select pg_temp.eq((select count(*) from core.audit_log where entity = 'hr.employee' and entity_id = :e and changes ? 'job_title'), 1::bigint, 'not the HR officer''s');
commit;
delete from core.field_permission where entity = 'hr.employee' and field = 'job_title';
