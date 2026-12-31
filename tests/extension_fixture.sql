-- Two extensions, as an installation's add-ons add them: schemas beside SORlean's own, with tables and actions of
-- their own. custom secures its table itself and is served under /extensions; workshop is written like SORlean's own
-- tables and secured by core.apply_extension_conventions, so it is a domain like any other (/workshop/jobs).
-- Loaded by the suites that check them (tests/e2e_api.py, tests/browser.py).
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

create schema workshop;
comment on schema workshop is 'Add-on workshop: jobs on customers'' machines.';
create table workshop.job (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  owner_id    bigint default core.uid() references core.app_user,
  customer_id bigint references core.party,
  title       text not null,
  state       text not null default 'open' check (state in ('open', 'done')),
  hours       numeric(8,2) not null default 0 check (hours >= 0),
  due_on      date,
  deleted_at  timestamptz
);
comment on table workshop.job is 'A job on a customer''s machine. | flags: audited';
comment on column workshop.job.company_id is 'Company the job belongs to.';
comment on column workshop.job.owner_id is 'Who is responsible for the job.';
comment on column workshop.job.customer_id is 'The customer whose machine it is.';
comment on column workshop.job.title is 'What is to be done.';
comment on column workshop.job.state is 'open, then done (workshop.job_close). [action-only]';
comment on column workshop.job.hours is 'Hours spent so far.';
comment on column workshop.job.due_on is 'Day the customer expects the machine back.';
comment on column workshop.job.deleted_at is 'When the job was moved to the trash.';
create table workshop.job_part (
  like core._base including all,
  job_id   bigint not null references workshop.job on delete cascade,
  name     text not null,
  part_qty numeric not null default 1 check (part_qty > 0)
);
comment on table workshop.job_part is 'A part used on a job.';
comment on column workshop.job_part.job_id is 'The job the part went into.';
comment on column workshop.job_part.name is 'What the part is.';
comment on column workshop.job_part.part_qty is 'How many were used.';

create function workshop.job_close(p_job_id bigint) returns text language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('workshop.job', p_job_id, 'write');
  if (select state from workshop.job where id = p_job_id) = 'done' then
    perform core.fail('job_already_done', 'this job is already done', 'Nothing to do: read it to see its hours.');
  end if;
  update workshop.job set state = 'done' where id = p_job_id;
  return 'done';
end $$;
comment on function workshop.job_close(bigint) is '@action Marks a job as done. [when state in (open)]';

select core.apply_extension_conventions('workshop');
