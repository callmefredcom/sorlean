-- =====================================================================
-- SORlean · 16_llm — usage and cost of the AI assistant's language-model
-- calls. The gateway logs one row per provider call (SQL generation,
-- answer summary, document ingestion) through core.llm_log, on its own
-- short transaction so a failed or read-only request still leaves a trace.
-- Cost is computed by the database from core.llm_price at insert time.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Prices per model (administrators keep them current)
-- ---------------------------------------------------------------------
create table core.llm_price (
  like core._base including all,
  model            text not null unique,
  provider         text not null,
  input_per_mtok   numeric check (input_per_mtok >= 0),
  output_per_mtok  numeric check (output_per_mtok >= 0),
  currency         text not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  source_url       text,
  checked_on       date,
  note             text
);
comment on table core.llm_price is 'Published price of a language model, per million input and output tokens, as charged by the provider the gateway calls. NULL prices = unknown (calls are then logged without a cost). | flags: audited';
comment on column core.llm_price.model is 'Model name exactly as configured on the server (GROQ_TEXT_MODEL / HF_VISION_MODEL); core.llm_call rows are priced by this name.';
comment on column core.llm_price.provider is 'Who serves and bills the model, e.g. groq, or huggingface/openrouter for the Hugging Face router and the provider it routed to.';
comment on column core.llm_price.input_per_mtok is 'Price of one million prompt tokens, in currency. NULL = unknown.';
comment on column core.llm_price.output_per_mtok is 'Price of one million completion tokens, in currency. NULL = unknown.';
comment on column core.llm_price.source_url is 'Official page the price was read from.';
comment on column core.llm_price.checked_on is 'Day the price was last checked against source_url.';
comment on column core.llm_price.currency is 'ISO 4217 currency the prices are in (USD for most providers); core.llm_call.cost is in it.';
comment on column core.llm_price.note is 'Remarks on the price: how it was read, cached-input rates, routing caveats.';

-- Prices checked on the day this file was written; providers change them, so re-check source_url.
insert into core.llm_price (model, provider, input_per_mtok, output_per_mtok, source_url, checked_on, note) values
 ('openai/gpt-oss-120b', 'groq', 0.33, 0.71, 'https://console.groq.com/docs/model/openai/gpt-oss-120b', '2026-12-14',
  'Groq on-demand price (https://groq.com/pricing redirects to the model pages). Cached input is cheaper ($0.17/M); not distinguished here.'),
 ('meta-llama/Llama-4-Scout-17B-16E-Instruct', 'huggingface/openrouter', 0.10, 0.30, 'https://openrouter.ai/meta-llama/llama-4-scout', '2026-12-14',
  'The Hugging Face router sent our calls to OpenRouter (x-inference-provider header); Hugging Face passes provider rates through with no markup '
  '(https://huggingface.co/docs/inference-providers/pricing). If the router picks another provider, the price may differ.');

-- ---------------------------------------------------------------------
-- One row per provider call
-- ---------------------------------------------------------------------
create table core.llm_call (
  id             bigint generated always as identity primary key,
  at             timestamptz not null default now(),
  user_id        bigint default core.uid(),
  company_id     bigint references core.company,
  feature        text not null check (feature in ('assistant.sql','assistant.answer','assistant.ingest','assistant.workflow')),
  provider       text not null,
  model          text not null,
  input_tokens   int check (input_tokens >= 0),
  output_tokens  int check (output_tokens >= 0),
  latency_ms     int check (latency_ms >= 0),
  status         text not null check (status in ('ok','error')),
  error_code     text,
  cost           numeric
);
comment on table core.llm_call is 'Append-only log of the AI assistant''s language-model calls, one row per HTTP call to a provider (retries included): which feature asked, model, provider-reported token usage, latency, outcome and cost. Written only by the gateway through core.llm_log; users read their own calls, administrators everyone''s. | flags: append-only';
comment on column core.llm_call.user_id is 'User whose request made the call (server set from the authenticated request).';
comment on column core.llm_call.feature is 'assistant.sql = question to SQL, assistant.answer = summary of the result rows, assistant.ingest = reading a receipt or bill image, assistant.workflow = drafting a workflow from a sentence.';
comment on column core.llm_call.provider is 'groq, huggingface, or huggingface/<provider> when the router names the provider it used.';
comment on column core.llm_call.input_tokens is 'Prompt tokens as reported by the provider (usage.prompt_tokens); NULL when it reported none.';
comment on column core.llm_call.output_tokens is 'Completion tokens as reported by the provider (usage.completion_tokens); NULL when it reported none.';
comment on column core.llm_call.error_code is 'Short reason when status = error: http_<status>, network, bad_output.';
comment on column core.llm_call.cost is 'Server computed at insert from core.llm_price (tokens x price per million), in that price''s currency. NULL when the price or the token counts are unknown; later price changes do not rewrite it.';
comment on column core.llm_call.at is 'When the call was made.';
comment on column core.llm_call.company_id is 'Active company of the request that made the call; its administrators see the row.';
comment on column core.llm_call.model is 'Model requested, as the provider names it; priced through core.llm_price.model.';
comment on column core.llm_call.latency_ms is 'Time the provider took to answer, in milliseconds; NULL when not measured.';
comment on column core.llm_call.status is 'ok (an answer came back) or error (see error_code).';
create index on core.llm_call (user_id, at desc);
create index on core.llm_call (at desc);

create function core.llm_call_cost() returns trigger language plpgsql as $$
begin
  if new.input_tokens is null and new.output_tokens is null then
    new.cost := null;
  else
    new.cost := (select (coalesce(new.input_tokens, 0) * p.input_per_mtok + coalesce(new.output_tokens, 0) * p.output_per_mtok) / 1000000
                   from core.llm_price p where p.model = new.model);
  end if;
  return new;
end $$;
comment on function core.llm_call_cost() is 'Trigger: prices a core.llm_call row from core.llm_price (NULL when the model has no known price).';
create trigger aa_cost before insert on core.llm_call for each row execute function core.llm_call_cost();

create function core.llm_log(p_feature text, p_provider text, p_model text, p_input_tokens int, p_output_tokens int,
                             p_latency_ms int, p_status text, p_error_code text default null) returns bigint
language plpgsql security definer set search_path = core, pg_temp as $$
declare v_id bigint;
begin
  if core.uid() is null then
    perform core.fail('unauthorized', 'no authenticated user in this transaction');
  end if;
  insert into core.llm_call (user_id, company_id, feature, provider, model, input_tokens, output_tokens, latency_ms, status, error_code)
  values (core.uid(), core.company_id(), p_feature, p_provider, p_model, p_input_tokens, p_output_tokens, p_latency_ms, p_status, p_error_code)
  returning id into v_id;
  return v_id;
end $$;
comment on function core.llm_log(text, text, text, int, int, int, text, text) is 'Gateway use, after each language-model call: logs it for the current user (core.uid(), never a caller-supplied id) and active company. Not an API action.';
