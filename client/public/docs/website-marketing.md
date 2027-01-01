# Website and marketing

The website and marketing domains store content and run campaign logic; rendering a public site is a head's job. This page is the operator's guide: how pages go live, how the shop identifies its customers, how forums police themselves, and how mailings, A/B tests and event reminders run. The data model is summarised in [The business domains](/docs/modules#website).

## The public storefront

SORlean ships a working public website for the demo company: home and content pages, a shop with categories and search, product pages, a cart, checkout with payment, an order-status page, the blog, open positions and a contact form. It is a **second head**, separate from the admin client, and the clearest proof of "interface optional": it holds no rules and no database access, only an API key.

Start it next to the demo (it is an optional add-on; the admin side runs without it):

```bash
./demo.sh                 # the API and admin client on :8090
./site.sh                 # the storefront on :8091, in a second terminal
```

`site.sh` creates an API key for the site company's `public` user and hands it to the storefront through the environment (it is never printed), then points the site's address (`web.site.domain`) at it. The admin **Dashboard** then shows a website card with **Visit website** and live counts of shop orders, open carts and web enquiries, for roles that may read them.

What it is wired to:

- **Pages** come from `web.live_page`: what editors publish is what visitors see; drafts never leak.
- **Products** are the catalogue's published, sellable products with their list prices and stock; the product pages and the shop categories are ordinary catalogue and website data.
- **The cart is a sales order.** Checkout identifies the customer (`web.cart_checkout`), payment confirms the order, and from there it is the normal flow: the delivery is reserved, the invoice follows. The order appears in **Quotations & Orders** with its website.
- **The contact page lays itself out from data.** Wherever a page's content holds the `{{contact_form}}` placeholder, the storefront shows the page's own introduction, then the company's address (with directions), e-mail, phone and opening hours beside the form, and an OpenStreetMap map centred on the company. The map appears when the company's party has `latitude` and `longitude`; the hours come from the site setting `opening_hours` (a list of lines, e.g. `["Monday to Friday · 9:00–17:30"]`). Nothing is typed into the page twice.
- **The contact form creates a CRM lead** (`web.contact_submit`) for the site's sales team and salesperson, with the visitor's UTM source, medium and campaign, and a link to the visitor so their page views show what they read first.

### How a public site stays safe on one shared user

Every visitor reaches the API as the same `public` user, whose role reads only website and catalogue data. Carts, orders and leads are reachable only through the storefront actions of `sql/29_storefront.sql`, and each checks what the anonymous caller proves:

| Action | Proof required |
|---|---|
| `web_storefront`, `web_page_render`, `web_shop_catalog`, `web_shop_product_detail`, `web_blog_feed`, `web_jobs_list` | None: public content only, never costs or drafts |
| `web_visit`, `web_cart_add`, `web_cart_view`, `web_cart_set_quantity`, `web_cart_checkout`, `web_cart_pay`, `web_contact_submit` | The visitor token the head keeps in an HttpOnly cookie |
| `web_order_view` | The order's access token (the address of the order page) |

So one visitor's token never opens another visitor's cart. The storefront itself adds the browser-side protections: a CSRF token on every form, `SameSite=Lax` cookies, a Content-Security-Policy that allows no scripts at all (the storefront runs without JavaScript) and only OpenStreetMap as an embedded frame, allowlist sanitising of CMS content, and a honeypot on the contact form. The database caps contact messages at 5 per visitor and 3 per address per hour.

### Payments

Payment providers in **test** mode settle inside SORlean: paying books the payment and confirms the order at once, which is what the demo's card provider does. A provider in live mode needs its own redirect and webhook integration, which is not part of SORlean; the storefront shows it as not connected.

## Editing the website

**Website** in the workspace sidebar is the site's editing room, for everyone who may read the website; only roles with write access to it (marketing users and administrators) can change anything.

- **Pages** lists every page with where it stands: *Live*, *Live · unpublished changes* (the draft differs from what visitors see), *Scheduled*, *Draft only* or *Offline*, with its live version and when it was published.
- **Editing a page.** Change the title, address and the content, then **Publish changes**. The content editor has three modes:
  - **Visual** — a rich editor (Quill) for headings, paragraphs, bold and italics, links, images by address, quotes and lists.
  - **HTML** — the stored markup itself. Pages that use layout markup (sections, classes, like the demo's home page hero) open here, because the visual editor can only keep plain content; switching such a page to Visual asks first and tells you what would be dropped.
  - **Preview** — a reading preview with scripts and unsafe markup removed. The site applies its own theme and layout, so **View on the site** shows the final look.

  Placeholders such as `{{contact_form}}` or `{{shop_products}}` are filled in by the site; the preview shows them as labelled chips.
- **Save draft** keeps your edits without touching the site. **Schedule…** freezes the draft now and makes it live at a chosen time. **Unpublish** takes the page offline, keeping every version. A page that was never published can be deleted.
- **Version history** lists every published version; **Restore** copies one back into the draft, and nothing changes on the site until you publish again.
- **Search and sharing** sets the page's title and description for search engines and its share image.
- **Blog** lists the posts with their state; a post is written in the same editor and published or unpublished in one click.
- **Navigation** is the site's menu in order: rename an item, point it at a page or any address, move it up or down, remove it. Changes are live at once.
- **Settings** holds the site name and public address, the theme's main and accent colours, the contact e-mail, the opening hours and the social links.

The editor is a head like any other: it writes pages through the API and publishes through `web.page_publish`, so an agent or a script can do everything it does.

## Pages: draft, publish, restore

A page's `content` is always the **draft** — what editors are working on. Visitors never see it directly:

1. **Publish** (`web_page_publish`) freezes the draft as a numbered version. Pass `at` to schedule the publish: the version exists at once but stays dark until that moment.
2. **What the public head renders is `web.live_page`**: published pages only, their frozen version only, schedules honoured. If your renderer reads anything else, it will leak drafts.
3. Keep editing after publishing: the live page does not move until the next publish.
4. **Restore** (`web_page_restore`) copies any version back into the draft — the live page still does not move until you publish again.
5. **Unpublish** (`web_page_unpublish`) takes the page offline; versions and draft are kept.

`is_published` is action-only: writing it directly returns 422. A page carries a `lang`, and its translations point at the original through `translation_of_id`, so one URL can exist once per locale.

## The shop: visitors, carts, checkout, reminders

- **Track visits** with `web_visit`: pass the site, the URL and the visitor token you stored in the browser (the first call returns a fresh one). A return after 30 idle minutes counts a new visit. Views can be tied to a page or a product.
- **The cart is a draft sales order** (`web_cart_add`), carried by the visitor token for anonymous shoppers.
- **Checkout** (`web_cart_checkout`) is the moment the shopper becomes a customer: the party is found or created by e-mail, the address completed, and the lines repriced for that customer. Only the holder of the cart's visitor token (or the signed-in customer, or sales staff) can check a cart out.
- **Payment confirms.** A completed online payment transaction on the cart confirms the order; everything downstream (delivery, invoice) is the ordinary sales flow.
- **Abandoned carts.** Create a `comms.template` with code `web.cart_reminder` on `sales.sales_order`, and the daily job (`web_cart_remind`) queues one reminder per identified cart idle for 4 hours — never twice, never for anonymous carts, nothing at all while the template does not exist.

## Forums: karma that is enforced

Each forum's `karma_rules` say what each action requires and what authors earn. They are rules, not decoration:

- Asking needs `ask` karma, answering needs `answer` karma (staff with web write access are exempt). A newcomer below the threshold gets 422 `karma_insufficient`.
- Votes (`web_forum_vote`) need `upvote` / `downvote` karma and adjust the author's karma by `gain_upvote` / `loss_downvote`; accepting an answer pays `gain_accept`.
- Moderation (`web_forum_post_moderate`) closes, flags, marks offensive or reopens a post: staff may always; community members need `close_others` (someone else's post) or `moderate`, and may close their own at the `ask` threshold. The post's `state` is action-only.

Karma itself is a ledger (`web.karma_log`); a user's balance is the sum (`web.user_karma`).

## Mailings: proofs and A/B subject tests

- **Proof first.** `marketing_mailing_test` queues one copy to a single address with the subject prefixed `[test]`, touching neither recipients nor state.
- **A plain send** (`marketing_mailing_send`) resolves the recipients — subscribed, not blocklisted, de-duplicated by address, bounced addresses dropped — and queues one delivery per person.
- **An A/B subject test** is the same send with `ab_test` set on the mailing:

```json
{"subject_b": "The other subject to try", "percent": 20}
```

  The sample (20% here) is split evenly: half receive `subject`, half `subject_b`, and the mailing waits in the `ab_testing` state. When enough opens have come in, `marketing_mailing_send_winner` compares the two open rates, mails **everyone else** with the better subject, and records `winner`, `open_rate_a` and `open_rate_b` on the mailing.

Delivery, open, click and bounce rates per mailing are in `marketing.mailing_stats`.

A mailing goes out through the installation's mail account unless `mail_server_id` names an SMTP server of its own. See [A mail server for a mailing](/docs/deploy#a-mail-server-for-a-mailing).

## Events: reminders that run themselves

Each event carries its reminder plan in `reminders`:

```json
[{"offset": 24, "unit": "hour", "when": "before_event", "template_code": "event.reminder_24h"},
 {"offset": 1,  "unit": "day",  "when": "after_registration", "template_code": "event.welcome"},
 {"offset": 2,  "unit": "day",  "when": "after_event", "template_code": "event.thanks"}]
```

A daily job (`marketing_event_remind`) sends each due reminder to each **confirmed** registration through its `comms.template` — once per registration and reminder, tracked in `marketing.event_reminder_sent`. A reminder whose template does not exist is skipped silently, and one failing registration never blocks the batch.

Questions asked at registration live on the event (`questions`); the answers land on each registration and unpivot to one row per question through `marketing.registration_answer`, ready for analysis.

> [!NOTE]
> Queued mail (mailings, cart reminders, event reminders) lands in `comms.delivery`; the background worker (`server/worker.py`, or the gateway's own thread when `SORLEAN_JOBS_DSN` is set) sends it through the provider in `SORLEAN_EMAIL_PROVIDER`. See [How it is built](/docs/architecture#the-gateway).
