# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require "minitest/autorun"
require "shellwords"
require "track"

# Builds stores and models the way the command does, without files: each
# write parses its edits, applies them and checks the result, and a model
# joins the store with world rows stated directly.
module TrackHelper
  NOW = 202_612_071_200
  NAME = "facts.dl"

  def database(text) = Track::Rules.database(text, name: NAME)

  # The store's text after one write of the edits in line onto text.
  def write(text, line, criteria: {}, now: NOW)
    edits = Track::Edits.parse(Shellwords.split(line))
    applied = Track::Edits.apply(database(text), edits, now:, criteria: -> { criteria })
    Track::Rules.dump(Track::Rules.model(applied, name: NAME))
  end

  # The store after each write in turn.
  def store(*lines, criteria: {}) = more("", *lines, criteria:)

  def more(text, *lines, criteria: {}) = lines.reduce(text) { |current, line| write(current, line, criteria:) }

  def refusal(text, line, criteria: {})
    assert_raises(Track::Refusal) { write(text, line, criteria:) }.message
  end

  def model(text, criteria: [], refs: [], worktrees: [], verdicts: [], now: NOW)
    facts = Track::World::Facts.new(criteria:, refs:, worktrees:, verdicts:, now:)
    Track::Rules.model(database(text).with(*Track::World.rows(Track::Rules::PROGRAM, facts)), name: NAME)
  end

  def tick(text, **world) = Track::View.new(model(text, **world)).tick

  def ids(model, relation, **pattern) = model.rows(relation, **pattern).map(&:item).uniq

  def criterion(id, text, milestone: "m1")
    Track::World::Criterion.new(id:, milestone:, at: "criteria.txt:1", text: Track::Adapter.digest(text))
  end

  def ref(name, ahead:, tip: "a" * 40) = Track::World::Ref.new(name:, tip:, ahead:)
end
