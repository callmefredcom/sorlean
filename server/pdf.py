"""PDF documents: GET /{schema}/{plural}/{id}/pdf for the printable entities (documents, orders, transfers, reminder letters).

The data comes from one STABLE SQL function per entity (sql/15_reports.sql), run on the
caller's cursor so row-level security and column grants decide visibility (an invisible or
unprintable row raises not_found there). The JSON is handed to the pinned Typst binary
(tools/get-typst.sh) which compiles reports/<template>.typ to PDF on stdout — the data
travels through --input and the PDF through stdout, so nothing touches a temp file.
"""
import glob, json, os, re, subprocess, sys

Problem = None   # injected by sorlean_api, like assistant.Problem

DOCUMENTS = {
    ("accounting", "journal_entries"): ("accounting.document_data", "invoice"),
    ("sales", "sales_orders"): ("sales.document_data", "sales_order"),
    ("purchasing", "purchase_orders"): ("purchasing.document_data", "purchase_order"),
    ("inventory", "transfers"): ("inventory.document_data", "delivery_slip"),
    ("accounting", "dunnings"): ("accounting.dunning_letter_data", "reminder"),
}


def binary(root):
    """The pinned typst binary fetched by tools/get-typst.sh, or None."""
    found = sorted(glob.glob(os.path.join(root, ".bin", "typst-*")))
    return found[-1] if found else None


def render(cur, root, schema, plural, rid):
    doc = DOCUMENTS.get((schema, plural))
    if doc is None:
        raise Problem(404, "no_such_route", f"no PDF document for /{schema}/{plural}",
                      "PDFs exist for accounting/journal_entries, sales/sales_orders, purchasing/purchase_orders and inventory/transfers.")
    if not rid.isdigit():
        raise Problem(400, "bad_request", "id must be an integer")
    fn, template = doc
    # runs as the caller: the function raises not_found (-> 404) when the row is invisible
    data = cur.execute(f"select {fn}(%s)::text", (int(rid),)).fetchone()[0]
    typst = binary(root)
    if not typst:
        raise Problem(503, "pdf_unavailable", "the PDF engine is not installed on this server", "Run tools/get-typst.sh.")
    try:
        r = subprocess.run([typst, "compile", "--format", "pdf", "--input", "data=" + data,
                            os.path.join(root, "reports", template + ".typ"), "-"],
                           capture_output=True, timeout=30)
    except (subprocess.TimeoutExpired, OSError) as e:   # a very large document (argument size) or a stuck engine
        print(f"[pdf] typst could not run for {schema}.{plural} {rid}: {type(e).__name__}", file=sys.stderr, flush=True)
        raise Problem(500, "pdf_render_failed", "the document could not be rendered", "The details are in the server log.")
    if r.returncode or not r.stdout.startswith(b"%PDF"):
        print(f"[pdf] typst failed for {schema}.{plural} {rid}:\n{r.stderr.decode(errors='replace')}",
              file=sys.stderr, flush=True)
        raise Problem(500, "pdf_render_failed", "the document could not be rendered", "The details are in the server log.")
    name = (json.loads(data).get("doc") or {}).get("name") or f"{template}-{rid}"
    filename = re.sub(r"[^A-Za-z0-9._-]+", "-", name).strip("-") or f"{template}-{rid}"
    return 200, (r.stdout, "application/pdf",
                 [("Content-Disposition", f'attachment; filename="{filename}.pdf"')])
