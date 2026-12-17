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
