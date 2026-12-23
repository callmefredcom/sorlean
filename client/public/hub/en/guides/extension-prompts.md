# Customising SORlean with extension prompts

Every company of 20 to 50 people has rules that no package ships: a delivery window the warehouse promises, a second signature above a certain amount, a returns process, a sales channel the owner wants to see on every report. This guide explains how such rules are added to SORlean, through a prompt that a coding agent turns into tables, columns, rules and tests, and compares that with the way customisation was done before coding agents. By the end you will have six prompts you can copy, and a clear idea of what you give an implementer and what you get back.

> [!TIP]
> Looking for a ready-made prompt? The [prompt library](/prompts) holds 48 of them, from a delivery window to a country pack, with a search box and a copy button on every card. This guide explains the approach behind them.

## What an extension prompt is

An extension prompt is a page of plain language that describes a business requirement and ends with instructions a coding agent can carry out on your SORlean repository. The agent reads the repository's own rules first, then adds what the requirement needs: a table that follows SORlean's conventions, a column with its check, an action that refuses what must be refused, a migration that brings an existing database to the same state, and tests that prove the rule, including the refusals and a check with a user who lacks the permission. Then the API contract and the documentation regenerate from the schema, and the screens follow.

The idea is older than the agents. SORlean was built so that every rule lives in the PostgreSQL database and every head, the web client, the API, the AI assistant, reads it from there. [Extending SORlean](/docs/extending) describes the workflow a person follows to add a table or an action. An extension prompt is that workflow, written down once so that an agent can follow it, and reviewed by the person who owns the process before it is merged. The rule in the repository's base prompt says it in one line: an agent may propose a business rule; the person who owns the process approves it; the database enforces it.

## The compliance extensions you can run today

Ten extension prompts ship with SORlean, one per regulation or standard. Each explains the framework in plain language, maps its requirements onto SORlean's mechanisms, and ends with the prompt. They are the pattern every other extension follows.

- [GDPR](/docs/ext-gdpr): the record of processing, consent, retention, subject access, erasure with legal holds, a breach register.
- [NIS2](/docs/ext-nis2): an incident register with the 24-hour, 72-hour and one-month deadlines, risk measures, suppliers and access reviews.
- [ISO 27001](/docs/ext-iso27001): a Statement of Applicability, asset inventory, access reviews, logging and records protection.
- [EU AI Act logging](/docs/ext-ai-act): every agent action and model call logged and kept, with human oversight where you choose.
- [SOX internal controls](/docs/ext-sox): segregation of duties, approval thresholds, a signed period close and control evidence.
- [IFRS 15 revenue recognition](/docs/ext-ifrs15): contracts, performance obligations, allocation and recognition schedules.
- [Peppol e-invoicing](/docs/ext-peppol): sending and receiving through a certified access point, supplier invoices drafted as bills.
- [GMP and 21 CFR Part 11](/docs/ext-gmp-part11), [ISO 13485](/docs/ext-iso13485) and [food traceability and HACCP](/docs/ext-food-traceability): quarantine, electronic signatures, device history, recalls, critical control points.

Each is an [add-on with its own schema](/docs/extending#add-ons-with-their-own-schema) that reacts to SORlean's events through hooks and changes nothing in SORlean itself, so upgrades keep working and extensions compose: ISO 13485 reuses the GMP electronic signature, ISO 27001 reuses the NIS2 access review. The [extension prompts page](/docs/extensions) explains how to run one and how to write your own.

## How this compares with customisation before coding agents

Customising a business system used to mean a project. The requirement went to the vendor or a partner, a developer wrote it in the application's language, it came back weeks later to be tested by hand, and it broke at the next upgrade. The rule lived in code nobody at the company could read, and it applied only to the screens that developer had touched; an integration or a script that reached the database directly was not bound by it.

:::matrix A customisation project and an extension prompt, side by side
Property | Customisation project, before coding agents | Extension prompt on SORlean
Who writes it | A developer at the vendor or the partner | Your implementer, or your own agent, from a prompt the owner can read
Where the rule ends up | In a custom module or in the application's code | In the database: a constraint, a trigger, an action, enforced for every screen, integration and agent
Time to a working change | Weeks, in a change-request queue | Hours to days, with the tests written alongside
How it is tested | Manual acceptance, when there is any | Assertions for the rule, its refusals and a user without the permission, run on every change
What an upgrade does to it | Often breaks it; redone at each version | A versioned migration that follows the conventions; the upgrade check keeps it
Documentation | A specification that drifts from the code | The API contract and the schema reference regenerate from the database
Cost | Quoted per change, on top of the licence | Inside the monthly plan; a larger scope changes the kickoff
Who can understand it afterwards | The developer who wrote it | Anyone who reads the prompt, the SQL and the tests
:::

Two things did not change. Someone who knows the business still has to say what the rule is, precisely, and someone still has to approve it before it runs on real data. What changed is everything between those two moments: the writing, the testing, the documentation and the upgrade path are now work the agent does, under conventions the database enforces, and the person's time goes to the rule itself.

## Six things companies ask for, as prompts

These six are the start of the [prompt library](/prompts), which holds a ready-made prompt for the requests companies make most, with a search box. Each prompt below is written to be pasted into Claude Code, Codex or Gemini in a copy of your SORlean repository, or handed to your implementer as the specification. Each starts by sending the agent to the repository's rules, asks for a plan before any code, and ends with the tests and the contract. Replace the business details with your own.

### A new column: a delivery window on sales orders

The warehouse promises a window; the system should know it, refuse an impossible one, and show it on the order and the delivery.

:::copy Prompt: a delivery window on sales orders
Read AGENTS.md and /docs/extending in this repository before you write anything, and show me a plan first.

Requirement: every sales order carries a promised delivery window, a start date and an end date. The end cannot be before the start, and neither can be before the order date. The window is set on the quotation, can be changed while the order is a draft or confirmed, and is frozen once the delivery is done. The delivery created from the order copies the window.

Do it the SORlean way: columns on the existing tables with a check constraint and a column comment each, dates ending in _on, a migration that brings an existing database to the same state, and tests in a tests/NN_*.sql file that prove the rule, the refusals (an end before the start, a change after delivery) and a check with a user who lacks the permission. Regenerate the contract and update the docs page the feature belongs to. Run ./test.sh and report what you ran, what passed and what you did not verify.
:::

### A new dimension: a sales channel on orders, invoices and the books

The owner wants every order and invoice tagged with the channel it came from, and the margin per channel in the accounts.

:::copy Prompt: a sales channel dimension
Read AGENTS.md and /docs/extending in this repository before you write anything, and show me a plan first.

Requirement: a sales channel (web shop, trade counter, field sales, marketplace) as a small reference table the administrator maintains, with a code and a label, per company. Every sales order and customer invoice carries a channel; the invoice inherits it from the order and it can be corrected until the invoice is posted. The channel is carried to the journal lines of the invoice as an analytic dimension so that revenue and margin per channel can be read from the books, and the sales dashboard shows the month's revenue per channel.

Follow the conventions: a table like core._base with company_id and comments, apply_conventions for its policies and grants, a column with a foreign key on the documents, a migration, and tests that prove inheritance, the correction window, the analytic line and a refusal for a channel of another company. Regenerate the contract and the docs. Run ./test.sh and report.
:::

### A new rule: a second approval above an amount

A classic control: large orders need a second pair of eyes before they bind the company.

:::copy Prompt: a second approval above an amount
Read AGENTS.md, /docs/extending and /docs/workflows in this repository before you write anything, and show me a plan first.

Requirement: a sales order whose total exceeds a threshold set per company (default 10,000 in the company's currency) cannot be confirmed by the person who created it. Confirming it needs an approval by a user with the sales manager role, recorded with who approved and when. Below the threshold nothing changes. The refusal must name the threshold and say who can approve.

Enforce it in the database, not in a screen: a check inside the confirm action, or a hook on the confirmation event, that refuses with a stable code and a hint, and an approval recorded on the order. Use the existing workflow approval step where it fits rather than inventing a parallel mechanism. Add the setting, a migration, and tests for the four cases: below the threshold, above and unapproved, above and approved by a manager, above and approved by the creator (refused). Regenerate the contract and the docs. Run ./test.sh and report.
:::

### A new entity: customer returns

Nothing in the base product is a returns desk. It is a table, a state machine and three actions.

:::copy Prompt: customer returns
Read AGENTS.md and /docs/extending in this repository before you write anything, and show me a plan first.

Requirement: a customer return, linked to the delivery it comes from and to the customer, with lines for the products and quantities returned and a reason per line (damaged, wrong item, not wanted, warranty). States: draft, received, inspected, closed. Actions: receive (stock comes back into a quarantine location, never straight to saleable stock), inspect (each line is accepted or rejected with a note; accepted lines move to saleable stock, rejected lines to a write-off), and close, which creates the credit note for the accepted lines. A return cannot be received twice, cannot be closed before inspection, and only people with the inventory write permission can receive and inspect.

Build it as SORlean builds everything: a table like core._base in the sales schema with a table comment and column comments, a text state with a check list, actions as plpgsql with set app.action, core.require_row first, core.fail with stable codes and hints, core.emit for each state change, [when state in (...)] on the action comments, apply_conventions. Reuse the existing stock movement, location and credit note actions through core.trust_begin and core.trust_end. A migration, tests for the happy path and every refusal, the contract, a docs page registered in the manifest, a what's-new entry. Run ./test.sh and report.
:::

### A new state: quotations under legal review

A document state is a column the actions own. Adding one is a small change with a large effect on behaviour.

:::copy Prompt: a legal review state on quotations
Read AGENTS.md and /docs/extending in this repository before you write anything, and show me a plan first.

Requirement: a quotation above an amount set per company, or any quotation that carries non-standard terms (a flag the salesperson ticks), must pass a legal review before it can be sent to the customer. Add the state to the quotation's state machine, an action that sends it for review, an action that approves or returns it with a comment, recorded with who and when, and make the send action refuse a quotation that needs review and has not had it. People with a new legal reviewer role can approve; salespeople cannot approve their own.

Keep the states and the actions where they are: the state column's check list, [when state in (...)] on the actions, a role added with the conventions, refusals with codes and hints. Migration, tests for both triggers of the review, the refusal to send, the self-approval refusal and a user without the role. Regenerate the contract, update the sales docs page. Run ./test.sh and report.
:::

### A new country: a localisation pack

Five countries ship today. A sixth is a bounded piece of work that an accountant in that country reviews.

:::copy Prompt: a localisation pack for Ireland
Read AGENTS.md, /docs/extending and /docs/localisation in this repository before you write anything, and show me a plan first.

Requirement: a localisation pack for Ireland (IE) built the way the five existing packs are built: the chart of accounts from the official sources, VAT rates and tax regimes for domestic, intra-EU and non-EU supplies of goods and services, the VAT return grids in the Revenue layout, and the statutory statement layouts. Cite every source with its URL and the date you checked it in the pack's comments. Where a figure or a layout is uncertain, leave a marked gap for the accountant rather than a guess.

Deliver it as data, not code, in the form the existing packs use, with a migration, and tests that open a company in Ireland, post a domestic and an intra-EU sale and purchase, and check the VAT return grids and the statements. Regenerate the contract and the docs, and list the gaps for the accountant's review at the top of your report. Run ./test.sh and report.
:::

## What you give, and what you get back

What you give is the requirement in business terms: what must happen, what must be refused, who may do what, and from when. The prompts above show the level of detail that works: a paragraph, not a specification document, with the edge cases you already know about. What you get back is a plan to approve, then a change you can read, a migration that applies it to your database, tests that prove it, the contract and the documentation regenerated, and the screens showing the new field or state. On ADSYME's terms this is what the [monthly plan](/cost) is for: iterations, one at a time, each scoped before it is written.

What stays with people: deciding the rule, approving the plan, and the review before the change runs on real data. An agent proposes; the person who owns the process approves; the database enforces.

When you are ready, [open the library](/prompts), search for the request closest to yours, and copy the prompt.

## What this does not cover

A prompt is not a licence to skip the review. Every extension is run on a test copy first, its tests are read as well as run, and the refusals are tried by hand. The compliance extensions explain regulations in plain language and are not legal advice; formal validation, written procedures and trained people are still yours. Payroll remains out of scope on purpose. A localisation pack needs an accountant in that country before statutory books are kept on it. And some requirements are bigger than one prompt: a new warehouse process or a storefront redesign is several, scoped together. The [limitations page](/docs/limitations) lists what SORlean simplifies today.

:::faq
### Do we need a developer to use extension prompts?
Not to write the requirement, and that is the part that matters. Running the prompt and reviewing the result is the implementer's job, or your own technical person's if you have one. Several companies keep the prompts as their specification archive: every rule the system enforces has a page that says why, in words the owner wrote.

### Will our extensions survive an upgrade of SORlean?
That is what the conventions are for. An extension is a migration that follows the same rules as the base schema, with tests that run on every change, and add-ons live in their own schema and react through hooks rather than editing SORlean. The upgrade compares the schema with a fresh install and leaves add-ons alone. The [upgrades page](/docs/upgrades) describes the procedure.

### Can an agent change a rule without anyone noticing?
No. An agent works on a copy of the repository and proposes a change; nothing reaches your database until a person applies the migration, and in production the deployment can be set to refuse automatic migrations altogether. Agents that use the running system are users with scoped keys, refused by the same rules as people, with every action in the audit log.

### What if the prompt describes the rule wrongly?
The plan the agent shows first is the moment to catch it, and the tests are the second: they state the rule in examples you can read. If a wrong rule still reaches production, the fix is another small migration, and the audit log shows what it affected in between.
:::
