# SaaS entrypoint deliberately excludes legacy config initializers and workers.
require "./control_plane/cli"
exit JoobQUI::ControlPlane::CLI.run(ARGV)
