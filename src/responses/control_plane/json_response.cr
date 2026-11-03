require "azu"

module JoobQUI::ControlPlane
  struct JsonResponse
    include Azu::Response

    getter body : String
    getter status : Int32
    getter content_type : String
    getter headers : Hash(String, String)?

    def initialize(
      @body : String = "{}",
      @status : Int32 = 200,
      @content_type : String = "application/json",
      @headers : Hash(String, String)? = nil,
    )
    end

    def render : String
      @body
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = @status
      context.response.headers["Cache-Control"] ||= "no-store"
      @headers.try &.each do |k, v|
        context.response.headers[k] = v
      end
      if @status == 302 || @status == 303
        return
      end
      context.response.content_type = @content_type unless @content_type.empty?
      context.response << @body unless context.request.method == "HEAD"
    end
  end

  struct JobResponse
    include Azu::Response

    def initialize(@body : String); end

    def render : String
      @body
    end
  end
end
