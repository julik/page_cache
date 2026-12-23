# Changelog

## Unreleased

- `PageCache.new` and `PageCache.open` wrap a readable IO and read it in whole pages, kept in memory
  or in an anonymous tempfile (`store: :tempfile`), with optional LRU eviction (`max_pages:`).
