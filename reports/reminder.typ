// Payment reminder letter of one customer (accounting.dunning): the overdue invoices, the level reached,
// open reminder fees and the account to pay to. Data from accounting.dunning_letter_data (sql/23_collections_payments_einvoicing.sql).
#import "_common.typ": *

#show: letterhead.with(data)
#doc-header(data)
#meta-row(
  ("Date", fdate(get(data, "dates", "document"))),
  ("Level", get(data, "doc", "level")),
)
#addresses(party-block("To", get(data, "party")))

#v(14pt)
#text(size: 9.5pt)[
  According to our records the invoices below are past their due date and still open.
  If you have paid them in the meantime, please disregard this letter.
]

#{
  let cur = nz(get(data, "currency"), default: (:))
  let invoices = nz(get(data, "invoices"), default: ())
  let rows = ()
  for i in invoices {
    let icur = nz(i.at("currency", default: none), default: cur)
    rows.push(nz(i.at("name", default: "")))
    rows.push(fdate(i.at("date", default: none)))
    rows.push(fdate(i.at("due", default: none)))
    rows.push(align(right, str(nz(i.at("days_overdue", default: none), default: ""))))
    rows.push(align(right, money(i.at("total", default: none), icur)))
    rows.push(align(right, money(i.at("residual", default: none), icur)))
  }
  v(12pt)
  show table.cell.where(y: 0): it => text(size: 7.5pt, fill: muted, weight: "semibold", tracking: 0.05em, upper(it))
  table(
    columns: (1fr, auto, auto, auto, auto, auto),
    stroke: (x, y) => (bottom: if y == 0 { hairline } else { rowline }),
    inset: (x: 6pt, y: 6pt),
    table.header([Invoice], [Date], [Due date], align(right)[Days late], align(right)[Total], align(right)[Open]),
    ..rows)

  let t = nz(get(data, "totals"), default: (:))
  v(10pt)
  align(right, box(width: 70mm, {
    grid(columns: (1fr, auto), column-gutter: 10pt, inset: (y: 3.5pt),
      text(fill: muted, "Overdue"), align(right, money(t.at("overdue", default: none), cur)),
      ..(if float(nz(t.at("fees", default: none), default: 0)) != 0.0 {
        (text(fill: muted, "Reminder fees"), align(right, money(t.at("fees"), cur)))
      } else { () }))
    line(length: 100%, stroke: hairline)
    grid(columns: (1fr, auto), column-gutter: 10pt, inset: (y: 3.5pt),
      text(size: 10pt, weight: "bold", "To pay"),
      align(right, text(size: 10pt, weight: "bold",
        money(float(nz(t.at("overdue", default: none), default: 0)) + float(nz(t.at("fees", default: none), default: 0)), cur))))
  }))
}

#note-block("Please pay to", get(data, "payment", "iban"))
