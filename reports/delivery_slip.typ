// Delivery slip (inventory.transfer): descriptions and quantities only — never prices.
#import "_common.typ": *

#show: letterhead.with(data)
#doc-header(data)
#meta-row(
  ("Scheduled", fdate(get(data, "dates", "scheduled"))),
  ("Delivered", fdate(get(data, "dates", "done"))),
  ("Origin", get(data, "doc", "origin")),
  ("Tracking", get(data, "doc", "tracking")),
  ("Carrier", get(data, "doc", "carrier")),
)
#addresses(
  party-block("Deliver to", get(data, "party")),
)
#v(14pt)
#{
  let lines = nz(get(data, "lines"), default: ())
  show table.cell.where(y: 0): _header-cell
  table(
    columns: (auto, 1fr, auto, auto),
    stroke: (x, y) => (bottom: if y == 0 { hairline } else { rowline }),
    inset: (x: 6pt, y: 6pt),
    table.header([SKU], [Description], align(right)[Ordered], align(right)[Delivered]),
    ..lines.map(l => {
      let unit = nz(l.at("unit", default: none))
      let q(v) = align(right, { qty(v); if unit != "" { text(size: 8pt, fill: muted, " " + unit) } })
      (text(size: 8pt, fill: muted, nz(l.at("sku", default: none))), nz(l.at("name", default: "")),
       q(l.at("demand", default: none)), q(l.at("done", default: none)))
    }).flatten())
}
#note-block("Notes", get(data, "doc", "note"))
