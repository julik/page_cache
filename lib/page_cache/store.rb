# frozen_string_literal: true
# rbs_inline: enabled

class PageCache
  # What every store is configured with: how big a page is, and how many pages the cache keeps
  # (past `max_pages`, the least recently used page goes; `nil` keeps them all)
  class Store
    attr_reader :page_size #: Integer
    attr_reader :max_pages #: Integer?

    #: (?page_size: Integer, ?max_pages: Integer?) -> void
    def initialize(page_size: DEFAULT_PAGE_SIZE, max_pages: nil)
      raise ArgumentError, "page_size must be a positive Integer, got #{page_size.inspect}" unless positive_integer?(page_size)
      raise ArgumentError, "max_pages must be nil or a positive Integer, got #{max_pages.inspect}" if max_pages && !positive_integer?(max_pages)

      @page_size = page_size
      @max_pages = max_pages
    end

    private

    #: (untyped value) -> bool
    def positive_integer?(value)
      value.is_a?(Integer) && value.positive?
    end
  end
end
