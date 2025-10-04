module JoobQUI
  # Pagination utility for handling page-based data display
  class Pagination
    property page : Int32
    property per_page : Int32
    property total_count : Int32
    property total_pages : Int32
    property offset : Int32

    def initialize(@page : Int32 = 1, @per_page : Int32 = 25, @total_count : Int32 = 0)
      # Ensure page is at least 1
      @page = @page < 1 ? 1 : @page
      # Ensure per_page is within reasonable bounds (1-100)
      @per_page = @per_page < 1 ? 25 : (@per_page > 100 ? 100 : @per_page)

      @total_pages = (@total_count.to_f / @per_page.to_f).ceil.to_i32
      @offset = (@page - 1) * @per_page
    end

    # Check if there are pages to show
    def has_pages? : Bool
      @total_pages > 1
    end

    # Check if there's a previous page
    def has_previous? : Bool
      @page > 1
    end

    # Check if there's a next page
    def has_next? : Bool
      @page < @total_pages
    end

    # Get the previous page number
    def previous_page : Int32?
      has_previous? ? @page - 1 : nil
    end

    # Get the next page number
    def next_page : Int32?
      has_next? ? @page + 1 : nil
    end

    # Get page range for pagination display (shows up to 5 pages around current)
    def page_range : Array(Int32)
      return [] of Int32 unless has_pages?

      start_page = [1, @page - 2].max
      end_page = [@total_pages, @page + 2].min

      # Ensure we show at least 5 pages if possible
      if end_page - start_page < 4
        if start_page == 1
          end_page = [@total_pages, start_page + 4].min
        elsif end_page == @total_pages
          start_page = [1, end_page - 4].max
        end
      end

      (start_page..end_page).to_a
    end

    # Get the start index for the current page (1-based)
    def start_index : Int32
      @offset + 1
    end

    # Get the end index for the current page (1-based)
    def end_index : Int32
      [@offset + @per_page, @total_count].min
    end

    # Convert to hash for template usage
    def to_h : Hash(String, Int32 | Bool | Array(Int32) | Nil)
      {
        "page"          => @page,
        "per_page"      => @per_page,
        "total_count"   => @total_count,
        "total_pages"   => @total_pages,
        "offset"        => @offset,
        "has_pages"     => has_pages?,
        "has_previous"  => has_previous?,
        "has_next"      => has_next?,
        "previous_page" => previous_page,
        "next_page"     => next_page,
        "page_range"    => page_range,
        "start_index"   => start_index,
        "end_index"     => end_index,
      }
    end

    # Apply pagination to an array of items
    def paginate(items : Array(T)) : Array(T) forall T
      items[@offset, @per_page]
    end
  end
end
