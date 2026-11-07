# Payload encryption

Chosen fields of a job are sealed (AES-256-GCM) before the job is stored, and opened again only for the worker that runs it.
They are encrypted **at rest** in Redis, in backups, in dead letters and in the console. This is Core.

- **SDKs:** list the fields in the job definition (`encrypted_fields`, `encryptedFields`, `EncryptedFields`); the client
  sends them as `encrypt_fields`. The SDK gateway seals them with `JOOBQUI_PAYLOAD_KEYS` before it writes the job and
  opens them when it hands the task out. The handler sees plain values; Redis never holds them. The fields travel in plain
  text from your app to the gateway, so reach the gateway over HTTPS.
- **Crystal:** declare the field with `encrypted_property` and an explicit `job_name:`; the process seals it itself with
  the same keys.

<!--@include: ../snippets/job-sealed.md-->

## Keys

`JOOBQUI_PAYLOAD_KEYS` is a comma-separated list of `id:key` entries; a key is 64 hex digits or the base64 of 32 bytes
(`id:$(openssl rand -base64 32)`). The **first** entry seals, every entry opens. Set the same value on every process that
seals or opens such a job: the server (for SDK jobs) and every Crystal process.

- Without a key, the gateway refuses a job that asks for `encrypt_fields` (`422`: `encrypt_fields requested, but
  JOOBQUI_PAYLOAD_KEYS is not configured`).
- A Crystal worker whose queues include an encrypted job class refuses to start without a key, and any process refuses a
  malformed value.
- `JOOBQUI_PAYLOAD_KEY` is the earlier name, read when `JOOBQUI_PAYLOAD_KEYS` is unset.

**Rotate** by adding the new key first (it then seals), and drop the old one only when no job sealed with it can still
exist (queued, delayed, retrying or dead). Renaming a Crystal job class or field makes its existing values unreadable,
which is why `job_name:` is explicit.

**Plain-text jobs of an encrypted class** are dead-lettered by default, because anyone who can write to Redis could
otherwise run an unsealed job. `JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS=true` lets a worker run them, only while draining jobs
written before encryption.

## What it is not

It is not encryption of jobs in general: the other fields, the job's name and its queue are plain, the value is plain while
the job runs and in whatever your code logs, and the length of a sealed value is not hidden.
