// How to add JoobQ to a project, in each language of languages.ts. Shown as tabs on the Languages page (the docs
// site's SDK page is docs/site/develop/index.md). Every line is checked against the joobqui repository:
// - Crystal: the shards joobq (MIT) and joobq_pro (commercial, private repository), as in joobqui's shard.yml.
// - The others: the SDKs in sdks/<lang>/, generated from templates/sdks/** by src/services/sdk_generator.cr
//   (`joobqui-selfhosted sdk:generate [--lang LANG]`). One version for all (site.versions.sdk); published (checked against the
//   registries' own APIs on 2026-11-17): Python on PyPI (`joobq`), TypeScript on npm (`joobq`), Ruby on RubyGems (`joobq`),
//   Rust on crates.io (`joobq`), Go through the module proxy (`github.com/azutoolkit/joobq-sdk-go`, a mirror
//   repository tagged by .github/workflows/sdks-publish.yml), PHP on Packagist (`azutoolkit/joobq`, checked on
//   2026-11-18, read from the mirror `azutoolkit/joobq-sdk-php`). Not on a registry yet: Java (Maven Central)
//   and .NET (NuGet); their tabs copy the SDK from sdks/<lang>/ and reference it by path, as
//   examples/polyglot-demo/ does for every SDK. Elixir (`joobq_ex`, Elixir 1.16+) is new: it is not on Hex yet
//   (hex.pm answered 404 on 2026-11-17); its tab shows the git dependency of docs/site/develop/index.md, whose
//   tag is the server's release tag (v + site.versions.sdk), which does not exist before the first tagged release.
// Add a registry command (pip install, ...) only after the package is really there; the install lines are the ones in
// templates/sdks/<lang>/README.md.j2.

import type { CodeExample } from './code-examples';
import { site } from './site.config';
import { languages, languageCount, sdkNames, sdkNamesDotted, jobsOnlyNote } from './languages';

export const sdkHeading = {
  eyebrow: `${languageCount.TotalWord} languages`,
  title: 'Workers in the language your service is written in',
  intro: `Crystal jobs and workflows run natively on the JoobQ shards. ${sdkNames} workers use thin SDKs that talk to the SDK gateway of a self-hosted JoobQUI (\`/api/v1/sdk\`) with the server’s SDK token: they long-poll for tasks, renew their leases and complete or fail them with a stack trace, and never connect to Redis. Jobs are Core; SDK workflows need a JoobQ Pro key on the server.`,
  note: `Python, TypeScript, Ruby, Go, Rust and PHP install from their package registries (PyPI, npm, RubyGems, the Go module proxy, crates.io, Packagist). Java and .NET are not on Maven Central or NuGet yet: copy the SDK folder from the public repository github.com/azutoolkit/joobq-sdks and reference it by path. Elixir is new and not on Hex yet. ${jobsOnlyNote}`.trim(),
};

/** Where the tabs of the SDKs that are not on a registry yet (Java, .NET) expect the copied SDK. */
const vendor = 'vendor/joobq-sdk';
// The names the docs and examples/quickstart read: JOOBQ_GATEWAY_URL and JOOBQ_SDK_TOKEN (docs/site/develop/index.md
// "Connect"). The server's own setting is JOOBQUI_SDK_TOKEN; the worker's variable holds the same value.
const gateway = 'export JOOBQ_GATEWAY_URL=http://127.0.0.1:8080   # the JoobQUI server\nexport JOOBQ_SDK_TOKEN=...                         # the value of JOOBQUI_SDK_TOKEN on the server';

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
    caption: 'One package, `joobq`, on PyPI. Standard library only.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `pip install joobq
${gateway}`,
      },
      {
        filename: 'app.py',
        lang: 'python',
        code: `import os
from joobq import Job, JoobQClient, JoobQWorker

client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQ_SDK_TOKEN"])`,
      },
    ],
  },
  {
    id: 'typescript',
    label: 'TypeScript',
    badge: 'Via JoobQUI gateway',
    caption: 'The npm package `joobq`: an ES module with its type declarations, on Node built-ins (`fetch`, `node:crypto`).',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `npm install joobq
${gateway}`,
      },
      {
        filename: 'app.ts',
        lang: 'typescript',
        code: `import { JoobQClient, JoobQWorker, defineJob } from 'joobq'

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQ_SDK_TOKEN!)`,
      },
    ],
  },
  {
    id: 'ruby',
    label: 'Ruby',
    badge: 'Via JoobQUI gateway',
    caption: 'The gem `joobq`, on RubyGems, on `json` and `net/http`.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `gem install joobq   # or: gem "joobq" in your Gemfile
${gateway}`,
      },
      {
        filename: 'app.rb',
        lang: 'ruby',
        code: `require "joobq"

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQ_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'go',
    label: 'Go',
    badge: 'Via JoobQUI gateway',
    caption: 'Module `github.com/azutoolkit/joobq-sdk-go` (Go 1.22, no dependencies), fetched with `go get`.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `go get github.com/azutoolkit/joobq-sdk-go
${gateway}`,
      },
      {
        filename: 'main.go',
        lang: 'go',
        code: `import joobq "github.com/azutoolkit/joobq-sdk-go"

client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQ_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'rust',
    label: 'Rust',
    badge: 'Via JoobQUI gateway',
    caption: 'Crate `joobq` on crates.io (edition 2021; pinned dependencies: serde, serde_json, ureq with rustls, signal-hook).',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `cargo add joobq
${gateway}`,
      },
      {
        filename: 'src/main.rs',
        lang: 'rust',
        code: `use joobq::{JobDef, JoobQClient, Workflow};

let client = JoobQClient::new(env::var("JOOBQ_GATEWAY_URL")?, env::var("JOOBQ_SDK_TOKEN")?);`,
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
cp -r joobq-sdks/java/src ${vendor}/java/
javac -d out $(find ${vendor}/java/src/main/java -name '*.java') App.java
${gateway}
java -cp out App`,
      },
      {
        filename: 'App.java',
        lang: 'java',
        code: `import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JobDefinition;

JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));`,
      },
    ],
  },
  {
    id: 'php',
    label: 'PHP',
    badge: 'Via JoobQUI gateway',
    caption: 'The Composer package `azutoolkit/joobq`, on Packagist: one file, namespace `JoobQ` (readonly properties), on the `curl` and `json` extensions.',
    files: [
      {
        filename: 'terminal',
        lang: 'bash',
        code: `composer require azutoolkit/joobq
${gateway}`,
      },
      {
        filename: 'app.php',
        lang: 'php',
        code: `<?php
require __DIR__ . '/vendor/autoload.php';

use JoobQ\\JoobQClient;
use JoobQ\\JoobQWorker;

$client = new JoobQClient(getenv('JOOBQ_GATEWAY_URL'), getenv('JOOBQ_SDK_TOKEN'));`,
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
cp joobq-sdks/dotnet/JoobQClient.cs ${vendor}/dotnet/
${gateway}
dotnet run`,
      },
      {
        filename: 'Program.cs',
        lang: 'csharp',
        code: `using JoobQ;

var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQ_SDK_TOKEN")!);`,
      },
    ],
  },
  {
    id: 'elixir',
    label: 'Elixir',
    badge: 'New · via JoobQUI gateway',
    caption: `The package \`joobq_ex\` (Elixir 1.16 or newer; on \`finch\`, \`jason\` and \`telemetry\`). Not on Hex yet: it installs from the public joobq-sdks repository as a git dependency, pinned to your server’s release tag.`,
    files: [
      {
        filename: 'mix.exs',
        lang: 'elixir',
        code: `defp deps do
  [
    {:joobq_ex, git: "https://github.com/azutoolkit/joobq-sdks.git", sparse: "elixir", tag: "v${site.versions.sdk}"}
  ]
end`,
      },
      {
        filename: 'lib/my_app/application.ex',
        lang: 'elixir',
        code: `children = [
  {JoobQ,
   url: System.fetch_env!("JOOBQ_GATEWAY_URL"),
   token: System.fetch_env!("JOOBQ_SDK_TOKEN"),
   queues: ["mail"],
   workers: [MyApp.Welcome]}
]`,
      },
    ],
  },
];

/** The language tiles: each language's logo (languages.ts `icon`). `id` is the install tab's id. */
export const sdkGlyphs = languages;

// The data flow under the tabs, as docs/site/evaluate/architecture.md draws it: SDK workers reach only the gateway
// (HTTPS, SDK token, long-poll), Crystal workers use Redis directly, the console API keeps accounts, tokens and the
// audit trail in PostgreSQL, and the only call out of the network is the licence check-in every 15 minutes.
export const sdkFlow = {
  eyebrow: 'Data flow',
  title: 'SDK workers talk to the gateway, never to Redis',
  network: 'Your network',
  sdk: { kicker: 'Your SDK workers', title: sdkNamesDotted },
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
