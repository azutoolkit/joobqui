# SaaS entrypoint deliberately excludes legacy config initializers and workers.
require "./cli/control_plane_cli"
# Builds before 0.9.0 needed a token to read the then-private joobq-pro source, and a platform that passes service
# variables to both the build and the container (Render) left it in this process. No build needs one now; a service
# that still has it set must not leave it readable here.
ENV.delete("GITHUB_TOKEN")
exit JoobQUI::ControlPlane::CLI.run(ARGV)
