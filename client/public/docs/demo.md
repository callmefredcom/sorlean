# Run and configure the demo

One command loads a complete demo business into PostgreSQL and serves the API, the browser client and this documentation. This page covers what you need, what gets loaded, how to configure the AI providers, and how to reset, test and deploy.

## Prerequisites

- **PostgreSQL 15 or later** with the contrib extensions `citext`, `pg_trgm`, `btree_gist`, `pgcrypto` and `unaccent`. The role that loads the schema needs `CREATEROLE`: field permissions use one database role per permission profile, created on first use.
- **Python 3.10 or later** with the packages in `requirements.txt` (psycopg with its pool, `pyyaml`, `jsonschema`, `gunicorn`). Use a virtual environment at `.venv`; `demo.sh` picks up `.venv/bin/python` when it exists and falls back to `python3`.
- **The client's CSS** is compiled by `client/build.sh` with Tailwind's standalone binary, fetched once from the official release and checked against a pinned sha256. There is no Node, npm or `node_modules`. `demo.sh` runs the build for you when `client/public/assets/app.css` is missing.
- **Typst**, for PDF documents: `tools/get-typst.sh` fetches a pinned, sha256-verified binary into `.bin/`. Without it, the PDF endpoints answer 503 `pdf_unavailable` and everything else works.

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
./tools/get-typst.sh
```

## Start the demo

```bash
./demo.sh                          # database sorlean_demo, port 8080
./demo.sh sorlean_demo 8090        # choose the database and the port
```

`demo.sh` connects through `PGHOST` (default `/tmp`) as `PGUSER` (default `postgres`); set both if your installation differs, for example `PGHOST=/tmp PGUSER=$(whoami) ./demo.sh` on a Homebrew PostgreSQL, where the role is your own user. Before it loads anything, `load.sh` checks the connection, the role's right to create roles, the server version and the five extensions, and names what is missing and how to fix it. It then:

1. Drops and recreates the database and loads the schema (`load.sh`: every `sql/NN_*.sql` file in order, stopping at the first error).
2. Loads `demo/seed.sql`, the Northwind Trading group, then attaches its product photos and staff photos (`demo/media`, see [Files and images](/docs/files#in-the-demo)).
3. Creates an API key for each demo user and writes them to `demo/.keys.json` (readable by you only).
4. Starts the server on `127.0.0.1` with `--demo`, as the unprivileged `erp_gateway` role.

Open `http://127.0.0.1:8080/` for the landing page: the context, what the project sets out to prove, and scenarios that each sign you in as the right user. The client is at [/app/](/app/), the API playground at [/app/api](/app/api) and the schema explorer at [/app/schema](/app/schema).

> [!WARNING]
> `--demo` hands out API keys to anyone who can reach the server, through `GET /demo/users`. The server refuses to start with it on anything but a loopback address unless `SORLEAN_PUBLIC_DEMO=1` says the keys are meant to be public, as on sorlean.com. Never use it on a server other people can reach with real data.

## With Docker

Without a local PostgreSQL, `compose.yaml` starts PostgreSQL, Redis and SORlean with the demo in one command. The two secrets are generated in the shell that starts it and never written down:

```bash
SORLEAN_GATEWAY_PASSWORD=$(openssl rand -hex 20) SORLEAN_SECRET_KEY=$(openssl rand -hex 32) docker compose up --build
```

The first start builds the image, loads the schema and the demo, and answers at `http://127.0.0.1:8080/` once `/health` says ok (a minute or two). It runs as a public demo on your machine only: the sign-in page offers the demo users and the setup wizard. For an empty company of your own, start it with `SORLEAN_SEED_DEMO=0`, `SORLEAN_ADMIN_KEY=$(openssl rand -hex 24)`, `SORLEAN_COMPANY_NAME` and `SORLEAN_COUNTRY`, and sign in with that key. The data lives in the `sorlean-postgres` volume; `docker compose down -v` removes it.

## What the demo contains

Northwind Trading is a fictional distributor of office furniture, IT equipment and pantry supplies, with installation and workplace-consulting services. It is three companies:

| Company | Country, currency | Modules |
|---|---|---|
| Northwind Trading (Brussels) | Belgium, EUR | Every module |
| Northwind France SAS (Lyon) | France, EUR | CRM, sales, purchasing, people, workflow definitions |
| Northwind Trading UK Ltd (Birmingham) | United Kingdom, GBP | CRM, sales, purchasing, people, workflow definitions |

Each company has its localisation pack (chart of accounts, taxes, tax regimes), its users, and a year of back-dated history: leads, quotations, orders, deliveries, invoices and payments, purchases, stock, manufacturing, employees and expenses, projects and timesheets, point of sale, website and marketing. Every state change in that history went through the same action functions the API uses.

Northwind Trading also runs four workflows: large order approval, expense approval, new-hire onboarding and month-end close, with open tasks waiting in several users' My work. See [Workflows](/docs/workflows).

Insights holds the company's business definitions (revenue, overdue, open order), five verified questions and a shared board, *Monday review*, with a period filter. Open it as Maria, then as Sam: the same board shows Sam only his own customers, because each card runs with the viewer's permissions. On the public demo the Northwind seats are read-only, so saving, pinning, subscribing and verifying are for a company of your own from the setup wizard. See [AI dashboards and automated reports](/docs/insights).

## The storefront add-on

The demo's public website runs as a separate process, so the admin demo stays exactly as it is without it:

```bash
./site.sh [port] [api_url] [db] [site_id]     # defaults: 8091, http://127.0.0.1:8090, sorlean_demo, 1
```

It needs the API running first. It creates an API key for the site company's `public` user, passes it to the storefront through the environment, and sets the site's address so the admin dashboard links to it. Then browse `http://127.0.0.1:8091/`, place an order with the test card, and watch it appear in **Quotations & Orders**; send the contact form and it appears in **Leads**. See [Website and marketing](/docs/website-marketing#the-public-storefront).

| Storefront variable | Purpose |
|---|---|
| `SORLEAN_API_URL` | The gateway it talks to |
| `SORLEAN_SITE_KEY` | API key of the site company's `public` user (set by `site.sh`; never logged) |
| `SORLEAN_SITE_ID` | The `web.site` to serve |
| `SORLEAN_SITE_SECRET` | Signs the forms' CSRF tokens; random per start when unset |
| `SORLEAN_SITE_SECURE` | `1` behind HTTPS, so cookies get the Secure flag |

## Demo users and roles

| Login | Roles | What they see |
|---|---|---|
| `admin` | admin | Every company and every domain |
| `maria` | employee, sales_manager | All leads and orders, price lists |
| `sam` | employee, sales_user | Only their own leads and orders |
| `sue` | employee, sales_user | Only their own leads and orders |
| `alex` | accountant, employee | The books, plus read access to sales and purchases |
| `hana` | employee, hr_officer | Employees, contracts and salaries |
| `will` | employee, inventory_user | Transfers and stock |
| `robo` | agent_readonly | An AI agent: reads everything, changes nothing |
| `globex` | portal | A portal customer: their own orders and invoices, no product costs |

Pick a user on the sign-in page to see the same data through their roles. To use a user's key from the command line, read it from `GET /demo/users` on the demo server. More on roles in [Users, roles and permissions](/docs/security).

## Environment variables

Set these in the environment, or in a `.env` file at the project root (`KEY=VALUE` lines). A real environment variable wins over `.env`. Key values are never logged or returned by the server.

| Variable | Purpose |
|---|---|
| `GROQ_API_KEY` | Key for the text model: assistant questions, the setup wizard, workflow drafting |
| `GROQ_TEXT_MODEL` | Name of the text model |
| `GROQ_BASE_URL` | Optional; an OpenAI-compatible endpoint (default: Groq's) |
| `HF_API_KEY` | Key for the vision model that reads receipts and bills |
| `HF_VISION_MODEL` | Name of the vision model |
| `HF_BASE_URL` | Optional; default: the Hugging Face router |
| `SORLEAN_DSN` | Connection of the API server (`demo.sh`: `host=$PGHOST dbname=<db> user=erp_gateway`) |
| `SORLEAN_PROVISION_DSN` | Privileged connection used only by the setup wizard (`demo.sh`: the database owner) |
| `SORLEAN_POOL_SIZE` | Connections in the server's pool (default 10) |
| `SORLEAN_SPEC`, `SORLEAN_CLIENT` | Paths of the OpenAPI file and the client directory, for `create_app()` |
| `SORLEAN_LOG` | Set to anything to log each request in the development server |
| `REDIS_URL` | Redis for rate limits, sessions and caches, shared by every worker (`redis://...`). Without it, each server process keeps its own |
| `SORLEAN_SECRET_KEY` | Encrypts the API key stored with each browser session. Set a long random value in production; without it, sessions end when the server restarts |
| `SORLEAN_SESSION_IDLE`, `SORLEAN_SESSION_MAX` | Session idle timeout and absolute lifetime in seconds (default 43200 and 604800) |
| `SORLEAN_RATE_<NAME>` | Overrides a rate limit, `<count>/<seconds>`; names in [Using the API](/docs/api#rate-limits) |
| `SORLEAN_EMAIL_PROVIDER` | `resend`, `brevo`, `smtp` or `console` for the magic sign-in mail. Default: whichever provider key is set, else `smtp` when `SORLEAN_SMTP_HOST` is set, else `console` (the link goes to the server log) |
| `RESEND_API_KEY`, `BREVO_API_KEY` | The chosen provider's API key |
| `SORLEAN_SMTP_HOST`, `SORLEAN_SMTP_PORT`, `SORLEAN_SMTP_SECURITY`, `SORLEAN_SMTP_USER`, `SORLEAN_SMTP_PASSWORD` | Any SMTP server, with the provider `smtp`: port 587 and `starttls` by default, or `ssl` on 465 |
| `SORLEAN_MAIL_FROM` | The From header, e.g. `SORlean <signin@your-domain.com>` (required with a provider) |
| `SORLEAN_BASE_URL` | Public address magic links point at, e.g. `https://erp.example.com` (required with a provider; never derived from the request's Host header) |
| `SORLEAN_TRUST_PROXY` | `1` behind a proxy that sets `X-Forwarded-For`, so limits count the real client address |
| `SORLEAN_PROXY_HOPS` | How many trusted proxies write `X-Forwarded-For` entries: the client address is that many from the end. Default 1, or 2 on Railway (its edge adds an internal hop after the address it saw) |
| `PGHOST`, `PGUSER` | Where and as whom `demo.sh`, `load.sh`, `test.sh` and the tests connect |

Without the AI keys everything works except the assistant and the wizard's blueprint proposal, which return 503 `assistant_not_configured`. `GET /assistant/config` shows which models are configured, by name only. Every provider call is logged with its tokens and cost on [/app/ai-usage](/app/ai-usage); see [The AI assistant](/docs/assistant).

## The setup wizard

The landing page's "Open the demo" leads to [/app/setup](/app/setup), where a visitor gets a company of their own instead of Northwind:

1. **Describe your business** in up to 1,000 characters.
2. **Review the blueprint.** The text model proposes a company name, a country among the five packs (Belgium, France, United Kingdom, Luxembourg, Netherlands), a currency, the modules it needs with a one-sentence reason each and, optionally, products, customers, suppliers and staff named for the sector. Every field is checked; anything odd falls back to the Northwind defaults. Edit it freely: choosing a domain adds what it depends on.
3. **Provision.** A real company is created step by step, each module in its own transaction, with live counts and timings, then an API key per seat.
4. **Pick a seat** among the users that fit the chosen modules (administrator, sales manager, salesperson, accountant, HR officer, warehouse operator, read-only agent, portal customer) and land in a workspace scoped to your setup.
5. **Build it yourself.** In the top bar, beside **Your setup**, **Build it yourself** shows the prompt that has your coding agent (Claude Code or Codex) rebuild this company in your own repository: your description, the same modules, country, products and plant floor, then a first app for your team and the steps to put it online. Copy it or download it, or adjust every answer in the [prompt builder](/prompt-builder). It is the way to keep the company after its 24 hours, and to go on shaping it with your agent. See [Prompts for coding agents](/docs/agent-prompts).

Visitor logins get a random prefix, so visitors never clash, and row-level security keeps each visitor's company apart from Northwind and from each other. Three provisioning jobs run at a time, one per address per minute. These routes exist only with `--demo` or a public demo and are not part of the OpenAPI contract.

## Resetting

Stop the server, then run `./demo.sh` again: it drops the database and loads everything from scratch, with new keys. The database cannot be dropped while the server still holds connections to it.

A visitor company expires after 24 hours. `demo.purge_expired()` deletes expired companies children-first through the foreign-key graph, or deactivates the company and its users when something cannot go. It is registered as an hourly `core.job`, run by the server's job ticker when `SORLEAN_JOBS_DSN` is set (the deployed server sets it); on a local demo, run `select demo.purge_expired();` yourself.

The living company of [It Is Alive](/docs/alive) is reborn every day the same way, by the server that runs it.

## Running the tests

```bash
./test.sh sorlean_test                     # reload the schema, run every suite (SQL, units, API, upgrade, contention, integrations, browser)
./test.sh sorlean_test sql                 # the SQL suites only
```

`test.sh` runs 2,064 SQL assertions: accounting, supply chain, manufacturing, HR and projects, POS and website, security, multi-currency, multi-country, platform conventions, workflows, closing, VAT returns, assets, collections, advanced taxes and bank reconciliation. They pass on PostgreSQL 15 and 18. After a clean pass it runs `tools/gen_stats.py`, which measures every figure the landing page, the README and these docs quote (tables, columns, actions, API operations, assertions, the demo's orders and leads) on a scratch database with the demo loaded, and writes the measured values in. A sentence that was reworded so its figure can no longer be found stops the run and names the file. `tests/e2e_api.py` loads a fresh database (`sorlean_e2e` by default, or the name you pass), starts the server on port 8765 as `erp_gateway` over TCP on 127.0.0.1, and drives quote to cash, permissions, filters, idempotency, custom fields, the setup wizard, workflows, browser sessions and rate limits over HTTP as AI agents (335 checks). Every response is validated against `openapi/sorlean.yaml`. `tests/browser.py` loads the demo and clicks through the web client in a headless Chromium as Maria, Sam and Alex. Every suite reads `PGHOST` and `PGUSER`, and `./test.sh` runs them all, failing when any of them fails.

## In production

To host SORlean with PostgreSQL and Redis in one apply, see [Deploy on Railway](/docs/deploy). On any other platform:

- Run the WSGI app with gunicorn behind a proxy that terminates TLS:

```bash
SORLEAN_DSN="host=db.internal dbname=sorlean user=erp_gateway password=..." \
  gunicorn -w 4 --threads 8 'server.sorlean_api:create_app()'
```

- The server logs in as `erp_gateway`, a role with no privileges of its own that switches to `erp_api` and the caller's identity on each request. The schema creates it with a placeholder password: change it before anything else, `alter role erp_gateway password '...'`.
- Never pass `--demo` in production, and do not load `demo/seed.sql`. The first company and administrator are created in SQL; after that, keys come from `api_key_create`.
- Set `REDIS_URL` so rate limits and sessions are shared by every worker, `SORLEAN_SECRET_KEY` to a long random value, and `SORLEAN_TRUST_PROXY=1` behind a proxy. See [Rate limits](/docs/api#rate-limits).
- `server/bootstrap.py serve` runs the scheduled `core.job` rows and the webhook and e-mail worker inside the gateway when `SORLEAN_JOBS_DSN` is set (`./demo.sh` sets it); with plain gunicorn, set it to the owner connection or run `python server/worker.py`. No exchange-rate feed is included: rates are entered with `core.set_rates`.
- `python3 server/sorlean_api.py --port 8080` runs the standard library's threaded server, for development only.
