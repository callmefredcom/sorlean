# SORlean and Exact Online

This page is for the owner or finance lead of a Belgian or Dutch company of 20 to 50 people that keeps its books in Exact Online, or whose accountant does, and is now looking at stock, orders and projects on top. By the end you will know what Exact Online offers at each tier, what it costs as the company grows, where its rules live, and when it remains the right choice. Every fact about Exact comes from Exact's own Belgian pricing pages and documentation, with the month we checked.

## In short

Exact Online is cloud accounting and business software from a Dutch vendor, sold as monthly subscriptions in tiers, with a fixed number of users and administrations included and a price per extra user. SORlean is a free system of record whose rules live in a PostgreSQL database you own, covering books, orders, stock, people and projects in one place, and costing implementation work rather than subscriptions. Exact is the accountant's tool many companies already have; SORlean is the single system the company runs on, with the books as one of its domains.

## Choose Exact Online if

- Your accountant works in Exact Online and you want to keep the books where they are.
- Your need is accounting and invoicing, perhaps with trade, and a packaged cloud tool fits it.
- You want a vendor-hosted service with bank links, Peppol sending and receiving and VAT returns prepared in the product.
- You want AI agents from the vendor that process purchase invoices and match bank transactions inside the books.
- You are below the user counts and invoice volumes the tiers include and expect to stay there.
- You prefer adding partner apps from a marketplace to having anything built for you.

## Choose SORlean if

- Your orders, stock, projects and people have outgrown the accounting tool and you want one system of record for all of them.
- You want the cost to stop following users, administrations and invoice volumes.
- You want the rules of the business, from credit limits to who sees what, enforced in one database for every application and agent.
- You run entities in more than one of Belgium, France, the United Kingdom, Luxembourg and the Netherlands and want them in one system.
- You want screens shaped to your people and an implementer who commits to a yearly cost ceiling.
- You accept that statutory files are exported for you to transmit, and that your implementer runs the database.

## The facts side by side

:::matrix Exact Online and SORlean on the nine questions a buyer should ask, checked December 2026
Property | Exact Online | SORlean
Licence | Proprietary; subscription | MIT, the whole product
Pricing model | Monthly tiers; Boekhouden (accounting) in Belgium from € 49 to € 299 a month, Handel (trade) from € 269 to € 699 a month, with one or two users included and € 23 to € 65 a month per extra user; invoice and booking-line volumes capped per tier | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Vendor hosted (cloud only) | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In the vendor's application | In the PostgreSQL database: constraints, triggers, row-level policies, actions
Data access and export | Financial data import and export in every tier; REST API with per-division access; Volume Packs at € 250 a month for above-average API traffic on Premium | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Flexible set-up and own fields in the Premium tier; partner add-ons from the app store | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | Self-service ordering online, Exact's experts, accountants, partner add-ons | Your implementer (ADSYME or another) or your own technical person
API and AI agents | REST API (api/v1, per division); vendor AI agents for purchase invoices, bank matching, debtor management and support | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; MCP server
Countries and e-invoicing | Belgian and Dutch editions; Peppol sending and receiving in every accounting tier; VAT and ICP returns prepared in the product | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

Notes on the cells. On the Belgian accounting page, Essentials (€ 49 a month) includes one user, one administration, one bank link and 25 sales invoices a month and cannot be extended; Plus (€ 99) includes two users, two administrations and 100 invoices; Professional (€ 159) and Premium (€ 299) include two users and unlimited invoices, with multi-company reporting in Premium only. An extra user is € 23 a month on Plus and Professional and € 49 on Premium. On the Belgian trade page, Essentials (€ 269), Plus (€ 449), Professional (€ 599) and Premium (€ 699) each include one user and two administrations, with an extra user at € 26, € 35, € 43 and € 65 a month respectively; point of sale and web shop links are partner add-ons. Both pages say adjusted tariffs apply from the first invoice date in 2027.

## Where Exact Online is the better choice

- **Books your accountant already keeps.** Exact's pages say the accountant links to your administration from their own licence in every tier. If the accountant's workflow is the constraint, Exact removes it.
- **Hosted, with returns prepared in the product.** Exact prepares VAT and ICP returns, sends and receives Peppol e-invoices and links to banks, all inside a service the vendor runs. SORlean produces the files and you or your access point transmit them, on hosting you control.
- **AI inside the books today.** Exact's pages describe agents that process purchase invoices, match bank transactions and manage debtors. SORlean reconciles bank statements you import or fetch through one PSD2 provider, and its assistant answers questions from the books under your rights and drafts expenses from receipts; it has no agent of its own for purchase invoices or debtors.
- **Nothing to build.** Exact is ordered online and used as is, with partner apps for point of sale or a web shop. SORlean assumes an implementation.
- **A small company that stays small.** If one administration, two users and a hundred invoices a month describe you for the next five years, a subscription at the lower tiers is simpler than any system of record.

## Where SORlean is the better choice

- **One system for books, orders, stock, people and projects.** In Exact, trade and accounting are separate subscriptions with separate user prices, and point of sale and web shops are partner add-ons. In SORlean they are domains of the same database: confirming an order reserves stock, delivering it updates the order, invoicing it posts the entry, in one transaction.
- **Cost that does not follow users, administrations or volumes.** Exact's tiers include a fixed number of users and administrations and charge per extra one; the Essentials tier cannot be extended at all, and invoice counts are capped by tier. SORlean has no seats, no per-administration fee and no volume cap in its licence. The [cost page](/cost) has a worked example for 25 people.
- **Rules enforced for every caller.** A salesperson in SORlean sees only their orders, a customer never sees a cost price, and a posted invoice cannot be edited, because the database refuses, whether a screen, an integration or an agent asks. Exact enforces its rules inside its own application.
- **You hold the data and the rules.** Exact exports your financial data; SORlean gives you the whole database, plus the rules as readable SQL, under an open licence. Changing implementer is a handover, not a migration.
- **Several countries in one system.** SORlean runs companies in Belgium, France, the United Kingdom, Luxembourg and the Netherlands side by side, each with its own chart of accounts and VAT layouts, as the demo shows with three companies. Exact sells Belgian and Dutch editions.

## The limits of SORlean to know

SORlean is not a hosted service and does no payroll. VAT returns, SEPA files and e-invoices are generated, not transmitted; there is no EC sales list, Belgian annual client listing or Intrastat. Bank feeds use one PSD2 provider and sync on demand, and CODA information records are not parsed. Localisation covers five countries and an accountant should review the pack before statutory books are kept on it. Depreciation follows calendar years, each account sits on one fixed statement line, FIFO is valued as average cost and the storefront ships a test-card flow rather than a payment provider. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can we keep Exact for the books and run everything else on SORlean?
You can, and some companies start that way. SORlean posts its own journal entries, so you would either export them to Exact or keep two sets of books, which is the reconciliation cost this hub warns about elsewhere. Most companies that take this route plan to move the books across once the accountant has reviewed SORlean's localisation pack.

### Will our accountant accept SORlean?
Ask them. SORlean produces statutory statements and VAT returns in the official Belgian, French, British, Luxembourg and Dutch layouts, with Intervat XML and HMRC exports, and the accountant can be given a read-only seat. The limitations page is honest about what is simplified, and the pack should be reviewed by an accountant before you rely on it.

### Is SORlean cheaper than Exact Online?
The software is free, so the comparison is between Exact's subscriptions and SORlean's implementation and maintenance. For a company that needs trade and accounting with several users, Exact's monthly tiers plus extra users add up quickly; SORlean's cost is a scoped project plus a yearly budget capped at a junior employee's loaded cost. Put your own numbers in the comparator on the [cost page](/cost).

### Does SORlean file our VAT return like Exact does?
It prepares the return in the official layout and exports it, including Intervat XML for Belgium and an HMRC MTD export for the United Kingdom. Submitting it is done by you or your accountant on the tax portal. Exact's pages describe preparing the return inside the product; check with Exact how submission works for your country.
:::

## Sources

- Exact, "Vergelijk alle prijzen van Exact voor Boekhouden" (Belgium), https://www.exact.com/benl/bedrijven/boekhouden/features-en-prijzen, checked December 2026
- Exact, "Vergelijk features en prijzen van Exact voor Handel" (Belgium), https://www.exact.com/benl/bedrijven/handel/features-en-prijzen, checked December 2026
- Exact, "Exact Online REST API - Reference documentation", https://start.exactonline.be/docs/HlpRestAPIResources.aspx, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
