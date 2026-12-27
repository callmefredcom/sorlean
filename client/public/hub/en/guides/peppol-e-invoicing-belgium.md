# Peppol e-invoicing in Belgium: what a small company must do

Since 1 January 2026, a Belgian company that sends an invoice to another Belgian company must send it as a structured electronic invoice over the Peppol network. A PDF by e-mail no longer counts. This guide says what the obligation is and whom it covers, what an access point is and why you need one, what the tax deduction for the cost looks like, what SORlean produces today and what it does not, and the questions to ask any software vendor before you rely on them for it.

## The obligation

The Belgian federal government's e-invoicing site puts it in one sentence: since 1 January 2026, all Belgian enterprises liable to VAT have to use structured electronic invoices in their transactions with each other. The invoices travel directly between the two companies' software systems. Sending a PDF by e-mail or through a platform is not enough.

Four points follow from the official guidance.

- **If you have a Belgian VAT number, it applies to you.** Size does not matter; a one-person company and a fifty-person company are under the same rule.
- **It covers invoices between Belgian VAT-registered businesses.** Invoices to private individuals are not covered. Invoices to public bodies have been electronic since earlier, under separate rules.
- **Receiving counts as much as sending.** A company that only sells to consumers must still be able to receive structured invoices from its suppliers, and must have adapted its systems for that.
- **The format is structured, under the European standard.** The default on the Belgian network is Peppol BIS Billing 3.0, which implements the European standard EN 16931. A structured invoice is a file a machine reads, with the seller, the buyer, the lines, the taxes and the totals in defined fields, not a picture of an invoice.

Advisers also point to penalties for non-compliance, with fixed fines that rise on repeated infractions; the official site and your accountant are the places to confirm the current figures. The practical risk for most small companies is simpler: a customer whose system expects a structured invoice will not process a PDF, and the payment waits.

## What an access point is

Peppol is a network, not a product. Nobody sends an invoice "to Peppol"; it travels from the sender's software, through the sender's access point, to the receiver's access point, into the receiver's software. The official guidance compares it to a telecommunications network: your software connects to it securely, and so does your customer's.

An **access point** is the certified service provider that connects you. It registers your Peppol address on the network (in Belgium, usually derived from your enterprise number), validates each document against the official rules before it leaves, delivers it, tracks whether it arrived, and receives documents addressed to you. Companies do not join the network themselves; they connect through a provider.

Access points are a market. Some are built into accounting products; others are independent services with a public price per document or per month, often free for low volumes. The Belgian site keeps a list of compliant software, and OpenPeppol lists certified providers. Which one you use is your choice, and it does not have to be the one your software vendor prefers.

## The 120 per cent deduction, until the end of 2027

To offset the cost of adapting, the government introduced two measures for SMEs and the self-employed. The one most companies of 20 to 50 people can use: for the taxable periods 2024 to 2027, small SMEs and the self-employed who use subscription formulas can deduct 120 per cent of the expense for invoicing programmes. ADEBO's guide for Belgian SMEs reads the measure as covering the costs directly linked to implementing e-invoicing, such as the software subscription and the consultancy, until the end of 2027. The second measure raised the investment allowance for digital investments to 20 per cent from 1 January 2025.

Two cautions. The deduction is for the expense itself, and your accountant decides what qualifies for your company and whether you count as a small SME. And the window closes with the 2027 taxable period, so work done in 2026 and 2027 falls inside it and work left to 2028 does not.

## What SORlean produces today

SORlean generates the structured invoice. A posted customer invoice or credit note can be produced in two formats:

- **Peppol BIS Billing 3.0**, the UBL format the Belgian network uses by default.
- **Factur-X**, the Cross Industry Invoice format used in France and Germany, in the European standard profile.

The document carries the seller and buyer with their VAT numbers and Peppol addresses. For a Belgian company the Peppol address is derived from the enterprise number unless you set one explicitly; for other countries it is derived from the VAT number. The lines carry the European VAT categories and exemption codes. The file is stored as an attachment of the invoice and queued as a document waiting to be sent, so there is a record of every invoice produced and its state. A document that cannot be valid, because a party has no country or no Peppol address, or because a line carries several taxes, is refused before it is built, with a message that says what to fix. The [collections and e-invoicing page](/docs/accounting-collections) describes all of this, including how to call it.

## What SORlean does not do

**Transmission.** SORlean does not send the file over the network, track its delivery, or receive your suppliers' invoices. It produces the document and queues it; an access point must pick it up. That is the same boundary as for VAT returns and SEPA payment files, which SORlean exports in the official formats for you to upload.

There are two ways to close the gap. The first is to download the file and upload it to an access point's portal, which works for a company with a few invoices a month. The second is to connect the queue to an access point so that every posted invoice goes out by itself and every incoming supplier invoice becomes a draft bill. The [Peppol extension prompt](/docs/ext-peppol) describes exactly that: a connector to a certified access point with validated sending, delivery status, supplier invoices received into draft bills, a refusal of duplicate bills whatever channel they came through, and the originals kept unchanged for the legal retention period. It suggests an access point to start with, Belgian, with a free tier for low volumes and public pricing above it, and it is written as a brief your implementer or a coding agent carries out. The access point bills you directly for its service; it is one of the outside costs the [cost page](/cost) lists as not in the number.

**A Factur-X hybrid PDF.** SORlean produces the Factur-X data file; it does not yet embed it into the invoice PDF to make the hybrid file French recipients sometimes expect.

**Other statutory listings.** There is no EC sales list, Belgian annual client listing or Intrastat today. The [limitations page](/docs/limitations) lists these under accounting.

## What to ask a software vendor

Whether you are talking to your current vendor, to a new one or to an implementer, these questions sort out the marketing from the facts.

1. **Which format do you produce?** The answer should name Peppol BIS Billing 3.0 and the European standard. "We send PDFs by e-mail" is not an answer.
2. **Can we receive, not only send?** The obligation runs both ways, and a system that cannot turn an incoming structured invoice into a draft bill leaves your bookkeeper retyping.
3. **Which access point, and can we choose?** Some products bundle one; some let you connect any certified provider. A bundled one is convenient until its pricing changes.
4. **What happens to a rejected invoice?** The network or the receiver may reject a document that fails validation. You need to know who is told and how it is fixed.
5. **Where are the originals kept, and for how long?** The invoice as sent or received is the legal original, and must be kept unchanged for the retention period. Ask where it lives and whether you can take it with you.
6. **What does it cost per document, and what happens at our volume?** Per-document, per-month or bundled into the seat price; each is fine as long as you know which.
7. **Is the data ours?** The question that matters most on the day you change systems; the guide on [who owns your business data](/guides/who-owns-your-data) says what to listen for.

## What this does not cover

This guide is about the Belgian B2B mandate. France has its own timetable for e-invoicing and e-reporting, and other countries are moving at their own pace; a company trading in several countries should ask its accountant about each. Belgium has also announced near-real-time reporting of invoice data to the tax administration from 2028, which an access point connection prepares for but which this guide does not describe. SORlean's localisation covers Belgium, France, the United Kingdom, Luxembourg and the Netherlands, and an accountant should review the localisation pack before the company keeps statutory books on it. Nothing on this page is tax advice.

:::faq
### We only sell to consumers. Do we have to do anything?
Yes, on the receiving side. Your suppliers are obliged to send you structured invoices, so you need a Peppol address and software or a service that can receive them. The sending obligation does not apply to invoices to private individuals.

### Can we just keep e-mailing PDFs for a while?
Between Belgian VAT-registered companies, no: the obligation has applied since 1 January 2026, and a customer's system may refuse a PDF. Many companies do both for a transition, sending the structured invoice over the network and a PDF by e-mail as a courtesy copy. The structured one is the invoice.

### Does SORlean meet the obligation on its own?
It produces the compliant document and keeps a record of it, which is half of the obligation. The other half, sending and receiving over the network, needs an access point, either by uploading the file to one or by connecting the queue with the extension. Your implementer sets this up as part of the scope, and the access point's fee is separate.

### Is the 120 per cent deduction worth planning around?
For a company spending a few thousand euros on e-invoicing software and consultancy, it reduces the net cost noticeably, and it ends with the 2027 taxable period. Ask your accountant to confirm what qualifies for you; the rules are theirs to read, not a software vendor's.

### Which accounting software supports Peppol in Belgium?
Most Belgian accounting and invoicing packages now send and receive Peppol invoices, through a built-in access point or a partner's. The government site einvoice.belgium.be keeps a list of compliant software solutions. Test any candidate against the seven questions above, starting with whether it receives as well as sends. SORlean produces Peppol BIS Billing 3.0 invoices and credit notes and connects to the access point you choose.

### Can I send Peppol invoices for free?
Sometimes. Several certified access points are free at low volumes, and some accounting packages include sending in their subscription. Hermes, the free government platform some small companies relied on, closed at the end of 2025, and the government offers no free tool for invoices between companies. For invoices to public authorities, the Mercurius portal lets you key an invoice in by hand.

### How do credit notes work on Peppol?
In Peppol BIS Billing 3.0 a credit note is its own document type, not a negative invoice, and it travels over the network the same way, usually referring to the invoice it corrects. The obligation covers credit notes just as it covers invoices. SORlean turns a posted credit note into the same structured file as an invoice.

### What is Mercurius, and how does it relate to Peppol?
Mercurius is the electronic mail room of the Belgian public authorities: the platform through which they receive invoices. It is connected to Peppol, so an invoice sent over Peppol through any access point reaches the public body it is addressed to. Its web portal also lets a supplier key in an invoice or credit note by hand while its software cannot produce one yet.

### We run a shop with a till system. What do we have to do?
Sales to consumers at the till are outside the obligation. When a business customer asks for an invoice, that invoice must be a structured Peppol invoice, so either the till software or the accounting package behind it issues one, or you make the invoice in your invoicing software rather than at the till. Like every company, the shop must also be able to receive its suppliers' Peppol invoices.

### What is a Peppol platform?
Usually an access point, or software with one built in. Peppol itself is a network with shared rules, not a platform you log into; you join it through a certified service provider, as the section on access points describes.
:::

## Sources

- FPS Finance / einvoice.belgium.be, "Structured electronic invoices between companies are compulsory since 2026", https://einvoice.belgium.be/en/article/structured-electronic-invoices-between-companies-are-compulsory-2026, checked December 2026
- ADEBO, "ERP PME : le guide complet pour choisir le bon logiciel en Belgique" (November 2026), https://www.adebo.be/blog/les-conseils-adebo-1/erp-pme-le-guide-complet-pour-choisir-le-bon-logiciel-en-belgique-10, checked December 2026
- OpenPeppol, "Peppol certified service providers", https://peppol.org/members/peppol-certified-service-providers/, checked December 2026
- FPS BOSA / einvoice.belgium.be, "Mercurius: the electronic mail room for our public entities", https://einvoice.belgium.be/en/article/mercurius-electronic-mail-room-our-public-entities, checked December 2026
