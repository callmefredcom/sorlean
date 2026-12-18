-- Dependable integrations:
--   * API key scopes are enforced: core.perm_scope (so every policy and action check) stays within the key's scope,
--     core.authenticate reports the narrowed permissions, a scoped key only creates keys within its scope.
--   * Webhooks belong to a company and get its events only; their secret is write-only. Every event is queued for each
--     matching webhook in the transaction that emits it (core.webhook_delivery), with retries, history and replay.
--   * E-mail deliveries pass through state sending, so an interrupted send is visible as an unknown outcome.
--   * core.ops_status: queues, failures, and whether retrying is safe.
-- Existing webhooks get no company: they keep receiving every company's events, as before.
-- E-mails queued before this release were never sent (there was no worker). Rather than send them now, possibly weeks
-- late, they are marked failed with the reason below: core.ops_status lists them, and an operator re-queues the ones
-- still worth sending with comms.delivery_retry.

create or replace function core.scope_allows(p_scope text, p_domain text, p_level text) returns boolean language sql immutable parallel safe as $$
  select p_scope is null or exists (
    select 1 from regexp_split_to_table(btrim(p_scope), '[\s,]+') t
     where split_part(t, ':', 1) in (p_domain, '*')
       and array_position(array['read','write','admin'], split_part(t, ':', 2)) >= array_position(array['read','write','admin'], p_level))
$$;
comment on function core.scope_allows(text, text, text) is 'True when an API key scope ("sales:write inventory:read", "*:read"; NULL = no restriction) allows the level in the domain. write implies read, admin implies both.';

create or replace function core.perm_scope(p_domain text, p_level text) returns text
language plpgsql stable security definer set search_path = core, pg_temp as $$
begin
  -- a scoped API key narrows its user's roles, whatever they are (set by core.begin_request for the transaction)
  if not core.scope_allows(nullif(current_setting('app.key_scope', true), ''), p_domain, p_level) then return null; end if;
  if (select kind from core.app_user where id = core.uid()) = 'system' then return 'all'; end if;
  return (select g.scope
            from core.user_role ur
            join core.role_grant g using (role_id)
           where ur.user_id = core.uid()
             and g.domain in (p_domain, '*')
             and array_position(array['read','write','admin'], g.level)
                 >= array_position(array['read','write','admin'], p_level)
           order by array_position(array['all','own','party'], g.scope)
           limit 1);
end $$;
comment on function core.perm_scope(text, text) is 'Widest row scope (all > own > party) the current user has in a domain at the given level, within the scope of the API key in use; NULL = no access.';

comment on column core.credential.scope is 'Optional restriction of an API key to listed domains and levels, e.g. "sales:write inventory:read" (write implies read; * means every domain). The key can then do at most that, and never more than its user''s roles. NULL: the user''s roles.';
create or replace function core.api_key_create(p_user_id bigint default core.uid(), p_name text default 'API key', p_expires_at timestamptz default null, p_scope text default null)
returns text language plpgsql set app.action = 'on' as $$
declare v_key text := 'sor_' || encode(gen_random_bytes(24), 'hex'); v_mine text := nullif(current_setting('app.key_scope', true), ''); t text;
begin
  if p_user_id is distinct from core.uid() then perform core.require('core', 'admin'); end if;
  if not exists (select 1 from core.app_user where id = p_user_id and active) then perform core.fail('not_found', 'user not found'); end if;
  p_scope := nullif(btrim(p_scope), '');
  for t in select x from regexp_split_to_table(coalesce(p_scope, ''), '[\s,]+') x where x <> '' loop
    if t !~ '^([a-z_]+|\*):(read|write|admin)$' or (split_part(t, ':', 1) <> '*' and to_regnamespace(split_part(t, ':', 1)) is null) then
      perform core.fail('invalid_scope', format('"%s" is not a scope', t), 'Write domain:level pairs separated by spaces, e.g. "sales:write inventory:read"; the levels are read, write and admin, * stands for every domain.', 'p_scope');
    end if;
    -- a scoped key cannot mint a key that may do more than itself
    if not core.scope_allows(v_mine, split_part(t, ':', 1), split_part(t, ':', 2)) then
      perform core.fail('scope_too_wide', format('the key in use may not grant %s', t), 'Ask for a key with a wider scope, or narrow this one.', 'p_scope');
    end if;
  end loop;
  if v_mine is not null and p_scope is null then
    perform core.fail('scope_too_wide', 'a scoped key can only create scoped keys', format('Pass p_scope, within "%s".', v_mine), 'p_scope');
  end if;
  insert into core.credential (user_id, kind, name, secret_hash, scope, expires_at)
  values (p_user_id, 'api_key', p_name, encode(digest(v_key, 'sha256'), 'hex'), p_scope, p_expires_at);
  return v_key;
end $$;
comment on function core.api_key_create(bigint, text, timestamptz, text) is '@action Create an API key for a user (yourself, or anyone if you are an administrator). The key is returned once and only its hash is stored — keep it safe. Use a dedicated user of kind agent with narrow roles for each AI agent. p_scope narrows the key below its user''s roles: "domain:level" pairs such as "sales:write inventory:read" (write implies read, * means every domain); a key with a scope can only create keys within it.';

create or replace function core.authenticate(p_key text) returns jsonb language plpgsql as $$
declare c core.credential; u core.app_user;
begin
  select * into c from core.credential
   where kind = 'api_key' and secret_hash = encode(digest(p_key, 'sha256'), 'hex') and (expires_at is null or expires_at > now());
  if not found then return null; end if;
  select * into u from core.app_user where id = c.user_id and active;
  if not found then return null; end if;
  update core.credential set last_used_at = now() where id = c.id and (last_used_at is null or last_used_at < now() - interval '1 minute');
  return jsonb_build_object('user_id', u.id, 'login', u.login, 'kind', u.kind, 'company_id', u.company_id, 'lang', u.lang, 'scope', c.scope,
           'company_ids', (select coalesce(jsonb_agg(distinct x), '[]') from (select u.company_id as x union select company_id from core.user_company where user_id = u.id) s),
           'roles', (select coalesce(jsonb_agg(r.code order by r.code), '[]') from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id),
           'permissions', (select coalesce(jsonb_agg(jsonb_build_object('domain', p.domain, 'level', p.level, 'scope', g.scope) order by p.domain, p.level), '[]')
                             from core.user_role ur join core.role_grant g on g.role_id = ur.role_id
                             -- within the key's scope: a grant on * under the key "sales:write" is sales at write
                             cross join lateral (select d.domain, (select l from unnest(array['admin','write','read']) l
                                                                    where array_position(array['read','write','admin'], l) <= array_position(array['read','write','admin'], g.level)
                                                                      and core.scope_allows(c.scope, d.domain, l) limit 1) as level
                                                   from (select g.domain where c.scope is null or core.scope_allows(c.scope, g.domain, 'read')
                                                         union select distinct split_part(t, ':', 1) from regexp_split_to_table(btrim(coalesce(c.scope, '')), '[\s,]+') t
                                                          where g.domain = '*' and t like '%:%' and split_part(t, ':', 1) <> '*') d) p
                            where ur.user_id = u.id and p.level is not null));
end $$;
comment on function core.authenticate(text) is 'Gateway use: resolves an API key to its user, companies, roles and permissions (narrowed to the key''s scope); null when the key is unknown, expired or its user inactive.';

create or replace function core.begin_request(p_key text, p_company_ids bigint[] default null) returns jsonb language plpgsql as $$
declare v jsonb; v_mine bigint[]; v_companies bigint[];
begin
  v := core.authenticate(p_key);
  if v is null then return null; end if;
  select array_agg(x::bigint) into v_mine from jsonb_array_elements_text(v -> 'company_ids') x;
  if p_company_ids is not null and cardinality(p_company_ids) > 0 then
    if not p_company_ids <@ v_mine then
      raise exception using errcode = '42501', message = format('permission denied: you are not a member of company %s',
            (select array_agg(c) from unnest(p_company_ids) c where c <> all (v_mine))), hint = format('Your companies: %s.', v_mine);
    end if;
    v_companies := p_company_ids;
  else
    v_companies := array[(v ->> 'company_id')::bigint] || array(select c from unnest(v_mine) c where c <> (v ->> 'company_id')::bigint);
  end if;
  perform set_config('app.user_id', v ->> 'user_id', true), set_config('app.company_ids', array_to_string(v_companies, ','), true),
          set_config('app.lang', coalesce(v ->> 'lang', ''), true), set_config('app.key_scope', coalesce(v ->> 'scope', ''), true);
  return v || core.user_access() || jsonb_build_object('company_ids', to_jsonb(v_companies), 'schema_version', core.schema_version());
end $$;
comment on function core.begin_request(text, bigint[]) is 'Gateway use, once per request: authenticates the API key, checks the requested companies, sets the transaction''s user context and key scope, and returns the identity with its field restrictions. Null when the key is invalid.';

alter table core.webhook add column company_id bigint references core.company default core.company_id();
comment on table core.webhook is 'Subscription delivering core.event rows whose topic matches topic_pattern (SQL LIKE) to an HTTP endpoint, signed with secret. Each event is queued for each matching webhook in the transaction that emits it (core.webhook_delivery) and sent by the worker (server/worker.py), retried with backoff until it succeeds or is dead.';
comment on column core.webhook.secret is 'Key of the HMAC-SHA256 signature sent with every delivery (header X-Sorlean-Signature); write-only, never returned by the API.';
comment on column core.webhook.last_event_id is 'Highest event id delivered so far; deliveries move it forward.';
comment on column core.webhook.failure_count is 'Failed delivery attempts since the last success; a success sets it back to 0.';
comment on column core.webhook.company_id is 'The company whose events it receives. Set to the request''s company when left empty: only the schema owner registers a webhook for every company.';

create function core.webhook_company() returns trigger language plpgsql as $$
begin
  if new.company_id is null and not core.is_maintenance() then new.company_id := core.company_id(); end if;
  return new;
end $$;
create trigger webhook_company before insert or update of company_id on core.webhook for each row execute function core.webhook_company();

create or replace function core.emit(p_topic text, p_entity text, p_entity_id bigint, p_payload jsonb default '{}', p_company_id bigint default null)
returns void language plpgsql security definer set search_path = core, pg_temp as $$
declare v_id bigint; h record;
begin
  insert into core.event (topic, entity, entity_id, payload, company_id)
  values (p_topic, p_entity, p_entity_id, p_payload, coalesce(p_company_id, core.company_id())) returning id into v_id;
  -- hooks act on behalf of the action that emitted the event, which has checked its caller
  for h in select handler from core.hook where topic = p_topic order by sequence, handler loop
    perform core.trust_begin();
    execute format('select %s($1, $2)', h.handler::regproc) using p_entity_id, p_payload;
    perform core.trust_end();
  end loop;
  -- webhooks get the event in this same transaction (sql/33_operations.sql): delivered if and only if it commits
  if to_regproc('core.webhook_enqueue') is not null then
    perform core.webhook_enqueue(v_id, p_topic, coalesce(p_company_id, core.company_id()));
  end if;
  -- workflows start and advance on events (sql/19_workflow.sql); resolved at run time so this file loads on its own
  if to_regproc('core.workflow_on_event') is not null then
    perform core.trust_begin();
    execute 'select core.workflow_on_event($1, $2, $3, $4, $5)' using p_topic, p_entity, p_entity_id, p_payload, coalesce(p_company_id, core.company_id());
    perform core.trust_end();
  end if;
  perform pg_notify('erp_event', json_build_object('id', v_id, 'topic', p_topic, 'entity', p_entity, 'entity_id', p_entity_id)::text);
end $$;
comment on function core.emit(text, text, bigint, jsonb, bigint) is 'Record a business event in the outbox, queue it for matching webhooks, run in-database hooks and workflows, and NOTIFY listeners.';

update comms.delivery set state = 'failed', failure_reason = 'not sent: queued before this release sent e-mail (upgrade 0002); re-queue it with comms.delivery_retry if it is still wanted'
 where channel = 'email' and state = 'queued';
alter table comms.delivery drop constraint delivery_state_check,
  add constraint delivery_state_check check (state in ('queued','sending','sent','delivered','read','bounced','failed','cancelled'));
comment on column comms.delivery.state is 'queued -> sending (a worker has it) -> sent -> delivered -> read, or bounced / failed / cancelled. A delivery left in sending has an unknown outcome: the provider may have accepted it.';

-- =====================================================================
-- Webhook delivery: a queue filled in the transaction that emits the event (core.emit), emptied by the worker
-- (server/worker.py) on the owner connection. At least once: a receiver deduplicates by X-Sorlean-Event-Id.
-- =====================================================================
create table core.webhook_delivery (
  like core._base including all,
  webhook_id      bigint not null references core.webhook on delete cascade,
  event_id        bigint not null references core.event on delete cascade,
  company_id      bigint references core.company,
  status          text not null default 'pending' check (status in ('pending','delivering','delivered','dead')),
  attempts        int not null default 0,
  next_attempt_at timestamptz not null default now(),
  delivered_at    timestamptz,
  last_status_code int,
  last_error      text,
  history         jsonb not null default '[]',
  unique (webhook_id, event_id)
);
comment on table core.webhook_delivery is 'One event to send to one webhook, with its attempts. pending (waiting for its next attempt) -> delivering (a worker holds it until next_attempt_at) -> delivered, or dead after the last attempt. Replay with core.webhook_replay or core.webhook_delivery_retry.';
comment on column core.webhook_delivery.status is 'pending, delivering, delivered or dead (server set).';
comment on column core.webhook_delivery.attempts is 'Attempts made so far (server set); a delivery is dead after 10.';
comment on column core.webhook_delivery.next_attempt_at is 'When it is tried next; while delivering, when the worker''s hold on it lapses (server set).';
comment on column core.webhook_delivery.last_status_code is 'HTTP status of the last attempt; empty when the endpoint could not be reached (server set).';
comment on column core.webhook_delivery.history is 'The last 20 attempts: [{at, attempt, status_code, error, ms}] (server set).';
create index on core.webhook_delivery (next_attempt_at) where status in ('pending', 'delivering');
create index on core.webhook_delivery (webhook_id, status);

create function core.webhook_enqueue(p_event_id bigint, p_topic text, p_company_id bigint) returns void language sql as $$
  insert into core.webhook_delivery (webhook_id, event_id, company_id)
  select w.id, p_event_id, p_company_id from core.webhook w
   where w.active and p_topic like w.topic_pattern and (w.company_id is null or w.company_id = p_company_id)
$$;
comment on function core.webhook_enqueue(bigint, text, bigint) is 'core.emit: queue an event for every active webhook of its company whose pattern matches.';

create function core.webhook_claim(p_limit int default 20, p_hold interval default '2 minutes')
returns table (delivery_id bigint, url text, secret text, headers jsonb, attempt int, body jsonb) language plpgsql as $$
begin
  -- due deliveries, plus those a worker took and never reported on (its hold has lapsed); other workers skip the locked ones
  return query
  with due as (
    select d.id from core.webhook_delivery d join core.webhook w on w.id = d.webhook_id and w.active
     where d.status in ('pending', 'delivering') and d.next_attempt_at <= now()
     order by d.next_attempt_at, d.id limit p_limit for update of d skip locked),
  taken as (
    update core.webhook_delivery d set status = 'delivering', attempts = d.attempts + 1, next_attempt_at = now() + p_hold
      from due where d.id = due.id returning d.id, d.webhook_id, d.event_id, d.attempts)
  select t.id, w.url, w.secret, w.headers, t.attempts,
         jsonb_build_object('id', e.id, 'topic', e.topic, 'entity', e.entity, 'entity_id', e.entity_id, 'company_id', e.company_id,
                            'occurred_at', e.occurred_at, 'payload', e.payload)
    from taken t join core.webhook w on w.id = t.webhook_id join core.event e on e.id = t.event_id
   order by t.id;
end $$;
comment on function core.webhook_claim(integer, interval) is 'Worker use: take up to p_limit due deliveries for p_hold, with what to send. Safe with several workers.';

create function core.webhook_result(p_delivery_id bigint, p_status_code int, p_error text default null, p_ms int default null)
returns text language plpgsql as $$
declare d core.webhook_delivery; v_ok boolean := p_status_code between 200 and 299; v_status text;
begin
  select * into d from core.webhook_delivery where id = p_delivery_id for update;
  if not found or d.status <> 'delivering' then return null; end if;   -- its hold lapsed and another worker took it
  v_status := case when v_ok then 'delivered' when d.attempts >= 10 then 'dead' else 'pending' end;
  update core.webhook_delivery set status = v_status,
         delivered_at = case when v_ok then now() end,
         -- 1, 2, 4 ... minutes between attempts, at most 6 hours: ten attempts span about eight and a half hours
         next_attempt_at = case when v_status = 'pending' then now() + least(interval '1 minute' * power(2, d.attempts - 1), interval '6 hours') else now() end,
         last_status_code = p_status_code, last_error = left(p_error, 500),
         history = (jsonb_build_array(jsonb_build_object('at', now(), 'attempt', d.attempts, 'status_code', p_status_code, 'error', left(p_error, 200), 'ms', p_ms))
                    || d.history) - 20
   where id = d.id;
  update core.webhook set failure_count = case when v_ok then 0 else failure_count + 1 end,
         last_event_id = case when v_ok then greatest(last_event_id, d.event_id) else last_event_id end
   where id = d.webhook_id;
  return v_status;
end $$;
comment on function core.webhook_result(bigint, integer, text, integer) is 'Worker use: record an attempt. 2xx: delivered; otherwise pending again with exponential backoff, or dead after the tenth attempt. Returns the new status, or null when the worker no longer held the delivery.';

create function core.webhook_replay(p_webhook_id bigint, p_from_event_id bigint default null, p_to_event_id bigint default null)
returns int language plpgsql set app.action = 'on' as $$
declare w core.webhook; n int;
begin
  perform core.require_row('core.webhook', p_webhook_id, 'write');
  select * into w from core.webhook where id = p_webhook_id;
  if p_from_event_id is null and p_to_event_id is null then   -- what gave up: send it again
    update core.webhook_delivery set status = 'pending', attempts = 0, next_attempt_at = now() where webhook_id = w.id and status = 'dead';
  else   -- a range of events, delivered or not, or older than the webhook itself
    insert into core.webhook_delivery as d (webhook_id, event_id, company_id)
    select w.id, e.id, e.company_id from core.event e
     where e.id between coalesce(p_from_event_id, 0) and coalesce(p_to_event_id, 9223372036854775807)
       and e.topic like w.topic_pattern and (w.company_id is null or e.company_id = w.company_id)
    on conflict (webhook_id, event_id) do update set status = 'pending', attempts = 0, next_attempt_at = now() where d.status <> 'delivering';
  end if;
  get diagnostics n = row_count;
  return n;
end $$;
comment on function core.webhook_replay(bigint, bigint, bigint) is '@action Send events to a webhook again. Without a range: every dead delivery (after the endpoint is fixed). With p_from_event_id / p_to_event_id: every matching event in the range, delivered or not, including events from before the webhook existed (to rebuild a receiver). Receivers deduplicate by X-Sorlean-Event-Id. Returns the number of deliveries queued.';

create function core.webhook_delivery_retry(p_delivery_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.webhook_delivery', p_delivery_id, 'write');
  update core.webhook_delivery set status = 'pending', attempts = 0, next_attempt_at = now() where id = p_delivery_id and status <> 'delivering';
end $$;
comment on function core.webhook_delivery_retry(bigint) is '@action Try one delivery again now, from its first attempt. [when status in (pending, delivered, dead)]';

-- =====================================================================
-- E-mail delivery: the worker claims queued e-mails (state sending), hands them to the provider and records the
-- outcome. Not retried by itself: an e-mail left in sending may have reached the provider, so an operator decides.
-- =====================================================================
create function comms.mail_claim(p_limit int default 20) returns table (delivery_id bigint, address text, subject text, body text, body_format text)
language plpgsql as $$
begin
  -- reserved domains (RFC 2606: .example, .test, .invalid, .localhost; the demo's addresses) have no mailbox: cancelled
  update comms.delivery d set state = 'cancelled', failure_reason = 'reserved domain (RFC 2606): no mailbox, not sent'
   where d.channel = 'email' and d.state = 'queued' and d.scheduled_at <= now()
     and lower(coalesce(d.address, (select p.email::text from core.party p where p.id = d.party_id))) ~ '\.(example|test|invalid|localhost)\.?$';
  return query
  with due as (
    select d.id from comms.delivery d
     where d.channel = 'email' and d.state = 'queued' and d.scheduled_at <= now()
     order by d.scheduled_at, d.id limit p_limit for update skip locked),
  taken as (update comms.delivery d set state = 'sending' from due where d.id = due.id returning d.id, d.message_id, d.party_id, d.address)
  select t.id, coalesce(t.address, p.email::text), m.subject, m.body, m.body_format
    from taken t left join comms.message m on m.id = t.message_id left join core.party p on p.id = t.party_id order by t.id;
end $$;
comment on function comms.mail_claim(integer) is 'Worker use: take up to p_limit queued e-mails (state sending) with their address and content. E-mails to reserved domains (.example, .test, .invalid, .localhost) are cancelled instead: they have no mailbox.';

create function comms.mail_result(p_delivery_id bigint, p_provider_ref text, p_error text default null) returns void language sql as $$
  update comms.delivery set state = case when p_error is null then 'sent' else 'failed' end,
         sent_at = case when p_error is null then now() end, provider_ref = p_provider_ref, failure_reason = left(p_error, 500)
   where id = p_delivery_id and state = 'sending'
$$;
comment on function comms.mail_result(bigint, text, text) is 'Worker use: the provider accepted the e-mail (sent, with its reference) or refused it (failed, with the reason).';

create function comms.delivery_retry(p_delivery_ids bigint[]) returns int language plpgsql set app.action = 'on' as $$
declare n int;
begin
  perform core.require_row('comms.delivery', x, 'write') from unnest(p_delivery_ids) x;
  update comms.delivery set state = 'queued', scheduled_at = now(), failure_reason = null
   where id = any(p_delivery_ids) and channel = 'email' and state in ('failed', 'sending');
  get diagnostics n = row_count;
  return n;
end $$;
comment on function comms.delivery_retry(bigint[]) is '@action Queue failed e-mails again, or e-mails stuck in sending after a worker stopped. A failed e-mail was refused by the provider and is safe to retry; one in sending may already have been sent: check the provider''s log first. Returns the number queued.';

-- =====================================================================
-- What an operator needs to know: queues, failures, and whether retrying is safe
-- =====================================================================
create function core.ops_status(p_with_invariants boolean default false) returns jsonb language plpgsql stable as $$
declare v jsonb; v_problems jsonb := '[]'; r record;
begin
  perform core.require('core', 'admin');
  select jsonb_build_object(
           'pending', count(*) filter (where status in ('pending', 'delivering')),
           'retrying', count(*) filter (where status = 'pending' and attempts > 0),
           'dead', count(*) filter (where status = 'dead'),
           'oldest_pending_seconds', floor(extract(epoch from now() - min(created_at) filter (where status in ('pending', 'delivering')))))
    into v from core.webhook_delivery;
  v := jsonb_build_object('checked_at', now(), 'webhooks', v);
  v := v || jsonb_build_object('mail', (select jsonb_build_object(
           'queued', count(*) filter (where state = 'queued'),
           'sending_stuck', count(*) filter (where state = 'sending' and updated_at < now() - interval '10 minutes'),
           'failed', count(*) filter (where state = 'failed'),
           'oldest_queued_seconds', floor(extract(epoch from now() - min(scheduled_at) filter (where state = 'queued'))))
         from comms.delivery where channel = 'email'));
  v := v || jsonb_build_object('jobs', (select jsonb_build_object(
           'failed', coalesce(jsonb_agg(jsonb_build_object('name', name, 'last_run_at', last_run_at, 'last_error', last_error)) filter (where last_status = 'failed'), '[]'),
           'overdue', coalesce(jsonb_agg(jsonb_build_object('name', name, 'next_run_at', next_run_at)) filter (where next_run_at < now() - greatest(coalesce(schedule, interval '0'), interval '1 hour')), '[]'))
         from core.job where active));
  v := v || jsonb_build_object('events', (select jsonb_build_object('last_id', max(id), 'last_at', max(occurred_at)) from core.event));
  -- each problem says what is wrong, whether a retry is safe, and what to do
  for r in select w.id, w.name, count(*) as n from core.webhook_delivery d join core.webhook w on w.id = d.webhook_id where d.status = 'dead' group by w.id loop
    v_problems := v_problems || jsonb_build_object('code', 'webhook_dead', 'severity', 'error', 'retry_safe', true,
      'message', format('%s deliveries to webhook %s (%s) gave up after 10 attempts', r.n, r.id, r.name),
      'action', format('Fix the endpoint (see last_error on core.webhook_delivery), then core.webhook_replay(%s). Receivers deduplicate by event id, so a replay is safe.', r.id));
  end loop;
  if (v #>> '{webhooks,oldest_pending_seconds}')::numeric > 900 then
    v_problems := v_problems || jsonb_build_object('code', 'webhook_backlog', 'severity', 'warning', 'retry_safe', true,
      'message', format('the oldest webhook delivery has waited %s minutes', round((v #>> '{webhooks,oldest_pending_seconds}')::numeric / 60)),
      'action', 'Check that the worker runs (server/worker.py, or SORLEAN_JOBS_DSN on the gateway) and that endpoints answer within 10 seconds.');
  end if;
  if (v #>> '{mail,failed}')::int > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_failed', 'severity', 'error', 'retry_safe', true,
      'message', format('%s e-mails were refused by the provider', v #>> '{mail,failed}'),
      'action', 'Read failure_reason on comms.delivery, fix the cause (address, sender domain, provider key), then comms.delivery_retry(ids). Nothing was sent, so a retry cannot duplicate.');
  end if;
  if (v #>> '{mail,sending_stuck}')::int > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_outcome_unknown', 'severity', 'error', 'retry_safe', false,
      'message', format('%s e-mails were handed to the provider by a worker that never reported back', v #>> '{mail,sending_stuck}'),
      'action', 'Look each one up in the provider''s log: retry (comms.delivery_retry) only those it never received, or the recipient gets it twice.');
  end if;
  if (v #>> '{mail,oldest_queued_seconds}')::numeric > 900 then
    v_problems := v_problems || jsonb_build_object('code', 'mail_backlog', 'severity', 'warning', 'retry_safe', true,
      'message', format('the oldest queued e-mail has waited %s minutes', round((v #>> '{mail,oldest_queued_seconds}')::numeric / 60)),
      'action', 'Check that the worker runs and that SORLEAN_EMAIL_PROVIDER is configured.');
  end if;
  for r in select name, last_error from core.job where active and last_status = 'failed' loop
    v_problems := v_problems || jsonb_build_object('code', 'job_failed', 'severity', 'error', 'retry_safe', true,
      'message', format('job %s failed: %s', r.name, left(r.last_error, 200)),
      'action', 'A job runs in its own transaction, so the failed run changed nothing; it runs again at next_run_at. Fix the cause, or move next_run_at to now.');
  end loop;
  if jsonb_array_length(v #> '{jobs,overdue}') > 0 then
    v_problems := v_problems || jsonb_build_object('code', 'jobs_not_running', 'severity', 'error', 'retry_safe', true,
      'message', format('%s jobs are overdue: nothing is running core.run_due_jobs()', jsonb_array_length(v #> '{jobs,overdue}')),
      'action', 'Set SORLEAN_JOBS_DSN (server/bootstrap.py serve does) or call core.run_due_jobs() from pg_cron.');
  end if;
  if p_with_invariants then
    v := v || jsonb_build_object('invariant_violations', (select count(*) from core.check_invariants()));
    if (v ->> 'invariant_violations')::int > 0 then
      v_problems := v_problems || jsonb_build_object('code', 'invariant_violated', 'severity', 'critical', 'retry_safe', false,
        'message', format('%s business invariants are broken', v ->> 'invariant_violations'),
        'action', 'Run core.check_invariants() for the rows concerned. Stop writes to them and restore or correct before going on (see /docs/operations).');
    end if;
  end if;
  return v || jsonb_build_object('status', case when exists (select 1 from jsonb_array_elements(v_problems) x where x ->> 'severity' in ('error', 'critical')) then 'failing'
                                                when jsonb_array_length(v_problems) > 0 then 'degraded' else 'ok' end,
                                 'problems', v_problems);
end $$;
comment on function core.ops_status(boolean) is '@action What an operator needs to know, for the companies of the request: webhook and e-mail queues (pending, retrying, dead, failed, oldest), failed and overdue jobs, the last event, and a list of problems, each with whether retrying is safe and what to do. status is ok, degraded or failing. p_with_invariants also runs core.check_invariants() (slower). Administrators only; read-only.';

create or replace function core.apply_conventions() returns text language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  -- core tables only administrators may write (configuration and security)
  c_admin_write constant text[] := array['core.rls_rule','core.app_user','core.user_company','core.role','core.role_grant','core.user_role','core.company','core.setting',
        'core.setting_definition','core.sequence','core.job','core.webhook','core.automation','core.hook','core.custom_field','core.currency','core.country',
        'core.region','core.language','core.certificate','core.device','core.audit_log','core.event','core.report_template',
        'core.llm_price','core.llm_call','core.workflow_run','core.workflow_step_run','core.attachment_slot','core.webhook_delivery'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text;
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
                        v_company, v_dom, v_lw, v_own, v_party);
    end if;
    if v_tbl = any(c_public_read) then v_read := '(select core.uid()) is not null'; end if;
    -- one's own companies only: a signed-in user of one tenant never lists the others, nor their people
    if v_tbl = 'core.company' then v_read := '(select core.uid()) is not null and id = any((select core.company_ids())::bigint[])'; end if;
    if v_tbl = 'core.app_user' then v_read := '((select core.perm_scope(''core'', ''read'')) = ''all'' and (company_id is null or company_id = any((select core.company_ids())::bigint[]))) or id = (select core.uid())'; end if;
    -- language-model usage: everyone reads their own calls, administrators all calls of their companies
    if v_tbl = 'core.llm_call' then v_read := format('user_id = (select core.uid()) or ((select core.perm_scope(''core'', ''admin'')) is not null and %s)', v_company); end if;
    -- a row attached to another row (message, attachment, tag, activity, audit entry, event ...) is only visible through it
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      v_read  := format('(%s) and %s', v_read, case when v_tbl in ('core.audit_log', 'core.event')
                                                     then '((select core.perm_scope(''core'', ''admin'')) is not null or ' || v_visible || ')'
                                                     else v_visible end);
      v_write := format('(%s) and core.can_see(entity, entity_id)', v_write);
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
    execute format('revoke all on %s from erp_api; grant insert, update, delete on %s to erp_api', v_tbl, v_tbl);
    v_n := v_n + 1;
  end loop;
  if v_missing is not null then raise exception 'tables without a comment: %', v_missing; end if;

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
comment on function core.apply_conventions() is 'Applies the cross-cutting conventions (touch, audit, action-only guards, link cleanup, FK indexes, RLS policies, grants) to every table. Idempotent; run after each migration.';


-- what sql/99_finalize.sql does for every table on a fresh install: customers and visitors never see which staff member
-- created or changed a row (here: core.webhook_delivery)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, n.nspname || '.' || c.relname, a.attname, false, false
  from core.role r
  join core.role_grant g on g.role_id = r.id
  join pg_namespace n on n.nspname = g.domain
  join pg_class c on c.relnamespace = n.oid and c.relkind in ('r', 'v') and c.relname <> '_base'
  join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where r.code in ('portal', 'public')
   and coalesce(obj_description(c.oid), '') !~ '\| flags:.*\minternal\M'
   and (a.attname in ('created_by', 'updated_by')
        or exists (select 1 from pg_constraint k where k.conrelid = c.oid and k.contype = 'f' and k.conkey = array[a.attnum] and k.confrelid = 'core.app_user'::regclass))
on conflict do nothing;
