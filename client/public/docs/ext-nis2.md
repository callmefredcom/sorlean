# NIS2 compliance in PostgreSQL

For essential and important entities under the NIS2 Directive (Directive (EU) 2022/2555) that run their operations on SORlean. This extension keeps an incident register whose state machine enforces the Article 23 reporting deadlines, a register of the Article 21 risk-management measures with owners, evidence and management body approval, a supplier risk register, and periodic access reviews over SORlean's users and roles. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

NIS2 is a directive: each Member State transposes it into national law, and the competent authority, the CSIRT, the reporting portal and some details differ by country. For DNS providers, TLD registries, cloud, data centre, content delivery, managed service and managed security service providers, trust service providers, online marketplaces, search engines and social networks, Commission Implementing Regulation (EU) 2024/2690 adds technical requirements for the Article 21 measures and defines when an incident counts as significant.

## What NIS2 requires

- **Management body accountability** (Art. 20): the management body approves the cybersecurity risk-management measures, oversees their implementation, can be held liable for breaches of Article 21, and follows training.
- **Risk-management measures** (Art. 21(1), 21(2)(a) to (j)): risk analysis and security policies, incident handling, business continuity and backups, supply chain security, secure acquisition and development with vulnerability handling, assessment of effectiveness, cyber hygiene and training, cryptography, human resources security with access control and asset management, and multi-factor authentication.
- **Supply chain security** (Art. 21(2)(d), 21(3)): security in relationships with direct suppliers and service providers, taking into account each supplier's vulnerabilities and practices.
- **Access control** (Art. 21(2)(i)) and **multi-factor authentication** (Art. 21(2)(j)).
- **Incident reporting** (Art. 23): for a significant incident (Art. 23(3)), an early warning without undue delay and within 24 hours of becoming aware (Art. 23(4)(a)), an incident notification within 72 hours (Art. 23(4)(b)), intermediate reports on request (Art. 23(4)(c)), and a final report within one month of the incident notification (Art. 23(4)(d)), or a progress report then a final report within one month of handling it when the incident is still ongoing (Art. 23(4)(e)).

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Management body approval | `nis2.measure_approval` records who approved which version of the measures, and when; a measure without a current approval shows as unapproved | `core.app_user`, `core.party`, `core.workflow` approval steps |
| Risk-management measures | `nis2.measure` per Art. 21(2) point with owner, status, next review and evidence attachments | `core.attachment`, `core.app_user` |
| Supply chain security | `nis2.supplier_risk` per supplier party, with criticality, assessment and review date | `core.party` (`is_supplier`), `purchasing.purchase_order`, the event `purchasing.purchase_order.confirmed` |
| Access control | `nis2.access_review` snapshots every user's roles and grants; a reviewer keeps or revokes each line, and revocations run through SORlean's own action | `core.user_role`, `core.role_grant`, `core.field_permission`, `core.user_set_roles`, `core.user_set_active` |
| Multi-factor authentication | a view of internal users without a `totp` or `passkey` credential | `core.credential`, `core.app_user` |
| Incident deadlines | `nis2.incident` with a state machine; `became_aware_at` generates the 24-hour, 72-hour and one-month due times; a job emits events before each one | `core.job`, `core.emit`, `core.notification_rule` |
| Security event monitoring | views over sign-ins, user and role changes, and changes to audited security tables; a job snapshots unaudited configuration tables and reports differences | `core.audit_log`, `core.event` (`core.user.roles_changed`, `core.user.deactivated`), `core.role_grant`, `core.hook`, `core.job`, `core.setting` |

:::flow A significant incident
- event | Incident detected | logged in nis2.incident
-> classified significant
- state | Aware | clock starts at became_aware_at
-> within 24 hours
- action | Early warning | sent to the CSIRT or authority
-> within 72 hours
- action | Incident notification | severity, impact, indicators
-> within one month
- action | Final report | root cause, mitigation, cross-border impact
- state | Closed | lessons learned linked to measures
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/nis2/ that supports this organisation's obligations under the NIS2 Directive
(Directive (EU) 2022/2555) Articles 20, 21 and 23: measures and their approval, supplier risk, access
reviews, security monitoring and incident reporting deadlines.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "nis2": addons/nis2/migrations/0001_nis2.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/nis2/addon.py,
  addons/nis2/tests/nis2.sql and addons/nis2/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (qms, food, isms, gmp, aiact, sox, gdpr, ifrs15) and reuse their objects (for example isms's asset
  inventory or access review, gdpr's breach register) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every nis2 table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('nis2', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/nis2/addon.py with one
  route, POST /nis2/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only nis2 functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a nis2 table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into nis2 whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Measures register (Art. 21(2)). nis2.measure(code, article_point 'a'..'j', title, description, owner_id,
   status draft|implemented|needs_review, implemented_on, next_review_on, effectiveness_note). Seed one
   measure per Art. 21(2) point (a) to (j), status draft. Evidence is core.attachment rows on the measure. A
   core.job emits nis2.measure.review_due when next_review_on is near.
2. Management body approval (Art. 20). nis2.measure_approval(measure_set_version, approved_by, approved_at,
   minutes_ref). Only users holding a new role nis2_management may approve, through
   nis2.measures_approve(minutes_ref); the action stores a hash of the measures as approved. Any later
   change to a measure marks the approval stale, and the view nis2.measure_status shows it. Agents
   (core.app_user.kind = 'agent') can never approve.
3. Supplier risk (Art. 21(2)(d), 21(3)). nis2.supplier_risk(party_id references core.party, service,
   criticality low|medium|high|critical, has_access_to_systems, assessment, assessed_on, next_review_on,
   contract_clauses). A hook on purchasing.purchase_order.confirmed refuses an order to a supplier marked
   critical whose assessment is missing or past next_review_on, with a hint naming the review to do.
4. Access review (Art. 21(2)(i)). nis2.access_review(started_at, reviewer_id, closed_at) and
   nis2.access_review_line(review_id, user_id, kind, active, roles, grants, field_restrictions,
   last_login_at, decision keep|revoke|change, note). nis2.access_review_start() snapshots every user of the
   company from core.app_user, core.user_role, core.role_grant and core.field_permission.
   nis2.access_review_decide(line_id, decision, note) records the decision;
   nis2.access_review_close(review_id) refuses while lines are undecided, then applies revocations through
   core.user_set_roles or core.user_set_active inside core.trust_begin()/core.trust_end(). A reviewer cannot
   decide their own line. A core.job emits nis2.access_review.due every quarter (period is a company
   setting). Flag users with kind = 'agent' whose API key in core.credential has no scope.
5. Multi-factor authentication (Art. 21(2)(j)). View nis2.users_without_mfa: active internal users with no
   core.credential of kind totp or passkey.
6. Security event monitoring. Views over existing logs, without altering them: nis2.security_event unions
   core.event rows with topics core.user.invited, core.user.roles_changed, core.user.deactivated and
   core.user.reactivated, core.audit_log entries on core.app_user and core.company, and sign-ins recorded by
   addons/nis2/addon.py (its event(kind, actor, ok, detail) callback receives kind 'signin'; write them to
   nis2.signin; it fires for successful sign-ins that open a session, not for failed attempts or bare API
   key requests, so say so in the README). core.role_grant, core.field_permission, core.hook, core.job and
   core.setting are not audited: a core.job snapshots them every hour into nis2.config_snapshot and records
   each difference in nis2.config_change. Do not add triggers to those tables.
7. Incident register and deadlines (Art. 23). nis2.incident(detected_at, became_aware_at, summary,
   is_significant, significance_reason, suspected_malicious, cross_border, affected_services, severity,
   impact, indicators_of_compromise, root_cause, mitigation, state). Generated columns: early_warning_due =
   became_aware_at + 24h, notification_due = became_aware_at + 72h. final_report_due = notification_sent_at
   + 1 month, set when the notification is recorded. States: open -> assessed -> early_warning_sent ->
   notified -> final_reported -> closed, with progress_reported for an incident still ongoing at the final
   report deadline; not_significant closes an assessed incident without reporting. Each transition is an
   action that records the sent time and a reference from the authority's portal, and refuses to skip a
   step: an incident notification cannot be recorded before the early warning, and the final report needs
   root cause and mitigation. The state column is [action-only].
8. Deadline alerts. A core.job every 15 minutes emits nis2.incident.deadline_near (at a company-set lead
   time before each due time) and nis2.incident.overdue once a due time passes without the matching state.
   Seed core.notification_rule rows so holders of a new role nis2_officer are notified of nis2.incident.%. A
   late report needs a delay_reason.
9. Link to personal data. If gdpr is installed, an incident involving personal data links to its
   gdpr.breach; otherwise keep a personal_data_involved flag.

DELIVERABLES
- addons/nis2/migrations/0001_nis2.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the table, constraint, hook, job or action that enforces it -> the test that proves it.
- tests in addons/nis2/tests/nis2.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as the
  API role: the three due times are computed from became_aware_at; a notification cannot be recorded before
  the early warning; the job emits deadline_near and overdue at the right times (move the clock with
  explicit timestamps); an agent cannot approve the measures; a measure change makes the approval stale; a
  reviewer cannot decide their own line; closing a review revokes a role through core.user_set_roles; an
  order to a critical, unassessed supplier is refused; a change to core.role_grant appears in
  nis2.config_change after the snapshot job runs.
- addons/nis2/README.md: install, the roles to grant, the settings, the national authority fields to fill
  in, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/nis2/tests/nis2.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **Whether NIS2 applies to you.** Sector, size and national designation decide that (Art. 2, Art. 3). Check your country's transposition law and register with the authority where it requires it.
- **The reporting itself.** The extension tracks deadlines and what you sent; the early warning and reports go through your CSIRT's or authority's own channel.
- **Your network, endpoints and other systems.** Firewalls, patching, backups, encryption at rest and business continuity of everything around SORlean are measures you record in the register, not measures this add-on performs.
- **Sign-in controls.** Password rules, session lifetime and network-level access belong to your deployment and identity provider; the extension only reports users without a second factor.
- **Legal advice.** This page explains the directive in plain language. National law and your security team decide what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/nis2/migrations/0001_nis2.sql`.
2. Fill in the ten measures with their owners and evidence, then have the management body approve them with `nis2.measures_approve`. Keep the minutes reference.
3. Grant `nis2_officer` and `nis2_management`, and set the alert lead time and the access review period.
4. Run a first access review and close it. Then record a test incident with `became_aware_at` set 23 hours ago and check that the deadline alert arrives.

## Related extensions

- [ISO 27001](/docs/ext-iso27001), whose controls overlap most of Article 21. It reuses this extension's access review.
- [GDPR](/docs/ext-gdpr), when an incident is also a personal-data breach with its own 72-hour notice.
- [EU AI Act logging](/docs/ext-ai-act), for oversight of the AI agents that hold API keys.
- [All extension prompts](/docs/extensions)
