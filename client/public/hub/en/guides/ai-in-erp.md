# AI in ERP: what it should read, change and never touch

AI in ERP means using language models inside the system that runs your company: to answer questions about the business in plain words, build ERP dashboards and reports, read documents into drafts, and act as agents that propose or carry out work. It is useful when the model reads under the same permissions as people and changes nothing a person has not approved. This guide is for the owner or finance lead of a company of 20 to 50 people who keeps hearing "AI ERP" and wants to know what is real, what is risky, and what to ask for.

## AI ERP or ERP with AI?

Vendors use the two phrases for different things.

- **"AI ERP"** usually means a product sold as AI-first: the assistant is the main screen, and the forms are behind it.
- **"ERP with AI"** means an existing system with AI features added: a chat panel, a forecast, invoice reading.

The label matters less than one question: **where do the rules live?** If they live in the AI tool's instructions, they hold while the instructions are followed. If they live in the database the AI has to go through, they hold for every person, screen and agent, every time. Everything below follows from that.

## Where AI in ERP helps today

- **ERP reporting.** "Revenue by month this year", "Which customers owe us the most?", "What did we buy from this supplier in 2025?" The answer comes from live data in seconds, where it used to come from a spreadsheet export and an afternoon.
- **ERP dashboards.** Answers you want every Monday become cards on a board that refreshes itself, with filters for the period, the customer or the warehouse.
- **Automated reports and alerts.** The same board in each manager's inbox each week, and a message in the finance channel when overdue invoices pass a threshold.
- **Reading documents.** A supplier invoice, a receipt or an order confirmation becomes a draft bill, expense or purchase order for a person to check.
- **Drafting.** A workflow from a sentence, a reply to a customer, a purchase proposal for the products about to run out.
- **Forecasting and the close.** Cash, stock and the month-end checklist benefit most when the model works from clean, current data rather than from exports.

## AI reporting tools: from exports to questions

Most small companies report the same way: someone exports from the accounting or ERP system, cleans the sheet, builds the pivot and e-mails it. Each step costs time, and each copy drifts from the books. AI reporting tools replace those steps with a question.

What separates a good AI reporting tool from a demo:

1. **You can see the query.** An answer is a SQL query you can read, not a number to take on faith.
2. **It runs with the asker's permissions.** A salesperson asking "what are our margins?" gets what a salesperson may see, enforced by the database rather than by a polite instruction to the model.
3. **Someone can verify an answer once,** and from then on it is the official number, reused rather than regenerated.
4. **Words mean the same thing for everyone.** "Revenue" is defined once, and the AI applies the definition.
5. **Scheduled reports respect the recipient.** A report the finance lead schedules for the sales team contains the sales team's rows, not the finance lead's.
6. **Nothing is copied out.** The tool reads the system of record where it lives, so there is no second store of customer data to secure.

SORlean's [Insights](/docs/insights) is built on those six points: questions become read-only SQL run under the asker's row-level security, verified by the people who design each domain, pinned to boards and sent on a schedule, each run as its recipient.

## Copilots and agents: what AI may read, and what it may change

A **copilot** helps a person who stays in charge: it answers, drafts and suggests. An **agent** acts on its own within limits: it creates the draft, chases the invoice, files the expense. The industry is moving from the first to the second, and the risk changes with it.

| | Copilot | Agent |
|---|---|---|
| Who acts | The person | The AI, within rules |
| Typical work | Answers, drafts, summaries | Creating drafts, running searches, starting workflows |
| What can go wrong | A wrong number someone believes | A wrong change at scale |
| What it needs | Read access under the person's rights | Its own identity, its own narrow rights, and a person who answers for it |

The line that keeps a company safe is not "AI reads, people act". It is that the acts that bind the company (approve, pay, post, sign) belong to a named person, and that the system makes this so rather than hoping the AI remembers. Our guide on [what AI can safely do in a back office](/guides/ai-in-the-back-office) goes through that list task by task.

## The risks, in plain words

- **Messy master data.** AI is only as good as the data it reads. Duplicate customers, products coded three ways and invoices without a due date give confident wrong answers. Clean data is the first AI project.
- **Hallucinated numbers.** A model asked for a figure can produce one. The cure is to make it write a query that runs against your data and to show that query, so the number is computed rather than invented.
- **Blast radius.** An agent with write access can make a thousand changes in the time a person makes one. Narrow rights per agent, drafts instead of final records, approvals by people and an audit trail that names the responsible person limit the damage of a mistake.
- **Data leaving the company.** Every tool that copies your ERP data to answer questions is one more place to secure. Prefer AI that reads in place and sends the model only the result it needs to summarise.
- **Permissions that drift.** If the AI tool has its own permission settings, they will drift from the ERP's. Permissions should be enforced once, where the data is.

## The guardrails to ask for

1. **Database-enforced permissions.** Row-level security in the database, so the AI, a screen and an integration get the same answer to "may this person see this row?"
2. **Read-only by construction for questions.** The AI's queries run in a read-only transaction, one `SELECT` at a time, with a time limit.
3. **Human verification.** People with the authority to do so mark an AI answer as correct, and the system remembers who and when.
4. **Agents as users.** Each agent has its own key, its own roles and a named human principal, and is refused exactly as a person would be.
5. **An audit trail.** Every change records who made it, through which key, on whose behalf.
6. **Approvals for the binding acts.** Paying, posting and signing stay with people, and the database refuses an agent that tries.

## How SORlean does it

SORlean is an open-source system of record whose rules live in PostgreSQL: constraints, row-level policies, state machines and actions. The AI sits on top of those rules, not beside them.

- **Ask in plain words.** The [assistant](/docs/assistant) writes one read-only `SELECT`, runs it on your own request with your rights, and shows the SQL, the chart and the rows.
- **Keep and check answers.** [Insights](/docs/insights) saves the question, has it verified by someone who designs that domain, pins it to boards with filters, and sends it by e-mail, Slack, Discord or as a to-do, each run as its recipient. Alerts watch a number for you.
- **Share without leaking.** A board can be [embedded in a customer portal](/docs/insights-embed), run as a read-only agent with the customer locked in by the database.
- **Agents under the same rules.** Claude, ChatGPT, Cursor or your own agent connect through the [MCP server](/docs/mcp) with a scoped key and a human principal, and every refusal has a code and a hint.
- **Nothing copied, nothing per seat.** The AI reads your database where it is; there are no viewer licences.

You can check all of this on the demo: ask the same question as the sales manager and as a salesperson, and watch the row-level security change the answer.

## Will AI replace ERP?

No. An ERP is the record of what the company owes, owns, sold and promised, and the rules that keep that record correct. AI changes how people reach the record (by asking instead of clicking), and it takes over repetitive work around it (reports, data entry, follow-ups). The record and its rules have to exist and be trustworthy for the AI to be any use. If anything, AI raises the bar: a system whose rules live only in screens is a poor foundation for agents that do not use the screens.

## A checklist for your evaluation

- Show me the SQL behind an AI answer.
- Ask the same question as two users with different rights. Do the answers differ as they should?
- Can a manager verify an answer, and does the AI reuse it?
- Can I define "revenue" once?
- Is a scheduled report run with the recipient's rights or the sender's?
- Can an agent approve, pay or post? (It should not.)
- Where does my data go when the AI answers? Is anything copied?
- What does each viewer or seat cost?

:::faq
### How can AI be used in ERP?

To answer questions about the business in plain words, build dashboards and scheduled reports from those answers, alert people when numbers move, read invoices and receipts into drafts, draft workflows and messages, and run agents that do routine work within narrow rights. Approving, paying, posting and signing stay with people.

### Does ChatGPT work with an ERP?

It can, through an integration that gives it a key with limited rights. SORlean ships an MCP server that ChatGPT, Claude and other clients connect to; every question runs as read-only SQL under that key's permissions, and every change is refused or allowed by the database exactly as for a person.

### Is AI going to replace ERP?

No. AI changes how people use the ERP and automates work around it, but the record of the business and the rules that keep it correct remain. AI needs them more, not less.

### Can AI replace SAP or a large ERP?

AI does not replace the system of record; it replaces some of the screens and much of the reporting work. A company of 20 to 50 people choosing a system today should choose one whose rules are enforced in the database, so AI agents can be let in safely later.

### Is it safe to let AI read our financial data?

It is when the AI's queries run under the asker's own permissions, read-only, in the database, and the model receives only the result it summarises. Ask your vendor to show the query and to prove that two users get different answers.

### What does AI in ERP cost?

In SORlean, the software is free and the AI costs only its model calls, shown call by call; saved reports, boards, schedules and alerts run SQL, not the model, so they cost nothing more. Elsewhere, AI features are often priced per seat or as a premium tier: ask for the price per user and per month, all included.
:::

## Sources

- SORlean, [AI dashboards and automated reports](/docs/insights), [Embedded analytics](/docs/insights-embed), [The AI assistant](/docs/assistant) and [Connect an MCP client](/docs/mcp), December 2026
- SORlean, [What AI can safely do in a small company's back office](/guides/ai-in-the-back-office)

Spotted an error? Tell us on the [contact page](/contact) and we will correct it and update the date.
