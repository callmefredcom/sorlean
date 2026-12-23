# The point of sale

SORlean's point of sale is a **till** that runs in the browser, on a phone, a tablet or a counter screen, and an **overview** of every register for whoever runs the shop. Both sit on the `pos` schema: the database prices every ticket, takes the goods out of stock when it is paid, and posts the session to the books when it closes.

In the demo, sign in as **Maria Janssens** (sales manager, who also holds the **Cashier** role) and open **Point of sale** in the left menu: the *Showroom shop* has today's session open, a few tickets already paid and one waiting at the counter.

## A day at the counter

:::flow One session, from the float to the books
- person | Open the session | Count the cash in the drawer (the float): `pos.session_open`
- action | Ring up and get paid | Each ticket is pushed whole, with its payments: `pos.sale_sync`
- auto | Stock and change | Goods leave stock at once; an overpayment in cash comes back as change
- person | Close the session | Count the drawer; SORlean compares it with what it expected: `pos.session_close`
- auto | Posted | One journal entry: sales by income account, taxes, money per payment method, any cash difference
:::

## The till

Open **Point of sale → Open the till**. The till takes the whole screen: products on the left (or the whole screen on a phone), the ticket on the right (or behind the **Ticket** bar at the bottom of a phone).

1. **Add products.** Tap a tile; tap again for one more. Filter by the chips (the register's screen categories) or type in the search box, which also takes a **barcode scanner**: scan, and the product is on the ticket. On a computer, `/` jumps to the search.
   On a phone or tablet, **Scan** opens the camera: products go on the ticket one after another, with a beep. See [Barcodes and scanning](/docs/barcodes).
2. **Adjust a line.** The `−` and `+` buttons change the quantity; tap the line itself for a big quantity stepper, a discount (−5, −10, −20 % or your own) and a note such as *gift wrap*.
3. **Add a customer** when it matters: to put the ticket on their account, to send them an invoice (tick **Invoice**), or simply to know who bought.
4. **Charge.** Pick how they pay. For cash, tap what the customer handed over: the exact amount, or the rounded-up amounts the till suggests (€115, €120, €150 for €113.74); **Other amount** opens a keypad. Split a ticket across methods by adding several payments. **Validate** when it is covered.
5. **Hand over the change** the receipt screen shows in large type, **print the receipt** if they want one, and tap **New sale**.

Prices and totals on the till come from the database (`pos.till_catalog` and `pos.price_preview`): the register's price list, the product's taxes and the discounts, computed exactly as the ticket will be. What the screen shows is what the books will say.

> [!NOTE]
> Every ticket carries an identifier made on the till. If the connection drops while paying and the cashier taps **Validate** again, the same ticket is pushed twice and kept once: nothing is sold twice.

### Park a ticket, finish it later

A customer goes back for one more thing: **Park** keeps the ticket (unpaid) and empties the till for the next customer. **Tickets → Parked** lists them; **Resume** puts one back on the till, **Cancel** drops one the customer abandoned. A session cannot close while a ticket is still unpaid.

### Refund

**Tickets → Paid → Open** shows a ticket with its lines and payments. **Refund** asks which items come back (all of them, or some) and how the money goes back (cash or card). The goods return to stock, and the refund is a ticket of its own with a negative total, so the session's books stay right. A line is never refunded beyond what it sold: what earlier refunds took back is deducted, and a refund line keeps the price the item was sold at (`refund_exceeds`, `nothing_to_refund`). Goods come back only this way: a ticket line with a negative quantity is a refund line of a paid ticket (`quantity_negative` otherwise).

The opening and closing counts are written by opening and closing the session, and a paid ticket's payments and amounts do not change afterwards: the cash the drawer should hold always follows from what was really taken.

## The overview

**Point of sale** in the left menu shows each register:

| Part | What it shows |
|---|---|
| Status | Open or closed, the session, since when and who opened it |
| Takings | What the session took, the number of tickets and refunds, the average ticket, and the cash that should be in the drawer |
| By payment method | Cash, card, customer account, as a bar and amounts |
| By hour | When the shop was busy |
| Waiting at the counter | Unpaid tickets, with a link to resolve them in the till |
| Recent tickets | Every ticket of the session; open one to see it or refund it |
| Best sellers | The products that brought in the most this session |
| Sessions | Past sessions: cashier, takings, the cash difference and the posted entry |

**Open session** and **Close session** are here too. Closing shows the float, the cash taken and what the drawer should hold; type what you counted and SORlean books any difference to the cash journal's profit or loss account.

## Who can do what

| Role | On the point of sale |
|---|---|
| **Cashier** (`pos_user`) | Opens and closes sessions, sells, parks, refunds |
| **Accountant** | Reads everything: sessions, tickets, payments |
| Everyone else | Nothing, and **Point of sale** is not in their menu |

Without the Cashier role the till can still be looked at (prices, products) but not used to sell. In the public demo's shared company everything is read-only; set up your own company to ring up sales.

## Setting up a register

1. **Payment methods**: `POST /pos/payment_methods {"name": "Cash", "kind": "cash", "journal_id": 5}`, one per way of paying (`cash`, `bank` for a card terminal, `pay_later` for the customer's account). The cash journal needs a profit and a loss account for cash differences.
2. **The register**: `POST /pos/registers {"name": "Showroom shop", "warehouse_id": 1, "payment_method_ids": [1, 2, 3], "receipt_footer": "Returns within 14 days."}`. `settings.bills` lists the notes the till suggests (default 5, 10, 20, 50, 100).
3. **Products**: see [Put products on the till](#put-products-on-the-till) below.

## Put products on the till

A product is on the till when it is **Available in POS** (and active and for sale). Its **POS categories** decide under which chips it appears at the top of the till; without any, the till groups products by their catalogue category.

The quickest way is the **Products on the till** panel at the bottom of **Point of sale**:

:::steps
- find | Find the products | /app/pos#products | Search, or switch between **On the till** and **Not on the till**.
- switch | Switch them on | /app/pos#products | The switch on a row puts the product on the till or takes it off; tick several rows and use **Put on the till** or **Take off** to do it in bulk.
- categories | File them under POS categories | /app/pos#products | **POS categories** creates the chips (Coffee, Pastries, Gifts …); **+ POS category** on a row, or **Categories…** for the ticked rows, files products under them. A product can be under several.
- check | Check the till | /app/pos/till | Open the till: the products are there, under their chips.
:::

Cashiers do this themselves: it needs the **Cashier** role, not the right to edit the catalogue (`pos.product_set_till` changes these two settings and nothing else). Who edits products can also tick **Available in POS** and choose **POS categories** on the product itself.

```bash
# Put three products on the till under the POS category 4 ($KEY: a cashier's key)
curl -s -X POST https://erp.example.com/pos/actions/product_set_till -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"product_ids": [12, 13, 18], "available": true, "category_ids": [4]}'
```

## The same over the API

A till of your own, or an offline one that syncs later, uses the same calls:

```bash
# $KEY holds a cashier's API key. One call: the ticket, its lines and its payment (change comes back in cash).
curl -s -X POST https://erp.example.com/pos/actions/sale_sync -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"session_id": 2, "order": {"uuid": "6f1c8a52-0b7e-4c56-9a51-2d3c0f8e9b11", "lines": [{"variant_id": 14, "quantity": 2}],
       "payments": [{"payment_method_id": 1, "amount": 70}]}}'
```

| Action | What it does |
|---|---|
| `pos.till_catalog` | Read-only: the register's products with prices, taxes included, and screen categories |
| `pos.product_set_till` | Put products on the till or take them off, and set their POS categories |
| `pos.price_preview` | Read-only: prices a ticket before it exists |
| `pos.session_open` / `pos.session_close` | Open with a float; close with the counted cash, posting the entry |
| `pos.sale_sync` | Push a whole ticket, paid or parked; idempotent on its `uuid` |
| `pos.sale_pay` | Pay an existing ticket |
| `pos.sale_refund` | A refund ticket for some or all of a paid one, to pay with negative amounts |
| `pos.sale_cancel` | Cancel an unpaid ticket |

Events: `pos.sale.paid`, `pos.sale.cancelled`, `pos.session.closed`, for [workflows](/docs/workflows) and webhooks like every other event. The tables are summarised in [The business domains](/docs/modules#point-of-sale).
