# Own your business system and its data

Your customers, your orders, your stock, your invoices, your people: that information and the rules that govern it are the lasting assets of your company. The applications you use to look at them are not. SORlean is built on that distinction. It gives a 20-to-50-person company a complete system of record that it owns outright, and lets every application, and every AI agent, work on it without being able to bend a rule.

## The problem with the usual choices

A growing company reaches the same crossroads. Spreadsheets and an accounting tool stop agreeing with each other. Somebody proposes a suite, and the company spends a year adapting itself to the suite's idea of how a business works, paying per seat for the privilege. Or somebody proposes custom software, and the company spends a year rebuilding things every business has needed since invoices were invented: parties, orders, stock, double-entry books, taxes, permissions, an audit trail.

Both paths share a flaw. The rules of the business end up inside an application: in a vendor's code you cannot read, or in your own code that nobody else can maintain. Change the application and the rules go with it. Add a second application, an integration or an agent, and each one has to be trusted to respect rules it cannot see.

## What SORlean does differently

SORlean puts the rules in the one place every application has to go through anyway: the database. A quotation cannot be confirmed beyond a customer's credit limit, a posted invoice cannot be edited, a salesperson sees only their own orders, a cost price is invisible to a customer, because the database refuses, not because a screen hides a button. The interface for working with it is generated from the same database, so every application and every agent obeys the same rules on its first request.

Three consequences matter to an owner:

- **You start complete.** 295 tables and 262 business actions cover sales, purchasing, stock, manufacturing, accounting with statutory statements for five countries, people, projects, point of sale, a web shop and marketing. You build only what is specific to your business.
- **You own everything.** The software is open source under the MIT licence. Your data sits in a standard PostgreSQL database you can copy in one command. Change implementer, application, host or country and the business comes with you.
- **Applications are interchangeable.** The web client, the online shop, the AI assistant and your own apps are all heads on the same body. Replace one and nothing else notices.

## Where the rules live, approach by approach

:::matrix Six properties an owner should ask about, five ways of getting a business system
Property | Spreadsheets | Suite, per seat | Accounting tool + add-ons | Custom build | SORlean
Rules in one place, enforced for every user and app | no | partial | no | partial | yes
Everything a business needs from day one | no | yes | partial | no | yes
You own the data and can leave with it intact | partial | partial | partial | yes | yes
No fee per seat, ever | yes | no | no | yes | yes
Change or extend without the vendor's permission | yes | no | partial | yes | yes
AI agents can act under the same rules as people | no | partial | no | partial | yes
:::

A word on each column. Spreadsheets have no rules at all; the suite enforces its rules inside its own code and charges per person; an accounting tool enforces its books and leaves everything upstream to add-ons that do not share them; custom software enforces whatever you paid to have written, and nothing else. SORlean enforces the complete set in the database and lets you add your own in the same place.

## Five claims you can check yourself

The demo at sorlean.com is a real company, Northwind, with three legal entities and a year of history. Sign in as nine different people and check these in a few minutes:

1. **A salesperson sees only their own business.** Sign in as Sam, then as Maria, the sales manager. Same screens, same data, different rows.
2. **One action moves three departments.** Confirm a quotation as Sam: the delivery is created and the stock reserved, although Sam has no rights on the warehouse.
3. **A customer sees their documents, not your costs.** Sign in as the portal customer: cost prices do not exist for them, at any level.
4. **An agent can look but not touch.** The read-only agent is refused every change by the same rules that refuse a person.
5. **The books follow the company.** Three companies, three countries, three charts of accounts, one system.

## What SORlean is not

It is not a hosted service: you run it, or your implementer runs it for you, on hosting you control. It is not a finished suite to adapt to: the screens exist, but the product is the system of record and the expectation is that your implementer builds or generates the applications your people need. It does not do payroll. Statutory files, VAT returns, SEPA payments and e-invoices, are produced for you to transmit. Localisation exists for Belgium, France, the United Kingdom, Luxembourg and the Netherlands. The complete list is on the [limitations page](/docs/limitations).

## What it costs

The software is free, with no seats and no subscription. You pay for implementation, iterations and maintenance, scoped to your business; for a simple build that rivals the yearly cost of a per-seat subscription, and the implementer commits to never exceeding the cost of a junior employee per year. The [cost page](/cost) has a worked example and a comparator you can fill with your own numbers.

:::faq
### Is this an ERP?
It covers what an ERP covers, from quotation to annual accounts, for a company of 20 to 50 people. The difference is where the rules live and who owns the result: in a database you own, not in a vendor's application you rent.

### Do we need developers to use it?
To use it, no: the web client, the till and the shop work out of the box. To adapt it to your business, you need an implementer or a technical person, as you would for any system. The difference is that the work is in plain SQL that any implementer can read, and that AI coding agents are given the rules of the project on day one.

### What happens if we stop working with the implementer?
Nothing changes for your data or your rules. They are in a standard PostgreSQL database, with the software under an open licence, and the rules are written where any other implementer can read them. Changing partner is a handover, not a migration.

### Is it finished?
No system of record is. Every area has its main flow and is tested end to end; several details are simplified and listed openly on the [limitations page](/docs/limitations). The demo shows exactly what exists today.
:::
