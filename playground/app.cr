require "./config"

if ARGV.includes?("--worker")
  # Log.setup(:info, JoobQPro::LogBackend.new)
  JoobQ.forge
else
  JoobQUI.start [
    JoobQUI::Handler::Rescuer.new,
    JoobQUI::Handler::Logger.new,
    JoobQ::APIHandler.new,
  ]
end
