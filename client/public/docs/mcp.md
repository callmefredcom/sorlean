# Connect an MCP client

Give claude.ai, ChatGPT, Claude Code, Cursor, Codex or Gemini a SORlean to talk to. Every SORlean serves a Model Context Protocol server at `/mcp`, and the same server runs locally as one Python file: the agent gets fourteen tools that become ordinary API requests under your key, the database keeps every rule, and nothing new is allowed by connecting. Two minutes on the public demo, then your own installation.

## What the agent can do once connected

- **Look around.** Who it is, which domains exist, what a resource or an action looks like, with every field, state and enum.
- **Read.** Lists with filters, one record with its references expanded, search across every entity, the business events since a point in time, any Help Docs page.
- **Act, carefully.** Create and update rows, run business actions, each in one transaction with an idempotency key, and rehearse any write with a dry run that rolls back.
- **Nothing more than its key allows.** Roles, key scope, row-level security, column privileges and the audit log apply exactly as they do to curl. The server decides nothing.

## Two minutes on the public demo

:::steps
- mcp-remote | Add the demo as a connector | | In claude.ai, ChatGPT, Claude Code, Cursor, Codex or Gemini, add `https://sorlean.com/mcp`: nothing to install and no key to find, you are **robo**, the read-only agent. The blocks are under [Your client](#your-client).
- mcp-ask | Ask it something | | Start with *"Who am I in SORlean, and what may I see?"*, then one of the [questions to ask](#questions-to-ask). Watch `whoami`, `domains` and `describe` fire before any data is read.
- mcp-key | Bring a key when you want more | | A key sent as `Authorization: Bearer` makes the server act as that user: another demo seat from `https://sorlean.com/demo/users`, a company of your own, or a real installation. See [A company the agent may write to](#a-company-the-agent-may-write-to).
- mcp-local | Or run the file locally | | `server/mcp.py` speaks the same protocol over standard input and output, with the key in its environment: for Claude Desktop, and for any client that cannot send a header.
:::

Nothing to install for a first look: the public demo answers without a key, as robo.

```bash
curl -s -X POST https://sorlean.com/mcp -H "Content-Type: application/json" \
  -d '{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "whoami"}}'
```

> [!NOTE]
> The demo users share **Northwind**, a showroom: every read works, every write (a dry run included) answers 403 `demo_showroom`. To let the agent write, give it a company of its own ([A company the agent may write to](#a-company-the-agent-may-write-to)) or a real installation.

## Your client

Two ways in. **Remote**: every SORlean serves the server at `/mcp` (Streamable HTTP, POST only, no session), so a client adds a URL and sends its key as a header; on the public demo the key is optional. **Local**: the client starts `server/mcp.py` itself over standard input and output, with the URL and the key in its environment. Same tools either way.

### claude.ai, on the web and the phone

Settings, Connectors, **Add custom connector**: name it SORlean, URL `https://sorlean.com/mcp`, no authentication. Enable it in a chat's tools menu and ask away. claude.ai sends no key of yours, so it is the read-only demo seat; connecting it to an installation of your own needs a sign-in flow for connectors (OAuth), which SORlean does not offer yet.

### ChatGPT

Settings, Connectors, **Create**: URL `https://sorlean.com/mcp`, authentication none. The same read-only demo seat as claude.ai.

### Claude Code

Remote, with your key as a header (leave the header out on the demo):

```bash
claude mcp add --transport http sorlean https://sorlean.com/mcp --header "Authorization: Bearer $SORLEAN_API_KEY"
```

Local, with the file:

```bash
claude mcp add sorlean -e SORLEAN_API_URL=https://sorlean.com -e SORLEAN_API_KEY="$SORLEAN_API_KEY" -- python3 /path/to/sorlean/server/mcp.py
```

Then, in a session, `/mcp` lists the server and its tools. Add `-s user` to keep it for every project.

### Cursor

`.cursor/mcp.json` in the project (or `~/.cursor/mcp.json` for every project), remote:

```json
{
  "mcpServers": {
    "sorlean": {
      "url": "https://sorlean.com/mcp",
      "headers": {"Authorization": "Bearer sor_..."}
    }
  }
}
```

Or local, with the file:

```json
{
  "mcpServers": {
    "sorlean": {
      "command": "python3",
      "args": ["/path/to/sorlean/server/mcp.py"],
      "env": {"SORLEAN_API_URL": "https://sorlean.com", "SORLEAN_API_KEY": "sor_..."}
    }
  }
}
```

### Codex

`~/.codex/config.toml`, remote:

```toml
[mcp_servers.sorlean]
url = "https://sorlean.com/mcp"
http_headers = { Authorization = "Bearer sor_..." }
```

Or local, with the file:

```toml
[mcp_servers.sorlean]
command = "python3"
args = ["/path/to/sorlean/server/mcp.py"]
env = { SORLEAN_API_URL = "https://sorlean.com", SORLEAN_API_KEY = "sor_..." }
```

### Gemini CLI

`~/.gemini/settings.json`, remote:

```json
{
  "mcpServers": {
    "sorlean": {
      "httpUrl": "https://sorlean.com/mcp",
      "headers": {"Authorization": "Bearer sor_..."}
    }
  }
}
```

Or local, with the file, as the `command`, `args` and `env` block above for Cursor.

### Claude Desktop

Local only. Settings, Developer, Edit Config opens `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "sorlean": {
      "command": "python3",
      "args": ["/path/to/sorlean/server/mcp.py"],
      "env": {"SORLEAN_API_URL": "https://sorlean.com", "SORLEAN_API_KEY": "sor_..."}
    }
  }
}
```

### Any other client

Remote: POST JSON-RPC to `/mcp` with `Content-Type: application/json`; one message or a batch, answered as JSON, 202 for a notification alone, 405 on GET. Local: the file reads one JSON-RPC message per line on standard input, protocol `2025-06-18` (the two earlier versions are accepted):

```bash
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"me","version":"0"}}}' '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"whoami"}}' | python3 /path/to/sorlean/server/mcp.py
```

## Questions to ask

Each one is a prompt to paste. The agent chooses the tools; the right column says which ones it will reach for.

**Ask the data**

```text
Which customers owe us the most, and since when? Then read me the board "Monday review".
```

The agent uses `ask` for the question and `list` on `core/insight_boards` then `board_get` for the board; every number comes from SQL run under the key, as described in [AI dashboards and automated reports](/docs/insights).

**Look around**

```text
Who am I in SORlean, which companies do I work in, and what may I read or change?
```

```text
Which business domains does this SORlean have, and how many actions does each one offer?
```

```text
Describe the sales order resource: its fields, the states it goes through, and the actions that move it.
```

**Find and read**

```text
List the ten largest open quotations, with the customer and the total, newest first.
```

```text
Find everything about Globex: the party, its leads, its orders and its invoices.
```

```text
Which customer invoices are overdue by more than 30 days, and how much is outstanding per customer?
```

```text
What happened in the last 50 business events, and what do they tell me about today's activity?
```

**Understand before acting**

```text
Before I confirm quotation S00042, tell me what confirming does, what it checks and what it will refuse.
```

```text
Rehearse confirming quotation S00042 with a dry run and tell me what the answer would be.
```

**Act**

```text
Create a lead for Acme Industries, contact Jane Doe, worth about 25,000 EUR, and tell me its id.
```

```text
Confirm quotation S00042, then show me the delivery it created.
```

**Learn**

```text
Read the SORlean page on workflows and explain how an approval step would fit a purchase order above 10,000 EUR.
```

| You ask about | The agent calls |
|---|---|
| Itself, its rights, its companies | `whoami` |
| What exists | `domains`, then `describe` for one resource or action |
| Records | `list` with a filter, `get` with `expand`, `search` by name |
| What changed | `events_since` |
| A rule, a concept, a how-to | `docs` |
| A change | `describe` the action first, `action` or `create` with `dry_run`, then for real |

## A company the agent may write to

On the public demo, provision one: no key needed, a few per hour per address, yours for 24 hours. The job's result lists the seats, each with a key; send the administrator's as the `Authorization` header of your remote connection, or restart the local file with it.

```bash
curl -s -X POST https://sorlean.com/demo/provision -H "Content-Type: application/json" \
  -d '{"blueprint": {"company": {"name": "Trial Ltd", "country": "BE"}, "domains": ["crm", "sales", "inventory"], "scale": "small"}}'
# {"job_id": "..."}  then poll until status is done:
curl -s https://sorlean.com/demo/provision/<job_id>
```

On your own installation, make the agent a user of its own, with the narrowest roles for the job, a named person who answers for it, and a key that can do at most what the job needs and expires:

```bash
curl -X POST "$SORLEAN_API_URL/core/app_users" -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"login": "agent.sales", "name": "Sales agent", "kind": "agent", "principal_id": 12}'
curl -X POST "$SORLEAN_API_URL/core/actions/user_set_roles" -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"user_id": 41, "roles": ["sales_user"]}'
curl -X POST "$SORLEAN_API_URL/core/actions/api_key_create" -H "Authorization: Bearer $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"user_id": 41, "name": "Claude on the sales desk", "scope": "sales:write catalog:read crm:read", "expires_at": "2027-03-31T00:00:00Z"}'
```

The key is shown once. Your installation serves `/mcp` too: `https://erp.example.com/mcp` with that key as the header, or the file with `SORLEAN_API_URL` pointing at it. Set `SORLEAN_COMPANY_IDS=1` beside the other variables (or send `X-Company-Ids: 1` with a remote connection) to pin the agent to one company, and read [AI agents on SORlean](/docs/agents) for the governance side: principals, approvals reserved to people, the audit log.

> [!TIP]
> Give every agent and every integration a user and a key of its own, never a person's. The audit log then says which agent did what, under whose responsibility, with which key.

## When something is refused

| The agent reports | It means | Do |
|---|---|---|
| 401 `unauthorized` | The key is missing or wrong | Check `SORLEAN_API_KEY` in the client's configuration, not in the shell you tested from. On your own installation `/mcp` has no anonymous seat: send a key header, or run the file locally |
| 403 `demo_showroom` | A write on a shared demo company | Provision a company of your own, or use a real installation |
| 403 `permission_denied` | The key's user or scope may not do that | `whoami` shows what it may; widen the role or the scope on purpose, or let a person do it |
| 404 on a record | Missing, or hidden by row-level security on purpose | The two are the same answer by design; check the company and the role |
| 422 with a `hint` | A business rule said no | The hint says how to recover; the agent should read it, not retry |
| `domains` answers that neither file is served | The URL is not a SORlean, or the site answered with an error page | Open `SORLEAN_API_URL/capabilities.json` in a browser |
| A 403 before any SORlean answer | The site is behind Cloudflare and refused the request | The server names itself `sorlean-mcp/1`; keep that `User-Agent` if you change it |

## The tools

| Tool | Does | Changes data |
|---|---|---|
| `whoami` | `GET /me`: roles, permissions, companies, key scope, hidden fields | no |
| `domains` | The domains with their resource and action counts, from `/capabilities.json`, and the installation's own [extensions](/docs/extending#what-the-gateway-serves-for-it) when it has any | no |
| `describe` | One resource (fields, enums, references, read-only fields) or one action (arguments, the states it applies to, read-only or not, the events it emits) | no |
| `list` | Rows of a resource with `filter`, `fields`, `order`, `limit`, `cursor`, `expand`, `q`; of an extension's table (`custom/note`) with `limit`, and the offset as `cursor`. An extension [secured by SORlean's conventions](/docs/extending#tables-of-your-own-secured-like-sorlean-s) is a domain like the others for `describe`, `list`, `get`, `create` and `update` | no |
| `get` | One row by id, with `expand` | no |
| `search` | Every searchable entity at once, by name or reference | no |
| `events_since` | Events after an id, optionally one topic | no |
| `docs` | A Help Docs page as Markdown, or the index | no |
| `ask` | A question in words, answered by the assistant: one read-only SQL query run under the key, with the rows, a chart suggestion and a short answer | no |
| `question_run` | A saved [Insights](/docs/insights) question run again as the key, with its parameters | no |
| `board_get` | Every card of an Insights board run as the key, with filter values | no |
| `create`, `update` | A row of a resource (`PATCH` merges) | yes, unless `dry_run` |
| `action` | `POST /{domain}/actions/{name}` with arguments; with an extension as the domain, `POST /extensions/{extension}/actions/{name}` | yes, unless `dry_run` or the action is read-only |

Resources, for clients that read them: `sorlean://docs/<slug>` (a page) and `sorlean://openapi/<domain>` (a domain's spec). Every write carries an `Idempotency-Key`; `dry_run: true` sends `Prefer: dry-run`. The code is [server/mcp.py](https://github.com/callmefredcom/sorlean/blob/main/server/mcp.py), run by the gateway in-process for `/mcp` and by you for stdio; `tests/mcp_unit.py` drives it against a fake gateway.

## What to read next

- [AI agents on SORlean](/docs/agents): keys, scopes, principals, dry runs, events, and what the database enforces versus what governance decides.
- [Using the API](/docs/api): the filters, pagination and errors the tools pass through.
- [Prompts for coding agents](/docs/agent-prompts): the other side, where an agent extends the schema instead of using it.
