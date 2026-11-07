# Coming next

<ProNote feature="Workflows" />

::: warning Not released
Nothing on this page is in the SDKs at this release. It is listed so you can plan; the pages will document each item when
it ships.
:::

Being added to the SDK workflow blueprints, for runs the engine conducts:

- cancellation scopes;
- update handlers;
- change gates (versioning).

Conditional steps, child workflows, continue-as-new and compensation on waits have shipped: see
[Conditions, child workflows and continue-as-new](./constructs.md) and [Sagas and compensation](./sagas.md).

The engine and the console already support updates, cancellation scopes, replay and migration for
**Crystal** workflows: see [Operating runs](./operations.md). Batches with completion callbacks from the SDKs are also not
designed yet: see [Batch enqueue and batches](../batches.md#pro-batches).
