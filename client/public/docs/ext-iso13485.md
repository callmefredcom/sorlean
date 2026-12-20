# ISO 13485 compliance in PostgreSQL

For manufacturers of medical devices who run their quality management system under ISO 13485:2016, the EU Medical Device Regulation (EU) 2017/745 and FDA 21 CFR Part 820 (the QMSR, which has incorporated ISO 13485 by reference since 2 February 2026). This extension gives SORlean's lots and serial numbers a UDI, keeps a production record for every manufacturing order, and records nonconformities, CAPA and complaints against the lots they concern. It refuses purchase orders for controlled components from suppliers that are not approved, and controls documents with electronic signatures. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What ISO 13485 requires

- **Document control** (ISO 13485 4.2.4): documents are reviewed and approved before issue, their current revision is identified, obsolete documents cannot be used by mistake, and changes are approved by the function that approved the original.
- **Record control** (ISO 13485 4.2.5; 21 CFR 820.35): records stay legible and retrievable, changes to them stay identifiable, and they are kept at least for the lifetime of the device, and never less than two years after its release.
- **Supplier control** (ISO 13485 7.4.1): suppliers are evaluated and selected against documented criteria proportionate to the risk of what they supply, then monitored and re-evaluated, with records of the results.
- **A record for each batch** (ISO 13485 7.5.1): each device or batch has a record that gives traceability and states the quantity manufactured and the quantity approved for distribution.
- **Unique device identification** (ISO 13485 7.5.8; EU MDR Article 27 and Annex VI Part C; 21 CFR Part 801 Subpart B and Part 830): a device identifier (UDI-DI) per model and a production identifier (UDI-PI: lot or serial, manufacturing and expiry dates) per unit or batch.
- **Traceability** (ISO 13485 7.5.9; EU MDR Article 25): components and materials used in each batch, and, for implantable devices, the name and address of every consignee.
- **Product release** (ISO 13485 8.2.6): nothing is released until the planned checks are complete, and the person who authorised the release is recorded.
- **Complaint handling** (ISO 13485 8.2.2 and 8.2.3; EU MDR Article 87; 21 CFR Part 803): every complaint is received, evaluated and investigated, or the decision not to investigate is justified, and the need to report it to an authority is decided and recorded.
- **Nonconforming product** (ISO 13485 8.3): nonconforming product is identified and kept from unintended use or delivery; a concession needs a justification and an approval, and the person who authorised it is recorded.
- **Corrective and preventive action** (ISO 13485 8.5.2 and 8.5.3): causes are determined, actions planned and documented, their effect on safety and regulatory compliance checked, and their effectiveness reviewed.
- **Electronic signatures** (21 CFR Part 11, for FDA records): a signature shows the signer's name, the date and time and its meaning, and is permanently linked to its record.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| UDI | `qms.udi_di` per variant (issuing agency, device identifier), `qms.udi_pi` per lot or serial, with dates read from the lot | `catalog.variant`, `inventory.lot` (`expires_on`), `catalog.product.tracking` |
| Batch record | a hook on `mfg.production_order.done` opens a `qms.device_record` holding quantities, consumed component lots, operators and work centres | `mfg.production_order`, `mfg.work_order`, `mfg.time_log`, `inventory.movement` (`consumed_in_production_id`), `inventory.movement_line` |
| Product release | the record is approved by electronic signature; a hook refuses a customer delivery of a lot whose record is not approved or that has an open nonconformity | the event `inventory.movement.done`, `inventory.location.kind` |
| Nonconformity and CAPA | `qms.nonconformity` and `qms.capa` with `[action-only]` states, changed only through actions that check roles and segregation | `inventory.lot`, `core.app_user`, `core.require_row`, `core.emit` |
| Complaints | `qms.complaint` linked to lots and to a CAPA, with a reporting decision and a deadline | `core.party`, `inventory.lot`, `sales.sales_order` |
| Approved suppliers | `qms.approved_supplier`; a hook on `purchasing.purchase_order.confirmed` refuses controlled components from a supplier that is not approved | `purchasing.purchase_order`, `purchasing.purchase_order_line`, `core.party` |
| Document control | `qms.document` and `qms.document_revision`, one effective revision per document, approval by electronic signature | `core.attachment` (`sha256`), `core.credential` (`totp`) |
| Electronic signature | the gmp extension's `gmp.signature` when it is installed, otherwise an equivalent `qms.signature` | `core.credential`, `core.app_user`, `core.party` |
| Retention | foreign keys without cascade from QMS records, so `core.purge_trash` keeps the rows they reference; a trigger refuses deleting a QMS record inside its retention period | `core.purge_trash`, `core.company.settings`, `core.audit_log` |

:::flow A device batch's life
- auto | Production done | the hook opens the batch record
-> record open
- state | On hold | stock exists, cannot ship
-> acceptance checks recorded
- person | QA signs the record | second factor, meaning
-> signature
- state | Released | deliveries allowed
- event | Complaint | linked to the lot
-> investigation
- decision | CAPA needed? | nonconformity and CAPA, trace to every consignee
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/qms/ that makes this SORlean database support a medical device quality management
system under ISO 13485:2016, with the UDI rules of EU MDR 2017/745 and FDA 21 CFR Part 820 (QMSR):
UDI, batch records, product release, nonconformities, CAPA, complaints, supplier control and document control.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "qms": addons/qms/migrations/0001_qms.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/qms/addon.py,
  addons/qms/tests/qms.sql and addons/qms/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, food, isms, nis2, aiact, sox, gdpr, ifrs15) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every qms table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('qms', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/qms/addon.py with one
  route, POST /qms/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only qms functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a qms table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into qms whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Electronic signature (21 CFR 11.50, 11.70, 11.200). If public.sorlean_addon_migration shows the gmp
   add-on installed, reuse gmp.signature and its TOTP check for every QMS signature; if its design binds a
   signature to lots only, say so and explain how you linked QMS records to it without altering gmp. If gmp
   is not installed, create qms.signature with the same properties: the signer's full name, UTC timestamp,
   meaning, a SHA-256 hash of the signed record, verification of the signer's TOTP factor in
   core.credential, no update or delete by any role. Users with core.app_user.kind = 'agent' never sign.
2. UDI (ISO 13485 7.5.8; EU MDR Article 27, Annex VI Part C; 21 CFR Part 830). qms.udi_di: one row per
   catalog.variant of a device, with the issuing agency (GS1, HIBCC, ICCBBA, IFA) and the device
   identifier, unique per agency. qms.udi_pi: one row per inventory.lot of such a variant, holding the
   production identifier and the full UDI string in the agency's format, with the expiry date taken from
   inventory.lot.expires_on. A device variant must have catalog.product.tracking = 'lot' or 'serial'.
   Read-only action qms.udi_lookup(code) parses a scanned UDI and returns the variant and the lot.
3. Batch record (ISO 13485 7.5.1, 7.5.9; 4.2.5). A hook on mfg.production_order.done creates a
   qms.device_record for the order's lot (mfg.production_order.lot_id): quantity manufactured
   (produced_qty), dates (started_at, finished_at), every consumed component lot (inventory.movement rows
   with consumed_in_production_id = the order, and their inventory.movement_line.lot_id), the operators and
   work centres (mfg.time_log), and the UDI-PI. qms.acceptance_record holds the acceptance checks against
   the record. Read-only action qms.device_record_dossier(record_id) gathers it all.
4. Product release (ISO 13485 8.2.6). Action qms.device_record_approve(record_id, quantity_approved,
   meaning, reason, otp) signs the record; it refuses while an acceptance check failed or is missing, and
   records the quantity approved for distribution. Only users holding a new role qms_release may sign, and
   not a user who logged time (mfg.time_log.user_id) on the order's work orders. A hook on
   inventory.movement.done refuses any movement of a lot to a location whose kind is 'customer' while the
   lot's record is not approved, or the lot has an open nonconformity, with a message naming the lot and
   the reason. If gmp is installed and already holds lots in quarantine, keep both rules and say how they
   combine.
5. Nonconformity (ISO 13485 8.3). qms.nonconformity linked to lots (and optionally to a supplier, a
   production order or a complaint). States: open -> under_review -> dispositioned -> closed; the state is
   [action-only]. Dispositions: rework, scrap, return_to_supplier, use_as_is (a concession). A concession
   needs a justification and a signature by a qms_release user (8.3.2). A nonconformity found after
   delivery (8.3.3) records the action taken, such as an advisory notice, and can open a CAPA.
6. CAPA (ISO 13485 8.5.2, 8.5.3). qms.capa with kind corrective or preventive, linked to nonconformities
   and complaints. States: open -> investigating -> action_planned -> implemented -> effectiveness_checked
   -> closed, [action-only]. Each transition is an action that requires its content: root cause before
   action_planned, planned actions and the check that they do not harm safety or regulatory compliance
   before implemented, an effectiveness review before effectiveness_checked; closing needs a signature.
7. Complaints (ISO 13485 8.2.2, 8.2.3; EU MDR Article 87; 21 CFR Part 803). qms.complaint: the
   complainant (core.party), received_at, description, the lots concerned, the UDI, the investigation or a
   justification for not investigating, a CAPA link, and a reporting decision (not_reportable or
   reportable to which authority) with a deadline computed from company settings in core.company.settings
   (keys declared in core.setting_definition), seeded with the MDR Article 87 periods of 15, 10 and 2 days.
   It cannot be closed without a reporting decision. A core.job lists complaints whose reporting deadline
   is within two days and emits qms.complaint.deadline_near. Read-only action qms.lot_consignees(lot_id)
   returns every customer, with address, delivery and date, that received the lot or a device made from it
   (inventory.movement_line, inventory.movement.sales_order_line_id, sales.sales_order.party_id).
8. Approved suppliers (ISO 13485 7.4.1). qms.controlled_item marks the variants (or product categories)
   whose supplier must be approved, with a risk class. qms.approved_supplier: supplier (core.party), scope
   (item or category), status approved | conditional | suspended | disqualified, evaluation date, criteria
   and result, next re-evaluation date. A hook on purchasing.purchase_order.confirmed refuses the
   confirmation when a purchasing.purchase_order_line has a controlled variant and the order's party is not
   approved (or conditional) for it, or its re-evaluation date has passed, naming the line and the supplier.
9. Document control (ISO 13485 4.2.4). qms.document (code, title, kind) and qms.document_revision (revision,
   change description, the content as a core.attachment, its sha256). States: draft -> in_review ->
   approved -> effective -> obsolete, [action-only]. Approval signs the revision with the attachment's
   sha256 in the hashed content, by a role other than the author. A partial unique index allows one
   effective revision per document; making a revision effective makes the previous one obsolete.
   Read-only action qms.document_current(code) returns the effective revision.
10. Retention (ISO 13485 4.2.4, 4.2.5). QMS records reference SORlean rows (lots, production orders,
   parties) with foreign keys that never cascade, so core.purge_trash leaves those rows in place. A trigger
   on the add-on's own tables refuses deleting a record inside its retention period: the device lifetime
   set per variant, never less than two years after release; obsolete documents are kept as long.

DELIVERABLES
- addons/qms/migrations/0001_qms.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the constraint, trigger, hook, policy or action that enforces it -> the test
  that proves it.
- tests in addons/qms/tests/qms.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as
  the API role: a lot without an approved record cannot ship; a lot with an open nonconformity cannot ship;
  an operator cannot approve their own batch; an agent cannot sign; a CAPA cannot close without an
  effectiveness review; a complaint cannot close without a reporting decision; a purchase order for a
  controlled component from an unapproved supplier is refused; a document has one effective revision;
  qms.lot_consignees finds the customer of a device built from a component lot.
- addons/qms/README.md: install, the roles to grant, the settings, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/qms/tests/qms.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **Software validation.** ISO 13485 4.1.6 and 21 CFR 820 expect you to validate software used in the quality system, for its intended use and in proportion to risk. The tests and the traceability matrix are inputs to that validation, not a replacement for it.
- **Design and development controls** (ISO 13485 7.3), risk management under ISO 14971, the technical documentation required by the MDR, and clinical evaluation. None of these are in scope.
- **Submitting UDI data and reports.** The extension stores UDI data and tracks reporting deadlines. It does not submit anything to EUDAMED, the FDA's GUDID, or the vigilance and MDR reporting systems.
- **Label printing.** The extension produces the UDI string. Printing the label (AIDC and human-readable form) is a separate task.
- **Management review, internal audit and training records.** These stay in your QMS procedures.
- **Legal advice.** This page explains the standard and the regulations in plain language. Your quality and regulatory team decides what applies to your devices.

## After you run it

1. Read the traceability matrix at the top of `addons/qms/migrations/0001_qms.sql`. Every requirement should name its control and its test.
2. Grant `qms_release` to the people who approve batch records and concessions, and make sure each of them has enrolled a TOTP factor (the add-on's enrolment action, or GMP's when it is installed).
3. Mark your controlled components and enter your approved supplier list, with re-evaluation dates. Confirm a purchase order to an unapproved supplier and check that it is refused.
4. Set the device lifetime for each device variant and check the reporting deadlines in the company settings with your regulatory team.
5. Log a test complaint against a lot, run `qms.lot_consignees` on it, and time how long it takes to find every consignee.

## Related extensions

- [GMP and 21 CFR Part 11](/docs/ext-gmp-part11), for lot release and the electronic signature this extension reuses when it is installed.
- [Food traceability](/docs/ext-food-traceability), for one-step-back and one-step-forward tracing and lot holds.
- [ISO 27001](/docs/ext-iso27001), for the information security controls around the system that holds your quality records.
- [All extension prompts](/docs/extensions)
