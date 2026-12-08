# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require "digest"

module Track
  # A project's adapter: a Ruby file defining a module TrackAdapter with up
  # to three methods, trunk, criteria(show) and verdict(gate); a missing
  # one takes the core's default. The file is loaded into a namespace of
  # its own. Whatever the adapter raises or returns out of shape is a
  # Refusal naming it, and every string it returns is checked to be one
  # Strata can hold. Criterion ids are unique.
  class Adapter
    DEFAULT_TRUNK = "main"
    STATES = %i[passed failed running missing].freeze
    STRING_BYTES = 65_536

    # The adapter of the file at path, or the core's defaults without one.
    def initialize(path = nil)
      @path = path || "(none)"
      @adapter = path && guard { load_module(path) }
      freeze
    end

    # The digest a criterion's text is joined on: the first 16 hexadecimal
    # digits of the SHA-256 of the text with every run of whitespace made
    # one space and none at either end, so rewrapping changes nothing.
    def self.digest(text) = Digest::SHA256.hexdigest(text.split.join(" "))[0, 16]

    attr_reader :path

    def trunk
      name = string(call(:trunk) { DEFAULT_TRUNK }, "trunk")
      refuse("trunk #{name.inspect} is not a branch name") unless name.match?(%r{\A[A-Za-z0-9_][A-Za-z0-9_./-]*\z})
      name
    end

    # The criteria, each with the digest of its text. show.call(path) gives
    # a file's text on the trunk.
    def criteria(show)
      rows = call(:criteria, show) { [] }
      refuse("criteria returned #{rows.class}, not an Array") unless rows.is_a?(Array)
      criteria = rows.map do |row|
        refuse("a criterion is not [id, milestone, location, text]") unless row.is_a?(Array) && row.size == 4
        id, milestone, at, text = row
        refuse("the text of criterion #{id.inspect} is not a String") unless text.is_a?(String)
        World::Criterion.new(id: string(id, "id"), milestone: string(milestone, "milestone"), at: string(at, "location"),
                             text: Adapter.digest(text.dup.force_encoding(Encoding::UTF_8).scrub))
      end
      twice = criteria.map(&:id).tally.select { _2 > 1 }.keys
      refuse("criterion #{twice.join(', ')} is given more than once") unless twice.empty?
      criteria
    end

    def verdict(gate)
      result = call(:verdict, gate) { return [:unknown, ""] }

      case result
      in [Symbol => state, String => commit] if STATES.include?(state)
        [state, string(commit, "commit")]
      else
        refuse("verdict(#{gate.inspect}) returned #{result.inspect[0, 80]}, not [STATE, COMMIT]")
      end
    end

    private

    def load_module(path)
      namespace = Module.new
      Kernel.load(path, namespace)
      found = namespace.const_defined?(:TrackAdapter, false) && namespace.const_get(:TrackAdapter, false)
      refuse("defines no module TrackAdapter") unless found.is_a?(Module)
      found
    end

    def call(name, *args)
      return yield unless @adapter.respond_to?(name)

      guard { @adapter.public_send(name, *args) }
    end

    # The adapter's own failures become a Refusal naming it; the core's
    # (a git command the show callback ran) pass through as they are.
    def guard
      yield
    rescue Track::Error
      raise
    rescue StandardError, ScriptError => e
      refuse(e.message.lines.first.to_s.chomp)
    end

    def string(value, what)
      refuse("#{what} is a #{value.class}, not a String") unless value.is_a?(String)
      text = value.dup.force_encoding(Encoding::UTF_8)
      refuse("#{what} is not valid UTF-8") unless text.valid_encoding?
      refuse("#{what} holds a control character") if text.match?(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/)
      refuse("#{what} is longer than #{STRING_BYTES} bytes") if text.bytesize > STRING_BYTES
      text
    end

    def refuse(message) = raise(Refusal, "adapter #{path}: #{message}")
  end
end
