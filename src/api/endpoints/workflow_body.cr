module JoobQUI::Api::Endpoints
  # For a call whose body the resource reads itself (`Api::Request#object`): Azu has already read the body once to check its
  # contract, so it is read again from the start.
  module WorkflowBody
    private def reread_body : Nil
      io = context.request.body
      io.rewind if io.is_a?(IO::Memory)
    end
  end
end
