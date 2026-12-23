# Contributing

Contributions are welcome under the MIT licence: by opening a pull request you agree that your contribution is released under it.

## Before you start

- [AGENTS.md](AGENTS.md) holds the project's rules and its definition of done, for people and for coding agents alike: logic in SQL, conventions applied, the contract regenerated, tests for the refusal paths, docs updated. Read it first.
- [Extending SORlean](client/public/docs/extending.md) shows how a table, an action, a hook or a custom field is added the SORlean way, and [Vocabulary and naming conventions](client/public/docs/vocabulary.md) the words and the grammar.
- [Known limitations](client/public/docs/limitations.md) lists what is simplified or planned: a good place to pick work from.

## The loop

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
./test.sh <scratch_db> sql        # reload the schema, run the SQL suites and the docs checks: the quick loop
./test.sh <scratch_db>            # every suite: units, API, upgrade, contention, integrations, the living company, the browser
```

`load.sh` names what a local PostgreSQL is missing (role, version, extensions) and how to fix it. The same run happens in CI on every push, followed by a check that the figures and the contract the repository quotes are the ones the run measured.

## What a pull request contains

- The SQL change and its migration (`migrations/NNNN_<what>.sql`), or the server, client or docs change on its own.
- Tests: assertions in `tests/NN_*.sql` for every new rule, including who is refused; HTTP checks in `tests/e2e_api.py` for anything visible over the API.
- The regenerated contract in `openapi/` when the schema changed (`./test.sh` does it), with `python3 tools/contract_check.py` listing no breaking change.
- The Help Docs page the change belongs to, and a line in `client/public/docs/whats-new.md`.
- A description that says what changed, what you ran, and what you did not verify.

Reusable things are especially welcome: a localisation pack built from official sources (`tools/build_reference_data.py`), an add-on with its own schema and migrations (`examples/addons/`), an integration example, an implementation recipe or an industry blueprint for the docs.

Security problems go through [SECURITY.md](SECURITY.md), not a public issue.
