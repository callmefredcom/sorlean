-- =====================================================================
-- SORlean · 28_signin.sql — passwordless sign-in by magic link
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
comment on column core.signin_token.user_id is 'User the link signs in.';
comment on column core.signin_token.email is 'Address the link was mailed to (the user''s party e-mail); the rate caps count links per address.';
comment on column core.signin_token.expires_at is 'When the link stops working: 15 minutes after it was issued (core.signin_ttl).';
comment on column core.signin_token.consumed_at is 'When the link was redeemed, or closed because a newer link was issued for the address; NULL = still live.';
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
  -- session's absolute lifetime (7 days; server/kv.py enforces the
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

-- ---------------------------------------------------------------------
-- Inviting people and managing their access (the Users & access screen)
-- ---------------------------------------------------------------------
-- An administrator brings someone in with one call: a person in the contacts, a user, roles, and the companies they
-- work in. The gateway then mails the first sign-in link (POST /auth/invitations). Administrators act within their own
-- companies only: they invite into them, and manage users who belong to them.

create function core.user_manageable(p_user_id bigint) returns boolean language sql stable security definer set search_path = core, pg_temp as $$
  select exists (select 1 from core.app_user u
                  where u.id = p_user_id and u.kind not in ('system', 'public')
                    and (u.company_id = any(core.company_ids())
                         or exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = any(core.company_ids()))))
$$;
comment on function core.user_manageable(bigint) is 'True when the user belongs to one of the current request''s companies (home company or a company they work in) and is a person or an agent, never the system or public user: whom an administrator may manage.';

create function core.manageable_user(p_user_id bigint) returns core.app_user language plpgsql stable as $$
declare u core.app_user;
begin
  select * into u from core.app_user where id = p_user_id;
  if not found or not core.user_manageable(p_user_id) then
    perform core.fail('not_found', 'user not found', null, 'user_id');
  end if;
  return u;
end $$;
comment on function core.manageable_user(bigint) is 'The user, when the caller''s companies include theirs and they are a person or an agent (never the system or public user); not_found otherwise.';

create function core.user_invite(p_name text, p_email text, p_kind text default 'internal', p_role_codes text[] default '{employee}',
                                 p_company_ids bigint[] default null, p_login text default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare v_email citext := lower(trim(coalesce(p_email, ''))); v_mine bigint[] := core.company_ids();
        v_companies bigint[] := coalesce(p_company_ids, array[core.company_id()]); v_home bigint;
        v_roles bigint[]; v_unknown text[]; v_party bigint; v_user bigint; v_base text; v_login text; n int := 1;
begin
  perform core.require('core', 'admin');
  if coalesce(trim(p_name), '') = '' then perform core.fail('name_required', 'give the person''s name', null, 'name'); end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform core.fail('email_invalid', 'not a valid e-mail address', null, 'email'); end if;
  if p_kind not in ('internal', 'portal') then
    perform core.fail('kind_invalid', 'invite staff (internal) or customer and supplier contacts (portal)',
                      'AI agents and scripts get a user of kind agent and an API key (core.api_key_create), not an invitation.', 'kind');
  end if;
  if cardinality(v_companies) = 0 or not v_companies <@ v_mine then
    perform core.fail('company_not_yours', 'you can only invite people into your own companies', null, 'company_ids');
  end if;
  select array_agg(c) into v_unknown from unnest(p_role_codes) c where not exists (select 1 from core.role r where r.code = c);
  if v_unknown is not null then perform core.fail('unknown_role', format('no role %s', array_to_string(v_unknown, ', ')), null, 'role_codes'); end if;
  select array_agg(id) into v_roles from core.role where code = any(p_role_codes) and code <> 'public';
  if v_roles is null then perform core.fail('roles_required', 'give at least one role: without one, every table is closed to them', null, 'role_codes'); end if;
  -- a sign-in link goes to exactly one active person per address
  if exists (select 1 from core.app_user u join core.party p on p.id = u.party_id where p.email = v_email and u.kind in ('internal', 'portal')) then
    perform core.fail('already_a_user', 'someone with this e-mail address already has access',
                      'Find them in Users & access to change their roles or send a new sign-in link.', 'email');
  end if;

  v_home := v_companies[1];
  select id into v_party from core.party where email = v_email and company_id = v_home and deleted_at is null order by id limit 1;
  if v_party is null then
    insert into core.party (name, kind, email, company_id) values (trim(p_name), 'person', v_email, v_home) returning id into v_party;
  end if;
  v_base := left(coalesce(nullif(regexp_replace(lower(coalesce(p_login, split_part(v_email, '@', 1))), '[^a-z0-9._-]+', '', 'g'), ''), 'user'), 40);
  v_login := v_base;
  while exists (select 1 from core.app_user where login = v_login) loop n := n + 1; v_login := v_base || n; end loop;

  insert into core.app_user (login, party_id, kind, company_id) values (v_login, v_party, p_kind, v_home) returning id into v_user;
  insert into core.user_role (user_id, role_id) select v_user, unnest(v_roles);
  insert into core.user_company (user_id, company_id) select v_user, c from unnest(v_companies) c where c <> v_home on conflict do nothing;
  perform core.emit('core.user.invited', 'core.app_user', v_user, jsonb_build_object('kind', p_kind, 'roles', p_role_codes), v_home);
  return jsonb_build_object('user_id', v_user, 'login', v_login, 'party_id', v_party, 'email', v_email, 'name', trim(p_name),
                            'kind', p_kind, 'roles', (select jsonb_agg(code order by code) from core.role where id = any(v_roles)), 'company_ids', to_jsonb(v_companies));
end $$;
comment on function core.user_invite(text, text, text, text[], bigint[], text) is '@action Invite someone (administrators): creates the person in the contacts (or reuses the one with that e-mail), a user of kind internal (staff) or portal (customer or supplier contact), their roles and the companies they work in, the first company being their home. Over POST /auth/invitations the first sign-in link is mailed too. Returns the user''s id and login.';

create function core.user_set_roles(p_user_id bigint, p_role_codes text[]) returns jsonb language plpgsql set app.action = 'on' as $$
declare u core.app_user; v_roles bigint[]; v_unknown text[];
begin
  perform core.require('core', 'admin');
  u := core.manageable_user(p_user_id);
  select array_agg(c) into v_unknown from unnest(p_role_codes) c where not exists (select 1 from core.role r where r.code = c);
  if v_unknown is not null then perform core.fail('unknown_role', format('no role %s', array_to_string(v_unknown, ', ')), null, 'role_codes'); end if;
  select coalesce(array_agg(id), '{}') into v_roles from core.role where code = any(p_role_codes) and code <> 'public';
  if u.id = core.uid() and not exists (select 1 from core.role where id = any(v_roles) and code = 'admin') then
    perform core.fail('own_admin_role', 'you cannot remove your own administrator role', 'Ask another administrator to do it.', 'role_codes');
  end if;
  delete from core.user_role where user_id = u.id and role_id <> all(v_roles);
  insert into core.user_role (user_id, role_id) select u.id, unnest(v_roles) on conflict do nothing;
  perform core.emit('core.user.roles_changed', 'core.app_user', u.id, jsonb_build_object('roles', p_role_codes), u.company_id);
  return (select jsonb_agg(code order by code) from core.role where id = any(v_roles));
end $$;
comment on function core.user_set_roles(bigint, text[]) is '@action Set a user''s roles (administrators, for users of their own companies). The list replaces the current roles; an empty list closes everything to them. You cannot remove your own administrator role.';

create function core.user_set_active(p_user_id bigint, p_active boolean) returns boolean language plpgsql set app.action = 'on' as $$
declare u core.app_user;
begin
  perform core.require('core', 'admin');
  u := core.manageable_user(p_user_id);
  if u.id = core.uid() and not p_active then
    perform core.fail('own_account', 'you cannot deactivate yourself', 'Ask another administrator to do it.', 'user_id');
  end if;
  update core.app_user set active = p_active where id = u.id;
  if not p_active then delete from core.signin_token where user_id = u.id; end if;   -- pending sign-in links die with the access
  perform core.emit(case when p_active then 'core.user.reactivated' else 'core.user.deactivated' end, 'core.app_user', u.id, '{}', u.company_id);
  return p_active;
end $$;
comment on function core.user_set_active(bigint, boolean) is '@action Deactivate or reactivate a user (administrators, for users of their own companies). A deactivated user''s API keys stop working at once, their browser sessions end on their next request and pending sign-in links are cancelled; their records and history stay. You cannot deactivate yourself.';

create function core.user_set_principal(p_user_id bigint, p_principal_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare u core.app_user; p core.app_user;
begin
  perform core.require('core', 'admin');
  u := core.manageable_user(p_user_id);
  if u.kind <> 'agent' then
    perform core.fail('not_an_agent', 'only an agent answers to a principal', 'Give the person''s agent a user of kind agent, then set its principal.', 'user_id');
  end if;
  if p_principal_id is not null then
    select * into p from core.app_user where id = p_principal_id;
    if not found or p.kind <> 'internal' or not p.active then
      perform core.fail('principal_invalid', 'the principal must be an active member of staff (kind internal)', null, 'principal_id');
    end if;
    p := core.manageable_user(p_principal_id);
  end if;
  update core.app_user set principal_id = p_principal_id where id = u.id;
  perform core.emit('core.user.principal_changed', 'core.app_user', u.id, jsonb_build_object('principal_id', p_principal_id), u.company_id);
  return p_principal_id;
end $$;
comment on function core.user_set_principal(bigint, bigint) is '@action Set the person who answers for an agent (administrators, for users of their own companies): an active member of staff, or null to clear it. From the agent''s next request, every change it makes records them in core.audit_log.principal_id next to the agent (user_id) and the key (credential_id). The agent keeps its own roles.';

-- The same rules hold for direct writes (DELETE /core/user_roles, PATCH /core/app_users): nobody removes their own
-- administrator role or deactivates themselves; the actions above check it too, and say so first.
create function core.own_access_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() or core.is_trusted() or core.uid() is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_table_name = 'user_role' then
    if old.user_id = core.uid() and exists (select 1 from core.role r where r.id = old.role_id and r.code = 'admin')
       and (tg_op = 'DELETE' or new.user_id is distinct from old.user_id or new.role_id is distinct from old.role_id) then
      perform core.fail('own_admin_role', 'you cannot remove your own administrator role', 'Ask another administrator to do it.', 'role_id');
    end if;
  elsif old.id = core.uid() and old.active and (tg_op = 'DELETE' or not new.active) then
    perform core.fail('own_account', 'you cannot deactivate yourself', 'Ask another administrator to do it.', 'active');
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
comment on function core.own_access_guard() is 'Trigger: refuses removing one''s own administrator role (core.user_role) and deactivating or deleting oneself (core.app_user), outside the actions that check it themselves.';
create trigger own_access_guard before update or delete on core.user_role for each row execute function core.own_access_guard();
create trigger own_access_guard before update of active or delete on core.app_user for each row execute function core.own_access_guard();

-- What a user is (kind) is set when the user is created, never 'system' through the API, and a user is a person of the
-- caller's own contacts. Declared stable so it runs as the writer: the API's roles (erp_api and its profile roles)
-- are held to it, the schema's own code and the owner's sessions are not.
create function core.app_user_guard() returns trigger language plpgsql stable as $$
begin
  if core.in_action() or core.is_trusted() or not pg_has_role(current_user, 'erp_api', 'member')
     or (select rolsuper or rolbypassrls from pg_roles where rolname = current_user) then
    return new;
  end if;
  if (tg_op = 'INSERT' and new.kind = 'system') or (tg_op = 'UPDATE' and new.kind is distinct from old.kind) then
    perform core.fail('user_kind_fixed', 'a user''s kind is chosen when the user is created, and is never system',
                      'Create a new user of the kind needed.', 'kind');
  end if;
  if (tg_op = 'INSERT' or new.party_id is distinct from old.party_id)
     and not exists (select 1 from core.party p where p.id = new.party_id) then   -- read with the writer's rights
    perform core.fail('party_not_found', 'the user''s person must be one of your contacts', null, 'party_id');
  end if;
  return new;
end $$;
comment on function core.app_user_guard() is 'Trigger: through the API, a user''s kind is set at creation and never to system, and their person (party_id) is a contact the writer can see.';
create trigger app_user_guard before insert or update of kind, party_id on core.app_user for each row execute function core.app_user_guard();
