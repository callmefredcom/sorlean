# Advanced taxes and consolidation

SORlean computes cascading taxes exactly, rounds taxes per line or per document, reports cash-basis taxes when the money arrives, grants early-payment discounts the EU way, charges destination VAT on EU distance sales, settles invoices across any two currencies and consolidates groups that keep their books in different currencies.

## Taxes that affect later taxes, prices that include them

A tax with `affects_later_taxes` puts its amount into the base of the taxes that follow it (by `sequence`) when those have `affected_by_earlier_taxes`. When such taxes are included in the price, SORlean solves the base exactly. Walking the taxes in order, every amount is an affine function `a × B + c` of the base `B`: a percent tax of rate r gives `a = r × base_a`, `c = r × base_c`; a `gross_percent` tax gives `r/(1−r)` instead of `r`; a fixed tax gives `a = 0`, `c = amount × quantity`. The price is the base plus the included taxes, so `B = (price − Σ c) / (1 + Σ a)` over the included taxes. Amounts are then rounded, and the last included tax absorbs the rounding cent so the total equals the price.

Example: a 10% eco tax that affects later taxes, then 20% VAT, both included, on a price of 132: the base is 100, the eco tax 10, the VAT 22 (20% of 110).

```http
POST /accounting/actions/compute_taxes
{"tax_ids": [41, 42], "unit_price": 132, "quantity": 1}
```

## Rounding per line or globally

`core.company.tax_calculation_rounding` decides how invoice taxes are rounded. With `per_line` (the default) each line's tax is rounded, then added up. With `globally` each tax is computed exactly on every line and rounded once over the whole document. Three lines of 0.55 at 21% give 0.36 per line (3 × 0.12) and 0.35 globally (0.3465 rounded). `compute_taxes` takes `"round": false` to return the exact, unrounded amounts.

Line amounts before tax are always rounded per line. Sales and purchase order lines still show per-line taxes; the rounding setting applies when the invoice or bill is computed.

## Cash-basis taxes

A tax with `tax_point` `payment` is due when the invoice is paid, not when it is issued. Give it a `transition_account_id`: the invoice books the tax there, without report tags, and its base carries no tags from that tax either. Each time the invoice is matched (a payment, a credit note, an early-payment discount), `accounting.reconcile` posts a cash-basis entry for the matched share: the tax moves from the transition account to the account of its distribution with the distribution's tags, and the base is booked in and out of its own account with the base tags. Tax reports therefore count the tax in the period it is paid. The last match releases exactly what is left, so the transition account ends at zero.

- The entry goes to the journal in `settings.tax_cash_basis_journal_id`, else `misc_journal_id`.
- `accounting.unreconcile` reverses it; each match shows its entry in `reconciliation.cash_basis_entry_id`.
- An invoice line with a payment-point tax that has no transition account is refused with `cash_basis_account_missing`.
- Event: `accounting.journal_entry.cash_basis_released`.

```http
PATCH /accounting/taxes/57
{"tax_point": "payment", "transition_account_id": 912}
```

## Early-payment discounts

A payment term with `early_discount_percent` and `early_discount_days` (for example 2% within 10 days, net 30) gives every invoice and bill that uses it two computed fields: `early_discount_on`, the last day of the discount, and `early_discount_total`, the amount that settles it in time.

SORlean applies the EU rule: the discount reduces the taxable base, so the tax is reduced in the same proportion. A 1,000 + 21% invoice with 2% gives an `early_discount_total` of 1,185.80 (1,210 − 20 − 4.20), and the VAT finally due is 205.80, 21% of 980. The invoice shows the full tax; the reduction is booked when the customer pays in time.

`accounting.register_payment` applies the discount when the payment date is on or before `early_discount_on`, the invoice is still fully open, the payment is in the invoice currency and the amount is omitted or equals the discounted total. It posts a discount entry and reconciles it with the payment, so the invoice is paid in full:

- the base share on `settings.early_payment_discount_loss_account_id` (sales) or `early_payment_discount_gain_account_id` (purchases), else on the invoice's own income or expense accounts as a revenue or cost reduction, with the taxes' refund base tags;
- the tax share on the tax account with the refund tags of its distribution;
- the total against the receivable or payable.

A partial payment inside the period forfeits the discount. Event: `accounting.journal_entry.early_discount_applied`.

```http
POST /accounting/actions/register_payment
{"journal_entry_ids": [3051], "journal_id": 3, "date": "2027-03-08"}
```

## Paying in another currency

Lines in two different currencies are now matched on their value at the settlement date (the later of the two dates). A USD invoice paid from a GBP bank account is settled for what the GBP is worth in USD that day; each side leaves the books at its own booked rate and the realised exchange gain or loss is posted to the exchange accounts. This also applies to a foreign invoice paid in the company currency and to bank statement lines, which value foreign open items at the statement date.

```http
POST /accounting/actions/register_payment
{"journal_entry_ids": [3060], "journal_id": 14, "currency_id": 3, "date": "2027-05-01"}
```

`journal_id` 14 is a GBP bank journal; `currency_id` 3 is GBP. The amount defaults to the open USD amount converted at the payment date. `accounting.unreconcile` reverses the exchange entries.

## EU One-Stop Shop (destination VAT)

Distance sales of goods and services to consumers in another member state are taxed at the customer's VAT rate once the seller's EU-wide total of such sales exceeds EUR 10,000 in the current or previous calendar year, or when the seller opts in. That VAT is declared on one quarterly One-Stop Shop (OSS) return.

`accounting.oss_rate` holds the standard and reduced rates of the 27 member states: `standard`, `reduced` (the lowest reduced rate of at least 5%), `reduced_2` and `super_reduced`. They come from the European Commission's Taxes in Europe Database (TEDB) VAT Retrieval Service, as of 1 December 2026; the Commission stopped publishing its "VAT rates applied in the Member States" document after the 1 January 2021 edition. Regional rates (Corsica, Madeira, the Azores, the Greek islands ...) are not included.

`accounting.oss_enable` sets a company up:

- one sale tax per other member state and rate kind, for example `OSS FR 20% (standard)`, booked on the output VAT account of the default sale tax (or `tax_account_id`), with the tags `oss_base_FR_standard` and `oss_vat_FR_standard`;
- per member state, a tax regime `EU B2C (OSS) – France` that maps each domestic sale tax to the destination tax of the same rate kind (Belgian 6% to French 5.5%, 12% to 10%), falling back to the nearest kind the country has;
- per member state, a copy of the intra-Community regime that requires a VAT number, so business customers keep the reverse-charge treatment.

The regimes stay inactive until `accounting.oss_threshold` says destination VAT applies; a daily job (`accounting.oss_threshold_check`) switches them on and emits `accounting.tax_regime.oss_activated`. `opt_in` stores `settings.oss_opt_in` and activates them at once. Running `oss_enable` again refreshes the rates.

```http
POST /accounting/actions/oss_enable
{"company_id": 4, "opt_in": true}
```

```http
POST /accounting/actions/oss_return
{"company_id": 4, "quarter_start": "2027-04-01"}
```

The return lists, per member state and rate kind, the taxable base and the VAT from posted entries with OSS tags, credit notes included, in company currency and in EUR at the rate of the last day of the quarter.

Mapping by rate kind is a starting point: each country applies its reduced rates to different goods, so check the taxes of products sold at reduced rates. Taxes included in the price are not mapped.

## Withholding tax

Some payments carry tax the payer keeps back and pays to the tax authority: a share of a freelancer's or a non-resident's fee, or of our invoice by a customer that must withhold. In SORlean it is a tax with a negative rate and `is_withholding`, booked on its distribution account: a liability on vendor bills, a receivable on invoices.

```http
POST /accounting/taxes
{"name": "Withholding 15%", "usage": "purchase", "amount": -15, "is_withholding": true}
```

A bill of 1,000 with 21 % VAT and 15 % withheld totals 1,060: the supplier is paid 1,060 and 150 is owed to the tax authority. Give a party its withholding tax in `accounting.party_terms.withholding_tax_id` and it is added to the default taxes of each line of its bills (a purchase tax) or invoices (a sale tax). `accounting.withholding_report` sums, per party and tax, the documents, the base and the amount withheld in a period: the basis of the withholding return and of the certificates to suppliers. Withholding is not VAT: no VAT return box carries it.

## Group consolidation

`accounting.consolidated_trial_balance` adds up a parent company and all its subsidiaries (`core.company.parent_id`, any depth) in one currency, the parent's by default, using the parent's exchange rates:

| Item | Rate |
|---|---|
| Assets and liabilities | Closing rate of `to` |
| Income and expenses of the period | Average of the daily rates from `from` to `to` |
| Equity, and results of earlier periods (`RETAINED` line) | Historical rate of each entry's date |
| Cumulative translation difference (`CTA` line) | The amount that balances the translated group |

Accounts are matched by code: the same code in two companies is one line, named after the parent's account. With `eliminate` (the default), lines of a group company whose party is another group company are intercompany and taken out; any mismatch between the two sides (timing, rates) shows on the `IC-DIFF` line. Columns are `balance` (translated), `eliminated` and `consolidated`.

```http
POST /accounting/actions/consolidated_trial_balance
{"parent_company_id": 1, "from": "2027-01-01", "to": "2027-12-31", "currency_id": 1, "eliminate": true}
```

It covers the companies of your request, as row-level security applies to what it reads.


### Minority interests and associates

Each company says how its parent consolidates it: `ownership_percent` (the share the parent holds), `consolidation_method` (`full`, `equity` or `none`) and `investment_account_code` (the parent's account holding the investment in it).

- **Full, below 100 %.** The minority's share of the subsidiary's equity and results moves to the `NCI` line (non-controlling interests), and `NCI-RESULT` shows its share of the period's result.
- **Investment.** With `investment_account_code`, the parent's investment is eliminated against its share of the subsidiary's capital and reserves; the difference is `GOODWILL`.
- **Equity method.** An associate is not added line by line: `ASSOC` carries the group's share of its net assets, `ASSOC-RESULT` its share of the result, and `ASSOC-RESERVES` the rest, the investment at cost eliminated.
- **None.** The company is left out, and the parent keeps its investment at cost.

The share held through several levels is multiplied along the chain. Goodwill is measured on the subsidiary's capital and reserves at the date of the balance, not at acquisition.

## Intercompany invoices

When one company of a group invoices another, the other's books need the bill. Set `intercompany_bills` in the receiving company's settings to `post` (or `draft`, to review each one), and every customer invoice or credit note posted to it by a company of the same group (`core.company.parent_id`, any depth) becomes a vendor bill or credit note there:

- the same lines, quantities and prices, in the invoice's currency, dated like the invoice (the first open day when the receiving company's period is locked);
- the VAT charged: each sale tax becomes the receiving company's purchase tax of the same rate, its default purchase tax first;
- its own expense accounts and payment terms, the invoice number as reference, and `intercompany_entry_id` pointing to the invoice. One bill per invoice, however often the invoice is posted.

`accounting.intercompany_check` shows, for each pair of group companies and each currency, what the first company's receivables and payables say the other owes, what the other's books say, the difference (zero when they agree) and the mirrored bills still in draft:

```http
POST /accounting/actions/intercompany_check
{"parent_company_id": 1, "as_of": "2027-12-31"}
```

The closing checklist (`accounting.fiscal_year_prepare_close`) counts the pairs that do not agree, so they are settled before the year is closed and the group consolidated.

---
