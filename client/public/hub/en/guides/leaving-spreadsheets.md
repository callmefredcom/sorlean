# Leaving spreadsheets without losing what works

Most companies of 20 to 50 people run on spreadsheets, and the spreadsheets are not the problem. They are flexible, free and understood by everyone. The problem begins when several people depend on the same sheet for decisions that affect customers and cash. This guide gives you the seven signs that a sheet has reached that point, shows what each common sheet becomes in a business system, lays out a migration path that keeps the sheets as imports and starts with the one that hurts most, and says plainly what the company gains and what it gives up.

## The seven signs

A spreadsheet has done its job when the company has grown past it. These are the signs, in the order owners usually notice them.

1. **Two copies.** Someone saved "stock_v3_final" and someone else saved "stock_v3_final_JK". Nobody is sure which one the warehouse used this morning.
2. **A broken formula nobody dares touch.** The margin column has a reference to a hidden sheet that the person who built it has left. It still produces a number. Nobody knows whether it is right.
3. **The same figure typed twice.** The price goes into the quote sheet and again into the invoice. When one changes, the other sometimes follows.
4. **A sheet that has become a database.** Five thousand rows, twelve tabs, a lookup to another file, colour codes that mean something to three people. It takes a minute to open.
5. **A question you cannot answer without a person.** "Which customers owe us more than thirty days?" is a report somebody builds on Thursday afternoon, every Thursday.
6. **A decision taken on a stale number.** The stock sheet said eight; the shelf had two. The customer was promised six that did not exist.
7. **A rule that lives in a comment.** "Do not confirm above €10,000 without asking Peter" is written in cell A1. It is followed when people remember it.

Three of these, and the sheet has become a liability. All seven, and the company is already paying for a system; it is just paying in errors and evenings.

## What each sheet becomes

The reassuring part is that every common spreadsheet has an exact counterpart in a business system. Nothing you track today disappears; it moves to a place that holds it better.

**The price list.** A sheet of products with a cost column, a price column and a few customer-specific discounts in comments. It becomes a catalogue of products and variants with price lists and price rules: a list per market or per customer, rules by product, category or quantity, with validity dates. A quotation prices itself from the right list, and a customer's special price is a rule rather than something a salesperson has to remember.

**The stock count.** A sheet per warehouse, updated when someone remembers. It becomes a stock ledger: every movement in or out is a record, reservations for confirmed orders are automatic, and the count is a reading rather than an entry. Lots, locations and barcodes come with it, so a count can be done by scanning.

**The order book.** The sheet that says who ordered what and whether it has shipped. It becomes quotations and sales orders with a state the system moves for you: a confirmed order creates its delivery, the delivery updates the delivered quantity, the invoice takes what was delivered. The sheet's "shipped?" column becomes a status you read rather than write.

**The debtors list.** The sheet the accountant updates after reading the bank. It becomes the receivables ledger: invoices, payments matched to them from the bank statement, ageing, and reminders at the levels you set. The question "who owes us the most?" becomes a report that exists already, or a question you ask the assistant.

**The leave planner.** The shared calendar with coloured cells. It becomes time-off types, allowances, requests and approvals, with a manager who approves and a balance that counts down. Who is away next week is a list, and the salary notes on a contract are visible only to the people who should see them.

**The project tracker.** The sheet of tasks, owners and dates. It becomes projects with milestones, tasks with dependencies and hours logged against them, and, for a services firm, invoices created from the hours. A milestone reached can deliver its share of the order.

Each of these is in SORlean today, and each is described in plain words on the [business domains page](/docs/modules). The pieces were built to fit together, so the price list the quotation uses is the same one the shop uses, and the stock the order reserves is the same stock the warehouse counts.

## A migration path that keeps the sheets

Owners fear two things about leaving spreadsheets: losing data in the move and losing the flexibility they rely on. A good path addresses both.

**Start with the sheet that hurts most.** Not the biggest one or the most central; the one producing the errors. For a distributor it is usually the stock count or the order book. For a services firm it is the project tracker or the debtors list. One sheet, one area of the system, one month.

**Treat the sheet as an import, not a rewrite.** The sheet already has your products, your customers and your prices in columns. Those columns map onto the system's fields. The first job of the implementation is to load them, check them and show them back to you in the new screens. You should recognise your own data on day one.

**Run both for a short period.** For two or three weeks, the warehouse keeps the sheet and the system in parallel. Differences are found and explained. When the two agree for a fortnight, the sheet is frozen and kept as a record.

**Add the next area when the first one is quiet.** The customers and products loaded for the order book are the same ones the invoicing needs, so the second area starts with its data already in place. This is the main advantage of one system over separate apps: each area you add joins the ones already there.

**Keep the sheets for what they are good at.** Analysis, what-if models, a one-off list for a trade fair. Export from the system, work in the sheet, throw the sheet away. The sheet stops being the record and goes back to being a tool.

The demo shows what the destination looks like. Northwind is a distributor with a year of history: sign in as the warehouse user or the accountant from [the scenarios](/#try) and look at the stock or the receivables as they appear once the sheets have gone. The [wholesaler preset](/app/setup?preset=wholesaler) of the setup wizard starts an empty company shaped the same way, ready for your own imports.

## What the company gains

**One truth.** There is one record of each product, each customer, each order. When the price changes, it changes once. When the warehouse ships, the order knows. The Friday phone calls stop because everyone is reading the same fact.

**History.** Every change to a record is logged: who changed which field, from what to what, when. The spreadsheet remembers only its current cells; the system remembers how they got there. When a customer disputes a price, you can see who set it and when.

**Permissions.** A spreadsheet is visible to everyone who has the link, in its entirety. In the system, a salesperson sees their own orders, a customer sees their own invoices and no cost prices, and the HR officer sees the contracts nobody else can. This is not a hidden column; the database refuses to show the row at all.

**Rules that hold.** The comment in cell A1 becomes a rule the system enforces: an order above the customer's credit limit is refused with a message that says what to do, whoever is trying and whichever screen they use. An AI tool asked to confirm it is refused in the same way.

**Answers without a builder.** The report that took Thursday afternoon exists already, or is a question typed into the assistant, which answers from the books under the asker's own rights.

## What the company gives up

Be honest about this with your team, because they will feel it before they feel the gains.

**The freedom to fudge.** In a sheet, a quantity can be adjusted to make the month look right. In the system, stock moves only through a movement, an invoice once posted cannot be edited, and a state changes only through the action meant for it. That is the point, and it is also a loss of a certain convenience.

**Instant structure changes.** Adding a column to a sheet takes a second. Adding a field to a record in the system is quick too, custom fields need no technical work, but a new kind of record or a new rule is a small job for your implementer. In exchange, the field is typed, checked and visible to every screen.

**Working offline on a laptop.** The sheet works anywhere. The system is a service your people connect to. The till can work offline and sync later; the rest expects a connection.

**The feeling of ownership of one's own sheet.** The person who built the stock sheet built something. Involve them in the mapping; their knowledge of the columns is the migration.

## What this does not cover

SORlean does not do payroll, so the salary sheet stays with your payroll provider or your accountant; the system holds contracts, leave and expenses. VAT returns, SEPA files and e-invoices are produced as files for you to send, not transmitted. Localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands. The system is not hosted for you: your implementer or your own technical person runs it. FIFO stock is valued at average cost, kits are not expanded when sold, and leave carry-over is declared but not yet executed. The full list is on the [limitations page](/docs/limitations).

:::faq
### How long does the first area take?
For one area with clean data, a few weeks from first import to switching the sheet off, including the parallel run. The longest part is usually cleaning the sheet: duplicate customers, products with two codes, prices that were never updated. That cleaning is worth doing whatever system you move to.

### Can we keep Excel for reporting?
Yes, and you should where it helps. Every list in the system exports, and the assistant answers questions directly from the books. The difference is that the sheet becomes a view of the record rather than the record itself, so nobody edits it to make a number come out.

### What happens to the old sheets?
Keep them, frozen, as an archive of how things were before the move. Once the system has a month of its own history, nobody will open them, but they cost nothing to keep and they settle any argument about what was imported.

### We have one person who knows all the sheets. Is that a risk?
It is today: if they leave, the formulas leave with them. After the move, what they know is in the system's records, rules and history, visible to whoever has the right to see it. Involving them in the mapping turns the risk into the foundation of the migration.
:::
