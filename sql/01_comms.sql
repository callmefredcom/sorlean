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
comment on column comms.channel.name is 'Name shown in the conversation list.';
comment on column comms.channel.kind is 'channel = team channel; group = private group chat; direct = conversation between two parties; livechat = session with a website visitor; mailing_group = group whose members take part by e-mail.';
comment on column comms.channel.description is 'Purpose of the channel, shown in its header.';
comment on column comms.channel.parent_id is 'Channel this one is a thread of; NULL = a top-level channel.';
comment on column comms.channel.is_public is 'Any user of the company may find and join it; otherwise members are invited.';
comment on column comms.channel.livechat_site_id is 'Website the live-chat session was started from (kind livechat).';
comment on column comms.channel.livechat_operator_id is 'Staff member answering the live-chat session (kind livechat).';
comment on column comms.channel.chat_status is 'Live-chat session: open = being handled; waiting = the visitor waits for an operator; closed = ended. NULL for other kinds.';
comment on column comms.channel.visitor_party_id is 'Party of the website visitor in a live-chat session, once identified.';
comment on column comms.channel.visitor_name is 'Name the visitor gave in a live-chat session when they are not a known party.';
comment on column comms.channel.last_message_at is 'When the latest message was posted; kept current by comms.post_message, for sorting the conversation list.';
comment on column comms.channel.active is 'False = archived: kept with its history, hidden from the conversation list.';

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
comment on column comms.channel_member.channel_id is 'Channel the party belongs to.';
comment on column comms.channel_member.party_id is 'The member: a user''s party, or an external visitor.';
comment on column comms.channel_member.role is 'owner = created the channel; admin = manages its members; member = takes part; guest = invited outsider; operator / visitor = the two sides of a live chat; bot = scripted chatbot.';
comment on column comms.channel_member.last_seen_message_id is 'Latest message the member has read (comms.message id); the messages after it are unread.';
comment on column comms.channel_member.muted_until is 'No notifications from this channel until then; NULL = not muted.';
comment on column comms.channel_member.pinned is 'Shown in the member''s conversation list; false = hidden from it while staying a member.';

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
comment on column comms.message.entity is 'Kind of row the message is on, as schema.table; comms.channel for a chat message.';
comment on column comms.message.entity_id is 'Row (or channel) the message is on.';
comment on column comms.message.parent_id is 'Message this one answers, for threaded replies; NULL = not a reply.';
comment on column comms.message.author_id is 'Party who wrote it; NULL for automatic messages, mailings and inbound e-mail from an unknown sender.';
comment on column comms.message.author_email is 'Sender address when the author is not a party: the From address of a mailing, or of an inbound e-mail.';
comment on column comms.message.subject is 'Subject line of an e-mail or SMS; comments usually have none.';
comment on column comms.message.body is 'Content, in the format named by body_format, placeholders already rendered.';
comment on column comms.message.body_format is 'html = rich text (default); markdown; text = plain text. Tells heads and the mail worker how to render body.';
comment on column comms.message.sent_at is 'When the message was posted; the thread is read in this order.';
comment on column comms.message.reply_to is 'Reply-To address put on the outgoing e-mail when answers should go elsewhere than the sender.';
comment on column comms.message.reactions is 'Emoji reactions to a chat message, with who reacted; empty object = none.';
comment on column comms.message.pinned_at is 'When it was pinned to the top of its channel; NULL = not pinned.';
comment on column comms.message.scheduled_at is 'For a message written ahead, when it is to be delivered; NULL = sent at once.';
comment on column comms.message.poll is 'Poll attached to a chat message (question, options and votes); NULL = none.';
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
comment on column comms.follower.entity is 'Kind of row followed, as schema.table.';
comment on column comms.follower.entity_id is 'Row followed.';
comment on column comms.follower.party_id is 'The subscriber: a user''s party, or an external contact such as a customer following their order. Authors and recipients of comms.post_message are added.';
comment on column comms.follower.topics is 'Kinds of message the party wants to be told about, comment by default.';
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
comment on column comms.delivery.message_id is 'Message being delivered to this recipient.';
comment on column comms.delivery.channel is 'Transport: inbox = in-app notification for staff (core.app_user.notification_channel); email; sms; push = mobile notification; post = printed letter; whatsapp.';
comment on column comms.delivery.party_id is 'Recipient party; NULL for a bare address (a mailing proof).';
comment on column comms.delivery.address is 'E-mail address or phone number sent to; NULL = the party''s primary address at send time.';
comment on column comms.delivery.failure_reason is 'Why it bounced, failed or was cancelled, as reported by the provider or the worker (up to 500 characters).';
comment on column comms.delivery.provider_ref is 'Message id the e-mail or SMS provider returned when it accepted the delivery (comms.mail_result).';
comment on column comms.delivery.server_id is 'Mail server it goes out through (comms.mail_server, from the mailing); NULL, or a server without secret_variable = the installation''s own account.';
comment on column comms.delivery.scheduled_at is 'Not before this time: the worker picks the delivery up once it is due (a scheduled mailing).';
comment on column comms.delivery.sent_at is 'When the provider accepted it.';
comment on column comms.delivery.read_at is 'When the recipient opened it (read in the inbox, or the e-mail open tracked); also marks a mailing recipient as opened.';
comment on column comms.delivery.cost is 'Amount the provider charged for this delivery, for example an SMS; NULL = free or not reported.';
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
  active    boolean not null default true,
  secret_variable text check (secret_variable ~ '^SORLEAN_SMTP_PASSWORD_[A-Z0-9_]+$'),
  constraint mail_server_secret_variable_encrypted check (secret_variable is null or encryption <> 'none')
);
comment on table comms.mail_server is 'An outgoing or incoming mail or SMS account. E-mail goes out through an outgoing smtp server whose secret_variable is set, for the deliveries that name it (a mailing''s mail_server_id); every other e-mail goes out through the installation''s own account.';
comment on column comms.mail_server.company_id is 'Company whose mail server it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.mail_server.secret is 'Password or token; never returned by the API. Kept and not used to send. [deprecated: secret_variable, the password stays in the environment; removed after 2027-07-31]';
comment on column comms.mail_server.secret_variable is 'Name of the environment variable that holds the account''s password, as SORLEAN_SMTP_PASSWORD_<NAME>. The password itself never enters the database. The worker signs in with it only when the environment also names this server''s host in SORLEAN_SMTP_HOST_<NAME>; NULL = the server is not used to send.';
comment on column comms.mail_server.name is 'Label shown when choosing the account.';
comment on column comms.mail_server.direction is 'outgoing = sends mail or SMS (smtp, api, sms_gateway); incoming = fetches mail into message threads (imap, pop3).';
comment on column comms.mail_server.protocol is 'smtp = outgoing e-mail; imap / pop3 = incoming mailbox; api = provider HTTP API; sms_gateway = SMS provider.';
comment on column comms.mail_server.host is 'Host name of the server or API endpoint.';
comment on column comms.mail_server.port is 'TCP port; NULL = the protocol''s default.';
comment on column comms.mail_server.username is 'Login of the account; its password is in the environment variable named by secret_variable.';
comment on column comms.mail_server.encryption is 'none = plain connection (refused for a server with a secret_variable); starttls = upgraded to TLS after connecting (default); ssl = TLS from the start.';
comment on column comms.mail_server.sender_filter is 'Outgoing: only used for messages whose From address matches it (an address or a domain); NULL = any sender.';
comment on column comms.mail_server.sequence is 'Order of preference among the accounts of a direction: the lowest is tried first.';
comment on column comms.mail_server.active is 'False = account kept but not used.';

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
comment on column comms.alias.local_part is 'Part of the address before the @ (sales in sales@example.com); unique with domain, case-blind.';
comment on column comms.alias.domain is 'Domain of the address, after the @.';
comment on column comms.alias.entity is 'Table a received e-mail creates a row of, as schema.table (crm.lead for sales@); the e-mail becomes its first message.';
comment on column comms.alias.defaults is 'Column values given to each created row, as {"column": value} (a team, a stage ...).';
comment on column comms.alias.parent_entity is 'With parent_entity_id, the row every created row is attached to (a project whose tasks arrive by e-mail), as schema.table; NULL = none.';
comment on column comms.alias.parent_entity_id is 'Row of parent_entity the created rows belong to.';
comment on column comms.alias.accept_from is 'Who may write to the alias: everyone; parties = senders whose address is a known party; followers = followers of the parent row only.';

create table comms.blocklist (
  like core._base including all,
  channel text not null check (channel in ('email','sms')),
  address citext not null,
  reason  text,
  unique (channel, address)
);
comment on table comms.blocklist is 'Addresses that must never receive mass communication.';
comment on column comms.blocklist.channel is 'Transport the address is blocked on: email or sms.';
comment on column comms.blocklist.address is 'E-mail address or phone number that must not be mailed; matched case-blind.';
comment on column comms.blocklist.reason is 'Why it was blocked: unsubscribed (marketing.unsubscribe from everything), a complaint, the person''s request.';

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
comment on column comms.template.code is 'Stable key actions send the template by (sales.quotation, web.cart_reminder, an event''s template_code); one per company, and a shared template''s code counts for everyone. NULL = chosen by hand only.';
comment on column comms.template.name is 'Label shown when choosing a template.';
comment on column comms.template.entity is 'Table whose rows the template is rendered against, as schema.table; the placeholders are its column names.';
comment on column comms.template.channel is 'How the rendered message goes out: email (default); sms, to the party''s phone; push = mobile notification; post = printed letter.';
comment on column comms.template.subject is 'Subject line with {{placeholders}}, for e-mail.';
comment on column comms.template.body is 'Content with {{column}} placeholders filled from the row by comms.render; HTML for e-mail.';
comment on column comms.template.email_from is 'From address put on the e-mail; NULL = the mail server''s default sender.';
comment on column comms.template.reply_to is 'Reply-To address put on the e-mail; NULL = none.';
comment on column comms.template.recipients is 'Column of the row that names the recipient party (party_id: the row''s customer or supplier), used when the sender gives no parties.';
comment on column comms.template.report_template_ids is 'Printable documents (core.report_template) rendered from the row and attached to the message, such as the quotation PDF.';
comment on column comms.template.lang_expr is 'How to find the recipient''s language on the row (a column name such as lang), to pick the translation of subject and body from core.translation; NULL = the default language.';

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
comment on column comms.activity_type.code is 'Stable key actions schedule the type by (todo, call, email, meeting, upload, approval).';
comment on column comms.activity_type.name is 'Label shown in the activity list; also the default summary of an activity.';
comment on column comms.activity_type.category is 'What doing it involves: todo = any task; call = phone call; meeting = appointment; email = message to send; upload = a document to attach; approval = a decision to give.';
comment on column comms.activity_type.default_delay is 'How long after today the activity is due when scheduled without a date (2 days for a call).';
comment on column comms.activity_type.default_note is 'Note copied to a new activity when none is given.';
comment on column comms.activity_type.next_type_id is 'Type scheduled automatically, for the same owner, when an activity of this type is done (a call followed by an e-mail); NULL = no chaining.';
comment on column comms.activity_type.entity is 'Table the type is meant for, as schema.table; NULL = usable on every row.';
comment on column comms.activity_type.sequence is 'Order in the list of types: the lowest first.';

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
comment on column comms.activity.entity is 'Kind of row the activity is on, as schema.table.';
comment on column comms.activity.entity_id is 'Row the activity is on.';
comment on column comms.activity.type_id is 'What kind of follow-up it is (call, meeting, to-do ...).';
comment on column comms.activity.summary is 'One-line title; defaults to the type''s name.';
comment on column comms.activity.note is 'Details for whoever does it; defaults to the type''s default note.';
comment on column comms.activity.due_on is 'Day it is due; defaults to today plus the type''s default delay. Planned and past due = overdue.';
comment on column comms.activity.owner_id is 'User who has to do it.';
comment on column comms.activity.done_at is 'When it was marked done or cancelled; NULL while planned.';
comment on column comms.activity.feedback is 'What came out of it, given when it is done (or the reason when cancelled); also logged on the row''s thread.';
comment on column comms.activity.calendar_event_id is 'Meeting in the calendar this activity corresponds to; NULL = none.';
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
comment on column comms.calendar_event.name is 'Title of the meeting or time block.';
comment on column comms.calendar_event.description is 'Agenda or notes, shown in the invitation.';
comment on column comms.calendar_event.period is 'Start and end as a timestamp range; for an all-day event, midnight to midnight of the days covered.';
comment on column comms.calendar_event.all_day is 'Covers whole days: shown without times.';
comment on column comms.calendar_event.location is 'Where it takes place (room, address).';
comment on column comms.calendar_event.video_url is 'Link to the video call.';
comment on column comms.calendar_event.owner_id is 'Organiser: the user whose calendar it belongs to.';
comment on column comms.calendar_event.privacy is 'public = details visible to colleagues; private = others see only that the time is taken; confidential = visible to the owner and the attendees only.';
comment on column comms.calendar_event.availability is 'busy = the owner is unavailable during it; free = does not block the time (a reminder, a notice).';
comment on column comms.calendar_event.rrule is 'Recurrence rule in RFC 5545 form (FREQ=WEEKLY;BYDAY=MO), on the first occurrence; NULL = one-off.';
comment on column comms.calendar_event.recurrence_parent_id is 'For an occurrence changed or cancelled on its own, the recurring event it belongs to.';
comment on column comms.calendar_event.entity is 'Kind of row the event is about, as schema.table (a customer visit, an applicant interview); NULL = not attached.';
comment on column comms.calendar_event.entity_id is 'Row the event is about.';
comment on column comms.calendar_event.reminders is 'How long before the start each reminder is sent (1 day, 30 minutes); empty = none.';
comment on column comms.calendar_event.external_ids is 'Ids of the same event in the external calendars it is synchronised with, one per provider; empty object = none.';
comment on column comms.calendar_event.active is 'False = archived: kept, hidden from calendars.';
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
comment on column comms.calendar_attendee.event_id is 'Event the party is invited to.';
comment on column comms.calendar_attendee.party_id is 'The invitee: a user''s party or an external contact.';
comment on column comms.calendar_attendee.status is 'The answer: needs_action = not answered yet; accepted; tentative = maybe; declined.';
comment on column comms.calendar_attendee.access_token is 'Secret in the invitee''s link that lets them answer without signing in.';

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
comment on column comms.rating.entity is 'Kind of row rated, as schema.table (project.task, catalog.product, comms.channel for a live chat).';
comment on column comms.rating.entity_id is 'Row rated.';
comment on column comms.rating.party_id is 'Who gave the rating: the customer or reviewer.';
comment on column comms.rating.rated_party_id is 'Person being rated when the score is about someone (the user who did the task); NULL = the row itself.';
comment on column comms.rating.score is 'Satisfaction from 0 to 5 (stars), decimals allowed; NULL = asked, not answered yet.';
comment on column comms.rating.feedback is 'Free-text comment left with the score.';
comment on column comms.rating.access_token is 'Secret in the rating request link that lets the customer answer without signing in.';
comment on column comms.rating.answered_at is 'When the score was given; NULL = request sent, no answer yet. Only answered ratings count in a task''s average.';
comment on column comms.rating.is_published is 'Shown publicly: a product review counts and appears on the shop only when published.';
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
comment on column comms.chatbot_step.script is 'Name of the bot script the step belongs to; steps with the same script run in sequence order.';
comment on column comms.chatbot_step.sequence is 'Position of the step in its script: the lowest first.';
comment on column comms.chatbot_step.kind is 'text = the bot says message; question_selection = the visitor picks one of answers; question_email / question_phone = asks for an address or number; free_input = any text; forward_operator = hands the chat to a staff member; create_lead / create_ticket = turns the conversation into a CRM lead or a support ticket.';
comment on column comms.chatbot_step.message is 'What the bot says at this step.';
comment on column comms.chatbot_step.answers is 'For question_selection, the choices offered to the visitor (a list); empty for other kinds.';
comment on column comms.chatbot_step.only_if_answers is 'Run the step only when the visitor chose one of these answers at an earlier selection step; empty = always.';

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
