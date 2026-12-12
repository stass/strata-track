---
name: track
description: Read and update a project's work tracker, the Strata facts in its track/ directory - open work, what each item waits on, the exit criterion it serves, every idea tried about an issue with its verdict and evidence, and questions to the user. Use when choosing what to work on, when work is added, finished, dropped or re-planned, when an idea about an issue is tested, and when a question for the user comes up.
---

# The work tracker

The project's open work is Datalog facts in `track/` (or the
directory its own tracker command names, such as `docs/track`). The
facts are the whole tracker: there is no other store, and the only way
to change it is to edit those files, in the same commit as the work.
`track` checks them and prints what follows from them.

## Reading

Run `track` from the project's root (or the project's own command, such
as `tools/track`):

* **ready** is what can be worked on now: open, waiting on nothing,
  asking nothing. Pick from the top; it is sorted by severity. Each view
  lists its critical and high items and counts the rest; `track --all`
  lists them all.
* **on the user** lists each question waiting on the user. Ask it; do
  not work around it.
* **holds up M** is everything between milestone M and its exit: the
  items serving its criteria and every open item they wait on.
* **unserved criteria** are criteria no open item works toward. Either
  one is met (its own tests say so) or an item is missing.
* **out of ideas** are investigations where every idea came out refuted
  or inconclusive. They need a new idea, not another run.

`track ID` prints one item whole: its state, what it needs, what needs
it, its question, its ideas with evidence, and its body. Read it before
starting the item. `track --tag T` lists the open items of one kind (a
bug, a planned feature). Anything else, grep the `.dl` files.

## Writing

Edit the `.dl` files by hand; there is no write command. Each item is
one block alone in its own file, `track/AREA/ID.dl`, named after its id,
in the directory of its area; a new item is a new file. Facts of no
item, such as criteria, go in `.dl` files of `track/` itself:

```
item(id: :slow_parse, title: "a 10 MB input takes 4 s to parse", severity: :high) {
  serves(criterion: "beta").
  needs(on: :profiler_build).
  idea(name: :h1, claim: "the lexer copies each token",
       verdict: :refuted, evidence: "profile 2026-12-01: copies are 3% of the time").
  body(text: """
    What is known, why it matters, where to look. Plain prose; quotes,
    backslashes and # need no escaping inside a text block.
    """).
}
```

* **Add** an item when work needs a fact only the tracker can state: it
  waits on other work, serves an exit criterion, carries ideas, or asks
  the user. Ids are lower-case symbols unique across all files.
* **Close** it with `closed(as: :done, note: "...")` in the commit that
  finishes it; `:dropped` or `:superseded` with why when it will not be
  done. Never delete a closed item: its ideas are the record of what was
  tried. An open item may not need a dropped or superseded one; re-plan
  it first.
* **Ideas**: add one as `:untested` before testing it, then set its
  verdict (`:confirmed`, `:refuted`, `:inconclusive`, `:implemented`) and
  its evidence: where the result is recorded, never the data itself.
* **Questions**: `asks(question: "...")`, one per item, phrased so the
  user can answer it alone. When answered, remove the `asks` and record
  the answer in the body or in the work.
* **Criteria** are the project's: stated in a facts file, or read by the
  project's command from its plan, in which case a facts file cannot
  state one. Do not invent a criterion to make `serves` pass.

Run `track` after every edit. It prints nothing but the findings when
the facts break a rule (an unknown item or criterion, a value outside
its set, a duplicate, a cycle of `needs`, an open item needing dropped
work); fix them before committing. A finding names the facts file, line and
column, or, for a duplicate or a constraint, the rule it breaks and the
key or ids involved.

## What the facts never hold

Who is working on what right now, which branch or gate is running, and
anything else that changes by the minute: it would be stale on every
checkout but one. Logs and raw data stay out too; evidence points at
where they are kept.

## Briefing another agent

Name the item id and tell it to run `track ID` first, to record each
idea it tests as an `idea` fact with its verdict and evidence, and to
close or re-plan the item in the commit that does the work.
