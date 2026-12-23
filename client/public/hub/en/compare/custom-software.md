# SORlean and custom software

This page is for the owner or operations manager of a company of 20 to 50 people who has been quoted for a bespoke system by an agency, or has a developer in house who could build one, and wants to weigh that against building on SORlean. The longer argument, with the arithmetic, is in the guide [Build or buy](/guides/build-or-buy); this page is the side-by-side. By the end you will know what a custom build gives you, what it rebuilds that every business already needs, what happens when the developer leaves, and when building from scratch is still the right call.

## In short

A custom build gives you exactly your model and nothing else, written by people you choose, in code you own, at the price of designing and building everything a business system needs before the first invoice balances. SORlean gives you the same freedom to add your own tables and rules, on top of a tested system of record that already has parties, orders, stock, books, taxes, permissions and an audit trail, under an open licence. Both leave you owning the result; one starts from an empty page and the other from a complete one.

## Choose a custom build if

- Your business does something no system of record models, and that something is most of the business.
- You do not need double-entry books, stock or purchasing in the system, or you will keep them elsewhere for good.
- You have a developer or an agency you trust for the long term, and a budget for them to stay.
- Your requirement is one function, deep and specific, rather than a company's back office.
- You want no dependency on any third-party schema, even an open one.
- You have the time: a first usable release of a back office is months of work, not weeks.

## Choose SORlean if

- Most of what you need is what every business needs, and the special part is a tenth of it.
- You want the first invoice to balance on day one and build your specific rules on top.
- You want permissions, an audit trail, multi-company and multi-currency without designing them.
- You want the rules readable in SQL by any implementer, so the system outlives the people who built it.
- You want AI coding agents to help build it, with the rules of the project given to them from the start.
- You accept running a PostgreSQL database, or having your implementer run it, and the limits listed below.

## The facts side by side

:::matrix A custom build and SORlean on the nine questions a buyer should ask
Property | Custom build | SORlean
Licence | Yours, if the contract says so; check who owns the code | MIT, the whole product, plus whatever you add
Pricing model | Design and development paid by the day or the project; then maintenance for as long as it runs | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Wherever you decide | Self-hosted by you or your implementer; not a hosted service
Where the rules live | Wherever the developer put them: usually in application code, sometimes in the database, often in both | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | Your own database, in a shape only your system knows | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema and documented
Customisation path | Anything, at development cost; every change is new code | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | The agency or the in-house developer, and whoever replaces them | Your implementer (ADSYME or another) or your own technical person, reading open SQL
API and AI agents | Whatever is built; permissions for agents designed from scratch | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | Built per country as needed; statutory formats are yours to implement and keep current | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

## What you get from a custom build

You get your vocabulary, your screens and your flow, with nothing you did not ask for. A good developer will model your business as you describe it, and the result fits like nothing bought can. You own the code, if the contract says so, and you can change anything at any time at the cost of a developer's day. For a company whose business is a process nobody else runs, that fit is the whole point, and no system of record, SORlean included, offers it from the shelf.

## What you rebuild that every business already needs

The part of a back office that is specific to your company is small. The rest is the same for every company and has to exist before the specific part can work:

- **Parties.** Customers, suppliers, contacts, addresses, VAT numbers checked and normalised, the company a contact belongs to.
- **Documents and states.** Quotations, orders, deliveries, invoices and bills, each with states that only move in allowed directions, with totals that are always right.
- **Stock.** Warehouses, locations, movements, reservations, lots and valuation that agrees with the books.
- **Books.** Double-entry journals, a chart of accounts per country, tax regimes, VAT returns in the official layout, payments reconciled with invoices, fixed assets, period closing.
- **Permissions.** Who sees which rows and which columns, who may do what, in a form that holds for every program and not only for the screens.
- **The plumbing.** An audit trail, idempotent requests, events for other programs, a documented API, multi-company, multi-currency, a trash with restore.

Each of these is weeks of work and years of bug fixes. SORlean has them done, tested and documented; the demo at sorlean.com runs a real company through all of them, and the measured counts are on the [why page](/why). Building on SORlean means your developer writes the tenth that is yours and inherits the nine tenths that are everyone's.

## What happens when the developer leaves

This is the question owners ask last and should ask first. With a custom build, the rules of the business live where the developer put them, in a structure only they fully understand, and the documentation is whatever they wrote. When they leave, or the agency's priorities change, the next developer spends months learning the system before touching it, and the company pays for that learning. Some companies find that nobody will take the system on at all.

SORlean changes this in two ways. The rules live in the database as SQL, with a documented convention for every table, action and permission, so any implementer who reads SQL can read your business. And the product is open source with a public repository and documentation written for people and for AI coding agents, so the pool of people who can take it on is not limited to those who built it. Changing implementer is a handover, not a migration: the [cost page](/cost) and the [contact page](/contact) explain how ADSYME works, and nothing prevents another implementer from doing the same.

## Where a custom build is the better choice

- **A business that is mostly special.** If the part no system of record models is most of your business, modelling it on top of a general schema adds friction without adding value.
- **One deep function, no back office.** A booking engine, a configurator, a laboratory system: when the requirement is one function and the books stay in an accounting tool, a focused build is simpler.
- **No third-party schema at all.** Some companies want no dependency on anyone else's model, even an open one with no vendor. That is a legitimate choice with a known price.
- **A developer you keep.** With a trusted in-house developer and a budget to keep them, the risk of the developer leaving is managed, and the fit of a custom build is hard to match.
- **Freedom in the stack.** A custom build can use any database and language; SORlean is PostgreSQL and SQL, with a Python gateway, by design.

## Where SORlean is the better choice

- **Starting complete.** Parties, documents, stock, books, taxes, permissions and audit exist and are tested before your developer writes a line. The first invoice balances on day one.
- **Rules that outlive the author.** SQL in the database, under a documented convention, readable by any implementer and by AI coding agents, rather than in one developer's code.
- **The same freedom to extend.** Your own tables, constraints and actions sit in the same database under the same conventions, with custom fields needing no schema change at all. You lose nothing of the bespoke part; you skip the generic part.
- **Statutory accounting for five countries.** Charts of accounts, tax regimes, VAT returns in official layouts, SEPA and e-invoice exports for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, which a custom build would implement and keep current itself.
- **Agents governed from the start.** Permissions that hold for every caller, agents as users with scoped keys and a human principal, an audit log: designed once in SORlean rather than designed again in your build.

## The limits of SORlean to know

SORlean is not a hosted service: you or your implementer run it on hosting you control. It is PostgreSQL and SQL by design; a team that will not write SQL or will not operate PostgreSQL should not choose it. It does no payroll. Statutory files are exported, not transmitted. Localisation covers five countries, and an accountant should review the pack before statutory books are kept on it. FIFO is valued as average cost, there is no capacity planning, kits are not expanded when sold, and the storefront ships a test-card flow rather than a payment provider. Extending it is SQL with a migration and tests, not a visual builder. The full list is on the [limitations page](/docs/limitations).

:::faq
### Our agency says building on a framework is faster than building on an ERP. Are they wrong?
Not necessarily; it depends on what you are building. A web framework gives them forms and a database quickly, but every business concept, from a locked order to a VAT return, is theirs to design. SORlean gives them those concepts done and lets them build the specific part. Ask the agency to estimate the generic part separately; that number is what SORlean replaces.

### Can our own developer work on SORlean, or do we need ADSYME?
Your own developer can. SORlean is open source with documentation for people and for AI coding agents, and extending it is SQL plus a migration and tests. ADSYME offers implementation with a yearly cost ceiling, but any implementer or in-house developer can do the same work, which is the point of keeping the rules in open SQL.

### We already have a custom system. Do we throw it away?
No. SORlean can sit beside it, taking over one domain at a time through its API, events and webhooks, or not at all. Many companies start by moving the books and the stock, where the generic part is largest, and keep the special part where it is until it is worth moving.

### Is SORlean itself not just someone else's custom software?
It is open source under the MIT licence, with a public repository, a documented convention for every rule and a test run that covers SQL, API, upgrade, contention and the browser. That is the difference between a custom build and a product you can build on: anyone can read it, test it and take it over, and no single developer leaving changes that.
:::

## Sources

- SORlean, [Build or buy](/guides/build-or-buy), [Known limitations](/docs/limitations), [Is SORlean the right foundation?](/docs/choosing) and [How it is built](/docs/architecture), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
