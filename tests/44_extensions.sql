\set ON_ERROR_STOP 1
-- Extensions (sql/36_extensions.sql): core.apply_extension_conventions on an add-on's own schema, then its tables as
-- the gateway reaches them (the user's database role, their identity, their companies): another company, a user without a grant
-- on the extension's domain, a role granted read then write, the flags, the guards, and the refusals.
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
create or replace function pg_temp.raises(p_sql text, p_like text, msg text) returns void language plpgsql as $$
declare v_msg text := 'success';
begin
  begin execute p_sql; exception when others then v_msg := sqlerrm; end;
  if v_msg not like p_like then raise exception 'ASSERT % : %, expected like %', msg, v_msg, p_like; end if;
  raise notice 'ok  %', msg;
end $$;
create or replace function pg_temp.n(p_sql text) returns bigint language plpgsql as $$
declare v bigint; begin execute format('with x as (%s) select count(*) from x', p_sql) into v; return v; end $$;

begin;
-- an administrator, a member of staff, an inspector (a role of the installation's own, without a grant yet), an agent that
-- reads everything, and the administrator of a second company
insert into core.party (name, kind, company_id) values ('Elsewhere Ext', 'company', 1) returning id as other_party \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Elsewhere Ext', :other_party, 1, 1) returning id as other_co \gset
insert into core.party (name, kind, company_id) values ('Ext Admin', 'person', 1), ('Ext Staff', 'person', 1), ('Ext Inspector', 'person', 1),
  ('Ext Reader', 'person', 1), ('Ext Far', 'person', :other_co);
insert into core.app_user (login, party_id, kind, company_id)
select lower(replace(name, ' ', '.')), id, case when name = 'Ext Reader' then 'agent' else 'internal' end, company_id from core.party where name like 'Ext %';
insert into core.role (code, name) values ('inspector', 'Inspector');
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login in ('ext.admin', 'ext.far') and r.code = 'admin') or (u.login in ('ext.staff', 'ext.inspector') and r.code = 'employee')
  or (u.login = 'ext.inspector' and r.code = 'inspector') or (u.login = 'ext.reader' and r.code = 'agent_readonly');
select (select id from core.app_user where login = 'ext.admin') as u_admin, (select id from core.app_user where login = 'ext.staff') as u_staff,
       (select id from core.app_user where login = 'ext.inspector') as u_insp, (select id from core.app_user where login = 'ext.reader') as u_reader,
       (select id from core.app_user where login = 'ext.far') as u_far, (select id from core.party where name = 'Ext Staff') as p_staff,
       (select id from core.party where name = 'Ext Far') as p_far \gset

-- the add-on's schema, written like SORlean's own tables
create schema fieldops;
create table fieldops.inspection (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  owner_id    bigint default core.uid() references core.app_user,
  site        text not null,
  state       text not null default 'draft' check (state in ('draft', 'done')),
  access_code text,
  deleted_at  timestamptz
);
comment on table fieldops.inspection is 'A site inspection. | flags: audited';
comment on column fieldops.inspection.state is 'draft, then done. [action-only]';
comment on column fieldops.inspection.access_code is 'Door code of the site, never returned by the API.';
create table fieldops.finding (
  like core._base including all,
  inspection_id bigint not null references fieldops.inspection on delete cascade,
  note          text not null
);
comment on table fieldops.finding is 'Something an inspection found.';
create table fieldops.party_rating (
  like core._base including all,
  party_id bigint not null references core.party on delete cascade,
  stars    int not null check (stars between 1 and 5)
);
comment on table fieldops.party_rating is 'How a contact was rated after a visit.';
create table fieldops.reading (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  value      numeric not null
);
comment on table fieldops.reading is 'A meter reading, written by the database alone. | flags: append-only';
create table fieldops.cost_note (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  body       text not null
);
comment on table fieldops.cost_note is 'What an inspection cost, for those who write here. | flags: private';
create table fieldops.checklist (like core._base including all, name text not null);
comment on table fieldops.checklist is 'A checklist every company uses. | flags: shared';
create table fieldops.counter (like core._base including all, n int not null default 0);
comment on table fieldops.counter is 'Bookkeeping of the add-on''s own functions. | flags: internal';

create function fieldops.inspection_complete(p_id bigint) returns text language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('fieldops.inspection', p_id, 'write');
  update fieldops.inspection set state = 'done' where id = p_id;
  insert into fieldops.reading (value) values (p_id);
  return 'done';
end $$;
comment on function fieldops.inspection_complete(bigint) is '@action Marks an inspection as done. [when state in (draft)]';
create view fieldops.open_inspection as select id, site, company_id from fieldops.inspection where state = 'draft' and deleted_at is null;
comment on view fieldops.open_inspection is 'Inspections still to do.';
create function fieldops.reading_wipe() returns void language sql as $$ delete from fieldops.reading $$;
comment on function fieldops.reading_wipe() is 'Clears the readings: the add-on''s own maintenance.';

set local client_min_messages = warning;   -- the conventions drop and recreate what they generate
select core.apply_extension_conventions('fieldops') as first_run \gset
select core.apply_extension_conventions('fieldops') \g /dev/null
set local client_min_messages = notice;
select pg_temp.eq(:'first_run' like 'fieldops: 6 tables secured, % foreign-key indexes created', true,
                  'the conventions secure every table of the schema but the internal one');
select pg_temp.eq((select count(*) from pg_policies where schemaname = 'fieldops'), 24::bigint, 'four policies a table');
select pg_temp.eq((select string_agg(entity || ' ' || read_level || '/' || write_level, ', ' order by entity) from core.rls_rule where domain = 'fieldops'),
                  'fieldops.checklist read/write, fieldops.cost_note write/write, fieldops.finding read/write, fieldops.inspection read/write, fieldops.party_rating read/write, fieldops.reading read/write',
                  'one rule a table on the domain named after the schema: private tables read at write level, internal ones have none');
select pg_temp.eq((select count(*) from pg_policies where schemaname = 'fieldops'), 24::bigint, 'running them again changes nothing');

-- 1. the administrator: reads and writes, in their company
select set_config('app.user_id', :'u_admin', false), set_config('app.company_ids', '1', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
insert into fieldops.inspection (site) values ('North depot') returning id as insp \gset
select pg_temp.eq((select company_id from fieldops.inspection where id = :insp), 1::bigint, 'a row belongs to the company of the request');
select pg_temp.eq((select owner_id from fieldops.inspection where id = :insp), :u_admin::bigint, 'and to who created it');
select pg_temp.denied('select access_code from fieldops.inspection', '42501', 'a column "never returned by the API" is not readable');
insert into fieldops.finding (inspection_id, note) values (:insp, 'Loose railing');
insert into fieldops.party_rating (party_id, stars) values (:p_staff, 4);
insert into fieldops.cost_note (body) values ('Two hours');
insert into fieldops.checklist (name) values ('Fire safety');
select pg_temp.denied($$insert into fieldops.reading (value) values (1)$$, '42501', 'an append-only table is written by the database alone');
select pg_temp.denied('select * from fieldops.counter', '42501', 'an internal table is out of reach of the API role');
select pg_temp.denied($$insert into fieldops.inspection (site, state) values ('X', 'done')$$, 'action_only', 'an [action-only] column starts at its default');
select pg_temp.denied(format($$update fieldops.inspection set state = 'done' where id = %s$$, :insp), 'action_only', 'and moves through an action only');
select pg_temp.denied(format($$insert into fieldops.inspection (site, company_id) values ('X', %s)$$, :other_co), '42501', 'nobody writes into a company they are not in');
select pg_temp.denied('select fieldops.reading_wipe()', '42501', 'a function that is not an action is not callable');
select pg_temp.denied($$select core.apply_extension_conventions('fieldops')$$, '42501', 'nor are the conventions themselves');

select pg_temp.eq((select count(*) from fieldops.open_inspection), 1::bigint, 'a view reads as its caller');
select pg_temp.eq(core.extension_schemas(), '{fieldops}'::text[], 'the schema is listed as an extension the gateway serves');
-- 2. a member of staff without a grant on the domain: nothing
reset role;
select set_config('app.user_id', :'u_staff', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from fieldops.inspection) + (select count(*) from fieldops.finding) + (select count(*) from fieldops.party_rating)
                  + (select count(*) from fieldops.checklist) + (select count(*) from fieldops.cost_note), 0::bigint, 'without a grant on the domain, no row is visible');
select pg_temp.eq((select count(*) from fieldops.open_inspection), 0::bigint, 'nor through a view');
select pg_temp.denied($$insert into fieldops.inspection (site) values ('Mine')$$, '42501', 'and none can be written');
select pg_temp.denied(format('select fieldops.inspection_complete(%s)', :insp), 'not_found', 'an action answers not_found for a row its caller cannot see');

-- 3. a role granted read on the domain, then write on its own rows
reset role;
insert into core.role_grant (role_id, domain, level, scope) select id, 'fieldops', 'read', 'all' from core.role where code = 'inspector';
select set_config('app.user_id', :'u_insp', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from fieldops.inspection), 1::bigint, 'read on the domain shows the rows');
select pg_temp.eq((select count(*) from fieldops.finding) + (select count(*) from fieldops.party_rating), 2::bigint, 'and the rows attached to what the reader sees');
select pg_temp.eq((select count(*) from fieldops.cost_note), 0::bigint, 'a private table needs write');
select pg_temp.denied($$insert into fieldops.inspection (site) values ('Mine')$$, '42501', 'read does not write');
select pg_temp.denied(format('select fieldops.inspection_complete(%s)', :insp), '42501', 'nor run an action that writes');
reset role;
insert into core.role_grant (role_id, domain, level, scope) select id, 'fieldops', 'write', 'own' from core.role where code = 'inspector';
select core.request_role() as dbr \gset
set role :"dbr";
insert into fieldops.inspection (site) values ('South yard') returning id as mine \gset
select pg_temp.eq(pg_temp.n(format($$update fieldops.inspection set site = 'Changed' where id in (%s, %s) returning 1$$, :insp, :mine)), 1::bigint,
                  'write on own rows changes the writer''s rows, not a colleague''s');
insert into fieldops.finding (inspection_id, note) values (:mine, 'Blocked exit');
select pg_temp.denied(format($$insert into fieldops.finding (inspection_id, note) values (%s, 'Not mine')$$, :insp), '42501',
                      'a child row is written by whoever may change its parent');
select pg_temp.eq(fieldops.inspection_complete(:mine), 'done', 'the action runs for a row its caller may write');
select pg_temp.eq((select state from fieldops.inspection where id = :mine), 'done', 'and moves the state');
select pg_temp.eq((select count(*) from fieldops.reading), 1::bigint, 'the database writes the append-only table, and readers read it');
delete from fieldops.inspection where id = :mine;
reset role;
select pg_temp.eq((select deleted_at is not null from fieldops.inspection where id = :mine), true, 'a table with deleted_at has a trash');
select pg_temp.eq((select count(*) from core.audit_log where entity = 'fieldops.inspection' and entity_id = :mine), 4::bigint,
                  'an audited table keeps its history: created, changed, completed, trashed');

-- 4. an agent that reads everything (a grant on *) reads the extension too
reset role;
select set_config('app.user_id', :'u_reader', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from fieldops.inspection where deleted_at is null), 1::bigint, 'a grant on every domain covers the extension');
select pg_temp.denied($$insert into fieldops.checklist (name) values ('X')$$, '42501', 'at its own level');

-- 5. another company: its own rows only
reset role;
select set_config('app.user_id', :'u_far', false), set_config('app.company_ids', :'other_co', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from fieldops.inspection) + (select count(*) from fieldops.finding) + (select count(*) from fieldops.party_rating)
                  + (select count(*) from fieldops.cost_note) + (select count(*) from fieldops.reading), 0::bigint, 'another company sees none of these rows');
select pg_temp.eq((select count(*) from fieldops.checklist), 1::bigint, 'a shared table is every company''s');
select pg_temp.denied(format($$insert into fieldops.finding (inspection_id, note) values (%s, 'From afar')$$, :insp), '42501', 'nor attaches a row to a parent it cannot see');
select pg_temp.denied(format('select fieldops.inspection_complete(%s)', :insp), 'not_found', 'nor runs an action on one');
insert into fieldops.inspection (site) values ('Far site') returning id as far_insp \gset
insert into fieldops.party_rating (party_id, stars) values (:p_far, 5);
select pg_temp.eq((select company_id from fieldops.inspection where id = :far_insp), :other_co::bigint, 'its rows are its own');
reset role;
select set_config('app.user_id', :'u_admin', false), set_config('app.company_ids', '1', false) \g /dev/null
select core.request_role() as dbr \gset
set role :"dbr";
select pg_temp.eq((select count(*) from fieldops.inspection where id = :far_insp) + (select count(*) from fieldops.party_rating where party_id = :p_far), 0::bigint,
                  'and stay out of the first company''s sight');
reset role;
select set_config('app.user_id', '1', false), set_config('app.company_ids', '1', false) \g /dev/null

-- 6. what the conventions refuse
select pg_temp.raises($$select core.apply_extension_conventions('sales')$$, '%is not an extension schema%', 'SORlean''s own schemas are not extensions');
select pg_temp.raises($$select core.apply_extension_conventions('Field Ops')$$, '%is not an extension schema%', 'nor is a name that is not a plain identifier');
select pg_temp.raises($$select core.apply_extension_conventions('docs')$$, '%is a path the gateway serves%', 'nor one named like a path the gateway serves');
select pg_temp.raises($$select core.apply_extension_conventions('nowhere')$$, '%does not exist%', 'nor a schema that does not exist');
create table fieldops.loose (like core._base including all, company_id bigint not null default core.company_id() references core.company);
select pg_temp.raises($$select core.apply_extension_conventions('fieldops')$$, 'tables without a comment: fieldops.loose', 'a table without a comment is refused');
drop table fieldops.loose;
create table fieldops.loose (like core._base including all, name text);
comment on table fieldops.loose is 'Rows of no company in particular.';
select pg_temp.raises($$select core.apply_extension_conventions('fieldops')$$, '%has no company_id%', 'a table whose rows have no company is refused until it is flagged shared');
drop table fieldops.loose;
create table fieldops.loose (like core._base including all, company_id bigint not null default core.company_id() references core.company, code text unique, deleted_at timestamptz);
comment on table fieldops.loose is 'A trash and a UNIQUE constraint.';
select pg_temp.raises($$select core.apply_extension_conventions('fieldops')$$, '%UNIQUE constraint%', 'a trash with a UNIQUE constraint is refused');
drop table fieldops.loose;
create table fieldops.loose (code text primary key);
comment on table fieldops.loose is 'A table its add-on secures itself. | flags: manual';
select pg_temp.eq(core.apply_extension_conventions('fieldops') like 'fieldops: 6 tables secured%', true, 'a table flagged manual is left to its add-on');
select pg_temp.eq((select relrowsecurity from pg_class where oid = 'fieldops.loose'::regclass), false, 'as it was');
drop table fieldops.loose;

-- 7. a table that left, then the schema
select pg_temp.eq((select count(*) from core.rls_rule where domain = 'fieldops'), 6::bigint, 'six rules before');
set local client_min_messages = warning;
drop table fieldops.cost_note;
select core.apply_extension_conventions('fieldops') \g /dev/null
drop schema fieldops cascade;
set local client_min_messages = notice;
select pg_temp.eq(core.apply_extension_conventions('fieldops'), 'fieldops: schema dropped, its rules removed', 'a dropped schema hands its rules back');
select pg_temp.eq((select count(*) from core.rls_rule where domain = 'fieldops'), 0::bigint, 'none is left');
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
