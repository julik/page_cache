# frozen_string_literal: true
# rbs_inline: enabled

class PageCache
  # Keeps pages as Strings: the handle of a page is the page itself
  class MemoryStore < Store
    #: (String data) -> String
    def write(data)
      data
    end

    #: (String handle, Integer offset, Integer length) -> String
    def read(handle, offset, length)
      handle.byteslice(offset, length) || String.new(encoding: Encoding::BINARY)
    end

    #: (String handle) -> void
    def release(handle)
    end

    #: () -> void
    def clear!
    end
  end
end
