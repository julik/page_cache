# frozen_string_literal: true

require "test_helper"
require "support/range_server"
require "zip_kit"
require "format_parser"

class RemoteIOTest < Minitest::Test
  def setup
    @zip = make_zip
    @server = RangeServer.new(@zip)
  end

  def teardown
    @server.stop
  end

  def test_zip_kit_reads_a_remote_zip_in_few_requests
    entries = PageCache.open(ZipKit::RemoteIO.new(@server.url), store: PageCache::MemoryStore.new(page_size: 64 * 1024)) do |io|
      ZipKit::FileReader.read_zip_structure(io: io).tap do |entries|
        entry = entries.find { it.filename == "file-0042.txt" }
        extractor = entry.extractor_from(io)
        assert_equal "Contents of file 42\n" * 50, extractor.extract
      end
    end

    assert_equal 300, entries.length
    # One request for the size, one for the central directory, one for the local header and data
    assert_operator @server.request_count, :<=, 3
  end

  def test_zip_kit_without_the_cache_for_comparison
    ZipKit::FileReader.read_zip_structure(io: ZipKit::RemoteIO.new(@server.url), read_local_headers: false)

    assert_operator @server.request_count, :>, 3
  end

  def test_zip_kit_remote_io_with_tempfile_store_and_few_pages
    store = PageCache::TempfileStore.new(page_size: 1024, max_pages: 4)
    PageCache.open(ZipKit::RemoteIO.new(@server.url), store: store) do |io|
      entries = ZipKit::FileReader.read_zip_structure(io: io)

      assert_equal 300, entries.length
      entries.each_slice(37) do |(entry, *)|
        n = entry.filename[/\d+/].to_i
        assert_equal "Contents of file #{n}\n" * 50, entry.extractor_from(io).extract
      end
    end
  end

  def test_format_parser_remote_io_as_a_source
    remote = FormatParser::RemoteIO.new(@server.url)
    io = PageCache.new(remote, store: PageCache::MemoryStore.new(page_size: 4096))

    eocd_offset = @zip.rindex("PK\x05\x06".b)
    io.seek(eocd_offset - @zip.bytesize, IO::SEEK_END)
    assert_equal @zip.byteslice(eocd_offset..), io.read(100)
    io.seek(0)
    assert_equal "PK\x03\x04".b, io.read(4)
    assert_nil io.tap { it.seek(@zip.bytesize) }.read(1)
    assert_equal @zip.bytesize, io.size
  end

  def test_format_parser_parses_a_remote_zip_through_the_cache
    PageCache.open(FormatParser::RemoteIO.new(@server.url), store: PageCache::MemoryStore.new(page_size: 64 * 1024)) do |io|
      result = FormatParser.parse(io, natures: [:archive])

      assert_equal :zip, result.format
      assert_equal 300, result.entries.length
    end
  end

  def test_format_parser_parses_a_remote_png_through_the_cache
    server = RangeServer.new(make_png(640, 480))
    PageCache.open(FormatParser::RemoteIO.new(server.url), store: PageCache::MemoryStore.new(page_size: 4096)) do |io|
      result = FormatParser.parse(io)

      assert_equal :png, result.format
      assert_equal [640, 480], [result.width_px, result.height_px]
    end
    assert_operator server.request_count, :<=, 2
  ensure
    server&.stop
  end

  private

  def make_zip
    out = StringIO.new("".b)
    ZipKit::Streamer.open(out) do |zip|
      300.times do |n|
        zip.write_deflated_file(format("file-%04d.txt", n)) { it << "Contents of file #{n}\n" * 50 }
      end
    end
    out.string
  end

  def make_png(width, height)
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N") }
    pixels = Zlib::Deflate.deflate(("\0" + "\0\0\0" * width) * height)
    "\x89PNG\r\n\x1A\n".b +
      chunk.call("IHDR", [width, height, 8, 2, 0, 0, 0].pack("NNCCCCC")) +
      chunk.call("IDAT", pixels) +
      chunk.call("IEND", "")
  end
end
