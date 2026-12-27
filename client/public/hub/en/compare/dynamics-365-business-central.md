# SORlean and Microsoft Dynamics 365 Business Central

This page is for the finance lead or owner of a company of 20 to 50 people whose accountant or IT partner has suggested Business Central, often because the company already runs on Microsoft 365. By the end you will know what Business Central is, how it is licensed and sold, where its rules live, and how that compares with a system of record you own. Every fact about Business Central comes from Microsoft's own pricing page and documentation, and carries the month we checked it.

## In short

Business Central is Microsoft's business management application for small and mid-sized companies, licensed per named user per month in Essentials, Premium and Team Members tiers, run in Microsoft's cloud or on your own servers, and sold and implemented through partners. SORlean is a free system of record whose rules live in a PostgreSQL database you own, with screens generated from it and a cost made of implementation work rather than licences. The choice is between renting a mature application through a partner and adapting your company to it, and owning a foundation your implementer shapes to your company. For a company of 20 to 50 people we think the second is the better choice, and this page says why: everything Business Central ships that SORlean does not is work on the same schema, scoped into the plan, while what SORlean gives you, rules the database enforces for every program, no seats and a system you own, cannot be added to Business Central at any price.

## When Business Central is still the reasonable choice

- Your group or your main customer requires Business Central by policy, for consolidation into their own instance or for an audit framework built on it; the decision was then made elsewhere, and this page tells you what it costs.
- You are already live on Business Central with AL extensions that work and a partner you trust, and the cost of moving outweighs the seats you pay for; in that case the question is when, not whether, and the second FAQ below gives the arithmetic.

That is the whole list. The other reasons usually given for Business Central, a large vendor and its partner channel, the same vendor as Microsoft 365, service orders in the Premium tier, e-invoices sent from the product, a vendor-run cloud, more countries, are listed below with what each one takes on SORlean, because none of them is a reason to rent the rules of your business per named user.

## Choose SORlean if

- You want the rules of the business enforced by the database for every application and agent, and readable by any implementer.
- You do not want the software bill to grow with headcount, including for people who only approve or read.
- You want to own the complete product under an open licence and be able to change implementer without a migration.
- You want screens shaped to your people rather than a general application configured for you.
- You want AI agents to work on the system under the same rules as people, with a named human responsible, and without buying credits for them.
- You accept running a PostgreSQL database, or having your implementer run it, and transmitting statutory files yourself.

## The facts side by side

:::matrix Business Central and SORlean on the nine questions a buyer should ask, checked December 2026
Property | Business Central | SORlean
Licence | Proprietary; per-user subscription; purchase through a partner | MIT, the whole product
Pricing model | Essentials US$ 80, Premium US$ 110, Team Members US$ 8 per user per month paid yearly, on the US pricing page; AI agents need Copilot Credits sold separately | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Business Central online (Microsoft cloud) or on-premises | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In the application (AL code and configuration); the database is the application's store | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | REST API v2.0 for connect apps; your own database on-premises | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Extensions written in AL by a partner; apps from the Microsoft marketplace; standard API fields cannot be extended, a custom API must be copied | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | A Microsoft partner; the pricing page says to contact a partner to purchase | Your implementer (ADSYME or another) or your own technical person
API and AI agents | REST API v2.0 with an OpenAPI specification; Sales Order Agent and Payables Agent on Copilot Credits | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | Microsoft-delivered localisations for Belgium, France, the Netherlands and the United Kingdom, partner localisation for Luxembourg, many more countries; e-documents sent to a configured access point or downloaded | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

A note on the pricing cells. The prices above are the US list prices Microsoft publishes; the page shown to a European buyer is in euros or pounds and may differ, and purchase is through a partner. Essentials covers finance, sales, purchasing, inventory, projects and warehousing; Premium adds service order management and manufacturing. Team Members is a limited licence to read data, approve workflows and update selected information. The two AI agents on the pricing page require Copilot Credits bought separately, either pre-purchased or pay-as-you-go.

## What Business Central ships that SORlean does not, and what it takes to add it

Every Business Central capability is a set of tables, rules and pages, delivered by Microsoft or written in AL by a partner. SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that: tables that follow the conventions, rules the database enforces, screens generated from the contract, with a migration and tests. The [prompt library](/prompts) holds ready-made ones, and [Extending SORlean](/docs/extending) has the rules.

- **A large vendor and a deep partner channel.** What this buys you is continuity: if your partner leaves, another one can take over. SORlean gives you the same continuity without a vendor. The installation is a standard PostgreSQL database and a set of SQL files under the MIT licence, which any implementer or your own technical person can read and continue, with documentation written for people and for coding agents. There is nothing to add; the continuity is in the licence and the plain SQL.
- **The same vendor as Microsoft 365.** Connecting Excel, Outlook or Teams to SORlean is integration work against the generated REST contract, scoped by the implementer inside the monthly plan from an extension prompt. Your books then stay in a database you own rather than in the same vendor's cloud as your mail.
- **Service order management, in the Premium tier.** SORlean ships manufacturing, with bills of materials, work orders and a plant floor. Service orders are an extension prompt on the same schema, built on the contacts, products, stock and invoicing already there, written and tested by the implementer inside the monthly plan and shaped to how your technicians actually work.
- **E-invoices sent from the product.** The [Peppol extension](/docs/ext-peppol) adds a certified access point; when you invoice on Peppol from day one, it goes into the kickoff scope. Until then SORlean exports the BIS 3 file and your accountant's access point sends it. The [Peppol guide](/guides/peppol-e-invoicing-belgium) sets out what the Belgian obligation asks of a small company.
- **A vendor-run cloud.** Business Central online is run by Microsoft. Your implementer runs SORlean on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan. You get the same service without a vendor between you and your data.
- **Country coverage.** Microsoft delivers localisations for many countries and partners add more. A [localisation pack](/docs/localisation) is a chart of accounts, tax regimes, VAT return grids and statement layouts built from the official sources; adding a jurisdiction is a bounded piece of work the documentation describes, reviewed by an accountant in that country. Five ship today; the next one is work in the scope, not a reason to choose a different product.

Payroll is not on this list: SORlean leaves it to your payroll provider on purpose, and the provider's figures are booked in the books like any other journal entry.

## Where SORlean is the better choice

- **Rules enforced below the application.** In SORlean a posted entry cannot be edited and a salesperson sees only their rows because PostgreSQL refuses, whoever asks. In Business Central the rules live in the application and its extensions; a program reaching the database directly is not bound by them.
- **No per-user cost, including for occasional users.** Business Central charges per named user, with a reduced Team Members licence for people who read and approve. SORlean has no seats, so the warehouse hand who scans and the manager who only approves cost nothing in software. The [cost page](/cost) has the arithmetic.
- **An open licence on the whole product.** Business Central is proprietary and licensed by subscription. SORlean is MIT: your company holds the code, the schema and the data, and can hand them to any implementer.
- **Extending the model and the API in one place.** Microsoft's documentation says the standard API cannot be extended with additional fields; a custom API must be copied and modified. In SORlean a new column or table appears in the generated API contract on the next build, and custom fields need no schema change at all.
- **Agents as users, with a human principal.** In SORlean an agent holds a scoped key, acts under a named person's responsibility, is logged, and is refused by the same policies as people; approving a vendor bill stays with a human. Business Central's agents are a vendor feature paid with credits.

## The limits of SORlean to know

SORlean is not a hosted service: you or your implementer run it on hosting you control. It does no payroll, which it leaves to your payroll provider on purpose, and no service order management out of the box. VAT returns, SEPA files and e-invoices are produced for you to transmit, not sent. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the pack before statutory books are kept on it. There is no capacity planning, kits are not expanded when sold, and the storefront ships a test payment flow rather than a payment provider. The screens exist and are tested, but most companies get screens shaped for them. The full list is on the [limitations page](/docs/limitations).

:::faq
### Our accountant works in Business Central. Does that settle it?
No. It is the argument we hear most, and it is not a reason to pay per named user for the rules of your business. An accountant who knows a tool closes the books faster inside it, but most accountants work from exports and statements, and SORlean produces the statements and VAT returns in the official layouts for its five countries. Ask them to review the localisation pack for your country, which is required anyway before statutory books are kept on it. If they prefer to work inside the system, they get a seat, and a seat costs nothing.

### Is SORlean really cheaper than Business Central for 25 people?
Yes. For the software, always: SORlean has no licence and Business Central charges per named user per month, plus Copilot Credits for its agents and a partner's implementation. For the whole, in the worked example on the [cost page](/cost), 25 people over two years cost £86,000 on a per-seat route with an integrator's implementation and £51,480 on SORlean on ADSYME's standard terms: a £5,000 kickoff with a first version in two weeks, £2,000 a month for 24 months from the second month, then, from year three and with no lock-in, an optional £1,000 a month, with about £20 a month of hosting. The most expensive year stays under the fully loaded cost of a junior employee, and the gap widens with every person you hire.

### Can SORlean connect to Excel, Outlook and Teams?
Yes, as integration work your implementer scopes inside the monthly plan. SORlean exposes everything through a REST API with a generated contract, and the AI assistant answers questions from the books under the asker's own rights. The one thing such a connection cannot do on SORlean is bend a rule: a spreadsheet that tries to change a confirmed order, or a bot that tries to edit a posted invoice, is refused by the database like anyone else, which is not something a vendor's integration gives you.

### What about on-premises Business Central versus self-hosted SORlean?
Both can run on your own servers, and only one of them is yours when it does. Business Central on-premises still needs per-user licences bought through a partner and Microsoft's own server and SQL Server requirements. SORlean needs PostgreSQL 15 or later and a small Python process, is licensed MIT, and is run by your implementer on an account you own for about £20 a month; the choice of host is yours and the licence cost is zero.
:::

## Sources

- Microsoft, "Dynamics 365 Business Central pricing", https://www.microsoft.com/en-us/dynamics-365/products/business-central/pricing, checked December 2026
- Microsoft Learn, "Deployment of Dynamics 365 Business Central", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/deployment/deployment, checked December 2026
- Microsoft Learn, "Country/regional availability and supported languages", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/compliance/apptest-countries-and-translations, checked December 2026
- Microsoft Learn, "Use e-documents in the sales process", https://learn.microsoft.com/en-us/dynamics365/business-central/finance-how-use-edocuments, checked December 2026
- Microsoft Learn, "API (v2.0) for Dynamics 365 Business Central", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/api-reference/v2.0/, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
