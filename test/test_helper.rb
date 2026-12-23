# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "stringio"
require "page_cache"

# Records every read so tests can tell which reads reached the source
class CountingIO < StringIO
  def reads
    @reads ||= []
  end

  def read(n_bytes = nil)
    reads << [pos, n_bytes]
    super
  end
end

# Like format_parser's RemoteIO before its first read: has no size to give
class SizelessIO < CountingIO
  def size
    raise "size asked for"
  end
end
