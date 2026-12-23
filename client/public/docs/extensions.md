# Extension prompts: compliance frameworks for SORlean

An extension prompt turns a compliance framework into rules that your SORlean database enforces. Each one is a page that explains the framework in plain language, maps its requirements onto SORlean's mechanisms, and ends with a prompt you give to a coding agent such as Claude Code or Codex. The agent builds the extension as an add-on with its own tests and a traceability matrix. From then on the database applies the rules to everyone who connects: the web client, the API, your scripts and your AI agents.

SORlean is a starting point, not a fixed product. You adapt it to your regulatory environment one extension at a time.

> [!WARNING]
> These pages explain regulations in plain language. They are not legal advice. Compliance still needs formal validation, written procedures, trained people and human oversight. What an extension gives you is the technical controls, enforced in one place and tested, with the evidence an auditor will ask for.

## The extensions

### Quality and product safety

- [GMP and 21 CFR Part 11](/docs/ext-gmp-part11): lots quarantined until QA releases them with an electronic signature, a tamper-evident audit trail, and recall tracing.
- [ISO 13485](/docs/ext-iso13485): the medical-device quality system, with UDI, device history records, nonconformance, CAPA, complaints and approved suppliers.
- [Food traceability and HACCP](/docs/ext-food-traceability): one step back and one step forward under EU 178/2002, critical control points, holds and recalls.

### Data, security and AI

- [GDPR](/docs/ext-gdpr): a record of processing, consent, retention, subject access, erasure and a breach register.
- [NIS2](/docs/ext-nis2): an incident register with the 24-hour, 72-hour and one-month deadlines, risk measures, suppliers and access reviews.
- [ISO 27001](/docs/ext-iso27001): a Statement of Applicability, asset inventory, access reviews, logging and records protection.
- [EU AI Act logging](/docs/ext-ai-act): every agent action and model call logged, kept, and gated by human oversight where you choose.

### Finance

- [SOX internal controls](/docs/ext-sox): segregation of duties, approval thresholds, a signed period close and control evidence.
- [IFRS 15 revenue recognition](/docs/ext-ifrs15): contracts, performance obligations, allocation, recognition schedules and disclosures.

### E-invoicing

- [Peppol e-invoicing](/docs/ext-peppol): send and receive through a certified access point, with supplier invoices drafted as bills. Includes the access point we suggest and how to connect it.

## How to run one

1. **Check the base prompt is in place.** `AGENTS.md` at the root of your SORlean repository (imported by `CLAUDE.md`) holds [the base prompt](/docs/agent-prompts#the-base-prompt), so the agent knows the project's rules; a fork keeps it.
2. **Copy the extension prompt.** Open the extension's page, then copy its prompt or download it as a file.
3. **Run it with your agent.** In your repository, run `claude "$(cat ~/Downloads/<extension>.md)"` for Claude Code or `codex "$(cat ~/Downloads/<extension>.md)"` for Codex. You can also paste the prompt into a session.
4. **Review the result.** Read the traceability matrix at the top of the add-on's migration, run the tests, and try the refusals yourself. Then run the [review prompt](/docs/agent-prompts) in a fresh session before you merge.

## How extensions are built

Every extension is a SORlean [add-on with its own schema](/docs/extending#add-ons-with-their-own-schema): a folder `addons/<name>/` with versioned migrations, tests and a README. It changes nothing in SORlean itself:

- **Its own schema.** Its tables and actions live in `gmp`, `qms`, `food`, `gdpr`, `nis2`, `isms`, `aiact`, `sox`, `ifrs15` or `peppol`.
- **Hooks, not edits.** It reacts to SORlean's events through rows in `core.hook`. A hook that raises refuses the action and rolls it back, which is how a quarantined lot is kept from shipping.
- **Its own route.** SORlean's generated API covers SORlean's own schemas, so each extension serves its actions from its `addon.py`, at `POST /<name>/actions/<action>`, with the caller's key and permissions.
- **Upgrades keep working.** SORlean's upgrade compares its schema with a fresh install, and an add-on never alters what it compares.
- **Extensions compose.** Before it creates anything, an extension checks `public.sorlean_addon_migration` for its siblings and reuses their objects. For example, ISO 13485 reuses the GMP electronic signature, and ISO 27001 reuses the NIS2 access review.

Because each extension is a migration with tests, it is versioned, reviewable and repeatable like any other code. Install it on a test copy, prove it, then install it in production.

## The prompt library

Beyond compliance, [the prompt library](/prompts) on the pages for companies holds ready-made prompts for the requests companies make most: a column, a rule, a document state, a new entity, a report, an integration, a country pack. Each follows the conventions of [Extending SORlean](/docs/extending) and asks the agent for a plan, tests, the contract and the docs.

## Write your own extension

Your framework isn't listed? Write the prompt yourself, or ask your agent to draft one from this template. A good extension page has these sections, in this order:

1. **A scope paragraph:** who the extension is for and which clauses it covers.
2. **What the framework requires:** the requirements in plain language, each with its clause reference.
3. **How SORlean enforces it:** a table of requirement, mechanism and the SORlean objects it reuses.
4. **The extension prompt:** a prompt built on the skeleton below.
5. **What it does not cover:** validation, procedures, training and legal sign-off.
6. **After you run it:** what to check, and how to show an auditor the evidence.

The prompt skeleton:

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/<name>/ that makes this SORlean database compliant with <framework> for
<scope>.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "<name>": addons/<name>/migrations/0001_<name>.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/<name>/addon.py,
  addons/<name>/tests/<name>.sql and addons/<name>/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, qms, food, gdpr, nis2, isms, aiact, sox, ifrs15, peppol) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every <name> table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('<name>', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/<name>/addon.py with one
  route, POST /<name>/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only <name> functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a <name> table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into <name> whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. <Requirement> (<clause>). <What the database must do, and what it must refuse.>
2. ...

DELIVERABLES
- The migration, with a traceability matrix in its header comment: requirement -> control -> test.
- Tests in addons/<name>/tests/<name>.sql, written like tests/07_security.sql and run as the API role,
  proving every refusal.
- addons/<name>/README.md: install, roles, settings and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/<name>/tests/<name>.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

To publish an extension in these docs, add `client/public/docs/ext-<name>.md`, one entry to `client/public/docs/manifest.json` with the section `Extension prompts` and a `group`, and a line in the list at the top of this page. The landing page menu, search, the sitemap and the page's structured data all come from the manifest entry.
