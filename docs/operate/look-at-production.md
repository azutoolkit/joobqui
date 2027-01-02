# Look at production

The console shows your jobs. This shows the server itself: its requests, their SQL and its errors, in the development
dashboard of Azu, the framework JoobQUI is built on. It is off until you list somebody, changes nothing unless you allow that
too, and answers only on the machine or in the container the server runs in.

You need SSH into that place, an Ed25519 SSH key, and the [Azu CLI](https://azutoolkit.org/docs/cli/), 0.14.0 or later.

## The first time

Say where the server runs:

```sh
azu connect deploy@jobs-1.example.com
```

Compare the fingerprint it shows with the one your host publishes, and answer `yes`. The command then prints the one
variable the server needs, with your public key in it:

```sh
REMOTE_DASHBOARD_PEOPLE="ana ssh-ed25519 AAAA..."
```

Put it in the environment of the server and restart it. Several people are separated by `;`. It is not on the Settings page:
an admin of the console must not be able to add a key.

- **On Render** the service needs a paid instance type: a free one has no SSH. Its SSH address, such as
  `srv-...@ssh.oregon.render.com`, is under **Connect**, **SSH**, and the variable goes under **Environment**.
- **In a container** the listener is inside it, where an SSH server on the machine outside does not reach it. The image has no
  SSH server; it is prepared for a host that brings its own, as Render does.

Never publish port 7070, and never route a public address to it.

## Look

```sh
azu connect joobqui
```

It asks why, signs with your SSH key, and opens the browser. **Ctrl-C** ends the visit, and so does its time: an hour, or
what you say with `--minutes`.

The name of the deployment you sign for is the public address (`JOOBQUI_PUBLIC_URL`), or the one Render gave the service. The
server does not start with somebody on the list and no address: set that, or `REMOTE_DASHBOARD_URL`.

## Who can get in

Whoever has SSH to the server and a key on the list, without asking anybody, whatever their role in the console. With SSH
they can already read its secrets, so this gives them little that is new, but keep that group small.

To have a second person agree to each visit, name who may approve:

```sh
REMOTE_DASHBOARD_APPROVERS="sam ssh-ed25519 AAAA..."
```

`azu connect` then prints a request to send to one of them, who reads and signs it with `azu approve`. Nobody approves their
own. [Inspect production from your machine](https://azutoolkit.org/docs/azu/how-to/deployment/inspect-production) has the
details.

## What it shows

- **This server only.** With several instances you see the one you connected to, and never a worker: jobs run there.
- **From the moment somebody looks.** Requests and SQL are kept in memory while a visit lasts, and then forgotten.
- **Shapes, not contents.** Headers, cookies and bodies are never kept, so no job's arguments are either. SQL is shown without
  its values and a path without its query. Names in a path, such as a queue or a job id, are shown. An error's message is free
  text, which Azu cleans as well as it can: treat the page as internal.
- **Nothing to change**, unless you [allow changes](#change-something).

A restart ends the visit; run `azu connect` again.

## Change something

Looking changes nothing. To allow changes too, set this beside `REMOTE_DASHBOARD_PEOPLE` and restart:

```sh
REMOTE_DASHBOARD_EDIT=tasks
```

Then connect with `--edit`, which needs the azu CLI 0.15.0 or later:

```sh
azu connect joobqui --edit
```

The page has a red **EDIT MODE** bar. Press **Run** at a task: nothing has changed yet. Your terminal shows what would happen; answer `y`, and
your SSH key signs exactly that. Where there are approvers, one of them signs each change instead, with `azu approve`.

There is one task, `retention:run`: one pass that deletes dead letters older than `JOOBQUI_DLQ_RETENTION_DAYS`, as the server
does by itself every so often. A pass has a limit; run it again when more are due. Without that variable it deletes nothing. Queues and jobs are changed in the console, with its roles.

## Who has looked

The [audit log](./auditing.md) has a `dashboard.open` for each visit, with the name, the key, who approved it and why, written
**before** anything is shown. When it cannot be written, nobody gets in. `dashboard.close` says how the visit ended; it is missing
when the process was killed during one. Both have the visit's id as their request id.

A change is a `dashboard.change` with the outcome `pending`, written **before** it is made, with who signed it. When it cannot be
written, the change is not made. `dashboard.change_result` says how it went.

## Turn it off

Remove `REMOTE_DASHBOARD_PEOPLE`, or set `REMOTE_DASHBOARD_ENABLED=false`, and restart the server.
