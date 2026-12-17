# Barcodes and scanning

Sorlean reads barcodes three ways: a **USB or Bluetooth scanner**, the **camera** of a phone, tablet or laptop, or a code typed by hand. Every screen that scans sends the code to the database, which decides what it is and whether it belongs there: the same answer on the till, a delivery, a stock count, in search and over the API.

## What a code can be

One lookup, `catalog.find_code`, serves every scanner. It tries, in this order:

| The code is | It finds |
|---|---|
| A product **barcode** (EAN-13, UPC-A, EAN-8 …) | The product variant; a 12-digit UPC also matches when a scanner reads it as EAN-13 with a leading 0 |
| A **SKU** (internal reference), any case | The product variant |
| A **lot or serial number** | The lot and its product |

Barcodes live on each product variant (**Barcode**), and two variants can never share one. Products without a barcode can get one: open the product, **⋯ → Assign barcodes** gives each of its variants an in-store EAN-13 starting with *20*, the range GS1 reserves for numbers used inside one company.

## Scanners and the camera

- **A USB or Bluetooth scanner** behaves like a keyboard: it types the code and presses Enter. Click (or tap) a scan box or the till's search box, and scan. Nothing to install or configure.
- **The camera**: the **Camera** button next to a scan box, the **Scan** button on the till and the camera icon in search open the camera full screen. Hold the barcode inside the frame: a beep and a short vibration confirm each read, and a red message says when a code was refused. Each product counts **once** while the camera is open, however long it stays in view; the **−** and **+** next to the message change the quantity of what you just scanned (three identical items: scan one, tap + twice). A hardware scanner adds one per trigger press. **Torch** appears on phones that have one, and a field at the bottom takes a code typed by hand when a label is worn.

The camera needs the browser's permission the first time, and a secure (https) address. Chrome and Android browsers read barcodes themselves; on an iPhone or iPad, Sorlean loads its own barcode reader (ZXing, served by your Sorlean server, nothing sent elsewhere).

## At the till

Scan a product and it is on the ticket; scan it again for one more. A product the register doesn't sell is refused with a message. See [The point of sale](/docs/point-of-sale).

## Receiving and shipping by scanning

Every receipt, delivery and internal transfer that is not done has a **scan box** at the top of its page.

:::steps
- open | Open the transfer | /app/inventory | **Inventory → To process** lists the open receipts, deliveries and transfers, late ones flagged; a delivery is also linked from its sales order and a receipt from its purchase order.
- scan | Scan each item as it is packed or unpacked | | Each scan adds one (or the quantity next to the box) and says where the line stands: *Webcam Full HD: 2 of 17*, then *17 of 17 ✓*. A product that is not on the transfer is refused: *set it aside*.
- validate | Validate | | **Validate** moves exactly what was scanned. Anything not scanned goes to a backorder for later.
:::

Scanning takes the reserved stock first, lot by lot when a lot number is scanned. Scanning more than ordered is accepted and said so (*more than expected*), so the receiving clerk decides.

## Counting stock by scanning

**Inventory → Count stock** lists the stock locations of each warehouse and the counts in progress; a location's page has a scan box for counting.

1. Scan every item on the shelf, one by one, or type the quantity next to the box and scan once. A count of −1 undoes a scan.
2. Each scan says *A4 Copy Paper: 3 counted, 5 expected*. Stock does not change yet.
3. **⋯ → Apply count** sets each counted product to its count; the difference is booked as an inventory adjustment. **Clear count** throws the count away to start again.

Products that were not scanned keep their quantity, so a count can cover one shelf or one product family at a time.

## Labels

**⋯ → Print labels** on a product, **Print labels** on the Products screen (for the products shown) or in **Point of sale → Products on the till** (for the ticked ones) open the label printer:

- **Formats**: A4 sheets of 24, 21 or 65 labels, or 50 × 30 mm and 62 × 29 mm rolls for a label printer.
- **Copies** per variant, and the price (taxes included) on or off.
- The bars are drawn as the code requires: EAN-13, UPC-A and EAN-8 for valid GS1 numbers, Code 128 for anything else (a SKU when there is no barcode).

Print from the preview with the browser's print dialog; choose the label printer and "actual size".

## Finding a product by its code

The search in the command palette (`Ctrl K` / `⌘ K`) and on the Products screen finds a product by any of its barcodes and SKUs, typed or scanned with the camera button. The database keeps each product's codes in its search index (`catalog.product.codes`).

## The same over the API

```bash
# what is this code?
curl -s -X POST https://erp.example.com/catalog/actions/find_code -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"code": "5410004355450"}'
# pick one on delivery 62
curl -s -X POST https://erp.example.com/inventory/actions/transfer_scan -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"transfer_id": 62, "code": "5410004355450"}'
# count three on shelf 2, then apply the count
curl -s -X POST https://erp.example.com/inventory/actions/count_scan -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"location_id": 2, "code": "SUP-PAP-A4", "quantity": 3}'
curl -s -X POST https://erp.example.com/inventory/actions/apply_count -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"location_id": 2}'
```

| Action | What it does |
|---|---|
| `catalog.find_code` | Read-only: what a code is (variant by barcode or SKU, or lot) |
| `inventory.transfer_scan` | Adds a scanned product to what is picked on a transfer (a negative quantity takes back units scanned too many); `not_on_transfer` when it does not belong |
| `inventory.count_scan` | Adds to the counted quantity of a product at a location |
| `inventory.apply_count` / `inventory.clear_count` | Apply a location's count to stock, or throw it away |
| `catalog.product_assign_barcodes` | In-store EAN-13 barcodes for variants without one |
| `catalog.product_labels` | Read-only: what goes on each label, with the symbology to print |

A handheld terminal, a warehouse app or a conveyor scanner calls the same actions. In your own schema, any action that takes a record and a `code` gets a scan box on that record's page: see [Extending the schema](/docs/extending).
