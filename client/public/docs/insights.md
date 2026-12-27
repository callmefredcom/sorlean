# AI dashboards you can check, built on your own data

An AI dashboard is a set of charts and tables you build by asking questions in plain language instead of writing queries or modelling a data warehouse. In SORlean, Insights turns each answer of the [AI assistant](/docs/assistant) into a saved question: one read-only SQL query you can read, verify, pin to a board, filter, send on a schedule and watch with alerts. Every run happens with the permissions of the person who looks at it.

Insights is part of every SORlean installation. There is no second product to buy, no data copied into another tool, and no second permission model to keep in step with the first.

## What you get

- **Ask in plain language.** "Revenue by month this year", "Which customers owe us the most?", "Open orders by salesperson". The assistant writes one `SELECT`, runs it with your rights and shows a chart, the rows and the SQL.
- **Save the answer, not the rows.** *Save* under an answer keeps its SQL, its chart and its title. Whoever opens it later gets fresh rows, and only the rows their roles allow.
- **Verify it once.** A person who designs the domains the question reads checks the SQL and marks it *verified*. Verified questions are the official numbers, and the assistant starts from them when someone asks something similar.
- **Pin it to a board.** A board is a business intelligence dashboard of question cards, laid out in up to three columns, with filters (period, customer, warehouse) that feed every card at once.
- **Get it on a schedule.** Automated reports by e-mail, to a Slack or Discord channel, or as a to-do in *My work*: every day, every week, every month. Each recipient's copy is run as that recipient.
- **Be told when a number moves.** An alert checks a question as often as you choose and tells you once when the number crosses the line you set, again only after it has come back.
- **Share it outside SORlean.** A public link to a frozen snapshot, or a live board embedded in your customer portal. See [Embedded analytics](/docs/insights-embed).
- **Teach it your words.** Business definitions ("revenue is posted customer invoices net of credit notes, by invoice date") are handed to the assistant before it writes SQL, so the same word gives the same number for everyone.

## How it works

1. **You ask.** In the assistant (the side panel or `/app/assistant`) you type a question. This is conversational analytics: follow-ups such as "and last year?" work.
2. **The assistant writes one read-only query.** It picks the tables the question needs from the live schema, reads their column descriptions, the business definitions that apply and up to three verified questions that resemble yours, and writes one `SELECT`. This is text to SQL, with the SQL always visible.
3. **The query runs as you.** It runs on your own authenticated request: your database role, your companies, row-level security and column privileges, in a read-only savepoint with a 5-second timeout and a 500-row cap. It cannot show you a row you could not open on any other screen.
4. **You keep what is right.** *Save* stores the question. *Pin to board* stores it and puts it on a board in one step.
5. **Someone checks it.** *Verify* on the question's page records who checked it and when. Changing the SQL later clears the mark.
6. **It keeps working.** Boards rerun their cards each time they open; subscriptions and alerts are run by the worker in the background.

Nothing in this chain trusts the language model. The model never receives credentials, never sees your data before the query runs, and its SQL is refused before it reaches the database if it is anything but a single `SELECT` or uses a session or server function (`query_rejected`). The same guard runs every time a saved question runs again, so a question edited by hand is held to the same rule.

## The same board, the right numbers for everyone

A saved question stores SQL, never rows. When Léa, a salesperson, opens the board *Open orders by customer*, the cards run as Léa and show her customers. When Karim in finance opens the same board, they show every customer of every company he works in. When a customer sees it embedded in your portal, it runs as a read-only agent with the customer locked in.

This is row-level security doing what it does everywhere else in SORlean: the rules are PostgreSQL policies generated from your roles, so the board needs no permission settings of its own and cannot drift from the rest of the system. A colleague who may not read hourly costs does not read them on a board either.

> [!TIP]
> On the public demo, pin a question as Maria (sales manager), share the board, then open it as Sam (salesperson). Same board, fewer rows.

## Save, verify and reuse a question

On an answer card, **Save** asks for a title and whether to share the question with the company. A private question is yours alone; a shared one can be opened, pinned and subscribed to by everyone who reads the core domain, each with their own rows.

The question's page (`/app/insights/questions/{id}`) shows the result, the SQL behind it, its alerts and these buttons:

| Button | Who sees it | What it does |
|---|---|---|
| Pin to board | everyone who may write | adds the question to one of your boards, or to a new one |
| Subscribe | everyone who may write | sends it to you on a schedule |
| Alert me | when the result has a number | watches the first row's value |
| Verify / Withdraw verification | people who design every domain the SQL reads | marks the question checked, or not |
| Edit | its owner, and curators for a shared question | changes the title, SQL, parameters and chart |
| Share / Make private | its owner | shares it with the company, or takes it back |

**Who may verify.** The database decides: admin level in every business domain the SQL reads (a sales manager verifies a sales question, an accountant an accounting one), or a core administrator. Someone who can only read sales cannot certify a sales number. Verification is an event (`core.insight_question.verified`), so a webhook or a workflow can react to it.

**Why verify.** Verified questions are the examples the assistant follows for similar questions, so one correction improves every later answer. Only boards whose cards are all verified can be shared outside SORlean.

## Parameters: one question, any period

Write `:name` in the SQL for a value that changes and declare it with a kind:

```sql
select date_trunc('month', date) as month, sum(net_total) as revenue
  from accounting.journal_entry
 where type = 'customer_invoice' and state = 'posted' and date >= :from_on
 group by 1 order by 1
```

with the parameter `from_on`, kind `date`, default `start_of_year`. The kinds are `date`, `number`, `id` (a record id) and `text`. Dates accept `2026-01-31`, `today`, `start_of_week`, `start_of_month`, `start_of_quarter`, `start_of_year` and offsets such as `-30d`, `-3m` or `-1y`.

Values are checked by their kind in the database (`param_invalid` otherwise) and bound as typed parameters. They are never pasted into the SQL, so a value cannot change what the query does. A `:name` the SQL uses without declaring it is refused when you save (`param_undeclared`).

## Boards and filters

A board (`/app/insights/boards/{id}`) is your AI dashboard: cards in up to three columns on a wide screen, one column on a phone, each with its chart, its rows on demand and a link to its question.

- **Filters.** *Add filter* creates one (a label, a kind, a default). In *Edit layout*, a card's *Parameters* maps each parameter of its question to a filter or to a fixed value; a parameter named like a filter follows it automatically when you pin. Change a filter once and every card follows.
- **Layout.** *Edit layout* moves cards, sets their width (one, two or three columns) and removes them.
- **Sharing.** *Board settings* shares the board with the company. A shared board shows shared questions only, and a question a shared board shows stays shared (`question_not_shared`, `question_in_use`).
- **One card never sinks the board.** A card whose question fails, or that its viewer may not read, shows why; the others run.

## Scheduled reports by e-mail, Slack, Discord or in-app

*Subscribe* on a board or a question sends it on a schedule: every hour, day, week, two weeks or month. Choose where it goes:

- **E-mail**, to the recipient's address, as a digest built for mail clients: numbers, bars and tables, with a link back to SORlean.
- **A Slack or Discord channel**, through the channel's incoming webhook, which an administrator adds under *Insights › Delivery* (in Discord: the channel's settings › *Integrations* › *Webhooks* › *New Webhook* › *Copy Webhook URL*). The URL is write-only: nobody reads it back through the API. A Discord message carries one embed per card and never pings anyone, whatever a value says.
- **My work**, as a to-do on the board or question, with a line per card.

Each subscription runs as its recipient. A digest a manager sends to a salesperson contains the salesperson's rows, not the manager's. You subscribe yourself; a curator (someone who designs a domain) can subscribe colleagues. A private board or question is only ever sent to its owner.

The first send goes out at the worker's next round, within minutes; *Insights › Delivery* lists subscriptions, lets you pause or remove them, and shows the recent deliveries with their outcome.

## Alerts on a number

*Alert me* on a question watches one column of its first row: when it goes above, reaches, goes below, falls to or differs from a threshold, or simply changes. Choose how often to check (every 15 minutes, hour or day) and where to be told.

An alert speaks once when the number crosses the line, not at every check while it stays there, and again only after it has come back. The check runs as the recipient, like a subscription. A typical alert: *Overdue invoices*, column `total`, goes above 15,000, checked every hour, to the finance team's Discord or Slack channel.

## Business definitions

*Insights › Definitions* holds what your words mean in this company: revenue, active customer, overdue, gross margin. Each definition is sent to the assistant either with every question (*always*) or when a question shares its words (*relevant*, the cheaper default). Curators write them; everyone benefits from them.

Together with verified questions, definitions are the company's own knowledge: plain records in the database, audited, readable and editable like any other.

## AI dashboard or traditional BI dashboard?

| | Traditional BI dashboard | SORlean Insights |
|---|---|---|
| Building a chart | A data model and a query or a drag-and-drop editor | A question in plain language; the SQL is shown |
| Where the data lives | Copied or synced into the BI tool | Read where it is, in your SORlean database |
| Who sees what | Permissions set up again in the BI tool | The same roles and row-level security as every screen |
| Consistency of numbers | A semantic layer to model and maintain | Verified questions and business definitions |
| Scheduled reports | Usually, often sent with the creator's view | Each recipient's own rows, by e-mail, Slack, Discord or in-app |
| AI agents | Rarely | The same API and [MCP server](/docs/mcp), same permissions |
| Licence | Per seat or per viewer, often | Part of SORlean (MIT); you pay only for the AI calls |

## What to look for in an AI dashboard builder

1. **Can you see the SQL?** An answer you cannot inspect cannot be trusted with a decision.
2. **Whose permissions does it run with?** The viewer's, enforced by the database, not a filter in the tool.
3. **Can people verify answers, and does the tool learn from them?**
4. **Do scheduled reports respect the recipient?** A digest sent with the sender's rights leaks.
5. **Is it read-only by construction?** A read-only transaction and a statement guard, not an instruction to the model.
6. **Does it copy your data out?** Every copy is another place to secure.

## For developers and AI agents

Everything above is the API. Questions, boards, filters, cards, definitions, subscriptions, alerts and shares are resources under `/core` (`/core/insight_questions`, `/core/insight_boards` and so on), and the rules are actions:

- `POST /core/actions/insight_question_verify`, `POST /core/actions/insight_question_unverify`
- `POST /core/actions/insight_context`: what the assistant would be told for a question (read-only)
- `POST /core/actions/insight_board_share`, `POST /core/actions/insight_share_revoke`

Three gateway routes run saved work as the caller:

- `POST /insights/questions/{id}/run` with `{"params": {"from_on": "-30d"}}`
- `GET /insights/boards/{id}/data?<filter>=<value>`
- `POST /insights/shares/{id}/snapshot`

The [MCP server](/docs/mcp) exposes `ask`, `question_run` and `board_get`, so Claude, ChatGPT, Cursor or Codex can ask your data questions and read your boards under the same rules. The schema is in [the schema reference](/docs/schema/core); the logic lives in `sql/35_insights.sql` and `server/insights.py`.

## Try it on the demo

The demo company holds a shared board, *Monday review*, with verified questions and business definitions. Open it as Maria (sales manager), then as Sam (salesperson): Sam's cards show only his own customers. The Northwind seats on the public demo are read-only, so to save, pin, verify and subscribe, create a company of your own with the setup wizard. See [Run the demo](/docs/demo).

## Limits

- One `SELECT` per question, a 5-second timeout and 500 rows per run; a card shows the first 200, a digest the first 12.
- Charts are bars, lines, donuts, single values and tables, drawn from the first numeric column unless you choose.
- E-mail, Slack and Discord digests are sent by the worker (`server/worker.py`), which a single-service deployment runs in the gateway; without it, nothing is sent.
- Questions are written against SORlean's own database. Other data sources are out of scope.

## FAQ

### Can AI create a dashboard?

Yes. Ask the assistant a question, then *Pin to board*: the answer becomes a card that reruns every time the board opens. Each card is a SQL query you can read and verify, so the dashboard is built by AI but checked by people.

### Can ChatGPT make dashboards from my ERP data?

ChatGPT can reach SORlean through the [MCP server](/docs/mcp) (`ask`, `question_run`, `board_get`) and read boards with your key's permissions. The dashboards themselves live in SORlean, where they are saved, shared and scheduled.

### Is AI-written SQL safe to run?

In SORlean it runs read-only, inside a savepoint, with a timeout, under your own row-level security, after a guard that refuses anything but one `SELECT`. The model cannot change data or see more than you can, whatever it writes.

### How do AI dashboards differ from traditional ones?

You ask instead of modelling, and the tool learns your definitions. In SORlean the dashboard also reads your live system of record directly, with its existing permissions, instead of a copy.

### Do AI dashboards replace analysts?

No. They take the repetitive reporting off their desk, and they need people to verify the questions that become official numbers and to write the definitions the assistant follows.

### What does it cost?

Nothing beyond SORlean and the language-model calls of the questions you ask: saved questions, boards, filters, schedules and alerts run SQL, not the model. [AI usage](/app/ai-usage) shows what the assistant costs, call by call.
