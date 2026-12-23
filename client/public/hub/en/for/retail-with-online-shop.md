# SORlean for shops with a till and a web store

A shop that also sells online has one catalogue, one stock and two counters: the till and the website. This page follows a working day on the live demo, Northwind Trading, whose showroom runs a till and whose website runs a shop with a cart and checkout. By the end you will know what runs today, what you would add, where the limits are, including what the storefront is and is not and that no payment provider is built in, and what it would cost.

## The business

Picture a shop with one or two locations and a web store: a bike shop, a delicatessen, a bookshop, an interiors store, a specialist retailer with trade customers. Twenty to fifty people across the counter, the stockroom, the web team and the office, with an outside accountant. The demo company is a distributor, but its showroom has a till, the *Showroom shop*, with a session open today and one ticket waiting at the counter, and its website has a shop with a cart, a checkout and a contact form that lands in the sales pipeline.

What hurts is having two of everything. The till has one product list and the web store another, and prices drift apart. A product sells out online while three sit on the shelf. End-of-day takings are typed into the accounting tool by hand, and refunds are a note in a book. The customer who bought in the shop is a stranger to the website. Changing the home page needs the agency, and the agency needs a week.

## A day on SORlean

The demo has a year of history and nine people to sign in as. Maria Janssens, the sales manager, also holds the Cashier role, so the shop's day is hers.

**Opening the till.** Sign in as Maria and open [Point of sale](/app/signin?as=maria&next=/app/pos). Each register shows whether it is open, who opened it and since when, the takings, the number of tickets and refunds, the average ticket, the money by payment method, the busy hours, the tickets waiting at the counter and the best sellers of the session. Opening a session means counting the float. The *Products on the till* panel at the bottom decides which products are on the till and under which chips, without touching the catalogue.

**Ringing up.** Open the [till](/app/signin?as=maria&next=/app/pos/till). Products on the left, the ticket on the right, or the whole screen on a phone. Tap a tile or scan a barcode and the product is on the ticket; on a phone, the camera scans. Tap a line for a quantity, a discount or a note. Add a customer to put the ticket on their account, to send an invoice, or to know who bought. Pick how they pay, split across methods if needed; the till suggests the rounded notes for cash and shows the change in large type. Prices and totals come from the database, so what the screen says is what the books will say. A ticket is pushed whole, with its payments, and if the connection drops and the cashier taps again, it is kept once. In the public demo's shared company the till is read-only; to ring up sales, set up a [shop of your own](/app/setup?preset=shop) in a minute.

**A refund and a parked ticket.** A customer goes back for one more thing: **Park** keeps the ticket and clears the till. A customer brings something back: open the paid ticket, choose which items and how the money goes back, and the goods return to stock. A refund is a ticket of its own with a negative total, never beyond what the line sold for, so the session's figures stay right.

**Midday: the web store.** Open [Website](/app/signin?as=maria&next=/app/website). The pages list shows each one as *Live*, *Live with unpublished changes*, *Scheduled*, *Draft only* or *Offline*. The demo has a home page, a shop, a blog, an about page and a contact page live, and a *Spring offer* page still in draft. Editing changes the draft; visitors keep seeing the last published version until you press **Publish**, and a publish can be scheduled. The web shop shows the catalogue's published products with their prices and stock. A visitor's cart is a draft sales order; checkout finds or creates the customer by e-mail and reprices the lines; payment confirms the order, and from there it is the ordinary flow: a delivery reserved in the warehouse the till sells from, then the invoice. The order appears in [Quotations & Orders](/app/r/sales/sales_orders) with its website. The contact form creates a lead in [Leads](/app/r/crm/leads) with the campaign that brought the visitor.

**One stock for both.** Sign in as Will De Backer, the warehouse lead, and open [Inventory](/app/signin?as=will&next=/app/inventory): the web orders' deliveries and the shop's replenishment sit in the same list, with a scan box on each. Stock only changes through a stock movement, so a ticket paid at the till and an order paid online take from the same quantity the moment they happen. Reorder rules draft the purchase order when a product falls under its minimum.

**Afternoon: customers and marketing.** Customers from the till and the web store are the same contacts. Open [Mailings](/app/signin?as=maria&next=/app/r/marketing/mailings): the demo runs a newsletter with a proof-first send and A/B subject tests, campaigns such as the *Year-end pantry promotion*, and an event with tickets sold on sales orders. An identified cart left idle for four hours gets one reminder on the next daily run, once. Loyalty programmes, cards, rewards and discount codes are part of sales.

**End of day: closing and the books.** Back at [Point of sale](/app/pos), **Close session** shows the float, the cash taken and what the drawer should hold; type what you counted and the difference is booked to the cash journal's profit or loss account. One journal entry is posted for the session: sales by income account, taxes, money per payment method, any cash difference. Sign in as Alex Dubois, the accountant, and it is there in the [journal entries](/app/signin?as=alex&next=/app/r/accounting/journal_entries), next to the web orders' invoices. On the [Bank](/app/bank) screen, the statement's card settlements are matched to them with a score and a reason.

:::matrix The shop and the web store: what is covered today, what an addition brings, what stays out of scope
Need | Today | With an addition | Out of scope
Till on a phone, tablet or counter screen, with barcodes and the camera | yes | no | no
Sessions, float, parked tickets, refunds, one journal entry at close | yes | no | no
Offline till that syncs tickets later | yes | no | no
Pages with drafts, versions and scheduled publishing | yes | no | no
Shop, cart, checkout and an order-status page | yes | no | no
Live card payments on the web store | no | A payment provider connected by your implementer | no
Cash in and out during a session | no | no | no
Buy-X-get-Y loyalty rules | no | no | yes
A drag-and-drop page builder | no | no | yes
Customers, mailings, A/B subject tests, event tickets | yes | no | no
:::

## What runs today

Everything in the day above is in the product and tested from end to end: registers, sessions, tickets, payments, parked tickets, refunds, barcodes and the camera, offline sync, restaurant floors, and the posting of a session to the books; pages with versions, menus, redirects, a blog, a forum, courses and surveys; a shop with categories, a cart that is a sales order, checkout, a test payment provider and abandoned-cart reminders; one catalogue, one price list per channel if you want one, and one stock; contacts, loyalty programmes, coupons and gift cards; campaigns, mailings with A/B tests and events with tickets; and the books with statutory statements for five countries, VAT returns, bank reconciliation and payment reminders.

The storefront deserves a plain description. It is a server-rendered public website that ships with SORlean and is served under its own host name by the same service, or as a second one, calling the API like any other client: content pages, the shop, product pages, the cart, checkout, an order-status page, the blog, open positions and the contact form. It holds no rules and no database access, only a key for an anonymous public user whose role reads public content and nothing else; a cart is reachable only with its visitor's own token. It runs without JavaScript. Because it is a head and not the product, your agency can restyle it, replace it with a site in any framework, or keep your existing site and point it at the same shop API. It is not a page builder: pages are content you edit in a visual, Markdown or HTML editor and publish, not blocks you drag. The till is described in [The point of sale](/docs/point-of-sale), the website in [Website and marketing](/docs/website-marketing) and every domain in [the business domains](/docs/modules).

## What you would add

A shop's first iterations are about taking money online, trade customers and the data you hold on people.

- **Take live card payments on the web store.** No payment provider is built in; the test payment flow shows where one goes. Your implementer connects your provider's redirect and webhook to one action that confirms the order, on the pattern of [integrate an external operational system](/docs/recipes#integrate-an-external-operational-system).
- **Trade customers get their own prices.** Price lists and price rules do this today, without a schema change: [a customer-specific pricing rule](/docs/recipes#add-a-customer-specific-pricing-rule).
- **The stockroom needs a screen that only receives and counts.** A small application on the transfer and count actions, with a key that can do nothing else: [create a role-specific application](/docs/recipes#create-a-role-specific-application).
- **Customer consent, retention and the right to be forgotten.** A shop with a newsletter and a web store holds personal data at scale; the [GDPR extension](/docs/ext-gdpr) adds a record of processing, consent, retention, subject access and erasure as an add-on with its own tests.

## The limits

For a shop with a web store, these items from the [limitations page](/docs/limitations) matter most. No online payment provider is built in; the storefront ships a test payment flow. The storefront and the page renderer are heads of their own, and a page builder is front-end work you bring. The till has no cash in and out during a session. Loyalty has no buy-X-get-Y rules, and combo products have no pricing. Translations are stored but not shown in lists. Queued mail, such as cart reminders and mailings, is sent by the service's own background worker once an e-mail provider is configured. Localisation exists for five countries, and an accountant should review the pack before you keep statutory books on it. SORlean is not a hosted service: you or your implementer run it.

## What it would cost

The software is free: no seats, no subscription, no licence, and a second till or a second shop adds nothing to it. What you pay for is work. Implementation means your company, chart of accounts and taxes, your catalogue, barcodes and prices, your registers and payment methods, your website's pages and the storefront's look, the connection to your payment provider and your bank, and the screens your counter and stockroom staff need, scoped together and priced as a project. Iterations are the rules you discover once it runs, such as a loyalty tweak or a trade price list, small and priced one at a time. Maintenance is hosting, upgrades, backups and someone to call.

The implementer, ADSYME, commits that the yearly total of implementation, iterations and maintenance never exceeds the fully loaded cost of a junior employee, with senior-level support. The [cost page](/cost) has a worked example for twenty-five people over two years and a comparator you can fill with your own numbers. A thirty-minute conversation at [/contact](/contact) is enough to sketch a first scope.

:::faq
### Can we keep our existing website and only use the shop?
Yes. The shop, the cart and the checkout are actions on the database with their own API, and the shipped storefront is one head on them. Your site, in any framework, can call the same shop API with the public user's key, or you can keep your site for content and use the storefront for the shop pages only.

### What happens when the internet drops in the shop?
The till pushes each ticket whole, with its payments, under an identifier made on the till. A till of your own, or an offline one, syncs tickets later with the same call, and a ticket pushed twice is kept once. Nothing is sold twice and nothing is lost.

### Do till sales and web orders really share stock?
Yes. A register sells from a warehouse and the website delivers from one, and the demo's showroom and site use the same Antwerp stock. Quantities only change through stock movements, so both counters read the same number at the same moment.

### How do we take payments online, then?
Through your payment provider. A provider in test mode settles inside SORlean, which is what the demo's card flow does. A live one needs its redirect and webhook connected to the action that confirms the order: scoped implementation work, not part of the product, and the provider bills you directly.
:::
