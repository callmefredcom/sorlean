# SORlean and ERPNext

This page is for the owner or operations manager of a company of 20 to 50 people who wants open-source software and has found ERPNext, or has been shown it by a technical colleague. Both products are open source and both can be run on your own servers, so the differences are finer than with a per-seat suite. By the end you will know how the two licences differ, how each one is hosted and paid for, where the rules of the business live in each, and when ERPNext is the better pick. Every fact about ERPNext comes from Frappe's own pages and is dated.

## In short

ERPNext is a complete open-source suite built on the Frappe framework, published under the GPL v3, with its own screens, a low-code builder and a hosting service, Frappe Cloud, priced by server size rather than by user. SORlean is an open-source system of record under the MIT licence whose rules live in a PostgreSQL database and whose screens are generated from it, meant to be shaped to a company by an implementer. ERPNext is the finished application you install; SORlean is the foundation you build on.

## Choose ERPNext if

- You want a finished application with screens for every module, installed and used as delivered.
- You need payroll, which ERPNext lists among its modules and SORlean does not do.
- You want a hosting service from the vendor, with a bug-fixing warranty, priced by compute rather than per person.
- Your technical colleague already knows Python and the Frappe framework.
- You want to customise forms and workflows through the product's own low-code builder.
- You operate outside the five countries SORlean localises and want the vendor's broad country coverage.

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

## Where ERPNext is the better choice

- **A finished application.** ERPNext ships screens for accounts, invoicing, sales, procurement, stock, manufacturing, projects, point of sale, HR and payroll, ready to use after installation. SORlean's screens exist and are tested, but the product is the system of record and the expectation is that screens are shaped for you.
- **Payroll.** ERPNext lists payroll among its modules. SORlean does not do payroll and does not plan to.
- **Hosting from the vendor without a per-user fee.** Frappe Cloud hosts ERPNext from US$ 10 a month for a site, with upgrades, backups and monitoring handled from a dashboard. SORlean has no hosted offer; you or your implementer run it.
- **A low-code builder inside the product.** ERPNext lets a trained user add fields and forms through its own builder. SORlean's custom fields need no schema change, but a new rule or a new entity is SQL work.
- **Country coverage.** Frappe's page describes ERPNext as working for almost any country. SORlean localises five, and says so.

## Where SORlean is the better choice

- **Rules the database enforces for everyone.** In SORlean the credit limit, the locked state of a confirmed order and the visibility of a salesperson's rows are refused by PostgreSQL itself. Any program with a connection, including a script or an agent, meets the same refusal. In ERPNext the rules live in the application's Python code; a program that bypasses the application is not bound by them.
- **MIT rather than GPL v3.** The GPL v3 is a copyleft licence: software derived from ERPNext and distributed must be licensed the same way. SORlean's MIT licence puts no such obligation on the extensions or applications your implementer writes for you, which matters if you ever sell or share them.
- **Statutory accounting for the five countries built in.** SORlean ships charts of accounts, tax regimes, statements and VAT returns in the official layouts for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, with Intervat XML and HMRC exports. We could not verify the same scope for ERPNext on an official page.
- **Agents as governed users.** SORlean treats an AI agent as a user with a scoped key and a named human principal, logs what it does and refuses it by the same policies that refuse a person. Some operations, such as approving a vendor bill, are reserved for people.
- **A yearly cost ceiling from the implementer.** With ERPNext you assemble hosting and support yourself or buy them from Frappe. With SORlean the implementer commits that implementation, iterations and maintenance never exceed the fully loaded yearly cost of a junior employee. See the [cost page](/cost).

## The limits of SORlean to know

SORlean is not a hosted service. It does no payroll. VAT returns, SEPA files and e-invoices are exported, not transmitted. Localisation covers five countries, and an accountant should review a pack before you keep statutory books with it. FIFO stock is valued as average cost, kits are not expanded when sold, there is no capacity planning and the storefront ships a test-card flow rather than a payment provider. Translations are stored but not shown in lists. The AI assistant and the setup wizard need a language model configured on the server. The complete list is on the [limitations page](/docs/limitations).

:::faq
### Both are open source. What is the practical difference between GPL v3 and MIT for us?
If you only use the software internally, little. If your implementer writes extensions you later want to share, sell or carry to another company, the GPL v3 requires derived works that are distributed to be licensed the same way; the MIT licence does not. Ask your implementer which of your customisations might ever leave the company.

### Can ERPNext's rules be enforced in the database too?
Not as a design principle. ERPNext, like most suites, checks its rules in the application and uses the database as storage. SORlean is built the other way round: the database holds every rule and every application, including SORlean's own screens, goes through it. That is the single difference most of this page follows from.

### We have a developer who knows Python. Is ERPNext the natural choice?
It is a reasonable one: ERPNext and its framework are Python, and your developer can extend them in a language they know. SORlean's server is also Python, but its rules are SQL, and your developer would write tables, constraints and functions. The documentation is written for people and for AI coding agents, which shortens the learning curve, but it is a different habit.

### Can we self-host ERPNext for the same hosting cost as SORlean?
Yes. Both run on a server you rent; a managed database and a small server cost tens of euros a month for either. Frappe Cloud is an option for ERPNext that SORlean does not have; for SORlean, your implementer runs the deployment on an account you own.
:::

## Sources

- Frappe, "Open Source | ERPNext", https://docs.frappe.io/erpnext/open-source, checked December 2026
- Frappe, "Open Source Cloud ERP Software | ERPNext", https://frappe.io/erpnext, checked December 2026
- Frappe, "Pricing - Frappe Cloud", https://frappe.io/cloud/pricing, checked December 2026
- Frappe, "Integration - REST API | Framework", https://docs.frappe.io/framework/user/en/guides/integration/rest_api, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
