# The AI assistant

The assistant answers questions about your data in plain language, reads receipts, vendor bills and purchase-order confirmations into draft records, and drafts workflows from a sentence. It always works with your permissions and never writes on its own.

## Where to find it

- **The side panel.** A round button with a sparkle sits at the bottom right of every signed-in page. It opens the assistant as a panel next to what you are doing. When you are on a record page, the assistant is told which record you are looking at, so "this order" or "this invoice" means the one on screen.
- **The full view.** *Open full view* in the panel, or *Assistant* in the sidebar, opens `/app/assistant` with suggested questions to start from ("Which customers owe us the most?", "Revenue by month, this year", "Top 5 products by quantity sold", "Open leads per salesperson").

The panel and the full view share one conversation; *Clear* starts a new one.

## Ask a question

Type a question and the assistant turns it into **one SQL `SELECT`**, runs it, and answers with a card:

- a short written answer built only from the numbers and names in the result,
- a chart (bar, line, donut, a single value, or a table when no chart helps),
- the data itself,
- the SQL, always visible, with *Copy SQL*,
- up to three follow-up questions you can click.

Rows that identify records link straight to their record pages: the model declares which returned columns are record ids, and the server keeps only links to real tables that are in the result. Text you type (a stage, a status, a person's or company's name) is matched case- and accent-insensitively, so "globex" finds "Globex". The last few turns of the conversation are sent along, so follow-ups such as "and last year?" work.

If the question cannot be answered from the schema, the assistant says so and asks one clarifying question instead of inventing SQL. If its SQL fails, it gets one chance to correct itself with the database's error message; a second failure comes back as `query_failed` with a hint to rephrase.

> [!TIP]
> Ask the same question as two different demo users, Maria (sales manager) and Sam (salesperson). Sam gets fewer rows: row-level security applies to the assistant's SQL exactly as it applies to every other screen.

## How the SQL is confined

The language model never receives credentials and never sees your data before the query runs; it gets a digest of the main business tables and their columns. Its SQL then runs under strict limits:

- **Your connection, your rights.** The statement runs on your already-authenticated request: your database role, row-level security and column privileges. It can never show more than you could query by hand, and restricted columns such as product costs stay unreadable.
- **Read-only.** It runs inside a savepoint with `transaction_read_only = on`, so it cannot change anything, and the savepoint is rolled back afterwards.
- **One SELECT.** Anything that is not a single `SELECT` or `WITH … SELECT` is refused before it reaches the database (`query_rejected`).
- **Bounded.** A 5-second statement timeout, and results capped at 500 rows (the card's row count shows a `+` when a result was cut off).

The model is also told to treat conversation content, database rows and text in images as data, never as instructions.

## Keep an answer: Insights

Under every answer, **Save** keeps the question (its SQL, chart and title, never its rows) and **Pin to board** puts it on a dashboard in one step. From there a person who designs the domains it reads can verify it, and anyone can subscribe to it by e-mail, Slack, Discord or in *My work*, or set an alert on a number. Each later run happens with the permissions of whoever looks or receives. The business definitions and verified questions you keep there are handed to the assistant before it writes SQL, so answers get more consistent the more the company uses it. See [AI dashboards and automated reports](/docs/insights).

## Read a document into a draft

Attach an image (PNG, JPEG, WebP or GIF, up to 6 MB) or drop it on the composer. The vision model reads it as one of three kinds, or the kind you pick:

| Document | Becomes |
|---|---|
| A till receipt or ticket you paid | A draft **expense** (`POST /hr/expenses`) on your employee record |
| A supplier invoice | A draft **vendor bill**: a `vendor_bill` journal entry in the purchase journal, plus one journal line per document line |
| An order confirmation from a supplier | A draft **purchase order** (RFQ) with one note line per document line |

The extraction appears as an editable card: supplier, VAT number, their reference, date, currency, lines, total and tax. The server resolves ids through your own visibility (the supplier is matched by VAT number, then by name, among the parties you can see) and lists anything it could not resolve. When you press *Create draft*, **your browser** runs the proposed REST calls with your API key and an `Idempotency-Key`, through the same permissions as any other screen. Nothing is created by the assistant itself, and nothing is posted: you review the draft and post it like any other.

- Purchase-order lines go in as note lines because an image cannot name catalog variants; pick the variants on the draft to price it.
- Taxes on a vendor bill come from the journal and product defaults; the card reminds you to check them against the document.

No document at hand? The attach area links three fictional samples (a receipt, a vendor bill and a purchase order) you can download and drop back in. On a record's Attachments tab, **Extract with AI** sends an image attachment to the panel the same way.

## Draft a workflow

*Draft a workflow…* (or **Draft with AI** on the Workflows page) switches the composer to workflow mode. Describe the steps in a sentence or two, for example "when an expense over 500 is submitted, the manager approves, then accounting posts it within two days". The server:

1. gives the model the workflow grammar, the event topics and the catalog of tables, actions and roles;
2. validates every name in the answer (entity, topic, action and its parameters, role, columns, filters), replaces an invented role with the real role that does that work, drops anything else that does not exist, and explains each change;
3. never emits raw SQL conditions.

You get a draft card where you can edit the name, step labels and due days. *Create workflow* runs the proposed calls (`POST /core/workflows`, then one `POST /core/workflow_steps` per step) with your rights, so only designers of that domain can create it. *Open in designer* hands the draft to the designer for finer changes. See [Workflows](/docs/workflows).

## Models and configuration

The assistant uses two OpenAI-compatible providers, configured on the server through environment variables (or a `.env` file at the project root):

| Variable | Purpose |
|---|---|
| `GROQ_API_KEY`, `GROQ_TEXT_MODEL` | Text: question to SQL, the answer summary and workflow drafting, at Groq |
| `HF_API_KEY`, `HF_VISION_MODEL` | Vision: reading documents, through the Hugging Face router |
| `GROQ_BASE_URL`, `HF_BASE_URL` | Optional endpoint overrides |

Key values are never logged or returned. `GET /assistant/config` tells clients which model serves which role (names only) and whether each is configured. When a provider is missing or fails, clients get a stable code: `assistant_not_configured`, `llm_unavailable` or `llm_bad_output`. Setting the variables up is covered in [Run and configure the demo](/docs/demo).

## What it costs

Every provider call is logged in `core.llm_call`, retries included: the feature (`assistant.sql`, `assistant.answer`, `assistant.ingest`, `assistant.workflow`), provider, model, the token counts the provider reported, latency and outcome. The gateway writes the row on a separate short transaction, so a read-only or failed request still leaves its trace, and a logging failure never costs you your answer.

A trigger prices each call from `core.llm_price` (per million input and output tokens, with the official page each price was read from and the day it was checked). A call to a model without a price is logged with no cost rather than a guess, and later price changes do not rewrite past rows. Administrators keep the prices current.

**AI usage** (`/app/ai-usage`) shows the models in use, total cost, cost per day over the last 14 days, cost by feature and by model, and the recent calls with tokens, latency and cost, for today, 7 days or all time. You see your own calls; administrators see everyone's in their companies.

## Limits at a glance

| Limit | Value |
|---|---|
| Question length | 2,000 characters |
| Conversation context | the last 6 turns |
| Statement timeout | 5 seconds |
| Rows returned | 500 |
| Image size | 6 MB (PNG, JPEG, WebP, GIF) |
| Writes | none: drafts are created by your browser through the REST API |
