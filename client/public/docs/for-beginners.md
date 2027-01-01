# SORlean for beginners

SORlean keeps every business rule in the database and treats every screen as optional. This page explains what that means, without assuming you know what a schema, a state or row-level security is. At the end, the same material is there as one block to copy and hand to an AI agent.

## The one idea behind everything

Every business system has **rules**: a salesperson sees only their own orders, an invoice cannot be changed once it is posted, a customer over their credit limit cannot place a new order. The question is *where those rules live*.

In most software they live in the application: the screens and the server code behind them. The database underneath stores whatever it is handed. That works until there is a second way in: a mobile app, an integration, a script, an AI agent. Each one has to repeat every rule, and the first one that leaves a rule out becomes a hole.

SORlean puts the rules in the database itself. Three words describe it:

- **Schema.** The database's description of itself: its tables, the rules on them, and who may do what. In SORlean the schema is the product.
- **Schema-first.** The rules are written in the database, and everything else (the API, the screens, the documentation of the API) is derived from it.
- **Headless.** The system works without any particular screen. A **head** is any program that talks to it: the web client, the online shop, an integration, an AI agent. Heads ask; the database decides.

> [!NOTE]
> Think of a bank. In the usual design the rules are in the heads of the tellers at the front desk, and the vault at the back opens for anyone who reaches it. Add a side door and you need an equally well-trained teller there. In SORlean the vault checks your badge itself, on every item you reach for, whichever door you came through.

Security and states, the two subjects of this page, are this one idea applied to two questions: *who may see and do what*, and *what may happen to a document next*.

## Security: six checks, one after the other

Each check answers a narrower question than the one before it. All six happen in the database.

| # | The question | How SORlean answers it |
|---|---|---|
| 1 | **Who are you?** | People sign in with a single-use link sent to their e-mail address. Programs and AI agents use an API key. Either way the database knows which user the request is for. |
| 2 | **What is your job?** | A user holds one or more **roles**, such as Salesperson or Accountant. A role is a bundle of **grants**. |
| 3 | **Which records may you see?** | **Row-level security**: the database filters every table down to the records you are allowed to see. |
| 4 | **Which details of a record may you see?** | **Field permissions**: some columns are hidden or read-only for some roles. |
| 5 | **What may you do?** | Business operations are named **actions**, and each one checks the caller before it acts. |
| 6 | **What happened?** | The **audit log**: the database writes down who changed what, from which value to which, and when. |

### A grant, taken apart

A grant is one sentence with three blanks: *this role may (level) the (scope) records in (domain)*.

| Blank | Meaning | Values |
|---|---|---|
| **Domain** | An area of the business | `sales`, `accounting`, `inventory`, `hr` and the others, or every domain |
| **Level** | How much you may do | `read` (look), `write` (look and change), `admin` (also configure) |
| **Scope** | Which records | `all` (every record of your companies), `own` (the ones you are responsible for, plus unassigned ones), `party` (for outside customers and suppliers: their own company's documents) |

A Salesperson may *write* their *own* records in *sales*. A Sales manager may *write* *all* records in *sales*. Roles add up, and the widest access wins. A person with no role can sign in and sees nothing: nothing is visible by default.

The full list of roles and what each is for is in [Invite your team and manage access](/docs/users-access#choose-roles).

## Row-level security, explained

### What a row is

A database table is like a spreadsheet tab. The sales orders table has one line per order; the invoices table has one line per invoice. Each line is a **row**. "A row" means "one record": one order, one invoice, one contact.

### What the words stand for

**Row-level security**, often shortened to RLS, is a feature of PostgreSQL, the database SORlean runs on. The database decides, *row by row*, whether the person asking may see or change that row.

Without it, permissions in a database are per table: you read the whole orders table or none of it. With it, each table carries a rule, called a **policy**, and the database applies that rule to every request. You ask for "all sales orders" and you receive "all sales orders you are allowed to see". The others are not refused with an error. For you, they do not exist.

### Seeing it happen

Sam is a salesperson (scope `own`). Maria is the sales manager (scope `all`). Both open the orders screen, which sends the database the same question: *give me the sales orders*.

| Order | Responsible | Sam receives it | Maria receives it |
|---|---|---|---|
| SO-001 | Sam | Yes | Yes |
| SO-002 | A colleague | No | Yes |
| SO-003 | Sam | Yes | Yes |
| SO-004 | Nobody yet | Yes | Yes |
| SO-005 | A colleague | No | Yes |

Sam receives three rows and cannot tell that the other two exist. Maria receives five. The screen contains no line of code that hides anything: the database did the filtering, because it knows who is asking and which grants they hold. You can watch this in the demo by signing in as Sam, then as Maria ([Get started](/docs/start), step 7).

> [!TIP]
> This is why it matters. If the filter lived in the screen, then a second screen, a report, an export, an integration and an AI agent would each need the same filter. With the filter in the database, there is no way to ask the question that skips it. A query typed by hand gets the filtered answer too.

### What the policies check

Every table has row-level security switched on, with four policies: one each for reading, adding, changing and deleting rows. Nobody writes them by hand. The database generates them from the grants, following fixed rules:

| Rule | In plain words |
|---|---|
| **Company walls** | A record belongs to one company. When the installation holds several companies, you see the records of the companies you work in. |
| **Ownership** | With the `own` scope you see the records you are responsible for, plus unassigned ones. |
| **Children follow parents** | The lines of an order are visible exactly when the order is. |
| **Attachments follow the record** | Notes, files and history hang on a record and are as private as that record. A note on a contract is as confidential as the contract. |
| **Private tables** | For sensitive areas (employment contracts, expenses, time off), being allowed to read the area is not enough: you see what you would also be allowed to change. An employee sees their own contract; HR sees everyone's. |
| **Outside contacts** | A customer who signs in to the portal sees the documents of their own company. |

Because the policies are generated, a table added next year gets the same protection with no extra step. A table without a description is refused when the schema loads, so nothing reaches the API undocumented.

### The same idea, one level finer: fields

Row-level security decides which *records* you see. **Field permissions** decide which *details* of those records you see. Product costs and margins are hidden from cashiers and portal customers; colleagues' hourly cost is hidden from employees. The database enforces this as well: a hidden column is not only left off the screen, the database does not hand it over. Secret values, such as the hashes of API keys, are handed to no one.

The rules in full: [Users, roles and permissions](/docs/security).

## States: where a document is in its life

### What a state is

A business document changes over time. A quotation gets written, sent, then accepted or dropped. An invoice is prepared, made official, then paid. The **state** of a document is the single word that says *where it is in that life right now*.

You use states every day without the word. A parcel is ordered, shipped, out for delivery, delivered. At any moment it is in exactly one of them, and it cannot jump anywhere it likes: a parcel is not delivered before it is shipped.

A set of states together with the allowed moves between them is called a **state machine**. It is a map: the stages a document can be in, and the permitted paths between them.

### The life of a sales order

:::flow A sales order: each arrow is the action that makes the move
- state | Draft | A quotation being written. It can be edited freely.
-> order_send
- state | Sent | The customer has received it.
-> order_confirm
- state | Confirmed | A real order: locked, with its delivery created and stock reserved.
:::

A draft can also be confirmed directly, without being sent first. And `order_cancel` takes a draft, a sent quotation or a confirmed order to a fourth state, **cancelled**, as long as no goods are delivered and no invoice is posted.

Other documents have their own map. A journal entry goes from *draft* to *posted* (official in the books), and from there can be cancelled or taken back to draft.

### Why states matter

The state decides which rules apply. A draft quotation can be edited. A confirmed order has goods reserved against it, so it is locked. A posted invoice is a legal document. If someone could type "confirmed" into the state box, an order would claim to be confirmed with no credit check done, no stock reserved and no delivery created.

So a move between states is never one word changing. It is a piece of business that happens completely, or not at all.

### How the database protects a state

1. **Only the listed states exist.** A sales order's state is `draft`, `sent`, `confirmed` or `cancelled`. Any other word is refused.
2. **Nobody writes the state directly.** State columns are marked *action-only*. When a screen, a script or an agent tries to overwrite one, the database refuses with the code `action_only`, and its answer names the action to use.
3. **Only an action moves it, and the action does the whole job.** An **action** is a named operation stored in the database, such as `order_confirm`. It is the only door between two states.

### What an action does, in order

Take `order_confirm`. Whoever asks for it (a person pressing **Confirm**, a program calling `POST /sales/actions/order_confirm`, an AI agent), the database runs the same steps:

1. **It checks the caller.** May you change this order? This is the same rule as row-level security. An order you cannot see answers `not_found`, exactly like one that does not exist.
2. **It checks the state.** Only a draft or a sent quotation can be confirmed.
3. **It checks the business rules.** The quotation has at least one product line. When a signature is required, the customer has signed. The order keeps the customer within their credit limit.
4. **It does the work.** The state becomes confirmed, the order is locked, the delivery is created and the stock reserved, and the linked sales opportunity is marked won.
5. **It announces it.** It emits an **event**, `sales.sales_order.confirmed`, which other parts of the system react to and which appears in the activity stream.

> [!NOTE]
> All or nothing. These steps run as one **transaction**: when any of them fails, everything is undone and the order is exactly as it was. There is never a confirmed order with no delivery behind it.

When an action refuses, it answers with three things: a short stable code (such as `credit_limit`), a sentence saying what is wrong, and a hint saying how to recover ("Collect outstanding invoices or raise the credit limit"). A person reads the sentence; a program or an agent reads the code.

Each action also declares the states it applies to. The screens read that and offer only the buttons that can work: a confirmed order does not offer **Confirm** again. That is a courtesy to the reader. The action's own checks are what enforce the rule.

## One click, start to finish

Sam presses **Confirm** on a quotation.

| Step | What happens | Decided by |
|---|---|---|
| 1 | The screen sends "confirm this order" with Sam's session. | The head, which decides nothing |
| 2 | The request is recognised as Sam's, working in Sam's company. | The database |
| 3 | May Sam change this order? It is Sam's own, so yes. | The database, with the row-level security rule |
| 4 | Is it a draft or a sent quotation? A product line, the signature, the credit limit? | The database, in the action |
| 5 | The state becomes confirmed; the delivery is created; stock is reserved. | The database, in the action |
| 6 | Who did it, and what changed, goes into the history. | The database, in the audit log |
| 7 | The screen shows the confirmed order, or the refusal with its hint. | The head, which only displays |

Look at step 5. Sam holds no permission on the warehouse, yet a delivery was created. Sam was checked for what Sam asked for, confirming their own order, and the action then did the warehouse part on the business's behalf. Sam still cannot create or change a delivery by hand.

Replace Sam with an AI agent, a mobile app or an integrator's script: steps 2 to 6 are the same, because none of them live in the head.

## Why this matters for a business

| Rules in the application | Rules in the database |
|---|---|
| Every screen, integration and agent repeats each rule. | Each rule is written once, where the data is. |
| A check left out in one place is a leak or a broken document. | No head can skip a rule, because no head holds one. |
| A new head means writing and testing the security again. | A new head has every rule on its first day. |
| Two heads can disagree about what is allowed. | Every head gets the same answer. |

It is also what lets AI agents work in the system. An agent is a user with a role and a key of its own. It sees what its role allows, it moves documents only through the actions, and every change it makes is recorded with the member of staff who answers for it. See [AI agents on SORlean](/docs/agents).

## Questions beginners ask

:::faq
### What does schema-first mean?
The schema is the database's description of itself: its tables, the rules on them and who may do what. Schema-first means the business rules are written there, in the database, and the API and the screens are derived from it.

### What does headless mean?
The system works without any particular screen. The web client, the online shop, an integration and an AI agent are all heads: programs that ask the database and display its answer. None of them holds a business rule.

### What is a row?
One line of a table, which is one record: one sales order, one invoice, one contact.

### What is row-level security?
A PostgreSQL feature by which the database decides, record by record, whether the person asking may see or change it. Every SORlean table has it switched on, with policies generated from the roles and grants, so two people asking the same question receive only the records each is allowed to see.

### What is the difference between a role and a grant?
A role is a named job, such as Salesperson or Accountant. A grant is one permission inside a role: an area of the business (the domain), how much you may do there (read, write or admin) and on which records (all, own or party).

### What is a state?
The single word that says where a document is in its life, such as draft, sent, confirmed, posted or cancelled. A document is in exactly one state at a time.

### What is a state machine?
The map of the states a document can be in and the allowed moves between them. A sales order goes from draft to sent to confirmed, or to cancelled.

### What is an action?
A named business operation stored in the database, such as confirming an order or posting a journal entry. It checks the caller, checks the state and the business rules, does all the work in one transaction and emits an event. Actions are the only way to change a document's state.

### What does action-only mean?
A marking on a column, such as a document's state, meaning nobody can write it directly. A direct write is refused with the code `action_only` and a hint naming the action to use.

### What is a transaction?
A group of changes that either all happen or none do. When an action fails halfway, everything it did is undone.

### What is the audit log?
The record of who changed what, from which value to which, and when, written by the database itself. Nobody edits or deletes it through the API, and it is kept for at least 365 days.

### Can an AI agent get around these rules?
No. An agent is a user with its own roles and API key. Row-level security, field permissions and the actions' checks apply to it as to anyone, and its changes are recorded with the member of staff who answers for it.
:::

## Copy this for your agent

The block below is this page as structured data: the concepts, how each is enforced, and the rules an agent should follow. Press **Copy** and paste it into the conversation with your agent. The whole page as Markdown is at `/app/docs/for-beginners.md`, and every Help Docs page is listed in `/llms.txt`.

```json
{
  "about": "SORlean for beginners: how a schema-first, headless ERP handles security and document states",
  "source": "https://sorlean.com/docs/for-beginners",
  "one_idea": "Every business rule, permission and state machine lives in the PostgreSQL schema. The API, the web client and AI agents are replaceable heads with no rules of their own: they ask, the database decides.",
  "concepts": [
    {"term": "schema", "meaning": "The database's description of itself: tables, rules and who may do what. It is the product."},
    {"term": "schema-first", "meaning": "Rules are written in the database; the API and the screens are derived from it."},
    {"term": "headless", "meaning": "The system works without any particular screen."},
    {"term": "head", "meaning": "Any program that talks to the API: web client, shop, integration, AI agent. It holds no business rule."},
    {"term": "row", "meaning": "One line of a table: one record, such as one order or one invoice."},
    {"term": "row-level security", "meaning": "PostgreSQL decides, record by record, whether the caller may see or change it."},
    {"term": "policy", "meaning": "The rule row-level security applies to a table. Generated from the grants, never written by hand."},
    {"term": "role", "meaning": "A named job, such as Salesperson or Accountant, that bundles grants. Roles add up; the widest access wins."},
    {"term": "grant", "meaning": "One permission of a role: a domain, a level (read < write < admin) and a scope (all, own, party)."},
    {"term": "field permission", "meaning": "One column of one table hidden or made read-only for a role, enforced by the database."},
    {"term": "state", "meaning": "The single word saying where a document is in its life: draft, sent, confirmed, posted, cancelled."},
    {"term": "state machine", "meaning": "The states a document can be in and the allowed moves between them."},
    {"term": "action", "meaning": "A named business operation stored in the database. The only way to change a document's state."},
    {"term": "action-only", "meaning": "A column, such as a state, that only an action can change. A direct write is refused with code action_only."},
    {"term": "transaction", "meaning": "A group of changes that all happen or none do."},
    {"term": "event", "meaning": "An announcement that something happened, such as sales.sales_order.confirmed, that other parts react to."},
    {"term": "audit log", "meaning": "Who changed what, from which value to which, and when. Written by the database, kept at least 365 days."}
  ],
  "security_checks_in_order": [
    {"question": "Who are you?", "answer": "A single-use e-mail link for people, an API key for programs and agents. Each request is for one user."},
    {"question": "What is your job?", "answer": "Roles made of grants: domain, level, scope. No role means nothing is visible."},
    {"question": "Which records may you see?", "answer": "Row-level security on every table: company, ownership, children follow parents, attachments follow the record, private tables."},
    {"question": "Which details may you see?", "answer": "Field permissions hide or lock columns per role. Secret columns are returned to no one."},
    {"question": "What may you do?", "answer": "Each action checks the caller for that record first. A record the caller cannot see answers not_found."},
    {"question": "What happened?", "answer": "The audit log records the user, the API key and, for an agent, the member of staff who answers for it."}
  ],
  "states": {
    "example": "sales order",
    "values": ["draft", "sent", "confirmed", "cancelled"],
    "moves": [
      {"action": "order_send", "from": ["draft"], "to": "sent"},
      {"action": "order_confirm", "from": ["draft", "sent"], "to": "confirmed"},
      {"action": "order_cancel", "from": ["draft", "sent", "confirmed"], "to": "cancelled"}
    ],
    "protection": [
      "Only the listed values are accepted.",
      "The state column is action-only: a direct write is refused.",
      "An action checks the caller, the state and the business rules, does all the work in one transaction and emits an event."
    ]
  },
  "what_an_action_does": [
    "Checks that the caller may change this record.",
    "Checks that the record is in a state the action accepts.",
    "Checks the business rules, such as the credit limit.",
    "Does all the work across domains in one transaction: all or nothing.",
    "Emits an event other parts of the system react to."
  ],
  "rules_for_an_agent": [
    "You are a user: you see and change only what your roles, your key's scope and row-level security allow.",
    "Change a document's state through its action, never by writing the state column.",
    "A refusal carries a stable code, a message and a hint: read the code and follow the hint.",
    "Send the header Prefer: dry-run to see what a write would do without keeping it.",
    "Read /openapi.json for every resource and action, and /llms.txt for the docs as Markdown."
  ],
  "read_next": [
    "https://sorlean.com/docs/security",
    "https://sorlean.com/docs/architecture",
    "https://sorlean.com/docs/agents",
    "https://sorlean.com/docs/api"
  ]
}
```

## Where to go next

- **Try it.** [Get started](/docs/start) walks through the demo in eight steps, including signing in as Sam and as Maria.
- **The reasoning.** [The approach: the ERP is the schema](/docs/manifesto).
- **The rules in full.** [Users, roles and permissions](/docs/security) and [How it is built](/docs/architecture).
- **Working with agents.** [AI agents on SORlean](/docs/agents) and [Connect an MCP client](/docs/mcp).
