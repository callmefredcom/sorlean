\set ON_ERROR_STOP 1
-- Bank feeds: creation, the consent flow (request -> activate), account choice, sync bookkeeping, errors, expiry, revoke.
-- The imports themselves go through accounting.bank_statement_import (sql/25_bank_import.sql); that part is skipped with
-- a NOTICE when the function is not loaded.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text; v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_detail = pg_exception_detail, v_state = returned_sqlstate; end;
  if coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success') <> p_code then
    raise exception 'ASSERT % : expected %, got %', msg, p_code, coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success');
  end if;
  raise notice 'ok  %', msg;
end $$;
-- an action-only column may change inside an action context only: the tests set it up like an action would
create or replace function pg_temp.backdate(p_feed bigint, p_at timestamptz) returns void language plpgsql set app.action = 'on' as $$
begin update accounting.bank_feed set consent_expires_at = p_at where id = p_feed; end $$;

-- two bank journals of Acme: FEED1 with an IBAN (written with spaces), FEED2 without
create temp table bf (k text primary key, v bigint);
do $$
declare v_acc bigint;
begin
  insert into core.party_bank_account (party_id, account_number, company_id) values (1, 'BE68 5390 0754 7034', 1) returning id into v_acc;
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id, bank_account_id)
  values (1, 'FEED1', 'Feed bank', 'bank', 7, 8, v_acc) returning id into v_acc;
  insert into bf values ('j1', v_acc);
  insert into accounting.journal (company_id, code, name, type, default_account_id, suspense_account_id)
  values (1, 'FEED2', 'Feed bank 2', 'bank', 7, 8) returning id into v_acc;
  insert into bf values ('j2', v_acc);
end $$;

-- ===================================================================== create
select pg_temp.fails($$select accounting.bank_feed_create(4, 'enablebanking', 'BE:KBC')$$, 'journal_not_bank', 'a feed needs a bank journal');
select pg_temp.fails(format($$select accounting.bank_feed_create(%s, 'enablebanking', 'KBC')$$, (select v from bf where k = 'j1')),
                     'institution_invalid', 'the bank must be written <country>:<name>');
select pg_temp.fails(format($$select accounting.bank_feed_create(%s, 'plaid', 'BE:KBC')$$, (select v from bf where k = 'j1')),
                     '23514', 'an unknown provider is refused by the domain');
insert into bf select 'f1', (accounting.bank_feed_create((select v from bf where k = 'j1'), 'enablebanking', 'BE:KBC') ->> 'feed_id')::bigint;
select pg_temp.eq((select state || '|' || institution_name || '|' || provider from accounting.bank_feed where id = (select v from bf where k = 'f1')),
                  'pending|KBC|enablebanking', 'feed created pending, bank name taken from the institution id');
select pg_temp.eq((select count(*) from core.event where topic = 'accounting.bank_feed.created' and entity_id = (select v from bf where k = 'f1')), 1::bigint,
                  'created event emitted');
select pg_temp.fails(format($$select accounting.bank_feed_create(%s, 'enablebanking', 'BE:Belfius')$$, (select v from bf where k = 'j1')),
                     'bank_feed_exists', 'one live feed per journal');
select pg_temp.fails(format($$update accounting.bank_feed set state = 'active' where id = %s$$, (select v from bf where k = 'f1')),
                     'action_only', 'state changes only through the actions');
select pg_temp.eq(has_column_privilege('erp_api', 'accounting.bank_feed', 'consent_token', 'select'), false, 'the consent token is not readable through the API');
select pg_temp.eq(has_column_privilege('erp_api', 'accounting.bank_feed', 'consent_reference', 'select'), true, 'the consent reference is readable through the API');

-- ===================================================================== consent
select pg_temp.fails(format($$select accounting.bank_feed_sync_request(%s)$$, (select v from bf where k = 'f1')), 'bank_feed_not_active', 'a pending feed cannot sync');
select pg_temp.fails(format($$select accounting.bank_feed_record_sync(%s, '{"transactions": []}')$$, (select v from bf where k = 'f1')),
                     'bank_feed_not_active', 'nothing is recorded for a pending feed');
select pg_temp.fails(format($$select accounting.bank_feed_consent_request(%s, 200)$$, (select v from bf where k = 'f1')), 'consent_days_invalid',
                     'consents last at most 180 days');
create temp table cr as select accounting.bank_feed_consent_request((select v from bf where k = 'f1')) r;
select pg_temp.eq((select (r -> 'aspsp' ->> 'country') || ':' || (r -> 'aspsp' ->> 'name') || '|' || length(r ->> 'authorization_state') || '|' || (r ->> 'psu_type') from cr),
                  'BE:KBC|36|business', 'consent request gives the bank, a random authorization state and the PSU type');
select pg_temp.eq((select ((r ->> 'valid_until')::timestamptz - now()) between interval '89 days 23 hours' and interval '90 days' from cr), true,
                  'consent requested for 90 days by default');
select pg_temp.fails(format($$select accounting.bank_feed_activate(%s, 'forged', 'sess-1', now() + interval '90 days', '[{"uid": "a1", "iban": "BE68539007547034"}]')$$,
                            (select v from bf where k = 'f1')), 'consent_state_mismatch', 'an answer with another authorization state is refused');
select pg_temp.fails(format($$select accounting.bank_feed_activate(%s, %L, 'sess-1', now() + interval '90 days', '[]')$$,
                            (select v from bf where k = 'f1'), (select r ->> 'authorization_state' from cr)), 'consent_no_account', 'a consent without accounts is refused');
create temp table act as select accounting.bank_feed_activate((select v from bf where k = 'f1'), (select r ->> 'authorization_state' from cr), 'sess-1',
  now() + interval '90 days', '[{"uid": "a-other", "iban": "BE71 0961 2345 6769", "currency": "EUR"}, {"uid": "a-main", "iban": "be68 5390 0754 7034", "currency": "EUR", "name": "Current"}]') r;
select pg_temp.eq((select r ->> 'state' || '|' || (r ->> 'account_external_id') || '|' || (r ->> 'needs_account') || '|' || jsonb_array_length(r -> 'accounts') from act),
                  'active|a-main|false|2', 'activation picks the account with the journal''s IBAN');
select pg_temp.eq((select consent_token is null and consent_reference = 'sess-1' and accounts -> 1 ->> 'iban' = 'BE68539007547034'
                     from accounting.bank_feed where id = (select v from bf where k = 'f1')), true, 'token cleared, consent and normalised accounts stored');
select pg_temp.fails(format($$select accounting.bank_feed_activate(%s, %L, 'sess-2', now() + interval '90 days', '[{"uid": "a-main", "iban": "BE68539007547034"}]')$$,
                            (select v from bf where k = 'f1'), (select r ->> 'authorization_state' from cr)), 'consent_state_mismatch', 'the authorization state is single-use');
select pg_temp.eq((select count(*) from core.event where topic = 'accounting.bank_feed.connected' and entity_id = (select v from bf where k = 'f1')), 1::bigint,
                  'connected event emitted');

-- ===================================================================== sync request, account choice
-- the read-only action runs as the caller: as the API role, which cannot read the consent token
select v as f1 from bf where k = 'f1' \gset
begin;
set local role erp_api;
select accounting.bank_feed_sync_request(:f1) ->> 'account_external_id' as sr_account \gset
commit;
select pg_temp.eq(:'sr_account'::text, 'a-main', 'the sync request works as the API role');
select pg_temp.eq((select (r ->> 'date_from')::date = current_date - 90 and r ->> 'iban' = 'BE68539007547034' and r ->> 'account_external_id' = 'a-main'
                          and r ->> 'consent_reference' = 'sess-1' and r ->> 'currency' ~ '^[A-Z]{3}$'
                     from (select accounting.bank_feed_sync_request((select v from bf where k = 'f1')) r) x), true,
                  'first sync asks for the last 90 days of the chosen account');
select pg_temp.fails(format($$select accounting.bank_feed_select_account(%s, 'a-other')$$, (select v from bf where k = 'f1')), 'bank_account_mismatch',
                     'the account must carry the journal''s IBAN');
select pg_temp.fails(format($$select accounting.bank_feed_select_account(%s, 'nope')$$, (select v from bf where k = 'f1')), 'bank_feed_account_unknown',
                     'only accounts of the consent can be chosen');

insert into bf select 'f2', (accounting.bank_feed_create((select v from bf where k = 'j2'), 'enablebanking', 'FI:Nordea', 'Nordea Business') ->> 'feed_id')::bigint;
select pg_temp.eq((select (accounting.bank_feed_activate((select v from bf where k = 'f2'),
                     (accounting.bank_feed_consent_request((select v from bf where k = 'f2'), 30) ->> 'authorization_state'), 'sess-9', now() + interval '30 days',
                     '[{"uid": "n1", "iban": "FI2112345600000785"}, {"uid": "n2", "iban": "FI5542345670000081"}]') ->> 'needs_account')),
                  'true', 'several accounts and no journal IBAN: the feed asks which account');
select pg_temp.fails(format($$select accounting.bank_feed_sync_request(%s)$$, (select v from bf where k = 'f2')), 'bank_feed_account_missing',
                     'no sync before an account is chosen');
select pg_temp.eq((select accounting.bank_feed_select_account((select v from bf where k = 'f2'), 'n2') ->> 'account_external_id'), 'n2',
                  'account chosen among the consent''s accounts');

-- ===================================================================== errors, expiry
select pg_temp.fails(format($$select accounting.bank_feed_record_sync(%s, '[1, 2]')$$, (select v from bf where k = 'f2')), 'payload_invalid',
                     'a payload that is not a json statement is refused');
select pg_temp.eq((select r ->> 'state' || '|' || (r ->> 'last_error')
                     from (select accounting.bank_feed_record_error((select v from bf where k = 'f2'), 'provider_unreachable', 'timed out') r) x),
                  'error|provider_unreachable: timed out', 'a provider failure turns the feed error with the reason');
select pg_temp.eq((select accounting.bank_feed_sync_request((select v from bf where k = 'f2')) ->> 'feed_id')::bigint, (select v from bf where k = 'f2'),
                  'a feed in error can be synced again');
select pg_temp.eq((select accounting.bank_feed_record_error((select v from bf where k = 'f2'), 'consent_revoked', 'the customer withdrew access') ->> 'state'),
                  'expired', 'a consent withdrawn at the bank turns the feed expired');
select pg_temp.fails(format($$select accounting.bank_feed_sync_request(%s)$$, (select v from bf where k = 'f2')), 'bank_feed_not_active',
                     'an expired feed must be connected again');
select pg_temp.backdate((select v from bf where k = 'f1'), now() - interval '1 minute');
select pg_temp.fails(format($$select accounting.bank_feed_sync_request(%s)$$, (select v from bf where k = 'f1')), 'bank_feed_consent_expired',
                     'a consent past its end cannot be used');
select pg_temp.eq(accounting.bank_feed_expire(), 1, 'the daily job expires the lapsed consent');
select pg_temp.eq((select state from accounting.bank_feed where id = (select v from bf where k = 'f1')), 'expired', 'feed marked expired');
select pg_temp.eq((select count(*) from core.job where name = 'accounting.bank_feed_expire' and schedule = '1 day'), 1::bigint, 'expiry job registered daily');
-- renewal: a new consent on the same feed
select pg_temp.eq((select accounting.bank_feed_activate((select v from bf where k = 'f1'),
                     (accounting.bank_feed_consent_request((select v from bf where k = 'f1')) ->> 'authorization_state'), 'sess-3', now() + interval '90 days',
                     '[{"uid": "a-main", "iban": "BE68539007547034"}]') ->> 'state'), 'active', 'an expired feed is renewed with a new consent');

-- ===================================================================== imports (need sql/25_bank_import.sql)
do $$
declare v_feed bigint := (select v from bf where k = 'f1'); v_ccy text; r jsonb; v_payload jsonb; v_n bigint; st accounting.bank_statement;
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'accounting' and p.proname = 'bank_statement_import') then
    raise notice 'skip  imports through bank feeds: accounting.bank_statement_import is not loaded';
    return;
  end if;
  v_ccy := accounting.bank_feed_sync_request(v_feed) ->> 'currency';
  v_payload := jsonb_build_object('account', jsonb_build_object('iban', 'BE68539007547034', 'currency', v_ccy),
    'transactions', jsonb_build_array(
      jsonb_build_object('external_id', 'EB-0001', 'booking_date', current_date - 2, 'value_date', current_date - 2, 'amount', 1210.00, 'currency', v_ccy,
                         'label', 'Payment invoice', 'counterparty_name', 'Globex', 'counterparty_account', 'BE71096123456769',
                         'structured_reference', '+++090/9337/55493+++', 'details', jsonb_build_object('provider', 'enablebanking')),
      jsonb_build_object('external_id', 'EB-0002', 'booking_date', current_date - 1, 'value_date', current_date - 1, 'amount', -12.50, 'currency', v_ccy,
                         'label', 'Bank fees', 'counterparty_name', null, 'counterparty_account', null, 'structured_reference', null, 'details', '{}'::jsonb)));
  r := accounting.bank_feed_record_sync(v_feed, v_payload);
  perform pg_temp.eq((r ->> 'imported')::int, 2, 'feed sync imports the transactions');
  perform pg_temp.eq(r ->> 'state', 'active', 'feed active after the sync');
  perform pg_temp.eq((select last_sync_at is not null and last_error is null from accounting.bank_feed where id = v_feed), true, 'last sync time recorded');
  select count(*) into v_n from accounting.bank_statement_line where journal_id = (select v from bf where k = 'j1') and external_id in ('EB-0001', 'EB-0002');
  perform pg_temp.eq(v_n, 2::bigint, 'statement lines created in the feed''s journal');
  r := accounting.bank_feed_record_sync(v_feed, v_payload);
  perform pg_temp.eq((r ->> 'imported')::int || '/' || (r ->> 'duplicates'), '0/2', 'a second sync of the same transactions imports nothing');
  perform pg_temp.eq((accounting.bank_feed_sync_request(v_feed) ->> 'date_from')::date, current_date - 3, 'the next sync overlaps the last one by 3 days');
  -- overlapping window with the bank's booked balance: one line imported before, one new; the statement opens at closing - its own lines
  r := accounting.bank_feed_record_sync(v_feed, jsonb_build_object('account', v_payload -> 'account',
         'statement', jsonb_build_object('reference', 'FEED test', 'date', current_date, 'opening_balance', 912.50, 'closing_balance', 1000.00),
         'transactions', jsonb_build_array(v_payload -> 'transactions' -> 1,
           jsonb_build_object('external_id', 'EB-0003', 'booking_date', current_date, 'amount', 100.00, 'currency', v_ccy, 'label', 'Transfer in'))));
  select * into st from accounting.bank_statement where id = (r -> 'statements' -> 0 ->> 'id')::bigint;
  perform pg_temp.eq((r ->> 'imported')::int || '/' || (r ->> 'duplicates'), '1/1', 'overlapping sync imports only the new line');
  perform pg_temp.eq(st.opening_balance || '|' || st.closing_balance || '|' || st.balance_ok, '900.00|1000.00|true',
                     'statement opens at the bank balance less the lines it holds, and balances');
  perform pg_temp.eq((r -> 'statements' -> 0 ->> 'balance_ok')::boolean, true, 'the sync result reports the corrected balance');
  r := accounting.bank_feed_record_sync(v_feed, jsonb_set(jsonb_set(v_payload, '{account,iban}', '"FI2112345600000785"'), '{transactions,0,external_id}', '"EB-0009"'));
  perform pg_temp.eq(r ->> 'state', 'error', 'transactions of another account are refused and the feed turns error');
  perform pg_temp.eq(r -> 'error' ->> 'code' is not null and (select last_error from accounting.bank_feed where id = v_feed) like (r -> 'error' ->> 'code') || ':%', true,
                     'the refusal is kept in last_error with its code');
  perform pg_temp.eq((select count(*) from accounting.bank_statement_line where external_id = 'EB-0009'), 0::bigint, 'nothing imported from a refused payload');
  perform pg_temp.eq((select count(*) from core.event where topic = 'accounting.bank_feed.synced' and entity_id = v_feed), 3::bigint, 'synced events emitted');
end $$;

-- ===================================================================== revoke
select pg_temp.eq((select accounting.bank_feed_revoke((select v from bf where k = 'f1')) ->> 'state'), 'revoked', 'feed revoked');
select pg_temp.fails(format($$select accounting.bank_feed_revoke(%s)$$, (select v from bf where k = 'f1')), 'bank_feed_revoked', 'a revoked feed stays revoked');
select pg_temp.eq((select r ->> 'state' || '|' || (r ->> 'last_error')
                     from (select accounting.bank_feed_record_error((select v from bf where k = 'f1'), 'provider_error', 'revoke: boom') r) x),
                  'revoked|provider_error: revoke: boom', 'a provider failure after the revoke is kept, the feed stays revoked');
select pg_temp.fails(format($$select accounting.bank_feed_consent_request(%s)$$, (select v from bf where k = 'f1')), 'bank_feed_revoked',
                     'a revoked feed cannot be connected again');
select pg_temp.eq((select accounting.bank_feed_create((select v from bf where k = 'j1'), 'enablebanking', 'BE:Belfius') ->> 'state'), 'pending',
                  'after a revoke the journal can get a new feed');
