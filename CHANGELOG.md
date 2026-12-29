# Changelog

## 1.0.1

- Links to the source, changelog and issues on the RubyGems page; MFA is required to push the gem.
- Benchmark results measured again with metrics on.

## 1.0.0

- `PageCache.new` and `PageCache.open` wrap a readable IO and read it in whole pages, kept in memory
  (`PageCache::MemoryStore`) or in an anonymous tempfile (`PageCache::TempfileStore`), with
  optional LRU eviction (`max_pages:` of the store).
- Metrics through Measurometer, reported at `#clear!`: reads, hits and misses, bytes read and fetched,
  read amplification, bytes and pages stored, evictions; each source read is timed.
