# Coming next

<ProNote feature="Workflows" />

::: warning Not released
Nothing on this page is in the SDKs at this release. It is listed so you can plan; the pages will document each item when
it ships.
:::

Being added to the SDK workflow blueprints, for runs the engine conducts:

- child workflows;
- cancellation scopes;
- update handlers;
- continue-as-new;
- change gates (versioning) and `only_if` conditional steps;
- compensation on waits.

The engine and the console already support continue-as-new, updates, cancellation scopes, replay and migration for
**Crystal** workflows: see [Operating runs](./operations.md). Batches with completion callbacks from the SDKs are also not
designed yet: see [Batch enqueue and batches](../batches.md#pro-batches).
