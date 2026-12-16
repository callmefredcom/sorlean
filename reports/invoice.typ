// Customer invoice / credit note / vendor bill (accounting.journal_entry, types customer_invoice,
// customer_credit_note, vendor_bill, vendor_credit_note). The label and party title come from the data.
#import "_common.typ": *

#show: letterhead.with(data)
#doc-header(data)
#meta-row(
  ("Date", fdate(get(data, "dates", "document"))),
  ("Due date", fdate(get(data, "dates", "due"))),
  ("Reference", get(data, "doc", "ref")),
  ("Origin", get(data, "doc", "origin")),
)
#addresses(
  party-block(nz(get(data, "doc", "party_label"), default: "Bill to"), get(data, "party")),
  party-block("Ship to", get(data, "shipping")),
)
#lines-table(data)
#totals-block(data, payment: true)
#if get(data, "totals", "payment_status") == "paid" { v(6pt); tag("paid in full") }
#note-block("Payment terms", get(data, "payment", "term"))
#note-block("Payment reference", get(data, "payment", "reference"))
#note-block("Notes", get(data, "doc", "note"))
