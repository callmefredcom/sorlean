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
  perform core.attachment_store(a1, '1/catalog/product/' || a1 || '-aaa.jpg', null, 3, null, 'image/jpeg');
  perform core.attachment_store(a1, '1/catalog/product/' || a1 || '-bbb.jpg', null, 3, null, 'image/jpeg');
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

-- ---------------------------------------------------------------------
-- As API users: a file is public when its slot is; publishing any other file takes website rights and the right to
-- change its record
-- ---------------------------------------------------------------------
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text; v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_detail = pg_exception_detail, v_state = returned_sqlstate; end;
  if coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success') <> p_code then
    raise exception 'ASSERT % : expected %, got %', msg, p_code, coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success');
  end if;
  raise notice 'ok  %', msg;
end $$;
insert into core.party (name, kind) values ('Ivy Invoices', 'person'), ('Max Marketing', 'person'), ('Cat Catalogue', 'person');
insert into core.app_user (login, party_id, company_id) select lower(replace(name, ' ', '.')), id, 1 from core.party where name in ('Ivy Invoices', 'Max Marketing', 'Cat Catalogue');
insert into core.user_role select u.id, r.id from core.app_user u join core.role r
    on r.code = 'employee' or (u.login = 'ivy.invoices' and r.code = 'billing') or (u.login = 'max.marketing' and r.code = 'marketing_user') or (u.login = 'cat.catalogue' and r.code = 'purchase_user')
 where u.login in ('ivy.invoices', 'max.marketing', 'cat.catalogue');
select min(id) as je from accounting.journal_entry where company_id = 1 \gset
select min(id) as prod from catalog.product where name = 'Gallery test lamp' \gset

select set_config('app.user_id', (select id from core.app_user where login = 'ivy.invoices')::text, false) \g /dev/null
select core.request_role() as r_ivy \gset
set role :"r_ivy";
select pg_temp.fails(format($q$insert into core.attachment (entity, entity_id, name, mime_type, content, is_public) values ('accounting.journal_entry', %s, 'invoice.pdf', 'application/pdf', '\x25504446', true)$q$, :je),
                     'attachment_not_public', 'a bill''s file cannot be made public');
insert into core.attachment (entity, entity_id, name, mime_type, content, company_id) values ('accounting.journal_entry', :je, 'invoice.pdf', 'application/pdf', '\x25504446', 1) returning id as att \gset
select pg_temp.fails(format('update core.attachment set is_public = true where id = %s', :att), 'attachment_not_public', 'not even after it was attached');
select pg_temp.fails($q$insert into core.attachment (name, mime_type, content, is_public) values ('notes.pdf', 'application/pdf', '\x25504446', true)$q$, 'attachment_not_public', 'nor is a loose file published');
select pg_temp.fails(format($q$update core.attachment set storage_key = '1/hr/expense/7-0123456789abcdef.pdf' where id = %s$q$, :att), 'attachment_storage', 'an object key is not pointed at another file');
update core.attachment set storage_url = 'https://files.example.com/invoice.pdf' where id = :att;
select pg_temp.eq((select storage_url from core.attachment where id = :att), 'https://files.example.com/invoice.pdf', 'a private file may link to a file kept elsewhere');
reset role;
select pg_temp.eq((select count(*) from core.public_file(:att)), 0::bigint, 'so the file is not served without sign-in');

select set_config('app.user_id', (select id from core.app_user where login = 'cat.catalogue')::text, false) \g /dev/null
select core.request_role() as r_cat \gset
set role :"r_cat";
insert into core.attachment (entity, entity_id, field, name, mime_type, content, company_id) values ('catalog.product', :prod, 'image', 'back.jpg', 'image/jpeg', '\xffd8ff', 1) returning id as img \gset
select pg_temp.eq((select is_public from core.attachment where id = :img), true, 'a product image is public as its slot says');
select pg_temp.fails(format($q$update core.attachment set storage_url = 'https://elsewhere.example/back.jpg' where id = %s$q$, :img), 'attachment_storage', 'a public file''s address is the upload''s');
reset role;

select set_config('app.user_id', (select id from core.app_user where login = 'max.marketing')::text, false) \g /dev/null
select core.request_role() as r_max \gset
set role :"r_max";
insert into core.attachment (name, mime_type, content, is_public, company_id) values ('brochure.pdf', 'application/pdf', '\x25504446', true, 1) returning id as pub \gset
reset role;
select pg_temp.eq((select count(*) from core.public_file(:pub)), 1::bigint, 'someone who publishes the website publishes a file');
select set_config('app.user_id', '1', false) \g /dev/null
delete from core.storage_purge;
