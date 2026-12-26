# frozen_string_literal: true
# rbs_inline: enabled

require "tempfile"

class PageCache
  # Keeps pages in one anonymous temporary file, in page-sized slots that evicted pages free up
  # for reuse. The file is opened on the first write and closed by `clear!`, so a cache holds
  # at most one file descriptor, and only while it has pages.
  #
  # A slot read twice in a row is kept in memory as the hot page, so runs of small reads
  # in one page do not cost a `pread` each. Other reads `pread` only the bytes asked for.
  class TempfileStore < Store
    #: (?page_size: Integer, ?max_pages: Integer?) -> void
    def initialize(page_size: DEFAULT_PAGE_SIZE, max_pages: nil)
      super
      @file = nil #: File?
      @lengths = [] #: Array[Integer]
      @free = [] #: Array[Integer]
      @recent_slot = nil #: Integer?
      @hot_slot = nil #: Integer?
      @hot = nil #: String?
    end

    #: (String data) -> Integer
    def write(data)
      file = (@file ||= Tempfile.create("page_cache", anonymous: true).tap(&:binmode))
      slot = @free.pop || @lengths.length
      file.pwrite(data, slot * @page_size)
      @lengths[slot] = data.bytesize
      slot
    end

    #: (Integer slot, Integer offset, Integer length) -> String
    def read(slot, offset, length)
      if slot == @hot_slot
        return @hot&.byteslice(offset, length) || String.new(encoding: Encoding::BINARY)
      elsif slot == @recent_slot
        @hot_slot = slot
        @hot = @file.pread(@lengths.fetch(slot), slot * @page_size) # steep:ignore
        return @hot&.byteslice(offset, length) || String.new(encoding: Encoding::BINARY)
      end

      @recent_slot = slot
      length = [length, @lengths.fetch(slot) - offset].min
      return String.new(encoding: Encoding::BINARY) if length <= 0

      @file.pread(length, slot * @page_size + offset) # steep:ignore
    end

    #: (Integer slot) -> void
    def release(slot)
      @hot_slot = @hot = nil if slot == @hot_slot
      @recent_slot = nil if slot == @recent_slot
      @free << slot
    end

    #: () -> void
    def clear!
      @file&.close
      @file = @hot_slot = @hot = @recent_slot = nil
      @lengths.clear
      @free.clear
    end
  end
end
