# Accounting

SORlean keeps a complete double-entry ledger in PostgreSQL: invoices and bills derive their own tax, receivable and payable lines, payments reconcile against them, and every statement, VAT return and file for the bank or the tax authority is computed from those same journal lines.

## What the ledger does

- **Journal entries and lines.** Every entry balances by constraint. Posting numbers it from the journal's sequence (a number cannot be typed in), seals it with an integrity hash and freezes it: a line stays on the entry it was created on, and a posted entry only takes changes to descriptive fields such as its reference and notes, never to amounts, dates, totals or its payment state. Corrections go through reversal or a credit note, and lock dates protect closed periods. Matches between lines (`accounting.reconciliation`) are made and undone by `accounting.reconcile` and `accounting.unreconcile` only, and a posted payment keeps its amount, party and accounts.
- **Invoices and bills.** You write the product lines of a customer invoice, credit note, receipt or vendor bill; tax lines, the receivable or payable lines, totals and instalments from the payment terms are derived. Types read plainly: `customer_invoice`, `customer_credit_note`, `vendor_bill`, `vendor_credit_note`, `customer_receipt`, `vendor_receipt`.
- **Taxes and tax regimes.** Taxes carry the tags of the VAT return boxes they feed; a party's tax regime (domestic, intra-Community, EU consumer, outside the EU) maps the default taxes and accounts automatically. See [Countries, taxes and currencies](/docs/localisation).
- **Payments and matching.** Payments, bank statement lines and matching rules reconcile open items; exchange differences are booked when currencies move between invoice and payment.
- **Multi-currency.** Invoices in any currency, revaluation of open items, settlement across currencies.
- **Analytic accounting.** Dimensions, analytic accounts, distribution rules and analytic entries.
- **Stock valuation.** Perpetual valuation keeps the stock accounts equal to the stock: goods received not invoiced, price differences, landed costs, average or FIFO cost. See [Stock valuation](#stock-valuation).
- **Reports.** Trial balance, general ledger, partner ledgers, aged receivables and payables, invoice analysis, statutory statements, the cash flow statement, VAT returns, withholding tax and the French audit file (FEC).
- **Controls and payroll.** Vendor bill approval, duplicate invoices and the three-way match; doubtful receivables; payroll runs imported from a payroll provider.

## Stock valuation

Product categories with **perpetual** valuation keep the stock accounts in step with the stock, entry by entry; periodic categories only keep the stock valuation itself.

- **The stock valuation.** Every movement into or out of company stock, landed cost and price difference adds a row to `inventory.valuation_layer`. The value of stock at a date is the sum of those rows up to that date. Average cost is that value divided by the quantity on hand; FIFO consumes the oldest receipts first; standard cost never changes. Goods that leave before they arrive (negative stock) leave at the current cost, and the next receipt settles them: the difference with what they really cost is booked to stock variation, so what is on hand keeps its own cost.
- **Accounts.** Per category (`accounting.category_account`) or for the company (settings of the same name): `stock_valuation_account_id` holds the stock, `stock_variation_account_id` takes the other side of deliveries, consumption, counts and scrap, `stock_input_account_id` is goods received not invoiced, and `price_difference_account_id` takes price differences on goods no longer in stock. The five localisation packs set all four, with goods received not invoiced on its own liability account (BE 444900, FR 408110, LU 441120, NL 140600, GB 210600).
- **Purchases.** A receipt credits goods received not invoiced at the order price; the vendor bill debits it. When the bill's price differs, the share of the order's goods still on hand absorbs the difference (the cost of purchase is the price paid) and the rest goes to price difference; at standard cost all of it does, so goods received not invoiced is zero once everything received is billed. A bill whose difference went into stock is refunded with a credit note, not reset to draft.
- **Landed costs.** Each landed cost line gives the account its cost was booked to on the bill (freight to allocate, for example). Validating posts the cost into stock for what is still on hand, and to stock variation for what is gone (to price difference at standard cost).
- **Journals.** Stock entries go to the site's stock journal (`stock_journal_id` on the warehouse), else the company's (setting `stock_journal_id`), else the miscellaneous journal. Each journal numbers its entries on its own, and an entry waits for the number until its transaction ends. So sites with their own general journal post side by side, and stock stops holding up the miscellaneous journal's other entries. In `tests/concurrency.py`, eight clerks counting at two sites posted 216 stock entries a second into a shared journal and 417 with a journal per site. An accountant's posting in the miscellaneous journal waited up to 2 s in the first case and 40 ms in the second.
- **Dates.** A transfer's or production order's `accounting_date` is the date its stock is booked at (default: the day it is done). A date in a locked period is booked on the first open day, so a closed period never changes.
- **Valuation holds still while stock is valued.** The cost of an average or FIFO product follows its stock and is set directly only while none is in stock. A category's costing method and valuation, and a product's move to a category valued another way, change only while none of its products is in stock (`category_has_stock`); otherwise create a new category.
- **Check it.** `POST /accounting/actions/stock_valuation_check` with `{"company_id": 1, "as_of": "2027-03-31"}` gives, per stock account, the ledger balance, the stock valuation and the difference, which must be zero.

Limits: a bill posted before its goods are received books its whole price difference to price difference. Production books its components and its output together when the order is completed, so no value sits in work in progress at a period end.

## Analytic allocation

The costs gathered on one analytic account (IT, the building, management) are spread over others at a period end by an allocation rule: the source, the shares (`targets`, adding up to 100) and optionally the accounts it covers (`account_code_prefix`). `accounting.allocation_rule_run` takes what the source carries in the period off it and spreads it over the targets, as analytic entries (category `allocation`); the general ledger does not change. A period is allocated once; `accounting.allocation_run_cancel` undoes a run.

## Vendor bill controls

Three checks stop a vendor bill from being posted until they are met. They are blockers, so a screen or an agent sees what is missing before anyone posts (`accounting.journal_entry_blockers`):

- **Approval.** With the company setting `bill_approval_threshold`, a bill from that total (with tax, in company currency) needs `accounting.journal_entry_approve` by a person with accounting admin rights who did not enter the bill or its lines, either directly or through one of their agents. Agents never approve. The approval covers the vendor, the currency, the product lines and the total: a bill changed in any of them needs approving again.
- **The same invoice twice.** A vendor's invoice number (ignoring spaces, case and punctuation) already used on another of its bills is stopped. Always on.
- **Three-way match.** With `bill_quantity_tolerance_percent`, a purchase order line cannot be billed for more than was received (or ordered, for products billed on order) plus the tolerance; with `bill_price_tolerance_percent`, a bill line cannot be priced above the order price plus the tolerance.

## Payroll

SORlean does not compute pay: a payroll provider does. `accounting.payroll_import` takes its run for a period, one line per employee (found by id, badge code or work e-mail): gross, employer and employee social contributions, income tax withheld, other deductions and net pay, which must add up. `accounting.payroll_post` books it as one entry in totals: gross pay and employer contributions as expenses (per analytic distribution), what is owed to social security, the tax authority, others and the employees as liabilities. No journal line names an employee: the amounts per employee stay in the payroll lines, which only those who may post entries see (and each employee their own). `accounting.payroll_cancel` reverses a run so a corrected one can be imported. The five localisation packs set the payroll accounts.

## Going further

| Page | What it covers |
|---|---|
| [Statements, ledgers and year-end closing](/docs/accounting-statements) | Statutory balance sheet and profit and loss for BE, FR, LU, NL and GB, comparatives, the cash flow statement, general and partner ledgers, the French audit file (FEC), fiscal years, closing and reopening |
| [VAT returns and VIES checks](/docs/accounting-vat) | Official VAT return boxes, filing lifecycle and tax lock, Intervat XML and HMRC MTD exports, VIES checks |
| [Fixed assets, leases, provisions, deferrals, recurring entries and budgets](/docs/accounting-assets) | Depreciation by fiscal year, pausing, revaluing, splitting and selling assets, leases (IFRS 16), provisions (IAS 37), prepaid and deferred items, recurring entries and accruals, budget versions, forecasts and actuals |
| [Reminders, doubtful receivables, SEPA files and e-invoicing](/docs/accounting-collections) | Dunning levels, letters and fees, provisions for doubtful receivables and write-offs, SEPA credit transfers and direct debits, Peppol and Factur-X |
| [Bank reconciliation](/docs/accounting-bank) | Statement import (camt.053, CODA, MT940, OFX, CSV), explained match suggestions, auto-reconcile, matching rules, PSD2 bank feeds |
| [Advanced taxes and consolidation](/docs/accounting-taxes) | Cash-basis VAT, early-payment discounts, rounding, cascading taxes, OSS, withholding tax, group consolidation, intercompany invoices |

## The Finance page

In the workspace, **Finance** (left menu) gathers the accountant's reports for the selected company: the statutory **statements** with the previous year alongside and a balance check, the **VAT return** of the company's country box by box with its consistency checks and a button to prepare the filing, **aged balances** for customers and vendors, the **asset register**, **budget against actuals** with the share used, and the **consolidation** of a parent company with its subsidiaries. Each tab runs a read-only action with your rights, so the same figures are available from the API.

## Periodic work runs by itself

Depreciation and deferral recognition post monthly; recurring entries, dunning and the One-Stop Shop threshold check run daily, each as a registered job in `core.job`. Every run is an ordinary action, so you can also call it from the API or a workflow step, for example in a month-end close workflow (see [Workflows](/docs/workflows)).

## Try it in the demo

Sign in as **Alex Dubois**, the accountant. Northwind Trading has its previous fiscal year closed, fixed assets depreciating, a prepaid subscription being recognised, an approved budget, customers at different reminder levels, an exported SEPA batch, a queued Peppol invoice and a prepared VAT return for the last quarter. Every one of these is a resource or an action in the [API playground](/app/api).

> [!NOTE]
> Files for banks and tax authorities are generated and stored, not transmitted: uploading a VAT return, sending a SEPA file to the bank or an e-invoice to a Peppol access point is done outside SORlean or by a connector. Have an accountant review a localisation pack before keeping statutory books on it.
