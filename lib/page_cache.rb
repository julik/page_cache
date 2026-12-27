# frozen_string_literal: true
# rbs_inline: enabled

require "measurometer"
require_relative "page_cache/version"

# Wraps a readable IO and reads it in whole pages, keeping the pages it has read. Many small reads
# close together then cost one read of the source, which matters when every read of the source is
# an HTTP request (as with the `RemoteIO` of format_parser or zip_kit).
#
# Supports the subset of IO that format_parser and zip_kit use: `read`, `seek`, `pos`/`tell` and
# `size`. The source needs `seek(offset)`, `read(n_bytes)` and `size`. The first page is read before
# anything else, and the source is asked for its size after that read, since format_parser's
# `RemoteIO` only knows its size once it has read something. Not thread-safe.
#
# Reports how well it did through Measurometer when cleared: see "Metrics" in the README.
class PageCache
  autoload :Store, "#{__dir__}/page_cache/store"
  autoload :MemoryStore, "#{__dir__}/page_cache/memory_store"
  autoload :TempfileStore, "#{__dir__}/page_cache/tempfile_store"

  # @rbs!
  #   interface _Source
  #     def seek: (Integer) -> untyped
  #     def read: (Integer) -> String?
  #     def size: () -> Integer
  #   end

  DEFAULT_PAGE_SIZE = 256 * 1024 #: Integer

  # Creates a cache around `io`. With a block, yields it, clears it when the block is done
  # and returns the block's value.
  #
  #: (_Source io, ?store: MemoryStore | TempfileStore) -> PageCache
  #: [T] (_Source io, ?store: MemoryStore | TempfileStore) { (PageCache) -> T } -> T
  def self.open(io, store: MemoryStore.new)
    cache = new(io, store: store)
    return cache unless block_given?

    begin
      yield cache
    ensure
      cache.clear!
    end
  end

  attr_reader :store #: MemoryStore | TempfileStore

  # @rbs @page_size: Integer
  # @rbs @max_pages: Integer?
  # @rbs @reads: Integer
  # @rbs @misses: Integer
  # @rbs @read_bytes: Integer
  # @rbs @source_reads: Integer
  # @rbs @source_bytes: Integer
  # @rbs @evictions: Integer
  # @rbs @stored_bytes: Integer

  # The store holds the pages and says how big they are and how many to keep. Give each cache
  # its own store.
  #
  #: (_Source io, ?store: MemoryStore | TempfileStore) -> void
  def initialize(io, store: MemoryStore.new)
    @io = io
    @store = store
    @page_size = store.page_size
    @max_pages = store.max_pages
    @pages = {} #: Hash[Integer, untyped]
    @pos = 0
    @size = nil #: Integer?
    @recent_page = nil #: Integer?
    reset_stats
  end

  # The size of the source. The first call reads the first page, then asks the source - unless
  # the first page came back short, which makes its length the size.
  #
  #: () -> Integer
  def size
    @size ||= begin
      fetch(0, 0)
      @size || @io.size
    end
  end

  #: (Integer offset, ?Integer whence) -> Integer
  def seek(offset, whence = IO::SEEK_SET)
    target = case whence
    when IO::SEEK_SET then offset
    when IO::SEEK_CUR then @pos + offset
    when IO::SEEK_END then size + offset
    else raise ArgumentError, "unknown whence #{whence.inspect}"
    end
    raise Errno::EINVAL, "negative position #{target}" if target.negative?

    @pos = target
    0
  end

  attr_reader :pos #: Integer

  #: () -> Integer
  def tell
    @pos
  end

  # Follows IO#read: `nil` at the end for `read(n)`, an empty String for `read(0)` and `read(nil)`
  #
  #: (?Integer? n_bytes) -> String?
  def read(n_bytes = nil)
    return read([size - @pos, 0].max) || String.new(encoding: Encoding::BINARY) if n_bytes.nil?
    raise ArgumentError, "negative length #{n_bytes} given" if n_bytes.negative?
    return String.new(encoding: Encoding::BINARY) if n_bytes.zero?

    data = read_at(@pos, n_bytes)
    return if data.empty?

    n_read = data.bytesize
    @pos += n_read
    @reads += 1
    @read_bytes += n_read
    data
  end

  # Reports the metrics for the cache's life so far, drops every cached page and, with a
  # `TempfileStore`, closes the file. The cache stays usable and reads the source again when asked to.
  #
  #: () -> void
  def clear!
    report_stats
    @pages.clear
    @recent_page = nil
    @store.clear!
  end

  # Keeps the page contents out of `inspect`
  #
  #: () -> String
  def inspect
    "#<#{self.class} pos=#{@pos} page_size=#{@page_size} max_pages=#{@max_pages.inspect} " \
      "cached_pages=#{@pages.length} store=#{@store.class}>"
  end

  private

  #: () -> void
  def reset_stats
    @reads = 0
    @misses = 0
    @read_bytes = 0
    @source_reads = 0
    @source_bytes = 0
    @evictions = 0
    @stored_bytes = 0
  end

  #: () -> void
  def report_stats
    return if @source_reads.zero?

    {
      "page_cache.reads" => @reads,
      "page_cache.hits" => @reads - @misses,
      "page_cache.misses" => @misses,
      "page_cache.hit_percent" => (100.0 * (@reads - @misses) / @reads if @reads.positive?),
      "page_cache.read_bytes" => @read_bytes,
      "page_cache.source_reads" => @source_reads,
      "page_cache.source_bytes" => @source_bytes,
      "page_cache.read_amplification" => (@source_bytes.fdiv(@read_bytes) if @read_bytes.positive?),
      "page_cache.stored_pages" => @pages.length,
      "page_cache.stored_bytes" => @stored_bytes,
      "page_cache.evictions" => @evictions
    }.each do |name, value|
      Measurometer.add_distribution_value(name, value) if value
    end
    reset_stats
  end

  #: (Integer offset, Integer length) -> String
  def read_at(offset, length)
    first = offset / @page_size
    last = (offset + length - 1) / @page_size
    if first == last && (handle = @pages[first])
      touch(first, handle)
      return @store.read(handle, offset - first * @page_size, length)
    end

    source_reads = @source_reads
    end_at = size
    return String.new(encoding: Encoding::BINARY) if offset >= end_at

    finish = [offset + length, end_at].min
    last = (finish - 1) / @page_size
    # Take what the cached pages have before fetching anything, since storing the fetched pages
    # may evict cached pages further along this read
    parts = [] #: Array[String | [Integer, Integer]]
    page = first
    while page <= last
      page_start = page * @page_size
      from = (offset > page_start) ? offset - page_start : 0
      if (handle = @pages[page])
        touch(page, handle)
        to = (finish - page_start < @page_size) ? finish - page_start : @page_size
        parts << @store.read(handle, from, to - from)
        page += 1
      else
        run_end = page
        run_end += 1 while run_end < last && !@pages.key?(run_end + 1)
        parts << [page, run_end]
        page = run_end + 1
      end
    end

    out = String.new(capacity: finish - offset, encoding: Encoding::BINARY)
    parts.each do |part|
      if part.is_a?(String)
        out << part
      else
        run_first, run_last = part
        run_start = run_first * @page_size
        skip = (offset > run_start) ? offset - run_start : 0
        out << (fetch(run_first, run_last).byteslice(skip, finish - run_start - skip) || "")
      end
    end
    @misses += 1 if @source_reads != source_reads
    out
  end

  # Moves the page to the recent end of the LRU order, which only eviction needs
  #
  #: (Integer page, untyped handle) -> void
  def touch(page, handle)
    return if @max_pages.nil? || @recent_page == page

    @pages.delete(page)
    @pages[page] = handle
    @recent_page = page
  end

  # Reads the pages from `first` to `last` from the source in one read
  #
  #: (Integer first, Integer last) -> String
  def fetch(first, last)
    offset = first * @page_size
    wanted = (last - first + 1) * @page_size
    wanted = [wanted, @size - offset].min if @size
    data = Measurometer.instrument("page_cache.source_read") do
      @io.seek(offset)
      @io.read(wanted)
    end || String.new(encoding: Encoding::BINARY)
    data = data.b unless data.encoding == Encoding::BINARY
    if data.bytesize < wanted
      raise EOFError, "wanted #{wanted} bytes at #{offset} of #{@size}, got #{data.bytesize}" if @size

      @size = offset + data.bytesize # only the first page is read before the size is known
    end
    @source_reads += 1
    @source_bytes += data.bytesize

    n_pages = (data.bytesize + @page_size - 1) / @page_size
    skip = @max_pages ? [n_pages - @max_pages, 0].max : 0
    (skip...n_pages).each do |i|
      remember(first + i, data.byteslice(i * @page_size, @page_size) || "")
    end
    data
  end

  #: (Integer page, String data) -> void
  def remember(page, data)
    if @max_pages
      while @pages.length >= @max_pages
        evicted, handle = @pages.shift
        @store.release(handle)
        @evictions += 1
        @stored_bytes -= [@page_size, size - evicted * @page_size].min
      end
    end
    @pages[page] = @store.write(data)
    @recent_page = page
    @stored_bytes += data.bytesize
  end
end
