-- =====================================================================
-- SORlean · 27_bank_feeds — bank feeds: a bank journal connected to the
-- bank through a PSD2 account information service, so statement lines
-- arrive without a file.
--   * accounting.bank_feed: one connection per bank journal (pending ->
--     active -> expired / error / revoked)
--   * accounting.bank_feed_create / bank_feed_revoke / bank_feed_select_account
--   * accounting.bank_feed_consent_request / bank_feed_activate: the two
--     halves of the bank's consent flow (the gateway calls the provider
--     between them)
--   * accounting.bank_feed_sync_request (read-only) / bank_feed_record_sync /
--     bank_feed_record_error: what to fetch, and what came back — the
--     transactions are booked by accounting.bank_statement_import (format
--     json, sql/25_bank_import.sql)
--   * job accounting.bank_feed_expire: marks feeds whose consent lapsed
--
-- All rules live here. server/bank_feeds.py is transport only: it signs the
-- provider requests, turns the provider's transactions into the neutral json
-- statement format and calls these actions (POST /accounting/bank_feeds/{id}/connect
-- and /sync). Fetching needs HTTP, so a sync cannot run as a core.job: it runs on
-- demand or from an external scheduler that calls the sync endpoint.
--
-- Provider: Enable Banking (https://enablebanking.com), an account information
-- aggregator with self-service sign-up and a public REST API:
--   API reference  https://enablebanking.com/docs/api/reference/
--   Quick start    https://enablebanking.com/docs/api/quick-start/
-- The bank is an ASPSP identified by its name and country (GET /aspsps?country=..),
-- written here as institution_id '<country>:<name>', e.g. 'FI:Nordea', 'BE:KBC'.
-- Consent length: PSD2 RTS, Commission Delegated Regulation (EU) 2018/389,
-- art. 10a as inserted by Delegated Regulation (EU) 2022/2360: the customer
-- renews account access at most every 180 days.
-- https://eur-lex.europa.eu/eli/reg_del/2022/2360/oj
-- =====================================================================

-- written as = any (array[..]) so the single value stays a list (an enum) in the contract; add providers to the array
create domain accounting.bank_feed_provider as text check (value = any (array['enablebanking']));
comment on domain accounting.bank_feed_provider is 'Account information service a bank feed goes through: enablebanking (Enable Banking API).';

create table accounting.bank_feed (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  journal_id bigint not null references accounting.journal,
  provider   text not null default 'enablebanking' check (provider = any (array['enablebanking'])),
  institution_id   text not null,
  institution_name text,
  consent_reference text,
  consent_expires_at timestamptz,
  state      text not null default 'pending' check (state in ('pending','active','expired','revoked','error')),
  last_sync_at timestamptz,
  last_error text,
  account_external_id text,
  accounts   jsonb not null default '[]',
  consent_token text
);
comment on table accounting.bank_feed is 'Connection of a bank journal to its bank through a PSD2 account information service: statement lines are fetched from the bank and imported like a statement file. Created with accounting.bank_feed_create, connected with POST /accounting/bank_feeds/{id}/connect, fetched with POST /accounting/bank_feeds/{id}/sync. | flags: audited';
comment on column accounting.bank_feed.journal_id is '[action-only] The bank journal the lines are imported into. One live (not revoked) feed per journal.';
comment on column accounting.bank_feed.provider is '[action-only] Account information service: enablebanking.';
comment on column accounting.bank_feed.institution_id is '[action-only] The bank at the provider. Enable Banking: <country>:<bank name> as listed by GET /aspsps, e.g. FI:Nordea.';
comment on column accounting.bank_feed.institution_name is 'Bank name shown to people.';
comment on column accounting.bank_feed.consent_reference is '[action-only] The provider''s reference of the consent (Enable Banking session id).';
comment on column accounting.bank_feed.consent_expires_at is '[action-only] When the bank''s consent ends; the feed turns expired and must be connected again (at most 180 days under PSD2).';
comment on column accounting.bank_feed.state is '[action-only] pending (created, consent not given yet) -> active (connected) -> expired (consent lapsed or withdrawn at the bank) / error (last fetch failed, last_error says why) / revoked (stopped for good).';
comment on column accounting.bank_feed.last_sync_at is '[action-only] When transactions were last imported.';
comment on column accounting.bank_feed.last_error is '[action-only] code: message of the last failure; cleared by the next successful sync.';
comment on column accounting.bank_feed.account_external_id is '[action-only] The provider''s id of the bank account fetched (Enable Banking account uid). Chosen by IBAN when the consent covers several accounts.';
comment on column accounting.bank_feed.accounts is '[action-only] Accounts covered by the consent: [{uid, iban, currency, name}].';
comment on column accounting.bank_feed.consent_token is '[action-only] One-time value sent to the bank as the authorization state and checked when the person comes back; never returned by the API.';
comment on column accounting.bank_feed.company_id is 'Company of the bank journal, set from it by accounting.bank_feed_create.';

create unique index bank_feed_journal_live on accounting.bank_feed (journal_id) where state <> 'revoked';

insert into core.search_field (entity, field, weight, position) values
  ('accounting.bank_feed', 'institution_name', 'A', 1), ('accounting.bank_feed', 'institution_id', 'B', 2);

-- the journal's own IBAN, normalised (upper case, no spaces), or null
create function accounting.bank_feed_journal_iban(p_journal_id bigint) returns text language sql stable as $$
  select nullif(upper(regexp_replace(b.account_number, '\s', '', 'g')), '')
    from accounting.journal j join core.party_bank_account b on b.id = j.bank_account_id where j.id = p_journal_id
$$;
comment on function accounting.bank_feed_journal_iban(bigint) is 'The IBAN of a journal''s bank account without spaces, upper case; null when the journal has none.';

create function accounting.bank_feed_summary(f accounting.bank_feed) returns jsonb language sql stable as $$
  select jsonb_build_object('feed_id', f.id, 'journal_id', f.journal_id, 'provider', f.provider, 'institution_id', f.institution_id,
                            'institution_name', f.institution_name, 'state', f.state, 'consent_reference', f.consent_reference,
                            'consent_expires_at', f.consent_expires_at, 'account_external_id', f.account_external_id,
                            'last_sync_at', f.last_sync_at, 'last_error', f.last_error)
$$;
comment on function accounting.bank_feed_summary(accounting.bank_feed) is 'The public fields of a bank feed as returned by the bank feed actions (never the consent token).';

-- ---------------------------------------------------------------------
-- Create, revoke
-- ---------------------------------------------------------------------
create function accounting.bank_feed_create(p_journal_id bigint, p_provider accounting.bank_feed_provider, p_institution_id text,
                                            p_institution_name text default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare j accounting.journal; f accounting.bank_feed; v_inst text := btrim(p_institution_id);
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal', p_journal_id, 'write');
  select * into j from accounting.journal where id = p_journal_id;
  if j.type <> 'bank' then
    perform core.fail('journal_not_bank', format('journal %s is a %s journal', j.code, j.type), 'Connect a bank journal (type bank).', 'journal_id');
  end if;
  if p_provider is null then
    perform core.fail('provider_required', 'p_provider is required', 'Use enablebanking.', 'provider');
  end if;
  if v_inst is null or v_inst !~ '^[A-Z]{2}:\S.*$' then
    perform core.fail('institution_invalid', format('%s is not a bank of the provider', coalesce(p_institution_id, 'null')),
                      'Write the bank as <country>:<name> as the provider lists it, e.g. FI:Nordea or BE:KBC.', 'institution_id');
  end if;
  if exists (select 1 from accounting.bank_feed where journal_id = j.id and state <> 'revoked') then
    perform core.fail('bank_feed_exists', format('journal %s already has a bank feed', j.code),
                      'Revoke the existing feed (accounting.bank_feed_revoke) before creating another one.', 'journal_id');
  end if;
  insert into accounting.bank_feed (company_id, journal_id, provider, institution_id, institution_name)
  values (j.company_id, j.id, p_provider, v_inst, coalesce(nullif(btrim(p_institution_name), ''), substr(v_inst, 4)))
  returning * into f;
  perform core.emit('accounting.bank_feed.created', 'accounting.bank_feed', f.id,
                    jsonb_build_object('journal_id', j.id, 'provider', f.provider, 'institution_id', f.institution_id), f.company_id);
  return accounting.bank_feed_summary(f) || jsonb_build_object('connect', format('POST /accounting/bank_feeds/%s/connect', f.id));
end $$;
comment on function accounting.bank_feed_create(bigint, accounting.bank_feed_provider, text, text) is
  '@action Create a bank feed for a bank journal (state pending): p_institution_id names the bank as <country>:<name>, e.g. BE:KBC. Then connect it with POST /accounting/bank_feeds/{id}/connect. Returns {feed_id, journal_id, provider, institution_id, institution_name, state, ...}. One live feed per journal.';

create function accounting.bank_feed_revoke(p_feed_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed;
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state = 'revoked' then
    perform core.fail('bank_feed_revoked', 'the bank feed is already revoked', 'Create a new feed to connect the journal again.');
  end if;
  update accounting.bank_feed set state = 'revoked', consent_token = null where id = f.id returning * into f;
  perform core.emit('accounting.bank_feed.revoked', 'accounting.bank_feed', f.id, jsonb_build_object('journal_id', f.journal_id), f.company_id);
  return accounting.bank_feed_summary(f);
end $$;
comment on function accounting.bank_feed_revoke(bigint) is
  '@action Stop a bank feed for good: nothing is fetched any more and the journal can get a new feed. Lines already imported stay. This action does not contact the bank: POST /accounting/bank_feeds/{id}/revoke also closes the consent at the provider; otherwise it ends at consent_expires_at, or earlier if withdrawn in online banking. [when state in (pending, active, expired, error)]';

-- ---------------------------------------------------------------------
-- Consent: request (before the bank) and activate (after the bank)
-- ---------------------------------------------------------------------
create function accounting.bank_feed_consent_request(p_feed_id bigint, p_valid_days int default 90)
returns jsonb language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; v_token text := encode(gen_random_bytes(18), 'hex');
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state = 'revoked' then
    perform core.fail('bank_feed_revoked', 'the bank feed is revoked', 'Create a new feed to connect the journal again.');
  end if;
  if p_valid_days is null or p_valid_days not between 1 and 180 then
    perform core.fail('consent_days_invalid', format('%s days is not a valid consent length', coalesce(p_valid_days::text, 'null')),
                      'PSD2 consents last 1 to 180 days.', 'valid_days');
  end if;
  update accounting.bank_feed set consent_token = v_token where id = f.id;
  return jsonb_build_object('feed_id', f.id, 'provider', f.provider, 'institution_id', f.institution_id,
                            'aspsp', jsonb_build_object('country', left(f.institution_id, 2), 'name', substr(f.institution_id, 4)),
                            'authorization_state', v_token, 'valid_until', date_trunc('second', now()) + make_interval(days => p_valid_days),
                            'psu_type', 'business');
end $$;
comment on function accounting.bank_feed_consent_request(bigint, int) is
  '@action Start the bank''s consent for a feed: returns what the provider needs to build the consent link ({feed_id, provider, aspsp: {country, name}, authorization_state, valid_until, psu_type}). The authorization state is single-use and checked by accounting.bank_feed_activate. Used by POST /accounting/bank_feeds/{id}/connect. [when state in (pending, active, expired, error)]';

create function accounting.bank_feed_activate(p_feed_id bigint, p_authorization_state text, p_consent_reference text,
                                              p_consent_expires_at timestamptz, p_accounts jsonb, p_account_external_id text default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; v_iban text; v_accounts jsonb; v_pick text; v_n int; v_warning text;
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state = 'revoked' then
    perform core.fail('bank_feed_revoked', 'the bank feed is revoked', 'Create a new feed to connect the journal again.');
  end if;
  if f.consent_token is null or p_authorization_state is distinct from f.consent_token then
    perform core.fail('consent_state_mismatch', 'the bank''s answer does not belong to the consent started for this feed',
                      'Start again with POST /accounting/bank_feeds/{id}/connect and complete the consent at the bank once.', 'authorization_state');
  end if;
  if nullif(btrim(p_consent_reference), '') is null then
    perform core.fail('consent_reference_required', 'the provider returned no consent reference', null, 'consent_reference');
  end if;
  if jsonb_typeof(p_accounts) is distinct from 'array' then
    perform core.fail('accounts_invalid', 'p_accounts must be an array of {uid, iban, currency, name}', null, 'accounts');
  end if;
  -- normalise the accounts: uid required, IBAN without spaces
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('uid', a ->> 'uid',
                    'iban', nullif(upper(regexp_replace(coalesce(a ->> 'iban', ''), '\s', '', 'g')), ''),
                    'currency', a ->> 'currency', 'name', a ->> 'name'))), '[]')
    into v_accounts from jsonb_array_elements(p_accounts) a where nullif(a ->> 'uid', '') is not null;
  v_n := jsonb_array_length(v_accounts);
  if v_n = 0 then
    perform core.fail('consent_no_account', 'the consent covers no bank account', 'Connect again and select the account at the bank.');
  end if;
  v_iban := accounting.bank_feed_journal_iban(f.journal_id);
  if p_account_external_id is not null then
    select a ->> 'uid' into v_pick from jsonb_array_elements(v_accounts) a where a ->> 'uid' = p_account_external_id;
    if v_pick is null then
      perform core.fail('bank_feed_account_unknown', format('account %s is not covered by the consent', p_account_external_id), null, 'account_external_id');
    end if;
  elsif v_iban is not null then
    select a ->> 'uid' into v_pick from jsonb_array_elements(v_accounts) a where a ->> 'iban' = v_iban;
    if v_pick is null then
      v_warning := format('The consent does not cover the journal''s account %s; choose an account with accounting.bank_feed_select_account or connect again.', v_iban);
    end if;
  elsif v_n = 1 then
    v_pick := v_accounts -> 0 ->> 'uid';
  else
    v_warning := 'The consent covers several accounts; choose one with accounting.bank_feed_select_account.';
  end if;
  update accounting.bank_feed set state = 'active', consent_reference = btrim(p_consent_reference), consent_expires_at = p_consent_expires_at,
         accounts = v_accounts, account_external_id = v_pick, consent_token = null, last_error = null
   where id = f.id returning * into f;
  perform core.emit('accounting.bank_feed.connected', 'accounting.bank_feed', f.id,
                    jsonb_build_object('journal_id', f.journal_id, 'consent_expires_at', f.consent_expires_at, 'accounts', v_n), f.company_id);
  return accounting.bank_feed_summary(f) || jsonb_build_object('accounts', v_accounts, 'needs_account', v_pick is null)
         || case when v_warning is null then '{}'::jsonb else jsonb_build_object('warning', v_warning) end;
end $$;
comment on function accounting.bank_feed_activate(bigint, text, text, timestamptz, jsonb, text) is
  '@action Record the consent given at the bank: checks the single-use authorization state, stores the consent reference, its end and the accounts it covers ([{uid, iban, currency, name}]), and picks the account to fetch (p_account_external_id, else the one with the journal''s IBAN, else the only one). The feed becomes active; needs_account is true when no account could be picked. Used by POST /accounting/bank_feeds/{id}/connect. [when state in (pending, active, expired, error)]';

create function accounting.bank_feed_select_account(p_feed_id bigint, p_account_external_id text) returns jsonb
language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; a jsonb; v_iban text;
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state not in ('active', 'error') then
    perform core.fail('bank_feed_not_active', format('the bank feed is %s', f.state), 'Connect the feed first.');
  end if;
  select x into a from jsonb_array_elements(f.accounts) x where x ->> 'uid' = p_account_external_id;
  if a is null then
    perform core.fail('bank_feed_account_unknown', format('account %s is not covered by the consent', coalesce(p_account_external_id, 'null')),
                      format('Accounts covered: %s.', coalesce((select string_agg(coalesce(x ->> 'iban', x ->> 'uid'), ', ') from jsonb_array_elements(f.accounts) x), 'none')),
                      'account_external_id');
  end if;
  v_iban := accounting.bank_feed_journal_iban(f.journal_id);
  if v_iban is not null and a ->> 'iban' is distinct from v_iban then
    perform core.fail('bank_account_mismatch', format('account %s is not the journal''s account %s', coalesce(a ->> 'iban', p_account_external_id), v_iban),
                      'Pick the account with the journal''s IBAN, or change the journal''s bank account.', 'account_external_id');
  end if;
  update accounting.bank_feed set account_external_id = p_account_external_id where id = f.id returning * into f;
  return accounting.bank_feed_summary(f);
end $$;
comment on function accounting.bank_feed_select_account(bigint, text) is
  '@action Choose which account of the consent a feed fetches (a uid from the feed''s accounts), when the consent covers several. It must carry the journal''s IBAN when the journal has one. [when state in (active, error)]';

-- ---------------------------------------------------------------------
-- Sync: what to fetch, and what came back
-- ---------------------------------------------------------------------
create function accounting.bank_feed_sync_request(p_feed_id bigint) returns jsonb language plpgsql stable as $$
declare f record; v_currency_id bigint; a jsonb; v_from date;
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  -- runs as the caller (read-only): name the columns, the consent token is not readable through the API
  select id, company_id, journal_id, provider, state, consent_reference, consent_expires_at, account_external_id, accounts, last_sync_at
    into f from accounting.bank_feed where id = p_feed_id;
  if f.state not in ('active', 'error') then
    perform core.fail('bank_feed_not_active', format('the bank feed is %s', f.state),
                      case f.state when 'revoked' then 'Create a new feed to connect the journal again.'
                                   else 'Connect it with POST /accounting/bank_feeds/{id}/connect.' end);
  end if;
  if f.consent_expires_at is not null and f.consent_expires_at <= now() then
    perform core.fail('bank_feed_consent_expired', format('the bank''s consent ended on %s', f.consent_expires_at::date),
                      'Renew it with POST /accounting/bank_feeds/{id}/connect.');
  end if;
  if f.account_external_id is null then
    perform core.fail('bank_feed_account_missing', 'no bank account chosen for the feed', 'Choose one with accounting.bank_feed_select_account.', 'account_external_id');
  end if;
  select currency_id into v_currency_id from accounting.journal where id = f.journal_id;
  select x into a from jsonb_array_elements(f.accounts) x where x ->> 'uid' = f.account_external_id;
  -- from the last sync with a 3-day overlap (late bookings; duplicates are skipped by external id),
  -- the first time the last 90 days (what banks give without a fresh authentication)
  v_from := coalesce(f.last_sync_at::date - 3, current_date - 90);
  return jsonb_build_object('feed_id', f.id, 'provider', f.provider, 'journal_id', f.journal_id, 'consent_reference', f.consent_reference,
                            'account_external_id', f.account_external_id,
                            'iban', coalesce(a ->> 'iban', accounting.bank_feed_journal_iban(f.journal_id)),
                            'currency', coalesce(a ->> 'currency', (select code from core.currency where id = coalesce(v_currency_id, (select currency_id from core.company where id = f.company_id)))),
                            'date_from', v_from, 'date_to', current_date);
end $$;
comment on function accounting.bank_feed_sync_request(bigint) is
  '@action What to fetch for a feed: {feed_id, provider, journal_id, consent_reference, account_external_id, iban, currency (of the chosen bank account, else of the journal), date_from, date_to}, after checking you may change the feed and that it is active, its consent current and its account chosen. Used by POST /accounting/bank_feeds/{id}/sync. Read-only.';

create function accounting.bank_feed_record_sync(p_feed_id bigint, p_payload jsonb) returns jsonb
language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; r jsonb; v_state text; v_msg text; v_code text; v_hint text; st jsonb; v_bal jsonb; v_out jsonb := '[]';
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state not in ('active', 'error') then
    perform core.fail('bank_feed_not_active', format('the bank feed is %s', f.state), 'Connect it with POST /accounting/bank_feeds/{id}/connect.');
  end if;
  if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_typeof(p_payload -> 'transactions') is distinct from 'array' then
    perform core.fail('payload_invalid', 'the payload is not a json statement', 'Send {account: {iban, currency}, transactions: [...]} (format json of accounting.bank_statement_import).', 'payload');
  end if;
  begin
    perform core.trust_begin();
    r := accounting.bank_statement_import(f.journal_id, p_payload::text, 'json',
                                          format('bank-feed-%s-%s.json', f.id, to_char(now(), 'YYYYMMDD-HH24MISS')));
    perform core.trust_end();
  exception when sqlstate 'ERP01' or data_exception or integrity_constraint_violation then
    -- the bank's data was refused: keep the reason on the feed (the import itself is rolled back)
    get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_code = pg_exception_detail, v_hint = pg_exception_hint;
    v_code := case when v_state = 'ERP01' then v_code else 'import_failed' end;
    v_msg := case when v_state = 'ERP01' then regexp_replace(v_msg, '^[a-z0-9_]+: ', '') else v_msg end;
    update accounting.bank_feed set state = 'error', last_error = v_code || ': ' || v_msg where id = f.id returning * into f;
    perform core.emit('accounting.bank_feed.failed', 'accounting.bank_feed', f.id, jsonb_build_object('code', v_code, 'message', v_msg), f.company_id);
    return accounting.bank_feed_summary(f) || jsonb_build_object('imported', 0,
             'error', jsonb_strip_nulls(jsonb_build_object('code', v_code, 'detail', v_msg, 'hint', nullif(v_hint, ''))));
  end;
  -- the bank's closing balance is the truth: when transactions of the window were imported before (the windows overlap),
  -- the statement opens at the closing balance less the lines it actually holds, so it balances and chains to the previous one
  if p_payload #>> '{statement,closing_balance}' is not null and r ? 'statements' then
    for st in select x from jsonb_array_elements(r -> 'statements') x loop
      update accounting.bank_statement s
         set opening_balance = s.closing_balance - coalesce((select sum(l.amount) from accounting.bank_statement_line l where l.statement_id = s.id), 0)
       where s.id = (st ->> 'id')::bigint and s.state = 'draft' and s.closing_balance is not null
      returning jsonb_build_object('opening_balance', s.opening_balance, 'balance_ok', s.balance_ok) into v_bal;
      v_out := v_out || (st || coalesce(v_bal, '{}'));
    end loop;
    r := jsonb_set(r, '{statements}', v_out);
  end if;
  update accounting.bank_feed set state = 'active', last_sync_at = now(), last_error = null where id = f.id returning * into f;
  perform core.emit('accounting.bank_feed.synced', 'accounting.bank_feed', f.id,
                    jsonb_build_object('imported', r -> 'imported', 'duplicates', r -> 'duplicates'), f.company_id);
  return coalesce(r, '{}') || accounting.bank_feed_summary(f);
end $$;
comment on function accounting.bank_feed_record_sync(bigint, jsonb) is
  '@action Import transactions fetched from the bank (the json statement format: {account: {iban, currency}, statement?, transactions: [...]}) into the feed''s journal through accounting.bank_statement_import, skipping those already imported. With payload.statement.closing_balance (the bank''s booked balance), each statement created opens at that balance less the lines it holds, so lines imported before (overlapping windows) do not unbalance it. Success: the import result plus the feed (state active, last_sync_at). When the bank''s data is refused, nothing is imported, the feed turns error with last_error, and the result carries error {code, detail, hint}. Used by POST /accounting/bank_feeds/{id}/sync. [when state in (active, error)]';

create function accounting.bank_feed_record_error(p_feed_id bigint, p_code text, p_message text) returns jsonb
language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; v_code text := coalesce(nullif(btrim(p_code), ''), 'provider_error');
begin
  perform core.require_row('accounting.bank_feed', p_feed_id, 'write');
  select * into f from accounting.bank_feed where id = p_feed_id for update;
  if f.state = 'revoked' then   -- e.g. closing the consent at the provider failed after the revoke: keep the reason only
    update accounting.bank_feed set last_error = left(v_code || ': ' || coalesce(p_message, ''), 500) where id = f.id returning * into f;
    return accounting.bank_feed_summary(f);
  end if;
  update accounting.bank_feed
     set state = case when v_code in ('consent_expired', 'consent_revoked') then 'expired' else 'error' end,
         last_error = left(v_code || ': ' || coalesce(p_message, ''), 500)
   where id = f.id returning * into f;
  perform core.emit('accounting.bank_feed.failed', 'accounting.bank_feed', f.id, jsonb_build_object('code', v_code, 'message', p_message), f.company_id);
  return accounting.bank_feed_summary(f);
end $$;
comment on function accounting.bank_feed_record_error(bigint, text, text) is
  '@action Record that the provider refused or failed a request for a feed: consent_expired or consent_revoked turn it expired (connect again), any other code turns it error; on a revoked feed only last_error is kept. Used by the bank feed endpoints.';

-- ---------------------------------------------------------------------
-- Daily job: consents that ended
-- ---------------------------------------------------------------------
create function accounting.bank_feed_expire() returns int language plpgsql set app.action = 'on' as $$
declare f accounting.bank_feed; n int := 0;
begin
  for f in update accounting.bank_feed set state = 'expired'
            where state in ('active', 'error') and consent_expires_at <= now() returning * loop
    perform core.emit('accounting.bank_feed.expired', 'accounting.bank_feed', f.id,
                      jsonb_build_object('journal_id', f.journal_id, 'consent_expires_at', f.consent_expires_at), f.company_id);
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function accounting.bank_feed_expire() is 'Daily job: marks bank feeds whose consent has ended as expired (event accounting.bank_feed.expired). Returns how many.';
insert into core.job (name, command, schedule) values ('accounting.bank_feed_expire', 'select accounting.bank_feed_expire()', '1 day');
