require "http"

module JoobQUI::Api::Pipeline
  # Hands the call to the API's Azu router: it matches (404/405 in the API's wording), checks the role, the second-factor
  # gate and the CSRF header, and runs the endpoint, which writes its own answer.
  class Process
    include HTTP::Handler

    def initialize(@router : Azu::Router)
    end

    def call(context : HTTP::Server::Context) : Nil
      @router.process(context)
      nil
    end
  end
end
