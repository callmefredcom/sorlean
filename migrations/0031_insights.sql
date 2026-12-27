-- Insights (sql/35_insights.sql): saved questions, boards with filters, business definitions, subscriptions, alerts,
-- shares and the worker's delivery log, with their actions and the gateway and worker plumbing; and the read and write
-- rules of these tables in core.apply_conventions (questions and boards are their owner's until shared, cards follow
-- their board, definitions are written by curators). New tables and functions only: no existing data changes.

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

-- customers and visitors never see which staff member created, changed or handles a row (as sql/99_finalize.sql does
-- for every table at load); core.apply_conventions then sets the column privileges from these rows
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, n.nspname || '.' || c.relname, a.attname, false, false
  from core.role r
  join core.role_grant g on g.role_id = r.id
  join pg_namespace n on n.nspname = g.domain
  join pg_class c on c.relnamespace = n.oid and c.relkind in ('r', 'v') and c.relname like 'insight\_%'
  join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where r.code in ('portal', 'public')
   and coalesce(obj_description(c.oid), '') !~ '\| flags:.*\minternal\M'
   and (a.attname in ('created_by', 'updated_by')
        or exists (select 1 from pg_constraint k where k.conrelid = c.oid and k.contype = 'f' and k.conkey = array[a.attnum] and k.confrelid = 'core.app_user'::regclass))
on conflict do nothing;


-- the read and write rules of the new tables (sql/99_finalize.sql); bootstrap runs it once the migrations are in
create or replace function core.apply_conventions() returns text language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  -- core tables only administrators may write (configuration and security)
  c_admin_write constant text[] := array['core.rls_rule','core.app_user','core.user_company','core.role','core.role_grant','core.user_role','core.company','core.setting',
        'core.setting_definition','core.sequence','core.job','core.webhook','core.automation','core.hook','core.custom_field','core.currency','core.country',
        'core.region','core.language','core.certificate','core.device','core.audit_log','core.event','core.report_template',
        'core.llm_price','core.llm_call','core.workflow_run','core.workflow_step_run','core.attachment_slot','core.webhook_delivery',
        'core.notification_rule','core.field_permission'];
  -- tables every company shares (security, global configuration, reference data): platform administrators only
  c_platform_write constant text[] := array['core.rls_rule','core.role','core.role_grant','core.setting','core.setting_definition','core.job',
        'core.automation','core.hook','core.custom_field','core.currency','core.country','core.region','core.language','core.llm_price',
        'core.attachment_slot','core.notification_rule','core.field_permission','core.lookup','core.stage','core.unit','core.search_field',
        'core.bank','comms.blocklist','comms.activity_type','comms.alias','comms.chatbot_step'];
  -- tables whose rows belong to a company or, without one, are shared: the shared rows are the platform administrators'
  c_shared_rows constant text[] := array['core.tag','core.currency_rate','core.work_calendar','core.time_off','core.resource',
        'catalog.product','catalog.price_list','catalog.supplier_price','catalog.combo','core.party','core.attachment',
        'accounting.payment_term','accounting.analytic_account','accounting.analytic_rule','comms.template','comms.channel','comms.mail_server',
        'comms.activity','comms.calendar_event','comms.message','crm.team','hr.department','hr.job','hr.leave_type','hr.lunch_supplier',
        'hr.applicant','hr.vehicle','inventory.carrier','inventory.location','inventory.supply_route','inventory.lot','inventory.package',
        'marketing.mailing_list','marketing.campaign','mfg.equipment','mfg.maintenance_request','project.task','sales.loyalty_program',
        'sales.quote_template','web.page','web.visitor','catalog.category','catalog.attribute'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot',
        'core.notification_rule'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text; v_company_write text; v_chain record; v_from text; v_root text; v_i int;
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
    -- administrators' tables: a row shared by every company (no company) is the platform administrators' to change
    v_company_write := case when 'company_id' = any(v_cols) and (v_tbl = any(c_admin_write) or v_tbl = any(c_shared_rows)) and v_tbl <> 'core.user_company'
                            then '(company_id = any((select core.company_ids())::bigint[]) or (company_id is null and (select core.is_platform_admin())))'
                            else v_company end;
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
                        v_company_write, v_dom, v_lw, v_own, v_party);
    end if;
    if v_tbl = any(c_platform_write) then v_write := format('(%s) and (select core.is_platform_admin())', v_write); end if;
    -- a child row (a company's exchange rate under its currency) still keeps to the companies of its company_id
    if v_tbl = any(c_shared_rows) and v_parent.parent is not null then v_write := format('(%s) and %s', v_write, v_company_write); end if;
    -- per-user rows: one's own; saved filters shared by everyone (no user) are read by all and kept by platform administrators
    if v_tbl = 'core.idempotency_key' then
      v_read := '(user_id = (select core.uid()))'; v_write := v_read;
    elsif v_tbl = 'core.saved_filter' then
      v_read  := '(select core.perm_scope(''core'', ''read'')) is not null and (user_id = (select core.uid()) or user_id is null)';
      v_write := '(select core.perm_scope(''core'', ''write'')) is not null and (user_id = (select core.uid()) or (user_id is null and (select core.is_platform_admin())))';
    -- message deliveries are read and written through their message
    elsif v_tbl = 'comms.delivery' then
      v_read  := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_read);
      v_write := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_write);
    end if;
    -- a company's own row, and links of users to companies, are written within one's own companies only
    if v_tbl = 'core.company' then v_write := format('(%s) and (id = any((select core.company_ids())::bigint[]) or (select core.is_platform_admin()))', v_write); end if;
    if v_tbl = 'core.user_company' then v_write := format('(%s) and company_id = any((select core.company_ids())::bigint[])', v_write); end if;
    -- sign-in factors and API keys: one's own, and an administrator's for the people of their companies
    if v_tbl = 'core.credential' then
      v_read  := '((select core.perm_scope(''core'', ''read'')) is not null and user_id = (select core.uid()))'
                 || ' or ((select core.perm_scope(''core'', ''admin'')) is not null and core.user_manageable(user_id))';
      v_write := format('(%s) and core.user_manageable(user_id)', v_write);
    end if;
    -- a company's own card (shared, so the group sees who it trades with) is kept by that company's people
    if v_tbl = 'core.party' then
      v_write := format('(%s) or ((select core.perm_scope(''core'', ''write'')) = ''all'' and company_id is null and id in (select c.party_id from core.company c where c.id = any((select core.company_ids())::bigint[])))', v_write);
      -- and a person sees their own card in every company they work in
      v_read  := format('(%s) or id = (select u.party_id from core.app_user u where u.id = (select core.uid()))', v_read);
    end if;
    -- a party's bank accounts are seen and kept by those who see the party
    if v_tbl = 'core.party_bank_account' then
      v_read  := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_read);
      v_write := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_write);
    end if;
    if v_tbl = any(c_public_read) then v_read := '(select core.uid()) is not null'; end if;
    if v_tbl = 'core.tag' then v_read := '(select core.uid()) is not null and (company_id is null or company_id = any((select core.company_ids())::bigint[]))'; end if;
    -- one's own companies only: a signed-in user of one tenant never lists the others, nor their people
    if v_tbl = 'core.company' then v_read := '(select core.uid()) is not null and id = any((select core.company_ids())::bigint[])'; end if;
    if v_tbl = 'core.app_user' then v_read := '((select core.perm_scope(''core'', ''read'')) = ''all'' and (company_id is null or company_id = any((select core.company_ids())::bigint[]))) or id = (select core.uid())'; end if;
    -- language-model usage: everyone reads their own calls, administrators all calls of their companies
    if v_tbl = 'core.llm_call' then v_read := format('user_id = (select core.uid()) or ((select core.perm_scope(''core'', ''admin'')) is not null and %s)', v_company); end if;
    -- a row attached to another row (message, attachment, tag, activity, audit entry, event ...) is only visible through it
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      v_read  := format('(%s) and %s', v_read, case when v_tbl in ('core.audit_log', 'core.event')
                                                     then '((select core.perm_scope(''core'', ''admin'')) is not null or ' || v_visible || ')'
                                                     else v_visible end)
                 || case when v_tbl = 'core.audit_log' then ' and core.audit_readable(entity, changes)' else '' end;   -- history shows no field hidden from the reader
      -- a translation is changed by whoever may change the row it translates (a shared row: a platform administrator)
      v_write := format('(%s) and %s', v_write, case when v_tbl = 'core.translation' then 'core.can_change(entity, entity_id)' else 'core.can_see(entity, entity_id)' end);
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
    -- insights (the company's own people and agents: a portal reader's party scope is not enough): questions and boards
    -- are their owner's until shared with the company, then kept by curators too; cards and
    -- filters are changed by whoever may change their board; definitions are written by curators; subscriptions and
    -- alerts belong to who set them up and who receives them; shares to who made them; deliveries are read by their recipient
    if v_tbl in ('core.insight_question', 'core.insight_board') then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or is_shared)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or (is_shared and (select core.insight_is_curator())))', v_company);
    elsif v_tbl in ('core.insight_board_card', 'core.insight_board_filter') then
      v_write := format('(select core.perm_scope(''core'', ''write'')) is not null and core.can_change(''core.insight_board'', board_id)');
    elsif v_tbl = 'core.insight_definition' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'')', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (select core.insight_is_curator())', v_company);
    elsif v_tbl in ('core.insight_subscription', 'core.insight_alert') then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
    elsif v_tbl = 'core.insight_chat_destination' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'')', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''admin'')) is not null', v_company);
    elsif v_tbl = 'core.insight_share' then
      v_read  := format('%s and (select core.perm_scope(''core'', ''read'')) in (''all'', ''own'') and (owner_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
      v_write := format('%s and (select core.perm_scope(''core'', ''write'')) is not null and (owner_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
    elsif v_tbl = 'core.insight_delivery' then
      v_read  := format('%s and (recipient_id = (select core.uid()) or (select core.perm_scope(''core'', ''admin'')) is not null)', v_company);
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
    execute format('revoke all on %s from erp_api', v_tbl);
    -- append-only tables are written by the database alone (triggers and definer functions)
    if v_flags !~ '\mappend-only\M' then execute format('grant insert, update, delete on %s to erp_api', v_tbl); end if;
    v_n := v_n + 1;
  end loop;
  if v_missing is not null then raise exception 'tables without a comment: %', v_missing; end if;
  -- a child of a shared row (a shared product's variants, a shared calendar's slots), at any depth, is the platform
  -- administrators' too: its write rule follows its parents up to the table whose rows carry the company
  for v_chain in select entity, parent, parent_col from core.rls_rule where parent is not null order by entity loop
    v_from := format('%s a0', v_chain.parent::regclass); v_root := v_chain.parent; v_i := 0;
    while not v_root = any(c_shared_rows) loop
      select parent, parent_col into r from core.rls_rule where entity = v_root;
      exit when r.parent is null;
      v_i := v_i + 1;
      v_from := v_from || format(' join %s a%s on a%s.id = a%s.%I', r.parent::regclass, v_i, v_i, v_i - 1, r.parent_col);
      v_root := r.parent;
    end loop;
    continue when not v_root = any(c_shared_rows);
    v_write := format('(%s) and exists (select 1 from %s where a0.id = %I and (a%s.company_id is not null or (select core.is_platform_admin())))',
                      (select write_expr from core.rls_rule where entity = v_chain.entity), v_from, v_chain.parent_col, v_i);
    update core.rls_rule set write_expr = v_write where entity = v_chain.entity;
    execute format('drop policy p_insert on %1$s; drop policy p_update on %1$s; drop policy p_delete on %1$s', v_chain.entity::regclass);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_chain.entity::regclass, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_chain.entity::regclass, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_chain.entity::regclass, v_write);
  end loop;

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
