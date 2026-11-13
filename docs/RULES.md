# Teaching Tally Book from a sentence

You can describe a rule in the question bar and Tally Book turns it into one:

> anything with parking in the label should be transportation
>
> anything from kimberton should be groceries

Press Ask and Tally Book shows a proposal before writing anything: the phrase it
will match, the category it will apply, and — if you want — the existing
transactions it would recategorize, with their dates and amounts. Nothing is
saved until you press **Create rule**.

## Why this is not the model

The sentence is parsed by `Sources/FinanceCore/RuleTeaching.swift`, not by
Maple. That matters for three reasons:

* **It works with no AI running.** Teaching is local and instant.
* **It cannot invent a category.** The right-hand side must resolve to a
  category that already exists in this environment. If it does not, Tally Book says
  “No category is called *transit*” and asks you to pick one.
* **It is reviewable.** The rule is a literal phrase. You can read it in
  Settings and predict exactly what it will match.

## What counts as a rule

Tally Book splits the sentence on a connector (`should be`, `is`, `as`, `belongs
in`, `→`), reads the left half as the phrase and the right half as the
category, then strips the words people pad rules with — *any transaction with*,
*anything from*, *in the label*, *considered*.

Deliberately **not** a rule:

* anything containing a question mark;
* anything that opens with a question word (how, what, why, when, where, who,
  which, do, does, did, can, could, would, show, tell, list, find);
* a phrase shorter than three characters.

Those go to the model as questions, as before.

## What a rule matches

* The phrase is matched case-insensitively against the merchant **and** the
  original statement text, which is the label you actually see.
* Only transactions moving in the direction the category describes: an expense
  rule never touches income, and an income rule never touches expenses.
* Rows with splits are skipped. A split was a deliberate decision, and a rule
  must not flatten it.
* Rows already in the target category are left alone and are not counted as a
  change.

Applying a rule to history sets a new `revision` on every row it touches, so
each one is an ordinary audited change and ⌘Z undoes it.

## Where rules live

The Ask bar creates them, and **Settings → Categorization rules** lists,
edits, and deletes them. Each rule there shows **Apply to N** when existing
transactions still do not match it, which is the same thing the confirmation
card does, available later.

New imports use every rule automatically, in priority order, before the payee
memory fills in the rest. Payee memory still handles what a phrase cannot:
transfer destinations and transaction kinds (WF FL → the HVAC loan, Franklin
Mint → the auto loan).

## Through MCP

`create_rule` takes the same thing an agent would otherwise have to guess:

```json
{ "contains": "parking", "category_id": "…", "apply_existing": true }
```

`apply_existing` defaults to `false` so history is never rewritten as a side
effect of a future-only rule. With `dry_run: true` the reply includes
`reclassified`: how many records the rule would change. The real call returns
the same count alongside the change record.
