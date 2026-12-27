# A tour of the workspace

The browser client at `/app/` is one generic head on the SORlean schema: every screen is drawn from the OpenAPI contract and filled through the same REST API you can call yourself.

## Signing in and the frame around every page

The sign-in screen offers two ways in: pick a demo user (on a demo server) or paste an API key. The key is kept in the browser tab's session storage only, so closing the tab signs you out. Everything you then see is what that key's user may see; two people opening the same screen get different rows because PostgreSQL filters them, not the client.

Every signed-in page shares the same frame:

- **Sidebar.** A *Workspace* list with the curated entries (Dashboard, My work, Contacts, Leads, Quotations & Orders, Invoices, Products, Employees, Projects, Tasks, Workflows, Assistant, Insights, AI usage, Schema, API playground), then *All resources*, every table of the contract grouped by domain with a filter box. Entries your roles cannot read are not shown.
- **Search bar.** "Search or jump to…" opens the command palette.
- **Company switcher.** A building icon with "Companies in scope": tick one or several of your companies and press Apply. The client sends your choice with every request, and the database narrows rows to those companies.
- **Dark mode.** The sun/moon button switches themes; the choice is remembered in the browser.
- **Account menu.** Your login, user kind, roles and any field restrictions that apply to you ("hidden", "read-only"), plus Sign out.

> [!TIP]
> Press `Ctrl K` (or `⌘ K` on a Mac), or `/` when you are not typing in a field, to open the command palette from anywhere.

## Dashboard

The dashboard greets you and shows tiles for what your roles cover: My work, Open leads, Quotations, Confirmed orders, Unpaid invoices and, for staff, *Needs attention* (workflow runs with a failed step). Each tile is a count from the API and links to the matching filtered list. Below the tiles, *Business events* lists the latest entries of the event outbox (when your roles include it) and *Recently updated* lists records changed lately.

## My work

`/app/work` is your inbox: the planned activities you own and the workflow tasks waiting on you, grouped into Overdue, Today, This week, Later and No due date. A plain activity is closed with **Done**. A workflow task opens its step in a dialog with the same buttons as the record's Workflow panel (Mark done, Approve / Reject, Run the action, Check now), together with the step's instructions and the facts copied into the task. See [Workflows](/docs/workflows).

## List pages

Any resource opens as a list at `/app/r/<domain>/<resources>`. The generic list gives you:

- **Search** for tables that have full-text search fields (accent-blind, prefix-matching), and a plain text match on name, code or reference elsewhere.
- **Filter** builds chips from a field, an operator (is, is not, contains, on or after, before, is empty…) and a typed value.
- **Columns** picks and orders the visible columns; the choice is saved for this browser.
- **Active / Trash** on tables with a trash. The Trash shows deleted rows with **Restore** and **Delete forever**.
- **Previous / Next** pages through keyset cursors, 50 rows at a time, with the total count beside the title.
- **New** when your roles allow creating rows.

Search, filters, sort and trash mode live in the page address. To keep a view, bookmark or share the link: it reopens with the same filters for anyone, each seeing only their own rows.

## Bespoke views

The curated workspace entries open in a view made for the entity, with the generic table one toggle away (your choice is remembered per resource):

| Entry | View | What it shows |
|---|---|---|
| Leads | Board | A column per pipeline stage with expected and weighted revenue; drag a card or use "Move to…" |
| Quotations & Orders | Rail | State buckets with totals, fulfilment chips on confirmed orders, one-click Confirm on drafts |
| Invoices | Money | Outstanding, overdue and recently paid tiles, aging buckets, Post and Register payment for accounting writers |
| Contacts | Directory | Cards with Companies / People / Customers / Suppliers chips and search |
| Products | Catalog | Cards with kind chips, category, sales price and live stock on hand |
| Employees | Directory | Grouped by department with headcounts |
| Projects | Outline | Project, milestone, task and subtask in one indented tree, with task and hour rollups |
| Tasks | Board | A column per task stage; Mine and Overdue chips |

The order Rail has no drag on purpose: an order's state is action-only, so it moves through actions such as Confirm, never by editing.

## Record pages

A record page (`/app/r/<domain>/<resources>/<id>`) has a breadcrumb, the record's label and status badges, and its actions:

- **Primary actions** (up to two, such as Confirm or Post) as buttons; the rest under **More actions**, with *Start workflow…*, *Copy link* and *Move to trash*.
- **Download PDF** on invoices and bills, quotations and orders, purchase orders, transfers (delivery slips carry quantities, never prices) and payment reminders.
- **Fields** are edited in place and saved together. A field that only an action may change shows a lock and "Via actions"; fields restricted for your roles do not appear at all. Custom fields show up as typed inputs.
- **Related rows** list the child records (order lines, journal lines, transfers…).
- **Workflow panel**: one card per workflow run on the record, with a stepper and the current step's single button.
- **Timeline** tabs: *Messages* (comments and internal notes), *Activities* (planned to-dos, calls and meetings, workflow tasks marked "Workflow"), *Attachments* and *History* (the audit trail: who changed which field, from what to what).

On the Attachments tab you upload files up to 20 MB and download them. An image attachment also gets **Extract with AI**: it opens the assistant panel with the image staged, ready to become a draft expense, vendor bill or purchase order. A trashed record shows a banner with Restore; deleting from the record page offers Undo in the toast.

## Workflows

`/app/workflows` lists the workflow definitions you may see: name, the record type it runs on, how it starts, who its steps are assigned to (*Assigned to*), version, runs by status and last update. The **By assignee** view turns it around: the people and roles that steps are assigned to, and the people with open workflow tasks. Designers (admin level in the entity's domain) get **New workflow** and **Draft with AI**; each definition opens in the designer, and its runs at `/app/workflows/<id>/runs`.

## Assistant, AI usage, schema and playground

- **Insights.** Saved questions, boards with filters, business definitions, subscriptions and alerts, at `/app/insights`. Save or pin an answer from the assistant to start. See [AI dashboards and automated reports](/docs/insights).
- **Assistant.** A floating button at the bottom right of every page opens the assistant as a side panel. It knows which record you are looking at, so "this order" means the one on screen. *Open full view* goes to `/app/assistant`. See [The AI assistant](/docs/assistant).
- **AI usage.** `/app/ai-usage` shows the models in use (names only), cost per day, per feature and per model, and every call: yours, or everyone's in your companies for administrators.
- **Finance.** `/app/finance` gathers the accountant's reports: statements with comparatives, the VAT return, aged balances, the asset register, budget against actuals and the group consolidation. See [Accounting](/docs/accounting).
- **Schema.** `/app/schema` is a live explorer of every domain, table, column, relation, search field, custom field and row-security predicate, drawn from `/openapi.json` and the readable core tables. "Query in playground" turns a table into a ready request. The **Map** tab shows the whole schema on one canvas: domains as coloured clusters, every table as a card. Drag to pan, scroll or pinch to zoom, hover a table for its summary and relations, click it for its columns, and use **Full screen** to spread the map over the whole window (Esc or **Minimize** brings it back).
- **API playground.** `/app/api` lists every operation of the contract, builds the request, sends it as you, generates an `Idempotency-Key` for writes and copies the call as curl.

## Help docs

These pages are public at `/docs` (linked from the landing page footer) and inside the workspace under **Help** (`/app/help`). Press **/** to jump to the search box: suggestions appear as you type and lead straight to the right section. The [Get started](/docs/start) checklist remembers your progress, and the dashboard offers it until you finish or dismiss it. Use the search box to jump to a section; developer pages ([Using the API](/docs/api), [API recipes](/docs/api-recipes)) pair well with the playground open in another tab.
