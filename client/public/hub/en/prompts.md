# Extension prompts: the library

Extending SORlean is one prompt away. Each card below is a request companies of 20 to 50 people make, written as a prompt a coding agent carries out on your SORlean repository: a column, a rule, a state, a new entity, a report, an integration, a country pack or a compliance framework. Search, open the prompt, copy it, and hand it to Claude Code, Codex, Gemini or your implementer. [How this works](/guides/extension-prompts), and what stays with people, is in the guide.

:::library
:::

## Writing your own

The pattern is the same every time: send the agent to the repository's rules first, state the requirement in business terms with the edge cases and the refusals, name the conventions, and ask for a plan before any code and for tests, the contract and the docs at the end. [Customising SORlean with extension prompts](/guides/extension-prompts) walks through six of them, and the [extension prompts page](/docs/extensions) in the Help Docs shows how the compliance add-ons are built and how to write a framework of your own. If a request is bigger than one prompt, it is several, scoped together: that is what the [monthly plan](/cost) is for.

:::faq
### Can I run these myself?
Yes, with a copy of the repository and a coding agent: the prompt tells the agent to read the rules, show a plan and run the tests. Most companies hand the prompt to their implementer instead, as the specification, and review the plan and the result.

### Do the prompts change SORlean for everyone?
No. A prompt changes your copy, through a migration you apply to your database. Compliance extensions are add-ons with their own schema that react through hooks and change nothing in SORlean itself, so upgrades keep working.

### What if my request is not here?
Write it in the same shape, or ask your agent to draft it from the nearest card. If it is a request many companies share, [tell us](/contact) and it joins the library.
:::
