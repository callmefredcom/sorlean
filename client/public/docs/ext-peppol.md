# Peppol e-invoicing in PostgreSQL

For companies that must send and receive structured e-invoices over the Peppol network, such as every Belgian VAT-registered business since 1 January 2026 (the [guide to Peppol e-invoicing in Belgium](/guides/peppol-e-invoicing-belgium) explains the obligation). SORlean already writes Peppol BIS Billing 3.0 invoices and queues them. This extension connects that queue to a certified Peppol access point, receives supplier invoices into draft bills, and keeps every document sent or received as evidence. The database enforces the rules, so the web client, the API, scripts and AI agents all obey them.

## What Peppol e-invoicing requires

- **Structured invoices, not PDFs** (Belgian VAT Code, as amended for the mandate, with its Royal Decree of July 2025; EN 16931-1:2017): B2B invoices between Belgian VAT-registered businesses are issued in a structured electronic format. The default is Peppol BIS Billing 3.0, which implements the European standard EN 16931.
- **Sending and receiving** (Belgian mandate): a business must be able to receive structured invoices, not only send them. It needs a Peppol address, registered on the network by its access point.
- **Valid documents** (Peppol BIS Billing 3.0 rules; EN 16931 business rules): each document passes the official validation rules before it travels. A document that fails is rejected by the network or by the receiver.
- **A certified access point** (OpenPeppol, the four-corner model): documents travel between certified access points. A business connects through a provider, rather than joining the network itself.
- **Integrity and retention** (VAT Code, invoice retention rules): the invoice as sent or received is the original and is kept unchanged for the legal retention period. The add-on defaults to ten years, a company setting your accountant can confirm.
- **Next: e-reporting.** Belgium plans real-time reporting of invoice data to the tax administration from 2028. Keeping every document and its status in one queue prepares for it.

## What SORlean already does

The schema already produces the documents (see [Reminders, SEPA files and e-invoicing](/docs/accounting-collections#e-invoicing-peppol-and-factur-x)):

- `accounting.einvoice_ubl` turns a posted customer invoice or credit note into Peppol BIS Billing 3.0 UBL, with EN 16931 VAT categories and VATEX exemption codes.
- `accounting.einvoice_endpoint` finds each party's Peppol address: Belgian companies by enterprise number (scheme 0208), others by VAT scheme, or an explicit `party_terms.peppol_endpoint` or company setting `peppol_endpoint`.
- `accounting.einvoice_queue` stores the XML as an attachment and queues an `accounting.edi_document` in state `to_send`, emitting `accounting.edi_document.queued`.
- Documents that cannot be valid are refused before they are built: no country, no Peppol address, or several or fixed-amount taxes on one line.

What is missing is the network: sending the queue, tracking delivery, receiving, and validating with the official rules. That is this extension.

## How SORlean enforces it

| Requirement | Mechanism | SORlean objects reused |
|---|---|---|
| Send through an access point | the add-on's worker sends each `to_send` document to the provider with an idempotency key, and records the provider's document id | `accounting.edi_document`, `accounting.einvoice_queue`, `core.attachment` |
| Only valid documents leave | the provider's validation runs before sending; a failure puts the document in `error` with the rule that failed, and nothing is sent | `accounting.edi_document` (`state`, `error`, `response`) |
| Know whether it arrived | delivery status events move the document to `sent`, `accepted` or `rejected`; a rejected invoice reaches its owner as a notification | `core.emit`, `core.notification_rule` |
| Receive supplier invoices | each incoming document is stored unchanged, then turned into a draft vendor bill, matched to the supplier and to the purchase order | `accounting.edi_document` (`direction` `incoming`), `accounting.journal_entry` (`vendor_bill`), `purchasing.purchase_order` |
| No invoice booked twice | a unique key on supplier and invoice number refuses a duplicate, whatever channel it came through | the add-on's own index, `accounting.journal_entry.ref` |
| Keep the originals | the XML sent or received is an attachment that cannot be deleted inside the retention period | `core.attachment`, `core.company.settings` |

:::flow An invoice over Peppol
- action | Invoice posted | accounting.einvoice_queue builds the UBL
-> to_send
- auto | Validated and sent | the add-on's worker, with an idempotency key
-> provider document id
- event | Delivery status | webhook or polling
- state | Accepted | or rejected, with the reason
- auto | Supplier invoice in | stored as received, drafted as a vendor bill
- person | Accountant checks | matched to the PO, then posted
:::

## The access point we suggest: Recommand

Any certified Peppol access point with an API works, and the prompt below keeps the provider behind one small interface. We suggest [Recommand](https://recommand.eu) to start, for four reasons:

- **Certified and Belgian.** A certified Peppol access point and SMP based in Hasselt, with getting-started guides for Belgian companies (and for France, Germany, the Netherlands and Norway).
- **Built for platforms.** One account holds as many companies as you like, with one pooled document volume, which suits SORlean's multi-company design.
- **Free to test.** Playground teams behave like production but deliver nothing over the real network; each has its own API keys and webhooks, and can be connected to the official Peppol test network.
- **Public pricing.** At the time of writing: free up to 25 documents a month, then €99 a month for up to 1,000 documents and €0.10 for each one above; documents sent and received both count, with no setup fee. Check [their pricing page](https://recommand.eu/en/pricing) for current prices.

Its API is also open source ([recommand/recommand-peppol](https://github.com/recommand/recommand-peppol)). Alternatives: [e-invoice.be](https://e-invoice.be) (Belgian, pay per document, with a Python SDK) and [Storecove](https://www.storecove.com) (one API for Peppol and other national networks worldwide).

### Using Recommand with SORlean

1. **Create an account and a playground** at [app.recommand.eu](https://app.recommand.eu/signup). Everything below works in the playground first.
2. **Create an API key and secret** in the dashboard. Put them in the environment of the SORlean server, never in the database or the repository: `RECOMMAND_API_KEY`, `RECOMMAND_API_SECRET`, and `RECOMMAND_BASE_URL` (default `https://app.recommand.eu`).
3. **Register each company** that sends or receives, with its Peppol address (`0208:` followed by the Belgian enterprise number), and complete the company verification. The add-on stores Recommand's company id in the SORlean company's settings as `peppol_provider_company_id`.
4. **Choose how documents come in.** On a server with a public HTTPS address, register a webhook to `https://<your-sorlean>/peppol/webhook`. Without one, on a laptop for example, the worker polls the inbox every few minutes instead.
5. **Run the extension prompt below.** The agent builds the add-on and tests it against your playground.
6. **Go live** by swapping the playground key for a production key. Nothing else changes.

What the add-on calls, all with Basic authentication:

| When | Call | What SORlean does with it |
|---|---|---|
| Before sending | `POST /api/v1/verify` | checks the customer is on Peppol; if not, the document waits in `error` with a clear reason |
| Sending | `POST /api/v1/{companyId}/send`, the UBL from the queue, header `Idempotency-Key: edi-<document id>` | a retry can never send the same invoice twice; the returned document id goes in `external_id` |
| Delivery news | webhook event `document.delivery_status_changed` | moves the document to `sent`, `accepted` or `rejected` |
| A document arrives | webhook event `document.received` (with `documentId` and `companyId`), or `GET /api/v1/inbox` | fetches it with `GET /api/v1/documents/{documentId}`, stores it, drafts the bill, then calls `POST /api/v1/documents/{documentId}/mark-as-read` |
| Checking a document | `POST /api/v1/{companyId}/parse` | validates XML (a supplier's emailed invoice, for example) without sending it |

The webhook is only a signal. The add-on always fetches the document through the authenticated API, so a forged webhook can at most trigger a fetch of a document that does not exist.

## The extension prompt

```prompt
You are extending SORlean, a schema-first ERP where every business rule lives in PostgreSQL.
Read the SORlean base prompt (client/public/docs/agent-prompts.md, "The base prompt") for the project's
rules; its definition of done is for changes to SORlean itself, not for an add-on. Then read
client/public/docs/extending.md, especially "Add-ons with their own schema" and "Private add-ons",
client/public/docs/accounting-collections.md ("E-invoicing: Peppol and Factur-X"), server/worker.py, and
the example examples/addons/order_approval/.

TASK
Build the add-on addons/peppol/ that sends and receives Peppol BIS Billing 3.0 e-invoices through a certified
access point, starting with Recommand (docs.recommand.eu; read its API reference for the exact request and
response bodies before writing the client).

PACKAGING RULES (non-negotiable)
- Everything lives in the add-on, in its own schema "peppol": addons/peppol/migrations/0001_peppol.sql (versioned and
  checksummed: never edit it once applied, later changes go in 0002_...), addons/peppol/addon.py,
  addons/peppol/tests/peppol.sql and addons/peppol/README.md. Migrations run in one transaction, without a user.
- Never alter a SORlean table, function, trigger, policy or grant: an upgrade compares SORlean's schemas with a
  fresh install and refuses on any difference. Rows you add to core.role, core.role_grant, core.hook, core.job
  and core.setting_definition are data, and allowed. React to SORlean through rows in core.hook (a hook that
  raises refuses the action and rolls back its whole transaction, including anything the hook wrote), refuse
  with core.fail, check permissions with core.require, core.require_row and core.perm_scope, and announce with
  core.emit. Where SORlean emits no event you could hook, say so in the README instead of working around it.
- If public.sorlean_addon_migration exists, check it for sibling compliance add-ons
  (gmp, qms, food, gdpr, nis2, isms, aiact, sox, ifrs15) and reuse their objects (for example sox's approval
  rules for vendor bills) rather than duplicating them. Say what you reused, or that none was installed.
- core.apply_conventions() only covers SORlean's own schemas. On every peppol table, attach SORlean's trigger
  functions yourself (core.touch; core.audit where the table must be audited; core.guard_action_only for
  [action-only] columns; core.soft_delete for a trash), enable row-level security with a select policy for
  erp_api on company_id and core.perm_scope('peppol', 'read'), and grant erp_api select only. Functions that change
  data are security definer with set search_path = pg_catalog, public, and check permissions themselves.
- The gateway and openapi/ only serve SORlean's schemas. Expose your actions through addons/peppol/addon.py with one
  route, POST /peppol/actions/{name}, that authenticates with core.begin_request, takes the caller's database role
  and calls only peppol functions whose comment starts with "@action" (see examples/addons/order_approval/addon.py).
  Actions declare SET app.action = 'on' when they write and need no [when ...] clause. Name them
  <entity>_<verb>, like SORlean's own.
- Per-company settings go in core.company.settings, with their keys registered in core.setting_definition.
- core.purge_trash only purges tables with a deleted_at column, and skips a row whose delete raises
  foreign_key_violation (SQLSTATE 23503); any other error aborts the whole purge. A trigger that refuses an
  early delete on a peppol table therefore raises 23503. core.purge_activity deletes audit entries and events after
  activity_retention_days: copy into peppol whatever you must keep longer.
- SORlean stores no TOTP secret and has no second-factor check. If a requirement needs one, add an enrolment
  action, keep the shared secret out of every API grant, verify RFC 6238 in SQL with pgcrypto's hmac(), accept
  each time step once, and test against the RFC test vector.
- In anything you hash, write times as UTC text or epoch seconds: to_jsonb(timestamptz) follows the session
  time zone.

REQUIREMENTS
1. Provider interface. All provider calls go through one small Python module, addons/peppol/provider.py,
   with one class per provider (start with Recommand) and the operations verify_recipient, send, status,
   fetch, mark_read and parse. Credentials come from the environment (RECOMMAND_API_KEY,
   RECOMMAND_API_SECRET, RECOMMAND_BASE_URL), never from the database, and never appear in logs, errors or
   responses. Each company's provider company id is the company setting peppol_provider_company_id.
2. Sending. A worker loop in the add-on picks accounting.edi_document rows with direction 'outgoing',
   format 'peppol_bis3' and state 'to_send', a few at a time with for update skip locked. For each: verify
   the recipient; send the stored UBL attachment unchanged with the header Idempotency-Key: edi-<id>; store
   the provider's document id in external_id, the request summary in request and the answer in response;
   set state 'sent' and sent_at. A recipient not on Peppol, or a validation failure, sets state 'error'
   with a plain-language reason in error and sends nothing. A network failure leaves the row in 'to_send'
   for the next round, with the attempt recorded. Write the state changes through peppol actions, not
   direct updates.
3. Delivery status. Map the provider's delivery events to 'accepted' or 'rejected' (keep the provider's
   category and message in response). A rejection emits peppol.document.rejected, so a notification rule
   can tell the invoice's owner.
4. Receiving. A route POST /peppol/webhook in addon.py accepts document.received and
   document.delivery_status_changed events. It treats the body as a signal only: it answers 200 at once,
   and the worker fetches the document through the authenticated API (a forged webhook can then do no
   harm). Without a public address, the worker polls GET /api/v1/inbox instead (setting
   PEPPOL_RECEIVE=poll). Each incoming document is stored as an accounting.edi_document with direction
   'incoming', the XML unchanged as an attachment with its SHA-256, and then marked as read at the
   provider. A document is stored once, by provider document id, however many times it is announced.
5. Draft vendor bill. Action peppol.incoming_draft_bill(edi_document_id) reads the stored UBL and creates a
   draft accounting.journal_entry of type 'vendor_bill': the supplier found by Peppol address
   (accounting.party_terms.peppol_endpoint or accounting.einvoice_endpoint of its VAT number), then by VAT
   number; the supplier's invoice number in ref; the dates, currency and lines with their taxes mapped from
   the EN 16931 VAT categories (accounting.einvoice_tax shows the outgoing mapping). When the document
   names an order reference that matches a purchasing.purchase_order of that supplier, link the bill to it
   like purchasing.order_create_bill does. Anything that cannot be matched leaves the bill in draft with a
   message saying what to check; never post automatically. The bill links back to its edi_document.
6. No duplicates. The same supplier invoice number from the same supplier cannot become two bills, whether
   it arrived over Peppol, by email or was typed in: enforce it in peppol with a unique key and a hook, and
   refuse with a message naming the existing bill.
7. Retention. An edi_document's attachment, sent or received, cannot be deleted for 10 years from the
   invoice date (company setting peppol_retention_years, default 10), following the packaging rules for
   refusals.
8. Readiness check. Read-only action peppol.company_readiness(company_id) lists what blocks a company from
   sending and receiving: no Peppol address, no provider company id, no verified registration, customers
   without a Peppol address on open invoices.

DELIVERABLES
- addons/peppol/migrations/0001_peppol.sql, addons/peppol/addon.py (the webhook route and the action
  route), addons/peppol/provider.py and addons/peppol/worker.py. The migration's header holds a traceability
  matrix: requirement -> control -> test.
- SQL tests in addons/peppol/tests/peppol.sql for the database rules (state changes only through actions,
  duplicate refusal, retention, the draft bill from a stored sample UBL, supplier and order matching).
- Python tests in addons/peppol/tests/test_provider.py with a fake provider (no network): idempotent send,
  a network failure leaves the document queued, a rejected delivery, a forged webhook fetches nothing, an
  announced document is stored once.
- A script addons/peppol/tests/playground.py that runs one real round trip against a Recommand playground
  when RECOMMAND_API_KEY is set, and skips otherwise.
- addons/peppol/README.md: setup at the provider, environment variables, company settings, webhook or
  polling, going live, and the matrix.

FINISH
Test on a scratch database, never on one you use:
  ./test.sh <scratch_db>
  DATABASE_URL="host=$PGHOST dbname=<scratch_db> user=$PGUSER" python server/bootstrap.py addons
  psql -v ON_ERROR_STOP=1 -d <scratch_db> -f addons/peppol/tests/peppol.sql
  python addons/peppol/tests/test_provider.py
The tests create their own fixtures (companies, users, products, records) rather than relying on demo data, and
expect a freshly loaded database; in the test header, call set_config before set role. Report the results
honestly, failures first. Never print the API key or secret. Do not weaken any existing policy or test to make
yours pass. If a requirement cannot be met without altering SORlean itself, stop and explain the conflict
instead of working around it.
```

## What it does not cover

- **Becoming an access point.** SORlean connects to a certified provider; it does not join the Peppol network itself, which needs OpenPeppol membership and certification.
- **Your Peppol registration.** Registering and verifying each company is done once, with the provider.
- **E-reporting.** The real-time reporting Belgium plans for 2028 is not built yet. The queue keeps what it will need.
- **Invoices to consumers.** Peppol addresses businesses and public bodies. Consumer invoices keep their current channel.
- **Tax advice.** This page explains the mandate in plain language. Your accountant decides how it applies to you.

## After you run it

1. Run `peppol.company_readiness` for each company and fix what it lists.
2. In the playground, send one invoice and receive one, and watch the documents move through `to_send`, `sent` and `accepted`.
3. Send the same supplier invoice twice and check the second one is refused.
4. Swap the playground key for a production key, and register the webhook on your public address.

## Related extensions

- [SOX internal controls](/docs/ext-sox), for approval and segregation of duties on vendor bills.
- [GDPR](/docs/ext-gdpr), since invoices carry personal data of sole traders.
- [All extension prompts](/docs/extensions)
