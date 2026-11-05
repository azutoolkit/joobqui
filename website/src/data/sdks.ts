// How to add JoobQ to a project, in each of the 9 languages. Shown as tabs on the landing page and on
// /docs/reference/sdk-installation. Every line is checked against the joobqui repository:
// - Crystal: the shards joobq (MIT) and joobq_pro (commercial, private repository), as in joobqui's shard.yml.
// - The other 8: the SDKs in sdks/<lang>/, generated from templates/sdks/** by src/services/sdk_generator.cr and
//   published by .github/workflows/sdk-release.yml under the names below (SdkGenerator::SDK_VERSION, one version
//   for all 8). The package names are the ones in templates/sdks/<lang>/ (pyproject.toml, package.json, the gemspec,
//   Cargo.toml, pom.xml, composer.json, the csproj; Go's go.mod). Copying sdks/<lang> stays the fallback (note).

import type { CodeExample } from './code-examples';
import { site } from './site.config';

export const sdkHeading = {
  eyebrow: 'Nine languages',
  title: 'Workers in the language your service is written in',
  intro:
    'Crystal jobs and workflows run natively on the JoobQ shards. Python, TypeScript, Ruby, Go, Rust, Java, PHP and .NET workers use thin SDKs that talk to the JoobQUI SDK gateway (`/api/v1/sdk`) with the server SDK token: poll tasks, heartbeat, complete or fail them with a stack trace.',
  note: 'The 8 SDKs are published from the tag `sdk-v0.1.0` on. Before a version is on a registry, copy `sdks/<language>` from the joobqui repository into your project and reference it by path, as `examples/polyglot-demo` does.',
};

/** The SDK version every package is published under (SdkGenerator::SDK_VERSION). */
const sdk = '0.1.0';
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
    caption: 'Package `joobq-sdk` on PyPI, module `joobq`, standard library only (Python 3.9+).',
    files: [
      { filename: 'terminal', lang: 'bash', code: `pip install joobq-sdk==${sdk}\n${gateway}` },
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
    caption: 'Package `@joobq/sdk` on npm: ESM with type declarations, no runtime dependencies (Node 20+).',
    files: [
      { filename: 'terminal', lang: 'bash', code: `npm install @joobq/sdk@${sdk}\n${gateway}` },
      {
        filename: 'app.ts',
        lang: 'typescript',
        code: `import { JoobQClient, JoobQWorker, defineJob } from '@joobq/sdk'

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQUI_SDK_TOKEN!)`,
      },
    ],
  },
  {
    id: 'ruby',
    label: 'Ruby',
    badge: 'Via JoobQUI gateway',
    caption: 'Gem `joobq-sdk` on RubyGems; you `require "joobq"`. Standard library only (Ruby 3.1+).',
    files: [
      { filename: 'Gemfile', lang: 'ruby', code: `gem "joobq-sdk", "${sdk}"` },
      {
        filename: 'app.rb',
        lang: 'ruby',
        code: `require "joobq"

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'go',
    label: 'Go',
    badge: 'Via JoobQUI gateway',
    caption: 'Module `github.com/azutoolkit/joobq-sdk-go` (Go 1.22+, no dependencies).',
    files: [
      { filename: 'terminal', lang: 'bash', code: `go get github.com/azutoolkit/joobq-sdk-go@v${sdk}\n${gateway}` },
      {
        filename: 'main.go',
        lang: 'go',
        code: `import joobq "github.com/azutoolkit/joobq-sdk-go"

client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))`,
      },
    ],
  },
  {
    id: 'rust',
    label: 'Rust',
    badge: 'Via JoobQUI gateway',
    caption: 'Crate `joobq-sdk` on crates.io; its library is `joobq` (edition 2021).',
    files: [
      { filename: 'Cargo.toml', lang: 'toml', code: `[dependencies]\njoobq-sdk = "${sdk}"` },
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
    caption: 'Artifact `io.joobq:joobq-sdk` on Maven Central, on the JDK only (`java.net.http`, JDK 17+).',
    files: [
      {
        filename: 'pom.xml',
        lang: 'text',
        code: `<dependency>
  <groupId>io.joobq</groupId>
  <artifactId>joobq-sdk</artifactId>
  <version>${sdk}</version>
</dependency>`,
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
    caption: 'Package `joobq/sdk` on Packagist, namespace `JoobQ` (PHP 8.1+).',
    files: [
      { filename: 'terminal', lang: 'bash', code: `composer require joobq/sdk:${sdk}\n${gateway}` },
      {
        filename: 'app.php',
        lang: 'php',
        code: `<?php
require __DIR__ . '/vendor/autoload.php';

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
    caption: 'Package `JoobQ.Sdk` on NuGet, namespace `JoobQ`, on `System.Net.Http` and `System.Text.Json` (.NET 8+).',
    files: [
      { filename: 'terminal', lang: 'bash', code: `dotnet add package JoobQ.Sdk --version ${sdk}\n${gateway}\ndotnet run` },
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
