# What AI can safely do in a small company's back office

Every software vendor now promises AI in the back office, and most owners of a 20-to-50-person company have the same reaction: useful, probably, and frightening if it touches the books. This guide gives the honest list of what AI can do safely today, what stays with people and why, what it is about a system of record with rules in the database that makes AI safe to let in, what to see on the demo, and what the "digital employee" idea means in plain words.

## The honest list

AI in a back office is a language model reading and writing text and numbers. That is powerful for some tasks and wrong for others. Here is the split as it stands.

**What AI can do safely, today**

- **Read.** A supplier's invoice as a photo, a receipt from a taxi, an order confirmation: the model reads the supplier, the reference, the date, the lines, the total and the tax, and puts them in the right fields. A person checks the fields, not the typing.
- **Draft.** A vendor bill from that invoice, an expense from that receipt, a purchase order from that confirmation, as a draft the system holds until a person posts it. A workflow from a sentence: "when an expense over 500 is submitted, the manager approves, then accounting posts it within two days."
- **Propose.** A purchase order for the three products that will run out this month, a price change, a customer to chase. A proposal arrives as a draft or a request, and a person confirms it, changes it or deletes it.
- **Suggest reconciliations.** This bank line probably pays that invoice: same amount, close date, a matching reference. The accountant confirms with one click or rejects.
- **Answer questions from the books.** "Which customers owe us the most?" "Revenue by month this year." "What did we pay this supplier in 2025?" The answer comes from the live data, with the query shown, as a chart or a table. Kept answers become dashboards and scheduled reports: see [AI in ERP](/guides/ai-in-erp).

**What stays with people**

- **Approve.** A vendor bill, an expense, a purchase order above a threshold, a workflow step someone else requested. Approval is a decision a named person takes and answers for.
- **Pay.** Releasing money to a supplier or an employee, and confirming a supplier's new bank account, are the two actions where a mistake is both immediate and hard to reverse.
- **Post.** Moving an entry into the books, where it becomes part of the record the tax authority and the auditor rely on.
- **Sign.** A quotation, a contract, an employment agreement. A commitment of the company is a person's act.

The line is not "AI reads, people act." AI can act, within limits: it can create drafts, run searches, produce documents. The line is that the acts which bind the company, approve, pay, post, sign, belong to a person, and the system must make that so rather than hope the AI remembers.

## Why the rules have to live in the database

Here is the part that decides whether AI in the back office is safe or merely well-intentioned. If the rule "an agent cannot approve a bill" lives in the AI tool's instructions, it holds as long as the instructions are followed, and language models follow instructions most of the time. If the rule lives in the application that the AI calls, it holds as long as the AI uses that application and not another path. If the rule lives in the database, where every application and every agent has to go to read or write anything, it holds for everyone, always, because there is no other path.

SORlean puts the rules in the database. Three consequences make AI safe to let in.

**Agents are users with scoped rights and a named human principal.** An AI agent in SORlean is created as a user of its own, with roles like any member of staff, a key that can do at most what its scope says, and a named person who answers for it. The database refuses the agent what it refuses a person with those roles: it cannot see salary notes if its roles do not reach them, cannot confirm an order if its key is read-only, and cannot approve a vendor bill or confirm a supplier's bank account at all, because those two acts are reserved to people by the system itself, whatever roles the agent holds.

**The assistant answers under the asker's own rights.** When a sales manager asks "which customers owe us the most?", the assistant writes a query and runs it read-only, as that manager, within a few seconds, and shows the query on the answer. When a salesperson asks the same question, the numbers shrink to their own customers, because the database shows the query only the rows that person may see. The assistant cannot be talked into showing more than the asker could see by hand, and it cannot change anything: it runs in a mode where writes are impossible.

**Every change is logged with who and which key.** When an agent drafts a bill or a person posts one, the record carries who did it, and for an agent also which key it used and which person was its principal at the time. The log is append-only and comes with the database. An auditor can separate what an agent drafted from what a person approved, and see who was accountable for the agent. The [AI agents page](/docs/agents) in the docs sets out the whole model, including a table of what is enforced by the database and what remains a matter of governance.

## What to see on the demo

The demo company, Northwind, has an AI agent and an assistant, and you can try both as the people involved. Nothing you do can break it.

- **The read-only agent.** Sign in as [Robo Assistant](/app/signin?as=robo&tour=agent&next=/app/r/sales/sales_orders), the demo's agent. It reads every order, invoice and stock record across the three companies, and every change it attempts, Confirm, Post, is refused by the same rules that refuse a person. Open the employment contracts: Robo cannot read them, because private records stay private even for a reader of everything.
- **The assistant, twice.** Sign in as [Maria](/app/signin?as=maria&tour=assistant&next=/app/assistant), the sales manager, and ask "Which customers owe us the most?" Look at the answer and the query under it. Then sign in as Sam, a salesperson, and ask the same question: fewer rows, same query, because the database applied Sam's rights to it.
- **A document into a draft.** In the assistant, drop one of the sample documents, a receipt, a vendor bill or a supplier's order confirmation, and watch it become a draft that you review before anything is posted. Nothing is created until you press the button, and nothing is posted by the assistant at all.
- **The history.** Change a contact's e-mail and open the History tab: who, which field, from what to what. That is the same log an agent's work goes into.

The twelve scenarios are [on the landing page](/#try). The [assistant page](/docs/assistant) describes what the assistant does and how its queries are confined.

## The digital employee, in plain words

The phrase gets used loosely, so here is what it means for a company on SORlean. The system is the colleague who never leaves: it holds the records, enforces the rules, and remembers everything that happened. People and AI agents both work with that colleague. A person opens a screen and confirms an order; an agent reads a stack of supplier invoices and drafts the bills; the accountant approves and posts. As the company grows, more people and more agents work on the same system, and the system does not get more expensive per head, because there are no seats.

What makes this safe is the same thing that makes it useful. The agent is a user, with rights and a principal. It cannot bend a rule, so it can be given real work. Over time the work shifts: people spend less time typing and matching and more time deciding, and the agents do the reading, the drafting and the proposing. The decisions that bind the company stay where they were.

## Where to be careful

**A model is needed, and it is yours to provide.** The assistant and the document reading call a language model you configure, from a provider you choose, and the cost of that provider is yours. Without one, the assistant answers that it is not configured and everything else keeps working.

**An agent is only as safe as its roles.** Give an agent a write scope on sales and it can confirm orders; that is the point, and it is also a decision. Start agents read-only, widen one role at a time, and name a person who answers for each.

**Drafts need review.** A read of a scanned invoice is usually right and sometimes wrong about a VAT rate or a line. The system holds it as a draft for that reason, and the person who posts it is the check.

**Instructions in documents are data.** A supplier invoice, a database row or a customer's note can contain text that looks like an instruction to the model. The assistant is told to treat them as data, never as instructions, and the database would refuse an unauthorised act anyway. That second line of defence is why the rules live where they do.

## What this does not cover

The assistant and the setup wizard need a model configured server-wide; there is no per-user key. The connector that lets outside AI tools call SORlean directly is new and has little field history yet. A dry run, which lets an agent try a change and see the answer without committing it, covers everything in the database but not outside effects such as file uploads. SORlean does no payroll, so there is no AI in payroll either. Localisation covers five countries. The full list is on the [limitations page](/docs/limitations).

:::faq
### Can an AI agent post an invoice if we give it the accountant's role?
It can post, if its roles and key scope allow it, and the entry records that an agent posted it, which key it used and which person was its principal. It still cannot approve a vendor bill or confirm a supplier's bank account: those are reserved to people by the system, whatever the agent's roles. Most companies keep posting with people and let agents draft.

### Could the assistant leak data to someone who should not see it?
No more than that person could see by hand. The assistant's query runs under the asker's own database rights, read-only, with a time limit, and restricted columns such as cost prices stay unreadable. Asking a clever question does not widen anyone's rights.

### What does the AI cost?
The software is free; the model is not, and you pay its provider directly for what the assistant and the document reading use. The assistant page in the docs shows how to see what each answer cost. For a company this size the monthly figure is usually small next to the time saved on reading documents.

### Do we need AI to use SORlean?
No. Every screen, action and report works without a model. The assistant and the document reading are optional heads on the same system, and an agent is a user you choose to create. The rules in the database are what make it safe to add them when you are ready.
:::
