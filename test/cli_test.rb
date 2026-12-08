# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require_relative "helper"
require "tmpdir"
require "fileutils"
require "open3"
require "stringio"

# The command on a temporary repository and store, with the example
# adapter. Each case names the seeded fault that makes it fail.
class CLITest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  STRATA = $LOAD_PATH.find { File.exist?(File.join(_1, "strata.rb")) }
  CRITERIA = "wifi m1 Wi-Fi joins pass\nssh m1 SSH works\n"

  def setup
    @tmp = File.realpath(Dir.mktmpdir("track-test"))
    @repo = File.join(@tmp, "repo")
    @store = File.join(@tmp, "store")
    Dir.mkdir(@store)
    git_in(@tmp, "init", "-q", "-b", "main", @repo)
    FileUtils.mkdir_p(File.join(@repo, "tools"))
    FileUtils.cp(File.join(ROOT, "examples", "adapter.rb"), File.join(@repo, "tools", "adapter.rb"))
    File.write(File.join(@repo, "criteria.txt"), CRITERIA)
    git("add", ".")
    commit("initial")
    git("config", "track.store", @store)
    git("config", "track.adapter", "tools/adapter.rb")
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def git_in(dir, *args)
    out, err, status = Open3.capture3("git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{err}" unless status.success?

    out
  end

  def git(*args) = git_in(@repo, *args)
  def commit(message) = git("commit", "-q", "--allow-empty", "-m", message)
  def facts = File.binread(File.join(@store, "facts.dl"))

  # Runs the command in dir; returns [status, out, err].
  def track(*argv, dir: @repo, git: nil)
    out = StringIO.new
    err = StringIO.new
    cli = git ? Track::CLI.new(dir:, out:, err:, git:) : Track::CLI.new(dir:, out:, err:)
    [cli.run(argv), out.string, err.string]
  end

  def track!(*argv)
    status, out, err = track(*argv)
    assert_equal(0, status, err)
    out
  end

  def test_the_file_call_investigation
    track!("add", "item", "id=file_calls", "title=File calls take 50 to 200 times Linux's")
    track!(*%w[add item id=fc_data_stat], "title=The /data stat is most of a call", *%w[+ add under item=fc_data_stat of=file_calls +
             add test item=fc_data_stat], "by=the rows before and after package 3")
    track!(*%w[add state item=fc_data_stat is=refuted], "by=package 3, 134.8 to 129.8 us")
    out = track!
    assert_match(/^Issues\n  file_calls +open, needs ideas +File calls/, out)
    assert_match(/^    fc_data_stat +refuted: package 3, 134.8 to 129.8 us\n +The \/data stat/, out)
    assert_match(/fc_data_stat/, track!("show", "file_calls"))
  end

  # Fault: delete waits_on_itself.
  def test_a_refused_write_leaves_the_store_byte_identical
    track!(*%w[add item id=a title=A + add item id=b title=B])
    before = facts
    status, _, err = track(*%w[add needs item=a on=b + add needs item=b on=a])
    assert_equal(1, status)
    assert_match(/waits_on_itself/, err)
    assert_equal(before, facts)
    assert_equal(1, track(*%w[add item id=a title=A]).first)
    assert_equal(before, facts)
  end

  def test_usage_errors
    assert_equal(2, track("frob").first)
    assert_equal(2, track(*%w[add nosuch id=a]).first)
    assert_equal(2, track(*%w[add item id=a title=A colour=red]).first)
    assert_equal(2, track(*%w[add item id=A title=A]).first)
    assert_equal(2, track(*%w[add item id=a title=A + add held item=a by=agent name=n since=yesterday]).first)
    status, _, err = track(*%w[add item id=a title=A + add held item=a by=agent name=n + drop held item=a])
    assert_equal(2, status)
    assert_match(/a drop of held gives name/, err)
    assert_equal(2, track(*%w[add clock now=2026-12-07 stale_before=2026-12-07]).first)
  end

  # Fault: leave text out of covered; give serves no default text.
  def test_criteria_from_the_adapter
    track!("add", "current", "milestone=m1")
    assert_match(/^Criteria\n  ssh \(m1\) unheld: criteria.txt:2\n  wifi \(m1\) unheld: criteria.txt:1$/, track!)
    track!(*%w[add item id=w title=W + add serves item=w criterion=wifi])
    refute_match(/wifi/, track![/^Criteria\n.*/m])
    status, _, err = track(*%w[add serves item=w criterion=nope])
    assert_equal([1, "track: add serves item=w criterion=nope: the adapter gives no criterion nope\n"], [status, err])
    File.write(File.join(@repo, "criteria.txt"), "wifi m1 Wi-Fi joins pass all tests\n")
    git("commit", "-q", "-am", "reword")
    assert_match(/wifi changed since its row was written/, track!)
  end

  # Faults: accept a "gate: passed" line anywhere; pass without a commit
  # line; drop ref(name: b, tip: c) from the passed rule.
  def test_gate_verdicts_from_the_example_adapter
    git("branch", "work")
    git("checkout", "-q", "work")
    commit("work")
    tip = git("rev-parse", "work").chomp
    gate = File.join(@tmp, "gate")
    Dir.mkdir(gate)
    track!(*%w[add item id=w title=W + add branch item=w name=work + add complete item=w + add held item=w by=gate],
           "name=#{gate}")
    verdict = lambda do |summary|
      summary ? File.write(File.join(gate, "gate.out"), summary) : FileUtils.rm_f(File.join(gate, "gate.out"))
      track![/^Gates\n.*?^    (gate [^\n]*)/m, 1]
    end
    assert_equal("gate #{gate}: missing", verdict.(nil))
    assert_equal("gate #{gate}: passed", verdict.("commit: #{tip}\ncheck: passed log\ngate: passed\n"))
    assert_equal("gate #{gate}: running", verdict.("check: passed log\ngate: passed\n"))
    assert_equal("gate #{gate}: running", verdict.("commit: #{tip}\ngate: passed\nqemu: passed log\n"))
    assert_equal("gate #{gate}: running", verdict.("commit: #{tip}\ncheck: passed log\n"))
    assert_equal("gate #{gate}: failed", verdict.("commit: #{tip}\ncheck: FAILED log\ngate: passed\n"))
    assert_equal("gate #{gate}: outdated", verdict.("commit: #{'0' * 40}\ngate: passed\n"))
    verdict.(nil)
    File.symlink(File.join(@tmp, "elsewhere"), File.join(gate, "gate.out"))
    assert_match(/\Agate #{Regexp.escape(gate)}: unknown \(no verdict: .+\)\z/, track![/^Gates\n.*?^    (gate [^\n]*)/m, 1])
  end

  # Fault: let a raising verdict refuse the tick; show the gate as
  # passed, or running, instead of unknown; leave the reason unescaped.
  def test_a_verdict_that_raises_makes_that_gate_unknown
    File.write(File.join(@repo, "tools", "adapter.rb"), <<~RUBY)
      module TrackAdapter
        def self.verdict(gate) = gate == "bad" ? raise("no luck \\e[31mred\\nsecond line") : [:running, ""]
      end
    RUBY
    git("branch", "ba")
    git("branch", "bb")
    track!(*%w[add item id=a title=A + add branch item=a name=ba + add held item=a by=gate name=bad
               + add item id=b title=B + add branch item=b name=bb + add held item=b by=gate name=good])
    status, out, err = track
    assert_equal([0, ""], [status, err])
    assert_match(/^Gates\n(.*\n)*?    gate bad: unknown \(no verdict: no luck \\x1B\[31mred\)$/, out)
    assert_match(/^    gate good: running$/, out)
    assert_equal(0, track("show", "a")[0])
  end

  # Fault: build the reason with a plain String#lines on the message.
  def test_an_odd_verdict_failure_is_still_one_gate
    File.write(File.join(@repo, "tools", "adapter.rb"), <<~RUBY)
      module TrackAdapter
        def self.verdict(gate) = gate == "binary" ? raise("bad \\xFF byte".b) : [:bogus, ""]
      end
    RUBY
    git("branch", "ba")
    git("branch", "bb")
    track!(*%w[add item id=a title=A + add branch item=a name=ba + add held item=a by=gate name=binary
               + add item id=b title=B + add branch item=b name=bb + add held item=b by=gate name=shape])
    status, out, err = track
    assert_equal([0, ""], [status, err])
    assert_match(/gate binary: unknown \(no verdict: bad \u{FFFD} byte\)$/, out)
    assert_match(/gate shape: unknown \(no verdict: verdict\("shape"\) returned /, out)
  end

  # Fault: let the adapter's own Track::Error pass through as the core's,
  # or let its exit (or a stack overflow, which is no StandardError) end
  # the run.
  def test_a_verdict_cannot_end_the_run
    File.write(File.join(@repo, "tools", "adapter.rb"), <<~RUBY)
      module TrackAdapter
        def self.verdict(gate)
          case gate
          when "quits" then exit 3
          when "mine" then raise Track::Refusal, "the adapter's refusal"
          when "deep" then raise SystemStackError, "stack level too deep"
          when "odd" then [Object.new.tap { |o| def o.inspect = raise("no inspect") }]
          else [:running, ""]
          end
        end
      end
    RUBY
    edits = %w[quits mine deep odd good].flat_map do |name|
      git("branch", "b#{name}")
      ["+", "add", "item", "id=#{name}", "title=T", "+", "add", "branch", "item=#{name}", "name=b#{name}",
       "+", "add", "held", "item=#{name}", "by=gate", "name=#{name}"]
    end
    track!(*edits.drop(1))
    status, out, err = track
    assert_equal([0, ""], [status, err])
    assert_match(/^    gate quits: unknown \(no verdict: called exit with status 3\)$/, out)
    assert_match(/^    gate mine: unknown \(no verdict: the adapter's refusal\)$/, out)
    assert_match(/^    gate deep: unknown \(no verdict: stack level too deep\)$/, out)
    assert_match(/^    gate odd: unknown \(no verdict: no inspect\)$/, out)
    assert_match(/^    gate good: running$/, out)
  end

  # Fault: let an exit in the adapter's trunk end the run with its own
  # status and no word.
  def test_an_adapter_that_exits_is_refused
    File.write(File.join(@repo, "tools", "adapter.rb"), "module TrackAdapter\n  def self.trunk = exit(0)\nend\n")
    assert_equal([1, "", "track: adapter #{@repo}/tools/adapter.rb: called exit with status 0\n"], track)
  end

  # Fault: compare the paths without resolving them.
  def test_the_store_is_never_inside_a_worktree

    inside = File.join(@repo, "store")
    Dir.mkdir(inside)
    git("config", "track.store", inside)
    assert_equal([1, "", "track: tracker store #{inside} is inside worktree #{@repo}\n"], track)
    linked = File.join(@tmp, "linked")
    git("worktree", "add", "-q", "-b", "side", linked)
    Dir.mkdir(File.join(linked, "store"))
    git("config", "track.store", File.join(linked, "store"))
    assert_match(/is inside worktree #{linked}/, track[2])
    File.symlink(File.join(linked, "store"), File.join(@tmp, "link"))
    git("config", "track.store", File.join(@tmp, "link"))
    assert_match(/is inside worktree #{linked}/, track[2])
    git("config", "track.store", File.join(@tmp, "nowhere"))
    assert_match(/no tracker store/, track[2])
    git("config", "--unset", "track.store")
    assert_match(/no tracker store/, track[2])
  end

  def test_store_files_must_be_regular
    File.write(File.join(@tmp, "real.dl"), "")
    File.symlink(File.join(@tmp, "real.dl"), File.join(@store, "facts.dl"))
    assert_equal([1, "", "track: #{@store}/facts.dl is a symbolic link, not a regular file\n"], track)
    File.unlink(File.join(@store, "facts.dl"))
    Dir.mkdir(File.join(@store, "lock"))
    assert_match(/lock is a directory, not a regular file/, track(*%w[add item id=a title=A])[2])
  end

  # Fault: write without taking the lock.
  def test_a_write_waits_for_the_lock
    track!(*%w[add item id=a title=A])
    File.open(File.join(@store, "lock")) do |lock|
      lock.flock(File::LOCK_EX)
      writer = Thread.new { track(*%w[add item id=b title=B]) }
      sleep 0.3
      assert(writer.alive?, "the write went ahead without the lock")
      lock.flock(File::LOCK_UN)
      assert_equal(0, writer.value.first)
    end
    assert_match(/item\(id: :b/, facts)
  end

  # Fault: write facts.dl in place.
  def test_a_failed_write_leaves_the_store_byte_identical
    track!(*%w[add item id=a title=A])
    before = facts
    failing = Class.new(Track::Store) do
      def fill(file, text)
        file.write(text[0, 3])
        raise IOError, "disk full"
      end
    end
    store = failing.new(@store, worktrees: [@repo])
    assert_raises(IOError) { store.update { "item(id: :z, title: \"Z\").\n" } }
    assert_equal(before, facts)
    track!(*%w[add item id=b title=B])
  end

  # Counts git processes. Fault: read each item's branch with its own
  # git call.
  class CountingGit < Track::Git
    attr_reader :log

    def run(*args, **)
      (@log ||= []) << args.first
      super
    end
  end

  def test_a_tick_runs_a_fixed_number_of_processes
    counts = [1, 50].map do |n|
      edits = (1..n).flat_map { ["+", "add", "item", "id=i#{_1}", "title=I#{_1}", "+", "add", "branch", "item=i#{_1}", "name=b#{_1}"] }
      track!(*edits.drop(1))
      git_runner = CountingGit.new(dir: @repo)
      assert_equal(0, track(git: git_runner).first)
      FileUtils.rm_f(File.join(@store, "facts.dl"))
      git_runner.log
    end
    assert_equal(%w[config worktree cat-file for-each-ref], counts.first)
    assert_equal(counts.first, counts.last)
  end

  def test_an_adapter_that_raises_is_named
    File.write(File.join(@repo, "tools", "adapter.rb"), "module TrackAdapter\n  def self.trunk = raise(\"no trunk\")\nend\n")
    assert_equal([1, "", "track: adapter #{@repo}/tools/adapter.rb: no trunk\n"], track)
    git("config", "track.adapter", "../outside.rb")
    File.write(File.join(@tmp, "outside.rb"), "")
    assert_match(/lies outside the main worktree/, track[2])
  end

  def test_the_command_runs_as_a_program
    out, err, status = Open3.capture3(RbConfig.ruby, "-I", STRATA, File.join(ROOT, "exe", "track"),
                                      "add", "item", "id=a", "title=A", chdir: @repo)
    assert(status.success?, err)
    assert_empty(out)
    out, = Open3.capture3(RbConfig.ruby, "-I", STRATA, File.join(ROOT, "exe", "track"), chdir: @repo)
    assert_match(/^Ready\n  a +open +A$/, out)
  end
end
