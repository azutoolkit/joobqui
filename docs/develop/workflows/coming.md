# Coming next

::: info JoobQ Pro
**Workflows: a JoobQ Pro feature.** JoobQ Pro ships in the open-source `joobq` shard and is on in every JoobQUI server. It needs no key. [Core and Pro](../../evaluate/README.md#core-and-pro) · [Pro features index](../../reference/pro-index.md)
:::

Every construct of the blueprint model is now in the SDKs: steps and groups, `after`, retries and step
limits, sagas, signals, timers, queries, conditional steps, child workflows, continue-as-new, compensation on waits,
cancellation scopes, update handlers and change gates. See [Conditions, child workflows and continue-as-new](./constructs.md)
and [Scopes, updates and change gates](./scopes-updates.md).

Batches with completion callbacks are in the SDKs too (`create_batch`, `get_batch`): see
[Batch enqueue and batches](../batches.md#pro-batches).

Still Crystal only: named update validators (`validator:`; an SDK update checks a `validate:` reference instead),
worker build ids, replay and migration ([Operating runs](./operations.md)).
