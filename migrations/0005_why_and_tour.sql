-- Why things happened, and a first-time visitor's tour:
--   * core.event and core.audit_log record the transaction they were written in (txid) and the request's cause (the API
--     action, the direct write, the job or the living company's step), so the Activity stream can answer "why did this
--     happen, and what else happened with it". Existing rows have neither.
--   * Contacts created by lead conversion before 0004 belonged to no company, so every company could see them. Those
--     used by exactly one company's leads are given that company, their contact persons follow.
--   * demo.alive_guest, demo.webhook_inspector, demo.webhook_catch: visitors lending a hand in the living company, and
--     the webhook inspector (server/alive.py).

alter table core.audit_log add column if not exists txid bigint default txid_current(),
                           add column if not exists cause text default nullif(current_setting('app.cause', true), '');
alter table core.event add column if not exists txid bigint default txid_current(),
                       add column if not exists cause text default nullif(current_setting('app.cause', true), '');
create index if not exists audit_log_txid_idx on core.audit_log (txid);
create index if not exists event_txid_idx on core.event (txid);
comment on column core.audit_log.txid is 'The database transaction the change was made in: every event and audit entry of one action shares it (what happened together).';
comment on column core.audit_log.cause is 'Why it happened: the API action (sales.order_confirm), the direct write (POST /sales/sales_orders), the job (job:core.purge_trash) or the virtual team step (team:confirm) of the request; empty for the database''s own maintenance.';
comment on column core.event.txid is 'The database transaction it was emitted in, shared with the audit entries and other events of the same action.';
comment on column core.event.cause is 'Why it happened: the API action, direct write, job or virtual team step of the request (see core.audit_log.cause).';

create or replace function core.run_due_jobs() returns int language plpgsql as $$
declare j core.job; n int := 0;
begin
  perform core.require('core', 'admin');
  for j in select * from core.job where active and next_run_at <= now() order by next_run_at for update skip locked loop
    begin
      perform set_config('app.cause', 'job:' || j.name, true);   -- what the job changes says it was this job
      execute j.command;
      update core.job set last_run_at = now(), last_status = 'ok', last_error = null,
             next_run_at = case when schedule is null then 'infinity' else now() + schedule end where id = j.id;
    exception when others then
      update core.job set last_run_at = now(), last_status = 'failed', last_error = sqlerrm,
             next_run_at = now() + coalesce(schedule, interval '1 hour') where id = j.id;
    end;
    n := n + 1;
  end loop;
  return n;
end $$;

-- contacts a lead conversion created for one company, before they were given one
do $$
begin
  update core.party p set company_id = u.company_id
    from (select l.party_id, min(l.company_id) as company_id from crm.lead l where l.party_id is not null and l.company_id is not null
           group by l.party_id having count(distinct l.company_id) = 1) u
   where p.id = u.party_id and p.company_id is null and p.id not in (select party_id from core.company);
  update core.party c set company_id = p.company_id
    from core.party p
   where c.parent_id = p.id and c.company_id is null and p.company_id is not null and c.id not in (select party_id from core.company)
     and exists (select 1 from crm.lead l where l.party_id in (c.id, p.id));
end $$;

create table if not exists demo.alive_guest (
  user_id    bigint primary key,
  company_id bigint not null,
  login      text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
comment on table demo.alive_guest is 'Visitors lending a hand in the living company: a temporary user with a writable seat (the team keeps working around them). Deleted with the company.';

create table if not exists demo.webhook_inspector (
  token      text primary key,
  company_id bigint not null,
  webhook_id bigint,
  topic_pattern text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
comment on table demo.webhook_inspector is 'Webhooks a visitor registered on the living company to watch deliveries arrive (GET /demo/hooks/<token>); they expire after half an hour.';

create table if not exists demo.webhook_catch (
  id          bigint generated always as identity primary key,
  token       text not null,
  received_at timestamptz not null default now(),
  headers     jsonb not null,
  body        text not null
);
comment on table demo.webhook_catch is 'Deliveries received by the webhook inspector (POST /demo/hooks/<token>), shown to the visitor who registered it; purged with the inspector.';
create index if not exists webhook_catch_token_id_idx on demo.webhook_catch (token, id);
