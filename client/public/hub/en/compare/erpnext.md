# SORlean and ERPNext

This page is for the owner or operations manager of a company of 20 to 50 people who wants open-source software and has found ERPNext, or has been shown it by a technical colleague. Both products are open source and both can be run on your own servers, so the differences are finer than with a per-seat suite. By the end you will know how the two licences differ, how each one is hosted and paid for, where the rules of the business live in each, and in which narrow cases ERPNext is still the reasonable pick. Every fact about ERPNext comes from Frappe's own pages and is dated.

## In short

ERPNext is a complete open-source suite built on the Frappe framework, published under the GPL v3, with its own screens, a low-code builder and a hosting service, Frappe Cloud, priced by server size rather than by user. SORlean is an open-source system of record under the MIT licence whose rules live in a PostgreSQL database and whose screens are generated from it, meant to be shaped to a company by an implementer. The choice is between installing a finished suite your company adapts to and owning a foundation your implementer shapes to your company. For a company of 20 to 50 people we think the second is the better choice, and this page says why: everything ERPNext ships that SORlean does not is work on the same schema, scoped into the plan, while what SORlean gives you, rules the database enforces for every program, extensions you own outright under the MIT licence and an implementer's ceiling on yearly cost, cannot be added to ERPNext.

## When ERPNext is still the reasonable choice

- You want a complete suite installed this week, on Frappe Cloud from US$ 10 a month, used exactly as delivered, with no implementer and nobody who will shape it to your company.
- You already run ERPNext with custom Frappe apps that work and a person in-house who maintains them; in that case the question is when, not whether, and the third FAQ below covers that person.

That is the whole list. The other reasons usually given for ERPNext, a finished application, payroll, vendor hosting, a low-code builder, more countries, are listed below with what each one takes on SORlean, because none of them is a reason to keep the rules of your business in one application's code.

## Choose SORlean if

- You want the rules of the business enforced in the database for every application and agent, not in one application's code.
- You want the MIT licence: no copyleft obligations on the extensions you or your implementer write.
- You expect a bespoke set of screens for your people, generated from the system of record rather than adapted from a suite.
- You run companies in Belgium, France, the United Kingdom, Luxembourg or the Netherlands and want statutory statements and VAT layouts for them out of the box.
- You will let AI agents act on the system and want them refused by the same rules as people, with a named human responsible.
- You want an implementer's commitment on yearly cost rather than a hosting bill plus whatever support you can find.

## The facts side by side

:::matrix ERPNext and SORlean on the nine questions a buyer should ask, checked December 2026
Property | ERPNext | SORlean
Licence | GNU General Public License v3; source on GitHub | MIT, the whole product
Pricing model | Software free; Frappe Cloud hosting from US$ 10 a month for a shared site and from US$ 40 a month for a server, with no per-user fee; implementation by Frappe or a service provider | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Self-hosted anywhere, or on Frappe Cloud (vendor hosted) | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In the application's Python code and its document definitions (DocTypes); the database stores them | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | Your own database when self-hosted; REST API for every document | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Low-code, no-code builder for forms and fields; custom apps in Python on the Frappe framework | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | Frappe's own services or a service provider; the documentation says running, implementing and supporting it "is not an easy task" | Your implementer (ADSYME or another) or your own technical person
API and AI agents | REST and RPC API (v1 and v2) for every document and whitelisted method | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | The vendor's page says it works "for almost any industry and country"; coverage for BE, FR, NL and GB not verified on an official page | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

Two notes on the cells. The Frappe Cloud pricing page says its US$ 5 a month plan closed to new customers on 1 December 2026, and that "Product Warranty" means support from Frappe engineers for fixing bugs in the apps and the platform, not functional support. ERPNext's open-source page lists among the advantages that you can host it anywhere, including your own server, to keep ownership and privacy of the data; it adds that running, implementing and supporting it is work you should plan for.

## What ERPNext ships that SORlean does not, and what it takes to add it

Every ERPNext module is a set of document definitions, rules and screens. SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that: tables that follow the conventions, rules the database enforces, screens generated from the contract, with a migration and tests. The [extension prompts](/docs/extensions) are the pattern, and [Extending SORlean](/docs/extending) the rules.

- **Screens for every module, used as delivered.** ERPNext's screens are the product. SORlean's screens exist and are tested, and most companies get screens shaped for them: that is the kickoff, with a first version in two weeks, and the further iterations sit inside the monthly plan. You get screens made for the way your people work rather than screens your people adapt to.
- **Payroll.** ERPNext lists it among its modules. SORlean leaves payroll to your payroll provider on purpose: pay rules change every year and differ in every country, and a provider carries that for a company of this size. Employees, contracts, time off, attendance and expenses are in SORlean, and the provider's figures are booked in the books like any other journal entry.
- **Hosting from the vendor.** Frappe Cloud hosts ERPNext from US$ 10 a month for a site, with upgrades, backups and monitoring from a dashboard. Your implementer runs SORlean on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan. You get the same service without a vendor between you and your data.
- **A low-code builder inside the product.** ERPNext lets a trained user add fields and forms through its builder. On SORlean a new field is a custom field with no schema change; a new rule or a new entity is a request to the implementer or an extension prompt to a coding agent, delivered as a migration with a test, and enforced for every program afterwards. A builder changes a form; it cannot make a rule hold for a script that writes to the database.
- **Country coverage.** Frappe's page describes ERPNext as working for almost any country. A [localisation pack](/docs/localisation) is a chart of accounts, tax regimes, VAT return grids and statement layouts built from the official sources; adding a jurisdiction is a bounded piece of work the documentation describes, reviewed by an accountant in that country. Five ship today; the next one is work in the scope, not a reason to choose a different product.

## Where SORlean is the better choice

- **Rules the database enforces for everyone.** In SORlean the credit limit, the locked state of a confirmed order and the visibility of a salesperson's rows are refused by PostgreSQL itself. Any program with a connection, including a script or an agent, meets the same refusal. In ERPNext the rules live in the application's Python code; a program that bypasses the application is not bound by them.
- **MIT rather than GPL v3.** The GPL v3 is a copyleft licence: software derived from ERPNext and distributed must be licensed the same way. SORlean's MIT licence puts no such obligation on the extensions or applications your implementer writes for you, which matters if you ever sell or share them.
- **Statutory accounting for the five countries built in.** SORlean ships charts of accounts, tax regimes, statements and VAT returns in the official layouts for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, with Intervat XML and HMRC exports. We could not verify the same scope for ERPNext on an official page.
- **Agents as governed users.** SORlean treats an AI agent as a user with a scoped key and a named human principal, logs what it does and refuses it by the same policies that refuse a person. Some operations, such as approving a vendor bill, are reserved for people.
- **A yearly cost ceiling from the implementer.** With ERPNext you assemble hosting and support yourself or buy them from Frappe. With SORlean the implementer commits that implementation, iterations and maintenance never exceed the fully loaded yearly cost of a junior employee. See the [cost page](/cost).

## The limits of SORlean to know

SORlean is not a hosted service. It does no payroll, which it leaves to your payroll provider on purpose. VAT returns, SEPA files and e-invoices are exported, not transmitted. Localisation covers five countries, and an accountant should review a pack before you keep statutory books with it. FIFO stock is valued as average cost, kits are not expanded when sold, there is no capacity planning and the storefront ships a test-card flow rather than a payment provider. Translations are stored but not shown in lists. The AI assistant and the setup wizard need a language model configured on the server. The complete list is on the [limitations page](/docs/limitations).

:::faq
### Both are open source. What is the practical difference between GPL v3 and MIT for us?
If you only use the software internally and never change it, little. The moment your implementer writes an extension, the difference is real: under the GPL v3 a derived work that is distributed must be licensed the same way, so an extension you later sell, share with a sister company or carry to a new owner comes with that obligation. Under the MIT licence the extensions written for you are yours to do with as you like. For a company that intends to shape the system to itself, which is the whole point of SORlean, that is the licence to be on.

### Can ERPNext's rules be enforced in the database too?
No, not without rebuilding it. ERPNext, like most suites, checks its rules in the application and uses the database as storage, and that design cannot be bolted on afterwards. SORlean is built the other way round: the database holds every rule and every application, including SORlean's own screens, goes through it. That is the single difference most of this page follows from, and it is the one thing on this page that cannot be bought for ERPNext at any price.

### We have a developer who knows Python. Is ERPNext the natural choice?
It is the argument we hear most, and it is not a reason to pick a suite. On ERPNext your developer writes rules in Python that hold only inside the application; on SORlean they write tables, constraints and actions in SQL that hold for every program, with documentation written for people and for coding agents. The habit is different for a few weeks. What they build afterwards is owned outright, tested, and enforced for the screens, the integrations and the agents alike.

### Can we self-host ERPNext for the same hosting cost as SORlean?
Yes, and hosting is not where the cost is. Both run on a small server and a managed database for tens of pounds a month; SORlean's implementer runs the deployment on an account you own for about £20 a month. The difference is everything around it: with ERPNext you assemble implementation and support yourself or buy them from Frappe, while in the worked example on the [cost page](/cost) 25 people over two years cost £51,480 on SORlean on ADSYME's standard terms, a £5,000 kickoff with a first version in two weeks, £2,000 a month for 24 months from the second month, then, from year three and with no lock-in, an optional £1,000 a month, plus about £20 a month of hosting, against £86,000 on a per-seat route with an integrator's implementation. The most expensive year stays under the fully loaded cost of a junior employee.
:::

## Sources

- Frappe, "Open Source | ERPNext", https://docs.frappe.io/erpnext/open-source, checked December 2026
- Frappe, "Open Source Cloud ERP Software | ERPNext", https://frappe.io/erpnext, checked December 2026
- Frappe, "Pricing - Frappe Cloud", https://frappe.io/cloud/pricing, checked December 2026
- Frappe, "Integration - REST API | Framework", https://docs.frappe.io/framework/user/en/guides/integration/rest_api, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
