import { defineRailway, github, postgres, project, redis, service } from "railway/iac";

// SORlean on Railway in one apply: the gateway with the web client, PostgreSQL and Redis.
//   npm install --no-save railway && railway init --name sorlean && railway config plan && railway config apply --yes
// On its first start the service loads the schema, then creates the first company and an administrator whose API key
// is the SORLEAN_ADMIN_KEY variable (Variables tab). Set SORLEAN_COMPANY_NAME and SORLEAN_COUNTRY before that first
// start, or set SORLEAN_SEED_DEMO=1 for the Northwind demo instead. Walkthrough: /docs/deploy.
const REGION = "europe-west4-drams3a";

export default defineRailway(() => {
  const db = postgres("Postgres", { region: REGION });
  const cache = redis("Redis", { region: REGION });

  const web = service("sorlean", {
    source: github("callmefredcom/sorlean", { branch: "main" }),
    build: "python server/bootstrap.py fetch-typst",   // after Railpack installs requirements.txt: the pinned PDF engine
    start: "python server/bootstrap.py serve",         // schema on first start, then gunicorn on $PORT
    healthcheck: "/health",
    healthcheckTimeout: 300,                           // the first start loads the schema (and the demo, when asked)
    replicas: { [REGION]: 1 },
    env: {
      DATABASE_URL: db.env.DATABASE_URL,               // owner connection: used by the bootstrap and the setup wizard only
      REDIS_URL: cache.env.REDIS_URL,                  // rate limits, sessions and caches shared by every worker
      SORLEAN_GATEWAY_PASSWORD: { generator: "${{secret(40)}}", isSealed: true },
      SORLEAN_SECRET_KEY: { generator: "${{secret(64)}}", isSealed: true },
      SORLEAN_ADMIN_KEY: { generator: '${{secret(48, "abcdef0123456789")}}' },   // readable in the dashboard: the first sign-in
      SORLEAN_COMPANY_NAME: "My Company",
      SORLEAN_COUNTRY: "BE",                           // BE, FR, GB, LU or NL: the localisation pack loaded
      // SORLEAN_DOMAINS: "sales,crm",                 // the domains to keep switched on, read on first start (default: all)
      // SORLEAN_TRUST_PROXY needs no entry: the bootstrap turns it on (client addresses from Railway's X-Forwarded-For)
    },
  });

  return project("sorlean", {
    // provider keys and tuning are set in the dashboard and left alone by this file
    variables: {
      ignore: ["RAILWAY_*", "GROQ_*", "HF_*", "ENABLEBANKING_*", "SORLEAN_SEED_DEMO", "SORLEAN_PUBLIC_DEMO", "SORLEAN_RATE_*",
               "SORLEAN_SESSION_*", "SORLEAN_POOL_SIZE", "SORLEAN_THREADS", "WEB_CONCURRENCY",
               "RESEND_API_KEY", "BREVO_API_KEY", "SORLEAN_SMTP_*", "SORLEAN_EMAIL_PROVIDER", "SORLEAN_MAIL_FROM", "SORLEAN_BASE_URL",
               "SORLEAN_ADDONS", "SORLEAN_ADDONS_TOKEN", "R2_*"],
    },
    resources: [db, cache, web],
  });
});
