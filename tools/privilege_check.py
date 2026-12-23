#!/usr/bin/env python3
"""Record the security model the schema grants, and list what a change widens.

    python3 tools/privilege_check.py <dbname>              snapshot a loaded database into migrations/privileges.json and
                                                           compare it with the last commit's (git HEAD)
    python3 tools/privilege_check.py <dbname> --base v1.2  ... with a tag, branch or commit
    python3 tools/privilege_check.py old.json new.json     two snapshots

The snapshot is the model as PostgreSQL enforces it after core.apply_conventions(), one line per object so that a change
reads as a short diff in the commit:
  * table:    row-level security on or off, and the privileges of the API role (erp_api) and PUBLIC;
  * columns:  the column privileges of a table, grouped: which columns the API role may read and write, and which not
              (secrets, columns some role is restricted on);
  * policy:   command, roles and the whole USING / WITH CHECK expression;
  * function: volatility, definer or invoker, @action, and who may execute it;
  * schema:   usage;
  * rls_rule, role, field: core.rls_rule, the grants of every built-in role, the field permissions a fresh install carries.
Profile roles (erp_api_<hash>, made per installation) and the owner are left out, so two servers give the same snapshot.

Widened, for a reviewer: a privilege, an executable function, a schema or a role grant that a role did not have; row-level
security switched off; a function that now runs as the owner; a read or write level lowered; a field permission lifted. A
policy whose expression changed is listed as CHANGED: only a reader can tell which way it moved. Narrowings and additions
are notes. Exit status 1 when anything widened or changed, 0 otherwise; --allow-widening reports without failing (./test.sh
does: the diff of migrations/privileges.json goes into the commit, where the review happens).
"""
import argparse, json, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SNAPSHOT = os.path.join("migrations", "privileges.json")
sys.path.insert(0, os.path.join(ROOT, "server"))
import bootstrap  # noqa: E402  (SCHEMAS)

SQL = r"""
with s as (select oid, nspname from pg_namespace where nspname = any(%(schemas)s)),
who as (select oid, rolname from pg_roles where rolname = 'erp_api' union all select 0, 'PUBLIC'),
rel as (select c.oid, s.nspname || '.' || c.relname as name, c.relrowsecurity, c.relacl
          from pg_class c join s on s.oid = c.relnamespace where c.relkind in ('r', 'v', 'm', 'p') and c.relname <> '_base'),
items as (
  select 'table:' || r.name as k,
         'rls ' || case when r.relrowsecurity then 'on' else 'off' end
         || coalesce((select string_agg('; ' || w.rolname || ' ' || x.privs, '' order by w.rolname)
                        from (select a.grantee, string_agg(a.privilege_type, ',' order by a.privilege_type) as privs from aclexplode(r.relacl) a group by 1) x
                        join who w on w.oid = x.grantee), '') as v
    from rel r
  union all
  select 'columns:' || r.name,
         (select string_agg(z.g || ': ' || z.cols, '; ' order by z.g)
            from (select coalesce((select string_agg(w.rolname || ' ' || x.privs, ' & ' order by w.rolname)
                                     from (select e.grantee, string_agg(e.privilege_type, ',' order by e.privilege_type) as privs from aclexplode(a.attacl) e group by 1) x
                                     join who w on w.oid = x.grantee), 'no grant') as g,
                         case when count(*) = (select count(*) from pg_attribute b where b.attrelid = r.oid and b.attnum > 0 and not b.attisdropped)
                              then 'every column' else string_agg(a.attname, ', ' order by a.attnum) end as cols
                    from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped group by 1) z)
    from rel r where exists (select 1 from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.attacl is not null)
  union all
  select 'policy:' || r.name || '.' || p.polname,
         case p.polcmd when 'r' then 'select' when 'a' then 'insert' when 'w' then 'update' when 'd' then 'delete' else 'all' end
         || ' to ' || coalesce((select string_agg(g.rolname, ',' order by g.rolname) from pg_roles g where g.oid = any(p.polroles)), 'PUBLIC')
         || coalesce(' using ' || pg_get_expr(p.polqual, p.polrelid), '') || coalesce(' with check ' || pg_get_expr(p.polwithcheck, p.polrelid), '')
    from pg_policy p join rel r on r.oid = p.polrelid
  union all
  select 'function:' || s.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
         case p.provolatile when 'v' then 'volatile' when 's' then 'stable' else 'immutable' end
         || case when p.prosecdef then ' definer' else ' invoker' end
         || case when coalesce(obj_description(p.oid, 'pg_proc'), '') like '@action%%' then ' action' else '' end
         || '; execute: ' || coalesce((select string_agg(w.rolname, ',' order by w.rolname) from aclexplode(p.proacl) a join who w on w.oid = a.grantee
                                        where a.privilege_type = 'EXECUTE'),
                                      case when p.proacl is null then 'PUBLIC' else 'owner' end)
    from pg_proc p join s on s.oid = p.pronamespace
   where p.prokind = 'f' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  union all
  select 'schema:' || s.nspname,
         coalesce((select string_agg(w.rolname || ' ' || a.privilege_type, '; ' order by w.rolname, a.privilege_type)
                     from aclexplode(n.nspacl) a join who w on w.oid = a.grantee), 'owner')
    from pg_namespace n join s on s.oid = n.oid
  union all
  select 'rls_rule:' || entity, format('%%s read %%s write %%s', domain, read_level, write_level) || coalesce(' through ' || parent || '.' || parent_col, '')
    from core.rls_rule
  union all
  select 'role:' || r.code,
         coalesce((select string_agg(format('%%s %%s/%%s', g.domain, g.level, g.scope), '; ' order by g.domain, g.level, g.scope) from core.role_grant g where g.role_id = r.id), 'nothing')
    from core.role r
  union all
  select 'field:' || r.code || ' ' || f.entity || '.' || f.field,
         case when f.can_read then 'read' else 'no-read' end || ' ' || case when f.can_update then 'update' else 'no-update' end
    from core.field_permission f join core.role r on r.id = f.role_id
)
select k, v from items order by 1
"""
LEVELS = {"read": 0, "write": 1, "admin": 2}


def snapshot(db):
    import psycopg
    dsn = f"host={os.environ.get('PGHOST', '/tmp')} dbname={db} user={os.environ.get('PGUSER', 'postgres')}"
    with psycopg.connect(dsn) as conn:
        conn.execute("select set_config('search_path', 'pg_catalog', true)")   # every name in an expression comes out schema-qualified
        return dict(conn.execute(SQL, {"schemas": bootstrap.SCHEMAS}).fetchall())


def write(data, path):
    with open(path, "w", encoding="utf-8") as f:
        f.write("{\n" + ",\n".join(f" {json.dumps(k)}: {json.dumps(v)}" for k, v in sorted(data.items())) + "\n}\n")


def pairs(v):
    """'rls on; erp_api DELETE,INSERT; PUBLIC SELECT' -> {('erp_api', 'DELETE'), ...}, the rls flag left out."""
    out = set()
    for part in (p.strip() for p in (v or "").split(";")):
        who, _, privs = part.partition(" ")
        if who and who != "rls":
            out |= {(who, p) for p in privs.split(",") if p}
    return out


def columns(v):
    """'erp_api INSERT,SELECT,UPDATE: every column; erp_api SELECT: cost; no grant: secret' -> ({column: privileges}, privileges
    of every other column)."""
    named, rest = {}, set()
    for group in v.split("; "):
        g, _, cols = group.partition(": ")
        privs = set() if g == "no grant" else {(who, p) for part in g.split(" & ") for who, _, ps in [part.partition(" ")] for p in ps.split(",")}
        if cols == "every column":
            rest = privs
        else:
            named.update({c: privs for c in cols.split(", ")})
    return named, rest


def grants(v):
    """'core read/all; sales write/own' -> set of the grants; 'nothing' -> none."""
    return {p.strip() for p in v.split(";") if p.strip() and p.strip() != "nothing"}


def function(v):
    """'volatile definer action; execute: PUBLIC,erp_api' -> (volatility, definer, action, {executors})."""
    head, _, execs = v.partition("; execute: ")
    words = head.split()
    return words[0], "definer" in words, "action" in words, set(execs.split(",")) - {"owner"}


def levels(v):
    """'sales read read write write through sales.sales_order.order_id' -> (read, write, parent)."""
    words = v.split()
    return words[2], words[4], " ".join(words[6:])


class Diff:
    def __init__(self, old, new):
        self.old, self.new = old, new
        self.widened, self.changed, self.narrowed, self.added, self.removed = [], [], [], [], []

    def sets(self, k, before, after, what):
        for who, p in sorted(after - before):
            self.widened.append(f"{k}: {who} may now {p.lower()}" if what == "privilege" else f"{k}: {who} gained {p}")
        for who, p in sorted(before - after):
            self.narrowed.append(f"{k}: {who} may no longer {p.lower()}" if what == "privilege" else f"{k}: {who} lost {p}")

    def run(self):
        for k in sorted(self.old.keys() - self.new.keys()):
            (self.changed if k.startswith(("columns:", "policy:", "rls_rule:")) and any(
                 t in self.new for t in (k.split(":", 1)[1].rsplit(".", 1)[0],)) else self.removed).append(f"{k}: removed")
        for k in sorted(self.new.keys() - self.old.keys()):
            self.added.append(f"{k}: {self.new[k][:100]}")
        for k in sorted(self.old.keys() & self.new.keys()):
            o, n = self.old[k], self.new[k]
            if o == n:
                continue
            kind = k.split(":", 1)[0]
            if kind == "table":
                if o.startswith("rls on") and n.startswith("rls off"):
                    self.widened.append(f"{k}: row-level security switched off")
                elif o.startswith("rls off") and n.startswith("rls on"):
                    self.narrowed.append(f"{k}: row-level security switched on")
                self.sets(k, pairs(o), pairs(n), "privilege")
            elif kind == "schema":
                self.sets(k, pairs(o), pairs(n), "privilege")
            elif kind == "columns":
                (no, ro), (nn, rn) = columns(o), columns(n)
                for c in sorted(no.keys() | nn.keys()):
                    self.sets(f"{k}.{c}", no.get(c, ro), nn.get(c, rn), "privilege")
                self.sets(f"{k} (the other columns)", ro, rn, "privilege")
            elif kind == "policy":
                self.changed.append(f"{k}: expression changed")
            elif kind == "function":
                vo, do, ao, eo = function(o)
                vn, dn, an, en = function(n)
                for who in sorted(en - eo):
                    self.widened.append(f"{k}: {who} may now execute it")
                for who in sorted(eo - en):
                    self.narrowed.append(f"{k}: {who} may no longer execute it")
                if dn and not do:
                    self.widened.append(f"{k}: now runs as the owner (security definer)")
                if do and not dn:
                    self.narrowed.append(f"{k}: now runs as the caller")
                if an and not ao:
                    self.widened.append(f"{k}: now an action")
                if vo != vn:
                    self.changed.append(f"{k}: {vo} -> {vn}")
            elif kind == "rls_rule":
                (ro, wo, po), (rn, wn, pn) = levels(o), levels(n)
                for name, a, b in (("read", ro, rn), ("write", wo, wn)):
                    if LEVELS[b] < LEVELS[a]:
                        self.widened.append(f"{k}: {name} level {a} -> {b}")
                    elif LEVELS[b] > LEVELS[a]:
                        self.narrowed.append(f"{k}: {name} level {a} -> {b}")
                if po != pn:
                    self.changed.append(f"{k}: parent {po or 'none'} -> {pn or 'none'}")
            elif kind == "role":
                for g in sorted(grants(n) - grants(o)):
                    self.widened.append(f"{k}: gained {g}")
                for g in sorted(grants(o) - grants(n)):
                    self.narrowed.append(f"{k}: lost {g}")
            elif kind == "field":
                for name in ("read", "update"):
                    if f"no-{name}" in o.split() and name in n.split():
                        self.widened.append(f"{k}: may now {name}")
                    if name in o.split() and f"no-{name}" in n.split():
                        self.narrowed.append(f"{k}: may no longer {name}")
            else:
                self.changed.append(f"{k}: {o} -> {n}")
        return self


def main():
    ap = argparse.ArgumentParser(description="Snapshot the privileges a database grants and list what changed since a commit.")
    ap.add_argument("source", help="database to snapshot, or an old snapshot file (.json)")
    ap.add_argument("new", nargs="?", help="new snapshot file, when the first argument is one too")
    ap.add_argument("--base", default="HEAD", help="git revision whose snapshot is the old one (default HEAD)")
    ap.add_argument("--allow-widening", action="store_true", help="report widenings and changes without failing")
    ap.add_argument("--verbose", action="store_true", help="also list every addition and removal")
    a = ap.parse_args()
    if a.source.endswith(".json"):
        if not a.new:
            sys.exit("two snapshot files, or a database name")
        old, new = json.load(open(a.source, encoding="utf-8")), json.load(open(a.new, encoding="utf-8"))
    else:
        new = snapshot(a.source)
        write(new, os.path.join(ROOT, SNAPSHOT))
        r = subprocess.run(["git", "-C", ROOT, "show", f"{a.base}:{SNAPSHOT}"], capture_output=True, text=True)
        if r.returncode:
            print(f"privileges: {len(new)} objects recorded in {SNAPSHOT} (none to compare with at {a.base})")
            return
        old = json.loads(r.stdout)
    d = Diff(old, new).run()
    print(f"privileges: {len(d.widened)} widened, {len(d.changed)} changed, {len(d.narrowed)} narrowed, "
          f"{len(d.added)} added, {len(d.removed)} removed")
    for x in d.widened:
        print("  WIDENED   " + x)
    for x in d.changed:
        print("  CHANGED   " + x)
    for x in d.narrowed:
        print("  narrowed  " + x)
    for x in (d.added + d.removed) if a.verbose else []:
        print("  note      " + x)
    sys.exit(1 if (d.widened or d.changed) and not a.allow_widening else 0)


if __name__ == "__main__":
    main()
