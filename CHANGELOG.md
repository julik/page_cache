# Changelog

## Unreleased

- `PageCache.new` and `PageCache.open` wrap a readable IO and read it in whole pages, kept in memory
  (`PageCache::MemoryStore`) or in an anonymous tempfile (`PageCache::TempfileStore`), with
  optional LRU eviction (`max_pages:` of the store).
