# Benchmark results

Ruby 3.4.13, Apple M-series, `BENCH_TIME=3`, page_cache 1.0.1 (metrics counted, no Measurometer driver). Run with `bundle exec ruby -Ilib benchmark/<name>.rb`.

## zip_structure.rb

zip_kit's `FileReader.read_zip_structure` over a 2.4 MB zip with 5000 entries, reading the central
directory and every local header. The source is a local File: the reads that reach it are what
would be HTTP requests with a `RemoteIO`.

| | reads of the source | i/s, cold cache |
|---|---:|---:|
| File, no cache | 5004 | 42.3 |
| `MemoryStore` | 9 | 53.4 |
| `MemoryStore`, `max_pages: 4` | 10 | 53.0 |
| `TempfileStore` | 9 | 49.8 |
| `TempfileStore`, `max_pages: 4` | 10 | 49.8 |

## small_reads.rb

Warm caches over a 16 MB StringIO, 64 KB pages. Care is format_parser's `Care::IOWrapper`.

| | 16-byte sequential reads over 2 MB, i/s | 2000 scattered reads of 1-64 bytes, i/s |
|---|---:|---:|
| StringIO, no cache | 165 | 3010 |
| Care (format_parser) | 21.1 | 949 |
| `MemoryStore` | 31.1 | 1152 |
| `MemoryStore`, `max_pages: 16` | 29.8 | 173 |
| `TempfileStore` | 27.4 | 406 |
| `TempfileStore`, `max_pages: 16` | 26.8 | 64 |

With `max_pages: 16` the scattered reads land on 256 pages, so most of them read a page from the
source: those rows measure misses, not the cache.

## Before the first optimisation pass

The first version copied whole pages into a buffer for every read (as Care does when a read spans
pages), and the tempfile store read a whole page with `pread` for a read of a few bytes:

| | before | after (before metrics) |
|---|---:|---:|
| sequential, `MemoryStore` | 5.4 | 34.1 |
| sequential, `TempfileStore` | 1.6 | 31.7 |
| scattered, `MemoryStore` | 242 | 1284 |
| scattered, `TempfileStore` | 88 | 456 |
| zip_structure, `MemoryStore` | 19.9 | 50.9 |
| zip_structure, `TempfileStore` | 9.9 | 46.6 |
