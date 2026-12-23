# Countries, taxes and currencies

SORlean is multi-company, multi-currency and multi-country from the first table: each company keeps its own books in its own currency, with a chart of accounts, VAT rates and tax regimes installed from a localisation pack.

## Localisation packs

A pack is a JSON file (`packs/<country>.json`) holding a country's chart of accounts, taxes, tax regimes and default settings. Five ship with SORlean:

| Pack | Chart of accounts | VAT return | Accounts | Taxes | Tax regimes |
|---|---|---|---|---|---|
| `be` Belgium | Minimum standard chart, annex 1 to the Royal Decree of 21 October 2018 | SPF Finances grids 00–88 | 302 | 39 | 5 |
| `fr` France | Plan comptable général, règlement ANC n° 2014-03 | Form 3310-CA3 | 342 | 42 | 4 |
| `lu` Luxembourg | Plan comptable normalisé, Grand-ducal regulation of 12 September 2019 | eCDF TVA_DECM | 414 | 39 | 4 |
| `nl` Netherlands | Authored by SORlean (no statutory chart exists) | Belastingdienst rubrieken 1a–5g | 111 | 26 | 4 |
| `gb` United Kingdom | Authored by SORlean (no statutory chart exists) | HMRC VAT100 boxes 1–9 | 104 | 15 | 3 |

The EU packs carry the regimes *Domestic*, *Intra-Community*, *EU B2C* and *Extra-Community*; Belgium adds *Domestic reverse charge (contractor)*. The UK pack carries *Domestic*, *Overseas* and *Overseas business*.

## Built from official sources

Packs and reference data are generated, not typed in. `tools/build_reference_data.py` (standard library only) reads snapshots kept in `tools/refdata/` and writes the packs and `sql/90_reference_data.sql`:

- **Charts of accounts** for Belgium, France and Luxembourg are transcribed from the official legal texts, with their French, Dutch or German names and SORlean's English names.
- **Tax rates and VAT-return boxes** come from each tax authority's return form; the tax definitions and regimes are authored in the builder.
- **Countries, currencies and languages** come from Unicode CLDR 49.0.0 (names, currency symbols and decimals, number separators, writing direction), with calling codes from Google libphonenumber and postal address layouts from Google libaddressinput. That gives 251 countries, 152 currencies and 126 languages.
- **Country groups** come from the treaties and lists that define them: EU, EEA and SEPA.

`python3 -I tools/build_reference_data.py` rebuilds from the snapshots; `--fetch` refreshes the snapshots from their pinned upstream releases first. `packs/NOTICE` lists every source and licence. Adding a country means adding its chart and taxes to the builder, or writing a pack by hand in the same shape.

> [!NOTE]
> A pack is a well-sourced starting point for a company's books. Before you keep statutory books with it, have an accountant review the chart, the taxes and their return boxes for your business, and adjust them in the company's own accounts and taxes.

## Opening a company and installing a pack

Two actions set up a legal entity:

1. `core.company_open(name, country_code, currency_code, vat, parent_id)` creates the company and its party record, takes the country's currency unless you name another, and gives you access to it.
2. `accounting.load_pack(company_id, pack)` installs the pack. A company takes one pack; loading a second fails with `pack_loaded`.

```http
POST /accounting/actions/load_pack
Authorization: Bearer sor_xxxxxxxx
Idempotency-Key: 5f0c2b1e-8a4d-4c55-9a59-2a7d0f3e6b11
Content-Type: application/json

{"company_id": 4, "pack": { "...": "the content of packs/be.json" }}
```

A pack installs:

- **Accounts**, with translated names.
- **Taxes**, each with its rate, computation, tax point, and the **report tags** on base and tax lines that feed the VAT-return grids.
- **Tax regimes**, with their tax-to-tax and account-to-account replacement rules.
- **Journals**: `INV` customer invoices, `BILL` vendor bills, `BNK` bank, `CSH` cash, `MISC` miscellaneous and `EXCH` exchange differences, plus bank, cash and suspense accounts.
- **Defaults** in the company's settings: receivable, payable, income, expense, exchange gain and loss and stock valuation accounts, and the default sales and purchase taxes.
- **One report line per tag**, which together make the `tax_grids_<code>` report.

## Tax regimes

The tax regime of an order, invoice or bill is detected automatically when it is created, by `accounting.detect_tax_regime(company, party, shipping_party)`:

- The **country** is the delivery address's, else the party's; the **VAT number** is the account holder's.
- A regime matches on its country, its country group (EU…), an optional postal-code range and, for regimes that require it (intra-EU B2B), a VAT number on a foreign party.
- The **most specific** match wins: a named country before a group, a postal-code range before none, a regime requiring a VAT number before one that does not, a smaller group before a larger one.

Product lines take the product's taxes, else the company's default tax, then the regime maps them: a Belgian company invoicing a French business with a VAT number gets the 0% intra-Community goods tax instead of 21% VAT. On an invoice line, omit `tax_ids` to get these defaults, or send `[]` for no tax. You can call `accounting.detect_tax_regime` yourself to see which regime applies.

VAT numbers are normalised when saved and checked: check digits for Belgium and Luxembourg, format for the Netherlands, France, the United Kingdom and Germany. Addresses are laid out per country by `core.format_address`.

## The VAT return grids

`accounting.financial_report` evaluates a configured report for a period from posted entries. For a pack's VAT grids:

```bash
curl -X POST http://127.0.0.1:8080/accounting/actions/financial_report \
  -H "Authorization: Bearer sor_xxxxxxxx" -H "Content-Type: application/json" \
  -d '{"report": "tax_grids_be", "company_id": 1, "from": "2026-10-01", "to": "2026-12-31"}'
```

The result is one amount per grid (code, name, amount). It gives the totals you transcribe into the official return; it does not produce the authority's own layout or file the return electronically. Preparing and exporting the return, and checking VAT numbers against VIES, are on [VAT returns and VIES checks](/docs/accounting-vat).

## Multi-company

Every company-owned row carries a `company_id`, and row-level security shows only rows of the companies in the request. A user's companies are listed in `core.user_company`; each request may narrow them with the `X-Company-Ids` header, which the client's company switcher sets. Rows with no `company_id`, such as shared contacts, are visible to all companies. Branches are companies with a `parent_id`.

The demo has three: Northwind Trading in Belgium, Northwind France SAS and Northwind Trading UK Ltd, which keeps its books in pounds. Sign in as Olivia, the administrator, and switch companies in the top bar to see each set of books with its own chart and VAT rates.

## Multi-currency

- **Company currency.** Each company keeps its books in its own currency. Every document carries its currency and the rate frozen on it (`currency_rate`); journal lines in a foreign currency carry `foreign_amount` and `foreign_balance_due` next to the company-currency amounts.
- **Rates.** `core.set_rates` stores dated rates as units of each currency per one unit of the company currency, for one company or shared by all companies with that base currency. Feeding it daily from a rate source is yours to schedule.
- **Exchange differences.** Reconciling items in the same foreign currency matches them in that currency and posts the realised gain or loss automatically, in the `EXCH` journal; unreconciling reverses it.
- **Revaluation.** `accounting.revalue_open_items(company_id, as_of)` restates open foreign-currency receivables and payables and foreign bank balances at the closing rate, posts the unrealised gain or loss in one entry and reverses it the next day.
- **Anywhere.** Bank journals and price lists can be in any currency, and bank statement lines settle invoices across currencies.

A rates call, as the body of `POST /core/actions/set_rates`:

```json
{"rates": {"USD": 1.0842, "GBP": 0.8571}, "date": "2026-12-15"}
```

An invoice in one foreign currency paid in another is matched on company-currency amounts. Group consolidation translates each subsidiary's books into the parent's currency: see [Advanced taxes and consolidation](/docs/accounting-taxes).
