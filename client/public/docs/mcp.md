# Connect an MCP client

Give Claude, Cursor, Codex or Gemini a SORlean to talk to. The MCP server is one Python file that turns an agent's tool calls into ordinary API requests under your key: the agent gets eleven tools, the database keeps every rule, and nothing new is allowed by connecting. Two minutes on the public demo, then your own installation.

## What the agent can do once connected

- **Look around.** Who it is, which domains exist, what a resource or an action looks like, with every field, state and enum.
- **Read.** Lists with filters, one record with its references expanded, search across every entity, the business events since a point in time, any Help Docs page.
- **Act, carefully.** Create and update rows, run business actions, each in one transaction with an idempotency key, and rehearse any write with a dry run that rolls back.
- **Nothing more than its key allows.** Roles, key scope, row-level security, column privileges and the audit log apply exactly as they do to curl. The server decides nothing.

## Two minutes on the public demo

:::steps
- mcp-clone | Get the server | | One file, standard library only, no install. Clone the repository or download `server/mcp.py` on its own: `git clone https://github.com/callmefredcom/sorlean.git`
- mcp-key | Take a demo key | | The public demo hands out a key per demo user at `https://sorlean.com/demo/users`. Pick **robo**, the read-only agent, for a first look (the command is below).
- mcp-add | Add the server to your client | | One command for Claude Code, one file for the others: see [Your client](#your-client). Point `SORLEAN_API_URL` at `https://sorlean.com`.
- mcp-ask | Ask it something | | Start with *"Who am I in SORlean, and what may I see?"*, then one of the [questions to ask](#questions-to-ask). Watch `whoami`, `domains` and `describe` fire before any data is read.
:::

Fetch the read-only agent's key into a variable, without printing it:

```bash
export SORLEAN_API_URL=https://sorlean.com
export SORLEAN_API_KEY=$(curl -s -A sorlean-mcp https://sorlean.com/demo/users | python3 -c 'import json,sys; print(next(u["key"] for u in json.load(sys.stdin) if u["login"] == "robo"))')
```

> [!NOTE]
> The demo users share **Northwind**, a showroom: every read works, every write (a dry run included) answers 403 `demo_showroom`. To let the agent write, give it a company of its own ([A company the agent may write to](#a-company-the-agent-may-write-to)) or a real installation.

## Your client

Each block is the whole configuration. Replace the path with where you cloned SORlean; the two variables are read from the environment the client starts the server with.

### Claude Code

```bash
claude mcp add sorlean -e SORLEAN_API_URL=https://sorlean.com -e SORLEAN_API_KEY="$SORLEAN_API_KEY" -- python3 /path/to/sorlean/server/mcp.py
```

Then, in a session, `/mcp` lists the server and its tools. Add `-s user` to keep it for every project.

### Claude Desktop

Settings, Developer, Edit Config opens `claude_desktop_config.json`:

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

### Cursor

`.cursor/mcp.json` in the project (or `~/.cursor/mcp.json` for every project):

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

`~/.codex/config.toml`:

```toml
[mcp_servers.sorlean]
command = "python3"
args = ["/path/to/sorlean/server/mcp.py"]
env = { SORLEAN_API_URL = "https://sorlean.com", SORLEAN_API_KEY = "sor_..." }
```

### Gemini CLI

`~/.gemini/settings.json`:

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

Standard input and output, JSON-RPC, protocol `2025-06-18` (the two earlier versions are accepted). Run it by hand to see it answer:

```bash
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"me","version":"0"}}}' '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"whoami"}}' | python3 /path/to/sorlean/server/mcp.py
```

## Questions to ask

Each one is a prompt to paste. The agent chooses the tools; the right column says which ones it will reach for.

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

On the public demo, provision one: no key needed, a few per hour per address, yours for 24 hours. The job's result lists the seats, each with a key; take the administrator's and restart the server with it.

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

The key is shown once. Set `SORLEAN_COMPANY_IDS=1` beside the other two variables to pin the agent to one company, and read [AI agents on SORlean](/docs/agents) for the governance side: principals, approvals reserved to people, the audit log.

> [!TIP]
> Give every agent and every integration a user and a key of its own, never a person's. The audit log then says which agent did what, under whose responsibility, with which key.

## When something is refused

| The agent reports | It means | Do |
|---|---|---|
| 401 `unauthorized` | The key is missing or wrong | Check `SORLEAN_API_KEY` in the client's configuration, not in the shell you tested from |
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
| `domains` | The domains with their resource and action counts, from `/capabilities.json` | no |
| `describe` | One resource (fields, enums, references, read-only fields) or one action (arguments, the states it applies to, read-only or not, the events it emits) | no |
| `list` | Rows of a resource with `filter`, `fields`, `order`, `limit`, `cursor`, `expand`, `q` | no |
| `get` | One row by id, with `expand` | no |
| `search` | Every searchable entity at once, by name or reference | no |
| `events_since` | Events after an id, optionally one topic | no |
| `docs` | A Help Docs page as Markdown, or the index | no |
| `create`, `update` | A row of a resource (`PATCH` merges) | yes, unless `dry_run` |
| `action` | `POST /{domain}/actions/{name}` with arguments | yes, unless `dry_run` or the action is read-only |

Resources, for clients that read them: `sorlean://docs/<slug>` (a page) and `sorlean://openapi/<domain>` (a domain's spec). Every write carries an `Idempotency-Key`; `dry_run: true` sends `Prefer: dry-run`. The code is [server/mcp.py](https://github.com/callmefredcom/sorlean/blob/main/server/mcp.py); `tests/mcp_unit.py` drives it against a fake gateway.

## What to read next

- [AI agents on SORlean](/docs/agents): keys, scopes, principals, dry runs, events, and what the database enforces versus what governance decides.
- [Using the API](/docs/api): the filters, pagination and errors the tools pass through.
- [Prompts for coding agents](/docs/agent-prompts): the other side, where an agent extends the schema instead of using it.
