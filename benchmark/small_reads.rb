# frozen_string_literal: true

# Small reads the way parsers do them: a few bytes at a time, sequential and scattered
require_relative "support"

DATA = Random.new(1).bytes(16 * 1024 * 1024)
PAGE = 64 * 1024

def sequential(io)
  io.seek(0)
  nil while io.read(16) && io.pos < 2 * 1024 * 1024
end

def scattered(io, random)
  2000.times do
    io.seek(random.rand(DATA.bytesize - 64))
    io.read(random.rand(1..64))
  end
end

wrappers = {
  "StringIO, no cache" => -> { StringIO.new(DATA) },
  "Care (format_parser)" => -> { Care::IOWrapper.new(StringIO.new(DATA), page_size: PAGE) },
  "PageCache, MemoryStore" => -> { PageCache.new(StringIO.new(DATA), store: PageCache::MemoryStore.new(page_size: PAGE)) },
  "PageCache, MemoryStore, 16 pages" => -> { PageCache.new(StringIO.new(DATA), store: PageCache::MemoryStore.new(page_size: PAGE, max_pages: 16)) },
  "PageCache, TempfileStore" => -> { PageCache.new(StringIO.new(DATA), store: PageCache::TempfileStore.new(page_size: PAGE)) },
  "PageCache, TempfileStore, 16 pages" => -> { PageCache.new(StringIO.new(DATA), store: PageCache::TempfileStore.new(page_size: PAGE, max_pages: 16)) }
}

{"16-byte sequential reads over 2 MB" => ->(io) { sequential(io) },
 "2000 scattered reads of 1-64 bytes" => ->(io) { scattered(io, Random.new(2)) }}.each do |label, pattern|
  puts "== #{label} (caches warm)"
  Benchmark.ips do |x|
    x.config(warmup: 1, time: BENCH_TIME)
    wrappers.each do |name, make|
      io = make.call
      pattern.call(io)
      x.report(name) { pattern.call(io) }
    end
    x.compare!
  end
end
