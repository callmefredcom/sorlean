# What's new

Every feature lands here as it ships, newest first. Each entry links to the page that documents it.

## 1 January 2027 — SORlean for beginners

- **The ideas in plain words.** [SORlean for beginners](/docs/for-beginners) explains schema-first and headless, roles and grants, row-level security, states and actions without assuming any of the vocabulary, follows one click from the screen to the audit log, and answers the questions newcomers ask.
- **A block to hand to an agent.** The page ends with the same material as one JSON block with a **Copy** button: the concepts, the security checks in order, the states of a sales order and the rules an agent should follow.
- **Questions and answers as structured data.** A Help Docs page with a `:::faq` block now carries `FAQPage` data beside its `TechArticle`, as the pages for companies do.

## 1 January 2027 — an add-on ships its own front end

- **A front end in the add-on.** Static files in `addons/<name>/public/` are served at `/heads/<name>/`, same origin as the API and under the same content security policy, and `GET /heads/index.json` lists them. The rules stay in the add-on's SQL; the page is one more head. See [A front end of its own](/docs/extending#a-front-end-of-its-own).
- **Several add-ons from one repository.** `SORLEAN_ADDONS=owner/repo` installs each folder of the repository's `addons/`, so a client's own repository deploys as it is laid out.
- **Examples that answer for real.** On a demo, an add-on brings its sample company (`demo.sql`) and its seats, and those seats rehearse actions with `Prefer: dry-run`: the rule runs, answers, and nothing is kept. The page at `/showcase` shows one card per front end served; the twelve on sorlean.com are in [sorlean-showcase](https://github.com/callmefredcom/sorlean-showcase).
- **The showcase on the landing page.** A section of the landing page opens the showcase, so a phone reaches it without the navigation, and [A front end of its own](/docs/extending#a-front-end-of-its-own) links the live examples and their source.
- The API contract moves to 0.9.0 with release 0.9.0; nothing breaks for a client written against 0.8.2 (`tools/contract_check.py --base v0.8.2`).

## 1 January 2027 — set up e-mail, step by step

- **A mail server for a mailing.** An outgoing SMTP server in `comms.mail_server` now sends the mailings that choose it. The record names the environment variable that holds its password (`secret_variable`, a `SORLEAN_SMTP_PASSWORD_<NAME>`), and the worker sends that password only to the host set in `SORLEAN_SMTP_HOST_<NAME>`. See [A mail server for a mailing](/docs/deploy#a-mail-server-for-a-mailing).
- **Deprecated:** `comms.mail_server.secret`. It was never used to send; passwords stay in the environment. It keeps accepting values until it is removed, after 31 July 2027.
- **Any SMTP server.** `SORLEAN_EMAIL_PROVIDER=smtp` with `SORLEAN_SMTP_HOST`, `SORLEAN_SMTP_USER` and `SORLEAN_SMTP_PASSWORD` sends every mail through the service you already use, over an encrypted connection with the certificate verified. See [Set up e-mail](/docs/deploy#set-up-e-mail).
- **A guide from provider account to first mail.** Verifying your sending domain, the key, the four variables, what to read when a mail does not arrive, and how a rule of your own queues mail. See [Set up e-mail](/docs/deploy#set-up-e-mail).
- The API contract moves to 0.8.2 with release 0.8.2, which brings SMTP and mail servers per mailing; nothing breaks for a client written against 0.8.1 (`tools/contract_check.py --base v0.8.1`). Release 0.8.1 carried the guide alone.

## 1 January 2027 — use only the domains you need

- **Domains switch on and off.** `core.domain` lists SORlean's business domains with what each covers and needs. A platform administrator switches off the ones the company has no use for: they close for everyone, screens, endpoints, actions and agents alike, and keep their data until they are switched on again. See [Use only the domains you need](/docs/modules#use-only-the-domains-you-need).
- **One call sets the list.** `POST /core/actions/domain_keep` keeps the codes given, adds the domains they need and switches off the rest; `domain_activate` and `domain_deactivate` switch one. The **Domains** screen does the same for administrators.
- **Chosen before the first start.** `SORLEAN_DOMAINS=sales,crm` sets the list with the first company, and the prompt on [Deploy with your agent](/deploy) has the agent ask what the business does and propose the domains to keep. `/capabilities.json` says what each domain covers and needs.
- `GET /me` names the domains switched off (`inactive_domains`), and the MCP server's `domains` tool leaves them out of its list.
- The API contract moves to 0.8.0 with release 0.8.0; nothing breaks for a client written against 0.7.2 (`tools/contract_check.py --base v0.7.2`).

## 31 December 2026 — tables of your own, secured like SORlean's

- **One call secures an add-on's schema.** `select core.apply_extension_conventions('<schema>')` at the end of an add-on's migration gives its tables what SORlean's own have: row-level security by company, audit, the trash, `[action-only]` guards, custom fields, indexes and grants. The schema's name is a permission domain: a role sees its rows once an administrator grants it read or write, and a new extension starts as the administrators' alone. See [Tables of your own, secured like SORlean's](/docs/extending#tables-of-your-own-secured-like-sorlean-s).
- **A secured extension is a domain.** Its tables are resources (`/workshop/jobs` with filters, create, change, trash and restore) and its actions are actions. A deployment generates its own contract at start, so `/openapi.json`, the web client's list and record screens and the [MCP tools](/docs/mcp) cover it; the contract in the repository stays SORlean's.
- **Who may use it, on the Custom screen.** Administrators give each role no access, read, or read and write per extension; each table opens as a list to create and change rows.
- A table without a company and without a parent row is refused until it is flagged `shared`, and a schema named like one of the gateway's paths is refused: the call says how to fix either.
- **Open a record from its row, on the Custom screen.** Click a table row, or focus it and press **Enter**, to go straight to its record; **Open** still shows the full list. Release 0.7.2; the contract's content is the same as 0.7.0.
- **Pick the record, on the Custom screen.** An action's argument that names one of the extension's records (`job_id`) is a searchable record picker in the action's form. Release 0.7.1; the contract's content is the same as 0.7.0.
- The API contract moves to 0.7.0 with release 0.7.0; nothing breaks for a client written against 0.6.0 (`tools/contract_check.py --base v0.6.0`).

## 31 December 2026 — a repository of your own, from the first deployment

- **The starter.** [sorlean-starter](https://github.com/callmefredcom/sorlean-starter) is a template repository for one company's SORlean: it names the release to run, holds the company's add-ons, and deploys to Railway from its own `Dockerfile`. A push is deployed once its tests have passed on GitHub, a migration that fails leaves the running version serving, and a daily workflow rehearses the upgrade when a new release is out. See [A repository of your own](/docs/deploy#a-repository-of-your-own).
- **Extensions, served by the gateway.** A schema an add-on keeps beside SORlean's own is listed at `GET /extensions` with its actions and tables, as the caller may use them; `POST /extensions/{extension}/actions/{name}` runs an action and `GET /extensions/{extension}/tables/{table}` reads a table under its row-level security. The MCP tools take an extension as a domain, and the web client shows a **Custom** screen with a form per action and the rows of each table. See [What the gateway serves for it](/docs/extending#what-the-gateway-serves-for-it).
- **A running installation moves onto its own repository.** An installation made from the one-click template keeps its database, variables, key and address while its service is pointed at a repository made from the starter. See [An installation that already runs](/docs/deploy#an-installation-that-already-runs).
- **The deploy prompt takes that route.** With a terminal, the prompt on [Deploy with your agent](/deploy) creates your private repository from the starter and deploys it, so the same agent can change your SORlean later, each change tested first. The browser route still gives a running SORlean in a few clicks.
- The API contract moves to 0.6.0 with release 0.6.0; nothing breaks for a client written against 0.5.0 (`tools/contract_check.py --base v0.5.0`).

## 30 December 2026 — the deploy steps, followed from an empty folder

- **Every command is named.** The prompt on [Deploy with your agent](/deploy) and the steps of [Deploy on Railway](/docs/deploy) include `npm install --no-save railway` (the package `.railway/railway.ts` imports) and `railway domain -s sorlean`, and the browser route asks for your go-ahead before the template deploys. Followed from an empty folder against a new Railway project, the steps end with the company created and its administrator signed in.
- **Docker Compose.** `compose.yaml` names the database its PostgreSQL service creates (`POSTGRES_DB`).

## 28 December 2026 — the design system, on one page

- **The web client's design system.** [sorlean.com/design-system](/design-system) shows every colour token in light and dark mode, the Inter type scale, corners, shadows and motion, the components (buttons, fields with inline errors, badges, cards, tabs, tables, stepper, empty states, toasts, modals) and the icon set, each with a copy button. The colours are read from the shipped stylesheet and each snippet from the preview beside it, so the page follows the client. **Copy for agents**, top right, puts the whole system on the clipboard as one Markdown document (rules, tokens with their light and dark values, the measured type scale, every component's code, the icon names) to paste into a coding agent. It also says what the client is made of: HTML, compiled Tailwind CSS and vanilla JavaScript, with no React, no framework and no bundler ([How it is built](/docs/architecture#the-generated-contract-and-the-generic-client)).

## 27 December 2026 — Insights: AI dashboards and automated reports

- **Keep what the assistant answers.** *Save* and *Pin to board* under every answer turn it into a saved question: its SQL, chart and parameters, never its rows. Every later run happens as whoever looks or receives, so one board shows each person the rows their roles allow. See [AI dashboards and automated reports](/docs/insights).
- **Verified questions and business definitions.** A person with admin level in every domain a question reads verifies it; changing its SQL clears the mark. Definitions ("revenue is …") and verified questions are handed to the assistant before it writes SQL (`core.insight_context`).
- **Boards with filters.** Cards in up to three columns, filters that feed the cards' `:name` parameters (dates accept `start_of_year`, `-30d` …), values checked by kind and bound, never pasted into the SQL.
- **Scheduled reports and alerts.** E-mail, Slack or Discord (incoming webhooks, stored write-only) or a to-do in *My work*, each run as its recipient by the worker; alerts tell once per crossing of a threshold.
- **Shared outside SORlean.** A public snapshot link (`/s/{token}`) or a live embed (`/embed/{token}`) run as a read-only agent with locked filters and framed only by named origins; every card must be verified. See [Embedded analytics](/docs/insights-embed).
- **On the demo.** Northwind holds definitions, five verified questions and a shared board, *Monday review*: open it as Maria, then as Sam ([Run the demo](/docs/demo)).
- **For agents.** The MCP server gains `ask`, `question_run` and `board_get` ([Connect an MCP client](/docs/mcp)). New tables `core.insight_*`, migration `0031`; tests in `tests/43_insights.sql` and the end-to-end suite.
- The API contract moves to 0.5.0 with release 0.5.0; nothing breaks for a client written against 0.4.0 (`tools/contract_check.py --base v0.4.0`).

## 24 December 2026 — an agent's first minute

- **The MCP server names itself.** `server/mcp.py` sends a `User-Agent` on every request, so a site behind Cloudflare, sorlean.com included, lets it through. Its `domains` tool reports a gateway that serves neither `/capabilities.json` nor the actions index, instead of an empty list.
- **The actions index names each action by its path.** `/openapi/actions.md` lists `sales/actions/order_confirm`: the path to POST, in the form `describe` accepts.
- **Ten actions say what they do in one line.** `core.notifications_since`, `core.workflow_check`, `catalog.find_code`, `catalog.product_labels`, `accounting.general_ledger`, `accounting.trial_balance`, `mfg.oee`, `mfg.shift_at`, `pos.price_preview` and `pos.till_catalog` open their comment with the sentence the contract publishes as their summary. Migration `0030`.
- **A remote MCP server, at `/mcp`.** Every SORlean serves the Model Context Protocol over Streamable HTTP, the same eleven tools as the local file, run in-process by the gateway under the caller's key. The public demo answers without a key as its read-only agent, so claude.ai, ChatGPT, Claude Code, Cursor, Codex or Gemini reach Northwind by adding `https://sorlean.com/mcp` and nothing else. Checked end to end, on a public demo and on a private installation, where a key is required.
- **A guide to the MCP server.** [Connect an MCP client](/docs/mcp): the configuration for Claude Code, Claude Desktop, Cursor, Codex and Gemini CLI, a demo key in two minutes, questions to ask with the tools each one reaches for, a company the agent may write to, and what each refusal means. Linked from the landing page, the agents page and the API page.
- **A key without a person.** [AI agents on SORlean](/docs/agents#connect) says where an agent gets a key on the public demo, that the shared companies are a showroom which refuses writes and dry runs alike, and how to provision a company of its own by API.

## 23 December 2026 — the health of a build

- **Seven more invariants.** `core.check_invariants()` now also catches a note, follower, activity, rating, attachment, tag or translation whose record is gone, a done or cancelled production order with an open movement, a work order still to do or time still running, a posted payroll run or a posted or paid expense without its posted entry, and a payroll entry that does not cost what its lines say ([Run it in production](/docs/operations#check-that-the-business-state-is-sound)).
- **A daily check that remembers.** The job `core.check_invariants` runs the invariants for every company each day and emits `core.invariants.violated` per company with broken ones, so a webhook hears of it; `ops_status` reports `invariant_violated` with what the last run found until a clean run, without the slower `with_invariants` call.
- **The security model under review.** `tools/privilege_check.py` records what a load grants in `migrations/privileges.json` (row-level security and the API role's privileges per table and column, every policy's expression, who may execute each function, the access rules, the roles' grants, the field permissions) and lists what a change widened; `./test.sh` runs it and the diff goes into the commit ([Upgrades](/docs/upgrades)).
- **The conventions, asserted.** A SQL suite checks that every table carries what `core.apply_conventions()` promises: a comment, row-level security with its four policies, the audit, touch, trash and entity triggers, an access rule, indexed cascading foreign keys, and that the API role executes nothing but the actions and the gateway's plumbing.
- **A push judged in a third of the time.** `./test.sh <db> <suites>` runs the suites named (`upgrade,browser`, say), and CI runs four such subsets at once instead of every suite in a row ([Architecture](/docs/architecture#tests)).
- **Actions with a name of their own.** An action's comment can end with `[label: …]`, as a column's can; the record's menu and the action dialog show it instead of the humanised function name. The e-invoice actions read *E-invoice (Peppol)*, *E-invoice (Factur-X)* and *Queue the e-invoice*. Migration `0029`. See [Extending](/docs/extending).
- The API contract moves to 0.4.0 with release 0.4.0; nothing breaks for a client written against 0.3.0 (`tools/contract_check.py --base v0.3.0`).

## 23 December 2026 — pages for the people who decide

- **A hub for companies.** [sorlean.com/for-companies](/for-companies) speaks to owners and managers of 20-to-50-person companies rather than to developers: [why own your system of record](/why), [what it costs](/cost) (the software is free; you pay for scoped implementation, iterations and maintenance, never more per year than a junior employee), guides to the questions owners ask, comparisons with the products and approaches they consider on documented facts, one page per kind of business shown on the demo, and [a contact form](/contact) that lands in the CRM and in your mailbox (`SORLEAN_CONTACT_TO`, see [Deploy](/docs/deploy)). The cornerstones exist in French and Dutch too (`/fr/...`, `/nl/...`, linked by hreflang): the hub index, why, cost, contact, six guides, the wholesale and professional-services pages and the Teamleader and Exact Online comparisons; `/fr` and `/nl` open the hub in that language. The pages are Markdown in `client/public/hub/` with their own manifest, prerendered like the docs with comparative figures drawn by the server, listed in the sitemap and `/llms.txt`, and checked by `tools/check_docs.py` and the end-to-end suite.
- **Hand the deployment to your agent.** Every public page ends with a card that gives Claude Code, Codex, Gemini CLI, Claude Duet, Dots, Muse, Grok Bot or Instinct one prompt to deploy SORlean on your own Railway account and tell you how to sign in as administrator; [/deploy](/deploy) has a page per agent. The prompt and the agents live in `client/public/hub/agents.json`.
- **Your installation is the product, not the brochure.** The landing page, the pages for companies, the prompt library, the contact form, the sitemap and `llms.txt` are sorlean.com's own and are served only with `SORLEAN_PUBLIC_SITE=1` (on by default with the public demo). A company's installation sends `/` to `/app/`, serves the Help Docs without the marketing card, and tells search engines to stay out. See [Deploy](/docs/deploy).
- **A prompt library.** [/prompts](/prompts) holds ready-made extension prompts for the requests companies make most, from a delivery window to a country pack, with an instant search, category chips and a copy button per card; the compliance extensions are in it too. The entries live in `client/public/hub/prompts.json`.
- **Customisation as prompts.** [Customising SORlean with extension prompts](/guides/extension-prompts) explains how a rule becomes a table, a column, an action and tests through a prompt, with six copyable prompts and a comparison with customisation projects before coding agents.
- **Your spreadsheets, loaded by your agent.** [Leaving spreadsheets](/guides/leaving-spreadsheets) shows how to hand a folder of sheets to a coding agent or a personal agent with one prompt: inspect first, map to SORlean's tables, dry-run, load with idempotency keys, reconcile.
- **The setup wizard provisions businesses that sell only services.** An agency or consultancy with no goods in its catalogue now gets its books like any other company: the sample foreign-currency invoice bills a service instead of stopping the setup at the accounting step. Migration `0027`.
- **Links that prefill the setup wizard.** `/app/setup?preset=wholesaler&description=...` starts the wizard with a business already described, so a page about wholesalers hands the reader a company of their own in one click.

## 23 December 2026 — every column described

- **The schema as readable pages.** [/docs/schema](/docs/schema) lists every domain; each domain page shows its tables with every field's type, allowed values, what sets it, what it references and what it means, and its actions with the states they apply to and the events they emit, all rendered from the generated contract and crawlable without JavaScript. Linked from [How it is built](/docs/architecture), [Using the API](/docs/api) and [AI agents on SORlean](/docs/agents), and listed in the sitemap and `/llms.txt`.
- **A description on every business column.** The 2,225 columns that had none now carry a comment written from the code that uses them: what the value means, its unit or currency, what each allowed value stands for, when NULL means something, and what keeps a derived value current. The API contract, the schema explorer and the per-domain specs publish them, so a client or an agent reads the real meaning instead of a description derived from the name. Where the schema declares a column nothing reads yet, the comment says so. Migration `0025`. See [Known limitations](/docs/limitations#schema-documentation).

## 23 December 2026 — built for agents to find, judge, install and use

- **Agent instructions at the root.** `AGENTS.md` holds the project's rules, what is generated, what a person approves first and the definition of done; `CLAUDE.md` imports it; the docs' base prompt is the same text, and `tools/check_docs.py` keeps them identical. See [Prompts for coding agents](/docs/agent-prompts).
- **A decision guide and one list of limitations.** [Is SORlean the right foundation?](/docs/choosing) says when it fits, when to choose something else and how the approaches compare; [Known limitations](/docs/limitations) is now the one place the boundary is written, and the README points there.
- **A page for runtime agents.** [AI agents on SORlean](/docs/agents): connecting with a scoped key, discovering one domain at a time, acting with idempotency and dry runs, trust boundaries, what the database enforces and what governance decides, the threats specific to agents, and the MCP server.
- **Dry runs.** `Prefer: dry-run` on a create, an update or an action runs it and rolls it back, answering as it would have; `Preference-Applied: dry-run` says so. See [Using the API](/docs/api#companies-idempotency-and-events).
- **An MCP server.** `server/mcp.py`, standard library only, turns Model Context Protocol tool calls (whoami, domains, describe, list, get, search, events, docs, create, update, action) into ordinary API requests with the agent's key. Unit-tested against a fake gateway.
- **Smaller, richer specs over HTTP.** `/openapi/domains/<domain>.json` (or `.yaml`) and `/openapi/actions.md` are served; each action now carries the events it emits (`x-emits`), each resource the grant level it needs (`x-access`) and its flags (`x-flags`), all generated from the database.
- **What is implemented, as a file.** `/capabilities.json` is written by `tools/gen_stats.py` from the measured schema, the contract, the packs, the requirements and the limitations page. `/llms.txt` says what SORlean is and is not and links every page's Markdown, the specs and the agent instructions; `/llms-full.txt` is every docs page in one file; prerendered pages give their headings the ids the browser does.
- **An install that explains itself.** `load.sh` checks the connection, the role's right to create roles, the server version and the five extensions, and names the fix. `Dockerfile` and `compose.yaml` run SORlean on any container platform or on one machine with the demo. See [Run and configure the demo](/docs/demo#with-docker) and [Deploy](/docs/deploy#any-container-platform).
- **Docs tested like code.** `tools/check_docs.py` (run by `./test.sh` and CI) fails on a broken link or anchor, a page missing from the manifest, an endpoint that is not in the contract, or a base prompt that drifted. Figures the landing page and the docs quoted by hand are now measured.
- **Implementation recipes.** [Nine requirements](/docs/recipes) turned into steps: onboarding workflow, supplier approval, order authorisation, customer pricing, attributes, a new business object, a role-specific app, an integration, a rule changed safely.
- `SECURITY.md` (private disclosure) and `CONTRIBUTING.md` at the repository root.

## 23 December 2026 — one test run, the client in a browser, supply routes

- **Deliveries attributed to their own order.** Confirming an order attributes its lines only to stock movements of that order; a line whose first supply rule buys or manufactures has none to attribute. Migration `0022`.
- **Each company has its own payment terms.** Provisioning (the setup wizard, the living company) finds or creates a payment term within the company it sets up, so a company's orders and party terms point at its own terms and a retired company is purged on its own. Migration `0023`.
- **Template codes per company.** A template's code names one template per company; a shared template, with no company, has it once for everyone. Sending by code takes the request's company's template before a shared one, and provisioning creates the company's own quotation and thank-you templates. Migration `0024`. See [Website and marketing](/docs/website-marketing).
- **Supply routes tested.** `tests/40_routes.sql` covers two-step deliveries (pick, then ship) and their cancellation, routes forced on an order line, stock-then-order, dropship purchases, make-to-order, the refusals (`no_rule`, `route_loop`) and who may see and write routes. Push rules and `dropship_party_id` remain on the roadmap (README).
- **The web client is tested in a browser.** `tests/browser.py` loads the demo and clicks through it in Playwright's Chromium as the demo users: company labels, the company switcher, edits that survive a reload, read-only screens. Any console error or failed response fails it. See [Extending](/docs/extending#add-tests).
- **One command runs every suite.** `./test.sh <db>` now runs the SQL suites, the unit tests, the API end to end, the upgrade, contention, the integration examples, the living company and the browser, and exits non-zero when any of them fails; `./test.sh <db> sql` is the quick loop. The same run happens on every push (`.github/workflows/test.yml`), followed by a check that the figures and the contract the repository quotes are the ones the run measured. See [Architecture](/docs/architecture#tests).

## 23 December 2026 — shared catalog and calendars

- **A company's own catalog and calendars.** New products, price lists, vendor prices, combo choice groups, work calendars, holidays and resources belong to the company that creates them. Those without a company are shared by every company and kept by platform administrators, with their variants, rules and working hours; on a single-company installation, the existing ones become the company's. Translations are written by whoever may change the row they translate. See [Security](/docs/security).
- **Every row belongs to its company.** Contacts, files, chatter, product categories and attributes, payment terms, templates, teams, departments, locations, carriers, lots, tasks and the other rows of a business belong to the company that creates them; shared ones are kept by platform administrators. A party's bank accounts are seen only by those who see the party. See [Security](/docs/security).
- **Screens for people who work in several companies.** Looking at all their companies, every card and list row says which company it belongs to; the company switcher stays available on every page; a sales user's product cards show stock on hand; a person always sees their own card. See [Security](/docs/security).
- **Sales managers keep the catalog.** The sales manager role writes products and price lists and reads the stock, as its description says. See [Users and access](/docs/users-access).
- **Stock valuation follows the stock.** While stock is valued, the cost of an average or FIFO product, a category's costing method and valuation, and a product's category change only through stock movements. See [Stock valuation](/docs/accounting#stock-valuation).

## 23 December 2026 — stronger controls across modules

- **Approvals by the right person.** Expenses, leave, overtime and leave allocations are approved by the employee's manager or HR, never by the requester; workflow approvals are never given by whoever started the request; agents do not approve vendor bills, and a bill's approval covers its vendor, currency and lines. See [Workflows](/docs/workflows) and [Vendor bill controls](/docs/accounting#vendor-bill-controls).
- **Records that stay as they were confirmed.** Posted entries, payments, SEPA batches, depreciation schedules, filed VAT returns, confirmed purchase and sales orders, paid POS tickets and stock balances change only through their actions. Bank lines reconcile only against entries that add up to them. See [Upgrade safely](/docs/upgrades).
- **Companies kept apart.** Administrators manage the users, keys and data of their own companies; data every company shares is managed by platform administrators. See [Security](/docs/security).
- **Files and webhooks.** Files are public only in a public slot; webhooks are delivered to the public address that was checked. See [Files](/docs/files).
- The API contract moves to 0.3.0: the fields above are now set by their actions (listed by `tools/contract_check.py`).

## 23 December 2026 — confirmed payee accounts

- **A corrected account stops the batch.** A SEPA batch freezes each payee's IBAN when it is made. If the account is then corrected, replaced or deleted, the export and `payment_batch_done` now refuse the batch with `bank_account_changed` instead of paying the old account from the frozen line: cancel it, have the corrected account confirmed and generate a new one. `core.check_invariants()` names any credit transfer on its way to an unconfirmed account (`batch_pays_unconfirmed`). See [Collections and payments](/docs/accounting-collections#sepa-payment-files).
- **Security fix: a second person confirms a vendor's bank account.** A credit transfer now pays only an account confirmed with `core.party_bank_account_trust`, by someone other than whoever entered or changed it, and never by an agent. Changing the account number, bank or party clears the confirmation, and bank accounts are now audited. `trusted` can no longer be written through the API (`PATCH /core/party_bank_accounts/{id}`); this break ships without a deprecation, as a security fix. After upgrading, review the accounts already marked trusted. See [SEPA payment files](/docs/accounting-collections#sepa-payment-files).

## 22 December 2026 — agents, history and stock journals

- **Agents and their principals.** An administrator names the member of staff who answers for an agent. Every change then records the agent, its principal at the time and the API key used. Posted journal entries say who posted them and, for an agent, its principal. See [AI agents are users](/docs/security#ai-agents-are-users).
- **Fixed: history showed restricted fields.** A field hidden from someone, such as an employee's hourly cost, could still be read in the *History* of a record they could see. The history now leaves out every field its reader may not see. See [The audit log](/docs/security#the-audit-log).
- **A stock journal per site.** Stock entries go to the warehouse's own journal, else the company's stock journal, else the miscellaneous journal as before. Sites stop waiting on each other for entry numbers: twice the stock postings per second at two sites, and an accountant's entry no longer waits behind a busy warehouse. See [Stock valuation](/docs/accounting#stock-valuation).

## 21 December 2026 — assets, VAT, IFRS books, leases, provisions and groups

- **Fixed assets.** Depreciation follows the fiscal year; assets can be paused and resumed, revalued or impaired, split, and sold on a customer invoice with VAT. See [Fixed assets](/docs/accounting-assets#pausing-revaluing-and-splitting).
- **Leases and provisions.** Leases under IFRS 16 (right-of-use asset, liability, monthly interest) and provisions under IAS 37 (recognised, adjusted, used, released), with their register. See [Leases](/docs/accounting-assets#leases-ifrs-16) and [Provisions](/docs/accounting-assets#provisions-ias-37).
- **Deferrals and budgets.** Deferrals in equal months; budget versions, forecasts with the actuals to date, and comparisons.
- **VAT.** The pro rata of deduction, provisional and definitive; the Luxembourg annual return. Fixed: cash-basis VAT was reported with the wrong sign on the return. See [Pro rata of deduction](/docs/accounting-vat#pro-rata-of-deduction).
- **IFRS next to local rules.** Adjustment books on top of the statutory books, in the trial balance, statements, general ledger and cash flow, and closed on their own. See [Adjustment books](/docs/accounting-statements#adjustment-books-ifrs).
- **Groups.** Minority interests, goodwill and associates under the equity method in the consolidation. See [Minority interests and associates](/docs/accounting-taxes#minority-interests-and-associates).
- **Analytic allocation.** Costs of one cost centre spread over others at a period end. See [Analytic allocation](/docs/accounting#analytic-allocation).

## 21 December 2026 — cash flow, doubtful receivables, withholding tax, payroll and bill controls

- **Cash flow statement.** By the indirect method, reconciled to the change in cash, with account tags to place an account in another section. See [Cash flow statement](/docs/accounting-statements#cash-flow-statement).
- **Doubtful receivables.** Rates by age, a provision adjusted at each period end on the amount without VAT, and write-offs of invoices that will not be paid. See [Doubtful receivables](/docs/accounting-collections#doubtful-receivables).
- **Withholding tax.** A tax kept back from a supplier's payment (or by a customer), a party's default withholding tax, and the report per supplier. See [Withholding tax](/docs/accounting-taxes#withholding-tax).
- **Payroll import.** A payroll provider's run imported per employee and posted in totals, salaries kept private. See [Payroll](/docs/accounting#payroll).
- **Vendor bill controls.** Approval above a threshold by someone other than who entered the bill, the same invoice number twice stopped, and three-way match tolerances on quantity and price. See [Vendor bill controls](/docs/accounting#vendor-bill-controls).
- **In the packs.** The five localisation packs set the bad debt and payroll accounts for new companies.

## 21 December 2026 — recurring entries, accruals and intercompany

- **Recurring entries.** Copy a model entry, invoice or bill every month, quarter or year: posted, or left in draft to review, caught up by a daily job, dated on the first open day when a period is locked. See [Recurring entries and accruals](/docs/accounting-assets#recurring-entries-and-accruals).
- **Accruals that reverse themselves.** A manual entry with `reverse_on` posts its reversal on that date; a recurring accrual reverses each copy the next day.
- **Scheduled drafts that repeat.** A draft whose `posting_schedule` is monthly, quarterly or yearly now repeats once posted (those values used to post it once). The daily job posts each due draft on its own: one that cannot be posted no longer stops the others, and accountants are told why.
- **Intercompany invoices.** An invoice from one group company to another becomes a vendor bill in the other, with the VAT charged, and `accounting.intercompany_check` shows where the two sides' books disagree, also in the closing checklist. See [Intercompany invoices](/docs/accounting-taxes#intercompany-invoices).

## 21 December 2026 — ledgers and the French audit file

- **General ledger and partner ledgers.** Per account, or per customer or vendor: the opening balance, every posted line and the running balance, from the API or any agent. See [General ledger and partner ledger](/docs/accounting-statements#general-ledger-and-partner-ledger).
- **French audit file (FEC).** The *fichier des écritures comptables* of a period in the official 18 columns, with the opening balances, matching codes, posting dates and foreign currencies, named from the company's SIREN, and checked for what an auditor's tool would flag: numbering gaps, entries out of order, a missing SIREN. See [French audit file](/docs/accounting-statements#french-audit-file-fec).
- **Posting date.** Every journal entry now records when it was posted (`posted_at`).

## 21 December 2026 — stock valuation the ledger agrees with

- **Inventory to GL passes.** SORlean now runs the [Inventory to GL acceptance test](/docs/acceptance-inventory-to-gl) in its own suite (`tests/31_inventory_to_gl.sql`). With perpetual valuation, the stock accounts equal the stock valuation after every step, goods received not invoiced clears, and closed periods never move. See [Stock valuation](/docs/accounting#stock-valuation).
- **Goods received not invoiced.** Receipts credit it and vendor bills debit it, at the order price. A bill's difference with the order price goes into the value of the goods still on hand; the share of goods already gone goes to a price difference account.
- **Landed costs reach the ledger.** Freight and duties are posted into stock and taken off the account the bill booked them to. The share of goods already consumed goes to stock variation instead of inflating what is left.
- **FIFO, standard cost and negative stock.** FIFO costing consumes the oldest receipts first; at standard cost every difference is a price difference. Goods that leave before they arrive are settled by the next receipt, so what is on hand keeps its own cost.
- **Dated stock.** Transfers and production orders take an accounting date, and a date in a locked period is booked on the first open day.
- **Ready in every pack.** The Belgian, French, Luxembourg, Dutch and UK charts set the stock variation, goods received not invoiced and price difference accounts, so a new company only has to mark its categories perpetual.
- **A check before closing.** `accounting.stock_valuation_check` compares each stock account with the stock valuation at a date; `core.check_invariants` reports any difference.

## 20 December 2026 — Peppol e-invoicing

- **Peppol e-invoicing extension.** [A new extension prompt](/docs/ext-peppol) connects SORlean's e-invoice queue to a certified Peppol access point: validated sending with idempotent retries, delivery status, supplier invoices received as draft vendor bills, duplicate refusal and retention of the originals. The page suggests an access point to start with, Recommand, and explains how to set it up, from a free playground to going live.

## 20 December 2026 — extension prompts for regulated industries

- **Extension prompts.** Nine compliance frameworks, each written up in plain language and turned into a prompt for Claude Code or Codex that makes your SORlean database enforce it as an add-on, with tests and a traceability matrix: GMP and 21 CFR Part 11, ISO 13485, food traceability and HACCP, GDPR, NIS2, ISO 27001, EU AI Act logging, SOX and IFRS 15. Copy a prompt, download it, or copy the command that runs it. Find them in the **Extensions** menu on the home page, or start at [Extension prompts](/docs/extensions).
- **Acceptance test: Inventory to GL.** A [reproducible acceptance test](/docs/acceptance-inventory-to-gl) you run with Claude Code or Codex: partial receipts across a closed period, a late invoice at a different price, landed costs and two-level production, with the ledger checked against the stock subledger after every step.
- **Pages search engines can read.** Every Help Docs page now has its own title, description, canonical address and structured data, and its content is in the page itself for crawlers and link previews. New: [/sitemap.xml](/sitemap.xml), [/robots.txt](/robots.txt) and [/llms.txt](/llms.txt).

## 20 December 2026 — build your demo company yourself

- **Build it yourself.** A company made with the setup wizard now has **Build it yourself** in the top bar: the prompt for Claude Code or Codex that rebuilds it in your own repository, filled from the company (your description, modules, country, products and plant floor), with how to keep iterating on it with your agent. Copy it, download it, or adjust every answer in the prompt builder. See [The setup wizard](/docs/demo) and [Prompts for coding agents](/docs/agent-prompts).
- **Smoother live pages.** The Activity stream and the living company's page no longer redraw everything on each poll: new rows appear with a brief highlight, and nothing flickers.

## 19 December 2026 — a first visit that shows the most

- **Start here.** [/app/start](/app/start) asks what you came for and gives one path each: see it working, try it on your business, explore the sample company, or build on the API. The landing page, the docs and the sign-in page lead to it.
- **Lend a hand.** A half-hour seat that can act in the living company: confirm a quotation, ship an order, record a payment, and watch the team carry on from there. See [It Is Alive](/docs/alive#lend-a-hand).
- **Follow an order.** One order's whole life on one page: stages, people, durations and every event and change ([/app/story/latest](/app/story/latest)).
- **Why did this happen?** Every event and audit entry now records its cause (the action, direct write, job or team step) and its transaction; **Why?** in the Activity stream shows both and everything that happened together. See [The Activity stream](/docs/users-access#the-activity-stream).
- **The webhook inspector.** Register a real webhook on the living company and watch signed deliveries arrive, at an inspector standing in for your system or at your own public address. See [Watch a webhook arrive](/docs/alive#watch-a-webhook-arrive).
- **Your own company is alive too.** Companies made with the setup wizard get colleagues who keep working in them, slowly.
- **The assistant knows what is going on.** Suggested questions about the living company's team, one click from its page.
- **Reborn at 05:00.** The living company is reborn at a fixed quiet hour instead of 24 hours after a restart.
- **Contacts from lead conversion cleaned up.** Contacts the old lead conversion created with no company now belong to the company whose leads use them.
- **Shared demo seats scale.** Each visitor on a shared seat gets their own rate allowance; 200 simultaneous visitors were measured without an error.

## 19 December 2026 — It Is Alive: a company that runs itself

- **The plant floor is alive too.** The warehouse lead runs the workshop: production orders are planned, operations start on the stations, output and scrap are reported, stations stop for a few minutes and run again, and OEE builds up through the day.

- **It Is Alive.** A virtual team of seven runs an e-bike maker through the API, a step every 30 to 90 seconds: leads, quotes, orders, shipments, invoices, payments, purchases, production, hiring and expenses, each done by the person whose role allows it. Watch it as any of them, read-only. The company is reborn every day and the old one deleted with its history. See [It Is Alive](/docs/alive).
- **The office.** The living company as a pixel office (Bitworldkit): people walk to where their work happens; click one to see their day.
- **Notifications by role.** Business events pop up top right for the people they concern; administrators choose which per role, everyone can mute a kind. See [Notifications](/docs/users-access#notifications).
- **The Activity stream.** Events and the audit trail, live, with a full-screen wall mode. See [The Activity stream](/docs/users-access#the-activity-stream).
- **Audit entries carry their company.** One company's administrator no longer reads another company's history, and a purged demo company takes its history with it. History can be kept to a window: `activity_retention_days`.
- **Fixes found along the way.** Converting a lead no longer links it to another company's contact with the same e-mail, and the contacts it creates belong to the lead's company. Draft invoices no longer stop a demo company from being purged. A new demo company can no longer fail on a badge number already in use.

## 18 December 2026 — a readable API specification

- **The contract, readable.** [/api-spec](/api-spec) presents `/openapi.json` as a page: what the contract is and where it comes from, its guide, and every operation grouped by domain and searchable, each with its parameters, request body, responses, a curl line and a link to the playground. **Copy JSON** puts the whole document on the clipboard; JSON and YAML download from the same place. See [Using the API](/docs/api).

## 18 December 2026 — upgrades, integrations and operations you can rely on

- **Upgrades without rebuilding.** A start now applies the release's migrations to an existing database, all in one transaction, and checks the result against a fresh install before committing: the database is upgraded exactly, or not at all. A database loaded before migrations existed is adopted when its schema is the baseline's. `SORLEAN_AUTO_MIGRATE=0` lets you upgrade by hand after a backup. See [Upgrade safely](/docs/upgrades).
- **API key scopes are enforced.** `"sales:write catalog:read"` limits a key in the database itself, never above its user's roles, and `GET /me` reports it. See [Security](/docs/security#api-keys).
- **Webhooks are delivered.** Each event is queued for each matching webhook in the transaction that emits it, signed with HMAC-SHA256, retried with backoff, recorded attempt by attempt in `/core/webhook_deliveries`, and replayable (`core.webhook_replay`). A webhook receives its own company's events only. E-mail queued by the database is sent through your provider. See [API compatibility and integrations](/docs/api-compatibility#webhooks).
- **What failed, and whether to retry.** `core.ops_status` lists queues, dead deliveries, refused or uncertain e-mails, failed and overdue jobs, each with whether a retry is safe and what to do; `core.check_invariants` proves the books balance and stock adds up. See [Run it in production](/docs/operations).
- **Blocked invoices explain themselves.** Drafts that cannot be posted are listed under **Needs attention** on the Invoices board, with every reason (no customer, a locked period, an archived account ...), the field to fix and how. `accounting.journal_entry_blockers` makes the same checks as posting, in the same order.
- **Fixes found by the new contention tests.** Two clerks paying the same invoice at the same moment recorded two payments; now the second is refused as a retry would be. Three actions let an administrator of one company change another's records (variants, workflow versions, fiscal years); they now check the company. Simultaneous first requests after a change of field permissions could fail; they now wait for each other.
- **E-mails queued before this release** (when nothing sent them) are marked failed by the upgrade instead of going out weeks late: `ops_status` lists them and `comms.delivery_retry` sends the ones still wanted.

## 18 December 2026 — thumbnails and image sizes

- **Thumbnails in tables.** Every list whose records have images (products, employees) shows the main one beside the name; a click opens the record's images in a lightbox. See [Files and images](/docs/files).
- **Three sizes for the catalogue.** Products in the Catalog view come in Small, Medium or Large cards, and your choice is remembered.

## 18 December 2026 — build your own with a coding agent

- **The prompt builder.** [sorlean.com/prompt-builder](/prompt-builder) asks what your company does, which modules and options it needs, what is specific to it and who its first app is for, and writes a prompt for Claude Code or Codex. The agent copies SORlean into your own private repository, installs the base prompt, proposes a plan and waits for your approval, builds your schema with its tests, adds a first Flask app for your team on the API, and finishes with the steps only you can do (Railway from GitHub, R2, e-mail, domain). The prompt is assembled in your browser from your answers; an optional suggestion uses the setup wizard's model. See [Prompts for coding agents](/docs/agent-prompts).
- **From the wizard.** The setup wizard's last screen now offers **Like it? Build your own**, which opens the builder with the company you just described.

## 18 December 2026 — the demo in pictures

- **Every Northwind product has a photo and every employee a portrait.** The Products catalogue shows each product's main image, the Employees directory each person's photo, and the online shop the product photos. They are attached after every rebuild of the demo, from the bucket when R2 is configured. See [Files and images](/docs/files#in-the-demo).

## 18 December 2026 — product images and Cloudflare R2

- **Images on products.** Open a product: the **Images** card adds several at once, puts them in order (the first is the main one), describes each for screen readers, and deletes with a confirmation. Variants can have their own. The online shop now shows the main image on product cards and a gallery on the product page, instead of initials. See [Files and images](/docs/files).
- **Rules in the database.** Slots (`core.attachment_slot`) say which records hold which files: a product's images, a contact's logo, an employee's photo, with their types, size, number and visibility. The database refuses what breaks them, and checks the real type of every upload from its first bytes, so a page renamed `.png` is refused.
- **Files in Cloudflare R2.** Set the `R2_*` variables and uploads go to R2: public images to a public bucket on your own domain, everything else to a private one read through the server after the access check. Deleted and replaced files are removed from the bucket by the job ticker. Without R2, files stay in the database as before.
- **Public files without signing in.** `GET /media/{id}` serves files marked public (product images) to anyone; private files answer 404 there.

## 18 December 2026 — the right visitor address on Railway

- **Per-visitor limits count visitors again on Railway.** Railway's edge writes `X-Forwarded-For` as the address it saw followed by its own internal hop, and the gateway took that hop for the visitor, so behind Railway every visitor shared the same sign-in, failed-login and setup-wizard allowances, and Cloudflare's `CF-Connecting-IP` was never believed. The gateway now reads the entry Railway's edge wrote (`SORLEAN_PROXY_HOPS`, 2 on Railway). See [Deploy on Railway](/docs/deploy).

## 18 December 2026 — private add-ons

- **Run your own code beside the gateway.** An add-on in `addons/<name>/` can answer its own routes, receive platform events (sign-ins, setup-wizard proposals, companies created, AI calls) and add scripts to the pages, without living in this repository. Hosted deployments download them from GitHub at start with `SORLEAN_ADDONS`. See [Extending SORlean](/docs/extending#private-add-ons).

## 18 December 2026 — figures that stay true

- **Every figure on the site is measured.** The landing page, the README and the Help Docs quote tables, columns, actions, API operations, tests and what each demo user sees; `./test.sh` now measures them on a fresh database with the demo after every clean pass and writes them in, so they follow each change. The landing page's schema scene shows the real table and column counts. See [Run and configure the demo](/docs/demo).

## 18 December 2026 — barcodes and scanning

- **Scan with the camera.** The till, every receipt and delivery, stock counts and search open the phone or laptop camera to read barcodes, with a beep and a vibration; a product counts once however long it stays in view, and − / + on the camera screen change its quantity. iPhones use a reader bundled with SORlean. USB and Bluetooth scanners work everywhere there is a scan box. See [Barcodes and scanning](/docs/barcodes).
- **Receive and ship by scanning.** A scan box on each open transfer: every scan says where the line stands (*2 of 17*), refuses what isn't on it, and validating moves exactly what was scanned.
- **Count stock by scanning.** Scan a shelf, see counted against expected, then **Apply count**; nothing moves before that.
- **Print labels.** A4 sheets or label rolls, with the price, in EAN-13, UPC-A, EAN-8 or Code 128; **Assign barcodes** gives in-store EAN-13 codes to products without one.
- **Find a product by its barcode** in the command palette and on the Products screen. The demo's barcodes are now valid EAN-13 codes.
- **Inventory in the left menu.** **To process**: the open receipts, deliveries and transfers by kind, late ones flagged. **Stock**: on hand, reserved, incoming, outgoing and the forecast per product and warehouse, with what is short, out or low (`inventory.stock_status`). **Count stock**: the locations and the counts in progress.

## 18 December 2026 — clearer field names

- **Put products on the till from the till's own screen.** **Point of sale → Products on the till**: switch products on or off, in bulk too, create POS categories and file products under them. Cashiers can do it without the right to edit the catalogue (`pos.product_set_till`). See [Put products on the till](/docs/point-of-sale#put-products-on-the-till).
- **Field names that read right everywhere.** Acronyms are written as such (*VAT*, *IBAN*, *SKU*, *URL*, *POS*, *OEE*, *BOM*), lists are plural (*Taxes*, *Countries*, not *Taxs*, *Countrys*), flags drop the *Is* (*Stocked*, *Published*), and fields whose name misleads have their own label (*Available in POS*, *Change given*, *Scrapped*, *Page break*). The same holds for values (*POS*, *SMS*, *API key*) and the domain names under All resources.
- **Pickers for lists of records.** Fields holding several records (a product's POS categories, a register's payment methods, a line's taxes, a work centre's alternatives) now show names and a picker instead of numbers. See [Extending the schema](/docs/extending).

## 18 December 2026 — the point of sale

- **A till in the browser.** Ring up sales on a phone, a tablet or a counter screen: product tiles by category, search and barcode scanning, quantities, discounts and notes, a customer for an invoice or their account, payment split across methods with the change worked out, a receipt to print. See [The point of sale](/docs/point-of-sale).
- **Park, resume, refund.** Keep a ticket for later and finish it, cancel an abandoned one, refund some or all of a paid ticket in cash or by card.
- **The register overview.** **Point of sale** in the left menu: today's takings, tickets and average, the cash expected in the drawer, payments by method, sales by hour, best sellers, recent tickets and past sessions with their cash difference. Open and close sessions with a guided cash count.
- **Exact prices before the sale.** Two read-only actions, `pos.till_catalog` and `pos.price_preview`, price products and tickets as the database will; `pos.sale_cancel` cancels an unpaid ticket. In the demo, Maria now holds the **Cashier** role.

## 18 December 2026 — the plant floor

- **The Plant floor screen.** A live wall display in the left menu: every station as a tile in line order, coloured by state with a running timer, the reason and equipment of every stop, today's OEE against target. Report a stop or the station running again from a tile; **Wall mode** fills a shop-floor screen. See [The Plant floor screen](/docs/manufacturing#the-plant-floor-screen).
- **Where and when.** Plants with their warehouse, calendar and time zone; production lines; work centres placed on them; shifts in local time, overnight ones included. See [Manufacturing and the plant floor](/docs/manufacturing).
- **Stops and output from the floor.** `mfg.downtime_start` and `mfg.downtime_end` record why a station stops (the company's own reasons, planned or not) and emit events; `mfg.work_order_output` reports good units and scrap per operation.
- **OEE that means something.** Availability, performance and quality computed from the logs, per period (`mfg.oee`), per day (`mfg.oee_daily`) and for today on the live `mfg.floor_status` view, one row per station with its state, reason, operators and shift.
- **A breakdown answered by a workflow.** The demo's *Breakdown response* raises the maintenance request the moment a station stops for a breakdown, routes the repair to a technician and waits for the station to report back up.
- **A floor that fits the business.** A company made by the setup wizard with manufacturing gets its own plant, lines, stations, machines and stops, described for what it makes: a shoemaker gets a cutting room and a sole press, not a booth line.
- **Diagrams in the Help Docs.** Pages can now draw a workflow as boxes and arrows (`:::flow`), as this one does.

## 18 December 2026 — Users & access

- **Invite people in one step.** **Users & access** in the left menu (administrators) invites someone by name and e-mail, with their roles and companies, and mails them a sign-in link from you. No password, no generic screens to fill. See [Invite your team and manage access](/docs/users-access).
- **Manage access afterwards.** Each person's menu edits their roles, sends a fresh sign-in link, or deactivates them: keys stop at once, sessions end on the next click, pending links are cancelled, history stays. You cannot lock yourself out.
- **The same over the API.** `POST /auth/invitations`, plus the `user_set_roles` and `user_set_active` actions, for onboarding from a script or an HR system. See [Invitations](/docs/api#invitations).

## 18 December 2026 — security sweep

- **Job commands are fixed.** `core.job.command` is no longer writable through the API (an administrator could schedule SQL that the job runner executes with the owner's privileges); pausing and rescheduling still are. See [Security](/docs/security#what-the-platform-enforces).
- **No identity switch inside a query.** `set_config` is revoked from the API roles, so a SELECT run on your behalf, in the assistant's sandbox for instance, cannot make row-level security evaluate as someone else. The assistant also refuses queries naming session or server functions, and caps a result at 2 MB.
- **Tighter tenancy.** A user lists only their own companies and their people; anonymous shop visitors no longer share a party, so a visitor token is the only key to a cart; closing someone else's mailing subscriptions needs marketing access; the demo library is the owner's only.
- **Sturdier gateway.** Rate limits run before any database work, with a per-visitor allowance for the storefront and one for VAT checks; a rotated session secret signs people out instead of failing; a full connection pool answers 503 with `Retry-After`; a schema change rebuilds the catalog once; deeply nested filters, odd paths, oversized bodies and attachment content types are handled. Static files carry an ETag and come gzipped, so the app loads with far less traffic. HSTS on public addresses. Dependencies pinned. See [Security](/docs/security) and [Rate limits](/docs/api#rate-limits).

## 16 December 2026 — open source

- **SORlean is open source under the MIT License.** The code is on [GitHub](https://github.com/callmefredcom/sorlean): use it, change it and ship it, commercially too, keeping the copyright notice. Third-party parts (reference data, the Quill editor, the Inter typeface) keep their own licences, listed in the README.
- **A 4-minute walkthrough** of the idea and the product, linked from the README, and a **Deploy on Railway** button that sets up your own instance in one click.

## 16 December 2026 — a public demo in one service

- **One service, two domains.** Set `SORLEAN_STOREFRONT_HOST` and the same service serves the public storefront on its own domain, next to the API and the admin client. The storefront calls the API in-process with the site's public key, which the first start issues. See [A public demo](/docs/deploy#a-public-demo).
- **A read-only showroom.** In a public demo the shared Northwind seats can look at everything but change nothing: their writes run in a read-only transaction and come back as `403 demo_showroom`, with the way to the setup wizard. The sign-in page leads with **Create my company**, and a banner says where you are.
- **Scheduled jobs run by themselves.** A hosted service now works through `core.job` every `SORLEAN_JOBS_EVERY` seconds (default 600): scheduled posting, accruals, purges, workflow escalation, and expired demo companies, now purged hourly. See [What the first start does](/docs/deploy#what-the-first-start-does).
- **Behind Cloudflare.** `SORLEAN_TRUST_CLOUDFLARE=1` takes visitors' addresses from `CF-Connecting-IP` when a request comes from Cloudflare's ranges, so rate limits stay per visitor behind the orange cloud. The setup wizard's one-company-a-minute rule now uses the same address instead of the proxy's.
- **A ceiling on AI costs.** `SORLEAN_RATE_AI_DAILY` caps the assistant and the wizard's proposals for the whole server per day; past it they answer `429 ai_daily_limit` and everything else keeps working.

## 16 December 2026 — the Website editor

- **Website in the workspace.** A new **Website** section manages the public site: pages with their live status, a page editor with a rich visual mode (Quill), an HTML mode and a preview, publishing now or on a schedule, version history with restore, search and sharing fields, the blog, the navigation menu and the site settings (colours, contact e-mail, opening hours, social links). See [Editing the website](/docs/website-marketing#editing-the-website).
- **Layout stays safe.** Pages built with layout markup open in HTML mode, and the visual editor asks before simplifying them, so a home-page hero is never lost by accident.
- **Read-only where it should be.** Everyone who may read the website sees it; only marketing users and administrators can edit.

## 16 December 2026 — the public storefront

- **A real website for the demo company, as a second head.** `./site.sh` starts Northwind's public site next to the admin demo: pages, a shop with categories and search, product pages, cart, checkout with a test card, an order-status page, the blog, open positions and a contact form. It runs without any JavaScript and without database access — only an API key — which is the "interface optional" idea made visible. See [Website and marketing](/docs/website-marketing#the-public-storefront).
- **Wired to the ERP, not beside it.** Shop orders are ordinary sales orders that reserve stock and confirm on payment; the contact form creates CRM leads for the site's sales team with the visit's UTM attribution and a link to the visitor's page views.
- **Safe on one shared user.** Every visitor arrives as the company's `public` user, and carts, orders and leads open only through actions that check the visitor token or the order's access token. CSRF tokens, SameSite cookies, a no-script Content-Security-Policy, sanitised CMS content and spam caps complete it.
- **A contact page worth sending from.** Two columns on desktop — address with directions, e-mail, phone, opening hours and an OpenStreetMap map beside the form — and the form first on a phone. The map and hours come from the company's coordinates and the site's `opening_hours` setting.
- **Linked from the dashboard.** Once a site has an address, the admin dashboard shows it with **Visit website** and live counts of shop orders, open carts and web enquiries.

## 16 December 2026 — a granular web and marketing layer

- **Pages now work the headless-CMS way.** A page's `content` is the draft; `web.page_publish` freezes it as a numbered version — at once or at a scheduled time — and `web.live_page` is exactly what a public site should render. Any version restores into the draft, and `web.page_unpublish` takes a page offline. Pages carry a locale. See [Website and marketing](/docs/website-marketing).
- **The shop closes the loop.** `web.visit` records visitors and page views (new visit after 30 idle minutes), `web.cart_checkout` turns an anonymous cart into a real customer (find-or-create by e-mail, address completed, lines repriced), and identified carts left idle get one reminder e-mail through the `web.cart_reminder` template (daily job, never twice).
- **Forum karma is enforced, not just stored.** Asking and answering check the forum's thresholds, and `web.forum_post_moderate` closes, flags or reopens posts under the `close_others` / `moderate` rules.
- **Mailings: proofs and A/B subject tests.** `marketing.mailing_test` sends one `[test]` proof. With `ab_test` set, `marketing.mailing_send` mails the two subjects to a sample, the mailing waits in `ab_testing`, and `marketing.mailing_send_winner` sends the rest with the better opener, recording both open rates.
- **Event reminders run themselves.** The reminder plan on each event (before or after the event, or after registering) is sent by a daily job through comms templates, once per registration; answers to registration questions unpivot through `marketing.registration_answer`.

## 16 December 2026 — magic-link sign-in and hardened headers

- **Sign in by magic link.** Enter your e-mail on the sign-in page and click the link that arrives: no password, no key to paste. Links work once, expire in 15 minutes, are stored only as hashes, and a confirmation click keeps mail scanners from eating them. Unknown addresses get the same answer as known ones. See [Magic-link sign-in](/docs/api#magic-link-sign-in).
- **Resend or Brevo.** Pick the mail provider with `SORLEAN_EMAIL_PROVIDER`; with neither key set, the link goes to the server log, which is the local development flow. See [Run and configure the demo](/docs/demo#environment-variables).
- **Every production variable in one block.** The README and [Deploy on Railway](/docs/deploy#every-variable-in-one-block) now carry a single copyable block of `KEY=value` placeholders — required, sign-in mail, AI, bank feeds, tuning and demo — ready for a platform's raw variable editor.
- **Security headers everywhere.** Every response now carries a strict Content-Security-Policy, `nosniff`, frame denial, a referrer policy and a permissions policy, and the security page documents what the platform enforces (CSRF stance, SQL injection, XSS). See [Users, roles and permissions](/docs/security).

## 16 December 2026 — prompts for coding agents

- **Ready-made prompts for coding agents.** A base prompt to paste into `CLAUDE.md`, `AGENTS.md` or a Cursor rule, six task prompts (a new entity, a business rule, a screen, an outside service, a country, a bug fix) and a review prompt, each with a Copy button. They teach the agent to keep the logic in SQL, regenerate the contract, test and document. See [Prompts for coding agents](/docs/agent-prompts).

## 16 December 2026 — LeanERP is now SORlean

- **A new name.** The product is now **SORlean**: a lean system of record (SoR + lean), under the line *Schema first. Interface optional.* — the headless foundation for your business operations. Everything follows the new name: the screens, the docs, the API contract, the environment variables (`SORLEAN_*` instead of `LEANERP_*`), new API keys (`sor_...`) and session tokens (`sorsess_...`). Keys created before the change keep working.
- **The SORlean wordmark.** The name is set in two weights, **Sor**lean, next to the layered mark: on the landing page, the sign-in page, the first Help Docs page and the link preview image. The navigation bars keep the mark alone.

## 16 December 2026 — deploy on Railway

- **One apply on Railway.** `.railway/railway.ts` declares the gateway, PostgreSQL and Redis. It wires them together and generates the gateway password, the session secret and the first administrator's key. `railway config apply` brings the whole thing up. See [Deploy on Railway](/docs/deploy).
- **A first start that sets itself up.** `server/bootstrap.py` loads the schema into an empty database and sets the gateway's password. It then creates your company with its localisation pack and an administrator, and starts gunicorn. Set `SORLEAN_SEED_DEMO=1` for the Northwind demo instead, and add `SORLEAN_PUBLIC_DEMO=1` for a public showcase with the setup wizard.

## 16 December 2026 — Redis, sessions and rate limits

- **Browser sessions.** Signing in now exchanges your API key for a session token. The browser keeps only the token, and the key stays on the server, encrypted. Sessions slide with use, end after 12 idle hours or 7 days, and can be listed and ended over `/auth/sessions`. Signing out ends the session on the server too. See [Browser sessions](/docs/api#browser-sessions).
- **Rate limits.** Every authenticated response carries `RateLimit-*` headers. Past a limit you get 429 `rate_limited` with `Retry-After`. There are separate limits for sign-ins, failed authentications, the assistant, bank feeds and the demo. See [Rate limits](/docs/api#rate-limits).
- **Redis.** Set `REDIS_URL` and the counters, sessions and caches (the bank list, VIES answers) are shared by every worker. Without it, each process keeps its own. If Redis goes down, the API keeps answering. See [How it is built](/docs/architecture#the-gateway).

## 16 December 2026 — bank reconciliation

- **Bank reconciliation.** A new [Bank reconciliation](/docs/accounting-bank) page and screen (**Bank** in the workspace):
  - **Statement import** from camt.053, CODA, MT940, OFX, CSV and JSON, with counterparties, structured references, duplicate detection, the account check and a balance chain.
  - **Explained suggestions** for each line, automatic reconciliation of the certain ones (also daily), matching rules for fees and interest, and undo.
  - **Structured payment references** (Belgian OGM or ISO 11649 RF) put on customer invoices when they are posted.
  - **Bank feeds** over PSD2 through Enable Banking: choose the bank, give consent once, sync on demand.
  - **Setup guide for bank feeds:** registering SORlean with Enable Banking step by step, linked from the Bank screen and the connect dialog (which shows this server's redirect URL with a copy button). See [Set up bank feeds](/docs/accounting-bank#set-up-bank-feeds).
- **Copy buttons.** Code blocks in the Help Docs always show **Copy**; web addresses, API paths, environment variables, file names and commands get a small copy button.

## 16 December 2026

- **Accounting completed.** A new [Accounting](/docs/accounting) section covers it all:
  - **Statements and closing.** Statutory balance sheet and profit and loss for BE, FR, LU, NL and GB with comparatives and a balance check, fiscal years, year-end closing and reopening. See [Statements and year-end closing](/docs/accounting-statements).
  - **VAT returns.** Official box layouts, filings with a tax lock, Intervat XML and HMRC MTD exports, and VIES checks of VAT numbers. See [VAT returns and VIES checks](/docs/accounting-vat).
  - **Assets, deferrals, budgets.** Depreciation from vendor bills, disposals with gain or loss, prepaid expenses and deferred revenue, budgets against actuals. See [Fixed assets, deferrals and budgets](/docs/accounting-assets).
  - **Collections and files.** Payment reminders with fees and letters, SEPA credit transfers and direct debits, Peppol BIS 3 and Factur-X e-invoices. See [Reminders, SEPA files and e-invoicing](/docs/accounting-collections).
  - **The Finance page.** Statements, VAT return, aged balances, asset register, budget against actuals and consolidation in one screen of the workspace.
  - **Advanced taxes.** Cash-basis VAT, early-payment discounts, global rounding, exact cascading taxes, settlement across currencies, the EU One-Stop Shop and group consolidation. See [Advanced taxes and consolidation](/docs/accounting-taxes).
- **Only the actions that apply.** A record page offers an action only in the states where it can succeed: no Confirm on a running asset, no Post on a posted entry, Register payment only while an invoice is unpaid. Actions declare their states with a `[when ...]` marker (see [Extending SORlean](/docs/extending)).
- **Post depreciation now.** Finance → Asset register posts every depreciation line due up to the chosen date, on top of the monthly job. See [Fixed assets, deferrals and budgets](/docs/accounting-assets).
- **Clearer actions.** The actions menu of a record shows a short name and the full description of each action, wrapped instead of cut off. Parameters with a fixed set of values (export formats, report kinds, target states) are offered as a dropdown. Structured values on record pages (amounts per box, check lists) are laid out as chips and tables instead of one long line. Actions that produce a file (VAT returns, SEPA batches, e-invoices) open a file card with **Download**, **Copy content** and a readable preview.
- **Fixes.** Reverse-charge VAT now debits deductible VAT and credits VAT due in every pack; the generic financial report keeps balance-sheet lines cumulative.

## 15 December 2026

- **Schema map.** The whole default schema on one pannable, zoomable canvas, with tooltips, relation highlighting, a column panel and a full-screen mode. In the workspace under **Schema → Map**, and on the public [How it is built](/docs/architecture#the-whole-schema-on-one-map) page.
- **Help Docs.** These pages: the product approach, a guided onboarding checklist, guides for every area, the API and the demo set-up, with instant search. They are public at `/docs` (linked from the landing page footer) and inside the workspace under **Help**. See [Get started](/docs/start).
- **A new logo.** Three stacked layers: the database, the API generated from it, and the clients on top.
- **Who is assigned, at a glance.** The workflows list shows who each workflow's steps are for, and a **By assignee** view lists every role, person and relation with the steps they own and their open and overdue tasks. See [Workflows](/docs/workflows).
- **SORlean's own vocabulary.** Tables, columns, actions and values now follow one naming grammar: party, journal entry, stock movement, stock level, tax regime, price list. See [Vocabulary and naming conventions](/docs/vocabulary).
- **Reference data from official sources.** Charts of accounts for Belgium, France and Luxembourg come from the national legal texts; countries, currencies and languages from Unicode CLDR. See [Countries, taxes and currencies](/docs/localisation).
- **Plain-language trigger events.** Workflow triggers read like "A quote is confirmed as a sales order" instead of technical topic names.

## Earlier

- **Workflows.** Sequential steps on any record: manual, action, approval, wait and automated steps, assignees by role, person or relation, working-day due dates, approvals with reject branching, versions, the **My work** inbox and a visual designer. See [Workflows](/docs/workflows).
- **Setup wizard.** Describe your business in a sentence and get a provisioned company with realistic data, then pick who to sign in as. See [Run and configure the demo](/docs/demo).
- **AI assistant.** Questions in plain language answered from the database with your rights, document extraction for vendor bills, receipts and purchase orders, workflow drafting, and an AI usage page with costs per model. See [The AI assistant](/docs/assistant).
- **PDF documents.** Invoices, quotations, purchase orders and delivery slips as PDFs.
- **Schema explorer and API playground.** Browse every table, column and relation, and send real API requests from the browser. See [Using the API](/docs/api).
- **Bespoke views.** Cards for orders and invoices, boards for leads and tasks, and a project hierarchy. See [A tour of the workspace](/docs/tour).
