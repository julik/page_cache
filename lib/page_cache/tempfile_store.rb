# frozen_string_literal: true
# rbs_inline: enabled

require "tempfile"

class PageCache
  # Keeps pages in one anonymous temporary file, in page-sized slots that evicted pages free up
  # for reuse. The file is opened on the first write and closed by `clear!`, so a cache holds
  # at most one file descriptor, and only while it has pages.
  class TempfileStore
    #: (Integer page_size) -> void
    def initialize(page_size)
      @page_size = page_size
      @file = nil #: File?
      @lengths = [] #: Array[Integer]
      @free = [] #: Array[Integer]
    end

    #: (String data) -> Integer
    def write(data)
      file = (@file ||= Tempfile.create("page_cache", anonymous: true).tap(&:binmode))
      slot = @free.pop || @lengths.length
      file.pwrite(data, slot * @page_size)
      @lengths[slot] = data.bytesize
      slot
    end

    #: (Integer slot) -> String
    def read(slot)
      @file.pread(@lengths.fetch(slot), slot * @page_size) # steep:ignore
    end

    #: (Integer slot) -> void
    def release(slot)
      @free << slot
    end

    #: () -> void
    def clear!
      @file&.close
      @file = nil
      @lengths.clear
      @free.clear
    end
  end
end
