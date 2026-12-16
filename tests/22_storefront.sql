\set ON_ERROR_STOP 1
-- The public storefront contract (sql/29_storefront.sql): what the anonymous public user may read,
-- token-gated carts and orders, checkout and test-mode payment, contact form -> CRM lead.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

do $$
declare v_site bigint; v_pub bigint; v_pubparty bigint; v_page bigint; v_variant bigint; v_prod bigint;
        v_tok text; v_tok2 text; v_cart bigint; j jsonb; v_party bigint; v_prov bigint; v_journal bigint;
begin
  -- a site of company 1 with a public user, a published page, a draft page and a sellable product
  insert into web.site (company_id, name, theme) values (1, 'SF Shop', '{"primary": "#123456"}') returning id into v_site;
  insert into core.party (name, kind, company_id) values ('SF Public', 'person', 1) returning id into v_pubparty;
  insert into core.app_user (login, party_id, kind, company_id) values ('sf.public', v_pubparty, 'public', 1) returning id into v_pub;
  insert into core.user_role (user_id, role_id) select v_pub, id from core.role where code = 'public';
  insert into web.page (site_id, url, name, content) values (v_site, '/', 'SF Home', '<h1>Hello</h1>') returning id into v_page;
  perform web.page_publish(v_page);
  insert into web.page (site_id, url, name, content) values (v_site, '/secret', 'SF Draft', 'not yet');
  select v.id, p.id into v_variant, v_prod from catalog.variant v join catalog.product p on p.id = v.product_id
   where p.can_sell and v.active order by v.id limit 1;
  update catalog.product set is_published = true, web_slug = 'sf-product' where id = v_prod;
  select id into v_journal from accounting.journal where company_id = 1 and type = 'bank' order by id limit 1;
  insert into accounting.payment_provider (company_id, code, name, state, journal_id) values (1, 'sftest', 'SF Test', 'test', v_journal)
  on conflict (company_id, code) do update set state = 'test', journal_id = excluded.journal_id returning id into v_prov;

  -- everything below runs as the anonymous public user
  perform set_config('app.user_id', v_pub::text, true);

  -- reads
  j := web.storefront(v_site);
  perform pg_temp.eq(j -> 'site' ->> 'name', 'SF Shop', 'the storefront describes its site');
  perform pg_temp.eq(j -> 'site' -> 'theme' ->> 'primary', '#123456', 'and carries its theme');
  perform pg_temp.eq(jsonb_path_exists(j, '$.payment_providers[*] ? (@.code == "sftest")'), true, 'test-mode providers are offered');
  perform pg_temp.eq(web.page_render(v_site, '/') ->> 'name', 'SF Home', 'a published page renders');
  perform pg_temp.eq(web.page_render(v_site, '/secret') is null, true, 'a draft page never renders publicly');
  perform pg_temp.eq(web.shop_product_detail(v_site, 'sf-product') ->> 'name', (select name from catalog.product where id = v_prod), 'a published product is found by its slug');
  perform pg_temp.eq((web.shop_catalog(v_site) ->> 'total')::int >= 1, true, 'the catalog lists published products');
  perform pg_temp.eq(web.shop_catalog(v_site)::text like '%cost%', false, 'the catalog never exposes costs');
  update catalog.product set is_published = false where id = v_prod;
  perform pg_temp.eq(web.shop_product_detail(v_site, 'sf-product') is null, true, 'an unpublished product is not for sale online');
  update catalog.product set is_published = true where id = v_prod;

  -- carts are private to their visitor token
  v_tok := web.visit(v_site, '/shop');
  v_tok2 := web.visit(v_site, '/shop');
  perform pg_temp.eq(v_tok <> v_tok2, true, 'two browsers get two visitor tokens');
  perform pg_temp.eq((select party_id from web.visitor where token = v_tok), null::bigint, 'anonymous visitors carry no party (the shared public one would make every cart everyone''s)');
  insert into sales.sales_order (party_id, site_id, company_id) values (v_pubparty, v_site, 1) returning id into v_cart;
  perform pg_temp.denied(format('select web.cart_checkout(%s, ''x@y.example'', ''X'', null, ''S 1'', ''1000'', ''C'', ''BE'', %L)', v_cart, v_tok2),
                         'not_found', 'a token-less cart on the public party is nobody''s to check out');
  v_cart := web.cart_add(v_site, v_variant, 2, null, v_tok);
  perform pg_temp.eq((web.cart_view(v_site, v_tok) ->> 'count')::numeric, 2::numeric, 'the cart shows its lines to its visitor');
  perform pg_temp.eq((web.cart_view(v_site, v_tok2) ->> 'count')::numeric, 0::numeric, 'another visitor sees an empty cart');
  perform pg_temp.eq((web.cart_view(v_site, 'forged-token') ->> 'count')::numeric, 0::numeric, 'a forged token sees nothing');
  perform pg_temp.denied(format('select web.cart_set_quantity(%s, %L, %s, 5)', v_site, v_tok2,
                                (select id from sales.sales_order_line where order_id = v_cart limit 1)),
                         'not_found', 'another visitor cannot change someone else''s line');
  perform pg_temp.eq((web.cart_set_quantity(v_site, v_tok, (select id from sales.sales_order_line where order_id = v_cart limit 1), 3) ->> 'count')::numeric,
                     3::numeric, 'the owner changes the quantity');
  perform pg_temp.denied(format('select web.cart_set_quantity(%s, %L, %s, -1)', v_site, v_tok,
                                (select id from sales.sales_order_line where order_id = v_cart limit 1)),
                         'quantity_invalid', 'a negative quantity is refused');

  -- paying needs a checked-out customer and a usable provider
  perform pg_temp.denied(format('select web.cart_pay(%s, %L, ''sftest'')', v_site, v_tok), 'checkout_required', 'paying before checkout is refused');
  v_party := web.cart_checkout(v_cart, 'sf.buyer@shop.example', 'SF Buyer', null, 'Rue 2', '1000', 'Brussels', 'BE', v_tok);
  perform pg_temp.eq((web.cart_view(v_site, v_tok) -> 'customer' ->> 'email'), 'sf.buyer@shop.example', 'after checkout the cart knows its customer');
  perform pg_temp.denied(format('select web.cart_pay(%s, %L, ''nope'')', v_site, v_tok), 'provider_unavailable', 'an unknown payment method is refused');
  j := web.cart_pay(v_site, v_tok, 'sftest');
  perform pg_temp.eq(j ->> 'state', 'confirmed', 'a test-mode payment confirms the order');
  perform pg_temp.eq((select count(*) from accounting.payment_transaction where entity = 'sales.sales_order' and entity_id = v_cart and state = 'done'), 1::bigint,
                     'the payment transaction is done');
  perform pg_temp.eq((web.cart_view(v_site, v_tok) ->> 'count')::numeric, 0::numeric, 'the paid cart is no longer an open cart');
  perform pg_temp.eq(web.order_view(j ->> 'access_token') ->> 'name', j ->> 'name', 'the order page opens with its access token');
  perform pg_temp.eq((web.order_view(j ->> 'access_token') ->> 'paid')::boolean, true, 'and shows it paid');
  perform pg_temp.eq(web.order_view('short') is null and web.order_view(repeat('x', 40)) is null, true, 'unknown order tokens show nothing');

  -- contact form -> CRM lead, with attribution and caps
  perform pg_temp.denied(format('select web.contact_submit(%s, ''bad'', ''A'', ''a@b.example'', ''Hi'')', v_site), 'visitor_required', 'the form needs a visitor token');
  perform pg_temp.denied(format('select web.contact_submit(%s, %L, ''A'', ''nope'', ''Hi'')', v_site, v_tok2), 'email_invalid', 'a bad address is refused');
  perform web.contact_submit(v_site, v_tok2, 'Cy Lead', 'cy@lead.example', 'Please call me', '+32 470', 'Cy Corp', 'newsletter', 'email', null);
  perform pg_temp.eq((select source || '/' || medium || '/' || site_id || '/' || (visitor_id is not null)::text from crm.lead where email = 'cy@lead.example'),
                     'newsletter/email/' || v_site || '/true', 'the lead keeps its site, visitor and UTM attribution');
  perform web.contact_submit(v_site, v_tok2, 'Cy Lead', 'cy@lead.example', 'Again');
  perform web.contact_submit(v_site, v_tok2, 'Cy Lead', 'cy@lead.example', 'And again');
  perform pg_temp.denied(format('select web.contact_submit(%s, %L, ''Cy'', ''cy@lead.example'', ''Fourth'')', v_site, v_tok2),
                         'too_many_messages', 'more than 3 messages per address per hour are refused');

  -- the public user still cannot touch the back office directly
  perform set_config('app.user_id', '1', true);
end $$;

-- and the role itself: no direct read of orders, leads or parties
select set_config('app.user_id', (select id::text from core.app_user where login = 'sf.public'), false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from sales.sales_order), 0::bigint, 'the public user reads no sales orders directly');
select pg_temp.eq((select count(*) from crm.lead), 0::bigint, 'the public user reads no leads directly');
reset role;
select set_config('app.user_id','1',false) \g /dev/null
