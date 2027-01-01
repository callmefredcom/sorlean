# Deploy on Railway

One file, `.railway/railway.ts`, describes a complete SORlean: the gateway serving the API and the web client, a PostgreSQL database and a Redis cache. Applying it creates all three, wires them together and generates the secrets. The first start loads the schema and creates your company.

## Deploy in one click

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/sorlean?utm_medium=integration&utm_source=button&utm_campaign=sorlean)

1. **Click the button** and sign in to Railway. The stack is created in your account and billed to it.
2. **Answer two questions:** `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY` (BE, FR, GB, LU or NL: the localisation pack with the chart of accounts, taxes and tax regimes). The gateway password, the session secret and the administrator's key are generated for you.
3. **Deploy.** The first start installs the PDF engine, loads the schema and creates your company, in a minute or two.
4. **Give it an address** (**Settings → Networking → Generate Domain** on the `sorlean` service), copy `SORLEAN_ADMIN_KEY` from its **Variables** tab, and sign in at `https://<your-domain>/app/`.
5. **Invite your team.** Set the mail variables (`SORLEAN_BASE_URL`, `SORLEAN_EMAIL_PROVIDER` and its key, `SORLEAN_MAIL_FROM`), then open **Users & access** and invite people with their roles, yourself included. See [Invite your team and manage access](/docs/users-access).

The rest of this page does the same from the command line, with the setup kept as code.

> [!TIP]
> Rather hand all of this to an agent? [Deploy with your agent](/deploy) has a prompt for Claude Code, Codex, Gemini CLI and the personal agents (Claude Duet, Dots, Muse, Grok Bot, Instinct): copy it, and the agent does these steps and tells you how to sign in.

## What you get

| Service | What it runs | Why |
|---|---|---|
| `sorlean` | `python server/bootstrap.py serve`: gunicorn with the gateway, the web client at `/app/` and the Help Docs at `/docs` | The API and every screen |
| `Postgres` | PostgreSQL | All business data, rules, permissions and history |
| `Redis` | Redis | Rate limits, browser sessions and caches, shared by every worker. See [Rate limits](/docs/api#rate-limits) |

Railway's managed Postgres and Redis come with their own volumes and backups. The gateway reaches both over Railway's private network.

## Deploy in one apply

1. **Install the Railway CLI and sign in.** `npm i -g @railway/cli`, then `railway login`.
2. **Point the file at your copy of the code.** Fork the repository, then change `github("callmefredcom/sorlean", ...)` in `.railway/railway.ts` to your fork. Set `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY` (BE, FR, GB, LU or NL) in the same file. They are only read on the first start.
3. **Create the project.** From the repository root, run `npm install --no-save railway` (the package the file imports; it stays out of git), then `railway init --name sorlean`.
4. **Check the plan.** `railway config plan` lists the three services and the variables it will create. Nothing changes yet.
5. **Apply.** `railway config apply --yes` creates Postgres, Redis and the service, then deploys it. The first start takes a minute or two while the schema loads. The health check at `/health` waits for it.
6. **Give it an address.** `railway domain -s sorlean`, or in the dashboard open the `sorlean` service, then **Settings → Networking → Generate Domain**, or add your own domain.
7. **Sign in.** Copy `SORLEAN_ADMIN_KEY` from the service's **Variables** tab. Open `https://<your-domain>/app/` and paste it. You are the administrator of your company. Next steps are in [Get started](/docs/start).

> [!NOTE]
> Creating the project starts Railway billing for three services. A small install fits Railway's Hobby plan; the Pro plan, at about $20 a month, is what a company's own installation usually runs on.

## A repository of your own

To keep changing your SORlean after it runs, deploy it from a repository of your own made from the [starter](https://github.com/callmefredcom/sorlean-starter). The repository names the SORlean release you run (`SORLEAN_VERSION`) and holds what your company adds to it (`addons/`, see [Extending](/docs/extending)); its `Dockerfile` builds the two into one image.

1. **Create the repository.** `gh repo create <name> --template callmefredcom/sorlean-starter --private --clone`, or **Use this template** on the starter's page.
2. **Name it in the file.** In `.railway/railway.ts` set `REPO` to `<your account>/<name>`, and `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY`. Commit and push.
3. **Create and apply.** `npm install --no-save railway`, `railway init --name sorlean`, `railway config plan`, then `railway config apply --yes`. Railway's GitHub app needs access to the repository.
4. **Apply once more.** A second `railway config apply --yes` turns on waiting for the tests: from then on a push is deployed once its tests have passed on GitHub, and a push whose tests fail is skipped. `railway config plan` then lists no change to `source.checkSuites`.
5. **Give it an address and sign in**, as in steps 6 and 7 above.

A change is then a migration and its tests in `addons/`, checked by `./test.sh` and pushed; the starter's `AGENTS.md` gives an agent the rules. A migration that fails leaves the database as it was and the running version serving. A daily workflow rehearses the upgrade when SORlean has a newer release and proposes the one-line change. The prompt on [Deploy with your agent](/deploy) takes this route when the agent has a terminal.

### An installation that already runs

An installation made with the one-click template, or from this repository, moves onto a repository of its own in place: the database, the variables, the administrator's key and the address stay as they are.

1. **Back up the database.** Railway's Postgres service has a **Backups** tab.
2. **Create the repository** from the starter, as in step 1 above.
3. **Pin what runs now.** Put the full commit id the `sorlean` service runs in `SORLEAN_VERSION`: it is on the service's active deployment in the dashboard, and in `railway deployment list -s sorlean --json` as `commitHash`. The image is then built from the same code, so the database is neither upgraded nor refused.
4. **Name the repository** in `.railway/railway.ts` (`REPO`). Commit and push.
5. **Plan against the existing project.** `railway link`, `npm install --no-save railway`, then `railway config plan`. It lists nothing to add: the three services are matched by name. It changes the `sorlean` service's source, builder and start command, keeps the generated secrets, and removes the template's group on the canvas, which holds no data.
6. **Apply.** `railway config apply --yes --confirm-destructive`, once the group is the only removal the plan lists. The service is rebuilt from your repository; the health check keeps the running version serving until the new one answers. Waiting for the tests is on from this apply.

The starter's daily workflow proposes the next SORlean release once that release contains the pinned commit.

```text
My SORlean already runs on Railway. Give it a repository of its own, following "An installation that already runs" at
https://sorlean.com/docs/deploy. Ask me for the name of the Railway project and of the repository to create. Before
anything changes, tell me to take a backup of the database and wait until I confirm it is done. Show me the output of
`railway config plan` and wait for my go-ahead before you apply it; stop if it lists anything to add, or any removal
other than the group named sorlean. Never print or paste a secret. When the new deployment is healthy, check that I can
still sign in, tell me the repository's address, and from then on make the changes I ask for there, as its AGENTS.md says.
```

## The variables

The file declares these on the `sorlean` service. Generated values are created on the first apply, kept on later ones, and never appear in the file.

| Variable | Value | Purpose |
|---|---|---|
| `DATABASE_URL` | Reference to `Postgres` | Owner connection. The bootstrap loads the schema with it. Requests never use it: only the scheduled-jobs ticker and the webhook and e-mail worker do, and the setup wizard in a public demo |
| `REDIS_URL` | Reference to `Redis` | Shared rate limits, sessions and caches |
| `SORLEAN_GATEWAY_PASSWORD` | Generated, sealed | Set on the `erp_gateway` role at every start. The gateway signs in with it and holds no privileges of its own |
| `SORLEAN_SECRET_KEY` | Generated, sealed | Encrypts the API key behind each browser session |
| `SORLEAN_ADMIN_KEY` | Generated, readable | API key of the first administrator. Read it once, then create personal keys with `api_key_create` and revoke this one |
| `SORLEAN_COMPANY_NAME`, `SORLEAN_COUNTRY` | `My Company`, `BE` | The first company and its localisation pack (chart of accounts, taxes, tax regimes) |
| `SORLEAN_DOMAINS` | not set: every domain on | The [domains to keep switched on](/docs/modules#use-only-the-domains-you-need), by code and separated by commas (`sales,crm`), read with the first company. What they need is added; the rest are switched off and can be switched on later |

`SORLEAN_TRUST_PROXY` needs no entry on Railway: the bootstrap sets it to `1` when `RAILWAY_ENVIRONMENT_ID` is present, so rate limits count the address Railway's proxy saw. Anywhere else it defaults to `0`, because a client can write `X-Forwarded-For` itself: set it to `1` only when a proxy that sets the header stands in front of the gateway. An explicit value always wins. Railway's edge rewrites `X-Forwarded-For` as *the address it saw, then its own internal hop*, so on Railway the gateway reads the second entry from the end (`SORLEAN_PROXY_HOPS`, 2 there by default, 1 elsewhere).

Variables the file leaves alone are yours to set in the dashboard:

- **Mail** (steps in [Set up e-mail](#set-up-e-mail)): `SORLEAN_EMAIL_PROVIDER` (`resend`, `brevo` or `smtp`), the matching `RESEND_API_KEY`, `BREVO_API_KEY` or `SORLEAN_SMTP_*`, `SORLEAN_MAIL_FROM`, and `SORLEAN_BASE_URL` set to the service's public address — magic links refuse to guess it from request headers. Without these, people sign in with `SORLEAN_ADMIN_KEY`-style API keys only.
- **AI providers:** `GROQ_API_KEY`, `GROQ_TEXT_MODEL`, `HF_API_KEY`, `HF_VISION_MODEL`. See [Run and configure the demo](/docs/demo#environment-variables).
- **Bank feeds:** `ENABLEBANKING_*`. See [Set up bank feeds](/docs/accounting-bank#set-up-bank-feeds).
- **Tuning:** `SORLEAN_RATE_*`, `SORLEAN_SESSION_IDLE`, `SORLEAN_SESSION_MAX`, `WEB_CONCURRENCY` (gunicorn workers, default 2), `SORLEAN_THREADS` (default 8), `SORLEAN_POOL_SIZE`, `SORLEAN_JOBS_EVERY` (seconds between scheduled-job runs, default 600, `0` turns them off), `SORLEAN_WORKER_EVERY` (seconds between webhook and e-mail rounds, default 5, `0` turns the worker off). See [Run it in production](/docs/operations).
- **The contact form:** `SORLEAN_CONTACT_TO`, the address that receives each enquiry sent from the buyers' pages (`/contact`); the enquiry is also a CRM lead of the storefront's company (`SORLEAN_SITE_ID`) or a shared lead without one. Without the variable the lead is still created. `SORLEAN_RATE_CONTACT` (default `5/3600`) caps enquiries per address.
- **Upgrades:** a start applies pending migrations. `SORLEAN_AUTO_MIGRATE=0` makes it refuse to start instead, for upgrades by hand after a backup. See [Upgrade safely](/docs/upgrades).
- **Storefront:** `SORLEAN_STOREFRONT_HOST` and `SORLEAN_SITE_ID`, in [A public demo](#a-public-demo) below; the same two variables serve your own shop.
- **Demo:** `SORLEAN_SEED_DEMO`, `SORLEAN_PUBLIC_DEMO` and `SORLEAN_RATE_AI_DAILY`, below.
- **The public site:** `SORLEAN_PUBLIC_SITE=1` serves sorlean.com's own pages on this installation: the landing page, the pages for companies, the prompt library, the contact form, the sitemap and `llms.txt`. It defaults to `1` with a demo (`SORLEAN_PUBLIC_DEMO=1`, or the demo keys `./demo.sh` passes) and to `0` otherwise, so a company's own installation serves the web client at `/app/`, the API and the Help Docs, sends `/` to `/app/`, and tells search engines to stay out.

## Set up e-mail

SORlean sends three kinds of mail: the sign-in links and invitations, the messages people send from a record, and the mail its actions queue (payment reminders, mailings, your own add-on's notices). All of it goes out through one account, from an address on a domain you own: [Resend](https://resend.com) or [Brevo](https://www.brevo.com) over their API, or any other mail service over SMTP.

1. **Open an account** with Resend or Brevo, or take the SMTP details of the mail service you already use.
2. **Add your domain there.** A subdomain kept for this, such as `mail.example.com`, leaves your everyday mailbox untouched. The provider shows a few DNS records (they sign your mail and name the provider as an allowed sender).
3. **Create those records** where your domain's DNS is managed, then press the provider's verify button. Until the domain shows as verified, the provider refuses to send from it.
4. **Create an API key** at the provider, limited to sending where it offers that.
5. **Set the variables** on the `sorlean` service in the Railway dashboard (**Variables**), and nowhere else: `SORLEAN_EMAIL_PROVIDER` (`resend`, `brevo` or `smtp`), the key in `RESEND_API_KEY` or `BREVO_API_KEY`, `SORLEAN_MAIL_FROM` with an address on the verified domain (`Acme <erp@mail.example.com>`), and `SORLEAN_BASE_URL` with the installation's public address. Paste the key into that tab only, never into a conversation with an agent or into the repository.
6. **Try it.** Open **Users & access**, invite yourself and check the link arrives. See [Invite your team and manage access](/docs/users-access).

Over SMTP, step 5 takes `SORLEAN_EMAIL_PROVIDER=smtp`, `SORLEAN_SMTP_HOST`, `SORLEAN_SMTP_USER` and `SORLEAN_SMTP_PASSWORD` in place of the key, with `SORLEAN_SMTP_PORT` (default 587) and `SORLEAN_SMTP_SECURITY` (`starttls`, the default, or `ssl` on port 465) when the service asks for them. The connection is always encrypted and the server's certificate is verified. Some hosting plans block outgoing SMTP ports: when a delivery fails with "smtp could not be reached", check that with your host, or use Resend or Brevo, which go over HTTPS.

### A mail server for a mailing

A mailing can leave through an SMTP account of its own, a newsletter service for instance, while sign-in links and everything else keep using the installation's account. Two places are involved, and the password is only ever in the second:

1. **The record.** Under `/comms/mail_servers`, add an outgoing `smtp` server with its `host`, `username`, `encryption` (`starttls` or `ssl`) and a `secret_variable` such as `SORLEAN_SMTP_PASSWORD_NEWS`. Choose it on the mailing (`mail_server_id`); the mailing's `email_from` is the sender.
2. **The environment.** On the `sorlean` service, set `SORLEAN_SMTP_PASSWORD_NEWS` to the password and `SORLEAN_SMTP_HOST_NEWS` to the same host as the record.

The second variable is what keeps the password safe: the worker sends a password only to the host the environment names for it, so a record that points the variable at another host gets a failed delivery whose `failure_reason` names the variable to check, and no connection is opened. A server without `secret_variable`, or switched off, sends nothing: its mailings go through the installation's account. The older `secret` field is deprecated and is not used to send.

When a mail does not arrive, `POST /core/actions/ops_status` lists the failed deliveries, each `comms.delivery` row carries the provider's answer in `failure_reason`, and `comms.delivery_retry` queues them again once the cause is fixed. See [Run it in production](/docs/operations).

To send mail from a rule of your own, queue it and let the worker send it: write a row in `comms.template` (its `entity`, a `code`, a subject and a body with `{{column}}` placeholders) and call `comms.send_template` with the code and the row's id, or call `comms.post_message` with the kind `email_out`. The provider key or SMTP password stays with the server; no rule or add-on calls the provider itself.

## Every variable in one block

The same list as a block you can paste into **Variables → Raw Editor** and fill in. On Railway, the IaC file already
generates the secrets and wires the database and Redis references, so only the optional groups below are yours to add.

```bash
# ── Required ────────────────────────────────────────────────────────────────
DATABASE_URL=postgresql://user:password@host:5432/sorlean   # owner connection; the bootstrap loads the schema with it
REDIS_URL=redis://default:password@host:6379                # rate limits, sessions and caches, shared by every worker
SORLEAN_GATEWAY_PASSWORD=<openssl rand -hex 20>             # set on the erp_gateway role at every start (16+ chars)
SORLEAN_SECRET_KEY=<openssl rand -hex 32>                   # encrypts the API key behind each browser session
SORLEAN_ADMIN_KEY=<openssl rand -hex 24>                    # first administrator's API key, registered on first start (32+ chars)
SORLEAN_COMPANY_NAME=My Company                             # first company, read on first start only
SORLEAN_COUNTRY=BE                                          # its localisation pack: BE, FR, GB, LU or NL
# SORLEAN_DOMAINS=sales,crm                                # the domains to keep switched on, read on first start only (default: all)
SORLEAN_TRUST_PROXY=1                                       # behind a proxy that sets X-Forwarded-For (default: 1 on Railway, 0 elsewhere)
# SORLEAN_TRUST_CLOUDFLARE=1                               # behind Cloudflare's proxy (orange cloud): visitors' addresses from CF-Connecting-IP

# ── Magic-link sign-in (recommended; without it, people sign in with API keys) ─
SORLEAN_BASE_URL=https://erp.example.com                    # public address the links point at (never taken from headers)
SORLEAN_EMAIL_PROVIDER=resend                               # resend | brevo | smtp | console (console = link in the server log)
RESEND_API_KEY=                                             # when the provider is resend
BREVO_API_KEY=                                              # when the provider is brevo
# SORLEAN_SMTP_HOST=smtp.example.com                        # when the provider is smtp: any SMTP server
# SORLEAN_SMTP_PORT=587                                     # default 587, or 465 with SORLEAN_SMTP_SECURITY=ssl
# SORLEAN_SMTP_SECURITY=starttls                            # starttls | ssl; always encrypted, certificate verified
# SORLEAN_SMTP_USER=
# SORLEAN_SMTP_PASSWORD=
# SORLEAN_SMTP_PASSWORD_NEWS=                              # a mail server of a mailing (comms.mail_server.secret_variable): its password
# SORLEAN_SMTP_HOST_NEWS=smtp.news.example.com              # and the one host that password may be sent to
SORLEAN_MAIL_FROM=SORlean <signin@erp.example.com>          # From header, a sender your provider has verified

# ── AI assistant and setup wizard (optional; 503 assistant_not_configured without) ─
GROQ_API_KEY=
GROQ_TEXT_MODEL=
HF_API_KEY=
HF_VISION_MODEL=

# ── Bank feeds over PSD2 (optional; see /docs/accounting-bank) ──────────────
ENABLEBANKING_APP_ID=
ENABLEBANKING_PRIVATE_KEY_FILE=
ENABLEBANKING_REDIRECT_URL=

# ── Tuning (optional; sensible defaults) ────────────────────────────────────
WEB_CONCURRENCY=2                                           # gunicorn workers
SORLEAN_THREADS=8                                           # threads per worker
SORLEAN_POOL_SIZE=10                                        # database connections per worker
SORLEAN_SESSION_IDLE=43200                                  # session idle timeout, seconds
SORLEAN_SESSION_MAX=604800                                  # session absolute lifetime, seconds
SORLEAN_JOBS_EVERY=600                                      # seconds between runs of the scheduled jobs (0 = off)
# SORLEAN_RATE_API=1200/60                                  # override any rate limit as <count>/<seconds>
# SORLEAN_ADDONS=owner/repo[@ref]                           # add-ons installed at start: one per repository, or each folder of its addons/ (see /docs/extending#private-add-ons)
# SORLEAN_ADDONS_TOKEN=                                     # a GitHub token that may read them

# ── Files in Cloudflare R2 (optional; without it files stay in the database) ─
# R2_ACCOUNT_ID=                                            # see /docs/files: two buckets, one API token with Object Read & Write
# R2_ACCESS_KEY_ID=
# R2_SECRET_ACCESS_KEY=
# R2_BUCKET=sorlean-files                                   # private files, read through the server
# R2_PUBLIC_BUCKET=sorlean-media                            # public files (product images)
# R2_PUBLIC_URL=https://media.example.com                   # the public bucket's custom domain

# ── Public storefront, served by this same service (optional) ───────────────
# SORLEAN_STOREFRONT_HOST=shop.example.com                  # requests for this host get the storefront; point a domain at the service
# SORLEAN_SITE_ID=1                                         # the web.site it shows

# ── Public demo instead of an empty company (never with real data) ──────────
# SORLEAN_SEED_DEMO=1
# SORLEAN_PUBLIC_DEMO=1
# SORLEAN_PUBLIC_SITE=1                                    # sorlean.com's pages (landing, companies, prompts, contact, sitemap); default 1 with a demo, else 0
# SORLEAN_RATE_AI_DAILY=1000/86400                          # AI requests per day for the whole server (the demo's default)
# SORLEAN_EMAIL_PROVIDER=console                            # nobody signs in by e-mail on a demo
```

## What the first start does

`server/bootstrap.py` runs before gunicorn on every start, under a PostgreSQL advisory lock so that replicas take turns:

1. **Schema.** If the database is empty, it loads `sql/*.sql` in order. That is the same schema `load.sh` loads locally, about three seconds on PostgreSQL 18.
2. **Gateway password.** It sets `erp_gateway`'s password from `SORLEAN_GATEWAY_PASSWORD`. The schema's placeholder password never survives a start.
3. **First company.** If there is no company yet, it creates one from `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY`, loads the country's localisation pack, and creates the administrator `admin`, whose key is `SORLEAN_ADMIN_KEY`. With `SORLEAN_DOMAINS` set, it keeps those domains switched on, with the ones they need, and switches off the others.
4. **Storefront key.** With `SORLEAN_STOREFRONT_HOST` set, it issues a fresh API key for the site company's `public` user (revoking the previous one) and sets the site's address to that host. The key stays in memory and is handed to the server through its environment; it is never printed.
5. **Serve.** It starts gunicorn on `$PORT`. The gateway connects as `erp_gateway`, and Redis is used through `REDIS_URL`.

While it runs, the service also works through the **scheduled jobs** (`core.job`: scheduled posting, leave accrual, contract expiry, dunning, replenishment, trash and token purges, workflow escalation, expired demo companies). Every `SORLEAN_JOBS_EVERY` seconds a background thread calls `core.run_due_jobs()` on the owner connection; a PostgreSQL advisory lock lets one worker run them at a time. Failures are recorded on the job (`last_status`, `last_error`) and logged without details.

The build step, `python server/bootstrap.py fetch-typst`, installs the pinned Typst binary used for PDF documents, after checking its checksum. A deploy without a build step (the **Deploy on Railway** button's template keeps none) gets it on the first start instead; if the download fails, PDFs answer 503 `pdf_unavailable` and everything else runs.

## A public demo

This is how sorlean.com runs: one web service, PostgreSQL and Redis, with the admin client on the main domain and the storefront on a second one.

```bash
SORLEAN_SEED_DEMO=1                  # Northwind Trading and its two subsidiaries instead of an empty company
SORLEAN_PUBLIC_DEMO=1                # sign-in cards, the setup wizard, and the showroom rules below
SORLEAN_STOREFRONT_HOST=shop.example.com
SORLEAN_BASE_URL=https://example.com
SORLEAN_EMAIL_PROVIDER=console
GROQ_API_KEY=...  GROQ_TEXT_MODEL=...   # the wizard's proposals and the assistant (use a key with its own spending limit)
```

Then give the service both domains in Railway (**Settings → Networking → Custom domain**, once for `example.com` and once for `shop.example.com`) and create the two CNAME records and two `_railway-verify` TXT records Railway shows you.

**Behind Cloudflare's proxy** (orange cloud), two more settings:

- In Cloudflare, set **SSL/TLS → Overview** to **Full**. *Flexible* sends plain HTTP to Railway and ends in a redirect loop.
- On the service, set `SORLEAN_TRUST_CLOUDFLARE=1`. Every request then reaches Railway from a Cloudflare edge, so without it all visitors would share the same rate limits and the wizard's one-company-a-minute slot. With it, the gateway reads the visitor's address from `CF-Connecting-IP`, and only when the request comes from one of Cloudflare's published address ranges, so someone calling the service's `up.railway.app` address directly cannot forge it.

What a visitor gets:

- **Their own company, in seconds.** The sign-in page leads with **Create my company**: [the setup wizard](/docs/demo#the-setup-wizard) turns a sentence about their business into a real company with its own people, products and history. It is fully editable and isolated from everyone else's by row-level security, and it is deleted 24 hours later by the hourly `demo.purge_expired` job.
- **A read-only showroom.** The nine Northwind seats are listed below it. Every request they make that could change data runs in a read-only transaction, so PostgreSQL itself refuses the write, whatever the endpoint. The answer is `403 demo_showroom`, with a hint pointing to the wizard. Reading, search, the assistant, PDFs and the playground's `GET` calls work as usual. The client hides editing for these seats and shows a banner with **Create my company**. Nothing a stranger types can reach the shared company, or the storefront that shows it.
- **The storefront** on the second domain, served by the same process. It calls the API in-process with the site's public key, so there is no network hop and no second service to run. A visitor's cart, checkout and contact form work as on any shop: they use the public user's own actions, which the showroom rule does not touch.
- **A ceiling on AI costs.** `SORLEAN_RATE_AI_DAILY` caps the AI requests of the whole server per day (default `1000/86400` in a public demo). Past it, the assistant and the wizard's proposal answer `429 ai_daily_limit` until the next day; everything else keeps working. Per-visitor limits apply as well.

> [!WARNING]
> Never put real data in a public demo. Anyone can sign in to the showroom seats, administrator included; the showroom only stops them from changing anything.

A public demo runs one gunicorn worker, because the wizard keeps its provisioning jobs in memory. Each start hands out fresh demo keys and revokes the previous ones, and a demo database is rebuilt from scratch when the SQL files change, so a redeploy always shows the current version.


A public demo also runs the living company of [It Is Alive](/docs/alive) (`SORLEAN_ALIVE`, default on; `SORLEAN_ALIVE_EVERY` for the pace). Consider `activity_retention_days` (see [Run it in production](/docs/operations)) so the showroom's history stays small.

## Any container platform

`Dockerfile` builds the same service for Fly, Render, Kubernetes or a plain Docker host: Python 3.12, the pinned requirements, the PDF engine, and `python server/bootstrap.py serve` as the command, with `/health` as the health check. Give the container the variables of the block above: `DATABASE_URL` (owner connection), `REDIS_URL`, `SORLEAN_GATEWAY_PASSWORD`, `SORLEAN_SECRET_KEY`, and `SORLEAN_ADMIN_KEY` with `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY` for the first start. The first start does what it does on Railway: schema, gateway password, company, administrator. Set `SORLEAN_TRUST_PROXY=1` behind a proxy that writes `X-Forwarded-For`.

`compose.yaml` runs the whole thing on one machine for evaluation and development, PostgreSQL and Redis included, with the demo loaded; see [Run and configure the demo](/docs/demo#with-docker).

## Updating

Push to the branch and Railway redeploys. On an existing database, the start applies the pending migrations from `migrations/` in one transaction and checks the result against a fresh install before it commits; anything different rolls the whole upgrade back and the previous release keeps running. `SORLEAN_AUTO_MIGRATE=0` makes the start refuse while migrations are pending, for upgrades by hand after a backup. [Upgrade safely](/docs/upgrades) describes the procedure and [Extending SORlean](/docs/extending) how changes are written.

## Adding the public storefront

The storefront (`storefront/server.py`) deploys as a second service from the same repository, next to the gateway:

1. In the dashboard, add a service from the repository with the start command `gunicorn -w 2 -b [::]:$PORT 'storefront.server:create_app()'`.
2. Create an API key for the company's `public` user with `api_key_create` (as the administrator), and set it as `SORLEAN_SITE_KEY` on the new service.
3. Set `SORLEAN_API_URL` to the gateway's private address (`http://${{sorlean.RAILWAY_PRIVATE_DOMAIN}}:${{sorlean.PORT}}`), `SORLEAN_SITE_ID`, a random `SORLEAN_SITE_SECRET`, and `SORLEAN_SITE_SECURE=1`.
4. Give it a domain, and put that address in the site's `domain` so the admin dashboard links to it.

The storefront never needs the database: an API key and the gateway's address are all it holds.

## A Deploy on Railway button

To offer the same setup to others in one click, turn a deployed project into a template:

1. **The repository must be public.** A template clones the GitHub source into the deployer's own account, which a private repository refuses.
2. Deploy once (above), then run `railway templates create --json` against the project (or use **Settings → Generate Template from Project** in the dashboard). Railway turns the three services, their variable references and the secret generators into an unpublished template and prints its code. Each deploy from it generates its own secrets.
3. Know what a generated template leaves out: plain values (deployers are asked for `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY`, which is what you want) and the build command (the first start installs Typst instead). Tidy names and the overview text in the dashboard's template editor, and only **publish** it if you want it listed on the marketplace: the button works with an unpublished template's code too.
4. Put the button in your README, with your template's code:

```md
[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/YOUR_TEMPLATE_CODE?utm_medium=integration&utm_source=button&utm_campaign=sorlean)
```

Whoever clicks it gets their own copy of the whole stack — gateway, PostgreSQL, Redis, secrets generated — billed to their account, not yours.
