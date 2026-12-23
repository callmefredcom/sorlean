# Files and images

Any record can hold files: a quotation's signed PDF, an expense receipt, a contract, a CV. Some records also have named **slots** with rules of their own: a product's **images**, a contact's **logo**, an employee's **photo**. The database holds every rule (which types, how large, how many, public or not, in what order), so the screens, the API and AI agents all get the same answers. Files are kept in the database, or in **Cloudflare R2** (or any S3-compatible storage) once the server is connected to it.

## Product images

Open a product: the **Images** card shows its images in order, the first marked **Main**. That one is the image on the online shop's product cards; the others follow it on the product page.

- **Add images** takes several at once: JPEG, PNG, WebP, AVIF or GIF, up to 10 MB each, 12 per product. A variant (a colour, a size) can have up to 6 of its own; the shop shows them after the product's.
- **‹ ›** move an image earlier or later; moving one to the front makes it the main image.
- **Describe the image** under each one: the text screen readers read aloud and the shop shows when an image cannot load. Without it, the shop uses the product's name.
- **Delete** asks first: the image disappears from the shop as well.

In lists, a record with an image slot shows its main image beside its name in the **Table** view: click it to see all the record's images in a lightbox (‹ › or the arrow keys between them, Escape to close). The Products **Catalog** view shows the main image on each card, in three sizes: **Small**, **Medium** or **Large**, remembered by your browser.

Product images are **public**: anyone can see them on the shop, without signing in. Everything else stays behind sign-in and follows the record it is attached to: you see a contract's file only if you can see the contract. A file outside a public slot is published only by someone who may edit the website and change the record it is attached to.

Adding, ordering or deleting a product's images needs the right to change that product. Someone who can only read products sees the images but no buttons.

## The slots and their rules

| Record | Slot | Accepts | Per file | How many | Public |
|---|---|---|---|---|---|
| Product | Images | JPEG, PNG, WebP, AVIF, GIF | 10 MB | 12 | yes |
| Product variant | Images | JPEG, PNG, WebP, AVIF, GIF | 10 MB | 6 | yes |
| Contact | Logo | JPEG, PNG, WebP | 2 MB | 1 | no |
| Employee | Photo | JPEG, PNG, WebP | 5 MB | 1 | no |

The rules are rows of `core.attachment_slot`, which administrators can change: another slot, other types, a larger size. Every screen picks a new slot up without any code change. The database refuses what breaks a rule, with a reason:

| Code | When |
|---|---|
| `attachment_type` | The file's type is not one the slot accepts |
| `attachment_too_large` | The file is over the slot's size |
| `attachment_slot_full` | The record already holds the slot's maximum |
| `content_mismatch` | The file is not what it claims to be: a page renamed `.png`, say. The server reads the first bytes of every upload |
| `attachment_public_fixed` | A stored file cannot change between public and private: upload it again |
| `attachment_not_public` | Only files of a public slot are public, unless you may edit the website and the record |
| `attachment_storage` | Where a file is stored is set by uploading it; only a private file links to a file kept elsewhere (`storage_url`) |

Files outside a slot (the **Attachments** tab of any record) take any type, up to 20 MB.

## Over the API

A file is two calls: create its row, then send its bytes.

```bash
# 1. the row: which record, which slot, what it is
curl -X POST "$API/core/attachments" -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{"entity": "catalog.product", "entity_id": 42, "field": "image", "name": "front.jpg", "mime_type": "image/jpeg", "content": ""}'
# 2. the bytes
curl -X PUT "$API/core/attachments/<id>/content" -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/octet-stream' --data-binary @front.jpg
```

- `GET /core/attachments/<id>/content` downloads a file you can see.
- `GET /media/<id>` serves a **public** file to anyone, without a key. Private files answer 404 there.
- `GET /catalog/product_images?product_id=42` lists a product's images in order, with `public_url` when they are served from the public bucket.
- `POST /core/actions/attachments_reorder` with `{entity, entity_id, field, attachment_ids}` puts the listed files first, in that order.
- `PATCH /core/attachments/<id>` with `{"alt_text": "…"}` describes an image.

## In the demo

Every Northwind product has a photo (the sofa and the office chair have two, to show the order and the main image) and every employee a portrait, so the catalogue, the employee directory and the online shop always show the feature. They live in `demo/media` with a manifest naming the product or person each one belongs to, its alt text and the prompt it was drawn from: product photos and fictional people generated with *prunaai/p-image* on Replicate (`tools/gen_demo_media.py` redraws any file that is missing). The demo setup (`server/bootstrap.py`, and `demo.sh` locally) attaches them after every load of the demo database, to the bucket when R2 is configured, under keys that a rebuild writes again rather than copies.

## Storing files in Cloudflare R2

Without configuration, files live in the database: simple, backed up with everything else, and fine for a few thousand images. For a real catalogue, connect R2. Its storage is cheap and it charges nothing for downloads.

1. In Cloudflare, **R2 → Create bucket** twice: one for private files (say `sorlean-files`) and one for public files (`sorlean-media`). Keep the first one private. Two buckets matter: R2 publishes every object of a public bucket, so receipts and contracts must never sit in one.
2. On the public bucket, **Settings → Custom domains → Connect domain**, for example `media.example.com`.
3. **R2 → Manage API tokens → Create API token** with **Object Read & Write**, limited to those two buckets. Note the access key and the secret.
4. Set on the server, then restart it:

```bash
R2_ACCOUNT_ID=...                       # your Cloudflare account id (R2 overview page)
R2_ACCESS_KEY_ID=...
R2_SECRET_ACCESS_KEY=...
R2_BUCKET=sorlean-files                 # private files, read through the server after the access check
R2_PUBLIC_BUCKET=sorlean-media          # public files (product images)
R2_PUBLIC_URL=https://media.example.com # the public bucket's address
```

From then on, every upload goes to R2: public files to the public bucket, served straight from Cloudflare's network, everything else to the private one, which the server reads on the user's behalf. Without `R2_PUBLIC_BUCKET`, public files go to the private bucket too and the server serves them at `/media/<id>`. Files already in the database stay there and keep working. `R2_ENDPOINT` points at another S3-compatible store (AWS S3, MinIO) instead of R2.

The server writes the database row first, then the object: a file the database refuses never reaches the bucket, and a bucket that fails leaves nothing half-saved. When a file is deleted or replaced, the database queues its object, and the scheduled job ticker deletes it from the bucket.
