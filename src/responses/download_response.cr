module JoobQUI
  class DownloadResponse
    include Azu::Response

    def initialize(@content : String, @content_type : String, @filename : String)
    end

    def render
      @content
    end

    def render(context : HTTP::Server::Context)
      context.response.status_code = 200
      context.response.content_type = @content_type
      context.response.headers["Content-Disposition"] = "attachment; filename=\"#{@filename}\""
      @content
    end
  end
end
