# SORlean and Microsoft Dynamics 365 Business Central

This page is for the finance lead or owner of a company of 20 to 50 people whose accountant or IT partner has suggested Business Central, often because the company already runs on Microsoft 365. By the end you will know what Business Central is, how it is licensed and sold, where its rules live, and how that compares with a system of record you own. Every fact about Business Central comes from Microsoft's own pricing page and documentation, and carries the month we checked it.

## In short

Business Central is Microsoft's business management application for small and mid-sized companies, licensed per named user per month in Essentials, Premium and Team Members tiers, run in Microsoft's cloud or on your own servers, and sold and implemented through partners. SORlean is a free system of record whose rules live in a PostgreSQL database you own, with screens generated from it and a cost made of implementation work rather than licences. One is a mature application with a large partner channel; the other is a foundation shaped to your company by an implementer.

## Choose Business Central if

- You want a product from a large vendor with a published roadmap, a partner channel in every country and a certification programme for consultants.
- Your company lives in Microsoft 365 and you want the business application from the same vendor.
- You need service order management or manufacturing from the vendor, which the Premium tier includes.
- You want a vendor-run cloud with the option to deploy on your own servers if policy requires it.
- You want e-invoices sent to an access point from inside the product, through its e-documents framework.
- You are comfortable with a per-user subscription and a partner implementing and supporting it.

## Choose SORlean if

- You want the rules of the business enforced by the database for every application and agent, and readable by any implementer.
- You do not want the software bill to grow with headcount, including for people who only approve or read.
- You want to own the complete product under an open licence and be able to change implementer without a migration.
- You want screens shaped to your people rather than a general application configured for you.
- You want AI agents to work on the system under the same rules as people, with a named human responsible.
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

## Where Business Central is the better choice

- **A large vendor and a deep partner channel.** Business Central comes from Microsoft with a published roadmap, a marketplace of partner apps and certifications for consultants and developers. SORlean is implemented by ADSYME or another implementer reading open SQL; the ecosystem is smaller.
- **The same vendor as Microsoft 365.** If your company already runs on Outlook, Excel and Teams, the business application comes from the same vendor. SORlean is independent of any office suite; connecting one is integration work.
- **Service and manufacturing from the vendor.** The Premium tier includes service order management and manufacturing. SORlean has manufacturing (bills of materials, work orders, plant floor) but no service order management.
- **E-invoices transmitted from the product.** Business Central's e-documents framework can send a document to a configured access point when you post it. SORlean exports the file and your access point transmits it.
- **Country coverage.** Microsoft delivers localisations for many countries and partners add more. SORlean ships five.

## Where SORlean is the better choice

- **Rules enforced below the application.** In SORlean a posted entry cannot be edited and a salesperson sees only their rows because PostgreSQL refuses, whoever asks. In Business Central the rules live in the application and its extensions; a program reaching the database directly is not bound by them.
- **No per-user cost, including for occasional users.** Business Central charges per named user, with a reduced Team Members licence for people who read and approve. SORlean has no seats, so the warehouse hand who scans and the manager who only approves cost nothing in software. The [cost page](/cost) has the arithmetic.
- **An open licence on the whole product.** Business Central is proprietary and licensed by subscription. SORlean is MIT: your company holds the code, the schema and the data, and can hand them to any implementer.
- **Extending the model and the API in one place.** Microsoft's documentation says the standard API cannot be extended with additional fields; a custom API must be copied and modified. In SORlean a new column or table appears in the generated API contract on the next build, and custom fields need no schema change at all.
- **Agents as users, with a human principal.** In SORlean an agent holds a scoped key, acts under a named person's responsibility, is logged, and is refused by the same policies as people; approving a vendor bill stays with a human. Business Central's agents are a vendor feature paid with credits.

## The limits of SORlean to know

SORlean is not a hosted service: you or your implementer run it on hosting you control. It does no payroll and no service order management. VAT returns, SEPA files and e-invoices are produced for you to transmit, not sent. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the pack before statutory books are kept on it. FIFO stock is valued as average cost, there is no capacity planning, kits are not expanded when sold, and the storefront ships a test-card flow rather than a payment provider. The screens exist and are tested, but most companies get screens shaped for them. The full list is on the [limitations page](/docs/limitations).

:::faq
### Our accountant works in Business Central. Does that settle it?
It is a real argument: an accountant who knows the tool closes your books faster. Ask them two questions. Whether they would review SORlean's localisation pack for your country, which is required anyway before statutory books are kept on it; and whether they need to work inside your system or can work from its exports and statements. Many accountants do the latter.

### Is SORlean really cheaper than Business Central for 25 people?
The software is: SORlean has no licence and Business Central charges per user per month. The total depends on your implementation scope on either side, since Business Central is also implemented by a partner. The implementer behind SORlean commits to a yearly ceiling equal to a fully loaded junior employee; put your own numbers in the comparator on the [cost page](/cost).

### Can SORlean connect to Excel, Outlook and Teams?
SORlean exposes everything through a REST API with a generated contract, and the AI assistant answers questions from the books. Connecting Excel or a Teams bot to that API is integration work your implementer scopes; it is not a built-in product feature as it is on Microsoft's side.

### What about on-premises Business Central versus self-hosted SORlean?
Both can run on your own servers. Business Central on-premises still needs per-user licences bought through a partner and Microsoft's own server and SQL Server requirements. SORlean needs PostgreSQL 15 or later and a small Python process, and is licensed MIT, so the choice of host is yours and the licence cost is zero.
:::

## Sources

- Microsoft, "Dynamics 365 Business Central pricing", https://www.microsoft.com/en-us/dynamics-365/products/business-central/pricing, checked December 2026
- Microsoft Learn, "Deployment of Dynamics 365 Business Central", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/deployment/deployment, checked December 2026
- Microsoft Learn, "Country/regional availability and supported languages", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/compliance/apptest-countries-and-translations, checked December 2026
- Microsoft Learn, "Use e-documents in the sales process", https://learn.microsoft.com/en-us/dynamics365/business-central/finance-how-use-edocuments, checked December 2026
- Microsoft Learn, "API (v2.0) for Dynamics 365 Business Central", https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/api-reference/v2.0/, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
