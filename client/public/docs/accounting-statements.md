# Statements and year-end closing

SORlean produces the statutory balance sheet and profit and loss of each supported country from the ledger, with comparatives and a balance check, and closes fiscal years with a single action.

## Balance sheet and profit and loss

`accounting.statement` returns a company's balance sheet or profit and loss account in the statutory layout of its country, with totals, an optional comparison period and a built-in balance check. It reads posted entries only.

```http
POST /accounting/actions/statement
{"company_id": 7, "report": "balance_sheet", "from": null, "to": "2026-12-31", "compare_to": "2025-12-31"}
```

```http
POST /accounting/actions/statement
{"company_id": 7, "report": "profit_loss", "from": "2026-01-01", "to": "2026-12-31",
 "compare_from": "2025-01-01", "compare_to": "2025-12-31"}
```

Each row has `code`, `name` (in the user's language when the layout has a translation), `level` (depth in the tree, 0 for the top totals), `parent_code`, `kind` (`line`, `total` or `check`), `amount`, `comparative_amount` and `sequence`. Rows come in display order: detail lines, then the total they roll up to.

- **Balance sheet** amounts are cumulative up to `to`. The result of the year that has not been closed yet is shown in equity, on the line for the result or the profit carried forward.
- **Profit and loss** amounts cover `from` to `to`. Year-end closing entries are left out, so a closed year still shows its income and expenses.
- **The check row** (code `check`, always last) is assets minus equity and liabilities on the balance sheet, and the result of accounts that sit on no line on the profit and loss. It is 0 when the statement is complete; anything else points to an account the layout does not cover.

> [!NOTE]
> Lines show balances with the sign a reader expects: assets and expenses positive when they are debit balances, equity, liabilities and income positive when they are credit balances. Totals are added up before the sign is applied, so a result line is a profit when positive.

## Statutory layouts per country

Each localisation pack now ships the official balance sheet and profit-and-loss formats of its country. `accounting.load_pack` installs them as report lines named `balance_sheet_<pack>` and `profit_loss_<pack>`, with their translations.

| Pack | Balance sheet | Profit and loss |
|---|---|---|
| `be` | Abbreviated model of the Royal Decree of 29 April 2019 (codes 20/58, 10/49) | Abbreviated model (9900 gross margin to 9905 result to appropriate) |
| `fr` | PCG système de base, bilan (ANC 2014-03, art. 821-1 and following) | PCG système de base, compte de résultat en liste |
| `lu` | Abridged balance sheet, eCDF references 1101 to 1405 | Abridged profit and loss, items 1 to 18 |
| `nl` | Besluit modellen jaarrekening, model A (small entities) | Model E with gross margin (brutomarge) |
| `gb` | Companies Act formats, balance sheet format 1 (net assets) | Profit and loss account format 1 |

For Belgium, France and Luxembourg the lines select accounts by code prefix, because their charts are statutory. For the Netherlands and the United Kingdom they select by prefix with the account type as a fallback, so accounts you add yourself still land on a sensible line. Every account belongs to exactly one line per report: an account tag wins, then the longest matching code prefix, then the account type. A company without a pack layout gets a generic layout grouped by account type.

To move an account to another line, add a tag to the account's `tags` and the same tag to that report line's `account_tags`: a tag beats any prefix. The packs are starter data: have an accountant review the layout before filing.

## Fiscal years

A fiscal year (`/accounting/fiscal_years`) is the period the annual accounts cover. Create the year containing a date from the company's year end (`fiscal_year_end_month` and `fiscal_year_end_day`):

```http
POST /accounting/actions/fiscal_year_ensure
{"company_id": 7, "date": "2026-06-15"}
```

It returns the id of the existing year, or creates it (named `2026`, or `2025/2026` when it straddles two calendar years). For an irregular first or last year, create the row directly with `name`, `starts_on` and `ends_on`; years cannot overlap. The `state` moves from `open` to `closing` to `closed` through actions only.

## Year-end closing

Closing a year moves every income and expense balance to equity and locks the period.

```http
POST /accounting/actions/fiscal_year_prepare_close
{"fiscal_year_id": 12}
```

This optional step marks the year `closing` and returns a checklist: draft entries and unreconciled bank statement lines dated in the year, earlier years still open, and the result so far.

```http
POST /accounting/actions/fiscal_year_close
{"fiscal_year_id": 12}
```

The close is refused while an earlier year is open (`previous_year_open`) or draft entries are dated in the year (`draft_entries`). It then:

1. posts the closing entry in the miscellaneous journal on the last day of the year, crediting or debiting each income and expense account to zero against the result account;
2. sets the company's `books_locked_until` to the year end, so nothing more can be posted in the year (`period_locked`);
3. marks the year `closed` and emits `accounting.fiscal_year.closed`.

The result account comes from the pack: 140 (or 141 for a loss) in Belgium, 120 or 129 in France, 142 in Luxembourg, 0049 in the Netherlands and 301000 retained earnings in the United Kingdom. Pass `result_account_id` (an equity account) to use another one. The response gives `closing_entry_id`, `result` and `books_locked_until`.

No opening entry is created for the next year. Balance-sheet balances are always read cumulatively, so they carry forward on their own; an opening entry would count them twice.

## Reopening a year

An administrator can reopen a closed year, for example to book a late invoice:

```http
POST /accounting/actions/fiscal_year_reopen
{"fiscal_year_id": 12, "reason": "late supplier invoice"}
```

The closing entry is reversed on the year end, the lock date returns to its value before the closing (at most the day before the year starts) and the year is `open` again; `accounting.fiscal_year.reopened` is emitted. Reopening is refused while a later year is closed (`next_year_closed`): reopen the latest year first. While a year is closed, the lock date cannot be moved back into it by hand.

---
