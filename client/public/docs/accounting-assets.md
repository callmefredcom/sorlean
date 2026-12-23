# Fixed assets, leases, provisions, deferrals, recurring entries and budgets

Track equipment from the vendor bill to its disposal, spread prepaid costs and advance billing over the months they cover, repeat entries and accruals on a schedule, and compare a monthly budget with what the books say.

## Fixed assets

A fixed asset is something the business keeps and uses for more than a year: laptops, furniture, a delivery van, a machine. SORlean records its gross value, depreciates it on a schedule and removes it from the books when it is sold or scrapped. Everything is in company currency.

An **asset category** (`accounting.asset_category`) holds what assets of one kind share:

| Field | Meaning |
|---|---|
| `asset_account_id` | Balance-sheet account for the gross value |
| `accumulated_account_id` | Contra-asset account for the accumulated depreciation |
| `expense_account_id` | Expense account charged with each depreciation |
| `gain_account_id`, `loss_account_id` | Where a gain or loss on disposal is booked |
| `journal_id` | Journal of the depreciation and disposal entries (default: the company setting `misc_journal_id`) |
| `method` | `linear` or `degressive` |
| `duration_months` | Useful life in months |
| `degressive_rate` | Declining-balance rate in percent per year, for the degressive method |
| `period` | `monthly` (entries at each month end) or `yearly` (entries on 31 December) |
| `uses_prorata` | Prorata temporis: depreciation starts on the acquisition date and the first period is charged by days |

An **asset** (`accounting.asset`) belongs to a category and has a `value` (acquisition cost), an optional `salvage_value` that is never depreciated, an `acquired_on` date and an optional `analytic_distribution` that every depreciation charge carries. It can override the category's `method`, `duration_months` and `degressive_rate`. Its `state` moves from `draft` to `running`, then to `disposed` or `sold`, only through actions.

### From a vendor bill to a running asset

Create the asset from the product line of a posted vendor bill. The name, vendor, acquisition date (the invoice date), value (the line amount before tax) and analytic split come from the line.

```http
POST /accounting/actions/asset_from_bill_line
{"journal_line_id": 4182, "category_id": 3}
```

The asset starts as a draft, so you can adjust it. Then confirm it:

```http
POST /accounting/actions/asset_confirm
{"asset_id": 57}
```

Confirmation builds the depreciation schedule in `accounting.asset_depreciation`: one line per month or year with its `date`, `amount`, `cumulated_amount` and `book_value`. Only the asset actions write the schedule, so a posted line keeps its entry and is never booked twice. Once confirmed, an asset keeps its value, dates, depreciation settings and category; its name, note, vendor and analytic split still change, and a new value goes through `accounting.asset_revalue` or `accounting.asset_split`. Deferral and lease schedules work the same way. If the bill line was booked on an expense account rather than the category's asset account, confirmation also posts the entry moving the amount to the asset account.

You can also create an asset directly (`POST /accounting/assets`) for equipment bought outside a vendor bill, then confirm it the same way.

### How the schedule is computed

- **Linear.** Each full period gets the depreciable amount (value minus salvage value) times the period's months, divided by the useful life. With prorata temporis, the first period is charged for the days left in it: an asset bought on 16 March with a monthly charge of 1,000 gets 516.13 for March (16 of 31 days). Without prorata, depreciation starts on the first day of the period, so the first period is charged in full.
- **Degressive (declining balance).** Each calendar year, the charge is the larger of two amounts: the rate applied to the net depreciable value at the start of the year (prorated by days in the first year), and that value spread evenly over the remaining life. The second overtakes the first once the remaining life is shorter than 1 / rate, and from then on the asset is depreciated straight-line to zero. With 10,000 over five years at 40 %, the charges are 4,000, 2,400, 1,440, then 1,080 and 1,080. On a monthly category, each year's charge is spread over its months.
- The last line always takes what is left, so the schedule adds up exactly to the depreciable amount.

### Posting depreciation

```http
POST /accounting/actions/asset_post_depreciation
{"company_id": 1, "up_to": "2026-12-31"}
```

This posts every unposted line dated on or before `up_to`, one journal entry per line: a debit on the expense account and a credit on the accumulated depreciation account. Posted lines are skipped, so running it twice posts nothing new. The job `accounting.asset_depreciation` runs it for every company on the first of each month.

In the workspace, **Finance → Asset register** has a **Post depreciation now** button (for people who can write in accounting): it asks for confirmation, posts everything due up to the register's date, and tells you how many lines it posted.

> [!NOTE]
> A line that falls in a locked period (`books_locked_until`, or the journal's sales or purchases lock) is posted on the first open day instead, so nothing is ever written into a closed period.

### Selling or scrapping an asset

```http
POST /accounting/actions/asset_dispose
{"asset_id": 57, "date": "2026-08-15", "sale_amount": 3000, "buyer_party_id": 10}
```

The action first posts the depreciation due, charging the running period by days up to the disposal date, and drops the later schedule lines. It then posts one entry that removes the gross value and the accumulated depreciation, books the sale price (without tax: to charge VAT, sell it with `accounting.asset_sell`) on the buyer's receivable account, and books the difference with the net book value as a gain or a loss. With no `sale_amount` the asset is `disposed` and its whole net book value is a loss; with one it is `sold`. A disposal date in a locked period is refused with `period_locked`.

### Selling on an invoice, with VAT

`accounting.asset_sell` posts a customer invoice to the buyer for the price (with the taxes given, else the default sale tax) and disposes of the asset at that price. The invoice books the price on the category's gain account and the disposal takes it back from there, so only the gain or loss stays.

```http
POST /accounting/actions/asset_sell
{"asset_id": 57, "buyer_party_id": 10, "price": 3000, "date": "2026-08-15"}
```

### Pausing, revaluing and splitting

- **Pause and resume.** `accounting.asset_pause` posts what is due up to a date and stops; `accounting.asset_resume` starts again over the life the asset had left, so the pause moves the end of its life.
- **Revalue.** `accounting.asset_revalue` brings an asset to a new net book value: an impairment (to `asset_impairment_account_id`, else the category's expense account) or an upward revaluation (the gross value against `asset_revaluation_reserve_account_id`, in equity). What is left is depreciated over the life left.
- **Split.** `accounting.asset_split` takes part of an asset off as a new one (one of several machines bought together): it carries its share of the gross value, the salvage value and every posted charge. The books do not change, the register does.

### Fiscal years

Yearly schedules and the degressive method follow the company's fiscal year (`fiscal_year_end_month` and `fiscal_year_end_day`): with a year ending on 30 June, a yearly charge is dated 30 June and a first year starting in October is charged by days to that date.

### The asset register

```http
POST /accounting/actions/asset_register
{"company_id": 1, "as_of": "2026-12-31"}
```

The register lists each asset in service at the date with its `gross_value`, `accumulated_depreciation` (posted entries up to the date) and `book_value`. Rows with `level` `category` give the subtotal of each category and the `total` row the grand total. Assets disposed of on or before the date are left out. It is read-only.

## Deferrals

A deferral spreads one bill or invoice line over the months it covers. A yearly insurance premium paid in January is a **prepaid expense**: the cost belongs to each month of the year. A support contract billed in advance is **deferred revenue**: the income is earned month by month.

```http
POST /accounting/actions/deferral_from_line
{"journal_line_id": 5120, "start": "2027-01-01", "end": "2027-12-31", "deferral_account_id": 212}
```

The action works on a posted expense or income line (never a receivable, payable or bank line). It:

1. Decides the kind from the line: a debit is a prepaid expense, a credit is deferred revenue.
2. Posts an entry moving the full amount from the line's account to the deferral account on the balance sheet. Without `deferral_account_id`, it uses the company setting `deferred_expense_account_id` or `deferred_revenue_account_id`.
3. Schedules the recognition in `accounting.deferral_line`: one line per month, in proportion to the days of each month inside the period. A 1,200 premium for 2027 recognises 101.92 in January (31 of 365 days). The last line takes the remainder, so the lines add up to the total.

Post the recognition that is due:

```http
POST /accounting/actions/deferral_post
{"company_id": 1, "up_to": "2027-06-30"}
```

Each due line becomes an entry moving its share back to the expense or income account, with the source line's analytic split. Lines are posted once, a line in a locked period goes to the first open day, and a deferral whose lines are all posted becomes `done`. The job `accounting.deferral_recognition` runs it for every company on the first of each month.

By default each month takes its share by days. Pass `"spread": "months"` to `deferral_from_line` for an equal amount per month the period touches (a subscription from 15 January to 14 December: twelve times the same amount).

## Recurring entries and accruals

A **recurring entry** copies a model every month, quarter or year: rent, a subscription, a management fee, a month-end accrual. The model is any journal entry, customer invoice or vendor bill (usually left in draft, it is never posted itself); each copy takes its lines, party, journal and currency, and an invoice's taxes and totals are computed again.

```http
POST /accounting/recurring_entries
{"name": "Accrued accountancy fees", "template_entry_id": 812, "frequency": "monthly", "start_date": "2027-01-31", "end_date": "2027-12-31", "reverse": true}
```

- **Dates.** Copies fall on the start date's day of the month, the last day of a shorter month (31 January, 28 February, 31 March). A copy due in a locked period is made on the first open day. `next_date` shows the next one; it is empty once `end_date` is passed.
- **Posted or reviewed.** Copies are posted unless `post` is false; then they wait in draft.
- **Accruals.** With `reverse`, each copy (a manual entry) reverses itself on the next day, so a month end carries only that month's accrual.
- **Running it.** The job `accounting.recurring_entries` makes what is due every day, catching up missed copies; `POST /accounting/actions/recurring_entry_generate` with `{"recurring_entry_id": 4, "up_to": "2027-03-31"}` does it on demand. Each copy emits `accounting.recurring_entry.generated`.

A single draft can also be scheduled with `posting_schedule`: `at_date` posts it on its date (the daily job `accounting.posting_schedule`), and `monthly`, `quarterly` or `yearly` do the same and then repeat it: posting the entry creates its recurring schedule, with the entry as the model and first copy. The job posts each due draft on its own; one that cannot be posted (unbalanced, in a locked period) stays in draft and emits `accounting.journal_entry.posting_failed` with the reason, which accountants are notified of.

Any manual entry can reverse itself without a schedule: set `reverse_on` (a date after the entry's own) before posting it, and posting also posts the reversal on that date. An entry whose automatic reversal is posted is not put back to draft: reset and cancel the reversal first, or reverse the entry.

## Budgets

A budget (`accounting.budget`) covers a period, usually a fiscal year, with a `starts_on` and an `ends_on`. Its lines (`accounting.budget_line`) give an `amount` for one `month` (the first day of the month) and either one `account_id` or an `account_code_prefix` covering every account whose code starts with it. A line can also name an `analytic_account_id` to budget a department or project.

Amounts are positive in the account's natural direction: a cost budget and a revenue budget are both positive numbers.

```http
POST /accounting/budget_lines
{"budget_id": 4, "account_code_prefix": "61", "month": "2027-03-01", "amount": 5000}
```

Approve the budget when it is final:

```http
POST /accounting/actions/budget_approve
{"budget_id": 4}
```

Approval checks that the budget has lines, that every month falls inside its period and that the accounts belong to its company. The lines are then frozen: changing one returns `budget_approved`. `budget_reset_to_draft` opens them again.

### Versions and forecasts

`accounting.budget_copy` copies a budget with its lines as the next version of its family (`version`, `based_on_id`), in draft, so it can be revised and approved while the original stays as it was. `accounting.budget_forecast` makes a forecast at a date: the months already ended hold the actuals, the later months the plan, so its total is the year's expected outcome. `accounting.budget_compare` sets two versions side by side, line by line.

### Budget against actuals

```http
POST /accounting/actions/budget_vs_actual
{"budget_id": 4, "as_of": "2027-03-31"}
```

One row per budget line:

| Column | Meaning |
|---|---|
| `budget` | The budgeted amount |
| `actual` | Posted entries of the month on the line's accounts, up to `as_of`, in the account's natural direction. With an analytic account, only that account's analytic share counts. |
| `variance` | `actual - budget`: positive means overspent on a cost line, ahead of plan on a revenue line |
| `variance_percent` | The variance as a percentage of the budget (empty when the budget is zero) |
| `committed` | Confirmed purchase orders not billed yet, valued at their order price, whose expense account matches the line, by planned month. Zero on revenue and balance-sheet accounts. |

The committed column shows money already promised to suppliers that the books do not show yet. Read it next to `actual` to see how much of a cost budget is really left. It counts only lines of confirmed orders, reads the expense account the bill will use (product category, else the company default), and applies the line's analytic split when the budget line has an analytic account. You see it only for orders you are allowed to read.

## Leases (IFRS 16)

A lease records a right-of-use asset and a lease liability at the present value of its monthly payments, at the rate given (the rate implicit in the lease, or the incremental borrowing rate):

```http
POST /accounting/leases
{"name": "Delivery van", "party_id": 31, "start_on": "2027-01-01", "months": 48, "payment": 650, "in_advance": true, "rate": 5.5, "asset_category_id": 7}
```

`accounting.lease_confirm` computes the present value, builds the monthly schedule (interest on the liability, principal repaid, the last month taking the rounding), creates the right-of-use asset in the category given (depreciated over the term like any asset) and posts the recognition. `accounting.lease_post` (and the monthly job `accounting.lease_posting`) books each month: the interest, and the payment owed to the lessor on its payable account. When the lessor sends invoices, set `invoiced`: the months then book only the interest, and each invoice is booked on the lease liability account. Accounts: `lease_liability_account_id` and `lease_interest_account_id` (company settings, or on the lease).

## Provisions (IAS 37)

A provision is a liability of uncertain timing or amount: a lawsuit, warranties, a restructuring. `accounting.provision_recognise` posts it at the best estimate (expense against the provision liability); `accounting.provision_adjust` brings it to a new estimate at a closing (an increase charged, a decrease released); `accounting.provision_use` books the obligation paid against it. A provision brought to zero is settled. `accounting.provision_register` gives, per provision and period, the opening amount, what was recognised, increased, released and used, and the closing amount, as the notes to the accounts show them. Accounts: `provision_liability_account_id`, `provision_expense_account_id`, `provision_release_account_id` (company settings, or given).

## Limits

- A change of fiscal year end does not rebuild the schedules of running assets; revalue or pause and resume an asset to rebuild it.
- Leases are monthly with a fixed payment; changes to a lease (an extension, an index) are booked as a new lease.
- Budget lines are monthly; deferrals spread by days or equal months, not by weeks.
