# Invite your team and manage access

**Users & access** in the left menu is where an administrator brings people in, decides what they may see and do, and takes access away again. This page is the practical guide; the rules behind it are in [Users, roles and permissions](/docs/security).

## Before you invite anyone

People sign in with a **magic link**: no password, a single-use link mailed to their address. For links to reach real inboxes, the server needs a mail provider and its public address. On Railway, set these on the `sorlean` service (**Variables**):

| Variable | Value |
|---|---|
| `SORLEAN_BASE_URL` | Your public address, e.g. `https://erp.example.com` |
| `SORLEAN_EMAIL_PROVIDER` | `resend`, `brevo` or `smtp` |
| `RESEND_API_KEY` or `BREVO_API_KEY` | The matching provider key (over SMTP: `SORLEAN_SMTP_HOST`, `SORLEAN_SMTP_USER`, `SORLEAN_SMTP_PASSWORD`) |
| `SORLEAN_MAIL_FROM` | A sender your provider has verified, e.g. `SORlean <signin@example.com>` |

Opening the provider account and verifying your domain is walked through in [Set up e-mail](/docs/deploy#set-up-e-mail).

Without them you can still invite people: their user is created, the screen tells you no e-mail went out, and you can send the link later with **Send sign-in link**. The full list of variables is in [Deploy on Railway](/docs/deploy#the-variables).

> [!NOTE]
> Your very first sign-in, right after deploying, uses the administrator's API key: copy `SORLEAN_ADMIN_KEY` from the service's **Variables** tab and paste it under **Sign in with an API key instead**. Then invite yourself with your own e-mail address and the **Administrator** role, so from then on you sign in by e-mail like everyone else.

## Invite someone

1. Open **Users & access** and press **Invite user**.
2. Enter their **full name** and **work e-mail**. The sign-in link goes to this address, and one address belongs to one person.
3. Choose the **kind**:
   - **Staff** for the people of your own company.
   - **Customer or supplier (portal)** for an outside contact who should see only their own company's orders and invoices.
4. Tick their **roles** (see below). Staff start with **Employee**, the baseline; add what their job needs.
5. If you work in several companies, tick the **companies** they work in. The first one ticked is their home company.
6. Press **Send invitation**.

They receive an e-mail from you with an **Accept and sign in** button. The button works once, for 15 minutes; after that, they open the sign-in page and enter their address for a fresh link, as the e-mail explains. Their person is also added to **Contacts** (or the existing contact with that address is reused).

## Choose roles

Roles add up, and the widest access wins. Without any role a person can sign in but sees nothing at all.

| Role | For |
|---|---|
| **Employee** | Every staff member: contacts, messaging, their own HR records and tasks |
| **Salesperson** | Their own leads, quotations and orders |
| **Sales manager** | All leads and orders, price lists, teams; designs sales workflows |
| **Accountant** | All of accounting; reads sales and purchases |
| **Billing clerk** | Invoices and payments |
| **Buyer** | Requests for quotation and purchase orders |
| **Warehouse operator** | Transfers, counts and lots |
| **Manufacturing user** | Production and work orders, maintenance |
| **HR officer** | Employees, contracts, time off, expenses, recruitment |
| **Project user** | Projects, tasks and timesheets |
| **Cashier** | Point of sale |
| **Marketer** | Campaigns, mailings, events and website content |
| **Administrator** | Everything, including configuration, security and this screen |
| **Portal customer** | Outside contacts only: their own company's documents |

A typical salesperson is **Employee + Salesperson**; a finance lead **Employee + Accountant**. When none fits, a platform administrator (one who works in every company; on a single-company installation, any administrator) can define a role of their own with grants per domain, level and scope: see [Roles and grants](/docs/security#roles-and-grants). Roles are shared by every company, so the administrator of one company among several uses the existing ones.

## Change roles, resend a link, deactivate

Each person's **⋯** menu offers:

- **Edit roles.** Tick and untick, then **Save roles**. The new rights apply from their next click.
- **Send sign-in link.** Mails a fresh link, for someone whose invitation expired or who lost it.
- **Deactivate.** Their API keys stop working at once, their open sessions end on their next click, and pending sign-in links are cancelled. Their records, messages and history stay where they are, and **Reactivate** gives access back.

To protect you from locking yourself out, you cannot remove your own Administrator role or deactivate yourself, through this screen or the API: ask another administrator.

## Who can do this

Only administrators see **Users & access** in the menu and can invite or change anyone, and only within the companies they belong to themselves: an administrator of one company never sees or manages the people of another. Everything is enforced by the database, so the same rules hold for the API.

## Agents and scripts

AI agents and scripts are not invited: they get a user of kind **agent** with narrow roles (**Read-only agent** to start with) and an API key from the `api_key_create` action. See [AI agents are users](/docs/security#ai-agents-are-users).

Name the person who answers for each agent with the `user_set_principal` action. Every change the agent makes then records the agent, that person and the key it used, so the audit log tells an agent's work from a person's.

## Notifications

Business events pop up top right, for the people whose work they concern: a confirmed order for sales, a posted bill for accounting, a hire for HR. They come from the events of records each person may see, never someone else's company, and never what they did themselves. A click opens the record.

Which events go to whom is set per role. In **Users & access**, **Notifications** shows every role against every domain: a cell says *All* (every event of the domain), a number (that many kinds), or nothing. Platform administrators click a cell to choose the kinds (roles are shared by every company, and so are their rules). Each role starts with the events of its own work; change them freely.

Anyone can mute a kind for themselves: **Mute this kind** on a notification, or **My notifications** in the account menu, where muted kinds can be turned back on. Their colleagues keep theirs.

Over the API: rules are rows of `/core/notification_rules` (role, topic pattern as in webhooks: `sales.sales_order.confirmed` or `sales.%`), and `POST /core/actions/notifications_since` returns what the caller is notified of after an event id, which is how the app polls; `core.notification_mute` mutes or unmutes a topic for the caller.

## The Activity stream

**Activity** in the sidebar is what is happening in the company, live: business events (an order confirmed, an invoice paid) and every change to a record, written by the database itself (who changed which field from what to what). New lines arrive every few seconds. Filter by kind, person or domain, pause it, or press **Full screen** (or F) to put it on a wall display; Escape leaves.

It shows only what you may read: events and changes of records your roles let you see, in your own companies. The history of each company stays with it: an administrator of one company never reads another's.

**Why?** on a line says what caused it: the action someone ran (with its description), a direct write through the API, a scheduled job, or a step of the living company's team. It also lists everything else that happened in the same database transaction (the delivery created when the order was confirmed, the lead marked won, the workflow started), so you see an action's full effect. Over the API every event and audit entry carries `cause` and `txid`: filter `/core/events` and `/core/audit_logs` on `txid` for what happened together.

How long it is kept is the `activity_retention_days` setting, never less than a year: see [Run it in production](/docs/operations).

## The same over the API

Everything on this screen is an API call, so you can onboard people from a script or an HR system:

```bash
# $ADMIN holds an administrator's API key, read from your environment
curl -s -X POST https://erp.example.com/auth/invitations \
  -H "Authorization: Bearer $ADMIN" -H "Content-Type: application/json" \
  -d '{"name": "Ada Lovelace", "email": "ada@example.com", "kind": "internal", "roles": ["employee", "sales_user"]}'
```

The answer holds the new user and `link_sent`; the link itself is only ever in the invitee's inbox. Roles are replaced with `POST /core/actions/user_set_roles {"user_id": 42, "role_codes": ["employee"]}`, and access is switched with `POST /core/actions/user_set_active {"user_id": 42, "active": false}`. Details in [Using the API](/docs/api#invitations).
