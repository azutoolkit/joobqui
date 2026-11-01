require "./support"

# What `Api::Contract.read_body` answers for each kind of body: the text it hands on, or the refusal and its words.
# The messages are the console's; a change to how the body is checked must not change any line here.
private def read(body : String?) : String
  request = HTTP::Request.new("POST", "/x", HTTP::Headers.new, body)
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
  JoobQUI::Api::Contract.read_body(context)
rescue error : JoobQUI::Api::Error
  "#{error.http_status} #{error.code}: #{error.message}"
end

describe "JoobQUI::Api::Contract.read_body" do
  it "hands on an object as it is, and an empty or null body as {}" do
    read(nil).should eq "{}"
    read("").should eq "{}"
    read("  \n").should eq "{}"
    read("null").should eq "{}"
    read(" null ").should eq "{}"
    read("{}").should eq "{}"
    read(%({"a":1})).should eq %({"a":1})
    read(%( {"a": [1, {"b": null}], "c": "d"} )).should eq %( {"a": [1, {"b": null}], "c": "d"} )
  end

  it "refuses a value that is not an object" do
    message = "422 invalid_request: Request body must be a JSON object"
    read("[]").should eq message
    read(%("x")).should eq message
    read("1").should eq message
    read("true").should eq message
    read("[{}]").should eq message
  end

  it "refuses text that is not valid JSON" do
    message = "422 invalid_request: Request body is not valid JSON"
    read(%({"a":)).should eq message
    read("{").should eq message
    read("{} x").should eq message
    read("{}{}").should eq message
    read(%({"a":1,})).should eq message
    read("nope").should eq message
    read("\xff\xfe{}").should eq message
  end

  it "keeps the size limit: the cap itself is read, one byte more is refused" do
    cap = JoobQUI::Api::MAX_BODY_BYTES
    filler = "a" * (cap - 8)
    exact = %({"a":"#{filler}"})
    exact.bytesize.should eq cap
    read(exact).should eq exact
    read(%({"a":"#{filler}b"})).should eq "413 payload_too_large: Request body is larger than #{cap} bytes."
  end

  it "reads deeply nested objects" do
    nested = ("{\"a\":" * 50) + "1" + ("}" * 50)
    read(nested).should eq nested
  end
end
