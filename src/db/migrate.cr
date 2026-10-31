require "./migrations"

# Standalone self-hosted migration task: needs DATABASE_URL, no Redis or server.
JoobQUI.migrate!
