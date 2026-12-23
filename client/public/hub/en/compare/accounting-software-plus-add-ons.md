# SORlean and an accounting tool with add-ons

This page is for the owner or finance lead of a company of 20 to 50 people that runs on a cloud accounting tool, such as Xero, QuickBooks, Yuki or Billit, and has added apps around it for stock, customers and projects as the need arose. It is the most common set-up at this size, and often a sensible one. By the end you will know what the approach gives you, what it costs in reconciliation and integrations that never show on an invoice, where the rules of your business end up, and when it remains the right choice. This page compares approaches, not vendors, so it quotes no vendor prices.

## In short

An accounting tool with add-ons gives you well-kept books in a hosted service your accountant knows, with a separate app for each other need, each priced on its own and connected by integrations you maintain. SORlean gives you one database you own in which books, orders, stock, purchasing, people and projects are domains of the same system, with the rules enforced once for everyone, and costs you implementation work rather than subscriptions. The first approach grows one app at a time; the second starts complete and grows one rule at a time.

## Choose an accounting tool with add-ons if

- Your business is simple enough that the books plus one or two apps describe it, and you expect that to hold.
- Your accountant works in the tool and that relationship matters more than the rest of the stack.
- You want everything hosted by vendors and nothing implemented.
- Each department is happy to own its app and the hand-overs between them are rare.
- You want the vendor's bank links, e-invoicing transmission and tax filings handled inside the tool.
- Your team is small enough that several per-user subscriptions still add up to less than any implementation.

## Choose SORlean if

- The apps no longer agree with each other and someone spends days each month reconciling them.
- The same customer, product or price exists in three places and nobody knows which is right.
- A rule of the business (a credit limit, a discount ceiling, who may approve what) must hold in every app, and today it holds in none.
- You want to own your data and your rules in one database rather than hold accounts with five vendors.
- You want AI agents to work across orders, stock and books without being trusted to respect rules they cannot see.
- You accept that statutory files are exported for you to transmit and that your implementer runs the database.

## The facts side by side

:::matrix The add-on approach and SORlean on the nine questions a buyer should ask
Property | Accounting tool + add-ons | SORlean
Licence | Proprietary subscriptions, one per tool | MIT, the whole product
Pricing model | Per tool, usually per user or per tier, each growing on its own; integrations sometimes priced separately | Software free; you pay for implementation, iterations and maintenance, scoped to the business
Where it runs | Vendor hosted, one vendor per tool | Self-hosted by you or your implementer; not a hosted service
Where the rules live | In each tool separately; nothing shared between them, and the integrations enforce none | In the PostgreSQL database: constraints, triggers, row-level policies, actions, once for every application
Data access and export | Exports and APIs per tool, each in its own shape; no single copy of the business | Direct PostgreSQL access; a pg_dump is the business; REST API generated from the schema
Customisation path | Settings per tool; a new need is a new app and a new integration | SQL: a table, a constraint, an action, with a migration and tests; custom fields without schema changes
Who implements | Nobody at first; later, whoever maintains the integrations | Your implementer (ADSYME or another) or your own technical person
API and AI agents | One API per tool; an agent must be trusted to respect each tool's rules and the gaps between them | REST with an OpenAPI contract; agents are users with scoped keys and a named human principal; refused by the same rules as people
Countries and e-invoicing | Depends on the accounting tool; transmission of e-invoices and returns usually inside it | Localisation packs for BE, FR, GB, LU, NL; Peppol BIS 3 and Factur-X exported, transmission by your access point
:::

## What the approach gives you

It gives you a start with no project. The accounting tool is set up in an afternoon with the accountant, the bank is linked, invoices go out. When stock becomes a problem, a stock app is added; when sales want a pipeline, a CRM; when projects need hours, a timesheet tool. Each app is good at its one thing, hosted by its vendor, and billed per user or per tier. In Belgium, where structured e-invoices between VAT-registered companies have been compulsory since 1 January 2026, the accounting tool usually handles the Peppol transmission, which is one less thing to arrange.

## What it costs that no invoice shows

The costs that matter arrive later and are paid in time rather than money.

- **Reconciliation.** The stock app says 40 units, the shop says 38, the books value 42. Someone finds out why, every month. Sales totals in the CRM and revenue in the books are reconciled at year end, with the accountant's hours on the bill.
- **Integrations.** Each connection between two tools is a small program, bought or built, that breaks when either vendor changes something. The company owns none of the tools but owns every connection between them.
- **Duplicate master data.** Customers, products and prices are typed into each app. A price change made in one place and not another becomes a wrong invoice.
- **Hand-overs done by people.** Confirming an order in the CRM, reserving stock in the stock app and raising the invoice in the books are three actions by three people with three chances to forget.
- **Per-user fees multiplied.** Five tools at a modest price per user, across 30 people, is a software bill that nobody chose as a whole.

## Where the rules end up: nowhere shared

This is the point the rest of the page follows from. A rule of the business, say that no order above the customer's credit limit is confirmed, or that a discount above 15% needs a manager, cannot live in the stock app, the CRM or the books, because none of them sees the whole picture. So it lives in a person's head, or in a spreadsheet, or in an e-mail from two years ago. New colleagues learn it by breaking it. An AI agent connected to any one of the tools cannot know it at all.

SORlean puts the rule in the one place every application has to go through: the database. The credit check runs when the order is confirmed, whichever screen or program confirms it, and confirming the order reserves the stock in the same transaction. The demo shows it: sign in as Sam, confirm a quotation, and the delivery is created and the stock reserved although Sam has no rights on the warehouse, because the rule, not the person, did it.

## Where the add-on approach is the better choice

- **Below the complexity line.** A company with one simple flow, few products and no stock gains nothing from a system of record. The books plus an invoicing or CRM app is enough, and cheaper in total.
- **The accountant's tool.** If your accountant works in your accounting tool and the relationship is good, keeping the books there has real value that no architecture argument cancels.
- **Transmission and filings inside the tool.** Cloud accounting tools commonly transmit e-invoices and file returns from inside the product. SORlean exports the files for you or your access point to transmit.
- **No project, no implementer.** The approach needs nobody to implement anything on day one. SORlean assumes a scoped implementation and someone to run the database.
- **Best of breed where it matters.** A specialised app can be deeper in its one field than the corresponding domain of any complete system, including SORlean.

## Where SORlean is the better choice

- **One copy of the business.** Customers, products, prices, orders, stock and books in one database, so there is nothing to reconcile and no integration between your own departments to maintain.
- **Rules enforced once, for every caller.** A credit limit, a locked order, a salesperson's visibility, a customer's blindness to cost prices: enforced by PostgreSQL for every screen, every integration and every agent.
- **Hand-overs done by the database.** Confirming an order reserves stock; delivering it updates the order; invoicing it posts the entry; the payment reconciles the invoice. One action each, in one transaction.
- **A bill that does not follow headcount.** No seats, no per-tool subscription. The [cost page](/cost) sets a scoped implementation against a stack of subscriptions for 25 people over five years.
- **Owned, portable and readable.** Plain PostgreSQL, plain SQL, MIT licence. The company can change implementer, host or country and the business comes with it.

## The limits of SORlean to know

SORlean is not a hosted service: you or your implementer run it. It does no payroll. VAT returns, SEPA files and e-invoices are exported, not transmitted, so an access point or the tax portal is still part of your set-up. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the pack before statutory books are kept on it. Bank feeds use one PSD2 provider and sync on demand. FIFO is valued as average cost, there is no capacity planning and the storefront ships a test-card flow rather than a payment provider. The screens exist and are tested, but most companies get screens shaped for them. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can we keep our accounting tool and put SORlean around it?
You can keep it for a while: SORlean posts its own entries, so you would export them to the accounting tool or keep two ledgers until the accountant has reviewed SORlean's localisation pack. Most companies that start this way move the books across within a year, because two ledgers is the reconciliation cost they wanted to end.

### Is a system of record not heavier than a few apps?
To set up, yes: an implementation is a project, and a few apps are not. To run, the opposite is usually true, because the reconciliation, the integrations and the duplicate data entry stop. The question is which side of the complexity line your business is on; the [choosing guide](/docs/choosing) helps you decide.

### Our stock app is better at stock than any complete system. Do we lose that?
Possibly, in depth. SORlean's inventory covers warehouses, locations, transfers, lots, reorder rules, barcodes and landed costs, but a specialised app may go further in your niche. The trade is depth in one field against one copy of the business with the rules enforced for everyone. If the niche depth is what your business runs on, keep the app and connect it through SORlean's API and webhooks.

### What about mandatory e-invoicing? Our accounting tool sends them.
In Belgium, structured e-invoices between VAT-registered companies have been compulsory since 1 January 2026, and other countries are introducing the same obligation on their own calendars. SORlean produces the Peppol BIS 3 file and you transmit it through an access point; the extension prompt in the documentation describes adding a certified access point as implementation work. If transmission from inside the tool is what you value, that is a real point for the accounting tool today.
:::

## Sources

- FPS Finance and BOSA, "Structured electronic invoices between companies are compulsory since 2026", https://einvoice.belgium.be/en, checked December 2026
- SORlean, [Known limitations](/docs/limitations), [Is SORlean the right foundation?](/docs/choosing) and [The business domains](/docs/modules), measured figures on [Why own your system of record](/why)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
