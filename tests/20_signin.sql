\set ON_ERROR_STOP 1
-- Magic-link sign-in (sql/28_signin.sql): issuing, caps, single use, expiry, and the key it mints.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;

do $$
declare v_co bigint; v_party bigint; v_user bigint; v_party2 bigint; v_user2 bigint;
        j jsonb; j2 jsonb; v_tok text; v_key text; n int;
begin
  v_co := core.company_open('Signin Test SRL', 'BE');
  insert into core.party (name, kind, email, company_id) values ('Nora Lint', 'person', 'nora@signin.example', v_co) returning id into v_party;
  insert into core.app_user (login, party_id, kind, company_id) values ('nora.lint', v_party, 'internal', v_co) returning id into v_user;

  -- 1. unknown and non-user addresses issue nothing
  perform pg_temp.eq(core.signin_start('nobody@signin.example') is null, true, 'unknown address issues nothing');

  -- 2. a single active user gets a 64-hex token; only its hash is stored
  j := core.signin_start('nora@signin.example', '203.0.113.9');
  perform pg_temp.eq(j ->> 'token' ~ '^[0-9a-f]{64}$', true, 'a known address gets a 64-hex token');
  perform pg_temp.eq(j ->> 'login', 'nora.lint', 'the token names its user');
  perform pg_temp.eq((select count(*) from core.signin_token where email = 'nora@signin.example'
                        and token_hash = encode(digest(j ->> 'token', 'sha256'), 'hex')), 1::bigint,
                     'only the SHA-256 of the token is stored');

  -- 3. cooldown: within 60 seconds nothing is reissued and the live link survives
  perform pg_temp.eq(core.signin_start('nora@signin.example') is null, true, 'cooldown: no reissue within 60 seconds');
  perform pg_temp.eq((select count(*) from core.signin_token where email = 'nora@signin.example' and consumed_at is null),
                     1::bigint, 'the live link survives the blocked resend');

  -- 4. after the cooldown a new link supersedes the old one
  update core.signin_token set created_at = created_at - interval '2 minutes' where email = 'nora@signin.example';
  j2 := core.signin_start('nora@signin.example');
  perform pg_temp.eq(j2 ? 'token', true, 'after the cooldown a new link is issued');
  perform pg_temp.eq(core.signin_consume(j ->> 'token') is null, true, 'the superseded link no longer works');

  -- 5. the hourly cap per address
  update core.signin_token set created_at = created_at - interval '3 minutes' where email = 'nora@signin.example';
  insert into core.signin_token (user_id, email, token_hash, expires_at)
  select v_user, 'nora@signin.example', 'filler' || g, now() from generate_series(1, 3) g;
  perform pg_temp.eq(core.signin_start('nora@signin.example') is null, true, '5 links in an hour: the 6th is refused');
  delete from core.signin_token where token_hash like 'filler%';

  -- 6. consuming: once, and only while fresh and the user active
  v_tok := j2 ->> 'token';
  j := core.signin_consume(v_tok);
  v_key := j ->> 'key';
  perform pg_temp.eq(v_key ~ '^sor_[0-9a-f]{48}$', true, 'consuming mints an ordinary sor_ API key');
  perform pg_temp.eq(core.signin_consume(v_tok) is null, true, 'a link works exactly once');
  perform pg_temp.eq((select expires_at is not null and expires_at <= now() + interval '7 days 1 minute'
                        from core.credential where secret_hash = encode(digest(v_key, 'sha256'), 'hex')),
                     true, 'the minted key expires with the session horizon (7 days)');
  perform pg_temp.eq(core.authenticate(v_key) ->> 'login', 'nora.lint', 'the minted key authenticates its user');
  perform pg_temp.eq((select last_login_at is not null from core.app_user where id = v_user), true, 'last_login_at is set on sign-in');

  -- 7. expiry, deactivation, ambiguity
  update core.signin_token set created_at = created_at - interval '2 minutes' where email = 'nora@signin.example';
  j := core.signin_start('nora@signin.example');
  update core.signin_token set expires_at = now() - interval '1 second'
   where token_hash = encode(digest(j ->> 'token', 'sha256'), 'hex');
  perform pg_temp.eq(core.signin_consume(j ->> 'token') is null, true, 'an expired link is refused');
  update core.signin_token set created_at = created_at - interval '2 minutes' where email = 'nora@signin.example';
  delete from core.signin_token where email = 'nora@signin.example';
  j := core.signin_start('nora@signin.example');
  update core.app_user set active = false where id = v_user;
  perform pg_temp.eq(core.signin_consume(j ->> 'token') is null, true, 'a link dies when its user is deactivated');
  update core.app_user set active = true where id = v_user;
  -- only a LIVE link holds the cooldown: once one is consumed, a fresh request works at once
  perform pg_temp.eq(core.signin_start('nora@signin.example') ? 'token', true, 'a consumed link does not block requesting a fresh one');

  -- two active users sharing an address: nobody gets a link
  insert into core.party (name, kind, email, company_id) values ('Nora Twin', 'person', 'twins@signin.example', v_co) returning id into v_party2;
  insert into core.app_user (login, party_id, kind, company_id) values ('nora.twin', v_party2, 'internal', v_co) returning id into v_user2;
  update core.party set email = 'twins@signin.example' where id = v_party;
  perform pg_temp.eq(core.signin_start('twins@signin.example') is null, true, 'a shared address is refused rather than guessed');

  -- 8. agents never sign in by e-mail
  update core.app_user set kind = 'agent' where id = v_user2;
  update core.party set email = 'agent@signin.example' where id = v_party2;
  perform pg_temp.eq(core.signin_start('agent@signin.example') is null, true, 'agent users cannot use magic links');

  -- 9. the purge job is registered and runs
  perform pg_temp.eq((select count(*) from core.job where name = 'core.signin_purge'), 1::bigint, 'the daily purge job is registered');
  update core.signin_token set created_at = now() - interval '3 days' where email like '%signin.example';
  n := core.signin_purge();
  perform pg_temp.eq(n >= 1, true, 'the purge removes old tokens');
end $$;
