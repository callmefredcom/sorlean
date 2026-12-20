# ISO 27001 compliance in PostgreSQL

For organisations certified, or working towards certification, to ISO/IEC 27001:2022 with SORlean in the scope of their information security management system. This extension builds a Statement of Applicability that names the database object implementing each Annex A control, an asset inventory of SORlean's schemas and tables with owners and classification, access rights reviews, logging and monitoring views, controlled information deletion and protection of records. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What ISO 27001 requires

- **Statement of Applicability** (clause 6.1.3 d)): the necessary controls, the justification for including them, whether they are implemented, and the justification for excluding any Annex A control. Annex A lists the 93 controls of ISO/IEC 27002:2022 in four themes: organisational (5), people (6), physical (7) and technological (8).
- **Inventory of assets** (A.5.9) with owners, and **classification of information** (A.5.12) according to confidentiality, integrity, availability and interested parties' requirements.
- **Access control** (A.5.15) and **access rights** (A.5.18): access rights provided, reviewed at planned intervals, modified and removed according to the access control policy.
- **Privileged access rights** (A.8.2): restricted and managed.
- **Logging** (A.8.15): logs of activities, exceptions, faults and other relevant events are produced, stored, protected and analysed. **Monitoring activities** (A.8.16): networks, systems and applications are monitored for anomalous behaviour.
- **Information deletion** (A.8.10): information is deleted when no longer required.
- **Protection of records** (A.5.33): records are protected from loss, destruction, falsification and unauthorised access or release.
- **Documented information** (clause 7.5) and **internal audit** (clause 9.2) need evidence that the controls operate, not only that they exist.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Statement of Applicability | `isms.control` holds the Annex A catalogue; `isms.control_status` holds applicability, justification, implementation state and the implementing database objects; the view `isms.soa` checks that each named object exists | the PostgreSQL catalog (`pg_class`, `pg_proc`), `core.hook`, `core.job` |
| Asset inventory and classification | `isms.asset` is filled from the catalog, one row per SORlean schema and table, with owner and classification; table comments become descriptions | table comments, `core.app_user` |
| Access rights review | the review is reused from nis2 when it is installed; otherwise `isms.access_review` snapshots users, roles and grants and applies revocations through SORlean's actions | `core.user_role`, `core.role_grant`, `core.field_permission`, `core.user_set_roles`, `core.user_set_active` |
| Privileged access | the view `isms.privileged_user` lists holders of admin-level grants or the `*` domain, and agents with unscoped API keys | `core.role_grant`, `core.credential` (`scope`), `core.app_user.kind` |
| Logging | views over the audit trail and events, grouped by actor kind, and a sign-in log fed by the add-on's gateway callback | `core.audit_log`, `core.event` |
| Monitoring | a job compares activity with baselines (bulk deletes, changes outside working hours, role changes) and snapshots unaudited configuration tables | `core.job`, `core.emit`, `core.notification_rule`, `core.setting`, `core.hook` |
| Information deletion | a deletion register that records each purge and anonymisation run, with what each removed | `core.purge_trash`, `core.purge_activity`, `trash_retention_days`, `activity_retention_days` |
| Protection of records | holds with a foreign key to the protected row, which `core.purge_trash` cannot remove, and a minimum for log retention | `core.purge_trash`, `core.purge_activity`, `core.setting` |

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", client/public/docs/security.md, and the example
examples/addons/order_approval/.

TASK
Build the add-on addons/isms/ that gives this SORlean database the records and controls an ISO/IEC
27001:2022 information security management system needs for the system itself: Statement of
Applicability, asset inventory, access reviews, privileged access, logging, monitoring, deletion and
protection of records.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "isms": addons/isms/migrations/0001_isms.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/isms/addon.py,
  addons/isms/tests/isms.sql and addons/isms/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (qms, food, gmp, nis2, aiact, sox, gdpr, ifrs15) and reuse their objects rather than duplicating them.
  In particular, if nis2 is installed, use nis2.access_review, nis2.security_event and nis2.config_change
  instead of building your own, and if gdpr is installed, use its data register for PII classification.
  Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every isms table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('isms', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/isms/addon.py with one
  route, POST /isms/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only isms functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a isms table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into isms whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Statement of Applicability (clause 6.1.3 d)). isms.control(code, theme, title) seeded with the 93
   controls of ISO/IEC 27001:2022 Annex A, codes A.5.1 to A.8.34, titles only (do not copy the standard's
   control text). isms.control_status(company_id, control_code, is_applicable, justification,
   implementation implemented|partial|planned|not_applicable, owner_id, implemented_by text[] of database
   object names, evidence_note, reviewed_on). Seed implemented_by for the controls this add-on and SORlean
   implement (at least A.5.9, A.5.12, A.5.15, A.5.18, A.8.2, A.8.10, A.8.15, A.8.16, A.5.33, and A.8.5 with
   core.credential). The view isms.soa lists every control with its status and a flag when a named object no
   longer exists (check pg_class, pg_proc, core.hook and core.job). An excluded control needs a
   justification (check constraint). Action isms.soa_export(company_id) returns it as JSON with a version
   and date.
2. Asset inventory and classification (A.5.9, A.5.12). isms.asset(kind schema|table|view|job|integration,
   name, description, owner_id, classification public|internal|confidential|restricted, contains_pii,
   criticality, reviewed_on). isms.asset_sync() adds rows for every SORlean and add-on schema and table from
   the catalog, takes the description from the table comment, and marks assets whose object was dropped.
   Default classification: tables whose comment carries "| flags: private", hr.employee_private and columns
   marked "never returned by the API" are restricted; reuse gdpr.data_item for contains_pii when present.
   A table with no owner or no classification shows in isms.asset_gaps.
3. Access rights review (A.5.15, A.5.18). Reuse nis2's review if installed (see packaging). Otherwise build
   the same: snapshot of core.app_user, core.user_role, core.role_grant and core.field_permission per user,
   a decision per line, no one deciding their own line, closing applies revocations through
   core.user_set_roles or core.user_set_active inside core.trust_begin()/core.trust_end(), and a core.job
   that emits isms.access_review.due at the company's review period.
4. Privileged access (A.8.2). View isms.privileged_user: users holding a role with an admin-level grant or
   a grant on domain '*', and agent users whose core.credential api_key has a null scope. Action
   isms.privileged_justify(user_id, justification, expires_on) records why; the view flags privileged users
   without a current justification, and a job emits isms.privileged.unjustified.
5. Logging (A.8.15). Views, never copies that could drift: isms.activity_log over core.audit_log and
   core.event joined to core.app_user (actor login and kind, cause, txid, entity, operation), and
   isms.signin over sign-ins written by addons/isms/addon.py from the gateway's event(kind, actor, ok,
   detail) callback with kind 'signin'. That callback fires for successful sign-ins that open a session;
   requests made with a bare API key and failed attempts emit none, so say so in the README. Logs are
   protected: requirement 8 covers retention.
6. Monitoring (A.8.16). A core.job every 15 minutes evaluates rules in isms.monitor_rule (seed: more than N
   deletes by one user in an hour, changes by agent users outside their allowed hours, role changes,
   sign-ins at unusual hours) and writes isms.alert rows, emitting isms.alert.raised; seed a
   core.notification_rule for a new role isms_officer. core.role_grant, core.field_permission, core.hook,
   core.job and core.setting are not audited: snapshot them hourly and alert on any difference. Do not add
   triggers to SORlean tables.
7. Information deletion (A.8.10). isms.deletion_run records every run of SORlean's daily jobs
   core.purge_trash and core.purge_activity: a core.job of the add-on reads their core.job rows
   (last_run_at, last_status, last_error), counts the delete entries in core.audit_log whose cause is
   'job:core.purge_trash' per entity, and stores the settings trash_retention_days and
   activity_retention_days in force. Do not call or replace SORlean's purge jobs. If gdpr is installed,
   include its sweeps and erasures. Action isms.deletion_report(from, to).
8. Protection of records (A.5.33). isms.record_rule(entity, retention, reason) and
   isms.record_hold(entity, entity_id, until_on) with a foreign key from the hold to the protected row for
   each protected table (at least accounting.journal_entry): core.purge_trash leaves rows it cannot delete
   because of a foreign key in the trash. The minimum log retention is a company setting
   (isms.min_activity_retention_days, default 365): a job compares it with activity_retention_days and emits
   isms.log_retention.too_short when core.purge_activity would delete logs earlier.

DELIVERABLES
- addons/isms/migrations/0001_isms.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the table, view, job, hook or action that enforces it -> the test that proves it.
- tests in addons/isms/tests/isms.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as the API
  role: isms.soa lists 93 controls and flags a control whose implementing object is missing; asset_sync adds
  a newly created table; an excluded control without justification is refused; a reviewer cannot decide
  their own line; an agent with an unscoped key appears in isms.privileged_user; a held journal entry in the
  trash survives core.purge_trash; a change to core.role_grant raises an alert after the snapshot job.
- addons/isms/README.md: install, the roles to grant, the settings, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/isms/tests/isms.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **The management system.** Scope (clause 4.3), the information security policy (5.2), risk assessment and treatment (6.1.2, 8.2, 8.3), competence, internal audit and management review are your organisation's processes. The extension gives them evidence from the system.
- **Controls outside SORlean.** Physical controls (A.7), people controls (A.6), network security, backups (A.8.13) and secure development of your other systems are recorded in the Statement of Applicability, not performed by this add-on.
- **The standard's text.** The control catalogue holds codes and titles only. Buy ISO/IEC 27001 and 27002 for the requirements and guidance.
- **Certification.** Only an accredited certification body certifies you.
- **Legal advice.** This page explains the standard in plain language. Your security team decides what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/isms/migrations/0001_isms.sql`.
2. Run `isms.asset_sync()`, then give every asset in `isms.asset_gaps` an owner and a classification.
3. Go through `isms.soa` with your security lead: mark each control applicable or not, with a justification, and export it with `isms.soa_export`. That export is your Statement of Applicability for the system.
4. Grant `isms_officer`, run a first access review, and keep the closed review as audit evidence.

## Related extensions

- [NIS2](/docs/ext-nis2), whose Article 21 measures map onto many Annex A controls. This extension reuses its access review.
- [GDPR](/docs/ext-gdpr), for A.5.34 privacy and protection of personal data.
- [ISO 13485](/docs/ext-iso13485), for a medical-device quality system on the same database.
- [All extension prompts](/docs/extensions)
