# Workflows

A workflow says that a record of one type goes through these steps, done by these people, in this order. Definitions are rows in the database, runs are advanced by business events in the same transaction, and every task lands in someone's *My work*.

## What a workflow is

A workflow is data, not code. A definition (`core.workflow`) names the entity it runs on (`sales.sales_order`, `hr.expense`, `hr.employee`…), how it starts, and its steps (`core.workflow_step`) in `sequence` order. A run (`core.workflow_run`) pins one version of the definition to one record. Each step of the run has a step run (`core.workflow_step_run`), and a step that needs a person creates an ordinary activity (`comms.activity`) owned by that person.

A run starts in one of two ways:

- **By hand**, from the record (`core.workflow_start`), when the definition allows manual start and no run of it is already active on that record.
- **On an event**, when `trigger_topic` is emitted for a record, such as `sales.sales_order.confirmed` or `hr.expense.submitted`, and the trigger condition holds on that record.

Because `core.emit` starts and advances runs inside the business action's own transaction, nothing is polled and nothing runs outside the database.

## The five step modes

| Mode | What happens |
|---|---|
| **manual** | A person does something and marks the step done, optionally filling in capture fields |
| **action** | A person runs a named action from the task, with their own rights; doing the same thing anywhere else completes the step too, once its condition holds |
| **automated** | The database runs the action itself, inside a trust bracket, with the initiator recorded |
| **wait** | The run pauses until a condition holds on the record |
| **approval** | A person approves or rejects with a comment |

Actions take a parameter mapping: a literal, or `$record.<column>`, `$record_id`, `$initiator`, `$feedback` (the rejection comment) or `$result.<sequence>` (what an earlier step's action returned, such as the id of the invoice it created). The first required `*_id` parameter without a mapping gets the record's id, so most mappings stay empty. The database checks that the action exists and that every mapped parameter is one of its own.

**Waits** are re-checked on every event about the record, on an optional `wait_topic` emitted for any record of the company (an order waiting for its invoice to be paid listens to `accounting.journal_entry.paid`), when someone presses *Check now*, and once a day. Any step can also carry a **skip condition**: when it holds as the step becomes active, the step is skipped.

## Assignees, due dates and escalation

A manual, action or approval step needs an assignee:

| Kind | Who gets the task |
|---|---|
| `role` | The active internal user holding that role in the run's company with the fewest open activities |
| `owner` | The record's owner (its `owner_id`, else `user_id`, else whoever created it) |
| `owner_manager` | That owner's manager, from the employee records |
| `employee_manager` | The manager of the record's employee (or of the employee itself, for an employee record) |
| `initiator` | Whoever started the run |
| `user` | A named user |

When the kind finds nobody, the task falls back to the initiator, then the record owner, then the workflow owner.

`due_days` counts **working days** on the assignee's calendar (`core.add_work_days`): their employee calendar, else the company's, else Monday to Friday, skipping public holidays. The daily job `core.workflow_escalate` flags each overdue task once, with a note on the record and the event `core.workflow.task.overdue`; when the step has `escalate` ticked, the assignee's manager also gets a task.

## Conditions

Trigger, wait, action and skip conditions are **structured filters** in the API's own grammar, for example:

```json
{"gross_total": {"gt": 10000}, "state": "confirmed"}
```

Operators are `eq ne gt gte lt lte in like ilike is_null contains overlaps`, combined with `and`, `or` and `not`. The database compiles them to SQL (`core.filter_predicate`), checking every column against the table, so a typo is refused when the step is saved, with an error naming the field.

Core administrators may also write a **raw SQL predicate** over the record alias `r` (and the event payload `e.payload`), ANDed with the filter. It must be one boolean expression: statements, data changes and configuration calls are refused, and it is compiled with the API's rights before it is accepted. It is evaluated read-only, with the rights of the person whose request is running (for a scheduled job, the workflow's owner), within the workflow's company: it reads what that person may read through the API, and nothing else. When it fails, the error gives its SQLSTATE, never a value.

## Approvals, captures and task facts

### Approve or reject

An approval step shows **Approve** and **Reject**. Approving runs the step's `action`, if any, with the approver's rights. An approval is always someone else's: the person who started the run and the person who created or owns the record under approval cannot approve it, even when the task has been reassigned to them. Rejecting needs a comment, runs the `reject_action` (for example `sales.order_cancel` or `hr.expense_refuse`, with `$feedback` carrying the comment), and then either ends the run with status *rejected* or goes back to an earlier step, chosen in the designer, and redoes the steps from there.

### Capture fields and show fields

- **Capture fields** (`capture`) are what the person fills in when completing a step: each has a key, a label, a data type (text, number, boolean, date, datetime, select, multiselect, reference, json), options and a required flag. The values are type-checked and stored in the step run's result.
- **Show fields** (`show_fields`) are record columns copied into the task when it is created. An approver who may not read the record itself, such as a manager approving a private HR row, still sees the facts needed to decide.

## Versions, locking and failures

While a definition has active runs, its steps are **frozen**: editing them is refused with `workflow_in_use`. `core.workflow_new_version` copies the definition and its steps into the next version and deactivates the current one; running runs keep the version they started with. Archiving a definition moves it to the trash, from where it can be restored.

When an automated step raises, only that step is rolled back. The run goes to **attention** and the initiator gets a task: they press **Retry**, or complete the step by hand. A step that found no assignee also goes to attention. Deleting a record for good ends its active runs with the outcome `record_deleted`.

## Working with runs: My work and the record panel

- **My work** (`/app/work`) lists your planned activities and workflow tasks by due date, each task with its workflow, step and progress. Opening one shows the step's instructions, the facts copied into it and its single button.
- **The Workflow panel** on a record shows each run as a vertical stepper, with the current step's affordance: *Mark done* (with capture fields), *Approve / Reject*, *Run <action>*, *Check now* for waits, *Retry* or *Complete manually* for a failed step, and *Cancel run…* in the run menu. *Start workflow* appears on the record when a workflow can be started there.

A workflow task changes state only through the workflow actions (`core.workflow_step_complete`, `core.workflow_run_action`, `core.workflow_retry`, `core.workflow_check`, `core.workflow_run_cancel`); reassigning it stays free, and changes nothing about who may approve. You see a run when you can see its record, or when you started it or hold one of its tasks.

## Designing workflows

The designer (`/app/workflows/new`, `/app/workflows/<id>`) is open to **designers**: users with admin level in the domain of the entity (core administrators everywhere). A sales manager designs sales and CRM workflows; an HR officer designs HR workflows. The page arranges the definition and its steps and saves them through the ordinary REST resources; the database validates everything and returns errors that name the field.

For each step you set the label, instructions, mode, assignee, the action and its parameters, conditions, due days, escalation, rejection behaviour, capture fields and fields shown in the task. Conditions are built with the same filter chips as list pages, or edited as JSON for `or` and `not`.

**Draft with AI** lets you describe a workflow in a sentence ("when an expense over 500 is submitted, the manager approves, then accounting posts it within two days"). The assistant returns a draft whose every name (entity, topic, action, role, column) is checked against the catalog; you review it, adjust labels and due days, and nothing is created until you press *Create workflow* or open it in the designer. See [The AI assistant](/docs/assistant).

## The workflows list and the By assignee view

`/app/workflows` lists the definitions you may see, with the entity, how each starts (an event, by hand), who its steps are **Assigned to**, the version, runs by status and the last update. Archived definitions sit in their own view. The **By assignee** view turns the list around. *Who the steps are for* lists each role, relation (record owner, owner's manager…) or named person, the steps given to it, the people it resolves to ("Nobody holds this role" flags a gap) and its open and overdue tasks. *Who has workflow tasks open now* lists each person with open tasks, the next due date, what they are working on and how they were assigned. `/app/workflows/<id>/runs` lists the runs of one workflow by status.

## Events emitted

Workflows emit their own topics, so other workflows, hooks, agents and webhooks can react: `core.workflow.run.started`, `core.workflow.task.assigned`, `core.workflow.step.done`, `core.workflow.task.overdue`, `core.workflow.run.attention`, `core.workflow.run.done`, `core.workflow.run.rejected`, `core.workflow.run.cancelled`.

> [!NOTE]
> In the demo, Northwind has four workflows: *Large order approval* (orders above 10,000), *Expense approval*, *New-hire onboarding* and *Month-end close*. Sign in as Maria to find an overdue order approval in her My work, or as Alex to see the invoice and expense postings waiting for accounting.
