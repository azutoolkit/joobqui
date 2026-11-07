# Coming next

<ProNote feature="Workflows" />

Every construct of the blueprint model is now in the SDKs: steps and groups, `after`, retries and step
limits, sagas, signals, timers, queries, conditional steps, child workflows, continue-as-new, compensation on waits,
cancellation scopes, update handlers and change gates. See [Conditions, child workflows and continue-as-new](./constructs.md)
and [Scopes, updates and change gates](./scopes-updates.md).

Still Crystal only: named update validators (`validator:`), worker build ids, replay and migration
([Operating runs](./operations.md)). Batches with completion
callbacks from the SDKs are not designed yet: see [Batch enqueue and batches](../batches.md#pro-batches).
