-- =====================================================================
-- Sorlean · 28_signin.sql — passwordless sign-in by magic link
--
-- A person types their e-mail on the sign-in page; if exactly one active user
-- carries it, the gateway mails a single-use link. Clicking it (and confirming,
-- so a mail scanner that follows links consumes nothing) exchanges the link's
-- token for a short-lived API key, which the gateway immediately wraps in a
-- browser session (server/kv.py) — the person never sees a key.
--
-- All the rules live here: who may sign in this way, how long a link lives,
-- that it works once, and the durable rate caps. The gateway only moves the
-- token in and out (server/sorlean_api.py) and sends the mail (server/mailer.py).
-- The raw token is never stored — only its SHA-256 — so a database read leaks
-- nothing usable, exactly like API keys in core.credential.
-- =====================================================================

create table core.signin_token (
  like core._base including all,
  user_id    bigint not null references core.app_user on delete cascade,
  email      citext not null,
  token_hash text not null unique,
  ip         text,
  expires_at timestamptz not null,
  consumed_at timestamptz
);
comment on table core.signin_token is 'One magic sign-in link: the SHA-256 of its token, who it signs in and until when. Superseded links are closed by setting consumed_at. | flags: internal';
comment on column core.signin_token.token_hash is 'SHA-256 of the token in the link; the token itself is never stored.';
comment on column core.signin_token.ip is 'Address the link was requested from, for the audit trail.';
create index on core.signin_token (email, created_at);
create index on core.signin_token (ip, created_at);

-- How long a link lives, how often one address or one caller may ask for one,
-- and how long the key behind the resulting session lives. The caps mirror the
-- gateway's in-memory limits but survive restarts and are shared by replicas.
create function core.signin_ttl() returns interval language sql immutable as $$ select interval '15 minutes' $$;
comment on function core.signin_ttl() is 'How long a magic sign-in link stays valid.';

create function core.signin_start(p_email text, p_ip text default null) returns jsonb
language plpgsql as $$
declare v_user core.app_user; v_email citext; v_name text; v_token text; v_n int;
begin
  -- Resolve the address to exactly one active person. Agents, the system user
  -- and public visitors never sign in by e-mail; ambiguity (two users sharing
  -- an address) refuses silently rather than guessing who is asking.
  select count(*) into v_n from core.app_user u join core.party p on p.id = u.party_id
   where p.email = p_email::citext and u.active and u.kind in ('internal', 'portal');
  if v_n <> 1 then return null; end if;
  select u.* into v_user from core.app_user u join core.party p on p.id = u.party_id
   where p.email = p_email::citext and u.active and u.kind in ('internal', 'portal');
  select p.email, p.name into v_email, v_name from core.party p where p.id = v_user.party_id;

  -- Durable caps. Within the cooldown the live link stays valid and nothing is
  -- reissued, so a stranger cannot invalidate a link someone is about to click.
  if exists (select 1 from core.signin_token t where t.email = v_email
              and t.consumed_at is null and t.created_at > now() - interval '60 seconds') then
    return null;
  end if;
  select count(*) into v_n from core.signin_token t
   where t.email = v_email and t.created_at > now() - interval '1 hour';
  if v_n >= 5 then return null; end if;
  if p_ip is not null then
    select count(*) into v_n from core.signin_token t
     where t.ip = p_ip and t.created_at > now() - interval '1 hour';
    if v_n >= 20 then return null; end if;
  end if;

  -- One live link per address: issuing closes the previous ones.
  update core.signin_token set consumed_at = now()
   where email = v_email and consumed_at is null;
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into core.signin_token (user_id, email, token_hash, ip, expires_at)
  values (v_user.id, v_email, encode(digest(v_token, 'sha256'), 'hex'), p_ip, now() + core.signin_ttl());
  return jsonb_build_object('token', v_token, 'login', v_user.login, 'name', v_name,
                            'email', v_email, 'minutes', extract(epoch from core.signin_ttl())::int / 60);
end $$;
comment on function core.signin_start(text, text) is 'Gateway use: issues a magic sign-in link''s token for an e-mail address, or null when the address matches no single active user or a rate cap holds (the caller answers identically either way, so addresses cannot be probed). The raw token goes in the mail; only its hash is stored.';

create function core.signin_consume(p_token text) returns jsonb
language plpgsql as $$
declare t core.signin_token; v_key text;
begin
  select * into t from core.signin_token
   where token_hash = encode(digest(p_token, 'sha256'), 'hex')
   for update;
  if not found or t.consumed_at is not null or t.expires_at < now() then
    return null;   -- unknown, used and expired stay indistinguishable
  end if;
  update core.signin_token set consumed_at = now() where id = t.id;
  if not exists (select 1 from core.app_user u where u.id = t.user_id and u.active) then
    return null;   -- access withdrawn between the mail and the click
  end if;
  -- The session's credential: an ordinary API key, capped at the browser
  -- session's absolute lifetime (LEANERP-era 7 days; server/kv.py enforces the
  -- sliding idle expiry on top). It is stored encrypted inside the session and
  -- never shown, so core.authenticate and every later request stay unchanged.
  v_key := 'sor_' || encode(gen_random_bytes(24), 'hex');
  insert into core.credential (user_id, kind, name, secret_hash, expires_at)
  values (t.user_id, 'api_key', 'magic link ' || to_char(now(), 'YYYY-MM-DD HH24:MI'),
          encode(digest(v_key, 'sha256'), 'hex'), now() + interval '7 days');
  update core.app_user set last_login_at = now() where id = t.user_id;
  return jsonb_build_object('key', v_key, 'user_id', t.user_id);
end $$;
comment on function core.signin_consume(text) is 'Gateway use: redeems a magic sign-in link exactly once. Returns a fresh 7-day API key for the browser session, or null when the token is unknown, already used, expired, or its user was deactivated meanwhile.';

create function core.signin_purge() returns int language plpgsql as $$
declare n int;
begin
  delete from core.signin_token where created_at < now() - interval '2 days';
  get diagnostics n = row_count;
  delete from core.credential where kind = 'api_key' and name like 'magic link %' and expires_at < now() - interval '2 days';
  return n;
end $$;
comment on function core.signin_purge() is 'Daily job: removes sign-in tokens and expired magic-link keys older than two days (they are dead weight once expired; recent ones stay for the audit trail).';
insert into core.job (name, command, schedule) values ('core.signin_purge', 'select core.signin_purge()', '1 day');

-- The two entry points are gateway plumbing like core.authenticate: callable
-- by the API role, never published as actions.
revoke execute on function core.signin_start(text, text), core.signin_consume(text) from public;
grant execute on function core.signin_start(text, text), core.signin_consume(text) to erp_api;
