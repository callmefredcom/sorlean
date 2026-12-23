# Bank reconciliation

SORlean brings your bank transactions in — from statement files or straight from the bank — proposes the invoice, payment or rule each one settles, with the reasons, and reconciles the certain ones by itself. Every step is a database action, so the same work can be done from the API, a script or an AI agent.

## The reconciliation screen

In the workspace, **Bank** (left menu) shows the statement lines of one bank account: those still to reconcile by default, or all of them.

- **Import statement** reads a camt.053, CODA, MT940, OFX, CSV or JSON file and adds its lines (lines already imported are skipped). A warning appears when the statement's opening balance plus its lines does not give its closing balance.
- Selecting a line shows its date, label, counterparty, account and structured reference, then the **suggested matches**, best first, each with a score out of 100 and the reasons ("Structured reference matches INV/2026/00012", "Amount equals the open balance"). **Reconcile** applies one.
- **Match by hand** lists the open items of a customer or vendor so you can tick several, or books the whole line to an account (bank fees, interest).
- **Auto-reconcile** first shows how many lines have one clear match scoring 90 or more, then reconciles them. A reconciled line can always be undone.
- **Connect a bank feed** links the account to the bank through PSD2 so lines arrive without files (see [Bank feeds](#bank-feeds)).

Use the arrow keys to move through the lines. Sample files for every format are in the demo under `/app/assets/samples/bank/`.

<!-- Workstream F: bank statement import. Sections for client/public/docs/accounting.md; the last line is for whats-new.md. -->

## Importing bank statements

`accounting.bank_statement_import` reads the file your bank gives you and turns it into a draft bank statement with its lines, ready to reconcile. It takes the six formats banks and bank feeds use:

| Format | `format` value | What it is |
|---|---|---|
| ISO 20022 camt.053 | `camt053` | The XML end-of-day statement of SEPA banks (versions 001.02 to 001.08). |
| CODA | `coda` | The Belgian coded statement (Febelfin standard 2.6), 128-character records. |
| MT940 | `mt940` | The SWIFT customer statement, still offered by most banks. |
| OFX | `ofx` | Open Financial Exchange 1.x and 2.x, the Money/Quicken download. |
| CSV | `csv` | Any spreadsheet export, with a column mapping. |
| JSON | `json` | The neutral format bank feeds produce. |

Leave `format` out and SORlean recognises it from the content. Send the file as text:

```http
POST /accounting/actions/bank_statement_import
{"journal_id": 3, "content": "<?xml version=\"1.0\" ...", "filename": "camt053-2026-12-15.xml"}
```

The answer lists what was created:

```json
{"format": "camt053",
 "statements": [{"id": 1001, "reference": "2026-12-15-287", "date": "2026-12-15", "lines": 6,
                 "opening_balance": 48215.37, "closing_balance": 51989.47, "balance_ok": true}],
 "imported": 6, "duplicates": 0, "skipped": 0, "warnings": []}
```

For each transaction, the line gets its date, amount, label, the counterparty's name and account (IBAN), the bank's transaction id and a structured payment reference when there is one. When the counterparty's IBAN is the bank account of exactly one party (`core.party_bank_account`), the line gets that party. The file itself is kept as an attachment of the statement.

- **Duplicates.** A transaction is skipped when the journal already has one with the same bank transaction id. When a file carries no id, the key is a hash of the date, amount, reference and counterparty, so importing the same CSV twice adds nothing, and two identical payments in one file still count as two. Overlapping exports are therefore safe.
- **Wrong account.** When the journal has a bank account (`journal.bank_account_id`), a file for another account is refused with `statement_account_mismatch`, and a file in another currency with `statement_currency_mismatch`. Nothing is written in either case.
- **Foreign currency.** The line amount is always in the account's currency. When the bank reports the original amount in another currency (camt.053 instructed amount, OFX `CURRENCY`/`ORIGCURRENCY`, or the JSON `foreign_amount`), it is kept in `foreign_amount` and `foreign_currency_id`.
- **Skipped entries.** Entries that are not booked (pending camt.053 entries), the detail records of a grouped CODA movement and CSV rows without a readable date or amount are counted in `skipped` and explained in `warnings`.

Other errors: `journal_not_bank`, `bank_file_empty`, `bank_file_too_large` (over 20 MB), `bank_format_unknown`, `bank_format_unsupported` (camt.052 and camt.054 are intraday reports, not statements) and `bank_file_invalid` with what is wrong. Event: `accounting.bank_statement.imported`.

> [!TIP]
> Sample files for every format, with fictitious accounts and valid check digits, are in `/assets/samples/bank/`: `camt053.xml`, `coda.cod`, `mt940.sta`, `ofx.ofx`, `statement.csv` and `feed.json`. They hold the same six transactions, so each one imports to the same lines.

## Structured references in imported lines

Customers who pay with the invoice's structured reference make matching exact. The import recognises two kinds and checks their check digits before storing them in `bank_statement_line.structured_reference`:

- the Belgian structured communication (`+++123/4567/89012+++`, also written with `***`), stored as its 12 digits;
- the ISO 11649 creditor reference (`RF18 5390 0754 7034`), stored compact (`RF18539007547034`).

The reference comes from the field the bank reserves for it (camt.053 `CdtrRefInf`, CODA structured communication 101/102) or is found in the payment text. A reference with wrong check digits is not stored.

## CSV files and the column mapping

Most bank CSV exports import without any mapping: SORlean finds the header row, the delimiter (`;`, `,`, tab or `|`), the decimal mark and day-first dates, and recognises the usual column names in English, French, Dutch and German ("Date d'exécution", "Montant", "Bedrag", "Buchungstag", "Soll"/"Haben" ...). When it cannot, it answers `csv_columns_unknown` with the header it read. Pass `csv_mapping` to say how to read the file:

```http
POST /accounting/actions/bank_statement_import
{"journal_id": 3, "format": "csv", "content": "...",
 "csv_mapping": {"delimiter": ";", "decimal": ",", "date_format": "DD.MM.YYYY", "skip_rows": 1,
                 "columns": {"date": "Buchungstag", "label": "Text", "debit": "Soll", "credit": "Haben",
                             "counterparty_name": "Empfänger", "counterparty_account": "IBAN"}}}
```

| Key | Meaning |
|---|---|
| `delimiter` | `;`, `,`, `tab`, or a vertical bar. |
| `decimal` | `.` or `,`. |
| `date_format` | A PostgreSQL date template such as `DD/MM/YYYY` or `MM/DD/YYYY`. |
| `skip_rows` | Rows before the header row. |
| `has_header` | `false` when the file has no header; columns are then positions. |
| `columns` | `date`, `value_date`, `amount` or `debit` + `credit`, `label`, `counterparty_name`, `counterparty_account`, `reference`, `external_id`, `currency`, `account`: a header name or a 1-based position. |
| `account`, `currency`, `reference` | The account, currency and statement reference when the file does not say. |

A mapped column missing from the file is refused with `csv_column_missing`. A CSV file has no balances: its statement opens at the closing balance of the journal's previous statement, or has none, and you enter them before confirming.

## The bank feed JSON format

Bank feeds deliver transactions in one neutral JSON document, which you can also send yourself:

```json
{"account": {"iban": "BE16999000010174", "currency": "EUR"},
 "statement": {"reference": "2026-12-15-287", "date": "2026-12-15", "opening_balance": 48215.37, "closing_balance": 51989.47},
 "transactions": [
   {"external_id": "LERP26120100001", "booking_date": "2026-12-01", "value_date": "2026-12-01", "amount": 1512.50,
    "currency": "EUR", "label": "+++202/6000/01206+++", "counterparty_name": "GLOBEX CORPORATION",
    "counterparty_account": "BE78999000040486", "structured_reference": "202600001206", "details": {}}]}
```

`amount` is signed: positive for money in. `statement` is optional; without it the statement opens at the previous closing balance. A transaction in another currency than the account is converted at the rate of its date, keeping the original as the foreign amount; `foreign_amount` and `foreign_currency` give the original amount of a transaction the bank already converted.

## Bank statements and the balance chain

`accounting.bank_statement` holds one statement of a bank or cash journal: `reference`, `date`, `opening_balance`, `closing_balance`, the `source_format` and `file_name` it was imported from, the file (`attachment_id`), `line_count` and `balance_ok`, which is true when the opening balance plus the lines equals the closing balance. Lines point to it with `statement_id`.

A statement is a draft until you confirm it:

```http
POST /accounting/actions/bank_statement_confirm
{"statement_id": 1001}
```

Confirming checks the balance chain: the lines must add up (`statement_balance_mismatch`, `statement_balance_missing`), earlier statements of the journal must be confirmed first (`previous_statement_draft`), and the statement must open at the previous one's closing balance (`statement_chain_break`). A confirmed statement keeps its balances, dates and line amounts (`statement_confirmed`); its lines can still be reconciled and their labels corrected. A draft statement can be deleted with its lines, as long as none is reconciled, which undoes a wrong import. Event: `accounting.bank_statement.confirmed`.

SORlean matches bank statement lines with what the books already know: posted payments, open invoices and bills, and matching rules. Every suggestion comes with a score and the reasons behind it, and the lines it is sure about are reconciled automatically.

## Structured payment references

When a customer invoice is posted without a `payment_reference`, SORlean gives it a structured one, so the payment can be recognised on the bank statement. The company setting `payment_reference_scheme` decides which:

| Value | Reference | Example |
|---|---|---|
| `ogm` | Belgian structured communication, 10 digits plus a mod-97 check | `+++000/0000/12326+++` |
| `rf` | ISO 11649 creditor reference built from the invoice number | `RF70INV202600012` |
| `invoice_number` | The invoice number itself | `INV/2026/00012` |

Without the setting, companies in Belgium get `ogm` and all others `rf`. A reference you enter yourself is kept, and vendor bills keep the reference their supplier gave. The reference is printed on the invoice and sent in e-invoices.

Two read-only actions check a reference:

```http
POST /accounting/actions/ogm_valid
{"reference": "+++090/9337/55493+++"}
```

```http
POST /accounting/actions/rf_valid
{"reference": "RF18 5390 0754 7034"}
```

`ogm_valid` accepts the `+++`, `***` and bare 12-digit forms; `rf_valid` ignores spaces.

## Match suggestions

`bank_match_suggestions` ranks the ways to reconcile one statement line, best first. Each row has a `kind`, a `score` from 0 to 100, human-readable `reasons`, and what to pass to the reconciling action.

```http
POST /accounting/actions/bank_match_suggestions
{"line_id": 812, "limit": 5}
```

```json
[{"rank": 1, "kind": "open_items", "score": 100, "journal_entry_id": 3051, "journal_line_ids": [9120],
  "party_id": 10, "label": "INV/2026/00012 · Globex", "amount": 1210.00, "rule_id": null,
  "reasons": ["Structured reference +++000/0003/05144+++ matches INV/2026/00012", "Amount equals the open balance",
              "Counterparty account BE71096123456769 belongs to Globex", "Due on 2026-12-01"]}]
```

The candidates are:

- **payment**: a posted payment (or any posted entry on the bank account) of the same journal that is not yet on a statement line, for the same amount.
- **open_items**: an open invoice, bill or credit note, or two to four open items of the line's party that add up to the amount exactly (`journal_entry_id` is then null).
- **rule**: a matching rule whose conditions hold (`rule_id` is set).

What raises the score:

| Signal | Points |
|---|---|
| The line's structured reference equals the invoice's `payment_reference` | 60 |
| The label mentions the invoice number or reference | 40 |
| The amount equals the open balance (partial payment: 5) | 30 |
| The party: the line's own, or the owner of the counterparty IBAN | 15 |
| Otherwise, the counterparty name resembles the party's (trigram similarity) | up to 15 |
| The invoice is due within 30 days of the bank date | 5 |

A payment scores 50 for the amount, 25 for the party, 15 when booked within 3 days of the bank date (8 within 10 days) and 20 when the label mentions it. A combination of open items scores 55, plus 40 when the label names all of them. Rules score 95 (`auto_validate`), 75 (`auto_suggest`) or 50 (`manual`). Candidates below 30 are left out, and a reconciled line has no suggestions.

To reconcile with a suggestion, pass its `journal_line_ids` to `statement_line_reconcile`, or its `rule_id` to `matching_rule_apply`. Bank lines of posted payments are linked only when they add up to the statement line (`link_amount`) and no other statement line holds them (`link_used`). One bank credit can link several payments: `accounting.bank_statement_link` records every entry a statement line stands for; a write-off goes to an active account of the company that is not a bank account.

```http
POST /accounting/actions/statement_line_reconcile
{"line_id": 812, "journal_line_ids": [9120]}
```

## Automatic reconciliation

`bank_auto_reconcile` reconciles every unreconciled line of a bank journal whose best suggestion scores at least `min_score` (90 by default) and is unambiguous: the runner-up must score at least 10 points less. Two equal invoices of the same customer are therefore never picked at random. With `dry_run` nothing is booked and `proposed` lists what would be.

```http
POST /accounting/actions/bank_auto_reconcile
{"journal_id": 3, "min_score": 90, "dry_run": true}
```

```json
{"reconciled": 0, "remaining": 7, "failed": [], "applied": [],
 "proposed": [{"line_id": 812, "kind": "open_items", "score": 100, "label": "INV/2026/00012 · Globex", "journal_line_ids": [9120], "...": "..."}]}
```

A real run returns the reconciled lines in `applied` (with `reconcile_entry_id`), and lines that could not be booked in `failed` with the error; the others are kept. The daily job `accounting.bank_auto_reconcile` runs it on every bank, cash and credit-card journal with unreconciled lines. Each reconciled line emits `accounting.bank_statement_line.reconciled`.

## Matching rules

A matching rule books recurring lines that are not invoices, such as bank fees or interest. `match` holds the conditions, all of which must hold; `lines` the counterpart lines.

| Condition | Value | Holds when |
|---|---|---|
| `label_contains` | text or list of texts | the label contains one of them (case-insensitive) |
| `label_regex` | text | the label matches the regular expression (case-insensitive) |
| `amount_min`, `amount_max` | number | the signed amount is within the bounds (money in is positive) |
| `direction` | `in` or `out` | money comes in, or goes out |
| `journal_ids` | list of ids | the line is on one of these journals |
| `party_ids` | list of ids | the line's party, or its account holder, is one of these |
| `counterparty_account` | text or list | the counterparty IBAN is one of these (spaces ignored) |

Each counterpart line is `{"account_id", "percent" or "amount", "tax_ids", "label"}`, applied in order: `percent` takes that share of what is still unallocated (100 takes all of it), `amount` a fixed amount in the direction of the line. With `tax_ids` the amount includes the taxes: it is split into base and tax lines, with the report tags of the tax distribution. A remainder goes to the journal's suspense account.

```http
POST /accounting/matching_rules
{"name": "Bank fees", "trigger": "auto_validate",
 "match": {"label_contains": ["fees", "frais"], "direction": "out", "amount_min": -50},
 "lines": [{"account_id": 656, "percent": 100, "tax_ids": [2], "label": "Bank fees"}]}
```

`trigger` decides how the rule is used: `manual` rules are offered on request, `auto_suggest` rules are suggested, `auto_validate` rules are applied by the automatic reconciliation. A rule is checked when it is saved: an unknown condition is refused with `rule_match_unknown_key`, a malformed one with `rule_match_invalid`, a bad line with `rule_lines_invalid`, and an `auto_validate` rule needs at least one condition (`rule_match_empty`) and one line (`rule_lines_empty`).

```http
POST /accounting/actions/matching_rule_apply
{"line_id": 815, "rule_id": 4}
```

A fee of 12.10 with 21% deductible VAT is booked as 10.00 on the fees account and 2.10 on the VAT account, against the bank. A line that does not meet the rule's conditions is refused with `rule_not_applicable`.

## Undoing a reconciliation

`bank_line_unreconcile` puts a reconciled statement line back in the list:

```http
POST /accounting/actions/bank_line_unreconcile
{"line_id": 812}
```

- An entry booked for the line (against invoices, a write-off or a matching rule) is unmatched from the invoices and cancelled, which reopens them. When its period is locked or its journal is hash-chained, it is reversed today instead. The action returns `cancelled` or `reversed`.
- A line linked to an existing payment is simply unlinked, and the payment stays posted. The action returns `unlinked`.

It emits `accounting.bank_statement_line.unreconciled`.

## Bank feeds

> [!TIP]
> First time? Follow [Set up bank feeds](/docs/accounting-bank#set-up-bank-feeds) step by step.

A bank feed connects a bank journal to the bank itself, so statement lines arrive without a file. SORlean goes through Enable Banking, a PSD2 account information service: the account owner gives consent once at the bank, then each sync fetches the booked transactions and imports them exactly like a statement file in the `json` format. Lines already imported are skipped, so a sync can run as often as you like.

A feed lives in `accounting.bank_feed` (`GET /accounting/bank_feeds`). Its `state` tells you where it stands:

| State | Meaning |
|---|---|
| `pending` | Created, consent not given yet |
| `active` | Connected; syncs fetch transactions |
| `expired` | The consent ended or was withdrawn at the bank; connect again |
| `error` | The last sync failed; `last_error` says why, and the next successful sync clears it |
| `revoked` | Stopped for good; the journal can get a new feed |

### Find the bank

List the banks you can connect in a country. You need read access to accounting:

```http
GET /accounting/bank_feeds/institutions?country=BE
```

```json
[{"id": "BE:KBC", "name": "KBC", "country": "BE", "logo": "https://enablebanking.com/brands/BE/KBC/",
  "psu_types": ["personal", "business"], "bic": "KREDBEBB", "beta": false, "maximum_consent_days": 180}]
```

The list comes from Enable Banking and is kept for an hour per country. `id` is what you pass as `institution_id` when you create the feed.

### Create a feed

Create one feed per bank journal with `accounting_bank_feed_create`, giving the bank's `id` from the list (`<country>:<name>`):

```http
POST /accounting/actions/bank_feed_create
{"journal_id": 3, "provider": "enablebanking", "institution_id": "BE:KBC"}
```

The answer carries the new `feed_id` and the state `pending`. A journal that already has a live feed answers 422 `bank_feed_exists`; revoke the old one first.

### Connect to the bank

Connecting takes two calls around the bank's own consent page:

1. Start: `POST /accounting/bank_feeds/{id}/connect` with an empty body, or `{"valid_days": 90}` (1 to 180 days, the PSD2 maximum). The answer holds `consent_url`: send the account owner there.
2. The bank sends them back to the server's redirect URL with `code` and `state` in the query string. Post both to finish:

```http
POST /accounting/bank_feeds/42/connect
{"code": "8f1c…", "state": "c2a7…"}
```

The feed turns `active` and records the consent (`consent_reference`, `consent_expires_at`) and the accounts it covers (`accounts`). SORlean picks the account with the journal's IBAN, or the only account of the consent. When it cannot choose, the answer has `"needs_account": true`; pick one with `accounting_bank_feed_select_account` and a `uid` from `accounts`. The `state` value is single-use and tied to the feed, so a link opened twice or a forged answer is refused with 422 `consent_state_mismatch`.

Renew an expired consent the same way: call connect again on the same feed.

### Sync transactions

```http
POST /accounting/bank_feeds/42/sync
```

The body is empty: the feed decides what to fetch. The first sync asks for the last 90 days, later ones start three days before the last sync to catch late bookings. Only booked transactions are imported; pending card payments wait until the bank books them. The answer is the import result (`imported`, `duplicates`, `statements`) plus the feed, and `fetched` counts what the bank returned.

Each sync also reads the account's balances, so the statement can be confirmed with `accounting_bank_statement_confirm`, which checks the chain of balances:

- SORlean takes the **closing booked** balance (`CLBD`): the final booked balance at the end of a day. The statement then holds the lines booked up to that day and closes on that balance; later bookings come with the next sync.
- When the bank gives no closing booked balance, it takes the **interim booked** balance (`ITBD`) and the statement runs to today.
- Available and expected balances are never used: they include pending items or credit lines, so they never match booked transactions.
- The statement opens at the closing balance less the lines it holds. Lines imported by an earlier sync therefore do not unbalance it.
- When the bank gives no booked balance, the statement has no balances and the sync still imports the lines.

Syncing needs a call to the bank, so it does not run as a database job. Run it on demand from the app or from any external scheduler that calls the endpoint. Banks allow four fetches a day when the account owner is not present.

When something goes wrong, the feed keeps the reason and the endpoint answers with an error:

| Status | Code | What happened |
|---|---|---|
| 409 | `bank_feed_consent_expired` | The consent ended or was withdrawn at the bank; the feed turns `expired` |
| 422 | the import's code, e.g. `statement_account_mismatch` | The bank's data was refused; nothing is imported and the feed turns `error` |
| 422 | `bank_feed_not_active`, `bank_feed_account_missing` | The feed is not connected, or no account is chosen |
| 502 | `bank_feed_unreachable`, `bank_feed_provider_error` | Enable Banking could not be reached or refused the request |
| 503 | `bank_feed_unavailable` | The bank cannot answer now (rate limit); retry later |

A daily job (`accounting.bank_feed_expire`) marks feeds whose consent has ended as `expired`.

### Revoke a feed

`POST /accounting/bank_feeds/{id}/revoke` stops a feed for good and closes the consent at the bank. Imported lines stay, and the journal can get a new feed. The answer is the revoked feed plus `provider_session_closed`:

| Value | Meaning |
|---|---|
| `true` | The consent is closed at the provider, or was already gone |
| `false` | Closing failed; `provider_error` and the feed's `last_error` say why, and the feed stays revoked |
| `null` | The feed was never connected, so there was nothing to close |

The action `accounting_bank_feed_revoke` revokes the feed without contacting the bank, for example on a server without bank feed settings. The consent then ends at `consent_expires_at`, or earlier when the account owner withdraws it in their online banking.

### Before the first feed

An administrator registers SORlean with Enable Banking once and gives the server its credentials: see [Set up bank feeds](/docs/accounting-bank#set-up-bank-feeds) below. Until then, **Connect a bank feed** says that credentials are needed.

---

## Set up bank feeds

This is a one-time job for an administrator, then a one-time consent per bank account. It takes about fifteen minutes.

### 1. Create an Enable Banking account

Open https://enablebanking.com/sign-in/ and enter your email address. The account is created on the first sign-in; follow the one-time link Enable Banking emails you to reach its Control Panel.

### 2. Register SORlean as an application

Open https://enablebanking.com/cp/applications (the **API applications** page of the Control Panel's top menu) and fill in the **Add a new application** form:

| Field | What to enter |
|---|---|
| Environment | **Sandbox** for a first try (it has test banks); production later, see step 5 |
| Private key | Keep the default: your browser creates the key |
| Application name | For example "SORlean Northwind". Account owners see it on their bank's consent screen |
| Redirect URLs | Your SORlean return page: `https://<your server>/app/bank/callback` (for the local demo: `http://127.0.0.1:8090/app/bank/callback`) |

Press **Register**. Your browser saves the application's private key in your downloads folder; the file name is the application's ID, for example `aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.pem`.

> [!WARNING]
> The `.pem` file is the key to read your bank accounts. Move it out of the downloads folder to a protected place on the server, never into the project folder or a git repository, and never send it by email or chat.

> [!NOTE]
> If the Control Panel refuses a plain `http://127.0.0.1` redirect address, expose the server on a public https address (for example a tunnel) and register that address instead, followed by `/app/bank/callback`.

### 3. Give the server its credentials

Set these environment variables where the SORlean server runs, then restart it:

```bash
export ENABLEBANKING_APP_ID="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"   # the .pem file name, without .pem
export ENABLEBANKING_PRIVATE_KEY_FILE="/secure/path/enablebanking.pem"
export ENABLEBANKING_REDIRECT_URL="https://<your server>/app/bank/callback"  # exactly as registered in step 2
```

| Variable | Value |
|---|---|
| `ENABLEBANKING_APP_ID` | The application ID (the `.pem` file name without `.pem`) |
| `ENABLEBANKING_PRIVATE_KEY_FILE` or `ENABLEBANKING_PRIVATE_KEY` | The path of the `.pem` file, or its content as text |
| `ENABLEBANKING_REDIRECT_URL` | The return page, exactly as whitelisted on the application |
| `ENABLEBANKING_API_URL` | Optional; defaults to `https://api.enablebanking.com` |

The server signs its requests to Enable Banking with the private key, using the Python package `cryptography` (listed in `requirements.txt`).

### 4. Connect a bank account

1. In the workspace, open **Bank** and choose the bank journal at the top right.
2. Click **Connect a bank feed**, choose the country, then the bank from the list.
3. **Continue to the bank** opens your bank's own site. Log in there and approve read access to the account.
4. The bank sends you back to SORlean. The feed turns **active**; if the consent covers several accounts, SORlean asks which one belongs to this journal.
5. Click **Sync now**. The first sync fetches the last 90 days; later syncs overlap the previous one by three days, and lines already imported are skipped.

Then reconcile as usual: **Auto-reconcile** for the sure matches, the suggestions for the rest.

### 5. Move from the sandbox to your real accounts

The sandbox only knows test banks. To read your company's real accounts, Enable Banking gives restricted access to its production environment for accounts you link yourself; how to request it is explained at https://enablebanking.com/docs/api/linked-accounts/ (and the sandbox at https://enablebanking.com/docs/api/sandbox/). Register a production application the same way as in step 2, put its ID and key in the variables of step 3, restart, and connect the account again.

### 6. Keep it running

- **Sync every day automatically.** The database cannot call the bank itself, so let a scheduler (cron, a hosting platform's scheduled job) call the sync endpoint with the API key of a user allowed to write in accounting:

```bash
curl -X POST -H "Authorization: Bearer $KEY" "https://<your server>/accounting/bank_feeds/<feed id>/sync"
```

- **Renew the consent.** A bank consent lasts a limited time (90 days by default). The feed then shows **expired**; **Renew consent** repeats the visit to the bank, nothing else changes.
- **Stop a feed.** **Revoke** stops fetching and ends the consent at Enable Banking. Imported lines stay.

### When something goes wrong

| What you see | What to do |
|---|---|
| "The bank list needs the provider credentials" in the dialog | The variables of step 3 are missing on the server, or it was not restarted |
| "The redirect URL is not whitelisted" | `ENABLEBANKING_REDIRECT_URL` differs from the address registered in step 2 (protocol, host, port and path must match exactly) |
| "The bank did not give consent" after returning | The consent was cancelled or refused at the bank: connect again from **Bank** |
| "Which feed was this?" after returning | The consent was finished in another browser or a private window: start again from the same browser |
| The feed shows **expired** | Click **Renew consent** |
| The feed shows **error** | Hover the badge to read the last error, then **Sync now** again |

## Limits

- Combinations look at the 12 oldest open items of the line's party and at most 4 of them at a time, and they need an exact total.
- A payment is suggested only for its exact amount, and only within 90 days before or 30 days after the bank date.
- Suggestions score every open receivable and payable item of the company, so very large ledgers make them slower.

---
