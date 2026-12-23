# SORlean actions

Every business operation of the API: `POST /{domain}/actions/{name}`. Generated from the `@action` SQL functions. *(read)* = changes nothing.

## core

Kernel: parties, companies, users and roles, reference data, attachments, events, settings.

- `core_api_key_create` — Create an API key for a user (yourself, or, if you are an administrator, a user of one of your companies)
- `core_attachments_reorder` — Put the files of one record's slot in a new order
- `core_check_invariants` *(read)* — Check the invariants no business state may break
- `core_company_open` — Create a company (legal entity) in a country
- `core_custom_field_promote` — Turn a custom field into a real column of its table
- `core_event_topics` *(read)* — Every business event topic the system emits (sales.sales_order.confirmed, accounting.journal_entry.paid,…
- `core_format_address` *(read)* — Postal address of a party laid out in the format of its country (one line per row, empty lines removed)
- `core_notification_mute` — Stop (or, with p_muted false, resume) notifications of one event topic or pattern for yourself only
- `core_notifications_since` *(read)* — Read-only
- `core_ops_status` *(read)* — What an operator needs to know, for the companies of the request
- `core_party_bank_account_trust` — Confirm a bank account after checking it with its owner
- `core_party_vat_lookup` *(read)* — The VAT number of a party split for a VIES query ({party_id, vat, country_code, number}), after checking…
- `core_party_vat_verify` — Record the outcome of a VIES check of a party's VAT number
- `core_record_restore` — Take a row out of the trash
- `core_search` *(read)* — Search every searchable entity at once (parties, products, leads, orders, invoices, tasks, employees ...)…
- `core_set_rates` — Store exchange rates valid from a date
- `core_user_invite` — Invite someone (administrators)
- `core_user_set_active` — Deactivate or reactivate a user (administrators, for users of their own companies)
- `core_user_set_principal` — Set the person who answers for an agent (administrators, for users of their own companies)
- `core_user_set_roles` — Set a user's roles (administrators, for users of their own companies)
- `core_webhook_delivery_retry` — Try one delivery again now, from its first attempt
- `core_webhook_replay` — Send events to a webhook again
- `core_workflow_check` — Check now
- `core_workflow_new_version` — Create the next version of a workflow (a copy of the definition and its steps, editable) and deactivate…
- `core_workflow_retry` — Retry a failed step of a run in attention
- `core_workflow_run_action` — Run the action of an action step with your own rights, using the step's parameter mapping completed by…
- `core_workflow_run_cancel` — Cancel a running workflow run with a reason; its open tasks are cancelled
- `core_workflow_start` — Start a workflow by hand on one record (the workflow must allow manual start and have no active run on the…
- `core_workflow_step_complete` — Complete the active step of a run

## comms

Messages, followers, activities, templates, channels, calendar, ratings — for any record.

- `comms_activity_cancel` — Cancel a planned activity (it will not be done), optionally with a reason
- `comms_activity_done` — Mark an activity as done, log it on the thread and schedule the chained next activity if the type defines one
- `comms_delivery_retry` — Queue failed e-mails again, or e-mails stuck in sending after a worker stopped
- `comms_post_message` — Post a message on the thread of any row and notify its followers
- `comms_schedule_activity` — Plan a follow-up (call, meeting, to-do ...) on any row for a user
- `comms_send_template` — Render a message template for one row and queue it to the given parties (default

## catalog

Products, variants, attributes, price lists, vendor prices.

- `catalog_find_code` *(read)* — Read-only
- `catalog_generate_variants` — Create the missing variants for every combination of the product's attribute values (attributes with…
- `catalog_price` *(read)* — Unit sales price of a variant for a quantity under a price list on a date, in the price list's currency…
- `catalog_product_assign_barcodes` — Give the variants of these products that have no barcode an in-store EAN-13 (prefix 20, reserved by GS1…
- `catalog_product_labels` *(read)* — Read-only

## crm

Sales teams, leads and opportunities.

- `crm_assign_leads` — Distribute the unassigned open leads of the request's companies to team members, least-loaded first,…
- `crm_lead_convert` — Qualify a lead into an opportunity
- `crm_lead_lost` — Mark an open lead/opportunity as lost with a reason code (core.lookup scope crm.lost_reason) and archive it
- `crm_lead_reopen` — Restore a won or lost lead to the open pipeline
- `crm_lead_won` — Mark an open opportunity as won (probability 100, moved to the won stage)

## sales

Quotations, sales orders, invoicing from orders, loyalty and coupons.

- `sales_apply_code` — Apply a promo code, coupon, loyalty card or gift card to a quotation
- `sales_order_cancel` — Cancel a quotation or order
- `sales_order_confirm` — Confirm a quotation into a sales order
- `sales_order_create_invoice` — Create a customer invoice for everything currently invoiceable on a confirmed order (ordered or delivered…
- `sales_order_reset_to_draft` — Turn a cancelled or sent quotation back into a draft
- `sales_order_send` — Mark a quotation as sent and e-mail it to the customer using a message template (if the template exists)
- `sales_order_set_delivery` — Choose the shipping method of an order
- `sales_order_set_locked` — Lock a confirmed order against changes, or unlock it (sales admin rights) to edit its header and line details

## accounting

Journal entries, invoices and bills, taxes, payments, bank reconciliation, analytics, reports.

- `accounting_aged_balance` *(read)* — Aged receivable (p_kind receivable) or payable balance per party in 30-day buckets by due date
- `accounting_allocation_rule_run` — Run an allocation rule for a period
- `accounting_allocation_run_cancel` — Cancel an allocation run
- `accounting_asset_confirm` — Start depreciating a draft asset
- `accounting_asset_dispose` — Dispose of or sell a running (or paused) asset on a date
- `accounting_asset_from_bill_line` — Create a draft asset from a product line of a posted vendor bill
- `accounting_asset_pause` — Stop depreciating an asset (out of use, under repair) after a date
- `accounting_asset_post_depreciation` — Post every depreciation line of the company's running assets dated on or before p_up_to (each line once
- `accounting_asset_register` *(read)* — Fixed-asset register at a date
- `accounting_asset_resume` — Start depreciating a paused asset again from a date, over the useful life it had left when it was paused…
- `accounting_asset_revalue` — Bring an asset to a new net book value on a date
- `accounting_asset_sell` — Sell a running (or paused) asset on a customer invoice
- `accounting_asset_split` — Split part of an asset off as a new asset on a date (one of several machines bought together, sold or…
- `accounting_bad_debt_assessment` *(read)* — The doubtful receivables at a date
- `accounting_bad_debt_provision` — Bring the provision for doubtful receivables to what accounting.bad_debt_assessment calls for at p_as_of
- `accounting_bad_debt_write_off` — Write off what is left to pay on a posted customer invoice that will not be paid
- `accounting_bank_auto_reconcile` — Reconcile every unreconciled statement line of a bank journal whose best suggestion scores at least…
- `accounting_bank_feed_activate` — Record the consent given at the bank
- `accounting_bank_feed_consent_request` — Start the bank's consent for a feed
- `accounting_bank_feed_create` — Create a bank feed for a bank journal (state pending)
- `accounting_bank_feed_record_error` — Record that the provider refused or failed a request for a feed
- `accounting_bank_feed_record_sync` — Import transactions fetched from the bank (the json statement format
- `accounting_bank_feed_revoke` — Stop a bank feed for good
- `accounting_bank_feed_select_account` — Choose which account of the consent a feed fetches (a uid from the feed's accounts), when the consent…
- `accounting_bank_feed_sync_request` *(read)* — What to fetch for a feed
- `accounting_bank_line_unreconcile` — Undo the reconciliation of a bank statement line
- `accounting_bank_match_suggestions` *(read)* — Ranked ways to reconcile a bank statement line, best first, each with a score from 0 to 100 and the…
- `accounting_bank_statement_confirm` — Confirm a bank statement
- `accounting_bank_statement_import` — Import a bank statement file into a bank journal
- `accounting_bic_check` *(read)* — Check the format of a BIC (ISO 9362)
- `accounting_book_close_year` — Close a fiscal year in an adjustment book
- `accounting_budget_approve` — Approve a draft budget
- `accounting_budget_compare` *(read)* — Two budget versions (or a budget and its forecast) line by line
- `accounting_budget_copy` — Copy a budget, with its lines, as the next version of its family (draft, based_on_id pointing to it)
- `accounting_budget_forecast` — A forecast from a budget at a date
- `accounting_budget_reset_to_draft` — Put an approved budget back to draft so its lines can be revised
- `accounting_budget_vs_actual` *(read)* — Budget against actuals
- `accounting_cash_flow_statement` *(read)* — Cash flow statement of a period, indirect method
- `accounting_compute_taxes` *(read)* — Compute taxes for a unit price and quantity
- `accounting_consolidated_trial_balance` *(read)* — Consolidated trial balance of a parent company and its group (core.company.parent_id, any depth) in one…
- `accounting_deferral_from_line` — Defer a posted expense line (prepaid expense) or income line (deferred revenue)
- `accounting_deferral_post` — Post every deferral recognition line of the company dated on or before p_up_to (each once; a line in a…
- `accounting_detect_tax_regime` *(read)* — Tax regime that applies to a party for a company
- `accounting_dunning_pause` — Pause payment reminders for a customer (its account holder) in the active company until a date included, e.g
- `accounting_dunning_run` — Dunning run for a company as of a date
- `accounting_einvoice_cii` *(read)* — UN/CEFACT Cross Industry Invoice XML (the Factur-X / ZUGFeRD EN 16931 profile) of a posted customer…
- `accounting_einvoice_queue` — Queue a posted customer invoice or credit note for electronic delivery
- `accounting_einvoice_ubl` *(read)* — Peppol BIS Billing 3.0 e-invoice (UBL 2.1 Invoice, or CreditNote for a credit note) of a posted customer…
- `accounting_fec_checks` *(read)* — What a tax auditor's tool would flag in the French audit file (FEC) of a period
- `accounting_fec_export` *(read)* — The French audit file (FEC) of a period, usually a fiscal year
- `accounting_fec_lines` *(read)* — The lines of the French audit file (FEC) for a period
- `accounting_financial_report` *(read)* — Evaluate a configured financial statement (balance_sheet, profit_loss, tax_return ...) for a period
- `accounting_fiscal_year_close` — Close a fiscal year
- `accounting_fiscal_year_ensure` — Return the fiscal year containing a date, creating it from the company's fiscal year end…
- `accounting_fiscal_year_prepare_close` — Mark a fiscal year as being closed (year-end adjustments in progress) and return the checklist
- `accounting_fiscal_year_reopen` — Reopen a closed fiscal year (administrators; refused while a later year is closed)
- `accounting_general_ledger` *(read)* — General ledger
- `accounting_iban_check` *(read)* — Check an IBAN (ISO 13616)
- `accounting_integrity_check` *(read)* — Verify the hash chain of a journal
- `accounting_intercompany_check` *(read)* — Intercompany balances of a parent company's group at a date
- `accounting_journal_entry_approve` — Approve a draft vendor bill for posting (needed above the company's bill_approval_threshold)
- `accounting_journal_entry_blockers` *(read)* — Why draft entries, invoices or bills cannot be posted yet, each with the field to fix and how
- `accounting_journal_entry_cancel` — Cancel a draft entry (it keeps its number if it had one)
- `accounting_journal_entry_post` — Validate and post a draft journal entry, invoice or bill
- `accounting_journal_entry_reset_to_draft` — Put a posted or cancelled entry back to draft so it can be corrected
- `accounting_journal_entry_reverse` — Create the reversing entry of a posted entry — a credit note for an invoice, a refund for a bill
- `accounting_lease_confirm` — Start a draft lease
- `accounting_lease_post` — Post every lease month of the company dated on or before p_up_to
- `accounting_load_pack` — Install a localisation pack on a company
- `accounting_matching_rule_apply` — Reconcile a bank statement line with a matching rule
- `accounting_ogm_valid` *(read)* — Check a Belgian structured communication (OGM, +++ddd/dddd/ddddd+++)
- `accounting_oss_enable` — Set a company up for the EU One-Stop Shop
- `accounting_oss_return` *(read)* — One-Stop Shop return of a quarter
- `accounting_oss_threshold` *(read)* — Where a company stands against the EUR 10,000 EU-wide threshold for distance sales to consumers
- `accounting_partner_ledger` *(read)* — Customer (p_kind receivable) or vendor (payable) statement
- `accounting_payment_batch_cancel` — Cancel a draft or exported batch; its payments are released and can be put in another batch
- `accounting_payment_batch_done` — Confirm that the bank executed the batch
- `accounting_payment_batch_export` — Produce the SEPA XML file of a batch (pain.001.001.09 credit transfer or pain.008.001.08 direct debit),…
- `accounting_payment_batch_generate` — Group EUR payments not yet batched into a SEPA batch on a bank journal
- `accounting_payment_batch_mark_sent` — Record that the exported file was uploaded to the bank
- `accounting_payment_post` — Post a draft payment
- `accounting_payroll_cancel` — Cancel a payroll run (a posted one is reversed), so the corrected run can be imported again
- `accounting_payroll_import` — Import a payroll provider's run for a period
- `accounting_payroll_post` — Post a payroll run as one entry, dated the run's date (or the first open day), in totals so that no…
- `accounting_provision_adjust` — Bring a provision to a new best estimate at a closing
- `accounting_provision_recognise` — Recognise a provision at its best estimate
- `accounting_provision_register` *(read)* — The provisions of a period, as the notes to the accounts show them
- `accounting_provision_use` — Use a provision for the obligation it was made for
- `accounting_reconcile` — Match open debit and credit journal lines of one account (oldest first), e.g
- `accounting_recurring_entry_generate` — Make the copies of a recurring entry due up to p_up_to (default today), catching up any missed ones
- `accounting_register_payment` — Pay one or more posted invoices/bills of the same party through a bank or cash journal
- `accounting_revalue_open_items` — Period-end currency revaluation
- `accounting_rf_valid` *(read)* — Check an ISO 11649 creditor reference (RF + 2 check digits + up to 21 letters or digits)
- `accounting_sepa_creditor_id_check` *(read)* — Check a SEPA creditor identifier (e.g
- `accounting_sepa_mandate_revoke` — Revoke a direct debit mandate (the customer withdrew it)
- `accounting_statement` *(read)* — Balance sheet (p_report balance_sheet, cumulative to p_to; the unclosed result of the year sits in equity)…
- `accounting_statement_line_reconcile` — Reconcile a bank statement line
- `accounting_stock_valuation_check` *(read)* — Stock valuation against the ledger (perpetual valuation), per stock account at a date (default
- `accounting_transaction_done` — Confirm an online payment transaction (called from the provider webhook)
- `accounting_trial_balance` *(read)* — Trial balance
- `accounting_unreconcile` — Undo every reconciliation involving the given journal lines, reversing any exchange-difference and…
- `accounting_vat_filing_mark_accepted` — Record that the tax authority accepted a submitted VAT return (optionally with its final reference)
- `accounting_vat_filing_mark_submitted` — Record that a prepared VAT return was filed with the tax authority, with its receipt reference
- `accounting_vat_filing_prepare` — Prepare the VAT return of a period
- `accounting_vat_prorata_adjust` — Apply the pro rata of deduction to a period
- `accounting_vat_return` *(read)* — The periodic VAT return of a company for a period, laid out as its country's official form (BE grids, FR…
- `accounting_vat_return_file` *(read)* — The file to transmit for a prepared VAT return, from its frozen amounts
- `accounting_withholding_report` *(read)* — Tax withheld in a period, per party and withholding tax

## inventory

Warehouses, locations, transfers, stock movements, stock levels, lots, supply routes, carriers.

- `inventory_adjust` — Set the counted on-hand quantity of a variant at an internal location (optionally one lot)
- `inventory_apply_count` — Apply the counted quantities of a location and the locations inside it
- `inventory_available` *(read)* — Stock position of a variant (optionally within a location subtree or for one lot)
- `inventory_carrier_price` *(read)* — Shipping price of a carrier for a shipment (weight, volume, order total, quantity)
- `inventory_clear_count` — Throw away the counted quantities of a location (and the locations inside it) without changing stock, to…
- `inventory_count_scan` — Count stock by scanning
- `inventory_landed_cost_validate` — Allocate the landed-cost lines over the done stock movements of the listed transfers (by value, quantity,…
- `inventory_replenish` — Run the min/max reorder rules of the request's companies (or of p_company_id)
- `inventory_scrap` — Scrap a quantity of a variant from a location (damaged, expired)
- `inventory_transfer_cancel` — Cancel a transfer that is not done and release its reservations
- `inventory_transfer_confirm` — Confirm a transfer and try to reserve stock for it ("check availability"; safe to call again)
- `inventory_transfer_return` — Create the reverse transfer of a done transfer (customer return or return to vendor)
- `inventory_transfer_scan` — Scan a product (barcode, SKU or lot) on a receipt, delivery or internal transfer
- `inventory_transfer_validate` — Execute a transfer

## purchasing

Requests for quotation, purchase orders, vendor bills, agreements.

- `purchasing_order_cancel` — Cancel an RFQ or purchase order and its pending receipt
- `purchasing_order_confirm` — Confirm an RFQ into a purchase order, lock it and create the incoming receipt for its goods
- `purchasing_order_create_bill` — Create the vendor bill for everything currently billable on a confirmed purchase order (received or…
- `purchasing_order_set_locked` — Lock a confirmed purchase order against changes, or unlock it (purchasing admin rights) to edit its header…

## mfg

Bills of materials, production orders, work orders, repair, maintenance.

- `mfg_bom_cost` *(read)* — Standard unit cost of a BoM
- `mfg_downtime_end` — The work centre runs again
- `mfg_downtime_start` — Report that a work centre has stopped
- `mfg_explode` *(read)* — Components needed to produce a quantity with a BoM, with kit sub-assemblies expanded
- `mfg_maintenance_request_from_downtime` — Raise a corrective maintenance request from a downtime log (the breakdown's equipment and station, top…
- `mfg_oee` *(read)* — Read-only
- `mfg_production_availability` *(read)* — Component availability of a production order
- `mfg_production_cancel` — Cancel a production order that is not done, releasing component reservations
- `mfg_production_confirm` — Confirm a draft production order
- `mfg_production_done` — Complete a production order
- `mfg_repair_set_state` — Advance a repair order
- `mfg_shift_at` *(read)* — Read-only
- `mfg_unbuild` — Disassemble a quantity of a manufactured product back into its components at a location
- `mfg_work_order_output` — Report output at an operation
- `mfg_work_order_start` — Start (or resume) working on a work order
- `mfg_work_order_stop` — Pause the current user's work on a work order, or finish the work order (p_finish) which makes the next…

## hr

Employees, contracts, skills, attendance, time off, expenses, recruitment, fleet, lunch.

- `hr_applicant_hire` — Hire an applicant
- `hr_applicant_refuse` — Refuse an applicant with a reason code (core.lookup scope hr.refuse_reason), optionally e-mailing a template
- `hr_attendance_overtime_approve` — Approve the overtime of an attendance, or refuse it with p_approve = false (the employee's manager or an…
- `hr_attendance_toggle` — Clock in if the employee is out, clock out if in (default
- `hr_employee_depart` — Register an employee's departure
- `hr_expense_approve` — Approve a submitted expense (the employee's manager or designated approver, or an HR officer; never one's own)
- `hr_expense_post` — Post an approved expense to accounting as a bill payable to the employee (taxes backed out of the…
- `hr_expense_refuse` — Refuse a submitted or approved expense with a reason
- `hr_expense_submit` — Submit a draft expense to the approver
- `hr_leave_allocation_approve` — Approve a requested time-off allocation (HR officers, never for themselves), or refuse it with p_approve =…
- `hr_leave_approve` — Approve a time-off request (the employee's manager or designated approver, or an HR officer; never one's own)
- `hr_leave_refuse` — Refuse a time-off request (the employee's manager or designated approver, or an HR officer), or with…

## project

Projects, tasks, milestones, timesheets.

- `project_log_time` — Log hours on a task for an employee (default
- `project_milestone_reach` — Mark a milestone as reached; with milestone billing this delivers its percentage of the linked sales order…
- `project_project_copy` — Create a project from a template (or any project)

## pos

Point of sale: registers, sessions, tickets, payments, restaurant floors.

- `pos_price_preview` *(read)* — Read-only
- `pos_product_set_till` — Put products on the till or take them off (p_available), and/or set their POS categories (p_category_ids…
- `pos_sale_cancel` — Cancel an unpaid (draft) ticket, e.g
- `pos_sale_pay` — Pay a POS ticket
- `pos_sale_refund` — Create a draft refund ticket for a paid ticket (what is left to refund of all lines, or p_quantities =…
- `pos_sale_sync` — Push a complete ticket from an (offline) POS client in one call
- `pos_session_close` — Close a POS session
- `pos_session_open` — Open a session on a register with the counted opening cash (returns the already-open session if there is one)
- `pos_till_catalog` *(read)* — Read-only

## web

Websites, pages, e-commerce, blog, forum, e-learning, surveys, gamification.

- `web_blog_feed` *(read)* — The latest published blog posts of a site (title, teaser, author, date)
- `web_blog_post_view` *(read)* — One published blog post of a site, or null
- `web_cart_add` — Add a quantity of a published variant to the shopper's cart on a site (negative quantity removes)
- `web_cart_checkout` — Identify the customer of a shopping cart before payment
- `web_cart_pay` — Pay the visitor's checked-out cart with an online payment provider
- `web_cart_remind` — Queue one reminder e-mail for each identified cart that has been idle for p_idle (default 4 hours) (never…
- `web_cart_set_quantity` — Set the quantity of one line of the visitor's own cart (0 removes it)
- `web_cart_view` *(read)* — The open cart of the visitor holding this token
- `web_contact_submit` — The public contact form
- `web_content_complete` — Mark a lesson as completed for a learner
- `web_course_enroll` — Enroll a party (default
- `web_forum_accept_answer` — Mark an answer as the accepted one (question author or moderator); rewards the answer's author with karma
- `web_forum_post_moderate` — Close, flag, mark offensive or reopen a forum post
- `web_forum_vote` — Vote on a forum post as the current user
- `web_jobs_list` *(read)* — The open, published positions of the site's company
- `web_order_view` *(read)* — The status page of an online order, by its access token (the link in the confirmation)
- `web_page_publish` — Publish the page's current draft
- `web_page_render` *(read)* — The live (published, frozen, schedule-honoured) public page at this URL, or null
- `web_page_restore` — Copy a frozen version back into the page's draft (the published version is untouched until the next publish)
- `web_page_unpublish` — Take a page offline
- `web_shop_catalog` *(read)* — The shop's published, sellable products for a site — optionally one shop category or a search — with the…
- `web_shop_image` *(read)* — True when the attachment is a public image of a product the site sells
- `web_shop_product_detail` *(read)* — One published product of a site by its web slug (or id)
- `web_storefront` *(read)* — Everything a public site needs around its pages
- `web_survey_invite` — Open a response to a survey for one participant (an e-mail address, a party, optionally linked to a record…
- `web_survey_link` — The access token of a survey, for the link of a survey with access token
- `web_survey_submit` — Submit the answers of a survey response identified by its token
- `web_visit` — Record one page view (tracked with consent)

## marketing

Campaigns, mailing lists and mailings, tracked links, events and registrations.

- `marketing_event_remind` — Send the due event reminders configured on each event (before or after the event, or after registering),…
- `marketing_mailing_send` — Queue a mailing
- `marketing_mailing_send_winner` — Close an A/B test
- `marketing_mailing_test` — Queue one proof of the mailing to a single address (subject prefixed with [test]; recipients and state…
- `marketing_registration_check_in` — Check an attendee in by scanning their badge barcode
- `marketing_registration_set_state` — Change a registration's state
- `marketing_seats_available` *(read)* — Seats still available for an event (and for one ticket type, when given); 2147483647 means unlimited
- `marketing_subscribe` — Subscribe an e-mail address to a public mailing list (re-subscribes if previously opted out)
- `marketing_track_click` — Record a click on a tracked short link and return the destination URL with its UTM parameters (called by…
- `marketing_unsubscribe` — Unsubscribe an address from one list, or from everything (also adds it to the global blocklist)
