# SORlean for wholesalers and distributors

A wholesaler lives on the gap between what customers order and what sits in the warehouse. This page follows one day of that work on the live demo, Northwind Trading, which is itself a distributor: quotation to cash, purchasing and receipts, stock and reordering, deliveries, invoicing and payment, the bank, and the books of three companies. By the end you will know what runs today, what you would add, where the limits are and what it would cost.

## The business

Northwind Trading sells office furniture, IT equipment and pantry supplies to companies, with installation and workplace consulting on the side. It is three legal entities: the Belgian parent in Brussels, which keeps the warehouse in Antwerp and runs every department, and two sales subsidiaries, Northwind France SAS in Lyon and Northwind Trading UK Ltd in Birmingham, which keeps its books in pounds. Around thirty people work across the group: a sales team, a warehouse lead, a buyer, an accountant, an HR officer and the people who install what is sold.

What hurts in a company like this is familiar. Quotations are written in one tool and orders typed into another. The warehouse learns about a sale when somebody walks over. Reordering depends on one person's memory. The accountant rekeys invoices and matches bank lines by hand at the end of the month. Each subsidiary has its own spreadsheet, and consolidating the group is a weekend's work. Every hand-over between departments is a place where the figures can disagree.

## A day on SORlean

The demo has a year of history, nine people to sign in as, and nothing you do can break it. Follow the day in the order the work happens.

**Morning: the pipeline and the quotations.** Sign in as Sam Claes, a salesperson, and open [Quotations & Orders](/app/signin?as=sam&next=/app/r/sales/sales_orders). Sam sees his own quotations and orders and the unassigned ones, nothing more; sign in as Maria Janssens, the sales manager, and the [same screen](/app/signin?as=maria&next=/app/r/sales/sales_orders) shows every order of the group, including the subsidiaries'. Nobody configured a filter: the database shows each person what their role allows. Open a draft quotation as Sam: the lines carry the price list's price and the Belgian VAT, and the totals were computed when the lines were saved. Nobody types a total.

**Confirming an order.** Press **Confirm** on a draft quotation. The order is confirmed, a delivery is created in the Antwerp warehouse and the stock is reserved, although Sam has no right to touch the warehouse. The action checked Sam's right to the order, then did the rest on his behalf. If the customer has a credit limit and this order would exceed it, the confirmation is refused with a message that says so. This is the scenario called *One action, three domains* on the [landing page](/#try).

**Midday: the warehouse.** Sign in as Will De Backer, the warehouse lead, and open [Inventory](/app/signin?as=will&next=/app/inventory). The screen lists the receipts, deliveries and internal transfers still to process, late ones flagged, and the stock per product and warehouse with what is short, out or low. Open the delivery Sam's confirmation created: a scan box at the top takes a barcode scanner or the phone camera, each scan says where the line stands, and **Validate** moves exactly what was scanned. Anything not scanned goes to a backorder. The delivery slip downloads as a PDF with quantities and never a price.

**Reordering and purchasing.** Northwind keeps minimum and maximum rules on its fast movers. In the demo one item is below its minimum, so the replenishment run has already drafted a request for quotation to the supplier. Open [Purchase orders](/app/signin?as=will&next=/app/r/purchasing/purchase_orders) as Will to see it. Confirming a purchase order creates the incoming receipt; validating the receipt puts the goods in stock; **Create bill** turns what was received into the vendor bill. A confirmed purchase order keeps its lines, prices and quantities: to change it, you cancel it and confirm a corrected one, so what the supplier agreed to is what the system shows.

**Afternoon: invoicing and the bank.** Sign in as Alex Dubois, the accountant, and open [Invoices](/app/signin?as=alex&next=/app/r/accounting/journal_entries). An invoice created from an order carries only the product lines; the tax lines, the receivable and the totals are derived, and posting gives it its number. Then open [Bank](/app/signin?as=alex&next=/app/bank). The statement lines of the bank account are listed, the ones still to reconcile first. Selecting a line shows the suggested matches with a score and the reasons, such as a structured reference that matches an invoice or an amount equal to an open balance. **Auto-reconcile** books the certain ones in one go. Statements arrive as camt.053, CODA, MT940, OFX or CSV files, or through a bank feed.

**End of day: the group.** Sign in as Olivia Peeters, the administrator, and switch company in the top bar on the [journal entries](/app/signin?as=admin&next=/app/r/accounting/journal_entries) screen: Belgium, France, then the United Kingdom in pounds. Each company has its own chart of accounts, VAT rates and tax regimes, and the [Finance](/app/finance) page consolidates the parent with its subsidiaries. Open [My work](/app/signin?as=maria&next=/app/work) as Maria to find the *Large order approval* task waiting on her: orders above 10,000 go through an approval step before they move, and the approver is never the person who created the order.

:::matrix The quote-to-cash flow on the demo: who presses the button, and what the database does on its own
Step | Sales (Sam, Maria) | Warehouse (Will) | Accounts (Alex) | Done by the database
Write the quotation and its lines | yes | no | no | Prices, VAT and totals
Confirm the order | yes | no | no | Credit check, delivery created, stock reserved
Pick, scan and validate the delivery | no | yes | no | Stock moved, backorder for the rest, delivered quantities on the order
Create and post the invoice | no | no | yes | Tax and receivable lines, the invoice number
Register or reconcile the payment | no | no | yes | Match suggestions, the invoice marked paid
Approve an order above 10,000 | Maria | no | no | The task in My work, never for the order's author
:::

## What runs today

Everything in the day above is in the product and tested from end to end: contacts and companies, leads and a pipeline, quotations and sales orders, invoicing from orders by ordered or delivered quantities, purchasing from request for quotation to vendor bill, warehouses, transfers, stock levels, lots, reorder rules, barcodes and landed costs. The books are double-entry with statutory statements for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, VAT returns in the official layouts, payment reminders in levels, SEPA credit transfers and direct debits, Peppol BIS 3 and Factur-X e-invoice files, bank reconciliation and bank feeds through one PSD2 provider, fixed assets, budgets and consolidation. Multi-company, multi-currency and multi-country are in from the first day, as the demo's three companies show.

Two things an owner of a distribution business tends to ask about are also there. A portal customer, Margaret Holt at Globex, signs in and sees [her company's orders and invoices](/app/signin?as=globex&next=/app/r/sales/sales_orders) and nothing of your costs or your staff. And a read-only AI agent, Robo, reads every order and stock record across the three companies and is refused every change, by the same rules that refuse a person. The full list of domains is in [the business domains](/docs/modules), and the measured figures on [why SORlean](/why).

## What you would add

A distributor's first iterations are usually about control and about the partners around the warehouse.

- **A supplier must be approved before it receives a purchase order.** A small table, one action and one rule that refuses the confirmation until procurement has approved the supplier: [the supplier approval recipe](/docs/recipes#create-a-supplier-approval-process).
- **Purchase orders above an amount need a second signature.** Either a workflow with an approval step, which needs no new table, or the same pattern as the sales approval the demo already runs: [purchase order authorisation above a threshold](/docs/recipes#implement-purchase-order-authorisation-above-a-threshold).
- **Confirmed orders go to the carrier, and its confirmations come back.** Events and signed webhooks on the way out, one idempotent action on the way in: [integrate an external operational system](/docs/recipes#integrate-an-external-operational-system).
- **One customer gets its own prices with quantity breaks.** Price lists and price rules already do this without any schema change: [a customer-specific pricing rule](/docs/recipes#add-a-customer-specific-pricing-rule). When Belgian B2B e-invoicing has to be sent rather than exported, the [Peppol extension](/docs/ext-peppol) adds a certified access point.

## The limits

For a wholesaler, these items from the [limitations page](/docs/limitations) matter most. Stock valued as FIFO is in fact valued at average cost. Kits are not expanded when they are sold, and a dropshipped sale has no delivery of its own. VAT returns, SEPA files and e-invoices are produced for you to transmit; the tax portal, your bank or a Peppol access point does the sending. There is no EC sales list, no Belgian annual client listing and no Intrastat. Bank feeds use one provider and sync on demand. Localisation exists for five countries, and an accountant should review the pack before you keep statutory books on it. Screens exist and are tested, but the product is the system of record, and most companies get screens shaped for their own warehouse and desk.

## What it would cost

The software is free: no seats, no subscription, no licence, and it does not get dearer when you hire a second buyer or a third salesperson. What you pay for is work. Implementation means your companies, charts of accounts and taxes, your products and price lists, your customers and suppliers, the screens your warehouse and your sales team need, and the connections to your bank and your carriers, scoped together and priced as a project. Iterations are the rules you discover you need once it runs, small and priced one at a time. Maintenance is hosting, upgrades, backups and someone to call.

The implementer, ADSYME, commits that the yearly total of implementation, iterations and maintenance never exceeds the fully loaded cost of a junior employee, with senior-level support. The [cost page](/cost) has a worked example for twenty-five people over five years and a comparator you can fill with your own numbers. Thirty minutes with the implementer at [/contact](/contact) is enough to sketch a first scope.

:::faq
### We have two warehouses and a shop counter. Does that fit?
Yes. Warehouses, locations, internal transfers between them and supply routes are part of inventory, and the point of sale sells from a warehouse of its own. Stock only changes through a stock movement, so the quantity you see in one place is the one the books and the other warehouse see.

### Our subsidiaries use a different chart of accounts. Is that a problem?
No, it is how the demo works. Each company has its own chart of accounts, taxes and tax regimes from its country's localisation pack, and the Finance page consolidates the group. Five packs exist today: Belgium, France, the United Kingdom, Luxembourg and the Netherlands.

### Can our customers see their orders without calling us?
Yes. A portal customer signs in and sees their own quotations, orders and invoices, and downloads the PDFs. Cost prices, margins and the names of your staff are not granted to their role, so no screen and no query can show them.

### What happens to an order confirmed by mistake?
A confirmed order cannot be edited, because it is what the customer agreed to. You cancel it, which releases the reserved stock, and confirm a corrected one. Every step is in the record's history, with who did what and when.
:::
