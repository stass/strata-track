# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

require "strata"

# The work tracker (README.md): items stated as Strata facts in a
# project's .dl files, the rules in track.dl beside this library's
# directory, and the views those rules derive. It reads only regular
# files inside the project and follows no link; it knows nothing of git.
#
# One failure path: a refusal of a project file, an extension's refusal,
# every Strata error and every finding leave check as Track::Error, whose
# message is one line per refusal or finding. Text from a file name or an
# argument is escaped where it enters a message, so it cannot forge a
# line of one, and main escapes every line it prints.
module Track
  class Error < StandardError; end

  RULES = File.expand_path("../track.dl", __dir__)
  FACTS = "track"
  USAGE = "usage: track [ID]"

  # What a project adds to the tracker (README.md, "The extension
  # point"): rules, a String of Strata rules text such as a relation's
  # declaration; statements, called with the project root, giving Strata
  # statements (built with Track.fact) that enter the program beside the
  # rules, so no facts file may state their relations; and findings,
  # called with the checked model and the root, giving one line per
  # finding of the project's own checks. A refusal in either callable is
  # raised as Track::Error.
  Extension = Data.define(:rules, :statements, :findings) do
    def initialize(rules: "", statements: ->(_root) { [] }, findings: ->(_model, _root) { [] }) = super
  end
  NONE = Extension.new

  # Format characters, separators, fillers and variation selectors, with
  # every control: what can drive a terminal or hide text from a reader.
  UNSAFE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\u034F\u115F\u1160\u3164\uFFA0\uFE00-\uFE0F\u{E0100}-\u{E01EF}]/

  # The relations the item view prints by name; every other relation a
  # facts file may state with an item column prints in the generic form.
  SHOWN = %i[body closed needs serves asks idea].freeze

  module_function

  # The model of the project's facts when they hold, else Track::Error.
  def check(root:, facts: FACTS, extension: NONE)
    program = Strata.program(files: [RULES], text: [extension.rules], name: "(extension)",
                             statements: extension.statements.call(root))
    model = Strata.database(program, **sources(root, facts)).check!
    found = extension.findings.call(model, root)
    raise Error, found.map { escape(_1) }.join("\n") unless found.empty?

    model
  rescue Strata::Rejected => e
    raise Error, e.findings.join("\n")
  rescue Strata::Error => e
    raise Error, e.message
  end

  # The command: prints the views, or one item's lines, and returns the
  # exit status: 0, 1 on a refusal or finding, 2 on a usage error.
  def main(arguments, root:, out:, err:, facts: FACTS, extension: NONE)
    # No item id begins with a hyphen, so such an argument is an option, and none is offered.
    return usage(err) if arguments.size > 1 || arguments.any? { _1.start_with?("-") }

    model = check(root:, facts:, extension:)
    lines = arguments.empty? ? views(model) : item(model, arguments.first)
    lines.each { out.puts(escape(_1)) }
    0
  rescue Error => e
    e.message.each_line(chomp: true) { err.puts(escape(_1)) }
    1
  end

  # The text of a regular file of the project, relative names its path
  # below root. Each component is checked with lstat, so a link anywhere
  # on the path is refused, and the file is opened without following a
  # link; a component that is empty, "." or ".." is refused, so the path
  # stays inside the project. The file opened must be the one lstat saw,
  # so a directory swapped for a link after the check is refused too, and
  # NONBLOCK keeps a special file swapped in from blocking the open.
  def read(root, relative)
    seen = checked(root, relative, directory: false)
    text = File.open(File.join(root, relative), File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      stat = file.stat
      raise Error, not_a_file(relative) unless stat.file? && [stat.dev, stat.ino] == [seen.dev, seen.ino]

      file.read.force_encoding(Encoding::UTF_8)
    end
    raise Error, "track: #{escape(relative)} is not valid UTF-8" unless text.valid_encoding?

    text
  rescue SystemCallError
    raise Error, not_a_file(relative)
  end

  # The Strata statement that states one row: Track.fact(:criterion, id: "beta", milestone: "1.0").
  def fact(relation, **columns)
    args = columns.map do |column, value|
      Strata::Syntax::Arg.new(column:, value: Strata::Syntax::Const.new(value:, base: nil, at: nil), at: nil)
    end
    Strata::Syntax::Fact.new(atom: Strata::Syntax::Atom.new(relation:, args:, at: nil), at: nil)
  end

  # Text as one printable line: every unsafe character becomes <U+XXXX>,
  # every byte of invalid UTF-8 <0xXX>.
  def escape(text)
    String.new(text, encoding: Encoding::UTF_8)
          .scrub { |bytes| bytes.unpack("C*").map { format("<0x%02X>", _1) }.join }
          .gsub(UNSAFE) { format("<U+%04X>", _1.ord) }
  end

  def usage(err)
    err.puts(USAGE)
    2
  end
  private_class_method :usage

  # Every entry of the facts directory whose name ends in .dl, in name
  # order, read as a project file: a link or a special file is refused,
  # not skipped. A name that starts with a dot, such as an editor's lock
  # file, is not a facts file.
  def sources(root, facts)
    checked(root, facts, directory: true)
    names = Dir.children(File.join(root, facts)).select { _1.end_with?(".dl") && !_1.start_with?(".") }.sort
    relative = names.map { "#{facts}/#{_1}" }
    { text: relative.map { read(root, _1) }, name: relative.map { escape(_1) } }
  end
  private_class_method :sources

  def checked(root, relative, directory:)
    parts = relative.split("/", -1)
    raise Error, not_a_file(relative, directory:) if parts.empty? || parts.any? { ["", ".", ".."].include?(_1) }

    parts.each_index do |index|
      stat = File.lstat(File.join(root, *parts[0..index]))
      file = index == parts.size - 1 && !directory
      raise Error, not_a_file(relative, directory:) unless file ? stat.file? : stat.directory?
    end
    File.lstat(File.join(root, relative))
  rescue SystemCallError
    raise Error, not_a_file(relative, directory:)
  end
  private_class_method :checked

  def not_a_file(relative, directory: false) =
    "track: #{escape(relative)} is not a #{directory ? 'directory' : 'regular file'} of the project"
  private_class_method :not_a_file

  # The views, each a heading and one line per item, items by severity
  # rank and then id.
  def views(model)
    items = model.rows(:item).to_h { [_1.id, _1] }
    rank = model.rows(:severity).to_h { [_1.name, _1.rank] }
    sorted = ->(ids) { ids.uniq.sort_by { [rank.fetch(items.fetch(_1).severity), _1] } }
    listed = ->(ids) { sorted.call(ids).map { item_line(items.fetch(_1)) } }
    questions = model.rows(:on_user).to_h { [_1.item, _1.question] }
    [
      "on the user:", *sorted.call(questions.keys).flat_map { [item_line(items.fetch(_1)), "    #{questions.fetch(_1)}"] },
      "ready:", *listed.call(model.rows(:ready).map(&:item)),
      *model.rows(:holds_up).group_by(&:milestone).sort.flat_map do |milestone, rows|
        ["holds up #{milestone}:", *listed.call(rows.map(&:item))]
      end,
      "unserved criteria:", *model.rows(:unserved).map { "  #{_1.criterion} #{_1.milestone}" },
      "out of ideas:", *listed.call(model.rows(:out_of_ideas).map(&:item))
    ]
  end
  private_class_method :views

  def item_line(item) = "  #{item.id} #{item.severity} #{item.title}"
  private_class_method :item_line

  # One item's lines, its body last, a line of output for each of its
  # lines. The name is matched as text, so a name that is no Strata
  # symbol is simply no item.
  def item(model, name)
    found = model.rows(:item).find { _1.id.to_s == name }
    raise Error, "track: no item #{escape(name)}" unless found

    id = found.id
    [
      "#{id} #{found.severity} #{found.title}",
      "state: #{state(model, id)}",
      *model.rows(:serves, item: id).map { "serves: #{_1.criterion}" },
      *model.rows(:needs, item: id).map { "needs: #{_1.on} (#{state(model, _1.on)})" },
      *model.rows(:needs, on: id).map { "needed by: #{_1.item}" },
      *model.rows(:asks, item: id).map { "asks: #{_1.question}" },
      *model.rows(:idea, item: id).flat_map do |idea|
        ["idea #{idea.name} #{idea.verdict}: #{idea.claim}", "  evidence: #{idea.evidence}"]
      end,
      *extended(model, id),
      *model.rows(:body, item: id).flat_map { |body| ["", *body.text.split("\n").map { _1.empty? ? "" : "  #{_1}" }] }
    ]
  end
  private_class_method :item

  # The item's rows of the relations an extension declares for facts
  # files to state: "see: docs/parser.md", the item column left out.
  def extended(model, id)
    stated = model.program.fixed_relations
    model.program.relations.values
         .select { _1.by_name.key?(:item) && !SHOWN.include?(_1.name) && !stated.key?(_1.name) }
         .sort_by(&:name)
         .flat_map { |relation| model.rows(relation.name, item: id).map { "#{relation.name}: #{_1.to_h.except(:item).values.join(' ')}" } }
  end
  private_class_method :extended

  def state(model, id)
    closed = model.rows(:closed, item: id).first
    closed ? "closed #{closed.as}: #{closed.note}" : "open"
  end
  private_class_method :state
end
