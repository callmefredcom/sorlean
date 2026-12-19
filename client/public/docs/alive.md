# It Is Alive

A company that runs itself. A virtual team of seven works one company, Brightspoke Cycles, an e-bike maker in Ghent, through SORlean: a business step every 30 to 90 seconds, all day. You watch it from the inside, as any member of the team, and see what a living SORlean looks like: data that changes while you read it, notifications for the events of your role, a live activity stream and the office where it all happens.

Open it from the landing page, or at [/app/alive](/app/alive). No sign-in needed to look.

## What the team does

Each step is one person doing one piece of real work:

| Who | Role | Does |
|---|---|---|
| Lena Verhoeven | Managing director (admin) | Orders from suppliers, enters their bills |
| Inès Lambert | Head of sales | Confirms quotations, drafts invoices of delivered orders |
| Tom Claessens, Noor El Idrissi | Account executives | Capture leads, quote them, add customers |
| Pieter Desmet | Accountant | Posts invoices and bills, records payments in and out |
| Chloé Renard | HR officer | Adds candidates, hires, approves expenses |
| Jonas Vandamme | Warehouse lead | Ships orders, receives goods, and runs the workshop: plans production orders, starts operations on the stations, reports output and scrap, reports stoppages and gets stations running again |

Everyone also files an expense now and then, and the team talks on the orders they share.

The [plant floor](/app/floor) follows the workshop: stations stop for a few minutes (a breakdown, a changeover, waiting for material) and run again, operations move from station to station, and output and OEE build up through the day, with the same actions as the floor's own buttons (`mfg.downtime_start`, `mfg.downtime_end`, `mfg.work_order_start`, `mfg.work_order_output`, `mfg.work_order_stop`).

:::flow One order through the team
- person | Tom quotes | a lead becomes a customer and a quotation
-> sent
- person | Inès confirms | sales.order_confirm
-> the delivery is reserved
- person | Jonas ships | inventory.transfer_validate
- person | Inès drafts the invoice | sales.order_create_invoice
- person | Pieter posts it | accounting.journal_entry_post
- person | Pieter records the payment | accounting.register_payment
:::

## Nothing is faked

The team uses the same path as an API request: each step authenticates with that person's own API key (`core.begin_request`), switches to the API role, and runs the same inserts and `@action` functions the HTTP API maps to. Row security, permissions, business rules, workflows, events, webhooks and the audit trail all apply. When the database refuses a step (an accountant may not change a sales order, a period is locked), the step is recorded as refused, in amber in the log, and nothing else happens: the rules hold for the virtual team as they do for your people. That is why the invoice is drafted by sales and posted by accounting: that is what their roles allow.

## Watch as someone

Each team card has a **Watch as** link: it signs you in with that person's seat. A seat is read-only (the database refuses its writes), and it sees exactly what the person's roles let them see. Try the head of sales, then the accountant: the same company, two different views, and different notifications.

Inside, a green **LIVE** pill sits in the top bar. Lists and records change as you look; the dashboard, the boards and the Activity stream follow along.

## The office

**See the office** opens the company as a pixel office, drawn with Bitworldkit, an isometric office engine (Apache-2.0, in `client/public/vendor/bitworldkit`). The team sits at their desks; each step walks the person to where it happens (the warehouse to ship, the workshop to assemble, HR to hire, accounts to post) with a bubble saying what they did, coins for a payment, confetti for a confirmed order or a hire. A new customer walks in at reception. Click someone to see their day: through a seat, their events and changes as the API returns them to you.

## Lend a hand

**Lend a hand** gives you a seat that can act, for half an hour: a guest helper with sales, billing and warehouse rights. The page then lists real work waiting for someone: quotations to confirm, orders ready to ship, invoices waiting for payment. Do one, and watch the team carry on from there: confirm a quotation and Jonas ships it, ship it and Inès invoices it. If the team gets there first, the database says so and the list catches up. After half an hour the seat closes; what you did stays in the company until it is reborn.

## Follow an order

**Follow the latest order** opens one order's whole life on one page ([/app/story/latest](/app/story/latest)): quoted, confirmed, shipped, invoiced, paid, how long each stage took, who did what, and every event and change on the order, its deliveries and its invoices. It works for any sales order you may read, in any company: `/app/story/<order id>`.

## Ask the assistant

The assistant answers questions about the company in plain words, with SQL run with your seat's rights. In the living company it suggests questions about the team ("What did Jonas Vandamme do today?"); the page's **Ask the assistant** buttons put one to it directly.

## Watch a webhook arrive

[The webhook inspector](/app/alive/webhooks) registers a real webhook on the living company (choose sales, accounting, the warehouse, the workshop, HR or everything) and shows each delivery: the headers, the signature, the JSON, and how to check the signature yourself. It is the same delivery your own endpoints get (see [API compatibility and integrations](/docs/api-compatibility#webhooks)). An inspector and its webhook last half an hour.

By default the deliveries go to an inspector on this server, standing in for your system: in your own SORlean, a webhook's address is your shop, your CRM or an automation tool. To see them leave for real, give your own public address (a free request bin from webhook.site works): the page then lists what was sent there and how your server answered (delivered, retrying with its HTTP status, or dead after ten attempts). Only public http(s) addresses are accepted, as for every webhook.

## Your own company is alive too

A company you create with the setup wizard comes alive the same way, more slowly: your colleagues in it (everyone but the administrator, whose seat is yours) take a step every few minutes while it lives, so you see orders move and notifications arrive in your own business too.

## Reborn every day

The company is reborn every day at 05:00, Brussels time, when hardly anyone watches: a new one is seeded first, visitors are moved to it, and the old one is deleted whole, its history with it (`demo.purge_company`). A company born less than two hours before that time lives until the next day's. The database never grows: a day of activity is a few thousand rows, and they all go.

If your seat was in the company that just went, the app brings you back here to pick a seat in the new one.

## What it shows about SORlean

- **Business events** (`core.event`): every confirmed order or posted invoice is an event that integrations poll (`GET /core/events`) or receive by webhook, and that workflows start on. See [Using the API](/docs/api#companies-idempotency-and-events).
- **Notifications by role**: the toasts top right. Administrators choose which events each role hears about; each person can mute a kind. See [Notifications](/docs/users-access#notifications).
- **The Activity stream**: business events and the audit trail, live, filtered by what you may read, full screen for a wall display. See [The Activity stream](/docs/users-access#the-activity-stream).
- **Agents and integrations**: the team is a set of API clients with their own users and roles, which is how you dock an AI agent or a script to SORlean.

## Run it yourself

`./demo.sh` starts the living company next to Northwind (`SORLEAN_ALIVE=0` leaves it out). The public demo runs it by default.

| Variable | Default | What |
|---|---|---|
| `SORLEAN_ALIVE` | `1` in `demo.sh` and public demos | Run the living company |
| `SORLEAN_ALIVE_EVERY` | `30-90` | Seconds between two steps: a range or one number |
| `SORLEAN_ALIVE_REBORN_AT` | `05:00` | Time of day the company is reborn, in `SORLEAN_ALIVE_TZ` (default `Europe/Brussels`) |
| `SORLEAN_ALIVE_HOURS` | unset | A fixed life in hours instead of a time of day |
| `SORLEAN_ALIVE_VISITORS` | `180-360` | Seconds between two steps in each visitor company (`0`: their colleagues stay still) |
| `SORLEAN_INSPECTOR_URL` | the public address | Where the worker reaches the webhook inspector, when that is not the public address |

It needs the owner connection (`SORLEAN_PROVISION_DSN` or `SORLEAN_JOBS_DSN`), like the setup wizard. With several server processes, one of them runs the team (an advisory lock decides); all of them serve the pages, and they share sign-ins through Redis (`REDIS_URL`).

Measured on a laptop with three processes and Redis: 200 visitors each polling as the pages do (the company every 5 seconds, notifications every 10, a third of them on the Activity stream) made 5,400 requests a minute with no errors; the slowest typical request, the Activity stream's first load of the audit trail, answered within 0.5 s for 95% of calls, everything else within 0.15 s. Every visitor watching through a shared seat has their own rate allowance. The company is described in `demo/alive.json`, the office in `demo/alive-world.json`, and the team's steps in `server/alive.py`.
