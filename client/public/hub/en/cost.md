# What SORlean costs

SORlean itself is free. There are no seats, no subscription and no licence fee, now or later, and the software does not get more expensive when your team grows. What you pay for is the work: implementation, iterations and maintenance, scoped to your business rather than priced by headcount.

## Free software, paid work

Every business system has four kinds of cost: the software, the implementation, the ongoing support and the time your own people put in. Per-seat products hide much of the first in the third: the subscription is also the support. With SORlean the first is zero and the other three are visible and yours to size.

- **Implementation.** Setting up your company, your charts and taxes, your products and customers, the screens your people need, the integrations with your bank, your shop or your suppliers. The scope is decided together and priced as a project.
- **Iterations.** What the business learns it needs once it runs: a new approval rule, a report, a customer-specific price, a connection to a new partner. Small, frequent and priced as they come.
- **Maintenance.** Keeping the system up to date, backed up and answered for, on hosting you own: Railway's Pro plan at $20 a month is enough for an internal application, and Cloudflare R2 stores your files free up to 10 GB. A monthly plan, not a per-person fee.

For a simple build, that total rivals the yearly cost of an off-the-shelf subscription even for a small team. Unlike the subscription, it buys a system shaped to your business that you own.

## The implementer's commitment

ADSYME, the implementer behind SORlean, prices its work against one benchmark: the yearly cost of implementation, iterations and maintenance never exceeds the fully loaded annual cost of a junior employee, while the support you get is senior-level. ADSYME bills in pounds sterling, on standard terms: a £5,000 kickoff with a first version released in two weeks; then, from the second month, £2,000 a month for 24 months, which spreads the cost of the kickoff iterations and the further iterations along the way and includes maintenance on your own infrastructure; then, from year three and with no lock-in, an optional continued plan for iterations and maintenance at £1,000 a month (£12,000 a year). The system is the colleague who never leaves: over time it works like a digital employee that helps both your people and your AI agents do their work, and it scales with the business without new seats.

## A worked example

Twenty-five people, two years, in pounds. The per-seat column uses a mid-market subscription and an implementation at the low end of the published range, which is also what integrators in the Odoo ecosystem typically quote for the integration phase of a company this size; the SORlean column uses ADSYME's standard terms. Change any number below and the totals follow.

:::cost
- currency | £
- seats | 25 | People who need access
- alt_per_seat | 50 | Subscription per person per month
- alt_setup | 50000 | Implementation of the alternative
- alt_support | 3000 | Its yearly support plan
- kickoff | 5000 | Kickoff, first version in two weeks
- monthly | 2000 | Monthly plan: iterations and maintenance
- months | 24 | Months on the plan
- after | 1000 | Optional continued plan per month, after the term (no lock-in)
- hosting | 20 | Hosting per month, on your own account
- start | 2 | Month the plan starts (the kickoff is month 1)
- years | 2 | Years
- ceiling | 45000 | Fully loaded junior employee per year
- caption | The same company, two ways, over two years
- legend_alt | A per-seat subscription
- legend_sor | SORlean: free software, paid work
- legend_horizon | Horizon and benchmark
- h_alt | Per-seat subscription
- h_sor | SORlean
- l_software | Software
- l_setup | Implementation
- l_care | Support, iterations and maintenance
- l_hosting | Hosting
- l_included | included in the subscription
- l_year_one | The first year
- l_total | Total over the period
- l_alt_total | Subscription route, total
- l_sor_total | SORlean route, total
- l_alt_year | Subscription route, per year
- l_sor_year | SORlean route, per year
- l_sor_peak | SORlean route, highest year
- l_ceiling_check | SORlean's highest year stays under the junior-employee ceiling
- yes | yes
- no | no
- note | Market ranges: 50 to 150 € per user per month and 15,000 to 50,000 € of implementation for a 10-person SME (ADEBO, Belgium, November 2026); 10,000 to 75,000 USD a year of software and 15,000 to 150,000 USD of implementation for 1 to 50 users (ERP Research, 2026). Sources checked in December 2026. The SORlean figures are ADSYME's standard terms; a larger scope changes the kickoff, not the plan.
:::

Four things the table does not show. The subscription route's software line grows with every person you hire; the SORlean route's stays at zero. The SORlean route's most expensive year is the first, and it stays under the ceiling. From year three, the continued plan at £1,000 a month (£12,000 a year) is optional, with no lock-in: the system is yours either way. And the SORlean route's spend buys changes to a system you own, so an iteration paid for in year two is still yours in year ten.

## What is not in the number

Your own people's time, which every route costs. An accountant's review of the localisation pack before you keep statutory books on it. Outside services you choose to connect, such as an [e-invoicing access point](/guides/peppol-e-invoicing-belgium) or a payment provider, which bill you directly. And, on either route, the cost of a bad scope: the single most common way a system project overruns is deciding what it must do after the work has started, which is why the implementation is scoped before it is priced.

:::faq
### Why is the software free?
Because the value is in the system of record and the work that shapes it to a business, not in renting the code. SORlean is open source under the MIT licence so that any company and any implementer can build on it, and so that the companies that run on it are never locked to one vendor.

### Can we run it without an implementer?
Yes, if you have a technical person: the installation takes a few minutes and the documentation is written for both people and AI coding agents. Most companies of 20 to 50 people prefer a partner for the scope, the accounting setup and the first screens, then keep a small yearly budget for iterations.

### What does hosting cost?
About $20 a month: Railway's Pro plan runs the application and a managed PostgreSQL with backups, which is enough for an internal application, and Cloudflare R2 stores your files free up to 10 GB. The deployment is one file; it runs on an account you own, and the monthly plan covers keeping it current.

### How do you keep the yearly cost under the ceiling?
By scoping: the implementation is decided before it is priced, iterations are small and agreed one at a time, and the schema makes most changes a matter of a table, a rule and a test rather than a project. When a request would push the year past the ceiling, you are told before, not after.
:::
