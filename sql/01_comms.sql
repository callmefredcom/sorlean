-- =====================================================================
-- SORlean · 01_comms — one message log, one activity list and one follower
-- list for every entity, plus outbound delivery, channels, calendar and
-- ratings.
-- =====================================================================

create table comms.channel (
  like core._base including all,
  name        text not null,
  kind        text not null default 'channel' check (kind in ('channel','group','direct','livechat','mailing_group')),
  description text,
  parent_id   bigint references comms.channel on delete cascade,
  is_public   boolean not null default false,
  company_id  bigint references core.company default core.company_id(),
  livechat_site_id bigint,
  livechat_operator_id bigint references core.app_user,
  chat_status text check (chat_status in ('open','waiting','closed')),
  visitor_party_id bigint references core.party,
  visitor_name text,
  last_message_at timestamptz,
  active      boolean not null default true
);
comment on table comms.channel is 'Conversation container: team channel, group chat, direct message, live-chat session or mailing group; threads are child channels.';
comment on column comms.channel.company_id is 'Company whose channel it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table comms.channel_member (
  like core._base including all,
  channel_id bigint not null references comms.channel on delete cascade,
  party_id bigint not null references core.party on delete cascade,
  role       text not null default 'member' check (role in ('owner','admin','member','guest','operator','visitor','bot')),
  last_seen_message_id bigint,
  muted_until timestamptz,
  pinned     boolean not null default true,
  unique (channel_id, party_id)
);
comment on table comms.channel_member is 'Membership of a party in a channel with read marker.';

create table comms.message (
  like core._base including all,
  entity      text not null,
  entity_id   bigint not null,
  parent_id   bigint references comms.message on delete set null,
  kind        text not null default 'comment' check (kind in ('comment','note','email_in','email_out','sms','notification','system')),
  author_id   bigint references core.party,
  author_email citext,
  subject     text,
  body        text not null default '',
  body_format text not null default 'html' check (body_format in ('html','markdown','text')),
  sent_at     timestamptz not null default now(),
  external_id text,
  reply_to    text,
  company_id  bigint references core.company default core.company_id(),
  reactions   jsonb not null default '{}',
  pinned_at   timestamptz,
  scheduled_at timestamptz,
  poll        jsonb
);
comment on table comms.message is 'One entry in the discussion thread of any row (entity/entity_id) or of a channel (entity = comms.channel). kind note = internal only.';
comment on column comms.message.company_id is 'Company whose message it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.message.kind is 'comment = visible to followers incl. customers; note = internal; email_in/out, sms = transported messages; system = automatic log line.';
comment on column comms.message.external_id is 'Transport identifier (RFC 5322 Message-ID, SMS provider id) used for threading replies.';
create index on comms.message (entity, entity_id, sent_at desc);
create unique index on comms.message (external_id) where external_id is not null;
create index on comms.message using gin (to_tsvector('simple', coalesce(subject,'') || ' ' || body));

create table comms.follower (
  entity     text not null,
  entity_id  bigint not null,
  party_id bigint not null references core.party on delete cascade,
  topics     text[] not null default '{comment}',
  primary key (entity, entity_id, party_id)
);
comment on table comms.follower is 'A party subscribed to the messages of a row.';
create index on comms.follower (party_id);

create table comms.delivery (
  like core._base including all,
  message_id  bigint references comms.message on delete cascade,
  channel     text not null check (channel in ('inbox','email','sms','push','post','whatsapp')),
  party_id  bigint references core.party on delete cascade,
  address     text,
  state       text not null default 'queued' check (state in ('queued','sending','sent','delivered','read','bounced','failed','cancelled')),
  failure_reason text,
  provider_ref text,
  server_id   bigint,
  scheduled_at timestamptz not null default now(),
  sent_at     timestamptz,
  read_at     timestamptz,
  cost        numeric
);
comment on table comms.delivery is 'One recipient x transport of a message: the outbound queue and the per-recipient status / inbox. Workers pick rows in state queued.';
comment on column comms.delivery.state is 'queued -> sending (a worker has it) -> sent -> delivered -> read, or bounced / failed / cancelled. A delivery left in sending has an unknown outcome: the provider may have accepted it.';
create index on comms.delivery (state, scheduled_at) where state = 'queued';
create index on comms.delivery (party_id, channel) where read_at is null;

create table comms.mail_server (
  like core._base including all,
  name      text not null,
  direction text not null check (direction in ('outgoing','incoming')),
  protocol  text not null check (protocol in ('smtp','imap','pop3','api','sms_gateway')),
  host      text,
  port      int,
  username  text,
  secret    text,
  encryption text not null default 'starttls' check (encryption in ('none','starttls','ssl')),
  sender_filter text,
  sequence  int not null default 10,
  company_id bigint references core.company default core.company_id(),
  active    boolean not null default true
);
comment on table comms.mail_server is 'SMTP / IMAP / SMS gateway account.';
comment on column comms.mail_server.company_id is 'Company whose mail server it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.mail_server.secret is 'Password or token; never returned by the API.';

create table comms.alias (
  like core._base including all,
  local_part citext not null,
  domain     citext not null,
  entity     text not null,
  defaults   jsonb not null default '{}',
  parent_entity text,
  parent_entity_id bigint,
  accept_from text not null default 'everyone' check (accept_from in ('everyone','parties','followers')),
  unique (local_part, domain)
);
comment on table comms.alias is 'Inbound e-mail address that creates rows of an entity (e.g. sales@ -> crm.lead) with default values.';

create table comms.blocklist (
  like core._base including all,
  channel text not null check (channel in ('email','sms')),
  address citext not null,
  reason  text,
  unique (channel, address)
);
comment on table comms.blocklist is 'Addresses that must never receive mass communication.';

create table comms.template (
  like core._base including all,
  code     text,
  name     text not null,
  entity   text not null,
  channel  text not null default 'email' check (channel in ('email','sms','push','post')),
  subject  text,
  body     text not null,
  email_from text,
  reply_to text,
  recipients text,
  report_template_ids bigint[] not null default '{}',
  lang_expr text,
  company_id bigint references core.company default core.company_id()
);
comment on table comms.template is 'Message template with {{placeholders}} rendered against a row of entity. Translations in core.translation.';
-- a code names one template per company; a shared template (no company) has the code once for everyone
create unique index template_company_code_key on comms.template (company_id, code) nulls not distinct where code is not null;
comment on column comms.template.company_id is 'Company whose template it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table comms.activity_type (
  like core._base including all,
  code     text not null unique,
  name     text not null,
  category text not null default 'todo' check (category in ('todo','call','meeting','email','upload','approval')),
  default_delay interval not null default '0 days',
  default_note text,
  next_type_id bigint references comms.activity_type,
  entity   text,
  sequence int not null default 10
);
comment on table comms.activity_type is 'Kind of follow-up (call, meeting, to-do, approval ...).';

create table comms.activity (
  like core._base including all,
  entity     text not null,
  entity_id  bigint not null,
  type_id    bigint not null references comms.activity_type,
  summary    text,
  note       text,
  due_on   date not null default current_date,
  owner_id   bigint not null references core.app_user,
  state      text not null default 'planned' check (state in ('planned','done','cancelled')),
  done_at    timestamptz,
  feedback   text,
  calendar_event_id bigint,
  company_id bigint references core.company default core.company_id()
);
comment on table comms.activity is 'A scheduled next action on any row, assigned to a user.';
comment on column comms.activity.company_id is 'Company whose activity it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.activity.state is '[action-only] planned -> done (comms.activity_done) or cancelled.';
create index on comms.activity (entity, entity_id);
create index on comms.activity (owner_id, due_on) where state = 'planned';

create table comms.calendar_event (
  like core._base including all,
  name       text not null,
  description text,
  period     tstzrange not null,
  all_day    boolean not null default false,
  location   text,
  video_url  text,
  owner_id   bigint references core.app_user,
  privacy    text not null default 'public' check (privacy in ('public','private','confidential')),
  availability    text not null default 'busy' check (availability in ('busy','free')),
  rrule      text,
  recurrence_parent_id bigint references comms.calendar_event on delete cascade,
  entity     text,
  entity_id  bigint,
  reminders  interval[] not null default '{}',
  external_ids jsonb not null default '{}',
  company_id bigint references core.company default core.company_id(),
  active     boolean not null default true
);
comment on table comms.calendar_event is 'Meeting or time block. Recurrence as an RFC 5545 RRULE on the parent; exceptions are child rows.';
comment on column comms.calendar_event.company_id is 'Company whose event it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
create index on comms.calendar_event using gist (period);
alter table comms.activity add foreign key (calendar_event_id) references comms.calendar_event on delete set null;

create table comms.calendar_attendee (
  like core._base including all,
  event_id   bigint not null references comms.calendar_event on delete cascade,
  party_id bigint not null references core.party on delete cascade,
  status     text not null default 'needs_action' check (status in ('needs_action','accepted','tentative','declined')),
  access_token text default encode(gen_random_bytes(16), 'hex'),
  unique (event_id, party_id)
);
comment on table comms.calendar_attendee is 'Invitee of a calendar event and their answer.';

create table comms.rating (
  like core._base including all,
  entity     text not null,
  entity_id  bigint not null,
  party_id bigint references core.party,
  rated_party_id bigint references core.party,
  score      numeric check (score between 0 and 5),
  feedback   text,
  access_token text default encode(gen_random_bytes(16), 'hex'),
  answered_at timestamptz,
  is_published boolean not null default true
);
comment on table comms.rating is 'Customer satisfaction score (0-5) on any row: task, ticket, live chat, product review, course.';
create index on comms.rating (entity, entity_id);

create table comms.chatbot_step (
  like core._base including all,
  script   text not null,
  sequence int not null default 10,
  kind     text not null check (kind in ('text','question_selection','question_email','question_phone','free_input','forward_operator','create_lead','create_ticket')),
  message  text not null,
  answers  jsonb not null default '[]',
  only_if_answers jsonb not null default '[]'
);
comment on table comms.chatbot_step is 'One step of a scripted live-chat bot; steps sharing `script` form a script.';

-- ---------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------
create function comms.post_message(
  p_entity text, p_entity_id bigint, p_body text,
  p_kind text default 'comment', p_subject text default null,
  p_party_ids bigint[] default '{}', p_parent_id bigint default null)
returns bigint language plpgsql as $$
declare v_id bigint; v_author bigint; v_channel text;
begin
  if to_regclass(p_entity) is null then
    perform core.fail('unknown_entity', format('%s is not an entity', p_entity), 'Use schema.table, e.g. sales.sales_order');
  end if;
  perform core.require_row(p_entity, p_entity_id, 'read');
  select party_id into v_author from core.app_user where id = core.uid();
  insert into comms.message (entity, entity_id, body, kind, subject, author_id, parent_id, company_id)
  values (p_entity, p_entity_id, p_body, p_kind, p_subject, v_author, p_parent_id, core.company_id())
  returning id into v_id;
  -- author follows the thread; explicit recipients are added as followers
  if v_author is not null then
    insert into comms.follower (entity, entity_id, party_id) values (p_entity, p_entity_id, v_author) on conflict do nothing;
  end if;
  insert into comms.follower (entity, entity_id, party_id)
  select p_entity, p_entity_id, x from unnest(p_party_ids) x on conflict do nothing;
  -- fan out: internal users get an inbox row (or e-mail per preference); external parties get e-mail
  insert into comms.delivery (message_id, channel, party_id, address)
  select v_id,
         case when u.id is not null and u.notification_channel = 'inbox' then 'inbox' else 'email' end,
         p.id, p.email
    from comms.follower f
    join core.party p on p.id = f.party_id
    left join core.app_user u on u.party_id = p.id and u.kind = 'internal' and u.active
   where f.entity = p_entity and f.entity_id = p_entity_id
     and p.id is distinct from v_author
     and (p_kind <> 'note' or u.id is not null)
     and p_kind in ('comment','note','email_out')
     and (u.id is not null or (p.email is not null
          and not exists (select 1 from comms.blocklist b where b.channel = 'email' and b.address = p.email)));
  if p_entity = 'comms.channel' then
    update comms.channel set last_message_at = now() where id = p_entity_id;
  end if;
  perform core.emit('comms.message.posted', p_entity, p_entity_id, jsonb_build_object('message_id', v_id, 'kind', p_kind));
  return v_id;
end $$;
comment on function comms.post_message(text, bigint, text, text, text, bigint[], bigint) is '@action Post a message on the thread of any row and notify its followers. Returns the message id. p_kind note = internal note (staff only).';

create function comms.schedule_activity(
  p_entity text, p_entity_id bigint, p_type_code text,
  p_summary text default null, p_due_on date default null, p_owner_id bigint default core.uid(), p_note text default null)
returns bigint language plpgsql as $$
declare v_type comms.activity_type; v_id bigint;
begin
  perform core.require_row(p_entity, p_entity_id, 'read');
  select * into v_type from comms.activity_type where code = p_type_code;
  if not found then perform core.fail('unknown_activity_type', format('no activity type %s', p_type_code)); end if;
  insert into comms.activity (entity, entity_id, type_id, summary, note, due_on, owner_id, company_id)
  values (p_entity, p_entity_id, v_type.id, coalesce(p_summary, v_type.name), coalesce(p_note, v_type.default_note),
          coalesce(p_due_on, (current_date + v_type.default_delay)::date), p_owner_id, core.company_id())
  returning id into v_id;
  return v_id;
end $$;
comment on function comms.schedule_activity(text, bigint, text, text, date, bigint, text) is '@action Plan a follow-up (call, meeting, to-do ...) on any row for a user. Returns the activity id.';

create function comms.activity_done(p_activity_id bigint, p_feedback text default null) returns bigint language plpgsql set app.action = 'on' as $$
declare a comms.activity; v_next bigint; v_new bigint;
begin
  perform core.require_row('comms.activity', p_activity_id, 'write');
  update comms.activity set state = 'done', done_at = now(), feedback = p_feedback
   where id = p_activity_id and state = 'planned' returning * into a;
  if not found then perform core.fail('activity_not_planned', 'activity does not exist or is already closed'); end if;
  perform core.trust_begin(); perform comms.post_message(a.entity, a.entity_id,
          format('Activity done: %s%s', coalesce(a.summary, ''), coalesce(' — ' || p_feedback, '')), 'system'); perform core.trust_end();
  select next_type_id into v_next from comms.activity_type where id = a.type_id;
  if v_next is not null then
    perform core.trust_begin(); v_new := comms.schedule_activity(a.entity, a.entity_id, (select code from comms.activity_type where id = v_next), null, null, a.owner_id); perform core.trust_end();
  end if;
  perform core.emit('comms.activity.done', a.entity, a.entity_id, jsonb_build_object('activity_id', a.id, 'owner_id', a.owner_id, 'feedback', p_feedback), a.company_id);
  return v_new;
end $$;
comment on function comms.activity_done(bigint, text) is '@action Mark an activity as done, log it on the thread and schedule the chained next activity if the type defines one. Returns the id of the next activity, if any. [when state in (planned)]';

create function comms.activity_cancel(p_activity_id bigint, p_reason text default null) returns void language plpgsql set app.action = 'on' as $$
declare a comms.activity;
begin
  perform core.require_row('comms.activity', p_activity_id, 'write');
  update comms.activity set state = 'cancelled', done_at = now(), feedback = coalesce(p_reason, feedback)
   where id = p_activity_id and state = 'planned' returning * into a;
  if not found then perform core.fail('activity_not_planned', 'activity does not exist or is already closed'); end if;
  perform core.emit('comms.activity.cancelled', a.entity, a.entity_id, jsonb_build_object('activity_id', a.id, 'owner_id', a.owner_id, 'reason', p_reason), a.company_id);
end $$;
comment on function comms.activity_cancel(bigint, text) is '@action Cancel a planned activity (it will not be done), optionally with a reason. [when state in (planned)]';

create function comms.render(p_template text, p_values jsonb) returns text language plpgsql immutable as $$
declare k text; v text; out text := p_template;
begin
  for k, v in select key, value #>> '{}' from jsonb_each(p_values) loop
    out := replace(out, '{{' || k || '}}', coalesce(v, ''));
  end loop;
  return out;
end $$;
comment on function comms.render(text, jsonb) is 'Replaces {{key}} placeholders in a template body with values.';

create function comms.send_template(p_template_code text, p_entity_id bigint, p_party_ids bigint[] default '{}')
returns bigint language plpgsql as $$
declare t comms.template; v_row jsonb; v_id bigint;
begin
  -- the request's company's template before a shared one of the same code
  select * into t from comms.template where code = p_template_code order by company_id = any(core.company_ids()) desc nulls last, company_id nulls last, id limit 1;
  if not found then perform core.fail('unknown_template', format('no template %s', p_template_code)); end if;
  perform core.require_row(t.entity, p_entity_id, 'write');
  execute format('select to_jsonb(r) from %s r where id = $1', t.entity::regclass) into v_row using p_entity_id;
  if v_row is null then perform core.fail('not_found', format('%s %s not found', t.entity, p_entity_id)); end if;
  if cardinality(p_party_ids) = 0 and v_row ? 'party_id' and v_row->>'party_id' is not null then
    p_party_ids := array[(v_row->>'party_id')::bigint];
  end if;
  perform core.trust_begin(); v_id := comms.post_message(t.entity, p_entity_id, comms.render(t.body, v_row),
            case t.channel when 'sms' then 'sms' else 'email_out' end, comms.render(coalesce(t.subject, ''), v_row), p_party_ids); perform core.trust_end();
  if t.channel <> 'email' then
    update comms.delivery d set channel = t.channel,
           address = case when t.channel = 'sms' then (select phone from core.party where id = d.party_id) else d.address end
     where message_id = v_id and channel = 'email';
  end if;
  return v_id;
end $$;
comment on function comms.send_template(text, bigint, bigint[]) is '@action Render a message template for one row and queue it to the given parties (default: the row''s party_id). Returns the message id.';
