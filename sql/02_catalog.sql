-- =====================================================================
-- SORlean · 02_catalog — products, variants, attributes, price lists.
-- =====================================================================

create table catalog.category (
  like core._base including all,
  name       text not null,
  parent_id  bigint references catalog.category,
  costing_method text not null default 'standard' check (costing_method in ('standard','average','fifo')),
  valuation  text not null default 'periodic' check (valuation in ('periodic','perpetual')),
  removal_strategy text not null default 'fifo' check (removal_strategy in ('fifo','lifo','fefo','closest','least_packages')),
  package_reservation text not null default 'partial' check (package_reservation in ('full','partial')),
  company_id bigint references core.company default core.company_id()
);
comment on table catalog.category is 'Internal product category driving costing, inventory valuation and default accounts (see accounting.category_account).';
comment on column catalog.category.company_id is 'Company whose category it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table catalog.product (
  like core._base including all,
  name        text not null,
  kind        text not null default 'goods' check (kind in ('goods','service','combo')),
  is_stocked boolean not null default false,
  tracking    text not null default 'none' check (tracking in ('none','lot','serial')),
  category_id bigint references catalog.category,
  unit_id      bigint not null references core.unit,
  purchase_unit_id bigint references core.unit,
  sales_price  numeric not null default 0,
  description text,
  sales_description text,
  purchase_description text,
  can_sell      boolean not null default true,
  can_purchase boolean not null default true,
  can_expense  boolean not null default false,
  can_rent    boolean not null default false,
  invoicing_basis   text not null default 'order' check (invoicing_basis in ('order','delivery')),
  billing_basis      text not null default 'receipt' check (billing_basis in ('purchase','receipt')),
  service_creates  text not null default 'nothing' check (service_creates in ('nothing','task','project','task_in_new_project','event_registration','course_access','membership')),
  delivery_lead_days   numeric not null default 0,
  weight      numeric,
  volume      numeric,
  hs_code     text,
  country_of_origin_id bigint references core.country,
  sequence    int not null default 10,
  is_pos_available boolean not null default false,
  pos_category_ids bigint[] not null default '{}',
  is_published boolean not null default false,
  web_description text,
  web_slug    text,
  ribbon      text,
  company_id  bigint references core.company default core.company_id(),
  owner_id    bigint references core.app_user,
  active      boolean not null default true,
  deleted_at timestamptz
);
comment on table catalog.product is 'Sellable/purchasable item as presented to users; stock and pricing details live on its variants. | flags: audited';
comment on column catalog.product.company_id is 'Company whose product it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.product.is_pos_available is 'Sold at the point of sale: the product appears on the tills of the company''s registers. [label: Available in POS]';
comment on column catalog.product.pos_category_ids is 'Screen categories under which the product appears on the till (pos.category). [label: POS categories] [references pos.category]';
comment on column catalog.product.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';
comment on column catalog.product.kind is 'goods = physical; service = intangible; combo = bundle chosen from catalog.combo.';
comment on column catalog.product.is_stocked is 'Track on-hand quantity in inventory (goods only).';
comment on column catalog.product.service_creates is 'What confirming a sale of this service creates automatically.';
create index on catalog.product using gin (name gin_trgm_ops);

create table catalog.variant (
  like core._base including all,
  product_id bigint not null references catalog.product on delete cascade,
  sku        text,
  barcode    text,
  cost       numeric not null default 0,
  extra_price numeric not null default 0,
  weight     numeric,
  volume     numeric,
  combination text not null default '',
  active     boolean not null default true,
  unique (product_id, combination)
);
comment on table catalog.variant is 'Concrete stock-keeping unit of a product (one per attribute combination; every product has at least one). This is what order lines and stock movements reference.';
comment on column catalog.variant.cost is 'Unit cost in company currency: manual for standard costing, maintained by inventory for average/FIFO (set directly only while none is in stock).';
comment on column catalog.variant.combination is 'Sorted comma-separated attribute value ids; empty for a single-variant product.';
create unique index on catalog.variant (barcode) where barcode is not null;
create index on catalog.variant (sku);

create function catalog.product_default_variant() returns trigger language plpgsql as $$
begin
  insert into catalog.variant (product_id) values (new.id);
  return new;
end $$;
create trigger product_default_variant after insert on catalog.product
  for each row execute function catalog.product_default_variant();

create table catalog.attribute (
  like core._base including all,
  name     text not null,
  display  text not null default 'radio' check (display in ('radio','pills','select','color','multi','image')),
  variant_policy text not null default 'always' check (variant_policy in ('always','dynamic','never')),
  sequence int not null default 10,
  company_id bigint references core.company default core.company_id()
);
comment on table catalog.attribute is 'Product characteristic such as Size or Colour. variant_policy never = option recorded on the order line only.';
comment on column catalog.attribute.company_id is 'Company whose attribute it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table catalog.attribute_value (
  like core._base including all,
  attribute_id bigint not null references catalog.attribute on delete cascade,
  name      text not null,
  sequence  int not null default 10,
  html_color text,
  is_custom boolean not null default false,
  default_price_extra numeric not null default 0,
  unique (attribute_id, name)
);
comment on table catalog.attribute_value is 'Possible value of an attribute (e.g. Red).';
comment on column catalog.attribute_value.is_custom is 'The customer types the value when ordering. [label: Free text]';

create table catalog.product_option (
  like core._base including all,
  product_id bigint not null references catalog.product on delete cascade,
  attribute_value_id bigint not null references catalog.attribute_value on delete cascade,
  extra_price numeric not null default 0,
  excluded_with bigint[] not null default '{}',
  unique (product_id, attribute_value_id)
);
comment on table catalog.product_option is 'Attribute value offered on a product, with its price surcharge and incompatible values.';

create table catalog.variant_attribute_value (
  variant_id bigint not null references catalog.variant on delete cascade,
  attribute_value_id bigint not null references catalog.attribute_value,
  primary key (variant_id, attribute_value_id)
);
comment on table catalog.variant_attribute_value is 'Attribute values that define a variant.';

create table catalog.combo (
  like core._base including all,
  name text not null,
  company_id bigint references core.company default core.company_id()
);
comment on table catalog.combo is 'A choice group inside a combo product ("pick one drink").';
comment on column catalog.combo.company_id is 'Company whose choice group it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table catalog.combo_item (
  like core._base including all,
  combo_id   bigint not null references catalog.combo on delete cascade,
  variant_id bigint not null references catalog.variant,
  extra_price numeric not null default 0
);
comment on table catalog.combo_item is 'Selectable variant within a combo choice.';

create table catalog.product_combo (
  product_id bigint not null references catalog.product on delete cascade,
  combo_id   bigint not null references catalog.combo,
  sequence   int not null default 10,
  primary key (product_id, combo_id)
);
comment on table catalog.product_combo is 'Choice groups that make up a combo product.';

create table catalog.price_list (
  like core._base including all,
  name        text not null,
  currency_id bigint not null references core.currency,
  company_id  bigint references core.company default core.company_id(),
  country_groups text[] not null default '{}',
  sequence    int not null default 10,
  is_selectable_online boolean not null default false,
  promo_code  text,
  active      boolean not null default true
);
comment on table catalog.price_list is 'Set of pricing rules in one currency, assigned to customers, websites or POS.';
comment on column catalog.price_list.company_id is 'Company whose price list it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table catalog.price_rule (
  like core._base including all,
  price_list_id bigint not null references catalog.price_list on delete cascade,
  product_id   bigint references catalog.product on delete cascade,
  variant_id   bigint references catalog.variant on delete cascade,
  category_id  bigint references catalog.category on delete cascade,
  min_qty      numeric not null default 0,
  valid        daterange not null default '(,)',
  method       text not null default 'fixed' check (method in ('fixed','discount','formula')),
  base         text not null default 'sales_price' check (base in ('sales_price','cost','price_list')),
  base_price_list_id bigint references catalog.price_list,
  fixed_price  numeric,
  percent      numeric not null default 0,
  surcharge    numeric not null default 0,
  rounding     numeric,
  min_margin   numeric,
  max_margin   numeric,
  check (method <> 'fixed' or fixed_price is not null)
);
comment on table catalog.price_rule is 'One pricing rule; the most specific matching rule wins (variant > product > category > all, then highest min_qty). discount/formula: price = base x (1 - percent/100) + surcharge, rounded, clamped to margins over cost.';
create index on catalog.price_rule (price_list_id, variant_id, product_id, category_id);

create table catalog.supplier_price (
  like core._base including all,
  party_id  bigint not null references core.party on delete cascade,
  product_id  bigint not null references catalog.product on delete cascade,
  variant_id  bigint references catalog.variant on delete cascade,
  supplier_sku  text,
  supplier_name text,
  min_qty     numeric not null default 0,
  price       numeric not null default 0,
  discount    numeric not null default 0,
  currency_id bigint not null references core.currency,
  lead_days   int not null default 1,
  valid       daterange not null default '(,)',
  sequence    int not null default 10,
  company_id  bigint references core.company default core.company_id()
);
comment on table catalog.supplier_price is 'Vendor price list entry: who sells the product, at what price, minimum quantity and lead time. First match by sequence is the default vendor.';
comment on column catalog.supplier_price.company_id is 'Company whose vendor price it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table catalog.product_unit (
  like core._base including all,
  product_id bigint not null references catalog.product on delete cascade,
  variant_id bigint references catalog.variant on delete cascade,
  unit_id     bigint not null references core.unit,
  barcode    text unique,
  can_sell   boolean not null default true,
  can_purchase boolean not null default true,
  unique nulls not distinct (product_id, variant_id, unit_id)
);
comment on table catalog.product_unit is 'Additional unit or packaging a product may be sold/bought in (box of 6, pallet) with its own barcode.';

-- ---------------------------------------------------------------------
create function catalog.price(
  p_variant_id bigint, p_qty numeric default 1, p_price_list_id bigint default null,
  p_date date default current_date, p_depth int default 0)
returns numeric language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
-- definer rights: a cost-based rule needs the variant's cost, which the caller may not be allowed to read; the
-- caller's right to the variant and the price list is checked first
declare v record; r catalog.price_rule; v_base numeric; v_price numeric; v_cat bigint[]; v_rate numeric := 1;
begin
  perform core.require_row('catalog.variant', p_variant_id, 'read');
  if p_price_list_id is not null then perform core.require_row('catalog.price_list', p_price_list_id, 'read'); end if;
  select va.id, va.cost, va.extra_price, p.id as product_id, p.sales_price, p.category_id
    into v from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = p_variant_id;
  if not found then perform core.fail('not_found', format('variant %s not found', p_variant_id)); end if;
  v_price := v.sales_price + v.extra_price
           + coalesce((select sum(pav.extra_price) from catalog.variant_attribute_value vav
                         join catalog.product_option pav on pav.attribute_value_id = vav.attribute_value_id and pav.product_id = v.product_id
                        where vav.variant_id = v.id), 0);
  if p_price_list_id is null or p_depth > 5 then return v_price; end if;
  with recursive c as (select id, parent_id from catalog.category where id = v.category_id
                       union all select k.id, k.parent_id from catalog.category k join c on k.id = c.parent_id)
  select array_agg(id) into v_cat from c;
  select * into r from catalog.price_rule x
   where x.price_list_id = p_price_list_id and x.min_qty <= p_qty and x.valid @> p_date
     and (x.variant_id is null or x.variant_id = v.id)
     and (x.product_id is null or x.product_id = v.product_id)
     and (x.category_id is null or x.category_id = any(v_cat))
   order by (x.variant_id is not null) desc, (x.product_id is not null) desc, (x.category_id is not null) desc, x.min_qty desc, x.id
   limit 1;
  if not found then
    return v_price * (select core.rate(pl.currency_id, coalesce(pl.company_id, core.company_id()), p_date) from catalog.price_list pl where pl.id = p_price_list_id);
  end if;
  if r.method = 'fixed' then return r.fixed_price; end if;
  -- list price and cost are in company currency; rules of a foreign-currency price list work in that currency
  select core.rate(pl.currency_id, coalesce(pl.company_id, core.company_id()), p_date) into v_rate from catalog.price_list pl where pl.id = p_price_list_id;
  v_price := v_price * v_rate; v.cost := v.cost * v_rate;
  v_base := case r.base when 'cost' then v.cost
                        when 'price_list' then catalog.price(p_variant_id, p_qty, r.base_price_list_id, p_date, p_depth + 1)
                        else v_price end;
  v_price := v_base * (1 - r.percent / 100.0);
  if r.rounding is not null and r.rounding > 0 then v_price := round(v_price / r.rounding) * r.rounding; end if;
  v_price := v_price + r.surcharge;
  if r.min_margin is not null then v_price := greatest(v_price, v.cost + r.min_margin); end if;
  if r.max_margin is not null then v_price := least(v_price, v.cost + r.max_margin); end if;
  return v_price;
end $$;
comment on function catalog.price(bigint, numeric, bigint, date, int) is '@action Unit sales price of a variant for a quantity under a price list on a date, in the price list''s currency (company currency without a price list). List price plus attribute extras when no rule matches. Read-only.';

create function catalog.generate_variants(p_product_id bigint) returns int language plpgsql as $$
declare v_combo bigint[]; v_key text; n int := 0; v_id bigint;
begin
  perform core.require_row('catalog.product', p_product_id, 'write');
  for v_combo in
    with recursive attrs as (
      select av.attribute_id, array_agg(av.id order by av.sequence, av.id) as vals,
             row_number() over (order by a.sequence, a.id) as rn
        from catalog.product_option pav
        join catalog.attribute_value av on av.id = pav.attribute_value_id
        join catalog.attribute a on a.id = av.attribute_id and a.variant_policy = 'always'
       where pav.product_id = p_product_id group by av.attribute_id, a.sequence, a.id),
    combos as (
      select 1::bigint as rn, array[x] as combo from attrs, unnest(vals) x where rn = 1
      union all
      select c.rn + 1, c.combo || x from combos c join attrs a on a.rn = c.rn + 1, unnest(a.vals) x)
    select combo from combos where rn = (select max(rn) from attrs)
  loop
    select string_agg(x::text, ',' order by x) into v_key from unnest(v_combo) x;
    insert into catalog.variant (product_id, combination) values (p_product_id, v_key)
    on conflict (product_id, combination) do nothing returning id into v_id;
    if v_id is not null then
      insert into catalog.variant_attribute_value select v_id, x from unnest(v_combo) x;
      n := n + 1;
    end if;
  end loop;
  -- the placeholder single variant is retired once real combinations exist
  if exists (select 1 from catalog.variant where product_id = p_product_id and combination <> '') then
    update catalog.variant set active = false where product_id = p_product_id and combination = '';
  end if;
  return n;
end $$;
comment on function catalog.generate_variants(bigint) is '@action Create the missing variants for every combination of the product''s attribute values (attributes with variant_policy = always). Returns the number of variants created.';
comment on column catalog.supplier_price.price is 'Vendor price per product unit of measure (catalog.product.unit_id), in currency_id.';
comment on column catalog.supplier_price.min_qty is 'Minimum quantity (product unit) from which this price applies.';
