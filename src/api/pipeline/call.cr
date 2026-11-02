require "http"

module JoobQUI::Api
  # What the handlers of one `/api/v1` call learn and hand on to the next one: the request id, the path below the prefix,
  # the route that matched (its pattern labels the metrics) and the caller. One per request, kept on
  # the context, so the handlers themselves hold no per-request state.
  class Call
    getter request_id : String
    getter path : String
    # "unmatched" until a route matched: a call refused before routing must not tell a stranger which routes exist.
    getter pattern = "unmatched"
    property? stream = false
    property principal : Principal?
    property request : Request?
    # The audit recorder of this call: it hands the action its intent callback.
    property recorder : Pipeline::Audit?
    # Set by the stream's upgrader for `StreamChannel`, which Azu builds without arguments.
    property stream_session : Stream::Session?

    def initialize(@request_id : String, @path : String)
    end

    def pattern=(pattern : String) : String
      Pipeline::CallPatterns.set(@request_id, pattern)
      @pattern = pattern
    end
  end

  # Opens the action's `Api::Request` (path parameters, caller, audit callback) when an endpoint is served.
  module Calls
    def self.open(context : HTTP::Server::Context) : Request
      context.joobqui_api_request.try { |opened| return opened } # a direct caller (a spec) opened it already
      call = context.api_call
      request = Request.new(context, context.request.path_params)
      call.principal.try { |principal| request.principal = principal }
      call.recorder.try { |recorder| request.intent = recorder.intent_for(context, call) }
      call.request = request
      context.joobqui_api_request = request
      request
    end
  end

  # The handlers of a call, outermost first, linked into one chain. The first one is what the facade runs.
  module Pipeline
    def self.chain(handlers : Array(HTTP::Handler)) : HTTP::Handler
      handlers.each_cons(2) { |pair| pair[0].next = pair[1] }
      handlers.first
    end
  end
end

class HTTP::Server::Context
  property joobqui_call : JoobQUI::Api::Call?

  def api_call : JoobQUI::Api::Call
    joobqui_call || raise "not inside Api::Handler"
  end
end
