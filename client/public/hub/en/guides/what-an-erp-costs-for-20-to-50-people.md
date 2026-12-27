# What a business system costs for 20 to 50 people

The price of a business system is hard to find out, because the number on the vendor's page is one of four. This guide names the four cost posts, gives the market ranges for a company of 20 to 50 people with their sources, explains how SORlean's costs are structured and why they differ, and works through a two-year example for 25 people that you can then change with your own figures.

## The four cost posts

Every business system is paid for in four places. A quotation that shows one of them is not a quotation.

1. **Software.** The licence or the subscription. Most products for this market charge per person per month, so this line grows with every hire and never stops.
2. **Implementation.** Setting up your company, your chart of accounts and taxes, loading your products and customers, shaping the screens, connecting the bank and the shop, training the people. Paid once, mostly in the first months.
3. **Ongoing support and changes.** Someone to call when something is wrong, upgrades, and the changes the business learns it needs once it is running. Either a yearly plan or an hourly rate, and often hidden inside the subscription.
4. **Your own people's time.** Deciding, cleaning data, testing, learning. Every route costs this, and no vendor includes it.

The honest comparison is the five-year total of the first three, because that is the horizon over which a company lives with its choice.

## The market ranges

Three recent sources give ranges for companies of this size. They differ in geography and method but tell the same story.

**ERP Research**, which tracks pricing across more than twenty-five systems, puts a small business of 1 to 50 users at 10,000 to 75,000 US dollars a year of software, 15,000 to 150,000 dollars of implementation, and a five-year total of 75,000 to 500,000 dollars (2026).

**ADEBO**, an implementer writing for SMEs in Belgium in November 2026, gives 50 to 150 euros per user per month in licences and 15,000 to 50,000 euros of implementation for a company of 10 employees, with a five-year total of 80,000 to 180,000 euros. For 25 employees the same source gives 80 to 200 euros per user per month, 50,000 to 150,000 euros of implementation and a five-year total of 250,000 to 600,000 euros.

**erp-pilot.com**, comparing list prices in 2026, puts Odoo Enterprise at 25 to 45 dollars per user per month, Dynamics 365 Business Central at 80 to 110, and SAP Business One at 110 to 219, and notes that the range inside one product is often wider than the gap between two.

Read together: for 25 people, the software line alone runs from about 7,500 euros a year at the cheapest end to 60,000 euros a year at the upper end, before implementation. The implementation for a company of that size is rarely under 15,000 euros and often several times that. The five-year total, for a reasonably simple business, lands somewhere between 100,000 and 300,000 euros. These figures are for commercial products and are quoted here to set expectations, not to judge any product; each has companies for which it is the right choice.

## How SORlean's costs are structured

SORlean's software is free. It is open source under the MIT licence, with no seats, no subscription and no licence fee, now or when the team grows. That removes the first cost post entirely. The other three remain and are visible.

**Implementation.** Scoped before it is priced: your company, your charts and taxes, your products and customers, the screens your people need, the integrations. A project with a price, not an hourly meter.

**Iterations.** What the business learns it needs once it runs: a new approval rule, a report, a customer-specific price, a connection to a partner. Small, frequent, agreed one at a time.

**Maintenance.** Hosting (a managed PostgreSQL database and a small server cost tens of euros a month), upgrades, backups and someone to call. A yearly budget rather than a per-person fee.

**The ceiling.** ADSYME, the implementer behind SORlean, commits that the yearly cost of implementation, iterations and maintenance never exceeds the fully loaded annual cost of a junior employee, while the support is senior-level. When a request would push the year past the ceiling, you are told before the work, not after.

Why can a simple build rival a subscription even for a small team? Because the subscription is also paying for the vendor's software, sales and margin, spread over every customer, and because it grows with headcount. A scoped implementation on free software pays only for the work that is specific to you, and the rules and screens built in year two are still yours in year ten. The [why page](/why) explains what you start with, so that the implementation builds only what is yours.

## A two-year example for 25 people

The figures below are the ones the [cost page](/cost) uses in its comparator, in pounds, which is what ADSYME bills in. The subscription route takes a mid-market product at £50 per person per month, within the ranges above, an implementation of £50,000, the low end of the published range for 25 people and what integrators in the Odoo ecosystem typically quote for the integration phase, and a support plan of £3,000 a year. The SORlean route takes ADSYME's standard terms: a £5,000 kickoff with a first version in two weeks, then from the second month £2,000 a month for 24 months of iterations and maintenance, plus about £20 a month of hosting on the company's own account. Twenty-three of those months fall in the two years; the last one is month 25. From year three, a continued plan at £1,000 a month (£12,000 a year) is optional, with no lock-in.

:::bars The same company, two ways, over two years
- Subscription route: software | £ 30,000 | 25 people at £50 a month, 24 months
- Subscription route: implementation | £ 50,000 | low end of the published range
- Subscription route: support | £ 6,000 | £3,000 a year
- Subscription route: total | £ 86,000
- SORlean route: software | £ 0 | free, MIT licence, no seats
- SORlean route: kickoff | £ 5,000 | first version released in two weeks
- SORlean route: iterations and maintenance | £ 46,000 | £2,000 a month from month 2, 23 months in the period
- SORlean route: hosting | £ 480 | about £20 a month on your own account
- SORlean route: total | £ 51,480
:::

Three things the chart does not show. The subscription route's software line grows with every person hired; the SORlean route's stays at zero. The SORlean route's £46,000 buys two years of changes to a system the company owns, where the subscription route's support plan buys the right to ask. And the SORlean route's most expensive year is the first, at £27,240, well under the £45,000 the comparator uses as a junior employee's fully loaded cost; the second year is £24,240, and from year three the optional continued plan is £12,000 a year, with no lock-in. The [cost page](/cost) lets you change any of these numbers and see the totals follow.

## What is not in the number

Your own people's time, on either route. An accountant's review of the localisation pack before the company keeps statutory books on it. Outside services you choose to connect, such as a [Peppol access point for e-invoicing](/guides/peppol-e-invoicing-belgium) or a payment provider for the shop, which bill you directly. And the cost of a bad scope: the most common way a system project overruns is deciding what it must do after the work has started, which is why the implementation is scoped before it is priced.

## What this does not cover

The example is for a simple build. A company with heavy manufacturing, several warehouses and a shop will have a larger scope on either route. SORlean itself does no payroll, exports statutory files rather than transmitting them, and ships localisation for Belgium, France, the United Kingdom, Luxembourg and the Netherlands; a country outside those needs a localisation pack built and reviewed, which is work in the scope. It is not a hosted service, so the hosting cost above is yours or your implementer's to run. The full list of limitations is on the [limitations page](/docs/limitations).

:::faq
### Why is the software free if the company is paying anyway?
Because the value is in the system of record and the work that shapes it to a business, not in renting the code. Free software means no seats, so the cost does not grow with hiring, and it means any implementer can take the work over, so the company is never locked to one vendor.

### What does a junior employee cost, fully loaded?
It depends on the country and the role. The comparator uses £45,000 a year as a round figure for London, covering salary, employer contributions and the usual overheads; it is lower in most other places. Put your own figure in: the commitment is to that benchmark, whatever it is for you.

### Can the yearly cost be lower than the example?
Yes. The 15,000 euros a year is an illustrative scope with a steady flow of iterations. A company that wants hosting, backups and upgrades with few changes pays less. The ceiling is a maximum, not a target.

### What if we already pay for an accounting tool?
Many companies keep their accountant's tool for the statutory books at first and run operations in SORlean, then move the books later. The example assumes the books move too; if they do not, both routes get cheaper by that tool's cost, and the comparison between them barely changes.
:::

## Sources

- ERP Research, "ERP Pricing 2026: Real Costs from $10K to $10M+ Across 25+ Systems", https://www.erpresearch.com/pricing, checked December 2026
- ADEBO, "ERP PME : le guide complet pour choisir le bon logiciel en Belgique" (November 2026), https://www.adebo.be/blog/les-conseils-adebo-1/erp-pme-le-guide-complet-pour-choisir-le-bon-logiciel-en-belgique-10, checked December 2026
- erp-pilot.com, "Top 15 Best ERP Software 2026: Ranking", https://www.erp-pilot.com/erp/best-erp-software, checked December 2026
