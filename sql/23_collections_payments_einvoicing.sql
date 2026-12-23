-- =====================================================================
-- SORlean · 23_collections_payments_einvoicing — getting paid and paying:
--   1. dunning: reminder levels, a daily run that moves overdue customer
--      invoices up the levels, posts reminder fees and messages the party;
--   2. SEPA payment files: credit transfers (pain.001.001.09) and direct
--      debits under a mandate (pain.008.001.08);
--   3. e-invoicing: Peppol BIS Billing 3.0 (UBL 2.1) and UN/CEFACT CII
--      (Factur-X / ZUGFeRD EN 16931 profile) XML from posted customer
--      invoices and credit notes, queued in accounting.edi_document.
-- Transmission (bank upload, Peppol access point) is out of scope: the files
-- are produced, stored as attachments and their state is tracked.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Shared helpers: XML text, ISO 7064 mod 97-10, IBAN / BIC / creditor id
-- ---------------------------------------------------------------------
create function accounting.xml_escape(p text) returns text language sql immutable parallel safe as $$
  -- XML 1.0 forbids most C0 control characters even when escaped: drop them
  select replace(replace(replace(replace(replace(
           regexp_replace(p, '[\x01-\x08\x0B\x0C\x0E-\x1F]', '', 'g'),
           '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;'), '''', '&apos;')
$$;
comment on function accounting.xml_escape(text) is 'Escapes text for XML element content and attribute values, dropping control characters XML 1.0 does not allow.';

create function accounting.xml_el(p_name text, p_value text, p_attrs text default '') returns text language sql immutable parallel safe as $$
  select case when p_value is null or p_value = '' then '' else '<' || p_name || coalesce(p_attrs, '') || '>' || accounting.xml_escape(p_value) || '</' || p_name || '>' end
$$;
comment on function accounting.xml_el(text, text, text) is 'One XML element with escaped text content; an empty string when the value is empty (Peppol rule PEPPOL-EN16931-R008 forbids empty elements).';

create function accounting.xml_wrap(p_name text, p_inner text, p_attrs text default '') returns text language sql immutable parallel safe as $$
  select case when p_inner is null or p_inner = '' then '' else '<' || p_name || coalesce(p_attrs, '') || '>' || p_inner || '</' || p_name || '>' end
$$;
comment on function accounting.xml_wrap(text, text, text) is 'An XML element around already-built child elements; an empty string when there are none.';

create function accounting.xml_attr(p_name text, p_value text) returns text language sql immutable parallel safe as
$$ select case when p_value is null or p_value = '' then '' else ' ' || p_name || '="' || accounting.xml_escape(p_value) || '"' end $$;

create function accounting.xml_amount(p numeric) returns text language sql immutable parallel safe as
$$ select round(coalesce(p, 0), 2)::text $$;
comment on function accounting.xml_amount(numeric) is 'Amount with exactly two decimals, as e-invoicing and SEPA schemas expect.';

create function accounting.xml_decimal(p numeric) returns text language sql immutable parallel safe as
$$ select trim_scale(p)::text $$;

create function accounting.mod97(p text) returns int language plpgsql immutable parallel safe as $$
-- ISO 7064 MOD 97-10 remainder of an alphanumeric string, letters A=10 .. Z=35 (ISO 13616-1 / EPC262-08)
declare v text := upper(p); d text := ''; c text; i int;
begin
  for i in 1 .. length(v) loop
    c := substr(v, i, 1);
    d := d || case when c ~ '[0-9]' then c else (ascii(c) - 55)::text end;
  end loop;
  return (d::numeric % 97)::int;
end $$;

create function accounting.iban_normalize(p text) returns text language sql immutable parallel safe as
$$ select nullif(upper(regexp_replace(coalesce(p, ''), '[\s-]', '', 'g')), '') $$;

create function accounting.iban_check(p_iban text) returns boolean language plpgsql immutable parallel safe as $$
-- ISO 13616: two-letter country code, two check digits, BBAN; mod 97 of BBAN||country||check = 1.
-- Lengths of the SEPA countries from the SWIFT IBAN Registry.
declare v text := accounting.iban_normalize(p_iban); v_len int;
begin
  if v is null or v !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$' then return false; end if;
  v_len := case left(v, 2)
    when 'AD' then 24 when 'AT' then 20 when 'BE' then 16 when 'BG' then 22 when 'CH' then 21 when 'CY' then 28
    when 'CZ' then 24 when 'DE' then 22 when 'DK' then 18 when 'EE' then 20 when 'ES' then 24 when 'FI' then 18
    when 'FR' then 27 when 'GB' then 22 when 'GI' then 23 when 'GR' then 27 when 'HR' then 21 when 'HU' then 28
    when 'IE' then 22 when 'IS' then 26 when 'IT' then 27 when 'LI' then 21 when 'LT' then 20 when 'LU' then 20
    when 'LV' then 21 when 'MC' then 27 when 'MT' then 31 when 'NL' then 18 when 'NO' then 15 when 'PL' then 28
    when 'PT' then 25 when 'RO' then 24 when 'SE' then 24 when 'SI' then 19 when 'SK' then 24 when 'SM' then 27
    when 'VA' then 22 end;
  if v_len is not null and length(v) <> v_len then return false; end if;
  return accounting.mod97(substr(v, 5) || left(v, 4)) = 1;
end $$;
comment on function accounting.iban_check(text) is '@action Check an IBAN (ISO 13616): format, the length of SEPA countries and the mod-97 check digits. Spaces are ignored. Read-only.';

create function accounting.bic_check(p_bic text) returns boolean language sql immutable parallel safe as
-- ISO 9362: 4-letter institution, 2-letter country, 2-character location, optional 3-character branch
$$ select upper(regexp_replace(coalesce(p_bic, ''), '\s', '', 'g')) ~ '^[A-Z]{4}[A-Z]{2}[A-Z0-9]{2}([A-Z0-9]{3})?$' $$;
comment on function accounting.bic_check(text) is '@action Check the format of a BIC (ISO 9362): 8 or 11 characters, letters for the institution and country codes. Read-only.';

create function accounting.sepa_creditor_id_check(p_id text) returns boolean language plpgsql immutable parallel safe as $$
-- EPC262-08 "Creditor Identifier Overview": CC + 2 check digits + 3-character business code + national id;
-- the check digits are computed (ISO 7064 mod 97-10) over national id || CC || '00', the business code is ignored.
declare v text := upper(regexp_replace(coalesce(p_id, ''), '\s', '', 'g'));
begin
  if v !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{3}[A-Z0-9]{1,28}$' then return false; end if;
  return 98 - accounting.mod97(substr(v, 8) || left(v, 2) || '00') = substr(v, 3, 2)::int;
end $$;
comment on function accounting.sepa_creditor_id_check(text) is '@action Check a SEPA creditor identifier (e.g. BE68ZZZ0123456789) against its mod-97 check digits (EPC262-08). Read-only.';

create function accounting.setting_text(p_company_id bigint, p_key text) returns text language sql stable as
$$ select nullif(trim(settings ->> p_key), '') from core.company where id = p_company_id $$;
comment on function accounting.setting_text(bigint, text) is 'Reads a text-valued company setting, e.g. sepa_creditor_id or peppol_endpoint.';

create function accounting.sepa_text(p text, p_max int) returns text language sql immutable parallel safe as $$
  -- EPC SEPA rulebooks / implementation guidelines: the Latin character set a-z A-Z 0-9 / - ? : ( ) . , ' + and space.
  -- Accents are transliterated, anything else becomes a space.
  select nullif(left(trim(regexp_replace(regexp_replace(core.unaccent_immutable(coalesce(p, '')), '[^A-Za-z0-9/?:().,''+ -]', ' ', 'g'), '\s+', ' ', 'g')), p_max), '')
$$;
comment on function accounting.sepa_text(text, int) is 'Text restricted to the SEPA Latin character set (EPC implementation guidelines, section 1.4) and cut to a maximum length.';

create function accounting.sepa_id(p text, p_max int default 35) returns text language sql immutable parallel safe as $$
  -- identifiers (MsgId, PmtInfId, EndToEndId, mandate reference): no spaces, must not start or end with '/' nor contain '//'
  select nullif(trim(both '/' from regexp_replace(left(regexp_replace(core.unaccent_immutable(coalesce(p, '')), '[^A-Za-z0-9/?:().,''+-]', '-', 'g'), p_max), '/{2,}', '/', 'g')), '')
$$;

-- =====================================================================
-- 1. Dunning (payment reminders)
-- =====================================================================
create table accounting.dunning_level (
  like core._base including all,
  company_id   bigint not null default core.company_id() references core.company,
  sequence     int not null default 1,
  name         text not null,
  days_overdue int not null check (days_overdue >= 1),
  fee_amount   numeric(16,2) not null default 0 check (fee_amount >= 0),
  fee_account_id bigint references accounting.account,
  template_id  bigint references comms.template,
  send_email   boolean not null default true,
  block_sales  boolean not null default false,
  active       boolean not null default true,
  check (fee_amount = 0 or fee_account_id is not null),
  unique (company_id, sequence),
  unique (company_id, days_overdue)
);
comment on table accounting.dunning_level is 'One step of a company''s payment reminder ladder (friendly reminder, second reminder, formal notice ...): reached by an invoice once it is days_overdue days past due. | flags: audited';
comment on column accounting.dunning_level.sequence is 'Step number (1, 2, 3 ...); a higher step must need more days overdue.';
comment on column accounting.dunning_level.days_overdue is 'Days past the due date from which an open invoice reaches this level.';
comment on column accounting.dunning_level.fee_amount is 'Reminder fee charged to the customer when a letter at this level is issued (company currency); 0 = no fee.';
comment on column accounting.dunning_level.fee_account_id is 'Income account credited with the fee (required when fee_amount > 0); the customer''s receivable account is debited.';
comment on column accounting.dunning_level.template_id is 'Message template of the letter. Placeholders: {{party_name}}, {{company_name}}, {{level_name}}, {{as_of}}, {{total_overdue}}, {{currency}}, {{fee_amount}}, {{invoice_list}}, {{oldest_due_on}}, {{days_overdue}}.';
comment on column accounting.dunning_level.send_email is 'Queue the letter as an e-mail to the customer; otherwise it is only logged as an internal note on the party.';
comment on column accounting.dunning_level.block_sales is 'Customers at this level cannot have new sales orders confirmed until they pay, are paused or drop to a lower level.';
comment on column accounting.dunning_level.company_id is 'Company whose reminder ladder it is (default: the request''s company).';
comment on column accounting.dunning_level.name is 'Name of the step (Friendly reminder, Second reminder, Formal notice ...); the default letter subject and the fee entry quote it.';
comment on column accounting.dunning_level.active is 'Inactive levels are skipped by the dunning run and left out of the order check on the ladder.';

create function accounting.dunning_level_check() returns trigger language plpgsql as $$
begin
  if exists (select 1 from accounting.dunning_level l
              where l.company_id = new.company_id and l.id <> new.id and l.active and new.active
                and sign(l.sequence - new.sequence) <> sign(l.days_overdue - new.days_overdue)) then
    perform core.fail('dunning_level_order', 'a higher dunning level must need more days overdue than the levels before it',
                      'Renumber the sequence or change days_overdue so both grow together.', 'days_overdue');
  end if;
  if new.fee_account_id is not null and not exists (select 1 from accounting.account a where a.id = new.fee_account_id and a.company_id = new.company_id) then
    perform core.fail('account_company', 'the fee account belongs to another company', null, 'fee_account_id');
  end if;
  return new;
end $$;
create trigger dunning_level_check before insert or update on accounting.dunning_level
  for each row execute function accounting.dunning_level_check();

create table accounting.dunning (
  like core._base including all,
  company_id   bigint not null default core.company_id() references core.company,
  party_id     bigint not null references core.party,
  level_id     bigint references accounting.dunning_level,
  total_overdue numeric(16,2) not null default 0,
  oldest_due_on date,
  last_run_on  date,
  next_action_on date,
  paused_until date,
  is_blocked   boolean not null default false,
  note         text,
  unique (company_id, party_id)
);
comment on table accounting.dunning is 'Dunning status of one account holder in one company: the highest reminder level its overdue invoices reached, what is overdue, when the next step is due, pauses and the sales block. Maintained by accounting.dunning_run. | flags: audited';
comment on column accounting.dunning.party_id is 'The account holder (top-most company) the reminders go to.';
comment on column accounting.dunning.level_id is '[action-only] Highest level reached by the currently overdue invoices (accounting.dunning_run); NULL = nothing overdue.';
comment on column accounting.dunning.total_overdue is 'Overdue receivable amount at the last run, company currency (server computed).';
comment on column accounting.dunning.oldest_due_on is 'Due date of the oldest overdue invoice at the last run (server computed).';
comment on column accounting.dunning.last_run_on is '[action-only] Date of the last dunning run that evaluated this party.';
comment on column accounting.dunning.next_action_on is '[action-only] When the oldest overdue invoice reaches the next level; NULL at the last level.';
comment on column accounting.dunning.paused_until is '[action-only] No reminders until this date included (accounting.dunning_pause).';
comment on column accounting.dunning.is_blocked is '[action-only] The current level blocks new sales orders.';
comment on column accounting.dunning.company_id is 'Company whose receivables are chased (default: the request''s company); one row per company and account holder.';
comment on column accounting.dunning.note is 'Free note on the customer''s collection file (dispute, payment plan agreed ...).';

create table accounting.dunning_entry (
  like core._base including all,
  dunning_id   bigint not null references accounting.dunning on delete cascade,
  company_id   bigint not null references core.company,
  journal_entry_id bigint not null references accounting.journal_entry,
  level_id     bigint not null references accounting.dunning_level,
  run_on       date not null,
  days_overdue int not null,
  amount_due   numeric(16,2) not null,
  currency_id  bigint not null references core.currency,
  fee_entry_id bigint references accounting.journal_entry,
  message_id   bigint references comms.message on delete set null,
  unique (journal_entry_id, level_id)
);
comment on table accounting.dunning_entry is 'History: one customer invoice reaching one dunning level, with the letter (message) and fee it produced. Written by accounting.dunning_run; an invoice reaches each level once.';
comment on column accounting.dunning_entry.amount_due is 'Overdue amount of the invoice when the level was reached, in the invoice currency.';
comment on column accounting.dunning_entry.fee_entry_id is 'Journal entry of the reminder fee charged with this letter (set on one entry per letter).';
comment on column accounting.dunning_entry.message_id is 'The letter posted on the party (comms.message).';
comment on column accounting.dunning_entry.dunning_id is 'Dunning status (company and customer) the entry belongs to.';
comment on column accounting.dunning_entry.company_id is 'Company of the invoice, copied from the dunning status.';
comment on column accounting.dunning_entry.journal_entry_id is 'The overdue customer invoice that reached the level.';
comment on column accounting.dunning_entry.level_id is 'Dunning level the invoice reached; an invoice reaches each level once.';
comment on column accounting.dunning_entry.run_on is 'Date of the dunning run (as_of) that moved the invoice to the level.';
comment on column accounting.dunning_entry.days_overdue is 'Days between the due date of the invoice''s oldest open instalment and the run date.';
comment on column accounting.dunning_entry.currency_id is 'Currency of the invoice, the one amount_due is in.';
create index on accounting.dunning_entry (dunning_id, run_on);
create trigger dunning_entry_written_by_actions before insert or update or delete on accounting.dunning_entry for each row
  execute function accounting.written_by_actions('Dunning history is written by accounting.dunning_run.');

-- default letter when a level has no template
create function accounting.dunning_default_body(p_seq int) returns text language sql immutable as $$
  select case when p_seq <= 1 then
    '<p>Dear {{party_name}},</p><p>Our records show that the following invoices are past their due date:</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>. If you have already paid, please ignore this reminder.</p><p>Kind regards,<br>{{company_name}}</p>'
  else
    '<p>Dear {{party_name}},</p><p>Despite our previous reminder, the following invoices remain unpaid ({{level_name}}):</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>{{fee_note}}. Please pay without delay.</p><p>{{company_name}}</p>'
  end
$$;

create function accounting.dunning_recipient(p_holder bigint) returns bigint language sql stable as $$
  -- the invoice address of the account holder, else the holder itself, else its first contact with an e-mail
  select id from core.party p
   where (p.id = p_holder or p.account_holder_id = p_holder) and p.email is not null and p.active and p.deleted_at is null
   order by (p.parent_id is not null and p.address_type = 'invoice') desc, (p.id = p_holder) desc, p.id
   limit 1
$$;

create function accounting.dunning_run(p_company_id bigint, p_as_of date default current_date) returns jsonb
language plpgsql set app.action = 'on' as $$
declare
  v_ccy bigint; v_ccy_code text; v_company_name text; v_misc bigint; h record; inv record; d accounting.dunning; lv accounting.dunning_level; v_letter accounting.dunning_level;
  v_cur_days int; v_new bigint[]; v_eid bigint; v_fee_entry bigint; v_recv bigint; v_msg bigint; v_recipient bigint; v_tpl comms.template;
  v_values jsonb; v_list text; v_kind text; v_top accounting.dunning_level; v_next int;
  n_parties int := 0; n_letters int := 0; n_moved int := 0; n_fees int := 0; v_fee_total numeric := 0; n_paused int := 0; n_cleared int := 0; n_blocked int := 0;
  v_by_level jsonb := '{}';
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  if not exists (select 1 from accounting.dunning_level where company_id = p_company_id and active) then
    perform core.fail('dunning_not_configured', 'the company has no active dunning level',
                      'Create accounting.dunning_level rows (days overdue, fee, template) first.');
  end if;
  select co.currency_id, cu.code, co.name into v_ccy, v_ccy_code, v_company_name
    from core.company co join core.currency cu on cu.id = co.currency_id where co.id = p_company_id;
  v_misc := accounting.setting_id(p_company_id, 'misc_journal_id');

  -- every account holder with overdue customer invoices (instalments past due with an open balance)
  if to_regclass('pg_temp.dunning_overdue') is null then
    create temp table dunning_overdue (id bigint, holder bigint, currency_id bigint, name text, invoiced_on date,
                                       oldest_due date, amount_cur numeric, amount_ccy numeric) on commit drop;
  else
    truncate pg_temp.dunning_overdue;
  end if;
  insert into pg_temp.dunning_overdue
  select m.id, core.account_holder(m.party_id), m.currency_id, m.name, m.invoiced_on,
         min(coalesce(l.due_on, l.date)), sum(l.foreign_balance_due), sum(l.balance_due)
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'payment_term'
   where m.company_id = p_company_id and m.type = 'customer_invoice' and m.state = 'posted'
     and l.balance_due > 0 and coalesce(l.due_on, l.date) < p_as_of
   group by m.id;

  -- parties whose invoices are all settled again leave the ladder
  update accounting.dunning d0 set level_id = null, is_blocked = false, total_overdue = 0, oldest_due_on = null, next_action_on = null, last_run_on = p_as_of
   where d0.company_id = p_company_id and (d0.level_id is not null or d0.total_overdue <> 0)
     and not exists (select 1 from pg_temp.dunning_overdue o where o.holder = d0.party_id);
  get diagnostics n_cleared = row_count;

  for h in select o.holder, sum(o.amount_ccy) as total, min(o.oldest_due) as oldest, array_agg(o.id order by o.oldest_due, o.id) as ids
             from pg_temp.dunning_overdue o group by o.holder order by o.holder loop
    n_parties := n_parties + 1;
    insert into accounting.dunning (company_id, party_id) values (p_company_id, h.holder) on conflict (company_id, party_id) do nothing;
    select * into d from accounting.dunning where company_id = p_company_id and party_id = h.holder for update;
    if d.paused_until is not null and d.paused_until >= p_as_of then
      update accounting.dunning set total_overdue = h.total, oldest_due_on = h.oldest, last_run_on = p_as_of where id = d.id;
      n_paused := n_paused + 1;
      continue;
    end if;

    -- move each overdue invoice to the level its age calls for (levels only go up)
    v_new := '{}'; v_letter := null;
    for inv in select * from pg_temp.dunning_overdue where holder = h.holder order by oldest_due, id loop
      select * into lv from accounting.dunning_level
       where company_id = p_company_id and active and days_overdue <= p_as_of - inv.oldest_due
       order by days_overdue desc limit 1;
      continue when lv.id is null;
      select max(l.days_overdue) into v_cur_days from accounting.dunning_entry e join accounting.dunning_level l on l.id = e.level_id
       where e.journal_entry_id = inv.id;
      continue when v_cur_days is not null and v_cur_days >= lv.days_overdue;
      insert into accounting.dunning_entry (dunning_id, company_id, journal_entry_id, level_id, run_on, days_overdue, amount_due, currency_id)
      values (d.id, p_company_id, inv.id, lv.id, p_as_of, p_as_of - inv.oldest_due, inv.amount_cur, inv.currency_id)
      returning id into v_eid;
      v_new := v_new || v_eid;
      n_moved := n_moved + 1;
      if v_letter.id is null or lv.days_overdue > v_letter.days_overdue then v_letter := lv; end if;
    end loop;

    if cardinality(v_new) > 0 then
      -- the reminder fee: an open receivable item of the customer, booked once per letter
      v_fee_entry := null;
      if v_letter.fee_amount > 0 then
        if v_misc is null then
          perform core.fail('missing_journal', 'a reminder fee must be booked but no miscellaneous journal is configured', 'Set company.settings.misc_journal_id.');
        end if;
        v_recv := coalesce((select receivable_account_id from accounting.party_terms where party_id = h.holder and company_id = p_company_id),
                           accounting.setting_id(p_company_id, 'receivable_account_id'));
        insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
        values (p_company_id, v_misc, 'entry', p_as_of, h.holder, v_ccy, 'Reminder fee – ' || v_letter.name)
        returning id into v_fee_entry;
        insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, due_on)
        values (v_fee_entry, p_company_id, v_recv, h.holder, 'Reminder fee – ' || v_letter.name, v_letter.fee_amount, 0, p_as_of),
               (v_fee_entry, p_company_id, v_letter.fee_account_id, h.holder, 'Reminder fee – ' || v_letter.name, 0, v_letter.fee_amount, null);
        perform core.trust_begin(); perform accounting.journal_entry_post(v_fee_entry); perform core.trust_end();
        update accounting.dunning_entry set fee_entry_id = v_fee_entry where id = v_new[1];
        n_fees := n_fees + 1; v_fee_total := v_fee_total + v_letter.fee_amount;
      end if;

      -- the letter: rendered from the level's template and posted on the party (queued as e-mail when the level says so)
      select string_agg(format('<li>%s of %s, due %s: %s %s</li>', accounting.xml_escape(coalesce(o.name, '#' || o.id)), o.invoiced_on, o.oldest_due,
                               round(o.amount_cur, 2), c.code), '' order by o.oldest_due, o.id)
        into v_list from pg_temp.dunning_overdue o join core.currency c on c.id = o.currency_id where o.holder = h.holder;
      v_values := jsonb_build_object(
        'party_name', accounting.xml_escape((select name from core.party where id = h.holder)),
        'company_name', accounting.xml_escape(v_company_name), 'level_name', accounting.xml_escape(v_letter.name),
        'as_of', p_as_of, 'total_overdue', round(h.total, 2), 'currency', v_ccy_code,
        'fee_amount', round(coalesce(v_letter.fee_amount, 0), 2),
        'fee_note', case when v_letter.fee_amount > 0 then format(', plus a reminder fee of %s %s', round(v_letter.fee_amount, 2), v_ccy_code) else '' end,
        'invoice_list', '<ul>' || coalesce(v_list, '') || '</ul>', 'oldest_due_on', h.oldest, 'days_overdue', p_as_of - h.oldest);
      select * into v_tpl from comms.template where id = v_letter.template_id;
      v_recipient := accounting.dunning_recipient(h.holder);
      v_kind := case when v_letter.send_email and v_recipient is not null then 'email_out' else 'note' end;
      perform core.trust_begin();
      v_msg := comms.post_message('core.party', h.holder,
                 comms.render(coalesce(v_tpl.body, accounting.dunning_default_body(v_letter.sequence)), v_values), v_kind,
                 comms.render(coalesce(v_tpl.subject, v_letter.name || ' – ' || v_company_name), v_values),
                 case when v_kind = 'email_out' then array[v_recipient] else '{}'::bigint[] end);
      perform core.trust_end();
      update comms.message set company_id = p_company_id where id = v_msg;
      update accounting.dunning_entry set message_id = v_msg where id = any(v_new);
      n_letters := n_letters + 1;
      v_by_level := jsonb_set(v_by_level, array[v_letter.name], to_jsonb(coalesce((v_by_level ->> v_letter.name)::int, 0) + 1));
    end if;

    -- the party's standing: highest level among its overdue invoices, and when the oldest one moves next
    select l.* into v_top from accounting.dunning_entry e join accounting.dunning_level l on l.id = e.level_id
     where e.journal_entry_id = any(h.ids) order by l.days_overdue desc limit 1;
    select min(days_overdue) into v_next from accounting.dunning_level
     where company_id = p_company_id and active and days_overdue > coalesce(v_top.days_overdue, 0);
    update accounting.dunning set level_id = v_top.id, is_blocked = coalesce(v_top.block_sales, false), total_overdue = h.total,
           oldest_due_on = h.oldest, last_run_on = p_as_of, next_action_on = h.oldest + v_next
     where id = d.id;
    if coalesce(v_top.block_sales, false) then n_blocked := n_blocked + 1; end if;
    if cardinality(v_new) > 0 then
      perform core.emit('accounting.dunning.level_reached', 'accounting.dunning', d.id,
        jsonb_build_object('party_id', h.holder, 'level_id', v_letter.id, 'level', v_letter.name, 'sequence', v_letter.sequence,
                           'invoice_ids', (select jsonb_agg(journal_entry_id) from accounting.dunning_entry where id = any(v_new)),
                           'total_overdue', round(h.total, 2), 'fee_entry_id', v_fee_entry, 'message_id', v_msg, 'as_of', p_as_of),
        p_company_id);
    end if;
  end loop;

  return jsonb_build_object('company_id', p_company_id, 'as_of', p_as_of, 'parties_overdue', n_parties, 'letters', n_letters,
                            'invoices_moved', n_moved, 'fees_posted', n_fees, 'fee_total', round(v_fee_total, 2),
                            'paused', n_paused, 'cleared', n_cleared, 'blocked', n_blocked, 'letters_by_level', v_by_level);
end $$;
comment on function accounting.dunning_run(bigint, date) is '@action Dunning run for a company as of a date: every posted customer invoice with an instalment past due moves up to the highest level its days overdue reach (never down, each level once); for each customer with invoices moving, one letter is posted on the party from the level''s template (queued as e-mail when the level says so) and the level''s fee is booked as a receivable. Paused customers are skipped and customers who paid leave the ladder. Emits accounting.dunning.level_reached. Returns a summary.';

create function accounting.dunning_run_due() returns int language plpgsql set app.action = 'on' as $$
declare c bigint; n int := 0;
begin
  for c in select distinct company_id from accounting.dunning_level where active order by 1 loop
    begin
      perform core.trust_begin(); perform accounting.dunning_run(c, current_date); perform core.trust_end();
      n := n + 1;
    exception when others then
      raise warning 'dunning run failed for company %: %', c, sqlerrm;
    end;
  end loop;
  return n;
end $$;
comment on function accounting.dunning_run_due() is 'Daily job: runs accounting.dunning_run for every company that has active dunning levels. Returns the number of companies run.';
insert into core.job (name, command, schedule) values ('accounting.dunning_run', 'select accounting.dunning_run_due()', '1 day');

create function accounting.dunning_pause(p_party_id bigint, p_until date) returns bigint language plpgsql set app.action = 'on' as $$
declare v_holder bigint; v_company bigint := core.company_id(); v_id bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('core.party', p_party_id, 'read');
  if p_until is not null and p_until < current_date then
    perform core.fail('pause_in_past', format('%s is in the past', p_until), 'Give a date from today on, or null to resume reminders.', 'until');
  end if;
  v_holder := core.account_holder(p_party_id);
  insert into accounting.dunning (company_id, party_id) values (v_company, v_holder) on conflict (company_id, party_id) do nothing;
  update accounting.dunning set paused_until = p_until where company_id = v_company and party_id = v_holder returning id into v_id;
  perform core.trust_begin();
  perform comms.post_message('core.party', v_holder,
            case when p_until is null then 'Payment reminders resumed.' else format('Payment reminders paused until %s.', p_until) end, 'note');
  perform core.trust_end();
  return v_id;
end $$;
comment on function accounting.dunning_pause(bigint, date) is '@action Pause payment reminders for a customer (its account holder) in the active company until a date included, e.g. while a dispute or payment plan runs; p_until null resumes them. The pause also lifts a sales block. Returns the dunning row id.';

-- a customer at a blocking level cannot have new sales orders confirmed (hook, so sales does not depend on accounting)
create function accounting.dunning_on_order_confirmed(p_id bigint, p_payload jsonb) returns void language plpgsql as $$
declare o record; v_level text;
begin
  select so.company_id, core.account_holder(coalesce(so.invoice_party_id, so.party_id)) as holder into o from sales.sales_order so where so.id = p_id;
  select l.name into v_level from accounting.dunning d join accounting.dunning_level l on l.id = d.level_id
   where d.company_id = o.company_id and d.party_id = o.holder and d.is_blocked and (d.paused_until is null or d.paused_until < current_date);
  if v_level is not null then
    perform core.fail('party_dunning_blocked', format('the customer is at dunning level "%s", which blocks new sales', v_level),
                      'Collect the overdue invoices first, or pause reminders with accounting.dunning_pause.');
  end if;
end $$;
insert into core.hook (topic, handler) values ('sales.sales_order.confirmed', 'accounting.dunning_on_order_confirmed');

-- data behind the reminder letter PDF (GET /accounting/dunnings/{id}/pdf, reports/reminder.typ)
create function accounting.dunning_letter_data(p_dunning_id bigint) returns jsonb language plpgsql stable as $$
declare d record; v_as_of date; v_ccy bigint; v_iban text;
begin
  select dn.id, dn.company_id, dn.party_id, dn.level_id, dn.last_run_on, dn.total_overdue, l.name as level_name, l.sequence, l.fee_amount
    into d
    from accounting.dunning dn left join accounting.dunning_level l on l.id = dn.level_id
   where dn.id = p_dunning_id;
  if not found then
    perform core.fail('not_found', format('accounting.dunning %s not found or not accessible', p_dunning_id));
  end if;
  v_as_of := coalesce(d.last_run_on, current_date);
  select currency_id into v_ccy from core.company where id = d.company_id;
  select pba.account_number into v_iban from accounting.journal j join core.party_bank_account pba on pba.id = j.bank_account_id
   where j.company_id = d.company_id and j.type = 'bank' and j.active order by j.sequence, j.id limit 1;
  return jsonb_build_object(
    'doc', jsonb_build_object('label', case when d.sequence is null or d.sequence <= 1 then 'Payment reminder' else coalesce(d.level_name, 'Payment reminder') end,
                              'name', 'Reminder ' || v_as_of, 'level', d.level_name, 'level_sequence', d.sequence),
    'company', core.report_company(d.company_id),
    'party', core.report_party(coalesce(accounting.dunning_recipient(d.party_id), d.party_id)),
    'currency', core.report_currency(v_ccy),
    'dates', jsonb_build_object('document', v_as_of),
    'invoices', coalesce((
      select jsonb_agg(jsonb_build_object(
               'name', m.name, 'date', m.invoiced_on, 'due', m.due_on, 'days_overdue', v_as_of - m.due_on,
               'total', m.gross_total, 'residual', m.balance_due, 'currency', core.report_currency(m.currency_id),
               'level', (select l.name from accounting.dunning_entry e join accounting.dunning_level l on l.id = e.level_id
                          where e.journal_entry_id = m.id order by l.days_overdue desc limit 1)) order by m.due_on, m.id)
        from accounting.journal_entry m
       where m.company_id = d.company_id and m.type = 'customer_invoice' and m.state = 'posted' and m.balance_due > 0
         and m.due_on < v_as_of and core.account_holder(m.party_id) = d.party_id), '[]'),
    'totals', jsonb_build_object(
      'overdue', d.total_overdue,
      'fees', (select coalesce(sum(l.balance_due), 0) from accounting.dunning_entry e join accounting.journal_line l on l.journal_entry_id = e.fee_entry_id
                where e.dunning_id = d.id and l.balance_due > 0)),
    'payment', jsonb_build_object('iban', v_iban));
end $$;
comment on function accounting.dunning_letter_data(bigint) is 'Everything reports/reminder.typ needs to print the reminder letter of a customer (accounting.dunning row) as JSON: its overdue invoices, the level reached, open reminder fees and the account to pay to. Runs as the caller.';

-- =====================================================================
-- 1b. Doubtful receivables: a provision by age (accounting.bad_debt_rule), adjusted at each date to what the open
--     overdue invoices call for, and the write-off of an invoice that will not be paid. The provision is on the amount
--     without tax (the VAT on an unpaid invoice is recovered from the tax authority, not lost).
-- =====================================================================
create table accounting.bad_debt_rule (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  days_overdue int not null check (days_overdue >= 0),
  percent    numeric not null check (percent > 0 and percent <= 100),
  unique (company_id, days_overdue)
);
comment on table accounting.bad_debt_rule is 'Provision rate for doubtful receivables by age: an invoice overdue by at least days_overdue is provided for at percent of its open amount without tax (the rule with the most days that applies). Used by accounting.bad_debt_provision. | flags: audited';
comment on column accounting.bad_debt_rule.company_id is 'Company whose rule it is (default: the request''s company).';
comment on column accounting.bad_debt_rule.days_overdue is 'Days past due from which the rate applies; an invoice takes the rule with the most days it has reached. Unique per company.';
comment on column accounting.bad_debt_rule.percent is 'Provision rate in percent (0 to 100) of the invoice''s open amount without tax.';

create function accounting.bad_debt_assessment(p_company_id bigint, p_as_of date default current_date)
returns table (journal_line_id bigint, journal_entry_id bigint, entry_name text, party_id bigint, party_name text, due_on date, days_overdue int,
               open_amount numeric, base numeric, percent numeric, provision numeric)
language sql stable as $$
  select l.id, m.id, m.name, p.id, p.name, coalesce(l.due_on, l.date), (p_as_of - coalesce(l.due_on, l.date))::int, l.balance_due,
         round(l.balance_due * case when m.gross_total <> 0 then m.net_total / m.gross_total else 1 end, 2), r.percent,
         round(round(l.balance_due * case when m.gross_total <> 0 then m.net_total / m.gross_total else 1 end, 2) * r.percent / 100.0, 2)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.account a on a.id = l.account_id and a.type = 'receivable'
    left join core.party p on p.id = core.account_holder(l.party_id)
    cross join lateral (select percent from accounting.bad_debt_rule b
                         where b.company_id = p_company_id and b.days_overdue <= p_as_of - coalesce(l.due_on, l.date)
                         order by b.days_overdue desc limit 1) r
   where l.company_id = p_company_id and l.balance_due > 0 and l.date <= p_as_of
   order by p.name, coalesce(l.due_on, l.date), l.id
$$;
comment on function accounting.bad_debt_assessment(bigint, date) is '@action The doubtful receivables at a date: each open customer item overdue enough for a bad debt rule, its open amount, the base without tax, the rate and the provision it calls for. Open amounts are today''s. Read-only.';

create function accounting.bad_debt_provision(p_company_id bigint, p_as_of date default current_date) returns jsonb
language plpgsql set app.action = 'on' as $$
declare v_prov bigint; v_exp bigint; v_rel bigint; v_target numeric; v_current numeric; v_adj numeric; v_entry bigint; v_date date;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if not exists (select 1 from accounting.bad_debt_rule where company_id = p_company_id) then
    perform core.fail('no_bad_debt_rules', 'the company has no bad debt rules', 'Add rows to accounting.bad_debt_rule, e.g. 90 days overdue: 50 percent.');
  end if;
  v_prov := accounting.setting_id(p_company_id, 'bad_debt_provision_account_id');
  v_exp := accounting.setting_id(p_company_id, 'bad_debt_expense_account_id');
  v_rel := coalesce(accounting.setting_id(p_company_id, 'bad_debt_release_account_id'), v_exp);
  if v_prov is null or v_exp is null then
    perform core.fail('missing_account', 'the bad debt accounts are not configured', 'Set the company settings bad_debt_provision_account_id and bad_debt_expense_account_id.');
  end if;
  select coalesce(sum(provision), 0) into v_target from accounting.bad_debt_assessment(p_company_id, p_as_of);
  select coalesce(-sum(l.debit - l.credit), 0) into v_current
    from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
   where l.account_id = v_prov and l.date <= p_as_of;
  v_adj := v_target - v_current;
  v_date := accounting.open_date(p_company_id, p_as_of);
  if v_adj <> 0 then
    v_entry := accounting.post_simple_entry(p_company_id, accounting.setting_id(p_company_id, 'misc_journal_id'), v_date,
                 'Bad debt provision ' || to_char(p_as_of, 'YYYY-MM-DD'),
                 jsonb_build_array(jsonb_build_object('account_id', case when v_adj > 0 then v_exp else v_rel end, 'debit', greatest(v_adj, 0), 'credit', greatest(-v_adj, 0)),
                                   jsonb_build_object('account_id', v_prov, 'debit', greatest(-v_adj, 0), 'credit', greatest(v_adj, 0))));
    perform core.emit('accounting.bad_debt.provisioned', 'accounting.journal_entry', v_entry, jsonb_build_object('target', v_target, 'adjustment', v_adj), p_company_id);
  end if;
  return jsonb_build_object('target', v_target, 'previous', v_current, 'adjustment', v_adj, 'journal_entry_id', v_entry, 'date', v_date);
end $$;
comment on function accounting.bad_debt_provision(bigint, date) is '@action Bring the provision for doubtful receivables to what accounting.bad_debt_assessment calls for at p_as_of: posts the difference (bad_debt_expense_account_id against bad_debt_provision_account_id, a release to bad_debt_release_account_id when it falls), dated p_as_of or the first open day. Run it at each period end. Returns {target, previous, adjustment, journal_entry_id, date}.';

create function accounting.bad_debt_write_off(p_journal_entry_id bigint, p_date date default current_date, p_reason text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_loss bigint; v_open numeric; v_entry bigint; v_lines bigint[];
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state <> 'posted' or m.type not in ('customer_invoice', 'customer_receipt') then
    perform core.fail('not_writable_off', 'only posted customer invoices are written off');
  end if;
  select coalesce(sum(l.balance_due), 0), array_agg(l.id) into v_open, v_lines
    from accounting.journal_line l join accounting.account a on a.id = l.account_id and a.type = 'receivable'
   where l.journal_entry_id = m.id and l.balance_due > 0;
  if v_open <= 0 then perform core.fail('nothing_open', format('%s has nothing left to pay', m.name)); end if;
  v_loss := coalesce(accounting.setting_id(m.company_id, 'bad_debt_loss_account_id'), accounting.setting_id(m.company_id, 'bad_debt_expense_account_id'));
  if v_loss is null then
    perform core.fail('missing_account', 'the bad debt loss account is not configured', 'Set the company setting bad_debt_loss_account_id (or bad_debt_expense_account_id).');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (m.company_id, accounting.setting_id(m.company_id, 'misc_journal_id'), 'entry', accounting.open_date(m.company_id, p_date),
          (select currency_id from core.company where id = m.company_id), format('Bad debt %s%s', m.name, coalesce(': ' || p_reason, '')), m.name)
  returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit)
  select v_entry, m.company_id, v_loss, m.party_id, 'Written off: ' || m.name, v_open, 0
  union all
  select v_entry, m.company_id, l.account_id, l.party_id, 'Written off: ' || m.name, 0, l.balance_due
    from accounting.journal_line l where l.id = any(v_lines);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  perform core.trust_begin();
  perform accounting.reconcile(v_lines || array(select w.id from accounting.journal_line w where w.journal_entry_id = v_entry and w.credit > 0));
  perform core.trust_end();
  perform core.emit('accounting.bad_debt.written_off', 'accounting.journal_entry', m.id, jsonb_build_object('amount', v_open, 'entry_id', v_entry), m.company_id);
  return v_entry;
end $$;
comment on function accounting.bad_debt_write_off(bigint, date, text) is '@action Write off what is left to pay on a posted customer invoice that will not be paid: the open amount goes to bad_debt_loss_account_id (default the bad debt expense account) and the invoice is settled. The next accounting.bad_debt_provision releases what was provided for it. Recover the VAT with the tax authority''s procedure (a credit note or the bad-debt relief box of the return). Returns the entry id.';

-- =====================================================================
-- 2. SEPA payment files
--    Credit transfers: ISO 20022 pain.001.001.09 as profiled by the EPC
--    "SEPA Credit Transfer Scheme Customer-to-PSP Implementation Guidelines"
--    (EPC132-08, 2023 version 1.0 onwards). Direct debits: pain.008.001.08
--    per the EPC "SEPA Core / B2B Direct Debit Scheme Customer-to-PSP
--    Implementation Guidelines" (EPC130-08 / EPC131-08, same versions).
-- =====================================================================
create table accounting.sepa_mandate (
  like core._base including all,
  company_id    bigint not null default core.company_id() references core.company,
  party_id      bigint not null references core.party,
  party_bank_account_id bigint not null references core.party_bank_account,
  reference     text not null,
  signed_on     date not null,
  scheme        text not null default 'CORE' check (scheme in ('CORE','B2B')),
  sequence_type text not null default 'FRST' check (sequence_type in ('FRST','RCUR','OOFF','FNAL')),
  state         text not null default 'active' check (state in ('active','used','revoked')),
  last_collection_on date,
  note          text
);
comment on table accounting.sepa_mandate is 'SEPA direct debit mandate signed by a customer (the debtor): which account may be debited, under which scheme, and the unique mandate reference quoted in every collection. | flags: audited';
comment on column accounting.sepa_mandate.party_id is 'The debtor: the customer (account holder) who signed the mandate.';
comment on column accounting.sepa_mandate.party_bank_account_id is 'The debtor''s account (IBAN) the mandate authorises debiting.';
comment on column accounting.sepa_mandate.reference is 'Unique mandate reference (UMR), at most 35 characters of the SEPA character set; unique per company.';
comment on column accounting.sepa_mandate.scheme is 'CORE (consumers and businesses) or B2B (businesses only, no refund right).';
comment on column accounting.sepa_mandate.sequence_type is 'Sequence type of the next collection: FRST first of a series, RCUR recurring, OOFF one-off, FNAL final. Moves from FRST to RCUR after the first collection is done.';
comment on column accounting.sepa_mandate.state is '[action-only] active -> used (a one-off or final collection was done) or revoked (accounting.sepa_mandate_revoke).';
comment on column accounting.sepa_mandate.last_collection_on is 'Date of the last collection made under the mandate (server set).';
comment on column accounting.sepa_mandate.company_id is 'Company that is the creditor (default: the request''s company); its setting sepa_creditor_id is quoted in the collections.';
comment on column accounting.sepa_mandate.signed_on is 'Date the debtor signed the mandate (not in the future); a batch only uses mandates signed by its date.';
comment on column accounting.sepa_mandate.note is 'Free note; accounting.sepa_mandate_revoke appends the reason given (Revoked: ...).';
create unique index on accounting.sepa_mandate (company_id, upper(reference));

create function accounting.sepa_mandate_check() returns trigger language plpgsql as $$
declare v_iban text; v_owner bigint;
begin
  if new.reference !~ '^[A-Za-z0-9/?:().,''+ -]{1,35}$' then
    perform core.fail('mandate_reference_invalid', 'a mandate reference has at most 35 characters of the SEPA character set (letters, digits, / - ? : ( ) . , '' + space)', null, 'reference');
  end if;
  if new.signed_on > current_date then
    perform core.fail('mandate_signed_future', 'a mandate cannot be signed in the future', null, 'signed_on');
  end if;
  select account_number, core.account_holder(party_id) into v_iban, v_owner from core.party_bank_account where id = new.party_bank_account_id;
  if v_owner is distinct from core.account_holder(new.party_id) then
    perform core.fail('mandate_account_party', 'the bank account belongs to another party', 'Use an account of the debtor or of its company.', 'party_bank_account_id');
  end if;
  if not accounting.iban_check(v_iban) then
    perform core.fail('iban_invalid', format('%s is not a valid IBAN', v_iban), 'Correct the account number of the bank account.', 'party_bank_account_id');
  end if;
  new.party_id := core.account_holder(new.party_id);
  return new;
end $$;
create trigger sepa_mandate_check before insert or update on accounting.sepa_mandate
  for each row execute function accounting.sepa_mandate_check();

create function accounting.sepa_mandate_revoke(p_mandate_id bigint, p_reason text default null) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.sepa_mandate', p_mandate_id, 'write');
  update accounting.sepa_mandate set state = 'revoked', note = coalesce(nullif(concat_ws(E'\n', note, 'Revoked: ' || p_reason), ''), note)
   where id = p_mandate_id and state = 'active';
  if not found then perform core.fail('mandate_not_active', 'only an active mandate can be revoked'); end if;
end $$;
comment on function accounting.sepa_mandate_revoke(bigint, text) is '@action Revoke a direct debit mandate (the customer withdrew it): no further collection can use it. [when state in (active)]';

-- Payee accounts: a credit transfer pays only an account a second person confirmed, so whoever enters or changes an IBAN
-- (a person, an import or an agent) cannot also send money to it.
create function core.party_bank_account_trust(p_account_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.party_bank_account', p_account_id, 'write');
  if core.uid() is not null then
    if (select kind from core.app_user where id = core.uid()) = 'agent' then
      perform core.fail('trust_agent', 'an agent cannot confirm a bank account', 'A member of staff confirms it.');
    end if;
    if exists (select 1 from core.party_bank_account where id = p_account_id and created_by = core.uid())
       or exists (select 1 from core.audit_log where entity = 'core.party_bank_account' and entity_id = p_account_id and user_id = core.uid()
                    and (operation = 'insert' or changes ?| array['account_number', 'bank_id', 'party_id'])) then
      perform core.fail('trust_own_change', 'you entered or changed this bank account, so someone else confirms it', 'Ask a colleague to check the account with the party and confirm it.');
    end if;
  end if;
  update core.party_bank_account set trusted = true where id = p_account_id and not trusted;
end $$;
comment on function core.party_bank_account_trust(bigint) is '@action Confirm a bank account after checking it with its owner: credit transfers can then pay it. Refused to whoever created it or changed its account number, bank or party, and to agents. [when trusted in (false)]';

create function core.party_bank_account_untrust() returns trigger language plpgsql as $$
begin
  new.trusted := false;
  return new;
end $$;
create trigger party_bank_account_untrust before update of account_number, bank_id, party_id on core.party_bank_account
  for each row when (old.account_number is distinct from new.account_number or old.bank_id is distinct from new.bank_id or old.party_id is distinct from new.party_id)
  execute function core.party_bank_account_untrust();

create table accounting.payment_batch (
  like core._base including all,
  company_id   bigint not null default core.company_id() references core.company,
  name         text,
  journal_id   bigint not null references accounting.journal,
  kind         text not null check (kind in ('credit_transfer','direct_debit')),
  execution_on date not null default current_date,
  state        text not null default 'draft' check (state in ('draft','exported','sent','done','cancelled')),
  message_id   text,
  file_name    text,
  control_sum  numeric(16,2) not null default 0,
  payment_count int not null default 0,
  attachment_id bigint references core.attachment on delete set null,
  exported_at  timestamptz
);
comment on table accounting.payment_batch is 'A SEPA payment file: outgoing vendor payments (credit_transfer, pain.001) or collections under mandates (direct_debit, pain.008) from one bank journal, created by accounting.payment_batch_generate and exported by accounting.payment_batch_export. | flags: audited';
comment on column accounting.payment_batch.name is 'Batch number (server set).';
comment on column accounting.payment_batch.journal_id is 'Bank journal whose account (journal.bank_account_id) is debited or credited.';
comment on column accounting.payment_batch.execution_on is 'Requested execution date (credit transfer) or collection date (direct debit); editable while draft.';
comment on column accounting.payment_batch.state is '[action-only] draft -> exported (payment_batch_export) -> sent (payment_batch_mark_sent) -> done (payment_batch_done); draft or exported -> cancelled (payment_batch_cancel).';
comment on column accounting.payment_batch.message_id is 'ISO 20022 message identification (GrpHdr/MsgId), unique per file so the bank refuses a duplicate upload (server set).';
comment on column accounting.payment_batch.file_name is 'Name of the exported XML file (server set).';
comment on column accounting.payment_batch.control_sum is 'Sum of the payment amounts (GrpHdr/CtrlSum, server computed).';
comment on column accounting.payment_batch.payment_count is 'Number of payments (GrpHdr/NbOfTxs, server computed).';
comment on column accounting.payment_batch.attachment_id is 'The last exported file (server set).';
comment on column accounting.payment_batch.exported_at is 'When the file was last exported (server set).';
comment on column accounting.payment_batch.company_id is 'Company making the payments or collections (default: the request''s company).';
comment on column accounting.payment_batch.kind is 'credit_transfer: outgoing payments to vendors (pain.001.001.09); direct_debit: collections from customers under their mandates (pain.008.001.08). Decided by the direction of the payments batched.';
create unique index on accounting.payment_batch (company_id, name);

create table accounting.payment_batch_line (
  like core._base including all,
  batch_id     bigint not null references accounting.payment_batch on delete cascade,
  payment_id   bigint not null references accounting.payment,
  end_to_end_id text not null,
  amount       numeric(16,2) not null,
  party_id     bigint references core.party,
  party_name   text,
  iban         text not null,
  bic          text,
  mandate_id   bigint references accounting.sepa_mandate,
  sequence_type text check (sequence_type in ('FRST','RCUR','OOFF','FNAL')),
  remittance   text
);
comment on table accounting.payment_batch_line is 'One payment of a SEPA batch, with the counterparty account, mandate and remittance information frozen when the batch was created. A payment belongs to at most one batch.';
comment on column accounting.payment_batch_line.end_to_end_id is 'End-to-end identification passed unchanged to the counterparty (PmtId/EndToEndId).';
comment on column accounting.payment_batch_line.iban is 'Creditor IBAN (credit transfer) or debtor IBAN (direct debit).';
comment on column accounting.payment_batch_line.remittance is 'Unstructured remittance information, at most 140 characters (RmtInf/Ustrd).';
comment on column accounting.payment_batch_line.batch_id is 'Batch the payment is in.';
comment on column accounting.payment_batch_line.payment_id is 'The payment sent or collected by the line; a payment is in at most one batch.';
comment on column accounting.payment_batch_line.amount is 'Amount in EUR frozen from the payment; the export is refused if the payment no longer matches it.';
comment on column accounting.payment_batch_line.party_id is 'Payee (credit transfer) or debtor (direct debit): the account holder of the payment''s party.';
comment on column accounting.payment_batch_line.party_name is 'Name of the payee or debtor as written in the file (Cdtr/Nm or Dbtr/Nm): the bank account''s holder name, else the party name, at most 70 characters.';
comment on column accounting.payment_batch_line.bic is 'BIC of the counterparty''s bank (core.bank.bic), upper case; NULL when unknown (optional within SEPA).';
comment on column accounting.payment_batch_line.mandate_id is 'Direct debit mandate the collection runs under; NULL on a credit transfer.';
comment on column accounting.payment_batch_line.sequence_type is 'Sequence type of the collection as the mandate stood when the batch was made: FRST first of a series, RCUR recurring, OOFF one-off, FNAL final. NULL on a credit transfer.';
create unique index on accounting.payment_batch_line (payment_id);
create trigger payment_batch_line_written_by_actions before insert or update or delete on accounting.payment_batch_line for each row
  execute function accounting.written_by_actions('Batch lines are frozen by accounting.payment_batch_generate; cancel the batch (payment_batch_cancel) and generate a new one.');

-- a batch is created by accounting.payment_batch_generate; outside an action only a draft's execution date changes, and
-- only a draft or cancelled batch can be deleted
create function accounting.payment_batch_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{execution_on,extra,updated_at,updated_by,search_vector}';
begin
  if core.in_action() or core.is_maintenance() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    perform core.fail('written_by_actions', 'a SEPA batch is created by accounting.payment_batch_generate', 'Call accounting.payment_batch_generate with the payments.');
  elsif tg_op = 'DELETE' then
    if old.state not in ('draft', 'cancelled') then
      perform core.fail('batch_not_deletable', format('the batch is %s and stays on record', old.state), 'Cancel an exported batch first (payment_batch_cancel).');
    end if;
    return old;
  elsif (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free)
        or (new.execution_on is distinct from old.execution_on and old.state <> 'draft') then
    perform core.fail('written_by_actions', 'a SEPA batch is changed by its actions only (its execution date while draft excepted)', 'Cancel the batch and generate a new one.');
  end if;
  return new;
end $$;
create trigger payment_batch_before before insert or update or delete on accounting.payment_batch for each row execute function accounting.payment_batch_before();

-- the lines of a credit transfer batch whose IBAN is no longer a confirmed account of the payee: the account was corrected,
-- replaced, deleted or its confirmation cleared after the batch froze it, so the file would pay an account nobody stands behind
create function accounting.payment_batch_unconfirmed(p_batch_id bigint) returns setof accounting.payment_batch_line language sql stable as $$
  select l.* from accounting.payment_batch_line l join accounting.payment_batch b on b.id = l.batch_id
   where l.batch_id = p_batch_id and b.kind = 'credit_transfer'
     and not exists (select 1 from core.party_bank_account ba
                      where core.account_holder(ba.party_id) = l.party_id and ba.trusted
                        and accounting.iban_normalize(ba.account_number) = l.iban)
$$;
comment on function accounting.payment_batch_unconfirmed(bigint) is 'Lines of a credit transfer batch whose IBAN is no longer a confirmed account of the payee.';

-- the frozen lines still add up to the batch totals and match their payments (amount, EUR, not cancelled), and still pay confirmed accounts
create function accounting.payment_batch_verify(p_batch_id bigint) returns void language plpgsql stable as $$
declare b accounting.payment_batch; v_sum numeric; v_n int;
begin
  select * into b from accounting.payment_batch where id = p_batch_id;
  select coalesce(sum(amount), 0), count(*) into v_sum, v_n from accounting.payment_batch_line where batch_id = p_batch_id;
  if v_sum <> b.control_sum or v_n <> b.payment_count then
    perform core.fail('batch_altered', format('the batch lines add up to %s in %s payments, the batch says %s in %s', v_sum, v_n, b.control_sum, b.payment_count),
                      'Cancel the batch and generate a new one.');
  end if;
  if exists (select 1 from accounting.payment_batch_line l join accounting.payment p on p.id = l.payment_id
              where l.batch_id = p_batch_id
                and (p.amount <> l.amount or p.currency_id <> (select id from core.currency where code = 'EUR') or p.state = 'cancelled'
                     or p.company_id <> b.company_id)) then
    perform core.fail('batch_altered', 'a payment of the batch changed or was cancelled after the batch was made', 'Cancel the batch and generate a new one.');
  end if;
  if exists (select 1 from accounting.payment_batch_unconfirmed(p_batch_id)) then
    perform core.fail('bank_account_changed', 'a payee account of the batch was corrected or is no longer confirmed since the batch was made',
                      'Cancel the batch, have the corrected account confirmed (core.party_bank_account_trust) and generate a new one.');
  end if;
end $$;
comment on function accounting.payment_batch_verify(bigint) is 'Raises batch_altered unless the lines of a SEPA batch add up to its control sum and count and every payment still has the amount on its line, in EUR, not cancelled; bank_account_changed when a credit transfer line pays an IBAN that is no longer a confirmed account of its payee.';

create function accounting.payment_batch_generate(p_company_id bigint, p_journal_id bigint, p_payment_ids bigint[]) returns bigint
language plpgsql set app.action = 'on' as $$
declare j accounting.journal; v_iban text; v_dir text; v_kind text; v_eur bigint := (select id from core.currency where code = 'EUR');
        v_batch bigint; v_name text; p record; v_acc record; v_mandate accounting.sepa_mandate; v_n int; v_dirs int;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  perform core.require_row('accounting.payment', x, 'write') from unnest(p_payment_ids) x;
  if coalesce(cardinality(p_payment_ids), 0) = 0 then perform core.fail('batch_empty', 'give at least one payment', null, 'payment_ids'); end if;
  select * into j from accounting.journal where id = p_journal_id and company_id = p_company_id;
  if not found or j.type <> 'bank' then
    perform core.fail('journal_type', 'a SEPA batch needs a bank journal of the company', null, 'journal_id');
  end if;
  select account_number into v_iban from core.party_bank_account where id = j.bank_account_id;
  if not accounting.iban_check(v_iban) then
    perform core.fail('journal_iban_missing', format('bank journal %s has no valid IBAN', j.code), 'Set journal.bank_account_id to a company bank account with a valid IBAN.', 'journal_id');
  end if;
  select count(*), min(direction), count(distinct direction) into v_n, v_dir, v_dirs
    from accounting.payment where id = any(p_payment_ids) and company_id = p_company_id;
  if v_n <> cardinality(p_payment_ids) then
    perform core.fail('not_found', 'some payments do not exist in this company', null, 'payment_ids');
  end if;
  if v_dirs > 1 then perform core.fail('batch_mixed', 'payments of one batch all go out (credit transfer) or all come in (direct debit)', null, 'payment_ids'); end if;
  v_kind := case v_dir when 'outbound' then 'credit_transfer' else 'direct_debit' end;
  if exists (select 1 from accounting.payment where id = any(p_payment_ids) and (currency_id <> v_eur or amount <= 0 or state = 'cancelled')) then
    perform core.fail('sepa_currency', 'SEPA payments must be positive amounts in EUR and not cancelled', null, 'payment_ids');
  end if;
  if exists (select 1 from accounting.payment_batch_line where payment_id = any(p_payment_ids)) then
    perform core.fail('payment_batched', 'some payments are already in a batch', 'Cancel that batch first or leave those payments out.', 'payment_ids');
  end if;
  if v_kind = 'direct_debit' and not accounting.sepa_creditor_id_check(accounting.setting_text(p_company_id, 'sepa_creditor_id')) then
    perform core.fail('creditor_id_missing', 'direct debits need the company''s SEPA creditor identifier',
                      'Set company.settings.sepa_creditor_id (e.g. BE68ZZZ0123456789, issued by your bank).');
  end if;
  v_name := core.next_number('accounting.payment_batch', p_company_id, current_date, 'SEPA/{year}/', 'yearly');
  insert into accounting.payment_batch (company_id, name, journal_id, kind, execution_on, message_id)
  values (p_company_id, v_name, p_journal_id, v_kind,
          greatest(case v_kind when 'direct_debit' then current_date + 2 else current_date end,
                   (select max(date) from accounting.payment where id = any(p_payment_ids))),
          accounting.sepa_id(replace(v_name, '/', '-') || '-' || to_char(clock_timestamp(), 'YYMMDDHH24MISS')))
  returning id into v_batch;
  for p in select * from accounting.payment where id = any(p_payment_ids) order by id loop
    v_mandate := null;
    if v_kind = 'credit_transfer' then
      -- the vendor's account: the one on the payment, else its confirmed active account; an unconfirmed account is refused
      if p.party_bank_account_id is not null
         and not exists (select 1 from core.party_bank_account ba where ba.id = p.party_bank_account_id
                           and core.account_holder(ba.party_id) = core.account_holder(p.party_id)) then
        perform core.fail('bank_account_party', format('the bank account of the payment to %s belongs to another party', (select name from core.party where id = p.party_id)),
                          'Use an account of the payee or of its company.', 'payment_ids');
      end if;
      select ba.id, ba.account_number, b.bic, coalesce(ba.holder_name, pa.name) as holder, ba.trusted into v_acc
        from core.party_bank_account ba join core.party pa on pa.id = core.account_holder(p.party_id) left join core.bank b on b.id = ba.bank_id
       where core.account_holder(ba.party_id) = pa.id and (ba.id = p.party_bank_account_id or (p.party_bank_account_id is null and ba.active))
       order by (ba.id = p.party_bank_account_id) desc, ba.trusted desc, ba.id desc limit 1;
    else
      select * into v_mandate from accounting.sepa_mandate
       where company_id = p_company_id and party_id = core.account_holder(p.party_id) and state = 'active' and signed_on <= current_date
       order by signed_on desc, id desc limit 1;
      if v_mandate.id is null then
        perform core.fail('mandate_missing', format('%s has no active direct debit mandate', (select name from core.party where id = p.party_id)),
                          'Record the signed mandate in accounting.sepa_mandate first.', 'payment_ids');
      end if;
      select ba.id, ba.account_number, b.bic, coalesce(ba.holder_name, pa.name) as holder into v_acc
        from core.party_bank_account ba join core.party pa on pa.id = v_mandate.party_id left join core.bank b on b.id = ba.bank_id
       where ba.id = v_mandate.party_bank_account_id;
    end if;
    if v_acc.id is null or not accounting.iban_check(v_acc.account_number) then
      perform core.fail('iban_invalid', format('%s has no bank account with a valid IBAN', (select name from core.party where id = p.party_id)),
                        'Add the IBAN in core.party_bank_account (checked with mod 97).', 'payment_ids');
    end if;
    if v_acc.bic is not null and not accounting.bic_check(v_acc.bic) then
      perform core.fail('bic_invalid', format('%s is not a valid BIC', v_acc.bic), 'Correct the BIC of the bank (core.bank.bic).', 'payment_ids');
    end if;
    if v_kind = 'credit_transfer' and not v_acc.trusted then
      perform core.fail('bank_account_untrusted', format('the account %s of %s has not been confirmed', v_acc.account_number, (select name from core.party where id = p.party_id)),
                        'A second person checks it with the supplier and confirms it (core.party_bank_account_trust).', 'payment_ids');
    end if;
    insert into accounting.payment_batch_line (batch_id, payment_id, end_to_end_id, amount, party_id, party_name, iban, bic, mandate_id, sequence_type, remittance)
    values (v_batch, p.id, accounting.sepa_id(coalesce(p.name, 'PAY-' || p.id)), p.amount, core.account_holder(p.party_id),
            accounting.sepa_text(v_acc.holder, 70), accounting.iban_normalize(v_acc.account_number), upper(nullif(trim(v_acc.bic), '')),
            v_mandate.id, v_mandate.sequence_type, accounting.sepa_text(coalesce(p.memo, p.name, 'Payment ' || p.id), 140));
  end loop;
  update accounting.payment_batch set control_sum = (select sum(amount) from accounting.payment_batch_line where batch_id = v_batch),
         payment_count = (select count(*) from accounting.payment_batch_line where batch_id = v_batch)
   where id = v_batch;
  perform core.emit('accounting.payment_batch.created', 'accounting.payment_batch', v_batch, jsonb_build_object('name', v_name, 'kind', v_kind, 'count', cardinality(p_payment_ids)), p_company_id);
  return v_batch;
end $$;
comment on function accounting.payment_batch_generate(bigint, bigint, bigint[]) is '@action Group EUR payments not yet batched into a SEPA batch on a bank journal: outbound vendor payments make a credit transfer batch, inbound customer payments a direct debit batch (each customer needs an active mandate). Every counterparty IBAN is checked (mod 97) and BICs by format; amounts and accounts are frozen on the batch lines. A credit transfer only pays a confirmed account (core.party_bank_account_trust). Returns the batch id.';

create function accounting.payment_batch_xml(p_batch_id bigint) returns text language plpgsql stable as $$
-- Mandatory elements per the EPC implementation guidelines (EPC132-08 for pain.001.001.09, EPC130-08 / EPC131-08 for
-- pain.008.001.08): GrpHdr (MsgId, CreDtTm, NbOfTxs, CtrlSum, InitgPty/Nm); per PmtInf: PmtInfId, PmtMtd, NbOfTxs, CtrlSum,
-- PmtTpInf/SvcLvl/Cd = SEPA (+ LclInstrm and SeqTp for direct debits), the execution/collection date, the ordering party's
-- name, IBAN and agent (BIC, or Othr/Id NOTPROVIDED), ChrgBr = SLEV (+ CdtrSchmeId for direct debits); per transaction:
-- EndToEndId, the EUR amount, the counterparty's name and IBAN (+ mandate id and signature date for direct debits),
-- and at most 140 characters of unstructured remittance information.
declare b accounting.payment_batch; v_company text; v_iban text; v_bic text; v_cid text; g record; v_tx text; v_pmt text := ''; v_i int := 0; v_doc text;
begin
  select * into b from accounting.payment_batch where id = p_batch_id;
  if not found then perform core.fail('not_found', format('accounting.payment_batch %s not found or not accessible', p_batch_id)); end if;
  select accounting.sepa_text(co.name, 70) into v_company from core.company co where co.id = b.company_id;
  select accounting.iban_normalize(ba.account_number), upper(bk.bic) into v_iban, v_bic
    from accounting.journal j join core.party_bank_account ba on ba.id = j.bank_account_id left join core.bank bk on bk.id = ba.bank_id where j.id = b.journal_id;
  v_cid := upper(regexp_replace(coalesce(accounting.setting_text(b.company_id, 'sepa_creditor_id'), ''), '\s', '', 'g'));
  -- one payment information block per scheme and sequence type (direct debit) or a single one (credit transfer)
  for g in select coalesce(m.scheme, '') as scheme, coalesce(l.sequence_type, '') as seq, count(*) as n, sum(l.amount) as total,
                  array_agg(l.id order by l.id) as ids
             from accounting.payment_batch_line l left join accounting.sepa_mandate m on m.id = l.mandate_id
            where l.batch_id = b.id group by 1, 2 order by 1, 2 loop
    v_i := v_i + 1;
    select string_agg(
      case when b.kind = 'credit_transfer' then
        '<CdtTrfTxInf>'
        || '<PmtId>' || accounting.xml_el('EndToEndId', l.end_to_end_id) || '</PmtId>'
        || '<Amt><InstdAmt Ccy="EUR">' || accounting.xml_amount(l.amount) || '</InstdAmt></Amt>'
        || case when l.bic is not null then '<CdtrAgt><FinInstnId>' || accounting.xml_el('BICFI', l.bic) || '</FinInstnId></CdtrAgt>' else '' end
        || '<Cdtr>' || accounting.xml_el('Nm', coalesce(l.party_name, 'Unknown')) || '</Cdtr>'
        || '<CdtrAcct><Id>' || accounting.xml_el('IBAN', l.iban) || '</Id></CdtrAcct>'
        || accounting.xml_wrap('RmtInf', accounting.xml_el('Ustrd', l.remittance))
        || '</CdtTrfTxInf>'
      else
        '<DrctDbtTxInf>'
        || '<PmtId>' || accounting.xml_el('EndToEndId', l.end_to_end_id) || '</PmtId>'
        || '<InstdAmt Ccy="EUR">' || accounting.xml_amount(l.amount) || '</InstdAmt>'
        || '<DrctDbtTx><MndtRltdInf>' || accounting.xml_el('MndtId', m.reference) || accounting.xml_el('DtOfSgntr', m.signed_on::text) || '</MndtRltdInf></DrctDbtTx>'
        || '<DbtrAgt><FinInstnId>' || coalesce(nullif(accounting.xml_el('BICFI', l.bic), ''), '<Othr><Id>NOTPROVIDED</Id></Othr>') || '</FinInstnId></DbtrAgt>'
        || '<Dbtr>' || accounting.xml_el('Nm', coalesce(l.party_name, 'Unknown')) || '</Dbtr>'
        || '<DbtrAcct><Id>' || accounting.xml_el('IBAN', l.iban) || '</Id></DbtrAcct>'
        || accounting.xml_wrap('RmtInf', accounting.xml_el('Ustrd', l.remittance))
        || '</DrctDbtTxInf>'
      end, '' order by l.id)
      into v_tx
      from accounting.payment_batch_line l left join accounting.sepa_mandate m on m.id = l.mandate_id where l.id = any(g.ids);
    v_pmt := v_pmt || '<PmtInf>'
      || accounting.xml_el('PmtInfId', accounting.sepa_id(b.message_id || '-' || v_i))
      || '<PmtMtd>' || case b.kind when 'credit_transfer' then 'TRF' else 'DD' end || '</PmtMtd>'
      || '<BtchBookg>true</BtchBookg>'
      || '<NbOfTxs>' || g.n || '</NbOfTxs><CtrlSum>' || accounting.xml_amount(g.total) || '</CtrlSum>'
      || '<PmtTpInf><SvcLvl><Cd>SEPA</Cd></SvcLvl>'
      || case when b.kind = 'direct_debit' then '<LclInstrm><Cd>' || g.scheme || '</Cd></LclInstrm><SeqTp>' || g.seq || '</SeqTp>' else '' end
      || '</PmtTpInf>'
      || case b.kind
           when 'credit_transfer' then
             '<ReqdExctnDt><Dt>' || b.execution_on || '</Dt></ReqdExctnDt>'
             || '<Dbtr>' || accounting.xml_el('Nm', v_company) || '</Dbtr>'
             || '<DbtrAcct><Id>' || accounting.xml_el('IBAN', v_iban) || '</Id></DbtrAcct>'
             || '<DbtrAgt><FinInstnId>' || coalesce(nullif(accounting.xml_el('BICFI', v_bic), ''), '<Othr><Id>NOTPROVIDED</Id></Othr>') || '</FinInstnId></DbtrAgt>'
             || '<ChrgBr>SLEV</ChrgBr>'
           else
             '<ReqdColltnDt>' || b.execution_on || '</ReqdColltnDt>'
             || '<Cdtr>' || accounting.xml_el('Nm', v_company) || '</Cdtr>'
             || '<CdtrAcct><Id>' || accounting.xml_el('IBAN', v_iban) || '</Id></CdtrAcct>'
             || '<CdtrAgt><FinInstnId>' || coalesce(nullif(accounting.xml_el('BICFI', v_bic), ''), '<Othr><Id>NOTPROVIDED</Id></Othr>') || '</FinInstnId></CdtrAgt>'
             || '<ChrgBr>SLEV</ChrgBr>'
             || '<CdtrSchmeId><Id><PrvtId><Othr>' || accounting.xml_el('Id', v_cid) || '<SchmeNm><Prtry>SEPA</Prtry></SchmeNm></Othr></PrvtId></Id></CdtrSchmeId>'
         end
      || v_tx || '</PmtInf>';
  end loop;
  v_doc := '<?xml version="1.0" encoding="UTF-8"?>' || E'\n'
    || case b.kind when 'credit_transfer'
         then '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:pain.001.001.09" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><CstmrCdtTrfInitn>'
         else '<Document xmlns="urn:iso:std:iso:20022:tech:xsd:pain.008.001.08" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><CstmrDrctDbtInitn>' end
    || '<GrpHdr>' || accounting.xml_el('MsgId', b.message_id)
    || '<CreDtTm>' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') || '</CreDtTm>'
    || '<NbOfTxs>' || b.payment_count || '</NbOfTxs><CtrlSum>' || accounting.xml_amount(b.control_sum) || '</CtrlSum>'
    || '<InitgPty>' || accounting.xml_el('Nm', v_company) || '</InitgPty></GrpHdr>'
    || v_pmt
    || case b.kind when 'credit_transfer' then '</CstmrCdtTrfInitn>' else '</CstmrDrctDbtInitn>' end || '</Document>' || E'\n';
  perform xmlparse(document v_doc);   -- well-formed or it raises
  return v_doc;
end $$;
comment on function accounting.payment_batch_xml(bigint) is 'The ISO 20022 XML of a SEPA batch: pain.001.001.09 for a credit transfer, pain.008.001.08 for a direct debit (grouped per scheme and sequence type). Checked for well-formedness.';

create function accounting.payment_batch_export(p_batch_id bigint) returns jsonb language plpgsql set app.action = 'on' as $$
declare b accounting.payment_batch; v_xml text; v_bytes bytea; v_att bigint; v_file text;
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  select * into b from accounting.payment_batch where id = p_batch_id for update;
  if b.state not in ('draft','exported') then
    perform core.fail('batch_not_exportable', format('the batch is %s', b.state), 'Only draft or exported batches can be (re-)exported; the message id stays the same so a bank refuses a duplicate upload.');
  end if;
  if b.payment_count = 0 then perform core.fail('batch_empty', 'the batch has no payments'); end if;
  perform accounting.payment_batch_verify(b.id);
  v_xml := accounting.payment_batch_xml(b.id);
  v_bytes := convert_to(v_xml, 'UTF8');
  v_file := b.message_id || case b.kind when 'credit_transfer' then '.pain001.xml' else '.pain008.xml' end;
  if b.attachment_id is not null then delete from core.attachment where id = b.attachment_id; end if;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  values ('accounting.payment_batch', b.id, v_file, 'application/xml', octet_length(v_bytes), encode(sha256(v_bytes), 'hex'), v_bytes, b.company_id)
  returning id into v_att;
  update accounting.payment_batch set state = 'exported', file_name = v_file, attachment_id = v_att, exported_at = now() where id = b.id;
  perform core.emit('accounting.payment_batch.exported', 'accounting.payment_batch', b.id,
                    jsonb_build_object('name', b.name, 'file_name', v_file, 'control_sum', b.control_sum, 'count', b.payment_count), b.company_id);
  return jsonb_build_object('filename', v_file, 'content_type', 'application/xml', 'content', v_xml, 'attachment_id', v_att);
end $$;
comment on function accounting.payment_batch_export(bigint) is '@action Produce the SEPA XML file of a batch (pain.001.001.09 credit transfer or pain.008.001.08 direct debit), store it as an attachment of the batch and mark it exported. Refused (batch_altered) when the lines no longer add up to the control sum or a payment changed since the batch was made, and (bank_account_changed) when a payee account was corrected or is no longer confirmed. Returns {filename, content_type, content, attachment_id}; upload the content to your bank. [when state in (draft, exported)]';

create function accounting.payment_batch_mark_sent(p_batch_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  update accounting.payment_batch set state = 'sent' where id = p_batch_id and state = 'exported';
  if not found then perform core.fail('batch_not_exported', 'only an exported batch can be marked as sent'); end if;
end $$;
comment on function accounting.payment_batch_mark_sent(bigint) is '@action Record that the exported file was uploaded to the bank. [when state in (exported)]';

create function accounting.payment_batch_done(p_batch_id bigint) returns int language plpgsql set app.action = 'on' as $$
declare b accounting.payment_batch; v_id bigint; n int := 0;
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  select * into b from accounting.payment_batch where id = p_batch_id for update;
  if b.state not in ('exported','sent') then perform core.fail('batch_not_sent', 'only an exported or sent batch can be marked as done'); end if;
  perform accounting.payment_batch_verify(b.id);
  -- payments still in draft are booked now, with the batch's execution date
  for v_id in select p.id from accounting.payment_batch_line l join accounting.payment p on p.id = l.payment_id where l.batch_id = b.id and p.state = 'draft' loop
    update accounting.payment set date = b.execution_on where id = v_id;
    perform core.trust_begin(); perform accounting.payment_post(v_id); perform core.trust_end();
    n := n + 1;
  end loop;
  -- mandates: the first collection turns the series recurring; one-off and final collections use the mandate up
  update accounting.sepa_mandate m set last_collection_on = b.execution_on,
         sequence_type = case m.sequence_type when 'FRST' then 'RCUR' else m.sequence_type end,
         state = case when m.sequence_type in ('OOFF','FNAL') then 'used' else m.state end
   where m.id in (select mandate_id from accounting.payment_batch_line where batch_id = b.id);
  update accounting.payment_batch set state = 'done' where id = b.id;
  perform core.emit('accounting.payment_batch.done', 'accounting.payment_batch', b.id, jsonb_build_object('name', b.name, 'posted', n), b.company_id);
  return n;
end $$;
comment on function accounting.payment_batch_done(bigint) is '@action Confirm that the bank executed the batch: draft payments of the batch are posted at the execution date (after the same check as the export), and mandates move on (FRST becomes RCUR; OOFF and FNAL mandates are used up). Returns the number of payments posted. [when state in (exported, sent)]';

create function accounting.payment_batch_cancel(p_batch_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.payment_batch', p_batch_id, 'write');
  update accounting.payment_batch set state = 'cancelled' where id = p_batch_id and state in ('draft','exported');
  if not found then perform core.fail('batch_not_cancellable', 'only a draft or exported batch can be cancelled', 'A sent batch is with the bank: recall it there.'); end if;
  delete from accounting.payment_batch_line where batch_id = p_batch_id;   -- the payments can be batched again
end $$;
comment on function accounting.payment_batch_cancel(bigint) is '@action Cancel a draft or exported batch; its payments are released and can be put in another batch. [when state in (draft, exported)]';

-- =====================================================================
-- 3. E-invoicing: Peppol BIS Billing 3.0 (UBL 2.1) and UN/CEFACT CII
--    (Factur-X / ZUGFeRD, EN 16931 profile), both implementing the
--    European standard EN 16931-1:2017 semantic model (BT-/BG- terms).
--    Sources: docs.peppol.eu/poacc/billing/3.0 (syntax, rules, code lists
--    EAS, UNCL5305, VATEX, UN/ECE Rec 20) and the Factur-X 1.0.07 /
--    ZUGFeRD 2.3 specification (FNFE-MPE / FeRD).
-- =====================================================================
create table accounting.einvoice_tax_category (
  like core._base including all,
  tax_id    bigint not null unique references accounting.tax on delete cascade,
  category  text not null check (category in ('S','Z','E','AE','K','G','O','L','M')),
  exemption_reason_code text,
  exemption_reason text
);
comment on table accounting.einvoice_tax_category is 'How a tax is reported in e-invoices (EN 16931 VAT category, UNCL5305 subset). Without a row the category is derived: a non-zero rate is S (standard); a zero rate is K (intra-community supply), G (export), AE (reverse charge), O (outside the scope), E (exempt) or Z (zero rated) according to the tax''s legal notes and name.';
comment on column accounting.einvoice_tax_category.category is 'S standard rate, Z zero rated, E exempt, AE reverse charge, K intra-community supply, G export outside the EU, O outside the scope of VAT, L Canary Islands IGIC, M Ceuta and Melilla IPSI.';
comment on column accounting.einvoice_tax_category.exemption_reason_code is 'VATEX exemption reason code (CEF code list), e.g. VATEX-EU-IC, VATEX-EU-AE, VATEX-EU-G, VATEX-EU-O, VATEX-EU-132-1I.';
comment on column accounting.einvoice_tax_category.exemption_reason is 'Exemption reason text printed on the invoice (BT-120); default: the tax''s legal notes.';
comment on column accounting.einvoice_tax_category.tax_id is 'The tax whose e-invoice category is set; one row per tax.';

create function accounting.einvoice_tax(p_tax_id bigint) returns jsonb language sql stable as $$
  select jsonb_build_object('category', x.cat, 'percent', case when x.cat = 'O' then null else t.amount end,
           'reason_code', case when x.cat in ('S','Z') then null
                               else coalesce(c.exemption_reason_code, case x.cat when 'K' then 'VATEX-EU-IC' when 'G' then 'VATEX-EU-G'
                                                                                  when 'AE' then 'VATEX-EU-AE' when 'O' then 'VATEX-EU-O' end) end,
           'reason', case when x.cat in ('S','Z') then null
                          else coalesce(c.exemption_reason, t.legal_notes, case x.cat when 'E' then 'Exempt from VAT' when 'K' then 'Intra-community supply'
                                         when 'G' then 'Export outside the EU' when 'AE' then 'Reverse charge' when 'O' then 'Not subject to VAT' end) end)
    from accounting.tax t
    left join accounting.einvoice_tax_category c on c.tax_id = t.id
    cross join lateral (select coalesce(c.category,
      case when t.amount <> 0 then 'S'
           when concat_ws(' ', t.legal_notes, t.name) ~* '(intra-community supply|intracommunautaire|article 138)' then 'K'
           when concat_ws(' ', t.legal_notes, t.name) ~* '(reverse charge|autoliquidation|verlegging|cocontr|article 196|article 199)' then 'AE'
           when concat_ws(' ', t.legal_notes, t.name) ~* '(export|article 146)' then 'G'
           when concat_ws(' ', t.legal_notes, t.name) ~* '(outside the scope|hors (du )?champ|not subject)' then 'O'
           when concat_ws(' ', t.legal_notes, t.name) ~* '(exempt|exon|vrijgesteld|befreit)' then 'E'
           else 'Z' end) as cat) x
   where t.id = p_tax_id
$$;
comment on function accounting.einvoice_tax(bigint) is 'EN 16931 VAT category of a tax: {category, percent, reason_code, reason}.';

create function accounting.einvoice_endpoint(p_vat text, p_country text, p_override text default null) returns jsonb language plpgsql immutable as $$
-- Peppol participant identifier: an explicit "scheme:id" wins; else derived from the VAT number with the
-- Electronic Address Scheme code list (EAS, docs.peppol.eu/poacc/billing/3.0/codelist/eas): Belgian companies by their
-- enterprise number (0208), other countries by their VAT number scheme (99xx).
declare v text := upper(regexp_replace(coalesce(p_vat, ''), '[\s.\-]', '', 'g')); cc text; s text;
begin
  if p_override ~ '^[0-9]{4}:.+$' then
    return jsonb_build_object('scheme', split_part(p_override, ':', 1), 'id', substr(p_override, 6));
  end if;
  if v = '' then return null; end if;
  cc := case when v ~ '^[A-Z]{2}' then left(v, 2) else upper(p_country) end;
  if cc = 'BE' then return jsonb_build_object('scheme', '0208', 'id', lpad(regexp_replace(v, '^BE', ''), 10, '0')); end if;
  if v !~ '^[A-Z]{2}' then v := cc || v; end if;
  s := case cc when 'AD' then '9922' when 'AL' then '9923' when 'AT' then '9914' when 'BA' then '9924' when 'BG' then '9926'
               when 'CH' then '9927' when 'CY' then '9928' when 'CZ' then '9929' when 'DE' then '9930' when 'EE' then '9931'
               when 'ES' then '9920' when 'FR' then '9957' when 'GB' then '9932' when 'GR' then '9933' when 'EL' then '9933'
               when 'HR' then '9934' when 'HU' then '9910' when 'IE' then '9935' when 'IT' then '0211' when 'LI' then '9936'
               when 'LT' then '9937' when 'LU' then '9938' when 'LV' then '9939' when 'MC' then '9940' when 'ME' then '9941'
               when 'MK' then '9942' when 'MT' then '9943' when 'NL' then '9944' when 'PL' then '9945' when 'PT' then '9946'
               when 'RO' then '9947' when 'RS' then '9948' when 'SI' then '9949' when 'SK' then '9950' when 'SM' then '9951'
               when 'TR' then '9952' when 'VA' then '9953' end;
  if s is null then return null; end if;
  return jsonb_build_object('scheme', s, 'id', case when s = '0211' then substr(v, 3) else v end);
end $$;
comment on function accounting.einvoice_endpoint(text, text, text) is 'Peppol electronic address {scheme, id} of a party: an explicit "scheme:id" (party_terms.peppol_endpoint, company setting peppol_endpoint) or derived from the VAT number through the Peppol EAS code list.';

create function accounting.einvoice_unit_code(p_unit_id bigint) returns text language sql stable as $$
  -- UN/ECE Recommendation 20 (with Rec 21) codes; C62 "one" for pieces and anything unknown
  select coalesce(nullif(u.extra ->> 'unece_code', ''),
    case when lower(u.name) ~ '^(hour|hours|h|hr)$' then 'HUR' when lower(u.name) ~ '^(day|days)$' then 'DAY'
         when lower(u.name) ~ '^(week|weeks)$' then 'WEE' when lower(u.name) ~ '^(month|months)$' then 'MON'
         when lower(u.name) ~ '^(year|years)$' then 'ANN' when lower(u.name) ~ '^(minute|minutes|min)$' then 'MIN'
         when lower(u.name) ~ '^(kg|kilogram|kilograms)$' then 'KGM' when lower(u.name) ~ '^(g|gram|grams)$' then 'GRM'
         when lower(u.name) ~ '^(t|ton|tonne|tonnes)$' then 'TNE' when lower(u.name) ~ '^(l|litre|liter|litres|liters)$' then 'LTR'
         when lower(u.name) ~ '^(m|metre|meter|metres|meters)$' then 'MTR' when lower(u.name) ~ '^(km|kilometre|kilometer)$' then 'KMT'
         when lower(u.name) ~ '^(m2|m²|square metre|square meter)$' then 'MTK' when lower(u.name) ~ '^(m3|m³|cubic metre|cubic meter)$' then 'MTQ'
         when lower(u.name) ~ '^(dozen|dozens)$' then 'DZN' else 'C62' end)
    from (select 1) one left join core.unit u on u.id = p_unit_id
$$;

create function accounting.einvoice_party(p_party_id bigint, p_legal_id bigint, p_endpoint_override text) returns jsonb language sql stable as $$
  -- p_legal_id: the legal entity (name, VAT, registry); p_party_id: where the address comes from (an invoice address)
  select jsonb_build_object(
           'name', lg.name, 'vat', nullif(upper(regexp_replace(coalesce(lg.vat, ''), '[\s.\-]', '', 'g')), ''), 'registry', lg.company_registry,
           'email', coalesce(ad.email, lg.email), 'phone', coalesce(ad.phone, lg.phone),
           'street', a.street, 'street2', a.street2, 'city', a.city, 'zip', a.zip, 'region', r.name, 'country', c.code,
           'endpoint', accounting.einvoice_endpoint(lg.vat, coalesce(c.code, lc.code), p_endpoint_override))
    from core.party lg
    left join core.party ad on ad.id = p_party_id
    left join lateral (select case when ad.street is not null or ad.city is not null then ad else lg end as p) pick on true
    cross join lateral (select (pick.p).street, (pick.p).street2, (pick.p).city, (pick.p).zip, (pick.p).region_id, (pick.p).country_id) a
    left join core.country c on c.id = a.country_id
    left join core.country lc on lc.id = lg.country_id
    left join core.region r on r.id = a.region_id
   where lg.id = p_legal_id
$$;

create function accounting.einvoice_data(p_journal_entry_id bigint) returns jsonb language plpgsql stable as $$
-- The EN 16931 content of a posted customer invoice or credit note, shared by the UBL and CII writers.
declare m accounting.journal_entry; v_sign int; v_cur text; v_seller jsonb; v_buyer jsonb; v_holder bigint; v_lines jsonb; v_taxes jsonb;
        v_bank record; v_line_total numeric; v_tax numeric; v_bad text; v_orig_name text; v_orig_date date; v_ship jsonb;
begin
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if not found then perform core.fail('not_found', format('accounting.journal_entry %s not found or not accessible', p_journal_entry_id)); end if;
  if m.type not in ('customer_invoice','customer_credit_note') then
    perform core.fail('einvoice_type', 'only customer invoices and customer credit notes are sent as e-invoices');
  end if;
  if m.state <> 'posted' then perform core.fail('einvoice_not_posted', 'post the invoice before producing its e-invoice'); end if;
  v_sign := accounting.journal_entry_sign(m.type);
  select code into v_cur from core.currency where id = m.currency_id;
  v_holder := core.account_holder(m.party_id);
  v_seller := accounting.einvoice_party((select party_id from core.company where id = m.company_id), (select party_id from core.company where id = m.company_id),
                                        accounting.setting_text(m.company_id, 'peppol_endpoint'));
  v_buyer := accounting.einvoice_party(m.party_id, v_holder,
                                       (select peppol_endpoint from accounting.party_terms where party_id = v_holder and company_id = m.company_id));
  if v_seller ->> 'country' is null or v_buyer ->> 'country' is null then
    perform core.fail('einvoice_country_missing', 'the seller and the buyer need a country (BT-40, BT-55)', 'Set country_id on the company''s party and on the customer.');
  end if;
  if v_seller -> 'endpoint' is null or v_seller -> 'endpoint' = 'null' then
    perform core.fail('einvoice_endpoint_missing', 'the company has no Peppol address (BT-34)', 'Give the company''s party a VAT number, or set company.settings.peppol_endpoint to "scheme:id".');
  end if;
  if v_buyer -> 'endpoint' is null or v_buyer -> 'endpoint' = 'null' then
    perform core.fail('einvoice_endpoint_missing', 'the customer has no Peppol address (BT-49)', 'Give the customer a VAT number, or set party_terms.peppol_endpoint to "scheme:id".');
  end if;
  -- EN 16931 carries one VAT category per line: fixed-amount or several taxes on a line cannot be expressed
  select string_agg(distinct coalesce(l.name, '#' || l.id), ', ') into v_bad
    from accounting.journal_line l
   where l.journal_entry_id = m.id and l.kind = 'product'
     and ((select count(*) from accounting.flatten_taxes(l.tax_ids)) > 1
          or exists (select 1 from accounting.flatten_taxes(l.tax_ids) f where f.computation <> 'percent'));
  if v_bad is not null then
    perform core.fail('einvoice_unsupported_tax', format('lines with several or fixed-amount taxes cannot be sent as e-invoices: %s', v_bad),
                      'Give each line a single percentage VAT.');
  end if;

  select coalesce(jsonb_agg(x.j order by x.seq, x.id), '[]') into v_lines from (
    select l.sequence as seq, l.id, jsonb_build_object(
             'name', coalesce(nullif(l.name, ''), p.name, 'Item'), 'sku', v.sku,
             'quantity', q.qty, 'unit_code', accounting.einvoice_unit_code(l.unit_id), 'net', l.net_amount,
             -- net price (BT-146) times quantity must give the line amount (PEPPOL-EN16931-R120); when the discounted
             -- unit price does not (price-included tax, rounding) the line amount is priced per base quantity instead
             'price', case when e.exact then pr.clean else abs(l.net_amount) end,
             'base_quantity', case when e.exact then null else abs(q.qty) end,
             'tax', coalesce(accounting.einvoice_tax(ft.id), '{"category": "Z", "percent": 0}'::jsonb)) as j
      from accounting.journal_line l
      left join catalog.variant v on v.id = l.variant_id
      left join catalog.product p on p.id = v.product_id
      left join lateral (select f.id, f.tax_included from accounting.flatten_taxes(l.tax_ids) f limit 1) ft on true
      cross join lateral (select case when l.net_amount < 0 then -abs(l.quantity) when l.quantity = 0 then 1 else abs(l.quantity) end as qty) q
      cross join lateral (select case when coalesce(ft.tax_included, false) then null
                                      else abs(round(l.unit_price * (1 - l.discount / 100.0), 6)) end as clean) pr
      cross join lateral (select coalesce(round(q.qty * pr.clean, 2) = l.net_amount, false) as exact) e
     where l.journal_entry_id = m.id and l.kind = 'product') x;

  -- VAT breakdown (BG-23): one group per category and rate; taxable = sum of line amounts, tax = the booked tax lines
  select coalesce(jsonb_agg(jsonb_build_object('category', g.cat, 'percent', g.pct, 'base', g.base, 'amount', a.amount,
                                               'reason_code', g.rcode, 'reason', g.reason) order by g.cat, g.pct), '[]'),
         coalesce(sum(g.base), 0), coalesce(sum(a.amount), 0)
    into v_taxes, v_line_total, v_tax
    from (select ln -> 'tax' ->> 'category' as cat, (ln -> 'tax' ->> 'percent')::numeric as pct, sum((ln ->> 'net')::numeric) as base,
                 min(ln -> 'tax' ->> 'reason_code') as rcode, min(ln -> 'tax' ->> 'reason') as reason
            from jsonb_array_elements(v_lines) ln group by 1, 2) g
    cross join lateral (
      select coalesce(sum(v_sign * tl.foreign_amount), 0) as amount
        from accounting.journal_line tl cross join lateral (select accounting.einvoice_tax(tl.tax_id) as t) et
       where tl.journal_entry_id = m.id and tl.kind = 'tax'
         and et.t ->> 'category' = g.cat and (et.t ->> 'percent')::numeric is not distinct from g.pct) a;

  -- the account to pay to: the one on the invoice, else the company's main bank journal account
  select ba.account_number as iban, bk.bic, coalesce(ba.holder_name, v_seller ->> 'name') as holder into v_bank
    from core.party_bank_account ba left join core.bank bk on bk.id = ba.bank_id
   where ba.id = coalesce(m.party_bank_account_id,
                          (select j.bank_account_id from accounting.journal j where j.company_id = m.company_id and j.type = 'bank' and j.active and j.bank_account_id is not null order by j.sequence, j.id limit 1))
     and accounting.iban_check(ba.account_number);
  if m.reversed_entry_id is not null then
    select name, invoiced_on into v_orig_name, v_orig_date from accounting.journal_entry where id = m.reversed_entry_id;
  end if;
  if m.shipping_party_id is not null and m.shipping_party_id <> m.party_id then
    v_ship := accounting.einvoice_party(m.shipping_party_id, m.shipping_party_id, null);
  end if;
  return jsonb_build_object(
    'type', m.type, 'number', m.name, 'issue_date', coalesce(m.invoiced_on, m.date), 'due_date', m.due_on,
    'delivery_date', m.delivered_on, 'currency', v_cur,
    'buyer_reference', coalesce(nullif(m.ref, ''), nullif(m.origin, ''), m.name), 'note', m.terms_note,
    'payment_reference', coalesce(nullif(m.payment_reference, ''), m.name),
    'payment_term', (select name from accounting.payment_term where id = m.payment_term_id),
    'billing_reference', case when v_orig_name is not null then jsonb_build_object('id', v_orig_name, 'date', v_orig_date) end,
    'seller', v_seller, 'buyer', v_buyer, 'delivery', coalesce(v_ship, v_buyer),
    'iban', accounting.iban_normalize(v_bank.iban), 'bic', upper(v_bank.bic), 'account_name', v_bank.holder,
    'lines', v_lines, 'taxes', v_taxes,
    'totals', jsonb_build_object(
      'lines', v_line_total, 'tax_exclusive', v_line_total, 'tax', v_tax, 'tax_inclusive', v_line_total + v_tax,
      'prepaid', m.gross_total - m.balance_due, 'rounding', m.gross_total - (v_line_total + v_tax), 'payable', m.balance_due));
end $$;
comment on function accounting.einvoice_data(bigint) is 'EN 16931 content of a posted customer invoice or credit note as JSON (seller, buyer, lines with their VAT category, VAT breakdown, totals, payment account), shared by accounting.einvoice_ubl and accounting.einvoice_cii. Runs as the caller.';

create function accounting.ubl_party(p jsonb, p_with_endpoint boolean default true) returns text language sql immutable as $$
  -- cac:Party in Peppol BIS order: EndpointID (BT-34/49), PartyName, PostalAddress (BG-5/8, country BT-40/55 mandatory),
  -- PartyTaxScheme (VAT, BT-31/48), PartyLegalEntity (registration name BT-27/44 mandatory), Contact
  select '<cac:Party>'
    || case when p_with_endpoint then accounting.xml_el('cbc:EndpointID', p #>> '{endpoint,id}', accounting.xml_attr('schemeID', p #>> '{endpoint,scheme}')) else '' end
    || accounting.xml_wrap('cac:PartyName', accounting.xml_el('cbc:Name', p ->> 'name'))
    || '<cac:PostalAddress>' || accounting.xml_el('cbc:StreetName', p ->> 'street') || accounting.xml_el('cbc:AdditionalStreetName', p ->> 'street2')
    || accounting.xml_el('cbc:CityName', p ->> 'city') || accounting.xml_el('cbc:PostalZone', p ->> 'zip') || accounting.xml_el('cbc:CountrySubentity', p ->> 'region')
    || '<cac:Country>' || accounting.xml_el('cbc:IdentificationCode', p ->> 'country') || '</cac:Country></cac:PostalAddress>'
    || case when p ->> 'vat' is not null then '<cac:PartyTaxScheme>' || accounting.xml_el('cbc:CompanyID', p ->> 'vat') || '<cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:PartyTaxScheme>' else '' end
    || '<cac:PartyLegalEntity>' || accounting.xml_el('cbc:RegistrationName', p ->> 'name') || accounting.xml_el('cbc:CompanyID', p ->> 'registry') || '</cac:PartyLegalEntity>'
    || accounting.xml_wrap('cac:Contact', accounting.xml_el('cbc:Telephone', p ->> 'phone') || accounting.xml_el('cbc:ElectronicMail', p ->> 'email'))
    || '</cac:Party>'
$$;

create function accounting.einvoice_filename(p_number text, p_suffix text) returns text language sql immutable as
$$ select coalesce(nullif(trim(both '-' from regexp_replace(coalesce(p_number, ''), '[^A-Za-z0-9._-]+', '-', 'g')), ''), 'invoice') || p_suffix $$;

create function accounting.einvoice_ubl(p_journal_entry_id bigint) returns jsonb language plpgsql stable as $$
-- Peppol BIS Billing 3.0: CustomizationID urn:cen.eu:en16931:2017#compliant#urn:fdc:peppol.eu:2017:poacc:billing:3.0,
-- ProfileID urn:fdc:peppol.eu:2017:poacc:billing:01:1.0; Invoice (type 380) or CreditNote (type 381), elements in UBL 2.1
-- schema order, amounts with two decimals (PEPPOL-EN16931-R051), no empty elements (R008), buyer reference (R003),
-- VAT breakdown per category and rate with exemption reasons for E/AE/K/G/O (BR-E-10, BR-AE-10, BR-IC-10, BR-G-10, BR-O-10),
-- delivery date and country for intra-community supplies (BR-IC-11, BR-IC-12).
declare d jsonb := accounting.einvoice_data(p_journal_entry_id); cn boolean; c text; v_cur text; v_lines text := ''; v_taxes text := '';
        l jsonb; t jsonb; v_i int := 0; v_doc text; v_root text; v_line text; v_qty text; v_has_k boolean;
begin
  cn := d ->> 'type' = 'customer_credit_note';
  v_root := case when cn then 'CreditNote' else 'Invoice' end;
  v_cur := d ->> 'currency';
  c := accounting.xml_attr('currencyID', v_cur);
  v_line := case when cn then 'cac:CreditNoteLine' else 'cac:InvoiceLine' end;
  v_qty := case when cn then 'cbc:CreditedQuantity' else 'cbc:InvoicedQuantity' end;
  v_has_k := exists (select 1 from jsonb_array_elements(d -> 'taxes') x where x ->> 'category' = 'K');
  for l in select * from jsonb_array_elements(d -> 'lines') loop
    v_i := v_i + 1;
    v_lines := v_lines || '<' || v_line || '>' || '<cbc:ID>' || v_i || '</cbc:ID>'
      || accounting.xml_el(v_qty, accounting.xml_decimal((l ->> 'quantity')::numeric), accounting.xml_attr('unitCode', l ->> 'unit_code'))
      || accounting.xml_el('cbc:LineExtensionAmount', accounting.xml_amount((l ->> 'net')::numeric), c)
      || '<cac:Item>' || accounting.xml_el('cbc:Name', left(l ->> 'name', 200))
      || accounting.xml_wrap('cac:SellersItemIdentification', accounting.xml_el('cbc:ID', l ->> 'sku'))
      || '<cac:ClassifiedTaxCategory>' || accounting.xml_el('cbc:ID', l #>> '{tax,category}')
      || accounting.xml_el('cbc:Percent', accounting.xml_decimal((l #>> '{tax,percent}')::numeric))
      || '<cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:ClassifiedTaxCategory></cac:Item>'
      || '<cac:Price>' || accounting.xml_el('cbc:PriceAmount', accounting.xml_decimal((l ->> 'price')::numeric), c)
      || accounting.xml_el('cbc:BaseQuantity', accounting.xml_decimal((l ->> 'base_quantity')::numeric), accounting.xml_attr('unitCode', l ->> 'unit_code'))
      || '</cac:Price></' || v_line || '>';
  end loop;
  for t in select * from jsonb_array_elements(d -> 'taxes') loop
    v_taxes := v_taxes || '<cac:TaxSubtotal>'
      || accounting.xml_el('cbc:TaxableAmount', accounting.xml_amount((t ->> 'base')::numeric), c)
      || accounting.xml_el('cbc:TaxAmount', accounting.xml_amount((t ->> 'amount')::numeric), c)
      || '<cac:TaxCategory>' || accounting.xml_el('cbc:ID', t ->> 'category')
      || accounting.xml_el('cbc:Percent', accounting.xml_decimal((t ->> 'percent')::numeric))
      || accounting.xml_el('cbc:TaxExemptionReasonCode', t ->> 'reason_code')
      || accounting.xml_el('cbc:TaxExemptionReason', left(t ->> 'reason', 1000))
      || '<cac:TaxScheme><cbc:ID>VAT</cbc:ID></cac:TaxScheme></cac:TaxCategory></cac:TaxSubtotal>';
  end loop;
  v_doc := '<?xml version="1.0" encoding="UTF-8"?>' || E'\n'
    || '<' || v_root || ' xmlns="urn:oasis:names:specification:ubl:schema:xsd:' || v_root || '-2"'
    || ' xmlns:cac="urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2"'
    || ' xmlns:cbc="urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2">'
    || '<cbc:CustomizationID>urn:cen.eu:en16931:2017#compliant#urn:fdc:peppol.eu:2017:poacc:billing:3.0</cbc:CustomizationID>'
    || '<cbc:ProfileID>urn:fdc:peppol.eu:2017:poacc:billing:01:1.0</cbc:ProfileID>'
    || accounting.xml_el('cbc:ID', d ->> 'number')
    || accounting.xml_el('cbc:IssueDate', d ->> 'issue_date')
    || case when cn then '<cbc:CreditNoteTypeCode>381</cbc:CreditNoteTypeCode>'
            else accounting.xml_el('cbc:DueDate', d ->> 'due_date') || '<cbc:InvoiceTypeCode>380</cbc:InvoiceTypeCode>' end
    || accounting.xml_el('cbc:Note', d ->> 'note')
    || accounting.xml_el('cbc:DocumentCurrencyCode', v_cur)
    || accounting.xml_el('cbc:BuyerReference', d ->> 'buyer_reference')
    || case when d -> 'billing_reference' is not null and d -> 'billing_reference' <> 'null'
            then '<cac:BillingReference><cac:InvoiceDocumentReference>' || accounting.xml_el('cbc:ID', d #>> '{billing_reference,id}')
                 || accounting.xml_el('cbc:IssueDate', d #>> '{billing_reference,date}') || '</cac:InvoiceDocumentReference></cac:BillingReference>' else '' end
    || '<cac:AccountingSupplierParty>' || accounting.ubl_party(d -> 'seller') || '</cac:AccountingSupplierParty>'
    || '<cac:AccountingCustomerParty>' || accounting.ubl_party(d -> 'buyer') || '</cac:AccountingCustomerParty>'
    || case when v_has_k or d ->> 'delivery_date' is not null then
         '<cac:Delivery>' || accounting.xml_el('cbc:ActualDeliveryDate', coalesce(d ->> 'delivery_date', d ->> 'issue_date'))
         || case when v_has_k then '<cac:DeliveryLocation><cac:Address>' || accounting.xml_el('cbc:StreetName', d #>> '{delivery,street}')
              || accounting.xml_el('cbc:CityName', d #>> '{delivery,city}') || accounting.xml_el('cbc:PostalZone', d #>> '{delivery,zip}')
              || '<cac:Country>' || accounting.xml_el('cbc:IdentificationCode', d #>> '{delivery,country}') || '</cac:Country></cac:Address></cac:DeliveryLocation>' else '' end
         || '</cac:Delivery>' else '' end
    || case when d ->> 'iban' is not null then
         '<cac:PaymentMeans><cbc:PaymentMeansCode name="' || case when v_cur = 'EUR' then 'SEPA credit transfer">58' else 'Credit transfer">30' end || '</cbc:PaymentMeansCode>'
         || case when cn then accounting.xml_el('cbc:PaymentDueDate', d ->> 'due_date') else '' end
         || accounting.xml_el('cbc:PaymentID', d ->> 'payment_reference')
         || '<cac:PayeeFinancialAccount>' || accounting.xml_el('cbc:ID', d ->> 'iban') || accounting.xml_el('cbc:Name', d ->> 'account_name')
         || accounting.xml_wrap('cac:FinancialInstitutionBranch', accounting.xml_el('cbc:ID', d ->> 'bic'))
         || '</cac:PayeeFinancialAccount></cac:PaymentMeans>' else '' end
    || accounting.xml_wrap('cac:PaymentTerms', accounting.xml_el('cbc:Note', d ->> 'payment_term'))
    || '<cac:TaxTotal>' || accounting.xml_el('cbc:TaxAmount', accounting.xml_amount((d #>> '{totals,tax}')::numeric), c) || v_taxes || '</cac:TaxTotal>'
    || '<cac:LegalMonetaryTotal>'
    || accounting.xml_el('cbc:LineExtensionAmount', accounting.xml_amount((d #>> '{totals,lines}')::numeric), c)
    || accounting.xml_el('cbc:TaxExclusiveAmount', accounting.xml_amount((d #>> '{totals,tax_exclusive}')::numeric), c)
    || accounting.xml_el('cbc:TaxInclusiveAmount', accounting.xml_amount((d #>> '{totals,tax_inclusive}')::numeric), c)
    || case when (d #>> '{totals,prepaid}')::numeric <> 0 then accounting.xml_el('cbc:PrepaidAmount', accounting.xml_amount((d #>> '{totals,prepaid}')::numeric), c) else '' end
    || case when (d #>> '{totals,rounding}')::numeric <> 0 then accounting.xml_el('cbc:PayableRoundingAmount', accounting.xml_amount((d #>> '{totals,rounding}')::numeric), c) else '' end
    || accounting.xml_el('cbc:PayableAmount', accounting.xml_amount((d #>> '{totals,payable}')::numeric), c)
    || '</cac:LegalMonetaryTotal>'
    || v_lines
    || '</' || v_root || '>' || E'\n';
  perform xmlparse(document v_doc);   -- well-formed or it raises
  return jsonb_build_object('filename', accounting.einvoice_filename(d ->> 'number', '.ubl.xml'), 'content_type', 'application/xml', 'content', v_doc,
                            'format', 'peppol_bis3', 'endpoint', d #> '{buyer,endpoint}');
end $$;
comment on function accounting.einvoice_ubl(bigint) is '@action Peppol BIS Billing 3.0 e-invoice (UBL 2.1 Invoice, or CreditNote for a credit note) of a posted customer invoice: seller and buyer with VAT and Peppol endpoint ids, payment means with IBAN, VAT breakdown per category (S, Z, E, AE, K, G, O) with exemption reasons, lines and totals. Returns {filename, content_type, content, format, endpoint}. Read-only. [label: E-invoice (Peppol)]';

create function accounting.cii_party(p jsonb) returns text language sql immutable as $$
  -- ram:TradeParty in CII D16B order: Name, SpecifiedLegalOrganization, PostalTradeAddress, URIUniversalCommunication, SpecifiedTaxRegistration
  select accounting.xml_el('ram:Name', p ->> 'name')
    || accounting.xml_wrap('ram:SpecifiedLegalOrganization', accounting.xml_el('ram:ID', p ->> 'registry'))
    || '<ram:PostalTradeAddress>' || accounting.xml_el('ram:PostcodeCode', p ->> 'zip') || accounting.xml_el('ram:LineOne', p ->> 'street')
    || accounting.xml_el('ram:LineTwo', p ->> 'street2') || accounting.xml_el('ram:CityName', p ->> 'city') || accounting.xml_el('ram:CountryID', p ->> 'country')
    || accounting.xml_el('ram:CountrySubDivisionName', p ->> 'region') || '</ram:PostalTradeAddress>'
    || accounting.xml_wrap('ram:URIUniversalCommunication', accounting.xml_el('ram:URIID', p #>> '{endpoint,id}', accounting.xml_attr('schemeID', p #>> '{endpoint,scheme}')))
    || case when p ->> 'vat' is not null then '<ram:SpecifiedTaxRegistration>' || accounting.xml_el('ram:ID', p ->> 'vat', ' schemeID="VA"') || '</ram:SpecifiedTaxRegistration>' else '' end
$$;

create function accounting.einvoice_cii(p_journal_entry_id bigint) returns jsonb language plpgsql stable as $$
-- UN/CEFACT Cross Industry Invoice (D16B, as used by Factur-X 1.0 / ZUGFeRD 2.x) in the EN 16931 profile
-- (guideline urn:cen.eu:en16931:2017); type 380 or 381, dates in format 102 (YYYYMMDD), the same content as the UBL.
declare d jsonb := accounting.einvoice_data(p_journal_entry_id); v_cur text; c text; l jsonb; t jsonb; v_i int := 0; v_lines text := ''; v_taxes text := ''; v_doc text;
begin
  v_cur := d ->> 'currency';
  c := accounting.xml_attr('currencyID', v_cur);
  for l in select * from jsonb_array_elements(d -> 'lines') loop
    v_i := v_i + 1;
    v_lines := v_lines || '<ram:IncludedSupplyChainTradeLineItem>'
      || '<ram:AssociatedDocumentLineDocument><ram:LineID>' || v_i || '</ram:LineID></ram:AssociatedDocumentLineDocument>'
      || '<ram:SpecifiedTradeProduct>' || accounting.xml_el('ram:SellerAssignedID', l ->> 'sku') || accounting.xml_el('ram:Name', left(l ->> 'name', 200)) || '</ram:SpecifiedTradeProduct>'
      || '<ram:SpecifiedLineTradeAgreement><ram:NetPriceProductTradePrice>' || accounting.xml_el('ram:ChargeAmount', accounting.xml_decimal((l ->> 'price')::numeric))
      || accounting.xml_el('ram:BasisQuantity', accounting.xml_decimal((l ->> 'base_quantity')::numeric), accounting.xml_attr('unitCode', l ->> 'unit_code'))
      || '</ram:NetPriceProductTradePrice></ram:SpecifiedLineTradeAgreement>'
      || '<ram:SpecifiedLineTradeDelivery>' || accounting.xml_el('ram:BilledQuantity', accounting.xml_decimal((l ->> 'quantity')::numeric), accounting.xml_attr('unitCode', l ->> 'unit_code')) || '</ram:SpecifiedLineTradeDelivery>'
      || '<ram:SpecifiedLineTradeSettlement><ram:ApplicableTradeTax><ram:TypeCode>VAT</ram:TypeCode>' || accounting.xml_el('ram:CategoryCode', l #>> '{tax,category}')
      || accounting.xml_el('ram:RateApplicablePercent', accounting.xml_decimal((l #>> '{tax,percent}')::numeric)) || '</ram:ApplicableTradeTax>'
      || '<ram:SpecifiedTradeSettlementLineMonetarySummation>' || accounting.xml_el('ram:LineTotalAmount', accounting.xml_amount((l ->> 'net')::numeric))
      || '</ram:SpecifiedTradeSettlementLineMonetarySummation></ram:SpecifiedLineTradeSettlement>'
      || '</ram:IncludedSupplyChainTradeLineItem>';
  end loop;
  for t in select * from jsonb_array_elements(d -> 'taxes') loop
    v_taxes := v_taxes || '<ram:ApplicableTradeTax>'
      || accounting.xml_el('ram:CalculatedAmount', accounting.xml_amount((t ->> 'amount')::numeric)) || '<ram:TypeCode>VAT</ram:TypeCode>'
      || accounting.xml_el('ram:ExemptionReason', left(t ->> 'reason', 1000))
      || accounting.xml_el('ram:BasisAmount', accounting.xml_amount((t ->> 'base')::numeric))
      || accounting.xml_el('ram:CategoryCode', t ->> 'category') || accounting.xml_el('ram:ExemptionReasonCode', t ->> 'reason_code')
      || accounting.xml_el('ram:RateApplicablePercent', accounting.xml_decimal((t ->> 'percent')::numeric))
      || '</ram:ApplicableTradeTax>';
  end loop;
  v_doc := '<?xml version="1.0" encoding="UTF-8"?>' || E'\n'
    || '<rsm:CrossIndustryInvoice xmlns:rsm="urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100"'
    || ' xmlns:qdt="urn:un:unece:uncefact:data:standard:QualifiedDataType:100"'
    || ' xmlns:ram="urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100"'
    || ' xmlns:udt="urn:un:unece:uncefact:data:standard:UnqualifiedDataType:100">'
    || '<rsm:ExchangedDocumentContext><ram:GuidelineSpecifiedDocumentContextParameter><ram:ID>urn:cen.eu:en16931:2017</ram:ID></ram:GuidelineSpecifiedDocumentContextParameter></rsm:ExchangedDocumentContext>'
    || '<rsm:ExchangedDocument>' || accounting.xml_el('ram:ID', d ->> 'number')
    || '<ram:TypeCode>' || case when d ->> 'type' = 'customer_credit_note' then '381' else '380' end || '</ram:TypeCode>'
    || '<ram:IssueDateTime><udt:DateTimeString format="102">' || to_char((d ->> 'issue_date')::date, 'YYYYMMDD') || '</udt:DateTimeString></ram:IssueDateTime>'
    || accounting.xml_wrap('ram:IncludedNote', accounting.xml_el('ram:Content', d ->> 'note'))
    || '</rsm:ExchangedDocument>'
    || '<rsm:SupplyChainTradeTransaction>' || v_lines
    || '<ram:ApplicableHeaderTradeAgreement>' || accounting.xml_el('ram:BuyerReference', d ->> 'buyer_reference')
    || '<ram:SellerTradeParty>' || accounting.cii_party(d -> 'seller') || '</ram:SellerTradeParty>'
    || '<ram:BuyerTradeParty>' || accounting.cii_party(d -> 'buyer') || '</ram:BuyerTradeParty>'
    || '</ram:ApplicableHeaderTradeAgreement>'
    || '<ram:ApplicableHeaderTradeDelivery>'
    || case when d #>> '{delivery,country}' is distinct from d #>> '{buyer,country}' or exists (select 1 from jsonb_array_elements(d -> 'taxes') x where x ->> 'category' = 'K')
            then '<ram:ShipToTradeParty><ram:PostalTradeAddress>' || accounting.xml_el('ram:PostcodeCode', d #>> '{delivery,zip}') || accounting.xml_el('ram:LineOne', d #>> '{delivery,street}')
                 || accounting.xml_el('ram:CityName', d #>> '{delivery,city}') || accounting.xml_el('ram:CountryID', d #>> '{delivery,country}') || '</ram:PostalTradeAddress></ram:ShipToTradeParty>' else '' end
    || '<ram:ActualDeliverySupplyChainEvent><ram:OccurrenceDateTime><udt:DateTimeString format="102">'
    || to_char(coalesce(d ->> 'delivery_date', d ->> 'issue_date')::date, 'YYYYMMDD') || '</udt:DateTimeString></ram:OccurrenceDateTime></ram:ActualDeliverySupplyChainEvent>'
    || '</ram:ApplicableHeaderTradeDelivery>'
    || '<ram:ApplicableHeaderTradeSettlement>' || accounting.xml_el('ram:PaymentReference', d ->> 'payment_reference')
    || accounting.xml_el('ram:InvoiceCurrencyCode', v_cur)
    || case when d ->> 'iban' is not null then
         '<ram:SpecifiedTradeSettlementPaymentMeans><ram:TypeCode>' || case when v_cur = 'EUR' then '58' else '30' end || '</ram:TypeCode>'
         || '<ram:PayeePartyCreditorFinancialAccount>' || accounting.xml_el('ram:IBANID', d ->> 'iban') || accounting.xml_el('ram:AccountName', d ->> 'account_name') || '</ram:PayeePartyCreditorFinancialAccount>'
         || accounting.xml_wrap('ram:PayeeSpecifiedCreditorFinancialInstitution', accounting.xml_el('ram:BICID', d ->> 'bic'))
         || '</ram:SpecifiedTradeSettlementPaymentMeans>' else '' end
    || v_taxes
    || case when d ->> 'due_date' is not null or d ->> 'payment_term' is not null then
         '<ram:SpecifiedTradePaymentTerms>' || accounting.xml_el('ram:Description', d ->> 'payment_term')
         || case when d ->> 'due_date' is not null then '<ram:DueDateDateTime><udt:DateTimeString format="102">' || to_char((d ->> 'due_date')::date, 'YYYYMMDD') || '</udt:DateTimeString></ram:DueDateDateTime>' else '' end
         || '</ram:SpecifiedTradePaymentTerms>' else '' end
    || '<ram:SpecifiedTradeSettlementHeaderMonetarySummation>'
    || accounting.xml_el('ram:LineTotalAmount', accounting.xml_amount((d #>> '{totals,lines}')::numeric))
    || accounting.xml_el('ram:TaxBasisTotalAmount', accounting.xml_amount((d #>> '{totals,tax_exclusive}')::numeric))
    || accounting.xml_el('ram:TaxTotalAmount', accounting.xml_amount((d #>> '{totals,tax}')::numeric), c)
    || case when (d #>> '{totals,rounding}')::numeric <> 0 then accounting.xml_el('ram:RoundingAmount', accounting.xml_amount((d #>> '{totals,rounding}')::numeric)) else '' end
    || accounting.xml_el('ram:GrandTotalAmount', accounting.xml_amount((d #>> '{totals,tax_inclusive}')::numeric))
    || case when (d #>> '{totals,prepaid}')::numeric <> 0 then accounting.xml_el('ram:TotalPrepaidAmount', accounting.xml_amount((d #>> '{totals,prepaid}')::numeric)) else '' end
    || accounting.xml_el('ram:DuePayableAmount', accounting.xml_amount((d #>> '{totals,payable}')::numeric))
    || '</ram:SpecifiedTradeSettlementHeaderMonetarySummation>'
    || case when d -> 'billing_reference' is not null and d -> 'billing_reference' <> 'null' then
         '<ram:InvoiceReferencedDocument>' || accounting.xml_el('ram:IssuerAssignedID', d #>> '{billing_reference,id}')
         || case when d #>> '{billing_reference,date}' is not null then '<ram:FormattedIssueDateTime><qdt:DateTimeString format="102">' || to_char((d #>> '{billing_reference,date}')::date, 'YYYYMMDD') || '</qdt:DateTimeString></ram:FormattedIssueDateTime>' else '' end
         || '</ram:InvoiceReferencedDocument>' else '' end
    || '</ram:ApplicableHeaderTradeSettlement>'
    || '</rsm:SupplyChainTradeTransaction></rsm:CrossIndustryInvoice>' || E'\n';
  perform xmlparse(document v_doc);
  return jsonb_build_object('filename', accounting.einvoice_filename(d ->> 'number', '.cii.xml'), 'content_type', 'application/xml', 'content', v_doc,
                            'format', 'factur_x', 'endpoint', d #> '{buyer,endpoint}');
end $$;
comment on function accounting.einvoice_cii(bigint) is '@action UN/CEFACT Cross Industry Invoice XML (the Factur-X / ZUGFeRD EN 16931 profile) of a posted customer invoice or credit note, with the same content as the Peppol UBL. Returns {filename, content_type, content, format, endpoint}. Read-only. [label: E-invoice (Factur-X)]';

create domain accounting.einvoice_format as text check (value in ('peppol_bis3', 'factur_x'));
comment on domain accounting.einvoice_format is 'E-invoice format: Peppol BIS Billing 3.0 (UBL) or Factur-X (CII XML).';

create function accounting.einvoice_queue(p_journal_entry_id bigint, p_format accounting.einvoice_format default 'peppol_bis3') returns bigint
language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; e accounting.edi_document; v_doc jsonb; v_bytes bytea; v_att bigint;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  if p_format not in ('peppol_bis3', 'factur_x') then
    perform core.fail('einvoice_format', format('unknown e-invoice format %s', p_format), 'Use peppol_bis3 (UBL) or factur_x (CII).', 'format');
  end if;
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  v_doc := case p_format when 'peppol_bis3' then accounting.einvoice_ubl(m.id) else accounting.einvoice_cii(m.id) end;
  select * into e from accounting.edi_document where journal_entry_id = m.id and format = p_format and direction = 'outgoing'
   order by id desc limit 1 for update;
  if e.id is not null and e.state in ('sent','accepted','to_cancel') then
    perform core.fail('einvoice_already_sent', format('this document was already transmitted (%s)', e.state), 'Issue a credit note to correct a transmitted invoice.');
  end if;
  v_bytes := convert_to(v_doc ->> 'content', 'UTF8');
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  values ('accounting.journal_entry', m.id, v_doc ->> 'filename', 'application/xml', octet_length(v_bytes), encode(sha256(v_bytes), 'hex'), v_bytes, m.company_id)
  returning id into v_att;
  if e.id is null or e.state in ('rejected','cancelled') then
    insert into accounting.edi_document (company_id, journal_entry_id, entity, entity_id, format, direction, state, attachment_id, request)
    values (m.company_id, m.id, 'accounting.journal_entry', m.id, p_format, 'outgoing', 'to_send', v_att,
            jsonb_build_object('filename', v_doc ->> 'filename', 'receiver', v_doc -> 'endpoint', 'sha256', encode(sha256(v_bytes), 'hex')))
    returning * into e;
  else
    -- still waiting (to_send) or failed (error): replace the payload and queue it again
    update accounting.edi_document set state = 'to_send', attachment_id = v_att, error = null,
           request = jsonb_build_object('filename', v_doc ->> 'filename', 'receiver', v_doc -> 'endpoint', 'sha256', encode(sha256(v_bytes), 'hex'))
     where id = e.id;
    delete from core.attachment where id = e.attachment_id;
  end if;
  perform core.emit('accounting.edi_document.queued', 'accounting.journal_entry', m.id,
                    jsonb_build_object('edi_document_id', e.id, 'format', p_format, 'attachment_id', v_att, 'receiver', v_doc -> 'endpoint'), m.company_id);
  return e.id;
end $$;
comment on function accounting.einvoice_queue(bigint, accounting.einvoice_format) is '@action Queue a posted customer invoice or credit note for electronic delivery: builds the Peppol BIS 3.0 UBL (p_format peppol_bis3) or CII / Factur-X XML (factur_x), stores it as an attachment of the invoice and puts an accounting.edi_document in state to_send (regenerated if it is still waiting or failed; refused once sent). The connector to a Peppol access point that sends it is not part of SORlean. Returns the edi_document id. [label: Queue the e-invoice] [when state in (posted); type in (customer_invoice, customer_credit_note)]';

-- =====================================================================
-- Search, demo data
-- =====================================================================
insert into core.search_field (entity, field, weight, position) values
 ('accounting.payment_batch', 'name', 'A', 1), ('accounting.payment_batch', 'message_id', 'B', 2),
 ('accounting.sepa_mandate', 'reference', 'A', 1);

create function demo.seed_collections(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
-- Dunning levels and a run as of today, a direct debit mandate, an exported credit transfer batch and a queued Peppol
-- invoice. The IBANs are fictitious (bank code 999 / LERP) but carry correct ISO 13616 check digits; the BICs use
-- location code "x0", which ISO 9362 reserves for test BICs.
declare
  v_ccy bigint; v_eur bigint := (select id from core.currency where code = 'EUR'); v_bnk bigint := demo.journal(p_company, 'BNK'); v_cc text := demo.company_cc(p_company);
  v_fee_acc bigint; t1 bigint; t2 bigint; t3 bigint; v_bank bigint; v_acc bigint; v_run jsonb; r record; i int := 0; v_pay bigint; v_pays bigint[] := '{}';
  v_batch bigint; v_export jsonb; v_mandate bigint; v_edi bigint; v_cust bigint;
  c_ibans constant text[] := array['BE69999000020278', 'BE25999000030382', 'NL40LERP0000000101', 'DE12999999990000000101', 'LU919990000000000101'];
begin
  if not exists (select 1 from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted') or v_bnk is null then
    return '{}';
  end if;
  select currency_id into v_ccy from core.company where id = p_company;
  insert into core.bank (name, bic, country_id) values ('SORlean Demo Bank (fictitious)', 'LERP' || coalesce(v_cc, 'BE') || 'B0', (select country_id from core.company where id = p_company))
  returning id into v_bank;

  -- 1. dunning ladder: reminder, second reminder with a fee, formal notice with a higher fee
  v_fee_acc := coalesce(demo.account(p_company, 'other_income'), demo.account(p_company, 'income', '%other%'), accounting.setting_id(p_company, 'income_account_id'));
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Payment reminder', 'accounting.dunning', 'email', 'Payment reminder – {{company_name}}',
     '<p>Dear {{party_name}},</p><p>Perhaps it slipped through: the following invoices are past their due date.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>. If you have paid in the meantime, thank you and please ignore this message.</p><p>Kind regards,<br>{{company_name}}</p>', p_company)
  returning id into t1;
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Second payment reminder', 'accounting.dunning', 'email', 'Second reminder: {{total_overdue}} {{currency}} overdue',
     '<p>Dear {{party_name}},</p><p>We have not yet received payment for the invoices below, {{days_overdue}} days after the first due date.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>, plus a reminder fee of {{fee_amount}} {{currency}}. Please pay within 8 days.</p><p>{{company_name}}</p>', p_company)
  returning id into t2;
  insert into comms.template (name, entity, channel, subject, body, company_id) values
    ('Formal notice', 'accounting.dunning', 'email', 'Formal notice of default – {{company_name}}',
     '<p>Dear {{party_name}},</p><p>Despite two reminders the invoices below remain unpaid. This letter is a formal notice of default.</p>{{invoice_list}}<p>Total overdue: <b>{{total_overdue}} {{currency}}</b>, plus a fee of {{fee_amount}} {{currency}}. Without payment within 15 days we will pass the file to a collection agency.</p><p>{{company_name}}</p>', p_company)
  returning id into t3;
  -- no level blocks sales in the demo, so the modules seeded after this one can still confirm orders
  insert into accounting.dunning_level (company_id, sequence, name, days_overdue, fee_amount, fee_account_id, template_id, send_email, block_sales) values
    (p_company, 1, 'Friendly reminder', 7, 0, null, t1, true, false),
    (p_company, 2, 'Second reminder', 21, 10, v_fee_acc, t2, true, false),
    (p_company, 3, 'Formal notice', 45, 40, v_fee_acc, t3, false, false);
  v_run := accounting.dunning_run(p_company, current_date);

  -- 2. bank accounts: the company's on the bank journal, and the main suppliers'
  if (select bank_account_id from accounting.journal where id = v_bnk) is null then
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id, company_id)
    values ((select party_id from core.company where id = p_company), v_bank, 'BE16999000010174', (select name from core.company where id = p_company), v_eur, p_company)
    returning id into v_acc;
    perform core.party_bank_account_trust(v_acc);
    update accounting.journal set bank_account_id = v_acc where id = v_bnk;
  end if;
  for r in select s.party_id from demo.suppliers(p_company) s order by s.idx limit 5 loop
    i := i + 1;
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id)
    values (r.party_id, v_bank, c_ibans[i], (select name from core.party where id = r.party_id), v_eur)
    on conflict (account_number, party_id) do nothing;
    -- in the demo, the accounts are taken as checked with the suppliers
    perform core.party_bank_account_trust(id) from core.party_bank_account where party_id = r.party_id and account_number = c_ibans[i];
  end loop;

  -- 3. a credit transfer batch paying two open EUR vendor bills, exported as pain.001
  if v_ccy = v_eur then
    for r in select m.id from accounting.journal_entry m
              where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_eur
                and exists (select 1 from core.party_bank_account ba where ba.party_id = core.account_holder(m.party_id) and ba.active and ba.trusted)
              order by m.due_on nulls last, m.id limit 2 loop
      v_pay := accounting.register_payment(array[r.id], v_bnk, null, current_date, null,
                 (select id from accounting.payment_method where journal_id = v_bnk and code = 'sepa_ct' and direction = 'outbound' limit 1));
      v_pays := v_pays || v_pay;
    end loop;
    if cardinality(v_pays) > 0 then
      v_batch := accounting.payment_batch_generate(p_company, v_bnk, v_pays);
      v_export := accounting.payment_batch_export(v_batch);
    end if;
  end if;

  -- 4. a direct debit mandate signed by the key account
  select c.party_id into v_cust from demo.customers(p_company) c order by c.idx limit 1;
  if v_cust is not null then
    insert into core.party_bank_account (party_id, bank_id, account_number, holder_name, currency_id)
    values (v_cust, v_bank, 'BE78999000040486', (select name from core.party where id = v_cust), v_eur)
    on conflict (account_number, party_id) do nothing;
    perform core.party_bank_account_trust(id) from core.party_bank_account where party_id = v_cust and account_number = 'BE78999000040486';
    if accounting.setting_text(p_company, 'sepa_creditor_id') is null then
      update core.company set settings = settings || '{"sepa_creditor_id": "BE63ZZZ0999999901"}' where id = p_company;
    end if;
    insert into accounting.sepa_mandate (company_id, party_id, party_bank_account_id, reference, signed_on, scheme, sequence_type)
    values (p_company, v_cust, (select id from core.party_bank_account where party_id = v_cust and account_number = 'BE78999000040486'),
            'MNDT-' || p_company || '-' || v_cust || '-001', current_date - 60, 'CORE', 'RCUR')
    returning id into v_mandate;
  end if;

  -- 5. one posted customer invoice queued for Peppol (the first one the e-invoice rules accept)
  for r in select m.id from accounting.journal_entry m join core.party p on p.id = core.account_holder(m.party_id)
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and p.vat is not null
            order by m.invoiced_on desc, m.id desc limit 15 loop
    begin
      v_edi := accounting.einvoice_queue(r.id, 'peppol_bis3');
      exit;
    exception when sqlstate 'ERP01' then null;
    end;
  end loop;

  return jsonb_build_object('dunning_levels', 3, 'dunning', v_run, 'credit_transfer_batch', v_export ->> 'filename',
                            'mandates', (v_mandate is not null)::int, 'peppol_queued', (v_edi is not null)::int);
end $$;
comment on function demo.seed_collections(bigint, jsonb) is 'Demo module "collections": dunning levels and a dunning run as of today, fictitious checksum-valid IBANs for the bank journal and suppliers, an exported SEPA credit transfer batch, a direct debit mandate and one Peppol invoice in the e-invoicing queue.';
