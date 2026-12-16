# Website and marketing

The website and marketing domains store content and run campaign logic; rendering a public site is a head's job. This page is the operator's guide: how pages go live, how the shop identifies its customers, how forums police themselves, and how mailings, A/B tests and event reminders run. The data model is summarised in [The business domains](/docs/modules#website).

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
> Queued mail (mailings, cart reminders, event reminders) lands in `comms.delivery` for a send worker to pick up; the worker itself is not part of Sorlean. See [How it is built](/docs/architecture#the-gateway).
