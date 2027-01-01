# Get started

Welcome to SORlean. This page walks you through the product in eight short steps, each one done for real in the live demo, so in 20 minutes you have seen how a quotation becomes cash, how work is routed to people, and how the same rules serve the browser, an AI assistant and the API.

## Before you begin

The demo runs a fictional group, **Northwind**, with a Belgian parent company and subsidiaries in France and the United Kingdom. Nine demo people are ready to sign in as, each with different rights: you never need a password, you pick a person. Nothing you do can break anything: the data is a demo and can be reloaded in one command (see [Run and configure the demo](/docs/demo)).

> [!TIP]
> Tick each step as you go. Your progress is remembered in this browser, both here and in the workspace under **Help**.

## Your onboarding checklist

:::steps
- sign-in | Sign in as Maria, the sales manager | /app/signin?as=maria | Pick **Maria Janssens** on the sign-in page. Her dashboard shows the numbers a sales manager watches, and the left menu shows only what her role may open.
- palette | Find anything with the command palette | /app/ | Press **Ctrl K** (or **⌘ K** on a Mac) and type a few letters of a customer, an order number or a screen name. Arrow keys and Enter take you there.
- quote | Confirm a quotation | /app/r/sales/sales_orders | Open a quotation in **Quotations & Orders**, look at its lines, totals and timeline, then press **Confirm**. The database checks the credit limit, creates and reserves the delivery, and records an event; the page simply shows the result.
- invoice | Get an invoice paid, as Alex | /app/signin?as=alex | Sign in as **Alex Dubois**, the accountant. Open **Invoices**, pick an unpaid customer invoice, download its PDF, then use **Register payment**. Watch the payment status turn to paid.
- workflow | Complete a workflow task | /app/work | **My work** lists the tasks workflows have routed to you, oldest due first. Open one, read its instructions and complete it; the workflow moves on to the next step by itself. See [Workflows](/docs/workflows).
- assistant | Ask the assistant a question | /app/assistant | Ask, for example, *"Which customers owe us the most?"*. The assistant writes the query, runs it with your rights only, and answers with a table you can open record by record. See [The AI assistant](/docs/assistant).
- permissions | See permissions at work | /app/signin?as=sam | Sign in as **Sam Claes**, a salesperson: only Sam's own leads and orders appear. Then try **Margaret Holt** from Globex, a portal customer who sees only her company's orders and invoices. The rules live in the database, so every screen and the API obey them. See [Users, roles and permissions](/docs/security).
- api | Call the API from the playground | /app/api | The **API playground** sends real requests with the signed-in person's key: list sales orders, filter them, run an action. Everything the screens do is available here, described by the [OpenAPI contract](/api-spec). See [Using the API](/docs/api).
:::

## Where to go next

- **New to all of this?** [SORlean for beginners](/docs/for-beginners) explains schema-first, row-level security and states in plain words.
- **Understand the idea.** [The approach: the ERP is the schema](/docs/manifesto) explains why every rule lives in one PostgreSQL schema, and [How it is built](/docs/architecture) shows how that is executed.
- **Learn the screens.** [A tour of the workspace](/docs/tour) covers every page of the browser client.
- **Build on it.** [Using the API](/docs/api) and [API recipes](/docs/api-recipes) take you from your first request to a full quote-to-cash flow.
- **Run your own copy.** [Run and configure the demo](/docs/demo) covers installation, the AI settings and the setup wizard, which provisions a company that looks like your own business.
- **Bring your team in.** [Invite your team and manage access](/docs/users-access) shows how an administrator invites people by e-mail, gives them roles and takes access away.

## Getting help in the workspace

Inside the workspace, **Help** in the left menu opens these same pages, with the same search. Press **/** on any help page to jump to the search box, and type a few letters: suggestions appear instantly and lead straight to the right section.
