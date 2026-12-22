-- Agents and the people who answer for them (tests/37_agent_attribution.sql):
--   * core.app_user.principal_id: the member of staff an agent answers to, set with core.user_set_principal;
--   * every request records the API key it signed in with and, for an agent, its principal (core.credential_id(),
--     core.principal_id()), and core.audit_log keeps both next to the user on each change;
--   * a posted journal entry records who posted it (posted_by) and, for an agent, its principal (posted_principal_id).
-- Changes and entries from before this migration have neither: nothing recorded which key or principal was behind them.

alter table core.app_user add column if not exists principal_id bigint references core.app_user;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'app_user_check' and conrelid = 'core.app_user'::regclass) then
    alter table core.app_user add constraint app_user_check check (principal_id is null or (kind = 'agent' and principal_id <> id));
  end if;
end $$;
comment on column core.app_user.principal_id is '[action-only] For an agent, the person who answers for it (core.user_set_principal): every change the agent makes records them in core.audit_log.principal_id.';

create or replace function core.credential_id() returns bigint language sql stable as
$$ select nullif(current_setting('app.credential_id', true), '')::bigint $$;
comment on function core.credential_id() is 'API key the current request signed in with (transaction setting app.credential_id).';

create or replace function core.principal_id() returns bigint language sql stable as
$$ select nullif(current_setting('app.principal_id', true), '')::bigint $$;
comment on function core.principal_id() is 'When the current user is an agent, the person who answers for it (transaction setting app.principal_id).';

alter table core.audit_log add column if not exists credential_id bigint default core.credential_id(),
                           add column if not exists principal_id bigint default core.principal_id();
comment on column core.audit_log.credential_id is 'API key the change was made with (core.credential; the id stays here after the key is deleted). Empty for jobs and the database''s own maintenance.';
comment on column core.audit_log.principal_id is 'When user_id is an agent, the person who answered for it at the time (core.app_user.principal_id): the agent drafted, this person is accountable.';

alter table accounting.journal_entry add column if not exists posted_by bigint references core.app_user,
                                     add column if not exists posted_principal_id bigint references core.app_user;
comment on column accounting.journal_entry.posted_by is '[action-only] User who posted the entry, a person or an agent (empty when a job posted it). Cleared when it is put back to draft.';
comment on column accounting.journal_entry.posted_principal_id is '[action-only] When an agent posted the entry, the person who answered for it at the time (core.app_user.principal_id). Cleared when it is put back to draft.';

-- customers and visitors never see which staff member or agent is behind a row (as for every table, sql/99_finalize.sql)
insert into core.field_permission (role_id, entity, field, can_read, can_update)
select distinct r.id, f.entity, f.field, false, false
  from core.role r join core.role_grant g on g.role_id = r.id
  join (values ('core', 'core.app_user', 'principal_id'), ('accounting', 'accounting.journal_entry', 'posted_by'),
               ('accounting', 'accounting.journal_entry', 'posted_principal_id'), ('core', 'core.audit_log', 'principal_id'),
               ('core', 'core.audit_log', 'credential_id')) f(domain, entity, field) on f.domain = g.domain
 where r.code in ('portal', 'public')
on conflict do nothing;

create or replace function core.authenticate(p_key text) returns jsonb language plpgsql as $$
declare c core.credential; u core.app_user;
begin
  select * into c from core.credential
   where kind = 'api_key' and secret_hash = encode(digest(p_key, 'sha256'), 'hex') and (expires_at is null or expires_at > now());
  if not found then return null; end if;
  select * into u from core.app_user where id = c.user_id and active;
  if not found then return null; end if;
  update core.credential set last_used_at = now() where id = c.id and (last_used_at is null or last_used_at < now() - interval '1 minute');
  return jsonb_build_object('user_id', u.id, 'login', u.login, 'kind', u.kind, 'company_id', u.company_id, 'lang', u.lang, 'scope', c.scope,
           'credential_id', c.id, 'principal_id', u.principal_id,
           'company_ids', (select coalesce(jsonb_agg(distinct x), '[]') from (select u.company_id as x union select company_id from core.user_company where user_id = u.id) s),
           'roles', (select coalesce(jsonb_agg(r.code order by r.code), '[]') from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id),
           'permissions', (select coalesce(jsonb_agg(jsonb_build_object('domain', p.domain, 'level', p.level, 'scope', g.scope) order by p.domain, p.level), '[]')
                             from core.user_role ur join core.role_grant g on g.role_id = ur.role_id
                             -- within the key's scope: a grant on * under the key "sales:write" is sales at write
                             cross join lateral (select d.domain, (select l from unnest(array['admin','write','read']) l
                                                                    where array_position(array['read','write','admin'], l) <= array_position(array['read','write','admin'], g.level)
                                                                      and core.scope_allows(c.scope, d.domain, l) limit 1) as level
                                                   from (select g.domain where c.scope is null or core.scope_allows(c.scope, g.domain, 'read')
                                                         union select distinct split_part(t, ':', 1) from regexp_split_to_table(btrim(coalesce(c.scope, '')), '[\s,]+') t
                                                          where g.domain = '*' and t like '%:%' and split_part(t, ':', 1) <> '*') d) p
                            where ur.user_id = u.id and p.level is not null));
end $$;
comment on function core.authenticate(text) is 'Gateway use: resolves an API key to its user, the key itself, the agent''s principal, companies, roles and permissions (narrowed to the key''s scope); null when the key is unknown, expired or its user inactive.';

create or replace function core.begin_request(p_key text, p_company_ids bigint[] default null) returns jsonb language plpgsql as $$
declare v jsonb; v_mine bigint[]; v_companies bigint[];
begin
  v := core.authenticate(p_key);
  if v is null then return null; end if;
  select array_agg(x::bigint) into v_mine from jsonb_array_elements_text(v -> 'company_ids') x;
  if p_company_ids is not null and cardinality(p_company_ids) > 0 then
    if not p_company_ids <@ v_mine then
      raise exception using errcode = '42501', message = format('permission denied: you are not a member of company %s',
            (select array_agg(c) from unnest(p_company_ids) c where c <> all (v_mine))), hint = format('Your companies: %s.', v_mine);
    end if;
    v_companies := p_company_ids;
  else
    v_companies := array[(v ->> 'company_id')::bigint] || array(select c from unnest(v_mine) c where c <> (v ->> 'company_id')::bigint);
  end if;
  perform set_config('app.user_id', v ->> 'user_id', true), set_config('app.company_ids', array_to_string(v_companies, ','), true),
          set_config('app.lang', coalesce(v ->> 'lang', ''), true), set_config('app.key_scope', coalesce(v ->> 'scope', ''), true),
          set_config('app.credential_id', v ->> 'credential_id', true), set_config('app.principal_id', coalesce(v ->> 'principal_id', ''), true);
  return v || core.user_access() || jsonb_build_object('company_ids', to_jsonb(v_companies), 'schema_version', core.schema_version());
end $$;
comment on function core.begin_request(text, bigint[]) is 'Gateway use, once per request: authenticates the API key, checks the requested companies, sets the transaction''s user context (user, key, agent''s principal) and key scope, and returns the identity with its field restrictions. Null when the key is invalid.';

create or replace function core.user_set_principal(p_user_id bigint, p_principal_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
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

create or replace function accounting.journal_entry_post(p_journal_entry_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; j accounting.journal; v_diff numeric; v_prev text; v_hash text; v_seq bigint; v_name text; b record;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if not found then perform core.fail('not_found', format('journal entry %s not found', p_journal_entry_id)); end if;
  if m.state <> 'draft' then perform core.fail('entry_not_draft', format('entry is %s, only draft entries can be posted', m.state)); end if;
  select * into j from accounting.journal where id = m.journal_id;
  -- the checks are accounting.journal_entry_blockers, so a screen can list every problem before anyone posts
  select * into b from accounting.journal_entry_blockers(array[m.id]) x where x.code = 'party_required';
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  if m.type <> 'entry' then
    if m.invoiced_on is null then
      update accounting.journal_entry set invoiced_on = current_date where id = m.id;
    end if;
    perform accounting.journal_entry_sync(m.id);
    select * into m from accounting.journal_entry where id = p_journal_entry_id;
  end if;
  select * into b from accounting.journal_entry_blockers(array[m.id]) x limit 1;
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  select sum(debit - credit) into v_diff from accounting.journal_line where journal_entry_id = m.id;
  if v_diff <> 0 then perform core.fail('entry_unbalanced', format('debits and credits differ by %s', v_diff)); end if;   -- an invoice whose lines do not balance after syncing

  v_name := coalesce(m.name, core.next_number('accounting.' || j.code || case when m.type like '%credit_note' then '.refund' else '' end, m.company_id, m.date,
                 case when m.type like '%credit_note' then 'R' else '' end || j.code || '/{year}/', 'yearly'));
  if j.hash_chain then
    -- the journal row holds the end of its chain: locking it makes every posting in the journal (invoices and credit
    -- notes alike) wait its turn, and each entry chains from the one posted before it, whatever their ids
    select last_integrity_hash, integrity_seq + 1 into v_prev, v_seq from accounting.journal where id = j.id for no key update;
    v_hash := accounting.integrity_hash(m.id, v_prev, v_name, m.date);
    update accounting.journal set last_integrity_hash = v_hash, integrity_seq = v_seq where id = j.id;
  end if;
  update accounting.journal_entry set state = 'posted', name = v_name, posted_at = now(), posted_by = core.uid(), posted_principal_id = core.principal_id(),
         integrity_hash = v_hash, previous_hash = v_prev, integrity_seq = v_seq
   where id = m.id;
  update accounting.journal_line l set
         date = m.date,
         balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.debit - l.credit else 0 end,
         foreign_balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.foreign_amount else 0 end
    from accounting.account a where a.id = l.account_id and l.journal_entry_id = m.id;
  -- analytic entries from distributions
  insert into accounting.analytic_entry (account_id, company_id, date, name, amount, quantity, unit_id, party_id, variant_id, journal_line_id, category)
  select d.key::bigint, m.company_id, m.date, coalesce(l.name, v_name), round(-(l.debit - l.credit) * d.value::numeric / 100.0, 2),
         l.quantity * d.value::numeric / 100.0, l.unit_id, l.party_id, l.variant_id, l.id,
         case when m.type like 'customer_%' then 'invoice' when m.type like 'vendor_%' then 'vendor_bill' else 'other' end
    from accounting.journal_line l, jsonb_each_text(l.analytic_distribution) d
   where l.journal_entry_id = m.id and l.analytic_distribution is not null;
  perform core.emit('accounting.journal_entry.posted', 'accounting.journal_entry', m.id, jsonb_build_object('name', v_name, 'type', m.type, 'gross_total', m.gross_total), m.company_id);
  -- an accrual reverses itself on the day given (once: a reposted entry keeps the reversal it has)
  if m.reverse_on is not null and not exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state <> 'cancelled') then
    perform core.trust_begin(); perform accounting.journal_entry_reverse(m.id, m.reverse_on, 'automatic reversal', true); perform core.trust_end();
  end if;
  -- a monthly, quarterly or yearly entry repeats: it is the first copy of its recurring schedule (sql/22_assets_deferrals_budgets.sql)
  if m.posting_schedule in ('monthly', 'quarterly', 'yearly') and not exists (select 1 from accounting.recurring_entry where template_entry_id = m.id) then
    insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date, occurrences, last_entry_id)
    values (m.company_id, coalesce(nullif(m.ref, ''), v_name), m.id, m.posting_schedule, m.date, 1, m.id);
  end if;
  return v_name;
end $$;
comment on function accounting.journal_entry_post(bigint) is '@action Validate and post a draft journal entry, invoice or bill: checks balance and lock dates, assigns the document number, freezes the lines; an entry with reverse_on also gets its reversal posted on that date, and a monthly, quarterly or yearly posting_schedule creates its recurring schedule. Returns the number. [when state in (draft)]';

create or replace function accounting.journal_entry_reset_to_draft(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state not in ('posted','cancelled') then perform core.fail('entry_not_posted', 'only posted or cancelled entries can be reset to draft'); end if;
  if m.integrity_hash is not null then perform core.fail('entry_hashed', 'entries of a hash-chained journal can only be reversed'); end if;
  perform accounting.check_lock_date(m.company_id, m.date, (select type from accounting.journal where id = m.journal_id));
  if exists (select 1 from accounting.reconciliation r join accounting.journal_line l on l.id in (r.debit_line_id, r.credit_line_id) where l.journal_entry_id = m.id) then
    perform core.fail('entry_reconciled', 'the entry is reconciled', 'Call accounting.unreconcile on its lines first.');
  end if;
  if m.reverse_on is not null and exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted') then
    perform core.fail('reversal_posted', 'the entry''s automatic reversal is posted',
                      format('Reset and cancel its reversal %s first, or reverse the entry instead.',
                             (select name from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted' limit 1)));
  end if;
  delete from accounting.analytic_entry where journal_line_id in (select id from accounting.journal_line where journal_entry_id = m.id);
  update accounting.journal_entry set state = 'draft', posted_at = null, posted_by = null, posted_principal_id = null where id = m.id;
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = m.id;
end $$;
comment on function accounting.journal_entry_reset_to_draft(bigint) is '@action Put a posted or cancelled entry back to draft so it can be corrected. Refused when reconciled, locked or hash-chained. [when state in (posted, cancelled); payment_status in (not_paid)]';
