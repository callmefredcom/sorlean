-- =====================================================================
-- SORlean · 17_demo — demo data generator: one function per module, a
-- dependency list and demo.seed_company(blueprint) that provisions a whole
-- company (legal entity, localisation pack, users, chosen modules, chatter,
-- back-dating). Not an API domain: the schema is not exposed by the gateway
-- and the functions run in a maintenance session (superuser, no app user) or
-- behind a provisioning endpoint. Everything that changes state goes through
-- the @action functions of the domains; emails use the reserved .example TLD.
--
--   select demo.seed_company('{"company": {"name": "Northwind Trading", "country": "BE"}}');
--   select demo.seed_company('{"company": {"name": "Atelier Lumière", "country": "FR"},
--                              "domains": ["crm", "sales", "project"], "logins_prefix": "lum_"}');
--
-- Blueprint (every key optional; defaults = the Northwind demo content):
--   company:   {name, country, currency, vat, parent_id, street, zip, city, email, phone, website, registry, extra}
--   sector:    free text used in generated copy ("wholesale")
--   domains:   module codes (demo.modules); prerequisites are added automatically
--   scale:     "small" | "medium" (volumes), counts: {orders, leads, purchase_orders, ...} to override
--   products:  [{name, kind (goods|service), price, cost?, description?}]
--   customers: [{name, country?, city?, industry?}], suppliers: [{name, country?}]
--   employees: [{name, job, department?, wage?}]
--   users:     {login: {name, email, job}} overrides, or "inherit" (a subsidiary reusing its parent's users)
--   logins_prefix: "x7k_" so a wizard can create many demo companies without login clashes
--   shared:    true = contacts and catalogue are shared across companies (group), reused by name
--   warehouse: {name, code}, pack: a localisation pack body (else demo.pack by country)
-- =====================================================================
create schema demo;
comment on schema demo is 'Demo data generator (not an API domain): demo.seed_company(blueprint) and one demo.seed_<module>(company, blueprint) per module.';

create table demo.pack (code text primary key, body jsonb not null);
comment on table demo.pack is 'Localisation packs available to demo.seed_company, keyed by lower-case country code (loaded by demo/seed.sql from packs/*.json).';

create table demo.backdate (entity text not null, entity_id bigint not null, at timestamptz not null, primary key (entity, entity_id));
comment on table demo.backdate is 'Business dates the modules intend for the documents they create; demo.seed_dates applies them and clears the table.';

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------
create function demo.pick(a text[]) returns text language sql volatile as
$$ select a[1 + floor(random() * cardinality(a))::int] $$;
create function demo.pickb(a bigint[]) returns bigint language sql volatile as
$$ select a[1 + floor(random() * cardinality(a))::int] $$;
create function demo.rint(lo int, hi int) returns int language sql volatile as
$$ select lo + floor(random() * (hi - lo + 1))::int $$;
-- valid Belgian enterprise / VAT number (mod-97 check digits)
create function demo.be_vat(n int) returns text language sql immutable as
$$ select 'BE' || b || lpad((97 - (b::bigint % 97))::text, 2, '0') from (select lpad((2000000 + (abs(n) * 7919) % 7000000)::text, 8, '0') as b) x $$;
create function demo.ascii(t text) returns text language sql immutable as
$$ select translate(lower(t), 'àáâäãåçèéêëìíîïñòóôöõùúûüýÿß', 'aaaaaaceeeeiiiinooooouuuuyys') $$;
create function demo.slug(t text) returns text language sql immutable as $$
  select left(regexp_replace(regexp_replace(demo.ascii(t), '\m(ltd|gmbh|ag|sarl|sas|bv|nv|srl|sa|co|and|et|fils|sons|the)\M', '', 'g'), '[^a-z0-9]+', '', 'g'), 22)
$$;
-- a business-hours timestamp on a day
create function demo.ts(d date) returns timestamptz language sql volatile as
$$ select least(d + make_interval(hours => 8 + floor(random() * 9)::int, mins => floor(random() * 60)::int), now()) $$;
-- remember the business date of a document for demo.seed_dates
create function demo.dated(p_entity text, p_id bigint, p_at timestamptz) returns void language sql as $$
  insert into demo.backdate (entity, entity_id, at) values (p_entity, p_id, least(p_at, now()))
  on conflict (entity, entity_id) do update set at = excluded.at
$$;
create function demo.dated(p_entity text, p_id bigint, p_on date) returns void language sql as
$$ select demo.dated(p_entity, p_id, demo.ts(p_on)) $$;

-- blueprint access: demo.bp(bp, 'company.name', 'default')
-- a valid EAN-13 for a demo variant: the Belgian GS1 prefix 54, ten digits from its id, and the check digit
create function demo.ean13(p_variant_id bigint) returns text language plpgsql immutable as $$
declare x text := '54' || lpad(((1000000000 + p_variant_id * 7919) % 10000000000)::text, 10, '0');
begin
  return x || catalog.ean_check_digit(x);   -- sql/31_barcodes.sql, loaded after this file and before any seeding
end $$;
create function demo.bp(p_bp jsonb, p_path text, p_default text default null) returns text language sql immutable as
$$ select coalesce(p_bp #>> string_to_array(p_path, '.'), p_default) $$;
-- the plant floor the wizard described for this business (blueprint.floor: plant, products made, lines, stations, machines,
-- what the stops are about), else Northwind's own
create function demo.fl(p_bp jsonb, p_path text, p_default text) returns text language sql immutable as
$$ select demo.bp(p_bp, 'floor.' || p_path, p_default) $$;
-- the words of a curated business (blueprint.story: its till, projects, notes, as It Is Alive's demo/alive.json tells them),
-- else Northwind's own; demo.stl reads a list, kept only when it has as many entries as the default
create function demo.st(p_bp jsonb, p_path text, p_default text) returns text language sql immutable as
$$ select demo.bp(p_bp, 'story.' || p_path, p_default) $$;
create function demo.stl(p_bp jsonb, p_path text, p_default text[]) returns text[] language sql immutable as $$
  select case when jsonb_typeof(p_bp #> string_to_array('story.' || p_path, '.')) = 'array' and jsonb_array_length(p_bp #> string_to_array('story.' || p_path, '.')) = cardinality(p_default)
              then array(select jsonb_array_elements_text(p_bp #> string_to_array('story.' || p_path, '.'))) else p_default end
$$;
-- volume of a module: counts.<key> wins, else the scale preset (small = 30 % of medium)
create function demo.n(p_bp jsonb, p_key text, p_medium int) returns int language sql immutable as $$
  select coalesce((p_bp -> 'counts' ->> p_key)::int,
                  case when p_bp ->> 'scale' = 'small' then greatest(1, ceil(p_medium * 0.3)::int) else p_medium end)
$$;
create function demo.shared(p_bp jsonb) returns boolean language sql immutable as
$$ select coalesce((p_bp ->> 'shared')::boolean, false) $$;
create function demo.prefix(p_bp jsonb) returns text language sql immutable as
$$ select coalesce(p_bp ->> 'logins_prefix', '') $$;

-- get-or-create reference rows
create function demo.unit(p_name text) returns bigint language sql as
$$ select id from core.unit where name = p_name limit 1 $$;
create function demo.lookup(p_scope text, p_code text, p_name text, p_seq int default 10) returns bigint language plpgsql as $$
declare v bigint;
begin
  insert into core.lookup (scope, code, name, sequence) values (p_scope, p_code, p_name, p_seq) on conflict (scope, code) do nothing;
  select id into v from core.lookup where scope = p_scope and code = p_code; return v;
end $$;
create function demo.stage(p_scope text, p_name text, p_seq int, p_won boolean default false, p_closed boolean default false, p_folded boolean default false)
returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from core.stage where scope = p_scope and scope_id is null and name = p_name;
  if v is null then
    insert into core.stage (scope, name, sequence, is_won, is_closed, folded) values (p_scope, p_name, p_seq, p_won, p_closed, p_folded) returning id into v;
  end if;
  return v;
end $$;
create function demo.tag(p_scope text, p_name text, p_color int default 0) returns bigint language plpgsql as $$
declare v bigint;
begin
  -- the demo's labels are shared by every demo company
  insert into core.tag (scope, name, color, company_id) values (p_scope, p_name, p_color, null) on conflict (company_id, scope, name) do nothing;
  select id into v from core.tag where scope = p_scope and name = p_name and company_id is null; return v;
end $$;
create function demo.tagging(p_scope text, p_name text, p_entity_id bigint) returns void language sql as $$
  insert into core.tagging (tag_id, entity, entity_id) select id, p_scope, p_entity_id from core.tag where scope = p_scope and name = p_name on conflict do nothing
$$;
create function demo.custom_field(p_entity text, p_key text, p_label text, p_type text, p_options jsonb default null, p_help text default null) returns void language sql as $$
  insert into core.custom_field (entity, key, label, data_type, options, help) values (p_entity, p_key, p_label, p_type, p_options, p_help) on conflict (entity, key) do nothing
$$;
create function demo.payment_term(p_name text, p_note text, p_lines jsonb) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from accounting.payment_term where name = p_name and company_id is not distinct from core.company_id();   -- the company's own
  if v is null then
    insert into accounting.payment_term (name, note) values (p_name, p_note) returning id into v;
    insert into accounting.payment_term_line (term_id, sequence, amount, days, end_of_month)
    select v, ordinality, (l ->> 'amount')::numeric, (l ->> 'days')::int, coalesce((l ->> 'eom')::boolean, false) from jsonb_array_elements(p_lines) with ordinality l(l, ordinality);
  end if;
  return v;
end $$;

-- what a company has
create function demo.users(p_company bigint) returns table (login text, base text, user_id bigint, party_id bigint, kind text, roles text[]) language sql stable as $$
  select u.login::text, regexp_replace(u.login::text, '^.*_', ''), u.id, u.party_id, u.kind,
         coalesce((select array_agg(r.code order by r.code) from core.user_role ur join core.role r on r.id = ur.role_id where ur.user_id = u.id), '{}')
    from core.app_user u join core.user_company uc on uc.user_id = u.id and uc.company_id = p_company
   where u.active order by u.id
$$;
comment on function demo.users(bigint) is 'Users with access to a company; base = login without the wizard prefix.';
create function demo.user_by_role(p_company bigint, p_role text) returns bigint language sql stable as
$$ select user_id from demo.users(p_company) where p_role = any(roles) order by user_id limit 1 $$;
create function demo.user_ids_by_role(p_company bigint, p_role text) returns bigint[] language sql stable as
$$ select coalesce(array_agg(user_id order by user_id), '{}') from demo.users(p_company) where p_role = any(roles) $$;
create function demo.user_party(p_user bigint) returns bigint language sql stable as
$$ select party_id from core.app_user where id = p_user $$;
create function demo.admin(p_company bigint) returns bigint language sql stable as
$$ select coalesce(demo.user_by_role(p_company, 'admin'), (select user_id from demo.users(p_company) where kind = 'internal' limit 1)) $$;
create function demo.sales_manager(p_company bigint) returns bigint language sql stable as
$$ select coalesce(demo.user_by_role(p_company, 'sales_manager'), demo.admin(p_company)) $$;

create function demo.customers(p_company bigint) returns table (party_id bigint, name text, cc text, industry text, idx int) language sql stable as $$
  select p.id, p.name, c.code::text, p.industry, (row_number() over (order by p.id))::int
    from core.party p join accounting.party_terms t on t.party_id = p.id and t.company_id = p_company
    left join core.country c on c.id = p.country_id
   where p.kind = 'company' and p.parent_id is null and p.is_customer and p.active and p.deleted_at is null
     and p.id not in (select party_id from core.company)
$$;
create function demo.suppliers(p_company bigint) returns table (party_id bigint, name text, cc text, idx int) language sql stable as $$
  select p.id, p.name, c.code::text, (row_number() over (order by p.id))::int
    from core.party p join accounting.party_terms t on t.party_id = p.id and t.company_id = p_company
    left join core.country c on c.id = p.country_id
   where p.kind = 'company' and p.parent_id is null and p.is_supplier and p.active and p.deleted_at is null
$$;
create function demo.contact_of(p_party bigint) returns bigint language sql stable as
$$ select coalesce((select id from core.party where parent_id = p_party and kind = 'person' and active order by id limit 1), p_party) $$;
create function demo.products(p_company bigint) returns setof catalog.product language sql stable as $$
  select * from catalog.product p where (p.company_id is null or p.company_id = p_company) and p.active and p.deleted_at is null order by p.id
$$;
create function demo.variants(p_company bigint, p_kind text) returns bigint[] language sql stable as $$
  select coalesce(array_agg(v.id order by v.id), '{}') from demo.products(p_company) p join catalog.variant v on v.product_id = p.id and v.active
   where p.kind = p_kind and p.can_sell
$$;
create function demo.warehouse(p_company bigint) returns inventory.warehouse language sql stable as
$$ select w from inventory.warehouse w where w.company_id = p_company and w.active order by w.sequence, w.id limit 1 $$;
create function demo.journal(p_company bigint, p_code text) returns bigint language sql stable as
$$ select id from accounting.journal where company_id = p_company and code = p_code $$;
create function demo.account(p_company bigint, p_type text, p_like text default null) returns bigint language sql stable as $$
  select id from accounting.account where company_id = p_company and active and type = p_type and (p_like is null or name ilike p_like)
   order by (p_like is not null and name ilike p_like) desc, code limit 1
$$;
create function demo.employees(p_company bigint) returns bigint[] language sql stable as
$$ select coalesce(array_agg(id order by id), '{}') from hr.employee where company_id = p_company and active $$;
create function demo.company_cc(p_company bigint) returns text language sql stable as
$$ select c.code::text from core.company co join core.country c on c.id = co.country_id where co.id = p_company $$;

-- a plausible address for a generated customer
create function demo.address(p_cc text) returns table (city text, zip text, street text) language sql volatile as $$
  select x.city, x.zip, x.street || ' ' || demo.rint(2, 180) from (values
    ('BE','Brussels','1000','Rue Royale'), ('BE','Antwerp','2000','Meir'), ('BE','Ghent','9000','Veldstraat'), ('BE','Liège','4000','Rue Saint-Gilles'), ('BE','Leuven','3000','Bondgenotenlaan'),
    ('FR','Paris','75008','Rue de Rivoli'), ('FR','Lyon','69002','Rue de la République'), ('FR','Marseille','13001','La Canebière'), ('FR','Bordeaux','33000','Cours de l''Intendance'), ('FR','Lille','59000','Rue Nationale'),
    ('GB','London','EC2V 7HH','Gresham Street'), ('GB','Manchester','M1 1AD','Deansgate'), ('GB','Birmingham','B3 2BH','Colmore Row'), ('GB','Leeds','LS1 4DY','Briggate'), ('GB','Bristol','BS1 5NH','Park Street'),
    ('NL','Amsterdam','1012 LG','Damrak'), ('NL','Rotterdam','3011 AD','Blaak'), ('NL','Utrecht','3511 LJ','Oudegracht'),
    ('DE','Berlin','10115','Invalidenstraße'), ('DE','Munich','80331','Kaufingerstraße'), ('DE','Hamburg','20095','Mönckebergstraße'),
    ('LU','Luxembourg','L-1855','Avenue J.F. Kennedy'), ('LU','Esch-sur-Alzette','L-4170','Boulevard J.F. Kennedy'),
    ('*','Central District','10000','Main Street')) x(cc, city, zip, street)
   where x.cc = case when p_cc in ('BE','FR','GB','NL','DE','LU') then p_cc else '*' end
   order by random() limit 1
$$;
create function demo.phone(p_cc text) returns text language sql volatile as $$
  select case p_cc when 'BE' then format('+32 %s %s %s %s', demo.pick(array['2','3','9','4','16']), demo.rint(200,799), demo.rint(10,99), demo.rint(10,99))
                   when 'FR' then format('+33 %s %s %s %s %s', demo.rint(1,5), demo.rint(10,99), demo.rint(10,99), demo.rint(10,99), demo.rint(10,99))
                   when 'GB' then format('+44 %s %s %s', demo.pick(array['20','161','121','113','117','131']), demo.rint(200,899), demo.rint(1000,9999))
                   when 'DE' then format('+49 %s %s', demo.pick(array['30','40','69','89','711','221']), demo.rint(1000000,9999999))
                   when 'NL' then format('+31 %s %s %s', demo.pick(array['20','10','30','40']), demo.rint(100,999), demo.rint(1000,9999))
                   when 'LU' then format('+352 %s %s %s', demo.rint(20,49), demo.rint(10,99), demo.rint(10,99))
                   else format('+1 %s %s %s', demo.rint(200,989), demo.rint(200,999), demo.rint(1000,9999)) end
$$;
create function demo.vat(p_cc text, p_n int) returns text language sql immutable as $$
  select case p_cc when 'BE' then demo.be_vat(p_n * 31 + 7)
                   when 'FR' then 'FR' || lpad(((p_n * 37) % 90 + 10)::text, 2, '0') || (300000000 + (p_n::bigint * 104729) % 600000000)::text
                   when 'GB' then 'GB' || (100000000 + (p_n::bigint * 7919 * 13) % 899999999)::text
                   when 'DE' then 'DE' || (100000000 + (p_n::bigint * 15485863) % 899999999)::text
                   when 'NL' then 'NL' || (100000000 + (p_n::bigint * 49979687) % 899999999)::text || 'B01'
                   when 'LU' then (select 'LU' || d || lpad((d % 89)::text, 2, '0') from (select 100000 + (p_n * 7727) % 899999 as d) x) end
$$;
create function demo.first_names(p_cc text) returns text[] language sql immutable as $$
  select case p_cc when 'BE' then array['Jan','Pieter','Sofie','An','Koen','Els','Tom','Lies','Bart','Katrien','Wim','Nathalie','Marc','Isabelle','Thomas','Laura','Kevin','Sarah','Dries','Inge','Julie','Mathieu','Céline','Olivier','Amélie']
                   when 'FR' then array['Julien','Camille','Nicolas','Sophie','Antoine','Claire','Mathilde','Pierre','Élodie','Guillaume','Aurélie','Maxime','Manon','Thibault','Léa']
                   when 'GB' then array['James','Oliver','Charlotte','Emily','George','Harriet','Thomas','Sophie','William','Grace','Jack','Eleanor','Daniel','Lucy','Henry']
                   when 'DE' then array['Lukas','Anna','Jonas','Lena','Felix','Laura','Maximilian','Julia','Paul','Katharina','Tobias','Sabine']
                   when 'NL' then array['Daan','Sanne','Bram','Lotte','Thijs','Femke','Ruben','Anouk','Jeroen','Marieke']
                   when 'LU' then array['Luc','Anne','Marc','Claude','Nadine','Paul','Sandra','Jeff']
                   else array['Alex','Sam','Jordan','Taylor','Morgan','Casey','Riley','Jamie','Robin','Drew'] end
$$;
create function demo.last_names(p_cc text) returns text[] language sql immutable as $$
  select case p_cc when 'BE' then array['Peeters','Janssens','Maes','Jacobs','Mertens','Willems','Claes','Goossens','Wouters','De Smet','Dubois','Lambert','Dupont','Martin','Leclercq','Vermeulen','Van den Broeck','Hermans','Desmet','Verhoeven','Michiels','Renard','Lejeune','Simon']
                   when 'FR' then array['Martin','Bernard','Dubois','Durand','Leroy','Moreau','Simon','Laurent','Lefebvre','Michel','Garcia','Roux','Fournier','Girard','Bonnet','Mercier']
                   when 'GB' then array['Smith','Jones','Taylor','Brown','Williams','Wilson','Evans','Thomas','Roberts','Walker','Wright','Hughes','Edwards','Green','Hall','Clarke']
                   when 'DE' then array['Müller','Schmidt','Schneider','Fischer','Weber','Meyer','Wagner','Becker','Schulz','Hoffmann','Koch','Richter']
                   when 'NL' then array['de Jong','Jansen','de Vries','van den Berg','van Dijk','Bakker','Visser','Smit','Meijer','de Boer']
                   when 'LU' then array['Schmit','Muller','Weber','Wagner','Hoffmann','Thill','Kremer','Reuter']
                   else array['Reed','Parker','Hayes','Bennett','Foster','Hughes','Price','Ward','Cole','Brooks'] end
$$;
create function demo.email_local(p_name text) returns text language sql immutable as
$$ select regexp_replace(demo.ascii(replace(p_name, ' ', '.')), '[^a-z.]', '', 'g') $$;

-- ---------------------------------------------------------------------
-- Modules and their dependencies, declared once
-- ---------------------------------------------------------------------
create function demo.modules() returns table (code text, label text, requires text[]) language sql immutable as $$
  select * from (values
    ('contacts',   'Customers, suppliers, contacts, tags, custom fields',        '{}'::text[]),
    ('catalog',    'Products, variants, vendor prices, price lists',             '{contacts}'::text[]),
    ('people',     'Departments, jobs, employees, contracts, skills',            '{}'::text[]),
    ('inventory',  'Warehouse, opening stock, counts, scrap, return, transfer',  '{catalog}'::text[]),
    ('crm',        'Sales teams, leads and opportunities',                       '{contacts}'::text[]),
    ('sales',      'Quotations and orders through delivery, invoice, payment',   '{contacts,catalog,inventory}'::text[]),
    ('purchasing', 'RFQs and purchase orders through receipt, bill, payment',    '{contacts,catalog,inventory}'::text[]),
    ('accounting', 'Bank statement and reconciliation, manual and asset entries, revaluation', '{sales,purchasing}'::text[]),
    ('hr_ops',     'Time off, attendance, expenses, recruitment, fleet',         '{people}'::text[]),
    ('project',    'Projects, milestones, tasks and sub-tasks, timesheets',      '{contacts,people}'::text[]),
    ('mfg',        'Bills of materials, a plant with its line, shifts and stations, production, downtime and OEE, repair, maintenance', '{catalog,inventory}'::text[]),
    ('pos',        'Register, sessions and tickets posted to the books',         '{contacts,catalog,inventory}'::text[]),
    ('web',        'Website, shop and web orders, blog, forum, e-learning, surveys', '{catalog,sales}'::text[]),
    ('marketing',  'Campaigns, mailing lists and mailings, tracked links, events', '{contacts,crm,sales}'::text[]),
    ('workflows',  'Approval, onboarding, month-end and breakdown-response workflows with live runs', '{people}'::text[]),
    ('assets',     'Fixed assets with depreciation, a prepaid-expense deferral, an approved budget', '{purchasing,accounting}'::text[]),
    ('collections', 'Payment reminders, a SEPA credit-transfer batch and mandate, a queued e-invoice', '{accounting}'::text[]),
    ('tax_extras', 'Early-payment discount term, EU One-Stop Shop', '{sales}'::text[]),
    ('bank',       'A bank statement to reconcile: payments with structured references, a part payment, a fee', '{collections}'::text[])
  ) m(code, label, requires)
$$;
comment on function demo.modules() is 'Demo modules in a valid load order with the modules each one needs first.';

-- the modules to run for a requested domain list: aliases resolved, prerequisites added, declaration order kept
create function demo.resolve_modules(p_domains text[]) returns text[] language plpgsql immutable as $$
declare v_want text[] := '{}'; v_all text[]; d text; m record; v_changed boolean := true; v_out text[] := '{}';
begin
  select array_agg(code) into v_all from demo.modules();
  foreach d in array coalesce(p_domains, v_all) loop
    d := case d when 'projects' then 'project' when 'hr' then 'hr_ops' when 'catalogue' then 'catalog' when 'partners' then 'contacts' when 'website' then 'web' else d end;
    if d <> all(v_all) then raise exception 'demo: unknown module "%" (known: %)', d, array_to_string(v_all, ', '); end if;
    v_want := array_append(v_want, d);
  end loop;
  while v_changed loop
    v_changed := false;
    for m in select * from demo.modules() where code = any(v_want) loop
      foreach d in array m.requires loop
        if d <> all(v_want) then v_want := array_append(v_want, d); v_changed := true; end if;
      end loop;
    end loop;
  end loop;
  for m in select code from demo.modules() loop
    if m.code = any(v_want) then v_out := array_append(v_out, m.code); end if;
  end loop;
  return v_out;
end $$;

-- ---------------------------------------------------------------------
-- Default content (the Northwind demo): used when the blueprint names nothing
-- ---------------------------------------------------------------------
create function demo.default_orgs() returns table (name text, cc text, city text, zip text, street text, role text, industry text) language sql immutable as $$
  select * from (values
   ('Globex Corporation','BE','Brussels','1050','Avenue Louise 326','c','it'),
   ('Brouwerij De Klok','BE','Mechelen','2800','Brusselsesteenweg 118','c','food'),
   ('Vandenberghe Logistics','BE','Antwerp','2030','Noorderlaan 147','c','logistics'),
   ('Atelier Lumière','BE','Liège','4000','Rue Saint-Gilles 58','c','media'),
   ('Delvaux & Fils','BE','Namur','5000','Rue de Fer 34','c','retail'),
   ('Kempen Steel Works','BE','Geel','2440','Industrieweg 21','cs','manufacturing'),
   ('Maes Interieur','BE','Ghent','9000','Kortrijksesteenweg 402','c','construction'),
   ('Antwerp Diamond Tools','BE','Antwerp','2018','Hoveniersstraat 30','c','manufacturing'),
   ('Bruxelles Office Solutions','BE','Brussels','1000','Rue Royale 97','c','services'),
   ('Groep Peeters Bouw','BE','Hasselt','3500','Kuringersteenweg 290','c','construction'),
   ('Ghent Biotech Labs','BE','Ghent','9052','Technologiepark 82','c','health'),
   ('Liège Précision Mécanique','BE','Herstal','4040','Rue Hayeneux 62','c','manufacturing'),
   ('Namur Agro Supplies','BE','Gembloux','5030','Chaussée de Namur 146','c','agriculture'),
   ('Café Central Leuven','BE','Leuven','3000','Oude Markt 12','c','hospitality'),
   ('Hoeve Verstraete','BE','Roeselare','8800','Hoogleedsesteenweg 211','c','agriculture'),
   ('Mechelen Print House','BE','Mechelen','2800','Battelsesteenweg 75','c','media'),
   ('Ostend Seafood Traders','BE','Ostend','8400','Vismijnstraat 4','c','food'),
   ('Brugge Hospitality Group','BE','Bruges','8000','Vlamingstraat 38','c','hospitality'),
   ('Van Damme Elektro','BE','Kortrijk','8500','Kortrijksestraat 9','c','construction'),
   ('Janssens Medical','BE','Leuven','3001','Interleuvenlaan 15','c','health'),
   ('Limburg Plastics','BE','Genk','3600','Henry Fordlaan 6','cs','manufacturing'),
   ('Wouters Engineering','BE','Antwerp','2600','Uitbreidingstraat 84','c','services'),
   ('Charleroi Métal','BE','Charleroi','6000','Rue de la Providence 120','c','manufacturing'),
   ('Dubois Architecture','BE','Brussels','1180','Chaussée de Waterloo 1151','c','services'),
   ('Studio Hermans','BE','Ghent','9000','Vrijdagmarkt 25','c','media'),
   ('Lambrechts Transport','BE','Aalst','9300','Erembodegemstraat 3','c','logistics'),
   ('Desmet Installaties','BE','Kortrijk','8500','Pottelberg 2','c','construction'),
   ('Flanders Fresh Foods','BE','Sint-Niklaas','9100','Industriepark West 54','c','food'),
   ('Mons Digital Agency','BE','Mons','7000','Rue de Nimy 52','c','media'),
   ('Claes Facility Services','BE','Mechelen','2800','Zemstbaan 8','c','services'),
   ('De Smedt Accountants','BE','Antwerp','2000','Frankrijklei 115','c','finance'),
   ('Hasselt Fashion Outlet','BE','Hasselt','3500','Grote Markt 1','c','retail'),
   ('Willems Garden Center','BE','Lier','2500','Mechelsesteenweg 341','c','retail'),
   ('Kortrijk Textiles','BE','Kortrijk','8500','Ringlaan 45','cs','manufacturing'),
   ('Leroy Cuisines','BE','Wavre','1300','Avenue Lavoisier 6','c','retail'),
   ('Aalst Packaging','BE','Aalst','9300','Wijngaardveld 33','s','manufacturing'),
   ('Martens Optiek','BE','Leuven','3000','Bondgenotenlaan 74','c','health'),
   ('Tournai Céramique','BE','Tournai','7500','Rue Royale 41','c','manufacturing'),
   ('Goossens IT Services','BE','Mechelen','2800','Generaal De Wittelaan 11','c','it'),
   ('Verviers Laine','BE','Verviers','4800','Rue de la Chapelle 29','c','manufacturing'),
   ('Waterloo Events','BE','Waterloo','1410','Chaussée de Bruxelles 213','c','hospitality'),
   ('Dendermonde Hout','BE','Dendermonde','9200','Hoogveld 50','cs','construction'),
   ('Arlon Forest Products','BE','Arlon','6700','Rue de Bastogne 88','c','agriculture'),
   ('Coppens Dental','BE','Ghent','9000','Coupure Rechts 296','c','health'),
   ('Roeselare Agri Tech','BE','Roeselare','8800','Kwadestraat 151','c','agriculture'),
   ('Boulangeries Moreau','FR','Lille','59000','12 Rue Nationale','c','food'),
   ('Lyon Robotique','FR','Lyon','69007','45 Avenue Tony Garnier','cs','manufacturing'),
   ('Garnier Distribution','FR','Villeurbanne','69100','8 Rue Léon Blum','c','logistics'),
   ('Atelier Fournier','FR','Paris','75011','63 Rue de la Roquette','c','media'),
   ('Bordeaux Vins & Négoce','FR','Bordeaux','33000','22 Quai des Chartrons','c','food'),
   ('Lefèvre Mobilier','FR','Nantes','44300','5 Rue de la Garde','s','manufacturing'),
   ('Nantes Marine Équipement','FR','Saint-Nazaire','44600','14 Boulevard des Apprentis','c','manufacturing'),
   ('Toulouse Aéro Composants','FR','Blagnac','31700','3 Rue Marcel Dassault','c','manufacturing'),
   ('Marseille Import Export','FR','Marseille','13002','40 Quai du Lazaret','c','logistics'),
   ('Lille Textile Industries','FR','Roubaix','59100','18 Rue de l''Épeule','c','manufacturing'),
   ('Rousseau Pharma','FR','Paris','75015','128 Rue de la Convention','c','health'),
   ('Cidrerie de Bretagne','FR','Rennes','35000','7 Rue de Saint-Malo','c','food'),
   ('Strasbourg Brasseurs Réunis','FR','Strasbourg','67000','2 Rue du Dôme','c','food'),
   ('Girard Électricité','FR','Grenoble','38000','31 Cours Berriat','c','construction'),
   ('Montpellier Santé Services','FR','Montpellier','34000','9 Rue de la Loge','c','health'),
   ('Chevalier Conseil','FR','Paris','75008','54 Rue du Faubourg Saint-Honoré','c','services'),
   ('Normandie Laitière','FR','Caen','14000','11 Rue Saint-Jean','c','food'),
   ('Grenoble Alpine Outdoor','FR','Grenoble','38000','17 Avenue Alsace-Lorraine','c','retail'),
   ('Lambert & Associés','FR','Lyon','69003','90 Rue Garibaldi','c','finance'),
   ('Rennes Numérique','FR','Rennes','35000','16 Rue Le Bastard','c','it'),
   ('Dijon Moutarde Fine','FR','Dijon','21000','4 Rue de la Liberté','c','food'),
   ('Reims Champagne Logistique','FR','Reims','51100','25 Boulevard Lundy','c','logistics'),
   ('Nice Riviera Hôtels','FR','Nice','06000','37 Promenade des Anglais','c','hospitality'),
   ('Perrin Bâtiment','FR','Clermont-Ferrand','63000','10 Rue Blatin','c','construction'),
   ('Clermont Pneus Services','FR','Clermont-Ferrand','63100','61 Avenue de la Margeride','c','manufacturing'),
   ('Thames Valley Instruments','GB','Reading','RG1 1AX','21 Kings Road','c','manufacturing'),
   ('Pennine Outdoor Gear','GB','Leeds','LS1 4DY','8 Briggate','c','retail'),
   ('Hargreaves & Sons Ltd','GB','Manchester','M1 1AD','42 Deansgate','c','construction'),
   ('Brighton Coffee Roasters','GB','Brighton','BN1 1UB','15 North Street','cs','food'),
   ('Clyde Marine Engineering','GB','Glasgow','G2 8AZ','120 Bothwell Street','c','manufacturing'),
   ('Oxford Scholarly Supplies','GB','Oxford','OX1 3BQ','6 Turl Street','c','retail'),
   ('Yorkshire Tea Rooms Ltd','GB','York','YO1 8RS','27 Stonegate','c','hospitality'),
   ('Cotswold Furniture Makers','GB','Cheltenham','GL50 1QA','9 Montpellier Walk','s','manufacturing'),
   ('Manchester Data Systems','GB','Manchester','M2 3WQ','1 Spinningfields Square','c','it'),
   ('Bristol Aerospace Components','GB','Bristol','BS34 7QW','Aztec West 600','c','manufacturing'),
   ('Kent Orchard Growers','GB','Maidstone','ME14 1XQ','33 Week Street','c','agriculture'),
   ('Whitfield Consulting','GB','London','EC2V 7HH','25 Gresham Street','c','services'),
   ('Edinburgh Fintech Partners','GB','Edinburgh','EH2 2AD','50 George Street','c','finance'),
   ('Cardiff Print Works','GB','Cardiff','CF10 1BH','19 St Mary Street','c','media'),
   ('Liverpool Freight Forwarders','GB','Liverpool','L3 1BP','2 Brunswick Street','c','logistics'),
   ('Ashworth Building Supplies','GB','Preston','PR1 2HE','71 Fishergate','c','construction'),
   ('Norfolk Agri Machinery','GB','Norwich','NR2 1DA','14 Prince of Wales Road','c','agriculture'),
   ('Camden Design Studio','GB','London','NW1 8NH','88 Camden High Street','c','media'),
   ('Birmingham Metalcraft','GB','Birmingham','B18 6NF','40 Vyse Street','c','manufacturing'),
   ('Sheffield Cutlery Co','GB','Sheffield','S1 2HE','5 Arundel Gate','c','manufacturing'),
   ('Müller Maschinenbau GmbH','DE','Stuttgart','70173','Königstraße 28','c','manufacturing'),
   ('Schmidt Logistik AG','DE','Hamburg','20457','Am Sandtorkai 41','c','logistics'),
   ('Bayerische Holzwerke','DE','Rosenheim','83022','Münchener Straße 17','c','construction'),
   ('Hamburger Kaffeekontor','DE','Hamburg','20095','Mönckebergstraße 7','s','food'),
   ('Berliner Softwarehaus','DE','Berlin','10115','Invalidenstraße 117','c','it'),
   ('Kölner Druckerei','DE','Köln','50667','Hohe Straße 52','c','media'),
   ('Frankfurt Finanzberatung','DE','Frankfurt am Main','60311','Neue Mainzer Straße 66','c','finance'),
   ('Stuttgart Präzisionstechnik','DE','Esslingen','73728','Fabrikstraße 12','c','manufacturing'),
   ('Dresdner Glaswerk','DE','Dresden','01067','Ostra-Allee 9','c','manufacturing'),
   ('Fischer Elektronik','DE','Nürnberg','90402','Karolinenstraße 45','s','it'),
   ('Weber Bürobedarf','DE','Düsseldorf','40213','Königsallee 92','s','retail'),
   ('Becker Medizintechnik','DE','Aachen','52062','Theaterstraße 24','c','health'),
   ('Hoffmann Verpackung','DE','Bielefeld','33602','Niederwall 23','s','manufacturing'),
   ('Schulz Gartenbau','DE','Hannover','30159','Georgstraße 36','c','agriculture'),
   ('Wagner Antriebstechnik','DE','Mannheim','68161','Planken O7 14','c','manufacturing'),
   ('Van der Berg Logistiek','NL','Rotterdam','3011 AD','Blaak 34','c','logistics'),
   ('Rotterdam Haven Diensten','NL','Rotterdam','3089 JH','Waalhaven Zuidzijde 21','c','logistics'),
   ('Amsterdam Design Collective','NL','Amsterdam','1016 GV','Herengracht 182','c','media'),
   ('Utrecht Fietsen','NL','Utrecht','3511 LJ','Oudegracht 99','c','retail'),
   ('De Vries Bouwmaterialen','NL','Zwolle','8011 NH','Melkmarkt 15','c','construction'),
   ('Eindhoven Tech Solutions','NL','Eindhoven','5611 AZ','Kennedyplein 10','cs','it'),
   ('Groningen Agro','NL','Groningen','9711 LV','Vismarkt 22','c','agriculture'),
   ('Bakker Kantoormeubelen','NL','Utrecht','3542 AB','Atoomweg 50','s','manufacturing'),
   ('Delft Blauw Ceramics','NL','Delft','2611 GN','Markt 45','c','retail'),
   ('Haarlem Bloemen Export','NL','Aalsmeer','1431 GB','Legmeerdijk 313','c','agriculture'),
   ('Luxembourg Fund Services','LU','Luxembourg','L-1855','Avenue J.F. Kennedy 35','c','finance'),
   ('Moselle Wines SARL','LU','Remich','L-5533','Route du Vin 12','c','food'),
   ('Esch Steel Trading','LU','Esch-sur-Alzette','L-4170','Boulevard J.F. Kennedy 44','c','manufacturing'),
   ('Kirchberg IT Consulting','LU','Luxembourg','L-2557','Rue Edward Steichen 7','c','it'),
   ('Ardennes Hospitality','LU','Clervaux','L-9710','Grand-Rue 19','c','hospitality')) o(name, cc, city, zip, street, role, industry)
$$;

create function demo.default_products() returns table (sku text, name text, cat text, kind text, storable boolean, unit text, price numeric, cost numeric,
                                                       weight numeric, attrs jsonb, descr text, warranty int, eco boolean) language sql immutable as $$
  select * from (values
   ('FUR-CHR-ERG','ErgoFlex Office Chair','Office Furniture','goods',true,'Unit',389,214,17.5,'{"Colour":{"Black":0,"Grey":0,"Blue":15}}'::jsonb,'Synchronous mechanism, adjustable lumbar support, 4D armrests.',5,true),
   ('FUR-DSK-SIT','SitStand Electric Desk','Office Furniture','goods',true,'Unit',749,402,38,'{"Desk Size":{"140 x 80 cm":0,"160 x 80 cm":60,"180 x 90 cm":120}}','Dual-motor height-adjustable desk, 65–130 cm, memory presets.',5,true),
   ('FUR-SOF-3S','Lounge Sofa 3-Seater','Office Furniture','goods',true,'Unit',1290,705,62,'{"Colour":{"Grey":0,"Blue":0}}','Modular lounge sofa in recycled wool fabric.',3,true),
   ('FUR-ACP-120','Acoustic Wall Panel 120 x 60','Office Furniture','goods',true,'Unit',149,71,4.2,'{"Colour":{"Black":0,"Grey":0,"Blue":0}}','PET felt panel, class A sound absorption.',2,true),
   ('FUR-TBL-MTG','Meeting Table Oval 240 cm','Office Furniture','goods',true,'Unit',1150,610,85,null,'Oak veneer top, cable tray, seats 8–10.',5,false),
   ('FUR-CAB-3D','Filing Cabinet 3-Drawer','Office Furniture','goods',true,'Unit',329,168,41,null,'Lockable steel cabinet, A4 hanging files.',3,false),
   ('FUR-SHF-OAK','Bookshelf Oak 5 Shelves','Office Furniture','goods',true,'Unit',279,139,36,null,null,2,true),
   ('FUR-ARM-DUO','Dual Monitor Arm','Office Furniture','goods',true,'Unit',139,62,5.1,null,'Gas-spring arm for two screens up to 32".',3,false),
   ('FUR-FTR-ERG','Ergonomic Footrest','Office Furniture','goods',true,'Unit',49,19,2.3,null,null,1,false),
   ('FUR-WBD-180','Whiteboard 180 x 120','Office Furniture','goods',true,'Unit',219,96,14,null,'Magnetic enamel steel whiteboard.',10,false),
   ('FUR-LCK-6D','Locker Unit 6 Doors','Office Furniture','goods',true,'Unit',589,312,58,null,'Steel lockers with code locks for hot-desking.',5,false),
   ('FUR-RCP-DSK','Reception Desk Curve','Office Furniture','goods',true,'Unit',2390,1340,140,null,null,5,false),
   ('IT-MON-27K','27" 4K USB-C Monitor','IT & Electronics','goods',true,'Unit',429,301,6.4,null,'IPS panel, 90 W power delivery, height-adjustable stand.',3,false),
   ('IT-DCK-USBC','USB-C Docking Station','IT & Electronics','goods',true,'Unit',219,138,0.6,null,'Dual 4K, Gigabit Ethernet, 100 W pass-through.',2,false),
   ('IT-KBM-WRL','Wireless Keyboard & Mouse Set','IT & Electronics','goods',true,'Unit',79,41,0.9,'{"Keyboard Layout":{"AZERTY (BE)":0,"AZERTY (FR)":0,"QWERTY (UK)":0,"QWERTZ (DE)":0}}',null,2,false),
   ('IT-LAP-14B','ProBook 14 Business Laptop','IT & Electronics','goods',true,'Unit',1249,948,1.4,'{"Memory":{"16 GB":0,"32 GB":180}}','14" business laptop, 512 GB SSD, 3-year next-business-day support.',3,false),
   ('IT-HDS-ANC','Noise-Cancelling Headset','IT & Electronics','goods',true,'Unit',189,104,0.3,null,'Teams/Zoom certified, USB-C dongle.',2,false),
   ('IT-CAM-CNF','Conference Camera 4K','IT & Electronics','goods',true,'Unit',899,566,1.1,null,'120° field of view, auto-framing, beam-forming microphones.',2,false),
   ('IT-WAP-6E','Wi-Fi 6E Access Point','IT & Electronics','goods',true,'Unit',349,214,0.8,null,null,5,false),
   ('IT-SWT-24P','Network Switch 24-Port PoE','IT & Electronics','goods',true,'Unit',689,447,3.9,null,null,5,false),
   ('IT-LBL-PRT','Label Printer','IT & Electronics','goods',true,'Unit',159,88,1.2,null,null,1,false),
   ('IT-WEB-HD','Webcam Full HD','IT & Electronics','goods',true,'Unit',89,44,0.2,null,null,2,false),
   ('PAN-ESP-PRO','Espresso Machine Pro','Coffee & Pantry','goods',true,'Unit',1890,1120,22,null,'Bean-to-cup machine for 50+ cups a day, milk system.',2,false),
   ('PAN-COF-ARA','Coffee Beans Arabica 1 kg','Coffee & Pantry','goods',true,'Unit',24.5,13.8,1,null,'Single-origin Brazil, medium roast, Fairtrade.',null,true),
   ('PAN-TEA-ASS','Organic Tea Assortment (100 bags)','Coffee & Pantry','goods',true,'Unit',18.9,9.1,0.4,null,null,null,true),
   ('PAN-OAT-12','Oat Drink Barista (case of 12 L)','Coffee & Pantry','goods',true,'Unit',29.9,17.4,12.5,null,null,null,true),
   ('PAN-CUP-1K','Paper Cups 250 ml (box of 1,000)','Coffee & Pantry','goods',false,'Unit',64,31,6,null,'Compostable, plastic-free lining.',null,true),
   ('PAN-WTR-CLR','Water Cooler Mains-Fed','Coffee & Pantry','goods',true,'Unit',749,421,19,null,'Chilled and sparkling, UV-C sterilisation.',2,false),
   ('PAN-BSC-ASS','Biscuit Assortment (box of 200)','Coffee & Pantry','goods',false,'Unit',39,19.5,2.8,null,null,null,false),
   ('SUP-PAP-A4','A4 Copy Paper 80 g (box of 5 reams)','Office Supplies','goods',true,'Unit',27.5,15.2,12.5,null,'FSC-certified, 2,500 sheets.',null,true),
   ('SUP-NTB-A5','Notebook A5 Dotted','Office Supplies','goods',true,'Unit',6.9,2.4,0.3,null,null,null,true),
   ('SUP-PEN-50','Ballpoint Pens Blue (box of 50)','Office Supplies','goods',true,'Unit',14.5,6.2,0.6,null,null,null,false),
   ('SUP-ORG-DSK','Desk Organiser Bamboo','Office Supplies','goods',true,'Unit',24,10.5,0.8,null,null,null,true),
   ('SUP-STP-PRO','Stapler Heavy Duty','Office Supplies','goods',true,'Unit',32,14,0.9,null,null,2,false),
   ('SRV-INS-HR','Installation Technician (hour)','Services','service',false,'Hour',75,0,null,null,'On-site assembly and installation by a certified technician.',null,null),
   ('SRV-CNS-DAY','Workplace Consulting (day)','Services','service',false,'Day',950,0,null,null,'Space planning and hybrid-work consulting, per consultant day.',null,null),
   ('SRV-DLV-ASM','Delivery & Assembly','Services','service',false,'Unit',145,0,null,null,'Delivery to the floor, assembly and packaging removal.',null,null),
   ('SRV-MNT-YR','Annual Maintenance Contract','Services','service',false,'Unit',1200,0,null,null,'Preventive maintenance of coffee and AV equipment, 2 visits a year.',null,null),
   ('SRV-ITS-HR','IT Setup Service (hour)','Services','service',false,'Hour',95,0,null,null,'Imaging, enrolment and desk setup of IT equipment.',null,null),
   ('SRV-ERG-AUD','Ergonomic Workstation Audit','Services','service',false,'Unit',180,0,null,null,'Per workstation, with report.',null,null)
  ) p(sku, name, cat, kind, storable, unit, price, cost, weight, attrs, descr, warranty, eco)
$$;

-- login = the demo user this employee is (NULL for staff without a sign-in); cc = company country the person works in
create function demo.default_employees() returns table (name text, login text, cc text, dept text, job text, mgr text, wage numeric, started date, hourly numeric,
                                                        email text, phone text, size text, remote int) language sql immutable as $$
  select * from (values
   ('Olivia Peeters','admin','BE','Management','Managing Director',null,9800::numeric,'2015-09-01'::date,95::numeric,'olivia.peeters','+32 2 675 40 01','M',1),
   ('Maria Janssens','maria','BE','Sales','Head of Sales','Olivia Peeters',6400,'2017-02-01',70,'maria.janssens','+32 2 675 40 20','S',2),
   ('Sam Claes','sam','BE','Sales','Account Executive','Maria Janssens',4130,'2021-03-01',48,'sam.claes','+32 2 675 40 21','L',2),
   ('Sue Vermeulen','sue','BE','Sales','Account Executive','Maria Janssens',4250,'2020-06-15',48,'sue.vermeulen','+32 2 675 40 22','S',2),
   ('Jules Desmet',null,'BE','Sales','Customer Service Representative','Maria Janssens',3050,'2023-01-09',35,'jules.desmet','+32 2 675 40 25','XL',1),
   ('Alex Dubois','alex','BE','Finance','Accountant','Elise Lambert',4300,'2019-04-01',50,'alex.dubois','+32 2 675 40 30','M',2),
   ('Elise Lambert',null,'BE','Finance','Finance Controller','Olivia Peeters',5600,'2016-10-03',62,'elise.lambert','+32 2 675 40 31','S',1),
   ('Hana Wouters','hana','BE','Human Resources','HR Officer','Olivia Peeters',3950,'2022-05-02',45,'hana.wouters','+32 2 675 40 40','M',2),
   ('Will De Backer','will','BE','Operations','Warehouse Lead','Olivia Peeters',3600,'2018-08-20',40,'will.debacker','+32 3 541 22 10','XL',0),
   ('Lucas Maes',null,'BE','Operations','Warehouse Operator','Will De Backer',2850,'2022-11-07',32,'lucas.maes','+32 3 541 22 11','L',0),
   ('Emma Willems',null,'BE','Operations','Purchasing Officer','Will De Backer',3700,'2021-09-13',42,'emma.willems','+32 3 541 22 12','S',1),
   ('Noah Jacobs',null,'BE','Professional Services','Installation Technician','Louise Mertens',3150,'2020-02-17',38,'noah.jacobs','+32 2 675 40 51','L',0),
   ('Arthur Goossens',null,'BE','Professional Services','Installation Technician','Louise Mertens',3050,'2023-04-03',38,'arthur.goossens','+32 2 675 40 52','M',0),
   ('Louise Mertens',null,'BE','Professional Services','Workplace Consultant','Olivia Peeters',4900,'2018-01-08',65,'louise.mertens','+32 2 675 40 50','S',2),
   ('Victor Renard',null,'BE','Professional Services','IT Deployment Specialist','Louise Mertens',3800,'2024-03-04',46,'victor.renard','+32 2 675 40 53','M',1),
   ('Camille Laurent',null,'FR','Ventes France','Directrice France',null,5900,'2019-09-02',66,'camille.laurent','+33 4 72 10 45 01','S',2),
   ('Hugo Bernard',null,'FR','Ventes France','Commercial','Camille Laurent',3600,'2022-01-17',42,'hugo.bernard','+33 4 72 10 45 02','L',1),
   ('Chloé Petit',null,'FR','Ventes France','Assistante administrative','Camille Laurent',2450,'2024-06-03',28,'chloe.petit','+33 4 72 10 45 03','S',1),
   ('Oliver Hughes',null,'GB','UK Sales & Operations','UK Country Manager',null,5300,'2020-11-02',58,'oliver.hughes','+44 121 496 0751','L',2),
   ('Amelia Clarke',null,'GB','UK Sales & Operations','Account Executive','Oliver Hughes',3400,'2023-02-13',40,'amelia.clarke','+44 121 496 0752','M',2),
   ('Harry Patel',null,'GB','UK Sales & Operations','Warehouse Operator','Oliver Hughes',2250,'2024-09-09',26,'harry.patel','+44 121 496 0753','XL',0)
  ) e(name, login, cc, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
$$;

-- the nine standard demo logins and the modules that make each one relevant (admin and the agent always exist)
create function demo.default_users() returns table (login text, name text, email text, phone text, job text, kind text, tz text, roles text[], relevant text[]) language sql immutable as $$
  select * from (values
   ('admin', 'Olivia Peeters', 'olivia.peeters', '+32 2 675 40 01', 'Managing Director',    'internal', 'Europe/Brussels', array['admin'],                     '{}'::text[]),
   ('maria', 'Maria Janssens', 'maria.janssens', '+32 2 675 40 20', 'Head of Sales',        'internal', 'Europe/Brussels', array['employee','sales_manager','pos_user'],  array['crm','sales','web','marketing','pos']),
   ('sam',   'Sam Claes',      'sam.claes',      '+32 2 675 40 21', 'Account Executive',    'internal', 'Europe/Brussels', array['employee','sales_user'],     array['crm','sales']),
   ('sue',   'Sue Vermeulen',  'sue.vermeulen',  '+32 2 675 40 22', 'Account Executive',    'internal', 'Europe/Brussels', array['employee','sales_user'],     array['crm','sales']),
   ('alex',  'Alex Dubois',    'alex.dubois',    '+32 2 675 40 30', 'Accountant',           'internal', 'Europe/Brussels', array['employee','accountant'],     array['accounting','sales','purchasing','pos']),
   ('hana',  'Hana Wouters',   'hana.wouters',   '+32 2 675 40 40', 'HR Officer',           'internal', 'Europe/Brussels', array['employee','hr_officer'],     array['people','hr_ops']),
   ('will',  'Will De Backer', 'will.debacker',  '+32 3 541 22 10', 'Warehouse Lead',       'internal', 'Europe/Brussels', array['employee','inventory_user','mfg_user'], array['inventory','purchasing','mfg']),
   ('robo',  'Robo Assistant', 'robo',           null,              'AI agent (read-only)', 'agent',    'UTC',             array['agent_readonly'],            '{}'::text[]),
   ('globex','(first customer contact)', null,   null,              null,                   'portal',   'Europe/Brussels', array['portal'],                    array['sales','project','web'])
  ) u(login, name, email, phone, job, kind, tz, roles, relevant)
$$;

-- ---------------------------------------------------------------------
-- contacts: customers and suppliers with their contact persons, tags,
-- custom fields, payment terms. Shared mode reuses parties by name.
-- ---------------------------------------------------------------------
create function demo.seed_contacts(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  r record; p bigint; n int; k int; fn text; ln text; v_vat text; v_dom text; v_country bigint; v_owner bigint; v_extra jsonb; v_cc text;
  v_shared boolean := demo.shared(p_blueprint); v_home text := demo.company_cc(p_company);
  jobs text[] := array['Purchasing Manager','Office Manager','Facility Manager','Managing Director','IT Manager','Procurement Officer',
                       'Operations Director','Finance Director','Head of Workplace','Executive Assistant','Accounts Payable Clerk','HR Manager'];
  reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.user_by_role(p_company, 'sales_manager');
  v_new int := 0; v_reused int := 0; v_contacts int := 0; v_idx int := 0; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
  t_imm bigint; t_15 bigint; t_30 bigint; t_45 bigint; t_adv bigint; v_first_new bigint[] := '{}';
begin
  perform demo.lookup('party.industry', x.code, x.name, x.seq) from (values
   ('manufacturing','Manufacturing',10), ('logistics','Transport & Logistics',20), ('hospitality','Hospitality',30), ('retail','Retail',40), ('food','Food & Beverage',50),
   ('it','IT & Software',60), ('construction','Construction',70), ('health','Healthcare',80), ('finance','Finance & Insurance',90), ('services','Professional Services',100),
   ('agriculture','Agriculture',110), ('media','Media & Design',120)) x(code, name, seq);
  t_imm := demo.payment_term('Immediate Payment', 'Payable on receipt.', '[{"amount":100,"days":0}]');
  t_15  := demo.payment_term('15 Days', 'Payable within 15 days.', '[{"amount":100,"days":15}]');
  t_30  := demo.payment_term('30 Days', 'Payable within 30 days.', '[{"amount":100,"days":30}]');
  t_45  := demo.payment_term('45 Days End of Month', 'Payable 45 days end of month.', '[{"amount":100,"days":45,"eom":true}]');
  t_adv := demo.payment_term('30% Advance, Balance 60 Days', '30% on order, balance within 60 days.', '[{"amount":30,"days":0},{"amount":70,"days":60}]');
  perform demo.tag('core.party', x.name, x.color) from (values ('Key account',1), ('Reseller',2), ('Public sector',3), ('Late payer',4),
                                                                ('Sustainability programme',5), ('Prospect',6), ('Preferred supplier',7)) x(name, color);
  perform demo.custom_field('core.party','linkedin_url','LinkedIn','text',null,'Public LinkedIn page or profile.');
  perform demo.custom_field('core.party','customer_tier','Customer tier','select','["bronze","silver","gold"]','Commercial tier driving discounts and service levels.');
  perform demo.custom_field('core.party','onboarded_on','Onboarded on','date',null,'Date the account was opened.');

  -- the organisations: blueprint customers/suppliers, else the Northwind list
  drop table if exists demo_org;
  create temp table demo_org (idx serial primary key, name text, cc text, city text, zip text, street text, role text, industry text, party_id bigint, is_new boolean) on commit drop;
  if p_blueprint ? 'customers' then
    insert into demo_org (name, cc, city, zip, street, role, industry)
    select c ->> 'name', coalesce(c ->> 'country', v_home), coalesce(c ->> 'city', a.city), a.zip, a.street, 'c',
           coalesce(c ->> 'industry', demo.pick(array['manufacturing','logistics','retail','services','it','construction','health','hospitality']))
      from jsonb_array_elements(p_blueprint -> 'customers') with ordinality c(c, ord) cross join lateral demo.address(coalesce(c ->> 'country', v_home)) a;
    if p_blueprint ? 'suppliers' then
      insert into demo_org (name, cc, city, zip, street, role, industry)
      select s ->> 'name', coalesce(s ->> 'country', v_home), a.city, a.zip, a.street, 's', 'manufacturing'
        from jsonb_array_elements(p_blueprint -> 'suppliers') s cross join lateral demo.address(coalesce(s ->> 'country', v_home)) a;
    else
      insert into demo_org (name, cc, city, zip, street, role, industry) select name, cc, city, zip, street, 's', industry from demo.default_orgs() where role = 's';
    end if;
  else
    insert into demo_org (name, cc, city, zip, street, role, industry) select * from demo.default_orgs();
  end if;

  for r in select * from demo_org order by idx loop
    v_idx := v_idx + 1;
    p := null;
    if v_shared then
      select id into p from core.party where name = r.name and kind = 'company' and parent_id is null and company_id is null order by id limit 1;
    end if;
    if p is not null then
      update demo_org set party_id = p, is_new = false where idx = r.idx;
      update core.party set is_customer = is_customer or r.role like '%c%', is_supplier = is_supplier or r.role like '%s%' where id = p;
      v_reused := v_reused + 1;
      continue;
    end if;
    v_country := (select id from core.country where code = r.cc);
    v_dom := demo.slug(r.name) || '.example';
    v_vat := case when random() < 0.12 then null else demo.vat(r.cc, r.idx + (p_company * 7)::int) end;
    v_owner := case when r.role = 's' then null
                    when r.cc <> v_home then case when random() < 0.6 then mgr end
                    else (reps || reps || array[mgr, null::bigint])[demo.rint(1, cardinality(reps) * 2 + 2)] end;
    v_extra := '{}';
    if random() < 0.55 then v_extra := v_extra || jsonb_build_object('linkedin_url', 'https://www.linkedin.com/company/' || demo.slug(r.name)); end if;
    if r.role <> 's' and random() < 0.7 then v_extra := v_extra || jsonb_build_object('customer_tier', demo.pick(array['bronze','bronze','silver','silver','gold'])); end if;
    if random() < 0.5 then v_extra := v_extra || jsonb_build_object('onboarded_on', (current_date - demo.rint(400, 2400))::text); end if;
    if r.idx = 1 and r.role like '%c%' then v_extra := v_extra || jsonb_build_object('customer_tier', 'gold'); v_owner := mgr; end if;
    insert into core.party (kind, name, vat, email, phone, website, street, zip, city, country_id, industry, is_customer, is_supplier, owner_id, extra, company_id)
    values ('company', r.name, v_vat, 'info@' || v_dom, demo.phone(r.cc), 'https://www.' || v_dom, r.street, r.zip, r.city, v_country, r.industry,
            r.role like '%c%', r.role like '%s%', v_owner, v_extra, case when v_shared then null else p_company end)
    returning id into p;
    update demo_org set party_id = p, is_new = true where idx = r.idx;
    v_new := v_new + 1;
    -- the first customer is the key account with named contacts and a separate invoicing address
    if r.idx = 1 and r.role like '%c%' and not (p_blueprint ? 'customers') then
      insert into core.party (kind, parent_id, name, job_title, email, phone, street, zip, city, country_id, is_customer, extra, company_id) values
        ('person', p, 'Margaret Holt', 'Head of Procurement', 'margaret.holt@' || v_dom, '+32 2 640 18 21', r.street, r.zip, r.city, v_country, true,
         '{"linkedin_url": "https://www.linkedin.com/in/margaret-holt-procurement"}', case when v_shared then null else p_company end),
        ('person', p, 'Daniel Verstraeten', 'Facility Manager', 'daniel.verstraeten@' || v_dom, '+32 2 640 18 35', r.street, r.zip, r.city, v_country, true, '{}', case when v_shared then null else p_company end),
        ('person', p, 'Priya Raman', 'IT Operations Lead', 'priya.raman@' || v_dom, '+32 2 640 18 50', r.street, r.zip, r.city, v_country, true, '{}', case when v_shared then null else p_company end);
      insert into core.party (kind, parent_id, address_type, name, email, street, zip, city, country_id, company_id)
      values ('company', p, 'invoice', r.name || ' – Accounts Payable', 'ap@' || v_dom, r.street || ', box 4', r.zip, r.city, v_country, case when v_shared then null else p_company end);
      v_contacts := v_contacts + 3;
      continue;
    end if;
    n := case when random() < 0.35 then 1 when random() < 0.7 then 2 else 3 end;
    for k in 1..n loop
      fn := demo.pick(demo.first_names(r.cc)); ln := demo.pick(demo.last_names(r.cc));
      insert into core.party (kind, parent_id, name, job_title, email, phone, street, zip, city, country_id, is_customer, is_supplier, extra, company_id)
      values ('person', p, fn || ' ' || ln, demo.pick(jobs), demo.email_local(fn) || '.' || demo.email_local(ln) || '@' || v_dom,
              demo.phone(r.cc), r.street, r.zip, r.city, v_country, r.role like '%c%', r.role like '%s%',
              case when random() < 0.3 then jsonb_build_object('linkedin_url', 'https://www.linkedin.com/in/' || regexp_replace(demo.ascii(fn || '-' || ln), '[^a-z-]', '', 'g') || '-' || demo.rint(10, 99)) else '{}' end,
              case when v_shared then null else p_company end);
      v_contacts := v_contacts + 1;
    end loop;
    if r.role like '%c%' and random() < 0.08 then
      insert into core.party (kind, parent_id, address_type, name, email, street, zip, city, country_id, company_id)
      values ('company', p, 'invoice', r.name || ' – Accounts Payable', 'invoices@' || v_dom, r.street, r.zip, r.city, v_country, case when v_shared then null else p_company end);
    end if;
  end loop;

  -- per-company commercial terms for every organisation
  insert into accounting.party_terms (party_id, company_id, customer_payment_term_id, supplier_payment_term_id, invoice_send_method)
  select o.party_id, p_company,
         case when o.role like '%c%' then case when o.idx % 7 = 0 then t_45 when o.idx % 11 = 0 then t_15 else t_30 end end,
         case when o.role like '%s%' then t_30 end,
         case when o.cc = v_home and o.idx % 3 = 0 and v_home in ('BE','NL','LU') then 'peppol' else 'email' end
    from demo_org o on conflict (party_id, company_id) do nothing;

  -- tags, secondary addresses, a few accounts already in the trash (new parties only)
  insert into core.tagging (tag_id, entity, entity_id)
  select t.id, 'core.party', o.party_id from demo_org o join core.tag t on t.scope = 'core.party' and t.name = case
           when o.idx in (1, 3, 6, 91, 82, 60, 116, 11) then 'Key account'
           when o.idx in (9, 39, 48, 76, 101) then 'Reseller'
           when o.idx in (20, 59, 56) then 'Public sector'
           when o.idx in (14, 32, 54, 72) then 'Late payer'
           when o.role = 's' then 'Preferred supplier' end
   where o.is_new on conflict do nothing;
  insert into core.tagging (tag_id, entity, entity_id)
  select (select id from core.tag where scope = 'core.party' and name = 'Sustainability programme'), 'core.party', party_id from demo_org where is_new and idx % 9 = 4 on conflict do nothing;
  insert into core.tagging (tag_id, entity, entity_id)
  select (select id from core.tag where scope = 'core.party' and name = 'Prospect'), 'core.party', party_id from demo_org where is_new and idx % 13 = 6 and role <> 's' on conflict do nothing;
  update core.party p set additional_emails = array['accounts@' || split_part(p.email::text, '@', 2), 'facilities@' || split_part(p.email::text, '@', 2)]::citext[]
   where p.id in (select party_id from demo_org where is_new and idx % 6 = 1) and p.email is not null;
  update core.party p set additional_emails = array[regexp_replace(p.email::text, '@.*$', '') || '@gmail.example']::citext[]
   where p.kind = 'person' and p.parent_id in (select party_id from demo_org where is_new and idx % 10 = 3);
  update core.party p set additional_phones = array[case when p.country_id = (select id from core.country where code = 'GB') then '+44 7700 900' || lpad((p.id % 1000)::text, 3, '0')
                                                           else '+32 470 ' || lpad((p.id % 100)::text, 2, '0') || ' ' || lpad((p.id * 7 % 100)::text, 2, '0') || ' ' || lpad((p.id * 13 % 100)::text, 2, '0') end]
   where p.kind = 'person' and p.parent_id in (select party_id from demo_org where is_new) and p.id % 4 = 0;
  -- three customers that were closed last week: in the trash, restorable
  update core.party set deleted_at = now() - interval '3 days'
   where id in (select party_id from demo_org where is_new and role = 'c' and idx > 20 order by idx desc limit 3);

  drop table demo_org;
  return jsonb_build_object('parties', v_new, 'reused', v_reused, 'contacts', v_contacts, 'trashed', case when v_new > 0 then 3 else 0 end,
                            'payment_terms', (select count(*) from accounting.party_terms where company_id = p_company));
end $$;
comment on function demo.seed_contacts(bigint, jsonb) is 'Demo module: customers, suppliers, contact persons, tags, custom fields, payment terms.';

-- ---------------------------------------------------------------------
-- catalog: units, categories, attributes, products with variants, vendor
-- prices and a reseller price list. Shared mode reuses products by name.
-- ---------------------------------------------------------------------
create function demo.seed_catalog(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  r record; p bigint; avr record; vr record; n int; v_cat bigint; v_root bigint; v_shared boolean := demo.shared(p_blueprint);
  v_new int := 0; v_reused int := 0; v_variants int := 0; v_ccy bigint; v_pl bigint; v_eur bigint := (select id from core.currency where code = 'EUR');
  v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale'); v_cco bigint := case when demo.shared(p_blueprint) then null else p_company end;
begin
  insert into core.unit (name, reference_unit_id, factor) select x.name, null, 1 from unnest(array['Unit','Hour','kg','Litre']) x(name) where not exists (select 1 from core.unit u where u.name = x.name);
  insert into core.unit (name, reference_unit_id, factor)
  select x.name, demo.unit(x.ref), x.f from (values ('Dozen','Unit',12), ('Box of 10','Unit',10), ('Day','Hour',8)) x(name, ref, f) where not exists (select 1 from core.unit u where u.name = x.name);
  select id into v_root from catalog.category where name = 'All Products' and parent_id is null and company_id is not distinct from v_cco;
  if v_root is null then insert into catalog.category (name, costing_method, company_id) values ('All Products', 'average', v_cco) returning id into v_root; end if;
  insert into catalog.category (name, parent_id, costing_method, company_id)
  select x, v_root, 'average', v_cco from unnest(array['Office Furniture','IT & Electronics','Coffee & Pantry','Office Supplies','Services','Products']) x
   where not exists (select 1 from catalog.category c where c.name = x and c.parent_id = v_root);
  perform demo.custom_field('catalog.product','warranty_years','Warranty (years)','number',null,null);
  perform demo.custom_field('catalog.product','eco_label','Eco label','boolean',null,'Product carries an EU Ecolabel or equivalent.');
  insert into catalog.attribute (name, display, sequence, company_id) select x.name, x.display, x.seq, v_cco from (values ('Colour','color',1), ('Desk Size','pills',2), ('Keyboard Layout','select',3), ('Memory','radio',4)) x(name, display, seq)
   where not exists (select 1 from catalog.attribute a where a.name = x.name and a.company_id is not distinct from v_cco);
  insert into catalog.attribute_value (attribute_id, name, sequence, html_color)
  select a.id, v.name, v.seq, v.color from catalog.attribute a join (values
    ('Colour','Black',1,'#1f1f1f'), ('Colour','Grey',2,'#8a8d91'), ('Colour','Blue',3,'#2b5797'),
    ('Desk Size','140 x 80 cm',1,null), ('Desk Size','160 x 80 cm',2,null), ('Desk Size','180 x 90 cm',3,null),
    ('Keyboard Layout','AZERTY (BE)',1,null), ('Keyboard Layout','AZERTY (FR)',2,null), ('Keyboard Layout','QWERTY (UK)',3,null), ('Keyboard Layout','QWERTZ (DE)',4,null),
    ('Memory','16 GB',1,null), ('Memory','32 GB',2,null)) v(attr, name, seq, color) on v.attr = a.name
   where a.company_id is not distinct from v_cco and not exists (select 1 from catalog.attribute_value av where av.attribute_id = a.id and av.name = v.name);

  drop table if exists demo_product;
  create temp table demo_product (sku text primary key, name text, cat text, kind text, storable boolean, unit text, price numeric, cost numeric,
                                  weight numeric, attrs jsonb, descr text, warranty int, eco boolean, product_id bigint, is_new boolean) on commit drop;
  if p_blueprint ? 'products' then
    insert into demo_product (sku, name, cat, kind, storable, unit, price, cost, weight, attrs, descr, warranty, eco)
    select upper(left(regexp_replace(demo.ascii(x ->> 'name'), '[^a-z0-9]', '', 'g'), 8)) || '-' || lpad(ord::text, 2, '0'), x ->> 'name',
           case when coalesce(x ->> 'kind', 'goods') = 'service' then 'Services' else 'Products' end, coalesce(x ->> 'kind', 'goods'),
           coalesce(x ->> 'kind', 'goods') = 'goods', coalesce(x ->> 'unit', case when coalesce(x ->> 'kind', 'goods') = 'service' then 'Hour' else 'Unit' end),
           coalesce((x ->> 'price')::numeric, 100), coalesce((x ->> 'cost')::numeric, case when coalesce(x ->> 'kind', 'goods') = 'service' then 0 else round(coalesce((x ->> 'price')::numeric, 100) * 0.55, 2) end),
           case when coalesce(x ->> 'kind', 'goods') = 'goods' then round((random() * 20 + 0.5)::numeric, 1) end, null, x ->> 'description', null, null
      from jsonb_array_elements(p_blueprint -> 'products') with ordinality x(x, ord);
  else
    insert into demo_product (sku, name, cat, kind, storable, unit, price, cost, weight, attrs, descr, warranty, eco) select * from demo.default_products();
  end if;

  for r in select * from demo_product order by sku loop
    p := null;
    if v_shared then select id into p from catalog.product where name = r.name and company_id is null and deleted_at is null order by id limit 1; end if;
    if p is not null then update demo_product set product_id = p, is_new = false where sku = r.sku; v_reused := v_reused + 1; continue; end if;
    insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, weight, can_sell, can_purchase,
                                 invoicing_basis, is_published, is_pos_available, extra, company_id)
    values (r.name, r.kind, r.storable, (select id from catalog.category where name = r.cat and company_id is not distinct from v_cco order by id limit 1), demo.unit(r.unit), r.price,
            r.descr, r.weight, true, r.kind = 'goods', 'order', r.kind = 'goods', r.cat in ('Coffee & Pantry', 'Office Supplies'),
            jsonb_strip_nulls(jsonb_build_object('warranty_years', r.warranty, 'eco_label', r.eco)), case when v_shared then null else p_company end)
    returning id into p;
    update demo_product set product_id = p, is_new = true where sku = r.sku;
    update catalog.variant set sku = r.sku, cost = r.cost, weight = r.weight where product_id = p;
    v_new := v_new + 1; v_variants := v_variants + 1;
    if r.attrs is not null then
      for avr in select av.id, x.extra from jsonb_each(r.attrs) at(attr, vals) cross join lateral jsonb_each_text(at.vals) x(val, extra)
                 join catalog.attribute att on att.name = at.attr and att.company_id is not distinct from v_cco join catalog.attribute_value av on av.attribute_id = att.id and av.name = x.val loop
        insert into catalog.product_option (product_id, attribute_value_id, extra_price) values (p, avr.id, avr.extra::numeric);
      end loop;
      n := catalog.generate_variants(p);
      for vr in select va.id, string_agg(upper(left(regexp_replace(av.name, '[^A-Za-z0-9]', '', 'g'), 3)), '-' order by av.attribute_id) as suffix
                 from catalog.variant va join catalog.variant_attribute_value vav on vav.variant_id = va.id join catalog.attribute_value av on av.id = vav.attribute_value_id
                where va.product_id = p and va.combination <> '' group by va.id loop
        update catalog.variant set sku = r.sku || '-' || vr.suffix, cost = r.cost, weight = r.weight where id = vr.id;
      end loop;
      v_variants := v_variants + n - 1;
    end if;
  end loop;
  update catalog.variant set barcode = demo.ean13(id)
   where barcode is null and active and sku is not null and product_id in (select product_id from demo_product where is_new and kind = 'goods');

  -- vendor prices: which supplier sells which category (new products only); custom catalogues spread suppliers round-robin
  if exists (select 1 from demo_product where is_new) then
    if p_blueprint ? 'products' or p_blueprint ? 'suppliers' then
      insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days, sequence, supplier_sku)
      select s.party_id, dp.product_id, round(dp.cost, 2), v_eur, 0, 5 + (s.idx % 3) * 4, 1, left(upper(demo.slug(s.name)), 3) || '-' || substr(md5(dp.sku), 1, 6)
        from (select *, row_number() over (order by sku) as rn from demo_product where is_new and kind = 'goods') dp
        join (select *, count(*) over () as cnt from demo.suppliers(p_company)) s on s.idx = 1 + (dp.rn % s.cnt);
    else
      insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days, sequence, supplier_sku)
      select o.party_id, dp.product_id, round(dp.cost * x.factor, 2), v_eur, 0, x.lead, x.seq, left(upper(demo.slug(o.name)), 3) || '-' || substr(md5(dp.sku), 1, 6)
        from demo_product dp
        join (values ('Office Furniture','Lefèvre Mobilier',1.00,14,1), ('Office Furniture','Bakker Kantoormeubelen',1.03,10,2), ('Office Furniture','Cotswold Furniture Makers',1.06,21,3),
                     ('IT & Electronics','Fischer Elektronik',1.00,5,1), ('IT & Electronics','Eindhoven Tech Solutions',1.02,4,2),
                     ('Coffee & Pantry','Hamburger Kaffeekontor',1.00,7,1), ('Coffee & Pantry','Brighton Coffee Roasters',1.08,10,2),
                     ('Office Supplies','Weber Bürobedarf',1.00,3,1), ('Office Supplies','Aalst Packaging',1.04,2,2)) x(cat, supplier, factor, lead, seq) on x.cat = dp.cat
        join demo.suppliers(p_company) o on o.name = x.supplier
       where dp.is_new and dp.kind = 'goods';
      insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days, sequence)
      select o.party_id, dp.product_id, round(dp.cost * 0.92, 2), v_eur, 20, 14, 1
        from demo_product dp join demo.suppliers(p_company) o on o.name = 'Lefèvre Mobilier' where dp.is_new and dp.cat = 'Office Furniture';
    end if;
  end if;

  -- a reseller price list in the company currency, applied to the resellers
  select currency_id into v_ccy from core.company where id = p_company;
  insert into catalog.price_list (name, currency_id, company_id, is_selectable_online) values ('Reseller prices', v_ccy, p_company, false) returning id into v_pl;
  insert into catalog.price_rule (price_list_id, min_qty, method, base, percent) values (v_pl, 0, 'discount', 'sales_price', 10);
  insert into catalog.price_rule (price_list_id, category_id, min_qty, method, base, percent)
  select v_pl, id, 10, 'discount', 'sales_price', 15 from catalog.category where name = 'Office Furniture' and company_id is not distinct from v_cco;
  update accounting.party_terms t set price_list_id = v_pl
   where t.company_id = p_company and t.party_id in (select entity_id from core.tagging g join core.tag tg on tg.id = g.tag_id where tg.scope = 'core.party' and tg.name = 'Reseller' and g.entity = 'core.party');

  select count(*) into n from catalog.supplier_price sp join demo_product dp on dp.product_id = sp.product_id where dp.is_new;
  drop table demo_product;
  return jsonb_build_object('products', v_new, 'reused', v_reused, 'variants', v_variants, 'supplier_prices', n, 'price_lists', 1);
end $$;
comment on function demo.seed_catalog(bigint, jsonb) is 'Demo module: units, categories, attributes, products and variants, vendor prices, a reseller price list.';

-- ---------------------------------------------------------------------
-- people: working schedule, public holidays, departments, jobs, employees
-- (linked to the demo users), contracts, skills, résumés, one departure.
-- ---------------------------------------------------------------------
create function demo.seed_people(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_cc text := demo.company_cc(p_company); v_tz text; v_cal bigint; r record; d bigint; e bigint; j bigint; c bigint; v_start date; v_year int := extract(year from current_date)::int;
  v_prefix text := demo.prefix(p_blueprint); v_admin_emp bigint; v_hana bigint := demo.user_by_role(p_company, 'hr_officer'); v_dom text; v_n int := 0;
  v_list_cc text; v_gone bigint;
begin
  v_tz := case v_cc when 'BE' then 'Europe/Brussels' when 'FR' then 'Europe/Paris' when 'GB' then 'Europe/London' when 'NL' then 'Europe/Amsterdam'
                    when 'DE' then 'Europe/Berlin' when 'LU' then 'Europe/Luxembourg' else 'UTC' end;
  select lower(split_part(p.email::text, '@', 2)) into v_dom from core.company co join core.party p on p.id = co.party_id where co.id = p_company;
  v_dom := coalesce(nullif(v_dom, ''), demo.slug((select name from core.company where id = p_company)) || '.example');
  -- working schedule
  insert into core.work_calendar (name, company_id, tz, hours_per_day)
  values (case v_cc when 'BE' then 'Standard 38 h/week' when 'FR' then 'Horaire 35 h' when 'GB' then 'Standard 37.5 h/week' else 'Standard 40 h/week' end, p_company, v_tz,
          case v_cc when 'BE' then 7.6 when 'FR' then 7 when 'GB' then 7.5 else 8 end) returning id into v_cal;
  insert into core.work_calendar_slot (calendar_id, weekday, from_time, to_time)
  select v_cal, wd, t.f, t.t from generate_series(1, 5) wd,
        (select * from (values ('BE', '08:30'::time, '12:30'::time), ('BE', '13:00', '16:36'), ('FR', '09:00', '12:30'), ('FR', '13:30', '17:00'),
                               ('GB', '09:00', '13:00'), ('GB', '13:30', '17:00'), ('*', '09:00', '13:00'), ('*', '14:00', '18:00')) s(cc, f, t)
          where s.cc = case when v_cc in ('BE','FR','GB') then v_cc else '*' end) t;
  insert into core.time_off (calendar_id, company_id, name, kind, period)
  select v_cal, p_company, h.name, 'public_holiday', tstzrange(h.d::timestamp at time zone v_tz, (h.d + 1)::timestamp at time zone v_tz)
    from (values ('New Year''s Day', make_date(v_year, 1, 1), '*'), ('Labour Day', make_date(v_year, 5, 1), 'BE FR NL DE LU'), ('Christmas Day', make_date(v_year, 12, 25), '*'),
                 ('National Day', make_date(v_year, 7, 21), 'BE'), ('Assumption', make_date(v_year, 8, 15), 'BE FR LU'), ('All Saints'' Day', make_date(v_year, 11, 1), 'BE FR LU'),
                 ('Armistice Day', make_date(v_year, 11, 11), 'BE FR'), ('Bastille Day', make_date(v_year, 7, 14), 'FR'), ('Boxing Day', make_date(v_year, 12, 26), 'GB'),
                 ('Summer Bank Holiday', make_date(v_year, 8, 31), 'GB'), ('King''s Day', make_date(v_year, 4, 27), 'NL'), ('German Unity Day', make_date(v_year, 10, 3), 'DE'),
                 ('National Day', make_date(v_year, 6, 23), 'LU')) h(name, d, ccs)
   where h.ccs = '*' or h.ccs ~ ('\m' || v_cc || '\M');
  perform demo.lookup('hr.departure_reason', 'resigned', 'Resigned', 10); perform demo.lookup('hr.departure_reason', 'retired', 'Retired', 20);
  perform demo.lookup('hr.departure_reason', 'fired', 'Dismissed', 30);
  perform demo.custom_field('hr.employee','tshirt_size','T-shirt size','select','["S","M","L","XL","XXL"]','For team events.');
  perform demo.custom_field('hr.employee','remote_days','Remote days per week','number',null,null);

  -- the staff list: blueprint employees, else the Northwind people of this country; plus this company's own sign-in users
  drop table if exists demo_emp;
  create temp table demo_emp (name text, login text, dept text, job text, mgr text, wage numeric, started date, hourly numeric, email text, phone text, size text, remote int, id bigint) on commit drop;
  if p_blueprint ? 'employees' then
    insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
    select x ->> 'name', null, coalesce(x ->> 'department', 'General'), coalesce(x ->> 'job', 'Staff'), null, coalesce((x ->> 'wage')::numeric, 3200 + demo.rint(0, 25) * 100),
           current_date - demo.rint(200, 2900), null, demo.email_local(x ->> 'name') || '@' || v_dom, demo.phone(v_cc), demo.pick(array['S','M','L','XL']), demo.rint(0, 3)
      from jsonb_array_elements(p_blueprint -> 'employees') x;
  else
    v_list_cc := case when exists (select 1 from demo.default_employees() where cc = v_cc) then v_cc else 'BE' end;
    insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
    select name, login, dept, job, mgr, wage, started, hourly, email || '@' || v_dom, phone, size, remote from demo.default_employees() where cc = v_list_cc;
  end if;
  -- sign-in users of this company who are not in the list yet (custom lists, or a country list without logins)
  insert into demo_emp (name, login, dept, job, mgr, wage, started, hourly, email, phone, size, remote)
  select p.name, regexp_replace(u.login::text, '^' || v_prefix, ''), case when 'admin' = any(du.roles) then 'Management' when 'sales_user' = any(du.roles) or 'sales_manager' = any(du.roles) then 'Sales'
             when 'accountant' = any(du.roles) then 'Finance' when 'hr_officer' = any(du.roles) then 'Human Resources' when 'inventory_user' = any(du.roles) then 'Operations' else 'General' end,
         coalesce(p.job_title, 'Staff'), null, case when 'admin' = any(du.roles) then 9800 else 4200 end, current_date - demo.rint(400, 2900), null, p.email, p.phone, demo.pick(array['S','M','L','XL']), demo.rint(0, 3)
    from core.app_user u join demo.users(p_company) du on du.user_id = u.id join core.party p on p.id = u.party_id
   where u.company_id = p_company and u.kind = 'internal'
     and not exists (select 1 from demo_emp x where x.login = regexp_replace(u.login::text, '^' || v_prefix, ''));
  update demo_emp set hourly = round(wage / 80, 0) where hourly is null;
  update demo_emp set mgr = (select name from demo_emp where login = 'admin') where mgr is null and login is distinct from 'admin';

  insert into hr.department (company_id, name, color)
  select p_company, x.dept, (row_number() over ())::int from (select distinct dept from demo_emp) x;
  for r in select * from demo_emp loop
    d := (select id from hr.department where name = r.dept and company_id = p_company);
    insert into hr.job (company_id, name, department_id) select p_company, r.job, d where not exists (select 1 from hr.job where name = r.job and company_id = p_company);
    j := (select id from hr.job where name = r.job and company_id = p_company);
    insert into hr.employee (company_id, name, user_id, department_id, job_id, job_title, work_email, work_phone, work_location, work_location_kind,
                             calendar_id, tz, hourly_cost, badge_code, extra)
    values (p_company, r.name, (select user_id from demo.users(p_company) where login = v_prefix || r.login and r.login is not null limit 1), d, j, r.job, r.email, r.phone,
            case when r.dept = 'Operations' then 'Warehouse' else 'Head office' end, case when r.remote >= 2 then 'home' else 'office' end,
            v_cal, v_tz, r.hourly, 'NW' || lpad((1000 + (select coalesce(max(id), 0) from hr.employee))::text, 5, '0'),
            jsonb_build_object('tshirt_size', r.size, 'remote_days', r.remote))
    returning id into e;
    update demo_emp set id = e where name = r.name and id is null;
    v_n := v_n + 1;
  end loop;
  update hr.employee em set manager_id = m.id, leave_approver_id = coalesce((select user_id from hr.employee where id = m.id), v_hana), expense_approver_id = coalesce((select user_id from hr.employee where id = m.id), v_hana)
    from demo_emp de join demo_emp m on m.name = de.mgr where em.id = de.id;
  update hr.department dp set manager_id = x.id from (
    select distinct on (e.dept) e.dept, e.id from demo_emp e order by e.dept, (e.mgr is null) desc, (e.login = 'admin') desc, e.wage desc) x where dp.name = x.dept and dp.company_id = p_company;

  -- contracts: one running version each; some people also have an expired earlier version (salary review)
  for r in select * from demo_emp loop
    -- an expired earlier version only makes sense for someone hired well before it ended (260 days ago)
    if (r.login in ('sam','sue','alex') or r.name in ('Lucas Maes','Noah Jacobs','Hugo Bernard','Amelia Clarke') or (r.login is null and p_blueprint ? 'employees' and random() < 0.3))
       and r.started < current_date - 300 then
      insert into hr.contract (company_id, employee_id, name, valid, kind, wage, wage_period, department_id, job_id, calendar_id, state)
      values (p_company, r.id, r.name || ' – ' || to_char(r.started, 'YYYY'), daterange(r.started, (current_date - 260)::date), 'permanent',
              round(r.wage / 1.06, 0), 'month', (select department_id from hr.employee where id = r.id), (select job_id from hr.employee where id = r.id), v_cal, 'expired');
      v_start := (current_date - 260)::date;
    else
      v_start := r.started;
    end if;
    insert into hr.contract (company_id, employee_id, name, valid, trial_ends_on, kind, wage, wage_period, department_id, job_id, calendar_id, state)
    values (p_company, r.id, r.name || ' – ' || to_char(v_start, 'YYYY-MM'), daterange(v_start, case when r.name = 'Chloé Petit' then (current_date + 200)::date end),
            case when v_start > current_date - 180 and v_start = r.started then (v_start + 180) end,
            case when r.name = 'Chloé Petit' then 'fixed_term' else 'permanent' end, r.wage, 'month',
            (select department_id from hr.employee where id = r.id), (select job_id from hr.employee where id = r.id), v_cal, 'running');
  end loop;

  -- skills and résumés
  insert into hr.skill_type (name) select x from unnest(array['Languages','Software','Trades']) x where not exists (select 1 from hr.skill_type where name = x);
  insert into hr.skill (type_id, name)
  select t.id, s.name from hr.skill_type t join (values ('Languages','Dutch'), ('Languages','French'), ('Languages','English'), ('Languages','German'),
       ('Software','Spreadsheets'), ('Software','ERP'), ('Software','CAD'), ('Software','SQL'), ('Trades','Forklift licence'), ('Trades','Electrical installation'), ('Trades','Ergonomics certification')) s(t, name) on s.t = t.name
   on conflict (type_id, name) do nothing;
  insert into hr.person_skill (employee_id, skill_id, progress)
  select e.id, s.id, (array[25, 50, 75, 100])[1 + (e.id + s.id) % 4] from demo_emp e cross join hr.skill s where (e.id * 7 + s.id * 3) % 4 = 0;
  insert into hr.resume_line (employee_id, kind, name, period, description)
  select e.id, x.kind, x.name, daterange((e.started - (x.years_before * 365))::date, (e.started - (x.years_before * 365) + 700)::date), x.descr
    from demo_emp e cross join (values ('experience', 'Previous position', 3, 'Similar role at a regional distributor.'), ('education', 'Bachelor degree', 7, 'Business or technical studies.')) x(kind, name, years_before, descr)
   where e.id % 3 = 0;
  -- a departure registered this quarter
  if not (p_blueprint ? 'employees') then
    insert into hr.employee (company_id, name, department_id, job_id, job_title, work_email, calendar_id, tz, hourly_cost, badge_code)
    select p_company, 'Thomas Michiels', department_id, job_id, job_title, 'thomas.michiels@' || v_dom, v_cal, v_tz, hourly_cost, 'NW' || lpad((1000 + (select coalesce(max(id), 0) from hr.employee))::text, 5, '0')
      from hr.employee where id = (select id from demo_emp where id is not null order by (dept in ('Operations','Sales','General')) desc, id desc limit 1) returning id into v_gone;
    insert into hr.contract (company_id, employee_id, name, valid, kind, wage, state, calendar_id)
    values (p_company, v_gone, 'Thomas Michiels – 2019', daterange('2019-03-04', null), 'permanent', 3100, 'running', v_cal);
    perform hr.employee_depart(v_gone, (current_date - 90)::date, 'resigned', 'Moved abroad; exit interview done.');
    v_n := v_n + 1;
  end if;
  drop table demo_emp;
  return jsonb_build_object('employees', v_n, 'departments', (select count(*) from hr.department where company_id = p_company),
                            'contracts', (select count(*) from hr.contract where company_id = p_company), 'skills', (select count(*) from hr.person_skill ps join hr.employee e on e.id = ps.employee_id where e.company_id = p_company));
end $$;
comment on function demo.seed_people(bigint, jsonb) is 'Demo module: working schedule and holidays, departments, jobs, employees (linked to the demo users), contracts, skills.';

-- ---------------------------------------------------------------------
-- inventory: the company warehouse with opening stock, shelves and an
-- internal transfer, cycle counts, a scrap, a return, a two-step receipt
-- chained through movement links, reorder rules (one triggers an RFQ), carriers.
-- ---------------------------------------------------------------------
create function demo.seed_inventory(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse; v record; q int; v_div numeric := coalesce((p_blueprint -> 'counts' ->> 'stock_divisor')::numeric, 1); v_city text; v_name text; v_code text;
  v_shelf_a bigint; v_shelf_b bigint; v_input bigint; t bigint; m bigint; m2 bigint; t2 bigint; ret bigint; v_cust bigint; v_sup bigint; v_will bigint := demo.user_by_role(p_company, 'inventory_user');
  v_int bigint; v_out bigint; v_in bigint; goods bigint[]; cheap bigint[]; v_movements int := 0; v_counts int := 0; i int; v_rfq int; v_dlv bigint;
begin
  select p.city into v_city from core.company c join core.party p on p.id = c.party_id where c.id = p_company;
  v_name := demo.bp(p_blueprint, 'warehouse.name', coalesce(v_city, (select name from core.company where id = p_company)) || ' Warehouse');
  v_code := demo.bp(p_blueprint, 'warehouse.code', upper(left(demo.slug(coalesce(v_city, (select name from core.company where id = p_company))), 3)));
  insert into inventory.warehouse (company_id, name, code, party_id) values (p_company, v_name, v_code, (select party_id from core.company where id = p_company)) returning id into v_shelf_a;
  select * into w from inventory.warehouse where id = v_shelf_a;   -- re-read: the setup trigger filled the locations in
  select id into v_int from inventory.transfer_type where warehouse_id = w.id and code = 'internal';
  select id into v_out from inventory.transfer_type where warehouse_id = w.id and code = 'outgoing';
  select id into v_in from inventory.transfer_type where warehouse_id = w.id and code = 'incoming';
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Shelf A', 'internal', w.stock_location_id, p_company, w.id) returning id into v_shelf_a;
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Shelf B', 'internal', w.stock_location_id, p_company, w.id) returning id into v_shelf_b;
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Input', 'internal', w.root_location_id, p_company, w.id) returning id into v_input;
  update inventory.warehouse set input_location_id = v_input where id = w.id;
  insert into inventory.package_type (name, length, width, height, max_weight) values ('Euro pallet', 120, 80, 150, 1000), ('Carton box', 60, 40, 40, 25)
   on conflict do nothing;

  -- opening stock, counted a year ago
  for v in select va.id, pr.sales_price from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked order by va.id loop
    q := case when v.sales_price > 1000 then demo.rint(8, 20) when v.sales_price > 300 then demo.rint(25, 60) when v.sales_price > 50 then demo.rint(60, 150) else demo.rint(200, 500) end;
    q := greatest(4, round(q / v_div));
    m := inventory.adjust(v.id, w.stock_location_id, q, null, 'Opening inventory');
    perform demo.dated('inventory.movement', m, (current_date - 366)::date);
    v_movements := v_movements + 1;
  end loop;
  goods := (select coalesce(array_agg(va.id order by va.id), '{}') from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked);
  cheap := (select array_agg(va.id order by pr.sales_price) from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked and pr.sales_price < 100);
  if cardinality(goods) = 0 then return jsonb_build_object('warehouse', w.code, 'movements', 0); end if;

  -- small items are kept on shelves: an internal transfer puts them away
  insert into inventory.transfer (company_id, transfer_type_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_int, w.stock_location_id, v_shelf_a, 'Put-away of small items', v_will, 'draft') returning id into t;
  cheap := coalesce(cheap, goods);
  for i in 1 .. least(4, cardinality(cheap)) loop
    insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin)
    select p_company, t, va.id, pr.unit_id, 20, w.stock_location_id, v_shelf_a, 'Put-away of small items'
      from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = cheap[i];
  end loop;
  perform inventory.transfer_confirm(t); perform inventory.transfer_validate(t);
  perform demo.dated('inventory.transfer', t, (current_date - 300)::date);

  insert into inventory.putaway_rule (company_id, in_location_id, out_location_id, category_id, sequence)
  select p_company, w.stock_location_id, v_shelf_a, pr.category_id, 10 from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = cheap[1] and pr.category_id is not null;
  -- cycle counts: a few differences found, a few counts still due
  for i in 1 .. least(5, cardinality(goods)) loop
    m := inventory.adjust(goods[1 + (i * 7) % cardinality(goods)], w.stock_location_id,
                          greatest(0, coalesce((select sum(quantity) from inventory.stock_level where variant_id = goods[1 + (i * 7) % cardinality(goods)] and location_id = w.stock_location_id), 0) + demo.rint(-3, 3)),
                          null, 'Cycle count');
    if m is not null then perform demo.dated('inventory.movement', m, (current_date - 200 + i * 30)::date); v_counts := v_counts + 1; end if;
  end loop;
  update inventory.stock_level set count_due_on = current_date + (id % 10)::int, count_user_id = v_will
   where location_id = w.stock_location_id and id in (select id from inventory.stock_level where location_id = w.stock_location_id order by id limit 6);
  update inventory.location set count_frequency_days = 90, last_counted_on = current_date - 45 where id = w.stock_location_id;

  -- damaged goods scrapped
  perform demo.lookup('inventory.scrap_reason', 'damaged', 'Damaged in handling', 10); perform demo.lookup('inventory.scrap_reason', 'expired', 'Expired', 20);
  m := inventory.scrap(goods[1 + cardinality(goods) / 2], 2, w.stock_location_id, null, 'Damaged in handling');
  perform demo.dated('inventory.movement', m, (current_date - 95)::date);
  m := inventory.scrap(goods[1], 1, w.stock_location_id, null, 'Damaged in handling');
  perform demo.dated('inventory.movement', m, (current_date - 40)::date);

  -- samples sent to a customer and returned
  select party_id into v_cust from demo.customers(p_company) order by idx limit 1;
  select party_id into v_sup from demo.suppliers(p_company) order by idx limit 1;
  insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_out, v_cust, w.stock_location_id, inventory.virtual_location('customer', p_company), demo.st(p_blueprint, 'inventory.loan', 'Showroom samples on loan'), v_will, 'draft') returning id into t;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin, party_id)
  select p_company, t, va.id, pr.unit_id, 2, w.stock_location_id, inventory.virtual_location('customer', p_company), demo.st(p_blueprint, 'inventory.loan', 'Showroom samples on loan'), v_cust
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[2];
  perform inventory.transfer_confirm(t); perform inventory.transfer_validate(t);
  perform demo.dated('inventory.transfer', t, (current_date - 130)::date);
  ret := inventory.transfer_return(t);
  perform inventory.transfer_validate(ret);
  perform demo.dated('inventory.transfer', ret, (current_date - 116)::date);

  -- a two-step receipt: goods arrive in Input, then move to Stock once checked (chained movements)
  insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_in, v_sup, inventory.virtual_location('supplier', p_company), v_input, 'Direct delivery, quality check', v_will, 'draft') returning id into t;
  insert into inventory.transfer (company_id, transfer_type_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_int, v_input, w.stock_location_id, 'Direct delivery, quality check', v_will, 'draft') returning id into t2;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin, party_id, unit_cost)
  select p_company, t, va.id, pr.unit_id, 12, inventory.virtual_location('supplier', p_company), v_input, 'Direct delivery, quality check', v_sup, va.cost
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[3] returning id into m;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin)
  select p_company, t2, va.id, pr.unit_id, 12, v_input, w.stock_location_id, 'Direct delivery, quality check'
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[3] returning id into m2;
  insert into inventory.movement_link (from_movement_id, to_movement_id) values (m, m2);
  perform inventory.transfer_confirm(t); perform inventory.transfer_confirm(t2);   -- the second step waits for the first
  perform inventory.transfer_validate(t);                                            -- ... and becomes ready when it is done
  perform inventory.transfer_validate(t2);
  perform demo.dated('inventory.transfer', t, (current_date - 62)::date); perform demo.dated('inventory.transfer', t2, (current_date - 61)::date);

  -- min/max rules; the expensive item is below its minimum, so the scheduler drafts an RFQ
  insert into inventory.reorder_rule (company_id, variant_id, warehouse_id, location_id, min_qty, max_qty, multiple)
  select p_company, va.id, w.id, w.stock_location_id, case when rn = 1 then 25 else 10 end, case when rn = 1 then 40 else 60 end, 5
    from (select va.id, row_number() over (order by pr.sales_price desc) rn from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active
           where pr.is_stocked and exists (select 1 from catalog.supplier_price sp where sp.product_id = pr.id)) va where rn in (1, 5, 9, 13);
  v_rfq := inventory.replenish(p_company);

  -- shipping methods
  select va.id into v_dlv from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id where pr.kind = 'service' order by pr.sales_price limit 1;
  insert into inventory.carrier (name, company_id, pricing, fixed_price, free_above, variant_id, is_published, sequence) values ('Standard delivery', p_company, 'fixed', 25, 500, v_dlv, true, 10);
  insert into inventory.carrier (name, company_id, pricing, variant_id, is_published, sequence, max_weight) values ('Express courier', p_company, 'rules', v_dlv, true, 20, 30) returning id into t;
  insert into inventory.carrier_rate (carrier_id, sequence, variable, max_value, base_price, factor, factor_variable) values (t, 10, 'weight', 5, 12, 0, 'weight'), (t, 20, 'weight', 30, 18, 1.5, 'weight');
  insert into inventory.carrier (name, company_id, pricing, fixed_price, is_pickup, is_published, sequence) values ('Collect at the warehouse', p_company, 'fixed', 0, true, true, 30);

  return jsonb_build_object('warehouse', w.code, 'opening_entries', v_movements, 'counts', v_counts, 'scraps', 2, 'transfers', (select count(*) from inventory.transfer where company_id = p_company),
                            'reorder_rules', 4, 'rfqs_from_rules', v_rfq, 'carriers', 3);
end $$;
comment on function demo.seed_inventory(bigint, jsonb) is 'Demo module: warehouse with opening stock and shelves, internal transfer, cycle counts, scrap, a return, a chained two-step receipt, reorder rules, carriers.';

-- ---------------------------------------------------------------------
-- crm: the sales team, unqualified leads from the web and fairs, a pipeline
-- of opportunities (some won, some lost), two leads qualified into parties,
-- junk leads in the trash, tags and custom fields.
-- ---------------------------------------------------------------------
create function demo.seed_crm(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; l bigint; o record; c record; v_stage int; v_owner bigint; v_created date; v_rev numeric; v_tpl text; v_band text; v_extra jsonb; v_team bigint;
  v_cc text := demo.company_cc(p_company); v_n int := demo.n(p_blueprint, 'leads', 60); v_unq int; v_won int := 0; v_lost int := 0; v_conv int := 0;
  reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.sales_manager(p_company); owners bigint[];
  stages bigint[]; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale'); v_custs int;
  tpl text[] := array['%s ergonomic workstations','Office move – %s desks','Laptop fleet renewal (%s units)','Meeting rooms AV upgrade (%s rooms)',
                      'Coffee service contract (%s sites)','Hybrid-work home office kits (%s staff)','Acoustic treatment open space (%s m²)',
                      'Pantry equipment refresh (%s floors)','Lockers for hot-desking (%s units)','Network upgrade – %s access points',
                      'Showroom furniture (%s pieces)','Monitor upgrade (%s screens)'];
  prospects text[][] := array[['Spa Thermal Resorts','Nadia Collignon','Operations Manager','BE'], ['Brabant Notarissen','Geert Van Aken','Office Manager','BE'],
                              ['Wallonie Énergie Verte','Sébastien Hardy','Facility Manager','BE'], ['Leuven Startup Hub','Ines Claeys','Community Manager','BE'],
                              ['Alsace Vins Distribution','Marc Kieffer','Directeur','FR'], ['Kensington Legal LLP','Rebecca Lowe','Practice Manager','GB'],
                              ['Rheinland Versicherungen','Stefan Krause','Leiter Einkauf','DE'], ['Antwerp Port Pilots','Karel Segers','Admin Coordinator','BE'],
                              ['Gent Coworking Collective','Hanne Baert','Founder','BE'], ['Zuid Dental Clinics','Femke Smits','Practice Owner','NL'],
                              ['Namur Université Populaire','Agnès Mathieu','Responsable Achats','BE'], ['Midlands Housing Trust','Paul Henderson','Facilities Lead','GB']];
  comps text[] := array['Steelcase','Bruynzeel','Vepa','Lyreco','Local dealer','In-house purchasing'];
begin
  if p_blueprint ? 'products' then
    tpl := array['%s units for the new site', 'Framework agreement (%s months)', 'Renewal – %s items', 'Pilot order (%s pieces)', 'Expansion project (%s units)', 'Replacement programme (%s units)'];
  end if;
  perform demo.lookup('crm.lost_reason', x.code, x.name, x.seq) from (values ('too_expensive','Too expensive',10), ('competitor','Went with a competitor',20), ('no_budget','No budget this year',30), ('timing','Project postponed',40)) x(code, name, seq);
  perform demo.lookup('marketing.source', x.code, x.name, x.seq) from (values ('website','Website',10), ('referral','Referral',20), ('trade_fair','Trade fair',30), ('linkedin','LinkedIn',40), ('cold_call','Cold call',50), ('newsletter','Newsletter',60)) x(code, name, seq);
  perform demo.lookup('marketing.medium', x.code, x.name, x.seq) from (values ('email','E-mail',10), ('phone','Phone',20), ('event','Event',30), ('organic','Organic search',40), ('social','Social media',50), ('banner','Banner',60)) x(code, name, seq);
  stages := array[demo.stage('crm.lead','New',1), demo.stage('crm.lead','Qualified',2), demo.stage('crm.lead','Proposition',3), demo.stage('crm.lead','Negotiation',4), demo.stage('crm.lead','Won',5,true,true,true)];
  perform demo.tag('crm.lead', x.name, x.color) from (values ('Hot',1), ('Tender',2), ('Referral',3), ('Upsell',4), ('Trade fair',5), ('Hybrid work',6)) x(name, color);
  perform demo.custom_field('crm.lead','budget_band','Budget band','select','["< 10k","10k–50k","50k–250k","> 250k"]','Budget announced by the prospect.');
  perform demo.custom_field('crm.lead','competitor','Main competitor','text',null,null);

  insert into crm.team (name, company_id, owner_id, uses_leads, invoiced_target, sequence)
  values (demo.bp(p_blueprint, 'team', case v_cc when 'BE' then 'Benelux & Germany' when 'FR' then 'France' when 'GB' then 'United Kingdom' else 'Sales' end), p_company, mgr, true,
          case when demo.bp(p_blueprint, 'scale') = 'small' then 60000 else 180000 end, (select count(*) + 1 from crm.team)) returning id into v_team;
  insert into crm.team_member (team_id, user_id, assignment_max) select v_team, u, case when u = mgr then 10 else 30 end from unnest(reps || mgr) u on conflict do nothing;
  owners := case when cardinality(reps) > 0 then reps || mgr else array[mgr] end;
  v_unq := greatest(2, round(v_n * 0.2));
  select count(*) into v_custs from demo.customers(p_company);

  for i in 1..v_n loop
    v_created := current_date - greatest(0, round(365.0 * (v_n - i) / v_n)::int - demo.rint(0, 5));
    v_owner := owners[1 + (i % cardinality(owners))];
    v_band := demo.pick(array['< 10k','10k–50k','10k–50k','50k–250k','> 250k']);
    v_rev := case v_band when '< 10k' then demo.rint(30, 95) * 100 when '10k–50k' then demo.rint(12, 48) * 1000 when '50k–250k' then demo.rint(55, 240) * 1000 else demo.rint(260, 420) * 1000 end;
    v_tpl := format(demo.pick(tpl), demo.rint(4, 60));
    v_extra := case when i % 4 <> 0 then jsonb_build_object('budget_band', v_band) else '{}' end;
    if i % 5 = 0 then v_extra := v_extra || jsonb_build_object('competitor', demo.pick(comps)); end if;
    if i <= v_unq then
      -- unqualified leads from the website / fairs, no party yet
      insert into crm.lead (name, type, owner_id, team_id, stage_id, contact_name, company_name, job_title, email, phone, country_id, description,
                            expected_revenue, probability, source, medium, priority, company_id, extra)
      values (prospects[1 + (i - 1) % 12][1] || case when i > 12 then ' (' || i || ')' else '' end || ': ' || v_tpl, 'lead', case when i % 4 = 0 then null else v_owner end, v_team, stages[1],
              prospects[1 + (i - 1) % 12][2], prospects[1 + (i - 1) % 12][1], prospects[1 + (i - 1) % 12][3],
              demo.email_local(split_part(prospects[1 + (i - 1) % 12][2], ' ', 1)) || i || '@' || demo.slug(prospects[1 + (i - 1) % 12][1]) || '.example',
              null, (select id from core.country where code = prospects[1 + (i - 1) % 12][4]),
              'Filled in the contact form: ' || lower(v_tpl) || '. Wants a call back next week.', v_rev, 10,
              demo.pick(array['website','trade_fair','linkedin','newsletter']), 'organic', demo.rint(0, 2), p_company, v_extra)
      returning id into l;
      perform demo.dated('crm.lead', l, v_created);
      -- two of them were qualified: the prospect became a customer
      if i in (2, 5) then perform crm.lead_convert(l, null, v_owner, v_team); v_conv := v_conv + 1;
        update core.party set company_id = p_company where company_id is null and not demo.shared(p_blueprint) and created_at >= transaction_timestamp() and id in (select party_id from crm.lead where id = l union select parent_id from core.party where id = (select party_id from crm.lead where id = l));
      end if;
      continue;
    end if;
    select o2.party_id, o2.name, o2.cc into o from demo.customers(p_company) o2 order by md5(i::text || o2.name) limit 1;
    if i % 13 = 1 then select party_id, name, cc into o from demo.customers(p_company) order by idx limit 1; end if;  -- the key account comes back often
    select id, name, email, phone, job_title into c from core.party where parent_id = o.party_id and kind = 'person' order by id limit 1;
    v_stage := case when i > v_n - 8 then 1 + (i % 4) when i % 6 = 0 then 5 when i % 7 = 0 then 0 else 1 + (i % 4) end;
    insert into crm.lead (name, type, owner_id, team_id, stage_id, party_id, contact_name, company_name, job_title, email, phone, country_id,
                          expected_revenue, probability, deadline_on, opened_at, converted_at, source, medium, priority, company_id, extra, description)
    values (o.name || ': ' || v_tpl, 'opportunity', v_owner, v_team, stages[greatest(1, least(v_stage, 4))], o.party_id, coalesce(c.name, o.name), o.name, c.job_title, c.email, c.phone,
            (select id from core.country where code = o.cc), v_rev,
            case greatest(1, least(v_stage, 4)) when 1 then 10 when 2 then 30 when 3 then 50 else 70 end,
            v_created + demo.rint(30, 120), demo.ts(v_created), demo.ts(v_created + 2),
            demo.pick(array['referral','website','trade_fair','linkedin','cold_call']), demo.pick(array['email','phone','event','organic']),
            demo.rint(0, 3), p_company, v_extra,
            'Contact: ' || coalesce(c.name, o.name) || '. ' || demo.pick(demo.stl(p_blueprint, 'crm.lead_notes', array['Decision expected after the board meeting.','Budget approved, comparing three suppliers.',
              'Needs delivery before the office move.','Asked for samples and a showroom visit.','Framework agreement possible if pilot succeeds.'])))
    returning id into l;
    perform demo.dated('crm.lead', l, v_created);
    if v_stage = 5 then perform crm.lead_won(l); v_won := v_won + 1;
    elsif v_stage = 0 then perform crm.lead_lost(l, demo.pick(array['too_expensive','competitor','no_budget','timing']), null); v_lost := v_lost + 1;
    end if;
  end loop;
  -- junk submissions, already in the trash
  insert into crm.lead (name, type, owner_id, team_id, stage_id, contact_name, company_name, email, expected_revenue, company_id, source, description)
  select 'Duplicate web form: ' || x, 'lead', null, v_team, stages[1], 'Unknown', x, null, 0, p_company, 'website', 'Spam / duplicate submission.' from unnest(array['Test Company','asdf']) x;
  update crm.lead set deleted_at = now() - interval '3 days' where company_id = p_company and name like 'Duplicate web form:%';
  insert into core.tagging (tag_id, entity, entity_id)
  select t.id, 'crm.lead', l.id from crm.lead l join core.tag t on t.scope = 'crm.lead' and t.name = (array['Hot','Tender','Referral','Upsell','Trade fair','Hybrid work'])[1 + (l.id % 6)::int]
   where l.company_id = p_company and l.id % 3 <> 0 on conflict do nothing;
  insert into core.tagging (tag_id, entity, entity_id)
  select (select id from core.tag where scope = 'crm.lead' and name = 'Hot'), 'crm.lead', id from crm.lead where company_id = p_company and expected_revenue > 200000 on conflict do nothing;
  return jsonb_build_object('teams', 1, 'leads', v_unq, 'opportunities', v_n - v_unq, 'won', v_won, 'lost', v_lost, 'converted', v_conv, 'trashed', 2);
end $$;
comment on function demo.seed_crm(bigint, jsonb) is 'Demo module: sales team, leads and opportunities (won, lost, open), two qualified leads, junk in the trash, tags and custom fields.';

-- ---------------------------------------------------------------------
-- sales: quotations and orders through their life cycle (sent, confirmed,
-- delivered, invoiced, paid or partially paid, cancelled), a customer return
-- refunded with a credit note. Business is growing: more orders recently.
-- ---------------------------------------------------------------------
create function demo.seed_sales(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; so bigint; d date; age int; x float; target text; cust record; v_owner bigint; inv bigint; t record; nl int; k int; v_inv_date date; v_pay_date date; amt numeric;
  v_bnk bigint := demo.journal(p_company, 'BNK'); v_lead bigint; v bigint; price numeric; v_cc text := demo.company_cc(p_company);
  v_n int := demo.n(p_blueprint, 'orders', 100); reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.sales_manager(p_company); owners bigint[];
  goods bigint[] := demo.variants(p_company, 'goods'); services bigint[] := demo.variants(p_company, 'service'); key bigint; v_home int;
  ret bigint; sm record; cn bigint; v_date date; so_r record; v_tr bigint; v_states jsonb;
begin
  perform demo.custom_field('sales.sales_order','delivery_instructions','Delivery instructions','text',null,'Shown on the delivery slip.');
  insert into comms.template (code, name, entity, channel, subject, body, recipients)
  select 'sales.quotation', 'Quotation e-mail', 'sales.sales_order', 'email', 'Your quotation {{name}}',
         '<p>Dear customer,</p><p>Please find attached our quotation {{name}} for a total of {{gross_total}}. It is valid until {{valid_until}}.</p><p>Kind regards,</p>', 'party_id'
   where not exists (select 1 from comms.template where code = 'sales.quotation' and company_id is not distinct from core.company_id());
  if cardinality(goods) = 0 or not exists (select 1 from demo.customers(p_company)) then return jsonb_build_object('orders', 0); end if;
  insert into sales.quote_template (name, company_id, validity_days, note, lines)
  select demo.st(p_blueprint, 'quote_template.name', 'Workstation starter pack'), p_company, 30, demo.st(p_blueprint, 'quote_template.note', 'Standard offer for a new workstation; installation optional.'),
         (select jsonb_agg(jsonb_build_object('variant_id', va.id, 'quantity', 1, 'name', p.name, 'is_optional', p.kind = 'service')) from (select * from demo.products(p_company) p where p.can_sell order by (p.kind = 'service'), p.sales_price desc limit 4) p join catalog.variant va on va.product_id = p.id and va.active);
  select party_id into key from demo.customers(p_company) order by idx limit 1;
  select count(*) into v_home from demo.customers(p_company) where cc = v_cc;
  owners := case when cardinality(reps) > 0 then reps || reps || reps || array[mgr, mgr, null::bigint] else array[mgr, mgr, null::bigint] end;
  for i in 1..v_n loop
    d := current_date - round(364 * power((v_n - i) / greatest(v_n - 1, 1)::numeric, 1.6))::int;
    age := current_date - d;
    x := random();
    target := case
      when age > 90 then case when x < 0.06 then 'cancelled' when x < 0.17 then 'invoiced' when x < 0.23 then 'partial' when x < 0.28 then 'delivered' else 'paid' end
      when age > 45 then case when x < 0.05 then 'cancelled' when x < 0.45 then 'paid' when x < 0.65 then 'invoiced' when x < 0.75 then 'partial' when x < 0.90 then 'delivered' else 'confirmed' end
      when age > 15 then case when x < 0.05 then 'cancelled' when x < 0.15 then 'paid' when x < 0.35 then 'invoiced' when x < 0.65 then 'delivered' when x < 0.85 then 'confirmed' else 'sent' end
      else case when x < 0.40 then 'draft' when x < 0.80 then 'sent' else 'confirmed' end end;
    if i % 12 = 5 then
      select party_id, cc into cust from demo.customers(p_company) where party_id = key;
    else
      -- mostly the home market, some export
      select o.party_id, o.cc into cust from demo.customers(p_company) o
       where o.party_id <> key and (v_home < 5 or o.cc = v_cc or (i % 10) in (3, 7)) order by md5(i::text || o.idx::text) limit 1;
    end if;
    v_owner := owners[demo.rint(1, cardinality(owners))];
    v_lead := (select id from crm.lead where party_id = cust.party_id and company_id = p_company and status = 'open' and type = 'opportunity' order by id limit 1);
    if target not in ('draft','sent') then v_lead := null; end if;
    insert into sales.sales_order (company_id, party_id, owner_id, ordered_at, valid_until, client_ref, lead_id, note, extra, promised_at)
    values (p_company, cust.party_id, v_owner, demo.ts(d), d + 30,
            case when random() < 0.45 then 'PO-' || demo.rint(240000, 269999) end, v_lead,
            case when random() < 0.3 then demo.pick(array['Prices valid for 30 days. Delivery 2–3 weeks after confirmation.',
                                                          'Installation included for orders over 5,000.', 'Framework agreement pricing applied.']) end,
            case when random() < 0.25 then jsonb_build_object('delivery_instructions', demo.pick(array['Call the facility manager 30 minutes before arrival.',
                   'Loading dock at the rear of the building, max height 3.5 m.','Deliver between 7:00 and 10:00 only.','Elevator available, 4th floor.'])) else '{}' end,
            case when random() < 0.2 then demo.ts(d + 14) end)
    returning id into so;
    perform demo.dated('sales.sales_order', so, d);
    nl := demo.rint(1, 4);
    for k in 1..nl loop
      v := demo.pickb(goods);
      price := (select p.sales_price from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v);
      insert into sales.sales_order_line (order_id, variant_id, quantity, discount, sequence)
      values (so, v, case when price > 1000 then demo.rint(1, 4) when price > 200 then demo.rint(2, 12) else demo.rint(5, 40) end,
              case when random() < 0.2 then demo.pick(array['5','10','7.5'])::numeric else 0 end, k * 10);
    end loop;
    if cardinality(services) > 0 and random() < 0.35 then
      v := demo.pickb(services);
      insert into sales.sales_order_line (order_id, variant_id, quantity, sequence)
      values (so, v, case when (select p.unit_id from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v) = demo.unit('Hour') then demo.rint(4, 24) else demo.rint(1, 5) end, 100);
    end if;

    if target = 'draft' then continue; end if;
    if target = 'sent' then perform sales.order_send(so); continue; end if;
    if target = 'cancelled' then
      if random() < 0.5 then perform sales.order_send(so); end if;
      perform sales.order_cancel(so); continue;
    end if;
    perform sales.order_confirm(so);
    if target = 'confirmed' then continue; end if;
    for t in select id from inventory.transfer where group_key = 'sales.sales_order:' || so and state not in ('done','cancelled') order by id loop
      -- short on stock: the warehouse was replenished in the meantime (booked as a count correction)
      if exists (select 1 from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                  where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved') then
        for sm in select m.id as movement_id, m.variant_id, m.source_location_id, m.demand_qty from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                   where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved' loop
          v_tr := inventory.adjust(sm.variant_id, sm.source_location_id,
                                   coalesce((select sum(q.quantity) from inventory.stock_level q where q.variant_id = sm.variant_id and q.location_id = sm.source_location_id), 0) + sm.demand_qty + demo.rint(5, 20),
                                   null, 'Replenishment count');
          if v_tr is not null then perform demo.dated('inventory.movement', v_tr, (d - 1)::date); end if;
        end loop;
        perform inventory.transfer_confirm(t.id);
      end if;
      perform inventory.transfer_validate(t.id);
    end loop;
    if target = 'delivered' then continue; end if;
    v_inv_date := least(d + demo.rint(2, 6), current_date);
    inv := sales.order_create_invoice(so, null, false);
    update accounting.journal_entry set invoiced_on = v_inv_date, date = v_inv_date where id = inv;
    perform accounting.journal_entry_post(inv);
    perform demo.dated('accounting.journal_entry', inv, v_inv_date);
    if target = 'invoiced' then continue; end if;
    v_pay_date := greatest(least(v_inv_date + demo.rint(8, 45), current_date - 1), v_inv_date);
    if target = 'partial' then
      amt := round((select gross_total from accounting.journal_entry where id = inv) * demo.pick(array['0.3','0.5'])::numeric, 2);
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, amt, v_pay_date), v_pay_date);
    else
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, null, v_pay_date), v_pay_date);
    end if;
  end loop;

  -- a customer return of one damaged unit, refunded with a credit note
  select o.id, o.company_id, o.party_id, o.currency_id, o.name, o.invoice_party_id, b.at::date as d, (select min(m.invoiced_on) from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice') as inv_date
    into so_r
    from sales.sales_order o join demo.backdate b on b.entity = 'sales.sales_order' and b.entity_id = o.id
   where o.company_id = p_company and o.state = 'confirmed' and o.invoicing_status = 'invoiced' and b.at < now() - interval '60 days'
     and exists (select 1 from inventory.transfer tr where tr.group_key = 'sales.sales_order:' || o.id and tr.state = 'done')
     and exists (select 1 from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice' and m.payment_status = 'paid')
   order by b.at desc limit 1;
  if so_r.id is not null then
    select id into v_tr from inventory.transfer where group_key = 'sales.sales_order:' || so_r.id and state = 'done' order by id limit 1;
    select m.id, m.sales_order_line_id into sm from inventory.movement m where m.transfer_id = v_tr and m.sales_order_line_id is not null order by m.id limit 1;
    ret := inventory.transfer_return(v_tr, jsonb_build_object(sm.id::text, 1));
    perform inventory.transfer_validate(ret);
    v_date := least(so_r.inv_date + 15, current_date - 1);
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, origin, ref, terms_note)
    values (p_company, demo.journal(p_company, 'INV'), 'customer_credit_note', so_r.invoice_party_id, v_date, v_date, so_r.currency_id, so_r.name, 'RMA-' || so_r.id, 'One unit returned, damaged on delivery.')
    returning id into cn;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, discount, tax_ids)
    select cn, 'product', 'Return: ' || split_part(l.name, E'\n', 1), l.variant_id, 1, l.unit_price, l.discount, l.tax_ids from sales.sales_order_line l where l.id = sm.sales_order_line_id;
    perform accounting.journal_entry_post(cn);
    perform demo.dated('accounting.journal_entry', cn, v_date);
    perform demo.dated('accounting.payment', accounting.register_payment(array[cn], v_bnk, null, least(v_date + 3, current_date - 1)), least(v_date + 3, current_date - 1));
    perform demo.dated('inventory.transfer', ret, (v_date - 2)::date);
  end if;
  select jsonb_object_agg(state, n) into v_states from (select state, count(*) n from sales.sales_order where company_id = p_company group by state) s;
  return jsonb_build_object('orders', v_n, 'by_state', v_states,
                            'invoices', (select count(*) from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted'),
                            'payments', (select count(*) from accounting.payment where company_id = p_company and counterparty_kind = 'customer'),
                            'credit_notes', case when cn is null then 0 else 1 end);
end $$;
comment on function demo.seed_sales(bigint, jsonb) is 'Demo module: quotations and orders through delivery, invoice and payment, plus a customer return with its credit note.';

-- ---------------------------------------------------------------------
-- purchasing: RFQs and purchase orders (confirmed, received, billed, paid),
-- a blanket agreement with the main supplier.
-- ---------------------------------------------------------------------
create function demo.seed_purchasing(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; po bigint; d date; sup record; v record; t record; bill bigint; target text; v_n int := demo.n(p_blueprint, 'purchase_orders', 15);
  u_buyer bigint := coalesce(demo.user_by_role(p_company, 'purchase_user'), demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company));
  plan text[] := array['paid','paid','paid','paid','paid','paid','paid','billed','billed','paid','received','confirmed','confirmed','rfq','rfq'];
  sups bigint[]; v_bnk bigint := demo.journal(p_company, 'BNK'); v_pay date; v_bills int := 0; v_paid int := 0; v_main bigint; v_lc bigint; v_lc_done boolean := false;
begin
  -- suppliers that actually quote on the company's products
  select array_agg(s.party_id order by s.idx) into sups from demo.suppliers(p_company) s
   where exists (select 1 from catalog.supplier_price sp join demo.products(p_company) p on p.id = sp.product_id where sp.party_id = s.party_id);
  if sups is null then return jsonb_build_object('purchase_orders', 0); end if;
  for i in 1..v_n loop
    d := current_date - greatest(5, round(340.0 * (v_n - i) / v_n))::int;
    target := plan[1 + (i - 1) % 15];
    select p.id as party_id, p.name into sup from core.party p where p.id = sups[1 + (i - 1) % cardinality(sups)];
    insert into purchasing.purchase_order (company_id, party_id, supplier_ref, ordered_at, planned_at, owner_id, note)
    values (p_company, sup.party_id, case when target <> 'rfq' then upper(left(demo.slug(sup.name), 3)) || '-SO-' || demo.rint(10000, 99999) end,
            demo.ts(d), d + 10, u_buyer, case when i % 4 = 0 then 'Deliver to the loading dock, gate 3.' end)
    returning id into po;
    perform demo.dated('purchasing.purchase_order', po, d);
    for v in select va.id from catalog.supplier_price sp join catalog.variant va on va.product_id = sp.product_id and va.active
              where sp.party_id = sup.party_id and sp.min_qty = 0 order by md5(i::text || va.id::text) limit demo.rint(2, 5) loop
      insert into purchasing.purchase_order_line (order_id, variant_id, quantity) values (po, v.id, demo.rint(2, 12) * 5);
    end loop;
    if target = 'rfq' then continue; end if;
    perform purchasing.order_confirm(po);
    if target = 'confirmed' then continue; end if;
    for t in select id from inventory.transfer where group_key = 'purchasing.purchase_order:' || po and state not in ('done','cancelled') loop
      perform inventory.transfer_validate(t.id);
      if not v_lc_done then   -- the freight invoice of the first receipt is spread over the goods received
        insert into inventory.landed_cost (company_id, date, transfer_ids) values (p_company, d + 11, array[t.id]) returning id into v_lc;
        insert into inventory.landed_cost_line (landed_cost_id, name, amount, allocation_basis) values (v_lc, 'Freight and insurance', 120, 'by_value');
        perform inventory.landed_cost_validate(v_lc); perform demo.dated('inventory.landed_cost', v_lc, (d + 11)::date);
        v_lc_done := true;
      end if;
    end loop;
    if target = 'received' then continue; end if;
    bill := purchasing.order_create_bill(po, upper(left(demo.slug(sup.name), 3)) || '/INV/' || demo.rint(1000, 9999), least(d + 12, current_date), true);
    perform demo.dated('accounting.journal_entry', bill, least(d + 12, current_date)::date);
    v_bills := v_bills + 1;
    if target = 'paid' then
      v_pay := greatest(least(d + 40, current_date - 1), least(d + 12, current_date));
      perform demo.dated('accounting.payment', accounting.register_payment(array[bill], v_bnk, null, v_pay), v_pay);
      v_paid := v_paid + 1;
    end if;
  end loop;
  -- a blanket order with the main supplier
  v_main := sups[1];
  insert into purchasing.agreement (company_id, name, kind, party_id, currency_id, valid, owner_id, state, lines, note)
  select p_company, 'Framework agreement ' || extract(year from current_date) || ' – ' || p.name, 'blanket', v_main, (select currency_id from core.company where id = p_company),
         daterange(date_trunc('year', current_date)::date, (date_trunc('year', current_date) + interval '1 year')::date), u_buyer, 'confirmed',
         (select jsonb_agg(jsonb_build_object('variant_id', va.id, 'quantity', 200, 'unit_price', round(sp.price * 0.95, 2), 'unit_id', pr.unit_id))
            from catalog.supplier_price sp join catalog.variant va on va.product_id = sp.product_id and va.active join catalog.product pr on pr.id = va.product_id
           where sp.party_id = v_main and sp.min_qty = 0 limit 4),
         'Agreed volumes and prices for the year; call-offs by purchase order.'
    from core.party p where p.id = v_main;
  return jsonb_build_object('purchase_orders', v_n, 'bills', v_bills, 'paid', v_paid, 'agreements', 1,
                            'by_state', (select jsonb_object_agg(state, n) from (select state, count(*) n from purchasing.purchase_order where company_id = p_company group by state) s));
end $$;
comment on function demo.seed_purchasing(bigint, jsonb) is 'Demo module: RFQs and purchase orders through receipt, vendor bill and payment, plus a blanket agreement.';

-- ---------------------------------------------------------------------
-- accounting: analytic accounts, manual entries (rent with analytics, a
-- vehicle bought and depreciated), a bank statement reconciled against
-- payments, open invoices, a bill and bank fees (two lines left open), a
-- matching rule, a foreign-currency invoice and its revaluation.
-- ---------------------------------------------------------------------
create function demo.seed_accounting(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_ccy bigint; v_misc bigint := demo.journal(p_company, 'MISC'); v_bnk bigint := demo.journal(p_company, 'BNK'); v_bank_acc bigint; v_entry bigint; v_plan bigint;
  a_admin bigint; a_sales bigint; a_ops bigint; acc_rent bigint; acc_accrued bigint; acc_asset bigint; acc_dep bigint; acc_depexp bigint; acc_fees bigint; acc_recv bigint;
  r record; i int; v_line bigint; v_entries int := 0; v_lines int := 0; v_rec int := 0; v_ref text; v_fx bigint; v_fx_ccy bigint; v_cust bigint; v_reval bigint; d date;
  v_alex bigint := coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company));
begin
  select currency_id into v_ccy from core.company where id = p_company;
  select default_account_id into v_bank_acc from accounting.journal where id = v_bnk;
  acc_recv := accounting.setting_id(p_company, 'receivable_account_id');
  insert into accounting.payment_method (journal_id, code, name, direction, sequence) values (v_bnk, 'manual', 'Manual transfer', 'inbound', 10), (v_bnk, 'manual', 'Manual transfer', 'outbound', 20), (v_bnk, 'sepa_ct', 'SEPA credit transfer', 'outbound', 30);
  -- analytic dimension: departments
  select id into v_plan from accounting.analytic_dimension where name = 'Departments';
  if v_plan is null then insert into accounting.analytic_dimension (name) values ('Departments') returning id into v_plan; end if;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Administration', 'ADM', p_company) returning id into a_admin;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Sales', 'SAL', p_company) returning id into a_sales;
  insert into accounting.analytic_account (dimension_id, name, code, company_id) values (v_plan, 'Operations', 'OPS', p_company) returning id into a_ops;

  -- accounts by type, with the pack's names when they exist
  acc_rent := coalesce(demo.account(p_company, 'expense', '%rent%'), accounting.setting_id(p_company, 'expense_account_id'));
  acc_accrued := coalesce(demo.account(p_company, 'current_liability', '%accru%'), demo.account(p_company, 'current_liability', '%outstanding%'), demo.account(p_company, 'current_liability'));
  acc_asset := coalesce(demo.account(p_company, 'fixed_asset', '%vehicle%'), demo.account(p_company, 'fixed_asset', '%car%'), demo.account(p_company, 'fixed_asset', '%transport%'), demo.account(p_company, 'fixed_asset'));
  acc_dep := coalesce(demo.account(p_company, 'fixed_asset', '%depreciation%'), demo.account(p_company, 'fixed_asset', '%amort%'), acc_asset);
  acc_depexp := coalesce(demo.account(p_company, 'depreciation', '%tangible%'), demo.account(p_company, 'depreciation'), demo.account(p_company, 'expense', '%depreciation%'), acc_rent);
  acc_fees := coalesce(demo.account(p_company, 'expense', '%bank%'), demo.account(p_company, 'other_expense', '%bank%'), accounting.setting_id(p_company, 'expense_account_id'));

  -- monthly office rent, with an analytic split, for the last three months
  for i in 1..3 loop
    d := (date_trunc('month', current_date) - make_interval(months => i))::date;
    insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, owner_id) values (p_company, v_misc, 'entry', d, v_ccy, 'Office rent ' || to_char(d, 'Mon YYYY'), v_alex) returning id into v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
    values (v_entry, p_company, acc_rent, 'Office rent ' || to_char(d, 'Mon YYYY'), 2400, 0, jsonb_build_object(a_admin::text, 40, a_sales::text, 35, a_ops::text, 25)),
           (v_entry, p_company, acc_accrued, 'Office rent ' || to_char(d, 'Mon YYYY'), 0, 2400, null);
    perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  end loop;
  -- a delivery van bought from the bank account, depreciated monthly
  d := (current_date - 150)::date;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, terms_note, owner_id)
  values (p_company, v_misc, 'entry', d, v_ccy, 'Delivery van – acquisition', 'Second-hand panel van for the installation team, 5-year straight-line depreciation.', v_alex) returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  values (v_entry, p_company, acc_asset, 'Delivery van', 28500, 0), (v_entry, p_company, v_bank_acc, 'Delivery van', 0, 28500);
  perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  for i in reverse 4..1 loop
    d := (date_trunc('month', current_date) - make_interval(months => i) + interval '1 month - 1 day')::date;
    insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, owner_id) values (p_company, v_misc, 'entry', d, v_ccy, 'Depreciation delivery van ' || to_char(d, 'Mon YYYY'), v_alex) returning id into v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
    values (v_entry, p_company, acc_depexp, 'Depreciation delivery van', 475, 0, jsonb_build_object(a_ops::text, 100)), (v_entry, p_company, acc_dep, 'Depreciation delivery van', 0, 475, null);
    perform accounting.journal_entry_post(v_entry); perform demo.dated('accounting.journal_entry', v_entry, d); v_entries := v_entries + 1;
  end loop;

  -- the bank statement of the last weeks
  v_ref := 'BNK/' || to_char(current_date, 'YYYY/MM');
  -- 1. receipts already booked as payments: the statement line is linked to the payment
  for r in select p.id, p.amount, p.date, p.party_id, p.journal_entry_id, p.memo from accounting.payment p
            where p.company_id = p_company and p.journal_id = v_bnk and p.direction = 'inbound' and p.state = 'posted' and p.date >= current_date - 45 order by p.date desc, p.id limit 8 loop
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, r.date, 'Transfer ' || coalesce(r.memo, ''), r.party_id, (select name from core.party where id = r.party_id), r.amount, v_ccy, 'TRX-' || r.id)
    returning id into v_line;
    perform accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.journal_entry_id and account_id = v_bank_acc));
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 2. receipts for open invoices: reconciled against the receivable lines, the invoices become paid
  for r in select m.id, m.name, m.party_id, m.balance_due, m.due_on from accounting.journal_entry m
            where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy and m.invoiced_on < current_date - 20
            order by m.invoiced_on limit 3 loop
    d := least(coalesce(r.due_on, current_date) + 3, current_date - 2);
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, d, 'Payment ' || r.name, r.party_id, (select name from core.party where id = r.party_id), r.balance_due, v_ccy, 'TRX-INV-' || r.id)
    returning id into v_line;
    perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.id and kind = 'payment_term' and balance_due <> 0)), d);
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 3. a supplier paid by transfer, matched to its bill
  for r in select m.id, m.name, m.ref, m.party_id, m.balance_due from accounting.journal_entry m
            where m.company_id = p_company and m.type = 'vendor_bill' and m.state = 'posted' and m.payment_status = 'not_paid' and m.currency_id = v_ccy order by m.invoiced_on limit 1 loop
    d := (current_date - 6)::date;
    insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, party_id, company_name, amount, currency_id, external_id)
    values (p_company, v_bnk, v_ref, d, 'Supplier payment ' || coalesce(r.ref, r.name), r.party_id, (select name from core.party where id = r.party_id), -r.balance_due, v_ccy, 'TRX-BILL-' || r.id)
    returning id into v_line;
    perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, array(select id from accounting.journal_line where journal_entry_id = r.id and kind = 'payment_term' and balance_due <> 0)), d);
    v_lines := v_lines + 1; v_rec := v_rec + 1;
  end loop;
  -- 4. bank fees, written off to the fees account
  d := (date_trunc('month', current_date))::date;
  insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, amount, currency_id, external_id)
  values (p_company, v_bnk, v_ref, d, 'Account management fees', -18.50, v_ccy, 'TRX-FEES-' || to_char(d, 'YYYYMM')) returning id into v_line;
  perform demo.dated('accounting.journal_entry', accounting.statement_line_reconcile(v_line, '{}', acc_fees), d);
  v_lines := v_lines + 1; v_rec := v_rec + 1;
  -- 5. two lines the accountant still has to look at
  insert into accounting.bank_statement_line (company_id, journal_id, statement_ref, date, label, company_name, amount, currency_id, external_id) values
    (p_company, v_bnk, v_ref, current_date - 3, 'Transfer without reference', 'BROUWERIJ DE KLOK', 1250.00, v_ccy, 'TRX-UNK-1'),
    (p_company, v_bnk, v_ref, current_date - 1, 'Direct debit – insurance premium', 'AG INSURANCE', -89.90, v_ccy, 'TRX-UNK-2');
  v_lines := v_lines + 2;
  insert into accounting.matching_rule (company_id, name, trigger, match, lines)
  values (p_company, 'Bank charges', 'auto_suggest', '{"label_contains": "fees", "amount_max": 0}', jsonb_build_array(jsonb_build_object('account_id', acc_fees, 'percent', 100, 'label', 'Bank charges')));

  -- a foreign-currency invoice (a customer abroad) and the month-end revaluation of open items
  select cr.currency_id into v_fx_ccy from core.currency_rate cr where (cr.company_id = p_company or cr.company_id is null) and cr.currency_id <> v_ccy order by cr.valid_from desc, cr.currency_id limit 1;
  if v_fx_ccy is not null and acc_recv is not null and exists (select 1 from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind in ('goods', 'service')) then
    select c.party_id into v_cust from demo.customers(p_company) c join core.country co on co.code = c.cc
     where co.currency_id = v_fx_ccy order by c.idx limit 1;
    if v_cust is null then select party_id into v_cust from demo.customers(p_company) order by idx desc limit 1; end if;
    d := (current_date - 25)::date;
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, invoiced_on, date, ref, terms_note, owner_id)
    values (p_company, demo.journal(p_company, 'INV'), 'customer_invoice', v_cust, v_fx_ccy, d, d, 'EXPORT-' || to_char(d, 'YYMM'), 'Invoiced in the customer''s currency at the agreed rate.', demo.sales_manager(p_company))
    returning id into v_fx;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, tax_ids)
    select v_fx, 'product', p.name, va.id, 6, round(p.sales_price * core.rate(v_fx_ccy, p_company, d), 2), '{}'
      from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind in ('goods', 'service')
     order by p.kind = 'goods' desc, p.sales_price desc limit 2;   -- goods first; a business that sells only services bills a service
    perform accounting.journal_entry_post(v_fx); perform demo.dated('accounting.journal_entry', v_fx, d);
    if accounting.setting_id(p_company, 'exchange_gain_account_id') is not null and accounting.setting_id(p_company, 'exchange_loss_account_id') is not null then
      v_reval := accounting.revalue_open_items(p_company, (current_date - 1)::date, true);
      if v_reval is not null then perform demo.dated('accounting.journal_entry', v_reval, (current_date - 1)::date); end if;
    end if;
  end if;
  return jsonb_build_object('manual_entries', v_entries, 'statement_lines', v_lines, 'reconciled', v_rec, 'analytic_accounts', 3,
                            'foreign_invoice', v_fx is not null, 'revaluation', v_reval is not null);
end $$;
comment on function demo.seed_accounting(bigint, jsonb) is 'Demo module: analytic accounts, manual and asset entries, a bank statement reconciled (payments, open invoices, a bill, fees; two lines open), a matching rule, a foreign-currency invoice and its revaluation.';

-- ---------------------------------------------------------------------
-- hr_ops: time off (types, allocations, requests approved / pending /
-- refused), attendance, expenses through reimbursement, recruitment with
-- one hire and one refusal, two company vehicles.
-- ---------------------------------------------------------------------
create function demo.seed_hr_ops(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  emps bigint[] := demo.employees(p_company); e bigint; i int; lt_pto bigint; lt_sick bigint; lt_unpaid bigint; lt_comp bigint; lv bigint; d date; v_tz text; v_cal numeric;
  v_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company)); v_mgr bigint := demo.sales_manager(p_company);
  v_ccy bigint; v_tax bigint; ex bigint; je bigint; v_bnk bigint := demo.journal(p_company, 'BNK'); r record; v_job bigint; v_job2 bigint; app bigint; v_stage bigint[]; v_hired bigint;
  v_leaves int := 0; v_att int := 0; v_exp int := 0; v_apps int := 0; v_cc text := demo.company_cc(p_company); v_dom text; veh bigint; v_will bigint;
begin
  if cardinality(emps) = 0 then return jsonb_build_object('leaves', 0); end if;
  select currency_id into v_ccy from core.company where id = p_company;
  v_tax := accounting.setting_id(p_company, 'default_purchase_tax_id');
  select tz into v_tz from hr.employee where id = emps[1];
  v_dom := demo.slug((select name from core.company where id = p_company)) || '.example';
  -- leave types and this year's entitlements
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Paid time off', 'paid', true, 'manager', 4, 10) returning id into lt_pto;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Sick leave', 'sick', false, 'hr', 1, 20) returning id into lt_sick;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Unpaid leave', 'unpaid', false, 'both', 7, 30) returning id into lt_unpaid;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Compensatory days', 'compensatory', true, 'manager', 9, 40) returning id into lt_comp;
  insert into hr.accrual_plan (name, leave_type_id, levels) values ('Statutory accrual – ' || (select name from core.company where id = p_company), lt_pto, '[{"after_months": 0, "amount": 1.67, "unit": "day", "frequency": "monthly", "cap": 20}]');
  insert into hr.leave_allocation (employee_id, leave_type_id, days, note) select unnest(emps), lt_pto, 20, 'Statutory entitlement';
  insert into hr.leave_allocation (employee_id, leave_type_id, days, note)
  select e.id, lt_comp, 2, 'Overtime during the stock count' from hr.employee e join hr.department dp on dp.id = e.department_id where e.id = any(emps) and dp.name in ('Operations','UK Sales & Operations','General');
  -- requests: a week off last summer, a sick day, pending requests, one refused
  for i in 1 .. cardinality(emps) loop
    e := emps[i];
    continue when i % 3 = 0;
    d := current_date - 120 - (i * 9) % 90; d := d - extract(isodow from d)::int + 1;   -- a Monday
    insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_pto, tstzrange(d::timestamp at time zone v_tz, (d + 5)::timestamp at time zone v_tz), 'Holiday') returning id into lv;
    perform hr.leave_approve(lv); perform demo.dated('hr.leave', lv, (d - 30)::date); v_leaves := v_leaves + 1;
    if i % 4 = 1 then
      d := current_date - 20 - (i * 5) % 40; d := d - extract(isodow from d)::int + 2;  -- a Tuesday
      insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_sick, tstzrange(d::timestamp at time zone v_tz, (d + 2)::timestamp at time zone v_tz), 'Flu') returning id into lv;
      perform hr.leave_approve(lv); perform demo.dated('hr.leave', lv, d); v_leaves := v_leaves + 1;
    end if;
    if i % 5 = 2 then
      d := current_date + 14 + (i * 3) % 40; d := d - extract(isodow from d)::int + 1;
      insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_pto, tstzrange(d::timestamp at time zone v_tz, (d + 3)::timestamp at time zone v_tz), 'Long weekend') returning id into lv;
      perform demo.dated('hr.leave', lv, (current_date - 2)::date); v_leaves := v_leaves + 1;
    end if;
  end loop;
  d := current_date + 60; d := d - extract(isodow from d)::int + 1;
  insert into hr.leave (employee_id, leave_type_id, period, reason) values (emps[1], lt_unpaid, tstzrange(d::timestamp at time zone v_tz, (d + 10)::timestamp at time zone v_tz), 'Sabbatical') returning id into lv;
  perform hr.leave_refuse(lv, 'Peak season: please move it to the autumn.'); v_leaves := v_leaves + 1;

  -- attendance of the office team over the last two weeks, plus whoever is clocked in right now
  for i in 1 .. least(5, cardinality(emps)) loop
    e := emps[i];
    insert into hr.attendance (employee_id, checked_in_at, checked_out_at, check_in_method, check_out_method, overtime_hours)
    select e, (dd::timestamp + make_interval(hours => 8, mins => 20 + demo.rint(0, 40))) at time zone v_tz, (dd::timestamp + make_interval(hours => 16, mins => 40 + demo.rint(0, 70))) at time zone v_tz,
           'kiosk', 'kiosk', case when dd = current_date - 7 then 1.25 else 0 end
      from generate_series(current_date - 14, current_date - 1, '1 day') dd where extract(isodow from dd) < 6;
    v_att := v_att + 10;
  end loop;
  perform hr.attendance_toggle(emps[2], 'kiosk');
  update hr.attendance set overtime_status = 'approved' where employee_id = any(emps) and overtime_hours > 0;

  -- expense claims in every state; two reimbursed through the bank
  for r in select * from (values
      ('Train ticket to the client site', 42.50, true, 'paid', 1, 25), ('Hotel – trade fair', 189.00, true, 'paid', 2, 40), ('Client lunch', 86.40, true, 'posted', 3, 12),
      ('Taxi from the airport', 54.00, false, 'posted', 4, 9), ('Parking – city centre', 12.00, false, 'approved', 5, 6), ('Office supplies for the stand', 63.20, true, 'submitted', 1, 4),
      ('Conference ticket', 350.00, true, 'submitted', 2, 3), ('Mileage – client visits', 97.60, false, 'draft', 3, 1), ('Personal subscription', 29.99, false, 'refused', 4, 30)) x(name, total, taxed, state, emp, ago) loop
    e := emps[1 + (r.emp - 1) % cardinality(emps)];
    insert into hr.expense (company_id, employee_id, name, date, total, currency_id, tax_ids, paid_by, note)
    values (p_company, e, r.name, current_date - r.ago, r.total, v_ccy, case when r.taxed and v_tax is not null then array[v_tax] else '{}' end, 'employee',
            case when r.state = 'refused' then 'Not a business expense.' end) returning id into ex;
    v_exp := v_exp + 1;
    continue when r.state = 'draft';
    perform hr.expense_submit(ex);
    continue when r.state = 'submitted';
    if r.state = 'refused' then perform hr.expense_refuse(ex, 'Personal subscriptions are not reimbursed.'); continue; end if;
    perform hr.expense_approve(ex);
    continue when r.state = 'approved';
    je := hr.expense_post(ex); perform demo.dated('accounting.journal_entry', je, (current_date - r.ago)::date);
    if r.state = 'paid' then perform demo.dated('accounting.payment', accounting.register_payment(array[je], v_bnk, null, (current_date - r.ago + 7)::date), (current_date - r.ago + 7)::date); end if;
  end loop;

  -- recruitment: two openings, a pipeline of applicants, one hired, one refused
  v_stage := array[demo.stage('hr.applicant', 'New', 1), demo.stage('hr.applicant', 'Initial qualification', 2), demo.stage('hr.applicant', 'First interview', 3),
                   demo.stage('hr.applicant', 'Second interview', 4), demo.stage('hr.applicant', 'Contract proposal', 5), demo.stage('hr.applicant', 'Hired', 6, true, true, true)];
  perform demo.lookup('hr.refuse_reason', 'no_fit', 'Does not fit the job requirements', 10); perform demo.lookup('hr.refuse_reason', 'salary', 'Salary expectations too high', 20);
  perform demo.lookup('hr.refuse_reason', 'withdrawn', 'Candidate withdrew', 30);
  perform demo.lookup('hr.degree', 'bachelor', 'Bachelor', 10); perform demo.lookup('hr.degree', 'master', 'Master', 20); perform demo.lookup('hr.degree', 'secondary', 'Secondary school', 30);
  select id into v_job from hr.job where company_id = p_company order by (name ilike '%account%') desc, (name ilike '%sales%') desc, id limit 1;
  select id into v_job2 from hr.job where company_id = p_company and id <> v_job order by (name ilike '%warehouse%') desc, (name ilike '%technician%') desc, id limit 1;
  update hr.job set is_recruiting = true, openings = 1, is_published = true, owner_id = v_hana, contract_kind = 'permanent',
         description = demo.st(p_blueprint, 'recruiting.description', 'You grow a portfolio of accounts in the region and work closely with the project team on fit-out projects.'),
         requirements = 'Three years of B2B sales experience; Dutch, French and English.' where id = v_job;
  update hr.job set is_recruiting = true, openings = 2, is_published = true, owner_id = v_hana, contract_kind = 'permanent',
         description = 'Receiving, picking and preparing customer deliveries in a growing team.', requirements = 'Forklift licence an asset.' where id = v_job2;
  for r in select * from (values
      ('Lotte Vandenbroucke', 'lotte.vandenbroucke@mail.example', 1, 2, 'linkedin', 4300, 4100, 'master', 'hired'),
      ('Yassine El Amrani',   'yassine.elamrani@mail.example',   1, 4, 'website',  4500, null, 'bachelor', 'open'),
      ('Fien Declercq',       'fien.declercq@mail.example',      1, 3, 'referral', 4000, null, 'bachelor', 'open'),
      ('Maxim Verbeke',       'maxim.verbeke@mail.example',      1, 1, 'website',  3900, null, 'bachelor', 'open'),
      ('Oumar Diallo',        'oumar.diallo@mail.example',       2, 3, 'website',  2900, null, 'secondary', 'open'),
      ('Kasper Nilsson',      'kasper.nilsson@mail.example',     2, 2, 'trade_fair', 3000, null, 'secondary', 'open'),
      ('Rania Haddad',        'rania.haddad@mail.example',       2, 1, 'website',  2800, null, 'secondary', 'open'),
      ('Bram Ceulemans',      'bram.ceulemans@mail.example',     1, 2, 'linkedin', 5200, null, 'master', 'refused')) x(name, email, job, stage, source, expected, proposed, degree, outcome) loop
    insert into hr.applicant (company_id, job_id, name, email, phone, stage_id, owner_id, interviewer_ids, department_id, priority, salary_expected, salary_proposed, available_on, degree, source, medium, summary)
    values (p_company, case r.job when 1 then v_job else v_job2 end, r.name, r.email, demo.phone(v_cc), v_stage[r.stage], v_hana, array[v_hana, v_mgr],
            (select department_id from hr.job where id = case r.job when 1 then v_job else v_job2 end), case when r.stage >= 3 then 2 else demo.rint(0, 1) end, r.expected, r.proposed,
            current_date + 30 + demo.rint(0, 60), r.degree, r.source, case r.source when 'website' then 'organic' when 'trade_fair' then 'event' else 'social' end,
            demo.pick(array['Strong first impression, structured answers.', 'Relevant experience in a similar role; checking references.', 'Applied through the careers page; CV attached.']))
    returning id into app;
    perform demo.dated('hr.applicant', app, (current_date - 60 + r.stage * 9)::date);
    v_apps := v_apps + 1;
    if r.outcome = 'hired' then
      v_hired := hr.applicant_hire(app, (current_date + 20)::date, r.proposed);
      update hr.employee set calendar_id = (select calendar_id from hr.employee where id = emps[1]), tz = v_tz, hourly_cost = round(r.proposed / 80, 0), work_email = demo.email_local(r.name) || '@' || v_dom,
             manager_id = (select manager_id from hr.employee where job_id = v_job and id = any(emps) limit 1) where id = v_hired;
    elsif r.outcome = 'refused' then
      perform hr.applicant_refuse(app, 'salary');
    end if;
  end loop;
  insert into hr.person_skill (applicant_id, skill_id, progress)
  select a.id, s.id, 75 from hr.applicant a join hr.skill s on s.name in ('English','Spreadsheets') where a.company_id = p_company and a.status = 'open' and a.id % 2 = 0;

  -- fleet
  perform demo.lookup('hr.vehicle_state', 'new_request', 'New request', 10); perform demo.lookup('hr.vehicle_state', 'registered', 'Registered', 20); perform demo.lookup('hr.vehicle_state', 'downgraded', 'Downgraded', 30);
  perform demo.lookup('hr.service_type', 'maintenance', 'Maintenance', 10); perform demo.lookup('hr.service_type', 'tyres', 'Tyres', 20);
  v_will := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company));
  insert into hr.vehicle (company_id, name, license_plate, brand, model, model_year, category, driver_id, owner_id, state, acquired_on, odometer, fuel_type, transmission, co2, seats, catalog_value)
  values (p_company, 'Ford Transit – installation team', case v_cc when 'BE' then '2-ABC-' || lpad((p_company % 1000)::text, 3, '0') when 'FR' then 'GH-' || lpad((p_company % 1000)::text, 3, '0') || '-KL' when 'GB' then 'BD' || lpad((p_company % 100)::text, 2, '0') || ' WXY' else 'VAN-' || p_company end,
          'Ford', 'Transit L2H2', extract(year from current_date)::int - 3, 'Van', demo.user_party(v_will), v_will, 'registered', current_date - 150, 48210, 'diesel', 'manual', 186, 3, 28500) returning id into veh;
  insert into hr.vehicle_log (vehicle_id, kind, date, odometer, name, state) values (veh, 'odometer', current_date - 150, 41600, 'Acquisition reading', 'done'), (veh, 'odometer', current_date - 10, 48210, 'Monthly reading', 'done');
  insert into hr.vehicle_log (vehicle_id, kind, date, service_type, name, amount, vendor_id, state) values (veh, 'service', current_date - 35, 'maintenance', 'Oil and filters', 312.40, (select party_id from demo.suppliers(p_company) order by idx limit 1), 'done');
  insert into hr.vehicle_log (vehicle_id, kind, period, name, recurring_amount, recurring_frequency, state) values (veh, 'contract', daterange(current_date - 150, current_date + 215), 'Fleet insurance', 89.90, 'monthly', 'running');
  insert into hr.vehicle_log (vehicle_id, kind, date, driver_id, name, state) values (veh, 'assignment', current_date - 150, demo.user_party(v_will), 'Assigned to the warehouse lead', 'done');
  insert into hr.vehicle (company_id, name, license_plate, brand, model, model_year, category, driver_id, owner_id, state, acquired_on, odometer, fuel_type, transmission, co2, seats, catalog_value)
  values (p_company, 'Company car – sales', case v_cc when 'BE' then '1-XYZ-' || lpad((p_company % 1000)::text, 3, '0') when 'FR' then 'FZ-' || lpad((p_company % 1000)::text, 3, '0') || '-MN' when 'GB' then 'LC' || lpad((p_company % 100)::text, 2, '0') || ' QRS' else 'CAR-' || p_company end,
          'Volvo', 'XC40 Recharge', extract(year from current_date)::int - 1, 'SUV', demo.user_party(v_mgr), v_hana, 'registered', current_date - 300, 21400, 'electric', 'automatic', 0, 5, 52900);
  return jsonb_build_object('leave_types', 4, 'allocations', (select count(*) from hr.leave_allocation where employee_id = any(emps)), 'leaves', v_leaves, 'attendances', v_att + 1,
                            'expenses', v_exp, 'applicants', v_apps, 'hired', v_hired is not null, 'vehicles', 2);
end $$;
comment on function demo.seed_hr_ops(bigint, jsonb) is 'Demo module: time-off types, allocations and requests, attendance, expenses through reimbursement, recruitment with a hire and a refusal, vehicles.';

-- ---------------------------------------------------------------------
-- project: customer and internal projects, tasks with stages, assignees,
-- timesheets, dependencies, a status update, milestones per phase and
-- umbrella tasks with sub-tasks.
-- ---------------------------------------------------------------------
create function demo.seed_projects(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  u_mgr bigint := demo.sales_manager(p_company); u_admin bigint := demo.admin(p_company); u_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), u_admin);
  reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); u_sam bigint; u_sue bigint; u_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), u_admin);
  pr bigint; t bigint; r record; k int; st record; e bigint; d date; par bigint; v_tasks int := 0; v_ts int := 0; v_n int := demo.n(p_blueprint, 'projects', 3); v_idx int := 0;
  s_backlog bigint := demo.stage('project.task', 'Backlog', 1); s_prog bigint := demo.stage('project.task', 'In Progress', 2); s_rev bigint := demo.stage('project.task', 'Review', 3);
  s_done bigint := demo.stage('project.task', 'Done', 4, false, true, true);
  p_planned bigint := demo.stage('project.project', 'Planned', 1); p_prog bigint := demo.stage('project.project', 'In Progress', 2); p_closed bigint := demo.stage('project.project', 'Closed', 3, false, true, true);
  techs bigint[]; consultant bigint; cust1 text; cust2 text; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
  t1 text[] := demo.stl(p_blueprint, 'projects.0.tasks', array['Site survey and measurements', 'Space plan: floors 3 and 4', 'Client sign-off on layout', 'Order furniture (120 workstations)', 'Install acoustic panels', 'Assemble sit-stand desks floor 3', 'Assemble sit-stand desks floor 4', 'Meeting room AV installation', 'IT desk setup (docking + monitors)', 'Snag list walkthrough with facility manager', 'Handover and training', 'Final invoice and project close']);
  t2 text[] := demo.stl(p_blueprint, 'projects.1.tasks', array['Kick-off workshop with management', 'Occupancy sensor data analysis', 'Employee survey (450 respondents)', 'Desk-sharing ratio recommendation', 'Ergonomic audit – production offices', 'Budget estimate for phase 2', 'Final report and presentation', 'Proposal for furniture roll-out']);
  ms text[] := demo.stl(p_blueprint, 'projects.0.milestones', array['Design approved', 'Fit-out complete', 'Handover']);
  ms2 text[] := demo.stl(p_blueprint, 'projects.1.milestones', array['Research complete', 'Recommendations delivered']);
  ms3 text[] := demo.stl(p_blueprint, 'projects.2.milestones', array['Showroom ready', 'Launch']);
  t3 text[] := demo.stl(p_blueprint, 'projects.2.tasks', array['Choose new flooring supplier', 'Remove old display furniture', 'Paint and lighting works', 'Install lounge and meeting zones', 'Coffee corner with espresso demo', 'Product labels and QR codes', 'Photo shoot for website', 'Opening event invitations', 'Customer opening evening', 'Snag list']);
begin
  u_sam := coalesce(reps[1], u_mgr); u_sue := coalesce(reps[2], reps[1], u_mgr);
  select array_agg(id) into techs from hr.employee where company_id = p_company and active and (job_title ilike '%technician%' or job_title ilike '%specialist%' or job_title ilike '%operator%');
  if techs is null then select array_agg(id) into techs from (select id from hr.employee where company_id = p_company and active order by id desc limit 3) x; end if;
  select id into consultant from hr.employee where company_id = p_company and active order by (job_title ilike '%consultant%') desc, id limit 1;
  select name into cust1 from demo.customers(p_company) order by idx limit 1;
  select name into cust2 from demo.customers(p_company) where name <> cust1 order by (industry = 'manufacturing') desc, idx limit 1;
  if cust1 is null or techs is null then return jsonb_build_object('projects', 0); end if;

  drop table if exists demo_task;
  create temp table demo_task (project int, name text, stage text, owner text, hours numeric, start_offset int, prio int) on commit drop;
  insert into demo_task values
   (1,t1[1],'Done','maria',6,150,1), (1,t1[2],'Done','maria',16,140,2), (1,t1[3],'Done','maria',2,120,1),
   (1,t1[4],'Done','will',4,110,1), (1,t1[5],'Done','will',28,80,0), (1,t1[6],'Done','will',40,60,1),
   (1,t1[7],'Review','will',36,35,1), (1,t1[8],'In Progress','will',18,20,2), (1,t1[9],'In Progress','sam',22,15,1),
   (1,t1[10],'Backlog','maria',0,-10,0), (1,t1[11],'Backlog','maria',0,-20,0), (1,t1[12],'Backlog','maria',0,-30,0),
   (2,t2[1],'Done','sue',8,100,1), (2,t2[2],'Done','sue',20,90,0), (2,t2[3],'Done','sue',12,75,0),
   (2,t2[4],'Review','sue',14,40,2), (2,t2[5],'In Progress','sue',10,25,1), (2,t2[6],'In Progress','maria',4,12,1),
   (2,t2[7],'Backlog','sue',0,-14,1), (2,t2[8],'Backlog','sue',0,-25,0), (3,t3[1],'Done','admin',3,70,0),
   (3,t3[2],'Done','will',12,55,0), (3,t3[3],'Done','admin',6,45,0), (3,t3[4],'In Progress','will',16,20,1),
   (3,t3[5],'In Progress','will',6,10,0), (3,t3[6],'Review','hana',4,8,0), (3,t3[7],'Backlog','sue',0,-7,0),
   (3,t3[8],'Backlog','maria',0,-15,2), (3,t3[9],'Backlog','maria',0,-28,1), (3,t3[10],'Backlog','will',0,-30,0);
  for r in select * from (values
      (1, cust1 || ' – ' || demo.st(p_blueprint, 'projects.0.name', 'HQ office fit-out'),
          demo.st(p_blueprint, 'projects.0.description', 'Fit-out of floors 3 and 4 of the customer''s headquarters: 120 sit-stand workstations, acoustic treatment, 6 meeting rooms with AV.'), cust1, 'maria', 160, -30, 520::numeric, 'at_risk'),
      (2, cust2 || ' – ' || demo.st(p_blueprint, 'projects.1.name', 'Hybrid workplace study'),
          demo.st(p_blueprint, 'projects.1.description', 'Consulting assignment: hybrid-work policy, desk-sharing ratio and ergonomic audit.'), cust2, 'sue', 110, -25, 160, 'on_track'),
      (3, demo.st(p_blueprint, 'projects.2.name', 'Showroom refurbishment'),
          demo.st(p_blueprint, 'projects.2.description', 'Internal project: new showroom layout at the head office, lounge and coffee demo corner.'), null, 'admin', 75, -30, 120, 'on_track')) p(n, name, descr, cust, owner, started, ends, hours, status)
     where p.n <= v_n loop
    insert into project.project (company_id, name, description, party_id, owner_id, stage_id, visibility, allows_timesheets, billing, starts_on, ends_on, allocated_hours, status)
    values (p_company, r.name, r.descr, (select party_id from demo.customers(p_company) where name = r.cust), case r.owner when 'maria' then u_mgr when 'sue' then u_sue else u_admin end,
            p_prog, case when r.n = 1 then 'portal' else 'employees' end, true, 'none', current_date - r.started, current_date - r.ends, r.hours, r.status)
    returning id into pr;
    insert into project.status_update (project_id, name, status, progress_percent, description, owner_id, date)
    values (pr, 'Monthly update', r.status, case when r.status = 'at_risk' then 55 else 60 end,
            case when r.status = 'at_risk' then demo.st(p_blueprint, 'projects.0.update', 'Floor 4 desks delayed by two weeks: supplier backorder on 180 cm desk frames. Handover moved to early next month.')
                 else 'On schedule. Remaining work is mostly finishing and handover.' end,
            case r.owner when 'maria' then u_mgr when 'sue' then u_sue else u_admin end, current_date - 6);
    k := 0;
    for st in select * from demo_task where project = r.n loop
      k := k + 1;
      d := current_date - st.start_offset;
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, allocated_hours, deadline_at, planned)
      values (pr, p_company, st.name, case st.stage when 'Done' then s_done when 'Review' then s_rev when 'In Progress' then s_prog else s_backlog end,
              case st.stage when 'Done' then 'done' when 'Review' then 'approved' else 'in_progress' end, st.prio, k * 10,
              case st.owner when 'maria' then u_mgr when 'will' then u_will when 'sam' then u_sam when 'sue' then u_sue when 'hana' then u_hana else u_admin end,
              greatest(st.hours, 4) + 4, (d + 14)::timestamptz, tstzrange(d::timestamptz, (d + 10)::timestamptz))
      returning id into t;
      v_tasks := v_tasks + 1;
      if st.stage = 'Done' then update project.task set closed_at = (d + 9)::timestamptz where id = t; end if;
      if st.owner = 'will' then insert into project.task_assignee values (t, u_will) on conflict do nothing; end if;
      if st.hours > 0 then
        e := case when r.n = 2 then consultant when st.owner = 'will' then demo.pickb(techs)
                  else coalesce((select id from hr.employee where company_id = p_company and user_id = case st.owner when 'maria' then u_mgr when 'sam' then u_sam when 'sue' then u_sue when 'hana' then u_hana else u_admin end limit 1), consultant) end;
        while st.hours > 0 loop
          perform project.log_time(t, least(st.hours, demo.rint(2, 8)), demo.pick(array['On site','Preparation','Client meeting','Assembly','Documentation','Coordination with supplier','Travel and setup']),
                                   least(d + demo.rint(0, 9), current_date), e);
          st.hours := st.hours - 8; v_ts := v_ts + 1;
        end loop;
      end if;
    end loop;
    -- dependencies: the last two tasks wait for the one before
    insert into project.task_dependency
    select x.id, x.prev from (select id, lag(id) over (order by sequence) as prev, row_number() over (order by sequence desc) as rn from project.task where project_id = pr) x where x.rn <= 2 and x.prev is not null;
    update project.task set name = name where project_id = pr and id in (select task_id from project.task_dependency);
    -- work breakdown: an umbrella task over the tasks that are really its parts, milestones per phase
    if r.n = 1 then
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.0.umbrella', 'Workstation roll-out (floors 3–4)'), stage_id, 'in_progress', 1, 38, owner_id,
             demo.st(p_blueprint, 'projects.0.umbrella_note', 'Umbrella task: ordering and assembling the 120 workstations.') from project.task where project_id = pr and sequence = 60 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (40, 60, 70);
      insert into project.milestone (project_id, name, deadline) values (pr, ms[1], current_date - 45), (pr, ms[2], current_date + 10), (pr, ms[3], current_date + 30);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr
         and m.name = case when t.sequence <= 30 then ms[1] when t.sequence <= 90 then ms[2] else ms[3] end;
    elsif r.n = 2 then
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.1.umbrella', 'Field research'), stage_id, 'in_progress', 0, 15, owner_id,
             demo.st(p_blueprint, 'projects.1.umbrella_note', 'Umbrella task: everything measured on site before the recommendation.') from project.task where project_id = pr and sequence = 30 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (20, 30, 50);
      insert into project.milestone (project_id, name, deadline) values (pr, ms2[1], current_date - 20), (pr, ms2[2], current_date + 15);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr and m.name = case when t.sequence <= 50 then ms2[1] else ms2[2] end;
    else
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.2.umbrella', 'Opening event'), stage_id, 'in_progress', 1, 75, owner_id,
             demo.st(p_blueprint, 'projects.2.umbrella_note', 'Umbrella task: invitations and the customer opening evening.') from project.task where project_id = pr and sequence = 90 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (80, 90);
      insert into project.milestone (project_id, name, deadline) values (pr, ms3[1], current_date + 5), (pr, ms3[2], current_date + 20);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr and m.name = case when t.sequence <= 60 then ms3[1] else ms3[2] end;
    end if;
    v_tasks := v_tasks + 1;
  end loop;
  -- a milestone whose every task is done has been reached
  update project.milestone ms set reached_at = x.done_at
    from (select m.id, coalesce(max(t.closed_at), now()) as done_at from project.milestone m join project.project p on p.id = m.project_id join project.task t on t.milestone_id = m.id
           where p.company_id = p_company group by m.id having bool_and(t.state = 'done')) x where x.id = ms.id;
  -- a project template, ready to copy for the next customer project
  insert into project.project (company_id, name, description, owner_id, stage_id, is_template, allows_timesheets, billing)
  values (p_company, demo.st(p_blueprint, 'template.name', 'Template – office fit-out'), demo.st(p_blueprint, 'template.description', 'Standard task list for a fit-out project.'), u_mgr, p_planned, true, true, 'none') returning id into pr;
  insert into project.task (project_id, company_id, name, stage_id, sequence, allocated_hours, is_template)
  select pr, p_company, x.name, s_backlog, x.seq * 10, x.hours, true
    from unnest(demo.stl(p_blueprint, 'template.tasks', array['Site survey', 'Space plan', 'Customer sign-off', 'Order and delivery', 'Installation', 'Handover']), array[8, 16, 2, 4, 40, 4]) with ordinality x(name, hours, seq);
  drop table demo_task;
  return jsonb_build_object('projects', v_n, 'tasks', v_tasks, 'timesheets', v_ts, 'milestones', (select count(*) from project.milestone m join project.project p on p.id = m.project_id where p.company_id = p_company), 'templates', 1);
end $$;
comment on function demo.seed_projects(bigint, jsonb) is 'Demo module: customer and internal projects with tasks, sub-tasks, milestones, dependencies, timesheets, a status update and a template.';

-- the first active variant of a product of the company by name (NULL when the catalogue has no such product)
create function demo.variant_named(p_company bigint, p_name text) returns bigint language sql stable as $$
  select va.id from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.name = p_name order by va.id limit 1
$$;
-- run a statement as an application user (for actions that act "as the current user"), then back to maintenance mode
create function demo.as_user(p_user bigint) returns void language sql as $$ select set_config('app.user_id', coalesce(p_user::text, ''), true) $$;

-- ---------------------------------------------------------------------
-- mfg: a kit and two manufactured products with their bills of materials,
-- work centres and routings, production orders in every state (with work
-- orders started and finished, a partial completion with its backorder),
-- an unbuild, repairs, equipment and maintenance requests.
-- ---------------------------------------------------------------------
create function demo.seed_mfg(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse := demo.warehouse(p_company); v_shared boolean := demo.shared(p_blueprint); v_cid bigint; v_unit bigint := demo.unit('Unit');
  cheap bigint[]; v_kit bigint; v_booth bigint; v_box bigint; v_frame bigint; v_kit_v bigint; v_booth_v bigint; v_box_v bigint; v_frame_v bigint;
  wc_asm bigint; wc_pack bigint; b_kit bigint; b_booth bigint; b_box bigint; op1 bigint; op2 bigint; op3 bigint; op4 bigint;
  v_plant bigint; v_line bigint; v_line2 bigint; wc_uph bigint; wc_cnc bigint; wc_edg bigint; wc_rpr bigint; sh_m bigint; sh_a bigint; eq_saw bigint; eq_lbl bigint; v_scrap bigint; v_dt int := 0; v_out int := 0; wo2 record;
  c_desk bigint; c_chair bigint; c_arm bigint; c_panel bigint; c_dock bigint; c_note bigint; c_pen bigint; c_org bigint; c_head bigint;
  mo bigint; wo record; v_back bigint; v_mos int := 0; v_ub bigint; rep bigint; eq bigint; v_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company));
  v_admin bigint := demo.admin(p_company); st_new bigint; st_prog bigint; st_done bigint; st_scrap bigint; v_cust bigint; v_sup bigint; m bigint; v_cat bigint; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
  v_mo_names text[] := '{}';
  v_own boolean := jsonb_typeof(p_blueprint -> 'floor') = 'object';   -- a floor described for this business
  v_price numeric := coalesce((p_blueprint #>> '{floor,made,price}')::numeric, 3490); v_batch_price numeric := coalesce((p_blueprint #>> '{floor,batch,price}')::numeric, 249);
  v_made text := demo.fl(p_blueprint, 'made.name', 'Acoustic Phone Booth'); v_batch text := demo.fl(p_blueprint, 'batch.name', 'Onboarding Welcome Box');
  v_machine text := demo.fl(p_blueprint, 'machines.0', 'Panel saw'); v_printer text := demo.fl(p_blueprint, 'machines.1', 'Label printer – dock');
  v_tz text := case demo.bp(p_blueprint, 'company.country', 'BE') when 'FR' then 'Europe/Paris' when 'GB' then 'Europe/London' when 'LU' then 'Europe/Luxembourg'
                                                                  when 'NL' then 'Europe/Amsterdam' else 'Europe/Brussels' end;
begin
  if w.id is null then return jsonb_build_object('production_orders', 0); end if;
  v_cid := case when v_shared then null else p_company end;
  select party_id into v_cust from demo.customers(p_company) order by idx limit 1;
  select party_id into v_sup from demo.suppliers(p_company) order by idx limit 1;
  select array_agg(va.id order by p.sales_price) into cheap from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.is_stocked;
  if cheap is null then return jsonb_build_object('production_orders', 0); end if;
  -- components: the Northwind items when they exist, else the cheapest goods of the catalogue
  c_desk  := coalesce(demo.variant_named(p_company, 'SitStand Electric Desk'), cheap[1]);
  c_chair := coalesce(demo.variant_named(p_company, 'ErgoFlex Office Chair'), cheap[2]);
  c_arm   := coalesce(demo.variant_named(p_company, 'Dual Monitor Arm'), cheap[3]);
  c_panel := coalesce(demo.variant_named(p_company, 'Acoustic Wall Panel 120 x 60'), cheap[1]);
  c_dock  := coalesce(demo.variant_named(p_company, 'USB-C Docking Station'), cheap[2]);
  c_note  := coalesce(demo.variant_named(p_company, 'Notebook A5 Dotted'), cheap[1]);
  c_pen   := coalesce(demo.variant_named(p_company, 'Ballpoint Pens Blue (box of 50)'), cheap[2]);
  c_org   := coalesce(demo.variant_named(p_company, 'Desk Organiser Bamboo'), cheap[3]);
  c_head  := coalesce(demo.variant_named(p_company, 'Noise-Cancelling Headset'), cheap[1]);
  select id into v_cat from catalog.category where name = 'Office Furniture' and (company_id is null or company_id = p_company) order by id limit 1;
  if v_cat is null then select id into v_cat from catalog.category where name = 'Products' and (company_id is null or company_id = p_company) order by id limit 1; end if;

  -- products made here: a kit sold as its components, a booth assembled to order, a welcome box packed in batches, a purchased frame kit
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_published, company_id, extra)
  values (demo.fl(p_blueprint, 'bundle', 'Hybrid Desk Bundle'), 'goods', false, v_cat, v_unit, 1190,
          case when v_own then 'Three of our products, delivered as one set.' else 'Sit-stand desk, ergonomic chair and dual monitor arm, delivered as one bundle.' end, true, false, true, v_cid, '{"warranty_years": 5}') returning id into v_kit;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_published, weight, company_id, extra)
  values (v_made, 'goods', true, v_cat, v_unit, v_price, demo.fl(p_blueprint, 'made.description', 'Single-person acoustic booth assembled in our workshop: felt panels, ventilated frame, connected worktop.'),
          true, false, true, case when v_own then null else 95 end, v_cid, '{"warranty_years": 5, "eco_label": true}') returning id into v_booth;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_pos_available, weight, company_id)
  values (v_batch, 'goods', true, (select id from catalog.category where name in ('Office Supplies','Products') and (company_id is null or company_id = p_company) order by (name = 'Office Supplies') desc, id limit 1), v_unit, v_batch_price,
          demo.fl(p_blueprint, 'batch.description', 'Everything a new colleague needs on day one, packed by our team.'), true, false, true, case when v_own then null else 2.4 end, v_cid) returning id into v_box;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, can_sell, can_purchase, weight, company_id)
  values (demo.fl(p_blueprint, 'made.component', 'Booth frame & door kit'), 'goods', true, v_cat, v_unit, 0, false, true, case when v_own then null else 38 end, v_cid) returning id into v_frame;
  update catalog.variant set sku = case when v_own then 'MFG-KIT' else 'MFG-KIT-DESK' end, cost = 0 where product_id = v_kit returning id into v_kit_v;
  update catalog.variant set sku = case when v_own then 'MFG-MADE' else 'MFG-BOOTH-1P' end, cost = case when v_own then round(v_price * 0.54) else 1900 end, barcode = demo.ean13(id) where product_id = v_booth returning id into v_booth_v;
  update catalog.variant set sku = case when v_own then 'MFG-BATCH' else 'MFG-BOX-WLC' end, cost = case when v_own then round(v_batch_price * 0.48, 2) else 120 end, barcode = demo.ean13(id) where product_id = v_box returning id into v_box_v;
  update catalog.variant set sku = 'CMP-FRAME-KIT', cost = case when v_own then round(v_price * 0.14) else 480 end, barcode = demo.ean13(id) where product_id = v_frame returning id into v_frame_v;
  if v_sup is not null then
    insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days, sequence, supplier_sku) values (v_sup, v_frame, case when v_own then round(v_price * 0.14) else 480 end, (select id from core.currency where code = 'EUR'), 0, 21, 1, 'FRM-KIT-01');
  end if;
  m := inventory.adjust(v_frame_v, w.stock_location_id, 14, null, 'Opening inventory'); perform demo.dated('inventory.movement', m, (current_date - 366)::date);

  -- work centres and bills of materials
  insert into mfg.work_center (company_id, name, code, capacity, efficiency_percent, cost_per_hour, setup_minutes, cleanup_minutes, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.0.name', 'Assembly line'), demo.fl(p_blueprint, 'lines.0.stations.0.code', 'ASM'), 2, 95, 60, 15, 10, 85) returning id into wc_asm;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, setup_minutes, cleanup_minutes) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.2.name', 'Packing station'), demo.fl(p_blueprint, 'lines.0.stations.2.code', 'PCK'), 1, 35, 5, 5) returning id into wc_pack;
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id) values (p_company, v_kit, case when v_own then 'BOM-KIT' else 'BOM-KIT-DESK' end, 'kit', 1, v_unit) returning id into b_kit;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence) values (b_kit, c_desk, 1, v_unit, 10), (b_kit, c_chair, 1, v_unit, 20), (b_kit, c_arm, 1, v_unit, 30);
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id, consumption, lead_days) values (p_company, v_booth, case when v_own then 'BOM-MADE' else 'BOM-BOOTH' end, 'manufacture', 1, v_unit, 'warning', 5) returning id into b_booth;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.0', 'Frame assembly'), wc_asm, 10, 90, case when v_own then null else 'Bolt the frame kit, fit the door and the ventilation unit.' end) returning id into op1;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.1', 'Panel mounting'), wc_asm, 20, 60, case when v_own then null else 'Mount six felt panels, cable the worktop.' end) returning id into op2;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.2', 'Quality check'), wc_asm, 30, 20, case when v_own then null else 'Door seal, light, ventilation, acoustic test.' end) returning id into op3;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence, operation_id) values (b_booth, v_frame_v, 1, v_unit, 10, op1), (b_booth, c_panel, 6, v_unit, 20, op2), (b_booth, c_dock, 1, v_unit, 30, op2);
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id, consumption) values (p_company, v_box, case when v_own then 'BOM-BATCH' else 'BOM-BOX-10' end, 'manufacture', 10, v_unit, 'strict') returning id into b_box;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes) values (b_box, demo.fl(p_blueprint, 'batch.step', 'Packing'), wc_pack, 10, 40) returning id into op4;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence, operation_id) values (b_box, c_note, 10, v_unit, 10, op4), (b_box, c_pen, 10, v_unit, 20, op4), (b_box, c_org, 10, v_unit, 30, op4), (b_box, c_head, 10, v_unit, 40, op4);
  insert into mfg.bom_byproduct (bom_id, variant_id, quantity, unit_id, cost_share_percent) select b_booth, va.id, 1, v_unit, 2 from catalog.variant va where va.id = c_org and c_org <> c_dock limit 1;

  -- production orders: done (with work orders started and finished), partially done with a backorder, in progress, confirmed, draft, cancelled
  for mo in select * from unnest(array[1, 2, 3, 4, 5, 6, 7]) loop
    insert into mfg.production_order (company_id, variant_id, quantity, bom_id, warehouse_id, planned_start, deadline_at, owner_id, origin, priority, note)
    values (p_company, case when mo in (1, 3, 5, 7) then v_booth_v else v_box_v end, case mo when 1 then 2 when 2 then 25 when 3 then 1 when 4 then 30 when 5 then 3 when 6 then 20 else 1 end,
            case when mo in (1, 3, 5, 7) then b_booth else b_box end, w.id,
            (current_date - (array[200, 150, 90, 10, -7, -20, 120])[mo])::timestamptz + interval '8 hours', (current_date - (array[195, 145, 85, 5, -12, -25, 115])[mo])::timestamptz,
            v_will, case mo when 1 then 'Showroom order' when 3 then 'Customer order' when 5 then case when v_own then 'Customer order (3 units)' else 'Customer order (3 booths)' end else null end, case when mo = 5 then 1 else 0 end,
            case mo when 7 then 'Cancelled: customer changed the colour, re-planned as a new order.' when 2 then case when v_own then 'First batch; 5 postponed for missing ' || (select p.name from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = c_head) || '.'
                                     else 'First batch of welcome boxes; 5 postponed for missing headsets.' end end)
    returning id into m;
    perform demo.dated('mfg.production_order', m, (current_date - (array[200, 150, 90, 10, -7, -20, 120])[mo])::date);
    v_mos := v_mos + 1;
    continue when mo = 6;                      -- stays draft
    perform mfg.production_confirm(m);
    if mo = 7 then perform mfg.production_cancel(m); continue; end if;
    continue when mo = 5;                      -- confirmed, components reserved, planned next week
    if mo = 4 then                             -- in progress: the first operation has started
      for wo in select id from mfg.work_order where production_id = m order by sequence limit 1 loop perform mfg.work_order_start(wo.id); end loop;
      insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason) values (wc_pack, v_will, now() - interval '3 hours', now() - interval '2 hours 20 minutes', 'availability', case when v_own then 'Waiting for ' || (select p.name from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = c_head) || ' from receiving' else 'Waiting for headsets from receiving' end);
      continue;
    end if;
    for wo in select id from mfg.work_order where production_id = m order by sequence loop
      perform mfg.work_order_start(wo.id); perform mfg.work_order_stop(wo.id, true);
    end loop;
    if mo = 2 then
      v_back := mfg.production_done(m, 20, 'BOX-' || to_char(current_date - 150, 'YYMM') || '-A');   -- 20 of 25: the rest becomes a backorder
      perform demo.dated('mfg.production_order', v_back, (current_date - 148)::date);
      v_mos := v_mos + 1;
    else
      perform mfg.production_done(m, null, 'PB-' || to_char(current_date - (array[200, 150, 90])[mo], 'YYMM') || '-' || lpad(mo::text, 3, '0'));
    end if;
    v_mo_names := array_append(v_mo_names, (select name from mfg.production_order where id = m));
  end loop;
  -- one booth was dismantled for the showroom move
  v_ub := mfg.unbuild(v_booth_v, 1, w.stock_location_id, b_booth);
  perform demo.dated('mfg.production_order', v_ub, (current_date - 60)::date);

  -- repairs: a customer's chair under warranty (done), one waiting for parts
  insert into mfg.repair_order (company_id, party_id, variant_id, quantity, location_id, under_warranty, owner_id, scheduled_at, note)
  values (p_company, v_cust, c_chair, 1, w.stock_location_id, true, v_will, (current_date - 45)::timestamptz + interval '9 hours', case when v_own then 'Returned under warranty; the faulty part replaced.' else 'Gas lift lost pressure; replaced under warranty.' end) returning id into rep;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, repair_order_id, repair_part_action, origin)
  values (p_company, c_arm, v_unit, 1, w.stock_location_id, inventory.virtual_location('production', p_company), rep, 'add', 'Repair part');
  perform mfg.repair_set_state(rep, 'confirmed'); perform mfg.repair_set_state(rep, 'under_repair'); perform mfg.repair_set_state(rep, 'done');
  perform demo.dated('mfg.repair_order', rep, (current_date - 45)::date);
  insert into mfg.repair_order (company_id, party_id, variant_id, quantity, location_id, under_warranty, owner_id, scheduled_at, note)
  select p_company, c.party_id, c_desk, 1, w.stock_location_id, false, v_will, (current_date + 4)::timestamptz + interval '9 hours', case when v_own then 'Customer reports a fault; quote sent for the repair.' else 'Desk motor noisy; quote sent for the controller.' end
    from demo.customers(p_company) c order by idx desc limit 1 returning id into rep;
  perform mfg.repair_set_state(rep, 'confirmed');
  perform demo.dated('mfg.repair_order', rep, (current_date - 3)::date);

  -- equipment and maintenance
  st_new := demo.stage('mfg.maintenance_request', 'New request', 1); st_prog := demo.stage('mfg.maintenance_request', 'In progress', 2);
  st_done := demo.stage('mfg.maintenance_request', 'Repaired', 3, false, true, true); st_scrap := demo.stage('mfg.maintenance_request', 'Scrap', 4, false, true, true);
  insert into mfg.equipment (company_id, name, category, serial_no, model, work_center_id, owner_id, technician_id, team, vendor_id, location, cost, effective_on, warranty_until, expected_mtbf_days)
  values (p_company, 'Forklift Linde E16', 'Warehouse', 'LND-E16-' || (4000 + p_company), 'E16', null, v_will, v_will, 'Warehouse', v_sup, 'Warehouse – dock', 24900, current_date - 900, current_date - 170, 180) returning id into eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, description)
  values (p_company, 'Hydraulic leak on the mast', eq, 'corrective', st_prog, 2, v_will, v_will, 'Warehouse', (current_date - 2)::timestamptz + interval '14 hours', 3, 'Oil under the mast after the morning shift; forklift taken out of service.');
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, closed_at, description)
  values (p_company, 'Annual inspection', eq, 'preventive', st_done, 1, v_will, v_admin, 'Warehouse', (current_date - 120)::timestamptz + interval '9 hours', 2, (current_date - 120)::timestamptz + interval '11 hours', 'Statutory inspection passed.');
  insert into mfg.equipment (company_id, name, category, serial_no, model, work_center_id, owner_id, technician_id, team, location, cost, effective_on, expected_mtbf_days)
  values (p_company, v_machine, 'Workshop', 'PS-' || (7100 + p_company), case when v_own then null else 'Altendorf F45' end, wc_asm, v_will, v_will, 'Workshop', 'Workshop', 18500, current_date - 600, 365) returning id into eq;
  eq_saw := eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, work_center_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, rrule, description)
  values (p_company, case when v_own then 'Quarterly service and calibration' else 'Quarterly blade change and calibration' end, eq, wc_asm, 'preventive', st_new, 1, v_will, v_will, 'Workshop', (current_date + 12)::timestamptz + interval '8 hours', 2, 'FREQ=MONTHLY;INTERVAL=3', 'Recurring preventive maintenance.');
  insert into mfg.equipment (company_id, name, category, serial_no, model, owner_id, technician_id, team, location, cost, effective_on)
  values (p_company, v_printer, case when v_own then 'Workshop' else 'IT' end, 'ZBR-' || (300 + p_company), case when v_own then null else 'Zebra ZT411' end, v_will, v_will, 'Warehouse', 'Warehouse – dock', 1290, current_date - 400) returning id into eq;
  eq_lbl := eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, description)
  values (p_company, case when v_own then 'Intermittent fault, to inspect' else 'Labels smudged, print head to clean' end, eq, 'corrective', st_new, 0, v_will, v_will, 'Warehouse',
          case when v_own then 'Stops now and then during the shift.' else 'Every third label is unreadable.' end);
  insert into mfg.equipment (company_id, name, category, serial_no, model, owner_id, technician_id, team, location, cost, effective_on, warranty_until, scrapped_on, active)
  values (p_company, case when v_own then v_machine || ' (old)' else 'Espresso machine – showroom (old)' end, case when v_own then 'Workshop' else 'Showroom' end, 'ESP-' || (20 + p_company),
          case when v_own then null else 'Jura X8' end, v_admin, v_will, case when v_own then 'Workshop' else 'Facilities' end, case when v_own then 'Workshop' else 'Showroom' end,
          2400, current_date - 1500, current_date - 770, current_date - 30, false) returning id into eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, closed_at, description)
  values (p_company, case when v_own then 'Worn out – beyond economic repair' else 'Boiler failure – beyond economic repair' end, eq, 'corrective', st_scrap, 1, v_admin, v_admin,
          case when v_own then 'Workshop' else 'Facilities' end, (current_date - 30)::timestamptz + interval '16 hours',
          case when v_own then 'Replaced by the new ' || lower(v_machine) || '.' else 'Replaced by the Espresso Machine Pro from stock.' end);
  -- the plant floor: one plant in Brussels time with a line the two stations sit on, two shifts, the reasons a station stops
  insert into mfg.plant (company_id, name, code, warehouse_id, timezone, address) values (p_company, demo.fl(p_blueprint, 'plant.name', 'Antwerp plant'), demo.fl(p_blueprint, 'plant.code', 'ANT'), w.id, v_tz,
          demo.fl(p_blueprint, 'plant.city', 'Noorderlaan 140, 2030 Antwerpen')) returning id into v_plant;
  insert into mfg.production_line (company_id, plant_id, name, code, sequence) values (p_company, v_plant, demo.fl(p_blueprint, 'lines.0.name', 'Booth line'), 'L1', 10) returning id into v_line;
  update mfg.work_center set line_id = v_line, sequence = 10 where id = wc_asm;
  update mfg.work_center set line_id = v_line, sequence = 20 where id = wc_pack;
  update mfg.equipment set work_center_id = wc_pack where id = eq_lbl;
  -- the rest of the floor: upholstery between assembly and packing, a panel line feeding it, and a repair bench off any line
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.1.name', 'Upholstery'), demo.fl(p_blueprint, 'lines.0.stations.1.code', 'UPH'), 1, 45, v_line, 15, 80) returning id into wc_uph;
  insert into mfg.production_line (company_id, plant_id, name, code, sequence) values (p_company, v_plant, demo.fl(p_blueprint, 'lines.1.name', 'Panel line'), 'L2', 20) returning id into v_line2;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.1.stations.0.name', 'CNC router'), demo.fl(p_blueprint, 'lines.1.stations.0.code', 'CNC'), 1, 80, v_line2, 10, 85) returning id into wc_cnc;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.1.stations.1.name', 'Edge bander'), demo.fl(p_blueprint, 'lines.1.stations.1.code', 'EDG'), 1, 50, v_line2, 20, 85) returning id into wc_edg;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, plant_id) values (p_company, demo.fl(p_blueprint, 'workshop.name', 'Repair bench'), demo.fl(p_blueprint, 'workshop.code', 'RPR'), 1, 40, v_plant) returning id into wc_rpr;
  insert into mfg.shift (company_id, plant_id, name, code, start_time, end_time) values (p_company, v_plant, 'Morning', 'M', '06:00', '14:00') returning id into sh_m;
  insert into mfg.shift (company_id, plant_id, name, code, start_time, end_time) values (p_company, v_plant, 'Afternoon', 'A', '14:00', '22:00') returning id into sh_a;
  insert into mfg.downtime_reason (company_id, code, name, category, planned) values
    (p_company, 'BRK', 'Breakdown', 'breakdown', false), (p_company, 'CHG', 'Changeover', 'changeover', false), (p_company, 'MAT', 'Waiting for material', 'material', false),
    (p_company, 'NOP', 'No operator', 'no_operator', false), (p_company, 'PM', 'Planned maintenance', 'planned', true), (p_company, 'OTH', 'Other', 'other', false);
  -- the wait for headsets at packing, now with its reason and shift; a changeover yesterday; a saw breakdown last week that took two hours
  update mfg.time_log t set reason_id = (select id from mfg.downtime_reason where company_id = p_company and code = 'MAT'), shift_id = mfg.shift_at(t.started_at, v_plant, p_company)
   where t.work_center_id = wc_pack and t.loss_type = 'availability';
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, shift_id)
  values (wc_asm, v_will, (current_date - 1)::timestamptz + interval '13 hours 35 minutes', (current_date - 1)::timestamptz + interval '14 hours', 'availability', case when v_own then 'Changeover to ' || v_batch else 'Booth to box change' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'CHG'), sh_m);
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, equipment_id, shift_id)
  values (wc_asm, v_will, (current_date - 6)::timestamptz + interval '9 hours 10 minutes', (current_date - 6)::timestamptz + interval '11 hours 15 minutes', 'availability', case when v_own then 'Fault on the ' || lower(v_machine) else 'Blade guard sensor fault' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'BRK'), eq_saw, sh_m);
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, shift_id)
  values (wc_asm, v_will, (current_date - 13)::timestamptz + interval '6 hours', (current_date - 13)::timestamptz + interval '8 hours', 'planned', case when v_own then 'Quarterly service' else 'Quarterly blade change' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'PM'), sh_m);
  v_dt := 4;
  -- the finished operations ran on the day their order was planned, in the morning shift, a little slower than standard
  update mfg.time_log t set started_at = s.day + interval '8 hours', ended_at = s.day + interval '8 hours' + make_interval(mins => round(s.expected_minutes * 1.1)::int),
                            shift_id = sh_m
    from (select x.id as work_order_id, x.expected_minutes, coalesce(p.planned_start, p.created_at)::date::timestamptz as day
            from mfg.work_order x join mfg.production_order p on p.id = x.production_id where p.company_id = p_company and x.state = 'done') s
   where t.work_order_id = s.work_order_id;
  update mfg.work_order x set started_at = t.started_at, finished_at = t.ended_at, actual_minutes = round(extract(epoch from t.ended_at - t.started_at) / 60.0, 2)
    from mfg.time_log t where t.work_order_id = x.id and x.state = 'done';
  -- today: the assembly line started the next booth's frame an hour ago; packing ran until the headsets ran out
  for wo2 in select x.id from mfg.work_order x join mfg.production_order p on p.id = x.production_id
             where p.company_id = p_company and x.work_center_id = wc_asm and x.state in ('pending', 'ready') and p.state = 'confirmed' order by p.id, x.sequence limit 1 loop
    perform mfg.work_order_start(wo2.id);
    update mfg.time_log set started_at = now() - interval '55 minutes', user_id = v_will, shift_id = mfg.shift_at(now(), v_plant, p_company) where work_order_id = wo2.id and ended_at is null;
    update mfg.work_order set started_at = now() - interval '55 minutes' where id = wo2.id;
    perform mfg.work_order_output(wo2.id, 1, 0, null, case when v_own then 'First unit of the order' else 'First frame of the order' end);
    update mfg.output_log set at = now() - interval '20 minutes', shift_id = mfg.shift_at(now(), v_plant, p_company) where work_order_id = wo2.id;
  end loop;
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id)
  values (wc_pack, v_will, now() - interval '5 hours', now() - interval '3 hours', 'productive', sh_m);
  -- the assembly line ran before yesterday's changeover and before last week's breakdown
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id) values
    (wc_asm, v_will, (current_date - 1)::timestamptz + interval '8 hours', (current_date - 1)::timestamptz + interval '13 hours 30 minutes', 'productive', sh_m),
    (wc_asm, v_will, (current_date - 6)::timestamptz + interval '6 hours 30 minutes', (current_date - 6)::timestamptz + interval '9 hours 5 minutes', 'productive', sh_m),
    (wc_asm, v_will, (current_date - 6)::timestamptz + interval '11 hours 20 minutes', (current_date - 6)::timestamptz + interval '14 hours', 'productive', sh_m);
  -- what the finished operations made: their quantity, with a little scrap at assembly
  select id into v_scrap from core.lookup where scope = 'inventory.scrap_reason' order by id limit 1;
  for wo2 in select x.id, x.work_center_id, x.finished_at, p.quantity, x.sequence from mfg.work_order x join mfg.production_order p on p.id = x.production_id
             where p.company_id = p_company and x.state = 'done' loop
    insert into mfg.output_log (work_order_id, work_center_id, user_id, shift_id, at, good_qty, scrap_qty, scrap_reason_id, note)
    values (wo2.id, wo2.work_center_id, v_will, mfg.shift_at(coalesce(wo2.finished_at, now()), v_plant, p_company), coalesce(wo2.finished_at, now()),
            wo2.quantity, case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then 1 else 0 end, case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then v_scrap end,
            case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then case when v_own then 'One ' || lower(demo.fl(p_blueprint, 'made.component', 'part')) || ' damaged in transport' else 'One frame kit bent in transport' end end);
    update mfg.work_order set produced_qty = wo2.quantity, scrap_qty = case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then 1 else 0 end where id = wo2.id;
    v_out := v_out + 1;
  end loop;
  -- the rest of the floor today: upholstery ran, then stopped for its scheduled service; the router ran, then began a
  -- changeover to oak panels; the edge bander ran and now waits; the repair bench has nothing on it
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id) values
    (wc_uph, v_will, now() - interval '3 hours', now() - interval '25 minutes', 'productive', sh_m),
    (wc_cnc, v_will, now() - interval '4 hours', now() - interval '1 hour 10 minutes', 'productive', sh_m),
    (wc_cnc, v_will, now() - interval '1 hour 10 minutes', now() - interval '50 minutes', 'availability', sh_m),
    (wc_cnc, v_will, now() - interval '50 minutes', now() - interval '12 minutes', 'productive', sh_m),
    (wc_edg, v_will, now() - interval '3 hours 30 minutes', now() - interval '40 minutes', 'productive', sh_m);
  update mfg.time_log set reason_id = (select id from mfg.downtime_reason where company_id = p_company and code = 'MAT'), reason = demo.fl(p_blueprint, 'stops.material', 'Waiting for MDF sheets')
   where work_center_id = wc_cnc and loss_type = 'availability' and ended_at is not null and started_at > now() - interval '2 hours';
  perform mfg.downtime_start(wc_uph, 'PM', demo.fl(p_blueprint, 'stops.planned', 'Sewing machine service, as scheduled'));
  update mfg.time_log set started_at = now() - interval '25 minutes', user_id = v_will where work_center_id = wc_uph and ended_at is null;
  perform mfg.downtime_start(wc_cnc, 'CHG', demo.fl(p_blueprint, 'stops.changeover', 'Switching to 18 mm oak panels'));
  update mfg.time_log set started_at = now() - interval '12 minutes', user_id = v_will where work_center_id = wc_cnc and ended_at is null;
  v_dt := v_dt + 3;
  -- and right now: the label printer at packing has failed (the breakdown-response workflow picks this up when seeded)
  perform mfg.downtime_start(wc_pack, 'BRK', demo.fl(p_blueprint, 'stops.breakdown', 'Label printer jams every second label'), eq_lbl);
  update mfg.time_log set started_at = now() - interval '35 minutes', user_id = v_will where work_center_id = wc_pack and ended_at is null and loss_type = 'availability';
  v_dt := v_dt + 1;

  return jsonb_build_object('products', 4, 'boms', 3, 'work_centers', 6, 'plants', 1, 'lines', 2, 'shifts', 2, 'downtime_logs', v_dt, 'output_logs', v_out, 'production_orders', v_mos, 'done', (select count(*) from mfg.production_order where company_id = p_company and state = 'done' and kind = 'manufacture'),
                            'work_orders', (select count(*) from mfg.work_order w2 join mfg.production_order p on p.id = w2.production_id where p.company_id = p_company), 'unbuilds', 1, 'repairs', 2,
                            'equipment', 4, 'maintenance_requests', 5);
end $$;
comment on function demo.seed_mfg(bigint, jsonb) is 'Demo module: BoMs (kit and manufactured), work centres, production orders through completion with a backorder, an unbuild, repairs, equipment and maintenance.';

-- ---------------------------------------------------------------------
-- pos: payment methods, screen categories, the showroom register, a closed
-- session (tickets paid in cash and by card, one invoiced, one refunded,
-- cash difference) posted to the books, and today's open session.
-- ---------------------------------------------------------------------
create function demo.seed_pos(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse := demo.warehouse(p_company); pm_cash bigint; pm_card bigint; pm_acct bigint; cfg bigint; ses bigint; o bigint; i int; k int; v_n int := demo.n(p_blueprint, 'pos_tickets', 20);
  items bigint[]; cat_cof bigint; cat_sup bigint; v_lines jsonb; v_total numeric; v_cash boolean; v_party bigint; v_day date; v_cashj accounting.journal; v_tickets int := 0; v_refund bigint; v_invoiced int := 0;
  contacts bigint[]; v_team bigint; v_entry bigint; v_rec int := 0; v_cashier bigint := coalesce(demo.user_by_role(p_company, 'pos_user'), demo.admin(p_company)); r record;
begin
  if w.id is null then return jsonb_build_object('tickets', 0); end if;
  perform demo.as_user(v_cashier);   -- sessions and tickets belong to the cashier who opened them
  select j.* into v_cashj from accounting.journal j where j.id = demo.journal(p_company, 'CSH');
  insert into pos.payment_method (company_id, name, kind, journal_id, sequence) values (p_company, 'Cash', 'cash', v_cashj.id, 10) returning id into pm_cash;
  insert into pos.payment_method (company_id, name, kind, journal_id, terminal, sequence) values (p_company, 'Card terminal', 'bank', demo.journal(p_company, 'BNK'), 'adyen', 20) returning id into pm_card;
  insert into pos.payment_method (company_id, name, kind, sequence) values (p_company, 'Customer account', 'pay_later', 30) returning id into pm_acct;
  if jsonb_typeof(p_blueprint #> '{story,pos,categories}') = 'array' then
    -- the business's own screen categories, each with the products it files there: the till sells those and nothing else,
    -- one product per name (a product made in the workshop may share its name with the catalogue's)
    update catalog.product set is_pos_available = false where id in (select id from demo.products(p_company));
    for r in select x ->> 'name' as name, x -> 'products' as products, ord from jsonb_array_elements(p_blueprint #> '{story,pos,categories}') with ordinality x(x, ord) loop
      insert into pos.category (name, sequence, color) values (r.name, r.ord * 10, (r.ord * 3 % 10)::smallint) returning id into cat_cof;
      update catalog.product p set is_pos_available = true, pos_category_ids = array[cat_cof]
       where p.id in (select min(id) from demo.products(p_company) group by name) and p.name in (select jsonb_array_elements_text(r.products));
    end loop;
  elsif p_blueprint ? 'products' then
    -- a business of its own without a story: its goods, under a name that fits any trade
    insert into pos.category (name, sequence, color) values ('Products', 10, 2) returning id into cat_cof;
    update catalog.product p set is_pos_available = true, pos_category_ids = array[cat_cof]
     where p.id in (select id from demo.products(p_company)) and p.can_sell and p.kind = 'goods';
  else
    insert into pos.category (name, sequence, color) values ('Coffee & tea', 10, 2) returning id into cat_cof;
    insert into pos.category (name, sequence, color) values ('Office supplies', 20, 5) returning id into cat_sup;
    update catalog.product p set is_pos_available = true, pos_category_ids = array[case when c.name = 'Coffee & Pantry' then cat_cof else cat_sup end]
      from catalog.category c where c.id = p.category_id and p.id in (select id from demo.products(p_company)) and (p.is_pos_available or c.name in ('Coffee & Pantry','Office Supplies')) and p.kind = 'goods';
  end if;
  select array_agg(va.id order by va.id) into items from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.is_pos_available and p.sales_price < 800;
  if items is null then select array_agg(va.id order by p.sales_price) into items from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind = 'goods' limit 8; end if;
  if items is null then return jsonb_build_object('tickets', 0); end if;   -- a services business has nothing to sell over the counter
  update catalog.product set is_pos_available = true where id in (select product_id from catalog.variant where id = any(items));
  select id into v_team from crm.team where company_id = p_company order by sequence limit 1;
  insert into pos.register (company_id, name, warehouse_id, sale_journal_id, payment_method_ids, team_id, receipt_header, receipt_footer, settings)
  values (p_company, demo.st(p_blueprint, 'pos.register', case when p_blueprint ? 'products' then 'Shop counter' else 'Showroom shop' end), w.id, demo.journal(p_company, 'INV'), array[pm_cash, pm_card, pm_acct], v_team,
          (select name from core.company where id = p_company) || ' – ' || demo.st(p_blueprint, 'pos.receipt', case when p_blueprint ? 'products' then 'shop' else 'showroom' end),
          demo.st(p_blueprint, 'pos.footer', 'Thank you for your visit. Returns within 14 days with this receipt.'),
          '{"tips": false, "cash_rounding": 0.05, "bills": [5, 10, 20, 50, 100], "print_receipt": true}') returning id into cfg;
  select coalesce(array_agg(demo.contact_of(party_id)), '{}') into contacts from demo.customers(p_company) where cc = demo.company_cc(p_company);

  -- a session nine days ago, closed and posted
  v_day := current_date - 9;
  ses := pos.session_open(cfg, 150, demo.st(p_blueprint, 'pos.float_note', 'Float counted by the showroom host.'));
  perform demo.dated('pos.session', ses, v_day);
  for i in 1 .. v_n loop
    v_lines := '[]';
    for k in 1 .. demo.rint(1, 3) loop
      v_lines := v_lines || jsonb_build_object('variant_id', items[1 + (i * 3 + k * 5) % cardinality(items)], 'quantity', demo.rint(1, 4), 'discount', case when i % 7 = 0 then 10 else 0 end);
    end loop;
    v_party := case when i % 3 = 0 and cardinality(contacts) > 0 then contacts[1 + i % cardinality(contacts)] end;
    v_cash := i % 2 = 0;
    insert into pos.sale (session_id, party_id, service, source, ordered_at, note)
    values (ses, v_party, 'counter', case when i % 9 = 0 then 'kiosk' else 'pos' end, v_day::timestamp + make_interval(hours => 9 + (i * 23) % 9, mins => (i * 17) % 60), case when i = 4 then demo.st(p_blueprint, 'pos.ticket_note', 'Gift wrapping') end) returning id into o;
    insert into pos.sale_line (sale_id, variant_id, quantity, discount) select o, (l ->> 'variant_id')::bigint, (l ->> 'quantity')::numeric, (l ->> 'discount')::numeric from jsonb_array_elements(v_lines) l;
    if i = 6 and v_party is not null then update pos.sale set to_invoice = true where id = o; v_invoiced := v_invoiced + 1; end if;
    select gross_total into v_total from pos.sale where id = o;
    perform pos.sale_pay(o, case when v_cash then jsonb_build_array(jsonb_build_object('payment_method_id', pm_cash, 'amount', ceil(v_total / 5) * 5))   -- paid with notes, change returned
                                 else jsonb_build_array(jsonb_build_object('payment_method_id', pm_card, 'amount', v_total, 'transaction_ref', 'ADY-' || lpad((100000 + i * 731)::text, 6, '0'))) end);
    v_tickets := v_tickets + 1;
    if i = 3 then v_refund := o; end if;
  end loop;
  -- a customer came back with a faulty item: refunded in cash
  o := pos.sale_refund(v_refund, jsonb_build_object((select min(id) from pos.sale_line where sale_id = v_refund)::text, 1));
  select gross_total into v_total from pos.sale where id = o;
  perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_cash, 'amount', v_total)));
  update pos.sale set ordered_at = v_day::timestamp + interval '17 hours 10 minutes' where id = o;
  v_tickets := v_tickets + 1;
  -- close: the drawer is 2.50 over when the journal knows where to book the difference
  select cash_opening + coalesce((select sum(p.amount) from pos.payment p join pos.sale x on x.id = p.sale_id where x.session_id = ses and p.payment_method_id = pm_cash), 0) into v_total from pos.session where id = ses;
  v_entry := pos.session_close(ses, case when v_cashj.profit_account_id is not null then v_total + 2.50 else v_total end, 'Counted twice. Receipt roll replaced.');
  if v_entry is not null then perform demo.dated('accounting.journal_entry', v_entry, (v_day)::date); end if;
  update pos.session set opened_at = v_day + interval '8 hours 45 minutes', closed_at = v_day + interval '18 hours 5 minutes' where id = ses;
  -- today's session, still open (its times are set, so the back-dating leaves them on today)
  ses := pos.session_open(cfg, 150);
  update pos.session set opened_at = now() - interval '2 hours 40 minutes' where id = ses;
  for i in 1 .. least(4, v_n) loop
    insert into pos.sale (session_id, party_id, ordered_at) values (ses, case when i = 2 and cardinality(contacts) > 0 then contacts[1] end, now() - make_interval(mins => (5 - i) * 31)) returning id into o;
    insert into pos.sale_line (sale_id, variant_id, quantity) values (o, items[1 + (i * 7) % cardinality(items)], i), (o, items[1 + (i * 11) % cardinality(items)], 1);
    select gross_total into v_total from pos.sale where id = o;
    if i = 2 then perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_acct, 'amount', v_total)));   -- on the customer's account
    elsif i < 4 then perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_card, 'amount', v_total, 'transaction_ref', 'ADY-' || lpad((200000 + i)::text, 6, '0'))));
    end if;   -- the fourth ticket is still open at the counter
    v_tickets := v_tickets + 1;
  end loop;
  perform demo.as_user(null);
  return jsonb_build_object('registers', 1, 'sessions', 2, 'tickets', v_tickets, 'refunds', 1, 'invoiced_tickets', v_invoiced, 'payment_methods', 3,
                            'session_entry', (select name from accounting.journal_entry where id = v_entry));
end $$;
comment on function demo.seed_pos(bigint, jsonb) is 'Demo module: payment methods, screen categories, a register, a closed session posted to the books (cash and card tickets, a refund, an invoiced ticket, a cash difference) and today''s open session.';

-- ---------------------------------------------------------------------
-- web: the public website (pages, menu, redirect), the shop with the
-- catalogue published, tracked visitors, web orders paid online by
-- identified visitors (confirmed by the payment hook, delivered, invoiced,
-- reconciled) and abandoned carts, a blog, a Q&A forum with votes, an
-- e-learning course with enrolments and progress, surveys with responses,
-- badges and karma.
-- ---------------------------------------------------------------------
create function demo.seed_web(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_name text; v_dom text; v_ccy bigint; v_cc text := demo.company_cc(p_company); v_country bigint; site bigint; v_pl bigint; v_pub_party bigint; v_pub_user bigint; v_prefix text := demo.prefix(p_blueprint);
  u_mgr bigint := demo.sales_manager(p_company); u_admin bigint := demo.admin(p_company); internal bigint[]; w inventory.warehouse := demo.warehouse(p_company);
  pg_home bigint; pg_shop bigint; pg_blog bigint; r record; i int; k int; vis bigint; tok text; contacts bigint[]; v_party bigint; cart bigint; prov bigint; tx bigint; so bigint; inv bigint; pay bigint; d date; t record;
  goods bigint[]; v_orders int := 0; v_carts int := 0; v_nweb int := demo.n(p_blueprint, 'web_orders', 10); v_visitors int := 0; v_views int := 0; blog bigint; post bigint; forum bigint; q bigint; a bigint; acc bigint;
  crs bigint; crs2 bigint; c1 bigint; c2 bigint; c3 bigint; c4 bigint; c5 bigint; c6 bigint; learners bigint[]; v_enrol int := 0; srv bigint; srv2 bigint; q1 bigint; q2 bigint; q3 bigint; q4 bigint; resp text; v_resp int := 0;
  bd1 bigint; bd2 bigint; bd3 bigint; ch bigint; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale'); v_amount numeric;
begin
  select c.name, lower(split_part(p.email::text, '@', 2)), c.currency_id, c.country_id into v_name, v_dom, v_ccy, v_country from core.company c join core.party p on p.id = c.party_id where c.id = p_company;
  v_dom := coalesce(nullif(v_dom, ''), demo.slug(v_name) || '.example');
  select coalesce(array_agg(user_id), '{}') into internal from demo.users(p_company) where kind = 'internal';
  goods := demo.variants(p_company, 'goods');
  -- the anonymous visitor: carts not yet attached to a customer belong to this public user
  insert into core.party (name, kind, country_id, company_id) values ('Website visitor', 'person', v_country, p_company) returning id into v_pub_party;
  insert into core.app_user (login, party_id, kind, company_id, tz, lang) values (v_prefix || 'public', v_pub_party, 'public', p_company, 'UTC', 'en') returning id into v_pub_user;
  insert into core.user_role select v_pub_user, id from core.role where code = 'public';
  insert into core.user_company values (v_pub_user, p_company);
  -- a public price list and the site
  insert into catalog.price_list (name, currency_id, company_id, is_selectable_online, sequence) values ('Public prices', v_ccy, p_company, true, 5) returning id into v_pl;
  insert into web.site (company_id, name, domain, default_lang, languages, price_list_ids, team_id, owner_id, warehouse_id, theme, settings)
  values (p_company, v_name || ' Online', v_dom, 'en', array['en','fr','nl'], array[v_pl], (select id from crm.team where company_id = p_company order by sequence limit 1), u_mgr, w.id,
          '{"primary": "#1f4e79", "accent": "#e8a33d", "font": "Inter", "header": "centered", "footer": {"columns": 3}}',
          jsonb_build_object('checkout', jsonb_build_object('guest', true, 'steps', jsonb_build_array('address','delivery','payment','confirmation')), 'cookie_bar', true,
                             'social', jsonb_build_object('linkedin', 'https://www.linkedin.com/company/' || demo.slug(v_name)), 'analytics', 'none', 'contact_email', 'hello@' || v_dom,
                             'opening_hours', jsonb_build_array('Monday to Friday · 9:00–17:30', 'Saturday · 10:00–16:00 (showroom only)')))
  returning id into site;
  insert into web.page (site_id, kind, url, name, content, seo, publish_at, is_homepage)
  select site_id, kind, url, name, content, seo, publish_at, is_homepage from (values
    (site, 'layout', '_layout/default', 'Default layout', '<header>{{menu}}</header><main>{{content}}</main><footer>© ' || v_name || '</footer>', '{}', true, now() - interval '300 days', false),
    (site, 'page', '/', 'Home', '<section class="hero"><h1>Workplaces people like coming back to</h1><p>' || v_name || ' equips offices across the region: furniture, IT, pantry and the installation that goes with it.</p><a href="/shop">Browse the shop</a></section><section><h2>Why ' || v_name || '</h2><ul><li>Delivered and assembled by our own technicians</li><li>Five-year warranty on furniture</li><li>Showroom in the city centre</li></ul></section>',
     jsonb_build_object('title', v_name || ' – office furniture, IT and pantry supplies', 'description', 'Everything for a workplace people like, delivered and assembled.', 'keywords', array['office furniture','sit-stand desk','workplace']), true, now() - interval '300 days', true),
    (site, 'page', '/about', 'About us', '<h1>About ' || v_name || '</h1><p>Founded as a ' || v_sector || ' business, we now serve more than a hundred customers with furniture, IT equipment and workplace consulting.</p><p>Our team of ' || (select count(*) from hr.employee where company_id = p_company and active) || ' people works from the head office and the warehouse.</p>', jsonb_build_object('title', 'About ' || v_name), true, now() - interval '300 days', false),
    (site, 'page', '/contact', 'Contact', '<h1>Get in touch</h1><p>Planning a new office, refreshing a floor or just need a quote? Tell us a little about it and the right person on our team will get back to you within one working day.</p>{{contact_form}}', jsonb_build_object('title', 'Contact ' || v_name), true, now() - interval '300 days', false),
    (site, 'page', '/shop', 'Shop', '<h1>Shop</h1>{{shop_categories}}{{shop_products}}', jsonb_build_object('title', 'Shop – ' || v_name), true, now() - interval '280 days', false),
    (site, 'page', '/blog', 'Blog', '<h1>Workplace notes</h1>{{blog_posts}}', jsonb_build_object('title', 'Blog – ' || v_name), true, now() - interval '280 days', false),
    (site, 'page', '/jobs', 'Careers', '<h1>Work with us</h1>{{open_positions}}', jsonb_build_object('title', 'Careers – ' || v_name), true, now() - interval '200 days', false),
    (site, 'page', '/terms', 'Terms and conditions', '<h1>Terms and conditions</h1><p>Prices exclude VAT. Delivery within 10 working days for stocked items. Returns accepted within 14 days.</p>', '{}', true, now() - interval '300 days', false),
    (site, 'page', '/spring-offer', 'Spring offer (draft)', '<h1>Spring offer</h1><p>Draft landing page for the next campaign.</p>', '{}', false, null, false),
    (site, 'snippet', '_snippet/cta', 'Call-to-action banner', '<div class="cta"><strong>Need a quote?</strong> <a href="/contact">Talk to us</a></div>', '{}'::jsonb, true, null::timestamptz, false)
  ) v(site_id, kind, url, name, content, seo, published, publish_at, is_homepage);
  perform web.page_publish(p.id, p.publish_at) from web.page p where p.site_id = site and p.url <> '/spring-offer';
  select id into pg_home from web.page where site_id = site and url = '/'; select id into pg_shop from web.page where site_id = site and url = '/shop'; select id into pg_blog from web.page where site_id = site and url = '/blog';
  insert into web.menu (site_id, name, url, page_id, sequence) values (site, 'Home', '/', pg_home, 10), (site, 'Shop', '/shop', pg_shop, 20), (site, 'Blog', '/blog', pg_blog, 30),
    (site, 'About', '/about', (select id from web.page where site_id = site and url = '/about'), 40), (site, 'Contact', '/contact', (select id from web.page where site_id = site and url = '/contact'), 50);
  insert into web.menu (site_id, parent_id, name, url, sequence) select site, m.id, c.name, '/shop/category/' || demo.slug(c.name), 10 * row_number() over () from web.menu m, catalog.category c
   where m.site_id = site and m.name = 'Shop' and c.parent_id is not null and exists (select 1 from demo.products(p_company) p where p.category_id = c.id and p.kind = 'goods');
  insert into web.redirect (site_id, url_from, url_to, code) values (site, '/catalogue', '/shop', 301), (site, '/old-blog', '/blog', 301), (site, '/promo-2024', null, 404);

  -- the shop: categories mirror the internal ones, every sellable good is published
  insert into web.shop_category (site_id, name, description, sequence)
  select site, c.name, 'Everything in ' || lower(c.name) || '.', 10 * row_number() over (order by c.id) from catalog.category c
   where c.parent_id is not null and exists (select 1 from demo.products(p_company) p where p.category_id = c.id and p.kind = 'goods');
  insert into web.shop_category_product (category_id, product_id)
  select sc.id, p.id from web.shop_category sc join catalog.category c on c.name = sc.name and (c.company_id is null or c.company_id = p_company) join demo.products(p_company) p on p.category_id = c.id where sc.site_id = site and p.kind = 'goods' and p.can_sell on conflict do nothing;
  insert into web.shop_category (site_id, name, description, sequence) values (site, 'New arrivals', 'Recently added to the range.', 5);
  insert into web.shop_category_product (category_id, product_id)
  select (select id from web.shop_category where site_id = site and name = 'New arrivals'), p.id from demo.products(p_company) p where p.kind = 'goods' and p.can_sell order by p.id desc limit 3 on conflict do nothing;
  update catalog.product p set is_published = true, web_slug = coalesce(p.web_slug, demo.slug(p.name) || '-' || p.id),
         web_description = coalesce(p.web_description, coalesce(p.sales_description, p.name) || ' Delivered within 10 working days; assembly available at checkout.'),
         ribbon = case when p.id % 9 = 0 then 'Best seller' when p.extra ? 'eco_label' and (p.extra ->> 'eco_label')::boolean then 'Eco' end
   where p.id in (select id from demo.products(p_company)) and p.kind = 'goods' and p.can_sell;
  -- product reviews
  select coalesce(array_agg(demo.contact_of(party_id)), '{}') into contacts from demo.customers(p_company);
  insert into comms.rating (entity, entity_id, party_id, score, feedback, answered_at, is_published)
  select 'catalog.product', p.id, contacts[1 + (p.id % cardinality(contacts))::int], (array[5, 4, 5, 3, 4])[1 + (p.id % 5)::int],
         (array['Solid and easy to assemble.', 'Good value, delivery on time.', 'Exactly as described.', 'Colour slightly different from the photo.', 'Our team loves it.'])[1 + (p.id % 5)::int],
         now() - (p.id % 200) * interval '1 day', true
    from demo.products(p_company) p where p.kind = 'goods' and p.is_published and p.id % 3 = 0 and cardinality(contacts) > 0;

  -- visitors and what they looked at
  for i in 1 .. 30 loop
    d := current_date - demo.rint(0, 120);
    insert into web.visitor (site_id, party_id, country_id, lang, tz, first_seen_at, last_seen_at, visit_count)
    values (site, case when i <= 12 and cardinality(contacts) > 0 then contacts[1 + i % cardinality(contacts)] end,
            (select id from core.country where code = (array['BE','BE','FR','NL','GB','DE'])[1 + i % 6]), (array['en','fr','nl'])[1 + i % 3], 'Europe/Brussels',
            d::timestamptz + interval '10 hours', least(now(), d::timestamptz + interval '10 hours' + (demo.rint(0, 20) * interval '1 day')), demo.rint(1, 8)) returning id into vis;
    v_visitors := v_visitors + 1;
    insert into web.page_view (visitor_id, viewed_at, url, page_id, product_id, referrer)
    select vis, d::timestamptz + interval '10 hours' + (n * interval '3 minutes'),
           case when n = 1 then '/' when n = 2 then '/shop' when n % 2 = 1 then coalesce('/shop/' || p.web_slug, '/shop') else '/blog' end,
           case when n = 1 then pg_home when n = 2 then pg_shop when n % 2 = 0 then pg_blog end, case when n > 2 and n % 2 = 1 then p.id end,
           case when n = 1 then (array['https://www.google.example/', 'https://www.linkedin.example/', null, 'https://news.example/office-trends'])[1 + i % 4] end
      from generate_series(1, demo.rint(2, 6)) n left join lateral (select id, web_slug from demo.products(p_company) p where p.is_published order by md5(n::text || i::text) limit 1) p on true;
    get diagnostics k = row_count; v_views := v_views + k;
  end loop;
  insert into web.wishlist (party_id, visitor_id, variant_id, site_id, notify_back_in_stock)
  select v.party_id, v.id, goods[1 + (v.id % cardinality(goods))::int], site, v.id % 4 = 0 from web.visitor v where v.site_id = site and v.party_id is not null and cardinality(goods) > 0 order by v.id limit 6;

  -- online payments and the web orders they confirm
  insert into accounting.payment_provider (company_id, code, name, state, journal_id, payment_methods, supported_currency_ids, captures_manually)
  values (p_company, 'stripe', 'Stripe', 'test', demo.journal(p_company, 'BNK'), array['card','bancontact'], array[v_ccy], false) returning id into prov;
  insert into accounting.payment_provider (company_id, code, name, state, journal_id, payment_methods) values (p_company, 'wire', 'Bank transfer', 'enabled', demo.journal(p_company, 'BNK'), array['transfer']);
  i := 0;
  for r in select v.id, v.token, v.party_id from web.visitor v where v.site_id = site and v.party_id is not null and cardinality(goods) > 0 order by v.id limit v_nweb loop
    i := i + 1;
    d := current_date - 90 + i * 8;
    cart := web.cart_add(site, goods[1 + (i * 5) % cardinality(goods)], demo.rint(1, 3), r.party_id, r.token);
    perform web.cart_add(site, goods[1 + (i * 7 + 3) % cardinality(goods)], demo.rint(1, 6), r.party_id, r.token);
    update sales.sales_order set source = 'website', medium = 'organic', client_ref = 'WEB-' || lpad((4200 + i)::text, 5, '0') where id = cart;
    perform demo.dated('sales.sales_order', cart, d);
    select gross_total into v_amount from sales.sales_order where id = cart;
    insert into accounting.payment_transaction (company_id, provider_id, reference, amount, currency_id, party_id, operation, entity, entity_id, provider_data)
    values (p_company, prov, 'WEB-' || p_company || '-' || lpad((4200 + i)::text, 5, '0'), v_amount, v_ccy, r.party_id, 'redirect', 'sales.sales_order', cart, jsonb_build_object('method', case when i % 3 = 0 then 'bancontact' else 'card' end))
    returning id into tx;
    pay := accounting.transaction_done(tx, 'ch_' || substr(md5(cart::text), 1, 16));      -- the hook confirms the order
    perform demo.dated('accounting.payment', pay, d); perform demo.dated('accounting.journal_entry', (select journal_entry_id from accounting.payment where id = pay), d);
    perform demo.dated('accounting.payment_transaction', tx, d);
    v_orders := v_orders + 1;
    continue when i > v_nweb - 2 and i >= 3;            -- the last two are being prepared
    for t in select id from inventory.transfer where group_key = 'sales.sales_order:' || cart and state not in ('done','cancelled') order by id loop
      perform inventory.transfer_validate(t.id, false);
    end loop;
    inv := sales.order_create_invoice(cart, null, false);
    update accounting.journal_entry set invoiced_on = least(d + 1, current_date), date = least(d + 1, current_date) where id = inv;
    perform accounting.journal_entry_post(inv); perform demo.dated('accounting.journal_entry', inv, least(d + 1, current_date)::date);
    perform accounting.reconcile(array(select l.id from accounting.journal_line l where (l.journal_entry_id = inv and l.kind = 'payment_term')
                                            or (l.journal_entry_id = (select journal_entry_id from accounting.payment where id = pay) and l.account_id = accounting.setting_id(p_company, 'receivable_account_id'))));
  end loop;
  -- abandoned carts of anonymous visitors
  for r in select v.token from web.visitor v where v.site_id = site and v.party_id is null and cardinality(goods) > 0 order by v.id limit 3 loop
    cart := web.cart_add(site, goods[1 + (v_carts * 3) % cardinality(goods)], 1, null, r.token);
    update sales.sales_order set cart_reminder_sent_at = case when v_carts = 0 then now() - interval '2 days' end where id = cart;
    perform demo.dated('sales.sales_order', cart, (current_date - 3 - v_carts * 2)::date);
    v_carts := v_carts + 1;
  end loop;

  -- blog
  insert into web.blog (site_id, name, subtitle) values (site, 'Workplace notes', 'Ideas, products and projects from the ' || v_name || ' team.') returning id into blog;
  perform demo.tag('web.blog_post', x, 0) from unnest(array['Ergonomics','Hybrid work','Sustainability','Product news','Behind the scenes']) x;
  for r in select * from (values
      ('Five signs your office chairs are past their best', 'Ergonomics', 300, 'When armrests wobble and lumbar support is a memory, productivity follows.'),
      ('What a desk-sharing ratio of 0.7 means in practice', 'Hybrid work', 240, 'Lessons from a hybrid-workplace study with 450 respondents.'),
      ('Why we switched to PET felt panels', 'Sustainability', 180, 'Recycled bottles, class A absorption and a lower carbon footprint.'),
      ('New in the range: the acoustic phone booth', 'Product news', 120, 'Assembled in our workshop, delivered in two weeks.'),
      ('A day with the installation team', 'Behind the scenes', 60, '120 workstations on two floors, in four days.'),
      ('Coffee at work: beans, machines and the maths', 'Product news', 15, 'What a cup really costs, and how to make it better.')) x(title, tag, ago, teaser) loop
    insert into web.blog_post (blog_id, author_id, title, subtitle, teaser, content, seo, is_published, published_at, views)
    values (blog, demo.user_party(case when r.ago % 2 = 0 then u_mgr else u_admin end), r.title, null, r.teaser,
            '<p>' || r.teaser || '</p><p>' || demo.pick(array['We see it every week in the showroom: the question is rarely the product, it is how people will use it.',
              'Our consultants start with how a team works before they draw a single desk.', 'The numbers below come from our own projects over the last year.']) ||
            '</p><h2>What we learned</h2><p>Three things stand out, and each of them changes how we advise customers.</p><ul><li>Measure before you buy.</li><li>Involve the people who will use the space.</li><li>Plan the installation as carefully as the purchase.</li></ul>',
            jsonb_build_object('title', r.title, 'description', r.teaser), true, now() - (r.ago * interval '1 day') - interval '9 hours', demo.rint(40, 900)) returning id into post;
    perform demo.tagging('web.blog_post', r.tag, post);
  end loop;
  insert into web.blog_post (blog_id, author_id, title, teaser, content, is_published) values (blog, demo.user_party(u_mgr), 'Draft: our showroom reopens', 'Save the date.', '<p>Draft.</p>', false);

  -- forum: questions from customers and staff, answers, votes and an accepted answer
  insert into web.forum (site_id, name, mode, description, visibility) values (site, v_name || ' Community', 'questions', 'Questions and answers about our products, deliveries and workplace design.', 'public') returning id into forum;
  perform demo.tag('web.forum_post', x, 0) from unnest(array['delivery','sit-stand desks','acoustics','warranty']) x;
  perform demo.lookup('web.karma_rank', 'newbie', 'Newbie', 10); perform demo.lookup('web.karma_rank', 'contributor', 'Contributor', 20); perform demo.lookup('web.karma_rank', 'expert', 'Expert', 30);
  insert into web.karma_log (user_id, delta, reason) select u, 100 + (u % 50)::int, 'Welcome bonus' from unnest(internal) u;
  for r in select * from (values
      ('How high should a sit-stand desk be set when standing?', 'Rule of thumb: elbows at 90 degrees, screen top at eye level. Our desks store two presets per user.', 'sit-stand desks', 120),
      ('Delivery to a building without a lift – is that possible?', 'Yes. Tell us at checkout; the installation team brings stair-climbing equipment for items over 40 kg.', 'delivery', 90),
      ('How many acoustic panels do I need for a 60 m² open space?', 'About 20 % of the wall surface for a noticeable effect; we can measure the reverberation time on site.', 'acoustics', 60),
      ('Does the five-year warranty cover the gas lift of the chair?', 'It does, including parts and labour. Repairs are handled through a repair order with the serial number.', 'warranty', 30),
      ('Can the welcome box be customised with our logo?', null, 'delivery', 5)) x(title, answer, tag, ago) loop
    insert into web.forum_post (forum_id, author_id, title, content, views) values (forum, internal[1 + (r.ago % cardinality(internal))], r.title, 'Asked on behalf of a customer visiting the showroom. ' || r.title, demo.rint(20, 400)) returning id into q;
    perform demo.tagging('web.forum_post', r.tag, q);
    perform demo.dated('web.forum_post', q, (current_date - r.ago)::date);
    if r.answer is not null then
      insert into web.forum_post (forum_id, parent_id, author_id, content) values (forum, q, u_mgr, r.answer) returning id into a;
      perform demo.dated('web.forum_post', a, (current_date - r.ago + 1)::date);
      insert into web.forum_post (forum_id, parent_id, author_id, content) values (forum, q, internal[1 + ((r.ago + 1) % cardinality(internal))], 'Adding to that: the showroom team can show you the settings live.') returning id into acc;
      perform demo.dated('web.forum_post', acc, (current_date - r.ago + 2)::date);
      -- votes as the users themselves, then the question's author accepts the best answer
      for k in 1 .. least(3, cardinality(internal)) loop
        if internal[k] <> u_mgr then perform demo.as_user(internal[k]); perform web.forum_vote(a, 1); end if;
      end loop;
      perform demo.as_user((select author_id from web.forum_post where id = q)); perform web.forum_accept_answer(a);
      perform demo.as_user(null);
    end if;
  end loop;

  -- e-learning: a public course with lessons and quizzes, a documentation space for staff
  insert into web.course (site_id, name, description, kind, enrollment, visibility, owner_id, karma_on_completion, is_published)
  values (site, 'Working ergonomically', 'Set up your desk, chair and screens properly, and keep moving during the day.', 'training', 'public', 'public', u_mgr, 20, true) returning id into crs;
  insert into web.course_content (course_id, name, sequence, is_section) values (crs, 'The basics', 10, true);
  insert into web.course_content (course_id, name, sequence, kind, body, duration_minutes, is_preview) values (crs, 'Setting up your desk', 20, 'article', '<p>Desk height, keyboard distance and where the monitor goes.</p>', 8, true) returning id into c1;
  insert into web.course_content (course_id, name, sequence, kind, url, duration_minutes) values (crs, 'Adjusting your chair', 30, 'video', 'https://videos.' || v_dom || '/chair-setup', 6) returning id into c2;
  insert into web.course_content (course_id, name, sequence, kind, duration_minutes, quiz) values (crs, 'Quick check: screens', 40, 'quiz', 5,
    '[{"question": "Where should the top of your screen be?", "answers": [{"text": "Well above eye level", "correct": false}, {"text": "At or slightly below eye level", "correct": true}]},
      {"question": "How far should the screen be?", "answers": [{"text": "About an arm''s length", "correct": true}, {"text": "As close as possible", "correct": false}]}]') returning id into c3;
  insert into web.course_content (course_id, name, sequence, is_section) values (crs, 'Through the day', 50, true);
  insert into web.course_content (course_id, name, sequence, kind, body, duration_minutes) values (crs, 'Movement and breaks', 60, 'article', '<p>Change posture every 30 minutes; stand for meetings and calls.</p>', 7) returning id into c4;
  insert into web.course_content (course_id, name, sequence, kind, duration_minutes, quiz) values (crs, 'Final check', 70, 'quiz', 5,
    '[{"question": "How often should you change posture?", "answers": [{"text": "Every 30 minutes", "correct": true}, {"text": "Once a day", "correct": false}]}]') returning id into c5;
  insert into web.course (site_id, name, description, kind, enrollment, visibility, owner_id, is_published)
  values (site, 'Product knowledge: sit-stand desks', 'Internal documentation: models, motors, controllers and troubleshooting.', 'documentation', 'invite', 'members', u_admin, true) returning id into crs2;
  insert into web.course_content (course_id, name, sequence, kind, body) values (crs2, 'Models and options', 10, 'article', '<p>Frame sizes, top finishes and the two motor types.</p>') returning id into c6;
  insert into web.course_content (course_id, name, sequence, kind, body) values (crs2, 'Troubleshooting the controller', 20, 'document', '<p>Reset procedure and error codes.</p>');
  learners := (select array_agg(x) from (select unnest(contacts[1:6]) x union select party_id from core.app_user where id = any(internal[1:3])) s);
  for i in 1 .. cardinality(learners) loop
    perform web.course_enroll(crs, learners[i]); v_enrol := v_enrol + 1;
    if i % 3 <> 0 then perform web.content_complete(c1, null, learners[i]); end if;
    if i % 3 = 1 then perform web.content_complete(c2, null, learners[i]); perform web.content_complete(c3, '[1, 0]', learners[i]); end if;
    if i % 4 = 1 then perform web.content_complete(c4, null, learners[i]); perform web.content_complete(c5, '[0]', learners[i]); end if;   -- completed the course
    if i = 2 then perform web.content_complete(c3, '[0, 0]', learners[i]); end if;                                                       -- a failed attempt
  end loop;
  insert into web.enrollment (course_id, party_id, status) select crs2, party_id, 'invited' from core.app_user where id = any(internal) on conflict do nothing;
  perform web.content_complete(c6, null, (select party_id from core.app_user where id = internal[1]));
  insert into web.enrollment (course_id, party_id, status) select crs, c.party_id, 'invited' from (select unnest(contacts[7:9]) party_id) c on conflict do nothing;

  -- surveys: satisfaction after delivery, and a scored ergonomics assessment
  insert into web.survey (title, kind, description, access, scoring, owner_id, company_id) values ('Delivery satisfaction', 'survey', 'Sent after each delivery.', 'token', 'none', u_mgr, p_company) returning id into srv;
  insert into web.survey_question (survey_id, sequence, title, kind, is_required) values (srv, 10, 'How satisfied are you with your last delivery?', 'scale', true) returning id into q1;
  insert into web.survey_question (survey_id, sequence, title, kind, options) values (srv, 20, 'Which of these did you order?', 'multiple_choice',
    '[{"key": "furniture", "label": "Furniture"}, {"key": "it", "label": "IT equipment"}, {"key": "pantry", "label": "Coffee & pantry"}, {"key": "services", "label": "Installation or consulting"}]') returning id into q2;
  insert into web.survey_question (survey_id, sequence, title, kind, options, is_required) values (srv, 30, 'Would you recommend us?', 'single_choice', '[{"key": "yes", "label": "Yes"}, {"key": "maybe", "label": "Maybe"}, {"key": "no", "label": "No"}]', true) returning id into q3;
  insert into web.survey_question (survey_id, sequence, title, kind) values (srv, 40, 'Anything we should improve?', 'long_text') returning id into q4;
  for i in 1 .. least(8, cardinality(contacts)) loop
    insert into web.survey_response (survey_id, party_id, email, started_at) values (srv, contacts[i], (select email from core.party where id = contacts[i]), now() - (i * 9) * interval '1 day') returning token into resp;
    perform web.survey_submit(resp, jsonb_build_object(q1::text, (array[5, 4, 5, 3, 4, 5, 2, 4])[i], q2::text, case when i % 2 = 0 then '["furniture", "services"]'::jsonb else '["it"]'::jsonb end,
                                                       q3::text, (array['yes','yes','yes','maybe','yes','yes','no','yes'])[i],
                                                       q4::text, (array['Nothing, keep it up.', 'A delivery time slot would help.', '', 'The installer arrived late.', 'More colour options.', '', 'Packaging could be greener.', 'Great team.'])[i]));
    v_resp := v_resp + 1;
  end loop;
  insert into web.survey_response (survey_id, party_id, email) select srv, contacts[9], (select email from core.party where id = contacts[9]) where cardinality(contacts) >= 9;   -- invited, not answered yet
  insert into web.survey (title, kind, description, access, scoring, pass_percent, is_certification, certification_template, owner_id, company_id)
  values ('Ergonomics assessment', 'assessment', 'Certificate for participants of the ergonomics course.', 'public', 'with_answers', 70, true, 'certificate-default', u_mgr, p_company) returning id into srv2;
  insert into web.survey_question (survey_id, sequence, title, kind, options, is_required) values
    (srv2, 10, 'The ideal elbow angle when typing is…', 'single_choice', '[{"key": "a", "label": "45°", "score": 0}, {"key": "b", "label": "90°", "score": 10}, {"key": "c", "label": "135°", "score": 0}]', true),
    (srv2, 20, 'How often should you change posture?', 'single_choice', '[{"key": "a", "label": "Every 30 minutes", "score": 10}, {"key": "b", "label": "Every 3 hours", "score": 0}]', true),
    (srv2, 30, 'Screen top position', 'single_choice', '[{"key": "a", "label": "Above eye level", "score": 0}, {"key": "b", "label": "At eye level", "score": 10}]', true);
  for i in 1 .. least(5, cardinality(learners)) loop
    insert into web.survey_response (survey_id, party_id, started_at) values (srv2, learners[i], now() - (i * 11) * interval '1 day') returning token into resp;
    perform web.survey_submit(resp, (select jsonb_object_agg(id::text, case when i = 4 and sequence > 10 then 'a' when sequence = 10 then 'b' when sequence = 20 then 'a' else 'b' end) from web.survey_question where survey_id = srv2));
    v_resp := v_resp + 1;
  end loop;

  -- gamification
  insert into web.badge (name, description, level, grantable_by) values ('Problem solver', 'Accepted answer in the community forum.', 'gold', 'managers') returning id into bd1;
  insert into web.badge (name, description, level) values ('Early adopter', 'Completed the ergonomics course in its first month.', 'silver') returning id into bd2;
  insert into web.badge (name, description, level) values ('Helpful', 'Thanked by a customer.', 'bronze') returning id into bd3;
  insert into web.badge_award (badge_id, user_id, sender_id, comment) values (bd1, u_mgr, u_admin, 'For the forum answers'), (bd3, internal[1 + cardinality(internal) / 2], u_mgr, 'Showroom feedback'), (bd2, internal[1], u_admin, null);
  insert into web.challenge (name, period, valid, state, user_ids, goals, reward_badge_id, owner_id)
  values ('Community champions', 'monthly', daterange(date_trunc('month', current_date)::date, null), 'in_progress', internal[1:3],
          '[{"key": "answers", "label": "Forum answers", "query": "select count(*) from web.forum_post where author_id = :user and parent_id is not null", "target": 3, "higher_is_better": true}]', bd3, u_mgr) returning id into ch;
  insert into web.goal (challenge_id, user_id, goal_key, period, target, current, state)
  select ch, u, 'answers', daterange(date_trunc('month', current_date)::date, (date_trunc('month', current_date) + interval '1 month')::date), 3,
         (select count(*) from web.forum_post where author_id = u and parent_id is not null), case when (select count(*) from web.forum_post where author_id = u and parent_id is not null) >= 3 then 'reached' else 'in_progress' end
    from unnest(internal[1:3]) u;
  return jsonb_build_object('sites', 1, 'pages', (select count(*) from web.page where site_id = site), 'shop_products', (select count(*) from catalog.product p where p.id in (select id from demo.products(p_company)) and p.is_published),
                            'visitors', v_visitors, 'page_views', v_views, 'web_orders', v_orders, 'abandoned_carts', v_carts, 'blog_posts', 7, 'forum_posts', (select count(*) from web.forum_post where forum_id = forum),
                            'courses', 2, 'enrollments', (select count(*) from web.enrollment where course_id in (crs, crs2)), 'surveys', 2, 'survey_responses', v_resp, 'badges', 3);
end $$;
comment on function demo.seed_web(bigint, jsonb) is 'Demo module: website and shop with the catalogue published, visitors, web orders paid online, abandoned carts, blog, forum, e-learning, surveys, badges.';

-- ---------------------------------------------------------------------
-- marketing: campaigns, mailing lists built from the contacts, mailings
-- sent with simulated delivery, opens, bounces and tracked-link clicks, a
-- past event with check-ins and ticket sales, an upcoming webinar, and
-- campaign attribution on leads and orders.
-- ---------------------------------------------------------------------
create function demo.seed_marketing(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  u_mgr bigint := demo.sales_manager(p_company); v_name text; v_dom text; v_cid bigint; v_shared boolean := demo.shared(p_blueprint); v_ccy bigint;
  st_draft bigint; st_run bigint; st_done bigint; cp1 bigint; cp2 bigint; cp3 bigint; lst bigint; lst2 bigint; r record; i int; n int; ml1 bigint; ml2 bigint; ml3 bigint; v_sent int := 0;
  lk1 bigint; lk2 bigint; lk3 bigint; v_clicks int := 0; ev1 bigint; ev2 bigint; tk_std bigint; tk_vip bigint; tk_free bigint; v_ticket bigint; v_booth bigint; v_ticket_v bigint; v_booth_v bigint; so bigint; v_regs int := 0; v_in int := 0;
  site bigint; es_new bigint; es_booked bigint; es_announced bigint; es_ended bigint; v_subs int := 0; contacts bigint[]; reg record; v_speaker bigint; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
begin
  select c.name, lower(split_part(p.email::text, '@', 2)), c.currency_id into v_name, v_dom, v_ccy from core.company c join core.party p on p.id = c.party_id where c.id = p_company;
  v_dom := coalesce(nullif(v_dom, ''), demo.slug(v_name) || '.example');
  v_cid := case when v_shared then null else p_company end;
  select id into site from web.site where company_id = p_company order by id limit 1;
  perform demo.lookup('marketing.source', x.code, x.name, x.seq) from (values ('website','Website',10), ('referral','Referral',20), ('trade_fair','Trade fair',30), ('linkedin','LinkedIn',40), ('cold_call','Cold call',50), ('newsletter','Newsletter',60)) x(code, name, seq);
  perform demo.lookup('marketing.medium', x.code, x.name, x.seq) from (values ('email','E-mail',10), ('phone','Phone',20), ('event','Event',30), ('organic','Organic search',40), ('social','Social media',50), ('banner','Banner',60)) x(code, name, seq);
  st_draft := demo.stage('marketing.campaign', 'Draft', 1); st_run := demo.stage('marketing.campaign', 'Running', 2); st_done := demo.stage('marketing.campaign', 'Done', 3, false, true, true);
  insert into marketing.campaign (name, owner_id, stage_id, company_id, starts_on, ends_on, budget) values ('Spring office refresh', u_mgr, st_done, p_company, current_date - 150, current_date - 90, 6000) returning id into cp1;
  insert into marketing.campaign (name, owner_id, stage_id, company_id, starts_on, ends_on, budget) values ('Hybrid work webinar series', u_mgr, st_run, p_company, current_date - 60, current_date + 60, 4500) returning id into cp2;
  insert into marketing.campaign (name, owner_id, stage_id, company_id, starts_on, ends_on, budget) values ('Year-end pantry promotion', u_mgr, st_draft, p_company, current_date + 20, current_date + 50, 2500) returning id into cp3;

  -- mailing lists built from the customers' contacts
  insert into marketing.mailing_list (name, is_public, company_id) values (v_name || ' newsletter', true, p_company) returning id into lst;
  insert into marketing.mailing_list (name, is_public, company_id) values ('Product updates', false, p_company) returning id into lst2;
  perform demo.as_user(demo.admin(p_company));   -- the marketer subscribes contacts to the private list
  for r in select p.id, p.name, p.email::text as email, p.country_id from core.party p join demo.customers(p_company) c on c.party_id = p.parent_id
            where p.kind = 'person' and p.email is not null and p.active and p.deleted_at is null order by p.id limit 60 loop
    perform marketing.subscribe(lst, r.email, r.name); v_subs := v_subs + 1;
    update marketing.contact set party_id = r.id, country_id = r.country_id, company_name = (select name from core.party where id = (select parent_id from core.party where id = r.id)) where email = r.email and party_id is null;
    if v_subs % 4 = 0 then perform marketing.subscribe(lst2, r.email, r.name); end if;
  end loop;
  -- a few people who signed up on the website only
  perform marketing.subscribe(lst, x.email, x.name) from (values ('nadia.collignon@spathermal.example', 'Nadia Collignon'), ('g.vanaken@brabantnotarissen.example', 'Geert Van Aken'), ('ines@leuvenstartuphub.example', 'Ines Claeys')) x(email, name);
  v_subs := v_subs + 3;
  perform demo.as_user(null);
  -- two opt-outs: one from the list, one from everything (blocklisted)
  perform marketing.unsubscribe((select c.email::text from marketing.contact c join marketing.subscription s on s.contact_id = c.id where s.list_id = lst order by c.id limit 1 offset 5), lst, 'Too many e-mails');
  perform marketing.unsubscribe((select c.email::text from marketing.contact c join marketing.subscription s on s.contact_id = c.id where s.list_id = lst order by c.id limit 1 offset 9), null, 'Left the company');

  -- mailings: two sent (delivery, opens, bounces and clicks simulated), one scheduled, one draft
  insert into marketing.mailing (company_id, name, channel, subject, preview, body, email_from, reply_to, list_ids, campaign_id, source, medium, owner_id)
  values (p_company, 'Spring newsletter', 'email', 'Refresh your office this spring', 'New chairs, new desks, and a showroom evening.',
          '<h1>Spring at ' || v_name || '</h1><p>Our new ErgoFlex chairs are in stock, and the SitStand desks now come in three sizes.</p><p><a href="{{link:spring}}">See the spring selection</a></p>',
          'news@' || v_dom, 'hello@' || v_dom, array[lst], cp1, 'newsletter', 'email', u_mgr) returning id into ml1;
  insert into marketing.mailing (company_id, name, channel, subject, preview, body, email_from, reply_to, list_ids, campaign_id, source, medium, owner_id)
  values (p_company, 'Webinar invitation: hybrid work', 'email', 'Join our webinar on hybrid workplaces', 'Thirty minutes, practical, free.',
          '<h1>Hybrid work, done properly</h1><p>What a desk-sharing ratio means, and how to get the acoustics right.</p><p><a href="{{link:webinar}}">Reserve your seat</a></p>',
          'news@' || v_dom, 'hello@' || v_dom, array[lst, lst2], cp2, 'newsletter', 'email', u_mgr) returning id into ml2;
  insert into marketing.mailing (company_id, name, channel, subject, body, email_from, list_ids, campaign_id, source, medium, owner_id, scheduled_at)
  values (p_company, 'Pantry promotion – teaser', 'email', 'Coffee that makes Monday better', '<p>Coming soon: our year-end pantry offer.</p>', 'news@' || v_dom, array[lst], cp3, 'newsletter', 'email', u_mgr, now() + interval '21 days') returning id into ml3;
  insert into marketing.mailing (company_id, name, channel, subject, body, email_from, list_ids, campaign_id, owner_id)
  values (p_company, 'Customer survey reminder', 'sms', null, 'Two minutes of your time: tell us how your delivery went. ' || v_dom, 'news@' || v_dom, array[lst2], cp2, u_mgr);
  n := marketing.mailing_send(ml1); v_sent := v_sent + n;
  n := marketing.mailing_send(ml2); v_sent := v_sent + n;
  n := marketing.mailing_send(ml3);
  perform demo.dated('marketing.mailing', ml1, (current_date - 120)::date); perform demo.dated('marketing.mailing', ml2, (current_date - 40)::date);
  update marketing.mailing set sent_at = now() - interval '120 days' where id = ml1;
  update marketing.mailing set sent_at = now() - interval '40 days' where id = ml2;
  -- the send workers' outcome: delivered, read by some, a few bounces (the trigger carries it to the traces)
  update comms.delivery d set state = 'sent', sent_at = m.sent_at + interval '5 minutes' from marketing.mailing_delivery t join marketing.mailing m on m.id = t.mailing_id where t.delivery_id = d.id and m.id in (ml1, ml2);
  update comms.delivery d set state = 'read', read_at = m.sent_at + (demo.rint(1, 72) * interval '1 hour') from marketing.mailing_delivery t join marketing.mailing m on m.id = t.mailing_id
   where t.delivery_id = d.id and m.id in (ml1, ml2) and t.id % 9 in (0, 1, 2, 3);
  update comms.delivery d set state = 'bounced', failure_reason = 'Mailbox not found' from marketing.mailing_delivery t where t.delivery_id = d.id and t.mailing_id in (ml1, ml2) and t.id % 23 = 5;
  update marketing.mailing_delivery t set sent_at = d.sent_at, opened_at = d.read_at from comms.delivery d where d.id = t.delivery_id and t.mailing_id in (ml1, ml2);
  -- tracked links and the clicks they got
  insert into marketing.link (url, title, campaign_id, source, medium, mailing_id, label) values ('https://' || v_dom || '/shop', 'Spring selection', cp1, 'newsletter', 'email', ml1, 'spring') returning id into lk1;
  insert into marketing.link (url, title, campaign_id, source, medium, mailing_id, label) values ('https://' || v_dom || '/events/hybrid-work-webinar', 'Webinar registration', cp2, 'newsletter', 'email', ml2, 'webinar') returning id into lk2;
  insert into marketing.link (url, title, campaign_id, source, medium, label) values ('https://' || v_dom || '/blog', 'LinkedIn post – blog', cp2, 'linkedin', 'social', 'li-blog') returning id into lk3;
  for r in select t.id, t.mailing_id, t.contact_id, c.country_id from marketing.mailing_delivery t join marketing.contact c on c.id = t.contact_id where t.mailing_id in (ml1, ml2) and t.status = 'opened' and t.id % 3 = 0 loop
    perform marketing.track_click((select code from marketing.link where id = case when r.mailing_id = ml1 then lk1 else lk2 end), r.id, ('10.20.' || (r.id % 250) || '.' || (r.id % 99 + 1))::inet);
    v_clicks := v_clicks + 1;
  end loop;
  for i in 1 .. 14 loop
    perform marketing.track_click((select code from marketing.link where id = lk3), null, ('10.30.0.' || i)::inet); v_clicks := v_clicks + 1;
  end loop;
  update marketing.link_click k set clicked_at = coalesce(t.opened_at, now() - interval '30 days') + interval '2 minutes' from marketing.mailing_delivery t where t.id = k.trace_id;
  update marketing.link_click set clicked_at = now() - (id % 25) * interval '1 day' where trace_id is null;
  update marketing.mailing_delivery t set clicked_at = k.clicked_at from marketing.link_click k where k.trace_id = t.id;

  -- events: tickets are products; a past breakfast seminar, an upcoming webinar
  es_new := demo.stage('marketing.event', 'New', 1); es_booked := demo.stage('marketing.event', 'Booked', 2); es_announced := demo.stage('marketing.event', 'Announced', 3); es_ended := demo.stage('marketing.event', 'Ended', 4, false, true, true);
  insert into catalog.product (name, kind, unit_id, sales_price, service_creates, can_sell, can_purchase, company_id, category_id)
  values ('Event ticket – Workplace of the Future', 'service', demo.unit('Unit'), 150, 'event_registration', true, false, v_cid, (select id from catalog.category where name = 'Services' and (company_id is null or company_id = p_company) order by id limit 1)) returning id into v_ticket;
  insert into catalog.product (name, kind, unit_id, sales_price, can_sell, can_purchase, company_id, category_id)
  values ('Exhibition booth 9 m²', 'service', demo.unit('Unit'), 900, true, false, v_cid, (select id from catalog.category where name = 'Services' and (company_id is null or company_id = p_company) order by id limit 1)) returning id into v_booth;
  select id into v_ticket_v from catalog.variant where product_id = v_ticket; select id into v_booth_v from catalog.variant where product_id = v_booth;
  insert into marketing.event (company_id, name, kind, stage_id, period, tz, venue_party_id, organizer_id, owner_id, max_seats, description, questions, reminders, site_id, is_published, campaign_id, badge_template)
  values (p_company, 'Workplace of the Future – breakfast seminar', 'seminar', es_ended, tstzrange((current_date - 70)::timestamp + interval '8 hours', (current_date - 70)::timestamp + interval '12 hours'), 'Europe/Brussels',
          (select party_id from core.company where id = p_company), (select party_id from core.company where id = p_company), u_mgr, 80,
          'Breakfast seminar in the showroom: three talks on hybrid workplaces, acoustics and ergonomics, followed by a guided tour.',
          '[{"key": "diet", "title": "Dietary requirements", "kind": "text", "once_per_order": false}, {"key": "tour", "title": "Join the showroom tour?", "kind": "single_choice", "options": ["Yes", "No"], "once_per_order": true}]',
          '[{"offset": 1, "unit": "day", "when": "after_registration", "template_code": "event.confirmation"}, {"offset": 2, "unit": "day", "when": "before_event", "template_code": "event.reminder"}]',
          site, true, cp1, 'badge-a6') returning id into ev1;
  insert into marketing.event_ticket (event_id, name, description, price, max_seats, sales_period, sequence) values (ev1, 'Standard', 'Talks and breakfast.', 0, 60, tstzrange(now() - interval '120 days', now() - interval '71 days'), 10) returning id into tk_std;
  insert into marketing.event_ticket (event_id, name, description, variant_id, price, max_seats, sales_period, sequence) values (ev1, 'VIP', 'Front row, lunch with the speakers, workplace scan voucher.', v_ticket_v, 150, 20, tstzrange(now() - interval '120 days', now() - interval '71 days'), 20) returning id into tk_vip;
  select id into v_speaker from hr.employee where company_id = p_company and active order by (job_title ilike '%consultant%') desc, id limit 1;
  insert into marketing.event_track (event_id, name, description, speaker_party_id, speaker_name, speaker_bio, period, location, is_published) values
    (ev1, 'Hybrid work: what the data says', 'Occupancy, desk-sharing and what employees actually want.', (select party_id from hr.employee where id = v_speaker), (select name from hr.employee where id = v_speaker), 'Workplace consultant at ' || v_name || '.', tstzrange((current_date - 70)::timestamp + interval '8 hours 30 minutes', (current_date - 70)::timestamp + interval '9 hours 15 minutes'), 'Showroom stage', true),
    (ev1, 'Acoustics for open spaces', 'Reverberation, panels, booths and the budget.', null, 'Guest acoustician', 'Independent acoustic consultant.', tstzrange((current_date - 70)::timestamp + interval '9 hours 30 minutes', (current_date - 70)::timestamp + interval '10 hours 15 minutes'), 'Showroom stage', true),
    (ev1, 'Ergonomics in practice', 'Live desk and chair set-up.', demo.user_party(u_mgr), (select name from core.party where id = demo.user_party(u_mgr)), 'Head of Sales.', tstzrange((current_date - 70)::timestamp + interval '10 hours 30 minutes', (current_date - 70)::timestamp + interval '11 hours'), 'Showroom floor', true),
    (ev1, 'Panel: the office in 2030', 'Proposal received; not scheduled.', null, 'Proposed speaker', null, null, null, false);
  insert into marketing.event_sponsor (event_id, party_id, level, url, is_exhibitor, sequence)
  select ev1, s.party_id, case when s.idx = 1 then 'gold' else 'silver' end, (select website from core.party where id = s.party_id), true, s.idx * 10 from demo.suppliers(p_company) s order by s.idx limit 2;
  insert into marketing.event_booth (event_id, name, category, variant_id, price, state) values (ev1, 'Booth A1', 'Premium', v_booth_v, 900, 'available'), (ev1, 'Booth A2', 'Premium', v_booth_v, 900, 'available'), (ev1, 'Booth B1', 'Standard', v_booth_v, 600, 'available');
  -- registrations: walk-ins and invited contacts, a VIP order of three tickets and a booth, check-ins at the door, two cancellations
  select coalesce(array_agg(demo.contact_of(party_id) order by idx), '{}') into contacts from demo.customers(p_company);
  for i in 1 .. least(20, cardinality(contacts)) loop
    insert into marketing.event_registration (event_id, ticket_id, party_id, state, answers, campaign_id, source, medium)
    values (ev1, tk_std, contacts[i], 'confirmed', jsonb_build_object('diet', case when i % 5 = 0 then 'Vegetarian' else '' end, 'tour', case when i % 3 = 0 then 'No' else 'Yes' end), cp1, 'newsletter', 'email');
    v_regs := v_regs + 1;
  end loop;
  insert into marketing.event_registration (event_id, ticket_id, name, email, company_name, state, source, medium) values
    (ev1, tk_std, 'Nadia Collignon', 'nadia.collignon@spathermal.example', 'Spa Thermal Resorts', 'confirmed', 'website', 'organic'),
    (ev1, tk_std, 'Geert Van Aken', 'g.vanaken@brabantnotarissen.example', 'Brabant Notarissen', 'confirmed', 'website', 'organic');
  v_regs := v_regs + 2;
  if cardinality(contacts) > 0 then
    insert into sales.sales_order (company_id, party_id, owner_id, campaign_id, source, medium, client_ref, ordered_at) values (p_company, contacts[1], u_mgr, cp1, 'newsletter', 'email', 'VIP seats', now() - interval '85 days') returning id into so;
    insert into sales.sales_order_line (order_id, variant_id, quantity, event_ticket_id) values (so, v_ticket_v, 3, tk_vip);
    insert into sales.sales_order_line (order_id, variant_id, quantity, event_booth_id) values (so, v_booth_v, 1, (select id from marketing.event_booth where event_id = ev1 and name = 'Booth A1'));
    perform sales.order_confirm(so); perform demo.dated('sales.sales_order', so, (current_date - 85)::date);
    v_regs := v_regs + 3;
  end if;
  for reg in select barcode, id from marketing.event_registration where event_id = ev1 and state = 'confirmed' order by id loop
    if reg.id % 7 = 3 then perform marketing.registration_set_state(reg.id, 'cancelled');
    elsif reg.id % 5 <> 0 then perform marketing.registration_check_in(reg.barcode, ev1); v_in := v_in + 1; end if;
  end loop;
  update marketing.event_registration set attended_at = (current_date - 70)::timestamp + interval '8 hours' + (id % 40) * interval '1 minute' where event_id = ev1 and state = 'attended';
  insert into marketing.event (company_id, name, kind, stage_id, period, tz, is_online, organizer_id, owner_id, max_seats, description, site_id, is_published, campaign_id)
  values (p_company, 'Hybrid work webinar: desk sharing without the friction', 'webinar', es_announced, tstzrange((current_date + 25)::timestamp + interval '11 hours', (current_date + 25)::timestamp + interval '11 hours 45 minutes'), 'Europe/Brussels', true,
          (select party_id from core.company where id = p_company), u_mgr, 200, 'Thirty minutes of practice, fifteen of questions. Free, online.', site, true, cp2) returning id into ev2;
  insert into marketing.event_ticket (event_id, name, price, sequence) values (ev2, 'Free seat', 0, 10) returning id into tk_free;
  insert into marketing.event_registration (event_id, ticket_id, party_id, campaign_id, source, medium)
  select ev2, tk_free, contacts[g.k], cp2, 'newsletter', 'email' from generate_series(1, least(14, cardinality(contacts))) g(k);
  v_regs := v_regs + least(14, cardinality(contacts));
  -- two seats are still awaiting confirmation (registrations start confirmed; draft is reached through the action)
  for reg in select id from marketing.event_registration where event_id = ev2 order by id limit 2 loop
    perform marketing.registration_set_state(reg.id, 'cancelled'); perform marketing.registration_set_state(reg.id, 'draft');
  end loop;
  insert into marketing.event (company_id, name, kind, stage_id, period, tz, venue_party_id, owner_id, max_seats, description, is_published)
  values (p_company, 'Showroom opening evening', 'reception', es_booked, tstzrange((current_date + 45)::timestamp + interval '18 hours', (current_date + 45)::timestamp + interval '21 hours'), 'Europe/Brussels',
          (select party_id from core.company where id = p_company), u_mgr, 120, 'Drinks and a first look at the refurbished showroom.', false);

  -- attribution: where recent leads and orders came from
  update crm.lead set campaign_id = cp1, source = 'newsletter', medium = 'email' where id in (select id from crm.lead where company_id = p_company and campaign_id is null order by id limit 8);
  update crm.lead set campaign_id = cp2, source = 'linkedin', medium = 'social' where id in (select id from crm.lead where company_id = p_company and campaign_id is null order by id desc limit 5);
  update sales.sales_order set campaign_id = cp1, source = 'newsletter', medium = 'email' where id in (select id from sales.sales_order where company_id = p_company and campaign_id is null and state = 'confirmed' and site_id is null order by id limit 6);
  update sales.sales_order set campaign_id = cp2 where site_id is not null and company_id = p_company and campaign_id is null;
  return jsonb_build_object('campaigns', 3, 'mailing_lists', 2, 'subscriptions', v_subs, 'mailings', 4, 'recipients', v_sent, 'links', 3, 'clicks', v_clicks, 'events', 3,
                            'registrations', v_regs, 'checked_in', v_in, 'tracks', 4, 'sponsors', (select count(*) from marketing.event_sponsor where event_id = ev1));
end $$;
comment on function demo.seed_marketing(bigint, jsonb) is 'Demo module: campaigns, mailing lists and mailings with simulated delivery and clicks, tracked links, a past event with ticket sales and check-ins, an upcoming webinar, attribution on leads and orders.';

-- ---------------------------------------------------------------------
-- chatter: messages, internal notes, followers, attachments, activities,
-- calendar events and ratings across whatever the other modules created.
-- Message dates are set here (sent_at / created_at); documents keep the
-- business dates registered for demo.seed_dates.
-- ---------------------------------------------------------------------
create function demo.seed_chatter(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  r record; n int := 0; v_author bigint; v_owner_party bigint; v_contact bigint; v_at timestamptz; v_type bigint; v_msgs int := 0; v_acts int := 0; v_att int := 0; v_cal bigint;
  mgr_p bigint := demo.user_party(demo.sales_manager(p_company)); admin_p bigint := demo.user_party(demo.admin(p_company));
  hana_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company))); alex_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company)));
  will_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company)));
  u_alex bigint := coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company)); u_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company));
  u_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company)); u_mgr bigint := demo.sales_manager(p_company); v_key bigint; v_name text;
begin
  select name into v_name from core.company where id = p_company;
  select party_id into v_key from demo.customers(p_company) order by idx limit 1;
  -- orders: customer-facing comments and internal notes
  for r in select o.id, b.at::date as d, o.state, o.owner_id, o.party_id, o.name from sales.sales_order o join demo.backdate b on b.entity = 'sales.sales_order' and b.entity_id = o.id where o.company_id = p_company and o.site_id is null order by o.id loop
    v_owner_party := coalesce(demo.user_party(r.owner_id), mgr_p);
    v_contact := demo.contact_of(core.account_holder(r.party_id));
    insert into comms.follower (entity, entity_id, party_id) values ('sales.sales_order', r.id, v_owner_party), ('sales.sales_order', r.id, v_contact) on conflict do nothing;
    if r.id % 3 = 0 or core.account_holder(r.party_id) = v_key then
      v_at := demo.ts(r.d);
      insert into comms.message (entity, entity_id, kind, author_id, subject, body, body_format, sent_at, created_at, company_id)
      values ('sales.sales_order', r.id, 'comment', v_owner_party, 'Quotation ' || r.name,
              format('<p>Dear %s,</p><p>Please find attached our quotation %s. %s</p><p>Kind regards,</p>', split_part((select name from core.party where id = v_contact), ' ', 1), r.name,
                     demo.pick(array['Delivery can be scheduled within two weeks of your confirmation.', 'As discussed, installation by our technicians is included.', 'The prices include the framework discount agreed for this year.'])),
              'html', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
      if r.state not in ('draft','cancelled') then
        v_at := demo.ts(r.d + 1);
        insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
        values ('sales.sales_order', r.id, 'comment', v_contact, demo.pick(array['<p>Thanks, looks good. Could you confirm the delivery date?</p>', '<p>Approved on our side — PO follows by e-mail.</p>',
                '<p>Can you split the delivery over two days? Our lift is small.</p>', '<p>Please send the invoice to our accounts payable address.</p>']), 'html', v_at, v_at, p_company);
        v_msgs := v_msgs + 1;
      end if;
    end if;
    if r.id % 4 = 1 then
      v_at := demo.ts(r.d + 1);
      insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
      values ('sales.sales_order', r.id, 'note', v_owner_party, demo.pick(demo.stl(p_blueprint, 'chatter.order_notes', array['Customer asked for delivery before the end of the month — checked with the warehouse, stock is fine.',
              'Margin is thin on this one; the 10% discount was approved.', 'Competitor offered 5% less on the chairs, we held our price because installation is included.',
              'Credit check OK. Payment history good.', 'Call the facility manager before delivery, the building has restricted access.', 'Upsell opportunity: they are moving a second site next year.'])),
              'text', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
    end if;
  end loop;
  -- leads: internal notes and some e-mails
  for r in select l.id, l.owner_id, l.party_id, b.at::date as created, l.status from crm.lead l join demo.backdate b on b.entity = 'crm.lead' and b.entity_id = l.id
            where l.company_id = p_company and l.deleted_at is null and (l.id % 2 = 0 or l.status = 'won') loop
    v_author := coalesce(demo.user_party(r.owner_id), mgr_p);
    v_at := demo.ts(r.created + 3);
    insert into comms.follower (entity, entity_id, party_id) values ('crm.lead', r.id, v_author) on conflict do nothing;
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('crm.lead', r.id, 'note', v_author, demo.pick(demo.stl(p_blueprint, 'chatter.lead_notes', array['First call done. Decision maker is the CFO, budget is confirmed for Q2.', 'They visited the showroom and liked the sit-stand desks and the acoustic panels.',
            'Sent the reference list. Follow up next Tuesday.', 'Tender published — deadline in three weeks. Need the ergonomic certificates.', 'Price is the main concern; propose the leasing option.',
            'Met at the facility management fair. Warm lead.'])), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
    if r.party_id is not null and r.id % 4 = 0 then
      v_at := demo.ts(r.created + 6);
      insert into comms.message (entity, entity_id, kind, author_id, subject, body, body_format, sent_at, created_at, company_id)
      values ('crm.lead', r.id, 'email_out', v_author, 'Follow-up on our meeting', '<p>' || demo.st(p_blueprint, 'chatter.follow_up', 'Thank you for your time yesterday. As promised, here is a first budget estimate and the product sheets. Happy to arrange a showroom visit.') || '</p>', 'html', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
    end if;
  end loop;
  -- HR: confidential notes on contracts, interview feedback on applicants
  for r in select ct.id, e.name, lower(ct.valid) as start, ct.kind, (row_number() over (order by ct.id)) as rn from hr.contract ct join hr.employee e on e.id = ct.employee_id
            where ct.company_id = p_company and ct.state = 'running' and e.active order by ct.id limit 4 loop
    v_at := demo.ts(case when r.start > current_date - 300 then r.start - 10 else current_date - 120 end);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('hr.contract', r.id, 'note', hana_p, (array['Salary review: agreed +6% from April. New contract version signed by both parties.', 'Annual review done. Company car category upgraded. Next review in 12 months.',
            'Forklift certificate renewed; +6% after successful evaluation.', case when r.kind = 'fixed_term' then 'Fixed-term contract (replacement during maternity leave). Discuss conversion two months before the end date.' else 'Onboarding completed; probation review positive.' end])[r.rn],
            'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select a.id, b.at::date as d, a.name, a.status from hr.applicant a join demo.backdate b on b.entity = 'hr.applicant' and b.entity_id = a.id where a.company_id = p_company and a.id % 2 = 0 loop
    v_at := demo.ts(r.d + 4);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('hr.applicant', r.id, 'note', hana_p, demo.pick(array['First interview: clear motivation, relevant experience. Invite for a second round with the team lead.',
            'Phone screening done. Salary expectation slightly above the band; discuss benefits.', 'References checked, both positive.']), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  -- accounting: overdue invoices
  for r in select m.id, m.due_on from accounting.journal_entry m where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status in ('not_paid','partial') and m.due_on < current_date - 10 order by m.id limit 8 loop
    v_at := demo.ts(r.due_on + 7);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('accounting.journal_entry', r.id, 'note', alex_p, 'First reminder sent. Customer says the invoice is in their approval workflow.', 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  -- operations: production, maintenance, tasks
  for r in select p.id, b.at::date as d, p.state from mfg.production_order p join demo.backdate b on b.entity = 'mfg.production_order' and b.entity_id = p.id where p.company_id = p_company and p.kind = 'manufacture' and p.state in ('done','in_progress') loop
    v_at := demo.ts(r.d + 1);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('mfg.production_order', r.id, 'note', will_p, case r.state when 'done' then demo.st(p_blueprint, 'chatter.production_done', 'Quality check passed; booths wrapped and labelled for the customer.')
                                                               else demo.st(p_blueprint, 'chatter.production_waiting', 'Waiting for the headsets from receiving before the packing can finish.') end, 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select m.id from mfg.maintenance_request m where m.company_id = p_company and m.kind = 'corrective' order by m.id limit 2 loop
    v_at := demo.ts(current_date - 1);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('mfg.maintenance_request', r.id, 'comment', will_p, 'Technician booked; parts ordered from the supplier.', 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select t.id, t.owner_id, lower(t.planned)::date as d from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company and t.state = 'done' and t.planned is not null and t.id % 2 = 0 loop
    v_at := demo.ts(r.d + 8);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('project.task', r.id, 'comment', coalesce(demo.user_party(r.owner_id), admin_p), demo.pick(array['Done. Photos in the shared folder.', 'Finished a day early; customer signed the checklist.', 'Completed; two snags noted for the final walkthrough.']), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  insert into comms.rating (entity, entity_id, party_id, rated_party_id, score, feedback, answered_at)
  select 'project.task', t.id, demo.contact_of(p.party_id), demo.user_party(t.owner_id), (array[5, 4, 5])[1 + (t.id % 3)::int], 'Professional and tidy work.', least(now(), upper(t.planned) + interval '2 days')
    from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company and p.party_id is not null and t.state = 'done' and t.id % 3 = 0;
  -- website: comments under blog posts and forum questions
  for r in select bp.id, bp.published_at from web.blog_post bp join web.blog b on b.id = bp.blog_id join web.site s on s.id = b.site_id where s.company_id = p_company and bp.is_published order by bp.id limit 3 loop
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    select 'web.blog_post', r.id, 'comment', demo.contact_of(c.party_id), x.body, 'text', r.published_at + (x.n * interval '1 day'), r.published_at + (x.n * interval '1 day'), p_company
      from (values (1, 'Very useful, thanks. We are planning exactly this for our new floor.'), (3, 'Could you share the measurement method?')) x(n, body) join lateral (select party_id from demo.customers(p_company) order by md5(r.id::text || x.n::text) limit 1) c on true;
    v_msgs := v_msgs + 2;
  end loop;
  for r in select f.id, f.created_at from web.forum_post f join web.forum fo on fo.id = f.forum_id join web.site s on s.id = fo.site_id where s.company_id = p_company and f.parent_id is null order by f.id limit 2 loop
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('web.forum_post', r.id, 'comment', mgr_p, 'Good question — moved it to the right category.', 'text', now() - interval '20 days', now() - interval '20 days', p_company);
    v_msgs := v_msgs + 1;
  end loop;

  -- attachments: quotations and signed orders as PDF, delivery notes, a signed contract, CVs, expense receipts
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id, created_at)
  select 'sales.sales_order', o.id, o.name || ' – Quotation.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company, o.at
    from (select o.*, bd.at, convert_to('%PDF-1.4' || E'\n' || '% ' || v_name || ' quotation ' || o.name || E'\n' || '%%EOF', 'UTF8') as b from sales.sales_order o join demo.backdate bd on bd.entity = 'sales.sales_order' and bd.entity_id = o.id
           where o.company_id = p_company and o.state in ('sent','confirmed') and o.id % 5 = 0) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id, created_at)
  select 'sales.sales_order', o.id, 'Signed purchase order ' || coalesce(o.client_ref, o.name) || '.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company, least(now(), o.at + interval '1 day')
    from (select o.*, bd.at, convert_to('%PDF-1.4' || E'\n' || '% Customer purchase order ' || coalesce(o.client_ref, '') || E'\n' || '%%EOF', 'UTF8') as b from sales.sales_order o join demo.backdate bd on bd.entity = 'sales.sales_order' and bd.entity_id = o.id
           where o.company_id = p_company and o.client_ref is not null and o.state = 'confirmed' and o.id % 3 = 0) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'sales.sales_order', o.id, 'delivery-note.txt', 'text/plain', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select o.*, convert_to('Delivered and assembled. Signed for by reception. ' || o.name, 'UTF8') as b from sales.sales_order o where o.company_id = p_company and o.delivery_status = 'full' order by o.id limit 3) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.contract', ct.id, 'Employment contract – ' || e.name || ' (signed).pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select ct.*, convert_to('%PDF-1.4' || E'\n' || '% Employment contract amendment, salary +6% from April' || E'\n' || '%%EOF', 'UTF8') as b from hr.contract ct where ct.company_id = p_company and ct.state = 'running') ct
    join hr.employee e on e.id = ct.employee_id where e.user_id is not null order by ct.id limit 1;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.applicant', a.id, 'CV – ' || a.name || '.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select a.*, convert_to('%PDF-1.4' || E'\n' || '% Curriculum vitae ' || a.name || E'\n' || '%%EOF', 'UTF8') as b from hr.applicant a where a.company_id = p_company) a;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.expense', x.id, 'receipt.jpg', 'image/jpeg', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select x.*, decode('ffd8ffe000104a46494600010100000100010000ffd9', 'hex') as b from hr.expense x where x.company_id = p_company and x.state <> 'draft') x;
  get diagnostics v_att = row_count;
  select count(*) into v_att from core.attachment where company_id = p_company;

  -- activities (to-dos, calls, meetings) and a few that were completed
  for r in select l.id, l.owner_id from crm.lead l where l.company_id = p_company and l.status = 'open' and l.owner_id is not null and l.deleted_at is null order by l.id loop
    n := n + 1;
    continue when n % 2 = 0;
    v_type := (select id from comms.activity_type where code = (array['call','email','meeting','todo'])[1 + n % 4]);
    insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
    values ('crm.lead', r.id, v_type, (array['Call back about budget','Send product sheets and references','Showroom visit','Prepare quotation'])[1 + n % 4], current_date + (n % 17) - 6, r.owner_id, p_company);
    v_acts := v_acts + 1;
  end loop;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'sales.sales_order', o.id, (select id from comms.activity_type where code = 'call'), 'Follow up on quotation', current_date + (o.id % 9)::int - 3, o.owner_id, p_company
    from sales.sales_order o where o.company_id = p_company and o.state = 'sent' and o.owner_id is not null;
  insert into comms.activity (entity, entity_id, type_id, summary, note, due_on, owner_id, company_id)
  select 'accounting.journal_entry', m.id, (select id from comms.activity_type where code = 'email'), 'Payment reminder', 'Second reminder if no answer within a week.', current_date + (m.id % 5)::int - 1, u_alex, p_company
    from accounting.journal_entry m where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid' and m.due_on < current_date order by m.id limit 6;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'hr.contract', ct.id, (select id from comms.activity_type where code = 'meeting'), 'Discuss contract renewal', upper(ct.valid) - 60, u_hana, p_company from hr.contract ct where ct.company_id = p_company and ct.state = 'running' and upper(ct.valid) is not null;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'hr.applicant', a.id, (select id from comms.activity_type where code = 'meeting'), 'Second interview', current_date + (a.id % 6)::int + 1, u_hana, p_company from hr.applicant a where a.company_id = p_company and a.status = 'open' and a.id % 2 = 1;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'core.party', c.party_id, (select id from comms.activity_type where code = 'todo'), 'Quarterly business review', current_date + 12, u_mgr, p_company
    from demo.customers(p_company) c where c.party_id in (select g.entity_id from core.tagging g join core.tag t on t.id = g.tag_id where t.scope = 'core.party' and t.name = 'Key account') limit 3;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'inventory.transfer', t.id, (select id from comms.activity_type where code = 'todo'), 'Book carrier slot', current_date + 1, u_will, p_company from inventory.transfer t where t.company_id = p_company and t.state in ('ready','waiting') order by t.id limit 4;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'mfg.maintenance_request', m.id, (select id from comms.activity_type where code = 'todo'), 'Order the hydraulic seal kit', current_date + 1, u_will, p_company from mfg.maintenance_request m where m.company_id = p_company and m.kind = 'corrective' and m.closed_at is null limit 1;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'marketing.event', e.id, (select id from comms.activity_type where code = 'email'), 'Send the reminder to registered attendees', lower(e.period)::date - 2, u_mgr, p_company from marketing.event e where e.company_id = p_company and lower(e.period) > now();
  select count(*) into v_acts from comms.activity where company_id = p_company;
  perform comms.activity_done(a.id, 'Done — customer confirmed by phone.') from (select id from comms.activity where company_id = p_company and entity = 'crm.lead' and due_on < current_date order by id limit 4) a;

  -- calendar: the meetings behind some of those activities
  insert into comms.calendar_event (name, description, period, location, owner_id, entity, entity_id, company_id, reminders)
  select demo.st(p_blueprint, 'calendar.visit', 'Showroom visit') || ' – ' || c.name, demo.st(p_blueprint, 'calendar.visit_note', 'Walk through the new lounge range and the sit-stand desks.'),
         tstzrange(demo.ts(current_date + 3), demo.ts(current_date + 3) + interval '90 minutes'), demo.st(p_blueprint, 'calendar.location', 'Showroom'), u_mgr, 'core.party', c.party_id, p_company, array[interval '1 day', interval '30 minutes']
    from demo.customers(p_company) c order by c.idx limit 1 returning id into v_cal;
  insert into comms.calendar_attendee (event_id, party_id, status) select v_cal, x, 'accepted' from unnest(array[mgr_p, demo.contact_of(v_key)]) x on conflict do nothing;
  insert into comms.calendar_event (name, period, location, owner_id, company_id, rrule) values ('Weekly sales meeting', tstzrange(date_trunc('week', now()) + interval '9 hours', date_trunc('week', now()) + interval '10 hours'), 'Meeting room 1', u_mgr, p_company, 'FREQ=WEEKLY;BYDAY=MO') returning id into v_cal;
  insert into comms.calendar_attendee (event_id, party_id, status) select v_cal, party_id, 'accepted' from demo.users(p_company) where 'sales_user' = any(roles) or 'sales_manager' = any(roles) on conflict do nothing;
  insert into comms.calendar_event (name, description, period, video_url, owner_id, entity, entity_id, company_id)
  select 'Interview – ' || a.name, 'Second interview with the team lead.', tstzrange(demo.ts(current_date + 2), demo.ts(current_date + 2) + interval '1 hour'), 'https://meet.' || demo.slug(v_name) || '.example/' || a.id, u_hana, 'hr.applicant', a.id, p_company
    from hr.applicant a where a.company_id = p_company and a.status = 'open' order by a.id limit 1;
  return jsonb_build_object('messages', v_msgs, 'activities', v_acts, 'attachments', v_att, 'calendar_events', (select count(*) from comms.calendar_event where company_id = p_company),
                            'ratings', (select count(*) from comms.rating rt where rt.entity = 'project.task' and rt.entity_id in (select t.id from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company)));
end $$;
comment on function demo.seed_chatter(bigint, jsonb) is 'Demo module: messages, notes, followers, attachments, activities, calendar events and ratings on whatever the other modules created.';

-- ---------------------------------------------------------------------
-- workflows: four definitions — large-order approval, expense approval,
-- new-hire onboarding, month-end close — wherever the company has the data
-- they run on, and, for a parent or standalone company, live runs in every
-- state a demo should show: waiting for an approval (one overdue), approved
-- and handed to accounting, failed and needing attention, onboarding tasks,
-- a month-end at its first step. Conditions use the structured filter
-- grammar; raw SQL only where a subquery is unavoidable (seeding runs in
-- maintenance mode, where that is allowed). Subsidiaries get the definitions
-- and start their own runs.
-- ---------------------------------------------------------------------
create function demo.workflow_dated(p_run bigint, p_on date, p_msg_from bigint) returns void language plpgsql as $$
-- the run, its tasks and the system messages it posted take the day it started (the workflow tables load after this file:
-- record, not core.workflow_run)
declare r record; v_at timestamptz := demo.ts(p_on);
begin
  select entity, entity_id into r from core.workflow_run where id = p_run;
  perform demo.dated('core.workflow_run', p_run, v_at);
  perform demo.dated('comms.activity', sr.activity_id, v_at) from core.workflow_step_run sr where sr.run_id = p_run and sr.activity_id is not null;
  perform demo.dated('comms.message', m.id, v_at) from comms.message m where m.id > p_msg_from and m.entity = r.entity and m.entity_id = r.entity_id;
end $$;

create function demo.seed_workflows(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  v_admin bigint := demo.admin(p_company); v_mgr bigint := demo.sales_manager(p_company); v_mgrs bigint[] := demo.user_ids_by_role(p_company, 'sales_manager');
  v_standalone boolean := (select parent_id is null from core.company where id = p_company);
  r_sales bigint := (select id from core.role where code = 'sales_manager'); r_acct bigint := (select id from core.role where code = 'accountant');
  r_hr bigint := (select id from core.role where code = 'hr_officer'); r_admin bigint := (select id from core.role where code = 'admin');
  wf_order bigint; wf_expense bigint; wf_onboard bigint; wf_close bigint; wf_breakdown bigint; r_mfg bigint := (select id from core.role where code = 'mfg_user'); v_dt bigint; v_run bigint; v_sr bigint; v_msg0 bigint; v_act bigint; v_due date; v_user bigint;
  o record; x record; v_exp bigint; v_ccy bigint; v_order_a bigint; v_order_b bigint; i int := 0; v_n_wf int := 0; v_n_runs int := 0;
  v_defined constant date := current_date - 120;   -- when the definitions were written
begin
  insert into comms.template (code, name, entity, channel, subject, body, recipients)
  select 'sales.thank_you', 'Thank-you note', 'sales.sales_order', 'email', 'Thank you for your order {{name}}',
         '<p>Dear customer,</p><p>Your order {{name}} has been delivered and settled. Thank you for your trust; we look forward to working with you again.</p><p>Kind regards,</p>', 'party_id'
   where not exists (select 1 from comms.template where code = 'sales.thank_you' and company_id is not distinct from core.company_id());

  -- 1. large orders: confirmed above 10,000 -> stock reserved -> sales manager -> invoice created, posted, followed until paid
  if exists (select 1 from sales.sales_order where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, trigger_filter, owner_id, company_id)
    values ('sales.sales_order', 'Large order approval',
            'Orders above 10,000 wait for their stock to be reserved, then for the sales manager. The invoice is created automatically, posted by accounting and followed until it is paid; the customer gets a thank-you note.',
            'sales.sales_order.confirmed', '{"gross_total": {"gt": 10000}}', v_admin, p_company) returning id into wf_order;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, action_args, reject_action, condition_sql, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_order, 10, 'Stock reserved', 'wait', null, null, null, '{}', null,
       $w$not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || r.id and t.state in ('draft', 'waiting'))$w$, 'inventory.transfer.done', 5, false, null, '{}'),
      (wf_order, 20, 'Sales manager approval', 'approval', 'role', r_sales, null, '{}', 'sales.order_cancel', null, null, 2, false,
       'Check the margin, the payment terms and the customer''s credit before approving. Rejecting cancels the order.', '{name,party_id,gross_total}'),
      (wf_order, 30, 'Create invoice', 'automated', null, null, 'sales.order_create_invoice', '{}', null, null, null, null, false, null, '{}'),
      (wf_order, 40, 'Post the invoice', 'action', 'role', r_acct, 'accounting.journal_entry_post', '{"p_journal_entry_id": "$result.30"}', null,
       $w$exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name) and not exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name and m.state = 'draft')$w$,
       'accounting.journal_entry.posted', 3, false, 'Check the draft invoice created from the order, then post it.', '{}'),
      (wf_order, 50, 'Paid', 'wait', null, null, null, '{}', null,
       $w$r.invoicing_status = 'invoiced' and not exists (select 1 from accounting.journal_entry m where m.type = 'customer_invoice' and m.origin = r.name and m.state = 'posted' and m.payment_status <> 'paid')$w$,
       'accounting.journal_entry.paid', 30, true, null, '{}'),
      (wf_order, 60, 'Thank-you note', 'automated', null, null, 'comms.send_template', '{"p_template_code": "sales.thank_you"}', null, null, null, null, false, null, '{}');
    perform demo.dated('core.workflow', wf_order, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 2. expenses: submitted -> the employee's manager (skipped when already approved) -> accounting posts -> reimbursed
  if exists (select 1 from hr.expense where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, owner_id, company_id)
    values ('hr.expense', 'Expense approval', 'A submitted expense goes to the employee''s manager, then to accounting for posting, and is followed until it is reimbursed.',
            'hr.expense.submitted', v_admin, p_company) returning id into wf_expense;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, reject_action, reject_action_args, condition_filter, skip_filter, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_expense, 10, 'Manager approval', 'approval', 'employee_manager', null, 'hr.expense_approve', 'hr.expense_refuse', '{"p_reason": "$feedback"}', null,
       '{"state": {"in": ["approved", "posted", "paid"]}}', null, 2, false, 'Approve when it is a business expense within policy; say why when you refuse.', '{name,total,date}'),
      (wf_expense, 20, 'Post to accounting', 'action', 'role', r_acct, 'hr.expense_post', null, '{}', '{"state": {"in": ["posted", "paid"]}}', null, null, 5, false,
       'Post the approved expense as a bill payable to the employee.', '{}'),
      (wf_expense, 30, 'Reimbursed', 'wait', null, null, null, null, '{}', '{"state": "paid"}', null, 'hr.expense.paid', 10, true, null, '{}');
    perform demo.dated('core.workflow', wf_expense, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 3. onboarding: every new employee -> HR prepares the contract -> IT equipment and accounts -> first-week review with the manager
  if exists (select 1 from hr.employee where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, owner_id, company_id)
    values ('hr.employee', 'New-hire onboarding', 'Every new employee gets a contract prepared by HR, equipment and accounts from IT, and a first-week review with their manager.',
            'hr.employee.created', v_admin, p_company) returning id into wf_onboard;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, due_days, instructions, capture, show_fields) values
      (wf_onboard, 10, 'Prepare contract', 'manual', 'role', r_hr, 3, 'Draft the contract from the offer, have it signed and file it under the employee.',
       '[{"key": "contract_type", "label": "Contract type", "data_type": "select", "options": ["permanent", "fixed_term", "intern"], "required": true},
         {"key": "start_date", "label": "Start date", "data_type": "date", "required": true}]', '{name,job_title,department_id}'),
      (wf_onboard, 20, 'IT equipment and access', 'manual', 'role', r_admin, 5, 'Laptop, badge and e-mail / ERP accounts ready for the first day.',
       '[{"key": "laptop", "label": "Laptop handed over", "data_type": "boolean"}, {"key": "badge", "label": "Badge issued", "data_type": "boolean"},
         {"key": "accounts", "label": "Accounts created", "data_type": "boolean", "required": true}]', '{name,work_email}'),
      (wf_onboard, 30, 'First-week review', 'manual', 'employee_manager', null, 7, 'Sit down with the new colleague at the end of the first week.',
       '[{"key": "rating", "label": "First impression", "data_type": "select", "options": ["excellent", "good", "mixed", "concerns"], "required": true},
         {"key": "notes", "label": "Notes", "data_type": "text"}]', '{name}');
    perform demo.dated('core.workflow', wf_onboard, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  -- 4. month-end close on the company itself, started by hand: reconcile -> approved expenses posted -> revaluation -> sign-off
  if exists (select 1 from accounting.journal_entry where company_id = p_company and state = 'posted') then
    insert into core.workflow (entity, name, description, owner_id, company_id)
    values ('core.company', 'Month-end close', 'Bank statements reconciled, approved expenses posted, open foreign-currency items revalued, then signed off by the managing director. Started by hand each month.',
            v_admin, p_company) returning id into wf_close;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, assignee_user_id, action, action_args, condition_sql, wait_topic, due_days, instructions) values
      (wf_close, 10, 'Reconcile bank statements', 'manual', 'role', r_acct, null, null, '{}', null, null, 3, 'Match every statement line of the month; investigate what is left.'),
      (wf_close, 20, 'Approved expenses posted', 'wait', null, null, null, null, '{}', $w$not exists (select 1 from hr.expense x where x.company_id = r.id and x.state = 'approved')$w$, 'hr.expense.posted', 2, null),
      (wf_close, 30, 'Revalue open items', 'action', 'role', r_acct, null, 'accounting.revalue_open_items', '{"p_company_id": "$record_id"}', null, null, 2,
       'Restate open foreign-currency receivables, payables and bank balances at the closing rate.'),
      (wf_close, 40, 'Sign-off', 'approval', 'user', null, v_admin, null, '{}', null, null, 2, 'Review the month''s figures and sign off the close.');
    perform demo.dated('core.workflow', wf_close, v_defined); v_n_wf := v_n_wf + 1;
  end if;

  if not v_standalone then return jsonb_build_object('workflows', v_n_wf, 'runs', 0, 'tasks', 0); end if;

  -- live runs. The orders and employees were created before the definitions existed, so their runs are started by
  -- hand as the person who would have (demo.as_user); one fresh expense goes through the event trigger itself. An
  -- approval is never the requester's: the orders a sales manager owns or entered are left to other examples.
  if wf_order is not null then
    -- A: waiting for the sales manager since a week, overdue
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'to_invoice'
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by (s.delivery_status = 'full'), s.id desc limit 1;
    if found then
      v_order_a := o.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id); perform demo.as_user(null);
      update core.workflow_step_run sr set due_on = core.add_work_days(core.workflow_calendar(sr.assignee_id, p_company), current_date - 7, 2)
       where sr.run_id = v_run and sr.status = 'active' and sr.activity_id is not null returning sr.activity_id, sr.due_on into v_act, v_due;
      update comms.activity set due_on = v_due where id = v_act;
      perform demo.workflow_dated(v_run, current_date - 7, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- B: approved by the sales manager, invoice created by the workflow and posted by the accountant, waiting to be paid
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'to_invoice' and s.delivery_status = 'full'
       and s.id is distinct from v_order_a
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by s.id desc limit 1;
    if found then
      v_order_b := o.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id);
      select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 20;
      if v_sr is not null then
        perform demo.as_user(v_user); perform core.workflow_step_complete(v_sr, 'approved', 'Margin and payment terms checked.');
        select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 40;
        if v_sr is not null then perform demo.as_user(v_user); perform core.workflow_run_action(v_sr, '{}'); end if;
      end if;
      perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 4, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- C: on an order already invoiced: the automated "Create invoice" step fails and the run needs attention from the initiator
    select s.id, coalesce(s.owner_id, v_admin) as initiator into o from sales.sales_order s
     where s.company_id = p_company and s.state = 'confirmed' and s.gross_total > 10000
       and not coalesce(s.owner_id = any(v_mgrs) or s.created_by = any(v_mgrs), false) and s.invoicing_status = 'invoiced' and s.id not in (coalesce(v_order_a, 0), coalesce(v_order_b, 0))
       and not exists (select 1 from inventory.transfer t where t.group_key = 'sales.sales_order:' || s.id and t.state in ('draft', 'waiting'))
     order by (s.owner_id = any(demo.user_ids_by_role(p_company, 'sales_user'))) desc nulls last, s.id desc limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(o.initiator); v_run := core.workflow_start(wf_order, o.id);
      select sr.id, a.owner_id into v_sr, v_user from core.workflow_step_run sr join comms.activity a on a.id = sr.activity_id where sr.run_id = v_run and sr.status = 'active' and sr.sequence = 20;
      if v_sr is not null then perform demo.as_user(v_user); perform core.workflow_step_complete(v_sr, 'approved', 'Fine by me.'); end if;
      perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  if wf_expense is not null then
    select currency_id into v_ccy from core.company where id = p_company;
    -- a fresh claim submitted by someone whose manager signs in: the event starts the run
    select e.id as employee_id, e.user_id into x from hr.employee e join hr.employee m on m.id = e.manager_id
     where e.company_id = p_company and e.active and e.user_id is not null and m.user_id is not null and m.user_id <> e.user_id
     order by (e.user_id = any(demo.user_ids_by_role(p_company, 'sales_user'))) desc, e.id limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(x.user_id);
      insert into hr.expense (company_id, employee_id, name, date, total, currency_id, paid_by, note)
      values (p_company, x.employee_id, 'Train ticket – customer visit', current_date - 2, 38.60, v_ccy, 'employee', 'Return ticket, second class.') returning id into v_exp;
      perform hr.expense_submit(v_exp);
      perform demo.as_user(null);
      perform demo.dated('hr.expense', v_exp, (current_date - 2)::date);
      select id into v_run from core.workflow_run where workflow_id = wf_expense and entity_id = v_exp;
      if v_run is not null then perform demo.workflow_dated(v_run, current_date - 2, v_msg0); v_n_runs := v_n_runs + 1; end if;
    end if;
    -- one approved outside the workflow: the approval is skipped, accounting has it to post
    select id into v_exp from hr.expense where company_id = p_company and state = 'approved' order by id desc limit 1;
    if found then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_expense, v_exp); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 3, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
    -- the largest claim still waiting for its manager, sent on its way by the employee who made it
    select xp.id, coalesce(e.user_id, v_admin) as initiator into x from hr.expense xp join hr.employee e on e.id = xp.employee_id
     where xp.company_id = p_company and xp.state = 'submitted'
       and not exists (select 1 from core.workflow_run r where r.entity = 'hr.expense' and r.entity_id = xp.id) order by xp.total desc, xp.id limit 1;
    if found then
      v_exp := x.id; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(x.initiator); v_run := core.workflow_start(wf_expense, v_exp); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  if wf_onboard is not null then
    -- the two newest colleagues; HR is late with the contract of the earlier one
    for x in select id from hr.employee where company_id = p_company and active order by id desc limit 2 loop
      i := i + 1; v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_onboard, x.id); perform demo.as_user(null);
      if i = 2 then
        update core.workflow_step_run sr set due_on = core.add_work_days(core.workflow_calendar(sr.assignee_id, p_company), current_date - 9, 3)
         where sr.run_id = v_run and sr.status = 'active' and sr.activity_id is not null returning sr.activity_id, sr.due_on into v_act, v_due;
        update comms.activity set due_on = v_due where id = v_act;
        perform demo.workflow_dated(v_run, current_date - 9, v_msg0);
      else
        perform demo.workflow_dated(v_run, current_date - 1, v_msg0);
      end if;
      v_n_runs := v_n_runs + 1;
    end loop;
  end if;

  if wf_close is not null then
    -- started for the month by the calendar, not by a person: the managing director, who signs it off, did not start it
    v_msg0 := (select coalesce(max(id), 0) from comms.message);
    v_run := core.workflow_start(wf_close, p_company);
    perform demo.workflow_dated(v_run, current_date - 1, v_msg0); v_n_runs := v_n_runs + 1;
  end if;

  -- 5. breakdowns: a station stops for a breakdown -> the maintenance request is raised at once -> a technician repairs -> the station is back
  if exists (select 1 from mfg.downtime_reason where company_id = p_company) then
    insert into core.workflow (entity, name, description, trigger_topic, trigger_sql, manual_start, owner_id, company_id)
    values ('mfg.time_log', 'Breakdown response',
            'When a work centre stops for a breakdown, the maintenance request is raised at once for the equipment that failed, a technician has a day to diagnose and repair, and the run waits for the station to report back up.',
            'mfg.downtime.started', $w$exists (select 1 from mfg.downtime_reason d where d.id = r.reason_id and d.category = 'breakdown')$w$, true, v_admin, p_company) returning id into wf_breakdown;
    insert into core.workflow_step (workflow_id, sequence, label, mode, assignee_kind, assignee_role_id, action, action_args, condition_sql, wait_topic, due_days, escalate, instructions, show_fields) values
      (wf_breakdown, 10, 'Raise the maintenance request', 'automated', null, null, 'mfg.maintenance_request_from_downtime', '{"p_time_log_id": "$record_id"}', null, null, null, false, null, '{}'),
      (wf_breakdown, 20, 'Diagnose and repair', 'manual', 'role', r_mfg, null, '{}', null, null, 1, true,
       'Open the maintenance request raised for this breakdown, diagnose, repair or replace, and note what you found. Report the station back up from the floor (mfg.downtime_end) when it runs again.', '{work_center_id,reason,equipment_id,started_at}'),
      (wf_breakdown, 30, 'Station back up', 'wait', null, null, null, '{}', 'r.ended_at is not null', 'mfg.downtime.ended', 1, true, null, '{}');
    perform demo.dated('core.workflow', wf_breakdown, v_defined); v_n_wf := v_n_wf + 1;
    -- the breakdown open right now (seeded by the manufacturing module) gets its run: the request is raised, the technician is on it
    select t.id into v_dt from mfg.time_log t join mfg.work_center w on w.id = t.work_center_id join mfg.downtime_reason d on d.id = t.reason_id
     where w.company_id = p_company and t.ended_at is null and d.category = 'breakdown' order by t.started_at limit 1;
    if v_dt is not null then
      v_msg0 := (select coalesce(max(id), 0) from comms.message);
      perform demo.as_user(v_admin); v_run := core.workflow_start(wf_breakdown, v_dt); perform demo.as_user(null);
      perform demo.workflow_dated(v_run, current_date, v_msg0); v_n_runs := v_n_runs + 1;
    end if;
  end if;

  return jsonb_build_object('workflows', v_n_wf, 'runs', v_n_runs,
                            'tasks', (select count(*) from core.workflow_step_run sr join core.workflow_run r on r.id = sr.run_id join comms.activity a on a.id = sr.activity_id
                                       where r.company_id = p_company and a.state = 'planned'));
end $$;
comment on function demo.seed_workflows(bigint, jsonb) is 'Demo module: large-order approval, expense approval, new-hire onboarding and month-end close as workflow definitions, with live runs (waiting, approved, needing attention, overdue) for a parent or standalone company.';

-- ---------------------------------------------------------------------
-- dates: spread the company's records over the last year. Generic over every
-- table of the domains: a row created by this run gets the business date the
-- module registered (demo.backdate), else a date column it carries (ordered_at,
-- invoiced_on, checked_in_at ...), else its parent row's date, else its replenishment
-- group's, else a random day; other timestamps written as now() by the actions
-- follow. Triggers are off for this step (session_replication_role = replica),
-- so audit and touch triggers do not fire; audit and event timestamps are moved too.
-- ---------------------------------------------------------------------
create function demo.seed_dates(p_company bigint) returns jsonb language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  c_anchors constant text[] := array['ordered_at','invoiced_on','date','checked_in_at','opened_at','paid_at','sent_at','published_at','first_seen_at','starts_on','acquired_on','effective_on','planned_start','scheduled_at','due_on','period','valid','planned'];
  c_reference constant text[] := array['core.country','core.region','core.currency','core.language','core.unit','core.lookup','core.stage','core.tag','core.company','core.app_user','core.party','core.work_calendar','core.resource','core.role'];
  r record; fk record; a text; v_cols text[]; v_scope text; v_src text; v_shift text; v_fix text; v_pass int; v_n int; v_total int := 0; v_tables int := 0; v_pending text[] := '{}'; v_tbl text; v_entity text; v_type text; v_has boolean;
begin
  begin perform set_config('session_replication_role', 'replica', true); exception when others then null; end;
  -- pass 1: every table; pass 2: tables left with undated rows (their parents are dated now); pass 3: the rest get a random day
  for v_pass in 1..3 loop
    for r in select c.oid, n.nspname, c.relname, exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped) as has_cid
               from pg_class c join pg_namespace n on n.oid = c.relnamespace
              where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> '_base'
                and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'created_at' and not a.attisdropped)
                and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped)
              order by 4 desc, 2, 3 loop
      v_tbl := format('%I.%I', r.nspname, r.relname); v_entity := r.nspname || '.' || r.relname;
      continue when v_pass > 1 and v_entity <> all(v_pending);
      select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
      -- scope: rows of this company (shared rows and tables without company_id only when created by this run) ({t} = the row alias)
      v_scope := case when r.has_cid then format('({t}.company_id = %s or ({t}.company_id is null and {t}.created_at = now()))', p_company) else 'true' end;
      -- sources of the date, most specific first
      v_src := 'b.at';
      foreach a in array c_anchors loop
        continue when a <> all(v_cols);
        select format_type(atttypid, null) into v_type from pg_attribute where attrelid = r.oid and attname = a;
        v_src := v_src || case v_type
          when 'timestamp with time zone' then format(', nullif(t.%I, now())', a)
          when 'date' then format(', case when t.%I <> current_date then t.%I::timestamptz + interval ''9 hours'' end', a, a)
          when 'tstzrange' then format(', nullif(lower(t.%I), now())', a)
          when 'daterange' then format(', case when lower(t.%I) <> current_date then lower(t.%I)::timestamptz + interval ''9 hours'' end', a, a)
          else '' end;
      end loop;
      -- the parent document: a same-schema row (lines, work orders, pages ...), never reference data
      for fk in select pn.nspname, pc.relname, a.attname from pg_constraint k join pg_class pc on pc.oid = k.confrelid join pg_namespace pn on pn.oid = pc.relnamespace
                  join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
                 where k.conrelid = r.oid and k.contype = 'f' and array_length(k.conkey, 1) = 1 and pn.nspname = r.nspname and pc.oid <> r.oid
                   and pn.nspname || '.' || pc.relname <> all(c_reference)
                   and exists (select 1 from pg_attribute x where x.attrelid = pc.oid and x.attname = 'created_at' and not x.attisdropped)
                 order by k.conkey[1] limit 3 loop
        v_src := v_src || format(', (select p.created_at from %I.%I p where p.id = t.%I and p.created_at <> now())', fk.nspname, fk.relname, fk.attname);
      end loop;
      if 'group_key' = any(v_cols) then v_src := v_src || ', (select g.at from demo.backdate g where t.group_key = g.entity || '':'' || g.entity_id)'; end if;
      if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then v_src := v_src || ', (select g.at from demo.backdate g where g.entity = t.entity and g.entity_id = t.entity_id)'; end if;
      if v_pass = 3 then v_src := v_src || ', now() - (random() * 400 + 7) * interval ''1 day'''; end if;
      -- timestamps the actions wrote as now() move along, all of a row's by the same offset (a log opened and closed at once
      -- stays in order); registered rows also take the date on their date columns
      v_shift := '';
      for fk in select a.attname from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.atttypid = 'timestamptz'::regtype
                 and a.attname not in ('created_at','updated_at','deleted_at') and not a.attgenerated <> '' loop
        v_shift := v_shift || format(', %I = case when t.%I = now() then least(now(), s.at + s.rnd * 3 * interval ''1 day'') else t.%I end', fk.attname, fk.attname, fk.attname);
      end loop;
      for fk in select a.attname from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.atttypid = 'date'::regtype and a.attname in ('date','invoiced_on') loop
        v_shift := v_shift || format(', %I = case when s.registered and t.%I = current_date then s.at::date else t.%I end', fk.attname, fk.attname, fk.attname);
      end loop;
      execute format($q$
        with s as (select t.id, least(now(), coalesce(%s)) as at, b.at is not null as registered, random() as rnd from %s t left join demo.backdate b on b.entity = %L and b.entity_id = t.id
                    where %s and (t.created_at = now() or b.at is not null))
        update %s t set created_at = s.at, updated_at = least(now(), s.at + (random() * 20) * interval '1 day') %s from s where s.id = t.id and s.at is not null$q$,
        v_src, v_tbl, v_entity, replace(v_scope, '{t}', 't'), v_tbl, v_shift);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      if v_pass = 1 then v_tables := v_tables + 1; end if;
      if v_pass < 3 then
        execute format('select exists (select 1 from %s t where %s and t.created_at = now())', v_tbl, replace(v_scope, '{t}', 't')) into v_has;
        if v_has then v_pending := array_append(v_pending, v_entity); else v_pending := array_remove(v_pending, v_entity); end if;
      end if;
      if v_pass = 1 then
        -- the audit trail and the event stream follow the rows they describe
        execute format('update core.audit_log a set at = case when a.operation = ''insert'' then x.created_at else greatest(x.created_at, x.updated_at) end from %s x where a.entity = %L and a.entity_id = x.id and a.at = now() and %s', v_tbl, v_entity, replace(v_scope, '{t}', 'x'));
        execute format('update core.event v set occurred_at = greatest(x.created_at, x.updated_at) from %s x where v.entity = %L and v.entity_id = x.id and v.occurred_at = now() and %s', v_tbl, v_entity, replace(v_scope, '{t}', 'x'));
      end if;
    end loop;
  end loop;
  -- journal lines carry their entry's date
  update accounting.journal_line l set date = m.date from accounting.journal_entry m where m.id = l.journal_entry_id and m.company_id = p_company and l.date is distinct from m.date;
  delete from demo.backdate;
  begin perform set_config('session_replication_role', 'origin', true); exception when others then null; end;
  return jsonb_build_object('tables', v_tables, 'rows', v_total);
end $$;
comment on function demo.seed_dates(bigint) is 'Back-dates a company''s records over the last year, generically across every table: registered business dates, date columns, parent rows, replenishment groups, else random; audit and event timestamps follow.';

-- ---------------------------------------------------------------------
-- seed_company: the legal entity with its localisation pack, exchange
-- rates, demo users (only roles the chosen modules need, always admin and
-- a read-only agent), the modules in dependency order, chatter, dates.
-- Split in three so a provisioning endpoint can run each module in its own
-- transaction and report progress: seed_open → seed_module (×n) → seed_close.
-- Each piece sets app.company_ids for its transaction and expects maintenance
-- mode (no app.user_id).
-- ---------------------------------------------------------------------
create function demo.seed_open(p_blueprint jsonb default '{}') returns jsonb language plpgsql as $$
declare
  bp jsonb := coalesce(p_blueprint, '{}'); v_name text; v_cc text; v_cur text; v_vat text; v_parent bigint; v_company bigint; v_pack jsonb; v_pack_res jsonb; v_ccy_code text;
  v_mods text[]; v_users jsonb := '[]'; v_prefix text; r record; p bigint; u bigint; v_country bigint; v_dom text; v_ov jsonb; v_extra jsonb;
begin
  v_name := demo.bp(bp, 'company.name', 'Northwind Trading'); v_cc := upper(demo.bp(bp, 'company.country', 'BE')); v_cur := demo.bp(bp, 'company.currency');
  v_parent := (bp #>> '{company,parent_id}')::bigint;
  v_prefix := demo.prefix(bp);
  perform set_config('client_min_messages', 'warning', true);
  v_vat := coalesce(bp #>> '{company,vat}', demo.vat(v_cc, abs(hashtext(v_name)) % 7000 + 11));
  perform setseed(((abs(hashtext(v_name)) % 997) / 1000.0));   -- deterministic content per company name
  v_mods := demo.resolve_modules(case when bp ? 'domains' then array(select jsonb_array_elements_text(bp -> 'domains')) end);
  v_company := core.company_open(v_name, v_cc, v_cur, v_vat, v_parent);
  perform set_config('app.company_ids', v_company::text, true);
  select id into v_country from core.country where code = v_cc;
  -- localisation pack, then the legal entity's own details
  v_pack := coalesce(bp -> 'pack', (select body from demo.pack where code = lower(v_cc)));
  if v_pack is null then raise exception 'demo: no localisation pack for % — load packs/%.json into demo.pack or pass "pack" in the blueprint', v_cc, lower(v_cc); end if;
  v_pack_res := accounting.load_pack(v_company, v_pack);
  v_dom := coalesce(split_part(bp #>> '{company,email}', '@', 2), demo.slug(v_name) || '.example');
  update core.party p set street = coalesce(bp #>> '{company,street}', p.street), zip = coalesce(bp #>> '{company,zip}', p.zip), city = coalesce(bp #>> '{company,city}', p.city),
         email = coalesce(bp #>> '{company,email}', 'info@' || v_dom), phone = coalesce(bp #>> '{company,phone}', demo.phone(v_cc)), website = coalesce(bp #>> '{company,website}', 'https://' || v_dom),
         company_registry = coalesce(bp #>> '{company,registry}', p.company_registry),
         latitude = coalesce((bp #>> '{company,latitude}')::numeric, p.latitude), longitude = coalesce((bp #>> '{company,longitude}')::numeric, p.longitude)
   where p.id = (select party_id from core.company where id = v_company);
  if bp #> '{company,extra}' is not null then
    select coalesce(jsonb_object_agg(e.key, e.value), '{}') into v_extra from jsonb_each(bp #> '{company,extra}') e where exists (select 1 from core.custom_field f where f.entity = 'core.company' and f.key = e.key);
    update core.company set extra = extra || v_extra where id = v_company;
  end if;
  -- exchange rates: units of foreign currency per 1 unit of company currency, a year of history
  select cu.code into v_ccy_code from core.company c join core.currency cu on cu.id = c.currency_id where c.id = v_company;
  if v_ccy_code = 'EUR' then
    perform core.set_rates('{"GBP": 0.8460, "USD": 1.0420, "CHF": 0.9390}', (current_date - 400)::date, v_company);
    perform core.set_rates('{"GBP": 0.8520, "USD": 1.0810, "CHF": 0.9420}', (current_date - 180)::date, v_company);
    perform core.set_rates('{"GBP": 0.8580, "USD": 1.1050, "CHF": 0.9350}', (current_date - 30)::date, v_company);
  elsif v_ccy_code = 'GBP' then
    perform core.set_rates('{"EUR": 1.1820, "USD": 1.2320}', (current_date - 400)::date, v_company);
    perform core.set_rates('{"EUR": 1.1650, "USD": 1.2880}', (current_date - 30)::date, v_company);
  else
    perform core.set_rates('{"EUR": 0.9200, "USD": 1.0000, "GBP": 0.7900}', (current_date - 400)::date, v_company);
    perform core.set_rates('{"EUR": 0.9050, "USD": 1.0000, "GBP": 0.7750}', (current_date - 30)::date, v_company);
  end if;

  -- users: a subsidiary may inherit its parent's multi-company users; otherwise the standard logins relevant to the modules
  if bp ->> 'users' = 'inherit' and v_parent is not null then
    insert into core.user_company (user_id, company_id)
    select user_id, v_company from demo.users(v_parent) where roles && array['admin','sales_manager','accountant','hr_officer','agent_readonly','billing','marketing_user','project_user'] on conflict do nothing;
    select coalesce(jsonb_agg(jsonb_build_object('login', login, 'role', (select x from unnest(roles) x where x <> 'employee' limit 1), 'user_id', user_id, 'inherited', true) order by user_id), '[]') into v_users from demo.users(v_company);
  else
    for r in select * from demo.default_users() where kind <> 'portal' and (relevant = '{}' or relevant && v_mods) loop
      v_ov := coalesce(bp -> 'users' -> r.login, '{}');
      insert into core.party (name, kind, email, phone, job_title, country_id, is_employee, company_id)
      values (coalesce(v_ov ->> 'name', r.name), 'person', coalesce(v_ov ->> 'email', case when r.kind = 'agent' then r.email || '@agents.' || v_dom else r.email || '@' || v_dom end), r.phone,
              coalesce(v_ov ->> 'job', r.job), v_country, r.kind = 'internal', case when demo.shared(bp) then null else v_company end) returning id into p;
      insert into core.app_user (login, party_id, kind, company_id, tz, lang, notification_channel)
      values (v_prefix || r.login, p, r.kind, v_company, r.tz, 'en_GB', case when r.kind = 'internal' then 'inbox' else 'email' end) returning id into u;
      insert into core.user_role select u, id from core.role where code = any(r.roles);
      insert into core.user_company values (u, v_company);
      v_users := v_users || jsonb_build_object('login', v_prefix || r.login, 'role', (select x from unnest(r.roles) x where x <> 'employee' limit 1), 'user_id', u);
    end loop;
  end if;
  return jsonb_build_object('company_id', v_company, 'name', v_name, 'modules', to_jsonb(v_mods), 'users', v_users, 'pack', v_pack_res);
end $$;
comment on function demo.seed_open(jsonb) is 'First step of demo.seed_company: legal entity, localisation pack, exchange rates and the demo users the chosen modules need. Returns {company_id, name, modules, users, pack}.';

create function demo.seed_module(p_company bigint, p_module text, p_blueprint jsonb default '{}') returns jsonb language plpgsql as $$
declare v_res jsonb;
begin
  if p_module <> all (array(select code from demo.modules())) then raise exception 'demo: unknown module "%"', p_module; end if;
  perform set_config('client_min_messages', 'warning', true), set_config('app.company_ids', p_company::text, true);
  execute format('select demo.%I($1, $2)', 'seed_' || case p_module when 'project' then 'projects' else p_module end) into v_res using p_company, coalesce(p_blueprint, '{}');
  return v_res;
end $$;
comment on function demo.seed_module(bigint, text, jsonb) is 'Second step of demo.seed_company, once per module in demo.modules() order: runs demo.seed_<module> for the company and returns its counts.';

create function demo.seed_close(p_company bigint, p_blueprint jsonb default '{}') returns jsonb language plpgsql as $$
declare bp jsonb := coalesce(p_blueprint, '{}'); v_mods text[]; v_users jsonb := '[]'; v_prefix text := demo.prefix(coalesce(p_blueprint, '{}')); v_counts jsonb := '{}';
        v_login text; v_contact bigint; v_cust record; u bigint;
begin
  perform set_config('client_min_messages', 'warning', true), set_config('app.company_ids', p_company::text, true);
  v_mods := demo.resolve_modules(case when bp ? 'domains' then array(select jsonb_array_elements_text(bp -> 'domains')) end);
  -- the portal customer: a contact of the key account, once the contacts exist
  if 'contacts' = any(v_mods) and (bp ->> 'users') is distinct from 'inherit' and exists (select 1 from demo.default_users() where kind = 'portal' and relevant && v_mods) then
    select c.party_id, c.name into v_cust from demo.customers(p_company) c order by c.idx limit 1;
    v_contact := demo.contact_of(v_cust.party_id);
    if v_contact is not null and v_contact <> v_cust.party_id then
      v_login := v_prefix || coalesce(bp #>> '{users,globex,login}', case when v_cust.name = 'Globex Corporation' then 'globex' else left(demo.slug(v_cust.name), 10) end);
      insert into core.app_user (login, party_id, kind, company_id, tz, lang, notification_channel) values (v_login, v_contact, 'portal', p_company, 'Europe/Brussels', 'en_GB', 'email') returning id into u;
      insert into core.user_role select u, id from core.role where code = 'portal';
      insert into core.user_company values (u, p_company);
      v_users := v_users || jsonb_build_object('login', v_login, 'role', 'portal', 'user_id', u);
    end if;
  end if;
  v_counts := v_counts || jsonb_build_object('chatter', demo.seed_chatter(p_company, bp));
  v_counts := v_counts || jsonb_build_object('dates', demo.seed_dates(p_company));
  -- year-end closing and the VAT filing look at dates, so they run once the history is back-dated
  if 'accounting' = any(v_mods) then
    v_counts := v_counts || jsonb_build_object('closing', demo.seed_closing(p_company, bp), 'vat', demo.seed_vat(p_company, bp));
  end if;
  update core.app_user set last_login_at = demo.ts((current_date - (id % 5)::int)::date) where company_id = p_company and kind <> 'public';
  return jsonb_build_object('users', v_users, 'counts', v_counts);
end $$;
comment on function demo.seed_close(bigint, jsonb) is 'Last step of demo.seed_company: the portal customer, chatter and back-dating. Returns {users (added), counts: {chatter, dates}}.';

create function demo.seed_company(p_blueprint jsonb default '{}') returns jsonb language plpgsql as $$
declare
  t0 timestamptz := clock_timestamp(); bp jsonb := coalesce(p_blueprint, '{}'); v_open jsonb; v_close jsonb; v_company bigint; v_counts jsonb := '{}'; m text; v_prev_cos text;
begin
  v_prev_cos := current_setting('app.company_ids', true);
  v_open := demo.seed_open(bp);
  v_company := (v_open ->> 'company_id')::bigint;
  -- the modules, in dependency order
  for m in select jsonb_array_elements_text(v_open -> 'modules') loop
    v_counts := v_counts || jsonb_build_object(m, demo.seed_module(v_company, m, bp));
  end loop;
  v_close := demo.seed_close(v_company, bp);
  v_counts := v_counts || (v_close -> 'counts');
  perform set_config('app.company_ids', coalesce(v_prev_cos, ''), true);
  return jsonb_build_object('company_id', v_company, 'name', v_open ->> 'name', 'modules', v_open -> 'modules', 'users', (v_open -> 'users') || (v_close -> 'users'), 'counts', v_counts,
                            'took_ms', round(extract(epoch from clock_timestamp() - t0) * 1000));
end $$;
comment on function demo.seed_company(jsonb) is 'Provision a demo company from a blueprint: legal entity and localisation pack, exchange rates, demo users for the chosen modules (always an administrator and a read-only agent), the modules in dependency order, chatter and back-dating. Returns {company_id, users, counts, took_ms}.';
