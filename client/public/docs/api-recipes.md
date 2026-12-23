# API recipes

Complete walkthroughs with curl against the demo: quote to cash, purchase to pay, a stock count, a workflow and the assistant. Each step was run against a freshly loaded demo database; ids and numbers in the sample output will differ on yours.

## Before you start

Start the demo (see [Run and configure the demo](/docs/demo)), then set two shell variables. Take a key from the sign-in page or from `GET /demo/users`, which a local demo serves on loopback only. The recipes use the administrator, so every domain is open; any user with the right roles gets the same answers.

```bash
BASE=http://127.0.0.1:8090        # the port you gave ./demo.sh (default 8080)
KEY=sor_xxxxxxxx                 # the admin key of your demo
api() { curl -sS -H "Authorization: Bearer $KEY" -H "X-Company-Ids: 1" \
             -H "Content-Type: application/json" "$@"; }
```

The `api` helper sends the key, scopes every call to company 1 (Northwind Trading, Belgium) and declares JSON bodies. The recipes use `jq` to pick ids out of responses.

```bash
api "$BASE/me" | jq -c '{login: .user.login, roles, company_ids}'
# {"login":"admin","roles":["admin"],"company_ids":[1]}
```

## Quote to cash

### 1. Create a customer

```bash
BE=$(api "$BASE/core/countries?code=BE&fields=id" | jq '.data[0].id')
CUST=$(api -X POST "$BASE/core/parties" -H "Idempotency-Key: party-acme" \
  -d "{\"name\": \"Acme Offices SRL\", \"is_customer\": true,
       \"email\": \"billing@acme.example\", \"country_id\": $BE}" | jq '.id')
```

The `Idempotency-Key` makes the call safe to retry: a second identical call returns the same party instead of creating another.

### 2. Find a product variant

Products are what you sell; variants are what you stock and put on lines.

```bash
PRODUCT=$(api "$BASE/catalog/products?q=monitor%20arm&fields=id,name" | jq '.data[0].id')
VARIANT=$(api "$BASE/catalog/variants?product_id=$PRODUCT&fields=id,sku" | jq '.data[0].id')
api -X POST "$BASE/inventory/actions/available" -d "{\"variant_id\": $VARIANT}" | jq -c
# {"result":[{"on_hand":66,"forecast":66,"incoming":0,"outgoing":0,"reserved":0,"available":66}]}
```

### 3. Write the quotation and its lines

```bash
ORDER=$(api -X POST "$BASE/sales/sales_orders" -H "Idempotency-Key: quote-acme-1" \
  -d "{\"party_id\": $CUST}" | jq '.id')
api -X POST "$BASE/sales/sales_order_lines" \
  -d "{\"order_id\": $ORDER, \"variant_id\": $VARIANT, \"quantity\": 3}" \
  | jq -c '{id, unit_price, net_amount, gross_amount}'
# {"id":380,"unit_price":139.000000,"net_amount":417.00,"gross_amount":504.57}
api "$BASE/sales/sales_orders/$ORDER?fields=name,state,net_total,tax_total,gross_total" | jq -c
# {"name":"S00116","state":"draft","net_total":417.00,"tax_total":87.57,"gross_total":504.57}
```

You sent a party, a variant and a quantity. The price, the 21% Belgian VAT, the totals and the number came from the server.

### 4. Confirm, deliver, invoice

```bash
api -X POST "$BASE/sales/actions/order_confirm" -H "Idempotency-Key: confirm-acme-1" \
  -d "{\"order_id\": $ORDER}" | jq -c
# {"result":"S00116"}

TRANSFER=$(api "$BASE/inventory/transfers?group_key=sales.sales_order:$ORDER&fields=id,name,state" | jq '.data[0].id')
api -X POST "$BASE/inventory/actions/transfer_validate" -d "{\"transfer_id\": $TRANSFER}"
api "$BASE/sales/sales_orders/$ORDER?fields=delivery_status,invoicing_status" | jq -c
# {"delivery_status":"full","invoicing_status":"to_invoice"}

INVOICE=$(api -X POST "$BASE/sales/actions/order_create_invoice" -H "Idempotency-Key: invoice-acme-1" \
  -d "{\"order_id\": $ORDER}" | jq '.result')
api -X POST "$BASE/accounting/actions/journal_entry_post" -d "{\"journal_entry_id\": $INVOICE}" | jq -c
# {"result":"INV/2026/00077"}
```

Confirming reserved the stock and created the delivery (an `inventory.transfer` whose `group_key` points back at the order). Validating it shipped the goods. The invoice is a journal entry of type `customer_invoice`; posting gives it its number.

### 5. Register the payment

```bash
BANK=$(api "$BASE/accounting/journals?code=BNK&fields=id" | jq '.data[0].id')
api -X POST "$BASE/accounting/actions/register_payment" -H "Idempotency-Key: pay-acme-1" \
  -d "{\"journal_entry_ids\": [$INVOICE], \"journal_id\": $BANK}" | jq -c
# {"result":106}
api "$BASE/accounting/journal_entries/$INVOICE?fields=name,state,gross_total,payment_status,balance_due" | jq -c
# {"name":"INV/2026/00077","state":"posted","balance_due":0.00,"gross_total":504.57,"payment_status":"paid"}
```

Without `amount`, the payment settles the full balance. The result is the id of the new payment.

### 6. See the accounting and download the PDF

```bash
api "$BASE/accounting/journal_lines?journal_entry_id=$INVOICE&order=-debit&expand=account_id&fields=account_id,debit,credit" \
  | jq -c '.data[] | {account: .account.code, debit, credit}'
# {"account":"400000","debit":504.57,"credit":0}
# {"account":"700000","debit":0,"credit":417.00}
# {"account":"451000","debit":0,"credit":87.57}

api -o invoice.pdf "$BASE/accounting/journal_entries/$INVOICE/pdf"
```

You wrote only the product line; the receivable and tax lines were derived. The PDF arrives as `application/pdf` named after the invoice number (`INV-2026-00077.pdf`). Quotations, purchase orders and delivery slips download the same way from `/sales/sales_orders/{id}/pdf`, `/purchasing/purchase_orders/{id}/pdf` and `/inventory/transfers/{id}/pdf`. Without the Typst binary the endpoints answer 503 `pdf_unavailable`.

## Purchase to pay

```bash
VENDOR=$(api -X POST "$BASE/core/parties" \
  -d "{\"name\": \"Chairworks BV\", \"is_supplier\": true, \"country_id\": $BE}" | jq '.id')
PO=$(api -X POST "$BASE/purchasing/purchase_orders" -H "Idempotency-Key: po-chairworks-1" \
  -d "{\"party_id\": $VENDOR}" | jq '.id')
api -X POST "$BASE/purchasing/purchase_order_lines" \
  -d "{\"order_id\": $PO, \"variant_id\": $VARIANT, \"quantity\": 10, \"unit_price\": 210}"
api -X POST "$BASE/purchasing/actions/order_confirm" -d "{\"order_id\": $PO}" | jq -c
# {"result":"P00018"}

RECEIPT=$(api "$BASE/inventory/transfers?group_key=purchasing.purchase_order:$PO&fields=id" | jq '.data[0].id')
api -X POST "$BASE/inventory/actions/transfer_validate" -d "{\"transfer_id\": $RECEIPT}"

BILL=$(api -X POST "$BASE/purchasing/actions/order_create_bill" \
  -d "{\"order_id\": $PO, \"bill_ref\": \"CW-2026-118\", \"bill_date\": \"2026-12-15\"}" | jq '.result')
api -X POST "$BASE/accounting/actions/journal_entry_post" -d "{\"journal_entry_id\": $BILL}" | jq -c
# {"result":"BILL/2026/00015"}
api -X POST "$BASE/accounting/actions/register_payment" -d "{\"journal_entry_ids\": [$BILL], \"journal_id\": $BANK}"
api "$BASE/accounting/journal_entries/$BILL?fields=name,type,state,gross_total,payment_status" | jq -c
# {"name":"BILL/2026/00015","type":"vendor_bill","state":"posted","gross_total":2541.00,"payment_status":"paid"}
```

Confirming the purchase order created the incoming receipt; validating it put ten units in stock; the bill covers what was received. `order_create_bill` also accepts `"post": true` to post in the same call.

## Count stock and ship it

A stock count sets the on-hand quantity of a variant at an internal location. The difference becomes a stock movement.

```bash
LOC=$(api "$BASE/inventory/warehouses?code=ANT&fields=stock_location_id" | jq '.data[0].stock_location_id')
api -X POST "$BASE/inventory/actions/adjust" \
  -d "{\"variant_id\": $VARIANT, \"location_id\": $LOC, \"counted_qty\": 40, \"reason\": \"Year-end count\"}" | jq -c
# {"result":627}
api -X POST "$BASE/inventory/actions/available" -d "{\"variant_id\": $VARIANT, \"location_id\": $LOC}" | jq -c
# {"result":[{"on_hand":40,"forecast":40,"incoming":0,"outgoing":0,"reserved":0,"available":40}]}
```

Deliveries come from confirmed orders, as in step 4 of quote to cash: list the order's transfers by `group_key`, then `transfer_validate`. Validation moves everything reserved, unless some movement lines are marked `picked`: then only those move. Whatever remains goes to a backorder transfer, whose id is the result, unless you send `"create_backorder": false`, which cancels the remainder. Other useful inventory actions are `transfer_confirm` (check availability again), `transfer_return` and `scrap`.

## Run a workflow and complete its task

An administrator (or anyone with admin level in the entity's domain) defines a workflow as rows; anyone who may change the record starts it.

```bash
WF=$(api -X POST "$BASE/core/workflows" \
  -d '{"entity": "sales.sales_order", "name": "Margin review", "description": "A manual check, then a note"}' | jq '.id')
api -X POST "$BASE/core/workflow_steps" -d "{\"workflow_id\": $WF, \"sequence\": 10,
  \"label\": \"Review the margin\", \"mode\": \"manual\", \"assignee_kind\": \"initiator\", \"due_days\": 2}"
api -X POST "$BASE/core/workflow_steps" -d "{\"workflow_id\": $WF, \"sequence\": 20,
  \"label\": \"Note on the order\", \"mode\": \"automated\", \"action\": \"comms.post_message\",
  \"action_args\": {\"p_entity\": \"sales.sales_order\", \"p_body\": \"Margin reviewed.\", \"p_kind\": \"note\"}}"

RUN=$(api -X POST "$BASE/core/actions/workflow_start" -d "{\"workflow_id\": $WF, \"entity_id\": $ORDER}" | jq '.result')
api "$BASE/core/workflow_tasks?run_id=$RUN&state=planned" | jq -c '.data[] | {id, step_label, due_on, step_count, steps_done}'
# {"id":40,"step_label":"Review the margin","due_on":"2026-12-17","step_count":2,"steps_done":0}

STEP=$(api "$BASE/core/workflow_tasks?run_id=$RUN&state=planned&fields=id" | jq '.data[0].id')
api -X POST "$BASE/core/actions/workflow_step_complete" -d "{\"step_run_id\": $STEP, \"feedback\": \"Margin is fine.\"}"
api "$BASE/core/workflow_runs/$RUN?fields=status,outcome,finished_at" | jq -c
# {"status":"done","outcome":"done","finished_at":"2026-12-15T15:17:31.105016+00:00"}
```

Completing the manual step let the database run the automated one, which posted the note, and closed the run. A user's own work list is `GET /core/workflow_tasks` filtered on `owner_id` and `state=planned`. Starting the same workflow twice on one record returns 422 `workflow_already_running`. More in [Workflows](/docs/workflows).

## Ask the assistant

The assistant routes are part of the server but not of the OpenAPI contract. They need the AI provider keys described in [Run and configure the demo](/docs/demo#environment-variables).

```bash
api "$BASE/assistant/config" | jq -c '.configured'
# {"text":true,"vision":true}
api -X POST "$BASE/assistant/query" \
  -d '{"question": "Top 3 customers by confirmed order value this year"}' \
  | jq -c '{answer, columns, rows: (.rows | length)}'
```

The answer comes back with `title`, `sql` (the single SELECT that ran with your permissions), `chart`, `columns`, `kinds` (the columns that hold dates, timestamps, times of day or durations), `rows`, `links`, `followups` and `truncated`. To show the rows sooner, send `"answer": false`: the summary is left out (`answer` is null), and `POST /assistant/answer` with `{question, columns, kinds, rows, total, truncated}` returns `{answer, followups}` afterwards. The web client does this. `POST /assistant/ingest` takes `{"image": "data:image/jpeg;base64,...", "kind": "auto"}` and returns an extraction plus the REST calls that would create the draft record; `POST /assistant/workflow_draft` takes `{"text": "..."}` and returns a workflow proposal. Neither creates anything itself. Without keys, these routes return 503 `assistant_not_configured`. See [The AI assistant](/docs/assistant).

## When a call fails

Every failure is a problem object with a `code`, and usually a `hint`:

```bash
api -X PATCH "$BASE/sales/sales_orders/$ORDER" -d '{"state": "draft"}' | jq -c '{status, code, hint}'
# {"status":422,"code":"action_only","hint":"draft -> sent -> confirmed, or cancelled. Use sales.order_confirm / order_cancel / order_send."}
api -X POST "$BASE/sales/actions/order_confirm" -d "{\"order_id\": $ORDER}" | jq -c '{status, code}'
# {"status":422,"code":"order_not_quotation"}
```

The full list of codes is in [Using the API](/docs/api#errors).
