module JoobQUI::Api
  # Azu's rescuer for the API: an `Azu::Response::Error` is written as the envelope, anything unexpected as a generic
  # 500 that is logged with its request id and says nothing else. One thing is added: a Redis failure is a 503
  # (`unavailable`), because the data store being away is not a bug, and a `JoobQPro::LicenseError` is a 402
  # (`pro_required`).
  class Rescuer < Azu::Handler::Rescuer
    private def recover(context : HTTP::Server::Context, ex : Exception) : Nil
      # joobq-pro refused the call (a lapsed key refuses new Pro work; no key refuses all of it): 402, not a bug.
      return Pro.refusal(ex).to_s(context) if ex.is_a?(JoobQPro::LicenseError)
      return super unless ex.is_a?(::Redis::Error)

      Handler::Log.error(exception: ex) { "Redis failed in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      Unavailable.new("The data store is not answering; try again.").to_s(context)
    end
  end
end
