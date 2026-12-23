# Choosing an implementer for your business system

The system matters less than the people who set it up and look after it. A good implementer makes a modest product work for your business; a poor one makes an excellent product a two-year problem. This guide gives you the questions to ask before you choose, the red flags that should end a conversation, why SORlean's approach turns a change of partner into a handover rather than a migration, and what the implementer behind SORlean commits to, stated once.

## Why the implementer is the decision

An owner comparing systems compares features: does it do lots, does it do multi-currency, does it have a portal. Those questions have short answers. The questions with long answers are about the next five years: who will know how the system is set up, who will change it when the business changes, what it will cost, and what happens when the relationship ends. Those are questions about the implementer, and they are rarely asked at the demo.

A company of 20 to 50 people usually has one partner for its business system. That partner knows the scope, the data, the rules and the screens. If they are good, the system grows with the company. If they are not, or if they leave, the company finds out how much of its system lived in their heads.

## What to ask

Ask these in writing and keep the answers. An implementer who answers them plainly is one you can work with.

**Who owns the data and the code?** The data should be yours, in a database you can copy. The code, the configuration, the rules and the screens built for you should be yours too, or at least under a licence that lets you keep running and changing them after the engagement. "You own your data" is the usual answer; ask about the rest.

**What happens if we part?** What do you hand over, in what form, in how long, and what does the transition cost? Could another implementer take over from the handover alone, without your help? A good answer is specific and slightly uncomfortable for the implementer.

**Fixed scope or hourly?** Both are legitimate, for different work. Implementation should be a scope with a price: you know what you are getting and what it costs. Iterations are usually small and hourly or priced as they come. Be wary of a large hourly estimate for the implementation; it means the scope has not been decided.

**How are iterations priced?** The business will learn what it needs once the system runs. Ask how a new approval rule, a report or a customer-specific price is quoted, how long it takes, and whether there is a yearly budget or a ceiling.

**Who is the senior on the account, and how much of the work do they do?** You will be sold by a senior and often served by a junior. That is normal and acceptable if the senior reviews the work and is reachable when it matters. Ask who, by name, and what their involvement is after the sale.

**How do you test?** A business system is tested by proving that the rules hold: that an order above the credit limit is refused, that a posted invoice cannot be edited, that a salesperson sees only their own orders. Ask what tests exist, whether they run before every change, and whether you can see a run.

**How do you document?** Where is it written down how your company is set up, what the rules are and why? Documentation that lives in the system, next to the thing it describes, survives a change of partner. Documentation in a consultant's notes does not.

**How do you work with AI?** Both as a tool for building and as users of the system. An implementer who uses coding agents should be able to say what rules the agents are given and how their work is reviewed. One who sets up AI agents for you should be able to say what the agents may and may not do, and how that is enforced.

## Red flags

Some answers should end the conversation, or at least change its tone.

- **The scope will be decided "as we go".** The single most common way a system project overruns is deciding what it must do after the work has started. An implementer who will not scope before pricing is passing the risk to you.
- **The rules live in one person's head.** If the answer to "how is the credit limit enforced?" is a person's name, the system depends on that person staying.
- **"You will never need to leave."** Perhaps, but the question was what happens if you do. An implementer who cannot describe the exit is describing lock-in.
- **Nothing is tested, or testing is "the users trying it".** Users find what they look for. Tests find what the rules say.
- **Every change is a project.** A new field or a report that needs a quotation, a meeting and three weeks is a system that will not keep up with the business.
- **The implementer is also the only host.** Hosting on the implementer's own servers, in their name, means that parting ways involves moving the data as well as the knowledge. The hosting account should be yours.
- **Features are promised that the demo does not show.** Ask to see it. A system that exists is shown; one that does not is described.

## Why a change of partner is a handover on SORlean

The questions above are hard for most implementers because of how most systems are built: the rules live in the application's code or in a configuration only the vendor's tools can read, and the knowledge of why things are the way they are lives with the consultant. SORlean's design answers several of the questions by construction, and that is worth explaining, because it changes what you are relying on the implementer for.

**The rules are readable SQL in a database you own.** Every rule the business enforces, who may confirm what, what happens when an order is confirmed, what a customer may see, is a function or a constraint in the database, written in plain SQL with a comment on every table and column saying what it is for. A new implementer opens the schema and reads what the business enforces. The [schema reference](/docs/schema) shows the same from a browser, generated from the live database so that it is never out of date.

**The documentation ships with the software.** The help docs, the decision guide, the limitations, the implementation recipes and the [extension prompts](/prompts) are part of the repository, so whoever takes over gets them with the code. What your implementer built for you sits in the same place, in the same style, because the project's conventions require it.

**The instructions for coding agents ship too.** The repository carries its own brief for AI coding tools: where things live, what is generated and never edited by hand, the rules that never change, what needs a person's approval, and what "done" means. A new implementer's agents start with the same rules the previous implementer's did, so the work continues in one style. The [prompts for coding agents](/docs/agent-prompts) are public.

**The tests travel with the rules.** Every rule comes with assertions that prove it, and every change runs them. A new implementer runs the same suite the first one did and knows at once whether anything is broken. The figures, how many rules and how many checks, are measured by the project itself and published on the [why page](/why), rather than typed into a brochure.

**The hosting is yours.** SORlean is not a hosted service. It runs on a managed database and a small server on an account in your name, which your implementer sets up and watches. Parting ways means changing who has the keys, not moving the house.

The result is that a change of partner is a handover: a reading of the schema, the docs and the tests by someone new, rather than a migration or a rebuild. The guide on [who owns your business data](/guides/who-owns-your-data) goes into what you hold on the day after.

## What ADSYME commits to

ADSYME is the implementer behind SORlean, and it should be measured by the same questions as anyone else. Its commitments are these, and they are the same on every page of this site.

The software is free, with no seats and no subscription. Implementation is scoped before it is priced, and priced as a project. Iterations are small, agreed one at a time, and quoted before they start. The yearly cost of implementation, iterations and maintenance never exceeds the fully loaded annual cost of a junior employee, and when a request would push the year past that ceiling you are told before the work, not after. The support is senior-level: the person who scopes the work reviews the work. Hosting is on an account you own. Everything built for you is in the database and the repository, in the project's style, with its tests and its documentation, so that any implementer could take it over.

A [thirty-minute conversation](/contact) about what you run today and what hurts is how it starts, and it costs nothing. The [cost page](/cost) has the worked example and a comparator you can fill with your own figures.

## What this does not cover

An implementer cannot make SORlean do what it does not do: payroll, transmission of statutory files, localisation outside Belgium, France, the United Kingdom, Luxembourg and the Netherlands, a hosted service. The screens exist and are tested, but the expectation is that the implementer shapes or generates the ones your people need, and that is part of the scope. An accountant, not the implementer, reviews the localisation pack before the books go live. The full list of limitations is on the [limitations page](/docs/limitations), and a good implementer will point you to it before you ask.

:::faq
### Should we choose the system first or the implementer first?
Together, and the implementer's answers should weigh more. A good implementer will tell you when their system is not the right one for you; SORlean's own [decision guide](/docs/choosing) lists when to choose something else. Choose a system you can leave and an implementer who can describe the exit.

### Is a local implementer important?
It helps for the accounting setup, which is national, and for being in the room when the scope is decided. It matters less for the day-to-day, which happens over a screen. What matters more is that the implementer knows your kind of business: a distributor's problems are not a services firm's.

### How do we check that the tests and documentation really exist?
Ask to be shown a test run and to read a page of the documentation about something built for a company like yours. On SORlean, the test figures on the why page are measured by the project itself, the docs are public, and the demo shows exactly what exists today. An implementer who cannot show you is describing rather than demonstrating.

### What if the implementer disappears?
With SORlean, your data and rules are in a database on your account, the software is open source, and the documentation and agent instructions ship with it. Another implementer reads the schema and continues. That is the situation the design is built for, and it is a fair question to put to any implementer of any system.
:::
