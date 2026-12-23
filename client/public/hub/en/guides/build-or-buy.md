# Build, buy, or start from an open foundation

A company that has outgrown its tools faces a choice it has usually heard framed as two options: buy a product off the shelf or have something built. There is a third, and it changes the arithmetic. This guide puts the three side by side on the eight questions that matter, says when each is the right answer, and explains concretely what "starting from a foundation" means when the foundation is SORlean.

## The classic choice, and why it feels bad

Buying off the shelf is fast and known. You sign, you configure, you train, you adapt the company to the product's idea of how a business works. The rules of your business live in the vendor's code, every person who needs access costs a seat, and when the product does not do something you either live without it or pay for an add-on that may not share the product's rules.

Having something built is the opposite. You get exactly what you asked for, and nothing else. The team spends the first months on things every business has needed since invoices existed: contacts, orders, stock, double-entry books, taxes, permissions, a history of changes. Those parts are hard to get right and nobody will thank you for them. Then the one developer who understands the result moves on.

Both paths feel bad because both make you pay for the wrong thing. Off the shelf, you pay forever for software that mostly is not about you. Custom, you pay once for software that is all about you, including the eighty per cent that did not need to be.

## The third option

Start from an open foundation: a complete system of record, already built and tested, under a licence that lets you own your copy, and build only the part that is specific to your business. The foundation gives you the eighty per cent; your implementer builds the twenty.

This is what SORlean is. The software is open source under the MIT licence. It covers contacts, sales, purchasing, stock, manufacturing, accounting with statutory statements for five countries, people, projects, a till, a web shop and marketing, with every rule enforced in one PostgreSQL database that the company owns. Your implementer adds your products, your rules and your screens, in plain SQL any other implementer can read. The [why page](/why) sets out what is there to start from.

## The three options side by side

:::matrix Eight questions, three ways of getting a business system
Question | Off the shelf | Custom build | Open foundation (SORlean)
Time to start | weeks | months | weeks
Upfront cost | low to medium | high | medium, scoped
Ongoing cost | per seat, grows with the team | maintenance of your own code | work, capped at a junior employee a year
Fit to your business | you adapt to it | exact | complete core, your specifics added
Changes | vendor's roadmap, or add-ons | yours, if the developer is still there | yours, in readable SQL any implementer can take over
Integrations and AI agents | through the vendor's connectors | each one is custom work | every app and agent works on the same database under the same rules
Ownership | you rent the software, export the data | you own the code | you own the data, the rules and the software
Risk | lock-in, price rises, discontinued features | key-person dependency, the hard parts done badly | an implementer to choose, hosting to run
:::

The columns are deliberately short. The rest of this guide explains the rows that decide most choices: fit, changes and ownership.

## When off the shelf is right

Buy a product when your business is close to the product's model and you intend to stay that way. A company that sells standard goods in one country with simple pricing, no production and no portal will be well served by a mature product, and the vendor's training, support and roadmap are worth the seats. Buy a product when nobody in or around the company will ever want to read or change a rule. And buy a focused product when the requirement is one function only: invoicing for a freelancer, a help desk, payroll. A system of record is more than that job needs.

The [decision guide](/docs/choosing) in the docs says the same from the other side: when to choose something else.

## When a custom build is right

Build from scratch when the business itself is the software: a product company whose data model is its competitive edge and has nothing in common with orders and invoices, or a company whose regulatory or technical constraints forbid any foundation it did not write. Build when you have a technical team that will stay, and when the standard parts, books, taxes, stock, permissions, are genuinely not needed. That last condition is rarer than it sounds. Most companies that start a custom build discover the standard parts in month three.

## When an open foundation is right

Start from a foundation when your business has the standard parts and something of its own on top. A distributor with customer-specific pricing and a portal. A manufacturer with a particular way of planning work orders. A services firm that bills by milestone in a way no product supports. A shop with a till and an online store that must share one stock.

Start from a foundation when several programs will touch the same data: a web client, a shop, a phone app for the warehouse, an integration with a carrier, an AI assistant. Rules in the database mean none of them can forget one.

Start from a foundation when ownership matters: when you want the data, the rules and the software to be yours, in a standard database you can copy in one command, under a licence that lets you leave. The guide on [who owns your business data](/guides/who-owns-your-data) goes into what that means at exit.

And start from a foundation when you want to use AI to build and to run. A coding agent given the rules of the project can extend the system in the project's own style; a runtime agent given a scoped key can work the business under the same rules as a person. Both are harder on a product you cannot read and on custom code nobody documented.

## What "start from a foundation" means, concretely

Four things, in the order they happen.

**A complete system of record on day one.** Install SORlean, load your company, and you have contacts, quotations and orders, deliveries and stock, purchase orders and vendor bills, invoices and the ledger, VAT, bank reconciliation, employees and leave, projects and hours, a till and a shop, each with its main flow tested from end to end. The demo company, Northwind, shows all of it with a year of history; [the twelve scenarios](/#try) take you through the parts that matter to an owner.

**Build only what is yours.** The implementation is a scope: your chart of accounts and taxes, your products and price lists, the fields your records need, the rules that are specific to you, the screens your people work in, the integrations with your bank, your shop and your suppliers. Many of these need no technical work at all: custom fields are declared and checked by the database, workflows with approvals are rows rather than code, price rules are data. The ones that do need work are a table, a rule and a test. The [implementation recipes](/docs/recipes) show eight common ones, from a supplier approval to a loan of equipment to customers.

**In plain SQL any implementer can read.** The rules live in the database as readable functions and constraints, with a comment on every table and column. A new implementer, or a new developer at the same one, opens the schema and sees what the business enforces and why. There is no proprietary runtime to learn and no vendor to ask. The [schema reference](/docs/schema) is generated from the live database, so it is always what is actually there.

**With AI coding agents given the rules on day one.** The repository ships its own instructions for coding agents: where things live, what is generated, what never changes, what needs a person's approval, and what "done" means. Claude Code, Codex, Cursor and others read them before their first change, so an agent's first contribution already looks like the rest of the code: logic in SQL, contract regenerated, tests and documentation updated. The [prompts for coding agents](/docs/agent-prompts) include a base prompt, task prompts for the common jobs and a review prompt, and a prompt builder that writes the first one from a description of your business. Your implementer uses these; so can your own technical person later.

## What the foundation route asks of you

An implementer to choose, and the guide on [choosing an implementer](/guides/choosing-an-implementer) says how. Hosting to run: a managed PostgreSQL database and a small server, on an account you own, which your implementer sets up and watches. An accountant's review of the localisation pack before the books go live. And a scope decided before the work starts, because the single most common way a system project overruns is deciding what it must do after the work has begun. The [cost page](/cost) puts figures on all of this and lets you change them.

## What this does not cover

SORlean is not a hosted service and not a finished suite to adapt to: the screens exist and are tested, but the expectation is that your implementer shapes or generates the screens your people need. It does no payroll. VAT returns, SEPA files and e-invoices are produced for you to send rather than transmitted. Localisation exists for Belgium, France, the United Kingdom, Luxembourg and the Netherlands. It is a database first, so an organisation that cannot operate or buy a managed PostgreSQL should choose something else. FIFO is valued as average cost, there is no capacity planning, kits are not expanded when sold, and the shop ships with a test payment flow rather than a payment provider. The full list is on the [limitations page](/docs/limitations).

:::faq
### Is an open foundation just a custom build with a head start?
In one sense, yes: you end up owning a system shaped to your business. The difference is what you did not have to build and prove. Books that balance, stock that reserves, permissions that hold for every application, a history of every change: these are the parts that take months and that custom projects get wrong first. On a foundation they are done, tested and documented before your scope begins.

### What if the foundation does not do something we need?
Then it is built, in the same place and the same way as everything else, by your implementer or a coding agent with the project's rules. Because the foundation is open and readable, "does not do it yet" is a scope item rather than a dead end. If the missing part is central to your business and far from anything a system of record does, a custom build may still be the better route.

### Does the free software mean nobody is responsible for it?
The software is open source and maintained publicly; your implementer is responsible for your installation, its hosting, its upgrades and the parts built for you. ADSYME commits to that work never costing more per year than a junior employee, with senior-level support. If you part ways, another implementer can read everything the first one did.

### How is this different from a suite that is also open source?
Several suites are open source, and for a company that fits their model they are a good choice. The difference SORlean claims is where the rules live. In a suite the rules live in the application's code, so a second application or an agent must be trusted to respect them. In SORlean they live in the database, so nothing that touches the data can bend them. The [decision guide](/docs/choosing) compares the approaches without naming products.
:::
