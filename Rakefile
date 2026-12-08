# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Stanislav Sedov <stas@deglitch.com>
# frozen_string_literal: true

# rake check: the tests and the ASCII-only check of the source files.
# STRATA_LIB names Strata's lib directory, by default a checkout of
# ruby-strata beside this repository.

STRATA = ENV.fetch("STRATA_LIB", File.expand_path("../ruby-strata/lib", __dir__))
SOURCES = FileList["Rakefile", "track.dl", "exe/*", "lib/**/*.rb", "test/*.rb",
                   "examples/**/*.dl", "examples/**/*.rb", "examples/extension/tools/track"]

desc "Run the tests"
task :test do
  ruby "-w", "-I", STRATA, "-Ilib", "-e", 'Dir["test/*_test.rb"].sort.each { require "./#{_1}" }'
end

desc "Check that the source files are ASCII"
task :ascii do
  bad = SOURCES.reject { File.binread(_1).ascii_only? }
  abort "non-ASCII bytes in #{bad.join(', ')}" unless bad.empty?
end

task check: %i[test ascii]
task default: :check
