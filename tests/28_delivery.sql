\set ON_ERROR_STOP 1
-- Reliable delivery (sql/33_operations.sql): webhooks get every event of their company in the emitting transaction,
-- retried with backoff until delivered or dead, replayable; e-mails are claimed before they go out; core.ops_status
-- says what failed and whether retrying is safe.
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

-- an administrator of company 1 registers two webhooks; another company has its own
insert into core.party (name, kind, company_id) values ('Hook Admin', 'person', 1), ('Hook Clerk', 'person', 1), ('Hooked Two BV', 'company', 1);
insert into core.app_user (login, party_id, kind, company_id) select lower(replace(name, ' ', '.')), id, 'internal', 1 from core.party where name in ('Hook Admin', 'Hook Clerk');
insert into core.user_role (user_id, role_id) select u.id, r.id from core.app_user u join core.role r on
  (u.login = 'hook.admin' and r.code = 'admin') or (u.login = 'hook.clerk' and r.code in ('employee', 'sales_manager'));
insert into core.company (name, party_id, currency_id, country_id) select 'Hooked Two BV', id, 1, 1 from core.party where name = 'Hooked Two BV' returning id as co2 \gset
select id as hadm from core.app_user where login = 'hook.admin' \gset
select id as clerk from core.app_user where login = 'hook.clerk' \gset
insert into core.webhook (name, topic_pattern, url, secret, company_id) values ('two', 'sales.%', 'https://two.example/hook', 's2', :co2) returning id as w2 \gset

select set_config('app.user_id', :'hadm', false) \g /dev/null
set role erp_api;
insert into core.webhook (name, topic_pattern, url, secret) values ('orders', 'sales.sales_order.%', 'https://erp.example/hook', 'shh') returning id as w1 \gset
insert into core.webhook (name, topic_pattern, url, company_id) values ('everything', '%', 'https://all.example/hook', null) returning id as wall \gset
reset role;
select pg_temp.eq((select company_id from core.webhook where id = :wall), 1::bigint, 'a webhook registered through the API belongs to the request''s company, never to all');
select set_config('app.user_id', :'hadm', false) \g /dev/null
set role erp_api;
select pg_temp.denied($$select secret from core.webhook$$, '42501', 'its secret is write-only');
reset role;

-- an order confirmed in company 1: queued for company 1's matching webhooks, in the same transaction
select set_config('app.user_id', :'clerk', false) \g /dev/null
set role erp_api;
insert into sales.sales_order (party_id) values (10) returning id as o1 \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o1, (select id from catalog.variant where product_id = 2), 1);
select sales.order_confirm(:o1) \g /dev/null
reset role;
select max(id) as ev from core.event where topic = 'sales.sales_order.confirmed' and entity_id = :o1 \gset
select pg_temp.eq((select string_agg(w.name, ',' order by w.name) from core.webhook_delivery d join core.webhook w on w.id = d.webhook_id where d.event_id = :ev),
                  'everything,orders', 'the confirmation is queued for both of company 1''s matching webhooks, not for company 2''s');
begin;
select set_config('app.user_id', :'clerk', true) \g /dev/null
insert into sales.sales_order (party_id) values (10) returning id as o_rolled \gset
insert into sales.sales_order_line (order_id, variant_id, quantity) values (:o_rolled, (select id from catalog.variant where product_id = 2), 1);
select sales.order_confirm(:o_rolled) \g /dev/null
rollback;
select pg_temp.eq((select count(*) from core.webhook_delivery d join core.event e on e.id = d.event_id where e.entity_id = :o_rolled and e.entity = 'sales.sales_order'), 0::bigint,
                  'an event rolled back is never delivered');

-- the worker's side: claim, fail, back off, give up, replay
select set_config('app.user_id', '', false), set_config('app.company_ids', '', false) \g /dev/null
select count(*) as claimed from core.webhook_claim(100) \gset
select pg_temp.eq(:claimed >= 2, true, 'a worker claims the due deliveries');
select pg_temp.eq((select count(*) from core.webhook_claim(100)), 0::bigint, 'a second worker finds them held');
select id as d1 from core.webhook_delivery where webhook_id = :w1 and event_id = :ev \gset
select pg_temp.eq(core.webhook_result(:d1, 503, 'busy', 12), 'pending', 'a 503 sends it back to pending');
select pg_temp.eq((select next_attempt_at > now() and attempts = 1 and last_status_code = 503 and jsonb_array_length(history) = 1 from core.webhook_delivery where id = :d1), true,
                  'with the attempt in its history and the next one a minute later');
select pg_temp.eq(core.webhook_result(:d1, 200, null, 5), null::text, 'a result for a delivery the worker no longer holds is ignored');
update core.webhook_delivery set status = 'delivering', attempts = 10 where id = :d1;
select pg_temp.eq(core.webhook_result(:d1, 500, 'still broken', 7), 'dead', 'the tenth failure makes it dead');
select pg_temp.eq((select failure_count from core.webhook where id = :w1) >= 2, true, 'the webhook counts its failures');
update core.webhook_delivery set next_attempt_at = now() - interval '1 second' where webhook_id = :wall;
select pg_temp.eq((select count(*) from core.webhook_claim(100)), 1::bigint, 'a delivery whose worker never reported back is claimed again once its hold lapses');
select id as dall from core.webhook_delivery where webhook_id = :wall and event_id = :ev \gset
select pg_temp.eq(core.webhook_result(:dall, 204, null, 3), 'delivered', 'any 2xx delivers it');
select pg_temp.eq((select last_event_id from core.webhook where id = :wall), :ev::bigint, 'and moves the webhook''s last delivered event');

-- operators
select set_config('app.user_id', :'hadm', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select core.ops_status() ->> 'status'), 'failing', 'with a dead delivery the status is failing');
select pg_temp.eq((select x ->> 'retry_safe' from jsonb_array_elements(core.ops_status() -> 'problems') x where x ->> 'code' = 'webhook_dead'), 'true',
                  'the problem says a replay is safe and how to do it');
select pg_temp.eq(core.webhook_replay(:w1), 1, 'replaying the webhook queues its dead delivery again');
select pg_temp.eq((select status || attempts from core.webhook_delivery where id = :d1), 'pending0', 'from its first attempt');
select pg_temp.eq(core.webhook_replay(:wall, :ev, :ev), 1, 'a range replays delivered events too');
select pg_temp.denied(format('select core.webhook_replay(%s)', :w2), 'not_found', 'another company''s webhook cannot be replayed');
select pg_temp.eq((select count(*) from core.webhook_delivery where webhook_id = :w2), 0::bigint, 'nor its deliveries seen');
reset role;
select set_config('app.user_id', :'clerk', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from core.webhook_delivery), 0::bigint, 'a non-administrator sees no delivery');
select pg_temp.denied(format('select core.webhook_replay(%s)', :w1), 'not_found', 'and cannot replay (the webhook is not even visible to them)');
select pg_temp.denied($$select core.ops_status()$$, '42501', 'nor read the operations status');
select pg_temp.denied($$select * from core.webhook_claim(1)$$, '42501', 'the worker''s functions are not callable through the API');
reset role;

-- e-mail: claimed before it goes out; a refusal is safe to retry, a worker that vanished is not
select set_config('app.user_id', '', false), set_config('app.company_ids', '', false) \g /dev/null
insert into comms.message (entity, entity_id, kind, subject, body, company_id) values ('core.party', 10, 'email_out', 'Hello', 'Plain <text>', 1) returning id as msg \gset
update core.party set email = 'ap@globex.be' where id = 10;
insert into comms.delivery (message_id, channel, party_id) values (:msg, 'email', 10), (:msg, 'inbox', 10);
insert into comms.delivery (message_id, channel, address) values (:msg, 'email', 'hank@globex.be'), (:msg, 'email', 'nobody@northwind.example');
select pg_temp.eq((select string_agg(address, ',' order by address) from comms.mail_claim(100000) where delivery_id in (select id from comms.delivery where message_id = :msg)),
                  'ap@globex.be,hank@globex.be', 'the worker claims the e-mails, with the party''s address when the delivery has none, not the inbox copy');
select pg_temp.eq((select state from comms.delivery where address = 'nobody@northwind.example'), 'cancelled', 'an address in a reserved domain (the demo''s) is never sent');
update core.party set email = 'ap@globex.test' where id = 10;
select pg_temp.eq((select count(*) from comms.delivery where message_id = :msg and state = 'sending'), 2::bigint, 'they are in sending while the provider has them');
select comms.mail_result(min(id), 're_123', null), comms.mail_result(max(id), null, 'resend refused the message (HTTP 422)') from comms.delivery where message_id = :msg and state = 'sending' \g /dev/null
select pg_temp.eq((select string_agg(state || ':' || coalesce(provider_ref, failure_reason), ',' order by id) from comms.delivery where message_id = :msg and channel = 'email' and state <> 'cancelled'),
                  'sent:re_123,failed:resend refused the message (HTTP 422)', 'the provider''s reference or its refusal is recorded');
insert into comms.delivery (message_id, channel, address, state) values (:msg, 'email', 'lost@globex.test', 'sending') returning id as lost \gset
set session_replication_role = replica;   -- a worker that took it an hour ago and vanished (the touch trigger would say now)
update comms.delivery set updated_at = now() - interval '1 hour' where id = :lost;
set session_replication_role = origin;
select set_config('app.user_id', :'hadm', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select string_agg(x ->> 'code' || '=' || (x ->> 'retry_safe'), ',' order by x ->> 'code') from jsonb_array_elements(core.ops_status() -> 'problems') x where x ->> 'code' like 'mail%'),
                  'mail_failed=true,mail_outcome_unknown=false', 'a refused e-mail is safe to retry; one whose worker vanished is not');
select pg_temp.eq(comms.delivery_retry(array(select id from comms.delivery where message_id = :msg and state in ('failed', 'sending'))), 2,
                  'the operator queues them again once checked');
reset role;
select set_config('app.user_id', '1', false), set_config('app.company_ids', '1', false) \g /dev/null

-- a mail server that sends: its password is named, never stored, and the worker is told to use it for its deliveries
select set_config('app.user_id', :'hadm', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;
insert into comms.mail_server (name, direction, protocol, host, username, secret_variable) values ('Newsletters', 'outgoing', 'smtp', 'smtp.news.example', 'news', 'SORLEAN_SMTP_PASSWORD_NEWS') returning id as srv \gset
insert into comms.mail_server (name, direction, protocol, host, encryption) values ('Old relay', 'outgoing', 'smtp', 'relay.example', 'ssl') returning id as srv_plain \gset
select pg_temp.denied($$insert into comms.mail_server (name, direction, protocol, host, secret_variable) values ('x', 'outgoing', 'smtp', 'h.example', 'SORLEAN_ADMIN_KEY')$$,
                      '23514', 'a mail server can only name a SORLEAN_SMTP_PASSWORD_<NAME> variable');
select pg_temp.denied($$insert into comms.mail_server (name, direction, protocol, host, secret_variable) values ('x', 'outgoing', 'smtp', 'h.example', 'sorlean_smtp_password_news')$$,
                      '23514', 'in capitals, as environment variables are written');
select pg_temp.denied(format($$update comms.mail_server set encryption = 'none' where id = %s$$, :srv), '23514', 'a server that signs in never does so over a plain connection');
select pg_temp.denied($$select * from comms.mail_claim(1)$$, '42501', 'the worker''s e-mail claim is not callable through the API');
reset role;
select set_config('app.user_id', :'clerk', false), set_config('app.company_ids', :'co2', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from comms.mail_server where id = :srv), 0::bigint, 'another company does not see the mail server');
reset role;
select set_config('app.user_id', '', false), set_config('app.company_ids', '', false) \g /dev/null
insert into comms.message (entity, entity_id, kind, subject, body, author_email, company_id) values ('core.party', 10, 'email_out', 'News', '<p>News</p>', 'news@acme.be', 1) returning id as msg2 \gset
insert into comms.delivery (message_id, channel, address, server_id) values (:msg2, 'email', 'a@globex.be', :srv), (:msg2, 'email', 'b@globex.be', :srv_plain), (:msg2, 'email', 'c@globex.be', null);
select pg_temp.eq((select string_agg(concat_ws('|', address, mail_from, smtp_host, smtp_port, smtp_user, smtp_security, smtp_variable), ',' order by address)
                     from comms.mail_claim(100000) where delivery_id in (select id from comms.delivery where message_id = :msg2)),
                  'a@globex.be|news@acme.be|smtp.news.example|587|news|starttls|SORLEAN_SMTP_PASSWORD_NEWS,b@globex.be,c@globex.be',
                  'the worker gets the server and the sender for the delivery that names a sending server; the others go through the installation''s account');
update comms.mail_server set active = false where id = :srv;
insert into comms.delivery (message_id, channel, address, server_id) values (:msg2, 'email', 'd@globex.be', :srv);
select pg_temp.eq((select smtp_host from comms.mail_claim(100000) where address = 'd@globex.be'), null::text, 'a server switched off sends nothing: the installation''s account takes over');
