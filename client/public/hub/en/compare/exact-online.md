# SORlean and Exact Online

This page is for the owner or finance lead of a company of 20 to 50 people that keeps its books in Exact Online, or whose accountant does, and is now looking at stock, orders and projects on top. By the end you will know what Exact Online offers at each tier, what it costs as the company grows, where its rules live, and what each thing it does takes on SORlean. Every fact about Exact comes from Exact's own Belgian pricing pages and documentation, with the month we checked.

## In short

Exact Online is cloud accounting and business software from a Dutch vendor, sold as monthly subscriptions in tiers, with a fixed number of users and administrations included and a price per extra user. SORlean is a free system of record whose rules live in a PostgreSQL database you own, covering books, orders, stock, people and projects in one place, and costing implementation work rather than subscriptions. Exact is the accountant's tool many companies already have; SORlean is the single system the company runs on, with the books as one of its domains. For a company of 20 to 50 people we think SORlean is the better choice, and this page says why: everything Exact ships that SORlean does not is work on the same schema, scoped into the plan, while what SORlean gives you, rules the database enforces for every program, no seats and a system you own, cannot be added to Exact at any price.

## When Exact Online is still the reasonable choice

- Your accountant insists on keeping the books in Exact and you do not want that conversation. Even then, SORlean's answer is a read-only seat for the accountant and exports of the journal, which is how most accountants already receive a client's books.
- You are one person, or two, who needs invoicing and a VAT return and nothing else, and will for years; a subscription at the lowest tier is simpler than any system of record.

That is the whole list. The other reasons usually given for Exact, returns prepared in the product, Peppol from inside it, bank links, vendor hosting, AI in the books, a marketplace of partner apps, are listed below with what each one takes on SORlean, because none of them is a reason to rent the rules of your business.

## Choose SORlean if

- Your orders, stock, projects and people have outgrown the accounting tool and you want one system of record for all of them, with the books inside it.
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

## What Exact Online ships that SORlean does not, and what it takes to add it

Everything Exact does is tables, rules and screens, and SORlean's schema is built so that an implementer, or a coding agent working from a carefully written prompt, adds exactly that: tables that follow the conventions, rules the database enforces, screens generated from the contract, with a migration and tests. The [prompt library](/prompts) holds ready-made ones, and [Extending SORlean](/docs/extending) has the rules. Nothing prevents an implementer from shaping SORlean to the exact requirements of a company; the list below is the scope of that work, not a list of reasons to choose Exact.

- **Returns prepared and submitted from the product.** SORlean prepares the VAT return in the official layout for each of its five countries, with Intervat XML and an HMRC MTD export, and you or your accountant submit it on the portal. The ICP return (the EC sales list) is not in SORlean today; it is a report on journal lines the database already holds, an extension prompt on the same schema inside the monthly plan.
- **Peppol sending and receiving inside the product.** The [Peppol extension](/docs/ext-peppol) adds a certified access point and drafts received supplier invoices as bills; when you invoice on Peppol from day one, it goes into the kickoff scope. Until then SORlean exports the BIS 3 file and your accountant's access point sends it. The [Peppol guide](/guides/peppol-e-invoicing-belgium) sets out what the Belgian obligation asks of a small company.
- **Bank links.** SORlean connects a bank journal to the bank through the PSD2 provider its [bank documentation](/docs/accounting-bank) describes, and imports camt.053, CODA, MT940, OFX and CSV statements besides.
- **A vendor-hosted service.** Your implementer runs SORlean on an account you own, for about £20 a month of hosting, with backups and upgrades in the plan. You get the same service without the vendor between you and your data.
- **AI agents for purchase invoices and debtors.** SORlean's assistant reads a receipt or a vendor bill into a draft record under your own rights, and reconciles bank statements with matching rules. An agent that processes purchase invoices or chases debtors on its own is a SORlean user with a scoped key and a named human principal, built as an extension prompt and refused by the database exactly as a person would be.
- **Nothing to build.** On SORlean the kickoff is £5,000 with a first version in two weeks, scoped before it is priced. What you get at the end of those two weeks is shaped to your company rather than to a tier, and every later change is yours to keep.
- **A marketplace of partner apps.** The generated REST API carries every table and every action under the same permissions, and the MCP server lets an AI agent discover and use them. An integration is a prompt against that contract, not a product you pick from a store. Payroll is the one thing SORlean leaves to the payroll provider on purpose, and so do most companies of this size.
- **Another country.** A [localisation pack](/docs/localisation) is a chart of accounts, tax regimes and VAT return grids built from the official sources, reviewed by an accountant in that country. Five ship today; the next one is bounded work in the scope, not a reason to choose a different product.

## Where SORlean is the better choice

- **One system for books, orders, stock, people and projects.** In Exact, trade and accounting are separate subscriptions with separate user prices, and point of sale and web shops are partner add-ons. In SORlean they are domains of the same database: confirming an order reserves stock, delivering it updates the order, invoicing it posts the entry, in one transaction.
- **Cost that does not follow users, administrations or volumes.** Exact's tiers include a fixed number of users and administrations and charge per extra one; the Essentials tier cannot be extended at all, and invoice counts are capped by tier. SORlean has no seats, no per-administration fee and no volume cap in its licence. The [cost page](/cost) has a worked example for 25 people.
- **Rules enforced for every caller.** A salesperson in SORlean sees only their orders, a customer never sees a cost price, and a posted invoice cannot be edited, because the database refuses, whether a screen, an integration or an agent asks. Exact enforces its rules inside its own application, and nothing you add to Exact can change that.
- **You hold the data and the rules.** Exact exports your financial data; SORlean gives you the whole database, plus the rules as readable SQL, under an open licence. Changing implementer is a handover, not a migration.
- **Several countries in one system.** SORlean runs companies in Belgium, France, the United Kingdom, Luxembourg and the Netherlands side by side, each with its own chart of accounts and VAT layouts, as the demo shows with three companies. Exact sells Belgian and Dutch editions.

## The limits of SORlean to know

SORlean is not a hosted service and does no payroll. VAT returns, SEPA files and e-invoices are generated, not transmitted; there is no EC sales list, Belgian annual client listing or Intrastat. Bank feeds use one PSD2 provider and sync on demand, and CODA information records are not parsed. Localisation covers five countries and an accountant should review the pack before statutory books are kept on it. Each account sits on one fixed statement line, and the storefront ships a test payment flow rather than a payment provider. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can we keep Exact for the books and run everything else on SORlean?
You can, and we advise against it. SORlean posts its own journal entries, so you would either export them to Exact or keep two sets of books, which is the reconciliation cost this hub warns about elsewhere. Move the books into SORlean once the accountant has reviewed the localisation pack, give the accountant a read-only seat, and keep one system of record.

### Will our accountant accept SORlean?
Ask them, with the facts in hand. SORlean produces statutory statements and VAT returns in the official Belgian, French, British, Luxembourg and Dutch layouts, with Intervat XML and HMRC exports, posts double-entry books an accountant can read, and gives them a read-only seat on the live books rather than a monthly export. The limitations page says plainly what is simplified, and the pack should be reviewed by an accountant before you rely on it.

### Is SORlean cheaper than Exact Online?
For the software, always: SORlean is free and Exact is priced per tier, per extra user and per administration. For the whole, in the worked example on the [cost page](/cost), 25 people over two years cost £86,000 on a per-seat route with an integrator's implementation and £51,480 on SORlean on ADSYME's standard terms: a £5,000 kickoff with a first version in two weeks, £2,000 a month for 24 months from the second month, then, from year three and with no lock-in, an optional £1,000 a month, with about £20 a month of hosting, and the most expensive year under the fully loaded cost of a junior employee. Put your own numbers in the comparator; a trade subscription plus an accounting subscription plus extra users is the column to fill.

### Does SORlean file our VAT return like Exact does?
It prepares the return in the official layout and exports it, including Intervat XML for Belgium and an HMRC MTD export for the United Kingdom, and submitting it is done by you or your accountant on the tax portal. Exact's pages describe preparing the return inside the product; check with Exact how submission works for your country. If submission from inside the system matters to you, it is an integration with the portal on the same schema, scoped into the plan.
:::

## Sources

- Exact, "Vergelijk alle prijzen van Exact voor Boekhouden" (Belgium), https://www.exact.com/benl/bedrijven/boekhouden/features-en-prijzen, checked December 2026
- Exact, "Vergelijk features en prijzen van Exact voor Handel" (Belgium), https://www.exact.com/benl/bedrijven/handel/features-en-prijzen, checked December 2026
- Exact, "Exact Online REST API - Reference documentation", https://start.exactonline.be/docs/HlpRestAPIResources.aspx, checked December 2026
- SORlean, [Known limitations](/docs/limitations) and [Is SORlean the right foundation?](/docs/choosing), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
