# SOX internal controls in PostgreSQL

For companies that report under the Sarbanes-Oxley Act, and for any company outside the US that wants the same discipline over its financial reporting. This extension stops the person who prepared a manual journal entry from posting it, and stops whoever built a payment batch from approving it. It flags users who hold conflicting roles, records a signed sign-off for every period close, and refuses to reopen a closed period without a second approver. It keeps a record of every time a control ran, ready for the auditor. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What SOX requires

- **Certification of disclosure controls** (SOX section 302; SEC Rules 13a-14 and 13a-15): the CEO and CFO certify each quarterly and annual report, including that they are responsible for internal control and have disclosed significant deficiencies and material weaknesses to the auditors.
- **Management's assessment of internal control over financial reporting** (SOX section 404(a)): an annual report on the effectiveness of internal control over financial reporting (ICFR), measured against a recognised framework. In practice that framework is COSO Internal Control – Integrated Framework (2013).
- **Auditor attestation** (SOX section 404(b); PCAOB AS 2201): for accelerated filers, the external auditor audits ICFR together with the financial statements. The audit works top down from the risks of material misstatement, and tests both the design and the operating effectiveness of key controls, including the period-end financial reporting process.
- **Control activities and segregation of duties** (COSO 2013, principle 10): the duties of recording, authorising and handling assets are kept apart, or another control makes up for it when they cannot be.
- **General controls over technology** (COSO 2013, principle 11): access to the systems is restricted to people whose job needs it, and changes to those systems are controlled.
- **Monitoring** (COSO 2013, principle 16): ongoing and separate evaluations show that the controls are present and working, with evidence someone else can check.
- **Beyond the US**: the same discipline appears in Japan's J-SOX (Financial Instruments and Exchange Act) and in Provision 29 of the UK Corporate Governance Code 2024, where boards declare whether material internal controls were effective. Lenders, investors and acquirers often ask a private company for it too.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Preparer is not the poster of a manual entry | a hook on posting refuses a manual entry posted by its creator, or by anyone who created or last changed one of its lines | `accounting.journal_entry`, `accounting.journal_line` (`created_by`, `updated_by`), the event `accounting.journal_entry.posted`, `core.audit_log.cause` |
| Approval thresholds | `sox.threshold` per company: above it, a manual entry may only be posted by a holder of `sox_approver`, and a payment batch needs two approvers | `core.company`, `accounting.journal_line.debit`, `accounting.payment_batch.control_sum` |
| Creator is not the approver of a payment batch | `sox.batch_approve(...)` records an approval by someone other than the batch's creator and the creators of its payments; a hook refuses the export without it | `accounting.payment_batch`, `accounting.payment_batch_line`, `accounting.payment`, the event `accounting.payment_batch.exported` |
| Conflicting roles | `sox.conflict_rule` lists pairs of grants that must not meet in one user; `sox.role_conflicts(...)` lists the users who hold them, and a hook refuses a role change that creates one without a waiver | `core.user_role`, `core.role_grant`, `core.role`, `core.user_set_roles`, the events `core.user.roles_changed` and `core.user.invited` |
| Signed period close | `sox.period_close(...)` moves a lock date forward through the existing columns and writes `sox.period_signoff` with the signer, the meaning and a hash of the trial balance | `core.company` (`books_locked_until`, `sales_locked_until`, `purchases_locked_until`, `tax_locked_until`), `accounting.lock_date`, `accounting.trial_balance`, `core.credential` (`totp`) |
| No reopening without a second approver | a request and an approval by two different people move a lock date back; a hook refuses `accounting.fiscal_year_reopen` without an approved request; a job flags any backward move made outside the add-on | `accounting.fiscal_year`, the event `accounting.fiscal_year.reopened`, `core.audit_log`, `core.job` |
| Evidence of control operation | `sox.control_execution`, one row each time a control passes, and `sox.evidence(...)` for the auditor's sample | `core.event`, `core.audit_log.txid` |
| Change management evidence | `sox.change_report(...)` over the audit log, snapshots of role assignments, and a self-check that the add-on's hooks and jobs are still in place | `core.audit_log`, `core.hook`, `core.job`, `public.sorlean_addon_migration` |

:::flow A manual journal entry
- person | Preparer drafts | lines entered, created_by set
-> submitted for review
- state | Draft | cannot be posted by its preparer
-> reviewer opens it
- decision | Over threshold? | then only a sox_approver may post
- person | Reviewer posts | a different user
-> accounting.journal_entry.posted
- auto | Control logged | sox.control_execution row
- state | Posted | inside an open period
- action | Period close | signed, lock date moves forward
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/sox/ that gives this SORlean database the internal controls over financial reporting
expected under the Sarbanes-Oxley Act (sections 302 and 404), PCAOB AS 2201 and COSO 2013: segregation of
duties on journal entries and payment batches, approval thresholds, a role-conflict matrix, a signed period
close, and evidence of control operation and of change management.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "sox": addons/sox/migrations/0001_sox.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/sox/addon.py,
  addons/sox/tests/sox.sql and addons/sox/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, qms, food, isms, nis2, aiact, gdpr, ifrs15) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every sox table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('sox', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/sox/addon.py with one
  route, POST /sox/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only sox functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a sox table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into sox whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

READ FIRST
sql/00_core.sql (core.company and its *_locked_until columns, core.user_role, core.role_grant, core.audit_log,
core.event, core.hook, core.job), sql/03_accounting.sql (accounting.journal_entry, accounting.journal_line,
accounting.journal_entry_post, accounting.lock_date, accounting.check_lock_date), sql/20_statements_close.sql
(accounting.fiscal_year, fiscal_year_close, fiscal_year_reopen, company_lock_guard),
sql/23_collections_payments_einvoicing.sql (accounting.payment_batch and its actions), sql/28_signin.sql
(core.user_set_roles, core.user_invite). Note what you find: lock dates are plain columns on core.company,
changed by a direct update or by fiscal_year_close / fiscal_year_reopen / vat_filing_mark_submitted, and
no event is emitted when they change. A trigger on core.company would change SORlean's schema, so the add-on
cannot refuse a direct update: it provides the controlled path and detects the uncontrolled one. Find out
which roles can update core.company through the API today and write the answer in the README.

REQUIREMENTS
1. Controls register (COSO 2013 principles 10, 11, 16). sox.control holds one row per control this add-on
   implements: code, description, COSO principle, preventive or detective, frequency, the role that owns it.
   It is the risk-and-control matrix the auditor starts from; the README prints it.
2. Preparer is not the poster (COSO principle 10). A hook on accounting.journal_entry.posted refuses a
   manual entry (type 'entry', created by a direct write rather than by a SORlean action or job: decide from
   the cause on the entry's insert in core.audit_log, check the values in your tests, and document the
   rule) when the poster is the entry's created_by, or the created_by or updated_by of any of its lines.
   Users with core.app_user.kind = 'agent' may prepare manual entries but never post them. Entries posted by
   SORlean itself (closing, deferrals, depreciation, reversals, revaluation) pass, and are logged as such.
3. Approval thresholds. sox.threshold(company_id, control, amount) in company currency. Above the
   threshold, a manual entry (total debits) may only be posted by a holder of a new role sox_approver, and a
   payment batch (control_sum) needs two approvals by different people. Without a row, no threshold applies.
4. Payment batch approval. Action sox.batch_approve(batch_id, reason), for a draft batch, records an
   approval in sox.batch_approval with the approver, UTC time and a fingerprint of the batch (control_sum,
   payment_count and the sorted payment ids). The approver must hold sox_approver and must be neither the
   batch's created_by nor the created_by of any accounting.payment in it. A hook on
   accounting.payment_batch.exported refuses the export unless the required approvals exist and the
   fingerprint still matches (a batch changed after approval needs approving again).
5. Role conflicts (COSO principle 10 and 11). sox.conflict_rule(domain_a, level_a, domain_b, level_b,
   description) lists pairs of grants that must not meet in one user, seeded with sensible defaults
   (purchasing write with accounting write; accounting admin with core admin; any rule over domain '*'
   catches the admin role) and editable by holders of sox_admin. Read-only action
   sox.role_conflicts(company_id) joins core.user_role and core.role_grant and lists each active user, the
   rule, and the roles that cause it. sox.conflict_waiver(user_id, rule_id, reason, approved_by, expires_on)
   records accepted exceptions with their compensating control. Hooks on core.user.roles_changed and
   core.user.invited refuse a role set that creates an unwaived conflict. core.user_role is not audited and
   can also be written outside those actions, so a core.job snapshots it daily into sox.access_snapshot and
   records every difference.
6. Signed period close. Action sox.period_close(company_id, lock_kind, until, meaning, reason, otp):
   lock_kind is books, sales, purchases or tax; requires sox_closer; verifies the signer's TOTP factor in
   core.credential; refuses to move the date backwards; updates the matching core.company column; and writes
   sox.period_signoff with the signer's full name, UTC time, meaning, the previous and new date, and a
   SHA-256 hash of accounting.trial_balance for the company up to the new date. Do not reimplement locking:
   accounting.lock_date and accounting.check_lock_date keep doing it. A hook on accounting.fiscal_year.closed
   logs the year-end close as a control execution and links it to its sign-off when one exists.
7. Second approver to move a lock date back. Action sox.lock_back_request(company_id, lock_kind, until,
   reason) by one user and sox.lock_back_approve(request_id, otp) by a different holder of sox_closer, who
   applies the update. A hook on accounting.fiscal_year.reopened refuses the reopening unless an approved,
   unused request covers it. A core.job reads core.audit_log entries of entity core.company whose changes
   contain a *_locked_until key with a new value earlier than the old one, and records every move not made
   by sox.lock_back_approve or fiscal_year_reopen with an approved request as a sox.exception, with the user,
   time and cause from the audit entry, and emits sox.exception.raised.
8. Evidence of control operation (PCAOB AS 2201, COSO principle 16). sox.control_execution gets one row each
   time a control passes: control code, entity and id, preparer, approver or poster, amount, UTC time, the
   txid shared with core.audit_log and core.event. A refused action rolls back with its transaction, so
   refusals cannot be logged in the database: say so in the README and point to the tests as evidence that
   the refusals work. Read-only action sox.evidence(company_id, control_code, from, to) returns the
   population the auditor samples from, and sox.exceptions(company_id, from, to) the open and closed
   exceptions with who resolved them and why.
9. Change management evidence (COSO principle 11). Read-only action sox.change_report(company_id, from, to)
   lists, from core.audit_log, the changes to sox tables, to core.company lock dates and settings, to
   accounting.account, and to core.app_user (kind, active), plus the role changes from
   sox.access_snapshot and the core.event rows of core.user.roles_changed. A core.job sox.self_check verifies
   that the add-on's core.hook rows and jobs exist and are active and records a sox.exception when one is
   missing, because deleting a hook row would silently switch a control off.
10. Retention. Rows in sox tables cannot be deleted. Keep them for the period in a company setting
    (sox_retention_years, default 7); the README says which policy this supports.

DELIVERABLES
- addons/sox/migrations/0001_sox.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the constraint, trigger, hook, policy or action that enforces it -> the test
  that proves it.
- tests in addons/sox/tests/sox.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as
  the API role: a preparer cannot post their own manual entry and a colleague can; an agent cannot post a
  manual entry; above the threshold only a sox_approver can post; a batch creator cannot approve their own
  batch; a batch changed after approval cannot be exported; a role change that creates a conflict is
  refused and a waived one passes; a period close writes a sign-off and cannot move a date backwards;
  a fiscal year cannot be reopened without an approved request; a direct backward update of
  books_locked_until is reported by the detection job; a deleted hook row is reported by sox.self_check.
- addons/sox/README.md: install, the roles to grant (sox_approver, sox_closer, sox_admin), the settings,
  the controls register, which roles can still change lock dates directly, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/sox/tests/sox.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **The auditor's attestation.** The external auditor still plans the audit, picks samples, tests the controls and forms an opinion under AS 2201. This extension gives them a population to sample from and a record to test against. It does not give them assurance.
- **Entity-level controls.** Tone at the top, the audit committee's oversight, risk assessment, the whistleblower channel and the CEO and CFO certifications are governance processes. They are not database rules.
- **IT general controls outside the database.** Sign-in, password and session policy, backups, the deployment pipeline, server access and changes to the application code belong to your hosting and identity provider, and to your change-management process. The add-on reports changes inside the database only.
- **Direct changes by the database owner.** The web client, the API, scripts and AI agents never hold owner rights: every request runs as the API role, where these controls apply. The owner connection is for migrations, scheduled jobs and an operator in psql, and a session with owner rights can bypass any control, including this one. Treat it as privileged access: restrict it to named administrators, log its use, and review the detection job's exceptions.
- **A vendor's SOC 1 report.** SORlean is open source, and no vendor signs a SOC 1 (SSAE 18) or ISAE 3402 report for it. If you host it yourself, it sits inside your own internal control over financial reporting, so your auditor tests its controls directly, using the evidence, the change report and the tests this extension provides. If a provider hosts it for you, ask that provider for a SOC 1 Type 2 report that covers the hosting.
- **Legal advice.** This page explains the regulations in plain language. Your finance team, your auditor and your counsel decide what applies to you and which controls are key.

## After you run it

1. Read the traceability matrix at the top of `addons/sox/migrations/0001_sox.sql`, and the controls register in the README. Every control should name its test.
2. Grant `sox_approver`, `sox_closer` and `sox_admin` to different people, and make sure each closer has enrolled a TOTP factor with the add-on's enrolment action.
3. Run `sox.role_conflicts` for each company. Remove each conflict, or waive it with a named compensating control.
4. Try the refusals yourself: post your own manual entry, approve your own payment batch, reopen a closed year alone. Each one should fail with a message that says why.
5. At each quarter end, close the period with `sox.period_close`. Then export `sox.evidence` and `sox.change_report` for the quarter and keep them with the close file.

## Related extensions

- [IFRS 15 revenue recognition](/docs/ext-ifrs15), whose recognition entries fall under these controls.
- [ISO 27001](/docs/ext-iso27001), for the information security controls around the system.
- [GDPR](/docs/ext-gdpr), for the personal data in the audit trail and the evidence exports.
- [All extension prompts](/docs/extensions)
