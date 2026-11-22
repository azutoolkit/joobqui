# SaaS entrypoint deliberately excludes legacy config initializers and workers.
require "./cli/control_plane_cli"
# The token that reads the private joobq-pro source is for the image build only. A platform that passes service
# variables to both the build and the container (Render) would leave it in this process: nothing here may read it.
ENV.delete("GITHUB_TOKEN")
exit JoobQUI::ControlPlane::CLI.run(ARGV)
