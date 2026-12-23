# frozen_string_literal: true

require "bundler/setup"
require "benchmark/ips"
require "stringio"
require "tempfile"
require "page_cache"
require "format_parser" # for Care, the baseline

# Counts the reads that reach the source, each one an HTTP request with a RemoteIO
class CountingSource
  attr_reader :reads

  def initialize(io)
    @io = io
    @reads = 0
  end

  def seek(offset, whence = IO::SEEK_SET) = @io.seek(offset, whence)

  def tell = @io.pos

  def pos = @io.pos

  def size = @io.size

  def read(n_bytes = nil)
    @reads += 1
    @io.read(n_bytes)
  end
end

BENCH_TIME = Integer(ENV.fetch("BENCH_TIME", "3"))
