# SORlean and Odoo

This page is for the owner or finance lead of a company of 20 to 50 people who has Odoo on the shortlist, or already runs an Odoo app or two, and wants to know how SORlean differs before talking to anyone. Odoo is the suite most companies in Belgium, France and the Netherlands hear about first. By the end you will know what each one is, what each one costs and where the rules of your business end up in either case, with every fact about Odoo taken from Odoo's own pages and dated.

## In short

Odoo is a suite of business applications sold per user per month, hosted by Odoo or by you, with a free single-app tier and a company of 8,000 people and a partner network behind it. SORlean is a free system of record that puts every business rule in a PostgreSQL database you own, generates the interface from it, and costs you implementation work rather than seats. The choice is between a finished suite your company adapts to and a complete foundation your implementer shapes to your company.

## Choose Odoo if

- You want a packaged application your staff use as delivered, with Odoo's own support, training and release cycle.
- You need an app SORlean does not cover today: payroll, helpdesk, e-signature, field service, rental, planning.
- You want e-invoices transmitted over Peppol from inside the product, with the vendor acting as the access point.
- You prefer a vendor-hosted service with backups and upgrades included in the subscription.
- You need a country outside Belgium, France, the United Kingdom, Luxembourg and the Netherlands.
- Your team wants to change screens and fields with a visual tool rather than through an implementer.

## Choose SORlean if

- You want to own the rules of your business, readable in one place, and not rent them.
- Your headcount will grow and you do not want the software bill to grow with it.
- Several programs will touch the same data (screens, integrations, AI agents) and all of them must obey the same rules.
- You expect to have screens built for the way your people work rather than adapting your people to the screens.
- You want to be able to change implementer without a migration: plain PostgreSQL, plain SQL, MIT licence.
- You accept that statutory files are produced for you to transmit, and that you run the database or have it run for you.

## The facts side by side

:::matrix Odoo and SORlean on the nine questions a buyer should ask, checked December 2026
Property | Odoo | SORlean
Licence | Community edition LGPL v3; Enterprise edition under the Odoo Enterprise Edition License, usable only with a valid subscription for the number of users | MIT, the whole product
Pricing model | Per user per month: One App Free (one app, unlimited users), Standard and Custom plans listed in US dollars on odoo.com, Light User at a lower rate; implementation and custom-code maintenance not included | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Odoo Online (vendor hosted), Odoo.sh (vendor platform, Custom plan) or on-premise (Custom plan) | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In the application's Python modules and configuration; the database is the application's store | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | A backup of an Odoo Online database can be downloaded from the control centre; external API on the Custom plan only | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Odoo Studio (Custom plan), custom modules in Python, 50,000+ community apps | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | Odoo directly for companies under 50 people (Success Packs), partners above; 21,000+ partners listed | Your implementer (ADSYME or another) or your own technical person
API and AI agents | JSON-2 external API on the Custom plan; Agentic AI listed in the Custom plan | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | Fiscal localisations for many countries; Peppol sending and receiving built in, Odoo acts as the access point, free registration in Community | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

A note on the pricing cells. Odoo's page lists the Standard plan at US$ 31.10 to US$ 38.90 per user per month and the Custom plan at US$ 61.00 to US$ 76.20, the lower figure being a discount valid for twelve months on the initial users, with a Light User at US$ 8.90. The page defines a paying user as anyone with access to the back end to create, view or edit documents, and also any employee record without a linked user. Customers and suppliers using the portal are not paying users. The plans include hosting on Odoo Online, support and upgrades; they do not include Odoo.sh hosting, implementation, in-app purchase credits or the maintenance of custom code.

## Where Odoo is the better choice

- **Breadth of applications today.** Odoo's Standard and Custom plans include all apps for one fee, and the list goes well beyond what SORlean covers: payroll, helpdesk, e-signature, rental, field service, planning, appointments. If you need two or more of these on day one, Odoo has them and SORlean does not.
- **A vendor-hosted service.** Odoo Online runs the software for you with daily backups and upgrades included. SORlean is a database you or your implementer operate.
- **E-invoicing transmitted, not exported.** Odoo registers your company on Peppol and sends and receives documents itself, in Belgium, France, Luxembourg, the Netherlands and the United Kingdom among others. SORlean produces the Peppol BIS 3 file and leaves the transmission to an access point you connect.
- **Self-service customisation.** Odoo Studio lets a trained user add fields and change views without an implementer, on the Custom plan. SORlean's custom fields need no schema change, but new rules and new entities are SQL work.
- **Countries.** Odoo documents fiscal localisations for dozens of countries. SORlean ships five.

## Where SORlean is the better choice

- **The rules are enforced for every caller.** In SORlean a confirmed order cannot be edited, a posted invoice cannot change and a salesperson sees only their rows because the database refuses, whatever application or agent asks. In Odoo the rules live in the application; an integration or script that reaches the database directly is not bound by them.
- **Cost does not follow headcount.** Odoo charges per paying user, and counts employee records without a user as paying users for HR purposes. SORlean has no seats: the twenty-fifth or fiftieth person costs nothing in software. The [cost page](/cost) has a worked example.
- **The whole product under one open licence.** Odoo's Enterprise edition, which carries the accounting and most of the apps a company of this size wants, is usable only with a subscription. SORlean is MIT throughout: there is no edition you pay to unlock.
- **Leaving is a copy, not a project.** A SORlean installation is a standard PostgreSQL database and a set of SQL files any implementer can read. Odoo Online lets you download a backup, but reading it requires Odoo.
- **AI agents under the same rules as people.** A SORlean agent is a user with a scoped key and a named human principal; the database refuses it exactly as it refuses a person, and the assistant answers from the books under the asker's own rights. You can check this in the demo as Robo, the read-only agent.

## The limits of SORlean to know

SORlean is not a hosted service: you run it, or your implementer runs it, on hosting you control. It does no payroll. VAT returns, SEPA files and e-invoices are produced for you to transmit, not sent. Localisation exists for Belgium, France, the United Kingdom, Luxembourg and the Netherlands only, and an accountant should review the pack before you keep statutory books on it. FIFO stock is valued as average cost, there is no capacity planning, kits are not expanded when sold and the storefront ships a test-card flow rather than a payment provider. The screens exist and are tested, but the product is the system of record and most companies get screens shaped for them. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can we start on Odoo's free plan and move to SORlean later?
You can, and many companies start with one Odoo app for free. Moving later means exporting your data from the Odoo backup and loading it into SORlean's tables, which your implementer scopes as part of the implementation. The rules you configured in Odoo do not move; they are rewritten as SQL, which is also the moment to decide which of them you still want.

### Is SORlean cheaper than Odoo?
For the software, yes: SORlean is free and Odoo is priced per user per month. For the whole, it depends on your scope. Odoo's subscription includes hosting, support and upgrades; SORlean's cost is implementation, iterations and maintenance, and the implementer commits to staying under the fully loaded yearly cost of a junior employee. Fill in the comparator on the [cost page](/cost) with your own numbers.

### Does SORlean have as many features as Odoo?
No, and this page does not claim it does. SORlean covers sales, purchasing, stock, manufacturing, accounting with statutory statements for five countries, people without payroll, projects, point of sale, a web shop and marketing. Odoo covers more applications. The difference SORlean argues for is where the rules live and who owns the result, not the length of the feature list.

### Can SORlean send e-invoices over Peppol like Odoo does?
Today SORlean exports the Peppol BIS 3 file and your access point transmits it. The Peppol extension prompt in the documentation describes how to add a certified access point, but that is implementation work, not a built-in service. If transmission from inside the product matters on day one, Odoo does it today.
:::

## Sources

- Odoo, "Odoo Pricing | Discover Odoo Plans", https://www.odoo.com/pricing, checked December 2026
- Odoo, "Licenses — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/legal/licenses.html, checked December 2026
- Odoo, "External JSON-2 API — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/developer/reference/external_api.html, checked December 2026
- Odoo, "Electronic invoicing (EDI) — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/applications/finance/accounting/customer_invoices/electronic_invoicing.html, checked December 2026
- Odoo, "About Us", https://www.odoo.com/page/about-us, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
