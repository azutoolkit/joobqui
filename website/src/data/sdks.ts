// How to add JoobQ to a project, in each of the 9 languages. Shown as tabs on the landing page (the docs
// site's SDK page is docs/site/develop/index.md). Every line is checked against the joobqui repository:
// - Crystal: the shards joobq (MIT) and joobq_pro (commercial, private repository), as in joobqui's shard.yml.
// - The other 8: the SDKs in sdks/<lang>/, generated from templates/sdks/** by src/services/sdk_generator.cr
//   (`joobqui-selfhosted sdk:generate [--lang LANG]`). None is published to a package registry: only
//   sdks/go/go.mod (module github.com/azutoolkit/joobq-sdk-go) and sdks/rust/Cargo.toml (crate joobq) are
//   manifests, and examples/polyglot-demo/ uses every SDK by path (Go `replace`, Cargo `path`,
//   require_relative, require_once, sys.path, a relative import). The tabs show exactly that.
// Do not add registry commands (pip install, npm install, ...) until a package is really published.

import type { CodeExample } from './code-examples';
import { site } from './site.config';

export const sdkHeading = {
  eyebrow: 'Nine languages',
  title: 'Workers in the language your service is written in',
  intro:
    'Crystal jobs and workflows run natively on the JoobQ shards. Python, TypeScript, Ruby, Go, Rust, Java, PHP and .NET workers use thin SDKs that talk to the SDK gateway of a self-hosted JoobQUI (`/api/v1/sdk`) with the server’s SDK token: they long-poll for tasks, renew their leases and complete or fail them with a stack trace, and never connect to Redis. Jobs are Core; SDK workflows need a JoobQ Pro key on the server.',
  note: 'Registry packages: on the roadmap. The 8 SDKs are not published to package registries yet. Copy `sdks/<language>` from the joobqui repository into your project and reference it by path.',
};

/** Where every non-Crystal tab expects the copied SDK; the paths in the samples below use it. */
const vendor = 'vendor/joobq-sdk';
const gateway = 'export JOOBQ_GATEWAY_URL=http://127.0.0.1:8080   # the JoobQUI server\nexport JOOBQUI_SDK_TOKEN=...                       # JOOBQUI_SDK_TOKEN set on the server';

export const sdkInstall: CodeExample[] = [
  {
    id: 'crystal',
    label: 'Crystal',
    badge: 'Native shard',
    caption: 'JoobQ is a shard; JoobQ Pro (workflows) is a commercial shard in a private repository and brings the joobq revision it was tested with, so list one or the other.',
    files: [
      {
        filename: 'shard.yml',
        lang: 'yaml',
        code: `dependencies:
  # Queues and jobs (MIT)
  joobq:
    github: azutoolkit/joobq
    version: "= ${site.versions.core}"

  # Or durable workflows, with JoobQ Pro (needs read access to the repository)
  # joobq_pro:
  #   github: azutoolkit/joobq-pro
  #   version: "= ${site.versions.pro}"`,
      },
      {
        filename: 'terminal',
        lang: 'bash',
        code: `shards install

# src/worker.cr
#   require "joobq"         # or: require "joobq_pro"`,
      },
    ],
  },
  {
    id: 'python',
    label: 'Python',
    badge: 'Via JoobQUI gateway',
    caption: 'One package, `joobq`, standard library only. Not on PyPI: copy it and put its folder on the import path.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `mkdir -p ${vendor}/python
cp -r joobqui/sdks/python/joobq ${vendor}/python/
export PYTHONPATH=${vendor}/python
${gateway}`,
      },
      {
        filename: 'app.py',
        lang: 'python',
        code: `import os
from joobq import Job, JoobQClient, JoobQWorker

client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])`,
      },
    ],
  },
  {
    id: 'typescript',
    label: 'TypeScript',
    badge: 'Via JoobQUI gateway',
    caption: 'One file, `index.ts`, on Node built-ins (`fetch`, `node:crypto`). Not on npm: import it by path.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `mkdir -p ${vendor}/typescript
cp joobqui/sdks/typescript/src/index.ts ${vendor}/typescript/
${gateway}`,
      },
      {
        filename: 'app.ts',
        lang: 'typescript',
        code: `import { JoobQClient, JoobQWorker, defineJob } from './${vendor}/typescript/index.ts'

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQUI_SDK_TOKEN!)`,
      },
    ],
  },
  {
    id: 'ruby',
    label: 'Ruby',
    badge: 'Via JoobQUI gateway',
    caption: 'One file, `lib/joobq.rb`, on `json` and `net/http`. Not a published gem: require it by path.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `mkdir -p ${vendor}/ruby
cp -r joobqui/sdks/ruby/lib ${vendor}/ruby/
${gateway}`,
      },
      {
        filename: 'app.rb',
        lang: 'ruby',
        code: `require_relative "${vendor}/ruby/lib/joobq"

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'go',
    label: 'Go',
    badge: 'Via JoobQUI gateway',
    caption: 'Module `github.com/azutoolkit/joobq-sdk-go` (Go 1.22, no dependencies). It is not fetchable with `go get`: point the module path at the copy with `replace`.',
    files: [
      {
        filename: 'go.mod',
        lang: 'text',
        code: `module example.com/billing

go 1.22

require github.com/azutoolkit/joobq-sdk-go v0.1.0

replace github.com/azutoolkit/joobq-sdk-go => ./${vendor}/go`,
      },
      {
        filename: 'main.go',
        lang: 'go',
        code: `// cp -r joobqui/sdks/go ${vendor}/go
import joobq "github.com/azutoolkit/joobq-sdk-go"

client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'rust',
    label: 'Rust',
    badge: 'Via JoobQUI gateway',
    caption: 'Crate `joobq` 0.1.0 (edition 2021; pinned dependencies: serde, serde_json, ureq with rustls, signal-hook). Not on crates.io: add it as a path dependency.',
    files: [
      {
        filename: 'Cargo.toml',
        lang: 'toml',
        code: `# cp -r joobqui/sdks/rust ${vendor}/rust
[dependencies]
joobq = { path = "${vendor}/rust" }`,
      },
      {
        filename: 'src/main.rs',
        lang: 'text',
        code: `use joobq::{JobDef, JoobQClient, Workflow};

let client = JoobQClient::new(env::var("JOOBQ_GATEWAY_URL")?, env::var("JOOBQUI_SDK_TOKEN")?);`,
      },
    ],
  },
  {
    id: 'java',
    label: 'Java',
    badge: 'Via JoobQUI gateway',
    caption: 'One source file, `io/joobq/JoobQClient.java`, on the JDK only (`java.net.http`, records). Not on Maven Central: compile it with your sources.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `mkdir -p ${vendor}/java
cp -r joobqui/sdks/java/src ${vendor}/java/
javac -d out $(find ${vendor}/java/src/main/java -name '*.java') App.java
${gateway}
java -cp out App`,
      },
      {
        filename: 'App.java',
        lang: 'java',
        code: `import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JobDefinition;

JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));`,
      },
    ],
  },
  {
    id: 'php',
    label: 'PHP',
    badge: 'Via JoobQUI gateway',
    caption: 'One file, `src/JoobQClient.php`, namespace `JoobQ` (readonly properties). Not on Packagist: require it by path.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `mkdir -p ${vendor}/php
cp -r joobqui/sdks/php/src ${vendor}/php/
${gateway}`,
      },
      {
        filename: 'app.php',
        lang: 'php',
        code: `<?php
require_once __DIR__ . '/${vendor}/php/src/JoobQClient.php';

use JoobQ\\JoobQClient;
use JoobQ\\JoobQWorker;

$client = new JoobQClient(getenv('JOOBQ_GATEWAY_URL'), getenv('JOOBQUI_SDK_TOKEN'));`,
      },
    ],
  },
  {
    id: 'dotnet',
    label: '.NET',
    badge: 'Via JoobQUI gateway',
    caption: 'One file, `JoobQClient.cs`, namespace `JoobQ`, on `System.Net.Http` and `System.Text.Json`. Not on NuGet: copy it into your project folder.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `# SDK-style projects compile every .cs file under the project folder
mkdir -p ${vendor}/dotnet
cp joobqui/sdks/dotnet/JoobQClient.cs ${vendor}/dotnet/
${gateway}
dotnet run`,
      },
      {
        filename: 'Program.cs',
        lang: 'csharp',
        code: `using JoobQ;

var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!);`,
      },
    ],
  },
];

/** The language tiles of #sdks: plain monograms drawn for the page (no logos). `id` is the install tab's id. */
export const sdkGlyphs: { id: string; label: string; mark: string; native?: boolean }[] = [
  { id: 'crystal', label: 'Crystal', mark: 'Cr', native: true },
  { id: 'python', label: 'Python', mark: 'Py' },
  { id: 'typescript', label: 'TypeScript', mark: 'TS' },
  { id: 'ruby', label: 'Ruby', mark: 'Rb' },
  { id: 'go', label: 'Go', mark: 'Go' },
  { id: 'rust', label: 'Rust', mark: 'Rs' },
  { id: 'java', label: 'Java', mark: 'Jv' },
  { id: 'php', label: 'PHP', mark: 'Php' },
  { id: 'dotnet', label: '.NET', mark: '.N' },
];

// The data flow under the tabs, as docs/site/evaluate/architecture.md draws it: SDK workers reach only the gateway
// (HTTPS, SDK token, long-poll), Crystal workers use Redis directly, the console API keeps accounts, tokens and the
// audit trail in PostgreSQL, and the only call out of the network is the licence check-in every 15 minutes.
export const sdkFlow = {
  eyebrow: 'Data flow',
  title: 'SDK workers talk to the gateway, never to Redis',
  network: 'Your network',
  sdk: { kicker: 'Your SDK workers', title: 'Python · TypeScript · Ruby · Go · Rust · Java · PHP · .NET' },
  ops: { kicker: 'Operators', title: 'Browser · console at /ui/' },
  crystal: { kicker: 'Your Crystal workers', title: 'joobq + joobq_pro shards' },
  server: {
    kicker: 'joobqui-selfhosted · one or more instances',
    title: 'JoobQUI server',
    parts: [
      { name: 'SDK gateway', path: '/api/v1/sdk', tone: 'accent' },
      { name: 'Console API', path: '/api/v1', tone: 'ok' },
      { name: 'Workflow engine', path: 'conducts SDK runs · Pro', tone: 'pro' },
    ],
    checkin: 'Only outbound call: licence check-in every 15 min → app.joobq.io',
  },
  redis: { title: 'Redis 6.2+', detail: 'queues · leases · workflow histories' },
  postgres: { title: 'PostgreSQL', detail: 'accounts · token hashes · audit' },
  links: {
    sdk: 'HTTPS · SDK token · long-poll',
    ops: 'HTTPS · session cookie',
    crystal: 'the same Redis, directly: no gateway in between',
  },
  caption:
    'The gateway holds the one implementation of retries, dead letters, leases and delays, so every language gets the same rules, and enqueues and starts are audited. More throughput comes from more server instances.',
};
