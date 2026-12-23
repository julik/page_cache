# frozen_string_literal: true
# rbs_inline: enabled

class PageCache
  # Keeps pages as Strings: the handle of a page is the page itself
  class MemoryStore
    #: (String data) -> String
    def write(data)
      data
    end

    #: (String handle) -> String
    def read(handle)
      handle
    end

    #: (String handle) -> void
    def release(handle)
    end

    #: () -> void
    def clear!
    end
  end
end
