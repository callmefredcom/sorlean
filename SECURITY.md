# Security

## Reporting a vulnerability

Report security problems privately through [GitHub's private vulnerability reporting](https://github.com/callmefredcom/sorlean/security/advisories/new) for this repository, not in a public issue. Say which version or commit you looked at, what you did, and what you saw. You will get an acknowledgement, then a fix or an explanation; fixes ship as a release with an entry in [What's new](client/public/docs/whats-new.md) that describes the resulting behaviour.

In scope: the schema (`sql/`), the gateway and transports (`server/`), the web client and storefront, the deployment files and the generated contract. Out of scope: the public demo's data (it is reloaded), and third parties' services (Railway, Resend, Brevo, Enable Banking, Cloudflare).

## What the platform enforces

Every rule is enforced in PostgreSQL and applies to every caller: row-level security on every table, column privileges on restricted fields, state changes only through `@action` functions that check the caller first, scoped API keys, an append-only audit log, and a gateway that holds no privilege of its own. The full description, with the headers, the rate limits and the sign-in hygiene, is in [Users, roles and permissions](client/public/docs/security.md), and what agents can and cannot do in [AI agents on SORlean](client/public/docs/agents.md).

## Secrets

Secrets live in environment variables only (`SORLEAN_*`, provider keys). Nothing in this repository holds one; the test suites and the demo create their keys at run time. A secret that reaches a log or a commit should be rotated.
