"""server/bootstrap.py without a database or the network: how SORLEAN_ADDONS installs what it downloads.
Run: .venv/bin/python tests/bootstrap_unit.py"""
import io, os, shutil, sys, tarfile, tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server"))
import bootstrap

passed = 0


def ok(cond, msg):
    global passed
    if not cond:
        print(f"FAIL {msg}"); sys.exit(1)
    passed += 1
    print(f"ok  {msg}")


def tarball(files):
    """A GitHub-style archive: every file under one top folder."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for name, text in files.items():
            data = text.encode()
            info = tarfile.TarInfo("owner-repo-abc123/" + name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()


class Answer:
    def __init__(self, data):
        self.data = data
    def read(self):
        return self.data


root = tempfile.mkdtemp()
real_root, real_open, real_env = bootstrap.ROOT, bootstrap.urllib.request.urlopen, dict(os.environ)
try:
    bootstrap.ROOT = root
    archives = {
        "acme/billing": tarball({"migrations/0001_billing.sql": "select 1;", "addon.py": "def setup(g, a): return object()"}),
        "acme/showcase": tarball({"README.md": "examples", "addons/brewery/migrations/0001_brewery.sql": "select 1;",
                                  "addons/brewery/public/index.html": "<!doctype html>", "addons/fieldservice/migrations/0001_fieldservice.sql": "select 1;",
                                  "addons/Not-A-Schema/migrations/0001_x.sql": "select 1;", "tests/smoke.py": "pass"}),
    }
    bootstrap.urllib.request.urlopen = lambda req, timeout=None: Answer(archives[req.full_url.split("/repos/")[1].split("/tarball")[0]])
    os.environ["SORLEAN_ADDONS"] = "acme/billing, acme/showcase@v1"
    os.environ.pop("SORLEAN_ADDONS_TOKEN", None)
    bootstrap.fetch_addons()
    found = sorted(os.listdir(os.path.join(root, "addons")))
    ok(found == ["billing", "brewery", "fieldservice"], f"one add-on per repository, and each add-on of a repository that holds several ({found})")
    ok(os.path.isfile(os.path.join(root, "addons", "billing", "migrations", "0001_billing.sql")), "a repository that is one add-on lands in addons/<repository>/")
    ok(os.path.isfile(os.path.join(root, "addons", "brewery", "public", "index.html")), "an add-on of a several-add-on repository keeps its files, its front end included")
    ok(not os.path.exists(os.path.join(root, "addons", "showcase")), "the repository's own folder is not left behind as an add-on")
    ok(not os.path.exists(os.path.join(root, "addons", "Not-A-Schema")), "a folder whose name cannot be a schema is left out")
    bootstrap.fetch_addons()
    ok(sorted(os.listdir(os.path.join(root, "addons"))) == found, "a second start replaces them in place")
finally:
    bootstrap.ROOT, bootstrap.urllib.request.urlopen = real_root, real_open
    os.environ.clear(); os.environ.update(real_env)
    shutil.rmtree(root, ignore_errors=True)

print(f"\nall {passed} bootstrap checks passed")
