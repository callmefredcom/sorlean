# Reminders, doubtful receivables, SEPA files and e-invoicing

Overdue invoices move through dunning levels with letters and fees and are provided for when they become doubtful, vendor payments and direct debits leave as SEPA files, and invoices go out as Peppol or Factur-X e-invoices.

## Payment reminders (dunning)

Dunning chases overdue customer invoices step by step. You define a ladder of levels per company in `accounting.dunning_level`, and a daily run moves every overdue invoice up to the level its age calls for, sends one letter per customer and books any reminder fee.

Each level has a `sequence` (1, 2, 3 ...), the `days_overdue` from which an invoice reaches it, an optional `fee_amount` with the `fee_account_id` it is credited to, a message `template_id`, `send_email` and `block_sales`. A higher sequence must need more days overdue; the database refuses anything else with `dunning_level_order`.

```http
POST /accounting/dunning_levels
{"sequence": 2, "name": "Second reminder", "days_overdue": 21, "fee_amount": 10, "fee_account_id": 754, "template_id": 31, "send_email": true}
```

Run it for a date with `accounting.dunning_run`. The job `accounting.dunning_run` does the same every day for each company that has active levels.

```http
POST /accounting/actions/dunning_run
{"company_id": 1, "as_of": "2026-12-16"}
```

The answer sums up the run: `parties_overdue`, `letters`, `invoices_moved`, `fees_posted`, `fee_total`, `paused`, `cleared`, `blocked` and `letters_by_level`.

What a run does:

- An invoice counts as overdue when one of its instalments is past due and still open. It moves to the highest level its days overdue reach. Levels only go up, and an invoice reaches each level once, so running twice on the same day sends nothing new.
- Each customer (account holder) with invoices moving gets one letter at the highest new level. The letter is rendered from the level's template and posted on the customer's record. When the level has `send_email`, it goes out as an e-mail to the customer's invoice address. Otherwise it stays an internal note.
- The level's fee is booked once per letter on the miscellaneous journal. The customer's receivable account is debited, so the fee is an open item the customer owes.
- `accounting.dunning` keeps each customer's standing: `level_id`, `total_overdue`, `oldest_due_on`, `next_action_on` and `is_blocked`. `accounting.dunning_entry` keeps the history of which invoice reached which level, with its letter and fee.
- Customers who have paid leave the ladder, and any sales block is lifted.
- Every letter emits `accounting.dunning.level_reached`, with the party, level, invoices, total, fee entry and message.

Templates can use `{{party_name}}`, `{{company_name}}`, `{{level_name}}`, `{{as_of}}`, `{{total_overdue}}`, `{{currency}}`, `{{fee_amount}}`, `{{invoice_list}}`, `{{oldest_due_on}}` and `{{days_overdue}}`.

To hold reminders during a dispute or a payment plan, pause them. Pass `null` as `until` to resume.

```http
POST /accounting/actions/dunning_pause
{"party_id": 412, "until": "2027-01-31"}
```

When a customer reaches a level with `block_sales`, confirming a new sales order for that customer fails with 422 `party_dunning_blocked` until the customer pays or is paused. Print the letter with `GET /accounting/dunnings/{id}/pdf`. It lists the overdue invoices, the open reminder fees and the account to pay to.

> [!NOTE]
> Reminder e-mails are queued as deliveries like any other message and sent by the background worker through the provider in `SORLEAN_EMAIL_PROVIDER`. Amounts are summed in company currency, and each invoice appears in its own currency.

## Doubtful receivables

Overdue invoices that may not be paid are provided for by age. Each company sets its rates in `accounting.bad_debt_rule`, for example 50 % from 90 days overdue and 100 % from 180 days; an invoice takes the rate of the rule with the most days that applies, on its open amount without tax (the VAT of an unpaid invoice is recovered from the tax authority, not lost).

- `accounting.bad_debt_assessment` lists the doubtful items at a date: invoice, partner, days overdue, open amount, base, rate and provision.
- `accounting.bad_debt_provision` brings the provision to that total at a date, usually each period end: it posts the difference on `bad_debt_expense_account_id` against `bad_debt_provision_account_id`, and a release to `bad_debt_release_account_id` when the total falls.
- `accounting.bad_debt_write_off` writes off what is left on an invoice that will not be paid, to `bad_debt_loss_account_id`, and settles the invoice. The next provision releases what was set aside for it. Recover its VAT through the country's procedure (a credit note, or the bad-debt relief on the VAT return).

The five localisation packs set the four accounts (Belgium: 409, 634, 6341 and 642).

```http
POST /accounting/actions/bad_debt_provision
{"company_id": 1, "as_of": "2027-12-31"}
```

## SEPA payment files

SORlean writes the XML files that banks accept for SEPA payments. A credit transfer (`pain.001.001.09`) pays vendors. A direct debit (`pain.008.001.08`) collects from customers under a signed mandate. Both follow the EPC customer-to-bank implementation guidelines.

First, give the bank journal its account: set `bank_account_id` on the journal to a company `core.party_bank_account` with a valid IBAN. Vendors need an active bank account. IBANs are checked with mod 97 and the SEPA country lengths. BICs, taken from `core.bank`, are checked by format and are optional. You can check either yourself with the read-only actions `accounting.iban_check` and `accounting.bic_check`.

A credit transfer only pays a vendor account that a second person has confirmed. Whoever enters or changes an IBAN, whether a person, an import or an agent, cannot confirm it. A colleague checks it with the vendor and calls `core.party_bank_account_trust`, which agents cannot call. Changing the account number, the bank or the party clears the confirmation, and a batch that would pay an unconfirmed account is refused with `bank_account_untrusted`.

Then group EUR payments that are not in a batch yet into a batch. Outbound payments make a credit transfer batch. Inbound customer payments make a direct debit batch.

```http
POST /accounting/actions/payment_batch_generate
{"company_id": 1, "journal_id": 3, "payment_ids": [901, 902, 903]}
```

The batch freezes the account, amount, end-to-end id and remittance text of each payment, and computes `payment_count` and `control_sum`. Only the batch actions write its lines. A payment's bank account must belong to its vendor. The export and `payment_batch_done` check that the lines still add up to the control sum and that every payment still has its batched amount (`batch_altered`), and that every line of a credit transfer still pays a confirmed account of its payee (`bank_account_changed`): an account corrected, replaced or deleted after the batch was made is not paid from the frozen line. Cancel the batch, have the corrected account confirmed, and generate a new one. A batch on its way to such an account is also named by `core.check_invariants()` (`batch_pays_unconfirmed`). Then export it:

```http
POST /accounting/actions/payment_batch_export
{"batch_id": 17}
```

```json
{"filename": "SEPA-2026-00017-261216101500.pain001.xml", "content_type": "application/xml", "content": "<?xml version=\"1.0\" ...", "attachment_id": 5521}
```

The file is also stored as an attachment of the batch. Its message id stays the same if you export it again, so the bank refuses a duplicate upload. Move the batch on with `payment_batch_mark_sent`, then `payment_batch_done`. When the batch is done, draft payments are posted at the execution date and mandates advance. Use `payment_batch_cancel` to release the payments of a draft or exported batch.

For direct debits, set `company.settings.sepa_creditor_id` to your creditor identifier. It is checked with mod 97. Record each mandate in `accounting.sepa_mandate` with the customer's bank account, the unique mandate `reference`, `signed_on`, the `scheme` (`CORE` or `B2B`) and the `sequence_type`. After the first collection, a `FRST` mandate becomes `RCUR`. One-off (`OOFF`) and final (`FNAL`) mandates are used up after their collection. `accounting.sepa_mandate_revoke` withdraws a mandate.

> [!NOTE]
> SORlean produces the file. You upload it to your bank yourself. Only EUR payments are accepted. Postal addresses are not included, so check with your bank if a counterparty's bank is outside the EEA.

## E-invoicing: Peppol and Factur-X

A posted customer invoice or credit note can be produced as a structured e-invoice under the European standard EN 16931. Two formats are available:

- `accounting.einvoice_ubl` returns Peppol BIS Billing 3.0 in UBL 2.1: an Invoice of type 380, or a CreditNote of type 381.
- `accounting.einvoice_cii` returns the UN/CEFACT Cross Industry Invoice used by Factur-X and ZUGFeRD, in the EN 16931 profile.

Both are read-only and return `{filename, content_type, content, format, endpoint}`.

```http
POST /accounting/actions/einvoice_ubl
{"journal_entry_id": 2231}
```

The document contains the following:

- The seller and buyer, with their VAT numbers and Peppol endpoint ids. The endpoint comes from `party_terms.peppol_endpoint` or `company.settings.peppol_endpoint` as `"scheme:id"`. Otherwise it is derived from the VAT number: Belgian companies by enterprise number (0208), other countries by their VAT scheme (99xx).
- Payment means with the company's IBAN.
- One VAT breakdown per category and rate, with exemption reasons where required.
- Line items with UN/ECE unit codes, and the totals, with settled amounts shown as prepaid.

Each tax maps to a VAT category: `S`, `Z`, `E`, `AE`, `K`, `G` or `O`. A rate above zero is `S`. For zero rates, the category is read from the tax's legal notes (intra-community supply, reverse charge, export, exempt ...). To set a category and exemption code explicitly, add a row to `accounting.einvoice_tax_category`.

To send an invoice, queue it:

```http
POST /accounting/actions/einvoice_queue
{"journal_entry_id": 2231, "format": "peppol_bis3"}
```

This stores the XML as an attachment of the invoice and creates an `accounting.edi_document` in state `to_send` for the format `peppol_bis3` or `factur_x`. It returns the document id and emits `accounting.edi_document.queued`. If the document is still waiting or has failed, queueing again regenerates it. A transmitted document is refused with `einvoice_already_sent`.

> [!WARNING]
> Transmission is not part of SORlean. A connector to a Peppol access point must pick up `to_send` documents and update their state. Several things are refused:
> - lines with more than one tax, or with fixed-amount taxes (`einvoice_unsupported_tax`)
> - documents without the countries (`einvoice_country_missing`) or Peppol addresses (`einvoice_endpoint_missing`) of both parties
>
> The CII XML is not embedded into the invoice PDF, so the PDF is not a Factur-X hybrid file.
