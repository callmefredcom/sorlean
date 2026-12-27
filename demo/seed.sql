-- =====================================================================
-- SORlean · demo/seed.sql — demo data for a fictional group:
--   Northwind Trading (Brussels, BE, EUR)  — parent company, every module
--   Northwind France SAS (Lyon, FR, EUR)   — subsidiary: CRM, sales, purchasing, people, workflow definitions
--   Northwind Trading UK Ltd (Birmingham, GB, GBP) — subsidiary: CRM, sales, purchasing, people, workflow definitions
-- An office-furniture, IT-equipment and pantry-supplies distributor with
-- installation and workplace-consulting services.
--
-- Run from the project root on a freshly loaded schema, as the database owner:
--   ./load.sh sorlean_demo && psql -d sorlean_demo -v ON_ERROR_STOP=1 -f demo/seed.sql
--
-- The content comes from sql/17_demo.sql: demo.seed_company(blueprint) creates
-- a company, loads its localisation pack, its users and the requested modules
-- (demo.modules() lists them with their dependencies), then chatter and a year
-- of back-dated history. Runs in maintenance mode (no app.user_id; permission
-- checks skipped), drives every state change through the action functions,
-- is deterministic (setseed per company) and runs in one transaction.
-- Sign-in logins: admin, sam, sue, maria, alex, hana, will, robo (agent), globex (portal).
-- No API keys are created here. E-mail domains use the reserved .example TLD.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1
\pset pager off
\o /dev/null
\set pack_be `cat packs/be.json`
\set pack_fr `cat packs/fr.json`
\set pack_gb `cat packs/gb.json`

begin;
select set_config('app.user_id', '', false), set_config('app.company_ids', '', false);

do $$ begin
  if exists (select 1 from core.company) then
    raise exception 'demo/seed.sql expects a freshly loaded schema (core.company is not empty)';
  end if;
end $$;

-- localisation packs the generator can pick by country
insert into demo.pack (code, body) values ('be', :'pack_be'), ('fr', :'pack_fr'), ('gb', :'pack_gb')
on conflict (code) do update set body = excluded.body;

create temp table demo_result (code text primary key, result jsonb);

-- the parent company: the full suite, the nine standard logins; every row it creates belongs to it (nothing is group-shared,
-- so visitor companies provisioned by the setup wizard never see Northwind's content)
insert into demo_result select 'be', demo.seed_company($bp$ {
  "company": {"name": "Northwind Trading", "country": "BE", "vat": "BE0232467923",
              "street": "Boulevard du Souverain 280", "zip": "1160", "city": "Brussels",
              "email": "info@northwind.example", "phone": "+32 2 675 40 00", "website": "https://northwind.example",
              "latitude": 50.8141, "longitude": 4.4295},
  "sector": "wholesale",
  "warehouse": {"name": "Antwerp Distribution Centre", "code": "ANT"}
} $bp$);

-- the subsidiaries: multi-company users of the parent, their own contacts, catalogue, warehouse, team, staff and books
insert into demo_result select 'fr', demo.seed_company(jsonb_build_object(
  'company', jsonb_build_object('name', 'Northwind France SAS', 'country', 'FR', 'vat', 'FR27512468953', 'parent_id', (select (result ->> 'company_id')::bigint from demo_result where code = 'be'),
                                'street', '27 Rue de la République', 'zip', '69002', 'city', 'Lyon', 'email', 'contact@fr.northwind.example', 'phone', '+33 4 72 10 45 00',
                                'website', 'https://fr.northwind.example', 'registry', '512 468 953 RCS Lyon', 'extra', '{"ape": "4665Z"}'::jsonb),
  'sector', 'wholesale', 'users', 'inherit', 'team', 'France',
  'domains', '["crm", "sales", "purchasing", "people", "workflows"]'::jsonb,
  'counts', '{"orders": 20, "leads": 10, "purchase_orders": 2, "stock_divisor": 3}'::jsonb,
  'warehouse', '{"name": "Entrepôt Lyon Gerland", "code": "LYO"}'::jsonb));

insert into demo_result select 'gb', demo.seed_company(jsonb_build_object(
  'company', jsonb_build_object('name', 'Northwind Trading UK Ltd', 'country', 'GB', 'vat', 'GB284736192', 'parent_id', (select (result ->> 'company_id')::bigint from demo_result where code = 'be'),
                                'street', '14 Colmore Row', 'zip', 'B3 2BH', 'city', 'Birmingham', 'email', 'hello@uk.northwind.example', 'phone', '+44 121 496 0750',
                                'website', 'https://uk.northwind.example', 'registry', '09847261'),
  'sector', 'wholesale', 'users', 'inherit', 'team', 'United Kingdom',
  'domains', '["crm", "sales", "purchasing", "people", "workflows"]'::jsonb,
  'counts', '{"orders": 12, "leads": 8, "purchase_orders": 2, "stock_divisor": 3}'::jsonb,
  'warehouse', '{"name": "Birmingham Warehouse", "code": "BHM"}'::jsonb));

-- Insights (sql/35_insights.sql): what the accountant and the sales manager keep, so a visitor finds a shared board, verified
-- questions and the company's definitions; each is written as its author, so the rules hold as they do in the client
do $$
declare v_co bigint := (select (result ->> 'company_id')::bigint from demo_result where code = 'be');
        v_alex bigint := (select id from core.app_user where login = 'alex'); v_maria bigint := (select id from core.app_user where login = 'maria');
        q_revenue bigint; q_overdue bigint; q_owing bigint; q_orders bigint; q_open bigint; v_board bigint;
begin
  perform set_config('app.user_id', v_alex::text, true), set_config('app.company_ids', v_co::text, true);
  insert into core.insight_definition (title, body, context) values
    ('Revenue', 'Posted customer invoices minus posted customer credit notes (accounting.journal_entry, type customer_invoice or customer_credit_note, state posted), net of tax (net_total), by invoice date (invoiced_on).', 'always'),
    ('Overdue', 'A posted customer invoice with something left to pay (balance_due > 0) whose due date (due_on) has passed.', 'relevant'),
    ('Open order', 'A confirmed sales order (state confirmed) not yet fully delivered (delivery_status other than full) or not yet fully invoiced (invoicing_status other than invoiced).', 'relevant');
  insert into core.insight_question (title, prompt, sql_text, chart, params, is_shared) values
    ('Revenue by month', 'Revenue by month over the last twelve months',
     'select to_char(date_trunc(''month'', invoiced_on), ''YYYY-MM'') as month, sum(case when type = ''customer_credit_note'' then -net_total else net_total end) as revenue'
     || ' from accounting.journal_entry where type in (''customer_invoice'', ''customer_credit_note'') and state = ''posted'' and invoiced_on >= :from_on group by 1 order by 1',
     '{"type": "line", "x": "month", "y": "revenue"}', '[{"name": "from_on", "kind": "date", "label": "Since", "default": "-12m"}]', true)
  returning id into q_revenue;
  insert into core.insight_question (title, prompt, sql_text, chart, is_shared) values
    ('Overdue customer invoices', 'How much do customers owe us past the due date?',
     'select coalesce(sum(balance_due), 0) as overdue, count(*) as invoices from accounting.journal_entry where type = ''customer_invoice'' and state = ''posted'' and balance_due > 0 and due_on < current_date',
     '{"type": "value", "y": "overdue"}', true)
  returning id into q_overdue;
  insert into core.insight_question (title, prompt, sql_text, chart, is_shared) values
    ('Who owes us the most', 'Which customers owe us the most?',
     'select p.name as customer, sum(j.balance_due) as balance_due from accounting.journal_entry j join core.party p on p.id = j.party_id'
     || ' where j.type = ''customer_invoice'' and j.state = ''posted'' and j.balance_due > 0 group by p.name order by 2 desc limit 10',
     '{"type": "bar", "x": "customer", "y": "balance_due"}', true)
  returning id into q_owing;
  perform core.insight_question_verify(q_revenue), core.insight_question_verify(q_overdue), core.insight_question_verify(q_owing);

  perform set_config('app.user_id', v_maria::text, true);
  insert into core.insight_question (title, prompt, sql_text, chart, params, is_shared) values
    ('Orders by month', 'Confirmed orders by month, with their value',
     'select to_char(date_trunc(''month'', ordered_at), ''YYYY-MM'') as month, count(*) as orders, sum(net_total) as amount from sales.sales_order'
     || ' where state = ''confirmed'' and ordered_at >= :from_on group by 1 order by 1',
     '{"type": "bar", "x": "month", "y": "amount"}', '[{"name": "from_on", "kind": "date", "label": "Since", "default": "-12m"}]', true)
  returning id into q_orders;
  insert into core.insight_question (title, prompt, sql_text, chart, is_shared) values
    ('Open orders by customer', 'Which customers have orders not yet delivered or invoiced?',
     'select p.name as customer, count(*) as orders, sum(o.net_total) as amount from sales.sales_order o join core.party p on p.id = o.party_id'
     || ' where o.state = ''confirmed'' and (o.delivery_status <> ''full'' or o.invoicing_status <> ''invoiced'') group by p.name order by 3 desc',
     '{"type": "bar", "x": "customer", "y": "amount"}', true)
  returning id into q_open;
  perform core.insight_question_verify(q_orders), core.insight_question_verify(q_open);
  insert into core.insight_board (title, description, is_shared) values
    ('Monday review', 'Sales and cash at a glance. Each card runs with your own permissions: a salesperson sees their own orders.', true)
  returning id into v_board;
  insert into core.insight_board_filter (board_id, name, label, kind, default_value) values (v_board, 'since', 'Since', 'date', '-12m');
  insert into core.insight_board_card (board_id, question_id, position, width, param_map) values
    (v_board, q_revenue, 1, 2, '{"from_on": "filter:since"}'), (v_board, q_overdue, 2, 1, '{}'),
    (v_board, q_orders, 3, 2, '{"from_on": "filter:since"}'), (v_board, q_open, 4, 1, '{}'), (v_board, q_owing, 5, 3, '{}');
  perform set_config('app.user_id', '', true), set_config('app.company_ids', '', true);
end $$;

commit;

-- ---------------------------------------------------------------------
-- Summary
-- ---------------------------------------------------------------------
\o
\unset QUIET
\echo
\echo 'SORlean demo data loaded: Northwind Trading (BE) + Northwind France SAS (FR) + Northwind Trading UK Ltd (GB)'
select c.name as company, cur.code as currency, c.settings ->> 'localisation_pack' as pack,
       (select count(*) from sales.sales_order o where o.company_id = c.id) as sales_orders,
       (select count(*) from accounting.journal_entry m where m.company_id = c.id and m.type = 'customer_invoice' and m.state = 'posted') as invoices,
       (select count(*) from purchasing.purchase_order o where o.company_id = c.id) as purchase_orders,
       (select count(*) from hr.employee e where e.company_id = c.id) as employees,
       (select sum(debit) = sum(credit) from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id where m.company_id = c.id and m.state = 'posted') as books_balance,
       (select (result ->> 'took_ms')::int from demo_result r where (r.result ->> 'company_id')::bigint = c.id) as took_ms
  from core.company c join core.currency cur on cur.id = c.currency_id order by c.id;
select u.login, u.kind, string_agg(r.code, ', ' order by r.code) as roles, p.name as person,
       (select string_agg(co.name, ', ' order by co.id) from core.user_company uc join core.company co on co.id = uc.company_id where uc.user_id = u.id) as companies
  from core.app_user u join core.party p on p.id = u.party_id left join core.user_role ur on ur.user_id = u.id left join core.role r on r.id = ur.role_id
 where u.kind <> 'public' group by u.id, u.login, u.kind, p.name order by u.id;
select x.entity, x.count from (values
  (1, 'customer/supplier companies', (select count(*) from core.party where kind = 'company' and parent_id is null and id not in (select party_id from core.company))::text),
  (2, 'contact persons', (select count(*) from core.party where kind = 'person' and parent_id is not null)::text),
  (3, 'products / active variants', (select count(*) from catalog.product) || ' / ' || (select count(*) from catalog.variant where active)),
  (4, 'leads + opportunities', (select count(*) from crm.lead)::text),
  (5, 'sales orders (of which web)', (select count(*) from sales.sales_order) || ' (' || (select count(*) from sales.sales_order where site_id is not null) || ')'),
  (6, 'purchase orders', (select count(*) from purchasing.purchase_order)::text),
  (7, 'posted journal entries / payments / bank statement lines', (select count(*) from accounting.journal_entry where state = 'posted') || ' / ' || (select count(*) from accounting.payment) || ' / ' || (select count(*) from accounting.bank_statement_line)),
  (8, 'stock transfers / movements done', (select count(*) from inventory.transfer) || ' / ' || (select count(*) from inventory.movement where state = 'done')),
  (9, 'employees / contracts / leaves / expenses / applicants', (select count(*) from hr.employee) || ' / ' || (select count(*) from hr.contract) || ' / ' || (select count(*) from hr.leave) || ' / ' || (select count(*) from hr.expense) || ' / ' || (select count(*) from hr.applicant)),
  (10, 'projects / tasks / timesheet lines', (select count(*) from project.project) || ' / ' || (select count(*) from project.task) || ' / ' || (select count(*) from accounting.analytic_entry where category = 'timesheet')),
  (11, 'BoMs / production orders / work orders / repairs / maintenance requests', (select count(*) from mfg.bom) || ' / ' || (select count(*) from mfg.production_order) || ' / ' || (select count(*) from mfg.work_order) || ' / ' || (select count(*) from mfg.repair_order) || ' / ' || (select count(*) from mfg.maintenance_request)),
  (12, 'POS sessions / tickets', (select count(*) from pos.session) || ' / ' || (select count(*) from pos.sale)),
  (13, 'web pages / visitors / blog posts / forum posts / enrolments / survey responses', (select count(*) from web.page) || ' / ' || (select count(*) from web.visitor) || ' / ' || (select count(*) from web.blog_post) || ' / ' || (select count(*) from web.forum_post) || ' / ' || (select count(*) from web.enrollment) || ' / ' || (select count(*) from web.survey_response)),
  (14, 'campaigns / mailing contacts / mailings / events / registrations', (select count(*) from marketing.campaign) || ' / ' || (select count(*) from marketing.contact) || ' / ' || (select count(*) from marketing.mailing) || ' / ' || (select count(*) from marketing.event) || ' / ' || (select count(*) from marketing.event_registration)),
  (15, 'messages / activities / attachments', (select count(*) from comms.message) || ' / ' || (select count(*) from comms.activity) || ' / ' || (select count(*) from core.attachment)),
  (16, 'tags / taggings / custom fields', (select count(*) from core.tag) || ' / ' || (select count(*) from core.tagging) || ' / ' || (select count(*) from core.custom_field)),
  (17, 'workflows / runs (running, attention) / open workflow tasks', (select count(*) from core.workflow) || ' / ' || (select count(*) from core.workflow_run) || ' (' || (select count(*) from core.workflow_run where status = 'running') || ', ' || (select count(*) from core.workflow_run where status = 'attention') || ') / ' || (select count(*) from core.workflow_task where state = 'planned'))
) x(n, entity, count) order by x.n;
select state, invoicing_status, delivery_status, count(*) from sales.sales_order group by 1, 2, 3 order by 1, 2, 3;
