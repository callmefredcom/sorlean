# SORlean for consultancies, agencies and engineering firms

A services firm sells time and outcomes, and its trouble is usually that the time, the promises and the invoices live in three different places. This page follows a working day on the live demo, Northwind Trading, whose consulting and installation side runs projects, milestones and timesheets next to its sales: leads and quotations, projects, hours, invoicing from time and milestones, expenses and the books. By the end you will know what runs today, what you would add, where the limits are, including that payroll is out of scope, and what it would cost.

## The business

Picture a firm of twenty to forty people: consultants, engineers or creatives, two or three partners who also sell, an office manager who does the invoicing, and an outside accountant. Revenue comes from a few dozen clients a year, some on fixed-price projects with milestones, some billed by the hour, some on a retainer. The demo company is not a pure consultancy, but its consulting arm does exactly this: a *Hybrid workplace study* for one client, billed as an assignment, an *HQ office fit-out* for another, with milestones and a portal view for the client, and an internal *Showroom refurbishment* that nobody bills.

What hurts is the leakage between the pieces. Hours are logged in one tool, sometimes weeks late, and the invoice is built from a spreadsheet that does not quite match them. A milestone is reached, but the invoice waits until somebody remembers. Expenses sit in a drawer. The pipeline is a shared document that the partners update before the Monday meeting. At year end the accountant asks which projects made money, and nobody can answer without a weekend of work.

## A day on SORlean

The demo has a year of history and nine people to sign in as. Take the day in the order the work happens.

**Morning: the pipeline.** Sign in as Sam Claes, a salesperson, and open [Leads](/app/signin?as=sam&next=/app/r/crm/leads). The board shows a column per stage with the expected and weighted revenue; Sam sees his own leads and the unassigned ones. Sign in as Maria Janssens, the sales manager, and the same board shows the whole team's. A lead is converted into a quotation when it is qualified, and confirming an order linked to it marks the opportunity won, so the pipeline and the order book never disagree. New enquiries from the company's website land here as leads, with the campaign that brought them.

**Writing the proposal.** Open [Quotations & Orders](/app/signin?as=sue&next=/app/r/sales/sales_orders) as Sue, who owns the *Hybrid workplace study*. A quotation for services carries service lines priced from the price list, and a service product can be set to create a project or tasks when the order is confirmed, so the work is ready the moment the client says yes. Quotation templates hold the firm's standard offers. Confirming a quotation locks it: the lines are what the client agreed to, and a change means a cancelled order and a corrected one, with the history kept.

**Midday: the projects and the hours.** Open [Projects](/app/signin?as=sue&next=/app/r/project/projects). The outline view shows project, milestone, task and subtask in one tree, with hours rolled up, and the [Tasks](/app/r/project/tasks) board has a column per stage with *Mine* and *Overdue* chips. Hours are logged on a task, at the employee's hourly cost, and become analytic entries on the project's analytic account, so a project's cost is known as the hours arrive. For a service sold on timesheets, each hour logged raises the delivered quantity of the order line; for a service sold on milestones, reaching a milestone delivers its share of the line. Either way the invoice is created from what was delivered. The demo's three projects are tracked but not billed by the hour, so to see billing from time, set up a company of your own with the [services preset](/app/setup?preset=services) and sell a service on timesheets.

**Afternoon: expenses.** Sign in as Hana Wouters, the HR officer, and open [Expenses](/app/signin?as=hana&next=/app/r/hr/expenses). An employee submits an expense; the manager or the designated approver approves or refuses it, and nobody approves their own. Once approved, accounting posts it as a bill payable to the employee, and the expense is marked paid when that bill is. Northwind runs an *Expense approval* workflow, so the approval appears as a task in the approver's [My work](/app/work). Drop a photo of a receipt on the assistant and it drafts the expense for you, through the same rules.

**End of day: the invoices and the books.** Sign in as Alex Dubois, the accountant, and open [Invoices](/app/signin?as=alex&next=/app/r/accounting/journal_entries). The *Money* view shows what is outstanding, overdue and recently paid, with ageing buckets. An invoice created from an order carries only the service lines; the tax lines, the receivable and the totals are derived, and posting gives it its number. Overdue invoices move through reminder levels with letters and fees on a daily run. On the [Bank](/app/bank) screen, statement lines are matched to invoices with a score and a reason, and the certain ones reconcile themselves. The [Finance](/app/finance) page has the statutory statements, the VAT return box by box and the aged balances. Alex also finds the *Month-end close* workflow's tasks waiting in [My work](/app/signin?as=alex&next=/app/work).

**The client's view.** The *HQ office fit-out* is visible to its client. A portal customer such as Margaret Holt at Globex signs in and sees [her company's orders and invoices](/app/signin?as=globex&next=/app/r/sales/sales_orders), never your hourly costs or your staff's names: those columns are not granted to her role, so no screen and no query can show them.

:::matrix What a services firm needs, and where SORlean stands today
Need | Today | With an addition | Out of scope
Leads, pipeline and conversion to a quotation | yes | no | no
Quotations with templates and service lines | yes | no | no
Projects, milestones, tasks and dependencies | yes | no | no
Timesheets at the employee's hourly cost | yes | no | no
Invoicing from hours or from milestones reached | yes | no | no
Expenses submitted, approved and paid | yes | no | no
Double-entry books, VAT return, reminders, bank reconciliation | yes | no | no
Revenue recognised over the life of a contract | partial | IFRS 15 extension | no
Customer-specific day rates with volume breaks | yes | no | no
Payroll | no | no | yes
Transmitting the VAT return or an e-invoice | no | Peppol extension for e-invoices | the tax portal does the rest
:::

## What runs today

Everything in the day above is in the product and tested from end to end: contacts and companies, leads and a pipeline, quotations and orders, projects with milestones, tasks with dependencies and timesheets, invoicing from time and milestones, expenses from submission to payment, employees, contracts, time off, attendance and recruitment, and the books: double-entry accounting with statutory statements for Belgium, France, the United Kingdom, Luxembourg and the Netherlands, VAT returns in the official layouts, payment reminders, SEPA files, e-invoice files, deferrals for a retainer billed in advance, budgets and bank reconciliation. Workflows wrap any of this with approvals and tasks, and the demo's four (large order approval, expense approval, new-hire onboarding, month-end close) are rows you can read and copy.

Two further things matter in a firm that sells expertise. Private records stay private: Hana sees every employment contract and the salary notes on it; Sam sees only his own, although every note in the system lives in the same table. And the AI assistant answers questions from the books under the asker's own rights, so "which projects made money this quarter?" gets the partner's answer for a partner and a smaller one for a consultant. The full list of domains is in [the business domains](/docs/modules).

## What you would add

A services firm's first iterations tend to be about people, rates and recognition.

- **A new contractor is onboarded in order, with due dates.** Collect the documents, have HR confirm them, give the person access and tell the manager: a workflow with no new table, in [the contractor onboarding recipe](/docs/recipes#build-a-contractor-onboarding-workflow).
- **One client has its own day rates with volume breaks.** Price lists and price rules do this today, without a schema change: [a customer-specific pricing rule](/docs/recipes#add-a-customer-specific-pricing-rule).
- **Consultants need a phone screen that only logs time.** A small application on the timesheet action, signed in with a key that can do nothing else: [create a role-specific application](/docs/recipes#create-a-role-specific-application).
- **Fixed-price contracts must be recognised as the work is done, not when invoiced.** The [IFRS 15 extension](/docs/ext-ifrs15) adds contracts, performance obligations and recognition schedules on top of the books; the [GDPR extension](/docs/ext-gdpr) adds a record of processing and consent for the personal data a firm holds on its clients' staff.

## The limits

For a services firm, these items from the [limitations page](/docs/limitations) matter most. There is no payroll: salaries are run by your social secretariat or payroll provider, and the result is booked in the ledger. The HR overtime rules are simplified and leave carry-over is not executed. VAT returns, SEPA files and e-invoices are produced for you to transmit. Translations of product names are stored but not shown in lists. Localisation exists for five countries, and an accountant should review the pack before you keep statutory books on it. The demo's projects are not billed by the hour, so the invoice-from-time flow is something you try on a company of your own rather than on Northwind. And SORlean is not a hosted service: you or your implementer run it.

## What it would cost

The software is free: no seats, no subscription, no licence, and the price does not move when you hire two more consultants. What you pay for is work. Implementation means your company, chart of accounts and taxes, your services and rates, your clients, the project templates and the screens your consultants and your office manager need, scoped together and priced as a project. Iterations are the rules you discover you need once it runs, such as a new approval or a report, small and priced one at a time. Maintenance is hosting, upgrades, backups and someone to call.

The implementer, ADSYME, commits that the yearly total of implementation, iterations and maintenance never exceeds the fully loaded cost of a junior employee, with senior-level support. The [cost page](/cost) has a worked example for twenty-five people over two years and a comparator you can fill with your own numbers. A thirty-minute conversation at [/contact](/contact) is enough to sketch a first scope.

:::faq
### Can we bill a retainer monthly and still see the project's profitability?
Yes. The retainer is a service line invoiced on the ordered quantity, and the hours logged against the project carry their cost, so the project's revenue and cost sit on the same analytic account. A prepaid amount can be deferred and recognised month by month.

### Do our consultants have to open the full system to log time?
No. Hours are logged on a task from the Tasks board or from My work, and the same action is one call over the API, so a small phone screen or a bot can log time under each consultant's own key. The database applies the same rules whichever way the hours arrive.

### Where does payroll go?
Outside SORlean. Employees, contracts, time off, attendance and expenses are in; the payslip itself is not, and is not planned. Your payroll provider's run is imported per employee, kept private, and posted to the books in totals.

### Can a client see the progress of their project?
Yes, when the project's visibility is set to the portal. The client's contact signs in and sees the project, their quotations, orders and invoices, and nothing of your costs, your rates or your other clients.
:::
