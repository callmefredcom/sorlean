-- =====================================================================
-- Media: attachment slots, image galleries and object storage (Cloudflare R2)
-- =====================================================================
-- core.attachment already hangs any number of files on any row. This file adds the rules for named slots (a
-- product's images, a contact's logo, an employee's photo): which types, how large, how many, public or not,
-- in what order. The gateway only moves bytes: it keeps them in the database or in an S3-compatible bucket
-- (server/storage.py), writes the object key on the row through core.attachment, and deletes objects that rows
-- no longer use from core.storage_purge.

create table core.attachment_slot (
  entity     text not null,
  field      text not null,
  label      text not null,
  accept     text[] not null default '{*/*}',
  max_count  int check (max_count > 0),
  max_bytes  bigint not null default 20971520 check (max_bytes > 0),
  is_public  boolean not null default false,
  position   smallint not null default 10,
  primary key (entity, field)
);
comment on table core.attachment_slot is 'Named places for files on a kind of record: a product''s images, a contact''s logo. Rows of core.attachment with that entity and field follow its rules, checked by the database: the accepted types (MIME types, type/* allowed), the largest file, how many files, and whether they are public (images shown on the online shop). Clients build their galleries from these rows.';
comment on column core.attachment_slot.entity is 'The kind of record, schema.table.';
comment on column core.attachment_slot.field is 'The slot''s name, stored in core.attachment.field.';
comment on column core.attachment_slot.label is 'What clients call it, e.g. Images.';
comment on column core.attachment_slot.accept is 'Accepted MIME types; type/* accepts a whole family, */* anything.';
comment on column core.attachment_slot.max_count is 'Most files a record may hold in this slot; null = no limit.';
comment on column core.attachment_slot.max_bytes is 'Largest file, in bytes.';
comment on column core.attachment_slot.is_public is 'Files in this slot are public: fetched without signing in, served from the public bucket when the server has one.';
comment on column core.attachment_slot.position is 'Order of the slots on a record''s page.';

insert into core.attachment_slot (entity, field, label, accept, max_count, max_bytes, is_public, position) values
  ('catalog.product', 'image', 'Images', '{image/jpeg,image/png,image/webp,image/avif,image/gif}', 12, 10485760, true, 10),
  ('catalog.variant', 'image', 'Images', '{image/jpeg,image/png,image/webp,image/avif,image/gif}', 6, 10485760, true, 10),
  ('core.party', 'logo', 'Logo', '{image/jpeg,image/png,image/webp}', 1, 2097152, false, 10),
  ('hr.employee', 'photo', 'Photo', '{image/jpeg,image/png,image/webp}', 1, 5242880, false, 10);

create function core.mime_accepted(p_mime text, p_accept text[]) returns boolean language sql immutable as $$
  select exists (select 1 from unnest(p_accept) a
                  where a = '*/*' or lower(a) = lower(p_mime)
                     or (a like '%/*' and lower(split_part(p_mime, '/', 1)) = lower(split_part(a, '/', 1))))
$$;
comment on function core.mime_accepted(text, text[]) is 'True when MIME type p_mime is one of p_accept (type/* and */* included).';

-- the slot's rules, on every attachment that names one
create function core.attachment_slot_check() returns trigger language plpgsql as $$
declare s core.attachment_slot; v_count int;
begin
  if tg_op = 'UPDATE' and old.storage_key is not null and new.is_public is distinct from old.is_public then
    perform core.fail('attachment_public_fixed', 'a stored file cannot change between public and private',
                      'Upload it again as a new attachment with the visibility it needs.', 'is_public');
  end if;
  if new.field is not null and new.entity is not null then
    select * into s from core.attachment_slot where entity = new.entity and field = new.field;
  end if;
  -- a file is public when its slot is (a product's images); publishing any other file takes the right to publish on the
  -- website and the right to change the record it is attached to
  if new.is_public and not coalesce(s.is_public, false) and core.uid() is not null
     and (tg_op = 'INSERT' or not old.is_public or (new.entity, new.entity_id, new.field) is distinct from (old.entity, old.entity_id, old.field)) then
    if core.perm_scope('web', 'write') is null then
      perform core.fail('attachment_not_public', 'only files of a public slot (such as product images) are public',
                        'Leave is_public false: signed-in users with access to the record fetch the file.', 'is_public');
    end if;
    if new.entity is not null then
      perform core.require_row(new.entity, new.entity_id, 'write');
    end if;
  end if;
  if s.entity is null then return new; end if;
  -- a slot's files belong to the record: changing them needs the right to change that record
  if core.uid() is not null then
    perform core.require_row(new.entity, new.entity_id, 'write');
  end if;
  if not core.mime_accepted(new.mime_type, s.accept) then
    perform core.fail('attachment_type', format('%s accepts %s, not %s', s.label, array_to_string(s.accept, ', '), new.mime_type),
                      'Convert the file to one of the accepted types.', 'mime_type');
  end if;
  if coalesce(new.size_bytes, 0) > s.max_bytes then
    perform core.fail('attachment_too_large', format('%s are limited to %s MB per file', s.label, round(s.max_bytes / 1048576.0, 1)),
                      'Reduce the file (an image of 2000 pixels on its longest side is plenty for a shop).', 'size_bytes');
  end if;
  if tg_op = 'INSERT' then
    select count(*) into v_count from core.attachment where entity = new.entity and entity_id = new.entity_id and field = new.field;
    if s.max_count is not null and v_count >= s.max_count then
      perform core.fail('attachment_slot_full', format('%s holds at most %s file%s', s.label, s.max_count, case when s.max_count = 1 then '' else 's' end),
                        'Delete one first.', 'field');
    end if;
    new.is_public := new.is_public or s.is_public;
    if new.sequence = 10 then   -- the default: after the files already there
      new.sequence := coalesce((select max(sequence) from core.attachment where entity = new.entity and entity_id = new.entity_id and field = new.field), 0) + 10;
    end if;
  end if;
  return new;
end $$;
create trigger ab_slot before insert or update of entity, entity_id, field, mime_type, size_bytes, is_public on core.attachment
  for each row execute function core.attachment_slot_check();

-- where the bytes are is the upload's business: the object key and a public file's address are written by the upload
-- endpoint (core.attachment_store); a private file may still point to a file kept elsewhere (storage_url)
create function core.attachment_storage_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.uid() is null then return new; end if;
  if new.storage_key is not null and (tg_op = 'INSERT' or new.storage_key is distinct from old.storage_key) then
    perform core.fail('attachment_storage', 'the object key is set by uploading the file', 'PUT the bytes to /core/attachments/{id}/content.', 'storage_key');
  end if;
  if new.storage_url is not null and (tg_op = 'INSERT' or new.storage_url is distinct from old.storage_url or new.is_public is distinct from old.is_public)
     and (new.is_public or new.storage_key is not null) then
    perform core.fail('attachment_storage', 'a public file''s address is set by uploading it', 'Upload the file; only a private file links to a file kept elsewhere.', 'storage_url');
  end if;
  return new;
end $$;
create trigger ac_storage before insert or update of storage_key, storage_url, is_public on core.attachment
  for each row execute function core.attachment_storage_guard();

create function core.attachment_store(p_attachment_id bigint, p_storage_key text, p_storage_url text, p_size_bytes bigint, p_sha256 text, p_mime_type text)
returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('core.attachment', p_attachment_id, 'write');
  update core.attachment set content = null, storage_key = p_storage_key, storage_url = p_storage_url, size_bytes = p_size_bytes, sha256 = p_sha256, mime_type = p_mime_type
   where id = p_attachment_id;
end $$;
comment on function core.attachment_store(bigint, text, text, bigint, text, text) is 'Gateway use (PUT /core/attachments/{id}/content): records where an uploaded file was stored in object storage, its public address, size, digest and type, for a caller who may change the attachment.';
revoke all on function core.attachment_store(bigint, text, text, bigint, text, text) from public;
grant execute on function core.attachment_store(bigint, text, text, bigint, text, text) to erp_api;

-- objects no row uses any more: the gateway deletes them from the bucket (job ticker) and then the row here
create table core.storage_purge (
  storage_key text primary key,
  is_public   boolean not null default false,
  queued_at   timestamptz not null default now()
);
comment on table core.storage_purge is 'Internal: object-storage keys of deleted or replaced attachments, waiting for the gateway to delete the objects. | flags: internal';
comment on column core.storage_purge.storage_key is 'Key of the object in the bucket, as it was on the attachment.';
comment on column core.storage_purge.is_public is 'Whether the object is in the public bucket (a public attachment) rather than the private one, so the gateway deletes it from the right place.';
comment on column core.storage_purge.queued_at is 'When the attachment was deleted or its object replaced.';

create function core.storage_purge_queue() returns trigger language plpgsql security definer set search_path = core, pg_temp as $$
begin
  if old.storage_key is not null and (tg_op = 'DELETE' or new.storage_key is distinct from old.storage_key) then
    insert into core.storage_purge (storage_key, is_public) values (old.storage_key, old.is_public) on conflict do nothing;
  end if;
  return null;
end $$;
create trigger zz_storage_purge after delete or update of storage_key on core.attachment
  for each row execute function core.storage_purge_queue();

-- ---------------------------------------------------------------- order
create function core.attachments_reorder(p_entity text, p_entity_id bigint, p_field text, p_attachment_ids bigint[]) returns jsonb
language plpgsql as $$
declare v_ids bigint[]; i int;
begin
  perform core.require_row(p_entity, p_entity_id, 'write');   -- runs as definer (a state change): the caller's rights, checked here
  select array_agg(id order by sequence, id) into v_ids from core.attachment
   where entity = p_entity and entity_id = p_entity_id and field is not distinct from p_field;
  if v_ids is null then perform core.fail('not_found', 'no attachments in that slot, or they are not visible to you'); end if;
  if (select count(distinct x) from unnest(p_attachment_ids) x) <> cardinality(p_attachment_ids) or not (p_attachment_ids <@ v_ids) then
    perform core.fail('bad_request', 'attachment_ids must be attachments of that record and slot, each once', null, 'attachment_ids');
  end if;
  -- the ones listed first, in that order; the others keep their order after them
  v_ids := p_attachment_ids || array(select x from unnest(v_ids) x where x <> all (p_attachment_ids));
  for i in 1 .. cardinality(v_ids) loop
    update core.attachment set sequence = i * 10 where id = v_ids[i] and sequence <> i * 10;
  end loop;
  return jsonb_build_object('order', to_jsonb(v_ids));
end $$;
comment on function core.attachments_reorder(text, bigint, text, bigint[]) is '@action Put the files of one record''s slot in a new order: the ids listed come first, in that order (the first is a product''s main image); the others follow in their current order.';

-- ---------------------------------------------------------------- product images
create view catalog.product_image with (security_invoker = true) as
  select a.id, coalesce(v.product_id, a.entity_id) as product_id, v.id as variant_id,
         row_number() over (partition by coalesce(v.product_id, a.entity_id), v.id order by a.sequence, a.id)::int as position,
         a.name, a.alt_text, a.mime_type, a.size_bytes, case when a.is_public then a.storage_url end as public_url,
         a.storage_key is not null as in_object_storage, a.created_at, a.company_id
    from core.attachment a
    left join catalog.variant v on a.entity = 'catalog.variant' and v.id = a.entity_id
   where a.field = 'image' and (a.entity = 'catalog.product' or v.id is not null)
     and (a.content is not null or a.storage_key is not null or a.storage_url is not null);
comment on view catalog.product_image is 'The images of products and their variants (core.attachment rows in the image slot), in display order: position 1 of a product without variant_id is its main image. public_url is set when the file is served from the public bucket; otherwise fetch it from GET /core/attachments/{id}/content. Upload with POST /core/attachments {entity: catalog.product, entity_id, field: image, name, mime_type} then PUT the bytes; reorder with core.attachments_reorder.';

-- ---------------------------------------------------------------- the online shop's images
create function web.shop_image(p_site_id bigint, p_attachment_id bigint) returns boolean
language sql stable security definer set search_path = web, catalog, core, pg_temp as $$
  select exists (
    select 1 from core.attachment a
      left join catalog.variant v on a.entity = 'catalog.variant' and v.id = a.entity_id
      join catalog.product p on p.id = coalesce(v.product_id, case when a.entity = 'catalog.product' then a.entity_id end)
      join web.site s on s.id = p_site_id
     where a.id = p_attachment_id and a.field = 'image' and a.is_public and a.mime_type like 'image/%'
       and p.is_published and p.can_sell and p.active and coalesce(p.company_id, s.company_id) = s.company_id)
$$;
comment on function web.shop_image(bigint, bigint) is '@action True when the attachment is a public image of a product the site sells: the storefront serves it then (GET /core/attachments/{id}/content), for images that are not in the public bucket. Read-only.';

create function core.public_file(p_id bigint) returns table (content bytea, mime_type text, storage_key text, name text, sha256 text)
language sql stable security definer set search_path = core, pg_temp as $$
  select a.content, a.mime_type, a.storage_key, a.name, a.sha256 from core.attachment a
   where a.id = p_id and a.is_public and (a.content is not null or a.storage_key is not null)
$$;
comment on function core.public_file(bigint) is 'Gateway use: a public attachment''s bytes (or object key), for GET /media/{id}, which serves public files without sign-in. Nothing for a private one.';
revoke all on function core.public_file(bigint) from public;
grant execute on function core.public_file(bigint) to erp_gateway;
