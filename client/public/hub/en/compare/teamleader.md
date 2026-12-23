# SORlean and Teamleader Focus

This page is for the owner of a Belgian or Dutch company of 20 to 50 people, often a services firm or an agency, that runs quotes, projects and invoices in Teamleader Focus or is about to, and wonders what happens when stock, purchasing, several entities or real accounting come into the picture. By the end you will know what Teamleader Focus is and costs, where it stops, where its rules live, and when it remains the right tool. Every fact about Teamleader comes from Teamleader's own pricing, developer and company pages, with the month we checked.

## In short

Teamleader Focus is a Belgian cloud product for CRM, quotations, time tracking, projects and invoicing, sold per user per month in three packages with paid add-ons called Boosters, and it hands the books to a separate accounting tool through a connector. SORlean is a free system of record whose rules live in a PostgreSQL database you own, covering the same front office plus purchasing, stock, manufacturing, people, point of sale and double-entry books, and costing implementation work rather than seats. Teamleader is a front-office tool bought off the shelf; SORlean is the whole back office shaped to the company.

## Choose Teamleader Focus if

- Your business is quotes, time, projects and invoices, and a tool for exactly that is what you want.
- You want to sign up online, start in a fortnight and have nothing implemented.
- You want a vendor-hosted service with Peppol invoices sent and received from inside the product.
- You are happy to keep accounting in a separate tool and have invoices pushed to it by a connector.
- Your team is small enough that per-user pricing, with the vendor's discount from the sixth user, stays comfortable.
- You want a marketplace of ready integrations and local support in your language.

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

## Where Teamleader Focus is the better choice

- **A services firm that needs exactly this.** Quotes, time tracking, projects and invoices in one hosted tool, signed up online with a fourteen-day trial, is the right size for a small agency or consultancy. SORlean would be more system than the business needs.
- **Nothing to implement.** Teamleader is used as delivered, with online guidance or a service partner to set up the account. SORlean assumes a scoped implementation.
- **Peppol from the product.** Teamleader sends e-invoices over Peppol in every package and receives them from Grow upward. SORlean exports the file and your access point transmits it.
- **A marketplace of ready integrations.** The developer portal lists apps in bookkeeping, calendar, e-commerce, payment, time tracking and more, and a published API with webhooks. SORlean has a generated API and no marketplace.
- **Local support in your language.** Teamleader's pages promise support teams who know your market. SORlean's support comes from your implementer.

## Where SORlean is the better choice

- **The books are in the same system as the orders.** Teamleader pushes invoices and expenses to a separate accounting tool through a € 5 a month connector. In SORlean the invoice, the journal entry, the payment and the VAT return are one domain of the same database, so nothing is reconciled between tools.
- **Stock, purchasing and manufacturing are first-class.** Teamleader lists stock management as a feature of invoicing. SORlean has warehouses, transfers, lots, reorder rules, purchase orders, vendor bills, bills of materials and work orders, each moving the books in the same transaction.
- **No cost per colleague.** Teamleader is priced per user per month, with a 50% discount from the sixth user. SORlean has no seats: the twentieth and fiftieth person cost nothing in software. The [cost page](/cost) has the arithmetic.
- **Rules enforced for every caller.** In SORlean a salesperson sees only their rows, a customer never sees a cost price and a confirmed order is locked because the database refuses, whichever screen, integration or agent asks. Teamleader's user access settings live inside its application.
- **Several countries, each with its own books.** Teamleader's Flow package handles several business entities; SORlean runs companies in five countries side by side, each with its own chart of accounts, VAT rates and statutory statements, as the demo shows with Belgian, French and British entities.

## The limits of SORlean to know

SORlean is not a hosted service, does no payroll and has no marketplace of integrations. VAT returns, SEPA files and e-invoices are exported, not transmitted. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the pack before statutory books are kept on it. The storefront ships a test-card flow rather than a payment provider, there is no e-signature, no helpdesk and no subscription billing, and translations are stored but not shown in lists. Projects have milestones, tasks, dependencies and timesheets, but no resource planning board. The full list is on the [limitations page](/docs/limitations).

:::faq
### We are an agency of 25 people on Teamleader. Why would we move?
Only if the business has changed shape: you now buy and resell goods, hold stock, run a second entity abroad, or want the books in the same system as the orders. If Teamleader still describes your business, stay; its pages say the Flow package is meant for teams above ten people, and Teamleader also offers Orbit for agencies of that size. The [agency preset](/app/setup?preset=agency) shows what the SORlean equivalent looks like.

### Does SORlean do quotes, time tracking and projects like Teamleader?
Yes: quotations and orders, projects with milestones, tasks and timesheets, and invoicing from time or from orders. It does not have Teamleader's planning board, shared inbox or e-signature. What it adds is everything downstream: stock, purchasing, people and double-entry books in the same database.

### Teamleader is cheap for a small team. Is SORlean?
For a team of five, no: a per-user subscription at Teamleader's prices is cheaper than any implementation. For a team of 25 to 50 with stock and books, the comparison is a subscription plus a separate accounting tool plus Boosters against a scoped implementation and a yearly budget capped at a junior employee's loaded cost. Put your numbers in the comparator on the [cost page](/cost).

### Can we keep Teamleader for sales and use SORlean behind it?
Technically yes: both have APIs, and SORlean can receive confirmed deals through its REST API and webhooks. In practice you would have two systems of record for customers and quotes, which is the reconciliation cost this comparison argues against. Most companies choose one.
:::

## Sources

- Teamleader, "Choose the package that suits you | Flexible & clear", https://www.teamleader.eu/pricing, checked December 2026
- Teamleader, "Our story", https://www.teamleader.eu/about/our-story, checked December 2026
- Teamleader, "Home | Teamleader Developers", https://developer.focus.teamleader.eu/, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
