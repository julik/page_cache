# Benchmark results

Ruby 3.4.13, Apple M-series, `BENCH_TIME=3`. Run with `bundle exec ruby -Ilib benchmark/<name>.rb`.

## zip_structure.rb

zip_kit's `FileReader.read_zip_structure` over a 2.4 MB zip with 5000 entries, reading the central
directory and every local header. The source is a local File: the reads that reach it are what
would be HTTP requests with a `RemoteIO`.

| | reads of the source | i/s, cold cache |
|---|---:|---:|
| File, no cache | 5004 | 39.5 |
| `MemoryStore` | 9 | 50.9 |
| `MemoryStore`, `max_pages: 4` | 10 | 50.8 |
| `TempfileStore` | 9 | 46.6 |
| `TempfileStore`, `max_pages: 4` | 10 | 46.6 |

## small_reads.rb

Warm caches over a 16 MB StringIO, 64 KB pages. Care is format_parser's `Care::IOWrapper`.

| | 16-byte sequential reads over 2 MB, i/s | 2000 scattered reads of 1-64 bytes, i/s |
|---|---:|---:|
| StringIO, no cache | 160 | 3108 |
| Care (format_parser) | 20.5 | 990 |
| `MemoryStore` | 34.1 | 1284 |
| `MemoryStore`, `max_pages: 16` | 32.9 | 230 |
| `TempfileStore` | 31.7 | 456 |
| `TempfileStore`, `max_pages: 16` | 31.3 | 81 |

With `max_pages: 16` the scattered reads land on 256 pages, so most of them read a page from the
source: those rows measure misses, not the cache.

## Before the first optimisation pass

The first version copied whole pages into a buffer for every read (as Care does when a read spans
pages), and the tempfile store read a whole page with `pread` for a read of a few bytes:

| | before | after |
|---|---:|---:|
| sequential, `MemoryStore` | 5.4 | 34.1 |
| sequential, `TempfileStore` | 1.6 | 31.7 |
| scattered, `MemoryStore` | 242 | 1284 |
| scattered, `TempfileStore` | 88 | 456 |
| zip_structure, `MemoryStore` | 19.9 | 50.9 |
| zip_structure, `TempfileStore` | 9.9 | 46.6 |
