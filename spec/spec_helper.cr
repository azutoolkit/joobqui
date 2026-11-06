require "spec"
# Installs a throwaway JoobQ Pro developer licence BEFORE the app loads, so the self-hosted initializers build their
# Pro objects and the suite exercises the licensed path. joobq-pro 0.3.0 enforces the licence at every Pro entry point.
require "./support/pro_license"
require "../src/joobqui"
