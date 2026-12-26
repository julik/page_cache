# frozen_string_literal: true

# zip_kit reading the central directory and every local header of a 5000-entry zip
require_relative "support"
require "zip_kit"

zip = Tempfile.create("bench", binmode: true)
ZipKit::Streamer.open(zip) do |z|
  5000.times { |n| z.write_stored_file("dir/file-#{n}.txt") { it << "x" * (n % 700) } }
end
zip.flush
puts "zip of #{zip.size} bytes, 5000 entries"

read = ->(io) { ZipKit::FileReader.read_zip_structure(io: io) }
configs = {
  "File, no cache" => ->(f) { f },
  "PageCache, MemoryStore" => ->(f) { PageCache.new(f) },
  "PageCache, MemoryStore, 4 pages" => ->(f) { PageCache.new(f, store: PageCache::MemoryStore.new(max_pages: 4)) },
  "PageCache, TempfileStore" => ->(f) { PageCache.new(f, store: PageCache::TempfileStore.new) },
  "PageCache, TempfileStore, 4 pages" => ->(f) { PageCache.new(f, store: PageCache::TempfileStore.new(max_pages: 4)) }
}

puts "== reads reaching the source, cold cache (256 KB pages)"
configs.each do |name, wrap|
  source = CountingSource.new(File.open(zip.path, "rb"))
  read.call(wrap.call(source))
  puts format("%-30s %6d", name, source.reads)
end

puts "== time, cold cache each iteration"
Benchmark.ips do |x|
  x.config(warmup: 1, time: BENCH_TIME)
  configs.each do |name, wrap|
    file = File.open(zip.path, "rb")
    x.report(name) do
      io = wrap.call(file)
      read.call(io)
      io.clear! if io.respond_to?(:clear!)
    end
  end
  x.compare!
end
