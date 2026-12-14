---
name: track
description: Read and update a project's work tracker, the Strata facts kept one file per item under its track/ directory - open work, what each item waits on, the exit criterion it serves, every idea tried about an issue with its verdict and evidence, and the questions waiting on a person. Use at the start of each work session, when choosing what to work on, when work is added, finished, dropped or re-planned, when an idea is tested or a measurement recorded, when a question for the user comes up, and when briefing another agent.
---

# The work tracker

A project's open work is Datalog facts in its tree, one file per item.
The facts are the whole tracker: no database, no write command, no
state outside the project. You change the tracker by editing a file, in
the same commit as the work, and `track` checks the facts and prints
the views that follow from them.

## Installing

strata-track needs Ruby 3.2 or later and Strata (`ruby-strata`, at the
commit strata-track's README names, or later). A project takes **one
copy**:

* **Vendored** (preferred for a project that must build offline): copy
  `lib/`, `exe/` and `track.dl` into the project, for example under
  `tools/track/`, with an `ORIGIN.md` beside them recording the
  repository, the commit imported and the SHA-256 of each file. Vendor
  Strata the same way. An update re-imports both and rewrites
  `ORIGIN.md` in one commit. Never keep a second tracker, or a
  hand-copied `track.dl`, beside the vendored one: every fix would be
  made twice.
* **Installed**: clone both repositories, put their `lib/` directories
  on `RUBYLIB`, and link `exe/track` into your `PATH`.

Then give the project's agent instructions one line: "A commit that
adds, closes or re-plans tracked work edits the tracker in the same
commit; each session starts by reading `track`."

## The store: one file per item

```
track/
  release.dl                 facts of no item: criteria, tag names
  parser/
    README.md                what the parser area is
    slow_parse.dl            item slow_parse, and nothing else
    streaming_parser.dl      item streaming_parser
```

* Each item is the file `track/AREA/ID.dl`, named after its id, holding
  that item's block and nothing else. The check refuses a file whose
  name is not its item's id, and a row of an item stated outside its
  file.
* The area is a directory for a part of the project; it means nothing
  to the rules. Ids are lower-case symbols, unique across all areas,
  made from the title's words (`slow_parse`), since they are file names.
* Facts of no item (criteria, tag names) go in `.dl` files directly in
  `track/`.
* A project with the older layout, one file per area holding many items
  (`track/parser.dl`), adopts per-item files once with **`track-split`**,
  the one-time converter: `track-split track/parser.dl` writes each item
  to `track/parser/ID.dl` and the file's leading comment to
  `track/parser/README.md`, and removes the file, or keeps in it the
  facts of no item. It writes nothing for a file it refuses, so it is
  safe to rerun. Convert in a commit of its own.

The facts of an item go inside its block, where each takes the item's
id as its first column without writing it:

| Fact | Meaning | At most |
|---|---|---|
| `item(id:, title:, severity:)` | the item; `:critical`, `:high`, `:medium` or `:low` | one per id |
| `body(text: """...""")` | prose: why it matters, what is known, where to look | one |
| `needs(on: :other)` | waits until that item is closed | |
| `serves(criterion: "beta")` | work toward that exit criterion | |
| `asks(question: "...")` | waits on a person's answer | one |
| `idea(name:, claim:, verdict:, evidence:)` | `:untested`, `:confirmed`, `:refuted`, `:inconclusive` or `:implemented` | one per name |
| `tag(name: :bug)` | a kind of work the project names with `tag_name` | |
| `closed(as:, note:)` | `:done`, `:dropped` or `:superseded`, with why | one |

Outside items: `criterion(id: "beta", milestone: "1.0")`,
`met(criterion: "beta")` once a criterion is met, and
`tag_name(name: :bug)`.

## The adapter seam

The stock `track` reads `track/`, with criteria and tag names stated as
facts. A project that needs more writes its own command, a few lines
that call `Track.main(ARGV, root:, facts:, extension:, escape:, out:,
err:)`. What the project supplies, each part optional:

* `facts:` the facts directory, when it is not `track`;
* `extension: Track::Extension.new(rules:, statements:, findings:)`:
  `rules` is Strata text adding the project's relations (say, a `see`
  link from an item to a document) and its `tag_name` rows;
  `statements` maps each relation the project owns to a callable that
  derives its rows from the project's own files, such as exit criteria
  read from its plan, so no facts file can state one, whether or not
  the plan lists any;
  `findings` runs the project's own checks and returns one line per
  finding. Both callables read files only through `Track.read(root,
  path)` and refuse by raising `Track::Error`;
* `escape:` the project's own terminal-escaping function, if it has one.

The core knows nothing of version control, branches, hosts or people.
Keep it so: what is not a fact about the work stays in the adapter, or
out of the tracker.

## Reading: the views

`track` prints a short view, sized to read every session:

* counts of open and closed items by severity;
* **on the user**: every item with an `asks`, with its question, always
  listed whole;
* **ready**: open, waiting on nothing, asking nothing;
* **holds up M**: the open items serving milestone M's unmet criteria
  and every open item they wait on;
* **unserved criteria**: criteria neither met nor worked toward by an
  open item (state `met`, or an item is missing);
* **out of ideas**: open items whose ideas are all refuted or
  inconclusive; they need a new idea, not another run.

Each view lists its critical and high items and says how many of lower
severity it leaves out. `track --all` lists every item; `track --tag T`
the open items of one kind; `track ID` one item whole (state, what it
needs and what needs it, question, ideas with evidence, body). Read
`track ID` before starting an item. Any other question is a grep over
`track/`.

A finding (an unknown id or criterion, a value outside its set, a
duplicate, a cycle of `needs`, an open item needing a dropped one, a
misplaced row, a facts-file row of a relation the rules state or
derive) prints instead of the views, with its file and line,
and exits 1. Run `track` after every edit and fix findings before
committing.

## Practices

1. **File ideas when they come up.** An idea about an issue becomes an
   `idea` fact the moment it is had, `:untested`, its claim naming the
   test that settles it. Set the verdict and the evidence when the test
   runs. Refuted and inconclusive ideas stay: they record what was
   tried, and an item whose ideas are all spent shows in "out of
   ideas". Never delete an item or an idea; close the item. A measured
   item closes with its number: `closed(as: :done, note: "3.1 s ->
   0.4 s, records/parse-2026-12-01/README.md")`.
2. **Waiting on a person is `asks`.** An item that needs someone's
   decision carries `asks(question:)`, phrased to be answered alone,
   with the options and numbers in its body. It then shows under "on
   the user" and leaves "ready"; a question left in prose hides. When
   answered, remove `asks` and record the answer in the body or the
   work.
3. **Every record ends with its tracker items.** Each experiment or
   measurement write-up ends with a "Tracker items" list: the proposed
   items, ideas and verdicts, or "none". An agent that may not commit
   repeats the list in its report, and the coordinator files all of it
   in one commit before any follow-up work starts. Where records are
   kept, a scan flags a record without the list. An idea that lives
   only in a chat reply is lost.
4. **Search before filing.** Ids are file names, so `find track -name
   '*parse*'` and `grep -rli lexer track/` list candidates, closed items
   included; grep the module's name and any document the work concerns
   too. Update an existing item (an idea, a `needs`, a line of body)
   rather than file a duplicate. Reopening a closed item is removing
   its `closed` fact.
5. **Same commit.** A commit that adds, finishes, drops or re-plans work
   edits the tracker in that commit, so the history is the journal.
6. **Briefs name the item.** A brief to another agent names the item id
   it holds and tells it to run `track ID` first, record each idea it
   tests with its verdict and evidence, and close or re-plan the item in
   the commit that does the work. Evidence and bodies cite records by
   path, adding repository and commit when the record lives in another
   repository; logs and raw data never enter the facts.
7. **Severity is consequence, not urgency.** Critical: a security hole,
   data loss, or a system that cannot be used. High: a milestone's goal
   or a main path broken. Medium: a real but bounded defect or cost.
   Low: polish. The short view lists only critical and high, so grade
   honestly; urgency comes from `serves`, `needs` and `asks`, never from
   raising a severity.
8. **Parallel branches do not conflict.** Branches that add items add
   different files. Two that pick the same id collide as one file at
   the rebase: rename one. A conflict inside one item's file is real,
   two edits of the same work; resolve it by hunk. Never hand-merge runs
   of items appended to one shared file: convert that file with
   `track-split` instead.

The facts never hold who is working on what, which branch or run is in
progress, or anything else that changes by the minute: it would be
stale on every checkout but one.

## The session loop

At the start of each work session or tick:

1. Run `track`. Fix any finding first.
2. Read "on the user": ask those questions, and do not work around
   them. Each blocks only its own item.
3. Pick from the top of "ready" and of "holds up"; run `track ID` on
   the pick.
4. While working, file each idea as it comes and set verdicts as tests
   run.
5. Before committing, file what the session learned: new items, ideas,
   questions, closures with their numbers. Run `track` again, then
   commit the tracker edits with the work.

## Worked example

The short view lists `slow_parse high a 10 MB input takes 4 s to parse`
under ready. `find track -name '*parse*'` finds only it and
`streaming_parser`, which needs it, so nothing new is filed. `track
slow_parse` shows no ideas yet. Two come up, and are filed before
either is tested:

```
# track/parser/slow_parse.dl
item(id: :slow_parse, title: "a 10 MB input takes 4 s to parse", severity: :high) {
  serves(criterion: "beta").
  idea(name: :h1, claim: "the lexer copies each token; a profile of a 10 MB parse settles it",
       verdict: :untested, evidence: "").
  idea(name: :h2, claim: "error recovery rescans each line; timing with recovery off settles it",
       verdict: :untested, evidence: "").
  body(text: """
    Parse time grows faster than the input's size.
    """).
}
```

The profile, written up in `records/parse-2026-12-01/README.md`, puts
copies at 3% of the time and the rescan at 80%. The record ends with
"Tracker items: h1 refuted, h2 confirmed; question: may recovery be
skipped for inputs over 1 MB?". Skipping it changes the error messages
users see, a decision for a person, so the item's ideas and question
become:

```
  idea(name: :h1, claim: "the lexer copies each token; a profile of a 10 MB parse settles it",
       verdict: :refuted, evidence: "records/parse-2026-12-01/README.md: copies 3%").
  idea(name: :h2, claim: "error recovery rescans each line; timing with recovery off settles it",
       verdict: :confirmed, evidence: "records/parse-2026-12-01/README.md: 4.0 s, 0.8 s with recovery off").
  asks(question: "May the parser skip error recovery for inputs over 1 MB, reporting the first error only?").
```

`track` now lists the item under "on the user", not under "ready", and
one commit carries the record's citation and these facts. When the
answer comes, the commit that does the work removes `asks`, records the
answer in the body, sets `h2` to `:implemented` and closes the item:

```
  closed(as: :done, note: "10 MB input: 4.0 s -> 0.7 s, records/parse-2026-12-03/README.md").
```

`streaming_parser`, which needed it, turns ready.
