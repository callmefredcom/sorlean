# SORlean and custom software

This page is for the owner or operations manager of a company of 20 to 50 people who has been quoted for a bespoke system by an agency, or has a developer in house who could build one, and wants to weigh that against building on SORlean. The longer argument, with the arithmetic, is in the guide [Build or buy](/guides/build-or-buy); this page is the side-by-side. By the end you will know what a custom build gives you, what it rebuilds that every business already needs, what happens when the developer leaves, and when building from scratch is still the right call.

## In short

A custom build gives you exactly your model and nothing else, written by people you choose, in code you own, at the price of designing and building everything a business system needs before the first invoice balances. SORlean gives you the same freedom to add your own tables and rules, on top of a tested system of record that already has parties, orders, stock, books, taxes, permissions and an audit trail, under an open licence. Both leave you owning the result; one starts from an empty page and the other from a complete one. For a company of 20 to 50 people we think the second is the better choice, and this page says why: a custom build starts from nothing and re-implements the accounting, the stock and the permissions that SORlean already ships and tests, while the right custom software for your company is SORlean plus the extensions that are genuinely yours, prompted into existence on the schema.

## When a custom build is still the reasonable choice

- Your requirement is one deep function and no back office: a booking engine, a configurator, a laboratory system, with the books staying in an accounting tool for good.
- Your company's policy forbids any third-party schema, even an open one with no vendor behind it. That is a legitimate choice with a known price.

That is the whole list. The other reasons usually given for building from scratch are listed below with what each one takes on SORlean, because none of them is a reason to pay for accounting, stock and permissions a second time.

## Choose SORlean if

- Most of what you need is what every business needs, and the special part is a tenth of it.
- You want the first invoice to balance on day one and build your specific rules on top.
- You want permissions, an audit trail, multi-company and multi-currency without designing them.
- You want the rules readable in SQL by any implementer, so the system outlives the people who built it.
- You want AI coding agents to build the special part, with the rules of the project given to them from the start.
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

You get your vocabulary, your screens and your flow, with nothing you did not ask for. A good developer will model your business as you describe it, and the result fits like nothing bought can. You own the code, if the contract says so, and you can change anything at any time at the cost of a developer's day. For a company whose business is a process nobody else runs, that fit is the whole point. SORlean does not offer it from the shelf either; it offers the shelf, and the fit is built on it.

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

## What a custom build gives that SORlean does not, and what it takes to add it

A custom build is a set of tables, rules and screens written for one company. SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that on top of what every company needs, with a migration and tests. The [prompt library](/prompts) holds ready-made ones, and [Extending SORlean](/docs/extending) has the rules.

- **An exact fit, with nothing you did not ask for.** What it takes: your part is an extension with its own tables and rules on the same schema, written and tested inside the monthly plan, with screens generated from the contract; a new field needs no schema change. The generic part is there whether you asked for it or not.
- **A business that is mostly special.** Even then the invoice must balance and the VAT return must come out. What it takes: the special part is prompted into existence as an add-on with its own schema, reacting to orders, stock and books through events; the rest is already there.
- **A developer you keep.** What it takes: nothing. Your developer works on SORlean, inside the plan or in place of it, in open SQL under a documented convention that the next one reads too. A first version is released two weeks after the kickoff, where a bespoke back office takes months.
- **Freedom in the stack.** What it takes: nothing for the programs around SORlean, which use any language against the generated REST API and the MCP server; the interface is optional. The one fixed point is PostgreSQL, where the rules are enforced.
- **Hosting wherever you decide.** The same on SORlean: your implementer runs it on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan.
- **Any country, built as needed.** What it takes: another jurisdiction is a [localisation pack](/docs/localisation), a chart of accounts, taxes, tax regimes and return grids built from the official sources and reviewed by an accountant in that country; five ship today.
- **Payroll in the same system.** SORlean leaves payroll to your payroll provider on purpose; the monthly totals are posted to the books as a journal entry.

## Where SORlean is the better choice

- **Starting complete.** Parties, documents, stock, books, taxes, permissions and audit exist and are tested before your developer writes a line. The first invoice balances on day one.
- **Rules that outlive the author.** SQL in the database, under a documented convention, readable by any implementer and by AI coding agents, rather than in one developer's code.
- **The same freedom to extend.** Your own tables, constraints and actions sit in the same database under the same conventions, with custom fields needing no schema change at all. You lose nothing of the bespoke part; you skip the generic part.
- **Statutory accounting for five countries.** Charts of accounts, tax regimes, VAT returns in official layouts, SEPA and e-invoice exports for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, which a custom build would implement and keep current itself.
- **Agents governed from the start.** Permissions that hold for every caller, agents as users with scoped keys and a human principal, an audit log: designed once in SORlean rather than designed again in your build.

## The limits of SORlean to know

SORlean is not a hosted service: you or your implementer run it on hosting you control. It is PostgreSQL and SQL by design; a team that will not write SQL or will not operate PostgreSQL should not choose it. It does no payroll. Statutory files are exported, not transmitted. Localisation covers five countries, and an accountant should review the pack before statutory books are kept on it. FIFO is valued as average cost, there is no capacity planning, kits are not expanded when sold, and the storefront ships a test-card flow rather than a payment provider. Extending it is SQL with a migration and tests, not a visual builder. The full list is on the [limitations page](/docs/limitations).

:::faq
### Our agency says building on a framework is faster and cheaper than building on an ERP. Are they wrong?
For a back office, yes. A web framework gives them forms and a database quickly, but every business concept, from a locked order to a VAT return, is theirs to design, build and test, while SORlean gives them those concepts done. Ask the agency to estimate the generic part separately; that number is what SORlean removes from the quote. The benchmark is the worked example on the [cost page](/cost): 25 people over two years, £86,000 on a per-seat route with an integrator's implementation against £51,480 on SORlean on ADSYME's standard terms, a £5,000 kickoff with a first version in two weeks, £2,000 a month for 24 months from the second month, then, from year three and with no lock-in, an optional £1,000 a month, about £20 a month of hosting, and the most expensive year under the fully loaded cost of a junior employee.

### Can our own developer work on SORlean, or do we need ADSYME?
Your own developer can. SORlean is open source with documentation for people and for AI coding agents, and extending it is SQL plus a migration and tests. ADSYME offers implementation with a yearly cost ceiling, but any implementer or in-house developer can do the same work, which is the point of keeping the rules in open SQL.

### We already have a custom system. Do we throw it away?
No. SORlean sits beside it, taking over one domain at a time through its API, events and webhooks. Start with the books and the stock, where the generic part is largest, and move the special part when it is worth moving, as an extension on the schema.

### Is SORlean itself not just someone else's custom software?
It is open source under the MIT licence, with a public repository, a documented convention for every rule and a test run that covers SQL, API, upgrade, contention and the browser. That is the difference between a custom build and a product you can build on: anyone can read it, test it and take it over, and no single developer leaving changes that.
:::

## Sources

- SORlean, [Build or buy](/guides/build-or-buy), [Known limitations](/docs/limitations), [Is SORlean the right foundation?](/docs/choosing) and [How it is built](/docs/architecture), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
