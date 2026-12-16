// Quotation (state draft/sent) or order confirmation (sales.sales_order).
#import "_common.typ": *

#show: letterhead.with(data)
#doc-header(data)
#meta-row(
  ("Date", fdate(get(data, "dates", "document"))),
  ("Valid until", fdate(get(data, "dates", "valid_until"))),
  ("Your reference", get(data, "doc", "client_ref")),
  ("Origin", get(data, "doc", "origin")),
)
#addresses(
  party-block("Invoice to", get(data, "party")),
  party-block("Ship to", get(data, "shipping")),
)
#lines-table(data)
#totals-block(data)
#note-block("Payment terms", get(data, "payment", "term"))
#note-block("Notes", get(data, "doc", "note"))
