# frozen_string_literal: true

require "test_helper"

module PageCacheBehaviour
  def cache(io, **options)
    PageCache.new(io, store: store_class.new(**options))
  end

  def setup
    @source = CountingIO.new("0123456789".b)
    @io = cache(@source, page_size: 4)
  end

  def test_small_reads_in_a_page_share_one_read
    assert_equal "0", @io.read(1)
    assert_equal "12", @io.read(2)
    assert_equal 3, @io.tell
    @io.seek(0)
    assert_equal "0123", @io.read(4)
    assert_equal [[0, 4]], @source.reads
  end

  def test_neighbouring_missing_pages_are_read_together
    @io.seek(3)
    assert_equal "345678", @io.read(6)
    assert_equal [[0, 4], [4, 6]], @source.reads
  end

  def test_only_missing_pages_are_read
    @io.seek(4)
    @io.read(1)
    @io.seek(0)

    assert_equal "0123456789", @io.read(10)
    assert_equal [[0, 4], [4, 4], [8, 2]], @source.reads
  end

  def test_reads_at_the_end_follow_io
    @io.seek(-2, IO::SEEK_END)
    assert_equal "89", @io.read(100)
    assert_nil @io.read(1)
    assert_equal "", @io.read
    assert_equal "", @io.read(0)
  end

  def test_read_to_the_end
    @io.seek(3)
    assert_equal "3456789", @io.read
    assert_equal 10, @io.pos
    assert_equal Encoding::BINARY, @io.read.encoding
  end

  def test_read_to_the_end_of_a_source_with_a_size_only_after_a_read
    io = cache(SizeAfterReadIO.new("0123456789".b), page_size: 4)

    assert_equal "0123456789", io.read
  end

  def test_returns_binary_strings
    assert_equal Encoding::BINARY, @io.read(3).encoding
    assert_equal Encoding::BINARY, @io.read(0).encoding
  end

  def test_returns_binary_strings_from_a_text_source
    text = "héllo wörld"
    io = cache(TextIO.new(text), page_size: 4)
    assert_equal text.b, io.read(text.bytesize)
    io.seek(1)
    read = io.read(2) # inside one cached page, which is returned as stored
    assert_equal Encoding::BINARY, read.encoding
    assert_equal text.byteslice(1, 2).b, read
  end

  def test_an_empty_source
    io = cache(StringIO.new("".b))

    assert_nil io.read(1)
    assert_equal "", io.read
    assert_equal 0, io.size
  end

  def test_a_source_ending_on_a_page_boundary
    io = cache(CountingIO.new("01234567".b), page_size: 4)

    assert_equal "4567", io.tap { it.seek(4) }.read(4)
    assert_nil io.read(1)
    assert_nil io.read(1)
    assert_equal 8, io.size
  end

  def test_reads_the_first_page_before_asking_the_source_for_its_size # format_parser's RemoteIO raises before
    source = SizeAfterReadIO.new("0123456789".b)
    io = cache(source, page_size: 4)

    io.seek(-3, IO::SEEK_END)
    assert_equal "789", io.read(3)
    assert_equal [[0, 4], [4, 6]], source.reads # pages 1 and 2 together, clamped to the end
  end

  def test_a_first_page_that_comes_back_short_is_the_size
    io = cache(SizelessIO.new("abc".b), page_size: 4)

    assert_equal 3, io.size
    assert_equal "bc", io.tap { it.seek(1) }.read(10)
  end

  def test_does_not_read_past_the_end
    @io.seek(20)

    assert_nil @io.read(4)
    assert_equal [[0, 4]], @source.reads
  end

  def test_a_source_shorter_than_its_size_raises
    @source.stub(:size, 12) do
      @io.seek(-3, IO::SEEK_END)
      assert_raises(EOFError) { @io.read(1) }
    end
  end

  def test_seek_whences
    assert_equal 0, @io.seek(2)
    @io.seek(3, IO::SEEK_CUR)
    assert_equal 5, @io.pos
    @io.seek(-1, IO::SEEK_END)
    assert_equal 9, @io.tell
    assert_equal "9", @io.read(1)
  end

  def test_matches_io_for_random_reads
    random = Random.new(42)
    data = random.bytes(5000)
    [nil, 1, 3].each do |max_pages|
      plain = StringIO.new(data)
      cached = cache(SizeAfterReadIO.new(data), page_size: 64, max_pages: max_pages)
      1000.times do
        offset = random.rand(5200)
        length = random.rand(300)
        [plain, cached].each { it.seek(offset) }
        expected = plain.read(length)
        expected.nil? ? assert_nil(cached.read(length)) : assert_equal(expected, cached.read(length))
        assert_equal plain.pos, cached.pos
      end
    end
  end

  def test_evicts_the_least_recently_used_page
    io = cache(@source, page_size: 2, max_pages: 2)
    io.read(2) # page 0
    io.read(2) # page 1
    io.seek(0)
    io.read(1) # page 0 is now the most recent
    io.seek(4)
    io.read(1) # page 2 pushes out page 1
    @source.reads.clear

    io.seek(0)
    io.read(1)
    assert_empty @source.reads
    io.seek(2)
    io.read(1)
    assert_equal [[2, 2]], @source.reads
  end

  def test_a_read_over_cached_pages_makes_them_the_most_recent
    source = CountingIO.new("0123456789abcdef".b)
    io = cache(source, page_size: 4, max_pages: 3)
    [0, 4, 8].each do |offset|
      io.seek(offset)
      io.read(1)
    end
    io.seek(0)
    io.read(8) # pages 0 and 1, both cached, so page 2 is now the oldest
    io.seek(12)
    io.read(1) # page 3 pushes out page 2
    source.reads.clear

    io.seek(0)
    io.read(8)
    assert_empty source.reads
    io.seek(8)
    io.read(1)
    assert_equal [[8, 4]], source.reads
  end

  def test_a_read_over_more_pages_than_kept
    io = cache(@source, page_size: 2, max_pages: 2)

    assert_equal "0123456789", io.read(10)
    @source.reads.clear
    io.seek(6)
    assert_equal "6789", io.read(4)
    assert_empty @source.reads
  end

  def test_a_read_over_more_pages_than_kept_stores_only_the_last_ones
    io = cache(@source, page_size: 2, max_pages: 2)
    writes = 0
    io.store.singleton_class.prepend(Module.new do
      define_method(:write) do |data|
        writes += 1
        super(data)
      end
    end)

    io.read(10)
    assert_equal 3, writes # page 0 for the size, then pages 3 and 4 of the run 1..4
  end

  def test_a_read_does_not_evict_cached_pages_it_has_not_reached_yet
    source = CountingIO.new("0123456789abcdef".b)
    io = cache(source, page_size: 4, max_pages: 3)
    io.seek(12)
    io.read(1)
    source.reads.clear

    io.seek(0)
    assert_equal "0123456789abcdef", io.read(16)
    assert_equal [[4, 8]], source.reads # pages 1 and 2 only: storing them must not push out page 3
  end

  def test_clear_drops_the_pages
    @io.read(4)
    @io.clear!
    @io.seek(0)

    assert_equal "0123", @io.read(4)
    assert_equal [[0, 4], [0, 4]], @source.reads
  end

  def test_open_yields_and_clears
    result = PageCache.open(@source, store: store_class.new(page_size: 4)) do |io|
      io.read(4)
      assert_match(/cached_pages=1/, io.inspect)
      :done
    end

    assert_equal :done, result
  end

  def test_open_clears_on_error
    kept = nil
    assert_raises(RuntimeError) do
      PageCache.open(@source, store: store_class.new) do |io|
        kept = io
        io.read(1)
        raise "boom"
      end
    end
    assert_match(/cached_pages=0/, kept.inspect)
  end

  def test_open_without_a_block_returns_the_cache
    assert_kind_of PageCache, PageCache.open(@source, store: store_class.new)
  end

  def test_inspect_leaves_out_the_pages
    @io.read(4)
    refute_includes @io.inspect, "0123"
  end

  def test_bad_arguments_raise
    assert_raises(ArgumentError) { @io.read(-1) }
    assert_raises(Errno::EINVAL) { @io.seek(-1) }
    assert_raises(ArgumentError) { @io.seek(0, 42) }
    assert_raises(ArgumentError) { cache(@source, page_size: 0) }
    assert_raises(ArgumentError) { cache(@source, max_pages: 0) }
  end
end

class PageCacheMemoryTest < Minitest::Test
  include PageCacheBehaviour

  def store_class = PageCache::MemoryStore
end

class PageCacheTempfileTest < Minitest::Test
  include PageCacheBehaviour

  def store_class = PageCache::TempfileStore

  def test_one_file_per_cache_closed_by_clear
    files = []
    create = Tempfile.method(:create)
    Tempfile.stub(:create, ->(*args, **kwargs) { create.call(*args, **kwargs).tap { files << it } }) do
      @io.read(10)
      @io.seek(0)
      @io.read(10)
      assert_equal 1, files.length
      refute files.first.closed?

      @io.clear!
      assert files.first.closed?

      @io.seek(0)
      @io.read(1)
      assert_equal 2, files.length
    end
  ensure
    @io.clear!
  end

  def test_the_file_is_never_linked_on_disk
    store = PageCache::TempfileStore.new(page_size: 4)
    store.write("abcd")
    assert_equal 0, store.instance_variable_get(:@file).stat.nlink
  ensure
    store.clear!
  end

  def test_reads_in_one_slot_pread_it_once_it_is_hot
    store = PageCache::TempfileStore.new(page_size: 4)
    a = store.write("abcd")
    b = store.write("efgh")
    c = store.write("ijkl")
    preads = 0
    store.instance_variable_get(:@file).singleton_class.prepend(Module.new do
      define_method(:pread) do |*args|
        preads += 1
        super(*args)
      end
    end)

    assert_equal %w[a b c d], (0..3).map { store.read(a, it, 1) }
    assert_equal 2, preads # the second read makes the slot hot
    assert_equal "e", store.read(b, 0, 1)
    store.release(c)
    assert_equal "bc", store.read(a, 1, 2)
    assert_equal 3, preads # reading another slot once, or releasing one, leaves the hot page alone
  ensure
    store.clear!
  end

  def test_evicted_slots_are_reused
    store = PageCache::TempfileStore.new(page_size: 4)
    a = store.write("aaaa")
    b = store.write("bb")
    store.release(a)
    c = store.write("cccc")

    assert_equal a, c
    assert_equal "cccc", store.read(c, 0, 4)
    assert_equal "bb", store.read(b, 0, 4)
    assert_equal "c", store.read(c, 3, 9)
  ensure
    store.clear!
  end
end
