# VAT returns and VIES checks

SORlean fills in your periodic VAT return from the books, box by box, as the official form of your country lays it out. It keeps a record of every return you file and gives you the file to upload or post, and it can check a customer's or supplier's VAT number against the European Commission's VIES register.

## VAT return layouts

Each company files the return of its own country (the company's `country_id`). The layouts ship for five countries:

| Country | Form | Boxes | Rounding |
|---|---|---|---|
| Belgium | Periodic VAT return (SPF Finances, Intervat) | grids 00–03, 44–49, 81–88, 54–64, the totals XX and YY, 71/72, 91 | euros and cents |
| France | 3310-CA3-SD | lines A1–F8, 08/09/9B/T6/I1–I5 (base and VAT), 15–24, TD, 25–32 | nearest euro |
| Luxembourg | eCDF monthly or quarterly return | codes 012–022, 701–762, 458–461, 103–105 | euros and cents |
| Netherlands | Aangifte omzetbelasting | rubrieken 1a–4b (turnover and VAT), 5a–5g | whole euros, in your favour |
| United Kingdom | VAT100 / Making Tax Digital | boxes 1–9 | boxes 1–5 in pence, 6–9 in whole pounds rounded down |

A layout is data, not code. Each box is a row of `accounting.vat_return_box` with the box `code`, a `label`, a `source` and a `rounding`:

- **tags**: the box adds up the posted journal lines that carry one of its tax-report tags. The localisation pack puts these tags on every tax: on the base of each invoice line and on the tax lines. Credit notes count negative, so a credit note reduces the box of its invoice. A box can take only invoices or only credit notes (`documents`), which is how the French return reports credit notes on lines B5, F8, 15 and 21 instead of as negative amounts.
- **formula**: the box is computed from other boxes, for example Belgian grid 71 is `greatest({XX} - {YY}, 0)` and UK box 3 is `{1} + {2}`.
- **manual**: you enter the amount when you prepare the return, for example the Belgian December advance (grid 91), the French credit carried forward (line 22) or the Dutch small business reduction (5d).

Each country also has consistency checks in `accounting.vat_return_check`: for Belgium, grid 54 matches the rates applied to grids 01 to 03, grid 55 needs a base in grid 86 or 88, grids 63 and 64 stay within 21% of their credit notes, and 71 and 72 are never both filled. An `error` check blocks the submission; a `warning` is only reported.

## Compute a VAT return

`accounting.vat_return` computes the return of a company for any period. It changes nothing.

```http
POST /accounting/actions/vat_return
{"company_id": 3, "from": "2027-04-01", "to": "2027-06-30"}
```

The result lists every box with its section, label and amount, the computed totals, `net_due` (what you pay; negative means the authority owes you) and the checks with `passed` true or false:

```json
{"result": {"country": "BE", "period": "2027-Q2", "currency": "EUR", "net_due": 61.50, "passed": true,
  "boxes": [{"code": "03", "label": "Transactions at 21%", "section": "II Outgoing transactions", "amount": 1000.00}, "..."],
  "checks": [{"code": "grid_55_base", "label": "Grid 55 needs a base in grid 86 or 88", "severity": "error", "passed": true}, "..."]}}
```

Amounts come from posted entries dated in the period, in company currency. Pass `manual` to fill the boxes entered by hand: `{"manual": {"91": 1200}}`. Any other box in `manual` is refused with `vat_box_not_manual`.

> [!NOTE]
> Reverse charge is handled from the tax definitions: an intra-EU acquisition or a reverse-charged service fills the base, the VAT due and the deductible VAT boxes at once (for example Belgian grids 86, 55 and 59).

## File a VAT return

A filed return is an `accounting.vat_filing`. Its amounts are frozen when you prepare it, so later entries never change what you filed.

1. Prepare the return. It is saved as a draft; preparing the same period again refreshes the draft.

   ```http
   POST /accounting/actions/vat_filing_prepare
   {"company_id": 3, "from": "2027-04-01", "to": "2027-06-30"}
   ```

2. Download the file (see the next section) and file it on the tax authority's portal.
3. Record the submission with the receipt you got:

   ```http
   POST /accounting/actions/vat_filing_mark_submitted
   {"vat_filing_id": 18, "reference": "INTERVAT-2027-000123"}
   ```

4. When the authority confirms it, record the acceptance with `accounting.vat_filing_mark_accepted` (`{"vat_filing_id": 18}`, optionally with a final `reference`). A submitted or accepted return stays on record: only a draft can be deleted.

Submitting a return refuses to go ahead when an error check failed (`vat_checks_failed`). It also moves the company's `tax_locked_until` to the end of the period: from then on, an entry carrying VAT tags dated on or before that day can no longer be posted or reset to draft (`tax_period_locked`). Untaxed entries are not affected.

To correct a period you already filed, prepare it again with `"amendment": true`. SORlean creates a new draft return linked to the original (`amends_filing_id`, `is_amendment`). Without the flag, preparing a filed period is refused with `vat_period_filed`, and a period that overlaps a filed one is refused with `vat_period_overlap`. If the correction needs new entries in the locked period, an accountant first moves `tax_locked_until` back on the company.

The events `accounting.vat_filing.prepared`, `accounting.vat_filing.submitted` and `accounting.vat_filing.accepted` let workflows and integrations react, for example to remind someone to pay the VAT due.

## Export files

`accounting.vat_return_file` renders the file of a prepared return from its frozen amounts and returns `{filename, content_type, content}`. It sends nothing.

```http
POST /accounting/actions/vat_return_file
{"vat_filing_id": 18}
```

| Country | Default format | What you get |
|---|---|---|
| Belgium | `intervat_xml` | An Intervat `VATConsignment` XML file for a calendar month or quarter, with the declarant's VAT number and address and one `Amount` per non-zero grid; upload it on Intervat |
| United Kingdom | `hmrc_json` | The JSON body of the HMRC Making Tax Digital call `POST /organisations/vat/{vrn}/returns` (`periodKey`, `vatDueSales` ... `finalised`) |
| France, Luxembourg, Netherlands | `json` | The form's official codes and amounts, the period and the declarant, to key in or hand to your filing software |

Pass `"format": "json"` to get the structured JSON for any country.

> [!WARNING]
> SORlean does not transmit returns. For the UK, the HMRC call needs your OAuth credentials and HMRC's fraud-prevention headers, which stay outside SORlean. Set the filing's `period_key` from your open obligation (`GET /organisations/vat/{vrn}/obligations`) before you export; without it the export fails with `period_key_required`.

## Check a VAT number in VIES

Before you invoice a business in another EU country without VAT, check that its VAT number is registered. The check uses the European Commission's VIES service and records the answer on the party.

```http
POST /accounting/vat_check
{"party_id": 42}
```

```json
{"party_id": 42, "vat": "BE0477472701", "valid": true, "name": "SA EXAMPLE", "address": "Rue de la Loi 16\n1000 Bruxelles",
 "checked_at": "2027-05-02T09:14:03+00:00", "request_identifier": null}
```

The party then carries `vat_valid`, `vat_checked_at`, `vat_registered_name` and `vat_registered_address`. Only the check can set them, and changing the party's VAT number clears them. You need write access to the party.

| Status | Code | Meaning |
|---|---|---|
| 422 | `vat_missing` | The party has no VAT number |
| 422 | `vies_not_applicable` | Not an EU or Northern Ireland number (VIES covers EU member states, with prefix EL for Greece, and XI) |
| 422 | `vat_invalid` | VIES rejected the number as malformed |
| 502 | `vies_unreachable`, `vies_error` | VIES could not be reached or answered unexpectedly |
| 503 | `vies_unavailable` | The member state's register is down for now; retry in a few minutes |

A number that VIES does not know is not an error: the answer is `"valid": false` and it is recorded. If you check numbers with another tool, record the outcome with `POST /core/actions/party_vat_verify` (`{"party_id": 42, "valid": true, "name": "...", "address": "..."}`).

## Adapt a layout

Layouts follow the official forms as published by the tax authorities. When a form changes, an accountant updates the rows of `accounting.vat_return_box` and `accounting.vat_return_check` for that country: add a box, change its tags or formula, or add a check. Formulas and checks accept box references written `{code}`, numbers, `+ - * /`, comparisons, `and`, `or`, `not`, `greatest`, `least` and `abs`; anything else is refused. To support another country, add its rows with the tags its localisation pack puts on taxes.

## Pro rata of deduction

A business with both taxed and exempt activities deducts only part of its input VAT. `accounting.vat_prorata_adjust` books the rest as a cost for a period: of the input VAT on vendor documents dated in it, only the percentage given stays deductible; the rest moves to `vat_non_deductible_account_id`, with the tags of its return box, so the deductible VAT reported falls with it. Run it with the provisional rate each period and with the definitive rate over the whole year: each run books only the difference with the earlier runs inside its period.

```http
POST /accounting/actions/vat_prorata_adjust
{"company_id": 4, "from": "2027-01-01", "to": "2027-12-31", "percent": 75}
```

Cash-basis taxes (a `tax_point` of `payment`) are reported when the invoice is paid: the release entry carries the return tags, with the sign of the invoice or bill it comes from. A Luxembourg return prepared for a whole year is the annual return (`TVA_DECA` in the JSON export).

## Limits

- The Luxembourg layout covers the main codes of the periodic return; the annual return uses the same codes, and its detailed exemption codes are entered as manual lines.
- The French layout covers mainland rates and imports; overseas departments, Corsica, petroleum products and the assimilated taxes of annex 3310-A are entered as manual lines or outside SORlean.
- The EC sales list, the Belgian annual customer listing and the Intrastat declarations are not produced.

---
