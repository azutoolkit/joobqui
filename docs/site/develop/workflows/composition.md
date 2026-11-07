# Parallel, sequence and after

<ProNote feature="Workflows" />

| Node | Behaviour |
|---|---|
| `parallel { ... }` | Runs its children concurrently; its output is `{child: output}`. What follows waits for every branch |
| `sequence { ... }` | Runs its children in order; its output is `{child: output}` |
| `after: [step, ...]` on a `step`, `wait_for` or `timer` | Also waits for these earlier steps, on top of what precedes the node, so a `parallel` branch can wait for a sibling. An unknown step or a cycle is refused (`422`) |

<!--@include: ../../snippets/wf-parallel.md-->

## after:

In this blueprint `a2` is a branch of the same parallel group as `a1`, but starts only when `a1` has finished:

<!--@include: ../../snippets/wf-after.md-->

Each branch of a parallel group is a step task of its own and needs a free worker slot to overlap with the others, as on a
Crystal worker (`script/sdk-conformance`, `wf_parallel_overlap`).
