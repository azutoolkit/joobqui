module JoobQUI
  class Logs::IndexPage
    include Response
    include Templates::Renderable

    # Todo Read the last 100 logs entries from Redis?
    def render
      view data: { websocket_url: ENV.fetch("WEBSOCKET_URL") }
    end
  end
end
