# strata-track

A work tracker for long-running development sessions, kept outside any
conversation so that nothing is lost when a session's context is
summarized. Its centre is the loop by which work is done: an issue, the
ideas about it, the test that settles each idea, the idea's state and its
evidence, and the work that carries out an idea that held. Around that
loop it keeps who holds what, what waits on what, what waits on the user,
which branches wait on a gate, what was promised, and which exit criteria
of the current milestone nobody has taken.

It is a set of rules in [Strata](https://github.com/stass/ruby-strata)'s
Datalog (`track.dl`), a command (`exe/track`) and a store format, usable
in any git project with Ruby and Strata alone. `SKILL.md` teaches a
Claude Code session the workflow. The full design is erXos's
`docs/design-tracker.md`; this file summarizes it.

## Install

Put Strata's `lib` directory on Ruby's load path (install the
`strata-datalog` gem, or set `RUBYLIB`), then in the project:

```
git config track.store /absolute/path/to/a/store/directory
git config track.adapter path/to/adapter.rb     # optional
```

The store directory must exist and lie outside every worktree of the
repository. Link `SKILL.md` into `~/.claude/skills/track/` to give Claude
Code sessions the workflow.

The tests were last run against Strata commit
`ca3bf784e630d5e6e94245d15c4730175d3c1c2b` and Ruby 4.0.

## How it works

Everything is an **item**: an issue, an idea, a piece of work, a
workstream, a question to the user, a promise. What it is follows from
facts about it (`under`, `test`, `held`, `promised`), and the only status
ever written is its **state**, from one closed set: `deferred`, `done`,
`dropped`, `superseded`, `confirmed`, `implemented`, `refuted`,
`inconclusive`. An item with no state is open. Closed items stay, with
their evidence, so a refuted idea stays visible to everything that
depended on it, and reopening is dropping the state.

Everything else (held, blocked, ready, to gate, landed, gone, untested,
stale, overdue, needs ideas, unheld criteria) is a view: a rule of
`track.dl` over the store and over facts read fresh at every run from git
(`for-each-ref`, `worktree list`), the clock and the adapter. Nothing
derived is stored.

```
track                          print the tick
track show ID                  print one item, everything under it and
                               everything that needs it, closed ones included
track EDIT [+ EDIT]...         apply the edits as one write

EDIT is one of
  add RELATION COLUMN=VALUE...   state one row
  drop RELATION COLUMN=VALUE...  retract every row that matches
```

A write runs under the store's lock: it reads `facts.dl`, applies the
edits in order, checks the result once and, only when the check finds
nothing, writes the store relations to `facts.dl.new` and renames it over
`facts.dl`. A refused write changes nothing. Exit status: 0 on success, 1
on a refusal, 2 on a usage error.

## The adapter

A project tells the core where its exit criteria and gate verdicts come
from in a Ruby file defining a module `TrackAdapter` with up to three
methods; a missing one takes the default.

| Method | Returns | Default |
| --- | --- | --- |
| `trunk` | the branch work lands on | `"main"` |
| `criteria(show)` | `[[id, milestone, location, text], ...]`, one for each exit criterion; `show.call(path)` gives a file's text on the trunk | `[]` |
| `verdict(gate)` | `[state, commit]`, `state` one of `:passed`, `:failed`, `:running`, `:missing`, `commit` the commit the gate tested or `""` | `[:unknown, ""]` |

The adapter is plain Ruby that depends on neither the core nor Strata. It
is loaded from the main worktree, into a namespace of its own; whatever
it raises or returns out of shape, an `exit` it calls and a stack it
overflows, is a refusal naming it. A criterion is
joined on the first 16 hexadecimal digits of the SHA-256 of its text with
whitespace runs made one space, so rewrapping it changes nothing and
changing a word shows it as `changed`.

`examples/adapter.rb` is a small working adapter: criteria from
`criteria.txt` on the trunk, and a gate's verdict from the `gate.out`
summary in the gate's log directory (`commit: SHA` first, a line per
step, `gate: passed` last).

## Choices this implementation makes

Where the design left a detail open, the core takes the simplest reading:

* `git config` is read once per run (`git config --get-regexp`), a fourth
  git process beside the three the design counts for a tick; the count
  does not grow with the store.
* A criterion's digest also trims whitespace at both ends.
* A `serves` or `met` row that names a criterion the adapter does not
  give is refused even when its `text` is given explicitly.
* `track.adapter` must resolve, through any links, to a file inside the
  main worktree.
* Strata's database takes facts text without a source name, so a parse
  error or finding in the store is reported with the store's path put in
  place of Strata's `(text)`; a finding on a row a write added is located
  at `edit`.
* The tick's line layout follows the design's example: ids in a column
  of 19, statuses to column 49, and a later section naming an item
  already printed as `id: detail`.
* A store row of a world relation (`milestone`, `criterion`, `ref`,
  `worktree`, `verdict`, `clock`) is refused, naming its line, rather than
  joined with what the world says.
* A write loads the adapter only when a row needs a criterion's text, so
  a broken adapter blocks no other write; criterion ids the adapter gives
  twice are refused.
* Closed work under an issue is one count per state (`2 done, 1
  dropped`); closed ideas are listed.
* git resolves the trunk as `refs/heads/TRUNK`, so a tag of the same name
  changes nothing.
* A departure from the design, decided since: an adapter that raises in
  `verdict`, or returns it out of shape, makes that one gate `unknown`
  rather than refusing the tick. The tick shows the gate on its own line
  with the first line of the reason, cut to 200 characters (`gate NAME:
  unknown (no verdict: ...)`), and the rest is as usual. Nothing the
  world says hides every view, and no result is made up. The adapter's
  other failures (`trunk`, `criteria`, the file itself) still refuse the
  run. A `Track::Error` the adapter raises itself, and an `exit` it
  calls, are its own failure like any other; only an error of the git
  command the core ran for `show` passes through as the core's.

## Development

```
rake check     # the tests and the ASCII-only check; STRATA_LIB names Strata's lib
```

## License

BSD-2-Clause; see [LICENSE](LICENSE).
