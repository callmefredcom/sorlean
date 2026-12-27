# SORlean and Odoo

This page is for the owner or finance lead of a company of 20 to 50 people who has Odoo on the shortlist, or already runs an Odoo app or two, and wants to know how SORlean differs before talking to anyone. Odoo is the suite many companies of this size hear about first. By the end you will know what each one is, what each one costs and where the rules of your business end up in either case, with every fact about Odoo taken from Odoo's own pages and dated.

## In short

Odoo is a suite of business applications sold per user per month, hosted by Odoo or by you, with a free single-app tier, a company of 8,000 people and a partner network behind it. It also has a free Community edition you can download and host yourself, which does not carry the full accounting of the Enterprise edition sold on odoo.com. SORlean is a free system of record that puts every business rule in a PostgreSQL database you own, generates the interface from it, and costs you implementation work rather than seats. The choice is between renting a finished suite your company adapts to and owning a complete foundation your implementer shapes to your company. For a company of 20 to 50 people we think the second is the better choice, and this page says why: everything Odoo ships that SORlean does not is work on the same schema, scoped into the plan, while what SORlean gives you, rules the database enforces for every program, no seats and a system you own, cannot be added to Odoo at any price.

## When Odoo is still the reasonable choice

- You want one application this afternoon, on Odoo's free single-app plan, with no implementer and no intention of running the company on it.
- You are already deep in Odoo Enterprise with custom modules that work, and the cost of moving outweighs the seats you pay for; in that case the question is when, not whether, and the first FAQ below covers the move.

That is the whole list. The other reasons usually given for Odoo, more apps, hosting, Peppol from inside the product, a visual customiser, more countries, are listed below with what each one takes on SORlean, because none of them is a reason to rent the rules of your business.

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

## What Odoo ships that SORlean does not, and what it takes to add it

Every Odoo app is a set of tables, rules and screens. SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that: tables that follow the conventions, rules the database enforces, screens generated from the contract, with a migration and tests. The [prompt library](/prompts) holds ready-made ones, and [Extending SORlean](/docs/extending) has the rules.

- **Apps SORlean does not cover today: helpdesk, e-signature, rental, field service, planning, appointments.** Each is an extension prompt on the schema you already have, written and tested by the implementer inside the monthly plan, and shaped to how your company actually does it rather than to Odoo's version of it. Payroll is the exception: SORlean leaves it to your payroll provider on purpose, and so do most companies of this size.
- **Peppol transmission from inside the product.** The [Peppol extension](/docs/ext-peppol) adds a certified access point; when you invoice on Peppol from day one, it goes into the kickoff scope. Until then SORlean exports the BIS 3 file and your accountant's access point sends it. The [Peppol guide](/guides/peppol-e-invoicing-belgium) sets out what the Belgian obligation asks of a small company.
- **A vendor-hosted service.** Your implementer runs SORlean on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan. You get the same service without the vendor between you and your data.
- **Odoo Studio.** On SORlean a new field is a custom field with no schema change; a new rule or a new entity is a request to the implementer or a prompt to an agent, delivered as a migration with a test, and enforced for every program afterwards. Studio changes a screen; it cannot make a rule hold for an integration that writes to the database.
- **More countries.** A [localisation pack](/docs/localisation) is a chart of accounts, tax regimes, VAT return grids and statement layouts built from the official sources; adding a jurisdiction is a bounded piece of work the documentation describes, reviewed by an accountant in that country. Five ship today; the next one is work in the scope, not a reason to choose a different product.

## Where SORlean is the better choice

- **The rules are enforced for every caller.** In SORlean a confirmed order cannot be edited, a posted invoice cannot change and a salesperson sees only their rows because the database refuses, whatever application or agent asks. In Odoo the rules live in the application; an integration or script that reaches the database directly is not bound by them.
- **Cost does not follow headcount.** Odoo charges per paying user, and counts employee records without a user as paying users for HR purposes. SORlean has no seats: the twenty-fifth or fiftieth person costs nothing in software. The [cost page](/cost) has a worked example.
- **The whole product under one open licence.** Odoo's Community edition is free to download and host yourself under the LGPL, and that is a real option. But Odoo's own editions page puts comprehensive accounting (the general ledger, bank reconciliation, the localisations and the reports), Studio and many of the apps a company of this size wants on the Enterprise side, which is usable only with a subscription. SORlean is MIT throughout, accounting and statutory statements included: there is no edition you pay to unlock.
- **Leaving is a copy, not a project.** A SORlean installation is a standard PostgreSQL database and a set of SQL files any implementer can read. Odoo Online lets you download a backup, but reading it requires Odoo.
- **AI agents under the same rules as people.** A SORlean agent is a user with a scoped key and a named human principal; the database refuses it exactly as it refuses a person, and the assistant answers from the books under the asker's own rights. You can check this in the demo as Robo, the read-only agent.

## The limits of SORlean to know

SORlean is not a hosted service: you run it, or your implementer runs it, on hosting you control. It does no payroll. VAT returns, SEPA files and e-invoices are produced for you to transmit, not sent. Localisation exists for Belgium, France, the United Kingdom, Luxembourg and the Netherlands only, and an accountant should review the pack before you keep statutory books on it. There is no capacity planning, kits are not expanded when sold and the storefront ships a test payment flow rather than a payment provider. The screens exist and are tested, but the product is the system of record and most companies get screens shaped for them. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can we start on Odoo's free plan and move to SORlean later?
You can, and many companies start with one Odoo app for free. Moving later means exporting your data from the Odoo backup and loading it into SORlean's tables, which your implementer scopes as part of the implementation. The rules you configured in Odoo do not move; they are rewritten as SQL, which is also the moment to decide which of them you still want.

### Odoo has a free edition too. Does that not make it free as well?
Odoo Community can be downloaded and self-hosted free of charge; the Licence row above says so. What it does not include is the Enterprise edition's accounting, with the general ledger, bank reconciliation, localisations and reports, nor Studio and a number of other apps; Odoo's editions page lists which app sits on which side. A company of 20 to 50 people that wants its books in the system therefore ends up on Enterprise, priced per user. SORlean's accounting, statutory statements and VAT returns are in the free product.

### Is SORlean cheaper than Odoo?
For the software, always: SORlean is free and Odoo is priced per paying user per month. For the whole, in the worked example on the [cost page](/cost), 25 people over two years cost £86,000 on a per-seat route with an integrator's implementation and £51,480 on SORlean on ADSYME's standard terms, with the most expensive year under the fully loaded cost of a junior employee. Fill in the comparator with your own numbers; the gap widens with every person you hire.

### Does SORlean have as many apps as Odoo?
Odoo lists more applications, and SORlean does not need to match the list to be the better choice. SORlean ships sales, purchasing, stock, manufacturing, accounting with statutory statements for five countries, people without payroll, projects, point of sale, a web shop and marketing, all on one schema. Any app on Odoo's list can be prompted into existence on that schema as an extension, shaped to your company, and it then obeys the same rules as everything else. The question is not how many apps a vendor sells but who owns the rules when the app exists.

### Can SORlean send e-invoices over Peppol like Odoo does?
Yes, through the [Peppol extension](/docs/ext-peppol), which adds a certified access point as implementation work; if you invoice on Peppol from day one it goes into the kickoff. Out of the box SORlean exports the BIS 3 file and your accountant's access point transmits it, which is how most companies of this size already work.
:::

## Sources

- Odoo, "Odoo Pricing | Discover Odoo Plans", https://www.odoo.com/pricing, checked December 2026
- Odoo, "Licenses — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/legal/licenses.html, checked December 2026
- Odoo, "Odoo Enterprise vs Community | Odoo Editions Comparison", https://www.odoo.com/page/editions, checked December 2026
- Odoo, "External JSON-2 API — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/developer/reference/external_api.html, checked December 2026
- Odoo, "Electronic invoicing (EDI) — Odoo 19.0 documentation", https://www.odoo.com/documentation/19.0/applications/finance/accounting/customer_invoices/electronic_invoicing.html, checked December 2026
- Odoo, "About Us", https://www.odoo.com/page/about-us, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
