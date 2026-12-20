# EU AI Act logging and human oversight in PostgreSQL

For businesses that let AI agents and SORlean's AI assistant work in their ERP, under the EU AI Act (Regulation (EU) 2024/1689). This extension logs every change an agent makes and every language-model call, keeps those logs for at least six months, makes configured agent actions wait for a human's approval, gives overseers a report and a way to stop an agent, and marks records that agents created. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

Most ERP use of AI is not high-risk. The AI Act's logging and oversight duties for high-risk systems (Articles 12, 14, 19 and 26) apply to the uses listed in Annex III, such as recruitment and decisions on promotion, termination, task allocation or performance evaluation of workers (Annex III, point 4), and to AI in products covered by Annex I. An agent that drafts quotations or reconciles bank lines is usually outside that list. This extension applies the high-risk discipline anyway, as good practice, and is set up to hold the Annex III cases that do occur in an ERP, for example an agent working in the HR module. Following the Digital Omnibus on AI (Regulation (EU) 2026/1744), the Annex III high-risk obligations apply from 2 December 2027; the Article 50 transparency obligations apply from 2 August 2026.

## What the AI Act requires

- **Record-keeping** (Art. 12): a high-risk AI system technically allows the automatic recording of events (logs) over its lifetime, so that situations presenting a risk can be identified and its operation monitored. This is built in by the provider.
- **Log retention by providers** (Art. 19(1)): providers keep the logs under their control for a period appropriate to the intended purpose, at least six months.
- **Log retention by deployers** (Art. 26(6)): deployers keep the logs generated automatically by the system, to the extent the logs are under their control, for at least six months, unless other Union or national law, in particular on personal data, provides otherwise.
- **Human oversight** (Art. 14): natural persons can understand the system's output, stay aware of automation bias, decide not to use it or override it (Art. 14(4)(d)), and intervene or interrupt it (Art. 14(4)(e)).
- **Deployer obligations** (Art. 26): use the system according to its instructions (Art. 26(1)), assign oversight to people with the competence, training and authority to do it (Art. 26(2)), monitor its operation (Art. 26(5)), inform workers' representatives and affected workers before using a high-risk system at work (Art. 26(7)), and inform people subject to decisions it assists (Art. 26(11)).
- **Transparency** (Art. 50): people are told when they interact with an AI system (Art. 50(1)), and AI-generated content is marked or disclosed in the cases Article 50 lists.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Record of agent activity | a job copies every change and event made by an agent user into `aiact.agent_log`, grouped by transaction | `core.audit_log` and `core.event` (`user_id`, `txid`, `cause`), `core.app_user.kind = 'agent'` |
| Record of model calls | `aiact.llm_log` keeps each call's user, feature, provider, model, tokens, latency, outcome and cost | `core.llm_call`, the gateway's `ai` add-on event |
| Retention of at least six months | the add-on's own logs, with a retention setting that cannot go below 183 days and a delete guard; an alert when SORlean's own purge is shorter | `core.purge_activity`, `activity_retention_days`, `core.setting`, `core.job` |
| Human oversight gate | a hook on each configured event refuses an agent's action until a human has approved that exact record | `core.hook`, `core.fail`, `core.emit`, for example `hr.applicant.hired` |
| Interrupt | an overseer suspends an agent user in one action | `core.user_set_active` |
| Oversight report | a read-only action summarising agent activity, refusals, approvals and model calls | the add-on's logs |
| Transparency | a view and an action that say which records an agent created or changed | `core._base` (`created_by`, `updated_by`), `core.audit_log` |

:::flow An agent action under oversight
- event | Agent calls the action | for example hr.applicant_hire
-> hook on hr.applicant.hired
- decision | Approved? | no approval for this record
-> refused: human_approval_required
- action | Approval requested | aiact.approval_request
- person | Overseer decides | approves or rejects with a reason
-> approved
- action | Agent retries | the hook consumes the approval
- state | Done | logged with the approver
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema" and "Private add-ons", client/public/docs/security.md ("AI agents are
users"), client/public/docs/assistant.md, and the example examples/addons/order_approval/.

TASK
Build the add-on addons/aiact/ that applies the EU AI Act (Regulation (EU) 2024/1689) logging, retention,
human oversight and transparency discipline (Articles 12, 14, 19, 26(6), 50) to the AI agents
(core.app_user.kind = 'agent') and the AI assistant working in this SORlean database.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "aiact": addons/aiact/migrations/0001_aiact.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/aiact/addon.py,
  addons/aiact/tests/aiact.sql and addons/aiact/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (qms, food, isms, nis2, gmp, sox, gdpr, ifrs15) and reuse their objects (for example isms's activity
  views or gdpr's data register) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every aiact table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('aiact', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/aiact/addon.py with one
  route, POST /aiact/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only aiact functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a aiact table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into aiact whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

FACTS TO DESIGN AROUND (check them in sql/00_core.sql and sql/16_llm.sql before you rely on them)
- core.audit_log (user_id, entity, entity_id, operation, changes, company_id, txid, cause) and core.event
  (topic, entity, entity_id, user_id, payload, txid, cause) record writes only; reads are not logged.
- core.llm_call records user_id, company_id, feature, provider, model, input_tokens, output_tokens,
  latency_ms, status, error_code and cost. It holds no prompt or output text and no txid: the gateway
  writes it through core.llm_log after the request's transaction ends.
- core.purge_activity deletes audit entries and events older than the activity_retention_days setting.
- Hooks run only where SORlean emits an event. hr.applicant_hire emits hr.applicant.hired;
  hr.applicant_refuse emits none.

REQUIREMENTS
1. Agent activity log (Art. 12, 26(5)). aiact.agent_log(at, user_id, company_id, txid, cause, entity,
   entity_id, operation, changes, topic, payload) filled by a core.job every minute from core.audit_log and
   core.event rows whose user is an agent, using an id watermark per source so nothing is copied twice or
   missed. The view aiact.agent_transaction groups it by txid: one row per agent action with every record it
   touched. Reads by agents are not in SORlean's logs: if addon.py's route(req, parts) can record the
   method, path and time of agent requests without consuming the request (return None), and resolve the key
   with core.authenticate without storing it, do so in aiact.agent_request; otherwise record reads as a gap
   in the README.
2. Model call log (Art. 12). aiact.llm_log copies every core.llm_call row (id watermark) with the user's
   kind. Link each call to the agent transactions of the same user within the same minute as a probable
   link, labelled as such: there is no txid to join on. SORlean does not keep prompts or outputs. If
   addon.py can read the body of POST /assistant/<feature> requests without consuming it, store the question
   in aiact.llm_input; never store API keys. State plainly in the README what text is and is not captured.
3. Retention (Art. 19(1), 26(6)). aiact.retention(company_id, keep_days check (keep_days >= 183)). A trigger
   on the add-on's log tables refuses deletes of rows younger than keep_days; a daily core.job removes older
   rows. A job emits aiact.retention.sorlean_purge_shorter when activity_retention_days is set and below
   keep_days, since the source entries then disappear before the add-on's copy does.
4. Human oversight gate (Art. 14, 26(2)). aiact.gated_topic(company_id, topic, reason) lists event topics
   whose actions need a human's approval when the caller is an agent; seed hr.applicant.hired. Adding a
   gated topic inserts the matching core.hook row with handler aiact.oversight_check. The hook refuses with
   core.fail('human_approval_required', ..., hint naming POST /aiact/actions/approval_request) unless an
   approved, unused aiact.approval exists for that topic, entity and entity_id. The refusal rolls back the
   whole transaction, so the hook cannot create the request itself: the agent calls
   aiact.approval_request(topic, entity, entity_id, rationale), which creates a pending row and emits
   aiact.approval.requested; a holder of a new role aiact_overseer (never an agent, never the requester)
   calls aiact.approval_decide(approval_id, decision, reason); the agent retries and the hook marks the
   approval used. Seed a core.notification_rule for aiact_overseer on aiact.approval.%.
5. Actions without an event. For HR decisions that emit no event (hr.applicant_refuse), the gate cannot
   hook: document that agents must not hold write grants on the hr domain, and provide
   aiact.proposal(action, args, rationale) plus aiact.proposal_execute(proposal_id), by which an overseer
   runs the proposed SORlean action under their own rights. Restrict executable actions to an allow-list of
   @action functions; build the call with format('%I.%I') and typed arguments, never by concatenating text.
6. Interrupt (Art. 14(4)(e)). aiact.agent_suspend(user_id, reason) and aiact.agent_resume(user_id) call
   core.user_set_active inside core.trust_begin()/core.trust_end(), refuse non-agent users, require
   aiact_overseer, and are logged.
7. Oversight report (Art. 26(5)). Read-only action aiact.oversight_report(company_id, from, to): agent
   actions by agent and topic, approvals requested, approved, rejected and the median time to decide (a
   refused action rolls back and leaves no row, so approval requests are the trace of gate refusals),
   suspensions, model calls by feature, model and status, and the oldest log row kept (proof of retention).
8. Transparency (Art. 50). View aiact.agent_record: every record created or last changed by an agent, from
   core.audit_log insert and update entries and the created_by and updated_by columns of SORlean tables.
   Read-only action aiact.record_provenance(entity, entity_id) returns who created and changed it, human or
   agent, with the approvals involved. Optionally declare a core.custom_field 'ai_generated' (boolean) on
   chosen entities so screens show it, filled by the activity job.

DELIVERABLES
- addons/aiact/migrations/0001_aiact.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the table, trigger, hook, job or action that enforces it -> the test that proves it.
- tests in addons/aiact/tests/aiact.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as the
  API role: an agent's order confirmation appears in aiact.agent_log with its txid; an agent cannot hire
  an applicant without approval, can after an overseer approves, and cannot reuse the approval; an agent
  cannot approve its own request; a log row younger than keep_days cannot be deleted; keep_days below 183 is
  refused; a suspended agent is inactive; aiact.record_provenance names the agent that created a record.
- addons/aiact/README.md: install, the roles to grant, the settings, the gated topics, what is and is not
  captured, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/aiact/tests/aiact.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **Classifying your use.** Whether an agent's job falls under Annex III, and whether you are a provider or a deployer of it, is a legal assessment. A business that builds its own agent to screen applicants may be the provider of a high-risk system, with obligations (risk management, technical documentation, conformity assessment) far beyond logging.
- **The model provider's duties.** Obligations of general-purpose AI model providers (Chapter V) belong to them, not to you or this extension.
- **Prompt and output text.** SORlean logs what agents changed and which model calls were made, not the full text the model saw or wrote. Your agent's own runtime keeps those transcripts, if you need them.
- **Informing people.** Telling workers' representatives and affected workers (Art. 26(7)), and people subject to AI-assisted decisions (Art. 26(11)), happens outside the system. Personal data in the logs remains subject to GDPR.
- **Legal advice.** This page explains the regulation in plain language. Your legal team decides what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/aiact/migrations/0001_aiact.sql`, and the README's list of what is and is not captured.
2. Give each agent its own `app_user` of kind `agent` with narrow roles, and keep agents off write grants in the `hr` domain.
3. Grant `aiact_overseer` to people with the authority to say no, and add the event topics that need their approval.
4. Ask an agent to hire a demo applicant. It should be refused, request approval, and succeed only after an overseer approves. Then run `aiact.oversight_report` for the day.

## Related extensions

- [GDPR](/docs/ext-gdpr), since agent logs and approvals contain personal data.
- [ISO 27001](/docs/ext-iso27001), for logging and privileged access across all users, not only agents.
- [NIS2](/docs/ext-nis2), for access reviews that include agent users and their API keys.
- [All extension prompts](/docs/extensions)
