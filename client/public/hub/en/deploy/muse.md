# Deploy SORlean with Muse

By the end of this page you will have SORlean running on your own Railway account, with your company created, your country's chart of accounts and taxes loaded, and you signed in as its administrator. You do not need to be a developer or to open a terminal. Muse does the clicking on its own secure computer and comes back when a step needs your approval. You sign in to Railway yourself, and you say yes before anything is billed.

## What Muse is

Muse is Meta's personal AI agent, powered by Muse Spark. It runs on Muse Secure VM, a dedicated virtual machine in the cloud with its own browser, which houses the agent and your data. You talk to it as you would message another person, in the Muse app or in WhatsApp. It can open a browser and fill out forms, keeps working after you close the app, and comes back when it needs approval, for example before a purchase. A separate Sentinel agent approves anything that reaches the internet, Muse has no visibility into passwords, and it shows an audit trail of what it did.

Muse works in the browser of its own secure computer, not in a terminal on your machine. The prompt below therefore leads with the browser route: the Railway template page, which is a few clicks. It keeps the command-line route as the alternative; Meta's announcement does not mention a terminal, so expect Muse to take the browser route. The command-line route is also the one that gives you a GitHub repository of your own, where an agent can later change your SORlean with each change tested before it is deployed; the browser route gives you a running SORlean to start with.

Meta announced Muse on 8 September 2026; it is rolling out in the US, on iOS, Android and muse.ai, free for most of what people need, with subscription plans. If you are in the UK or Europe, check that it is available to you first.

## What it will do for you

Once it has the prompt, Muse reads the [deployment guide](/docs/deploy) and works through these steps:

1. It opens the Railway template page at https://railway.com/new/template/sorlean and pauses so you can sign in to Railway yourself. Railway is the hosting company; the account and the bill are yours.
2. It answers the template's two questions with your company name and your country, one of Belgium, France, the United Kingdom, Luxembourg or the Netherlands. The country picks the chart of accounts and the taxes.
3. It stops and asks for your go-ahead before deploying, because that is the moment Railway starts billing for three services: the application, the database and the cache.
4. It deploys and waits a minute or two. The first start loads the rules of the business into the database, creates your company and your administrator account.
5. It gives the service a public address, from Settings, then Networking, then Generate Domain, in the Railway dashboard.
6. It tells you how to sign in: open https://<your domain>/app/ and paste the value of SORLEAN_ADMIN_KEY from the service's Variables tab in the Railway dashboard.

It will ask you for your Railway sign-in, which you do yourself, and a go-ahead before billing starts. Because its Sentinel agent approves anything that reaches the internet, expect a few more approvals; each appears in the audit trail.

What it costs: a small install fits Railway's Hobby plan, and ADSYME's standard terms assume the Pro plan at about $20 a month; the current prices are on Railway's site. SORlean itself is free, with no seats, no subscription and no licence fee. The only other cost would be implementation work, if you want some, on the terms at [/cost](/cost).

## The prompt

Fill in your company and country, copy, and send it to Muse.

:::prompt muse
:::

## When it is running

Open https://<your domain>/app/ in your browser. Copy SORLEAN_ADMIN_KEY from the sorlean service's Variables tab in the Railway dashboard and paste it on the sign-in page. You are the administrator of your company. Never paste that key into the chat with Muse, or into any other chat: whoever holds it can act as you.

Then three steps:

1. Create a personal API key for yourself and revoke the first one, so that the key Railway generated stops working.
2. Set the sign-in mail variables on the service (SORLEAN_BASE_URL, SORLEAN_EMAIL_PROVIDER with its key, and SORLEAN_MAIL_FROM), so your team can sign in from a link in their mailbox.
3. Invite your colleagues from Users & access, with their roles. [Invite your team and manage access](/docs/users-access) walks through all three.

The tour at [/app/start](/app/start) shows the screens and the first things to set up. If you would rather ADSYME did the whole thing, write to us at [/contact](/contact); the standard terms are on [/cost](/cost).

## If it gets stuck

- The one-click template is at https://railway.com/new/template/sorlean. The two questions are the same.
- The [deployment guide](/docs/deploy) is the page Muse follows: the command-line route, the variables and what the first start does.
- The [contact page](/contact) reaches the implementer. Say which step failed and what the dashboard showed.

:::faq
### Does Muse see my data or my keys?
It acts on your behalf in the browser of its own secure computer and asks before anything is paid for. You sign in to Railway yourself, and Meta says it has no visibility into passwords. The administrator key is generated by Railway and stays in the service's Variables tab; the prompt tells Muse never to paste it into the conversation. There is no business data yet when the deployment ends.

### Can I run it elsewhere than Railway?
Yes. SORlean ships a Dockerfile that runs on any container platform, Fly, Render, Kubernetes or a plain Docker host, with PostgreSQL and Redis beside it. The [deployment guide](/docs/deploy) lists the variables to give the container. The prompt names Railway because its template turns the whole setup into two questions.

### What if I do not have Muse?
Any of the other agents on [/deploy](/deploy) takes the same prompt: Claude Code, Codex, Gemini CLI, Claude Duet, [Dots](/deploy/dots), [Grok Bot](/deploy/grokbot) or [Instinct](/deploy/instinct). You can also click the template yourself, or ask the implementer at [/contact](/contact).
:::

## Sources

- Meta, "Introducing Muse, a personal AI agent", https://about.fb.com/news/2026/09/introducing-muse-personal-ai-agent/, checked December 2026
- SORlean, "Deploy on Railway", [/docs/deploy](/docs/deploy), checked December 2026
- Railway, the SORlean template, https://railway.com/new/template/sorlean, checked December 2026
