# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "stringio"
require "tmpdir"
require "track"
require "track/split"
require_relative "../examples/extension/tools/track_plan"

# The tracker on fixture projects it writes (track/*.dl, and for the
# extension docs/plan.md and docs/track/*.dl), so the file checks and the
# glob run as they do in a project; and on the two example projects.
# Each constraint has a case that it refuses and a seeded fault, planted
# in a copy of track.dl, that must let the case pass.
class TrackTest < Minitest::Test
  EXAMPLES = File.expand_path("../examples", __dir__)
  RULES = File.read(Track::RULES)

  def setup = @root = Dir.mktmpdir("track")
  def teardown = FileUtils.remove_entry(@root)

  def write(relative, text)
    path = File.join(@root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, text)
  end

  # The fixture project with these facts only. Each text named AREA.dl is
  # laid out as a project keeps it, by Track::Split: each item in
  # AREA/ID.dl, and the facts of no item in AREA.dl; with raw, or for a
  # name with a slash, the text is written to that file as it is.
  def project(facts, dir: "track", raw: false)
    FileUtils.rm_rf(File.join(@root, dir))
    FileUtils.mkdir_p(File.join(@root, dir))
    facts.each do |name, text|
      next write("#{dir}/#{name}", text) if raw || name.include?("/")

      plan = Track::Split.plan(text, name:)
      assert_equal statements(text), statements(plan.rest.to_s, *plan.items.map(&:last)), name
      plan.items.each { |id, item| write("#{dir}/#{name.delete_suffix('.dl')}/#{id}.dl", item) }
      write("#{dir}/#{name}", plan.rest) if plan.rest
    end
    @root
  end

  def refusal(facts, raw: false, **options)
    assert_raises(Track::Error) { Track.check(root: project(facts, raw:), **options) }.message
  end

  def item(id, body = "", severity: :medium) = "item(id: :#{id}, title: \"#{id}\", severity: :#{severity}) {\n#{body}}\n"
  def idea(name, verdict) = "  idea(name: :#{name}, claim: \"c\", verdict: :#{verdict}, evidence: \"e\").\n"

  def run_command(arguments, facts, **options)
    out = StringIO.new
    err = StringIO.new
    status = Track.main(arguments, root: project(facts), out:, err:, **options)
    [status, out.string, err.string]
  end

  def test_the_examples_hold
    assert_equal 0, Track.main([], root: File.join(EXAMPLES, "project"), out: StringIO.new, err: $stderr)
    model = Track.check(root: File.join(EXAMPLES, "extension"), facts: "docs/track", extension: TrackPlan::EXTENSION)
    assert_equal [%w[docs 0.2], %w[stream 0.2]], model.rows(:criterion).map { [_1.id, _1.milestone] }
  end

  def test_dangling_values
    assert_match(%r{track/a/a\.dl:2:\d+: .*no row of criterion begins with its criterion}, refusal({ "a.dl" => item(:a, "  serves(criterion: \"x\").\n") }))
    assert_match(/no row of item begins with its on/, refusal({ "a.dl" => item(:a, "  needs(on: :b).\n") }))
    assert_match(/no row of severity begins with its severity/, refusal({ "a.dl" => item(:a, severity: :urgent) }))
  end

  def test_duplicates
    assert_match(/item holds 2 rows for id: :a/, refusal({ "a.dl" => item(:a), "b.dl" => item(:a, severity: :low) }))
    assert_match(/asks holds 2 rows/, refusal({ "a.dl" => item(:a, "  asks(question: \"x\").\n  asks(question: \"y\").\n") }))
    assert_match(/idea holds 2 rows/, refusal({ "a.dl" => item(:a, idea(:h1, :refuted) + idea(:h1, :untested)) }))
  end

  CYCLE = { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { needs(on: :b). }\n" \
                      "item(id: :b, title: \"b\", severity: :low) { needs(on: :c). }\n" \
                      "item(id: :c, title: \"c\", severity: :low) { needs(on: :a). }\n" }.freeze
  def self.needing(as) = { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { needs(on: :old). }\n" \
                                     "item(id: :old, title: \"o\", severity: :low) { closed(as: :#{as}, note: \"n\"). }\n" }.freeze

  def test_needs_cycle_and_needs_gone
    assert_match(/constraint needs_cycle holds/, refusal(CYCLE))
    assert_match(/constraint needs_gone holds/, refusal(self.class.needing(:dropped)))
    assert_match(/constraint needs_gone holds/, refusal(self.class.needing(:superseded)))
    assert_equal [:a], Track.check(root: project(self.class.needing(:done))).rows(:ready).map(&:item)
  end

  # Each seed replaces one line of track.dl. Its facts, which the true
  # rules refuse, then pass; or the relation named, whose rows the true
  # rules give as shown, then gives other rows.
  SEEDS = [
    ["after(item:, on:) if after(item:, on: mid), needs(item: mid, on:).", "", CYCLE],
    ["gone(item:) if closed(item:, as: :dropped).", "", needing(:dropped)],
    ["gone(item:) if closed(item:, as: :superseded).", "", needing(:superseded)],
    ["severity: severity) lone per id.", "severity: severity).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low).\n", "b.dl" => "item(id: :a, title: \"b\", severity: :low).\n" }],
    ["title: string, severity: severity)", "title: string, severity: symbol)",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :urgent).\n" }],
    ["relation body(item: item, text: string) lone per item.", "relation body(item: item, text: string).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { body(text: \"x\"). body(text: \"y\"). }\n" }],
    ["note: string) lone per item.", "note: string).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { closed(as: :done, note: \"x\"). closed(as: :done, note: \"y\"). }\n" }],
    ["relation asks(item: item, question: string) lone per item.", "relation asks(item: item, question: string).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { asks(question: \"x\"). asks(question: \"y\"). }\n" }],
    ["evidence: string) lone per (item, name).", "evidence: string).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) {\n" \
                 "  idea(name: :h1, claim: \"c\", verdict: :refuted, evidence: \"e\").\n" \
                 "  idea(name: :h1, claim: \"d\", verdict: :refuted, evidence: \"e\").\n}\n" }],
    ["relation criterion(id: string, milestone: string) lone per id.", "relation criterion(id: string, milestone: string).",
     { "a.dl" => "criterion(id: \"c\", milestone: \"1.0\"). criterion(id: \"c\", milestone: \"2.0\").\n" }],
    ["hopeful(item:) if idea(item:, verdict: :confirmed).", "",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { idea(name: :h, claim: \"c\", verdict: :confirmed, evidence: \"\"). }\n" },
     :out_of_ideas, []],
    ["on_user(item:, question:) if open(item:), asks(item:, question:).", "on_user(item:, question:) if asks(item:, question:).",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { asks(question: \"q\"). closed(as: :done, note: \"n\"). }\n" },
     :on_user, []],
    ["hopeful(item:) if idea(item:, verdict: :untested).", "",
     { "a.dl" => "item(id: :a, title: \"a\", severity: :low) { idea(name: :h, claim: \"c\", verdict: :untested, evidence: \"\"). }\n" },
     :out_of_ideas, []],
    ["holds_up(item: on, milestone:) if holds_up(item:, milestone:), waits(item:, on:).", "",
     { "a.dl" => "criterion(id: \"c\", milestone: \"1.0\").\n" \
                 "item(id: :a, title: \"a\", severity: :low) { serves(criterion: \"c\"). needs(on: :b). }\n" \
                 "item(id: :b, title: \"b\", severity: :low).\n" },
     :holds_up, %i[a b]]
  ].freeze

  def test_seeded_faults_in_the_rules
    SEEDS.each do |line, replacement, facts, relation, truth|
      assert_includes RULES, line
        project(facts)
      seeded = -> { with_rules(RULES.sub(line, replacement)) { Track.check(root: @root) } }
      if relation
        assert_equal truth, Track.check(root: @root).rows(relation).map(&:item).sort, line
        refute_equal truth, seeded.call.rows(relation).map(&:item).sort, line
      else
        assert_raises(Track::Error, line) { Track.check(root: @root) }
        seeded.call
      end
    end
  end

  # The block run with Track::RULES naming a file of the given rules.
  def with_rules(text)
    original = Track::RULES
    path = File.join(@root, "seeded.dl")
    File.write(path, text)
    swap_rules(path)
    yield
  ensure
    swap_rules(original)
  end

  def swap_rules(path)
    Track.send(:remove_const, :RULES)
    Track.const_set(:RULES, path)
  end

  def test_views
    facts = { "a.dl" => "criterion(id: \"c\", milestone: \"1.0\"). criterion(id: \"d\", milestone: \"1.0\").\n" +
                        item(:ready_one) + item(:blocked, "  needs(on: :base).\n  serves(criterion: \"c\").\n") +
                        item(:base, "  asks(question: \"q\").\n") +
                        item(:stuck, idea(:h1, :refuted) + idea(:h2, :inconclusive)) +
                        item(:hopeful, idea(:h1, :refuted) + idea(:h2, :untested)) }
    model = Track.check(root: project(facts))
    assert_equal %i[hopeful ready_one stuck], model.rows(:ready).map(&:item).sort
    assert_equal %i[base blocked], model.rows(:holds_up, milestone: "1.0").map(&:item).sort
    assert_equal ["d"], model.rows(:unserved).map(&:criterion)
    assert_equal [:stuck], model.rows(:out_of_ideas).map(&:item)
    # A met criterion is neither unserved nor holds its milestone up.
    met = Track.check(root: project(facts.merge("b.dl" => "met(criterion: \"d\"). met(criterion: \"c\").\n")))
    assert_empty met.rows(:unserved).to_a
    assert_empty met.rows(:holds_up, milestone: "1.0").to_a
  end

  # A facts file states no row of a relation the rules state or derive.
  def test_a_facts_file_states_no_ruled_relation
    refused = ->(facts) { assert_raises(Track::Error) { Track.check(root: project(facts)) }.message }
    assert_equal "track/a.dl:1: a facts file may not state severity, which the rules state or derive",
                 refused.({ "a.dl" => "severity(name: :trivial, rank: 4).\n" })
    assert_equal "track/a/a.dl:2: a facts file may not state open, which the rules state or derive",
                 refused.({ "a/a.dl" => item(:a, "  open().\n") })
  end

  def test_the_short_view_counts_and_lists_critical_and_high
    facts = { "a.dl" => "criterion(id: \"c\", milestone: \"1.0\").\n" +
                        item(:urgent, severity: :critical) + item(:big, severity: :high) + item(:mid) +
                        item(:small, severity: :low) + item(:asking, "  asks(question: \"q\").\n", severity: :low) +
                        item(:later, "  serves(criterion: \"c\").\n  needs(on: :small).\n", severity: :low) +
                        item(:done, "  closed(as: :done, note: \"n\").\n", severity: :high) }
    status, out, = run_command([], facts)
    assert_equal 0, status
    assert_equal <<~VIEW, out
      open: 1 critical, 1 high, 1 medium, 3 low
      closed: 0 critical, 1 high, 0 medium, 0 low
      on the user: 1
        asking low asking
          q
      ready: 1 critical, 1 high, 1 medium, 1 low
        urgent critical urgent
        big high big
        and 2 of lower severity: track --all lists them
      holds up 1.0: 0 critical, 0 high, 0 medium, 2 low
        and 2 of lower severity: track --all lists them
      unserved criteria:
      out of ideas: 0 critical, 0 high, 0 medium, 0 low
    VIEW
    _, all, = run_command(["--all"], facts)
    assert_includes all, "ready: 1 critical, 1 high, 1 medium, 1 low\n  urgent critical urgent\n  big high big\n" \
                         "  mid medium mid\n  small low small\nholds up"
    assert_includes all, "holds up 1.0: 0 critical, 0 high, 0 medium, 2 low\n  later low later\n  small low small\n"
  end

  def test_item_view_prints_the_body_and_extension_relations
    facts = { "a.dl" => item(:a, "  see(path: \"doc.md\").\n  body(text: \"\"\"\n    one\n\n    two\n    \"\"\").\n") }
    status, out, = run_command(["a"], facts, extension: Track::Extension.new(rules: "relation see(item: item, path: string)."))
    assert_equal 0, status
    assert_equal "a medium a\nstate: open\nsee: doc.md\n\n  one\n\n  two\n", out
  end

  def test_project_files_only
    outside = Dir.mktmpdir("outside")
    File.write(File.join(outside, "x.dl"), item(:a))
    refused = ->(name) { assert_equal "track: #{name} is not a regular file of the project", assert_raises(Track::Error) { Track.check(root: @root) }.message }
    project({})
    write("x.dl", item(:a))
    assert_equal "track: ../x.dl is not a regular file of the project",
                 assert_raises(Track::Error) { Track.read(File.join(@root, "track"), "../x.dl") }.message
    File.symlink(File.join(outside, "x.dl"), File.join(@root, "track/x.dl"))
    refused.("track/x.dl")
    File.unlink(File.join(@root, "track/x.dl"))
    File.mkfifo(File.join(@root, "track/f.dl"))
    refused.("track/f.dl")
    FileUtils.rm_r(File.join(@root, "track"))
    File.symlink(outside, File.join(@root, "track"))
    assert_equal "track: track is not a directory of the project", assert_raises(Track::Error) { Track.check(root: @root) }.message
  ensure
    FileUtils.remove_entry(outside)
  end

  def test_an_extension_owns_only_declared_relations
    unknown = Track::Extension.new(statements: { goal: ->(_root) { [] } })
    assert_equal [1, "", "the extension owns goal, which no rule declares\n"],
                 run_command([], {}, extension: unknown)
    shapes = {
      ->(_root) { [] } => "the extension's statements are no Hash from relation names (Symbols) to callables",
      { "tag_name" => ->(_root) { [] } } => "the extension's statements are no Hash from relation names (Symbols) to callables",
      { tag_name: [] } => "the extension's statements are no Hash from relation names (Symbols) to callables",
      { tag_name: ->(_root) { nil } } => "the extension's tag_name rows are no Array",
      { tag_name: ->(_root) { ["bug"] } } => "the extension's tag_name row is no Hash from column names (Symbols): \"bug\"",
      { tag_name: ->(_root) { [{ "name" => :bug }] } } => "the extension's tag_name row is no Hash from column names (Symbols): #{{ "name" => :bug }.inspect}"
    }
    shapes.each do |statements, message|
      assert_equal [1, "", "#{message}\n"], run_command([], {}, extension: Track::Extension.new(statements:))
    end
  end

  def test_dot_files_are_skipped_and_extension_findings_escaped_whole
    forging = Track::Extension.new(findings: ->(_model, _root) { ["one\nforged: line"] })
    status, _, err = run_command([], { "a.dl" => item(:a) }, extension: forging)
    assert_equal [1, "one<U+000A>forged: line\n"], [status, err]
    File.symlink("nowhere", File.join(@root, "track/.#a.dl"))
    assert_equal [:a], Track.check(root: @root).rows(:ready).map(&:item)
  end

  def test_bad_utf8_and_a_hostile_file_name
    assert_equal "track: track/a.dl is not valid UTF-8", refusal({ "a.dl" => "# \xff\n".b }, raw: true)
    message = refusal({ "a\n\e[2Jb.dl" => "item(\n" }, raw: true)
    assert_equal 1, message.lines.size
    assert_includes message, "track/a<U+000A><U+001B>[2Jb.dl"
  end

  def test_printed_fields_are_escaped
    status, out, = run_command([], { "a.dl" => "item(id: :a, title: \"one\\ntwo\\rthree\", severity: :low) { asks(question: \"\u202Eq\"). }\n" })
    assert_equal 0, status
    assert_includes out, "  a low one<U+000A>two<U+000D>three\n    <U+202E>q\n"
    _, _, err = run_command(["x\ty"], { "a.dl" => item(:a) })
    assert_equal "track: no item x<U+0009>y\n", err
  end

  def test_a_finding_prints_no_view_and_usage
    status, out, err = run_command([], { "a.dl" => item(:a, "  needs(on: :a).\n") })
    assert_equal [1, ""], [status, out]
    assert_match(/needs_cycle/, err)
    usage = [2, "", "usage: track [--all | ID | --tag NAME]\n"]
    assert_equal usage, run_command(%w[a b], {})
    assert_equal usage, run_command(%w[--help], {})
    assert_equal usage, run_command(%w[--tag], {})
  end

  TAGS = "tag_name(name: :bug). tag_name(name: :feature).\n"

  def test_tags
    assert_match(/no row of tag_name begins with its name/, refusal({ "a.dl" => item(:a, "  tag(name: :bug).\n") }))
    facts = { "a.dl" => TAGS + item(:a, "  tag(name: :bug).\n") +
                        item(:b, "  tag(name: :bug).\n  tag(name: :feature).\n", severity: :high) +
                        item(:c, "  tag(name: :bug).\n  closed(as: :done, note: \"n\").\n") }
    assert_equal [0, "bug:\n  b high b\n  a medium a\n", ""], run_command(%w[--tag bug], facts)
    assert_equal [1, "", "track: no tag nope\n"], run_command(%w[--tag nope], facts)
    assert_equal "b high b\nstate: open\ntag: bug\ntag: feature\n", run_command(%w[b], facts)[1]
  end

  def test_paths_are_spelled_as_the_file_system_spells_them
    project({ "a.dl" => item(:a) })
    assert_equal "track: TRACK/a/a.dl is not a regular file of the project",
                 assert_raises(Track::Error) { Track.read(@root, "TRACK/a/a.dl") }.message
    assert_equal item(:a), Track.read(@root, "track/a/a.dl")
  end

  def test_a_project_escape_prints_every_line
    marked = ->(line) { "> #{line}" }
    assert_equal [0, "> a medium a\n> state: open\n", ""], run_command(%w[a], { "a.dl" => item(:a) }, escape: marked)
    assert_equal [1, "", "> track: no item b\n"], run_command(%w[b], { "a.dl" => item(:a) }, escape: marked)
  end

  # Each misplaced row's case, and the lines of its refusal.
  def misplaced = [
    [{ "a/b.dl" => item(:a) },
     ["track/a/b.dl:1: item a's item row belongs in its own file, AREA/a.dl", "track/a/b.dl: states no item b"]],
    [{ "a/a.dl" => item(:a) + item(:b) },
     ["track/a/a.dl:3: item b's item row belongs in its own file, AREA/b.dl"]],
    [{ "a/a.dl" => item(:a), "facts.dl" => item(:b) },
     ["track/facts.dl:1: item b's item row belongs in its own file, AREA/b.dl"]],
    [{ "a/a.dl" => item(:a) + "criterion(id: \"c\", milestone: \"1.0\").\n" },
     ["track/a/a.dl:3: criterion is of no item, so its row belongs in a .dl file of the facts directory itself"]],
    [{ "a/a.dl" => item(:a), "b/b.dl" => item(:b), "a.dl" => "needs(item: :a, on: :b).\n" },
     ["track/a.dl:1: item a's needs row belongs in its own file, track/a/a.dl"]]
  ]

  def test_an_item_lives_in_the_file_named_after_it
    misplaced.each { |facts, lines| assert_equal lines.join("\n"), refusal(facts, raw: true) }
    project({ "a/a.dl" => item(:a, "  needs(on: :b).\n"), "b/b.dl" => item(:b), "a/README.md" => "# area a\n", "c.dl" => TAGS })
    assert_equal %i[a b], Track.check(root: @root).rows(:item).map(&:id).sort
  end

  # The placement check on its own, over the database the rules check:
  # it refuses each misplaced case with its lines, and the rules alone
  # accept every one, so the placement check is what refuses them.
  def test_the_placement_check_alone_refuses_each_case
    misplaced.each do |facts, lines|
      files = facts.sort.map { |name, text| Track::Source.new(name: "track/#{name}", text:, item: name.include?("/") ? File.basename(name, ".dl") : nil) }
      database = Strata.database(Strata.program(files: [Track::RULES]), text: files.map(&:text), name: files.map(&:name))
      assert_equal lines, Track.misplaced(database, files, owned: [])
      database.check!
    end
  end

  def test_an_area_holds_files_only
    project({ "a/a.dl" => item(:a), "a/deeper/b.dl" => item(:b) })
    assert_equal "track: track/a/deeper is not a regular file of the project", assert_raises(Track::Error) { Track.check(root: @root) }.message
    FileUtils.rm_r(File.join(@root, "track/a/deeper"))
    File.symlink(File.join(@root, "track/a"), File.join(@root, "track/b"))
    assert_equal "track: track/b is not a regular file of the project", assert_raises(Track::Error) { Track.check(root: @root) }.message
  end

  AREA = <<~DL
    # Work on the parser.
    #
    # Each item is one change.

    criterion(id: "c", milestone: "1.0").

    # The first item.
    item(id: :first, title: "first", severity: :high) {
      body(text: """
        # not a comment

        two
        """).
    }

    # A note between items, which travels with the next.

    item(id: :second, title: "second", severity: :low).
    tag_name(name: :bug). tag_name(name: :feature).
    item(id: :third, title: "third", severity: :low) { tag(name: :bug). }
  DL

  def statements(*texts) = texts.flat_map { Strata.parse(_1, role: :facts) }.map(&:to_s).sort

  def test_the_split_round_trips_every_item
    plan = Track::Split.plan(AREA, name: "parser.dl")
    assert_equal "Work on the parser.\n\nEach item is one change.\n", plan.readme
    assert_equal %i[first second third], plan.items.map(&:first)
    assert_equal "# The first item.\nitem(id: :first", plan.items[0][1][0, 33]
    assert_equal "# A note between items, which travels with the next.\n\nitem(id: :second, title: \"second\", severity: :low).\n", plan.items[1][1]
    assert_equal "criterion(id: \"c\", milestone: \"1.0\").\n\ntag_name(name: :bug). tag_name(name: :feature).\n", plan.rest
    assert_equal statements(AREA), statements(plan.rest, *plan.items.map(&:last))
  end

  def test_the_split_command
    write("track/parser.dl", AREA)
    split = ->(*files) { [Track::Split.main(files, root: @root, err: (err = StringIO.new)), err.string] }
    assert_equal [0, ""], split.("track/parser.dl")
    assert_equal %w[README.md first.dl second.dl third.dl], Dir.children(File.join(@root, "track/parser")).sort
    assert_equal %i[first second third], Track.check(root: @root).rows(:item).map(&:id).sort
    write("track/parser.dl", AREA)
    assert_equal [0, ""], split.("track/parser.dl")
    write("track/parser.dl", AREA.sub("title: \"second\"", "title: \"2nd\""))
    assert_equal [1, "track-split: track/parser/second.dl: exists with other text; merge it by hand\n"], split.("track/parser.dl")
    assert_includes Track.read(@root, "track/parser/second.dl"), "title: \"second\""
    write("track/parser.dl", AREA + item(:first))
    assert_equal [1, "track-split: track/parser.dl: item first is stated twice\n"], split.("track/parser.dl")
    assert_equal [2, "usage: track-split AREA.dl...\n"], split.("x")
    write("track/x.dl", "item(id: \"../../out\", title: \"t\", severity: :low).\n")
    assert_equal [1, "track-split: track/x.dl: line 1: an item's id is not a symbol\n"], split.("track/x.dl")
    write("track/x.dl", item(:a).chomp + " " + item(:b))
    assert_equal [1, "track-split: track/x.dl: an item shares a line with another statement\n"], split.("track/x.dl")
    outside = File.join(@root, "outside.dl")
    write("track/y.dl", item(:a))
    FileUtils.mkdir_p(File.join(@root, "track/y"))
    File.symlink(outside, File.join(@root, "track/y/a.dl"))
    assert_equal 1, split.("track/y.dl").first
    refute File.exist?(outside)
    File.unlink(File.join(@root, "track/y/a.dl"))
    FileUtils.rm_r(File.join(@root, "track/y"))
    File.symlink(@root, File.join(@root, "track/y"))
    assert_equal [1, "track-split: track/y: is not a directory of the project\n"], split.("track/y.dl")
    # Only an area's file of the facts directory splits: not an item's
    # file, nor a file outside the facts directory.
    write("track/parser/fourth.dl", item(:fourth))
    assert_equal [1, "track-split: track/parser/fourth.dl: is no area's file, track/AREA.dl\n"], split.("track/parser/fourth.dl")
    assert_equal [1, "track-split: track/.dl: is no area's file, track/AREA.dl\n"], split.("track/.dl")
    assert_equal [1, "track-split: x.dl: is no area's file, track/AREA.dl\n"], split.("x.dl")
    assert Track.read(@root, "track/parser/fourth.dl")
    # An area file hard-linked to a file outside the facts is refused,
    # and the file it shares is not rewritten.
    linked = File.join(@root, "linked.dl")
    File.write(linked, AREA)
    File.link(linked, File.join(@root, "track/z.dl"))
    assert_equal [1, "track: track/z.dl is not a regular file of the project\n"], split.("track/z.dl")
    assert_equal AREA, File.read(linked)
  end

  PLAN = "## 0.2: First\n\n**Exit criteria.**\n\n* **wifi.** Wi-Fi works,\n  over two lines.\n* **doom.** Doom starts.\n\n" \
         "After the list.\n\n* **stray.** a bold item after it\n"

  def plan_check(facts, plan: PLAN)
    write("docs/plan.md", plan)
    Track.check(root: project(facts, dir: "docs/track"), facts: "docs/track", extension: TrackPlan::EXTENSION)
  end

  def test_the_extension
    assert_equal %w[doom wifi], plan_check({}).rows(:criterion).map(&:id).sort
    refused = ->(facts, **options) { assert_raises(Track::Error) { plan_check(facts, **options) }.message }
    assert_match(/a facts file may not state criterion, which the extension owns/, refused.({ "a.dl" => "criterion(id: \"x\", milestone: \"0.2\").\n" }))
    # An owned relation stays the extension's with no row from the plan.
    assert_match(/a facts file may not state criterion, which the extension owns/,
                 refused.({ "a.dl" => "criterion(id: \"x\", milestone: \"0.2\").\n" }, plan: "# Plan\n"))
    assert_equal "docs/plan.md:7: an exit criterion without a keyword in a list that has them",
                 refused.({}, plan: PLAN.sub("**doom.** ", ""))
    assert_equal "track: nowhere.md is not a regular file of the project (see of a)",
                 refused.({ "a.dl" => item(:a, "  see(target: \"nowhere.md#x\").\n") })
    assert_equal "track: item a sees a b.md, which is no path[#anchor]",
                 refused.({ "a.dl" => item(:a, "  see(target: \"a b.md\").\n") })
    assert_match(/no row of tag_name begins with its name/, refused.({ "a.dl" => item(:a, "  tag(name: :nope).\n") }))
    assert_equal [:bug], plan_check({ "a.dl" => item(:a, "  tag(name: :bug).\n") }).rows(:tag).map(&:name)
  end
end
