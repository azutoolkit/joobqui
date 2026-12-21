# The Quickstart's first worker

One short, complete worker per SDK language: the program step 8 of the documentation's Quickstart shows
(`docs/quickstart.md`, snippet group `first-worker` in `script/docs/snippets.yml`). Each one handles the job type
`welcome.email` on the queue `default`, prints `Welcome email sent to <address>` and returns the address.

Each program is what a reader copies, from its first line to its last, so it references the SDK as an installed
package does (`from joobq import ...`, `import ... from 'joobq'`). Each `run.sh` points that name at this checkout's
`sdks/<language>/` instead, so the examples are tested with the SDKs they sit beside:

    run.sh build    # compile or syntax-check
    run.sh start    # run it; needs JOOBQ_GATEWAY_URL and JOOBQ_SDK_TOKEN

`script/sdk-conformance --first-worker` builds and starts each one against a real server, enqueues the Quickstart's job
and waits for the handler's line. Crystal has no file here: a Crystal application runs its jobs on the JoobQ shards,
not through the SDK gateway.
