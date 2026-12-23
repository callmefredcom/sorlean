# The approach: the ERP is the schema

SORlean puts every business rule in one PostgreSQL schema and treats every program that talks to it, including its own browser client, as a replaceable head.

## The problem with the usual shape

A classic business suite keeps its rules in application code: access checks in controllers, state machines in model classes, multi-company filters in an ORM's default scopes. The database underneath is a storage detail. That works as long as everyone goes through the one application. It breaks the moment a second program arrives: an integration, a reporting tool, a script, an AI agent. Each of them either re-implements the rules or bypasses them, and a forgotten `WHERE` clause becomes a data leak.

The cost of writing software is falling fast; the cost of bending a large suite to a business is not. For a new company the better question is no longer "what should we buy?" but "what should we create?". SORlean's answer is a permanent core with disposable edges: one schema that is the single source of truth, and small programs that dock to it.

## Rules live once, in PostgreSQL

Every rule has exactly one home, and that home is the database:

- **Constraints** hold the shape of the data: `CHECK` lists for every enumeration, foreign keys, e-mail format checks added by convention, unique indexes that leave trashed rows out.
- **Triggers** derive what can be derived: order totals, tax lines, receivable lines, balances due, stock on hand, delivered and invoiced quantities, statuses. Nobody computes a total in a client.
- **Actions** are the business operations: `sales.order_confirm`, `accounting.journal_entry_post`, `inventory.transfer_validate`, `hr.expense_approve` and some 250 more. Each is a SQL function whose comment starts with `@action`, and each checks the caller's right to its main row before it acts.
- **Action-only columns.** A document's state is tagged `[action-only]`: a direct `UPDATE` of an order's state fails with `action_only` and a hint naming the action to call. State machines cannot be skipped.
- **Row-level security** decides which rows each user sees and changes, on every table, deny by default. Column privileges hide restricted fields such as product costs from customers, at the database level.

Because the rules are in the database, they apply to whoever connects. There is no second copy to keep in sync, and no head can forget one.

## Every head is replaceable

The browser client, the AI assistant, the PDF renderer, an agent with `curl` and "your next app" are all heads. None of them contains a business rule:

- The **API gateway** (`server/sorlean_api.py`, about 1,600 lines of generic Python) has no code per resource. It reads the catalog at start-up, authenticates the key, switches to the caller's database role, runs one query or one action, and commits.
- The **browser client** knows nothing about invoices or deliveries. It reads `/openapi.json` and renders lists, forms, action buttons and locks from it. Rewrite it in another framework and not one rule moves.
- **AI agents** are users with API keys and roles. A read-only agent can read everything its role allows and is refused every action, by the same functions that refuse a person.
- The **assistant's SQL** runs on the asking user's own connection, read-only, under their row-level security. The same question returns fewer rows for a salesperson than for a sales manager.

The proof that the seam is real: a head can be thrown away and rewritten without touching a rule, and the rules still hold for the new one on its first request.

## No ORM, direct SQL

SORlean has no ORM and no query builder. The objection is familiar: an ORM gives you access rules, multi-company scoping, archiving and audit "for free". SORlean gives you the same things, enforced lower down, where no caller can skip them:

| What an ORM layer usually provides | Where SORlean puts it |
|---|---|
| Access rules per model | RLS policies generated from `core.role_grant` |
| Multi-company scoping | A `company_id` column and the request's companies, checked by RLS |
| Archiving / recycle bin | A `deleted_at` column; `DELETE` moves the row to the trash |
| Change tracking | `core.audit_log`, written by triggers on audited tables |
| Computed fields | Triggers and views |
| Business methods | `@action` SQL functions |

Direct SQL is also easier to read and to verify. A permission is a policy you can print; an operation is a function you can open in `psql`, run and step through. An AI agent reading the code reads the rule itself, not a chain of mixins that produce it.

## The contract is generated

The OpenAPI 3.1 specification is not written; `tools/gen_openapi.py` produces it from the live catalog. Tables become resources, `CHECK` lists become enums, foreign keys become references, comments become descriptions, `@action` functions become operations. The result is 1,603 operations over 285 tables, 28 views and 257 actions, plus one self-contained spec per domain so an agent can load only what it needs.

Schema and contract cannot drift apart, and the end-to-end tests validate every HTTP response against the generated spec.

## Lean means fewer moving parts

"Lean" is not a feature count. It is the number of things that can break or disagree:

- **One store of truth.** No cache of business state outside PostgreSQL, no second rules engine. Redis, when you add it, holds only rate-limit counters, browser sessions and short caches of outside lookups. Workflows are rows advanced by database events, not a separate service.
- **No build-time framework.** The client is vanilla JavaScript modules served as files: no bundler, no node, no `node_modules`. Its CSS is compiled by a pinned, checksum-verified standalone Tailwind binary.
- **Few dependencies.** The server needs psycopg with its connection pool, PyYAML, jsonschema for contract validation and cryptography for the bank feed provider (gunicorn in production, redis-py when Redis is used); PDFs come from a pinned standalone Typst binary. The localisation builder uses the standard library only.
- **Conventions instead of repetition.** One function, `core.apply_conventions()`, reads table and column names and comments and attaches timestamps, audit, guards, indexes, policies and grants to every table. A new table is secured by running it once, and a table without a rule shows nothing.

## What this asks of you

Putting the rules in the database means changing a rule is a schema change: a migration, a regenerated contract, a test. That is the point. Read [How it is built](/docs/architecture) for the mechanisms, [Vocabulary and naming conventions](/docs/vocabulary) for the words the schema uses, and [Extending SORlean](/docs/extending) for adding your own table or action the same way.
