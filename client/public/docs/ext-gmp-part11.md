# GMP and 21 CFR Part 11 compliance in PostgreSQL

For manufacturers of medicines, food supplements, cosmetics and other GMP-regulated products, under FDA 21 CFR Part 11 and EU GMP Annex 11. This extension makes SORlean's lots quarantined until Quality Assurance releases them with an electronic signature. It keeps an audit trail that can be checked for tampering, and traces a lot to every customer for a recall. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What GMP and Part 11 require

- **Quarantine until release** (EU GMP Part I, chapters 1.4 and 5.61): no batch reaches a customer before an authorised person certifies it.
- **Electronic signatures** (21 CFR 11.50, 11.70, 11.200; Annex 11 §14): a signature shows the signer's printed name, the date and time and its meaning, is permanently linked to its record, and needs two identification components to execute.
- **Segregation of duties** (EU GMP chapter 2): the person who releases a batch is independent of the people who made it.
- **Audit trail** (21 CFR 11.10(e); Annex 11 §9): computer-generated, time-stamped and secure, never obscuring earlier values, with the reason for each change of GMP-relevant data documented.
- **Traceability and recall** (EU GMP chapter 8): every customer who received a batch, and every component batch in it, found quickly.
- **Record retention** (EU GMP chapter 4.10–4.12; 21 CFR 211.180): batch records kept at least one year after expiry, or five years after certification when longer.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Quarantine until release | a `gmp.lot_record` per lot of a regulated variant, created in quarantine the first time the lot moves; a hook refuses any customer delivery of a lot that is not `released` | `inventory.lot`, the event `inventory.movement.done`, `inventory.transfer_validate` |
| Electronic signature | `gmp.lot_release(...)` checks a TOTP code (RFC 6238, verified in SQL) and writes an immutable `gmp.signature` with name, UTC time, meaning and a hash of the batch record | `core.app_user`, `core.party`, `pgcrypto` |
| Segregation of duties | the release refuses a signer who logged time on the batch's work orders, and every agent user | `mfg.production_order`, the work-order time logs, `core.app_user.kind` |
| Reason for change | a trigger on the add-on's GMP tables refuses an update without a reason, and stores it next to the audit entry of the same transaction | `core.audit_log` (field-level, with the transaction id) |
| Tamper evidence | `gmp.audit_seal`: a hash chain over `core.audit_log` entries of GMP records, with a copy of each entry, and `gmp.audit_seal_verify()` | `core.audit_log`, `core.job` |
| Recall | `gmp.lot_trace_forward(lot)` and `gmp.lot_trace_back(lot)` | stock movements, `mfg.production_order`, `sales.sales_order`, deliveries |
| Retention | the add-on's records refuse deletion until the retention date, in the way `core.purge_trash` skips, and a disposal action removes them after it | `core.purge_trash`, `core.company.settings`, `core.setting_definition` |

:::flow A lot's life
- auto | Production done | the lot's first move opens its GMP record
-> lot created
- state | Quarantine | stock exists, cannot ship
-> QA reviews the batch record
- person | QA signs | second factor, meaning, reason
-> signature
- state | Released | deliveries allowed
- decision | Recall? | lot_trace_forward lists every customer
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/gmp/ that makes this SORlean database compliant with EU GMP (Part I and Annex 11)
and FDA 21 CFR Part 11 for lot release, electronic signatures, audit trail and recall.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "gmp": addons/gmp/migrations/0001_gmp.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/gmp/addon.py,
  addons/gmp/tests/gmp.sql and addons/gmp/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (qms, food, isms, nis2, aiact, sox, gdpr, ifrs15) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every gmp table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('gmp', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/gmp/addon.py with one
  route, POST /gmp/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only gmp functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a gmp table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into gmp whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Quarantine (EU GMP 1.4, 5.61). Which variants are GMP-regulated is the add-on's own table
   gmp.regulated_variant (company_id, variant_id), set by an action. SORlean emits no event when a lot is
   created, so the inventory.movement.done hook creates the lot's gmp.lot_record, in quarantine, the first
   time a lot of a regulated variant moves (receipt, production, count); a lot without a record counts as
   quarantined. States: quarantine -> released | rejected; released -> recalled. The state column is
   [action-only].
2. No delivery without release. The same hook refuses any movement of a quarantined, rejected or recalled lot
   to a location of kind 'customer', with a message naming the lot and its state. It must hold whoever calls:
   the web client, the API, direct SQL as erp_api, an agent. Test it through inventory.transfer_validate.
3. Electronic signature (21 CFR 11.50, 11.70, 11.200; Annex 11 §14). Action gmp.lot_release(lot_id, decision,
   meaning, reason, otp) verifies the signer's TOTP code (see the packaging rules), then writes gmp.signature
   with the signer's full name, UTC time, the meaning ("Released for sale", "Rejected", "Recalled") and a
   SHA-256 hash of the lot's batch record: its production order, consumed component lots and quality checks.
   SORlean has no quality-check entity: add gmp.quality_check and include it in the batch record. Nobody may
   update a signature, and only the disposal action in requirement 8 may delete one.
4. Segregation of duties (EU GMP chapter 2). Only users holding a new role qa_release may sign. A user with an
   mfg.time_log on any work order of the lot's production order cannot release it. Users with kind = 'agent'
   can never sign; they may call gmp.lot_release_dossier(lot_id), a read-only action that gathers everything
   QA needs.
5. Reason for change (Annex 11 §9). Any update of a gmp table needs a reason (a transaction setting
   app.reason, set from the actions' p_reason parameter); without one the update fails. core.audit_log has no
   reason column: store reasons in gmp.change_reason keyed by (entity, entity_id, txid), the txid of the audit
   entry, and expose the history with a security definer read action, because non-administrators cannot read
   core.audit_log entries of gmp rows.
6. Tamper-evident audit trail (21 CFR 11.10(e)). gmp.audit_seal keeps a hash chain per company over the
   core.audit_log entries of gmp records (each seal hashes the previous seal plus the entry) and a copy of each
   sealed entry, filled by a core.job every few minutes. Action gmp.audit_seal_verify(company_id, from, to)
   recomputes the chain and reports the first entry that was altered or removed. Do not alter core.audit_log.
   inventory.lot is not audited by SORlean: say in the README that changes to a lot's own fields (its expiry
   date, for example) leave no audit entry, and record the expiry in the signed batch record instead.
7. Recall (EU GMP chapter 8). Read-only actions gmp.lot_trace_forward(lot_id) (every customer, delivery and
   invoice that received the lot or a product made from it, through any number of production levels) and
   gmp.lot_trace_back(lot_id) (every component lot and supplier in it). Both answer in under a second on the
   data your tests create; assert the time in the test.
8. Retention (EU GMP 4.10; 21 CFR 211.180). inventory.lot and mfg.production_order have no trash, and SORlean's
   own foreign keys already keep a lot that stock movements use. What needs protecting is the add-on's records:
   gmp.lot_record, gmp.signature and gmp.quality_check cannot be deleted before expiry + 1 year, or 5 years
   when the lot has no expiry (raise SQLSTATE 23503, as the packaging rules say). The action
   gmp.lot_record_dispose deletes them once that date has passed. The two periods are company settings.
   Say in the README that a company holding GMP records cannot be purged with SORlean's company purge until
   they are disposed of.

DELIVERABLES
- addons/gmp/migrations/0001_gmp.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the constraint, trigger, hook, policy or action that enforces it -> the test
  that proves it.
- tests in addons/gmp/tests/gmp.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as
  the API role: a quarantined lot cannot ship; a producer cannot release their own batch; an agent cannot
  sign; an update without a reason fails; a tampered audit entry is reported by gmp.audit_seal_verify; trace
  forward and back work across a two-level bill of materials; a GMP record inside its retention period
  survives core.purge_trash.
- addons/gmp/README.md: install, the roles to grant, the settings, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/gmp/tests/gmp.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **Computerised system validation.** Annex 11 and Part 11 still expect validation (risk assessment, IQ/OQ/PQ, a validation report) of the system as you use it. The tests and the traceability matrix this extension produces are inputs to that work, not a replacement for it.
- **Procedures and training.** Your SOPs, the qualified person's training records and the signature certification letter to the FDA (21 CFR 11.100(c)) stay outside the software.
- **Sign-in controls.** Password policy and session timeouts belong to your deployment's identity provider.
- **Legal advice.** This page explains the regulations in plain language. Your quality and regulatory team decides what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/gmp/migrations/0001_gmp.sql`. Every requirement should name its control and its test.
2. Grant `qa_release` to your QA staff, and have each of them enrol a TOTP factor with the add-on's enrolment action.
3. Try the refusals yourself: ship a quarantined lot, release your own batch, sign as an agent. Each one should fail with a message that says why.
4. Run `gmp.audit_seal_verify` over the last month and keep the result. An auditor will ask how you know the trail is intact.

## Related extensions

- [ISO 13485](/docs/ext-iso13485), for medical devices. It reuses this extension's electronic signature.
- [Food traceability](/docs/ext-food-traceability), for food lot tracing and HACCP holds.
- [EU AI Act logging](/docs/ext-ai-act), if agents prepare release dossiers.
- [All extension prompts](/docs/extensions)
