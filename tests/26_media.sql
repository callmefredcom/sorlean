\set ON_ERROR_STOP 1
-- Media (sql/32_media.sql): attachment slots (types, size, count, public, order), the object-storage purge queue,
-- reordering, the product image view and the shop's image check.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; if v_code = '' then v_code := sqlstate; end if; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

do $$
declare p bigint; v bigint; a1 bigint; a2 bigint; a3 bigint; party bigint; logo bigint; r jsonb; site bigint; n int;
begin
  insert into catalog.product (name, kind, unit_id, sales_price, is_published, can_sell) values ('Gallery test lamp', 'goods', 1, 49, true, true) returning id into p;
  select id into v from catalog.variant where product_id = p;

  -- slot defaults: public, in order
  insert into core.attachment (entity, entity_id, field, name, mime_type, content, company_id) values ('catalog.product', p, 'image', 'front.jpg', 'image/jpeg', '\xffd8ff', 1) returning id into a1;
  insert into core.attachment (entity, entity_id, field, name, mime_type, content, company_id) values ('catalog.product', p, 'image', 'side.png', 'image/png', '\x89504e47', 1) returning id into a2;
  insert into core.attachment (entity, entity_id, field, name, mime_type, content, company_id) values ('catalog.variant', v, 'image', 'red.webp', 'image/webp', '\x52494646', 1) returning id into a3;
  perform pg_temp.eq((select is_public from core.attachment where id = a1), true, 'a product image is public by default (its slot says so)');
  perform pg_temp.eq((select array_agg(sequence order by id) from core.attachment where id in (a1, a2)), array[10, 20], 'each new image goes after the others');

  -- the slot's rules
  perform pg_temp.denied(format($q$insert into core.attachment (entity, entity_id, field, name, mime_type, content) values ('catalog.product', %s, 'image', 'x.html', 'text/html', '\x00')$q$, p),
                         'attachment_type', 'a product image must be an image type');
  perform pg_temp.denied(format($q$update core.attachment set size_bytes = 20000000 where id = %s$q$, a1), 'attachment_too_large', 'a product image over 10 MB is refused');
  perform pg_temp.eq(core.mime_accepted('image/png', '{image/*}'), true, 'type/* accepts the whole family');
  perform pg_temp.eq(core.mime_accepted('application/pdf', '{image/*}'), false, 'and nothing else');
  select party_id into party from core.company where id = 1;
  insert into core.attachment (entity, entity_id, field, name, mime_type, content) values ('core.party', party, 'logo', 'logo.png', 'image/png', '\x89504e47') returning id into logo;
  perform pg_temp.denied(format($q$insert into core.attachment (entity, entity_id, field, name, mime_type, content) values ('core.party', %s, 'logo', 'logo2.png', 'image/png', '\x00')$q$, party),
                         'attachment_slot_full', 'a contact holds one logo');
  perform pg_temp.eq((select is_public from core.attachment where id = logo), false, 'a logo is private by default');
  -- files outside any slot are untouched by the rules
  insert into core.attachment (entity, entity_id, name, mime_type, content) values ('catalog.product', p, 'spec.zip', 'application/zip', '\x00');
  raise notice 'ok  %', 'a file outside a slot takes any type';

  -- order
  r := core.attachments_reorder('catalog.product', p, 'image', array[a2]);
  perform pg_temp.eq((select array_agg(id order by sequence) from core.attachment where entity = 'catalog.product' and entity_id = p and field = 'image'), array[a2, a1],
                     'reordering puts the listed images first');
  perform pg_temp.denied(format($q$select core.attachments_reorder('catalog.product', %s, 'image', array[%s])$q$, p, logo), 'bad_request', 'an image of another record cannot be ordered here');
  perform pg_temp.eq((select id from catalog.product_image where product_id = p and variant_id is null and position = 1), a2, 'the first image is the main one in catalog.product_image');
  perform pg_temp.eq((select count(*)::int from catalog.product_image where product_id = p), 3, 'the view lists the variant''s image under its product');

  -- object storage: replaced and deleted objects are queued for the gateway to delete
  update core.attachment set content = null, storage_key = '1/catalog/product/' || a1 || '-aaa.jpg' where id = a1;
  update core.attachment set storage_key = '1/catalog/product/' || a1 || '-bbb.jpg' where id = a1;
  perform pg_temp.eq((select count(*)::int from core.storage_purge where storage_key = '1/catalog/product/' || a1 || '-aaa.jpg' and is_public), 1, 'a replaced object is queued for deletion');
  perform pg_temp.denied(format($q$update core.attachment set is_public = false where id = %s$q$, a1), 'attachment_public_fixed', 'a stored file cannot change between public and private');
  delete from core.attachment where id = a1;
  perform pg_temp.eq((select count(*)::int from core.storage_purge where storage_key = '1/catalog/product/' || a1 || '-bbb.jpg'), 1, 'a deleted attachment''s object is queued too');

  -- the shop
  select min(id) into site from web.site where company_id = 1;
  if site is not null then
    perform pg_temp.eq(web.shop_image(site, a2), true, 'the shop serves a public image of a product it sells');
    perform pg_temp.eq(web.shop_image(site, logo), false, 'but not a contact''s logo');
    perform pg_temp.eq((web.shop_product_detail(site, p::text) -> 'images' -> 0 ->> 'id')::bigint, a2, 'the product page lists its main image first');
    perform pg_temp.eq(jsonb_array_length(web.shop_product_detail(site, p::text) -> 'images'), 2, 'and the variant''s image after it');
  end if;
  -- a slot's files are part of the record: a user who may only read products cannot add or reorder their images
  perform set_config('app.user_id', '503', false);   -- robo, a read-only agent (tests/07_security.sql)
  perform pg_temp.denied(format($q$insert into core.attachment (entity, entity_id, field, name, mime_type, content) values ('catalog.product', %s, 'image', 'x.png', 'image/png', '\x00')$q$, p),
                         '42501', 'a read-only user cannot add a product image');
  perform pg_temp.denied(format($q$select core.attachments_reorder('catalog.product', %s, 'image', array[%s])$q$, p, a2), '42501', 'nor reorder them');
  perform set_config('app.user_id', '1', false);
  delete from core.storage_purge;
end $$;
