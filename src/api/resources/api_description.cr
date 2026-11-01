module JoobQUI::Api::Resources
  # `GET /api/v1/openapi.json`: the OpenAPI 3.1 description of every route the router holds. Public like
  # `/capabilities`: it describes routes, never data. It is built on first use (when every resource has registered its
  # routes) and kept, since the routes do not change while the server runs.
  class ApiDescription
    def initialize(@router : Router, @version : String)
      @lock = Sync::Mutex.new
    end

    def routes(router : Router) : Nil
      router.get("/openapi.json", summary: "The OpenAPI 3.1 description of this API",
        description: "Generated from the server's route table, so it lists exactly the routes that exist, with the role each one needs (x-required-role).") do |req|
        Endpoint.serve(Endpoints::ApiDescription::ShowEndpoint.new(self), req)
      end
    end

    def body : String
      @lock.synchronize { @text ||= OpenApi::Document.new(@router.entries, @version, Handler::PUBLIC).build.to_json }
    end
  end
end
