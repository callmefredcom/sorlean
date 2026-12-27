-- =====================================================================
-- SORlean · 35_insights — Insights: AI dashboards and automated reports
-- over the assistant. A question the assistant answered becomes a saved
-- question (its SQL, chart and parameters, never its rows); a person who
-- designs the domains it reads verifies it; questions are pinned to
-- boards with filters, sent on a schedule (e-mail, Slack, Discord, My work), watched
-- by alerts, and shared as a public snapshot or embedded live in another
-- site. Every run happens as the person who looks or receives, so one
-- board shows each of them the rows their roles allow. Business
-- definitions and verified questions are handed to the assistant as
-- context for the next questions. The SQL itself runs in the gateway and
-- the worker (server/insights.py), confined like the assistant's.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Who may curate: verify a question, write a definition
-- ---------------------------------------------------------------------
create function core.insight_domains(p_sql text) returns text[] language sql immutable as $$
  select coalesce(array_agg(distinct m[1] order by m[1]), '{}')
    from regexp_matches(lower(coalesce(p_sql, '')), '\m(comms|catalog|crm|sales|accounting|inventory|purchasing|mfg|hr|project|pos|web|marketing)\.[a-z_]', 'g') m
$$;
comment on function core.insight_domains(text) is 'Business domains a query reads, from the schema.table names in its text (core is left out: every question reads parties and users).';

create function core.insight_is_curator() returns boolean language plpgsql stable security definer set search_path = core, pg_temp as $$
declare d text;
begin
  if core.is_maintenance() or core.is_trusted() then return true; end if;
  if core.perm_scope('core', 'admin') is not null then return true; end if;
  foreach d in array array['comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'] loop
    if core.perm_scope(d, 'admin') is not null then return true; end if;
  end loop;
  return false;
end $$;
comment on function core.insight_is_curator() is 'True for a person who designs at least one domain (admin level in it, as for workflows) or administers the platform: they write business definitions and keep shared questions and boards.';

create function core.insight_may_verify(p_sql text) returns boolean language plpgsql stable as $$
declare v_domains text[] := core.insight_domains(p_sql); d text;
begin
  if core.is_maintenance() or core.is_trusted() or core.perm_scope('core', 'admin') is not null then return true; end if;
  if cardinality(v_domains) = 0 then return false; end if;
  foreach d in array v_domains loop
    if core.perm_scope(d, 'admin') is null then return false; end if;
  end loop;
  return true;
end $$;
comment on function core.insight_may_verify(text) is 'Whether the current user may verify a query: admin level in every business domain it reads (a sales manager verifies a sales question, an accountant an accounting one), or a core administrator.';

-- ---------------------------------------------------------------------
-- Parameters: :name in a question's SQL, typed by its params list
-- ---------------------------------------------------------------------
create function core.insight_sql_params(p_sql text) returns text[] language sql immutable as $$
  -- :name, but not the cast ::type nor a name inside a quoted literal
  select coalesce(array_agg(distinct m[1] order by m[1]), '{}')
    from regexp_matches(regexp_replace(coalesce(p_sql, ''), '''([^'']|'''')*''', '''''', 'g'), '(?<![:a-zA-Z0-9_]):([a-z][a-z0-9_]*)', 'g') m
$$;
comment on function core.insight_sql_params(text) is 'The :name parameters a query uses (casts like ::date and text inside quotes are not parameters).';

create function core.insight_param_value(p_kind text, p_raw text) returns text language plpgsql stable as $$
declare v text := nullif(btrim(coalesce(p_raw, '')), ''); m text[];
begin
  if v is null then return null; end if;
  if p_kind = 'date' then
    v := lower(v);
    if v = 'today' then return current_date::text; end if;
    if v = 'start_of_week' then return date_trunc('week', current_date)::date::text; end if;
    if v = 'start_of_month' then return date_trunc('month', current_date)::date::text; end if;
    if v = 'start_of_quarter' then return date_trunc('quarter', current_date)::date::text; end if;
    if v = 'start_of_year' then return date_trunc('year', current_date)::date::text; end if;
    m := regexp_match(v, '^([+-]\d{1,4})\s*(d|w|m|y)$');
    if m is not null then
      return (current_date + (m[1] || ' ' || case m[2] when 'd' then 'days' when 'w' then 'weeks' when 'm' then 'months' else 'years' end)::interval)::date::text;
    end if;
    if v ~ '^\d{4}-\d{2}-\d{2}$' then
      begin return v::date::text; exception when others then null; end;
    end if;
    perform core.fail('param_invalid', format('%s is not a date', p_raw),
                      'Write a date as 2026-01-31, or today, start_of_week, start_of_month, start_of_quarter, start_of_year, -30d, -3m, -1y.');
  elsif p_kind = 'number' then
    if v !~ '^-?\d+(\.\d+)?$' then perform core.fail('param_invalid', format('%s is not a number', p_raw), 'Write a number such as 1500 or 12.5.'); end if;
    return v;
  elsif p_kind = 'id' then
    if v !~ '^\d{1,18}$' then perform core.fail('param_invalid', format('%s is not a record id', p_raw), 'Give the id of a record, such as 42.'); end if;
    return v;
  elsif p_kind = 'text' then
    return left(v, 500);
  end if;
  perform core.fail('param_invalid', format('unknown parameter kind %s', p_kind), 'Parameter kinds are date, number, id and text.');
  return null;
end $$;
comment on function core.insight_param_value(text, text) is 'A parameter value as the query receives it: dates accept today, start_of_week/month/quarter/year and offsets such as -30d, -3m or -1y; numbers, ids and text are checked. Refuses what does not fit the kind (param_invalid).';

-- ---------------------------------------------------------------------
-- Business definitions handed to the assistant
-- ---------------------------------------------------------------------
create table core.insight_definition (
  like core._base including all,
  title       text not null check (length(btrim(title)) between 1 and 200),
  body        text not null check (length(btrim(body)) between 1 and 4000),
  context     text not null default 'relevant' check (context in ('always','relevant')),
  company_id  bigint references core.company default core.company_id(),
  owner_id    bigint references core.app_user default core.uid(),
  deleted_at  timestamptz
);
comment on table core.insight_definition is 'A business definition the assistant follows when it writes SQL ("revenue is posted customer invoices net of credit notes, by invoice date"): context always sends it with every question, relevant only with questions that share its words. Written by curators (core.insight_is_curator). | flags: audited';
comment on column core.insight_definition.title is 'Short name of what is defined (Revenue, Active customer, Overdue).';
comment on column core.insight_definition.body is 'The definition, in words or with table and column names, as the assistant should apply it.';
comment on column core.insight_definition.context is 'always = sent with every question; relevant = sent when the question shares its words (the cheaper default).';
comment on column core.insight_definition.company_id is 'Company whose definition it is (default: the request''s company).';
comment on column core.insight_definition.owner_id is 'Who wrote the definition.';
comment on column core.insight_definition.deleted_at is 'Moved to the trash: no longer sent to the assistant.';

-- ---------------------------------------------------------------------
-- Saved questions
-- ---------------------------------------------------------------------
create table core.insight_question (
  like core._base including all,
  title       text not null check (length(btrim(title)) between 1 and 200),
  prompt      text check (length(prompt) <= 2000),
  sql_text    text not null check (length(sql_text) <= 20000 and sql_text ~* '^\s*(select|with)\M' and position(';' in sql_text) = 0),
  chart       jsonb not null default '{"type": "table"}' check (jsonb_typeof(chart) = 'object' and coalesce(chart ->> 'type', 'table') in ('table','bar','line','donut','value')),
  params      jsonb not null default '[]' check (jsonb_typeof(params) = 'array'),
  is_shared   boolean not null default false,
  verified_at timestamptz,
  verified_by bigint references core.app_user,
  company_id  bigint references core.company default core.company_id(),
  owner_id    bigint references core.app_user default core.uid(),
  deleted_at  timestamptz
);
comment on table core.insight_question is 'A saved question: the SQL that answers it (one read-only SELECT, run as whoever looks at it), how to chart it and its parameters, never its rows. Private to its owner until shared with the company; verified by a person who designs the domains it reads, after which the assistant uses it as an example. Changing the SQL or parameters of a verified question clears the verification. | flags: audited';
comment on column core.insight_question.title is 'What the question answers, as shown on boards and in digests (Revenue by month).';
comment on column core.insight_question.prompt is 'The question as it was asked in words, which the assistant matches new questions against.';
comment on column core.insight_question.sql_text is 'One SELECT (or WITH ... SELECT), without a semicolon; :name marks a parameter declared in params. Runs read-only with the viewer''s permissions.';
comment on column core.insight_question.chart is 'How to draw the rows: {"type": "table"|"bar"|"line"|"donut"|"value", "x": category column, "y": value column}.';
comment on column core.insight_question.params is 'Parameters of the SQL: [{"name": "from_on", "kind": "date"|"number"|"id"|"text", "label": "From", "default": "start_of_year"}]. Every :name in the SQL must be declared.';
comment on column core.insight_question.is_shared is 'Shared with the company: everyone who reads the core domain sees it (each with their own rows); kept by its owner and by curators.';
comment on column core.insight_question.verified_at is '[action-only] When a person checked the SQL against what the question means (core.insight_question_verify); NULL = not verified.';
comment on column core.insight_question.verified_by is '[action-only] Who verified it.';
comment on column core.insight_question.company_id is 'Company whose question it is (default: the request''s company).';
comment on column core.insight_question.owner_id is 'Who saved the question.';
comment on column core.insight_question.deleted_at is 'Moved to the trash.';

create function core.insight_question_rules() returns trigger language plpgsql as $$
declare p jsonb; v_names text[] := '{}'; v_missing text;
begin
  for p in select * from jsonb_array_elements(new.params) loop
    if jsonb_typeof(p) <> 'object' or coalesce(p ->> 'name', '') !~ '^[a-z][a-z0-9_]{0,40}$' then
      perform core.fail('param_invalid', 'each parameter needs a name of lower-case letters, digits and underscores', 'For example {"name": "from_on", "kind": "date"}.', 'params');
    end if;
    if coalesce(p ->> 'kind', '') not in ('date','number','id','text') then
      perform core.fail('param_invalid', format('parameter %s needs a kind: date, number, id or text', p ->> 'name'), null, 'params');
    end if;
    if (p ->> 'name') = any(v_names) then perform core.fail('param_invalid', format('parameter %s is declared twice', p ->> 'name'), null, 'params'); end if;
    v_names := v_names || (p ->> 'name');
    perform core.insight_param_value(p ->> 'kind', p ->> 'default');   -- a default must fit its kind
  end loop;
  select string_agg(n, ', ') into v_missing from unnest(core.insight_sql_params(new.sql_text)) n where n <> all (v_names);
  if v_missing is not null then
    perform core.fail('param_undeclared', format('the SQL uses %s without declaring it', v_missing), 'Declare each :name in params with its kind.', 'params');
  end if;
  if tg_op = 'UPDATE' then
    -- the verification was of this SQL: another SQL is not verified
    if (new.sql_text is distinct from old.sql_text or new.params is distinct from old.params) and new.verified_at is not distinct from old.verified_at then
      new.verified_at := null; new.verified_by := null;
    end if;
    if old.is_shared and not new.is_shared then
      if exists (select 1 from core.insight_board_card c join core.insight_board b on b.id = c.board_id
                  where c.question_id = new.id and b.is_shared and b.deleted_at is null) then
        perform core.fail('question_in_use', 'a shared board shows this question', 'Take it off the shared boards first, or keep it shared.', 'is_shared');
      end if;
      if exists (select 1 from core.insight_subscription s where s.question_id = new.id and s.recipient_id <> new.owner_id and s.active)
         or exists (select 1 from core.insight_alert a where a.question_id = new.id and a.recipient_id <> new.owner_id and a.active) then
        perform core.fail('question_in_use', 'other people receive this question or its alerts', 'Pause their subscriptions and alerts first, or keep it shared.', 'is_shared');
      end if;
    end if;
  end if;
  return new;
end $$;
-- after the aa_guard_* triggers (alphabetical): they see the caller's values, this one may then clear the verification
create trigger bb_insight_question_rules before insert or update on core.insight_question for each row execute function core.insight_question_rules();

-- ---------------------------------------------------------------------
-- Boards
-- ---------------------------------------------------------------------
create table core.insight_board (
  like core._base including all,
  title       text not null check (length(btrim(title)) between 1 and 200),
  description text check (length(description) <= 2000),
  is_shared   boolean not null default false,
  company_id  bigint references core.company default core.company_id(),
  owner_id    bigint references core.app_user default core.uid(),
  deleted_at  timestamptz
);
comment on table core.insight_board is 'A dashboard: saved questions laid out as cards, with filters that feed their parameters. Each viewer runs every card with their own permissions. Private to its owner until shared; a shared board shows shared questions only. | flags: audited';
comment on column core.insight_board.title is 'Name of the board (Monday review).';
comment on column core.insight_board.description is 'What the board is for, shown under its title.';
comment on column core.insight_board.is_shared is 'Shared with the company; every card''s question must then be shared too.';
comment on column core.insight_board.company_id is 'Company whose board it is (default: the request''s company).';
comment on column core.insight_board.owner_id is 'Who made the board.';
comment on column core.insight_board.deleted_at is 'Moved to the trash.';

create table core.insight_board_filter (
  like core._base including all,
  board_id      bigint not null references core.insight_board on delete cascade,
  name          text not null check (name ~ '^[a-z][a-z0-9_]{0,40}$'),
  label         text check (length(label) <= 100),
  kind          text not null check (kind in ('date','number','id','text')),
  default_value text check (length(default_value) <= 500),
  position      int not null default 0,
  unique (board_id, name)
);
comment on table core.insight_board_filter is 'A filter of a board (Period from, Customer): its value feeds the card parameters mapped to it, and the viewer changes it once for every card.';
comment on column core.insight_board_filter.board_id is 'Board the filter belongs to.';
comment on column core.insight_board_filter.name is 'Name cards map their parameters to (filter:<name>).';
comment on column core.insight_board_filter.label is 'Label shown in the filter bar; defaults to the name.';
comment on column core.insight_board_filter.kind is 'date, number, id or text, as for question parameters.';
comment on column core.insight_board_filter.default_value is 'Value when the viewer sets none; dates accept today, start_of_month, -30d and the like.';
comment on column core.insight_board_filter.position is 'Order in the filter bar.';

create table core.insight_board_card (
  like core._base including all,
  board_id    bigint not null references core.insight_board on delete cascade,
  question_id bigint not null references core.insight_question on delete cascade,
  position    int not null default 0,
  width       int not null default 1 check (width between 1 and 3),
  param_map   jsonb not null default '{}' check (jsonb_typeof(param_map) = 'object')
);
comment on table core.insight_board_card is 'A question pinned to a board: where it sits, how wide it is, and where its parameters come from.';
comment on column core.insight_board_card.board_id is 'Board the card is on.';
comment on column core.insight_board_card.question_id is 'Question the card shows.';
comment on column core.insight_board_card.position is 'Order of the card on the board.';
comment on column core.insight_board_card.width is 'Columns the card spans on a wide screen: 1, 2 or 3 (cards stack on a phone).';
comment on column core.insight_board_card.param_map is 'Where each parameter of the question takes its value: {"from_on": "filter:period_from"} for a board filter, any other text for a fixed value; unmapped parameters use their default.';

create function core.insight_board_rules() returns trigger language plpgsql as $$
begin
  if new.is_shared and (tg_op = 'INSERT' or not old.is_shared) then
    if exists (select 1 from core.insight_board_card c join core.insight_question q on q.id = c.question_id
                where c.board_id = new.id and not q.is_shared) then
      perform core.fail('question_not_shared', 'a shared board shows shared questions only', 'Share the board''s questions first.', 'is_shared');
    end if;
  end if;
  return new;
end $$;
create trigger bb_insight_board_rules before insert or update of is_shared on core.insight_board for each row execute function core.insight_board_rules();

create function core.insight_card_rules() returns trigger language plpgsql as $$
declare b core.insight_board; q core.insight_question; k text; v_params text[];
begin
  -- trigger functions run with definer rights: the caller must be able to read the question they pin
  perform core.require_row('core.insight_question', new.question_id, 'read');
  select * into b from core.insight_board where id = new.board_id;
  select * into q from core.insight_question where id = new.question_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('question %s not found', new.question_id), null, 'question_id'); end if;
  if q.company_id is distinct from b.company_id then
    perform core.fail('company_mismatch', 'the question and the board belong to different companies', null, 'question_id');
  end if;
  if b.is_shared and not q.is_shared then
    perform core.fail('question_not_shared', 'a shared board shows shared questions only', 'Share the question first.', 'question_id');
  end if;
  select coalesce(array_agg(p ->> 'name'), '{}') into v_params from jsonb_array_elements(q.params) p;
  for k in select jsonb_object_keys(new.param_map) loop
    if k <> all (v_params) then
      perform core.fail('param_unknown', format('the question has no parameter %s', k), format('Its parameters: %s.', coalesce(nullif(array_to_string(v_params, ', '), ''), 'none')), 'param_map');
    end if;
    if jsonb_typeof(new.param_map -> k) <> 'string' then
      perform core.fail('param_invalid', format('the value of %s is text: filter:<name> or a fixed value', k), null, 'param_map');
    end if;
  end loop;
  return new;
end $$;
create trigger bb_insight_card_rules before insert or update on core.insight_board_card for each row execute function core.insight_card_rules();

-- ---------------------------------------------------------------------
-- Delivery: chat channels (Slack, Discord), subscriptions, alerts, their log
-- ---------------------------------------------------------------------
create table core.insight_chat_destination (
  like core._base including all,
  name        text not null check (length(btrim(name)) between 1 and 100),
  kind        text not null check (kind in ('slack','discord')),
  webhook_url text not null,
  company_id  bigint references core.company default core.company_id(),
  deleted_at  timestamptz,
  check ((kind = 'slack' and webhook_url ~ '^https://hooks\.slack\.com/[A-Za-z0-9/_-]+$')
      or (kind = 'discord' and webhook_url ~ '^https://(discord|discordapp)\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$'))
);
comment on table core.insight_chat_destination is 'A Slack or Discord channel digests and alerts can be posted to, through the channel''s incoming webhook. Kept by core administrators.';
comment on column core.insight_chat_destination.name is 'Name people pick it by (#sales-weekly).';
comment on column core.insight_chat_destination.kind is 'slack or discord: which service the webhook belongs to, and so how messages are shaped.';
comment on column core.insight_chat_destination.webhook_url is 'The incoming webhook URL the service gave for the channel (https://hooks.slack.com/... or https://discord.com/api/webhooks/...); write-only, never returned by the API.';
comment on column core.insight_chat_destination.company_id is 'Company whose channel it is.';
comment on column core.insight_chat_destination.deleted_at is 'Moved to the trash: nothing more is posted to it.';

create table core.insight_subscription (
  like core._base including all,
  board_id     bigint references core.insight_board on delete cascade,
  question_id  bigint references core.insight_question on delete cascade,
  recipient_id bigint not null references core.app_user default core.uid(),
  channel      text not null default 'email' check (channel in ('email','slack','discord','in_app')),
  chat_destination_id bigint references core.insight_chat_destination,
  schedule     interval not null default '7 days' check (schedule between interval '1 hour' and interval '93 days'),
  next_run_at  timestamptz not null default now(),
  last_run_at  timestamptz,
  active       boolean not null default true,
  company_id   bigint references core.company default core.company_id(),
  owner_id     bigint references core.app_user default core.uid(),
  check ((board_id is null) <> (question_id is null)),
  check ((channel in ('slack','discord')) = (chat_destination_id is not null))
);
comment on table core.insight_subscription is 'A board or a question sent to someone on a schedule: by e-mail, to a Slack or Discord channel, or as a to-do in My work. Every run is made as the recipient, so each gets the rows their own roles allow. | flags: audited';
comment on column core.insight_subscription.board_id is 'Board sent (or question_id: exactly one of the two).';
comment on column core.insight_subscription.question_id is 'Question sent (or board_id).';
comment on column core.insight_subscription.recipient_id is 'Who receives it, and whose permissions the run uses (default: you). Subscribing someone else takes a curator.';
comment on column core.insight_subscription.channel is 'email (to the recipient''s address), slack or discord (to chat_destination_id, of that kind) or in_app (a to-do in My work).';
comment on column core.insight_subscription.chat_destination_id is 'Slack or Discord channel, for channel slack or discord.';
comment on column core.insight_subscription.schedule is 'Time between two sends, from 1 hour to 93 days (1 day, 7 days ...).';
comment on column core.insight_subscription.next_run_at is 'When it is next sent; set it to now to send at the next round of the worker.';
comment on column core.insight_subscription.last_run_at is 'When it was last sent (server set).';
comment on column core.insight_subscription.active is 'Whether it is sent; pause it by setting false.';
comment on column core.insight_subscription.company_id is 'Company whose subscription it is.';
comment on column core.insight_subscription.owner_id is 'Who set it up.';

create table core.insight_alert (
  like core._base including all,
  question_id  bigint not null references core.insight_question on delete cascade,
  column_name  text not null check (column_name ~ '^[A-Za-z_][A-Za-z0-9_ ]{0,62}$'),
  op           text not null check (op in ('>','>=','<','<=','=','!=','changed')),
  threshold    numeric,
  recipient_id bigint not null references core.app_user default core.uid(),
  channel      text not null default 'email' check (channel in ('email','slack','discord','in_app')),
  chat_destination_id bigint references core.insight_chat_destination,
  check_every  interval not null default '1 hour' check (check_every between interval '5 minutes' and interval '31 days'),
  next_check_at timestamptz not null default now(),
  last_state   text check (last_state in ('ok','triggered')),
  last_value   numeric,
  last_checked_at timestamptz,
  active       boolean not null default true,
  company_id   bigint references core.company default core.company_id(),
  owner_id     bigint references core.app_user default core.uid(),
  check ((op = 'changed') = (threshold is null)),
  check ((channel in ('slack','discord')) = (chat_destination_id is not null))
);
comment on table core.insight_alert is 'A watch on a number: the first row''s value in column_name of a question, checked every check_every as the recipient; when it crosses the threshold (or changes, for op changed) the recipient is told once, until it is back on the right side. | flags: audited';
comment on column core.insight_alert.question_id is 'Question whose first row is checked.';
comment on column core.insight_alert.column_name is 'Column of the result that holds the number.';
comment on column core.insight_alert.op is 'Comparison that triggers the alert: >, >=, <, <=, =, != against threshold, or changed (any change since the last check).';
comment on column core.insight_alert.threshold is 'The line not to cross; NULL for op changed.';
comment on column core.insight_alert.recipient_id is 'Who is told, and whose permissions the check uses (default: you).';
comment on column core.insight_alert.channel is 'email, slack or discord (chat_destination_id, of that kind) or in_app (a to-do in My work).';
comment on column core.insight_alert.chat_destination_id is 'Slack or Discord channel, for channel slack or discord.';
comment on column core.insight_alert.check_every is 'Time between two checks, from 5 minutes to 31 days.';
comment on column core.insight_alert.next_check_at is 'When the next check is due (server kept).';
comment on column core.insight_alert.last_state is 'ok or triggered at the last check (server set); NULL before the first.';
comment on column core.insight_alert.last_value is 'Value seen at the last check (server set).';
comment on column core.insight_alert.last_checked_at is 'When it was last checked (server set).';
comment on column core.insight_alert.active is 'Whether it is checked.';
comment on column core.insight_alert.company_id is 'Company whose alert it is.';
comment on column core.insight_alert.owner_id is 'Who set it up.';

create function core.insight_delivery_rules() returns trigger language plpgsql as $$
-- subscriptions and alerts: the recipient must see what is sent; someone else is subscribed by a curator only
declare v_board core.insight_board; v_q core.insight_question; v_chat core.insight_chat_destination; v_board_id bigint;
begin
  if tg_table_name = 'insight_subscription' then
    v_board_id := (to_jsonb(new) ->> 'board_id')::bigint;   -- an alert has no board_id: not read through new
  end if;
  -- trigger functions run with definer rights: the caller must be able to read what they subscribe to
  if v_board_id is not null then
    perform core.require_row('core.insight_board', v_board_id, 'read');
    select * into v_board from core.insight_board where id = v_board_id and deleted_at is null;
    if not found then perform core.fail('not_found', format('board %s not found', v_board_id), null, 'board_id'); end if;
    if not v_board.is_shared and new.recipient_id is distinct from v_board.owner_id then
      perform core.fail('board_not_shared', 'only the owner receives a private board', 'Share the board first.', 'recipient_id');
    end if;
    if v_board.company_id is distinct from new.company_id then perform core.fail('company_mismatch', 'the board belongs to another company', null, 'board_id'); end if;
  else
    perform core.require_row('core.insight_question', new.question_id, 'read');
    select * into v_q from core.insight_question where id = new.question_id and deleted_at is null;
    if not found then perform core.fail('not_found', format('question %s not found', new.question_id), null, 'question_id'); end if;
    if not v_q.is_shared and new.recipient_id is distinct from v_q.owner_id then
      perform core.fail('question_not_shared', 'only the owner receives a private question', 'Share the question first.', 'recipient_id');
    end if;
    if v_q.company_id is distinct from new.company_id then perform core.fail('company_mismatch', 'the question belongs to another company', null, 'question_id'); end if;
  end if;
  if new.recipient_id is distinct from core.uid() and (tg_op = 'INSERT' or new.recipient_id is distinct from old.recipient_id)
     and not core.insight_is_curator() then
    perform core.fail('recipient_not_you', 'you can only subscribe yourself', 'Ask a curator (someone who designs the domain) to subscribe others.', 'recipient_id');
  end if;
  if not exists (select 1 from core.app_user u where u.id = new.recipient_id and u.active
                    and (u.company_id = new.company_id or exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = new.company_id))) then
    perform core.fail('recipient_invalid', 'the recipient is not an active user of this company', null, 'recipient_id');
  end if;
  if new.chat_destination_id is not null then
    select * into v_chat from core.insight_chat_destination where id = new.chat_destination_id and deleted_at is null;
    if not found or v_chat.company_id is distinct from new.company_id then
      perform core.fail('chat_destination_missing', 'no such chat channel in this company', 'An administrator adds Slack and Discord channels under Insights.', 'chat_destination_id');
    end if;
    if v_chat.kind <> new.channel then
      perform core.fail('chat_destination_mismatch', format('%s is a %s channel, not %s', v_chat.name, v_chat.kind, new.channel),
                        format('Choose a %s channel, or send to %s.', new.channel, v_chat.kind), 'chat_destination_id');
    end if;
  end if;
  return new;
end $$;
create trigger bb_insight_subscription_rules before insert or update on core.insight_subscription for each row execute function core.insight_delivery_rules();
create trigger bb_insight_alert_rules before insert or update on core.insight_alert for each row execute function core.insight_delivery_rules();

create table core.insight_delivery (
  like core._base including all,
  subscription_id bigint references core.insight_subscription on delete set null,
  alert_id     bigint references core.insight_alert on delete set null,
  recipient_id bigint references core.app_user,
  channel      text not null check (channel in ('email','slack','discord','in_app')),
  status       text not null default 'running' check (status in ('running','sent','quiet','failed')),
  error        text,
  rows_count   int,
  value        numeric,
  started_at   timestamptz not null default now(),
  finished_at  timestamptz,
  company_id   bigint references core.company
);
comment on table core.insight_delivery is 'One run of a subscription or an alert check by the worker: sent, quiet (an alert that did not trigger) or failed with why. Written by the worker alone; each person reads their own, administrators everyone''s. | flags: append-only';
comment on column core.insight_delivery.subscription_id is 'Subscription that was sent (or alert_id).';
comment on column core.insight_delivery.alert_id is 'Alert that was checked (or subscription_id).';
comment on column core.insight_delivery.recipient_id is 'Who received it; the run used their permissions.';
comment on column core.insight_delivery.channel is 'Where it went: email, slack, discord or in_app.';
comment on column core.insight_delivery.status is 'running, sent, quiet (alert checked, nothing to tell) or failed.';
comment on column core.insight_delivery.error is 'Why it failed (a query error, an unreachable channel, no e-mail address).';
comment on column core.insight_delivery.rows_count is 'Rows the run returned (all cards of a board together).';
comment on column core.insight_delivery.value is 'For an alert, the value checked.';
comment on column core.insight_delivery.started_at is 'When the worker took it.';
comment on column core.insight_delivery.finished_at is 'When it was sent or failed.';
comment on column core.insight_delivery.company_id is 'Company of the subscription or alert.';

-- ---------------------------------------------------------------------
-- Shares: a public snapshot link, or a board embedded live elsewhere
-- ---------------------------------------------------------------------
create table core.insight_share (
  like core._base including all,
  board_id      bigint not null references core.insight_board on delete cascade,
  kind          text not null check (kind in ('public','embed')),
  token_hash    text not null unique,
  locked_params jsonb not null default '{}' check (jsonb_typeof(locked_params) = 'object'),
  principal_id  bigint references core.app_user,
  allowed_origins text[] not null default '{}',
  snapshot      jsonb,
  snapshot_at   timestamptz,
  expires_at    timestamptz,
  revoked_at    timestamptz,
  company_id    bigint references core.company default core.company_id(),
  owner_id      bigint references core.app_user default core.uid(),
  check ((kind = 'embed') = (principal_id is not null)),
  check (kind = 'public' or cardinality(allowed_origins) > 0)
);
comment on table core.insight_share is 'A board opened without signing in. public: a snapshot of the rows its owner saw, frozen when stored (/s/{token}). embed: the board run live as a read-only agent (principal_id) with locked filter values, framed only by allowed_origins (/embed/{token}). Every card must be verified. The token is shown once, when the share is created. | flags: audited';
comment on column core.insight_share.board_id is 'Board shared.';
comment on column core.insight_share.kind is 'public (snapshot link) or embed (live, in an iframe on allowed_origins).';
comment on column core.insight_share.token_hash is 'SHA-256 of the share''s token; never returned by the API.';
comment on column core.insight_share.locked_params is 'Filter values the viewer cannot change ({"customer": "42"}): for an embed, how each customer sees only their own rows.';
comment on column core.insight_share.principal_id is 'For an embed: the agent user the board runs as. It must hold read grants only.';
comment on column core.insight_share.allowed_origins is 'For an embed: the sites allowed to frame it (https://portal.example.com).';
comment on column core.insight_share.snapshot is 'For a public share: the cards and rows as stored (server set).';
comment on column core.insight_share.snapshot_at is 'When the snapshot was stored (server set).';
comment on column core.insight_share.expires_at is 'When the link stops working; NULL = until revoked.';
comment on column core.insight_share.revoked_at is '[action-only] When it was revoked (core.insight_share_revoke).';
comment on column core.insight_share.company_id is 'Company of the board.';
comment on column core.insight_share.owner_id is 'Who shared it.';

insert into core.search_field (entity, field, weight, position) values
 ('core.insight_question', 'title', 'A', 1), ('core.insight_question', 'prompt', 'B', 2),
 ('core.insight_board', 'title', 'A', 1), ('core.insight_board', 'description', 'C', 2),
 ('core.insight_definition', 'title', 'A', 1), ('core.insight_definition', 'body', 'C', 2);

-- ---------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------
create function core.insight_question_verify(p_question_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare q core.insight_question;
begin
  select * into q from core.insight_question where id = p_question_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('question %s not found', p_question_id)); end if;
  perform core.require_row('core.insight_question', q.id, 'read');
  if not core.insight_may_verify(q.sql_text) then
    perform core.fail('not_a_verifier', 'verifying takes a person who designs every domain the question reads',
                      format('It reads %s: ask someone with admin level there.', coalesce(nullif(array_to_string(core.insight_domains(q.sql_text), ', '), ''), 'core tables only (a core administrator)')));
  end if;
  update core.insight_question set verified_at = now(), verified_by = core.uid() where id = q.id;
  perform core.emit('core.insight_question.verified', 'core.insight_question', q.id, jsonb_build_object('title', q.title), q.company_id);
  return jsonb_build_object('id', q.id, 'verified_at', now(), 'verified_by', core.uid());
end $$;
comment on function core.insight_question_verify(bigint) is '@action Mark a saved question as verified: you checked that its SQL answers what its title says. Takes admin level in every business domain it reads (or core admin). The assistant then uses it as an example for similar questions; changing its SQL clears the mark.';

create function core.insight_question_unverify(p_question_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare q core.insight_question;
begin
  select * into q from core.insight_question where id = p_question_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('question %s not found', p_question_id)); end if;
  perform core.require_row('core.insight_question', q.id, 'read');
  if q.verified_at is null then perform core.fail('not_verified', 'the question is not verified'); end if;
  if not core.insight_may_verify(q.sql_text) and q.verified_by is distinct from core.uid() then
    perform core.fail('not_a_verifier', 'withdrawing a verification takes a person who could verify it', null);
  end if;
  update core.insight_question set verified_at = null, verified_by = null where id = q.id;
  return jsonb_build_object('id', q.id, 'verified_at', null);
end $$;
comment on function core.insight_question_unverify(bigint) is '@action Withdraw the verification of a question (it is wrong, or the meaning changed). Its verifier or anyone who could verify it. [when verified_at is not null]';

create function core.insight_context(p_question text) returns jsonb language plpgsql stable as $$
declare v_words text; v_q tsquery;
begin
  if core.uid() is null then perform core.fail('unauthorized', 'sign in first'); end if;
  select string_agg(distinct quote_literal(core.unaccent_immutable(w)) || ':*', ' | ') into v_words
    from regexp_split_to_table(lower(coalesce(p_question, '')), '[^[:alnum:]]+') w where length(w) >= 3;
  v_q := case when v_words is null then null else to_tsquery('simple', v_words) end;
  return jsonb_build_object(
    'definitions', coalesce((select jsonb_agg(jsonb_build_object('title', d.title, 'body', d.body) order by d.context, d.rank desc, d.id)
                               from (select x.*, case when v_q is null then 0 else ts_rank(x.search_vector, v_q) end as rank
                                       from core.insight_definition x
                                      where x.deleted_at is null and (x.context = 'always' or (v_q is not null and x.search_vector @@ v_q))
                                      order by x.context, rank desc, x.id limit 12) d), '[]'),
    'examples', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'question', e.prompt, 'sql', e.sql_text) order by e.rank desc, e.id)
                            from (select x.*, ts_rank(x.search_vector, v_q) as rank
                                    from core.insight_question x
                                   where v_q is not null and x.deleted_at is null and x.verified_at is not null and x.search_vector @@ v_q
                                   order by rank desc, x.id limit 3) e), '[]'));
end $$;
comment on function core.insight_context(text) is '@action What the assistant is told before it writes SQL for a question: the business definitions that apply (all with context always, the relevant ones that share its words) and up to three verified questions that resemble it, with their SQL. Only what you may read. Read-only.';

create function core.insight_board_share(p_board_id bigint, p_kind text, p_locked_params jsonb default '{}', p_principal_id bigint default null,
                                          p_allowed_origins text[] default '{}', p_expires_at timestamptz default null) returns jsonb
language plpgsql set app.action = 'on' as $$
declare b core.insight_board; v_token text; v_id bigint; o text;
begin
  select * into b from core.insight_board where id = p_board_id and deleted_at is null;
  if not found then perform core.fail('not_found', format('board %s not found', p_board_id)); end if;
  perform core.require_row('core.insight_board', b.id, 'write');
  if p_kind not in ('public', 'embed') then perform core.fail('share_kind_invalid', 'a share is public or embed', null, 'kind'); end if;
  if not exists (select 1 from core.insight_board_card c where c.board_id = b.id) then
    perform core.fail('board_empty', 'the board has no cards to share', 'Pin a question to it first.');
  end if;
  if exists (select 1 from core.insight_board_card c join core.insight_question q on q.id = c.question_id where c.board_id = b.id and q.verified_at is null) then
    perform core.fail('question_not_verified_for_share', 'every card of a shared board must be verified', 'Have the questions verified (core.insight_question_verify) first.');
  end if;
  if p_expires_at is not null and p_expires_at <= now() then perform core.fail('expires_in_past', 'the expiry date has passed', null, 'expires_at'); end if;
  if p_kind = 'embed' then
    perform core.require('core', 'admin');   -- an embed lends an agent's read access to another site
    if p_principal_id is null or not exists (select 1 from core.app_user u where u.id = p_principal_id and u.kind = 'agent' and u.active
                                                and (u.company_id = b.company_id or exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = b.company_id))) then
      perform core.fail('share_principal_invalid', 'an embed runs as an active agent user of the board''s company', 'Create an agent user with the read-only agent role.', 'principal_id');
    end if;
    if exists (select 1 from core.user_role ur join core.role_grant g on g.role_id = ur.role_id where ur.user_id = p_principal_id and g.level <> 'read') then
      perform core.fail('share_principal_not_read_only', 'the agent of an embed may only read', 'Give it the read-only agent role (agent_readonly) and nothing else.', 'principal_id');
    end if;
    if coalesce(cardinality(p_allowed_origins), 0) = 0 then
      perform core.fail('origins_required', 'name the sites that may show the embed', 'For example {https://portal.example.com}.', 'allowed_origins');
    end if;
    foreach o in array p_allowed_origins loop
      if o !~ '^https://[a-z0-9.-]+(:\d+)?$' then perform core.fail('origin_invalid', format('%s is not an https origin', o), 'Write it as https://portal.example.com, without a path.', 'allowed_origins'); end if;
    end loop;
  elsif p_principal_id is not null or coalesce(cardinality(p_allowed_origins), 0) > 0 then
    perform core.fail('share_kind_invalid', 'a public share has no agent and no origins: it shows a stored snapshot', null, 'kind');
  end if;
  v_token := 'sis_' || encode(gen_random_bytes(24), 'hex');
  insert into core.insight_share (board_id, kind, token_hash, locked_params, principal_id, allowed_origins, expires_at, company_id)
  values (b.id, p_kind, encode(digest(v_token, 'sha256'), 'hex'), coalesce(p_locked_params, '{}'), p_principal_id, coalesce(p_allowed_origins, '{}'), p_expires_at, b.company_id)
  returning id into v_id;
  perform core.emit('core.insight_share.created', 'core.insight_board', b.id, jsonb_build_object('share_id', v_id, 'kind', p_kind), b.company_id);
  return jsonb_build_object('id', v_id, 'kind', p_kind, 'token', v_token,
                            'path', case p_kind when 'public' then '/s/' else '/embed/' end || v_token);
end $$;
comment on function core.insight_board_share(bigint, text, jsonb, bigint, text[], timestamptz) is '@action Share a board without sign-in. public: a link to a snapshot of the rows you see, stored by POST /insights/shares/{id}/snapshot. embed: the board live in an iframe on allowed_origins, run as a read-only agent user (principal_id, core admin only) with locked_params forced. Every card must be verified. Returns the token once: keep it, it is stored hashed.';

create function core.insight_share_revoke(p_share_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare s core.insight_share;
begin
  select * into s from core.insight_share where id = p_share_id;
  if not found then perform core.fail('not_found', format('share %s not found', p_share_id)); end if;
  perform core.require_row('core.insight_share', s.id, 'write');
  if s.revoked_at is not null then perform core.fail('share_revoked', 'the share is already revoked'); end if;
  update core.insight_share set revoked_at = now(), snapshot = null where id = s.id;
  perform core.emit('core.insight_share.revoked', 'core.insight_board', s.board_id, jsonb_build_object('share_id', s.id), s.company_id);
end $$;
comment on function core.insight_share_revoke(bigint) is '@action Revoke a share: its link stops working at once and a public snapshot is deleted. [when revoked_at is null]';

-- ---------------------------------------------------------------------
-- Gateway and worker plumbing (not actions)
-- ---------------------------------------------------------------------
create function core.insight_share_snapshot(p_share_id bigint, p_snapshot jsonb) returns timestamptz language plpgsql set app.action = 'on' as $$
-- the gateway ran the board as the caller (POST /insights/shares/{id}/snapshot) and stores what they saw
declare s core.insight_share;
begin
  select * into s from core.insight_share where id = p_share_id;
  if not found then perform core.fail('not_found', format('share %s not found', p_share_id)); end if;
  perform core.require_row('core.insight_share', s.id, 'write');
  if s.kind <> 'public' then perform core.fail('share_kind_invalid', 'only a public share holds a snapshot; an embed runs live'); end if;
  if s.revoked_at is not null then perform core.fail('share_revoked', 'the share is revoked'); end if;
  update core.insight_share set snapshot = p_snapshot, snapshot_at = now() where id = s.id;
  return now();
end $$;
comment on function core.insight_share_snapshot(bigint, jsonb) is 'Gateway use (POST /insights/shares/{id}/snapshot): stores the board as the share''s owner just saw it, as the public snapshot. Not an action: the rows come from the gateway''s own run.';
revoke execute on function core.insight_share_snapshot(bigint, jsonb) from public;
grant execute on function core.insight_share_snapshot(bigint, jsonb) to erp_api;

create function core.begin_as(p_user_id bigint) returns jsonb language plpgsql as $$
declare u core.app_user; v_companies bigint[];
begin
  if core.uid() is not null then
    raise exception using errcode = '42501', message = 'core.begin_as: a request identity is already set in this transaction';
  end if;
  select * into u from core.app_user where id = p_user_id and active;
  if not found then return null; end if;
  v_companies := array[u.company_id] || array(select uc.company_id from core.user_company uc where uc.user_id = u.id and uc.company_id <> u.company_id order by uc.company_id);
  perform set_config('app.user_id', u.id::text, true), set_config('app.company_ids', array_to_string(v_companies, ','), true),
          set_config('app.lang', coalesce(u.lang, ''), true), set_config('app.key_scope', '', true),
          set_config('app.credential_id', '', true), set_config('app.principal_id', coalesce(u.principal_id::text, ''), true);
  return jsonb_build_object('user_id', u.id, 'login', u.login, 'kind', u.kind, 'company_ids', to_jsonb(v_companies)) || core.user_access();
end $$;
comment on function core.begin_as(bigint) is 'Worker use, on the owner connection only (and core.insight_share_begin for an embed''s agent): sets the transaction''s identity to a user, as core.begin_request does for a key, so a scheduled digest or an embed runs with that user''s roles, companies and row-level security (the caller then sets its role to the returned db_role). Not callable by API roles; refused once an identity is set.';
revoke execute on function core.begin_as(bigint) from public;

create function core.insight_share_open(p_token text) returns jsonb language plpgsql stable security definer set search_path = core, public, pg_temp as $$
declare s core.insight_share;
begin
  select * into s from core.insight_share
   where token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex') and revoked_at is null and (expires_at is null or expires_at > now());
  if not found then return null; end if;
  return jsonb_build_object('id', s.id, 'kind', s.kind, 'board_id', s.board_id, 'locked_params', s.locked_params,
                            'principal_id', s.principal_id, 'allowed_origins', to_jsonb(s.allowed_origins),
                            'snapshot', s.snapshot, 'snapshot_at', s.snapshot_at);
end $$;
comment on function core.insight_share_open(text) is 'Gateway use (/s/{token}): the live share a token opens, with a public share''s snapshot, or null when it is unknown, revoked or expired. Callable by the gateway''s own role only.';
revoke execute on function core.insight_share_open(text) from public;
grant execute on function core.insight_share_open(text) to erp_gateway;

create function core.insight_share_begin(p_token text) returns jsonb language plpgsql security definer set search_path = core, public, pg_temp as $$
-- an embed runs as its own read-only agent and nobody else: the token is the authority, checked again on every request
declare v jsonb := core.insight_share_open(p_token); v_ident jsonb;
begin
  if v is null or v ->> 'kind' <> 'embed' then return null; end if;
  if exists (select 1 from core.user_role ur join core.role_grant g on g.role_id = ur.role_id
              where ur.user_id = (v ->> 'principal_id')::bigint and g.level <> 'read') then
    return null;   -- the agent was given more than reading since the share was made: the embed stops
  end if;
  v_ident := core.begin_as((v ->> 'principal_id')::bigint);
  if v_ident is null then return null; end if;
  return (v - 'snapshot') || jsonb_build_object('db_role', coalesce(v_ident ->> 'db_role', 'erp_api'));
end $$;
comment on function core.insight_share_begin(text) is 'Gateway use (/embed/{token}): for a live embed token, takes on the share''s agent (core.begin_as) for the rest of the transaction and returns the share with the database role to set; null when the token is unknown, revoked or expired, or the agent may now do more than read. Callable by the gateway''s own role only.';
revoke execute on function core.insight_share_begin(text) from public;
grant execute on function core.insight_share_begin(text) to erp_gateway;

create function core.insight_claim(p_limit int default 10)
returns table (delivery_id bigint, kind text, recipient_id bigint, recipient_name text, email text, channel text, chat_url text,
               board_id bigint, question_id bigint, title text, column_name text, op text, threshold numeric, company_id bigint)
language plpgsql as $$
declare r record;
begin
  -- due subscriptions, then due alerts; each claim moves the next run on, so a crash does not resend in a loop
  for r in select s.* from core.insight_subscription s
            where s.active and s.next_run_at <= now() order by s.next_run_at limit p_limit for update skip locked loop
    update core.insight_subscription set next_run_at = greatest(r.next_run_at + r.schedule, now() + r.schedule / 2), last_run_at = now() where id = r.id;
    insert into core.insight_delivery (subscription_id, recipient_id, channel, company_id) values (r.id, r.recipient_id, r.channel, r.company_id)
    returning id into delivery_id;
    return query select delivery_id, 'digest'::text, r.recipient_id, p.name::text, p.email::text, r.channel, d.webhook_url, r.board_id, r.question_id,
                        coalesce(b.title, q.title), null::text, null::text, null::numeric, r.company_id
                   from core.app_user u join core.party p on p.id = u.party_id
                   left join core.insight_board b on b.id = r.board_id
                   left join core.insight_question q on q.id = r.question_id
                   left join core.insight_chat_destination d on d.id = r.chat_destination_id and d.deleted_at is null
                  where u.id = r.recipient_id;
  end loop;
  for r in select a.* from core.insight_alert a
            where a.active and a.next_check_at <= now() order by a.next_check_at limit p_limit for update skip locked loop
    update core.insight_alert set next_check_at = now() + r.check_every where id = r.id;
    insert into core.insight_delivery (alert_id, recipient_id, channel, company_id) values (r.id, r.recipient_id, r.channel, r.company_id)
    returning id into delivery_id;
    return query select delivery_id, 'alert'::text, r.recipient_id, p.name::text, p.email::text, r.channel, d.webhook_url, null::bigint, r.question_id,
                        q.title, r.column_name, r.op, r.threshold, r.company_id
                   from core.app_user u join core.party p on p.id = u.party_id
                   join core.insight_question q on q.id = r.question_id
                   left join core.insight_chat_destination d on d.id = r.chat_destination_id and d.deleted_at is null
                  where u.id = r.recipient_id;
  end loop;
end $$;
comment on function core.insight_claim(integer) is 'Worker use: take the due subscriptions and alert checks (up to p_limit of each), move their next run on, and open a delivery row for each, with what the worker needs to send it. Safe with several workers.';
revoke execute on function core.insight_claim(integer) from public;

create function core.insight_alert_evaluate(p_delivery_id bigint, p_value numeric) returns boolean language plpgsql as $$
-- whether to tell the recipient: only when the value crosses the line (or changes), not at every check while it stays there
declare d core.insight_delivery; a core.insight_alert; v_hit boolean;
begin
  select * into d from core.insight_delivery where id = p_delivery_id;
  select * into a from core.insight_alert where id = d.alert_id for update;
  if not found then return false; end if;
  v_hit := case a.op when '>' then p_value > a.threshold when '>=' then p_value >= a.threshold when '<' then p_value < a.threshold
                     when '<=' then p_value <= a.threshold when '=' then p_value = a.threshold when '!=' then p_value <> a.threshold
                     else a.last_checked_at is not null and p_value is distinct from a.last_value end;
  v_hit := coalesce(v_hit, false);
  update core.insight_alert set last_value = p_value, last_checked_at = now(),
         last_state = case when v_hit then 'triggered' else 'ok' end where id = a.id;
  update core.insight_delivery set value = p_value where id = d.id;
  return v_hit and (a.op = 'changed' or a.last_state is distinct from 'triggered');
end $$;
comment on function core.insight_alert_evaluate(bigint, numeric) is 'Worker use: record the value an alert check found and say whether to tell the recipient: when it crosses the threshold (once, until it is back), or for op changed whenever it differs from the last check.';
revoke execute on function core.insight_alert_evaluate(bigint, numeric) from public;

create function core.insight_result(p_delivery_id bigint, p_status text, p_error text default null, p_rows int default null,
                                    p_summary text default null) returns void language plpgsql as $$
declare d core.insight_delivery; v_entity text; v_entity_id bigint; v_title text;
begin
  select * into d from core.insight_delivery where id = p_delivery_id;
  if not found then return; end if;
  update core.insight_delivery set status = p_status, error = left(p_error, 1000), rows_count = p_rows, finished_at = now() where id = d.id;
  -- in My work: a to-do on the board or question, for the recipient
  if p_status = 'sent' and d.channel = 'in_app' then
    if d.subscription_id is not null then
      select case when s.board_id is not null then 'core.insight_board' else 'core.insight_question' end, coalesce(s.board_id, s.question_id),
             coalesce(b.title, q.title) into v_entity, v_entity_id, v_title
        from core.insight_subscription s left join core.insight_board b on b.id = s.board_id left join core.insight_question q on q.id = s.question_id
       where s.id = d.subscription_id;
    else
      select 'core.insight_question', a.question_id, 'Alert: ' || q.title into v_entity, v_entity_id, v_title
        from core.insight_alert a join core.insight_question q on q.id = a.question_id where a.id = d.alert_id;
    end if;
    if v_entity_id is not null then
      insert into comms.activity (entity, entity_id, type_id, summary, note, owner_id, company_id)
      values (v_entity, v_entity_id, (select id from comms.activity_type where code = 'todo'), left(v_title, 200), left(p_summary, 4000), d.recipient_id, d.company_id);
    end if;
  end if;
end $$;
comment on function core.insight_result(bigint, text, text, integer, text) is 'Worker use: record how a delivery ended (sent, quiet or failed, with the error and the row count); an in_app delivery becomes a to-do for the recipient on the board or question.';
revoke execute on function core.insight_result(bigint, text, text, integer, text) from public;
