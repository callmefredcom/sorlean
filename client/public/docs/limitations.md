# Known limitations

Every functional area of SORlean has its tables and its main flow, tested from end to end. Not every corner is covered. This page is the one list of what is simplified, exported rather than transmitted, or out of scope, most important first, so that a person or an agent weighing SORlean for a requirement can see the boundary before choosing. [Is SORlean the right foundation?](/docs/choosing) turns it into a decision; [What's new](/docs/whats-new) records what leaves this page.

Each item says whether it is **simplified** (works, with a known simplification), **exported** (the file is produced, the transmission is yours), **planned** (declared in the schema, not yet applied) or **out of scope** (not planned).

## Platform

- **Upgrades reach back to the baseline** (commit 685159a), the last release before the migration ledger. A database loaded before that release can't be migrated: rebuild it, or, after reviewing the differences the refusal lists, adopt it by hand with `SORLEAN_ADOPT_BASELINE=1`. Demo databases are always rebuilt rather than migrated. See [Upgrade safely](/docs/upgrades).
- **Background work covers webhooks and e-mail.** E-mail goes out through one account for the whole installation (Resend, Brevo or an SMTP server, set in the environment); a mailing can go out through an SMTP server of its own (`comms.mail_server`), whose password stays in the environment. Incoming mail servers (IMAP, POP3) are recorded and not read. SMS, push and postal deliveries stay queued (simplified). Exchange rates are entered by hand or by your own feed through `core.set_rates`.
- **Translations** are stored but not substituted in lists (simplified).
- **Load** has been measured on one laptop with the demo grown to a few thousand orders ([capacity](/docs/operations#capacity)), not on production hardware.
- **Deterministic demo data** is seeded per company name, but its dates are relative to the day it is loaded: two loads on different days differ in dates, not in content.

## Schema documentation

- **Every business column is commented.** Each table and each of its columns carries a description, which `tools/gen_openapi.py` publishes as the field's description in the contract; `tools/check_docs.py <db>` reports any column that loses one. Where the schema declares a column that no function reads yet (a planned setting, a provider field), its comment says so rather than describing behaviour that does not exist.
- **State machines are read from comments.** The states an action accepts are structured (`x-when` in the contract); the state it moves a record *to* is in prose (the column's comment and the action's description), not in a field.

## Accounting

- **Review before use.** Have an accountant review a localisation pack (BE, FR, GB, LU, NL) before keeping statutory books with it.
- **Exports only.** VAT returns, e-invoices (Peppol BIS 3, Factur-X) and SEPA files are generated, not transmitted (exported). The [Peppol extension prompt](/docs/ext-peppol) adds the access point. No EC sales list, Belgian annual client listing or Intrastat.
- **Statements.** Each account sits on one fixed statement line, whatever its balance (simplified).
- **Depreciation.** A change of a company's fiscal year end does not rebuild schedules already running; revalue, or pause and resume them.
- **Bank feeds** use one PSD2 provider and sync on demand. CODA information records are not parsed (simplified).

## Inventory and manufacturing

- **Routes.** Push rules and a purchase order's `dropship_party_id` are declared, but nothing applies or sets them, and a dropshipped sale has no delivery of its own, so its delivery status stays at `nothing` (planned). Pull chains, stock-then-order, buy-to-order, dropship purchases and make-to-order are implemented and tested (`tests/40_routes.sql`).
- **Kits** are not expanded when sold (planned).
- **Planning.** No capacity planning (out of scope for now).

## Sales, point of sale and web

- **Loyalty** has no buy-X-get-Y (simplified).
- **Combo products** have no pricing (simplified).
- **POS** has no cash in and out (simplified).
- **Website.** Content, publishing, versions, shop, cart and checkout are in the schema and the API; the page renderer and the storefront are heads of their own (`storefront/`), and a page builder is front-end work you bring.
- **Online payments.** Payment provider protocols live outside the database; the storefront ships a test card flow, not a provider.

## HR

- **Overtime rules** are simplified.
- **Carry-over** of leave accruals is not executed (planned).
- **Out of scope:** computing pay (a provider's payroll run is imported and posted as one journal entry), helpdesk, subscriptions, shift planning, e-signature and a low-code studio.

## Agents and tooling

- **The AI assistant and the setup wizard need a model.** They call any OpenAI-compatible endpoint configured server-wide (`GROQ_*`, `HF_*`); there is no per-user provider or key. Without one they answer 503 `assistant_not_configured` and everything else works.
- **The MCP server is new, and `/mcp` has no OAuth.** The server is a thin head over the HTTP API, with discovery, read, search, action and docs tools, served at `/mcp` and as a local file; it has unit and end-to-end tests and no field history yet. A key travels as a header, so claude.ai and ChatGPT, which send none, reach only the public demo's read-only seat; connecting them to an installation of your own needs the OAuth sign-in connectors expect. See [Connect an MCP client](/docs/mcp).
- **Dry-run covers the database.** `Prefer: dry-run` rolls back everything a request did in PostgreSQL; routes with effects outside it (file uploads, provisioning) refuse it.
- **No SDK.** Integrations use the REST API directly; `examples/integration/client.py` is a copy-in client, not a package.

Nothing is copied: the schema, its conventions, its vocabulary and its security model are SORlean's own.
