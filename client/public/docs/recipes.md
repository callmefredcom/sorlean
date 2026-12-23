# Implementation recipes

Each recipe starts from a business requirement and says what SORlean already has, what the schema change is (if any), who must be allowed, which rules hold, the steps, how to prove it and what to watch in operation. They are starting points to adapt, not applications to copy: a coding agent given one recipe and the [base prompt](/docs/agent-prompts#the-base-prompt) can carry it to a new requirement. The mechanisms behind them are explained in [Extending SORlean](/docs/extending); the task prompts in [Prompts for coding agents](/docs/agent-prompts) give the agent its brief.

## Build a contractor onboarding workflow

1. **Requirement.** When a contractor's contract is created, collect their documents, have HR confirm them, give the person system access, and tell the manager, in that order, with due dates.
2. **Existing capabilities.** `hr.employee` and `hr.contract`; workflows as data (`core.workflow`, `core.workflow_step`, five step modes: manual, action, automated, wait, approval); tasks are activities in **My work**; events such as the contract's creation start runs (`trigger_topic`); invitations create users with roles (`POST /auth/invitations`).
3. **Schema implications.** None: a workflow definition is rows. A contractor flag, if missing, is a custom field on `hr.contract` (`POST /core/custom_fields`) or a column with a migration.
4. **Permissions.** The designer needs `hr` at admin level; HR officers complete the approval step; the manager is the assignee kind `manager` of the record's owner.
5. **Business constraints.** A step a person does runs with that person's rights; an automated step runs in the trust bracket; an approval is never given by the initiator.
6. **Steps.** Create the workflow and its steps through the API (`POST /core/workflows`, `POST /core/workflow_steps`) or the designer; set the trigger to the contract event; start one by hand to try it (`POST /core/actions/workflow_start`).
7. **Validation.** A SQL test that creates a contract and asserts the run, its tasks and their assignees; an HTTP check that a non-HR user completing the approval step is refused.
8. **Expected outcome.** Every new contract opens a run; HR and the manager see their tasks; the record's timeline shows the steps.
9. **Operations.** Watch runs in `attention` (a failed automated step) and overdue tasks; workflow escalation runs as a scheduled job.

## Create a supplier approval process

1. **Requirement.** A new supplier cannot receive a purchase order until procurement has approved it.
2. **Existing capabilities.** Parties with `is_supplier`; `purchasing.order_confirm`; hooks (`core.hook`) that run in the action's transaction; the add-on example `examples/addons/order_approval/`, which does the same for sales orders above a threshold.
3. **Schema implications.** A small table in your own schema (or `approval` as in the example): the party, who approved, when; an `@action` `supplier_approve` that checks `core.require('purchasing', 'admin')`.
4. **Permissions.** Approving: purchasing admin. Seeing the approval: whoever sees the party.
5. **Business constraints.** A hook on `purchasing.purchase_order.confirmed` that raises `core.fail('supplier_not_approved', ...)` refuses the confirmation and rolls it back; the hint names the action to run.
6. **Steps.** Write the migration in `addons/<name>/migrations/0001_*.sql` (table, action, hook row), apply conventions, regenerate the contract, add the route if a screen needs one.
7. **Validation.** SQL: confirm refused before approval, allowed after; a non-admin's approval refused. HTTP: a 422 with `supplier_not_approved`. Contention: the company-isolation sweep.
8. **Expected outcome.** Confirming a purchase order for an unapproved supplier answers 422 with the fix; approved suppliers flow as before.
9. **Operations.** The approval table is audited (`| flags: audited`); the approver is recorded.

## Implement purchase order authorisation above a threshold

1. **Requirement.** Purchase orders above a company-specific amount need a second person's authorisation before confirmation.
2. **Existing capabilities.** `purchasing.purchase_order` with `gross_total`; company settings (`core.setting_definition`, `core.setting`); the approval workflow mode; `examples/addons/order_approval/` as the template (threshold in a setting, `approval_required` refusal, an approve action).
3. **Schema implications.** A setting definition for the threshold; either a workflow with an approval step (no DDL) or the add-on pattern (one table, one action, one hook).
4. **Permissions.** The authoriser is a purchasing admin or a named role; the requester cannot authorise their own order.
5. **Business constraints.** The refusal code is stable (`approval_required`); the threshold is read from the company's setting at confirmation time; the authorisation is recorded with who and when.
6. **Steps.** Prefer the workflow when people act in **My work**; prefer the add-on when an outside system must call the approval over the API.
7. **Validation.** SQL for both branches of the threshold; HTTP for the 422 and the approve action; a check that the requester's own approval is refused.
8. **Expected outcome.** Small orders confirm at once; large ones wait for an authorisation that leaves a trace.
9. **Operations.** Orders waiting for authorisation are visible as open tasks or as rows of the approval table.

## Add a customer-specific pricing rule

1. **Requirement.** One customer gets its own price for a product family, with quantity breaks.
2. **Existing capabilities.** `catalog.price_list` and `catalog.price_rule` (per variant, product or category, minimum quantity, fixed price or discount, validity period); a party's price list; `catalog.price` (read-only action) returns the unit price for a variant, a quantity, a list and a date; order lines price themselves from it.
3. **Schema implications.** None.
4. **Permissions.** Sales managers write price lists and rules; salespeople read them.
5. **Business constraints.** A line's `unit_price` is derived when the line is created or its quantity changes; the rule's validity is checked on the order's date.
6. **Steps.** `POST /catalog/price_lists`, `POST /catalog/price_rules` for the breaks, `PATCH /core/parties/{id}` to attach the list, then `POST /catalog/actions/price` to see the result.
7. **Validation.** An HTTP check that a line for that customer gets the special price and another customer does not.
8. **Expected outcome.** Quotations for that customer price themselves correctly; nobody types prices.
9. **Operations.** Expiring rules: query `catalog.price_rules` by validity.

## Extend an existing entity with attributes

1. **Requirement.** Contacts need a tier (bronze, silver, gold) and a renewal date.
2. **Existing capabilities.** Every row has `extra`; keys are declared in `core.custom_field` with a type (`select`, `date`, `number`, `reference` ...) and checked on every write; filters on `extra` (`contains`); `core.custom_field_promote` turns a key into a real column when it becomes important.
3. **Schema implications.** None at first (`POST /core/custom_fields`); a migration-free column later through `POST /core/actions/custom_field_promote`, then a regenerated contract.
4. **Permissions.** Platform administrators define fields; anyone who may write the row writes its values.
5. **Business constraints.** Undeclared keys are refused (`unknown_custom_field`), wrong values too (`invalid_custom_value`).
6. **Steps.** Declare the two fields; write them on parties with `PATCH`; filter with `{"extra": {"contains": {"tier": "gold"}}}`; promote `tier` when it is filtered on often.
7. **Validation.** HTTP checks for a valid write, an unknown key (422), a wrong value (422) and a filter.
8. **Expected outcome.** Screens show the fields from the contract; the API validates them; a promoted field becomes a column with no code change in clients.
9. **Operations.** Promotion moves values in batches through a job; regenerate the contract afterwards.

## Introduce a new business object

1. **Requirement.** Track equipment loaned to customers: what, to whom, from when, returned when.
2. **Existing capabilities.** `core._base`, conventions (`core.apply_conventions()`), parties, variants, lots and serials in inventory, the trash, search fields, audit.
3. **Schema implications.** A table in the domain it belongs to (`inventory.loan`), with `company_id`, `owner_id`, `deleted_at`, a state with a CHECK list and `[action-only]`, and `@action` functions `loan_issue` and `loan_return` with `[when state in (...)]`; a migration.
4. **Permissions.** Inventory users write; portal customers see their own loans through the `party` scope if the table has a `party_id`.
5. **Business constraints.** A loan cannot be returned twice (`loan_not_open`); issuing moves stock if the loan reserves it (inside a trust bracket calling the transfer actions).
6. **Steps.** The "Add a business entity" task prompt, then the extending guide: table, comments, search fields, actions, conventions, migration, contract, tests, docs.
7. **Validation.** SQL for every transition and refusal and for company isolation; HTTP for the resource and the actions; the contention sweep.
8. **Expected outcome.** A `loans` resource in the inventory domain with list, record, actions and a PDF if you add a document function; the screens render it from the contract.
9. **Operations.** Overdue loans: a scheduled job (`core.job`) that emits an event a workflow or a webhook picks up.

## Create a role-specific application

1. **Requirement.** Warehouse staff need a phone screen that only receives and ships, nothing else.
2. **Existing capabilities.** The REST API with a generated contract; a dedicated user and role; scoped keys (`inventory:write catalog:read`); `inventory.transfer_scan`; the storefront (`storefront/`) and the prompt builder's Flask phase as examples of a head with no rules of its own.
3. **Schema implications.** None: a role (`core.role`, `core.role_grant`) if the seeded `inventory_user` is too wide.
4. **Permissions.** The app signs in as its own user with a scoped key; people sign in to the app, not to SORlean, or the app exchanges each person's key for a session.
5. **Business constraints.** The app never computes stock or decides a state: it sends the scan or the validation and shows the database's answer, including the problem's `hint` next to the field it names.
6. **Steps.** Create the user, role and key; build the app on `/inventory/transfers` and the scan and validate actions; use `Prefer: dry-run` while developing.
7. **Validation.** The app's tests against a gateway on a scratch database; a refused validation showing the message.
8. **Expected outcome.** A small app that cannot exceed its key, and that keeps working when the schema gains rules.
9. **Operations.** Rotate the key with an expiry; watch 403s in the app's logs for permission drift.

## Integrate an external operational system

1. **Requirement.** Orders confirmed in SORlean must reach a carrier's system, and its delivery confirmations must come back.
2. **Existing capabilities.** Events (`sales.sales_order.confirmed`), webhooks (`POST /core/webhooks`, signed, retried, replayable), `GET /core/events` polling, idempotency keys, `examples/integration/client.py` and `receiver.py`, `inventory.transfer_validate`.
3. **Schema implications.** None for the outbound side. For the inbound side, a table recording what the carrier said (in your own schema) and an `@action` that applies it by calling the transfer actions.
4. **Permissions.** A dedicated user for the integration with `sales:read inventory:write`; the webhook's secret in the receiver's environment.
5. **Business constraints.** The receiver verifies the signature and ignores duplicates by event id; the inbound action is idempotent on the carrier's reference.
6. **Steps.** Register the webhook on the topic; run the receiver; when a confirmation arrives, call the action with an `Idempotency-Key`.
7. **Validation.** `tests/integration.py` as the model: a gateway, the worker, the receiver, a confirmed order, the delivery validated.
8. **Expected outcome.** Confirmations flow out within seconds; deliveries close themselves when the carrier reports.
9. **Operations.** `core.ops_status` shows failed deliveries; `core.webhook_replay` resends a range after an outage.

## Modify an existing business rule safely

1. **Requirement.** The credit limit check at order confirmation must ignore orders below 100.
2. **Existing capabilities.** `sales.order_confirm` and its `credit_limit` refusal; migrations checked against a fresh install; `tools/contract_check.py`; the SQL suites.
3. **Schema implications.** A new version of the function in the domain file and the same in a migration (`create or replace`), never an edit of a released migration.
4. **Permissions.** Unchanged; a change to who may confirm would be a grant change.
5. **Business constraints.** The refusal code stays `credit_limit`; the threshold is a company setting rather than a literal if it can differ per company.
6. **Steps.** The "Add a business rule" task prompt: a failing assertion first, the change where the rule lives, the migration, the full run.
7. **Validation.** SQL for both sides of the threshold and for the unchanged refusal; `tests/upgrade.py` proves an existing database arrives at the same schema; `contract_check` lists no break.
8. **Expected outcome.** Small orders confirm; the rule is still one function, still enforced for every caller.
9. **Operations.** Deploy the migration with a backup first (`SORLEAN_AUTO_MIGRATE=0` for a hands-on upgrade); the entry in [What's new](/docs/whats-new) tells users.

## Where the pieces are explained

- [Extending SORlean](/docs/extending): tables, actions, hooks, add-ons, custom fields, the contract, tests.
- [Workflows](/docs/workflows): steps, assignees, approvals, triggers.
- [Using the API](/docs/api) and [API compatibility and integrations](/docs/api-compatibility): filters, idempotency, webhooks, scoped keys.
- [AI agents on SORlean](/docs/agents): for the agent that will carry a recipe out.
