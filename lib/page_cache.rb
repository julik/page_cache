# frozen_string_literal: true
# rbs_inline: enabled

require_relative "page_cache/version"

# Wraps a readable IO and reads it in whole pages, keeping the pages it has read. Many small reads
# close together then cost one read of the source, which matters when every read of the source is
# an HTTP request (as with the `RemoteIO` of format_parser or zip_kit).
#
# Supports the subset of IO that format_parser and zip_kit use: `read`, `seek`, `pos`/`tell` and
# `size`. The source needs `seek(offset)`, `read(n_bytes)` and `size`. The first page is read before
# anything else, and the source is asked for its size after that read, since format_parser's
# `RemoteIO` only knows its size once it has read something. Not thread-safe.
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

    @pos += data.bytesize
    data
  end

  # Drops every cached page and, with a `TempfileStore`, closes the file. The cache stays usable
  # and reads the source again when asked to.
  #
  #: () -> void
  def clear!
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

  #: (Integer offset, Integer length) -> String
  def read_at(offset, length)
    first = offset / @page_size
    last = (offset + length - 1) / @page_size
    if first == last && (handle = @pages[first])
      touch(first, handle)
      return @store.read(handle, offset - first * @page_size, length)
    end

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
    @io.seek(offset)
    data = @io.read(wanted) || String.new(encoding: Encoding::BINARY)
    data = data.b unless data.encoding == Encoding::BINARY
    if data.bytesize < wanted
      raise EOFError, "wanted #{wanted} bytes at #{offset} of #{@size}, got #{data.bytesize}" if @size

      @size = offset + data.bytesize # only the first page is read before the size is known
    end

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
        _, handle = @pages.shift
        @store.release(handle)
      end
    end
    @pages[page] = @store.write(data)
    @recent_page = page
  end
end
