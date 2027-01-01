# The business domains

SORlean covers the functional areas a business system is expected to handle, one PostgreSQL schema per domain, each with its tables, its actions and its main flow from start to finish.

Each section below names the key tables and the key actions. Actions are called over HTTP as `POST /{domain}/actions/{name}` (for example `POST /sales/actions/order_confirm`); `openapi/ACTIONS.md` lists every one. The browser client shows the same domains under *All resources* in the sidebar.

## Use only the domains you need

Every installation holds the whole schema, and each company uses part of it. A platform administrator switches off the domains the business has no use for. A domain that is off keeps its tables and its rows, and is closed to everyone, administrators and agents included: its entries leave the sidebar, its endpoints answer `403 domain_inactive`, its actions are refused with the same code, and the [MCP server](/docs/mcp)'s `domains` tool lists it as switched off. Switching it on again brings everything back as it was.

- **See them.** `GET /core/domains` lists each domain with what it covers, the domains it needs (`requires`) and whether it is on. In the browser client: **Domains** in the sidebar, for administrators.
- **Set the list in one call.** `POST /core/actions/domain_keep` with `{"codes": ["sales", "crm"]}` keeps those on, adds what they need (sales needs the catalogue and accounting) and the two every installation runs on (`core`, `comms`), and switches the rest off. Send it with `Prefer: dry-run` to read the result first.
- **One at a time.** `POST /core/actions/domain_activate` and `POST /core/actions/domain_deactivate`, with `{"domain_id": <id>}`. Switching a domain on switches on what it needs.
- **From the first start.** `SORLEAN_DOMAINS=sales,crm` sets the list when the first company is created ([Deploy on Railway](/docs/deploy)). An agent choosing for a new company reads what each domain covers in [`/capabilities.json`](/capabilities.json) (`schema.domains`).

The switch is refused, with a hint, for a domain every installation runs on (`domain_always_on`), for one an active domain needs (`domain_needed`) and for one in which people have entered records (`domain_holds_records`) until `hide_records` is `true`: the records stay in the database, hidden until the domain is on again. Only a platform administrator (a core administrator who works in every company) switches domains, because they are the same for every company of the installation.

What stays the same: the database keeps all its tables, so an [upgrade](/docs/upgrades) is unchanged. Rules that cross domains keep working for a domain that is on: confirming a sales order for a storable product still records its stock movement when inventory is off, ready for the day it is switched on. `/openapi.json` describes the whole of SORlean on every installation.

## Core and contacts

The kernel: who the business deals with, who signs in, and the platform features every other domain uses.

- **Key tables:** `core.party` (customers, suppliers, contacts and addresses, with `parent_id` for people and extra addresses), `core.company`, `core.app_user`, `core.role`, `core.role_grant`, `core.field_permission`, `core.unit`, `core.currency`, `core.currency_rate`, `core.country`, `core.region`, `core.custom_field`, `core.attachment`, `core.audit_log`, `core.event`, `core.job`, `core.work_calendar`.
- **Key actions:** `core.company_open` (a new legal entity), `core.search` (search every searchable entity at once), `core.record_restore` (out of the trash), `core.custom_field_promote` (turn a custom field into a real column), `core.set_rates`, `core.format_address`, `core.api_key_create`.

A party's company is its *account holder*: invoices for a contact person are booked on the company they belong to. VAT numbers are normalised and checked when saved.

## Communication

Messages, followers, activities, message templates, channels, a calendar and ratings, attached to any record through `(entity, entity_id)`.

- **Key tables:** `comms.message`, `comms.follower`, `comms.activity`, `comms.activity_type`, `comms.template`, `comms.calendar_event`, `comms.channel`.
- **Key actions:** `comms.post_message`, `comms.schedule_activity`, `comms.activity_done`, `comms.activity_cancel`, `comms.send_template`.

A note on a record is exactly as private as the record. The one exception is an activity, which its owner always sees, so a task can go to someone the record is hidden from.

## Catalog

Products, their variants and options, units and packaging, price lists and supplier prices.

- **Key tables:** `catalog.product`, `catalog.variant` (the concrete stock-keeping unit that order lines and stock movements reference), `catalog.attribute`, `catalog.product_option`, `catalog.product_unit`, `catalog.category`, `catalog.price_list`, `catalog.price_rule`, `catalog.supplier_price`, `catalog.combo`.
- **Key actions:** `catalog.generate_variants`, `catalog.price` (the unit price of a variant for a quantity under a price list on a date).

## CRM

Sales teams and the pipeline, from an unqualified lead to a won opportunity.

- **Key tables:** `crm.lead`, `crm.team`, `crm.team_member`; stages are `core.stage` rows scoped to `crm.lead`.
- **Key actions:** `crm.lead_convert`, `crm.lead_won`, `crm.lead_lost`, `crm.lead_reopen`, `crm.assign_leads` (least-loaded first, within each member's capacity).

Confirming a sales order linked to an opportunity marks the opportunity won.

## Sales

Quotations, sales orders, invoicing from orders, loyalty programmes, coupons and gift cards.

- **Key tables:** `sales.sales_order`, `sales.sales_order_line`, `sales.quote_template`, `sales.loyalty_program`, `sales.loyalty_card`, `sales.loyalty_reward`.
- **Key actions:** `sales.order_send`, `sales.order_confirm` (checks credit limit and signature, creates and reserves the delivery), `sales.order_create_invoice` (everything invoiceable, by ordered or delivered quantities, with down payments deducted), `sales.order_cancel`, `sales.order_set_locked` (confirming locks an order; unlocking needs sales admin rights), `sales.order_set_delivery`, `sales.apply_code`.

A confirmed sales order is what the customer agreed to: its lines keep their products, quantities and prices; cancel it and confirm a corrected one to change them.

An order's `state` is action-only, and `delivered_qty`, `invoiced_qty`, the totals and the invoicing and delivery statuses are kept up to date by the database.

## Purchasing

Requests for quotation, purchase orders, vendor bills from orders, and purchase agreements.

- **Key tables:** `purchasing.purchase_order`, `purchasing.purchase_order_line`, `purchasing.agreement`.
- **Key actions:** `purchasing.order_confirm` (creates the incoming receipt and locks the order), `purchasing.order_create_bill` (the vendor bill for everything billable), `purchasing.order_cancel`, `purchasing.order_set_locked` (unlocking needs purchasing admin rights).

A confirmed order is what the vendor agreed to: its lines keep their products, quantities and prices (cancel it and confirm a corrected one to change them), and only who confirmed it and when are recorded, by the confirmation itself.

## Inventory

Warehouses, locations, transfers, the stock ledger, lots, supply routes, reorder rules, carriers and landed costs.

The **Inventory** screen gathers the day's work: open receipts, deliveries and transfers (each with a scan box), stock per product and warehouse with what is short, out or low (`inventory.stock_status`), and stock counts. See [Barcodes and scanning](/docs/barcodes).

- **Key tables:** `inventory.warehouse`, `inventory.location`, `inventory.transfer`, `inventory.transfer_type`, `inventory.movement` (the stock ledger), `inventory.movement_line`, `inventory.stock_level` (derived: its quantities change only with stock movements, and only its count is entered by hand), `inventory.lot`, `inventory.supply_route`, `inventory.supply_rule`, `inventory.reorder_rule`, `inventory.carrier`, `inventory.landed_cost`.
- **Key actions:** `inventory.transfer_confirm` (reserve stock), `inventory.transfer_validate` (execute it; leftovers go to a backorder), `inventory.transfer_return`, `inventory.transfer_cancel`, `inventory.adjust` (set a counted quantity), `inventory.scrap`, `inventory.available`, `inventory.replenish` (run the min/max rules), `inventory.landed_cost_validate`.

Quantities only change by moving stock between locations, so every change has a stock movement behind it.

## Manufacturing

Bills of materials, production orders and work orders, repairs, equipment and maintenance.

- **Key tables:** `mfg.bom`, `mfg.bom_line`, `mfg.bom_operation`, `mfg.production_order`, `mfg.work_order`, `mfg.work_center`, `mfg.repair_order`, `mfg.equipment`, `mfg.maintenance_request`; the plant floor: `mfg.plant`, `mfg.production_line`, `mfg.shift`, `mfg.downtime_reason`, `mfg.time_log`, `mfg.output_log`, with the views `mfg.floor_status` and `mfg.oee_daily`. See [Manufacturing and the plant floor](/docs/manufacturing).
- **Key actions:** `mfg.production_confirm` (reserves components, creates work orders), `mfg.production_done` (consumes components, receives the product at actual cost), `mfg.work_order_start`, `mfg.work_order_stop`, `mfg.work_order_output` (good units and scrap), `mfg.downtime_start` and `mfg.downtime_end` (a station stops and runs again), `mfg.maintenance_request_from_downtime`, `mfg.oee`, `mfg.shift_at`, `mfg.repair_set_state`, `mfg.unbuild`, `mfg.bom_cost`, `mfg.explode`.

## Accounting

The ledger, invoices and bills, taxes and tax regimes, payments, bank reconciliation, analytics and reports.

- **Key tables:** `accounting.account`, `accounting.journal`, `accounting.journal_entry` (free entries, customer invoices and credit notes, vendor bills and credit notes, receipts), `accounting.journal_line`, `accounting.tax`, `accounting.tax_regime`, `accounting.tax_regime_rule`, `accounting.payment`, `accounting.bank_statement_line`, `accounting.matching_rule`, `accounting.analytic_account`, `accounting.analytic_entry`, `accounting.report_line`.
- **Key actions:** `accounting.journal_entry_post`, `accounting.journal_entry_reverse` (a credit note or refund), `accounting.journal_entry_reset_to_draft`, `accounting.register_payment`, `accounting.reconcile`, `accounting.statement_line_reconcile`, `accounting.revalue_open_items`, `accounting.load_pack`, and the read-only `accounting.trial_balance`, `accounting.aged_balance`, `accounting.financial_report`, `accounting.compute_taxes`, `accounting.detect_tax_regime`.

On an invoice you write only the product lines: tax lines, the receivable or payable line and every total are derived. Countries, VAT and currencies are covered in [Countries, taxes and currencies](/docs/localisation).

## HR

Employees and contracts, skills, attendance, time off, expenses, recruitment, fleet and lunch.

- **Key tables:** `hr.employee` (the directory part), `hr.employee_private` (confidential details), `hr.department`, `hr.contract`, `hr.attendance`, `hr.leave`, `hr.leave_allocation`, `hr.expense`, `hr.applicant`, `hr.vehicle`.
- **Key actions:** `hr.expense_submit`, `hr.expense_approve`, `hr.expense_refuse`, `hr.expense_post` (a bill payable to the employee), `hr.leave_approve`, `hr.leave_refuse`, `hr.leave_allocation_approve`, `hr.attendance_toggle`, `hr.applicant_hire`, `hr.applicant_refuse`, `hr.employee_depart`.

Contracts, expenses, leave, attendance and applicants are private tables: by default people see only their own, and only within the request's companies.

Time off and expenses are decided by the employee's manager or designated approver, or by an HR officer; nobody approves their own. From submission on, an expense keeps its amount, employee and booking. A time-off allocation an HR officer enters for someone else counts at once; any other allocation (an employee asking for days, an HR officer for themself) is a request another HR officer approves with `hr.leave_allocation_approve`, and an approved allocation is changed by HR officers only. Overtime on an attendance is approved or refused by the employee's manager or an HR officer with `hr.attendance_overtime_approve`.

## Projects

Projects, milestones, tasks with dependencies, and timesheets.

- **Key tables:** `project.project`, `project.milestone`, `project.task`, `project.task_dependency`, `project.status_update`.
- **Key actions:** `project.log_time`, `project.milestone_reach` (with milestone billing, delivers its share of the linked order), `project.project_copy`.

Confirming a sales order with service products set to create work opens the project or tasks for it.

## Point of sale

Registers, cashier sessions, tickets, payments and restaurant floors.

- **Key tables:** `pos.register`, `pos.session`, `pos.sale`, `pos.sale_line`, `pos.payment`, `pos.payment_method`, `pos.floor`, `pos.dining_table`.
- **Key actions:** `pos.session_open`, `pos.till_catalog`, `pos.price_preview`, `pos.sale_cancel`, `pos.sale_pay`, `pos.sale_sync` (push a whole ticket from an offline till; syncing it twice is harmless), `pos.sale_refund`, `pos.session_close` (posts one summarised journal entry and any cash difference).

The **Point of sale** screen and the till are described in [The point of sale](/docs/point-of-sale).

## Marketing

Campaigns, mailing lists and mailings, tracked links, events with tickets, booths and registrations.

- **Key tables:** `marketing.campaign`, `marketing.mailing_list`, `marketing.mailing`, `marketing.mailing_delivery`, `marketing.link`, `marketing.event`, `marketing.event_ticket`, `marketing.event_registration`, `marketing.event_reminder_sent`.
- **Key actions:** `marketing.mailing_send` (with an A/B subject test when `ab_test` is set), `marketing.mailing_send_winner`, `marketing.mailing_test` (a proof to one address), `marketing.subscribe`, `marketing.unsubscribe`, `marketing.track_click`, `marketing.registration_check_in`, `marketing.registration_set_state`, `marketing.seats_available`, `marketing.event_remind`.

Selling an event ticket on a sales order registers the attendees when the order is confirmed. An A/B mailing sends the two subjects to a sample, waits in `ab_testing`, and `mailing_send_winner` mails everyone else with the better opener. Each event carries its reminder plan (`reminders`), and a daily job sends each one once per registration; registration answers unpivot through `marketing.registration_answer`.

## Website

Sites, pages, the shop, blog, forum, e-learning, surveys and gamification. The schema stores the content; rendering pages is a head's job — and `web.live_page` is exactly what that head renders.

- **Key tables:** `web.site`, `web.page` (the draft) and `web.page_version` (the frozen history), `web.menu`, `web.visitor` and `web.page_view`, `web.shop_category`, `web.blog_post`, `web.forum_post`, `web.course`, `web.enrollment`, `web.survey`, `web.survey_response`.
- **Key actions:** `web.page_publish` / `web.page_unpublish` / `web.page_restore`, `web.visit` (the tracking write path), `web.cart_add`, `web.cart_checkout`, `web.cart_remind`, `web.course_enroll`, `web.content_complete`, `web.forum_vote`, `web.forum_accept_answer`, `web.forum_post_moderate`, `web.survey_submit`.

Pages work the headless-CMS way: editors change the draft while visitors keep seeing the version last published; publishing freezes a new version (optionally at a scheduled time), and any version restores into the draft. A web cart is a draft sales order; `web.cart_checkout` turns the anonymous shopper into a real customer (find-or-create by e-mail, reprice), a completed online payment confirms the order, and identified carts left idle get one reminder e-mail. Forum posting and moderation enforce the forum''s karma rules.

## How the domains connect

The main flow runs from quotation to payment, each step one action, each hand-over done by the database in the same transaction:

1. **Quote.** A salesperson creates a `sales.sales_order` in draft and sends it (`sales.order_send`).
2. **Order.** `sales.order_confirm` turns it into an order, creates the delivery `inventory.transfer` and reserves stock. The event `sales.sales_order.confirmed` lets projects create tasks and marketing register attendees.
3. **Delivery.** `inventory.transfer_validate` moves the stock; the order's `delivered_qty` follows.
4. **Invoice.** `sales.order_create_invoice` creates a `customer_invoice` journal entry; `accounting.journal_entry_post` numbers it and books the receivable.
5. **Payment.** `accounting.register_payment` posts the payment and reconciles it with the invoice, whose `payment_status` becomes `paid` and which emits `accounting.journal_entry.paid`.

Purchasing mirrors it: `purchasing.order_confirm` creates the receipt, validating the receipt brings stock in, `purchasing.order_create_bill` creates the `vendor_bill`. Expenses go submit, approve, post as a bill to the employee, and are marked paid by a hook when that bill is paid. Workflows can wrap any of these flows with approvals and tasks: see [Workflows](/docs/workflows), and [API recipes](/docs/api-recipes) for the calls in order.
