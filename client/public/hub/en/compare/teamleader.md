# SORlean and Teamleader Focus

This page is for the owner of a company of 20 to 50 people, often a services firm or an agency, that runs quotes, projects and invoices in Teamleader Focus or is about to, and wonders what happens when stock, purchasing, several entities or real accounting come into the picture. By the end you will know what Teamleader Focus is and costs, where it stops, where its rules live, and what each thing it does takes on SORlean. Every fact about Teamleader comes from Teamleader's own pricing, developer and company pages, with the month we checked.

## In short

Teamleader Focus is a Belgian cloud product for CRM, quotations, time tracking, projects and invoicing, sold per user per month in three packages with paid add-ons called Boosters, and it hands the books to a separate accounting tool through a connector. SORlean is a free system of record whose rules live in a PostgreSQL database you own, covering the same front office plus purchasing, stock, manufacturing, people, point of sale and double-entry books, and costing implementation work rather than seats. Teamleader is a front-office tool bought off the shelf; SORlean is the whole back office shaped to the company. For a company of 20 to 50 people we think SORlean is the better choice, and this page says why: everything Teamleader ships that SORlean does not is work on the same schema, scoped into the plan, while what SORlean gives you, rules the database enforces for every program, no seats and a system you own, cannot be added to Teamleader at any price.

## When Teamleader Focus is still the reasonable choice

- You are a freelancer or a team of three or four that needs quotes, time and invoices and nothing else, and will for years; a per-user subscription is simpler than any system of record at that size.
- You are already on Teamleader with the accounting connector and a few marketplace apps that work, and the business has not changed shape; in that case the question is when, not whether, and the first FAQ below covers the move.

That is the whole list. The other reasons usually given for Teamleader, nothing to implement, Peppol from inside the product, a marketplace of integrations, vendor hosting, local support, are listed below with what each one takes on SORlean, because none of them is a reason to rent the rules of your business.

## Choose SORlean if

- You have outgrown front office plus accounting tool and want orders, stock, purchasing, projects, people and books in one place.
- You want the rules of the business enforced in one database for every application and AI agent.
- You do not want the software bill to grow with every new colleague.
- You run or will run entities in more than one of Belgium, France, the United Kingdom, Luxembourg and the Netherlands.
- You want screens shaped to your people and an implementer with a yearly cost ceiling.
- You accept running a PostgreSQL database, or having your implementer run it, and transmitting statutory files yourself.

## The facts side by side

:::matrix Teamleader Focus and SORlean on the nine questions a buyer should ask, checked December 2026
Property | Teamleader Focus | SORlean
Licence | Proprietary; subscription | MIT, the whole product
Pricing model | Per user per month in three packages (Smart, Grow, Flow), the pricing page headline says "from € 37.5"; 17% off on yearly billing, 50% off from the sixth user; Boosters priced per account, from € 5 to € 50 a month each | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Vendor hosted (cloud only) | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In the vendor's application | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | REST API with OAuth and webhooks; an export category in the marketplace | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Templates, Boosters and marketplace apps; integrations built on the public API | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | Self-service sign-up; "do it with help" online guidance or a service partner who sets up the account | Your implementer (ADSYME or another) or your own technical person
API and AI agents | Public REST API with a developer portal, webhooks and a marketplace; Focus AI assistant with free credits per package and a paid Pro tier | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | Belgian company with Dutch, French, German, Italian and Spanish sites; Peppol sending in every package, receiving from Grow; multiple business entities in Flow; accounting via a connector to a separate tool | Localisation packs for BE, FR, GB, LU, NL; double-entry books with statutory statements; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

Notes on the cells. The pricing page lists Smart (CRM, time tracking, documents, e-invoicing, Peppol sending, reports), Grow (adds Peppol receiving, automatic payment reminders, subscriptions, margin calculation) and Flow (adds leave management, several pipelines, forecasts, several business entities, chat support). Its calculator showed € 24.75 per user per month for Grow with two users paid yearly, discounts included, and all prices exclude VAT. Boosters are Project management (€ 35 a month), Planning (€ 35), Lead capture (€ 20), Work orders (€ 20), Shared inbox (€ 50), Advanced insights (€ 25) and an Accounting connector (€ 5), each per account. The feature list includes stock management as you invoice and product management with sales and purchase prices. The company page says Teamleader was founded in Ghent in 2012 and serves over 34,000 customers.

## What Teamleader Focus ships that SORlean does not, and what it takes to add it

Every Teamleader package and Booster is a set of tables, rules and screens. SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that: tables that follow the conventions, rules the database enforces, screens generated from the contract, with a migration and tests. The [prompt library](/prompts) holds ready-made ones, and [Extending SORlean](/docs/extending) has the rules. Nothing prevents an implementer from shaping SORlean to the exact requirements of a company; the list below is the scope of that work, not a list of reasons to choose Teamleader.

- **Nothing to implement.** On SORlean the kickoff is £5,000 with a first version in two weeks, scoped before it is priced, and the [agency preset](/app/setup?preset=agency) shows what the starting point looks like before anyone is paid. At the end of the two weeks the quotes, projects and invoices are shaped to how your company does them rather than to a package.
- **Boosters: planning board, shared inbox, lead capture, work orders, subscriptions.** Each is an extension prompt on the schema you already have, written and tested by the implementer inside the monthly plan. Projects, tasks, timesheets, leads and a public contact form that lands in the CRM are already there; a planning board and subscription billing are the usual first two, and they obey the same rules as everything else once built. Payroll is the one thing SORlean leaves to the payroll provider on purpose, and so do most companies of this size.
- **Peppol from the product.** The [Peppol extension](/docs/ext-peppol) adds a certified access point for sending and receiving; when you invoice on Peppol from day one, it goes into the kickoff scope. Until then SORlean exports the BIS 3 file and your accountant's access point sends it. The [Peppol guide](/guides/peppol-e-invoicing-belgium) sets out what the Belgian obligation asks of a small company.
- **A marketplace of ready integrations.** The generated REST API carries every table and every action under the same permissions, with webhooks for what changes, and the MCP server lets an AI agent discover and use them. An integration is a prompt against that contract, not a product you pick from a store, and it cannot bypass a rule.
- **An accounting connector.** SORlean needs none: the invoice, the journal entry, the payment and the VAT return are one domain of the same database. What a connector pushes to a separate tool, SORlean already holds, and your accountant gets a read-only seat on the live books.
- **A vendor-hosted service.** Your implementer runs SORlean on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan. You get the same service without the vendor between you and your data.
- **Local support in your language.** SORlean's support comes from the implementer who built your system and knows it, inside the monthly plan, rather than from a vendor's support team who knows the product. The implementer's yearly cost is capped at a junior employee's loaded cost, on the [cost page](/cost).
- **Another country.** A [localisation pack](/docs/localisation) is a chart of accounts, tax regimes and VAT return grids built from the official sources, reviewed by an accountant in that country. Five ship today; Teamleader hands the books to another tool in any country, SORlean keeps them, and the next country is bounded work in the scope.

## Where SORlean is the better choice

- **The books are in the same system as the orders.** Teamleader pushes invoices and expenses to a separate accounting tool through a € 5 a month connector. In SORlean the invoice, the journal entry, the payment and the VAT return are one domain of the same database, so nothing is reconciled between tools.
- **Stock, purchasing and manufacturing are first-class.** Teamleader lists stock management as a feature of invoicing. SORlean has warehouses, transfers, lots, reorder rules, purchase orders, vendor bills, bills of materials and work orders, each moving the books in the same transaction.
- **No cost per colleague.** Teamleader is priced per user per month, with a 50% discount from the sixth user. SORlean has no seats: the twentieth and fiftieth person cost nothing in software. The [cost page](/cost) has the arithmetic.
- **Rules enforced for every caller.** In SORlean a salesperson sees only their rows, a customer never sees a cost price and a confirmed order is locked because the database refuses, whichever screen, integration or agent asks. Teamleader's user access settings live inside its application, and nothing you add from the marketplace can change where they live.
- **Several countries, each with its own books.** Teamleader's Flow package handles several business entities; SORlean runs companies in five countries side by side, each with its own chart of accounts, VAT rates and statutory statements, as the demo shows with Belgian, French and British entities.

## The limits of SORlean to know

SORlean is not a hosted service, does no payroll and has no marketplace of integrations. VAT returns, SEPA files and e-invoices are exported, not transmitted. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the pack before statutory books are kept on it. The storefront ships a test payment flow rather than a payment provider, there is no e-signature, no helpdesk and no subscription billing, and translations are stored but not shown in lists. Projects have milestones, tasks, dependencies and timesheets, but no resource planning board. The full list is on the [limitations page](/docs/limitations).

:::faq
### We are an agency of 25 people on Teamleader. Why would we move?
Because at 25 people you are paying every month for seats, Boosters and a separate accounting tool, and the rules of your business live in a vendor's application you cannot change. The move is a scoped project: your customers, quotes, projects and timesheets come across through the API or an export, the books start in SORlean at the opening balance your accountant gives, and the rules you relied on in Teamleader are rewritten as SQL, which is also the moment to decide which of them you still want. The [agency preset](/app/setup?preset=agency) shows what the result looks like before you commit to anything.

### Does SORlean do quotes, time tracking and projects like Teamleader?
Yes: quotations and orders, projects with milestones, tasks and timesheets, and invoicing from time or from orders. It does not ship Teamleader's planning board, shared inbox or e-signature; each is an extension prompt on the same schema, scoped into the plan, and shaped to how your company works. What it adds out of the box is everything downstream: stock, purchasing, people and double-entry books in the same database.

### Teamleader is cheap for a small team. Is SORlean?
For a team of three, no: a per-user subscription at Teamleader's prices is cheaper than any implementation. For a company of 20 to 50 people, yes. In the worked example on the [cost page](/cost), 25 people over two years cost £86,000 on a per-seat route with an integrator's implementation and £51,480 on SORlean on ADSYME's standard terms: a £5,000 kickoff with a first version in two weeks, £2,000 a month for 24 months from the second month, then, from year three and with no lock-in, an optional £1,000 a month, with about £20 a month of hosting, and the most expensive year under the fully loaded cost of a junior employee. Put your own numbers in the comparator, with the Boosters and the accounting tool in the subscription column.

### Can we keep Teamleader for sales and use SORlean behind it?
Technically yes: both have APIs, and SORlean can receive confirmed deals through its REST API and webhooks. We advise against it: you would have two systems of record for customers and quotes, which is the reconciliation cost this comparison argues against, and the rules in Teamleader would still be outside your database. Move the front office too; it is the part SORlean already covers.
:::

## Sources

- Teamleader, "Choose the package that suits you | Flexible & clear", https://www.teamleader.eu/pricing, checked December 2026
- Teamleader, "Our story", https://www.teamleader.eu/about/our-story, checked December 2026
- Teamleader, "Home | Teamleader Developers", https://developer.focus.teamleader.eu/, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
