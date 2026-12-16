import { defineRailway, github, postgres, project, redis, service } from "railway/iac";

// LeanERP on Railway in one apply: the gateway with the web client, PostgreSQL and Redis.
//   railway init --name leanerp && railway config plan && railway config apply --yes
// On its first start the service loads the schema, then creates the first company and an administrator whose API key
// is the LEANERP_ADMIN_KEY variable (Variables tab). Set LEANERP_COMPANY_NAME and LEANERP_COUNTRY before that first
// start, or set LEANERP_SEED_DEMO=1 for the Northwind demo instead. Walkthrough: /docs/deploy.
const REGION = "europe-west4-drams3a";

export default defineRailway(() => {
  const db = postgres("Postgres", { region: REGION });
  const cache = redis("Redis", { region: REGION });

  const web = service("leanerp", {
    source: github("callmefredcom/leanerp", { branch: "main" }),
    build: "python server/bootstrap.py fetch-typst",   // after Railpack installs requirements.txt: the pinned PDF engine
    start: "python server/bootstrap.py serve",         // schema on first start, then gunicorn on $PORT
    healthcheck: "/health",
    healthcheckTimeout: 300,                           // the first start loads the schema (and the demo, when asked)
    replicas: { [REGION]: 1 },
    env: {
      DATABASE_URL: db.env.DATABASE_URL,               // owner connection: used by the bootstrap and the setup wizard only
      REDIS_URL: cache.env.REDIS_URL,                  // rate limits, sessions and caches shared by every worker
      LEANERP_GATEWAY_PASSWORD: { generator: "${{secret(40)}}", isSealed: true },
      LEANERP_SECRET_KEY: { generator: "${{secret(64)}}", isSealed: true },
      LEANERP_ADMIN_KEY: { generator: '${{secret(48, "abcdef0123456789")}}' },   // readable in the dashboard: the first sign-in
      LEANERP_COMPANY_NAME: "My Company",
      LEANERP_COUNTRY: "BE",                           // BE, FR, GB, LU or NL: the localisation pack loaded
      LEANERP_TRUST_PROXY: "1",                        // client addresses from Railway's X-Forwarded-For
    },
  });

  return project("leanerp", {
    // provider keys and tuning are set in the dashboard and left alone by this file
    variables: {
      ignore: ["RAILWAY_*", "GROQ_*", "HF_*", "ENABLEBANKING_*", "LEANERP_SEED_DEMO", "LEANERP_PUBLIC_DEMO", "LEANERP_RATE_*",
               "LEANERP_SESSION_*", "LEANERP_POOL_SIZE", "LEANERP_THREADS", "WEB_CONCURRENCY"],
    },
    resources: [db, cache, web],
  });
});
