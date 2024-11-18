require "./joobqui.cr"

JoobQUI.start [
  JoobQUI::Handler::Rescuer.new,
  JoobQUI::Handler::Logger.new,
  JoobQ::APIHandler.new,
]
