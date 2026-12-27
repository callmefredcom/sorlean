# IFRS 15 revenue recognition software in PostgreSQL

For companies that report under IFRS 15 Revenue from Contracts with Customers, or under US GAAP ASC 606, which is converged with it in most respects. This extension turns each confirmed sales order into an IFRS 15 contract and splits it into performance obligations. It allocates the transaction price by standalone selling price, and recognises revenue when each obligation is satisfied, not when it is invoiced. It shows contract assets and liabilities per contract, and produces the disaggregation and remaining performance obligation disclosures. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What IFRS 15 requires

- **Step 1, identify the contract** (IFRS 15.9–15.16): an approved agreement that creates enforceable rights and obligations, with identifiable rights and payment terms and commercial substance, where collection of the consideration is probable. Contracts entered into at about the same time with the same customer are combined when the conditions in 15.17 are met.
- **Step 2, identify the performance obligations** (15.22–15.30): each promise to transfer a distinct good or service, or a series of distinct goods or services that are substantially the same and transfer with the same pattern.
- **Step 3, determine the transaction price** (15.47–15.72): the consideration the entity expects to be entitled to, excluding amounts collected for third parties such as sales taxes. Variable consideration (15.50–15.59) is estimated by the expected value or the most likely amount, and included only to the extent a significant reversal is highly unlikely (the constraint, 15.56–15.58).
- **Step 4, allocate the transaction price** (15.73–15.86): to each performance obligation in proportion to its standalone selling price (15.76–15.80), estimated when it is not observable. A discount is allocated proportionally unless 15.82 applies.
- **Step 5, recognise revenue** (15.31–15.45): when, or as, each obligation is satisfied by transferring control. An obligation is satisfied over time when one of the criteria in 15.35 is met, with progress measured by an output or input method (15.39–15.45). Otherwise it is satisfied at a point in time (15.38).
- **Contract modifications** (15.18–15.21): accounted for as a separate contract, prospectively, or by a cumulative catch-up, depending on what was added and at what price.
- **Contract assets and liabilities** (15.105–15.109): each contract is presented as a net contract asset or contract liability. A receivable is the part of the right to consideration that is unconditional.
- **Disclosures** (15.110–15.129): revenue disaggregated into categories that show how economic factors affect it (15.114, B87–B89), opening and closing contract balances (15.116–15.118), and the transaction price allocated to remaining performance obligations with when it is expected to be recognised (15.120, with the practical expedients in 15.121).

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Identify the contract | a hook creates `ifrs15.contract` when an order is confirmed, records the 15.9 criteria, and keeps it `pending` until collectability is assessed | `sales.sales_order` (`state`, `party_id`, `payment_term_id`, `ordered_at`), the event `sales.sales_order.confirmed` |
| Performance obligations | `ifrs15.obligation`, built from the order lines, with a satisfaction pattern per product; several lines can form one obligation | `sales.sales_order_line`, `catalog.product.kind`, `catalog.variant` |
| Transaction price | the order's untaxed total plus `ifrs15.variable_consideration` estimates, constrained | `sales.sales_order.net_total`, `sales.sales_order_line.net_amount` |
| Allocation | `ifrs15.ssp` per variant and period; `ifrs15.allocate(...)` spreads the price by relative standalone selling price | `catalog.product.sales_price` as a flagged fallback |
| Recognition | point in time on delivery; over time by days or by progress; a monthly true-up entry between revenue and the contract balance accounts | the event `inventory.movement.done`, `inventory.movement.sales_order_line_id`, `sales.sales_order_line.delivered_qty`, `accounting.deferral` where it fits, `accounting.open_date`, `core.job` |
| Billing versus revenue | invoiced amounts per obligation, from posted invoice and credit note lines | `accounting.journal_line.sales_order_line_id`, the event `accounting.journal_entry.posted` |
| Contract assets and liabilities | `ifrs15.contract_balance`, a view netting recognised revenue against billing per contract | `accounting.account`, company settings in `core.company.settings` |
| Disclosures | `ifrs15.disaggregation(...)` and `ifrs15.remaining_obligations(...)`, read-only actions | `catalog.category`, `core.party.country_id`, `crm.team` |

:::flow From order to revenue
- event | Order confirmed | sales.sales_order.confirmed
-> hook
- auto | Contract and obligations | one obligation per distinct promise
- action | Allocate | relative standalone selling price
-> price frozen per obligation
- decision | Over time? | 15.35 criteria
- auto | Point in time | revenue on delivery (inventory.movement.done)
- auto | Over time | revenue by days or by progress, monthly
- state | Contract balance | asset or liability, net per contract
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/ifrs15/ that makes this SORlean database recognise revenue under IFRS 15 Revenue from
Contracts with Customers (and ASC 606 where it is converged): contracts, performance obligations, transaction
price, allocation by standalone selling price, recognition over time or at a point in time, contract assets
and liabilities, and the disaggregation and remaining performance obligation disclosures.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "ifrs15": addons/ifrs15/migrations/0001_ifrs15.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/ifrs15/addon.py,
  addons/ifrs15/tests/ifrs15.sql and addons/ifrs15/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, qms, food, isms, nis2, aiact, sox, gdpr) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed. If the sox add-on is installed,
  register this add-on's controls in its controls register and log its executions there.
- core.apply_conventions() only covers SORlean's own schemas. On every ifrs15 table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('ifrs15', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/ifrs15/addon.py with one
  route, POST /ifrs15/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only ifrs15 functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a ifrs15 table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into ifrs15 whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

READ FIRST
sql/06_sales.sql (sales.sales_order, sales.sales_order_line and its flags is_downpayment, is_delivery,
is_optional, is_reward, delivered_qty, invoiced_qty; sales.order_confirm, sales.order_cancel,
sales.order_create_invoice; accounting.journal_line.sales_order_line_id and inventory.movement.sales_order_line_id),
sql/02_catalog.sql (catalog.product.kind, sales_price, category_id), sql/05_inventory.sql
(inventory.movement_done and the event inventory.movement.done), sql/22_assets_deferrals_budgets.sql
(accounting.deferral, accounting.deferral_line, accounting.deferral_from_line, accounting.deferral_post,
accounting.open_date, accounting.post_simple_entry), sql/03_accounting.sql (accounting.journal_entry_post,
accounting.check_lock_date). Note what you find: SORlean has no subscription or service-period columns on
order lines, a confirmed order's lines can still change while it is not locked, and accounting.deferral
spreads the whole amount of one posted invoice line evenly by days between two dates and nothing else.

REQUIREMENTS
1. Contract (IFRS 15.9–15.17). A hook on sales.sales_order.confirmed creates ifrs15.contract for the order:
   inception date, customer, currency, the 15.9 criteria with who assessed them (approval and payment terms
   are taken from the confirmed order; collectability and commercial substance are a person's judgement,
   recorded by action ifrs15.contract_assess(contract_id, collectable, reason)). States:
   pending -> active -> completed, or cancelled (hook on sales.sales_order.cancelled). No revenue is
   recognised on a pending contract. Action ifrs15.contract_combine(contract_ids, reason) groups contracts
   that 15.17 requires to be combined.
2. Performance obligations (15.22–15.30). On creation, one ifrs15.obligation per product line (kind
   'product'), through ifrs15.obligation_line so that several lines can form one obligation and a series
   (15.22(b)) is one obligation. Down payment lines are consideration, not obligations. Decide from the
   code how is_optional, is_delivery and is_reward lines enter the order total, and treat them
   accordingly: delivery as a separate obligation or a fulfilment activity per a company setting, rewards as
   a reduction of the price. Each obligation has a pattern: point_in_time, over_time_days (start and end
   dates, held by the add-on because order lines have none) or over_time_progress (delivered_qty over
   quantity, which SORlean fills from stock movements, timesheets or milestones). Defaults come from
   ifrs15.product_policy per product or category (goods: point_in_time; services: over_time_progress);
   action ifrs15.obligation_set_pattern(obligation_id, pattern, start_on, end_on, reason) changes one while
   the contract is pending or active and nothing has been recognised on it.
3. Transaction price (15.47–15.72). The price is the order's untaxed total (net_total, so sales taxes are
   excluded) plus ifrs15.variable_consideration rows (kind: rebate, bonus, penalty, right of return; method:
   expected_value or most_likely_amount; estimate; constrained amount; reason). Each estimate change is kept,
   never overwritten, and reallocated as 15.87–15.90 requires. Significant financing components are out of
   scope: record whether the 15.63 practical expedient applies and warn when payment terms exceed a year.
4. Standalone selling price and allocation (15.73–15.86). ifrs15.ssp(company_id, variant_id, valid_from,
   amount, currency_id, method: observable, adjusted_market, cost_plus_margin, residual, evidence). Action
   ifrs15.allocate(contract_id) allocates the transaction price by relative standalone selling price, with
   the discount spread proportionally unless the user records a 15.82 exception, rounds to the currency's
   decimals so the allocations sum exactly to the price, and freezes the result in ifrs15.allocation. Where
   no ifrs15.ssp row exists it may fall back to catalog.product.sales_price only when the company setting
   allows it, and flags the allocation as estimated. Changes of standalone selling price after inception
   never reallocate (15.88).
5. Recognition (15.31–15.45). ifrs15.recognition holds one row per obligation and event or period: date,
   cumulative progress, cumulative revenue, the entry that booked it. Point in time: a hook on
   inventory.movement.done, for movements with a sales_order_line_id to a customer location, recognises the
   allocated share of the delivered quantity (and reverses it on a return). Over time: a core.job runs
   monthly (by days for over_time_days, by delivered_qty for over_time_progress). Revenue in the ledger
   follows: invoices keep posting to the income account at their invoiced amount, and the job posts one
   true-up entry per contract and month that moves the difference between recognised and invoiced revenue
   to the contract asset or contract liability account. Use accounting.open_date for the entry date so
   nothing is written into a locked period, and create entries through SORlean's own posting path
   (accounting.post_simple_entry or a draft entry posted with accounting.journal_entry_post), never by
   writing posted rows directly. Where an obligation is satisfied evenly over a period and invoiced on its
   own line whose amount equals its allocation, use accounting.deferral_from_line on that invoice line
   instead, mark the obligation as handled by that deferral, and leave it out of the true-up so it is never
   counted twice.
6. Billing. A hook on accounting.journal_entry.posted, for customer invoices and credit notes, records the
   invoiced amount per obligation from the lines' sales_order_line_id, in company currency.
7. Contract modifications (15.18–15.21). A confirmed order's lines can change after the contract is
   created. A core.job compares each active contract with its order and records an
   ifrs15.modification when lines, quantities or prices differ. Action ifrs15.modification_apply(
   modification_id, treatment, reason) applies the treatment the user chooses: separate_contract (15.20),
   prospective (15.21(a)) or cumulative_catch_up (15.21(b)). Until then the contract is flagged and
   recognition on it pauses.
8. Contract assets and liabilities (15.105–15.109). View ifrs15.contract_balance: per contract, cumulative
   recognised revenue, cumulative invoiced, and the net contract asset or contract liability, never both.
   Accounts come from company settings in core.company.settings, documented in core.setting_definition
   (ifrs15_contract_asset_account_id, a current_asset account; ifrs15_contract_liability_account_id, a
   current_liability account, defaulting to deferred_revenue_account_id). Read-only action
   ifrs15.balance_roll_forward(company_id, from, to) gives opening balance, revenue recognised from the
   opening liability, billings, recognition and closing balance (15.116–15.118), and reconciles the totals
   with the general ledger balances of those accounts.
9. Disclosures. Read-only action ifrs15.disaggregation(company_id, from, to, by) splits recognised revenue
   by product category, customer country, sales team, and timing (point in time or over time), as 15.114
   and B89 suggest. Read-only action ifrs15.remaining_obligations(company_id, as_of) gives the allocated
   price not yet recognised, in bands (within one year, one to two years, later), with an option for the
   15.121 practical expedients.
10. Controls. Only holders of a new role revenue_accountant may assess, allocate, set patterns and apply
    modifications; agents (core.app_user.kind = 'agent') may call the read-only actions only. Allocations
    and recognition rows cannot be updated or deleted once an entry booked them; corrections are new rows.

DELIVERABLES
- addons/ifrs15/migrations/0001_ifrs15.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the constraint, trigger, hook, policy or action that enforces it -> the test
  that proves it.
- tests in addons/ifrs15/tests/ifrs15.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as
  the API role, with a bundle of one product and a one-year service sold at a discount: the contract and
  two obligations are created on confirmation; the allocation follows standalone selling prices and sums to
  the price; the product's revenue is recognised on delivery and the service's month by month; invoicing
  everything up front shows a contract liability that runs down to zero; delivering before invoicing shows
  a contract asset; a pending contract recognises nothing; an agent cannot allocate; nothing is posted in a
  locked period; the disclosures add up to the revenue in the ledger.
- addons/ifrs15/README.md: install, the role to grant, the settings and accounts, how to enter standalone
  selling prices, which judgements stay with people, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/ifrs15/tests/ifrs15.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **Judgements.** Whether a promise is distinct, whether control passes over time, what a standalone selling price should be, whether collection is probable, how much variable consideration to constrain, and whether you are principal or agent (B34–B38) are decisions people make. The add-on records each decision, who made it and why. It does not make them.
- **The finer points of contract modifications.** The add-on detects a change and applies the treatment you pick. Deciding between a separate contract, a prospective change and a cumulative catch-up, and handling unpriced change orders and claims, stays with you.
- **Other parts of the standard.** Significant financing components, non-cash consideration, consideration payable to a customer, licences of intellectual property (B52–B63), warranties, customer options and material rights, and the costs of obtaining or fulfilling a contract (15.91–15.98) are not modelled.
- **Differences from ASC 606.** The two standards differ on, among other things, the collectability threshold, interim disclosures, and the reversal of impairment on contract costs. Check them with your auditor if you report under US GAAP.
- **Accounting advice.** This page explains the standard in plain language. Your finance team and your auditor decide how it applies to your contracts.

## After you run it

1. Read the traceability matrix at the top of `addons/ifrs15/migrations/0001_ifrs15.sql`. Every requirement should name its control and its test.
2. Set the contract asset and contract liability accounts for each company, and enter standalone selling prices for what you sell in bundles.
3. Grant `revenue_accountant` to the people who make the judgements, and set the satisfaction pattern for each product category.
4. Confirm a bundle order on the demo data, deliver part of it and invoice it. Then compare `ifrs15.contract_balance` with what you expect.
5. At each period end, run `ifrs15.balance_roll_forward` and check that it agrees with the ledger before you close the period.

## Related extensions

- [SOX internal controls](/docs/ext-sox), for segregation of duties and a signed close over the revenue entries.
- [All extension prompts](/docs/extensions)
