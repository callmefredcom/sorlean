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
comment on column catalog.category.name is 'Category name as shown in lists and on the product.';
comment on column catalog.category.parent_id is 'Parent category; NULL = a root. Price rules on a category also apply to its subcategories.';
comment on column catalog.category.costing_method is 'How the variants'' cost is kept: standard = typed by hand on the variant; average = weighted average recomputed on each receipt; fifo = valuation layers consumed oldest first. Changed only while none of the category''s products is in stock.';
comment on column catalog.category.valuation is 'periodic = stock movements do not post; stock is booked at closing. perpetual = every stock movement posts a journal entry on the company''s stock journal and accounts. Changed only while none of the category''s products is in stock.';
comment on column catalog.category.removal_strategy is 'Default order in which stock is reserved for the category''s products, unless the source location has its own: fifo = oldest received first; lifo = newest first; fefo = earliest expiry first; closest and least_packages are accepted but reserve as fifo today.';
comment on column catalog.category.package_reservation is 'How reservation treats a package holding more than is needed: full = the whole package is reserved; partial = only the quantity needed. Not applied by the reservation code yet.';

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
comment on column catalog.product.name is 'Product name as shown to users; the default line description on orders and invoices.';
comment on column catalog.product.tracking is 'none = quantities only; lot = each receipt or production gets a lot number; serial = every unit has its own serial number.';
comment on column catalog.product.category_id is 'Internal category giving the costing method, valuation, removal strategy and default accounts; NULL = standard cost, periodic valuation, company accounts.';
comment on column catalog.product.unit_id is 'Unit of measure the product is counted in: quantities on stock levels, sales_price and the variants'' cost are per this unit.';
comment on column catalog.product.purchase_unit_id is 'Unit proposed on purchase order lines (a box, a pallet); NULL = unit_id.';
comment on column catalog.product.sales_price is 'List price per product unit in company currency; catalog.price starts from it (plus variant and option extras) before price list rules.';
comment on column catalog.product.description is 'Internal description for staff; not printed on documents.';
comment on column catalog.product.sales_description is 'Text appended to the line description on quotes, sales orders and invoices.';
comment on column catalog.product.purchase_description is 'Text appended to the line description on purchase orders and vendor bills.';
comment on column catalog.product.can_sell is 'May be put on quotes, sales orders and tickets.';
comment on column catalog.product.can_purchase is 'May be put on purchase orders and vendor bills.';
comment on column catalog.product.can_expense is 'Employees may claim it on expense reports.';
comment on column catalog.product.can_rent is 'May be rented out rather than sold.';
comment on column catalog.product.invoicing_basis is 'What a sale of it invoices: order = the ordered quantity as soon as the order is confirmed; delivery = the quantity delivered so far (for a service: the timesheets).';
comment on column catalog.product.billing_basis is 'What a purchase of it bills: purchase = the ordered quantity; receipt = the quantity received so far.';
comment on column catalog.product.delivery_lead_days is 'Days between order and promised delivery; the default lead time of a sales order line (0 = not set on the line).';
comment on column catalog.product.weight is 'Weight of one product unit (same unit as the carriers'' rate rules; kg in the demo); summed for shipping prices and landed-cost allocation. A variant''s own weight overrides it.';
comment on column catalog.product.volume is 'Volume of one product unit (same unit as the carriers'' rate rules); summed for shipping prices and landed-cost allocation. A variant''s own volume overrides it.';
comment on column catalog.product.hs_code is 'Harmonised System (customs tariff) code printed on export documents. NULL = not classified.';
comment on column catalog.product.country_of_origin_id is 'Country of manufacture declared to customs.';
comment on column catalog.product.sequence is 'Display order among products in lists and on the till: the lowest comes first.';
comment on column catalog.product.is_published is 'Shown in the online shop (together with can_sell and active).';
comment on column catalog.product.web_description is 'Description shown on the product''s shop page.';
comment on column catalog.product.web_slug is 'URL slug of the product''s shop page (/shop/<slug>); NULL = its id is used.';
comment on column catalog.product.ribbon is 'Short badge shown on the product''s shop card, e.g. New or Sale; NULL = none.';
comment on column catalog.product.owner_id is 'Product manager responsible for it.';
comment on column catalog.product.active is 'False = archived: hidden from lists and no longer offered, kept for history.';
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
comment on column catalog.variant.product_id is 'Product the variant belongs to.';
comment on column catalog.variant.sku is 'Internal reference (stock-keeping unit code) printed on documents when the vendor has none.';
comment on column catalog.variant.barcode is 'Barcode scanned at the till and in the warehouse; unique across all variants. Packaging barcodes live in catalog.product_unit.';
comment on column catalog.variant.extra_price is 'Amount added to the product''s sales_price for this variant, in company currency, on top of the option extras of its attribute values.';
comment on column catalog.variant.weight is 'Weight of one product unit of this variant; NULL = the product''s weight.';
comment on column catalog.variant.volume is 'Volume of one product unit of this variant; NULL = the product''s volume.';
comment on column catalog.variant.active is 'False = no longer offered (the placeholder variant is retired once real combinations are generated); kept for history.';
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
comment on column catalog.attribute.name is 'Attribute name, e.g. Size or Colour.';
comment on column catalog.attribute.display is 'How a user or shopper picks a value: radio = radio buttons; pills = buttons in a row; select = drop-down; color = colour swatches from the values'' html_color; multi = several values at once; image = one picture per value.';
comment on column catalog.attribute.variant_policy is 'always = catalog.generate_variants creates one variant per combination of its values; dynamic = meant for variants created when a combination is first ordered (today only always creates variants); never = no variant, the chosen value is recorded on the order line only.';
comment on column catalog.attribute.sequence is 'Order of the attribute among a product''s attributes, in option pickers and in the variant label (Oak · 160 cm): the lowest comes first.';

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
comment on column catalog.attribute_value.attribute_id is 'Attribute the value belongs to.';
comment on column catalog.attribute_value.name is 'The value as shown, e.g. Red or XL; unique within its attribute.';
comment on column catalog.attribute_value.sequence is 'Order of the value among the attribute''s values: the lowest comes first.';
comment on column catalog.attribute_value.html_color is 'CSS colour of the swatch (#rrggbb or a colour name) when the attribute is displayed as color; NULL = none.';
comment on column catalog.attribute_value.default_price_extra is 'Surcharge proposed as product_option.extra_price when the value is offered on a product, in company currency.';

create table catalog.product_option (
  like core._base including all,
  product_id bigint not null references catalog.product on delete cascade,
  attribute_value_id bigint not null references catalog.attribute_value on delete cascade,
  extra_price numeric not null default 0,
  excluded_with bigint[] not null default '{}',
  unique (product_id, attribute_value_id)
);
comment on table catalog.product_option is 'Attribute value offered on a product, with its price surcharge and incompatible values.';
comment on column catalog.product_option.product_id is 'Product offering the value.';
comment on column catalog.product_option.attribute_value_id is 'Attribute value offered on the product.';
comment on column catalog.product_option.extra_price is 'Added by catalog.price to the price of every variant having this value, in company currency.';
comment on column catalog.product_option.excluded_with is 'Attribute values (catalog.attribute_value) that cannot be chosen together with this one on this product; empty = compatible with all. Not applied by catalog.generate_variants.';

create table catalog.variant_attribute_value (
  variant_id bigint not null references catalog.variant on delete cascade,
  attribute_value_id bigint not null references catalog.attribute_value,
  primary key (variant_id, attribute_value_id)
);
comment on table catalog.variant_attribute_value is 'Attribute values that define a variant.';
comment on column catalog.variant_attribute_value.variant_id is 'The variant.';
comment on column catalog.variant_attribute_value.attribute_value_id is 'One of the attribute values that make up the variant; together they form its combination.';

create table catalog.combo (
  like core._base including all,
  name text not null,
  company_id bigint references core.company default core.company_id()
);
comment on table catalog.combo is 'A choice group inside a combo product ("pick one drink").';
comment on column catalog.combo.company_id is 'Company whose choice group it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column catalog.combo.name is 'Name of the choice group as shown when ordering, e.g. Drink.';

create table catalog.combo_item (
  like core._base including all,
  combo_id   bigint not null references catalog.combo on delete cascade,
  variant_id bigint not null references catalog.variant,
  extra_price numeric not null default 0
);
comment on table catalog.combo_item is 'Selectable variant within a combo choice.';
comment on column catalog.combo_item.combo_id is 'Choice group the item can be picked from.';
comment on column catalog.combo_item.variant_id is 'Variant offered as this choice.';
comment on column catalog.combo_item.extra_price is 'Added to the combo product''s price when this choice is picked, in company currency.';

create table catalog.product_combo (
  product_id bigint not null references catalog.product on delete cascade,
  combo_id   bigint not null references catalog.combo,
  sequence   int not null default 10,
  primary key (product_id, combo_id)
);
comment on table catalog.product_combo is 'Choice groups that make up a combo product.';
comment on column catalog.product_combo.product_id is 'The combo product (kind = combo) made of the choice groups.';
comment on column catalog.product_combo.combo_id is 'A choice group the buyer picks one item from.';
comment on column catalog.product_combo.sequence is 'Order of the choice groups when ordering the combo: the lowest comes first.';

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
comment on column catalog.price_list.name is 'Price list name as shown to users and, when selectable online, to shoppers.';
comment on column catalog.price_list.currency_id is 'Currency of the list: its fixed prices and computed prices are in it, and orders using the list take it.';
comment on column catalog.price_list.country_groups is 'Country group codes (core.country.groups, set by the localisation packs) the list is meant for; empty = every country.';
comment on column catalog.price_list.sequence is 'Order of preference among price lists: the lowest comes first.';
comment on column catalog.price_list.is_selectable_online is 'Shoppers may switch to this price list in the online shop.';
comment on column catalog.price_list.promo_code is 'Code a shopper types to switch to this price list; NULL = none.';
comment on column catalog.price_list.active is 'False = archived: no longer offered, kept for the orders that used it.';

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
comment on column catalog.price_rule.price_list_id is 'Price list the rule belongs to.';
comment on column catalog.price_rule.product_id is 'Product the rule applies to (all its variants); NULL = not restricted by product.';
comment on column catalog.price_rule.variant_id is 'Variant the rule applies to; NULL = not restricted by variant.';
comment on column catalog.price_rule.category_id is 'Category (with its subcategories) the rule applies to; NULL = not restricted by category. A rule with no product, variant or category applies to everything.';
comment on column catalog.price_rule.min_qty is 'Minimum quantity, in the product unit, from which the rule applies; among the matching rules the highest minimum wins.';
comment on column catalog.price_rule.valid is 'Dates the rule applies on; unbounded by default.';
comment on column catalog.price_rule.method is 'fixed = the price is fixed_price; discount = percent off the base; formula = base x (1 - percent/100), rounded, plus surcharge, clamped to the margins (discount is computed the same way).';
comment on column catalog.price_rule.base is 'What a discount or formula starts from: sales_price = list price plus variant and option extras; cost = the variant''s cost; price_list = the price under base_price_list_id.';
comment on column catalog.price_rule.base_price_list_id is 'Price list the base price is taken from when base = price_list.';
comment on column catalog.price_rule.fixed_price is 'Unit price when method = fixed, in the list''s currency; NULL otherwise.';
comment on column catalog.price_rule.percent is 'Discount off the base, 0-100 (negative = markup).';
comment on column catalog.price_rule.surcharge is 'Amount added after rounding, in the list''s currency (negative = deducted).';
comment on column catalog.price_rule.rounding is 'Multiple the discounted base is rounded to before the surcharge, e.g. 0.05 or 1; NULL or 0 = no rounding.';
comment on column catalog.price_rule.min_margin is 'Lowest allowed margin over the variant''s cost, in the list''s currency: the price is raised to cost + min_margin. NULL = no floor.';
comment on column catalog.price_rule.max_margin is 'Highest allowed margin over the variant''s cost, in the list''s currency: the price is capped at cost + max_margin. NULL = no cap.';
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
comment on column catalog.product_unit.product_id is 'Product the unit or packaging is for.';
comment on column catalog.product_unit.variant_id is 'Variant the packaging is for; NULL = every variant of the product.';
comment on column catalog.product_unit.unit_id is 'The unit or packaging (core.unit, e.g. Box of 6) convertible to the product unit.';
comment on column catalog.product_unit.barcode is 'Barcode on the packaging: scanning it means one of this unit. Unique across packagings.';
comment on column catalog.product_unit.can_sell is 'Offered as a unit on sales order lines.';
comment on column catalog.product_unit.can_purchase is 'Offered as a unit on purchase order lines.';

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
comment on column catalog.supplier_price.party_id is 'Vendor selling the product.';
comment on column catalog.supplier_price.product_id is 'Product the vendor sells.';
comment on column catalog.supplier_price.variant_id is 'Variant the price is for; NULL = every variant of the product (a variant-specific entry wins).';
comment on column catalog.supplier_price.supplier_sku is 'The vendor''s own product reference, printed on purchase order lines instead of our SKU.';
comment on column catalog.supplier_price.supplier_name is 'The vendor''s own product name, printed on purchase order lines instead of ours.';
comment on column catalog.supplier_price.discount is 'Percent off price, 0-100, applied when the purchase line is priced.';
comment on column catalog.supplier_price.currency_id is 'Currency of price; converted to the purchase order''s currency on the order date.';
comment on column catalog.supplier_price.lead_days is 'Days between ordering and the planned receipt; sets the purchase line''s planned date.';
comment on column catalog.supplier_price.valid is 'Dates the entry applies on; unbounded by default.';
comment on column catalog.supplier_price.sequence is 'Order of preference among the product''s vendors: the lowest is the default vendor.';
