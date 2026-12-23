# SORlean on any container platform: the gateway with the web client and the Help Docs, started by server/bootstrap.py,
# which loads the schema on an empty database, applies pending migrations on an existing one, sets the gateway's password
# and creates the first company (or the demo). Give it DATABASE_URL (owner connection), SORLEAN_GATEWAY_PASSWORD and, for
# an empty company, SORLEAN_ADMIN_KEY; see client/public/docs/deploy.md. compose.yaml runs it with PostgreSQL and Redis.
FROM python:3.12-slim

RUN apt-get update -q && apt-get install -y -q --no-install-recommends postgresql-client && rm -rf /var/lib/apt/lists/*

WORKDIR /sorlean
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .
# the pinned PDF engine, verified against its checksum (PDFs answer 503 pdf_unavailable without it)
RUN python server/bootstrap.py fetch-typst

ENV PORT=8080
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=300s CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=4).status == 200 else 1)"
CMD ["python", "server/bootstrap.py", "serve"]
