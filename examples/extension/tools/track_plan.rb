# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

# The project's extension of the tracker (README.md, "The extension
# point"), as erXos's tracker has it: the criterion rows are the keywords
# of docs/plan.md's exit criteria, stated beside the rules so no facts
# file can invent one, and an item may link the document it concerns
# with see, which the project's link check judges.
module TrackPlan
  PLAN = "docs/plan.md"
  # A plan line that opens a criterion, and the bold keyword it may open with.
  CRITERION = /\A\* /
  KEYWORD = /\A\* \*\*([a-z][a-z0-9-]*)\.\*\*/
  LEAD_IN = "**Exit criteria.**"

  Criterion = Data.define(:id, :milestone, :line)

  module_function

  # The plan's criteria, in one pass over its lines. Three things change
  # as it goes: the milestone, named by the last "## " heading up to its
  # colon; whether the lead-in was just seen, which only blank lines may
  # follow before its list; and the list being read, which runs through
  # criteria, their indented continuations and blank lines, and ends at
  # any other line. A list is tracked when one of its criteria opens with
  # a keyword, and then all must.
  def criteria(text)
    milestone = nil
    lead_in = false
    current = nil
    lists = []
    text.each_line.with_index(1) do |line, number|
      if line.start_with?("## ")
        milestone = line.delete_prefix("## ").split(":", 2).first.to_s.strip
        lead_in = false
        current = nil
      elsif line.start_with?(LEAD_IN)
        lead_in = true
        current = nil
      elsif line.match?(CRITERION) && (lead_in || current)
        lists << (current = []) if current.nil?
        lead_in = false
        current << Criterion.new(id: line[KEYWORD, 1], milestone:, line: number)
      elsif !line.strip.empty? && !line.match?(/\A[ \t]/)
        lead_in = false
        current = nil
      end
    end
    lists.select { |list| list.any?(&:id) }.flat_map { keyed(_1) }
  end

  def keyed(list)
    missing = list.find { _1.id.nil? }
    raise Track::Error, "#{PLAN}:#{missing.line}: an exit criterion without a keyword in a list that has them" if missing
    raise Track::Error, "#{PLAN}:#{list.first.line}: exit criteria under no milestone heading" if list.first.milestone.nil?

    list
  end

  def statements(root) =
    criteria(Track.read(root, PLAN)).map { Track.fact(:criterion, id: _1.id, milestone: _1.milestone) }

  # A see target: names, one or more, separated by slashes, then an
  # optional anchor.
  SEE = %r{\A(?<path>[\w.-]+(?:/[\w.-]+)*)(?:#(?<anchor>[\w-]+))?\z}

  # Each see target must be of SEE form and its path a regular file of
  # the project. erXos calls its own link checker here, which also checks
  # the anchor against the document's headings.
  def findings(model, root)
    model.rows(:see).filter_map do |see|
      form = SEE.match(see.target) or next "track: item #{see.item} sees #{see.target}, which is no path[#anchor]"
      Track.read(root, form[:path])
      nil
    rescue Track::Error => e
      "#{e.message} (see of #{see.item})"
    end
  end

  # The project's tags, the kinds of open work it names, and see.
  RULES = <<~DL
    tag_name(name: :major_initiative). tag_name(name: :stopgap_replacement).
    tag_name(name: :bug).              tag_name(name: :security_residual).
    tag_name(name: :planned_feature).
    relation see(item: item, target: string).
  DL

  EXTENSION = Track::Extension.new(rules: RULES, statements: method(:statements), findings: method(:findings))
end
