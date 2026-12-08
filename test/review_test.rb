# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require_relative "cli_test"

# Cases a review found: a store stating the world, duplicate criteria,
# command lines that crashed, and two views that hid or repeated rows.
class CLITest
  # Fault: let the store state a world relation.
  def test_a_store_that_states_the_world_is_refused
    File.write(File.join(@store, "facts.dl"), "milestone(id: \"m1\").\n")
    status, _, err = track
    assert_equal(1, status)
    assert_equal("track: #{@store}/facts.dl:1: milestone is read from the world, never stored\n", err)
    File.write(File.join(@store, "facts.dl"), "verdict(gate: \"/g\", state: :passed, commit: \"c\").\n")
    assert_match(/verdict is read from the world/, track[2])
  end

  # Fault: keep only whole-row uniqueness of criteria.
  def test_a_criterion_given_twice_is_refused
    File.write(File.join(@repo, "criteria.txt"), "wifi m1 A\nwifi m1 B\n")
    git("commit", "-q", "-am", "twice")
    assert_match(/criterion wifi is given more than once/, track[2])
  end

  # Fault: drop the encoding and shape checks of Edits.edit.
  def test_malformed_words_are_usage_errors
    assert_equal(2, track(*%w[add item id=b title=B], "").first)
    assert_equal(2, track("add", "it\xFFem".b, "id=b").first)
    assert_equal(2, track("show", "\xFF".b).first)
    track!(*%w[add item id=b title=B])
    assert_equal(2, track(*%w[drop item id=b], "title=\x01").first)
  end

  # Fault: count only done work.
  def test_closed_work_is_counted_by_state
    track!(*%w[add item id=s title=S + add item id=a title=A + add under item=a of=s + add item id=b title=B
               + add under item=b of=s + add item id=c title=C + add under item=c of=s])
    track!(*%w[add state item=a is=done by=x + add state item=b is=dropped by=y])
    assert_match(/^    1 done, 1 dropped$/, track!)
  end

  # Fault: print the Blocked line without its fallback.
  def test_a_blocked_line_always_names_something
    track!(*%w[add item id=i title=I + add item id=j title=J + add item id=k title=K
               + add needs item=i on=j + add needs item=j on=k + add state item=k is=dropped by=r])
    assert_match(/^Blocked\n  i +waits +I\n    j$/, track!)
  end
end
