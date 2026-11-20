/** The documentation: the public site. The console has no documentation pages of its own. */
export const DOCS_URL = 'https://www.joobq.io/docs/'
/** The quickstart: from purchase to a first job, including how to start the self-hosted server. */
export const QUICKSTART_URL = `${DOCS_URL}quickstart`
/** The public self-hosted image and the command that starts it alone (its setup page asks for Redis and PostgreSQL). */
export const SELF_HOSTED_RUN = 'docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest'
