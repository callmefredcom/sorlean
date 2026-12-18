-- =====================================================================
-- SORlean · 29_storefront.sql — the public website's contract
--
-- Everything a public site head needs, as functions. The head (site/server.py)
-- signs in as the company's `public` user, whose role reads only web and
-- catalog; these functions are the only doors to carts, orders and leads, and
-- each one checks what the anonymous caller proves: the site, the visitor
-- token the head keeps in a cookie, or an order's access token. So a visitor
-- sees their own cart and nobody else's, even though every visitor arrives
-- through the same database user.
--
-- Reads are declared stable + security definer: they return exactly what a
-- public page shows and nothing more (no costs, no other customers).
-- =====================================================================

create function web.site_of(p_site_id bigint) returns web.site language sql stable security definer
set search_path = web, pg_temp as $$
  select * from web.site where id = p_site_id and active
$$;
comment on function web.site_of(bigint) is 'The active site with this id, or no row (helper of the storefront functions).';

create function web.visitor_of(p_site_id bigint, p_token text) returns web.visitor language sql stable security definer
set search_path = web, pg_temp as $$
  select * from web.visitor where site_id = p_site_id and token = p_token and p_token is not null
$$;
comment on function web.visitor_of(bigint, text) is 'The visitor holding this token on this site, or no row (helper of the storefront functions).';

create function web.variant_label(p_variant_id bigint) returns text language sql stable security definer
set search_path = catalog, pg_temp as $$
  select coalesce(nullif((select string_agg(av.name, ' · ' order by a.sequence, a.id)
                            from unnest(string_to_array(nullif(v.combination, ''), ',')) x
                            join catalog.attribute_value av on av.id = x::bigint
                            join catalog.attribute a on a.id = av.attribute_id), ''), v.sku, p.name)
    from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id
$$;
comment on function web.variant_label(bigint) is 'A variant as a shopper reads it: its attribute values ("Oak · 160 cm"), else its SKU, else the product name.';

-- Website enquiries keep their origin as references, not free text: the site and the visitor
-- (whose page views show what they read before writing).
alter table crm.lead
  add column site_id    bigint references web.site on delete set null,
  add column visitor_id bigint references web.visitor on delete set null;
comment on column crm.lead.site_id is 'Website the enquiry came from (web.contact_submit).';
comment on column crm.lead.visitor_id is 'The website visitor who wrote it; their page views show what they read first.';

-- ---------------------------------------------------------------- site chrome
create function web.storefront(p_site_id bigint) returns jsonb language plpgsql stable security definer
set search_path = web, core, pg_temp as $$
declare s web.site; c core.company; p core.party;
begin
  s := web.site_of(p_site_id);
  if s.id is null then perform core.fail('not_found', 'site not found'); end if;
  select * into c from core.company where id = s.company_id;
  select * into p from core.party where id = c.party_id;
  return jsonb_build_object(
    'site', jsonb_build_object('id', s.id, 'name', s.name, 'lang', s.default_lang, 'theme', s.theme,
                               'social', s.settings -> 'social', 'cookie_bar', s.settings -> 'cookie_bar',
                               'opening_hours', s.settings -> 'opening_hours'),
    'company', jsonb_build_object('name', c.name, 'email', coalesce(s.settings ->> 'contact_email', p.email), 'phone', p.phone,
                                  'address', core.format_address(p.id, false), 'latitude', p.latitude, 'longitude', p.longitude),
    'menu', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'url', coalesce(m.url, pg.url), 'new_window', m.new_window,
                                    'children', coalesce((select jsonb_agg(jsonb_build_object('name', k.name, 'url', coalesce(k.url, kp.url)) order by k.sequence, k.id)
                                                            from web.menu k left join web.page kp on kp.id = k.page_id where k.parent_id = m.id), '[]'))
                                    order by m.sequence, m.id)
                        from web.menu m left join web.page pg on pg.id = m.page_id
                       where m.site_id = s.id and m.parent_id is null), '[]'),
    'payment_providers', coalesce((select jsonb_agg(jsonb_build_object('code', pr.code, 'name', pr.name, 'test', pr.state = 'test') order by pr.sequence, pr.id)
                                     from accounting.payment_provider pr where pr.company_id = s.company_id and pr.state in ('test', 'enabled')), '[]'));
end $$;
comment on function web.storefront(bigint) is '@action Everything a public site needs around its pages: site name, theme and language, the navigation menu, the company''s contact details and the payment providers it accepts. Read-only.';

create function web.page_render(p_site_id bigint, p_url text, p_lang text default null) returns jsonb language sql stable security definer
set search_path = web, pg_temp as $$
  select jsonb_build_object('id', lp.id, 'name', lp.name, 'content', lp.content, 'seo', lp.seo, 'url', lp.url,
                            'lang', lp.lang, 'version', lp.version, 'is_homepage', lp.is_homepage)
    from web.live_page lp join web.site s on s.id = lp.site_id and s.active
   where lp.site_id = p_site_id and lp.kind = 'page' and lp.visibility = 'public'
     and lp.url = p_url and (lp.lang is not distinct from p_lang or (p_lang is null and lp.lang is null))
   order by lp.lang nulls last limit 1
$$;
comment on function web.page_render(bigint, text, text) is '@action The live (published, frozen, schedule-honoured) public page at this URL, or null. Drafts, restricted pages and layouts are never returned. Read-only.';

-- ---------------------------------------------------------------- shop
create function web.shop_catalog(p_site_id bigint, p_category_id bigint default null, p_q text default null,
                                 p_limit int default 24, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = web, catalog, core, pg_temp as $$
declare s web.site;
begin
  s := web.site_of(p_site_id);
  if s.id is null then perform core.fail('not_found', 'site not found'); end if;
  return jsonb_build_object(
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'parent_id', c.parent_id,
                                     'count', (select count(*) from web.shop_category_product cp join catalog.product p on p.id = cp.product_id
                                                where cp.category_id = c.id and p.is_published and p.can_sell and p.active))
                                     order by c.sequence, c.name)
                              from web.shop_category c where c.site_id = s.id), '[]'),
    'total', (select count(*) from catalog.product p
               where p.is_published and p.can_sell and p.active and coalesce(p.company_id, s.company_id) = s.company_id
                 and (p_category_id is null or exists (select 1 from web.shop_category_product cp where cp.product_id = p.id and cp.category_id = p_category_id))
                 and (p_q is null or p.name ilike '%' || p_q || '%' or p.web_description ilike '%' || p_q || '%')),
    'products', coalesce((select jsonb_agg(x order by x ->> 'name') from (
        select jsonb_build_object('id', p.id, 'name', p.name, 'slug', coalesce(p.web_slug, p.id::text), 'ribbon', p.ribbon,
                                  'teaser', left(coalesce(p.web_description, p.sales_description, ''), 160),
                                  'price', (select min(catalog.price(v.id)) from catalog.variant v where v.product_id = p.id and v.active),
                                  'variants', (select count(*) from catalog.variant v where v.product_id = p.id and v.active),
                                  'image', (select jsonb_build_object('id', a.id, 'url', case when a.is_public then a.storage_url end, 'alt', coalesce(a.alt_text, p.name))
                                              from core.attachment a where a.entity = 'catalog.product' and a.entity_id = p.id and a.field = 'image' and a.is_public
                                               and (a.content is not null or a.storage_key is not null)
                                             order by a.sequence, a.id limit 1)) as x
          from catalog.product p
         where p.is_published and p.can_sell and p.active and coalesce(p.company_id, s.company_id) = s.company_id
           and (p_category_id is null or exists (select 1 from web.shop_category_product cp where cp.product_id = p.id and cp.category_id = p_category_id))
           and (p_q is null or p.name ilike '%' || p_q || '%' or p.web_description ilike '%' || p_q || '%')
         order by p.name limit least(greatest(p_limit, 1), 96) offset greatest(p_offset, 0)) q), '[]'),
    'currency', (select code from core.currency where id = (select currency_id from core.company where id = s.company_id)));
end $$;
comment on function web.shop_catalog(bigint, bigint, text, int, int) is '@action The shop''s published, sellable products for a site — optionally one shop category or a search — with the lowest list price and the main image (url when it is served from the public bucket, else fetch it by id), plus the category tree with product counts. Read-only; never returns costs.';

create function web.shop_product_detail(p_site_id bigint, p_slug text) returns jsonb
language plpgsql stable security definer set search_path = web, catalog, inventory, core, pg_temp as $$
declare s web.site; p catalog.product;
begin
  s := web.site_of(p_site_id);
  if s.id is null then perform core.fail('not_found', 'site not found'); end if;
  select * into p from catalog.product
   where (web_slug = p_slug or (p_slug ~ '^\d+$' and id = p_slug::bigint))
     and is_published and can_sell and active and coalesce(company_id, s.company_id) = s.company_id
   limit 1;
  if p.id is null then return null; end if;
  return jsonb_build_object(
    'id', p.id, 'name', p.name, 'slug', coalesce(p.web_slug, p.id::text), 'ribbon', p.ribbon,
    'description', coalesce(p.web_description, p.sales_description, ''),
    'variants', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'label', web.variant_label(v.id),
                                 'sku', v.sku, 'price', catalog.price(v.id),
                                 'in_stock', coalesce((select available from inventory.available(v.id)), 0) > 0 or not p.is_stocked) order by v.id)
                            from catalog.variant v where v.product_id = p.id and v.active), '[]'),
    'images', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'url', case when a.is_public then a.storage_url end,
                                                              'alt', coalesce(a.alt_text, p.name), 'variant_id', case when a.entity = 'catalog.variant' then a.entity_id end)
                                           order by a.entity = 'catalog.variant', a.sequence, a.id)
                          from core.attachment a
                         where a.field = 'image' and a.is_public and (a.content is not null or a.storage_key is not null)
                           and ((a.entity = 'catalog.product' and a.entity_id = p.id)
                                or (a.entity = 'catalog.variant' and a.entity_id in (select id from catalog.variant where product_id = p.id and active)))), '[]'),
    'rating', (select round(avg(r.score), 1) from comms.rating r where r.entity = 'catalog.product' and r.entity_id = p.id and r.is_published),
    'rating_count', (select count(*) from comms.rating r where r.entity = 'catalog.product' and r.entity_id = p.id and r.is_published),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name))
                              from web.shop_category_product cp join web.shop_category c on c.id = cp.category_id
                             where cp.product_id = p.id and c.site_id = s.id), '[]'),
    'currency', (select code from core.currency where id = (select currency_id from core.company where id = s.company_id)));
end $$;
comment on function web.shop_product_detail(bigint, text) is '@action One published product of a site by its web slug (or id): description, images (the product''s first, then its variants''), variants with list price and stock availability, rating and shop categories. Null when it is not for sale online. Read-only.';

-- ---------------------------------------------------------------- cart
create function web.cart_of(p_site_id bigint, p_visitor_token text) returns sales.sales_order language sql stable security definer
set search_path = web, sales, pg_temp as $$
  select o.* from sales.sales_order o
   where o.site_id = p_site_id and o.state = 'draft'
     and o.visitor_id = (web.visitor_of(p_site_id, p_visitor_token)).id
   order by o.id desc limit 1
$$;
comment on function web.cart_of(bigint, text) is 'The open cart (draft sales order) of the visitor holding this token, or no row (helper).';

create function web.cart_view(p_site_id bigint, p_visitor_token text) returns jsonb
language plpgsql stable security definer set search_path = web, sales, catalog, core, pg_temp as $$
declare o sales.sales_order;
begin
  o := web.cart_of(p_site_id, p_visitor_token);
  if o.id is null then return jsonb_build_object('id', null, 'lines', '[]'::jsonb, 'count', 0); end if;
  return jsonb_build_object(
    'id', o.id, 'name', o.name,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'variant_id', l.variant_id,
                               'name', case when l.is_delivery or pr.id is null then split_part(l.name, E'\n', 1) else pr.name end,
                               'variant', case when (select count(*) from catalog.variant vv where vv.product_id = pr.id and vv.active) > 1 then web.variant_label(l.variant_id) end,
                               'product_slug', coalesce(pr.web_slug, pr.id::text), 'quantity', l.quantity, 'unit_price', l.unit_price,
                               'net_amount', l.net_amount, 'gross_amount', l.gross_amount, 'is_delivery', l.is_delivery) order by l.is_delivery, l.id)
                         from sales.sales_order_line l
                         left join catalog.variant v on v.id = l.variant_id left join catalog.product pr on pr.id = v.product_id
                        where l.order_id = o.id and not l.is_reward), '[]'),
    'count', (select coalesce(sum(quantity), 0) from sales.sales_order_line where order_id = o.id and not is_delivery and not is_reward),
    'net_total', o.net_total, 'tax_total', o.tax_total, 'gross_total', o.gross_total,
    'currency', (select code from core.currency where id = o.currency_id),
    'customer', (select case when u.kind = 'public' then null else jsonb_build_object('name', pa.name, 'email', pa.email) end
                   from core.party pa left join core.app_user u on u.party_id = pa.id and u.kind = 'public' where pa.id = o.party_id limit 1));
end $$;
comment on function web.cart_view(bigint, text) is '@action The open cart of the visitor holding this token: lines with prices, totals and, once checked out, the customer. An empty cart when the visitor has none. Only the token''s own cart is ever returned. Read-only.';

create function web.cart_set_quantity(p_site_id bigint, p_visitor_token text, p_line_id bigint, p_quantity numeric) returns jsonb
language plpgsql security definer set search_path = web, sales, core, pg_temp set app.action = 'on' as $$
declare o sales.sales_order;
begin
  o := web.cart_of(p_site_id, p_visitor_token);
  if o.id is null or not exists (select 1 from sales.sales_order_line where id = p_line_id and order_id = o.id and not is_delivery and not is_reward) then
    perform core.fail('not_found', 'cart line not found');
  end if;
  if p_quantity is null or p_quantity < 0 or p_quantity > 9999 then perform core.fail('quantity_invalid', 'quantity must be between 0 and 9999', null, 'quantity'); end if;
  if p_quantity = 0 then delete from sales.sales_order_line where id = p_line_id;
  else update sales.sales_order_line set quantity = p_quantity, unit_price = null where id = p_line_id;
  end if;
  return web.cart_view(p_site_id, p_visitor_token);
end $$;
comment on function web.cart_set_quantity(bigint, text, bigint, numeric) is '@action Set the quantity of one line of the visitor''s own cart (0 removes it). Returns the updated cart.';

create function web.cart_pay(p_site_id bigint, p_visitor_token text, p_provider_code text) returns jsonb
language plpgsql security definer set search_path = web, sales, accounting, core, pg_temp set app.action = 'on' as $$
declare o sales.sales_order; pr accounting.payment_provider; v_tx bigint;
begin
  o := web.cart_of(p_site_id, p_visitor_token);
  if o.id is null then perform core.fail('not_found', 'cart not found'); end if;
  if exists (select 1 from core.app_user u where u.party_id = o.party_id and u.kind = 'public') then
    perform core.fail('checkout_required', 'tell us who you are before paying', 'Call web.cart_checkout first.');
  end if;
  if not exists (select 1 from sales.sales_order_line where order_id = o.id and not is_delivery and not is_reward) then
    perform core.fail('cart_empty', 'the cart is empty');
  end if;
  select * into pr from accounting.payment_provider where company_id = o.company_id and code = p_provider_code and state in ('test', 'enabled');
  if pr.id is null then perform core.fail('provider_unavailable', format('payment method %s is not available', p_provider_code), null, 'provider'); end if;
  if pr.state <> 'test' then
    perform core.fail('provider_not_connected', format('%s needs a payment gateway connection', pr.name),
                      'Only providers in test mode settle inside SORlean; live providers redirect through their own checkout.');
  end if;
  insert into accounting.payment_transaction (company_id, provider_id, reference, amount, currency_id, party_id, operation, entity, entity_id)
  values (o.company_id, pr.id, o.name || '-' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSMS'), o.gross_total, o.currency_id, o.party_id,
          'direct', 'sales.sales_order', o.id)
  returning id into v_tx;
  -- test mode settles at once: the payment is booked and the web hook confirms the order
  perform core.trust_begin(); perform accounting.transaction_done(v_tx, 'test-' || v_tx); perform core.trust_end();
  return jsonb_build_object('order_id', o.id, 'name', o.name, 'access_token', (select access_token from sales.sales_order where id = o.id),
                            'state', (select state from sales.sales_order where id = o.id), 'transaction_id', v_tx);
end $$;
comment on function web.cart_pay(bigint, text, text) is '@action Pay the visitor''s checked-out cart with an online payment provider. A provider in test mode settles at once: the payment is booked and the order confirmed (delivery and invoicing follow the normal sales flow). Returns {order_id, name, access_token, state}.';

create function web.order_view(p_access_token text) returns jsonb
language plpgsql stable security definer set search_path = web, sales, inventory, core, pg_temp as $$
declare o sales.sales_order;
begin
  if coalesce(length(p_access_token), 0) < 16 then return null; end if;
  select * into o from sales.sales_order where access_token = p_access_token and site_id is not null;
  if o.id is null then return null; end if;
  return jsonb_build_object(
    'name', o.name, 'state', o.state, 'ordered_at', o.ordered_at, 'gross_total', o.gross_total,
    'currency', (select code from core.currency where id = o.currency_id),
    'customer', (select name from core.party where id = o.party_id),
    'lines', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(case when not l.is_delivery then pr.name end, split_part(l.name, E'\n', 1)),
                                 'quantity', l.quantity, 'gross_amount', l.gross_amount) order by l.is_delivery, l.id)
                         from sales.sales_order_line l left join catalog.variant v on v.id = l.variant_id left join catalog.product pr on pr.id = v.product_id
                        where l.order_id = o.id and not l.is_reward), '[]'),
    'delivery', (select jsonb_build_object('name', t.name, 'state', t.state) from inventory.transfer t
                  where t.group_key = 'sales.sales_order:' || o.id order by t.id limit 1),
    'paid', exists (select 1 from accounting.payment_transaction x where x.entity = 'sales.sales_order' and x.entity_id = o.id and x.state = 'done'));
end $$;
comment on function web.order_view(text) is '@action The status page of an online order, by its access token (the link in the confirmation): lines, total, payment and delivery state. Null for an unknown token. Read-only.';

-- ---------------------------------------------------------------- content lists
create function web.blog_feed(p_site_id bigint, p_limit int default 12) returns jsonb language sql stable security definer
set search_path = web, core, pg_temp as $$
  select coalesce(jsonb_agg(x), '[]') from (
    select jsonb_build_object('id', p.id, 'title', p.title, 'subtitle', p.subtitle, 'teaser', p.teaser, 'published_at', p.published_at,
                              'author', (select name from core.party where id = p.author_id), 'blog', b.name) as x
      from web.blog_post p join web.blog b on b.id = p.blog_id and b.active
     where b.site_id = p_site_id and p.is_published and coalesce(p.published_at, now()) <= now()
     order by p.published_at desc nulls last, p.id desc limit least(greatest(p_limit, 1), 50)) q
$$;
comment on function web.blog_feed(bigint, int) is '@action The latest published blog posts of a site (title, teaser, author, date). Read-only.';

create function web.blog_post_view(p_site_id bigint, p_post_id bigint) returns jsonb language sql stable security definer
set search_path = web, core, pg_temp as $$
  select jsonb_build_object('id', p.id, 'title', p.title, 'subtitle', p.subtitle, 'content', p.content, 'seo', p.seo,
                            'published_at', p.published_at, 'author', (select name from core.party where id = p.author_id), 'blog', b.name)
    from web.blog_post p join web.blog b on b.id = p.blog_id and b.active
   where b.site_id = p_site_id and p.id = p_post_id and p.is_published and coalesce(p.published_at, now()) <= now()
$$;
comment on function web.blog_post_view(bigint, bigint) is '@action One published blog post of a site, or null. Read-only.';

create function web.jobs_list(p_site_id bigint) returns jsonb language sql stable security definer
set search_path = web, hr, core, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'name', j.name, 'description', j.description, 'requirements', j.requirements,
                                               'contract_kind', j.contract_kind, 'openings', j.openings,
                                               'department', (select name from hr.department where id = j.department_id)) order by j.name), '[]')
    from hr.job j join web.site s on s.id = p_site_id and s.active and s.company_id = j.company_id
   where j.is_published and j.is_recruiting and j.active
$$;
comment on function web.jobs_list(bigint) is '@action The open, published positions of the site''s company. Read-only.';

-- ---------------------------------------------------------------- contact form -> CRM
create function web.contact_submit(p_site_id bigint, p_visitor_token text, p_name text, p_email text, p_message text,
                                   p_phone text default null, p_company_name text default null,
                                   p_source text default null, p_medium text default null, p_campaign text default null) returns jsonb
language plpgsql security definer set search_path = web, crm, marketing, core, pg_temp set app.action = 'on' as $$
declare s web.site; v web.visitor; v_lead bigint; v_n int; v_campaign bigint;
begin
  s := web.site_of(p_site_id);
  if s.id is null then perform core.fail('not_found', 'site not found'); end if;
  v := web.visitor_of(p_site_id, p_visitor_token);
  if v.id is null then perform core.fail('visitor_required', 'reload the page and try again'); end if;
  if coalesce(trim(p_name), '') = '' or length(p_name) > 200 then perform core.fail('name_required', 'tell us your name', null, 'name'); end if;
  if p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(p_email) > 254 then perform core.fail('email_invalid', 'not a valid e-mail address', null, 'email'); end if;
  if coalesce(trim(p_message), '') = '' or length(p_message) > 5000 then perform core.fail('message_required', 'write a message (up to 5,000 characters)', null, 'message'); end if;
  -- spam caps: per visitor and per address, per hour
  select count(*) into v_n from crm.lead where visitor_id = v.id and created_at > now() - interval '1 hour';
  if v_n >= 5 then perform core.fail('too_many_messages', 'we already have your messages; we will be in touch'); end if;
  -- counted per site, whatever the source: a UTM tag must not reset the cap
  select count(*) into v_n from crm.lead where email = p_email::citext and site_id = s.id and created_at > now() - interval '1 hour';
  if v_n >= 3 then perform core.fail('too_many_messages', 'we already have your messages; we will be in touch'); end if;
  select id into v_campaign from marketing.campaign where name = p_campaign limit 1;
  insert into crm.lead (type, name, company_id, team_id, owner_id, contact_name, company_name, email, phone, description,
                        source, medium, campaign_id, site_id, visitor_id)
  values ('lead', left(coalesce(nullif(trim(p_company_name), ''), trim(p_name)) || ' — website enquiry', 200), s.company_id, s.team_id, s.owner_id,
          trim(p_name), nullif(trim(p_company_name), ''), p_email, nullif(trim(p_phone), ''), trim(p_message),
          coalesce(nullif(p_source, ''), 'website'), nullif(p_medium, ''), v_campaign, s.id, v.id)
  returning id into v_lead;
  perform core.emit('crm.lead.captured', 'crm.lead', v_lead, jsonb_build_object('site_id', s.id, 'source', coalesce(nullif(p_source, ''), 'website')), s.company_id);
  return jsonb_build_object('received', true);
end $$;
comment on function web.contact_submit(bigint, text, text, text, text, text, text, text, text, text) is '@action The public contact form: creates a CRM lead for the site''s sales team and salesperson, with the message, the contact details and the visit''s campaign attribution (UTM source, medium, campaign). The caller must hold a visitor token; at most 5 messages per visitor and 3 per address per hour. Returns {received: true}.';
