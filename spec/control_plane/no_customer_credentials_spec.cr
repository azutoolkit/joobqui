require "spec"

# The statements on the website and in the DPA that JoobQ never receives the connection details of a customer's queues
# hold only while no application code stores them. `environments.sealed_credentials` is a column nothing writes: only
# its table declaration and its model may name it. Any other file that does is a way to store customer credentials,
# and the legal pages must be reviewed before it ships. Specs run from the repository root.
describe "customer connection details" do
  it "are named by no application code or script beyond the table and its model" do
    declared = ["src/db/control_plane_schema.cr", "src/models/control_plane/environments.cr"]
    files = Dir.glob("src/**/*.cr") + Dir.glob("scripts/**/*.cr") + Dir.glob("script/**/*.cr")
    files.should_not be_empty
    named = files.select { |file| File.read(file).includes?("sealed_credentials") }
    named.sort.should eq(declared.sort)
  end
end
