// Shared pieces of the SORlean printable documents (reports/*.typ).
// Each template reads its data as JSON from sys.inputs.data — passed by server/pdf.py,
// produced by the document_data functions of sql/15_reports.sql — and renders an A4 page.

#let data = json(bytes(sys.inputs.at("data", default: "{}")))

#let ink = rgb("#1c2430")
#let muted = rgb("#5b6472")
#let hairline = 0.5pt + rgb("#c9ced6")
#let rowline = 0.5pt + rgb("#eceef1")

#let nz(v, default: "") = if v == none { default } else { v }
#let get(d, ..keys) = {
  let v = d
  for k in keys.pos() {
    if type(v) != dictionary { return none }
    v = v.at(k, default: none)
  }
  v
}

// "1234567" -> "1,234,567"
#let group-digits(s) = {
  let parts = ()
  let i = s.len()
  while i > 0 {
    parts.insert(0, s.slice(calc.max(0, i - 3), i))
    i -= 3
  }
  parts.join(",")
}

// An amount in the document currency: symbol and decimals from data.currency.
#let money(v, cur) = {
  if v == none { return "" }
  let d = int(cur.at("decimals", default: 2))
  let p = calc.pow(10, d)
  let cents = int(calc.round(calc.abs(float(v)) * p))
  let frac = str(calc.rem(cents, p))
  while frac.len() < d { frac = "0" + frac }
  let num = group-digits(str(calc.quo(cents, p))) + (if d > 0 { "." + frac } else { "" })
  let sign = if float(v) < 0 { "−" } else { "" }
  if cur.at("position", default: "after") == "before" { sign + cur.at("symbol", default: "") + num }
  else { sign + num + " " + cur.at("symbol", default: "") }
}

// A quantity without trailing zeros.
#let qty(v) = {
  if v == none { return "" }
  let f = float(v)
  if calc.rem(f, 1.0) == 0.0 { str(int(f)) } else { str(f) }
}

#let _months = ("January", "February", "March", "April", "May", "June",
                "July", "August", "September", "October", "November", "December")
#let fdate(s) = {
  if s == none or s == "" { return "" }
  let p = str(s).slice(0, count: calc.min(10, str(s).len())).split("-")
  if p.len() != 3 { return str(s) }
  str(int(p.at(2))) + " " + _months.at(int(p.at(1)) - 1) + " " + p.at(0)
}

#let tag(label) = box(inset: (x: 5pt, y: 2.5pt), radius: 2pt, fill: rgb("#eef1f5"),
  text(size: 7pt, fill: muted, weight: "semibold", tracking: 0.08em, upper(label)))

// Page frame: typography, margins, footer with company registry/VAT and page numbers.
#let letterhead(data, body) = {
  let co = nz(get(data, "company"), default: (:))
  set text(size: 9pt, fill: ink, font: "Libertinus Serif")
  set page(paper: "a4", margin: (x: 18mm, top: 16mm, bottom: 26mm), footer: context {
    set text(size: 7.5pt, fill: muted)
    line(length: 100%, stroke: hairline)
    v(4pt)
    grid(columns: (1fr, auto), column-gutter: 8pt,
      {
        let bits = (co.at("name", default: none),)
        if co.at("registry", default: none) != none { bits.push("Company registry " + co.registry) }
        if co.at("vat", default: none) != none { bits.push(co.at("vat_label", default: "VAT") + " " + co.vat) }
        bits.filter(b => b != none).join(" · ")
      },
      [Page #counter(page).display("1 of 1", both: true)])
  })
  body
}

// Company wordmark + address on the left, document label + number on the right.
#let doc-header(data) = {
  let co = nz(get(data, "company"), default: (:))
  let doc = nz(get(data, "doc"), default: (:))
  grid(columns: (1fr, auto), column-gutter: 10mm,
    {
      text(size: 16pt, weight: "bold", co.at("name", default: ""))
      v(4pt)
      set text(size: 8pt, fill: muted)
      for l in nz(co.at("address", default: none)).split("\n").filter(l => l.trim() != "") { l; linebreak() }
      let contact = (co.at("email", default: none), co.at("phone", default: none)).filter(x => x != none)
      if contact.len() > 0 { contact.join(" · "); linebreak() }
      if co.at("vat", default: none) != none { co.at("vat_label", default: "VAT") + " " + co.vat }
    },
    align(right, {
      text(size: 16pt, weight: "bold", doc.at("label", default: ""))
      linebreak()
      v(1pt)
      text(size: 11pt, fill: muted, doc.at("name", default: ""))
      if doc.at("state", default: "") in ("draft", "sent", "cancelled") { v(4pt); tag(doc.state) }
    }))
  v(8pt)
  line(length: 100%, stroke: 1pt + ink)
}

// A row of small labelled facts (dates, references); empty ones are skipped.
#let meta-row(..pairs) = {
  let items = pairs.pos().filter(p => p.at(1) != none and p.at(1) != "")
  if items.len() == 0 { return }
  v(10pt)
  grid(columns: (auto,) * items.len() + (1fr,), column-gutter: 10mm,
    ..items.map(p => {
      text(size: 7.5pt, fill: muted, tracking: 0.08em, upper(p.at(0)))
      v(3pt)
      text(size: 9pt, p.at(1))
    }), [])
}

// An address block: the first line (the name) bold, then the formatted address and VAT.
#let party-block(title, party) = {
  if party == none { return }
  let lines = nz(party.at("address", default: none), default: party.at("name", default: "")).split("\n").filter(l => l.trim() != "")
  block({
    text(size: 7.5pt, fill: muted, tracking: 0.08em, upper(title))
    v(4pt)
    if lines.len() > 0 { text(weight: "semibold", lines.at(0)); linebreak() }
    for l in lines.slice(calc.min(1, lines.len())) { l; linebreak() }
    if party.at("vat", default: none) != none { text(size: 8pt, fill: muted, "VAT " + party.vat) }
  })
}

#let addresses(..blocks) = {
  let items = blocks.pos().filter(b => b != none)
  if items.len() == 0 { return }
  v(12pt)
  grid(columns: (1fr,) * items.len(), column-gutter: 10mm, ..items)
}

#let _header-cell(it) = text(size: 7.5pt, fill: muted, weight: "semibold", tracking: 0.05em, upper(it))

// The priced lines table: description, qty, unit price, (discount), VAT, amount excl. tax.
#let lines-table(data) = {
  let cur = nz(get(data, "currency"), default: (:))
  let lines = nz(get(data, "lines"), default: ())
  let has-disc = lines.any(l => float(nz(l.at("discount", default: none), default: 0)) != 0.0)
  let ncols = if has-disc { 6 } else { 5 }
  let header = ([Description], align(right)[Qty], align(right)[Unit price])
  if has-disc { header.push(align(right)[Disc.]) }
  header += ([VAT], align(right)[Amount])
  let rows = ()
  for l in lines {
    let kind = l.at("kind", default: "product")
    if kind == "section" {
      rows.push(table.cell(colspan: ncols, pad(top: 3pt, text(weight: "semibold", nz(l.at("name", default: ""))))))
    } else if kind == "note" {
      rows.push(table.cell(colspan: ncols, text(size: 8pt, fill: muted, style: "italic", nz(l.at("name", default: "")))))
    } else {
      let unit = nz(l.at("unit", default: none))
      rows.push({
        nz(l.at("name", default: ""))
        if l.at("optional", default: false) { text(size: 8pt, fill: muted, " (optional)") }
      })
      rows.push(align(right, { qty(l.at("quantity", default: none)); if unit != "" { text(size: 8pt, fill: muted, " " + unit) } }))
      rows.push(align(right, money(l.at("unit_price", default: none), cur)))
      if has-disc {
        let disc = float(nz(l.at("discount", default: none), default: 0))
        rows.push(align(right, if disc != 0.0 { qty(disc) + "%" }))
      }
      rows.push(text(size: 8pt, nz(l.at("taxes", default: none))))
      rows.push(align(right, money(l.at("subtotal", default: none), cur)))
    }
  }
  v(14pt)
  show table.cell.where(y: 0): _header-cell
  table(
    columns: (1fr,) + ((auto,) * (ncols - 1)),
    stroke: (x, y) => (bottom: if y == 0 { hairline } else { rowline }),
    inset: (x: 6pt, y: 6pt),
    table.header(..header),
    ..rows)
}

// Tax summary by rate (left) and the totals (right); invoices add paid / amount due.
#let totals-block(data, payment: false) = {
  let cur = nz(get(data, "currency"), default: (:))
  let t = nz(get(data, "totals"), default: (:))
  let taxes = nz(get(data, "taxes"), default: ())
  let trow(label, amount, strong: false) = {
    grid(columns: (1fr, auto), column-gutter: 6pt, inset: (y: 3.5pt),
      text(size: if strong { 10pt } else { 9pt }, weight: if strong { "bold" } else { "regular" },
           fill: if strong { ink } else { muted }, label),
      align(right, text(size: if strong { 10pt } else { 9pt }, weight: if strong { "bold" } else { "regular" }, amount)))
  }
  v(10pt)
  grid(columns: (1fr, 62mm), column-gutter: 14mm,
    {
      if taxes.len() > 0 {
        show table.cell.where(y: 0): _header-cell
        table(
          columns: (auto, auto, auto),
          stroke: (x, y) => (bottom: if y == 0 { hairline } else { rowline }),
          inset: (x: 6pt, y: 4.5pt),
          table.header([VAT], align(right)[Base], align(right)[Amount]),
          ..taxes.map(x => (
            text(size: 8.5pt, nz(x.at("label", default: ""))),
            align(right, text(size: 8.5pt, money(x.at("base", default: none), cur))),
            align(right, text(size: 8.5pt, money(x.at("amount", default: none), cur))),
          )).flatten())
      }
    },
    {
      trow("Subtotal", money(t.at("untaxed", default: none), cur))
      trow("Taxes", money(t.at("tax", default: none), cur))
      line(length: 100%, stroke: hairline)
      trow("Total", money(t.at("total", default: none), cur), strong: true)
      if payment and t.at("paid", default: 0) != 0 {
        trow("Already paid", money(-t.at("paid"), cur))
        line(length: 100%, stroke: hairline)
        trow("Amount due", money(t.at("residual", default: none), cur), strong: true)
      }
    })
}

// Payment terms / reference / note paragraphs at the bottom of a document.
#let note-block(title, body) = {
  if body == none or body == "" { return }
  v(10pt)
  text(size: 7.5pt, fill: muted, tracking: 0.08em, upper(title))
  v(3pt)
  text(size: 8.5pt, body)
  linebreak()
}
