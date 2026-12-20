# Acceptance test: Inventory to GL

A reproducible acceptance test for the hardest path in any ERP: stock moving through purchasing, receiving, landed costs and production, with the general ledger staying right across modules and accounting periods. You run it on your own copy of SORlean with a coding agent such as Claude Code or Codex. The agent writes the scenario as an executable SQL test, runs it against the schema as it is, and reports every invariant that holds and every one that doesn't, with the numbers. Each failure then becomes the next change, made in the database, where every app and agent inherits it.

## Why this scenario

Partial receipts, late supplier invoices at a different price, freight that arrives after the period is closed, and consumption in a multi-level bill of materials each touch a different module. Together they test what matters to a controller: that historical valuation never moves, that the stock subledger always equals the ledger, and that no cost is lost between documents.

## The scenario

| Date | Event | What it tests |
|---|---|---|
| 1 March | Purchase order for 100 R at 10.00 | the starting commitment |
| 20 March | Partial goods receipt of 60 R; 40 on backorder | partial receipts, perpetual valuation |
| 31 March | Books locked at 31 March | period close |
| 5 April | Receipt of the remaining 40 R | the backorder, in the next period |
| 8 April | Supplier invoice for the first 60 at 10.50 | a price variance of 30.00, after the receipt's period closed |
| 10 April | Freight of 120.00 on the first receipt, allocated by quantity | landed cost on stock partly consumed later |
| 15 April | Produce 10 S (3 R each), then 5 F (1 S and 2 R each) | material consumption in a two-level bill of materials, at actual cost |
| 2 May | Supplier invoice for the last 40 at 10.00 | goods received not invoiced clears |

## The invariants

- **Subledger equals ledger.** After every step, the stock valuation account equals on-hand quantity times unit value, to the cent.
- **Nothing is lost.** After the last invoice, goods received not invoiced is zero, and the price variance and the freight are fully accounted for, in stock or in a variance account, by a documented policy.
- **History does not move.** The valuation at 31 March, and every journal line dated in March, is identical after the April and May events. Late costs land in the first open period.
- **Production is costed right.** The cost of F equals its components' actual cost, and consumed stock leaves at the value it was carried at.
- **Every entry is explained.** Each journal entry the scenario creates is balanced, posted, and traceable to the movement, invoice, landed cost or production order that caused it.

## How to run it

1. **Get your own SORlean.** The [prompt builder](/prompt-builder) writes the first prompt for Claude Code or Codex: pick purchasing, inventory, manufacturing and accounting. The agent sets up your repository, the schema and the tests.
2. **Run the prompt below** in that repository. The agent writes the test and runs it, then stops with a report: each invariant, pass or fail with the actual numbers, the root cause in the schema, and the smallest fix it proposes, with the accounting policy that fix implies.
3. **Approve the fixes one at a time.** Each fix lands in SQL, with a migration and the test as its specification. The assertions are never weakened to make a test pass.

> [!NOTE]
> Expect a first run to fail somewhere. That is the point of an acceptance test: it shows exactly where SORlean stands today on your scenario, and turns each gap into a reviewed, tested change.

## The prompt

```prompt
You are working on a SORlean repository (schema-first ERP: every business rule lives in PostgreSQL).
Follow the project's rules in CLAUDE.md / AGENTS.md. This task has two phases; stop between them.

PHASE 1: WRITE THE ACCEPTANCE TEST, CHANGE NOTHING ELSE
Write tests/NN_inventory_to_gl.sql in the style of tests/03_supply_chain.sql and tests/04_mfg.sql
(set app.user_id and app.company_ids, a pg_temp.eq assertion, drive everything through @action functions).
It creates its own fixtures: one company with perpetual valuation, a stock valuation, stock variation,
goods-received-not-invoiced and price-difference account, a supplier, a raw material R (average cost),
a sub-assembly S made from R, and a finished product F made from S plus R.

Scenario, with fixed business dates (never rely on now() for a date the books depend on; where SORlean
stamps the current date itself, report it as a finding):
1. 1 March: purchase order for 100 R at 10.00.
2. 20 March: partial goods receipt of 60 R. A backorder for 40 remains.
3. 31 March: close the period (lock the books at 31 March).
4. 5 April: receipt of the remaining 40 R.
5. 8 April: the supplier invoice for the first 60 arrives at 10.50 (a price variance of 30.00).
6. 10 April: freight of 120.00 for the first receipt, allocated by quantity as a landed cost.
7. 15 April: produce 10 S (3 R each), then 5 F (1 S and 2 R each), at actual cost.
8. 2 May: the supplier invoice for the last 40 at 10.00.

Invariants to assert, each with its own message:
a. After every step, the balance of the stock valuation account equals the sum of on-hand quantity times
   unit value across stock levels (subledger = GL), to the cent.
b. After step 8, goods received not invoiced is zero, and the price variance and freight are fully
   accounted (in stock or in a variance account, by your documented policy, never lost).
c. The valuation of stock at 31 March, and every journal line dated in March, is identical after steps
   4 to 8: nothing posts into the closed period; late costs land in the first open period.
d. The cost of F equals its components' actual cost (R including its share of freight and variance under
   the chosen policy, S, labour), and the consumed value leaves stock at the value it was carried at.
e. Every journal entry the scenario creates is balanced, posted, and traceable to the document that caused
   it (movement, invoice, landed cost, production order).

Run the test on a scratch database (./test.sh <scratch_db>) and report, invariant by invariant: pass, or
fail with the actual numbers. Then list each failure's root cause in the schema (file and function), and
propose the smallest change that fixes it, with the accounting policy it implies. Stop and wait for
approval.

PHASE 2 (only after approval): FIX, ONE FAILURE AT A TIME
For each approved fix: change the schema in sql/, write the migration in migrations/, keep the test as the
specification (do not weaken an assertion to make it pass), run ./test.sh on a scratch database, and
report. Commit each fix separately, with the invariant it makes pass in the message.
```

## Share your results

Ran it on your scenario, or a harder one? Open an issue on [GitHub](https://github.com/callmefredcom/sorlean/issues) with the report, or send a pull request with your test and fixes. Every scenario added to the suite makes SORlean's ledger safer for everyone who uses it.

## Related

- [Prompts for coding agents](/docs/agent-prompts): the base prompt and the task prompts.
- [Extension prompts](/docs/extensions): compliance frameworks, built as tested add-ons.
- [Accounting](/docs/accounting) and [Manufacturing and the plant floor](/docs/manufacturing): how SORlean books stock and production today.
