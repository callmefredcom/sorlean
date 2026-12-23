# SORlean for small manufacturers

A maker of twenty to fifty people assembles products from bought-in components, to order or to stock, and needs the workshop, the stockroom, the buyer and the accountant to agree on what was made and what it cost. This page follows a working day on the live demo, Northwind Trading, whose Antwerp plant assembles acoustic phone booths and packs welcome boxes: bills of materials, production and work orders, the plant floor with its lines, shifts, stops and OEE, purchasing of components, stock, and selling the output. By the end you will know what runs today, what you would add, where the limits are, including that FIFO is valued at average cost and that there is no capacity planning, and what it would cost.

## The business

Picture a workshop that assembles rather than machines: furniture, enclosures, control panels, lighting, e-bikes, packaged goods. Components come from a dozen suppliers, some with long lead times. Two or three lines run one or two shifts. A handful of products are made to stock for the shop or the distributors; the larger ones are made to order. The owner knows the margin on each product roughly, and the real cost only when the accountant closes the year. The demo's plant is this in miniature: a *Booth line* and a *Panel line*, six stations and a repair bench, a morning and an afternoon shift, and three bills of materials: a booth built from a frame kit, six acoustic panels and a dock, a welcome box packed ten at a time, and a desk kit sold as a set.

What hurts is the gap between the floor and the office. The stock list says a component is there and the operator cannot find it. A station is down for an hour and nobody writes it down, so the same breakdown returns next month. Output is counted at the end of the shift from memory. The buyer orders from a spreadsheet that does not know what production has reserved. The finished product goes into stock at a standard cost that nobody has revised in two years.

## A day on SORlean

The demo has a year of history and nine people to sign in as. Will De Backer, the warehouse lead, also runs the plant, so most of this day is his.

**Morning: what to make.** Sign in as Will and open [Bills of materials](/app/signin?as=will&next=/app/r/mfg/boms). The booth's bill lists its components by operation: frame assembly, panel mounting, quality check, each on a station with a standard time. A read-only action costs the bill from the components' current costs, and another explodes it level by level. Then open [Production orders](/app/signin?as=will&next=/app/r/mfg/production_orders). Confirming one reserves the components in the warehouse and creates one work order per operation, in sequence. A production order's state moves only through its actions, so a quantity cannot be "made" by editing a field.

**On the floor.** Open [Plant floor](/app/signin?as=will&next=/app/floor). One tile per station, in line order: green running, red down, amber for a planned stop, grey idle, each with a live timer and today's OEE as a ring against the station's target. In the demo, the packing station has been waiting for headsets from receiving, and a breakdown on the booth line has started the *Breakdown response* workflow: a maintenance request was raised by itself, a repair task sits in Will's [My work](/app/signin?as=will&next=/app/work), and the run will close when the station reports it is back up. Operators start and stop their work orders at the station and report good units and scrap with a reason as they go, so quality is measured from what was reported, not from a tally at the end of the day. Press **Report a stop** on a running station, pick *Waiting for material*, then **Back running**: the tile, the summary and the station's recent stops follow at once. Press **F** for wall mode on a shop-floor screen.

**Midday: finishing an order.** When the last operation is done, the production order is completed: the components are consumed and the finished booths are received into stock at their actual cost, from the components consumed and the time logged. The order's [work orders](/app/r/mfg/work_orders) keep who worked, on which shift, for how long, and what they reported. A finished product that needs to come apart again is unbuilt, and a customer return goes through a repair order.

**Purchasing the components.** Northwind keeps minimum and maximum rules on the components it buys. In the demo one item is below its minimum, so the replenishment run has drafted a request for quotation; find it under [Purchase orders](/app/signin?as=will&next=/app/r/purchasing/purchase_orders). Confirming a purchase order creates the incoming receipt; on the [Inventory](/app/inventory) screen the receipt has a scan box, and **Validate** puts exactly what was scanned into stock. A delivery that arrives short leaves a backorder. The vendor bill is created from what was received, so the buyer and the accountant work from the same quantities.

**Afternoon: selling the output.** Sign in as Sam Claes, a salesperson, and open [Quotations & Orders](/app/signin?as=sam&next=/app/r/sales/sales_orders). A booth on a quotation is priced from the price list; confirming the order reserves finished stock and creates the delivery, though Sam has no right on the warehouse. The delivery slip carries quantities and never a price. For a product made to order, the supply route creates the production order from the confirmed sale. The stock screen shows, for every product, what is on hand, reserved, incoming and available.

**End of day: the books.** Sign in as Alex Dubois, the accountant, and open [Journal entries](/app/signin?as=alex&next=/app/r/accounting/journal_entries). Stock movements, receipts and finished goods are valued in the ledger, production costs land on analytic entries, and the [Finance](/app/finance) page shows the statements and the VAT return of the Belgian company. Nothing was rekeyed from the floor.

:::bars How OEE is computed from a day's logs at a station (the worked example from the manufacturing guide, in percent)
- Availability | 80 | 360 minutes running, 90 waiting for material; the 60 minutes of planned maintenance are left out of the planned time
- Performance | 90 | 200 units reported at 1.62 standard minutes each, against 360 minutes of run time
- Quality | 95 | 190 good units, 10 scrapped with a reason
- OEE | 68.4 | availability × performance × quality, against the station's target of 85
:::

## What runs today

Everything in the day above is in the product and tested from end to end: bills of materials with operations, by-products and kits, production orders and work orders, unbuilding, repairs, equipment and maintenance requests, and the plant floor: plants, lines, work centres, shifts that cross midnight, downtime reasons with a category and a planned flag, time logs and output logs, a live floor status and a daily OEE per station. Around it sit warehouses, locations, transfers, lots, reorder rules, supply routes for make-to-order and buy-to-order, barcodes and landed costs; purchasing from request for quotation to vendor bill; quotations, orders, deliveries and invoices; and the books with statutory statements for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, VAT returns, bank reconciliation and fixed assets.

Every step on the floor is an action, so a sensor, a script or a screen of your own calls the same ones the Plant floor does. Reporting a stop on a station that is already down returns the open stop instead of opening a second one, so a sensor may call as often as it likes. The full list of domains is in [the business domains](/docs/modules), and the floor in detail in [Manufacturing and the plant floor](/docs/manufacturing).

## What you would add

A manufacturer's first iterations are usually about the floor's own screens, the suppliers and quality.

- **Operators need a station screen that only starts, stops and reports.** A small application on the work order actions, signed in with a key that can do nothing else: [create a role-specific application](/docs/recipes#create-a-role-specific-application).
- **A machine's sensor should report stops and output by itself.** Events and webhooks on the way out, an idempotent action on the way in: [integrate an external operational system](/docs/recipes#integrate-an-external-operational-system).
- **A component supplier must be approved before it receives an order.** One table, one action and one rule that refuses the confirmation until then: [the supplier approval recipe](/docs/recipes#create-a-supplier-approval-process).
- **Lots must be held until quality releases them.** For regulated makers, the [GMP and 21 CFR Part 11 extension](/docs/ext-gmp-part11) quarantines lots until a signed release and traces recalls; the [ISO 13485](/docs/ext-iso13485) and [food traceability](/docs/ext-food-traceability) extensions do the same for devices and food, as add-ons with their own tests.

## The limits

For a manufacturer, these items from the [limitations page](/docs/limitations) matter most, and two of them deserve plain words. Stock set to FIFO is valued at average cost: the finished product is received at its actual cost, and what leaves is costed at the average. There is no capacity planning: work orders are sequenced and timed, and the floor shows what is running, but nothing schedules orders against the hours a station has; that is a spreadsheet, or an addition. Kits are not expanded when sold, so the desk kit ships as a kit line. Push rules are declared but not applied, and a dropshipped sale has no delivery of its own. The demo's plant keeps no lot numbers, though lots and serials are in the stock model. Statutory files are exported, not transmitted, and localisation exists for five countries. SORlean is not a hosted service: you or your implementer run it.

## What it would cost

The software is free: no seats, no subscription, no licence, and adding a second shift adds no cost to it. What you pay for is work. Implementation means your company, chart of accounts and taxes, your products and bills of materials, your plant, lines, stations and shifts, your suppliers and components, and the screens your operators, your buyer and your accountant need, scoped together and priced as a project. Iterations are the rules you discover once it runs, such as a quality hold or a station screen, small and priced one at a time. Maintenance is hosting, upgrades, backups and someone to call.

The implementer, ADSYME, commits that the yearly total of implementation, iterations and maintenance never exceeds the fully loaded cost of a junior employee, with senior-level support. The [cost page](/cost) has a worked example for twenty-five people over five years and a comparator you can fill with your own numbers. A thirty-minute conversation at [/contact](/contact) is enough to sketch a first scope.

:::faq
### We make to order and to stock. Can both run at once?
Yes. A product's supply route says what a confirmed sale does: take from stock, buy to order or make to order, and the demo's tests cover each chain. A made-to-order product gets its production order from the sale; a made-to-stock one is replenished by its minimum and maximum rule.

### How does the real cost of a product come out?
Completing a production order consumes the components at their cost and adds the time logged at each station's hourly rate, and the finished product is received at that total. Costing uses average cost even when a product is set to FIFO; that simplification is listed openly.

### Can a screen on the workshop wall show the floor?
Yes. Sign in on that device as a user who may read manufacturing and nothing more, open Plant floor and press F for wall mode. It refreshes itself and the tiles are sized to be read across the room; a stopped station breathes red.

### What about planning the next two weeks of work?
There is no capacity planning today. Production orders carry planned start dates and deadlines, work orders have standard times, and the floor shows the load, but nothing schedules against station hours. Most small makers plan in a spreadsheet from the open orders list; a planning board would be an addition.
:::
