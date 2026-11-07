# Queries and client reads

<ProNote feature="Queries and client reads" />

## Queries

A blueprint declares queries as references into the run's input and step outputs. The **server** answers them, by the
engine's `Query.run`, so no worker is asked and a closed run still answers. A step that has not run answers `null`; an
unknown query is `404`. `state` and `steps` are built-in queries every run answers (and cannot be declared). Values with
secret-looking names are masked. A query that needs code (a computed answer) is not supported.

<!--@include: ../../snippets/wf-query.md-->

Ask from the console (`POST /api/v1/workflows/:id/query {name}`, operator) or from code (`query_workflow`, below).

## Client reads

A producer reads and annotates its runs through the gateway. Every route answers `404` for an unknown run and masks
secret-looking payload fields like the console.

| SDK call | Route | Answer |
|---|---|---|
| `describe_workflow(id)` | `GET /sdk/workflows/:id` | the run: `{id, name, status, closed, run, started_at, closed_at, continued_to, output, failure, attributes, queries}` |
| `workflow_result(id, wait_ms)` | `GET /sdk/workflows/:id/result?wait_ms=` | the same shape for the run at the end of the continue-as-new chain, after waiting up to `wait_ms` (0 to 25000) for it to close; `closed: false` means the wait ended first |
| `workflow_history(id, after_seq, limit)` | `GET /sdk/workflows/:id/history?after_seq=&limit=` | the events, oldest first (`{type, data, step_id, attempt, ts, seq}`) |
| `query_workflow(id, name)` | `POST /sdk/workflows/:id/query {name}` | the query's answer |
| `upsert_workflow_attributes(id, set, remove)` | `POST /sdk/workflows/:id/search-attributes {set?, remove?}` | `{id, attributes}` of the open run that changed (`409` when the chain is closed); the names must be registered |

`status` is the engine's, in snake case: `pending`, `running`, `completed`, `failed`, `terminated`, `cancelled`,
`timed_out`, `continued_as_new`; `closed` is true for every status but `pending` and `running`. Ids are sent as one URL path
segment (percent-encoded).

<!--@include: ../../snippets/client-reads.md-->

Without a Pro key every one of these routes answers `402 pro_required`.
