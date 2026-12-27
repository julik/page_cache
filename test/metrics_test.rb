# frozen_string_literal: true

require "test_helper"

# A Measurometer driver that keeps what it is given
class RecordingDriver
  attr_reader :samples, :blocks

  def initialize
    @samples = {}
    @blocks = []
  end

  def instrument(name)
    @blocks << name
    yield
  end

  def add_distribution_value(name, value, _tags)
    @samples[name] = value
  end
end

module MetricsBehaviour
  def setup
    @driver = RecordingDriver.new
    Measurometer.drivers << @driver
    @source = CountingIO.new("0123456789".b)
    @io = PageCache.new(@source, store: store_class.new(page_size: 4, max_pages: 2))
  end

  def teardown
    Measurometer.drivers.delete(@driver)
    @io.clear!
  end

  def test_reports_one_life_of_the_cache_at_clear
    @io.read(2) # reads page 0 for the size: a miss
    @io.read(2) # a hit
    @io.seek(8)
    @io.read(5) # page 2, 2 bytes long: a miss
    @io.seek(4)
    @io.read(1) # page 1 pushes out page 0
    @io.seek(0)
    @io.read(1) # page 0 pushes out page 2
    @io.seek(2)
    @io.read(4) # pages 0 and 1, both cached: a hit that takes the general path
    @io.seek(10)
    @io.read(1) # at the end: not a read
    assert_empty @driver.samples

    @io.clear!
    expected = {
      "page_cache.reads" => 6,
      "page_cache.hits" => 2,
      "page_cache.misses" => 4,
      "page_cache.hit_percent" => 100.0 * 2 / 6,
      "page_cache.read_bytes" => 12,
      "page_cache.source_reads" => 4,
      "page_cache.source_bytes" => 14,
      "page_cache.read_amplification" => 14.0 / 12,
      "page_cache.stored_pages" => 2,
      "page_cache.stored_bytes" => 8,
      "page_cache.evictions" => 2
    }
    assert_equal expected, @driver.samples
    assert_equal ["page_cache.source_read"] * 4, @driver.blocks
  end

  def test_each_clear_reports_only_what_came_after_the_last_one
    @io.read(10)
    @io.clear!
    @driver.samples.clear
    @io.clear!
    assert_empty @driver.samples # nothing happened in between

    @io.seek(0)
    @io.read(1)
    @io.clear!
    expected = {
      "page_cache.reads" => 1,
      "page_cache.hits" => 0,
      "page_cache.misses" => 1,
      "page_cache.hit_percent" => 0.0,
      "page_cache.read_bytes" => 1,
      "page_cache.source_reads" => 1,
      "page_cache.source_bytes" => 4,
      "page_cache.read_amplification" => 4.0,
      "page_cache.stored_pages" => 1,
      "page_cache.stored_bytes" => 4,
      "page_cache.evictions" => 0
    }
    assert_equal expected, @driver.samples
  end

  def test_leaves_out_ratios_when_nothing_was_read
    @io.size
    @io.clear!
    refute @driver.samples.key?("page_cache.hit_percent")
    refute @driver.samples.key?("page_cache.read_amplification")
    assert_equal 1, @driver.samples["page_cache.source_reads"]
    assert_equal 0, @driver.samples["page_cache.reads"]
  end

  def test_open_reports_when_the_block_is_done
    PageCache.open(StringIO.new("abc"), store: store_class.new) { it.read(3) }
    assert_equal 1, @driver.samples["page_cache.reads"]
    assert_equal 3, @driver.samples["page_cache.stored_bytes"]
  end
end

class MetricsMemoryTest < Minitest::Test
  include MetricsBehaviour

  def store_class = PageCache::MemoryStore
end

class MetricsTempfileTest < Minitest::Test
  include MetricsBehaviour

  def store_class = PageCache::TempfileStore
end
