-- An extension, as an installation's add-on adds one: a schema beside SORlean's own, with a table and actions of its
-- own. Loaded by the suites that check GET /extensions and the routes below it (tests/e2e_api.py, tests/browser.py).
create schema custom;
comment on schema custom is 'Add-on custom: a company''s own tables, rules and actions.';
grant usage on schema custom to erp_api;

create table custom.note (
  id         bigint generated always as identity primary key,
  company_id bigint not null default core.company_id() references core.company,
  body       text not null,
  created_by bigint default core.uid() references core.app_user,
  created_at timestamptz not null default now()
);
comment on table custom.note is 'A note the company keeps.';
comment on column custom.note.body is 'The text of the note.';
alter table custom.note enable row level security;
create policy p_select on custom.note for select to erp_api using (company_id = any (core.company_ids()));
grant select on custom.note to erp_api;

-- readable by the API role, without row-level security: the gateway leaves it out
create table custom.draft (id int primary key, body text);
grant select on custom.draft to erp_api;

create function custom.note_add(p_body text, p_pinned boolean default false) returns bigint language plpgsql security definer
set search_path = pg_catalog, public set app.action = 'on' as $$
declare v_id bigint;
begin
  perform core.require('sales', 'write');
  if coalesce(trim(p_body), '') = '' then
    perform core.fail('note_empty', 'a note needs a text', 'Send the text in body.', 'body');
  end if;
  insert into custom.note (body) values (p_body) returning id into v_id;
  return v_id;
end $$;
comment on function custom.note_add(text, boolean) is '@action Add a note to the active company. For people who may write sales.';

create function custom.note_count() returns bigint language sql stable as $$ select count(*) from custom.note $$;
comment on function custom.note_count() is '@action How many notes the caller can see.';

create function custom.note_purge() returns void language sql security definer set search_path = pg_catalog, public as $$ delete from custom.note $$;

revoke execute on all functions in schema custom from public;
grant execute on function custom.note_add(text, boolean), custom.note_count() to erp_api;
