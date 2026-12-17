# Accounting

SORlean keeps a complete double-entry ledger in PostgreSQL: invoices and bills derive their own tax, receivable and payable lines, payments reconcile against them, and every statement, VAT return and file for the bank or the tax authority is computed from those same journal lines.

## What the ledger does

- **Journal entries and lines.** Every entry balances by constraint. Posting numbers it, seals it with an integrity hash and freezes its lines; corrections go through reversal or a credit note, and lock dates protect closed periods.
- **Invoices and bills.** You write the product lines of a customer invoice, credit note, receipt or vendor bill; tax lines, the receivable or payable lines, totals and instalments from the payment terms are derived. Types read plainly: `customer_invoice`, `customer_credit_note`, `vendor_bill`, `vendor_credit_note`, `customer_receipt`, `vendor_receipt`.
- **Taxes and tax regimes.** Taxes carry the tags of the VAT return boxes they feed; a party's tax regime (domestic, intra-Community, EU consumer, outside the EU) maps the default taxes and accounts automatically. See [Countries, taxes and currencies](/docs/localisation).
- **Payments and matching.** Payments, bank statement lines and matching rules reconcile open items; exchange differences are booked when currencies move between invoice and payment.
- **Multi-currency.** Invoices in any currency, revaluation of open items, settlement across currencies.
- **Analytic accounting.** Dimensions, analytic accounts, distribution rules and analytic entries.
- **Reports.** Trial balance, aged receivables and payables, invoice analysis, statutory statements and VAT returns.

## Going further

| Page | What it covers |
|---|---|
| [Statements and year-end closing](/docs/accounting-statements) | Statutory balance sheet and profit and loss for BE, FR, LU, NL and GB, comparatives, fiscal years, closing and reopening |
| [VAT returns and VIES checks](/docs/accounting-vat) | Official VAT return boxes, filing lifecycle and tax lock, Intervat XML and HMRC MTD exports, VIES checks |
| [Fixed assets, deferrals and budgets](/docs/accounting-assets) | Depreciation schedules and postings, disposals, prepaid and deferred items, budget against actuals |
| [Reminders, SEPA files and e-invoicing](/docs/accounting-collections) | Dunning levels, letters and fees, SEPA credit transfers and direct debits, Peppol and Factur-X |
| [Bank reconciliation](/docs/accounting-bank) | Statement import (camt.053, CODA, MT940, OFX, CSV), explained match suggestions, auto-reconcile, matching rules, PSD2 bank feeds |
| [Advanced taxes and consolidation](/docs/accounting-taxes) | Cash-basis VAT, early-payment discounts, rounding, cascading taxes, OSS, group consolidation |

## The Finance page

In the workspace, **Finance** (left menu) gathers the accountant's reports for the selected company: the statutory **statements** with the previous year alongside and a balance check, the **VAT return** of the company's country box by box with its consistency checks and a button to prepare the filing, **aged balances** for customers and vendors, the **asset register**, **budget against actuals** with the share used, and the **consolidation** of a parent company with its subsidiaries. Each tab runs a read-only action with your rights, so the same figures are available from the API.

## Periodic work runs by itself

Depreciation and deferral recognition post monthly, dunning runs daily and the One-Stop Shop threshold is checked daily, each as a registered job in `core.job`. Every run is an ordinary action, so you can also call it from the API or a workflow step, for example in a month-end close workflow (see [Workflows](/docs/workflows)).

## Try it in the demo

Sign in as **Alex Dubois**, the accountant. Northwind Trading has its previous fiscal year closed, fixed assets depreciating, a prepaid subscription being recognised, an approved budget, customers at different reminder levels, an exported SEPA batch, a queued Peppol invoice and a prepared VAT return for the last quarter. Every one of these is a resource or an action in the [API playground](/app/api).

> [!NOTE]
> Files for banks and tax authorities are generated and stored, not transmitted: uploading a VAT return, sending a SEPA file to the bank or an e-invoice to a Peppol access point is done outside SORlean or by a connector. Have an accountant review a localisation pack before keeping statutory books on it.
