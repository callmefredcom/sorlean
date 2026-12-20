# GDPR compliance in PostgreSQL

For any business that keeps personal data of customers, contacts, employees, applicants or newsletter subscribers in SORlean, under the EU General Data Protection Regulation (Regulation (EU) 2016/679). This extension registers every personal-data column, builds the record of processing activities from that register, keeps consent with its withdrawal, anonymises data when its retention period ends, and answers access, portability, erasure and restriction requests with database actions. Erasure respects legal holds such as the retention of accounting records. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What GDPR requires

- **Record of processing activities** (Art. 30(1)): purposes, categories of data subjects and of personal data, recipients, transfers to third countries, time limits for erasure and a description of security measures, available to the supervisory authority on request.
- **Lawful basis and consent** (Art. 6(1), Art. 7): each processing has a lawful basis; where it is consent, the controller can demonstrate it (Art. 7(1)) and the data subject can withdraw it at any time, as easily as it was given (Art. 7(3)).
- **Storage limitation** (Art. 5(1)(e)): personal data is kept in an identifiable form no longer than its purpose needs.
- **Right of access** (Art. 15) and **data portability** (Art. 20): a copy of the data, and the data the person provided in a structured, commonly used, machine-readable format. Answers are due within one month, extendable by two further months (Art. 12(3)).
- **Right to erasure** (Art. 17), with its exceptions (Art. 17(3)), notably a legal obligation to keep the data (Art. 17(3)(b)), such as the retention of invoices and accounting records, and legal claims (Art. 17(3)(e)).
- **Right to restriction** (Art. 18): data under restriction is stored but not otherwise processed while the restriction lasts.
- **Data protection by design and by default** (Art. 25) and **security of processing** (Art. 32): only the people who need a personal field can see it.
- **Breach notification** (Art. 33): the supervisory authority is notified without undue delay and, where feasible, within 72 hours of becoming aware of a breach; every breach is documented, notified or not (Art. 33(5)). Data subjects are told when the risk to them is high (Art. 34).

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Record of processing | `gdpr.data_item` tags each personal-data column with a category and a processing activity; `gdpr.processing_activity` holds purpose, lawful basis, recipients, transfers and retention; the view `gdpr.ropa` joins them into the Art. 30 record | column comments in the catalog, `core.party`, `hr.employee_private`, `hr.applicant`, `marketing.contact`, `web.visitor` |
| Consent and withdrawal | `gdpr.consent` per person and purpose, with given and withdrawn times; withdrawing marketing consent also unsubscribes | `marketing.subscription`, `marketing.unsubscribe`, `core.party` |
| Storage limitation | a `core.job` runs `gdpr.retention_sweep()`, which anonymises rows whose category's retention has expired, unless a legal hold applies | `core.job`, `core.setting`, `core.company` settings |
| Access and portability | read-only actions `gdpr.subject_export(party_id)` and `gdpr.subject_portable(party_id)` return JSON | `core.party` and every table that references it |
| Erasure with legal holds | `gdpr.subject_erase(...)` anonymises in place, keeps rows that a legal hold protects, and redacts the erased values from the change history | `accounting.journal_entry`, `core.audit_log`, `core.event`, `core.purge_trash` |
| Restriction | `gdpr.restriction` rows, and hooks that refuse processing actions on a restricted person | `core.hook`, `core.fail`, `sales.sales_order.confirmed` and other events |
| Privacy by default | `core.field_permission` rows hide personal columns from roles that do not need them | `core.field_permission`, `core.role` |
| Breach register | `gdpr.breach` with `became_aware_at` and a generated `authority_due_at` 72 hours later; a job notifies before it passes | `core.job`, `core.emit`, `core.notification_rule` |

:::flow An erasure request
- person | Request received | identity checked, logged in gdpr.request
-> due in one month
- action | Holds checked | posted invoices, open contracts, legal claims
-> held rows listed
- decision | Hold applies? | keep the held fields, erase the rest
- auto | Anonymised | personal columns replaced, history redacted
-> gdpr.subject.erased
- state | Answered | reply recorded with the request
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema" and "Custom fields without DDL", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/gdpr/ that makes this SORlean database support GDPR (Regulation (EU) 2016/679)
obligations: record of processing, consent, retention, data subject rights, privacy by default and breaches.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "gdpr": addons/gdpr/migrations/0001_gdpr.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/gdpr/addon.py,
  addons/gdpr/tests/gdpr.sql and addons/gdpr/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (qms, food, isms, nis2, aiact, sox, gmp, ifrs15) and reuse their objects (for example an incident register
  from nis2, or an asset inventory from isms) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every gdpr table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('gdpr', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/gdpr/addon.py with one
  route, POST /gdpr/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only gdpr functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a gdpr table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into gdpr whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Register of personal data (Art. 30). gdpr.data_item(entity, field, category, data_subject_kind,
   activity_id, is_special_category) lists every personal-data column, keyed by 'schema.table' and column.
   Seed it from the schema: at least core.party (name, email, phone, street, street2, zip, city,
   additional_emails, additional_phones, note), core.app_user (login), hr.employee_private (every column),
   hr.applicant (name, email, phone, linkedin, salary_expected, summary), marketing.contact (name, email,
   phone), web.visitor. Also include declared custom fields from core.custom_field that hold personal data.
   An action gdpr.data_item_scan() lists columns that look personal (names, emails, phones, addresses,
   birthdays, identification numbers) but are not registered, so new columns are not missed.
2. Record of processing activities (Art. 30(1)(a)-(g)). gdpr.processing_activity holds name, purpose,
   lawful basis (consent, contract, legal_obligation, vital_interests, public_task, legitimate_interests),
   recipients, third-country transfers with their safeguard, retention period and a security measures text.
   The view gdpr.ropa joins activities with their data items and categories. Action gdpr.ropa_export()
   returns it as JSON for the authority.
3. Consent (Art. 6(1)(a), 7). gdpr.consent(party_id, activity_id, given_at, source, evidence,
   withdrawn_at). Consent rows are never updated except to set withdrawn_at, through
   gdpr.consent_withdraw(consent_id). Withdrawing consent for an activity that is a mailing list
   calls marketing.unsubscribe inside core.trust_begin()/core.trust_end(). A hook refuses to send a
   marketing mailing to a person whose consent for that activity is withdrawn, if a matching event exists;
   if no event exists at that point, say so in the README instead of altering SORlean.
4. Retention (Art. 5(1)(e)). Each category has a retention period per company (gdpr.retention, or a
   key in core.company.settings registered in core.setting_definition). A core.job running daily calls
   gdpr.retention_sweep(), which anonymises personal columns of rows whose period has expired (for
   example applicants with hr.applicant.status = 'refused' after the period, inactive marketing contacts)
   and records each run in gdpr.sweep_log. Anonymise, do not delete, unless the row
   has no business value.
5. Legal holds (Art. 17(3)(b), (e)). gdpr.legal_hold(entity, entity_id, reason, until_on). Generated
   holds: a party referenced by a posted accounting.journal_entry keeps the fields that appear on invoices
   (name, VAT number, address) until the accounting retention period (company setting, in years) has passed
   from the entry's date. Manual holds cover legal claims. Anonymisation never touches held fields.
   Give the hold table a foreign key to the held row where possible: core.purge_trash leaves rows it cannot
   delete because of a foreign key in the trash.
6. Access and portability (Art. 15, 20). gdpr.subject_export(party_id) is a read-only action returning one
   JSON document with every row that references the party (find them through foreign keys to core.party,
   including child parties through parent_id), the consents, the processing activities that apply and the
   recipients. gdpr.subject_portable(party_id) returns only the data the person provided, for activities
   based on consent or contract. Each request is logged in gdpr.request(kind, party_id, received_at,
   due_on = received_at + 1 month, answered_at, extended_to), with a core.job that notifies a gdpr_officer
   role before due_on.
7. Erasure (Art. 17). gdpr.subject_erase(party_id, reason) replaces every registered personal column of the
   person's rows with an anonymised value (except held fields), and returns what it erased and what it kept,
   with the hold reason. Personal values also sit in core.audit_log.changes and core.event.payload: redact the
   erased fields there (replace each value with "[erased]"), keep the entries themselves, and list the
   redacted entry ids in gdpr.erasure. If a sibling add-on seals the audit log (gmp, isms, sox), record the
   redactions so its verification reports them as redacted, not tampered. Emit gdpr.subject.erased.
8. Restriction (Art. 18). gdpr.restriction(party_id, reason, since, lifted_at). Hooks on the events of
   processing actions (at least sales.sales_order.confirmed and the marketing events you find) refuse with
   core.fail('processing_restricted', ...) while a restriction is active. Reading and storing stay allowed.
9. Privacy by default (Art. 25, 32). Seed core.field_permission rows so that, for the seeded roles that do
   not need them (check core.role), the special-category and identification columns of
   hr.employee_private and the salary columns of hr.applicant are not readable. Do not change existing rows.
10. Breach register (Art. 33, 34). gdpr.breach(detected_at, became_aware_at, description, categories,
   approx_subjects, approx_records, likely_consequences, measures, risk_level, authority_notified_at,
   subjects_notified_at, delay_reason). authority_due_at is generated as became_aware_at + 72 hours.
   A core.job emits gdpr.breach.deadline_near 12 hours before it passes and gdpr.breach.overdue after it;
   seed a core.notification_rule for the gdpr_officer role. Notifying after the deadline needs delay_reason
   (Art. 33(1)). If nis2 is installed, link a breach to its incident instead of keeping a second register.

DELIVERABLES
- addons/gdpr/migrations/0001_gdpr.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the table, trigger, hook, field permission or action that enforces it -> the test
  that proves it.
- tests in addons/gdpr/tests/gdpr.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as the
  API role: the subject export contains the person's orders and invoices; erasure anonymises a contact
  but keeps the name and VAT number on a posted invoice inside the accounting retention period; the erased
  email no longer appears in core.audit_log; a restricted person's order cannot be confirmed; a withdrawn
  consent unsubscribes; the retention sweep anonymises an expired refused applicant; a breach shows its
  72-hour deadline; a role without the field permission cannot read hr.employee_private.identification_no.
- addons/gdpr/README.md: install, the roles to grant, the settings, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/gdpr/tests/gdpr.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **The legal analysis.** Choosing the lawful basis for each activity, deciding retention periods, legitimate-interest assessments and data protection impact assessments (Art. 35) are decisions for your data protection officer or adviser. The extension stores and enforces them.
- **Data outside the database.** Files in object storage, e-mails in mailboxes, backups and copies in other systems are not reached by erasure or export. Backups usually age out on their own cycle; document that cycle.
- **Processors and transfers.** Contracts with processors (Art. 28) and transfer safeguards (Chapter V) are recorded in the register, not negotiated by it.
- **Telling the authority.** The breach register tracks the deadline; filing the notification is done on your authority's own form or portal.
- **Legal advice.** This page explains the regulation in plain language. Your privacy team decides what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/gdpr/migrations/0001_gdpr.sql`, then run `gdpr.data_item_scan()` and register or dismiss every column it lists.
2. Fill in the processing activities with your data protection officer, and export `gdpr.ropa_export()`. That export is your Art. 30 record.
3. Set the retention periods and the accounting retention period of each company, and grant `gdpr_officer` to whoever answers requests.
4. Try a full erasure on a demo contact who has a posted invoice. Check that the invoice still shows the legal name and that the e-mail is gone from the contact and from its history.

## Related extensions

- [NIS2](/docs/ext-nis2), whose incident register a personal-data breach can share.
- [ISO 27001](/docs/ext-iso27001), for the information security management system around this data.
- [EU AI Act logging](/docs/ext-ai-act), if agents read or change personal data.
- [All extension prompts](/docs/extensions)
