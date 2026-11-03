---
description: >-
  Protect PII and sensitive job arguments at rest in Redis, dead letters, and
  backups using AES-256-GCM encrypted_property and JOOBQUI_PAYLOAD_KEYS.
icon: lock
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

# Encrypt Sensitive Job Fields at Rest

By default, JoobQUI masks any job argument whose name looks like a secret (`password`, `token`, `secret`, `api_key`, `auth`, etc.) before displaying it in the console or returning it from the API. However, masking happens at read time—the underlying JSON in Redis, dead letters, and Redis backups is still plain text unless you seal it.

When a job carries sensitive personal data (such as a customer's email address, phone number, or private note), you can encrypt specific fields at rest using JoobQ's **`encrypted_property`** and **`JOOBQUI_PAYLOAD_KEYS`**.

```mermaid
sequenceDiagram
    autonumber
    participant App as Enqueuer / API
    participant Redis as Redis (Queues & DLQ)
    participant Console as JoobQUI Console
    participant Worker as Queue Worker

    App->>App: Seal @email & @note with AES-256-GCM<br/>(First key in JOOBQUI_PAYLOAD_KEYS)
    App->>Redis: Store ciphertext (bound to job_name + field)
    Redis-->>Console: Inspect Job / Dead Letter
    Console-->>Console: Displays "[encrypted]" 🔒
    Redis->>Worker: Claim Job
    Worker->>Worker: Decrypt @email & @note in memory<br/>before calling #perform
```

---

## Step-by-Step Setup & Key Rotation

{% stepper %}
{% step %}
### Declare `encrypted_property` on Your Job Struct

Use `encrypted_property` instead of `property` for every field that should be sealed at rest with AES-256-GCM. Always pass an explicit `job_name:` so that renaming your Crystal struct in the future doesn't break the authenticated associated data (AAD) of already-queued jobs:

{% code title="src/jobs/sealed_email_job.cr" lineNumbers="true" %}
```crystal
struct SealedEmailJob
  include JoobQ::Job

  @queue = "sealed_email"
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms

  # Sealed at rest in Redis, retries, and dead letters; shown as "[encrypted]" in JoobQUI
  encrypted_property email : String = "", job_name: "SealedEmailJob"
  encrypted_property note : String = "", job_name: "SealedEmailJob"

  # Plain property: visible in the console for filtering and triage
  property template : String = "welcome"

  def initialize
  end

  def initialize(@email : String, @template : String = "welcome", @note : String = "")
  end

  def perform
    return if email.empty?

    # Inside #perform, `email` and `note` are automatically decrypted plain Strings!
    JoobQUI::EmailService.new.send_welcome_email(email, email.partition('@').first) if template == "welcome"
  end
end
```
{% endcode %}
{% endstep %}

{% step %}
### Generate and Configure `JOOBQUI_PAYLOAD_KEYS`

Generate a 32-byte key (64 hex characters or base64) and prefix it with a short key identifier (e.g., `k2026_11:`):

{% code title="Generate Payload Key" %}
```sh
echo "k2026_11:$(openssl rand -hex 32)"
# Example output:
# k2026_11:4f8a9c0e1b2d3f4a5c6e7b8d9f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f80
```
{% endcode %}

Set `JOOBQUI_PAYLOAD_KEYS` to this value on **every process that enqueues or runs the job** (your application enqueuers, `joobqui-worker`, and `joobqui-agent` / `joobqui-selfhosted`):

{% code title="Environment Variable" %}
```sh
export JOOBQUI_PAYLOAD_KEYS="k2026_11:4f8a9c0e1b2d3f4a5c6e7b8d9f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f80"
```
{% endcode %}

{% hint style="warning" %}
**Fail-Safe Startup Check**: If a worker process starts a queue whose `job_class` uses `encrypted_property` (such as the `sealed_email` queue in `config/joobq.production.yml`) and `JOOBQUI_PAYLOAD_KEYS` is missing, the worker refuses to start with a clear `ERROR` line rather than failing jobs in a crash loop.
{% endhint %}
{% endstep %}

{% step %}
### Rotate Payload Encryption Keys with Zero Downtime

`JOOBQUI_PAYLOAD_KEYS` accepts a comma-separated list of `id:key` entries:
- The **first key** in the list seals all newly enqueued (and retried) jobs.
- **Every key** in the list can open existing jobs.

To rotate keys without losing a single queued or dead-lettered job:

1. **Generate a new key** (`k2026_12:<64-hex>`) and prepend it to `JOOBQUI_PAYLOAD_KEYS` ahead of the old key:
   {% code title="Prepend New Key" %}
   ```sh
   export JOOBQUI_PAYLOAD_KEYS="k2026_12:<new-64-hex>,k2026_11:<old-64-hex>"
   ```
   {% endcode %}
2. **Deploy the updated variable** to all enqueuers, workers, and JoobQUI services.
   - All new jobs and retries are now sealed with `k2026_12`.
   - In-flight jobs and dead letters sealed with `k2026_11` still decrypt cleanly.
3. **Drain old jobs**: Wait until all delayed jobs, retries, and dead letters sealed under `k2026_11` have either finished or been re-driven (re-driving re-encrypts the job under `k2026_12`).
4. **Remove `k2026_11`** from `JOOBQUI_PAYLOAD_KEYS` and redeploy.

{% hint style="success" %}
**What if you remove an old key too early?** JoobQ will *not* run or corrupt the job—it moves the still-sealed job to the Dead Letter Queue with the error:
`Job payload could not be decrypted: SealedEmailJob.email was sealed with key "k2026_11", which is not configured`.
Put `k2026_11` back into `JOOBQUI_PAYLOAD_KEYS` and click **Re-drive** in the console!
{% endhint %}
{% endstep %}
{% endstepper %}
