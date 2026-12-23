# How to run a 20-to-50-person company in one system

Owners of companies this size tend to ask the same question in the same words: "Why can't I see the whole business in one place?" This guide answers it. By the end you will know the eight things one system has to cover, why they belong together, the signs that your current tools have been outgrown, what "one system" means when the rules live in the database rather than in an application, and how to see all of it working on the demo in a few minutes.

## The question, in the owner's words

It usually comes up on a Friday. A customer asks whether their order has shipped. Sales says yes, the warehouse says tomorrow, the invoice has already gone out. Nobody is lying; each person is reading a different tool. The owner wants one answer and cannot get it without three phone calls.

The problem is not the people and it is rarely the tools taken one by one. The accounting package does its job; the stock sheet is well kept; the CRM has every contact. The problem is that each tool holds its own version of the same facts, and nothing makes them agree. The customer, the order, the delivery and the invoice are four records of one event, kept in four places.

## The eight things one system must cover

A company of 20 to 50 people does roughly eight kinds of work with records. One system has to cover all eight, because each one feeds the next.

1. **Contacts.** Customers, suppliers, the people at each, their addresses, their VAT numbers, their payment terms. Everything else points at a contact.
2. **Quotes and orders.** What you offered, what the customer agreed to, at what price, for delivery when. An order is a promise, and the rest of the company works to keep it.
3. **Stock.** What is on the shelf, what is reserved for confirmed orders, what is on its way from suppliers, where it sits. For a services firm this is time and people rather than goods, but the question is the same: what can we still promise?
4. **Purchasing.** What you asked suppliers for, what they confirmed, what arrived, what they billed. Stock comes in through here; so does half the cost of goods.
5. **Invoicing and the books.** The invoice, the payment, the VAT, the ledger. Every other activity ends here, and the tax authority and the bank judge you on it.
6. **People.** Who works here, under which contract, on leave when, claiming which expenses. People are the largest cost line and the one with the most rules attached.
7. **Projects or production.** The work itself: a project with milestones and hours for a services firm, a bill of materials and work orders for a manufacturer. This is where the promise in the order gets kept.
8. **The shop.** The till, the online store, or both: the places a customer buys without a salesperson. They must sell from the same catalogue and the same stock as everyone else.

Not every company needs all eight on day one. A distributor has no production; an agency has no shop. But every one of them has at least five, and the five are linked.

## Why they belong together

Take one event and follow it. A customer confirms an order for twenty chairs. In one system, confirming the order reserves twenty chairs in the warehouse, creates the delivery, and makes the order invoiceable. When the warehouse ships, the delivered quantity on the order changes. When the invoice is raised, it takes the delivered lines, the agreed prices and the customer's VAT regime. When the payment arrives from the bank, it is matched to the invoice and the customer's balance falls.

In separate tools, each of those steps is a person copying numbers from one screen to another. Each copy is a chance to be late, to be wrong, or to be skipped. The order says twenty, the delivery says eighteen, the invoice says twenty, and nobody notices until the customer does.

The eight areas belong together because the facts travel between them. A system that holds all eight can make the next step follow from the last without anyone retyping. A collection of tools cannot, however good each one is.

## The signs you have outgrown separate tools

You do not need a consultant to tell you when it is time. The company tells you.

- The same fact is typed into more than one place: the price into the quote and the invoice, the delivery into the stock sheet and the order book.
- There are two versions of a spreadsheet and a debate about which is right.
- You learn your margin from the accountant, weeks after the month ends.
- A customer has been promised stock you did not have, or has been invoiced twice, or not at all.
- A new colleague takes days to find out where things are, because the knowledge is in people's heads and inboxes.
- Someone has a "shadow" sheet because the official tool cannot hold what they need.
- You cannot answer "which customers owe us the most?" without asking somebody to build a report.

If you recognise three of these, the question is no longer whether to change but what to change to. The guide on [leaving spreadsheets without losing what works](/guides/leaving-spreadsheets) covers the practical path.

## What "one system" means when the rules live in the database

Here is the part most buyers never get told. "One system" is usually taken to mean one application: one login, one menu, one vendor. That is one way of doing it, and it has a cost. The rules of your business, who may confirm an order, when an invoice may be edited, what a customer may see, end up inside the vendor's software. Change the software and the rules go with it. Add a second application, a web shop or an AI tool, and each one must be trusted to respect rules it cannot see.

SORlean takes a different meaning. One system means one place where the facts and the rules live: a standard PostgreSQL database that the company owns. Every application works on that database and is bound by its rules. A salesperson sees their own orders because the database shows them only those rows, whichever screen they use. A posted invoice cannot be changed because the database refuses, not because a button is greyed out. A customer logged into their portal cannot see your cost prices because those columns do not exist for them.

The practical consequences for an owner are three. First, you can have several applications, the web client, a till, a web shop, a phone app for the warehouse, an AI assistant, and they all agree, because they are all reading and writing the same facts under the same rules. Second, you can replace any one of them without touching the rules. Third, an AI agent gets exactly the same treatment as a person: it is a user with rights, and the database refuses it what it refuses anyone else. The [why page](/why) sets out the argument and the figures, and [how it is built](/docs/architecture) explains the mechanism for anyone who wants it.

## Four ways of getting there, side by side

:::matrix Five properties an owner should ask about, four ways of running the company
Property | Spreadsheets | Separate apps | A suite, per seat | SORlean
One record of each fact, shared by every department | no | no | yes | yes
The next step follows from the last without retyping | no | partial | yes | yes
Rules enforced whichever application a person uses | no | no | partial | yes
You own the data and the rules and can take them elsewhere | partial | partial | partial | yes
No fee per person, now or when the team grows | yes | no | no | yes
:::

A word on each column. Spreadsheets are free and flexible and have no rules at all. Separate apps each do one thing well and leave the joins to people. A suite gives one record and one flow, with the rules inside the vendor's code and a fee for every person who needs access. SORlean gives one record and one flow, with the rules in a database you own and no seats to pay for.

## What a day looks like

Morning: the sales manager opens the orders list and sees the whole company's pipeline; a salesperson opens the same list and sees only theirs. A quotation is confirmed; the warehouse sees a new delivery to pick, with the stock already reserved. Midday: a supplier's goods arrive and are scanned in; the purchase order's received quantity updates and the vendor bill can be drafted from it. Afternoon: the accountant imports the bank statement, matches the payments to invoices, and sees who still owes. The HR officer approves a leave request; the salary review notes on a contract stay invisible to everyone else. Evening: the owner asks the assistant "which customers owe us the most?" and gets the answer from the books, under their own rights, with the query shown.

None of that needs a person to retype anything, and none of it depends on which screen each person used.

## How to see it on the demo

The demo is a real company, Northwind, a Belgian distributor of office furniture and IT equipment with a French and a UK subsidiary and a year of history. You can sign in as nine different people and nothing you do can break it.

- Sign in as [Sam](/app/signin?as=sam&tour=rls&next=/app/r/sales/sales_orders), a salesperson, and open the orders. Then sign in as Maria, the sales manager, and open the same list: more rows, same screen.
- As Sam, confirm a draft quotation and watch a delivery appear in a warehouse Sam has no rights to. One action moved sales and stock together.
- Sign in as [Margaret at Globex](/app/signin?as=globex&tour=portal&next=/app/r/sales/sales_orders), a customer, and look for a cost price. There is none to find.
- Sign in as [Olivia](/app/signin?as=admin&tour=companies&next=/app/r/accounting/journal_entries), the administrator, and switch between the three companies: three countries, three charts of accounts, one system.
- Sign in as [Maria](/app/signin?as=maria&tour=assistant&next=/app/assistant) and ask the assistant a question about the books.

The twelve scenarios are listed [on the landing page](/#try). If you would rather start with your own company than with Northwind, the [setup wizard](/app/setup?preset=full) makes one in a few minutes with the modules you choose.

## What this does not cover

SORlean does not do payroll; the people area stops at contracts, leave, attendance and expenses, and payroll stays with your provider or your accountant, whose run is imported and posted to the books in totals. VAT returns, SEPA payment files and e-invoices are produced for you to send; the system does not transmit them itself. Localisation exists for Belgium, France, the United Kingdom, Luxembourg and the Netherlands. It is not a hosted service: you or your implementer run it on hosting you control. The screens exist and are tested, but most companies get screens shaped for their own work. There is no capacity planning, and the online shop ships with a test payment flow rather than a payment provider. The full list is on the [limitations page](/docs/limitations).

:::faq
### Do we have to move everything at once?
No, and most companies should not. Start with the area that hurts most, usually orders and stock or invoicing, and keep the other tools running beside it. Because every area in SORlean shares the same contacts and products, each area you add later joins the ones already there without a second migration.

### We are a services firm with no stock. Does "one system" still apply?
Yes. For a services firm the eight areas become contacts, quotes and orders, projects and hours, purchasing of subcontractors, invoicing from time, people, and the books. The flow is the same: a confirmed order opens a project, logged hours become invoice lines, the invoice reaches the ledger. The [services preset](/app/setup?preset=services) of the setup wizard starts a company that way.

### How is this different from buying a suite?
A suite also gives you one record and one flow. The differences are where the rules live and what you pay. In a suite, the rules are in the vendor's code and every person who needs access costs a seat. In SORlean, the rules are in a database you own, readable by any implementer, and the software is free: you pay for the work of fitting it to your business. The [cost page](/cost) has a worked example.

### Who runs it day to day?
Your people use it like any other business system. Someone technical, your implementer or your own IT person, hosts it, keeps backups and applies upgrades. That is the same arrangement you have today for your accounting tool and your website, with one difference: the data and the rules are yours, in a standard database, and a change of partner is a handover rather than a migration.
:::
