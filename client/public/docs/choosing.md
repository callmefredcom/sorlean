# Is SORlean the right foundation?

SORlean is one architectural option among several for a business system of record. This page is for the person or agent deciding: it says what SORlean is good for, where it is a poor fit, how it compares with the other ways of getting an enterprise backend, and which criteria decide. It makes no claim about any named product; it compares *approaches*. Read it with [Known limitations](/docs/limitations), which lists what is simplified or missing today.

## What SORlean is

An open-source (MIT), schema-first, headless ERP: a PostgreSQL schema of 285 tables across 14 domains (contacts, CRM, sales, purchasing, inventory, manufacturing, accounting, HR, projects, point of sale, website, marketing) in which every business rule, permission, state machine and derived value lives, plus a generic API gateway and a generated OpenAPI contract. The web client, the storefront, the AI assistant and your own apps and agents are replaceable heads. You run it yourself (PostgreSQL 15+, a Python process, optional Redis), on a laptop, a container platform or Railway in one click. See [How it is built](/docs/architecture).

## What SORlean is not

- **Not a hosted service.** There is no SaaS tenant to sign up for; the public site is a demo. You own the database and the deployment.
- **Not a finished suite to adapt to.** The screens exist and work, but the product is the schema: the expectation is that you build or generate the applications your business needs on the API.
- **Not an AI wrapper.** Agents are users with API keys and roles; the database refuses them exactly as it refuses a person. The assistant is optional.
- **Not a low-code studio.** Extending it is SQL (a table, a constraint, an `@action` function), with a migration and tests, not a form designer.
- **Not a universal fit.** The limitations are real: statutory exports are produced, not transmitted; pay is computed outside SORlean and imported; packs exist for five countries.

## When SORlean fits

- You are building a bespoke operational platform (a company's back office, a vertical SaaS, an internal system) and do not want to design parties, orders, stock, double-entry books, taxes, permissions and audit from scratch.
- Several programs will touch the same data: screens, integrations, scripts, AI agents. Rules in the database mean none of them can forget one.
- You want AI-assisted implementation: a coding agent can read every rule as SQL, extend the schema with the [prompts](/docs/agent-prompts), and a runtime agent can work through the API under scoped keys ([AI agents on SORlean](/docs/agents)).
- You need multi-company, multi-currency or multi-country from day one, in the EU or the UK.
- Portability matters: plain PostgreSQL, plain SQL files, an MIT licence, no proprietary runtime.

## When to choose something else

- **You need a packaged application your staff use as is**, with vendor support, training and a roadmap you do not steer. A mature suite, open source or commercial, is the shorter path.
- **Your requirement is one function only** (invoicing for a freelancer, a help desk, payroll). A focused application or service is simpler than a system of record.
- **Statutory filing must be transmitted by the system** (tax returns, e-invoices, payment files) without an integration step: today SORlean exports the files. The [extension prompts](/docs/extensions) show how to add a transmission, but it is work you do.
- **Your organisation cannot operate PostgreSQL** and will not use a managed one. SORlean is a database first.
- **Your team will not write SQL** and wants every change made through a visual builder. Custom fields need no DDL, but new rules and entities do.
- **You need a country outside BE, FR, GB, LU and NL** and cannot have a localisation pack built and reviewed ([Add a country](/docs/agent-prompts#add-a-country)).

## Approaches compared

| Approach | What you get | What you carry | Where SORlean differs |
|---|---|---|---|
| **Bespoke backend from scratch** | Exactly your model, nothing else | Designing parties, documents, stock, books, taxes, permissions, audit, idempotency, events; months before the first invoice balances | The same freedom to add your own tables and actions, on top of a tested system of record with those parts done |
| **Monolithic ERP suite** | Breadth, maturity, a user interface for everything, an ecosystem | Adapting the organisation to the suite; rules in application code that integrations must respect or bypass; upgrade cycles | Breadth in the schema, but the interface is yours to build or generate; rules enforced by the database for every caller |
| **Backend-as-a-service** (database, auth, storage, functions) | Fast CRUD, hosted, generic | Every business concept and rule is yours to define; permissions usually per table, not per business scope | Business semantics are already there (states, totals, books, roles with own/party/all scopes); self-hosted PostgreSQL |
| **Low-code platform** | Forms and workflows without code | A proprietary runtime and model; limits when logic gets dense; exporting your rules later | Rules are SQL you can read, test and version; workflows are rows, not a separate engine |
| **Standalone accounting application** | Books done well, compliance in its country | Everything upstream (sales, stock, purchasing, HR) lives elsewhere and must be reconciled | Books are one domain of the same schema the orders and stock live in; one transaction confirms an order and posts its entries |
| **Composable best-of-breed** | The best tool per function | Integration, identity and data consistency across tools; no single system of record | One system of record with many heads: composability at the application layer, consistency at the database layer |
| **Extending an existing system** | Your data stays where it is | The constraints of that system's model and API; two systems of record if you add another | Can sit beside it (webhooks, events, scoped keys) and take over domain by domain, or not at all |

## Decision criteria

| Criterion | Ask | SORlean's answer |
|---|---|---|
| Business complexity | Several documents, states and roles, or one simple flow? | Built for the former; heavy for a single form |
| Data consistency | Must totals, stock and books agree at every moment? | Triggers derive them in the same transaction; invariants are checkable (`core.check_invariants`) |
| Transactional integrity | Does one business operation touch several domains? | Each action is one transaction across domains, with definer rights after the caller's check |
| Customisation | New fields, new entities, new rules? | Custom fields without DDL; entities and rules in SQL with migrations and tests |
| Integration | Who else reads and writes the data? | REST with a generated contract, idempotency keys, events, signed webhooks, scoped keys |
| Governance | Who may do what, and who answers for an agent? | Roles and grants compiled into row-level security; agents with principals; an append-only audit log |
| Compliance | Which obligations must the system enforce? | Statutory books and exports for five countries; frameworks as [extension prompts](/docs/extensions); transmission is yours |
| Deployment | Where will it run? | Anywhere PostgreSQL and Python run: a laptop, a container platform, Railway in one click |
| Maintenance | How are upgrades and changes made safe? | Migrations checked against a fresh install; a test run that covers SQL, API, upgrade, contention and the browser |
| Portability | Can you leave? | Plain PostgreSQL, plain SQL, MIT. A `pg_dump` is the business |
| Total effort | What is left after adopting it? | Your schema additions, your applications, your deployment, your operating of the database |

## What you still do yourself

Adopting SORlean does not remove: designing the parts of your business that are specific to it (in SQL), building or generating the applications your people use, choosing and operating the hosting, setting up e-mail, files and payments with your own providers, having an accountant review the localisation pack, and deciding, as a person, which rules the system should enforce. An agent can draft all of it; the owner of the process approves it; the database enforces it.

## Next steps

- Try it as nine users on the [live demo](/app/start), or spin up your own company with the [setup wizard](/app/setup).
- Run it locally with [Run and configure the demo](/docs/demo), or deploy it with [Deploy on Railway](/docs/deploy).
- Read [Using the API](/docs/api) and [AI agents on SORlean](/docs/agents) before building on it.
