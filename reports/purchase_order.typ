// Request for quotation (state draft/sent) or purchase order (purchasing.purchase_order).
#import "_common.typ": *

#show: letterhead.with(data)
#doc-header(data)
#meta-row(
  ("Order date", fdate(get(data, "dates", "document"))),
  ("Expected", fdate(get(data, "dates", "planned"))),
  ("Vendor reference", get(data, "doc", "supplier_ref")),
  ("Origin", get(data, "doc", "origin")),
)
#let co = nz(get(data, "company"), default: (:))
#addresses(
  party-block("Vendor", get(data, "party")),
  party-block("Deliver to", (address: co.at("name", default: "") + "\n" + nz(co.at("address", default: none)))),
)
#lines-table(data)
#totals-block(data)
#note-block("Payment terms", get(data, "payment", "term"))
#note-block("Notes", get(data, "doc", "note"))
