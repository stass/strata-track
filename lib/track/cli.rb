# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

module Track
  # The command: the effects at the edge. It reads the configuration,
  # the store and the world, hands them to the rules and the view, and
  # maps failures to exit statuses: 0 on success, 1 on a refusal, 2 on a
  # usage error. Every message is one line through the line escaper.
  class CLI
    USAGE = <<~TEXT
      usage: track                     print the tick
             track show ID             print one item and what relates to it
             track EDIT [+ EDIT]...    apply the edits as one write
      EDIT is  add RELATION COLUMN=VALUE...  or  drop RELATION COLUMN=VALUE...
    TEXT

    # dir is where git runs; now the clock (a Time).
    def initialize(dir:, out: $stdout, err: $stderr, now: Time.now, git: Git.new(dir:))
      @out = out
      @err = err
      @now = Times.of(now)
      @git = git
    end

    def run(argv)
      case argv
      in [] then out.print(View.new(world_model).tick)
      in ["show", id] then out.print(View.new(world_model).show(symbol(id)))
      in ["-h" | "--help"] then out.print(USAGE)
      in ["add" | "drop", *] then write(Edits.parse(argv))
      else raise UsageError, "#{argv.first}: unknown command; track --help gives the usage"
      end
      0
    rescue Error => e
      complain(e.message)
      e.status
    rescue SystemCallError, IOError, Strata::Error => e
      complain(e.message)
      1
    end

    private

    attr_reader :out, :err, :git, :now

    def complain(message) = message.each_line(chomp: true) { err.puts("track: #{Escape.line(_1)}") }

    def symbol(text)
      name = text.dup.force_encoding(Encoding::UTF_8)
      name.valid_encoding? && name.match?(Edits::NAME) ? name.to_sym : raise(UsageError, "#{text}: an item id is a name")
    end

    # Read once per run, each when first needed.
    def config = @config ||= git.config
    def worktrees = @worktrees ||= git.worktrees
    def store = @store ||= Store.new(config["track.store"], worktrees: worktrees.map(&:path))
    def adapter = @adapter ||= load_adapter(config["track.adapter"], worktrees.first.path)
    def criteria = @criteria ||= adapter.criteria(->(path) { git.show(adapter.trunk, path) })

    # The adapter named relative to the main worktree, which it must lie
    # within; without one, the core's defaults.
    def load_adapter(relative, main)
      return Adapter.new unless relative

      root = File.realpath(main)
      path = File.realpath(File.expand_path(relative, root))
      raise Refusal, "adapter #{relative} lies outside the main worktree #{root}" unless path.start_with?("#{root}/")

      Adapter.new(path)
    rescue Errno::ENOENT, Errno::ENOTDIR
      raise Refusal, "adapter #{relative}: no such file in the main worktree #{main}"
    end

    # The store's model joined with the world, for the tick and show.
    def world_model
      database = Rules.database(store.read, name: store.facts_path)
      gates = database.rows(:held, by: :gate).map(&:name).uniq
      facts = World::Facts.new(
        criteria:,
        refs: git.refs(adapter.trunk),
        worktrees: worktrees.drop(1),
        verdicts: gates.map { |gate| adapter.verdict(gate).then { World::Verdict.new(gate:, state: _1, commit: _2) } },
        now:
      )
      Rules.model(database.with(*World.rows(Rules::PROGRAM, facts)), name: store.facts_path)
    end

    # One write: the edits applied to the store's text under its lock and
    # checked. The adapter is loaded only when a row needs a criterion's
    # text, so a broken adapter blocks no other write.
    def write(edits)
      by_id = -> { criteria.to_h { [_1.id, _1] } }
      store.update do |text|
        database = Edits.apply(Rules.database(text, name: store.facts_path), edits, now:, criteria: by_id)
        Rules.dump(Rules.model(database, name: store.facts_path))
      end
    end
  end
end
