# page_cache

Wraps a readable IO and reads it in whole pages, keeping the pages it has read. Many small reads
close together then cost one read of the source. That matters when every read of the source is an
HTTP request, as with the `RemoteIO` of [format_parser](https://github.com/WeTransfer/format_parser)
or [zip_kit](https://github.com/julik/zip_kit): reading the central directory and all local headers
of a 5000-entry zip takes zip_kit 5004 reads of its source, and 9 through a `PageCache`.

The idea comes from `Care` in format_parser.

```ruby
require "page_cache"

PageCache.open(ZipKit::RemoteIO.new(url)) do |io|
  ZipKit::FileReader.read_zip_structure(io: io)
end # the cached pages are dropped here, also when the block raises
```

Without a block, `PageCache.open` (or `PageCache.new`) returns the cache, and `#clear!` drops its
pages when you are done. A cleared cache stays usable and reads the source again when asked to.

## Stores

The pages live in a store, which is also where the page size and the page limit are set:

```ruby
store = PageCache::MemoryStore.new(
  page_size: 256 * 1024, # bytes read from the source at a time, and kept together
  max_pages: nil)        # keep at most this many pages, evicting the least recently used one
PageCache.new(io, store: store) # MemoryStore.new with these defaults if no store is given
```

`PageCache::TempfileStore.new` takes the same arguments. Give each cache its own store.

- `MemoryStore` keeps the pages as Strings.
- `TempfileStore` keeps them in one anonymous temporary file (already unlinked, so nothing is
  left on disk), in page-sized slots that evicted pages free up for reuse. The file is opened on
  the first page written and closed by `#clear!`, so a cache holds one file descriptor, and only
  while it has pages. Use `PageCache.open` with a block, or call `#clear!`, so the descriptors of
  caches you are done with are not left for the GC to close. A page read twice in a row is also
  kept in memory, so runs of small reads in one page do not cost a `pread` each.

  Pages go into slots in the order they are fetched, not at their offset in the source, so the
  file never grows to the size of the source and nothing is reserved up front. With `max_pages`
  set, the file holds at most `page_size * max_pages` bytes (16 MiB for 64 pages of 256 KiB),
  however large the source is. With `max_pages: nil` it grows by one page for every distinct
  page read, so reading all of a 700 GB source gives a 700 GB file. Set `max_pages` for large
  sources.

A read that spans several missing neighbouring pages reads them from the source in one read.

## What it supports

The subset of IO that format_parser and zip_kit use, and no more:

- `read(n_bytes = nil)`, following `IO#read`: `nil` at the end for `read(n)`, `""` for `read(0)`
  and for `read(nil)` at the end. Strings are binary.
- `seek(offset, whence = IO::SEEK_SET)`, also with `IO::SEEK_CUR` and `IO::SEEK_END`; returns 0
- `pos` and `tell`
- `size`

The source needs `seek(offset)` (called with one argument), `read(n_bytes)` and `size`.

The first page is always read before anything else - the first `read`, `size` or `IO::SEEK_END` -
and the source is asked for its size after that read. format_parser's `RemoteIO` knows its size only
once it has read something, so it works as a source because of this; zip_kit's `RemoteIO` asks the
server. If the first page comes back short, its length is the size and the source is not asked.
Knowing the size up front means no read ever goes past the end of the source. The cost is one read
of the first page for callers that would not have read it otherwise, like zip_kit reading only the
central directory (`read_local_headers: false`).

A `PageCache` is not thread-safe.

## Metrics

The cache reports through [Measurometer](https://github.com/julik/measurometer), so add a driver
(`Measurometer.drivers << Appsignal`, or a `Measurometer::StatsdDriver`) to see them.

A read only adds to counters on the cache. `#clear!` sends them as one distribution value each,
covering the cache's life since it was made or last cleared, and starts over. `PageCache.open`
with a block clears, and so reports, when the block is done. A cache that never reads the source
reports nothing, and one that is never cleared reports nothing either.

| Metric | Value |
| --- | --- |
| `page_cache.reads` | Reads that returned bytes |
| `page_cache.hits` | Reads served from cached pages alone |
| `page_cache.misses` | Reads that had to read the source (including the first read, which reads the first page) |
| `page_cache.hit_percent` | `hits` as a percentage of `reads`; left out without reads |
| `page_cache.read_bytes` | Bytes returned to the caller |
| `page_cache.source_reads` | Reads of the source |
| `page_cache.source_bytes` | Bytes read from the source |
| `page_cache.read_amplification` | `source_bytes / read_bytes`: above 1, pages bring in more than is read, so try smaller pages; below 1, cached bytes are read more than once; left out without reads |
| `page_cache.stored_pages` | Pages held at `#clear!` |
| `page_cache.stored_bytes` | Bytes held at `#clear!`: what the cache cost in memory or in the tempfile |
| `page_cache.evictions` | Pages evicted to stay within `max_pages`; many, with many misses, says `max_pages` is too low |

Each read of the source is also wrapped in `Measurometer.instrument("page_cache.source_read")`, which
times it.

## Development

`bundle exec rake` runs the tests, Standard, and regenerates `sig/` from the inline RBS in `lib/`
with rbs-inline, then type-checks `lib/` with Steep. The benchmarks are in `benchmark/`; see
[benchmark/RESULTS.md](benchmark/RESULTS.md).

## License

MIT, see [LICENSE](LICENSE).
