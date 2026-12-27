# frozen_string_literal: true

require "test_helper"

# Random sequences of operations checked against a model after every step. The cases come from
# the minitest seed, so `--seed` replays a failure. Set FUZZ_CASES to run more of them.
module FuzzBehaviour
  CASES = Integer(ENV.fetch("FUZZ_CASES", "150"))

  def each_case
    random = Random.new(Minitest.seed)
    CASES.times do |i|
      yield random, "--seed #{Minitest.seed}, case #{i}"
    end
  end

  def test_store_matches_a_model
    each_case do |random, seed|
      page_size = random.rand(1..9)
      store = store_class.new(page_size: page_size)
      model = {} # handle => the bytes written
      300.times do
        case random.rand(10)
        when 0..3
          data = random.bytes(random.rand(0..page_size))
          handle = store.write(data)
          model[handle] = data
        when 4..7
          next if model.empty?
          handle, data = model.to_a.sample(random: random)
          offset = random.rand(0..page_size + 1)
          length = random.rand(0..page_size + 1)
          expected = data.byteslice(offset, length) || ""
          assert_equal expected, store.read(handle, offset, length), "#{seed}: read(#{offset}, #{length}) of #{data.inspect}"
        when 8
          next if model.empty?
          handle = model.keys.sample(random: random)
          store.release(handle)
          model.delete(handle)
        when 9
          next unless random.rand(5).zero?
          store.clear!
          model.clear
        end
        check_store(store, model.keys, seed)
      end
    ensure
      store&.clear!
    end
  end

  def test_cache_matches_io
    each_case do |random, seed|
      data = random.bytes(random.rand(0..200))
      page_size = random.rand(1..17)
      max_pages = [nil, 1, 2, 3, 5].sample(random: random)
      source = (random.rand(2).zero? ? StringIO : SizeAfterReadIO).new(data)
      plain = StringIO.new(data)
      cached = PageCache.new(source, store: store_class.new(page_size: page_size, max_pages: max_pages))
      setup = "#{seed}: #{data.bytesize} bytes, page_size #{page_size}, max_pages #{max_pages.inspect}"
      200.times do |step|
        case random.rand(12)
        when 0..2
          offset = random.rand(0..data.bytesize + 2 * page_size)
          [plain, cached].each { it.seek(offset) }
        when 3
          offset = -random.rand(0..data.bytesize)
          [plain, cached].each { it.seek(offset, IO::SEEK_END) }
        when 4
          offset = random.rand(-plain.pos..page_size)
          [plain, cached].each { it.seek(offset, IO::SEEK_CUR) }
        when 5..9
          length = random.rand(0..4 * page_size)
          expected = plain.read(length)
          actual = cached.read(length)
          message = "#{setup}, step #{step}: read(#{length})"
          expected.nil? ? assert_nil(actual, message) : assert_equal(expected, actual, message)
        when 10
          assert_equal plain.read, cached.read, "#{setup}, step #{step}: read to the end"
        when 11
          assert_equal data.bytesize, cached.size
          cached.clear! if random.rand(3).zero?
        end
        assert_equal plain.pos, cached.pos, "#{setup}, step #{step}: pos"
        check_cache(cached, page_size, max_pages, "#{setup}, step #{step}")
      end
    ensure
      cached&.clear!
    end
  end

  def check_store(store, held, context)
  end

  def check_cache(cached, page_size, max_pages, context)
    pages = cached.instance_variable_get(:@pages)
    assert_operator pages.length, :<=, max_pages, "#{context}: #{pages.length} pages kept" if max_pages
  end
end

class FuzzMemoryTest < Minitest::Test
  include FuzzBehaviour

  def store_class = PageCache::MemoryStore
end

class FuzzTempfileTest < Minitest::Test
  include FuzzBehaviour

  def store_class = PageCache::TempfileStore

  # Every slot is either held by one page or free, and the file has nothing past the last slot
  def check_store(store, held, context)
    free = store.instance_variable_get(:@free)
    n_slots = store.instance_variable_get(:@lengths).length
    assert_equal held.uniq.length, held.length, "#{context}: two pages share a slot"
    assert_empty held & free, "#{context}: a held slot is on the free list"
    assert_equal free.uniq.length, free.length, "#{context}: a slot is free twice"
    assert_equal n_slots, held.length + free.length, "#{context}: a slot is neither held nor free"
    file = store.instance_variable_get(:@file)
    assert_operator file.size, :<=, n_slots * store.page_size, "#{context}: file too large" if file
  end

  def check_cache(cached, page_size, max_pages, context)
    super
    check_store(cached.store, cached.instance_variable_get(:@pages).values, context)
    n_slots = cached.store.instance_variable_get(:@lengths).length
    assert_operator n_slots, :<=, max_pages, "#{context}: #{n_slots} slots" if max_pages
  end
end
