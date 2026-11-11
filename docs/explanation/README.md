---
description: >-
  The JoobQUI concepts: the security model and how SDK workers reach the
  gateway; the rest live in the JoobQ explanation section.
icon: lightbulb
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

# 💡 Explanation

**Explanation** guides step back from individual tasks and flags to answer *"Why is JoobQUI designed this way, and how do the pieces work together under the hood?"*

The concepts behind JoobQ, Pro and JoobQUI live in the Evaluate section of the [documentation site](https://www.joobq.io/docs/evaluate/). Two of them are about JoobQUI itself:

| Topic | What it explains |
| --- | --- |
| [Security model](security-audit-and-redaction.md) | Tokens and roles, the audit log, masked and sealed payloads, and the checks on outgoing webhooks. |
| [Polyglot SDKs and the gateway](how-workers-run-your-code.md) | How workers in eight languages run jobs and workflows through the SDK gateway. |

For the architecture, workflows and sagas, see [Architecture and deployment](https://www.joobq.io/docs/evaluate/architecture.html) and [Durable workflows](https://www.joobq.io/docs/develop/workflows/).
