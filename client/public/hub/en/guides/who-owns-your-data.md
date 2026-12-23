# Who owns your business data, and what happens when you leave

Every vendor will tell you that your data is yours. Few will tell you what that means on the day you stop paying. This guide walks through the exit from three kinds of system, explains the difference between an "export" and a copy of the database, gives you the five questions to ask any vendor before you sign, and says how SORlean answers each. Read it before choosing a system, not after.

## The question nobody asks at the demo

A company of 20 to 50 people will change its business system perhaps twice in twenty years. Each change happens under pressure: a vendor has raised prices, a product has been discontinued, an implementer has gone quiet, the company has been bought or has bought someone. At that moment the question is not "what does the new system do?" but "what can we take with us?"

The answer depends on a decision made years earlier, at the demo, when nobody asked it. Who owns the data, in what form, with what attached to it, and what does it take to run it somewhere else?

## Three exits

**Leaving a hosted suite.** You pay per seat for a product the vendor runs. When you leave, the contract gives you a period to export. The export is a set of files, usually one per kind of record: customers, products, orders, invoices. The screens, the reports, the workflows and the rules you spent two years configuring are the vendor's and stay behind. The history of who changed what is sometimes exportable, often not. After the period, your account is deleted, and the only copy of your business's last ten years is the files on a laptop.

**Leaving a SaaS accounting tool.** The books are the most regulated data the company has and the most likely to be audited years later. The export gives you the ledger as lines and the invoices as PDFs. The links between them, which payment settled which invoice, which bank line was matched to what, are often lost or reduced to a reference number. The tool's rules about what could be edited and when are gone. The new tool imports opening balances and starts again; the detail of the previous years lives in the files, readable only as long as the format is.

**Leaving a self-run system.** You own the database. The exit is a copy of it, taken in one command, and the question is only whether another system or another implementer can read it. If the system is open source, in a standard database, with the rules written where a reader can see them, the answer is yes, and the exit is a handover. If the system is custom code one developer wrote, the database is yours but the understanding may not be.

## What "export" gives you, and what a database copy gives you

These two words are used as if they meant the same thing. They do not.

An **export** is a set of tables as spreadsheets or text files. You get the rows. You usually lose four things.

- **The links.** An invoice line pointed at a product, a customer and an order. In the export, it carries their names or codes, and the new system must match them up again, which fails for every renamed product and every duplicate customer.
- **The history.** Who changed the price, when, from what. Most exports give the record as it is now, not how it got there.
- **The rules.** A posted invoice could not be edited; a salesperson could see only their own orders; an order above the credit limit needed approval. None of that is in a file of rows. The new system has its own rules, or none.
- **The context.** Notes, attachments, approvals, the e-mail that accompanied the quotation. Some exports include them; many do not.

A **database copy** is the whole thing: every table, every link between them as the database kept it, every rule as a readable function or constraint, every history line in the audit log, every attachment reference. Restore it on another server and the business is there, with its rules, exactly as it was. The difference is not technical nicety. It is whether, five years from now, you can prove what happened and keep working while you decide what to do next.

:::matrix What you have the day after you leave, by kind of system
What you keep | Hosted suite | SaaS accounting tool | Self-run, closed code | SORlean
The records, as rows | yes | yes | yes | yes
The links between records, intact | partial | partial | yes | yes
The history of every change | partial | no | partial | yes
The business rules, readable | no | no | partial | yes
The software, to keep running it | no | no | partial | yes
Time to be running elsewhere | months | months | depends on the developer | hours for the data, a handover for the rest
:::

The matrix is about kinds of system, not named products; a given vendor may do better or worse than its column. That is exactly why the questions below are worth asking.

## Five questions to ask any vendor

Ask them at the demo, in writing, and keep the answers.

1. **In what format do we get our data when we leave?** Files per table, or a complete copy of the database? If files, in which format, and is every table included, including settings, notes and attachments?
2. **Do the links between records survive?** Does an invoice line still point at its product and order, by a key that will match, or only by a name?
3. **Do we get the history?** Every change to every record, with who and when, or the current state only?
4. **Do we get the rules?** The permissions, the approval thresholds, the states a document goes through: can we read them, and could another system enforce them?
5. **How long until we are running somewhere else?** With what, run by whom, and what do we pay you for during the transition?

A vendor who answers all five plainly is one you can leave, which is the best reason to stay.

## How SORlean answers each

**Format.** Your data sits in a standard PostgreSQL database that you or your implementer run on hosting you control. A copy is one command, and the result restores on any PostgreSQL server. There is no export step because there is nothing to export from: the database is the business.

**Links.** Every reference between records is a real database reference, kept by the database, and it comes with the copy. An invoice line in the copy points at the same product, customer and order it pointed at before.

**History.** Every change to an audited record is written to an append-only log: who changed which field, from what to what, when, and, when an AI agent did it, which agent, which key and which person was accountable for it. The log is a table in the same database and comes with the copy. On the demo, change a contact's e-mail as [Maria](/app/signin?as=maria&tour=history&next=/app/r/core/parties) and open the History tab to see one entry being written.

**Rules.** The rules are in the database as readable functions and constraints, with a comment on every table and column saying what it is for. Another implementer opens the schema and reads what the business enforces. The [schema reference](/docs/schema) is generated from the live database and shows the same thing in a browser.

**Software.** SORlean is open source under the MIT licence. The licence lets you use, change and keep it without permission from anyone. There is no proprietary runtime: it needs PostgreSQL and a Python process, both freely available. If the project ended tomorrow, your copy would keep running and any implementer could maintain it.

**Time.** Hours for the data, because the copy is the data. A handover for the rest: a new implementer reads the schema, the documentation that ships with the repository, and the instructions written for coding agents, and takes over without a migration.

## The audit log as evidence

One consequence deserves its own paragraph. Because the history comes with the copy, and because it records every change to the records that matter with who, when and from what, the database is also the evidence. An auditor asking why an invoice has that amount sees who set it. A dispute with a customer about a delivered quantity is settled from the record of the stock movement. A question about whether a person or an agent posted an entry is answered from the entry itself. Secrets never enter the log, and customers never see these columns. The [why page](/why) lists this among the five claims you can check on the demo.

## What this does not cover

Owning the database means running it, or having your implementer run it; SORlean is not a hosted service. A copy is as good as the backup routine behind it, which is part of the maintenance your implementer provides. Attachments stored in an outside file store come with their references, and the files themselves follow your arrangement with that store. Statutory files, VAT returns, SEPA payments and e-invoices, are produced as files for you to send and are kept as attachments; the transmission record lives with whoever transmitted them. Localisation covers five countries. The full list is on the [limitations page](/docs/limitations).

:::faq
### If the data is ours either way, why does the software licence matter?
Because data without the software that understands it is a pile of tables. An MIT licence means you may keep running the software that reads your data for as long as you like, change it, and hand it to another implementer, without asking anyone. A proprietary licence ends with the contract, and with it the ability to open your own records in the system that made them.

### We are not technical. Who takes the copy?
Your implementer does, as part of maintenance, and a backup is the same operation done every night. You should ask to see one restored once a year, on a scratch server, and to be shown your own business in it. That ten-minute exercise is the proof that the exit works.

### Does the hosting provider own anything?
No. The database runs on an account in your name, at a provider you choose. The provider stores the bytes and charges for the server; it has no rights over the data and no part in the software. Moving to another provider is a copy and a restore.

### What happens to the history if we change implementer?
Nothing. The history is rows in your database, and the new implementer inherits them with everything else. The handover is a matter of reading the schema and the documentation, both of which ship with the software, rather than of migrating anything.
:::
