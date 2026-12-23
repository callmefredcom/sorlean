-- Every row of a business belongs to its company (tests/23_users.sql):
--   * Contacts, files, chatter (messages, activities, events), payment terms, analytic accounts and rules, templates,
--     channels, mail servers, teams, departments, jobs, leave types, lunch vendors, applicants, vehicles, carriers,
--     locations, supply routes, lots, packages, mailing lists, campaigns, equipment, maintenance requests, tasks,
--     loyalty programs, quote templates, and now product categories and attributes, belong to the request's company by
--     default. A row without a company is shared by every company and kept by platform administrators, with what hangs
--     off it; so are web pages and visitors without a site.
--   * A company's own card (core.party) stays shared, so the group sees who it trades with, and is kept by that
--     company's people; core.company_open creates it so, and counts platform administrators as core.is_platform_admin does.
--   * A party's bank accounts are seen and kept by those who see the party.
--   * The sales manager role writes the catalog and reads the stock, as its description says.
--   * The demo seeds categories and attributes per company (shared for a shared blueprint); demo.purge_company removes
--     an expired demo company's audit entries under the activity-purge setting.
-- Data: on a single-company installation, the rows above without a company become that company's (its own card
-- excepted), so the people who keep them today keep doing so. With several companies they stay shared.

-- rows this migration fills in are not changes anyone made: no updated_at bump and no audit entry (core.backfilling)
select set_config('app.backfill', 'on', true), core.trust_begin();

-- ---------------------------------------------------------------- a company's own rows by default
alter table catalog.category add column if not exists company_id bigint references core.company;
alter table catalog.attribute add column if not exists company_id bigint references core.company;
alter table accounting.payment_term alter column company_id set default core.company_id();
alter table accounting.analytic_account alter column company_id set default core.company_id();
alter table accounting.analytic_rule alter column company_id set default core.company_id();
alter table comms.template alter column company_id set default core.company_id();
alter table comms.channel alter column company_id set default core.company_id();
alter table comms.mail_server alter column company_id set default core.company_id();
alter table crm.team alter column company_id set default core.company_id();
alter table hr.department alter column company_id set default core.company_id();
alter table hr.job alter column company_id set default core.company_id();
alter table hr.leave_type alter column company_id set default core.company_id();
alter table hr.lunch_supplier alter column company_id set default core.company_id();
alter table inventory.carrier alter column company_id set default core.company_id();
alter table inventory.location alter column company_id set default core.company_id();
alter table inventory.supply_route alter column company_id set default core.company_id();
alter table marketing.mailing_list alter column company_id set default core.company_id();
alter table sales.loyalty_program alter column company_id set default core.company_id();
alter table sales.quote_template alter column company_id set default core.company_id();
alter table mfg.equipment alter column company_id set default core.company_id();
alter table comms.activity alter column company_id set default core.company_id();
alter table comms.calendar_event alter column company_id set default core.company_id();
alter table comms.message alter column company_id set default core.company_id();
alter table core.attachment alter column company_id set default core.company_id();
alter table hr.applicant alter column company_id set default core.company_id();
alter table hr.vehicle alter column company_id set default core.company_id();
alter table inventory.lot alter column company_id set default core.company_id();
alter table inventory.package alter column company_id set default core.company_id();
alter table marketing.campaign alter column company_id set default core.company_id();
alter table mfg.maintenance_request alter column company_id set default core.company_id();
alter table project.task alter column company_id set default core.company_id();
alter table core.party alter column company_id set default core.company_id();
alter table catalog.category alter column company_id set default core.company_id();
alter table catalog.attribute alter column company_id set default core.company_id();
comment on column accounting.payment_term.company_id is 'Company whose payment term it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column accounting.analytic_account.company_id is 'Company whose analytic account it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column accounting.analytic_rule.company_id is 'Company whose analytic rule it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.template.company_id is 'Company whose template it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.channel.company_id is 'Company whose channel it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.mail_server.company_id is 'Company whose mail server it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column crm.team.company_id is 'Company whose team it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.department.company_id is 'Company whose department it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.job.company_id is 'Company whose job position it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.leave_type.company_id is 'Company whose leave type it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.lunch_supplier.company_id is 'Company whose lunch vendor it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.carrier.company_id is 'Company whose carrier it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.location.company_id is 'Company whose location it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.supply_route.company_id is 'Company whose route it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column marketing.mailing_list.company_id is 'Company whose list it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column sales.loyalty_program.company_id is 'Company whose program it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column sales.quote_template.company_id is 'Company whose template it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column mfg.equipment.company_id is 'Company whose equipment it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.activity.company_id is 'Company whose activity it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.calendar_event.company_id is 'Company whose event it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column comms.message.company_id is 'Company whose message it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.attachment.company_id is 'Company whose file it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.applicant.company_id is 'Company whose applicant it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.vehicle.company_id is 'Company whose vehicle it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.lot.company_id is 'Company whose lot it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column inventory.package.company_id is 'Company whose package it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column marketing.campaign.company_id is 'Company whose campaign it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column mfg.maintenance_request.company_id is 'Company whose request it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column project.task.company_id is 'Company whose task it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column core.party.company_id is 'Company the contact is seen within (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.category.company_id is 'Company whose category it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.attribute.company_id is 'Company whose attribute it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

do $$
declare v_company bigint;
begin
  if (select count(*) from core.company) = 1 then
    select id into v_company from core.company;
    update accounting.payment_term set company_id = v_company where company_id is null;
    update accounting.analytic_account set company_id = v_company where company_id is null;
    update accounting.analytic_rule set company_id = v_company where company_id is null;
    update comms.template set company_id = v_company where company_id is null;
    update comms.channel set company_id = v_company where company_id is null;
    update comms.mail_server set company_id = v_company where company_id is null;
    update crm.team set company_id = v_company where company_id is null;
    update hr.department set company_id = v_company where company_id is null;
    update hr.job set company_id = v_company where company_id is null;
    update hr.leave_type set company_id = v_company where company_id is null;
    update hr.lunch_supplier set company_id = v_company where company_id is null;
    update inventory.carrier set company_id = v_company where company_id is null;
    update inventory.location set company_id = v_company where company_id is null;
    update inventory.supply_route set company_id = v_company where company_id is null;
    update marketing.mailing_list set company_id = v_company where company_id is null;
    update sales.loyalty_program set company_id = v_company where company_id is null;
    update sales.quote_template set company_id = v_company where company_id is null;
    update mfg.equipment set company_id = v_company where company_id is null;
    update comms.activity set company_id = v_company where company_id is null;
    update comms.calendar_event set company_id = v_company where company_id is null;
    update comms.message set company_id = v_company where company_id is null;
    update core.attachment set company_id = v_company where company_id is null;
    update hr.applicant set company_id = v_company where company_id is null;
    update hr.vehicle set company_id = v_company where company_id is null;
    update inventory.lot set company_id = v_company where company_id is null;
    update inventory.package set company_id = v_company where company_id is null;
    update marketing.campaign set company_id = v_company where company_id is null;
    update mfg.maintenance_request set company_id = v_company where company_id is null;
    update project.task set company_id = v_company where company_id is null;
    update core.party set company_id = v_company where company_id is null and id not in (select party_id from core.company);
    update catalog.category set company_id = v_company where company_id is null;
    update catalog.attribute set company_id = v_company where company_id is null;
    update web.page set company_id = v_company where company_id is null;
    update web.visitor set company_id = v_company where company_id is null;
  end if;
end $$;

-- ---------------------------------------------------------------- the sales manager's catalog
insert into core.role_grant (role_id, domain, level, scope)
select r.id, g.domain, g.level, 'all' from core.role r, (values ('catalog', 'write'), ('inventory', 'read')) g(domain, level)
 where r.code = 'sales_manager'
on conflict (role_id, domain, level) do nothing;

-- ---------------------------------------------------------------- a new company's card is shared
create or replace function core.company_open(p_name text, p_country_code text, p_currency_code text default null, p_vat text default null, p_parent_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_country core.country; v_cur bigint; v_party bigint; v_id bigint; v_platform bigint[];
begin
  perform core.require('core', 'admin');
  -- opened through the API, the platform administrators (core admins working in every active company) stay so: they get
  -- the new company too; a maintenance session (the setup wizard, the first install) links whom it decides itself
  select coalesce(array_agg(u.id), '{}') into v_platform from core.app_user u
   where core.uid() is not null and u.active
     and exists (select 1 from core.user_role ur join core.role_grant g using (role_id) where ur.user_id = u.id and g.domain in ('core', '*') and g.level = 'admin')
     and not exists (select 1 from core.company c where c.active and c.id is distinct from u.company_id
                        and not exists (select 1 from core.user_company uc where uc.user_id = u.id and uc.company_id = c.id));
  select * into v_country from core.country where code = upper(p_country_code);
  if not found then perform core.fail('unknown_country', format('no country with ISO code %s', p_country_code)); end if;
  select id into v_cur from core.currency where code = upper(coalesce(p_currency_code, (select code from core.currency where id = v_country.currency_id)));
  if v_cur is null then perform core.fail('unknown_currency', 'currency not found'); end if;
  -- a company's own card is shared: every company sees who it trades with in the group
  insert into core.party (name, kind, country_id, vat, company_id) values (p_name, 'company', v_country.id, p_vat, null) returning id into v_party;
  insert into core.company (name, party_id, currency_id, country_id, parent_id) values (p_name, v_party, v_cur, v_country.id, p_parent_id) returning id into v_id;
  insert into core.user_company (user_id, company_id)
  select x, v_id from unnest(v_platform || core.uid()) x where x is not null on conflict do nothing;
  perform core.emit('core.company.created', 'core.company', v_id, jsonb_build_object('country', v_country.code), v_id);
  return v_id;
end $$;
comment on function core.company_open(text, text, text, text, bigint) is '@action Create a company (legal entity) in a country: creates its party record, sets its currency (default: the country''s) and gives the calling user, and the platform administrators, access to it (in a maintenance session, nobody). Next: load a localisation pack with accounting.load_pack and create a warehouse. Returns the company id.';

-- ---------------------------------------------------------------- the demo seeds each company's categories and attributes
create or replace function demo.seed_catalog(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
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

create or replace function demo.seed_mfg(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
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

create or replace function demo.seed_marketing(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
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

create or replace function demo.seed_web(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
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

-- ---------------------------------------------------------------- an expired demo company leaves with its audit entries
create or replace function demo.purge_company(p_company bigint) returns jsonb language plpgsql set app.activity_purge = 'on' as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing','demo'];
  t record; v_pass int; v_n int; v_deleted bigint := 0; v_failed text[]; v_party bigint; v_name text; v_users int; v_err text; v_shared bigint[]; v_id bigint; v_step_runs bigint[]; v_steps bigint[];
begin
  select name, party_id into v_name, v_party from core.company where id = p_company;
  if v_name is null then return jsonb_build_object('company_id', p_company, 'status', 'missing'); end if;
  -- maintenance mode: no application user, so soft delete, action-only and permission guards step aside; FKs still hold.
  -- The whole deletion is one block: if anything in it fails, nothing of it stays and the company is deactivated instead.
  begin
    perform set_config('app.user_id', '', true), set_config('app.company_ids', p_company::text, true), set_config('client_min_messages', 'warning', true),
            set_config('app.action', 'on', true);
    -- posted entries are frozen by design; a company that no longer exists has no books to protect
    alter table accounting.journal_entry disable trigger journal_entry_before;
    alter table accounting.journal_line disable trigger journal_line_before;
    -- workflow steps and step runs have no company of their own: their ids, to take their history along at the end
    select coalesce(array_agg(r.id), '{}') into v_step_runs from core.workflow_step_run r join core.workflow_run w on w.id = r.run_id where w.company_id = p_company;
    select coalesce(array_agg(x.id), '{}') into v_steps from core.workflow_step x join core.workflow w on w.id = x.workflow_id where w.company_id = p_company;
    -- workflow runs first (step runs cascade; their tasks are activities a guard protects while the run is live), then the
    -- definitions (steps cascade) — the run -> workflow foreign key does not cascade, and neither table may hold up the rest
    delete from core.workflow_run where company_id = p_company;
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    delete from core.workflow where company_id = p_company;
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    -- draft invoices and bills before the orders they come from: deleting an order line would make a draft recompute its
    -- tax lines, with the trigger that completes new lines switched off above
    delete from accounting.journal_entry where company_id = p_company and state = 'draft';
    get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
    -- contacts its people created without a company (a converted lead's organisation and contact person) are shared:
    -- they lose their owner so the users can go, and are deleted at the end unless another company uses them
    select coalesce(array_agg(id order by parent_id is null, id), '{}') into v_shared from core.party
     where company_id is null and owner_id in (select id from core.app_user where company_id = p_company) and id not in (select party_id from core.company);
    update core.party set owner_id = null where id = any(v_shared);
    -- company rows, a few passes so parents referenced from other company rows go once their dependants are gone
    for v_pass in 1..8 loop
      v_failed := '{}';
      for t in select c.oid::regclass as tbl from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> 'company'
                  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped)
                order by n.nspname desc, c.relname loop
        begin
          v_deleted := v_deleted + demo.purge_children(t.tbl, format('select id from %s where company_id = %s', t.tbl, p_company));
          if t.tbl = 'core.party'::regclass then   -- the legal entity's own party goes with the company row
            execute 'delete from core.party where company_id = $1 and id <> $2' using p_company, v_party;
          else
            execute format('delete from %s where company_id = $1', t.tbl) using p_company;
          end if;
          get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
        exception when foreign_key_violation or restrict_violation then
          v_failed := array_append(v_failed, t.tbl::text);
        end;
      end loop;
      exit when cardinality(v_failed) = 0;
      if v_pass >= 3 then perform demo.purge_unlink(f::regclass, p_company) from unnest(v_failed) f; end if;
    end loop;
    if cardinality(v_failed) > 0 then raise exception 'rows left in %', array_to_string(v_failed, ', '); end if;
    -- taggings and followers point at rows by (entity, entity_id): drop the ones left dangling
    for t in select distinct entity from core.tagging where to_regclass(entity) is not null loop
      execute format('delete from core.tagging where entity = $1 and not exists (select 1 from %s x where x.id = core.tagging.entity_id)', t.entity) using t.entity;
    end loop;
    for t in select distinct entity from comms.follower where to_regclass(entity) is not null loop
      execute format('delete from comms.follower where entity = $1 and not exists (select 1 from %s x where x.id = comms.follower.entity_id)', t.entity) using t.entity;
    end loop;
    -- the legal entity itself (user_company rows cascade), then its party
    delete from core.company where id = p_company;
    delete from core.party where id = v_party;
    foreach v_id in array v_shared loop   -- contact persons first, then their organisations
      begin
        delete from core.party where id = v_id;
        get diagnostics v_n = row_count; v_deleted := v_deleted + v_n;
      exception when foreign_key_violation or restrict_violation then null;   -- another company uses it: it stays
      end;
    end loop;
    -- the history of the deletions above (written by the audit triggers as they ran) goes with the company too
    delete from core.audit_log where company_id = p_company;
    delete from core.audit_log where (entity = 'core.workflow_step_run' and entity_id = any(v_step_runs)) or (entity = 'core.workflow_step' and entity_id = any(v_steps))
                                  or (entity = 'core.party' and entity_id = v_party);
    delete from core.event where company_id = p_company;
    -- the deferred balance check on journal lines queued an event per deleted line; run them now (the lines are gone,
    -- so they pass), or the triggers cannot be switched back on in this transaction
    set constraints all immediate;
    alter table accounting.journal_entry enable trigger journal_entry_before;
    alter table accounting.journal_line enable trigger journal_line_before;
  exception when others then
    v_err := sqlerrm;   -- the block's changes are rolled back, the triggers are back on
    update core.company set active = false where id = p_company;
    update core.app_user set active = false where company_id = p_company and kind <> 'public';
    get diagnostics v_users = row_count;
    update core.credential set expires_at = least(coalesce(expires_at, now()), now()) where user_id in (select id from core.app_user where company_id = p_company);
    return jsonb_build_object('company_id', p_company, 'name', v_name, 'status', 'deactivated', 'users_deactivated', v_users, 'error', left(v_err, 300));
  end;
  return jsonb_build_object('company_id', p_company, 'name', v_name, 'status', 'deleted', 'rows_deleted', v_deleted);
end $$;
comment on function demo.purge_company(bigint) is 'Removes a demo company and everything it owns, children before parents through the foreign keys, all or nothing. If something cannot be deleted the company and its users are deactivated instead (API keys die). Returns a report.';

-- ---------------------------------------------------------------- policies: shared rows, company cards, bank accounts
create or replace function core.apply_conventions() returns text language plpgsql as $$
declare
  c_schemas constant text[] := array['core','comms','catalog','crm','sales','accounting','inventory','purchasing','mfg','hr','project','pos','web','marketing'];
  -- core tables only administrators may write (configuration and security)
  c_admin_write constant text[] := array['core.rls_rule','core.app_user','core.user_company','core.role','core.role_grant','core.user_role','core.company','core.setting',
        'core.setting_definition','core.sequence','core.job','core.webhook','core.automation','core.hook','core.custom_field','core.currency','core.country',
        'core.region','core.language','core.certificate','core.device','core.audit_log','core.event','core.report_template',
        'core.llm_price','core.llm_call','core.workflow_run','core.workflow_step_run','core.attachment_slot','core.webhook_delivery',
        'core.notification_rule','core.field_permission'];
  -- tables every company shares (security, global configuration, reference data): platform administrators only
  c_platform_write constant text[] := array['core.rls_rule','core.role','core.role_grant','core.setting','core.setting_definition','core.job',
        'core.automation','core.hook','core.custom_field','core.currency','core.country','core.region','core.language','core.llm_price',
        'core.attachment_slot','core.notification_rule','core.field_permission','core.lookup','core.stage','core.unit','core.search_field',
        'core.bank','comms.blocklist','comms.activity_type','comms.alias','comms.chatbot_step'];
  -- tables whose rows belong to a company or, without one, are shared: the shared rows are the platform administrators'
  c_shared_rows constant text[] := array['core.tag','core.currency_rate','core.work_calendar','core.time_off','core.resource',
        'catalog.product','catalog.price_list','catalog.supplier_price','catalog.combo','core.party','core.attachment',
        'accounting.payment_term','accounting.analytic_account','accounting.analytic_rule','comms.template','comms.channel','comms.mail_server',
        'comms.activity','comms.calendar_event','comms.message','crm.team','hr.department','hr.job','hr.leave_type','hr.lunch_supplier',
        'hr.applicant','hr.vehicle','inventory.carrier','inventory.location','inventory.supply_route','inventory.lot','inventory.package',
        'marketing.mailing_list','marketing.campaign','mfg.equipment','mfg.maintenance_request','project.task','sales.loyalty_program',
        'sales.quote_template','web.page','web.visitor','catalog.category','catalog.attribute'];
  c_admin_read constant text[] := array['hr.employee_private','core.certificate','core.webhook','core.credential','core.webhook_delivery'];
  -- tables every signed-in user may read whatever their roles (reference data needed to use anything)
  c_public_read constant text[] := array['core.currency','core.country','core.region','core.language','core.unit','core.lookup','core.stage','core.tag',
        'core.setting_definition','core.custom_field','core.translation','core.currency_rate','core.llm_price','core.attachment_slot',
        'core.notification_rule'];
  r record; v_tbl text; v_cols text[]; v_flags text; v_dom text; v_parent record; v_own text; v_party text; v_company text;
  v_read text; v_write text; v_n int := 0; v_idx int := 0; v_sel text; v_lr text; v_lw text; v_default text; col record; v_missing text;
  v_skip text; v_search text; v_internal text[] := '{}'; v_visible text; v_company_write text; v_chain record; v_from text; v_root text; v_i int;
begin
  -- visibility of attached rows: for the main business tables (audited or searchable) a set-based test that the
  -- planner turns into one hashed or indexed lookup per query; any other target goes through core.can_see per row
  select 'case entity ' || coalesce(string_agg(format('when %L then entity_id in (select id from %I.%I)', n.nspname || '.' || c.relname, n.nspname, c.relname), ' '
                                               order by n.nspname, c.relname) || ' ', '') || 'else core.can_see(entity, entity_id) end'
    into v_visible
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind = 'r' and n.nspname = any(c_schemas)
     and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped)
     and not exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'entity_id' and not a.attisdropped)
     -- the workflow tables are left to core.can_see: a run's own policy uses this expression, and a static branch
     -- back to the run's children would make the policies recursive
     and n.nspname || '.' || c.relname not like 'core.workflow%'
     and (obj_description(c.oid) ~ '\| flags:.*\maudited\M' or exists (select 1 from core.search_field s where s.entity = n.nspname || '.' || c.relname));
  for r in select c.oid, n.nspname, c.relname, obj_description(c.oid) as descr
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> '_base' order by 1 loop
    v_tbl := format('%I.%I', r.nspname, r.relname);
    if r.descr is null then v_missing := concat_ws(', ', v_missing, v_tbl); continue; end if;
    select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
    v_flags := coalesce(substring(r.descr from '\| flags: (.*)$'), '');
    v_dom := r.nspname;
    -- internal tables are touched only by definer functions: no API access at all
    if v_flags ~ '\minternal\M' then
      v_internal := array_append(v_internal, v_tbl);
      continue;
    end if;

    -- 1. touch
    if 'updated_at' = any(v_cols) then
      execute format('drop trigger if exists zz_touch on %s; create trigger zz_touch before update on %s for each row execute function core.touch()', v_tbl, v_tbl);
    end if;
    -- 2. audit (secret and [no-audit] columns are passed as arguments so they are never logged)
    if v_flags ~ '\maudited\M' then
      select coalesce(string_agg(quote_literal(a.attname), ', '), '') into v_skip from pg_attribute a
       where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
         and (col_description(r.oid, a.attnum) like '%never returned by the API%' or col_description(r.oid, a.attnum) like '%[no-audit]%');
      execute format('drop trigger if exists zz_audit on %s; create trigger zz_audit after insert or update or delete on %s for each row execute function core.audit(%s)', v_tbl, v_tbl, v_skip);
    end if;
    -- 8. custom fields, soft delete, search
    if 'extra' = any(v_cols) then
      execute format('drop trigger if exists aa_check_extra on %s; create trigger aa_check_extra before insert or update of extra on %s for each row execute function core.check_extra()', v_tbl, v_tbl);
      if exists (select 1 from core.custom_field where entity = r.nspname || '.' || r.relname)
         and not exists (select 1 from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0] where i.indrelid = r.oid and a.attname = 'extra') then
        execute format('create index %I on %s using gin (extra jsonb_path_ops)', 'gin_' || r.nspname || '_' || r.relname || '_extra', v_tbl);
      end if;
    end if;
    if 'deleted_at' = any(v_cols) then
      execute format('drop trigger if exists aa_soft_delete on %s; create trigger aa_soft_delete before delete on %s for each row execute function core.soft_delete()', v_tbl, v_tbl);
      execute format('create index if not exists %I on %s (id) where deleted_at is null', 'live_' || r.nspname || '_' || r.relname, v_tbl);
      -- a row in the trash does not hold on to its unique values (barcode, code ...)
      for col in select i.indexrelid::regclass as idx, pg_get_indexdef(i.indexrelid) as def, pg_get_expr(i.indpred, i.indrelid) as pred
                   from pg_index i where i.indrelid = r.oid and i.indisunique and not i.indisprimary
                    and not exists (select 1 from pg_constraint k where k.conindid = i.indexrelid)
                    and coalesce(pg_get_expr(i.indpred, i.indrelid), '') !~ 'deleted_at' loop
        execute format('drop index %s', col.idx);
        execute case when col.pred is null then col.def || ' WHERE deleted_at IS NULL'
                     else replace(col.def, ' WHERE ' || col.pred, ' WHERE ((' || col.pred || ') AND deleted_at IS NULL)') end;
      end loop;
      if exists (select 1 from pg_constraint k where k.conrelid = r.oid and k.contype = 'u') then
        raise exception '% has a trash (deleted_at) and a UNIQUE constraint; use a unique index instead so trashed rows are left out', v_tbl;
      end if;
    end if;
    -- e-mail addresses are checked where they are stored (constraint <column>_format)
    for col in select a.attname, a.attndims > 0 or format_type(a.atttypid, null) like '%[]' as is_array from pg_attribute a
                where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.attname ~ 'email'
                  and (a.atttypid = 'citext'::regtype or format_type(a.atttypid, null) = 'citext[]')
                  and not exists (select 1 from pg_constraint k where k.conrelid = r.oid and k.conname = a.attname || '_format') loop
      execute format('alter table %s add constraint %I check (%s)', v_tbl, col.attname || '_format',
                     case when col.is_array then format('core.are_emails(%I::text[])', col.attname)
                          else format('core.is_email(%I::text)', col.attname) end);
    end loop;
    v_search := core.search_expression(r.oid::regclass);
    if v_search is distinct from (select col_description(r.oid, a.attnum) from pg_attribute a where a.attrelid = r.oid and a.attname = 'search_vector' and not a.attisdropped) then
      execute format('alter table %s drop column if exists search_vector', v_tbl);
      if v_search is not null then
        execute format('alter table %s add column search_vector tsvector generated always as (%s) stored', v_tbl, v_search);
        execute format('comment on column %s.search_vector is %L', v_tbl, v_search);
        execute format('create index %I on %s using gin (search_vector)', 'fts_' || r.nspname || '_' || r.relname, v_tbl);
      end if;
      select array_agg(attname::text) into v_cols from pg_attribute where attrelid = r.oid and attnum > 0 and not attisdropped;
    end if;
    -- 3. action-only columns
    for col in select a.attname, pg_get_expr(d.adbin, d.adrelid) as def
                 from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and col_description(r.oid, a.attnum) like '%[action-only]%' loop
      v_default := regexp_replace(coalesce(col.def, ''), '^''(.*)''::[a-z ]+$', '\1');
      execute format('drop trigger if exists %I on %s; create trigger %I before insert or update of %I on %s for each row execute function core.guard_action_only(%L, %L)',
                     'aa_guard_' || col.attname, v_tbl, 'aa_guard_' || col.attname, col.attname, v_tbl, col.attname, v_default);
    end loop;
    -- 4. polymorphic links
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      execute format('drop trigger if exists aa_check_entity on %s; create trigger aa_check_entity before insert or update of entity on %s for each row execute function core.check_entity()', v_tbl, v_tbl);
    end if;
    if 'id' = any(v_cols) and 'extra' = any(v_cols) and v_tbl not in ('comms.message','comms.activity','comms.rating','core.attachment') then
      execute format('drop trigger if exists zz_purge_links on %s; create trigger zz_purge_links after delete on %s for each row execute function core.purge_links()', v_tbl, v_tbl);
    end if;

    -- 6. row-level security ------------------------------------------------
    execute format('alter table %s enable row level security', v_tbl);
    execute format('drop policy if exists p_select on %s; drop policy if exists p_insert on %s; drop policy if exists p_update on %s; drop policy if exists p_delete on %s', v_tbl, v_tbl, v_tbl, v_tbl);
    v_lr := case when v_tbl = any(c_admin_read) then 'admin' else 'read' end;
    v_lw := case when v_tbl = any(c_admin_write) or v_tbl = any(c_admin_read) then 'admin' else 'write' end;
    -- "private" tables are read with the same scope as they are written (e.g. employees: own rows only)
    if v_flags ~ '\mprivate\M' then v_lr := 'write'; end if;

    v_company := case when 'company_id' = any(v_cols) and v_tbl <> 'core.user_company'
                      then '(company_id is null or company_id = any((select core.company_ids())::bigint[]))' else 'true' end;
    -- administrators' tables: a row shared by every company (no company) is the platform administrators' to change
    v_company_write := case when 'company_id' = any(v_cols) and (v_tbl = any(c_admin_write) or v_tbl = any(c_shared_rows)) and v_tbl <> 'core.user_company'
                            then '(company_id = any((select core.company_ids())::bigint[]) or (company_id is null and (select core.is_platform_admin())))'
                            else v_company end;
    -- a child table (NOT NULL, ON DELETE CASCADE foreign key to a parent) is visible when its parent is
    select format('%I.%I', pn.nspname, pc.relname) as parent, a.attname as col into v_parent
      from pg_constraint k join pg_class pc on pc.oid = k.confrelid join pg_namespace pn on pn.oid = pc.relnamespace
      join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
     where k.conrelid = r.oid and k.contype = 'f' and k.confdeltype = 'c' and a.attnotnull and array_length(k.conkey, 1) = 1
       and k.confrelid <> r.oid and pn.nspname = any(c_schemas)
       and not ('owner_id' = any(v_cols)) and not (v_flags ~ '\mprivate\M')
       and not ('company_id' = any(v_cols) and 'party_id' = any(v_cols))
     order by (pn.nspname = r.nspname) desc, k.conkey[1] limit 1;

    v_own := case when 'owner_id' = any(v_cols) then '(owner_id = (select core.uid()) or owner_id is null)'
                  when v_tbl = 'hr.employee' then '(user_id = (select core.uid()))'
                  when 'employee_id' = any(v_cols) and r.nspname in ('hr','project','accounting') then '(employee_id = (select hr.my_employee_id()))'
                  when 'user_id' = any(v_cols) then '(user_id = (select core.uid()))'
                  else 'true' end;
    v_party := case when v_tbl = 'core.party' then '(id = any((select core.my_party_ids())::bigint[]))'
                      when v_tbl = 'comms.message' then '(kind <> ''note'' and exists (select 1 from comms.follower f where f.entity = message.entity and f.entity_id = message.entity_id and f.party_id = any((select core.my_party_ids())::bigint[])))'
                      when 'party_id' = any(v_cols) then '(party_id = any((select core.my_party_ids())::bigint[]))'
                      when (r.nspname in ('catalog','web') and v_tbl <> 'catalog.supplier_price') or v_tbl = any(c_public_read) then 'true'
                      else 'false' end;
    if v_parent.parent is not null then
      v_read  := format('(select core.perm_scope(%L, %L)) is not null and exists (select 1 from %s p where p.id = %I)', v_dom, v_lr, v_parent.parent, v_parent.col);
      v_write := format('(select core.perm_scope(%L, %L)) is not null and exists (select 1 from %s p where p.id = %I)', v_dom, v_lw, v_parent.parent, v_parent.col);
    else
      v_read  := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company, v_dom, v_lr, v_own, v_party);
      v_write := format('%s and case (select core.perm_scope(%L, %L)) when ''all'' then true when ''own'' then %s when ''party'' then %s else false end',
                        v_company_write, v_dom, v_lw, v_own, v_party);
    end if;
    if v_tbl = any(c_platform_write) then v_write := format('(%s) and (select core.is_platform_admin())', v_write); end if;
    -- a child row (a company's exchange rate under its currency) still keeps to the companies of its company_id
    if v_tbl = any(c_shared_rows) and v_parent.parent is not null then v_write := format('(%s) and %s', v_write, v_company_write); end if;
    -- per-user rows: one's own; saved filters shared by everyone (no user) are read by all and kept by platform administrators
    if v_tbl = 'core.idempotency_key' then
      v_read := '(user_id = (select core.uid()))'; v_write := v_read;
    elsif v_tbl = 'core.saved_filter' then
      v_read  := '(select core.perm_scope(''core'', ''read'')) is not null and (user_id = (select core.uid()) or user_id is null)';
      v_write := '(select core.perm_scope(''core'', ''write'')) is not null and (user_id = (select core.uid()) or (user_id is null and (select core.is_platform_admin())))';
    -- message deliveries are read and written through their message
    elsif v_tbl = 'comms.delivery' then
      v_read  := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_read);
      v_write := format('(%s) and exists (select 1 from comms.message m where m.id = delivery.message_id)', v_write);
    end if;
    -- a company's own row, and links of users to companies, are written within one's own companies only
    if v_tbl = 'core.company' then v_write := format('(%s) and (id = any((select core.company_ids())::bigint[]) or (select core.is_platform_admin()))', v_write); end if;
    if v_tbl = 'core.user_company' then v_write := format('(%s) and company_id = any((select core.company_ids())::bigint[])', v_write); end if;
    -- sign-in factors and API keys: one's own, and an administrator's for the people of their companies
    if v_tbl = 'core.credential' then
      v_read  := '((select core.perm_scope(''core'', ''read'')) is not null and user_id = (select core.uid()))'
                 || ' or ((select core.perm_scope(''core'', ''admin'')) is not null and core.user_manageable(user_id))';
      v_write := format('(%s) and core.user_manageable(user_id)', v_write);
    end if;
    -- a company's own card (shared, so the group sees who it trades with) is kept by that company's people
    if v_tbl = 'core.party' then
      v_write := format('(%s) or ((select core.perm_scope(''core'', ''write'')) = ''all'' and company_id is null and id in (select c.party_id from core.company c where c.id = any((select core.company_ids())::bigint[])))', v_write);
    end if;
    -- a party's bank accounts are seen and kept by those who see the party
    if v_tbl = 'core.party_bank_account' then
      v_read  := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_read);
      v_write := format('(%s) and exists (select 1 from core.party p where p.id = party_id)', v_write);
    end if;
    if v_tbl = any(c_public_read) then v_read := '(select core.uid()) is not null'; end if;
    if v_tbl = 'core.tag' then v_read := '(select core.uid()) is not null and (company_id is null or company_id = any((select core.company_ids())::bigint[]))'; end if;
    -- one's own companies only: a signed-in user of one tenant never lists the others, nor their people
    if v_tbl = 'core.company' then v_read := '(select core.uid()) is not null and id = any((select core.company_ids())::bigint[])'; end if;
    if v_tbl = 'core.app_user' then v_read := '((select core.perm_scope(''core'', ''read'')) = ''all'' and (company_id is null or company_id = any((select core.company_ids())::bigint[]))) or id = (select core.uid())'; end if;
    -- language-model usage: everyone reads their own calls, administrators all calls of their companies
    if v_tbl = 'core.llm_call' then v_read := format('user_id = (select core.uid()) or ((select core.perm_scope(''core'', ''admin'')) is not null and %s)', v_company); end if;
    -- a row attached to another row (message, attachment, tag, activity, audit entry, event ...) is only visible through it
    if 'entity' = any(v_cols) and 'entity_id' = any(v_cols) then
      v_read  := format('(%s) and %s', v_read, case when v_tbl in ('core.audit_log', 'core.event')
                                                     then '((select core.perm_scope(''core'', ''admin'')) is not null or ' || v_visible || ')'
                                                     else v_visible end)
                 || case when v_tbl = 'core.audit_log' then ' and core.audit_readable(entity, changes)' else '' end;   -- history shows no field hidden from the reader
      -- a translation is changed by whoever may change the row it translates (a shared row: a platform administrator)
      v_write := format('(%s) and %s', v_write, case when v_tbl = 'core.translation' then 'core.can_change(entity, entity_id)' else 'core.can_see(entity, entity_id)' end);
    end if;
    -- workflows: definitions are read by whoever may read the entity's domain and written by its designers (admin level
    -- in that domain); a run is seen through its record or by the people involved in it (initiator, task holders);
    -- a task (activity) is always seen by its owner, even when the record is hidden from them
    if v_tbl = 'core.workflow' then
      v_read  := format('%s and (select core.perm_scope(split_part(entity, ''.'', 1), ''read'')) is not null', v_company);
      v_write := format('%s and core.workflow_designer(entity)', v_company);
    elsif v_tbl = 'core.workflow_step' then
      v_write := 'core.workflow_designer_of(workflow_id)';
    elsif v_tbl = 'core.workflow_run' then
      v_read  := format('%s and (%s or core.workflow_involved(id))', v_company, v_visible);
    elsif v_tbl = 'comms.activity' then
      v_read  := format('(%s) or owner_id = (select core.uid())', v_read);
    end if;
    insert into core.rls_rule (entity, domain, read_level, write_level, read_expr, write_expr, parent, parent_col)
    values (r.nspname || '.' || r.relname, v_dom, v_lr, v_lw, v_read, v_write, replace(v_parent.parent, '"', ''), v_parent.col)
    on conflict (entity) do update set domain = excluded.domain, read_level = excluded.read_level, write_level = excluded.write_level,
           read_expr = excluded.read_expr, write_expr = excluded.write_expr, parent = excluded.parent, parent_col = excluded.parent_col;
    execute format('create policy p_select on %s for select to erp_api using (%s)', v_tbl, v_read);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_tbl, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_tbl, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_tbl, v_write);

    -- grants: everything except secret columns (comment says "never returned by the API")
    select string_agg(quote_ident(a.attname), ', ') into v_sel from pg_attribute a
     where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and coalesce(col_description(r.oid, a.attnum), '') not like '%never returned by the API%';
    execute format('revoke all on %s from erp_api', v_tbl);
    -- append-only tables are written by the database alone (triggers and definer functions)
    if v_flags !~ '\mappend-only\M' then execute format('grant insert, update, delete on %s to erp_api', v_tbl); end if;
    v_n := v_n + 1;
  end loop;
  if v_missing is not null then raise exception 'tables without a comment: %', v_missing; end if;
  -- a child of a shared row (a shared product's variants, a shared calendar's slots), at any depth, is the platform
  -- administrators' too: its write rule follows its parents up to the table whose rows carry the company
  for v_chain in select entity, parent, parent_col from core.rls_rule where parent is not null order by entity loop
    v_from := format('%s a0', v_chain.parent::regclass); v_root := v_chain.parent; v_i := 0;
    while not v_root = any(c_shared_rows) loop
      select parent, parent_col into r from core.rls_rule where entity = v_root;
      exit when r.parent is null;
      v_i := v_i + 1;
      v_from := v_from || format(' join %s a%s on a%s.id = a%s.%I', r.parent::regclass, v_i, v_i, v_i - 1, r.parent_col);
      v_root := r.parent;
    end loop;
    continue when not v_root = any(c_shared_rows);
    v_write := format('(%s) and exists (select 1 from %s where a0.id = %I and (a%s.company_id is not null or (select core.is_platform_admin())))',
                      (select write_expr from core.rls_rule where entity = v_chain.entity), v_from, v_chain.parent_col, v_i);
    update core.rls_rule set write_expr = v_write where entity = v_chain.entity;
    execute format('drop policy p_insert on %1$s; drop policy p_update on %1$s; drop policy p_delete on %1$s', v_chain.entity::regclass);
    execute format('create policy p_insert on %s for insert to erp_api with check (%s)', v_chain.entity::regclass, v_write);
    execute format('create policy p_update on %s for update to erp_api using (%s) with check (%s)', v_chain.entity::regclass, v_write, v_write);
    execute format('create policy p_delete on %s for delete to erp_api using (%s)', v_chain.entity::regclass, v_write);
  end loop;

  -- 5. foreign-key indexes (skipping columns that already lead an index)
  for r in select format('%I.%I', n.nspname, c.relname) as tbl, a.attname
             from pg_constraint k join pg_class c on c.oid = k.conrelid join pg_namespace n on n.oid = c.relnamespace
             join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            where k.contype = 'f' and n.nspname = any(c_schemas) and array_length(k.conkey, 1) = 1
              -- needed for fast cascades, plus the columns lists are commonly filtered on
              and (k.confdeltype in ('c', 'n') or a.attname in ('company_id','party_id','variant_id','product_id','employee_id','owner_id','project_id','task_id','account_id','journal_id','location_id','lot_id','stage_id'))
              and not exists (select 1 from pg_index i where i.indrelid = k.conrelid and i.indkey[0] = k.conkey[1])
            group by 1, 2 loop
    execute format('create index if not exists %I on %s (%I)', 'fk_' || replace(replace(r.tbl, '.', '_'), '"', '') || '_' || r.attname, r.tbl, r.attname);
    v_idx := v_idx + 1;
  end loop;

  execute format('grant usage on schema %s to erp_api', array_to_string(c_schemas, ', '));
  for r in select unnest(c_schemas) as s loop
    execute format('grant usage on all sequences in schema %I to erp_api; grant select on all tables in schema %I to erp_api', r.s, r.s);
  end loop;
  for r in select unnest(v_internal) as t loop
    execute format('revoke all on %s from erp_api', r.t);
  end loop;
  -- core.can_see with one static branch per table: plpgsql caches each branch's plan, so the check costs an index
  -- probe per row instead of planning a dynamic query per row
  select string_agg(format('    when %L then return exists (select 1 from %I.%I where id = p_id);', n.nspname || '.' || c.relname, n.nspname, c.relname),
                    E'\n' order by n.nspname, c.relname) into v_sel
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind = 'r' and n.nspname = any(c_schemas) and c.relname <> '_base'
     and format('%I.%I', n.nspname, c.relname) <> all (v_internal)
     and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped);
  execute format($f$create or replace function core.can_see(p_entity text, p_id bigint) returns boolean language plpgsql stable as $b$
begin
  if p_entity is null or p_id is null then return true; end if;
  -- runs as the caller: the target table's own row-level security decides
  case p_entity
%s
    else return false;
  end case;
end $b$ $f$, v_sel);
  -- column privileges (secrets, field permissions) on top of the blanket grants above
  perform core.sync_field_grants();
  -- 7. functions. Anything that changes data runs with definer rights (so one action can touch several
  --    domains) and a pinned search_path; only functions documented as '@action' stay callable by erp_api,
  --    and each of those checks the caller's rights itself. Read-only (STABLE) functions run as the caller,
  --    so RLS applies to what they return.
  for r in select p.oid::regprocedure as sig, p.provolatile, p.prosecdef, coalesce(obj_description(p.oid), '') as descr
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = any(c_schemas) and p.prokind = 'f'
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    if r.provolatile = 'v' then
      execute format('alter function %s security definer set search_path = pg_catalog, public, pg_temp', r.sig);
      if r.descr not like '@action%' then
        execute format('revoke execute on function %s from public', r.sig);
      end if;
    end if;
  end loop;
  grant execute on function core.fail(text, text, text, text) to erp_api;
  grant execute on function core.hard_delete_mode(boolean) to erp_api;   -- DELETE ?permanent=true (the deletes stay policy-checked)
  grant execute on function core.authenticate(text), core.begin_request(text, bigint[]),
                              core.idempotency_claim(text, text, text), core.idempotency_put(text, jsonb),
                              core.llm_log(text, text, text, int, int, int, text, text) to erp_api;
  return format('%s tables secured, %s foreign-key indexes created', v_n, v_idx);
end $$;

select core.trust_end(), set_config('app.backfill', '', true);
