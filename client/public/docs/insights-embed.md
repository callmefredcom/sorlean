# Embedded analytics with row-level security

Embedded analytics puts live dashboards inside another product: a customer portal, a partner extranet, an intranet page. Your customers see their own orders, invoices or stock right where they already work, and they never sign in to your ERP. In SORlean, any verified [Insights board](/docs/insights) can be embedded with a signed link. The board runs read-only as a dedicated agent, with the filters you lock, and only the sites you name can show it.

There are two ways to share a board outside SORlean:

| | Public snapshot link | Live embed |
|---|---|---|
| Address | `/s/{token}` | `/embed/{token}`, in an iframe |
| Data | Frozen: the board as its owner saw it when the snapshot was stored | Live: every card runs at each view |
| Runs as | Nobody: no query runs when the link opens | A read-only agent user you choose |
| Filters | As stored | Locked ones are forced; open ones the viewer may change |
| Who creates it | The board's owner | A core administrator |
| Framing | Never framed (`frame-ancestors 'none'`) | Only by the origins listed on the share |

Both are revocable at once, may carry an expiry date, are served with `noindex` and no script at all, and require every card of the board to be verified (`question_not_verified_for_share`).

## How SORlean embeds a dashboard

1. **A board with verified cards.** Build the board, map its cards' parameters to filters (for example a `customer` filter of kind `id`), and have each question verified.
2. **An agent that may only read.** Create a user of kind *agent* with the *Read-only agent* role and nothing else. The share refuses an agent that holds any write or admin grant (`share_principal_not_read_only`). The check runs again on every view, so an agent given more rights later stops serving the embed.
3. **The share.** On the board, *Share* › *Embed in another site*: choose the agent, list the sites allowed to show it (`https://portal.example.com`, https only, no path), and lock the filters that must not change, such as the customer. You get the iframe snippet once:

```html
<iframe src="https://erp.example.com/embed/sis_…" width="100%" height="720" style="border:0" loading="lazy" title="Your orders"></iframe>
```

The token is 48 random hexadecimal characters after `sis_`. SORlean stores only its SHA-256 hash, so nobody can read it back, administrators included.

4. **Each view.** The gateway checks the token, takes on the agent for that request only, sets the agent's database role, makes the transaction read-only, forces the locked filter values, and runs every card through the same guard as the assistant: one `SELECT`, a 5-second timeout, 500 rows. The page has no JavaScript, loads nothing from elsewhere, and is framed only by the origins on the share (`Content-Security-Policy: frame-ancestors …`).

## Multi-tenant analytics with PostgreSQL row-level security

Embedded analytics for many customers has one hard requirement: customer A never sees customer B's rows. Most tools enforce it with a filter in their own application layer. If that filter is wrong, forgotten or bypassed, the data leaks.

SORlean enforces it twice, in the database:

- **Row-level security.** The agent's queries run under PostgreSQL policies generated from its roles and companies, the same policies every screen and API call obeys. A read-only agent scoped to one company cannot read another company's rows, whatever the SQL says.
- **Locked filters.** A filter locked on the share (`{"customer": "42"}`) is forced into every card. The viewer cannot override it from the URL, and the embed page does not even offer it. Write the questions so the filter narrows them (`where o.party_id = :customer`), and each customer's link shows only that customer.

For the strictest isolation, give each tenant its own agent, scoped to what that tenant may read, and one share per tenant. Then the database alone keeps them apart, even if a question is written carelessly.

## Public snapshot links

*Share* › *Create a public link* stores the board as you see it at that moment and gives you a link to a read-only page of it. No query runs when someone opens the link: they see stored numbers, dated, so a public link can never reveal more than you chose to publish. *Update snapshot* refreshes it, and *Revoke* deletes the link and its snapshot at once.

Use a snapshot for a figure you want to send by e-mail or post in a channel. Use an embed for something people come back to.

## White-label embedded dashboards

The embed page is plain HTML with neutral styling: your logo and colours belong to the page that frames it. A *Made with SORlean Insights* line is printed under the board. SORlean is MIT-licensed, so you may change `server/insights.py` (`page_html`) to remove it or restyle the page, with no paid tier to unlock first.

## Embedded analytics vs traditional BI

| | Traditional BI | Embedded analytics in SORlean |
|---|---|---|
| Audience | Analysts and managers inside the company | Customers, partners, employees inside another product |
| Where it appears | The BI tool's own interface | Your portal, through an iframe |
| Data access | Usually a copy in the BI tool | Your system of record, live, read-only |
| Isolation between tenants | Rules in the BI tool | PostgreSQL row-level security and locked filters |
| Viewer licences | Often per viewer or per capacity | None: viewers are not users |

## Build, buy or open source

- **Build it yourself.** You write the charts, the query layer, the tenancy rules and the token handling, and you maintain them. SORlean gives you the data with its rules already enforced, and you can still build your own front end on the [REST API](/docs/api).
- **Buy an embedded analytics platform.** You get polish and an SDK, and you pay per viewer, per tenant or per capacity, often on top of copying your data into the vendor's warehouse.
- **Use what your system of record already does.** With SORlean the board, the permissions and the data are already in one place. Embedding is a share and an iframe, and the rules stay in PostgreSQL.

## Security checklist

- Every card verified: the share refuses otherwise.
- The agent holds the *Read-only agent* role only, checked again at each view.
- Tenant filters locked on the share, and used by every question's SQL.
- Allowed origins listed exactly (https, no path).
- An expiry date for links meant to be temporary.
- *Revoke* when a contract ends: the link stops at once.
- Rate limit: `SORLEAN_RATE_INSIGHTS_SHARE` (default 120 views a minute per address).

## For developers

- `POST /core/actions/insight_board_share` with `board_id`, `kind` (`public` or `embed`), `locked_params`, `principal_id`, `allowed_origins`, `expires_at`. It returns `{id, kind, token, path}` once.
- `POST /insights/shares/{id}/snapshot` stores a public share's snapshot as the caller sees the board.
- `POST /core/actions/insight_share_revoke` with `share_id`.
- `GET /core/insight_shares` lists your shares (never their token).

The rules are in `sql/35_insights.sql` (`core.insight_board_share`, `core.insight_share_begin`) and `tests/43_insights.sql`; the pages are served by `server/sorlean_api.py` and drawn by `server/insights.py`.

## FAQ

### What does embedded analytics mean?

Dashboards and reports shown inside another application, a customer portal for instance, instead of in a separate BI tool. Viewers use the numbers where they already work.

### How is embedded analytics different from business intelligence?

BI serves people inside the company who explore data. Embedded analytics serves people outside the data team, often customers, with fixed views inside your own product, so isolation between viewers matters most.

### How do you keep each customer's data separate?

With PostgreSQL row-level security on the agent the embed runs as, plus a customer filter locked on the share that the viewer cannot change. Both are enforced in the database, not in the page.

### Do embedded viewers count as users?

No. A viewer opens a signed link; they are not a SORlean user and cost nothing per view. Only the agent behind the embed is a user.

### Can I white-label the embedded dashboards?

Yes. The page carries no SORlean branding beyond a single line, and the code is MIT-licensed, so you can restyle or remove it.

### Can a viewer change the data?

No. The embed runs in a read-only transaction, as an agent that may only read, through a guard that refuses anything but one `SELECT`.
