# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require_relative "helper"

# The rules of track.dl, through the write path and the views. Each case
# names the seeded fault that makes it fail.
class RulesTest < Minitest::Test
  include TrackHelper

  ISSUE = 'add item id=iss title="An issue"'

  def idea(id) = "add item id=#{id} title=\"Idea #{id}\" + add under item=#{id} of=iss + add test item=#{id} by=\"test #{id}\""

  # Fault: delete waits_on_itself.
  def test_a_dependency_cycle_is_refused_and_the_store_unchanged
    text = store("add item id=a title=A + add item id=b title=B")
    message = refusal(text, "add needs item=a on=b + add needs item=b on=a")
    assert_match(/waits_on_itself/, message)
  end

  # Fault: delete the third waits rule.
  def test_an_item_that_needs_its_own_stream_is_refused
    text = store("add item id=s title=S + add item id=w title=W + add under item=w of=s")
    assert_match(/waits_on_itself/, refusal(text, "add needs item=w on=s"))
  end

  # Fault: delete under_itself.
  def test_a_cycle_of_belonging_is_refused
    text = store("add item id=a title=A + add item id=b title=B")
    assert_match(/under_itself/, refusal(text, "add under item=a of=b + add under item=b of=a"))
  end

  # Fault: change the bound to 1200.
  def test_titles_are_at_most_120_characters
    store("add item id=a title=#{'x' * 120}")
    assert_match(/long_title/, refusal("", "add item id=a title=#{'x' * 121}"))
  end

  # Fault: delete idea_without_issue.
  def test_an_idea_needs_an_issue
    assert_match(/idea_without_issue/, refusal("", 'add item id=a title=A + add test item=a by=t'))
  end

  # Fault: delete state_misfits.
  def test_states_fit_ideas_and_work
    text = store(ISSUE, idea(:i), "add item id=w title=W")
    assert_match(/state_misfits/, refusal(text, "add state item=i is=done by=x"))
    assert_match(/state_misfits/, refusal(text, "add state item=w is=refuted by=x"))
    store(ISSUE, idea(:i), "add item id=w title=W", "add state item=i is=dropped by=x + add state item=w is=dropped by=y")
  end

  # Fault: delete the second parked rule.
  def test_holds_need_an_active_item
    text = store(ISSUE, idea(:i), "add item id=w title=W + add under item=w of=iss")
    assert_match(/held_not_active/, refusal(more(text, "add state item=i is=refuted by=r"), "add held item=i by=agent name=a1"))
    deferred = more(text, "add state item=iss is=deferred by=later")
    assert_match(/held_not_active/, refusal(deferred, "add held item=iss by=user name=chat"))
    assert_match(/held_not_active/, refusal(deferred, "add held item=w by=agent name=a1"))
  end

  # Fault: delete complete_while_agent_holds.
  def test_complete_needs_the_agent_hold_dropped
    text = store("add item id=w title=W + add branch item=w name=b + add held item=w by=agent name=a1")
    assert_match(/complete_while_agent_holds/, refusal(text, "add complete item=w"))
    more(text, "drop held item=w name=a1 + add complete item=w")
  end

  # Fault: delete gate_without_branch.
  def test_a_gate_hold_needs_a_branch
    assert_match(/gate_without_branch/, refusal("", "add item id=w title=W + add held item=w by=gate name=/g"))
  end

  # Fault: drop the pending conditions from branch_shared.
  def test_two_pending_items_cannot_share_a_branch
    text = store("add item id=a title=A + add branch item=a name=b + add item id=c title=C")
    assert_match(/branch_shared/, refusal(text, "add branch item=c name=b"))
    more(text, "add state item=a is=done by=abc123", "add branch item=c name=b")
  end

  # Fault: delete superseded_without_successor.
  def test_superseded_names_its_successor
    text = store("add item id=a title=A + add item id=b title=B")
    assert_match(/superseded_without_successor/, refusal(text, "add state item=a is=superseded by=x"))
    assert_match(/not in its domain/, refusal(text, "add state item=a is=superseded by=x + add replaced item=a by=nobody"))
    more(text, "add state item=a is=superseded by=x + add replaced item=a by=b")
  end

  # Fault: delete pending_under_closed.
  def test_closing_an_issue_needs_its_ideas_closed
    text = store(ISSUE, idea(:i))
    assert_match(/pending_under_closed/, refusal(text, "add state item=iss is=done by=r"))
    more(text, "add state item=i is=refuted by=r", "add state item=iss is=dropped by=r")
  end

  # Fault: remove lone per item from held.
  def test_one_holder_and_a_hand_over
    text = store("add item id=w title=W + add held item=w by=agent name=a1")
    assert_match(/held holds 2 rows/, refusal(text, "add held item=w by=agent name=a2"))
    more(text, "drop held item=w name=a1 + add held item=w by=agent name=a2")
    assert_match(/not in its domain/, refusal(store("add item id=v title=V"), "add held item=v by=robot name=r"))
  end

  # Fault: let a held drop match without name.
  def test_a_writer_that_lost_its_hold_is_refused
    text = store(ISSUE, "add item id=w title=W + add under item=w of=iss + add branch item=w name=b",
                 "add held item=w by=agent name=a1", "drop held item=w name=a1 + add held item=w by=agent name=a2")
    assert_match(/matches nothing/, refusal(text, "drop held item=w name=a1 + add complete item=w"))
    assert_raises(Track::UsageError) { write(text, "drop held item=w + add complete item=w") }
    more(text, idea(:fresh))
  end

  # The eight closing states, each through a dependant. Fault: give
  # refuted the dependency met.
  def test_each_state_and_its_effect_on_a_dependant
    expected = { deferred: :waits, done: :met, confirmed: :met, implemented: :met,
                 dropped: :broken, superseded: :broken, refuted: :broken, inconclusive: :broken }
    expected.each do |state, effect|
      target = %i[confirmed implemented refuted inconclusive].include?(state) ? idea(:x) : "add item id=x title=X"
      extra = state == :superseded ? " + add replaced item=x by=z" : ""
      text = store(ISSUE, target, "add item id=z title=Z + add item id=y title=Y + add needs item=y on=x",
                   "add state item=x is=#{state} by=\"evidence #{state}\"#{extra}")
      m = model(text)
      case effect
      when :met then assert_includes(ids(m, :ready), :y, state)
      when :waits then assert_equal([:x], m.rows(:waits_first, item: :y).map(&:on), state)
      when :broken
        assert_equal([state], m.rows(:broken, item: :y).map(&:as), state)
        assert_includes(View.new(m).tick, "needs x, #{state}: evidence #{state}")
      end
      refute_includes(ids(m, :ready), :y, state) unless effect == :met
    end
  end

  View = Track::View

  # A broken dependency stays until someone decides; reopening makes it
  # wait again.
  def test_a_broken_dependency_stays_visible_until_reopened
    text = store(ISSUE, idea(:sae), "add item id=join title=Join + add under item=join of=iss + add needs item=join on=sae",
                 "add state item=sae is=refuted by=\"record r1\"")
    assert_includes(tick(text), "join: needs sae, refuted: record r1")
    reopened = more(text, "drop state item=sae")
    assert_empty(model(reopened).rows(:broken).to_a)
    assert_equal([:sae], model(reopened).rows(:waits_first, item: :join).map(&:on))
  end

  # Fault: delete not hopeful.
  def test_an_issue_with_every_idea_failed_needs_ideas
    text = store(ISSUE, idea(:a), idea(:b), "add state item=a is=refuted by=r")
    refute_includes(ids(model(text), :needs_ideas), :iss)
    failed = more(text, "add state item=b is=dropped by=r")
    assert_includes(ids(model(failed), :needs_ideas), :iss)
    assert_includes(tick(failed), "needs ideas")
    refute_includes(ids(model(more(text, "add state item=b is=confirmed by=r")), :needs_ideas), :iss)
  end

  # Ideas are listed under their issue, closed ones included. Fault:
  # drop ready from untested.
  def test_ideas_under_an_issue
    text = store(ISSUE, idea(:a), idea(:b), idea(:c), "add item id=w title=W + add under item=w of=iss",
                 "add state item=a is=refuted by=\"package 3\"", "add held item=b by=agent name=b1",
                 "add state item=w is=done by=abc")
    m = model(text)
    assert_equal([:c], ids(m, :untested))
    out = View.new(m).tick
    issues = out[/\AIssues\n(.*?)\n(?=[A-Z])/m, 1]
    assert_match(/^  iss +open +An issue$/, issues)
    assert_match(/^    a +refuted: package 3 +Idea a$/, issues)
    assert_match(/^    b +agent b1 +Idea b$/, issues)
    assert_match(/^    c +untested: test c +Idea c$/, issues)
    assert_match(/^    1 done$/, issues)
    assert_match(/^Ready\n  c \(untested\)$/, out)
  end

  # Fault: drop ref(name: b, tip: c) from the passed rule.
  def test_gate_verdicts
    text = store("add item id=w title=W + add branch item=w name=b + add complete item=w + add held item=w by=gate name=/g")
    verdict = ->(state, commit) { [Track::World::Verdict.new(gate: "/g", state:, commit:)] }
    tip = "c" * 40
    gating = ->(v) { model(text, refs: [ref("b", ahead: 1, tip:)], verdicts: v).rows(:gating).map(&:is) }
    assert_equal([:passed], gating.(verdict.(:passed, tip)))
    assert_equal([:outdated], gating.(verdict.(:passed, "d" * 40)))
    assert_equal([:running], gating.(verdict.(:running, "")))
    assert_equal([:unknown], gating.(verdict.(:unknown, "")))
  end

  # Fault: drop complete from to_gate.
  def test_an_unfinished_hand_back_is_ready
    text = store("add item id=w title=W + add branch item=w name=b")
    assert_equal([:w], ids(model(text, refs: [ref("b", ahead: 2)]), :ready))
    assert_equal([:w], ids(model(text, refs: [ref("b", ahead: 0)]), :ready))
    complete = more(text, "add complete item=w")
    assert_equal([:w], ids(model(complete, refs: [ref("b", ahead: 2)]), :to_gate))
    assert_equal([:w], ids(model(complete, refs: [ref("b", ahead: 0)]), :landed))
    assert_equal([:w], ids(model(complete), :gone))
  end

  # Fault: leave text out of covered.
  def test_criteria_follow_their_words
    words = "Wi-Fi joins pass\n  their tests"
    given = { "wifi" => criterion("wifi", words) }
    text = store("add item id=w title=W + add serves item=w criterion=wifi + add current milestone=m1", criteria: given)
    assert_empty(model(text, criteria: [criterion("wifi", "Wi-Fi joins  pass their\ttests")]).rows(:unheld).to_a)
    changed = model(text, criteria: [criterion("wifi", "Wi-Fi joins pass all tests")])
    assert_equal(["wifi"], changed.rows(:changed).map(&:criterion))
    assert_equal(["wifi"], changed.rows(:unheld).map(&:criterion))
    assert_match(/no criterion nope/, refusal(text, "add serves item=w criterion=nope", criteria: given))
  end

  # Fault: drop current(milestone: m) from unheld.
  def test_unheld_criteria_of_current_milestones
    world = [criterion("a", "A", milestone: "m1"), criterion("b", "B", milestone: "m2")]
    given = world.to_h { [_1.id, _1] }
    text = store("add current milestone=m1")
    assert_equal(["a"], model(text, criteria: world).rows(:unheld).map(&:criterion))
    assert_includes(tick(text, criteria: world), "a (m1) unheld: criteria.txt:1")
    met = more(text, "add met criterion=a by=\"record\"", criteria: given)
    assert_empty(model(met, criteria: world).rows(:unheld).to_a)
  end

  # Fault: flip d < n.
  def test_promises_and_their_dates
    text = store("add item id=p title=P + add promised item=p + add item id=q title=Q + add promised item=q",
                 "add due item=q at=2026-12-06")
    m = model(text)
    assert_equal([:q], ids(m, :overdue))
    refute_includes(ids(model(more(text, "drop due item=q + add due item=q at=2026-12-08")), :overdue), :q)
    assert_match(/^Promised\n  p: no date\n  q: due 2026-12-06T23:59, overdue$/, View.new(m).tick)
  end

  # Fault: delete k != :user.
  def test_stale_holds
    text = store("add item id=a title=A + add held item=a by=agent name=a1 since=2026-12-07T05:59",
                 "add item id=u title=U + add held item=u by=user name=chat since=2026-12-01")
    assert_equal([:a], ids(model(text), :stale))
  end

  # Fault: let named take closed items.
  def test_stray_worktrees
    text = store("add item id=a title=A + add branch item=a name=old", "add state item=a is=done by=abc")
    trees = [Track::World::Worktree.new(path: "/w/old", branch: "old"), Track::World::Worktree.new(path: "/w/d", branch: "")]
    assert_equal(%w[/w/d /w/old], model(text, worktrees: trees).rows(:stray).map(&:path))
  end

  # Fault: read a date alone as 00:00.
  def test_time_values
    text = store("add item id=a title=A + add held item=a by=agent name=a1")
    assert_equal(NOW, model(text).fetch(:held, item: :a).since)
    assert_equal(202_612_082_359, Track::Times.parse("2026-12-08"))
    assert_raises(Track::UsageError) { Track::Times.parse("2026-02-30") }
  end

  # Nothing pending is hidden: every pending item's title prints exactly
  # once, whatever its state, holder, branch and parent. Faults: delete
  # the gone rule; print titles in every section.
  def test_every_pending_item_appears_once
    lines = [ISSUE, "add item id=q title=Q + add item id=dep title=Dep"]
    variants = {
      plain: "", held_agent: "+ add held item=%s by=agent name=n%s", held_user: "+ add held item=%s by=user name=c%s",
      deferred: "+ add state item=%s is=deferred by=later", blocked: "+ add needs item=%s on=dep",
      branch_none: "+ add branch item=%s name=none%s", branch_open: "+ add branch item=%s name=open%s",
      to_gate: "+ add branch item=%s name=ahead%s + add complete item=%s",
      landed: "+ add branch item=%s name=at%s + add complete item=%s",
      gate: "+ add branch item=%s name=ahead%s + add complete item=%s + add held item=%s by=gate name=/g%s"
    }
    refs = []
    variants.each do |kind, extra|
      [nil, :iss].each do |parent|
        id = "#{kind}_#{parent || 'top'}"
        lines << "add item id=#{id} title=\"T #{id}\" #{format(extra, *[id] * extra.scan('%s').size)}#{" + add under item=#{id} of=#{parent}" if parent}"
        refs << ref("open#{id}", ahead: 0) << ref("ahead#{id}", ahead: 3) << ref("at#{id}", ahead: 0)
      end
    end
    text = store(*lines)
    gates = Track::Rules.database(text, name: "f").rows(:held, by: :gate).map(&:name)
    m = model(text, refs:, verdicts: gates.map { Track::World::Verdict.new(gate: _1, state: :running, commit: "") })
    out = View.new(m).tick
    m.rows(:pending).each { |row| assert_equal(1, out.scan(/ #{Regexp.escape(m.fetch(:item, id: row.item).title)}$/).size, row.item) }
    assert_includes(out, "gone: nonebranch_none_top")
  end

  # Fault: print titles raw.
  def test_titles_print_escaped
    out = tick(store("add item id=a title=\"evil \u202E txt\""))
    assert_includes(out, "evil \\u{202E} txt")
    refute_includes(out, "\u202E")
  end
end
