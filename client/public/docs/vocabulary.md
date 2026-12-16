# Vocabulary and naming conventions

LeanERP uses one plain-English vocabulary across the schema, the API and the client, and one naming grammar for every table, column, action and event.

## Why the words matter

The schema is the product, so its names are the interface. A person reading a table, an agent reading the OpenAPI contract and a developer writing SQL all meet the same words. LeanERP picks the word a business person would use, keeps it everywhere (table, REST path, event topic, client label) and never mixes in a second term for the same thing.

## Glossary

| Term | Meaning | Lives in |
|---|---|---|
| Party | Anyone the business deals with: a company or a person, customer, supplier, contact or extra address | `core.party` |
| Account holder | The top company of a party hierarchy; accounting is consolidated on it | `core.party.account_holder_id` |
| Company | A legal entity that keeps its own books in its own currency | `core.company` |
| User | Someone or something that signs in: internal, portal, public, agent or system | `core.app_user` |
| Role / role grant | A named bundle of rights; a grant gives a domain, a level and a scope | `core.role`, `core.role_grant` |
| Field permission | A restriction of one column of one entity for a role | `core.field_permission` |
| Unit | A unit of measure or packaging, convertible within the same root | `core.unit` |
| Region | A state, province or other country subdivision | `core.region` |
| Lookup | A small configurable value list (lost reasons, industries…) | `core.lookup` |
| Stage | A pipeline column for any staged entity (leads, tasks, applicants…) | `core.stage` |
| Tag | A free label on any row | `core.tag`, `core.tagging` |
| Custom field | A declared, typed key in a row's `extra` column | `core.custom_field` |
| Trash | Where deleted rows wait (`deleted_at` set) until restored or purged | any table with `deleted_at` |
| Event | An outbox row recording a business fact, with a topic | `core.event` |
| Hook | An in-database subscriber that runs when a topic is emitted | `core.hook` |
| Job | A scheduled SQL command | `core.job` |
| Message / follower | A comment or note on any row; a party subscribed to them | `comms.message`, `comms.follower` |
| Activity | A planned next action (to-do, call, meeting) on any row, for a user | `comms.activity` |
| Product / variant | What you sell or buy; a variant is the concrete stock-keeping unit | `catalog.product`, `catalog.variant` |
| Product option | An attribute value offered on a product, with its surcharge | `catalog.product_option` |
| Product unit | An extra unit or packaging a product is sold or bought in | `catalog.product_unit` |
| Price list / price rule | A set of pricing rules in one currency; one rule of it | `catalog.price_list`, `catalog.price_rule` |
| Lead | A sales lead or, once qualified, an opportunity | `crm.lead` |
| Sales order | A quotation and, once confirmed, an order | `sales.sales_order` |
| Quote template | A reusable quotation skeleton | `sales.quote_template` |
| Journal | A book in which entries are recorded and numbered (sales, purchases, bank, cash, miscellaneous) | `accounting.journal` |
| Journal entry | An accounting document: a free entry, an invoice, a bill, a credit note or a receipt | `accounting.journal_entry` |
| Journal line | One debit or credit on an account; on invoices, also the product lines | `accounting.journal_line` |
| Tax regime | The tax and account mapping for a class of parties (intra-EU B2B, export…) | `accounting.tax_regime` |
| Tax regime rule | One replacement in a tax regime: tax to tax, or account to account | `accounting.tax_regime_rule` |
| Party terms | A party's per-company accounts, payment terms, tax regime, price list and credit limit | `accounting.party_terms` |
| Matching rule | A bank reconciliation rule that proposes counterparts for statement lines | `accounting.matching_rule` |
| Analytic dimension / entry / rule | A dimension (projects, departments); an amount on an analytic account; a rule proposing a distribution | `accounting.analytic_dimension`, `analytic_entry`, `analytic_rule` |
| Transfer / transfer type | A receipt, delivery or internal transfer document; the kind of operation of a warehouse | `inventory.transfer`, `inventory.transfer_type` |
| Stock movement | One variant moving between two locations: the stock ledger | `inventory.movement`, `inventory.movement_line` |
| Stock level | The current quantity of a variant at a location, derived from stock movements | `inventory.stock_level` |
| Supply route / supply rule | A named chain of supply steps; one step of it (pull, push, buy, manufacture) | `inventory.supply_route`, `inventory.supply_rule` |
| Register | A point-of-sale till configuration: warehouse, price list, payment methods | `pos.register` |
| Session / sale | A cashier shift on a register; a POS ticket | `pos.session`, `pos.sale` |
| Mailing delivery | The per-recipient outcome of a mailing | `marketing.mailing_delivery` |
| Workflow / step | A definition of the steps a record goes through; one step of it | `core.workflow`, `core.workflow_step` |
| Run / step run / task | One execution on one record; the state of one step in it; the person's to-do | `core.workflow_run`, `core.workflow_step_run`, `core.workflow_task` |

## Tables and foreign keys

- **Tables** are singular English nouns, without repeating the schema: `sales.sales_order`, `pos.sale`, `inventory.transfer`. The REST path is the plural: `/sales/sales_orders`, `/pos/sales`, `/inventory/transfers`.
- **Foreign keys** are `<referenced table>_id`: `party_id`, `variant_id`, `journal_entry_id`, `tax_regime_id`, `price_list_id`, `unit_id`, `region_id`.
- **Role prefixes** distinguish several references to the same table: `invoice_party_id` and `shipping_party_id` on an order, `reversed_entry_id` on an entry, `returned_movement_id` on a stock movement, `base_price_list_id` on a price rule.
- **Polymorphic links** use the pair `entity` (as `schema.table`) and `entity_id`.

## Dates, times and quantities

- **Dates** end in `_on`: `invoiced_on`, `due_on`, `delivered_on`, `deadline_on`, `departed_on`.
- **Timestamps** end in `_at`: `created_at`, `ordered_at`, `promised_at`, `done_at`, `received_at`, `checked_in_at`.
- **Open-ended limits** end in `_until`: `valid_until`, `books_locked_until`, `sales_locked_until`, `tax_locked_until`.
- **Quantities** read `<qualifier>_qty`: `delivered_qty`, `invoiced_qty`, `received_qty`, `billed_qty`, `reserved_qty`, `counted_qty`, `demand_qty`, `done_qty`. The plain measure stays `quantity`.

## Money

| Level | Columns |
|---|---|
| Line | `unit_price`, `discount`, `net_amount`, `tax_amount`, `gross_amount` |
| Document | `net_total`, `tax_total`, `gross_total`, `balance_due` |
| Foreign-currency twin | `foreign_<name>`: `foreign_amount`, `foreign_balance_due` |

*Net* is before tax, *gross* is tax included, *balance due* is what remains unpaid. Taxes carry `tax_included`, `affects_later_taxes` and `affected_by_earlier_taxes`, and a `tax_point` of `invoice` or `payment`.

## Booleans

Flags start with a verb-like prefix: `is_stocked`, `is_customer`, `is_reconcilable`, `can_sell`, `can_purchase`, `can_expense`, `requires_vat_number`, `requires_signature`, `allows_negative`, `allows_timesheets`, `uses_leads`, `uses_opportunities`. A few read as a verb phrase (`applies_automatically`, `creates_lots`, `auto_assigns`), and plain adjectives already in use stay as they are (`active`, `trusted`, `flexible`).

## Functions, actions and events

- **Actions** are `<entity>_<verb>` in the entity's schema: `accounting.journal_entry_post`, `sales.order_confirm`, `inventory.transfer_validate`, `hr.expense_approve`, `core.workflow_step_complete`. Over HTTP: `POST /accounting/actions/journal_entry_post`.
- **Reactions to another domain** are `on_<event>`: the hooks `hr.on_journal_entry_paid` and `project.on_sale_confirmed`, and the trigger function `sales.on_stock_movement`.
- **Trigger functions** are `<entity>_<when>`: `accounting.journal_entry_before`, `accounting.journal_line_after`.
- **Event topics** are `schema.table.event`: `sales.sales_order.confirmed`, `accounting.journal_entry.paid`, `inventory.transfer.done`, `hr.expense.submitted`, `core.workflow.task.overdue`. `POST /core/actions/event_topics` lists them all.

## Enumeration values

Enumerations are `text` columns with a `CHECK` list, and their values are plain English with no source/target jargon:

- **Journal entry type:** `entry`, `customer_invoice`, `customer_credit_note`, `customer_receipt`, `vendor_bill`, `vendor_credit_note`, `vendor_receipt`.
- **Account type:** `receivable`, `payable`, `liquidity`, `current_asset`, `fixed_asset`, `prepaid_expense`, `current_liability`, `equity`, `current_year_result`, `income`, `other_income`, `expense`, `cost_of_sales`, `depreciation`, `memorandum`, among others.
- **Tax computation:** `percent`, `fixed`, `gross_percent`, `group`.
- **Supply method** of a stock movement: `from_stock`, `to_order`.
- **Location kind:** `group`, `internal`, `supplier`, `customer`, `inventory_loss`, `production`, `transit`.
- **Grant scope:** `all`, `own`, `party`.

Every enumeration appears in the OpenAPI contract as an `enum`, so clients and agents read the allowed values instead of guessing.
