require "./joobqui"

JoobQUI.start [
  JoobQUI::DatasourceLoader.new,
  JoobQUI::Handler::Rescuer.new,
  JoobQUI::Handler::Logger.new,
  JoobQ::APIHandler.new,
]
