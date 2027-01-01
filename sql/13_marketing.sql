-- =====================================================================
-- SORlean · 13_marketing — mailing lists and mass mailings, tracked
-- links, events with tickets, registrations, talks, sponsors and booths.
-- (marketing.campaign is defined in 04_crm.sql.)
-- =====================================================================

create table marketing.contact (
  like core._base including all,
  name       text,
  email      citext,
  phone      text,
  company_name text,
  country_id bigint references core.country,
  party_id bigint references core.party on delete set null,
  bounce_count int not null default 0,
  company_id bigint references core.company default core.company_id(),
  check (email is not null or phone is not null)
);
comment on table marketing.contact is 'A newsletter contact (need not be a party), of one company: each company keeps its own audience.';
comment on column marketing.contact.company_id is 'Company whose audience the contact is (marketing.subscribe: the list''s company).';
comment on column marketing.contact.name is 'Full name of the person, as they subscribed.';
comment on column marketing.contact.email is 'E-mail address, unique within the company''s audience; e-mail mailings go here. Either email or phone is needed.';
comment on column marketing.contact.phone is 'Mobile number SMS mailings go to; either email or phone is needed.';
comment on column marketing.contact.company_name is 'Organisation the person works for, as text.';
comment on column marketing.contact.country_id is 'Country of the contact, for segmenting.';
comment on column marketing.contact.party_id is 'The party this contact is when they are also in the address book; NULL = newsletter-only.';
comment on column marketing.contact.bounce_count is 'Mailings to the contact that bounced; raised by a trigger on each bounce, and from 5 the contact is left out of mailings.';
create unique index contact_company_email on marketing.contact (company_id, email) nulls not distinct where email is not null;

create table marketing.mailing_list (
  like core._base including all,
  name       text not null,
  is_public  boolean not null default true,
  company_id bigint references core.company default core.company_id(),
  active     boolean not null default true
);
comment on table marketing.mailing_list is 'A list people subscribe to.';
comment on column marketing.mailing_list.company_id is 'Company whose list it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column marketing.mailing_list.name is 'Name of the list as shown to subscribers.';
comment on column marketing.mailing_list.is_public is 'Anyone may subscribe through marketing.subscribe; a private list is filled by marketing staff.';
comment on column marketing.mailing_list.active is 'False = closed: no new subscriptions.';

create table marketing.subscription (
  like core._base including all,
  list_id    bigint not null references marketing.mailing_list on delete cascade,
  contact_id bigint not null references marketing.contact on delete cascade,
  opted_out_at timestamptz,
  opt_out_reason text,
  unique (list_id, contact_id)
);
comment on table marketing.subscription is 'Membership of a contact in a mailing list; opted_out_at set = unsubscribed.';
comment on column marketing.subscription.list_id is 'The list subscribed to.';
comment on column marketing.subscription.contact_id is 'The subscribed contact.';
comment on column marketing.subscription.opted_out_at is 'When the contact unsubscribed; NULL = subscribed. Subscribing again clears it.';
comment on column marketing.subscription.opt_out_reason is 'Reason given when unsubscribing.';

create table marketing.mailing (
  like core._base including all,
  company_id bigint default core.company_id() references core.company,
  name       text not null,
  channel    text not null default 'email' check (channel in ('email','sms')),
  subject    text,
  preview    text,
  body       text not null default '',
  email_from text,
  reply_to   text,
  list_ids   bigint[] not null default '{}',
  target_entity text,
  target_filter jsonb,
  campaign_id bigint references marketing.campaign,
  source     text,
  medium     text,
  state      text not null default 'draft' check (state in ('draft','scheduled','sending','ab_testing','done','cancelled')),
  scheduled_at timestamptz,
  sent_at    timestamptz,
  owner_id   bigint default core.uid() references core.app_user,
  ab_test    jsonb,
  mail_server_id bigint references comms.mail_server
);
comment on table marketing.mailing is 'A mass e-mail or SMS sent to mailing lists (list_ids) or to rows of an entity matching a filter.';
comment on column marketing.mailing.state is '[action-only] draft -> scheduled -> sending -> done (A/B tests pause in ab_testing until marketing.mailing_send_winner), or cancelled. Use marketing.mailing_send.';
comment on column marketing.mailing.ab_test is 'A/B subject test: {"subject_b": "...", "percent": 20} sends subject and subject_b to percent/2 of the recipients each; marketing.mailing_send_winner mails the rest with the better opener.';
comment on column marketing.mailing.company_id is 'Company sending the mailing (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column marketing.mailing.name is 'Internal title of the mailing.';
comment on column marketing.mailing.channel is 'email = e-mail to the contacts'' addresses (needs a subject); sms = text message to their phones.';
comment on column marketing.mailing.subject is 'Subject line, required for e-mail; in an A/B test, the subject of variant a.';
comment on column marketing.mailing.preview is 'Preheader: the text inboxes show after the subject.';
comment on column marketing.mailing.body is 'Content, HTML for e-mail or plain text for SMS; the same for every recipient.';
comment on column marketing.mailing.email_from is 'From address of the e-mail, recorded as the message''s author e-mail.';
comment on column marketing.mailing.reply_to is 'Reply-To address put on the e-mail.';
comment on column marketing.mailing.list_ids is 'Mailing lists whose subscribed contacts receive it; opted-out, blocklisted and bounced-out addresses are skipped and addresses de-duplicated.';
comment on column marketing.mailing.target_entity is 'Audience taken from rows of this table besides the lists; core.party is supported (active parties with an address). NULL = lists only.';
comment on column marketing.mailing.target_filter is 'Narrows target_entity: a JSON object the row must contain ({"kind": "company"}); NULL = every row.';
comment on column marketing.mailing.campaign_id is 'Campaign the mailing belongs to, for attribution.';
comment on column marketing.mailing.source is 'Traffic source attributed to the mailing (core.lookup code, scope marketing.source).';
comment on column marketing.mailing.medium is 'Traffic medium attributed to the mailing (core.lookup code, scope marketing.medium).';
comment on column marketing.mailing.scheduled_at is 'When to send: marketing.mailing_send queues the deliveries for that time (state scheduled); NULL = at once.';
comment on column marketing.mailing.sent_at is 'When it went, or is due to go, out; set by marketing.mailing_send.';
comment on column marketing.mailing.owner_id is 'User responsible for the mailing.';
comment on column marketing.mailing.mail_server_id is 'Outgoing mail server the deliveries go through, with the mailing''s email_from as the sender; NULL, or a server without secret_variable = the installation''s own account.';

create table marketing.mailing_delivery (
  like core._base including all,
  mailing_id bigint not null references marketing.mailing on delete cascade,
  contact_id bigint references marketing.contact on delete set null,
  party_id bigint references core.party on delete set null,
  address    text not null,
  delivery_id bigint references comms.delivery on delete set null,
  status     text not null default 'outgoing' check (status in ('outgoing','sent','opened','clicked','replied','bounced','failed','cancelled')),
  sent_at    timestamptz,
  opened_at  timestamptz,
  clicked_at timestamptz,
  replied_at timestamptz,
  failure_reason text,
  variant    text check (variant in ('a','b')),
  unique (mailing_id, address)
);
comment on table marketing.mailing_delivery is 'Per-recipient outcome of a mailing: sent, opened, clicked, replied, bounced. variant marks which subject an A/B test recipient received.';
comment on column marketing.mailing_delivery.mailing_id is 'Mailing sent.';
comment on column marketing.mailing_delivery.contact_id is 'The newsletter contact addressed, when the recipient came from a list.';
comment on column marketing.mailing_delivery.party_id is 'The party addressed, when known (the contact''s party, or a targeted party).';
comment on column marketing.mailing_delivery.address is 'E-mail address or phone number sent to; one row per address and mailing.';
comment on column marketing.mailing_delivery.delivery_id is 'The queued transport delivery; NULL until queued (the rest of an A/B test waits for the winner).';
comment on column marketing.mailing_delivery.status is 'outgoing = queued; sent = accepted by the provider; opened; clicked = followed a tracked link; replied; bounced; failed; cancelled. Kept current by a trigger on the delivery and by tracked clicks.';
comment on column marketing.mailing_delivery.sent_at is 'When the provider accepted it; copied from the delivery.';
comment on column marketing.mailing_delivery.opened_at is 'First open: the delivery''s read time, or the first tracked click.';
comment on column marketing.mailing_delivery.clicked_at is 'First click on a tracked link of the mailing (marketing.track_click).';
comment on column marketing.mailing_delivery.replied_at is 'When the recipient answered the mailing.';
comment on column marketing.mailing_delivery.failure_reason is 'Why it bounced or failed, from the delivery.';
comment on column marketing.mailing_delivery.variant is 'A/B test sample: a = received subject, b = received subject_b; NULL = not in the sample (sent with the winner).';

create table marketing.link (
  like core._base including all,
  url        text not null,
  code       text not null unique default substr(encode(gen_random_bytes(6), 'base64'), 1, 7),
  title      text,
  campaign_id bigint references marketing.campaign,
  source     text,
  medium     text,
  mailing_id bigint references marketing.mailing on delete cascade,
  label      text
);
comment on table marketing.link is 'Shortened, tracked link carrying campaign/source/medium attribution.';
comment on column marketing.link.url is 'Destination the short link redirects to; utm_campaign, utm_source and utm_medium are appended from the attribution columns.';
comment on column marketing.link.code is 'Short code identifying the link in its public address; 7 random characters by default.';
comment on column marketing.link.title is 'Label for the people managing links.';
comment on column marketing.link.campaign_id is 'Campaign the clicks are attributed to; its name becomes utm_campaign.';
comment on column marketing.link.source is 'Traffic source (core.lookup code, scope marketing.source), passed as utm_source.';
comment on column marketing.link.medium is 'Traffic medium (core.lookup code, scope marketing.medium), passed as utm_medium.';
comment on column marketing.link.mailing_id is 'Mailing the link is used in; a click traced to a recipient marks them clicked.';
comment on column marketing.link.label is 'Short tag telling apart the links of one mailing or campaign (spring, li-blog).';

create table marketing.link_click (
  id        bigint generated always as identity primary key,
  link_id   bigint not null references marketing.link on delete cascade,
  clicked_at timestamptz not null default now(),
  trace_id  bigint references marketing.mailing_delivery on delete set null,
  ip        inet,
  country_id bigint references core.country
);
comment on table marketing.link_click is 'One click on a tracked link.';
comment on column marketing.link_click.link_id is 'Link that was clicked.';
comment on column marketing.link_click.clicked_at is 'When the click happened.';
comment on column marketing.link_click.trace_id is 'The mailing recipient who clicked, when the link carried their delivery id; NULL = anonymous click.';
comment on column marketing.link_click.ip is 'Address the click came from.';
comment on column marketing.link_click.country_id is 'Country the click came from, when known.';
create index on marketing.link_click (link_id);

-- events ---------------------------------------------------------------
create table marketing.event (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  kind       text,
  stage_id   bigint references core.stage,
  period     tstzrange not null,
  tz         text not null default 'UTC',
  venue_party_id bigint references core.party,
  is_online  boolean not null default false,
  organizer_id bigint references core.party,
  owner_id   bigint default core.uid() references core.app_user,
  max_seats  int,
  description text,
  questions  jsonb not null default '[]',
  reminders  jsonb not null default '[]',
  site_id    bigint references web.site,
  is_published boolean not null default false,
  campaign_id bigint references marketing.campaign,
  badge_template text,
  note       text,
  active     boolean not null default true
);
comment on table marketing.event is 'A conference, training, webinar or other gathering. max_seats NULL = unlimited. questions = [{key, title, kind, options, once_per_order}] asked at registration; reminders = [{offset, unit, when(after_registration|before_event|after_event), template_code}].';
comment on column marketing.event.company_id is 'Company organising the event (default: the request''s company).';
comment on column marketing.event.name is 'Title of the event.';
comment on column marketing.event.kind is 'Free label of the type of event (seminar, webinar, reception, training).';
comment on column marketing.event.stage_id is 'Where the event stands in the events pipeline (core.stage with scope marketing.event: new, booked, announced, ended).';
comment on column marketing.event.period is 'Start and end of the event as a timestamp range; before_event and after_event reminders count from its bounds.';
comment on column marketing.event.tz is 'IANA time zone the event is held in (Europe/Brussels), for showing its times locally.';
comment on column marketing.event.venue_party_id is 'Venue, as a party with an address; NULL for an online event.';
comment on column marketing.event.is_online is 'Held online (a webinar): no venue.';
comment on column marketing.event.organizer_id is 'Party presented as organiser: the company''s own party, or a partner.';
comment on column marketing.event.owner_id is 'User responsible for the event.';
comment on column marketing.event.max_seats is 'Seats for the whole event across tickets; NULL = unlimited. Registering is refused once draft, confirmed and attended registrations fill it.';
comment on column marketing.event.description is 'Programme and presentation shown on the event page.';
comment on column marketing.event.questions is 'Questions asked at registration, a list of {key, title, kind, options, once_per_order}; answers land in event_registration.answers under key.';
comment on column marketing.event.reminders is 'Reminder plan, a list of {offset, unit (hour|day), when (before_event|after_event|after_registration), template_code}; the daily job sends each once per confirmed registration.';
comment on column marketing.event.site_id is 'Website the event is published on.';
comment on column marketing.event.is_published is 'Visible on the website and open to registration.';
comment on column marketing.event.campaign_id is 'Campaign the event belongs to, for attribution.';
comment on column marketing.event.badge_template is 'Key of the badge layout printed for attendees (badge-a6); NULL = no badges.';
comment on column marketing.event.note is 'Internal notes for the organising team, not published.';
comment on column marketing.event.active is 'False = archived: kept with its registrations, hidden from lists and from the reminder job.';

create table marketing.event_ticket (
  like core._base including all,
  event_id   bigint not null references marketing.event on delete cascade,
  name       text not null,
  description text,
  variant_id bigint references catalog.variant,
  price      numeric not null default 0,
  max_seats  int,
  sales_period tstzrange not null default '(,)',
  sequence   int not null default 10
);
comment on table marketing.event_ticket is 'Ticket type of an event with its price, quota and sales window. variant_id is the product sold.';
comment on column marketing.event_ticket.event_id is 'Event the ticket admits to.';
comment on column marketing.event_ticket.name is 'Ticket type (Standard, VIP, Free seat).';
comment on column marketing.event_ticket.description is 'What the ticket includes, shown when choosing.';
comment on column marketing.event_ticket.variant_id is 'Product sold for this ticket; confirming an order line of it registers one attendee per unit. NULL = not sold through orders.';
comment on column marketing.event_ticket.price is 'Price of the ticket, 0 = free.';
comment on column marketing.event_ticket.max_seats is 'Seats of this type; NULL = limited only by the event''s max_seats.';
comment on column marketing.event_ticket.sales_period is 'When the ticket can be bought; outside it the public is refused, marketing staff may still register someone. Default: always.';
comment on column marketing.event_ticket.sequence is 'Order of the ticket types when choosing: the lowest first.';

create table marketing.event_registration (
  like core._base including all,
  event_id   bigint not null references marketing.event on delete cascade,
  ticket_id  bigint references marketing.event_ticket,
  party_id bigint references core.party,
  name       text,
  email      citext,
  phone      text,
  company_name text,
  state      text not null default 'confirmed' check (state in ('draft','confirmed','attended','cancelled')),
  barcode    text not null unique default lpad((floor(random() * 1e12))::bigint::text, 12, '0'),
  answers    jsonb not null default '{}',
  sales_order_line_id bigint references sales.sales_order_line on delete set null,
  attended_at timestamptz,
  campaign_id bigint references marketing.campaign,
  source     text,
  medium     text,
  visitor_id bigint references web.visitor on delete set null
);
comment on table marketing.event_registration is 'An attendee''s registration (one per seat). draft = awaiting payment.';
comment on column marketing.event_registration.state is '[action-only] draft -> confirmed -> attended, or cancelled. Use marketing.registration_set_state / registration_check_in.';
comment on column marketing.event_registration.event_id is 'Event registered for.';
comment on column marketing.event_registration.ticket_id is 'Ticket type taken; NULL = registration without a ticket type.';
comment on column marketing.event_registration.party_id is 'The attendee as a party, when known; name, email and phone are filled from it when empty.';
comment on column marketing.event_registration.name is 'Attendee''s name; filled from the party when empty.';
comment on column marketing.event_registration.email is 'Attendee''s e-mail, where confirmations and reminders go; filled from the party when empty.';
comment on column marketing.event_registration.phone is 'Attendee''s phone; filled from the party when empty.';
comment on column marketing.event_registration.company_name is 'Organisation the attendee represents, as text.';
comment on column marketing.event_registration.barcode is '12-digit code printed on the badge, generated; scanning it checks the attendee in (marketing.registration_check_in).';
comment on column marketing.event_registration.answers is 'Answers to the event''s registration questions, keyed by question key; unpivoted by marketing.registration_answer.';
comment on column marketing.event_registration.sales_order_line_id is 'Order line the ticket was bought on; confirming the order creates and confirms the registrations of its lines.';
comment on column marketing.event_registration.attended_at is 'When the attendee was checked in; set with state attended.';
comment on column marketing.event_registration.campaign_id is 'Campaign the registration is attributed to; copied from the order for ticket sales.';
comment on column marketing.event_registration.source is 'Where the attendee came from (core.lookup code, scope marketing.source); copied from the order for ticket sales.';
comment on column marketing.event_registration.medium is 'How the attendee came (core.lookup code, scope marketing.medium); copied from the order for ticket sales.';
comment on column marketing.event_registration.visitor_id is 'Website visitor who registered, linking their page views to the registration.';
create index on marketing.event_registration (event_id, state);

create table marketing.event_track (
  like core._base including all,
  event_id   bigint not null references marketing.event on delete cascade,
  name       text not null,
  description text,
  speaker_party_id bigint references core.party,
  speaker_name text,
  speaker_bio text,
  period     tstzrange,
  location   text,
  stage_id   bigint references core.stage,
  is_published boolean not null default false,
  video_url  text,
  quiz       jsonb not null default '[]'
);
comment on table marketing.event_track is 'A talk / session in an event agenda (also used for speaker proposals moving through stages).';
comment on column marketing.event_track.event_id is 'Event the talk belongs to.';
comment on column marketing.event_track.name is 'Title of the talk or session.';
comment on column marketing.event_track.description is 'Abstract shown in the agenda.';
comment on column marketing.event_track.speaker_party_id is 'Speaker as a party, when known.';
comment on column marketing.event_track.speaker_name is 'Speaker''s name as printed, for a speaker who is not a party.';
comment on column marketing.event_track.speaker_bio is 'Short biography of the speaker for the agenda.';
comment on column marketing.event_track.period is 'Start and end of the talk; NULL = not scheduled yet (a proposal).';
comment on column marketing.event_track.location is 'Room or stage within the venue.';
comment on column marketing.event_track.stage_id is 'Where a speaker proposal stands (core.stage with scope marketing.event_track); NULL = not tracked.';
comment on column marketing.event_track.is_published is 'Shown in the public agenda.';
comment on column marketing.event_track.video_url is 'Recording or stream of the talk.';
comment on column marketing.event_track.quiz is 'Quiz attendees can take about the talk (a list of questions with their answers); empty = none.';

create table marketing.event_sponsor (
  like core._base including all,
  event_id   bigint not null references marketing.event on delete cascade,
  party_id bigint not null references core.party,
  level      text,
  url        text,
  is_exhibitor boolean not null default false,
  exhibitor  jsonb not null default '{}',
  sequence   int not null default 10
);
comment on table marketing.event_sponsor is 'Sponsor or exhibitor of an event (level = gold/silver/...; exhibitor = online showroom details).';
comment on column marketing.event_sponsor.event_id is 'Event sponsored.';
comment on column marketing.event_sponsor.party_id is 'The sponsoring organisation.';
comment on column marketing.event_sponsor.level is 'Sponsorship tier (gold, silver, bronze ...), free text, for grouping on the event page.';
comment on column marketing.event_sponsor.url is 'Sponsor''s website, linked from their logo.';
comment on column marketing.event_sponsor.is_exhibitor is 'Also has a stand at the event; exhibitor holds the showroom details.';
comment on column marketing.event_sponsor.exhibitor is 'Online showroom details of an exhibitor; empty object = none.';
comment on column marketing.event_sponsor.sequence is 'Display order on the event page: the lowest first.';

create table marketing.event_booth (
  like core._base including all,
  event_id   bigint not null references marketing.event on delete cascade,
  name       text not null,
  category   text,
  variant_id bigint references catalog.variant,
  price      numeric not null default 0,
  party_id bigint references core.party,
  sales_order_line_id bigint references sales.sales_order_line on delete set null,
  state      text not null default 'available' check (state in ('available','reserved','rented'))
);
comment on table marketing.event_booth is 'Exhibition booth of an event that can be rented.';
comment on column marketing.event_booth.event_id is 'Event the booth is at.';
comment on column marketing.event_booth.name is 'Booth number or name on the floor plan (Booth A1).';
comment on column marketing.event_booth.category is 'Booth class (Premium, Standard), free text.';
comment on column marketing.event_booth.variant_id is 'Product sold when the booth is rented; an order line of it naming the booth rents it.';
comment on column marketing.event_booth.price is 'Rental price of the booth as shown to exhibitors.';
comment on column marketing.event_booth.party_id is 'Exhibitor renting it (the account holder), set when the order is confirmed; NULL while available.';
comment on column marketing.event_booth.sales_order_line_id is 'Order line the rental was sold on; set when the order is confirmed.';
comment on column marketing.event_booth.state is 'available = free; reserved = held for an exhibitor; rented = sold, set when the sales order is confirmed.';

alter table sales.sales_order_line
  add column event_ticket_id bigint references marketing.event_ticket,
  add column event_booth_id  bigint references marketing.event_booth;
comment on column sales.sales_order_line.event_ticket_id is 'Event ticket sold by this line; confirming the order registers one attendee per unit.';
comment on column sales.sales_order_line.event_booth_id is 'Event booth rented through this line; confirming the order books the booth for the customer.';

-- =====================================================================
create function marketing.subscribe(p_list_id bigint, p_email text, p_name text default null) returns bigint
language plpgsql security definer set search_path = marketing, core, pg_temp as $$
declare v_contact bigint; v_id bigint; v_company bigint;
begin
  if p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform core.fail('email_invalid', 'not a valid e-mail address'); end if;
  select company_id into v_company from marketing.mailing_list where id = p_list_id and active and (is_public or core.perm_scope('marketing', 'write') is not null);
  if not found then
    perform core.fail('not_found', 'mailing list not found');
  end if;
  -- the contact of the list's company: each company keeps its own audience
  insert into marketing.contact (email, name, company_id) values (p_email, p_name, v_company)
  on conflict (company_id, email) where email is not null do update set name = coalesce(marketing.contact.name, excluded.name) returning id into v_contact;
  insert into marketing.subscription (list_id, contact_id) values (p_list_id, v_contact)
  on conflict (list_id, contact_id) do update set opted_out_at = null, opt_out_reason = null returning id into v_id;
  return v_id;
end $$;
comment on function marketing.subscribe(bigint, text, text) is '@action Subscribe an e-mail address to a public mailing list (re-subscribes if previously opted out). Returns the subscription id.';

create function marketing.unsubscribe(p_email text, p_list_id bigint default null, p_reason text default null) returns int
language plpgsql security definer set search_path = marketing, comms, core, pg_temp as $$
declare n int;
begin
  -- one's own address, or marketing staff: anyone else's subscriptions are not a caller's to close
  if p_email is distinct from (select p.email from core.party p where p.id = core.my_party_id()) then perform core.require('marketing', 'write'); end if;
  -- staff close the subscriptions of their own companies' audiences; the person themselves, all of theirs
  update marketing.subscription s set opted_out_at = now(), opt_out_reason = p_reason
    from marketing.contact c where c.id = s.contact_id and c.email = p_email and s.opted_out_at is null and (p_list_id is null or s.list_id = p_list_id)
     and (p_email is not distinct from (select p.email from core.party p where p.id = core.my_party_id()) or core.is_maintenance()
          or c.company_id is null or c.company_id = any(core.company_ids()));
  get diagnostics n = row_count;
  if p_list_id is null then
    insert into comms.blocklist (channel, address, reason) values ('email', p_email, coalesce(p_reason, 'unsubscribed')) on conflict do nothing;
  end if;
  return n;
end $$;
comment on function marketing.unsubscribe(text, bigint, text) is '@action Unsubscribe an address from one list, or from everything (also adds it to the global blocklist). Returns the number of subscriptions closed.';

create function marketing.mailing_send(p_mailing_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare m marketing.mailing; v_msg bigint; n int;
begin
  perform core.require_row('marketing.mailing', p_mailing_id, 'write');
  select * into m from marketing.mailing where id = p_mailing_id for update;
  if m.state not in ('draft','scheduled') then perform core.fail('mailing_state', format('mailing is %s', m.state)); end if;
  if m.channel = 'email' and coalesce(m.subject, '') = '' then perform core.fail('subject_required', 'an e-mail needs a subject'); end if;
  insert into comms.message (entity, entity_id, kind, subject, body, author_email, company_id)
  values ('marketing.mailing', m.id, case m.channel when 'sms' then 'sms' else 'email_out' end, m.subject, m.body, m.email_from, m.company_id)
  returning id into v_msg;
  -- recipients: subscribed, not blocklisted, one row per address
  insert into marketing.mailing_delivery (mailing_id, contact_id, party_id, address)
  select distinct on (addr) m.id, c.id, c.party_id, addr
    from marketing.subscription s join marketing.contact c on c.id = s.contact_id
    cross join lateral (select case m.channel when 'sms' then c.phone else c.email::text end as addr) a
   where s.list_id = any(m.list_ids) and s.opted_out_at is null and addr is not null and c.bounce_count < 5
     and not exists (select 1 from comms.blocklist b where b.channel = m.channel and b.address = addr)
   order by addr, c.id
  on conflict (mailing_id, address) do nothing;
  if m.target_entity = 'core.party' then
    insert into marketing.mailing_delivery (mailing_id, party_id, address)
    select distinct on (addr) m.id, p.id, addr
      from core.party p cross join lateral (select case m.channel when 'sms' then p.phone else p.email::text end as addr) a
     where p.active and addr is not null
       and (m.target_filter is null or to_jsonb(p) @> m.target_filter)
       and not exists (select 1 from comms.blocklist b where b.channel = m.channel and b.address = addr)
     order by addr, p.id
    on conflict (mailing_id, address) do nothing;
  end if;
  -- A/B test: draw the sample now, so only the sample is queued and the rest waits for the winner
  if (m.ab_test ->> 'subject_b') is not null then
    update marketing.mailing_delivery t set variant = s.variant
      from (select id, case when row_number() over (order by random()) % 2 = 0 then 'a' else 'b' end as variant
              from marketing.mailing_delivery
             where mailing_id = m.id and delivery_id is null
             order by random()
             limit ceil((select count(*) from marketing.mailing_delivery where mailing_id = m.id and delivery_id is null)
                        * least(greatest(coalesce((m.ab_test ->> 'percent')::numeric, 20), 2), 100) / 100.0)) s
     where t.id = s.id;
    insert into comms.message (entity, entity_id, kind, subject, body, author_email, company_id)
    values ('marketing.mailing', m.id, case m.channel when 'sms' then 'sms' else 'email_out' end, m.ab_test ->> 'subject_b', m.body, m.email_from, m.company_id);
  end if;
  with d as (
    insert into comms.delivery (message_id, channel, party_id, address, scheduled_at, server_id)
    select case when t.variant = 'b' then (select max(id) from comms.message where entity = 'marketing.mailing' and entity_id = m.id) else v_msg end,
           m.channel, t.party_id, t.address, coalesce(m.scheduled_at, now()), m.mail_server_id
      from marketing.mailing_delivery t where t.mailing_id = m.id and t.delivery_id is null
       and ((m.ab_test ->> 'subject_b') is null or t.variant is not null)
    returning id, address)
  update marketing.mailing_delivery t set delivery_id = d.id from d where t.mailing_id = m.id and t.address = d.address;
  get diagnostics n = row_count;
  if n = 0 then perform core.fail('no_recipients', 'no recipient matches this mailing'); end if;
  update marketing.mailing set state = case when (m.ab_test ->> 'subject_b') is not null then 'ab_testing'
                                            when m.scheduled_at > now() then 'scheduled' else 'sending' end,
         sent_at = coalesce(m.scheduled_at, now()) where id = m.id;
  return n;
end $$;
comment on function marketing.mailing_send(bigint) is '@action Queue a mailing: resolves recipients (subscribed and not blocklisted, de-duplicated by address) and creates one delivery per recipient for the send workers, at scheduled_at or now. With ab_test set, only the sample is queued (half subject, half subject_b) and the mailing waits in ab_testing for marketing.mailing_send_winner. Returns the number of recipients queued. [when state in (draft, scheduled)]';

create function marketing.mailing_send_winner(p_mailing_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare m marketing.mailing; v_a numeric; v_b numeric; v_winner text; v_subject text; v_msg bigint; n int;
begin
  perform core.require_row('marketing.mailing', p_mailing_id, 'write');
  select * into m from marketing.mailing where id = p_mailing_id for update;
  if m.state <> 'ab_testing' then perform core.fail('mailing_state', format('mailing is %s, not ab_testing', m.state)); end if;
  select avg(case when status in ('opened','clicked','replied') then 1.0 else 0 end) filter (where variant = 'a'),
         avg(case when status in ('opened','clicked','replied') then 1.0 else 0 end) filter (where variant = 'b')
    into v_a, v_b from marketing.mailing_delivery where mailing_id = m.id and variant is not null;
  v_winner := case when coalesce(v_b, 0) > coalesce(v_a, 0) then 'b' else 'a' end;
  v_subject := case v_winner when 'b' then m.ab_test ->> 'subject_b' else m.subject end;
  insert into comms.message (entity, entity_id, kind, subject, body, author_email, company_id)
  values ('marketing.mailing', m.id, case m.channel when 'sms' then 'sms' else 'email_out' end, v_subject, m.body, m.email_from, m.company_id)
  returning id into v_msg;
  with d as (
    insert into comms.delivery (message_id, channel, party_id, address, scheduled_at, server_id)
    select v_msg, m.channel, t.party_id, t.address, now(), m.mail_server_id
      from marketing.mailing_delivery t where t.mailing_id = m.id and t.delivery_id is null
    returning id, address)
  update marketing.mailing_delivery t set delivery_id = d.id, variant = null from d where t.mailing_id = m.id and t.address = d.address;
  get diagnostics n = row_count;
  update marketing.mailing set state = 'sending', ab_test = m.ab_test || jsonb_build_object('winner', v_winner, 'open_rate_a', round(coalesce(v_a, 0) * 100, 1), 'open_rate_b', round(coalesce(v_b, 0) * 100, 1)) where id = m.id;
  perform core.emit('marketing.mailing.winner_sent', 'marketing.mailing', m.id, jsonb_build_object('winner', v_winner, 'recipients', n));
  return jsonb_build_object('winner', v_winner, 'open_rate_a', round(coalesce(v_a, 0) * 100, 1), 'open_rate_b', round(coalesce(v_b, 0) * 100, 1), 'recipients', n);
end $$;
comment on function marketing.mailing_send_winner(bigint) is '@action Close an A/B test: compares the open rates of the two subjects and queues the rest of the recipients with the better one. Returns {winner, open_rate_a, open_rate_b, recipients}. [when state in (ab_testing)]';

create function marketing.mailing_test(p_mailing_id bigint, p_address text) returns bigint language plpgsql as $$
declare m marketing.mailing; v_msg bigint; v_id bigint;
begin
  perform core.require_row('marketing.mailing', p_mailing_id, 'write');
  select * into m from marketing.mailing where id = p_mailing_id;
  if p_address !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform core.fail('email_invalid', 'not a valid e-mail address', null, 'address'); end if;
  insert into comms.message (entity, entity_id, kind, subject, body, author_email, company_id)
  values ('marketing.mailing', m.id, 'email_out', '[test] ' || coalesce(m.subject, m.name), m.body, m.email_from, m.company_id)
  returning id into v_msg;
  insert into comms.delivery (message_id, channel, address, scheduled_at, server_id)
  values (v_msg, m.channel, p_address, now(), m.mail_server_id) returning id into v_id;
  return v_id;
end $$;
comment on function marketing.mailing_test(bigint, text) is '@action Queue one proof of the mailing to a single address (subject prefixed with [test]; recipients and state untouched), so the rendering can be checked before sending.';

create function marketing.on_delivery() returns trigger language plpgsql as $$
begin
  update marketing.mailing_delivery t set
         status = case new.state when 'sent' then 'sent' when 'delivered' then 'sent' when 'read' then 'opened' when 'bounced' then 'bounced'
                                 when 'failed' then 'failed' when 'cancelled' then 'cancelled' else t.status end,
         sent_at = coalesce(t.sent_at, new.sent_at), opened_at = coalesce(t.opened_at, new.read_at), failure_reason = new.failure_reason
   where t.delivery_id = new.id and t.status not in ('clicked','replied');
  if new.state = 'bounced' then
    update marketing.contact c set bounce_count = bounce_count + 1 from marketing.mailing_delivery t where t.delivery_id = new.id and c.id = t.contact_id;
  end if;
  return null;
end $$;
create trigger marketing_on_delivery after update of state on comms.delivery for each row execute function marketing.on_delivery();

create function marketing.track_click(p_code text, p_trace_id bigint default null, p_ip inet default null) returns text
language plpgsql security definer set search_path = marketing, core, pg_temp as $$
declare l marketing.link;
begin
  select * into l from marketing.link where code = p_code;
  if not found then perform core.fail('not_found', 'unknown link'); end if;
  insert into marketing.link_click (link_id, trace_id, ip) values (l.id, p_trace_id, p_ip);
  update marketing.mailing_delivery set status = 'clicked', clicked_at = coalesce(clicked_at, now()), opened_at = coalesce(opened_at, now()) where id = p_trace_id;
  return l.url || case when l.campaign_id is null and l.source is null and l.medium is null then ''
                       else case when position('?' in l.url) > 0 then '&' else '?' end
                            || concat_ws('&', 'utm_campaign=' || (select replace(name, ' ', '+') from marketing.campaign where id = l.campaign_id),
                                              'utm_source=' || l.source, 'utm_medium=' || l.medium) end;
end $$;
comment on function marketing.track_click(text, bigint, inet) is '@action Record a click on a tracked short link and return the destination URL with its UTM parameters (called by the redirect endpoint).';

create view marketing.mailing_stats with (security_invoker = true) as
  select m.id as mailing_id, m.name, m.state, m.sent_at, m.campaign_id,
         count(t.id) as recipients,
         count(*) filter (where t.status in ('sent','opened','clicked','replied')) as delivered,
         count(*) filter (where t.status in ('opened','clicked','replied')) as opened,
         count(*) filter (where t.status in ('clicked')) + count(*) filter (where t.clicked_at is not null and t.status = 'replied') as clicked,
         count(*) filter (where t.status = 'replied') as replied,
         count(*) filter (where t.status = 'bounced') as bounced,
         round(100.0 * count(*) filter (where t.status in ('opened','clicked','replied')) / nullif(count(*) filter (where t.status in ('sent','opened','clicked','replied')), 0), 1) as open_rate
    from marketing.mailing m left join marketing.mailing_delivery t on t.mailing_id = m.id group by m.id;
comment on view marketing.mailing_stats is 'Delivery, open, click, reply and bounce counts per mailing.';

-- events ---------------------------------------------------------------
create function marketing.seats_available(p_event_id bigint, p_ticket_id bigint default null) returns int language sql stable as $$
  select least(
    coalesce((select e.max_seats - (select count(*) from marketing.event_registration r where r.event_id = e.id and r.state in ('draft','confirmed','attended'))
                from marketing.event e where e.id = p_event_id), 2147483647),
    coalesce((select t.max_seats - (select count(*) from marketing.event_registration r where r.ticket_id = t.id and r.state in ('draft','confirmed','attended'))
                from marketing.event_ticket t where t.id = p_ticket_id), 2147483647))::int
$$;
comment on function marketing.seats_available(bigint, bigint) is '@action Seats still available for an event (and for one ticket type, when given); 2147483647 means unlimited. Read-only.';

create function marketing.registration_before() returns trigger language plpgsql as $$
begin
  perform 1 from marketing.event where id = new.event_id for update;  -- serialise seat allocation per event
  if marketing.seats_available(new.event_id, new.ticket_id) <= 0 then
    perform core.fail('event_full', 'no seats left for this event or ticket');
  end if;
  if new.ticket_id is not null and not exists (select 1 from marketing.event_ticket where id = new.ticket_id and event_id = new.event_id and sales_period @> now())
     and core.perm_scope('marketing', 'write') is null and not core.is_maintenance() then
    perform core.fail('ticket_not_on_sale', 'this ticket is not on sale');
  end if;
  if new.party_id is not null then
    select coalesce(new.name, p.name), coalesce(new.email, p.email), coalesce(new.phone, p.phone) into new.name, new.email, new.phone from core.party p where p.id = new.party_id;
  end if;
  return new;
end $$;
create trigger registration_before before insert on marketing.event_registration for each row execute function marketing.registration_before();

create domain marketing.registration_target_state as text check (value in ('draft', 'confirmed', 'attended', 'cancelled'));
comment on domain marketing.registration_target_state is 'The states a registration can be moved to by marketing.registration_set_state.';

create function marketing.registration_set_state(p_registration_id bigint, p_state marketing.registration_target_state) returns void language plpgsql set app.action = 'on' as $$
declare r marketing.event_registration;
begin
  select * into r from marketing.event_registration where id = p_registration_id for update;
  if not found then perform core.fail('not_found', 'registration not found'); end if;
  if r.party_id is distinct from core.my_party_id() or p_state <> 'cancelled' then perform core.require('marketing', 'write'); end if;
  if (r.state, p_state) not in (('draft','confirmed'),('confirmed','attended'),('draft','cancelled'),('confirmed','cancelled'),('cancelled','draft'),('attended','confirmed')) then
    perform core.fail('registration_transition', format('cannot go from %s to %s', r.state, p_state));
  end if;
  update marketing.event_registration set state = p_state, attended_at = case when p_state = 'attended' then now() end where id = r.id;
  perform core.emit('marketing.event_registration.' || p_state, 'marketing.event_registration', r.id, jsonb_build_object('event_id', r.event_id));
end $$;
comment on function marketing.registration_set_state(bigint, marketing.registration_target_state) is '@action Change a registration''s state: confirmed, attended, cancelled (attendees may cancel their own), or back to draft.';

create function marketing.registration_check_in(p_barcode text, p_event_id bigint default null) returns jsonb language plpgsql set app.action = 'on' as $$
declare r marketing.event_registration;
begin
  perform core.require('marketing', 'write');
  select * into r from marketing.event_registration where barcode = p_barcode and (p_event_id is null or event_id = p_event_id) for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if r.state = 'attended' then return jsonb_build_object('status', 'already_checked_in', 'registration_id', r.id, 'name', r.name, 'attended_at', r.attended_at); end if;
  if r.state <> 'confirmed' then return jsonb_build_object('status', r.state, 'registration_id', r.id, 'name', r.name); end if;
  update marketing.event_registration set state = 'attended', attended_at = now() where id = r.id;
  return jsonb_build_object('status', 'checked_in', 'registration_id', r.id, 'name', r.name);
end $$;
comment on function marketing.registration_check_in(text, bigint) is '@action Check an attendee in by scanning their badge barcode. Returns {status: checked_in | already_checked_in | not_found | draft | cancelled, registration_id, name}.';

create function marketing.on_sale_confirmed(p_order_id bigint, p_payload jsonb) returns void language plpgsql set app.action = 'on' as $$
declare o sales.sales_order; l record; i int;
begin
  select * into o from sales.sales_order where id = p_order_id;
  for l in select sl.*, t.event_id from sales.sales_order_line sl join marketing.event_ticket t on t.id = sl.event_ticket_id where sl.order_id = o.id loop
    update marketing.event_registration set state = 'confirmed' where sales_order_line_id = l.id and state = 'draft';
    for i in 1 .. greatest(l.quantity::int - (select count(*) from marketing.event_registration where sales_order_line_id = l.id and state <> 'cancelled')::int, 0) loop
      insert into marketing.event_registration (event_id, ticket_id, party_id, sales_order_line_id, campaign_id, source, medium)
      values (l.event_id, l.event_ticket_id, o.party_id, l.id, o.campaign_id, o.source, o.medium);
    end loop;
  end loop;
  update marketing.event_booth b set state = 'rented', party_id = core.account_holder(o.party_id), sales_order_line_id = sl.id
    from sales.sales_order_line sl where sl.order_id = o.id and sl.event_booth_id = b.id;
  -- paid courses bought on the order give access
  insert into web.enrollment (course_id, party_id, sales_order_line_id)
  select c.id, o.party_id, sl.id from sales.sales_order_line sl join catalog.variant v on v.id = sl.variant_id
    join web.course c on c.product_id = v.product_id where sl.order_id = o.id
  on conflict (course_id, party_id) do nothing;
end $$;
insert into core.hook (topic, handler) values ('sales.sales_order.confirmed', 'marketing.on_sale_confirmed');

create table marketing.event_reminder_sent (
  registration_id bigint not null references marketing.event_registration on delete cascade,
  reminder_key    text not null,
  sent_at         timestamptz not null default now(),
  primary key (registration_id, reminder_key)
);
comment on table marketing.event_reminder_sent is 'Which configured reminder each registration already received, so the daily job never sends one twice.';
comment on column marketing.event_reminder_sent.registration_id is 'Registration the reminder went to.';
comment on column marketing.event_reminder_sent.reminder_key is 'Which reminder of the event''s plan, as when:offset+unit (before_event:24hour).';
comment on column marketing.event_reminder_sent.sent_at is 'When it was queued.';

create function marketing.event_remind() returns int language plpgsql set app.action = 'on' as $$
declare n int := 0; r record;
begin
  perform core.require('marketing', 'write');
  -- event.reminders = [{offset, unit(hour|day), when(before_event|after_event|after_registration), template_code}]
  for r in
    select g.id as registration_id, rem ->> 'template_code' as template_code,
           (rem ->> 'when') || ':' || (rem ->> 'offset') || (rem ->> 'unit') as rem_key
      from marketing.event e
      cross join lateral jsonb_array_elements(e.reminders) rem
      join marketing.event_registration g on g.event_id = e.id and g.state = 'confirmed'
     where e.active and jsonb_array_length(e.reminders) > 0
       and exists (select 1 from comms.template t where t.code = rem ->> 'template_code')
       and case rem ->> 'when'
             when 'before_event'       then now() >= lower(e.period) - make_interval(hours => (rem ->> 'offset')::int * case rem ->> 'unit' when 'day' then 24 else 1 end) and now() < lower(e.period)
             when 'after_event'        then now() >= upper(e.period) + make_interval(hours => (rem ->> 'offset')::int * case rem ->> 'unit' when 'day' then 24 else 1 end)
             when 'after_registration' then now() >= g.created_at + make_interval(hours => (rem ->> 'offset')::int * case rem ->> 'unit' when 'day' then 24 else 1 end)
             else false end
       and not exists (select 1 from marketing.event_reminder_sent es
                        where es.registration_id = g.id and es.reminder_key = (rem ->> 'when') || ':' || (rem ->> 'offset') || (rem ->> 'unit'))
  loop
    begin
      perform core.trust_begin(); perform comms.send_template(r.template_code, r.registration_id); perform core.trust_end();
      insert into marketing.event_reminder_sent (registration_id, reminder_key) values (r.registration_id, r.rem_key) on conflict do nothing;
      n := n + 1;
    exception when others then null;   -- one bad registration (no address ...) never blocks the batch
    end;
  end loop;
  return n;
end $$;
comment on function marketing.event_remind() is '@action Send the due event reminders configured on each event (before or after the event, or after registering), each at most once per registration, through their comms templates. Registered as a daily job. Returns the number queued.';
insert into core.job (name, command, schedule) values ('marketing.event_remind', 'select marketing.event_remind()', '1 day');

create view marketing.registration_answer with (security_invoker = true) as
  select r.id as registration_id, r.event_id, r.party_id, r.name, q ->> 'key' as question_key, q ->> 'title' as question,
         r.answers -> (q ->> 'key') as answer
    from marketing.event_registration r
    join marketing.event e on e.id = r.event_id
    cross join lateral jsonb_array_elements(e.questions) q
   where r.answers ? (q ->> 'key');
comment on view marketing.registration_answer is 'Registration answers unpivoted to one row per registration and question, for analysis (the questions live on the event, the answers on the registration).';

create view marketing.event_stats with (security_invoker = true) as
  select e.id as event_id, e.name, e.company_id, lower(e.period) as starts_at, upper(e.period) as ends_at, e.max_seats,
         count(r.id) filter (where r.state = 'draft') as unconfirmed,
         count(r.id) filter (where r.state in ('confirmed','attended')) as registered,
         count(r.id) filter (where r.state = 'attended') as attended,
         case when e.max_seats is not null then e.max_seats - count(r.id) filter (where r.state in ('draft','confirmed','attended')) end as seats_left,
         coalesce(sum(sl.net_amount / nullif(sl.quantity, 0)) filter (where r.state in ('confirmed','attended')), 0) as revenue
    from marketing.event e
    left join marketing.event_registration r on r.event_id = e.id
    left join sales.sales_order_line sl on sl.id = r.sales_order_line_id
   group by e.id;
comment on view marketing.event_stats is 'Registrations, attendance, remaining seats and ticket revenue per event.';

create view marketing.campaign_stats with (security_invoker = true) as
  select c.id as campaign_id, c.name,
         (select count(*) from crm.lead l where l.campaign_id = c.id) as leads,
         (select count(*) from crm.lead l where l.campaign_id = c.id and l.status = 'won') as won,
         (select count(*) from sales.sales_order o where o.campaign_id = c.id and o.state = 'confirmed') as orders,
         (select coalesce(sum(o.net_total / o.currency_rate), 0) from sales.sales_order o where o.campaign_id = c.id and o.state = 'confirmed') as revenue,
         (select count(*) from marketing.link_click k join marketing.link l on l.id = k.link_id where l.campaign_id = c.id) as clicks
    from marketing.campaign c;
comment on view marketing.campaign_stats is 'Leads, won deals, orders, revenue and link clicks attributed to each campaign.';
