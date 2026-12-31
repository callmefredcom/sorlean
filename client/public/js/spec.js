// Reads /openapi.json once and turns it into a resource / action model the UI is driven from.
import { get } from "./api.js";
import { canRead, isShowroom } from "./state.js";
import { words } from "./ui.js";

const BASE_FIELDS = new Set(["id", "created_at", "updated_at", "created_by", "updated_by", "deleted_at"]);
const LABEL_FIELDS = ["name", "display_name", "title", "label", "subject", "number", "ref", "code", "login", "key", "topic", "email"];

export const spec = {
  loaded: false,
  resources: new Map(),   // "schema/plural" -> resource
  byEntity: new Map(),    // "schema.table" -> resource
  actions: [],            // [{domain, name, ...}]
  domains: [],            // [{name, description}]
  version: "",
  doc: null,              // the raw OpenAPI document (API playground)
};

export function pascal(entity) {
  return entity.split(/[._]/).map((p) => p.charAt(0).toUpperCase() + p.slice(1)).join("");
}

/** English singular of a plural title: Companies -> Company, Addresses -> Address, Orders -> Order. */
export function singular(title) {
  const t = String(title || "").replace(/ies$/, "y").replace(/(ss|x|ch|sh)es$/, "$1").replace(/s$/, "");
  return t.charAt(0).toUpperCase() + t.slice(1);
}

/** One record of a resource, named for people: "Company", "Sales order" (a compound title such as
 *  "Quotations & Orders" falls back to the table name). */
export function singularTitle(r) {
  if (!r) return "";
  return /&|\band\b/.test(r.title || "") ? humanize(r.entity.split(".")[1]) : singular(r.title);
}

/** A column or argument name for people: "tax_ids" -> "Taxes", "is_stocked" -> "Stocked", "vat_label" -> "VAT label". */
export function humanize(name) {
  return words(name, { field: true });
}

function propType(p) {
  let t = p.type;
  if (Array.isArray(t)) t = t.find((x) => x !== "null") || t[0];
  return t || (p.enum ? "string" : "json");
}

function normProps(schema, required = []) {
  const out = {};
  for (const [name, p] of Object.entries(schema?.properties || {})) {
    out[name] = {
      name,
      type: propType(p),
      nullable: Array.isArray(p.type) && p.type.includes("null"),
      format: p.format || null,
      enum: p.enum ? p.enum.filter((v) => v !== null) : null,   // a nullable CHECK column lists null in its enum
      description: p.description || "",
      readOnly: !!p.readOnly,
      // a single reference (fk) or, for an array of ids (tax_ids), the table its items point to
      ref: propType(p) === "array" ? null : p["x-references"] || null,
      itemsRef: propType(p) === "array" ? p["x-references"] || null : null,
      label: p["x-label"] || null,       // [label: ...] in the column comment: the name screens show
      changedBy: p["x-changed-by"] || null,
      default: p.default,
      items: p.items || null,
      required: required.includes(name),
    };
  }
  return out;
}

export function resolveRef(doc, ref) {
  if (!ref || !ref.startsWith("#/")) return null;
  return ref.slice(2).split("/").reduce((o, k) => (o ? o[k] : null), doc);
}

function bodySchema(doc, op) {
  let s = op?.requestBody?.content?.["application/json"]?.schema;
  if (!s) return { properties: {}, required: [] };
  if (s.$ref) s = resolveRef(doc, s.$ref);
  if (s.allOf) {
    const merged = { properties: {}, required: [] };
    for (const part of s.allOf) {
      const p = part.$ref ? resolveRef(doc, part.$ref) : part;
      Object.assign(merged.properties, p.properties || {});
      merged.required.push(...(p.required || []));
    }
    return merged;
  }
  return { properties: s.properties || {}, required: s.required || [] };
}

function titleFromSummary(summary, plural) {
  const m = /^List (.+)$/.exec(summary || "");
  const t = m ? m[1] : humanize(plural);
  return t.charAt(0).toUpperCase() + t.slice(1);
}

let pending = null;
/** Start downloading the spec early (the sign-in page does, while the visitor picks a seat); loadSpec reuses the request. */
export function prefetchSpec() {
  if (!pending && !spec.loaded) pending = get("/openapi.json", null, { auth: false }).catch((e) => { pending = null; throw e; });
  return pending;
}

export async function loadSpec() {
  if (spec.loaded) return spec;
  const doc = await (pending || prefetchSpec());
  spec.doc = doc;
  spec.version = doc.info?.version || "";
  spec.domains = (doc.tags || []).map((t) => ({ name: t.name, description: t.description || "" }));
  const schemas = doc.components?.schemas || {};

  for (const [path, item] of Object.entries(doc.paths || {})) {
    const parts = path.split("/").filter(Boolean);
    if (parts.length === 3 && parts[1] === "actions" && item.post) {
      const op = item.post;
      const b = bodySchema(doc, op);
      spec.actions.push({
        domain: parts[0], name: parts[2], path,
        summary: (op.summary || humanize(parts[2])).replace(/…$/, ""),
        label: op["x-label"] || null,   // [label: …] in the function comment: the name menus and dialogs show
        description: op.description || "",
        readOnly: !!op["x-read-only"],
        when: op["x-when"] || null,
        labels: !!op["x-labels"],   // returns what goes on labels of the records of its *_ids argument (openLabels prints them)   // {column: [values]} the record must match for the action to apply
        params: normProps({ properties: b.properties }, b.required),
        required: b.required,
      });
      continue;
    }
    if (parts.length !== 2 || !item.get) continue;
    const ref = item.get.responses?.["200"]?.content?.["application/json"]?.schema?.properties?.data?.items?.$ref;
    const schemaName = ref ? ref.split("/").pop() : null;
    const schema = schemaName ? schemas[schemaName] : null;
    if (!schema) continue;
    const m = /of ([a-z_0-9]+\.[a-z_0-9]+) rows/.exec(item.get.description || "");
    const entity = m ? m[1] : `${parts[0]}.${parts[1]}`;
    const one = doc.paths[`${path}/{id}`] || null;
    const inputSchema = schemas[schemaName + "Input"];
    const createBody = item.post ? bodySchema(doc, item.post) : { required: [] };
    const props = normProps(schema);
    const res = {
      key: `${parts[0]}/${parts[1]}`,
      schema: parts[0], plural: parts[1], path, entity,
      table: entity.split(".")[1],
      schemaName,
      title: titleFromSummary(item.get.summary, parts[1]),
      description: schema.description || "",
      props,
      input: normProps(inputSchema || { properties: {} }, createBody.required || []),
      createRequired: createBody.required || [],
      soft: "deleted_at" in props && !!doc.paths[`${path}/{id}/restore`],
      canCreate: !!item.post,
      canGet: !!one?.get,
      canPatch: !!one?.patch,
      canDelete: !!one?.delete,
      // "fulltext" (Search: prefix, accent-blind) or "text" (TextSearch: substring on name/code) or null
      search: (item.get.parameters || []).some((p) => (p.$ref || "").endsWith("/Search")) ? "fulltext"
        : (item.get.parameters || []).some((p) => (p.$ref || "").endsWith("/TextSearch")) ? "text" : null,
    };
    res.labelField = LABEL_FIELDS.find((f) => f in props) || "id";
    spec.resources.set(res.key, res);
    spec.byEntity.set(entity, res);
  }
  spec.loaded = true;
  return spec;
}

export const isBaseField = (name) => BASE_FIELDS.has(name);

export function resourceOf(schema, plural) {
  return spec.resources.get(`${schema}/${plural}`) || null;
}

const OWN_PAGES = { "core.insight_board": "/app/insights/boards/", "core.insight_question": "/app/insights/questions/" };

export function recordHref(entityOrRes, id) {
  const r = typeof entityOrRes === "string" ? spec.byEntity.get(entityOrRes) : entityOrRes;
  if (!r || !r.canGet || !canRead(r.schema)) return null;   // a domain the user can't read would be a dead link
  if (OWN_PAGES[r.entity]) return OWN_PAGES[r.entity] + id;   // records with a screen of their own (an in-app digest's to-do opens its board)
  return `/app/r/${r.schema}/${r.plural}/${id}`;
}

export function listHref(r, params) {
  const q = params ? "?" + new URLSearchParams(params).toString() : "";
  return `/app/r/${r.schema}/${r.plural}${q}`;
}

/** The key an `expand=col` result is returned under (party_id -> party). */
export function expandKey(r, col) {
  const base = col.replace(/_id$/, "");
  return col.endsWith("_id") && !(base in r.props) ? base : col + "_expanded";
}

export function labelOf(r, row) {
  if (!row) return "";
  if (r) {
    const v = row[r.labelField];
    if (v !== undefined && v !== null && v !== "") return String(v);
  }
  for (const f of LABEL_FIELDS) if (row[f]) return String(row[f]);
  return row.id !== undefined ? `#${row.id}` : "";
}

/** Business actions whose main argument is this resource's id (e.g. sales.sales_order <- sales/order_confirm {order_id}). */
export function actionsFor(r) {
  const table = r.table;
  const words = table.split("_");
  const candidates = new Set([table]);
  for (let i = 1; i < words.length; i++) candidates.add(words.slice(i).join("_"));   // sale_order -> order
  const out = [];
  for (const a of spec.actions) {
    if (a.domain !== r.schema) continue;
    if (isShowroom() && !a.readOnly) continue;   // public demo showroom: only actions that change nothing
    const req = a.required;
    let param = null, many = false;
    for (const n of req) {
      const m = /^(.+)_(id|ids)$/.exec(n);
      if (m && candidates.has(m[1])) { param = n; many = m[2] === "ids"; break; }
    }
    if (!param) continue;
    // Skip actions whose id argument names a more specific table in the same domain (order_id on sale_order_line).
    const owner = spec.byEntity.get(`${r.schema}.${param.replace(/_ids?$/, "")}`);
    if (owner && owner !== r) continue;
    out.push({ ...a, idParam: param, many });
  }
  return out;
}

// Related lists worth showing that the FK heuristic below would not rank first.
const CURATED_CHILDREN = {
  "core.party": [["core.party", "parent_id"], ["sales.sales_order", "party_id"]],
  "project.project": [["project.task", "project_id"]],
  "crm.lead": [["sales.sales_order", "lead_id"]],
  "hr.employee": [["hr.employee", "manager_id"]],
};

/** List resources that hang off this one through a required FK (sale_order_line.order_id -> sale_order). */
export function childrenOf(r) {
  const curated = (CURATED_CHILDREN[r.entity] || [])
    .map(([e, fk]) => ({ res: spec.byEntity.get(e), fk }))
    .filter((c) => c.res && c.res.props[c.fk]);
  const scored = curated.map((c) => ({ ...c, score: 100 }));
  for (const c of spec.resources.values()) {
    if (c === r || !c.canGet && !c.props.id) continue;
    for (const p of Object.values(c.props)) {
      if (p.ref !== r.entity || isBaseField(p.name)) continue;
      let score = 0;
      if (c.table.startsWith(r.table + "_")) score += 10;               // sale_order_line under sale_order
      if (c.schema === r.schema) score += 2;
      if (c.createRequired.includes(p.name)) score += 3;
      if (c.entity === r.entity && p.name === "parent_id") score += 6;    // child contacts
      if (/^(party|project|order|journal_entry|movement|lead)_id$/.test(p.name) && c.schema === r.schema) score += 2;
      if (["comms", "core"].includes(c.schema) && c.entity !== r.entity) score -= 6;
      if (/(_stats|_report|analysis|histor)/.test(c.table)) score -= 5;
      if (score >= 5) scored.push({ res: c, fk: p.name, score });
    }
  }
  scored.sort((a, b) => b.score - a.score);
  const seen = new Set();
  return scored.filter((s) => (seen.has(s.res.key) ? false : seen.add(s.res.key))).slice(0, 2);
}
