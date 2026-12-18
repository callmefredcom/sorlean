// Image galleries on a record's page, one per attachment slot of its entity (core.attachment_slot: a product's
// images, a contact's logo). The database holds every rule (types, size, how many, public or not, order); this module
// lists, uploads, reorders, labels and deletes, and shows what the database answers. Built with h(): no innerHTML.
import { get, post, patch, del, api, action } from "./api.js";
import { canWrite, isShowroom } from "./state.js";
import { h, icon, toast, reportError, confirmDialog, fmtBytes, modal } from "./ui.js";

const slotCache = new Map();   // entity -> Promise of its slots

function slotsOf(entity) {
  if (!slotCache.has(entity)) {
    slotCache.set(entity, get("/core/attachment_slots", { entity, order: "position", limit: 20 }).then((r) => r.data).catch(() => []));
  }
  return slotCache.get(entity);
}

/** The galleries of one record: { el, dispose }. Empty when its entity has no slot. */
export function galleries(res, id) {
  const el = h("div", { class: "space-y-4" });
  const urls = new Set();   // object URLs of private images, revoked on redraw and when the page is left
  const revoke = () => { for (const u of urls) URL.revokeObjectURL(u); urls.clear(); };
  slotsOf(res.entity).then((slots) => {
    el.replaceChildren(...slots.map((slot) => gallery(res, id, slot, urls)));
  });
  return { el, dispose: revoke };
}

function gallery(res, id, slot, urls) {
  const editable = canWrite(res.entity.split(".")[0]) && !isShowroom();
  const images = slot.accept.every((t) => t.startsWith("image/"));
  const grid = h("ul", { class: "grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 gap-3" });
  const note = h("span", { class: "text-2xs text-ink-3" });
  const file = h("input", { type: "file", class: "sr-only", id: `slot-${slot.field}`, accept: slot.accept.join(","), multiple: slot.max_count !== 1 });
  const upload = h("label", { for: `slot-${slot.field}`, class: "btn btn-sm cursor-pointer" }, icon("upload", "w-3.5 h-3.5"), slot.max_count === 1 ? "Choose file" : "Add images");
  let rows = [];

  const el = h("section", { class: "card overflow-hidden" },
    h("div", { class: "flex items-center justify-between gap-3 px-4 h-11 border-b border-line" },
      h("h2", { class: "text-sm font-semibold flex items-center gap-2" }, slot.label, note),
      editable ? h("div", {}, upload, file) : null),
    h("div", { class: "p-4" }, grid));

  async function load() {
    try {
      const page = await get("/core/attachments", { entity: res.entity, entity_id: id, field: slot.field, order: "sequence,id", limit: 50,
        fields: "id,name,mime_type,size_bytes,storage_url,is_public,alt_text,sequence" });
      rows = page.data;
      draw();
    } catch (e) {
      grid.replaceChildren(h("li", { class: "col-span-full text-sm text-ink-3" }, e.status === 403 ? "Your roles don't allow reading these files." : e.message));
    }
  }

  function draw() {
    for (const u of urls) URL.revokeObjectURL(u);
    urls.clear();
    note.textContent = slot.max_count ? `${rows.length} of ${slot.max_count}` : rows.length ? String(rows.length) : "";
    upload.hidden = !!slot.max_count && rows.length >= slot.max_count;
    if (!rows.length) {
      grid.replaceChildren(h("li", { class: "col-span-full text-sm text-ink-3 py-4 text-center" },
        editable ? `No ${slot.label.toLowerCase()} yet. ${images ? "JPEG, PNG or WebP" : "Files"} up to ${fmtBytes(slot.max_bytes)}.` : `No ${slot.label.toLowerCase()}.`));
      return;
    }
    grid.replaceChildren(...rows.map((a, i) => tile(a, i)));
  }

  function tile(a, i) {
    const img = h("img", { alt: a.alt_text || a.name, class: "w-full aspect-square object-cover rounded-md bg-subtle", loading: "lazy", decoding: "async" });
    if (a.is_public && a.storage_url) img.src = a.storage_url;
    else api("GET", `/core/attachments/${a.id}/content`, { blob: true })
      .then((blob) => { const u = URL.createObjectURL(new Blob([blob], { type: a.mime_type })); urls.add(u); img.src = u; })
      .catch(() => img.replaceWith(h("div", { class: "w-full aspect-square rounded-md bg-subtle grid place-items-center text-ink-3" }, icon("alert", "w-5 h-5"))));
    const alt = h("input", { class: "input h-7 text-xs", value: a.alt_text || "", placeholder: "Alt text", title: "What the image shows, for screen readers and when it cannot load", "aria-label": `Description of ${a.name}`, disabled: !editable });
    alt.addEventListener("change", async () => {
      try { await patch(`/core/attachments/${a.id}`, { alt_text: alt.value.trim() || null }); a.alt_text = alt.value.trim() || null; toast("Description saved"); }
      catch (e) { reportError(e, "Could not save the description"); }
    });
    const move = (to) => h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": to < i ? `Move ${a.name} earlier` : `Move ${a.name} later`,
      disabled: to < 0 || to >= rows.length, onclick: () => reorder(i, to) }, icon(to < i ? "chevronLeft" : "chevronRight", "w-3.5 h-3.5"));
    return h("li", { class: "space-y-1.5 min-w-0" },
      h("div", { class: "relative" }, img,
        i === 0 && slot.max_count !== 1 ? h("span", { class: "absolute top-1.5 left-1.5 badge badge-blue" }, "Main") : null),
      images ? alt : null,
      h("p", { class: "text-2xs text-ink-3 truncate", title: a.name }, `${fmtBytes(a.size_bytes)}${a.is_public ? " · public" : ""}`),
      h("div", { class: "flex items-center justify-end gap-0.5 -mr-1" },
        editable && rows.length > 1 ? move(i - 1) : null, editable && rows.length > 1 ? move(i + 1) : null,
        editable ? h("button", { type: "button", class: "btn btn-ghost btn-icon btn-sm", "aria-label": `Delete ${a.name}`, onclick: () => remove(a) }, icon("trash", "w-3.5 h-3.5")) : null));
  }

  async function reorder(from, to) {
    const ids = rows.map((r) => r.id);
    ids.splice(to, 0, ids.splice(from, 1)[0]);
    try {
      await action("core", "attachments_reorder", { entity: res.entity, entity_id: Number(id), field: slot.field, attachment_ids: ids });
      rows = ids.map((x) => rows.find((r) => r.id === x));
      draw();
    } catch (e) { reportError(e, "Could not change the order"); }
  }

  async function remove(a) {
    const ok = await confirmDialog({ title: `Delete ${a.name}?`, message: a.is_public ? "It disappears from the online shop too." : "The file is deleted for good.", confirmLabel: "Delete", danger: true });
    if (!ok) return;
    try { await del(`/core/attachments/${a.id}`, { permanent: "true" }); toast(`${a.name} deleted`); load(); }
    catch (e) { reportError(e, "Could not delete the file"); }
  }

  file.addEventListener("change", async () => {
    const files = [...file.files];
    file.value = "";
    if (!files.length) return;
    upload.classList.add("opacity-50", "pointer-events-none");
    let done = 0;
    for (const f of files) {
      let att = null;
      try {
        // the row first (the database checks the type and the slot's room), then the bytes (it checks the size and the real type)
        att = await post("/core/attachments", { name: f.name, mime_type: f.type || "application/octet-stream", entity: res.entity, entity_id: Number(id), field: slot.field, content: "" });
        await api("PUT", `/core/attachments/${att.id}/content`, { raw: await f.arrayBuffer(), contentType: "application/octet-stream" });
        done++;
      } catch (e) {
        if (att?.id) del(`/core/attachments/${att.id}`, { permanent: "true" }).catch(() => {});
        reportError(e, `${f.name} was not added`);
        if (e.code === "attachment_slot_full") break;
      }
    }
    upload.classList.remove("opacity-50", "pointer-events-none");
    if (done) toast(done === 1 ? "Image added" : `${done} images added`);
    load();
  });

  load();
  return el;
}

/** The main image of each product (catalog.product_image, position 1 without a variant): Map(product_id -> {src, alt}).
 *  Product images are public: the bucket's address when there is one, else /media/<id> on this server. */
export async function productThumbs(ids) {
  if (!ids.length) return new Map();
  try {
    const page = await get("/catalog/product_images", { filter: { product_id: { in: ids }, position: { eq: 1 } }, fields: "id,product_id,variant_id,public_url,alt_text", limit: 500 });
    return new Map(page.data.filter((r) => r.variant_id == null).map((r) => [r.product_id, { src: r.public_url || `/media/${r.id}`, alt: r.alt_text || "" }]));
  } catch { return new Map(); }
}

/** One slot's first file for many records, e.g. employees' photos (private: fetched with the session, shown as object
 *  URLs): { map: Map(entity_id -> url), dispose() }. Records without a file, or not readable, are simply absent. */
export async function slotPhotos(entity, field, ids) {
  const map = new Map();
  const dispose = () => { for (const u of map.values()) URL.revokeObjectURL(u); map.clear(); };
  if (!ids.length) return { map, dispose };
  try {
    const page = await get("/core/attachments", { entity, field, filter: { entity_id: { in: ids } }, fields: "id,entity_id,mime_type,sequence", order: "sequence,id", limit: 500 });
    const first = new Map();
    for (const a of page.data) if (!first.has(a.entity_id)) first.set(a.entity_id, a);
    await Promise.all([...first.values()].map((a) => api("GET", `/core/attachments/${a.id}/content`, { blob: true })
      .then((blob) => map.set(a.entity_id, URL.createObjectURL(new Blob([blob], { type: a.mime_type }))))
      .catch(() => {})));
  } catch { /* no photos: initials stay */ }
  return { map, dispose };
}

// ------------------------------------------------------------------ thumbnails and the lightbox, for lists
/** The entity's image slot (the first that accepts images only), or null: lists show thumbnails when there is one. */
export async function imageSlotOf(entity) {
  return (await slotsOf(entity)).find((s) => s.accept.length && s.accept.every((t) => t.startsWith("image/"))) || null;
}

/** The source of one attachment for an <img>: a public file by its address (the bucket's, or /media/<id>), a private one
 *  fetched with the session as an object URL (added to `urls`, for the caller to revoke). */
async function srcOf(a, urls) {
  if (a.is_public) return a.storage_url || `/media/${a.id}`;
  const blob = await api("GET", `/core/attachments/${a.id}/content`, { blob: true });
  const u = URL.createObjectURL(new Blob([blob], { type: a.mime_type }));
  urls.add(u);
  return u;
}

/** The first image of a slot for each record: { map: Map(entity_id -> {src, alt}), dispose() }. */
export async function slotThumbs(entity, slot, ids) {
  const urls = new Set(), map = new Map();
  const dispose = () => { for (const u of urls) URL.revokeObjectURL(u); urls.clear(); };
  if (!slot || !ids.length) return { map, dispose };
  try {
    const page = await get("/core/attachments", { entity, field: slot.field, filter: { entity_id: { in: ids } }, order: "sequence,id", limit: 500,
      fields: "id,entity_id,name,mime_type,is_public,storage_url,alt_text,sequence" });
    const first = new Map();
    for (const a of page.data) if (!first.has(a.entity_id)) first.set(a.entity_id, a);
    await Promise.all([...first.values()].map((a) => srcOf(a, urls).then((src) => map.set(a.entity_id, { src, alt: a.alt_text || a.name })).catch(() => {})));
  } catch { /* no thumbnails: the list stays as it was */ }
  return { map, dispose };
}

/** A record's images in a lightbox: the largest view the screen allows, ‹ › and the arrow keys between them. */
export async function openLightbox(entity, id, slot, title) {
  const urls = new Set();
  let rows = [];
  try {
    rows = (await get("/core/attachments", { entity, entity_id: id, field: slot.field, order: "sequence,id", limit: 50,
      fields: "id,name,mime_type,is_public,storage_url,alt_text" })).data;
  } catch (e) { reportError(e, "Could not load the images"); return; }
  if (!rows.length) return;
  let i = 0;
  const img = h("img", { class: "max-w-full max-h-[70vh] object-contain mx-auto rounded-md bg-subtle" });
  const caption = h("p", { class: "text-sm text-ink-2 text-center min-h-[1.25rem]" });
  const count = h("span", { class: "text-xs text-ink-3 tabular-nums" });
  const prev = h("button", { type: "button", class: "btn btn-icon", "aria-label": "Previous image", onclick: () => show(i - 1) }, icon("chevronLeft"));
  const next = h("button", { type: "button", class: "btn btn-icon", "aria-label": "Next image", onclick: () => show(i + 1) }, icon("chevronRight"));
  async function show(n) {
    i = (n + rows.length) % rows.length;
    const a = rows[i];
    img.alt = a.alt_text || a.name;
    caption.textContent = a.alt_text || a.name;
    count.textContent = rows.length > 1 ? `${i + 1} of ${rows.length}` : "";
    try { img.src = await srcOf(a, urls); } catch { img.removeAttribute("src"); caption.textContent = `${a.name} could not be loaded`; }
  }
  const onKey = (e) => { if (e.key === "ArrowRight") show(i + 1); if (e.key === "ArrowLeft") show(i - 1); };
  const m = modal({ title, size: "xl", body: h("div", { class: "space-y-3" }, img, caption,
    rows.length > 1 ? h("div", { class: "flex items-center justify-center gap-3" }, prev, count, next) : null) });
  document.addEventListener("keydown", onKey);
  m.result.then(() => { document.removeEventListener("keydown", onKey); for (const u of urls) URL.revokeObjectURL(u); });
  show(0);
}
