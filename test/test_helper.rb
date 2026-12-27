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

# Like format_parser's RemoteIO: knows its size only once it has read something
class SizeAfterReadIO < CountingIO
  def size
    raise "size asked for before a read" if reads.empty?
    super
  end
end

# Has no size to give at all
class SizelessIO < CountingIO
  def size
    raise "size asked for"
  end
end

# Returns UTF-8 Strings, where StringIO and File return binary ones for read(n)
class TextIO < StringIO
  def read(n_bytes = nil)
    super&.force_encoding(Encoding::UTF_8)
  end
end
