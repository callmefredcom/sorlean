-- Mail servers that send (sql/01_comms.sql, sql/33_operations.sql): comms.mail_server.secret_variable names the
-- environment variable that holds an outgoing smtp account's password, and comms.mail_claim hands the worker that
-- server for the deliveries that name it. The secret column is kept, deprecated and not used to send. New column and
-- constraints (every existing row has no secret_variable, so both hold); no existing data changes.

alter table comms.mail_server add column secret_variable text check (secret_variable ~ '^SORLEAN_SMTP_PASSWORD_[A-Z0-9_]+$');
alter table comms.mail_server add constraint mail_server_secret_variable_encrypted check (secret_variable is null or encryption <> 'none');
comment on table comms.mail_server is 'An outgoing or incoming mail or SMS account. E-mail goes out through an outgoing smtp server whose secret_variable is set, for the deliveries that name it (a mailing''s mail_server_id); every other e-mail goes out through the installation''s own account.';
comment on column comms.mail_server.secret is 'Password or token; never returned by the API. Kept and not used to send. [deprecated: secret_variable, the password stays in the environment; removed after 2027-07-31]';
comment on column comms.mail_server.secret_variable is 'Name of the environment variable that holds the account''s password, as SORLEAN_SMTP_PASSWORD_<NAME>. The password itself never enters the database. The worker signs in with it only when the environment also names this server''s host in SORLEAN_SMTP_HOST_<NAME>; NULL = the server is not used to send.';
comment on column comms.mail_server.username is 'Login of the account; its password is in the environment variable named by secret_variable.';
comment on column comms.mail_server.encryption is 'none = plain connection (refused for a server with a secret_variable); starttls = upgraded to TLS after connecting (default); ssl = TLS from the start.';
comment on column comms.delivery.server_id is 'Mail server it goes out through (comms.mail_server, from the mailing); NULL, or a server without secret_variable = the installation''s own account.';
comment on column marketing.mailing.mail_server_id is 'Outgoing mail server the deliveries go through, with the mailing''s email_from as the sender; NULL, or a server without secret_variable = the installation''s own account.';

drop function comms.mail_claim(integer);
create function comms.mail_claim(p_limit int default 20) returns table (delivery_id bigint, address text, subject text, body text, body_format text,
  mail_from text, smtp_host text, smtp_port int, smtp_user text, smtp_security text, smtp_variable text)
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
  taken as (update comms.delivery d set state = 'sending' from due where d.id = due.id returning d.id, d.message_id, d.party_id, d.address, d.server_id)
  -- the delivery's own mail server when it is one that sends (outgoing smtp, active, password variable named);
  -- the smtp columns stay NULL for the installation's own account
  select t.id, coalesce(t.address, p.email::text), m.subject, m.body, m.body_format,
         case when s.id is not null then m.author_email::text end, s.host, case when s.id is not null then coalesce(s.port, case s.encryption when 'ssl' then 465 else 587 end) end,
         s.username, s.encryption, s.secret_variable
    from taken t left join comms.message m on m.id = t.message_id left join core.party p on p.id = t.party_id
    left join comms.mail_server s on s.id = t.server_id and s.active and s.direction = 'outgoing' and s.protocol = 'smtp'
                                 and s.secret_variable is not null and s.host is not null
   order by t.id;
end $$;
comment on function comms.mail_claim(integer) is 'Worker use: take up to p_limit queued e-mails (state sending) with their address and content, and the mail server to send through when the delivery names one that sends (smtp_* and mail_from; NULL = the installation''s own account). E-mails to reserved domains (.example, .test, .invalid, .localhost) are cancelled instead: they have no mailbox.';
