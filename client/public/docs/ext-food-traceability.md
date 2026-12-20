# Food traceability and HACCP compliance in PostgreSQL

For food and drink manufacturers, packers and distributors working under EU Regulation (EC) No 178/2002 (Articles 18 and 19) and Regulation (EC) No 852/2004 (Article 5, HACCP), and for US exporters who must also meet the FDA Food Traceability Rule (FSMA section 204). This extension traces every lot one step back to its suppliers and one step forward to its customers. It records HACCP critical control point checks and puts a lot on hold as soon as a check is out of limits, and it produces a recall file in one call. The database enforces every rule, so the web client, the API, scripts and AI agents all obey them.

## What food law and HACCP require

- **One step back** (Regulation 178/2002, Article 18(2)): identify every business that supplied you with a food, an ingredient or a food-producing animal.
- **One step forward** (Regulation 178/2002, Article 18(3)): identify every business you supplied, and give that information to the competent authority on demand.
- **Traceability details for food of animal origin** (Implementing Regulation (EU) No 931/2011): description, quantity, the supplier and the recipient with their addresses, the lot reference and the dispatch date, updated daily and available without undue delay.
- **Withdrawal and recall** (Regulation 178/2002, Article 19): withdraw unsafe food that has left your immediate control, inform the competent authority, and recall it from consumers when it may have reached them.
- **HACCP** (Regulation 852/2004, Article 5(2)): identify the critical control points, set critical limits, monitor them, take corrective action when a point is not under control, verify, and keep records.
- **Records as evidence** (Regulation 852/2004, Article 5(4)): show the authority that the HACCP procedures are applied, with records kept for an appropriate period.
- **US exports** (FSMA section 204, 21 CFR Part 1 Subpart S): for foods on the Food Traceability List, key data elements for each critical tracking event and an electronic, sortable spreadsheet for the FDA within 24 hours of a request. The FDA has postponed the compliance date, so check the current date before you plan around it.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| One step back | read-only action `food.lot_trace_back(lot)`: supplier lots received, their suppliers and purchase orders, through any number of production levels | `inventory.movement_line` (`lot_id`), `inventory.movement` (`purchase_order_line_id`, `consumed_in_production_id`), `inventory.location.kind`, `mfg.production_order.lot_id`, `core.party` |
| One step forward | read-only action `food.lot_trace_forward(lot)`: every customer delivered, with quantities and dates, including products made from the lot | `inventory.movement` (`sales_order_line_id`, `production_id`), `inventory.transfer.party_id`, `sales.sales_order` |
| Critical control points | `food.ccp` per product and operation, with the hazard and the critical limits | `catalog.variant`, `mfg.bom_operation` |
| Monitoring | `food.ccp_check`: measured value, who, when; an out-of-limit value puts the lot on hold in the same transaction | `inventory.lot`, `mfg.work_order`, `core.app_user` |
| No delivery on hold | a hook refuses any customer delivery of a held lot | the event `inventory.movement.done` |
| Corrective action | `food.corrective_action`; only `food.hold_release` lifts a hold, and only with a corrective action | `core.require`, `core.emit`, `core.audit_log` |
| Recall | action `food.recall_export(lot)` with everything a recall needs, timed against a four-hour target | `inventory.stock_level`, `core.party` (address, phone, email) |
| Existing lot status | the gmp extension's `gmp.lot_record` when it is installed, instead of a second status | `public.sorlean_addon_migration` |

:::flow A lot under HACCP
- auto | Lot produced or received | production done or a receipt
-> lot exists
- person | CCP check | measured value against the critical limits
-> out of limits
- state | On hold | cannot ship
-> cause found, product dealt with
- person | Corrective action | food safety lead releases the hold
-> hold lifted
- state | Released | deliveries allowed
- decision | Recall? | recall_export lists every customer and supplier
:::

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read client/public/docs/extending.md, especially
"Add-ons with their own schema", and the example examples/addons/order_approval/.

TASK
Build the add-on addons/food/ that makes this SORlean database compliant with EU food traceability
(Regulation (EC) No 178/2002, Articles 18 and 19; Implementing Regulation (EU) No 931/2011) and HACCP
(Regulation (EC) No 852/2004, Article 5): lot tracing, critical control points, lot holds, corrective
actions and recall.

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "food": addons/food/migrations/0001_food.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/food/addon.py,
  addons/food/tests/food.sql and addons/food/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, qms, isms, nis2, aiact, sox, gdpr, ifrs15) and reuse their objects (for example an existing
  e-signature table) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every food table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('food', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/food/addon.py with one
  route, POST /food/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only food functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a food table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into food whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. One step back (Regulation 178/2002, Article 18(2)). Read-only action food.lot_trace_back(lot_id) returns
   every supplier lot behind the lot: for a received lot, the receipt movements from a location of kind
   'supplier' (inventory.movement_line.lot_id, inventory.movement.purchase_order_line_id, the supplier from
   purchasing.purchase_order.party_id or inventory.transfer.party_id); for a produced lot, the component
   lots consumed by its production order (mfg.production_order.lot_id, inventory.movement rows with
   consumed_in_production_id) and, recursively, their own suppliers. Each row gives the supplier's name and
   address, the supplier lot, the quantity and the receipt date.
2. One step forward (Regulation 178/2002, Article 18(3)). Read-only action food.lot_trace_forward(lot_id)
   returns every customer delivery of the lot and of every lot made from it, through any number of
   production levels: movements to a location of kind 'customer', the customer (inventory.transfer.party_id
   or sales.sales_order.party_id through inventory.movement.sales_order_line_id), address, quantity and
   dispatch date. Both trace actions answer in under a second on the data your tests create; assert the time in the test.
3. Critical control points (Regulation 852/2004, Article 5(2)(a) to (c)). food.ccp: the product
   (catalog.variant) and optionally the operation (mfg.bom_operation) it applies to, the hazard
   (biological, chemical, physical, allergen), the parameter and unit, the critical limits (minimum and/or
   maximum), the monitoring frequency, and an active flag. Changing a limit is an action that needs a
   reason (Article 5(2)(f) verification); limits are never edited in place without one.
4. Monitoring records (Article 5(2)(d), 5(4)). Action food.ccp_record(ccp_id, lot_id, work_order_id,
   measured_value, note) writes food.ccp_check with the value, checked_by = core.uid(), checked_at = now()
   and a within_limits flag computed from the CCP's limits at that moment. Checks are never updated or
   deleted; a mistaken check is corrected by a new check that references it. An out-of-limit check places
   the lot on hold in the same transaction and emits food.lot.held.
5. Missing checks. A hook on mfg.production_order.done places the order's lot on hold when an active CCP
   of its product or operations has no within-limits check for that production order.
6. No delivery on hold. A hook on inventory.movement.done refuses any movement of a held lot to a location
   whose kind is 'customer', with a message naming the lot, the CCP and the measured value. It must hold
   whoever calls: the web client, the API, direct SQL as erp_api, an agent. If the gmp add-on is
   installed, record holds through gmp.lot_record (and its delivery hook) instead of a second lot status;
   if its states cannot express a hold on a released lot, keep the hold in food.lot_hold, let both hooks
   check, and say why.
7. Corrective action (Article 5(2)(e)). food.corrective_action, linked to the hold: the cause, the action
   taken on the process, the disposition of the product (rework, destroy, divert, release after
   assessment), who and when. Action food.hold_release(hold_id, corrective_action_id, reason) lifts a
   hold; it needs a new role food_safety, refuses users with core.app_user.kind = 'agent', and refuses a
   hold without a completed corrective action.
8. Recall and withdrawal (Regulation 178/2002, Article 19; Implementing Regulation 931/2011). Action
   food.recall_export(lot_id, kind) with kind withdrawal or recall opens a food.recall row (started_at,
   kind, reason, opened_by) and returns one JSON document with: the product description, the lots
   concerned (forward and back), the quantity produced or received, the quantity still in stock per
   location (inventory.stock_level), every customer and supplier with name, address, phone and email
   (core.party), dispatch dates and quantities, the CCP checks and holds of the lots, and the 931/2011
   fields. It also returns a CSV of the customer list. food.recall records when each step was done
   (export produced, customers notified, authority informed) and how long it took from started_at. Four
   hours is the target: a common industry and retailer expectation, not a legal deadline. Action
   food.recall_drill(lot_id) runs the same export as a mock recall without notifying anyone, and keeps
   its duration.
9. Retention (Article 5(4)). CCP checks, holds, corrective actions and recalls cannot be deleted inside a
   retention period held in company settings (core.company.settings, keys declared in
   core.setting_definition), defaulting to the lot's shelf life (inventory.lot.expires_on or best_before)
   plus one year. Add-on records reference SORlean rows with foreign keys that never cascade, so
   core.purge_trash leaves those rows in place.

DELIVERABLES
- addons/food/migrations/0001_food.sql. Its header comment holds a traceability matrix: one line per
  requirement above -> the constraint, trigger, hook, policy or action that enforces it -> the test
  that proves it.
- tests in addons/food/tests/food.sql, written like tests/07_security.sql (set app.user_id and
  app.company_ids, a pg_temp.eq assertion, run as the API role through core.request_role). Prove, as
  the API role: an out-of-limit check holds the lot; a held lot cannot ship; a production order with a
  missing CCP check holds its lot; a hold cannot be lifted without a corrective action; an agent cannot
  lift a hold; a CCP check cannot be updated or deleted; trace back and forward work across a two-level
  bill of materials; recall_export lists every customer of a product made from a contaminated ingredient lot.
- addons/food/README.md: install, the roles to grant, the settings, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/food/tests/food.sql
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Do not weaken any existing policy or test to make yours pass. If a requirement cannot
be met without altering SORlean itself, stop and explain the conflict instead of working around it.
```

## What it does not cover

- **The HACCP study itself.** Hazard analysis, the decision of which steps are critical, validation of the critical limits and the HACCP team's review stay with your food safety team. The extension records and enforces what they decide.
- **Prerequisite programmes.** Cleaning, pest control, training and supplier audits under Regulation 852/2004 Annex II are outside the software.
- **Notifying authorities and consumers.** The extension prepares the recall file and records when each step happened. It does not send notifications to the authority or the RASFF network, and it does not publish consumer notices.
- **FSMA 204 in full.** The trace actions cover shipping and receiving. Each critical tracking event on the Food Traceability List, with its traceability lot code source and the FDA's sortable spreadsheet format, needs further work if you export those foods to the US.
- **Legal advice.** This page explains the regulations in plain language. Your food safety and regulatory team decides what applies to you.

## After you run it

1. Read the traceability matrix at the top of `addons/food/migrations/0001_food.sql`. Every requirement should name its control and its test.
2. Enter your critical control points from your HACCP plan, with their limits, and grant `food_safety` to the people who may lift a hold.
3. Record an out-of-limit check on a test lot, then try to ship it. The delivery should be refused with a message naming the CCP.
4. Run `food.recall_drill` on a real finished lot and keep its duration. Retailers and certification bodies often ask for a traceability test, and you want to know you can finish one well inside four hours.

## Related extensions

- [GMP and 21 CFR Part 11](/docs/ext-gmp-part11), for quarantine until release, electronic signatures and a tamper-evident audit trail. This extension reuses its lot status when it is installed.
- [ISO 13485](/docs/ext-iso13485), for nonconformities, CAPA and complaint handling linked to lots.
- [All extension prompts](/docs/extensions)
