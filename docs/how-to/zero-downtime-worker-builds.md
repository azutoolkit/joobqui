---
description: >-
  Roll out breaking workflow and activity changes safely using Worker Build IDs
  (JOOBQ_PRO_BUILD_ID), compatibility sets, build promotion, and draining.
icon: cubes
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# Roll Out Worker Builds with Zero Downtime

*How-to · Pro · JoobQUI*

Start a new build of your workflow workers next to the old one, promote it, drain the old build and retire it.


## Prerequisites

- Pro workflow workers you can start with `JOOBQ_PRO_BUILD_ID`, and an admin account in JoobQUI for promote, re-pin and retire.

## Step-by-Step Zero-Downtime Rollout

Suppose your production workflows are currently running on build **`2026.10.01`** and you are deploying breaking changes in **`2026.11.03`**.

{% stepper %}
{% step %}
### Start the New Workers Side by Side

Do **not** stop your `2026.10.01` workers yet! Start your new worker fleet alongside them with the new `JOOBQ_PRO_BUILD_ID`:

{% code title="Start New Worker Build" %}
```sh
JOOBQ_PRO_BUILD_ID=2026.11.03 ./bin/your-workflow-worker
```
{% endcode %}

*(If your new build is 100% backwards-compatible with `2026.10.01` histories and you want it to join the existing compatibility set immediately, configure `compatible_with: "2026.10.01"` on the worker. Otherwise, leave it as a new set so in-flight runs stay isolated on `2026.10.01`.)*
{% endstep %}

{% step %}
### Verify the New Build in the Console

1. Open **Worker builds** (`/ui/workflow-builds`) in the console.
2. Confirm that **`2026.11.03`** appears with live workers (`workers > 0`) and healthy heartbeats.
{% endstep %}

{% step %}
### Promote the New Build as Default (Admin)

Promote `2026.11.03` so all **newly started** workflow runs pin to `2026.11.03`, while already-open runs remain safely pinned to `2026.10.01`:

{% code title="Promote Build" %}
```sh
curl -X POST "$BASE_URL/workflow-builds/2026.11.03/promote" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{}'
```
{% endcode %}

*(You can also promote a build for a single workflow name by passing `{"workflow": "order-fulfilment"}`.)*
{% endstep %}

{% step %}
### Watch the Old Build Drain (or Re-Pin Runs)

On the **Worker builds** page (or via `GET $BASE_URL/workflow-builds`), watch the `pinned` run count on **`2026.10.01`** drop toward `0` as in-flight runs finish naturally.

<details>
<summary><strong>Optional: How to re-pin long-running workflows onto the new build</strong></summary>

If you have long-running workflows pinned to `2026.10.01` that you know are compatible with `2026.11.03` (or if the old workers are gone and the runs are waiting), an admin can move runs off the old build, up to 200 per call (`limit`):

```sh
curl -X POST "$BASE_URL/workflow-builds/2026.10.01/repin" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "to": "2026.11.03",
    "limit": 200
  }'
```

</details>
{% endstep %}

{% step %}
### Stop the Old Workers & Retire the Old Build

Once `pinned` on `2026.10.01` reaches `0`:
1. Stop your `2026.10.01` worker containers/processes.
2. Retire the old build in the console or via API so no one can accidentally start runs on it:

{% code title="Retire Build" %}
```sh
curl -X POST "$BASE_URL/workflow-builds/2026.10.01/retire" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{}'
```
{% endcode %}

{% hint style="danger" %}
**Retiring a build cannot be undone.** JoobQUI refuses to retire a build (`409 build_in_use`) if it is still the promoted default or still has open runs pinned to it (unless you pass `"force": true`, which leaves those runs waiting until you re-pin them).
{% endhint %}
{% endstep %}
{% endstepper %}

## See also

- [Workflows and sagas](https://joobq-website.onrender.com/docs/explanation/durable-workflows): how runs are pinned to a build.
