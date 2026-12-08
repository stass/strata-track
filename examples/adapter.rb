# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

# An example adapter, the one the core's tests use; copy it into a
# project and change what differs. It depends on neither the core nor
# Strata.
#
# * trunk: the branch work lands on, "main".
# * criteria(show): the exit criteria in criteria.txt on the trunk, one a
#   line, "ID MILESTONE TEXT"; blank lines and lines opening with "#" are
#   skipped.
# * verdict(gate): a gate hold's name is the gate's log directory, an
#   absolute path, and the gate writes its summary there as gate.out:
#   "commit: SHA" first, one "NAME: passed LOG" or "NAME: FAILED LOG" line
#   per finished step, and "gate: passed" last, after every step. The
#   verdict is :failed when a step failed, :passed when the commit line
#   opens the summary and "gate: passed" closes it, :running for any other
#   summary, and :missing without one. A pass is for the commit named, so
#   a summary without exactly one well-formed commit line never passes.
module TrackAdapter
  CRITERIA = "criteria.txt"
  SUMMARY = "gate.out"
  SUMMARY_BYTES = 1 << 20
  COMMIT = /\Acommit: (\h{40}|\h{64})\z/
  FAILED = /\A\S+: FAILED(?: |\z)/

  module_function

  def trunk = "main"

  def criteria(show)
    show.call(CRITERIA).each_line.with_index(1).filter_map do |line, number|
      next if line.strip.empty? || line.start_with?("#")

      id, milestone, text = line.strip.split(/\s+/, 3)
      raise ArgumentError, "#{CRITERIA}:#{number}: a criterion is ID MILESTONE TEXT" unless text

      [id, milestone, "#{CRITERIA}:#{number}", text]
    end
  end

  def verdict(gate)
    raise ArgumentError, "a gate is named by its log directory's absolute path" unless gate.start_with?("/")

    lines = summary(File.join(gate, SUMMARY))&.lines(chomp: true)&.reject(&:empty?)
    return [:missing, ""] unless lines

    commit = lines.first.to_s[COMMIT, 1] || ""
    commit = "" unless lines.count { _1.start_with?("commit:") } == 1
    return [:failed, commit] if lines.any? { _1.match?(FAILED) }
    return [:passed, commit] if !commit.empty? && lines.last == "gate: passed"

    [:running, commit]
  end

  # The summary's text, at most SUMMARY_BYTES of it, read without
  # following a symbolic link; nil when there is none.
  def summary(path)
    File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      raise ArgumentError, "#{path} is not a regular file" unless file.stat.file?

      text = file.read(SUMMARY_BYTES + 1).to_s
      raise ArgumentError, "#{path} is longer than #{SUMMARY_BYTES} bytes" if text.bytesize > SUMMARY_BYTES

      text.force_encoding(Encoding::UTF_8).scrub("?")
    end
  rescue Errno::ENOENT
    nil
  end
end
