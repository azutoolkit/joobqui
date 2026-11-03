module JoobQUI::Api
  # A request with nothing to read from the caller (a plain GET): an Azu contract without fields, so Azu parses nothing.
  struct NoInput
    include Azu::Request
  end
end
