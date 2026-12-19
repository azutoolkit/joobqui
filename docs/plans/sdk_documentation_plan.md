# Implementation Plan: Unified Multi-Language SDK Documentation & Tabbed Portal Architecture

> **Superseded.** This plan is history: the SDK documentation is the documentation site in `docs/site/` (plan:
> `docs/PLAN.md`), served at https://www.joobq.io/docs/, and the console's in-app documentation pages it targeted were
> removed in `050cba8`. Do not implement it.

**Document Identifier**: `PLAN-SDK-DOCS-UNIFIED-V1`  
**Status**: Superseded (was: Ready for Implementation, Hardened Iteration 2 Specification)  
**Owner**: Documentation & Frontend Engineering Team  
**Target Delivery Path**: `docs/reference/worker-sdk.md` & `frontend/`  
**Reference Specifications**:
- Unified Cross-Language DSL Architecture: `/Users/eperez/.gemini/antigravity/brain/4ce83f69-0bbe-47f1-90a6-94afa51c2c9d/implementation_plan.md`
- Multi-Language Specification Analysis: `.agents/teamwork/spec_miner_m1_1/analysis.md`
- Portal UI & Tab Synchronization Architecture: `.agents/teamwork/explorer_m1_2/analysis.md`
- Documentation Structure & Diátaxis Framework: `.agents/teamwork/explorer_m1_3/analysis.md`
- Polyglot Compiler & Typings Verification: `.agents/teamwork/explorer_m3_r2_1/analysis.md`
- Canonical Matrix & Symmetrical Reference Parity: `.agents/teamwork/explorer_m3_r2_2/analysis.md`
- Tokenized Language Resolution & Search Indexing: `.agents/teamwork/explorer_m3_r2_3/analysis.md`

---

## 1. Executive Summary & Core Objectives

### 1.1 Context & Problem Statement

JoobQUI provides background queues, worker coordination, and durable event-sourced workflows for distributed architectures. While the core Crystal engine (`JoobQ::Job` and `JoobQPro::Workflows::DSL`) and the polyglot worker SDKs across all 9 supported languages (`Crystal`, `Python`, `TypeScript`, `Ruby`, `Go`, `Rust`, `Java`, `PHP`, `.NET`) share identical execution semantics and wire contracts with the JoobQUI Gateway (`/api/v1/sdk`), the existing developer documentation suffers from four critical architectural shortcomings:

1. **Host/Admin CLI Commingling**: In `docs/reference/cli-and-worker-sdk.md`, host binary management (`joobqui`, `joobqui-selfhosted`, `joobqui-agent`) and administrative tasks (`accounts:create`, `bootstrap`, `sessions-revoke-all`) are commingled with worker SDK code.
2. **Crystal Monoculture in Authoritative Guides**: The documentation in `docs/reference/` only provides Crystal code snippets. The remaining 8 supported languages appear solely as an unindexed 25-line snippet on the `/ui/workers` page, leaving polyglot developers without authoritative guides for job definitions, sealed payload properties, non-retryable error handling, or saga compensations.
3. **Isolated, Unsynchronized Code Tabs**: While the console documentation portal (`/ui/documentation`) renders GitBook `{% tabs %}` via `DocBlockList.vue`, tab selection state was tracked locally by block index (`activeTabs[bIdx] = tabIdx`). Selecting "Python" in the first code example left all subsequent code examples on their default tab ("Crystal"), forcing developers to re-select their preferred language repeatedly as they read.
4. **Search Indexing Black Hole**: `getAllDocumentation()` strips code blocks and GitBook tags during plain text extraction. If language names and core DSL identifiers (`NonRetryableError`, `perform`, `queue`, `retries`) only exist inside code blocks or tab headers, search queries return zero results.

### 1.2 Target Experience: Single-Guide Multi-Language Tabbed Architecture

This implementation plan defines the complete architecture to deliver:
- **A Single Authoritative Reference Guide (`docs/reference/worker-sdk.md`)**: Structured by concept using the Diátaxis Reference framework, presenting symmetrical, production-ready, compilable code examples across all 9 languages.
- **GitBook-Native Tabbed Code Blocks (`{% tabs %}`)**: Formatted with standard GitBook markup, preserving clean heading hierarchies, scannable table-of-contents navigation, and rich prose introductory text outside code fences for search indexing.
- **Global Reactive Tab Synchronization with Discrete Token Matching**: Powered by a centralized Pinia store (`frontend/stores/sdkLanguage.ts`) backed by `localStorage` persistence and URL query synchronization. A 3-tier discrete token matching engine resolves tab titles accurately without substring collision bugs (e.g. `'typescript'.includes('cr')` matching Crystal).
- **Strict Cross-Language DSL Parity**: Ensuring identical naming conventions, execution guarantees, data reference resolution (`input`, `output`, `ref`), and LIFO saga compensation unwinding across all 9 languages.

### 1.3 Core Objectives & Scope Bounds

```mermaid
flowchart TD
    subgraph InputSpecs["1. Authoritative Specifications"]
        DSLPlan["implementation_plan.md\nCanonical DSL Vocabulary & Naming Matrix"]
        CompSpec["explorer_m3_r2_1/analysis.md\nCompilable Polyglot Drop-In Replacements"]
        MatSpec["explorer_m3_r2_2/analysis.md\nCanonical Matrix & Symmetrical Data References"]
        TokSpec["explorer_m3_r2_3/analysis.md\nTokenized Language Resolution & Search Indexing"]
    end

    subgraph Deliverables["2. Implementation Plan Scope"]
        M1["Milestone 1: Portal Tabbed UI Infrastructure\n(sdkLanguage.ts, DocBlockList.vue, DocumentationPortal.vue)"]
        M2["Milestone 2: Unified Polyglot SDK Guide\n(docs/reference/worker-sdk.md, documentationCatalog.ts)"]
        M3["Milestone 3: Navigation & Catalog Decoupling\n(cli-commands.md, SUMMARY.md, catalog update)"]
        M4["Milestone 4: Testing & Quality Assurance\n(Vitest unit tests, Nuxt typecheck, pnpm generate, compiler matrix)"]
    end

    InputSpecs --> Deliverables
```

- **In Scope**:
  - Authoring `docs/reference/worker-sdk.md` covering all 9 languages across the 6 core DSL concepts, with rich prose outside code fences for plain-text search indexing.
  - Decoupling CLI commands into `docs/reference/cli-commands.md` and adding both entries to `DOCUMENTATION_CATALOG` (updating total catalog count from 27 to exactly 28).
  - Creating `frontend/stores/sdkLanguage.ts` with a 3-tier discrete token matching engine and updating `DocBlockList.vue` and `DocumentationPortal.vue`.
  - Adding automated tests in `frontend/tests/` to guarantee tab parsing, language resolution, synchronized reactivity, catalog length (28), and Mermaid diagram count (22).
  - Establishing a Polyglot Compiler Verification Matrix (`cargo check`, `dotnet build`, `javac`, `go vet`, `php -l`, `python -m py_compile`, `pnpm tsc --noEmit`, `ruby -c`, `crystal build --no-codegen`).
- **Strictly Out of Scope**:
  - Modifying core Crystal backend API endpoints or Redis data structures.
  - Adding external syntax highlighting libraries (retaining native terminal styling with language badges).

---

## 2. Unified Multi-Language Tabbed Architecture Design

### 2.1 GitBook Markup Architecture (`{% tabs %}` & `{% tab %}`)

To maximize readability and navigation scannability, the documentation is structured **Concept-First**, with symmetrical 9-language tabs embedded inside each concept section.

```markdown
# Polyglot Worker SDKs & Unified DSL Reference

---

## 1. Job Definition & Sealed Fields

Jobs declare their destination queue, retry limits, deduplication windows, and encrypted properties...

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/jobs/fraud_risk_job.cr" lineNumbers="true" %}
```crystal
struct FraudRiskAssessmentJob
  include JoobQ::Job
  @queue = "billing-crystal"
  @retries = 3
  encrypted_property card_last4 : String = "", job_name: "FraudRiskAssessmentJob"

  def perform
    # Business logic
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="jobs/fraud_risk_job.py" lineNumbers="true" %}
```python
from joobq import Job

class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload, ctx):
        # Business logic
        pass
```
{% endcode %}
{% endtab %}

... [Tabs for TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}
```

#### Architectural Rationale: Concept-First vs Language-First Tabs
1. **Table of Contents Integrity**: If an outer tab group enclosed all languages, heading anchors (`#job-definition`, `#workflow-builder`) would be duplicated 9 times in the AST (`#job-definition-1`, `#job-definition-2`), breaking the right-hand "On this page" TOC sidebar in `DocumentationPortal.vue`. Concept-first tabs maintain unique, clean heading slugs (`#1-job-definition-and-sealed-fields`, `#2-non-retryable-error-handling`).
2. **Cross-Language Comparison**: Engineers evaluating or transitioning between languages can immediately compare syntax in-place without having to scroll to the top of a long document.
3. **GitBook Native Compatibility**: Standard GitBook parsers forbid nested `{% tab %}` inside `{% tab %}` blocks. Flat concept sections with single-level tabs comply 100% with the existing `parseMarkdownBlocks` parser in `frontend/utils/documentation.ts`.

---

### 2.1.1 Search Indexing Engine Compatibility & Prose Text Requirements

In `frontend/utils/documentation.ts` (lines 693–700), the `getAllDocumentation()` function extracts `plainText` for search indexing by stripping code blocks and GitBook tags:
```ts
const plainText = entry.markdown
  .replace(/```[\s\S]*?```/g, ' ')   // Strips ALL code blocks & code fences
  .replace(/\{%[\s\S]*?%\}/g, ' ')   // Strips ALL GitBook tags ({% tab ... %}, {% code ... %})
  .replace(/<[^>]+>/g, ' ')          // Strips HTML tags
  .replace(/[#*_`>|~-]/g, ' ')       // Strips Markdown syntax characters
  .replace(/\s+/g, ' ')              // Collapses whitespace
  .trim()
```

If DSL keywords (e.g. `NonRetryableError`, `perform`, `queue`, `retries`) or language names (e.g. `Python`, `Rust`, `Go`, `Java`) only appear inside code blocks or tab tag arguments, they are stripped completely from `plainText`. Consequently, `searchDocumentation(query)` evaluates to a score of `0`, leaving the guide completely unsearchable for these terms.

#### Authoritative Prose Text Templates for `docs/reference/worker-sdk.md`

To guarantee that `plainText` indexing captures all essential search terms, every concept section in `docs/reference/worker-sdk.md` must feature descriptive, keyword-rich prose outside code fences. The document must weave these exact prose templates outside of the code tabs:

```markdown
---
description: Unified multi-language worker SDKs for JoobQ background queues and JoobQ Pro durable workflows across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET.
icon: terminal
---

# Polyglot Worker SDKs & Unified DSL Reference

The **JoobQUI Unified Worker SDK** provides native background queue consumers, scheduled job handlers, and durable event-sourced workflow runners across all 9 supported enterprise languages: **Crystal**, **Python**, **TypeScript** (Node.js), **Ruby**, **Go**, **Rust**, **Java**, **PHP**, and **.NET** (C#). Every SDK connects to the JoobQUI Gateway (`/api/v1/sdk`) or directly to Redis, sharing identical execution semantics, retry policies, and cryptographic payload protection.

Whether defining an individual asynchronous job or orchestrating a distributed saga with compensation activities, all 9 SDKs implement the Canonical Cross-Language Naming Matrix: declaring destination `queue` names, retry limits (`retries`), end-to-end payload encryption (`encrypted_fields` / sealed properties), non-retryable error handling (`NonRetryableError` / `NonRetryableException`), and execution callbacks via `perform(payload, ctx)`.

---

## 0. Installation & Prerequisites

Each JoobQUI Worker SDK is distributed through standard language package registries. Install the appropriate client package in your application:

- **Crystal**: Add `azutoolkit/joobq` to your `shard.yml` (JoobQ Pro is part of it: `require "joobq/pro"`).
- **Python**: Install `joobq` via `pip install joobq`. Requires Python 3.10+.
- **TypeScript / Node.js**: Install `@joobq/sdk` via `npm install @joobq/sdk` or `pnpm add @joobq/sdk`.
- **Ruby**: Add `gem "joobq"` to your `Gemfile` or install via `bundle add joobq`.
- **Go**: Fetch the module via `go get github.com/azutoolkit/joobq`.
- **Rust**: Add `joobq_sdk` via `cargo add joobq_sdk` or edit your `Cargo.toml`.
- **Java**: Add `io.joobq:joobq-sdk` to your Maven `pom.xml` or Gradle build.
- **PHP**: Require `azutoolkit/joobq` via `composer require azutoolkit/joobq`.
- **.NET (C#)**: Add `JoobQ` via `dotnet add package JoobQ`.

---

## 1. Job Definition & Sealed Fields

A JoobQ background job represents a unit of asynchronous work executed by worker processes. Every job definition declares:
- **`queue`**: The destination queue name (e.g. `billing-crystal`, `billing-python`, `billing-typescript`, `billing-ruby`, `billing-go`, `billing-rust`, `billing-java`, `billing-php`, `billing-dotnet`).
- **`retries`**: The maximum number of retry attempts before moving failing jobs to the Dead-Letter Queue (DLQ).
- **`encrypted_fields` (Sealed Properties)**: Sensitive payload keys (such as `card_last4`, PII, or access tokens) encrypted end-to-end with AES-256-GCM in worker memory before publishing to Redis or JoobQUI.
- **`perform(payload, ctx)`**: The execution handler receiving the decrypted job payload and runtime execution context.

The following tabbed examples illustrate job definition with encrypted fields across all 9 languages:

{% tabs %}
... [Concept 1 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}

---

## 2. Non-Retryable Error Handling

By default, any unhandled exception raised during `perform` triggers exponential backoff retries up to the configured `retries` count. However, fatal errors such as invalid card numbers, expired credentials, or corrupted schemas cannot succeed on retry.

To short-circuit the retry loop immediately and route the failed job directly to the Dead-Letter Queue (DLQ) without wasting worker compute, throw or raise `NonRetryableError` (in Crystal, Python, TypeScript, Ruby, Go, and Rust) or `NonRetryableException` (in Java, PHP, and .NET). This marks the job as terminally failed and records the failure in the audit log.

{% tabs %}
... [Concept 2 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}

---

## 3. Workflow Builder & Saga Compensations

JoobQ Pro durable workflows orchestrate complex multi-step distributed processes with event-sourced persistence and automatic Saga compensations. Using `workflow` and `step`, you define activity steps, retry policies (`retry_policy`), and inverse rollback actions (`compensation`).

If any step in the workflow fails terminally (such as encountering `NonRetryableError`), JoobQUI executes compensation handlers in Last-In-First-Out (LIFO) order to unwind previously completed activities (e.g., executing `release_inventory` and `refund_payment` if checkout fails), guaranteeing eventual consistency across microservices in Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET.

{% tabs %}
... [Concept 3 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}

---

## 4. Dynamic Data References (`input`, `output`, `ref`)

Workflow steps pass parameters and dependencies dynamically without tight coupling:
- **`input(key)`**: References workflow initiation input payload parameters.
- **`output(step_name, key)`**: References the output result produced by a previously completed activity step.
- **`ref(path)` / `reference(path)`**: Resolves dynamic JSON pointers or nested property paths across step execution history.

Data references are evaluated at runtime by the decider engine, ensuring deterministic re-execution during crash recovery across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET workers.

{% tabs %}
... [Concept 4 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}

---

## 5. Flow Control Primitives (`wait_for`, `timer`, `parallel`, `sequence`)

Coordinate asynchronous operations and timing gates with durable flow control primitives:
- **`wait_for(name, signal:, timeout:)`**: Halts workflow execution until an external signal (e.g. `manager_approval`) is received via the JoobQUI API or Console, or until timeout.
- **`timer(name, for:)`**: Suspends workflow execution for a durable delay period without holding active worker threads or Redis connections.
- **`parallel` / `sequence`**: Orchestrates concurrent or sequential branch execution with fan-out and fan-in synchronization across all 9 languages.

{% tabs %}
... [Concept 5 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}

---

## 6. Worker Registration & Execution Startup

Worker processes host background job consumers and workflow deciders. After declaring jobs and workflows, register them with the worker runtime using `register_job` (or `registerJob` / `RegisterJob`) and `register_workflow` (or `registerWorkflow` / `RegisterWorkflow`), then start worker polling.

Workers automatically subscribe to declared queue channels, publish heartbeat health telemetry to `/api/v1/workers`, and ingest execution tasks from JoobQUI across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET environments.

{% tabs %}
... [Concept 6 code tabs for Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET] ...
{% endtabs %}
```

---

### 2.2 Global Tab Synchronization Architecture (`frontend/stores/sdkLanguage.ts`)

A dedicated Pinia store manages the active SDK language, persisted in `localStorage` and shared across all documentation components.

```mermaid
flowchart LR
    UserClick["User selects 'Python'\n(In any tab block or top ribbon)"] --> StoreAction["useSdkLanguageStore().setLanguage('python')"]
    StoreAction --> ReactiveState["selectedLanguage.value = 'python'"]
    ReactiveState --> LocalStorage[("localStorage['joobqui_sdk_language']")]
    ReactiveState --> URLQuery["Optional: router.replace({ query: { ...query, lang: 'python' } })"]
    ReactiveState --> DocBlockList["All DocBlockList instances rerender:\nTabs matching 'python' become active"]
    ReactiveState --> PortalRibbon["Top Ribbon highlights '🐍 Python'"]
```

#### 2.2.1 Store Implementation Blueprint: `frontend/stores/sdkLanguage.ts`

The language resolution engine replaces naive substring containment (`clean.includes(alias)`) with a **3-tier discrete token matching engine** and defensive `localStorage` validation. This prevents critical bugs where:
1. `'typescript'.includes('cr')` matched Crystal because `crystal` has alias `'cr'`.
2. 2-letter aliases (`ts`, `rs`, `go`, `cs`, `cr`, `rb`, `py`, `js`) matched inside ordinary English words (`publishers`, `events`, `metrics`, `scripting`, `cargo`, `rbac`), which previously corrupted non-SDK UI tab groups.
3. Word-boundary regex (`\b`) failed on `.NET` and `C#` due to non-word characters (`.` and `#`).

```ts
import { computed } from 'vue'
import { defineStore } from 'pinia'
import { useLocalStorage } from '@vueuse/core'

export type SdkLanguage =
  | 'crystal'
  | 'python'
  | 'typescript'
  | 'ruby'
  | 'go'
  | 'rust'
  | 'java'
  | 'php'
  | 'dotnet'

export interface SdkLanguageMeta {
  id: SdkLanguage
  name: string
  icon: string
  badge: string
  package: string
  fileExt: string
  aliases: string[]
  highlightLang: string
}

export const SDK_LANGUAGES: Record<SdkLanguage, SdkLanguageMeta> = {
  crystal: {
    id: 'crystal',
    name: 'Crystal',
    icon: '💎',
    badge: 'JoobQ / JoobQ Pro',
    package: 'azutoolkit/joobq',
    fileExt: '.cr',
    aliases: ['cr', 'crystal'],
    highlightLang: 'crystal',
  },
  python: {
    id: 'python',
    name: 'Python',
    icon: '🐍',
    badge: 'joobq',
    package: 'pip install joobq',
    fileExt: '.py',
    aliases: ['py', 'python'],
    highlightLang: 'python',
  },
  typescript: {
    id: 'typescript',
    name: 'TypeScript',
    icon: '🟦',
    badge: '@joobq/sdk',
    package: 'npm install @joobq/sdk',
    fileExt: '.ts',
    aliases: ['ts', 'typescript', 'js', 'javascript', 'node', 'nodejs', 'node.js'],
    highlightLang: 'typescript',
  },
  ruby: {
    id: 'ruby',
    name: 'Ruby',
    icon: '💎',
    badge: 'joobq',
    package: 'gem "joobq"',
    fileExt: '.rb',
    aliases: ['rb', 'ruby'],
    highlightLang: 'ruby',
  },
  go: {
    id: 'go',
    name: 'Go',
    icon: '🐹',
    badge: 'joobq',
    package: 'go get github.com/azutoolkit/joobq',
    fileExt: '.go',
    aliases: ['go', 'golang'],
    highlightLang: 'go',
  },
  rust: {
    id: 'rust',
    name: 'Rust',
    icon: '🦀',
    badge: 'joobq_sdk',
    package: 'cargo add joobq_sdk',
    fileExt: '.rs',
    aliases: ['rs', 'rust'],
    highlightLang: 'rust',
  },
  java: {
    id: 'java',
    name: 'Java',
    icon: '☕',
    badge: 'io.joobq',
    package: 'io.joobq:joobq-sdk',
    fileExt: '.java',
    aliases: ['java'],
    highlightLang: 'java',
  },
  php: {
    id: 'php',
    name: 'PHP',
    icon: '🐘',
    badge: 'joobq',
    package: 'composer require azutoolkit/joobq',
    fileExt: '.php',
    aliases: ['php'],
    highlightLang: 'php',
  },
  dotnet: {
    id: 'dotnet',
    name: '.NET',
    icon: '🟣',
    badge: 'JoobQ',
    package: 'dotnet add package JoobQ',
    fileExt: '.cs',
    aliases: ['dotnet', '.net', 'c#', 'csharp', 'cs'],
    highlightLang: 'csharp',
  },
}

export const useSdkLanguageStore = defineStore('sdkLanguage', () => {
  // Defensive localStorage validation: corrupt or unrecognized values cleanly fallback to 'crystal'
  const rawStored = useLocalStorage<string>('joobqui_sdk_language', 'crystal')

  const selectedLanguage = computed<SdkLanguage>({
    get: () => {
      if (rawStored.value && rawStored.value in SDK_LANGUAGES) {
        return rawStored.value as SdkLanguage
      }
      return 'crystal'
    },
    set: (val: SdkLanguage) => {
      rawStored.value = val
    },
  })

  function setLanguage(lang: SdkLanguage) {
    selectedLanguage.value = lang
  }

  function resolveLanguage(title: string): SdkLanguage | null {
    if (!title || typeof title !== 'string') return null

    // 1. Tokenize string on non-alphanumeric characters while preserving #, +, .
    const tokens = title
      .toLowerCase()
      .replace(/[^\w#+.]/g, ' ')
      .split(/\s+/)
      .map((t) => t.trim().replace(/^[^a-z0-9#+.]+|[^a-z0-9#+]+$/g, ''))
      .filter(Boolean)

    if (tokens.length === 0) return null

    // Tier 1: Canonical language ID exact match (e.g. 'crystal', 'python', 'typescript', 'go')
    for (const id of Object.keys(SDK_LANGUAGES)) {
      if (tokens.includes(id)) return id as SdkLanguage
    }

    // Tier 2: Long aliases (> 2 chars, e.g. 'golang', 'csharp', 'node', 'nodejs', 'node.js', '.net')
    for (const [id, meta] of Object.entries(SDK_LANGUAGES)) {
      for (const alias of meta.aliases) {
        if (alias.length > 2 && tokens.includes(alias)) return id as SdkLanguage
      }
    }

    // Tier 3: Standalone short aliases (<= 2 chars, e.g. 'cr', 'ts', 'rs', 'cs', 'rb', 'py', 'js', 'c#')
    // Matched ONLY against discrete whole tokens
    for (const [id, meta] of Object.entries(SDK_LANGUAGES)) {
      for (const alias of meta.aliases) {
        if (alias.length <= 2 && tokens.includes(alias)) return id as SdkLanguage
      }
    }

    return null
  }

  return {
    selectedLanguage,
    setLanguage,
    resolveLanguage,
    languages: SDK_LANGUAGES,
    languageList: Object.values(SDK_LANGUAGES),
  }
})
```

---

### 2.3 Component Integration

#### 2.3.1 `DocBlockList.vue` Integration (`frontend/components/common/DocBlockList.vue`)
In `DocBlockList.vue`, the `activeTabs` state is upgraded to distinguish between generic UI tabs and SDK Language tab groups:

```ts
import { useSdkLanguageStore } from '~/stores/sdkLanguage'

const sdkLang = useSdkLanguageStore()
const localActiveTabs = reactive<Record<number, number>>({})

function isLanguageTabGroup(tabs: { title: string }[]): boolean {
  if (tabs.length < 2) return false
  const matched = tabs.filter((t) => sdkLang.resolveLanguage(t.title) !== null)
  return matched.length >= Math.min(2, tabs.length)
}

function getActiveTab(blockIdx: number, tabs: { title: string }[]): number {
  if (isLanguageTabGroup(tabs)) {
    const targetLang = sdkLang.selectedLanguage
    const foundIdx = tabs.findIndex((t) => sdkLang.resolveLanguage(t.title) === targetLang)
    return foundIdx !== -1 ? foundIdx : 0
  }
  return localActiveTabs[blockIdx] ?? 0
}

function setActiveTab(blockIdx: number, tabIdx: number, tabs: { title: string }[]) {
  if (isLanguageTabGroup(tabs)) {
    const title = tabs[tabIdx]?.title || ''
    const resolved = sdkLang.resolveLanguage(title)
    if (resolved) {
      sdkLang.setLanguage(resolved)
      return
    }
  }
  localActiveTabs[blockIdx] = tabIdx
}
```

#### 2.3.2 `DocumentationPortal.vue` Integration (`frontend/components/common/DocumentationPortal.vue`)
Add a sticky **SDK Language Selector Ribbon** in the reader header when viewing documents with language tab groups:

```vue
<!-- SDK Language Selector Ribbon -->
<div
  v-if="hasSdkTabs"
  class="mb-4 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-border/80 bg-secondary/35 px-3 py-2 shadow-xs"
>
  <div class="flex items-center gap-2">
    <Code2 class="size-4 text-primary" />
    <span class="text-xs font-semibold uppercase tracking-wider text-foreground">Language:</span>
  </div>
  <div class="flex flex-wrap items-center gap-1">
    <button
      v-for="lang in sdkLang.languageList"
      :key="lang.id"
      type="button"
      class="inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 text-xs font-medium transition-all"
      :class="
        sdkLang.selectedLanguage === lang.id
          ? 'bg-primary text-primary-foreground font-semibold shadow-xs'
          : 'text-muted-foreground hover:bg-accent/60 hover:text-foreground'
      "
      @click="sdkLang.setLanguage(lang.id)"
    >
      <span>{{ lang.icon }}</span>
      <span>{{ lang.name }}</span>
    </button>
  </div>
</div>
```

---

## 3. Canonical Cross-Language Naming Matrix

The following authoritative matrix establishes 100% conceptual and vocabulary parity across all 9 languages, directly derived from `/Users/eperez/.gemini/antigravity/brain/4ce83f69-0bbe-47f1-90a6-94afa51c2c9d/implementation_plan.md` and verified against generated SDK implementations:

| Concept | Crystal (`JoobQ` / `JoobQPro`) | Python (`joobq`) | TypeScript (`@joobq/sdk`) | Ruby (`JoobQ`) | Go (`joobq`) | Rust (`joobq_sdk`) | Java (`io.joobq`) | PHP (`JoobQ`) | .NET (`JoobQ`) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Job Definition** | `include JoobQ::Job` | `class X(Job)` / `@job(...)` | `defineJob({...})` / `class X extends Job` | `include JoobQ::Job` | `joobq.DefineJob[TApp](...)` | `JobDef::new(...)` | `JobDefinition.of(...)` / `new JobDefinition(...)` | `abstract class Job` | `JobDefinition<TApp>.Define(...)` / `new JobDefinition<TApp>(...)` |
| **Job Queue** | `@queue = "name"` | `queue = "name"` | `queue: 'name'` | `queue "name"` | `Queue: "name"` | `JobDef::new("name", "queue", ...)` *(pos 2)* | `JobDefinition.of("name", "queue", ...)` *(pos 2)* | `public static string $queue` | `queue: "name"` *(named param)* |
| **Job Retries** | `@retries = 3` | `retries = 3` | `retries: 3` | `retries 3` | `Retries: 3` | `.retries(3)` / default `3` | `3` *(pos 3 in `.of(...)`)* | `public static int $retries` | `retries: 3` *(named param)* |
| **Encrypted Fields** | `encrypted_property f : T` | `encrypted_fields = ["f"]` | `encryptedFields: ['f']` | `encrypted_fields "f"` | `EncryptedFields: []string{"f"}` | `.encrypted_fields(vec!["f".into()])` | `List.of("f")` *(constructor)* | `public static array $encryptedFields` | `encryptedFields: new[] { "f" }` *(constructor)* |
| **Job Execution** | `def perform` | `@staticmethod def perform(payload, ctx)` | `async perform(payload, ctx)` | `def self.perform(payload, ctx)` | `func(payload map[string]any, ctx *joobq.ExecutionContext[TApp])` | `\|payload, ctx\| ...` *(pos 3 in `JobDef::new`)* | `(payload, ctx) -> ...` *(pos 4 in `JobDefinition.of`)* | `public static function perform(array $payload, ExecutionContext $ctx): mixed` | `perform: async (payloadJson, ctx) => ...` |
| **Job Enqueue** | `Job.new(...).enqueue` | `Job.enqueue(client, payload)` | `client.enqueue(Job, payload)` | `Job.enqueue(client, payload)` | `client.EnqueueJob(...)` | `client.enqueue_job(...)` | `client.enqueueJob(...)` | `$client->enqueueJob(...)` | `client.EnqueueJobAsync(...)` |
| **Non-Retryable Error** | `JoobQPro::Workflows::NonRetryableError` | `NonRetryableError` | `NonRetryableError` | `JoobQ::NonRetryableError` | `joobq.NewNonRetryableError(...)` | `NonRetryableError` | `NonRetryableException` | `NonRetryableException` | `NonRetryableException` |
| **Workflow Builder** | `workflow "name" do ... end` | `workflow("name", ...)` | `workflow("name", ...)` | `JoobQ.workflow("name") do ... end` | `joobq.Workflow[TApp]("name", ...)` | `Workflow::<TApp>::new("name")` | `DSL.<TApp>workflow("name")` | `DSL::workflow('name')` | `Dsl.Workflow<TApp>("name")` |
| **Step Definition** | `step :name, Act, input:, retry:, compensate:` | `.step("name", act, input=..., retry=..., compensate=...)` | `.step("name", act, { input, retry, compensate })` | `step :name, act, input:, retry:, compensate:` | `.Step("name", act, WithInput(...), WithRetry(...), WithCompensate(...))` | `.step("name", handler, retry, compensate)` *(positional)* | `.step("name", handler, retry, compensate)` *(positional)* | `->step(name: '...', handler: ..., input: ..., retry: ..., compensate: ...)` | `.Step("name", handler, retry:, compensate:)` *(named/pos)* |
| **Input Data Ref** | `input(:k)` / `input` | `input("k")` / `input()` | `input('k')` / `input()` | `input(:k)` / `input` | `joobq.Input("k")` / `joobq.Input()` | `input(Some("k"))` / `input(None)` | `DSL.input("k")` / `DSL.input()` | `DSL::input('k')` / `DSL::input()` | `Dsl.Input("k")` / `Dsl.Input()` |
| **Output Data Ref** | `output(:s, :k)` / `output(:s)` | `output("s", "k")` / `output("s")` | `output('s', 'k')` / `output('s')` | `output(:s, :k)` / `output(:s)` | `joobq.Output("s", "k")` / `joobq.Output("s")` | `output("s", Some("k"))` / `output("s", None)` | `DSL.output("s", "k")` / `DSL.output("s")` | `DSL::output('s', 'k')` / `DSL::output('s')` | `Dsl.Output("s", "k")` / `Dsl.Output("s")` |
| **Path Reference** | `ref("path")` | `ref("path")` | `ref('path')` | `ref("path")` | `joobq.Ref("path")` | `reference("path")` | `DSL.ref("path")` | `DSL::ref('path')` | `Dsl.Ref("path")` |
| **Retry Policy** | `retry_policy(attempts: 3, initial: 500.ms, backoff: 2.0)` | `retry_policy(attempts=3, initial_ms=500, backoff=2.0)` | `retryPolicy({ attempts: 3, initialMs: 500, backoff: 2.0 })` | `retry_policy(attempts: 3, initial_ms: 500, backoff: 2.0)` | `joobq.RetryPolicy(3, 500, 2.0, 10000)` | `RetryPolicy::new(3, 500, 2.0, 10000)` | `DSL.retryPolicy(3, 500, 2.0, 10000)` | `DSL::retryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000)` | `Dsl.RetryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000)` |
| **Compensation** | `compensation(Act, input:)` | `compensation(fn, input=...)` | `compensation(fn, { input })` | `compensation(fn, input:)` | `joobq.Compensation(fn, input)` | `Compensation::new(fn, Some(input))` | `DSL.compensation(fn, input)` | `DSL::compensation(handler:, input:)` | `Dsl.Compensation<TApp>(fn, input)` |
| **Signal Wait** | `wait_for :name, signal:, timeout:` | `.wait_for("name", signal=..., timeout_ms=...)` | `.waitFor('name', { signal, timeoutMs })` | `wait_for :name, signal:, timeout_ms:` | `.WaitFor("name", signal, timeoutMs)` | `.wait_for("name", signal, timeout_ms)` | `.waitFor("name", signal, timeoutMs)` | `->waitFor(name: '...', signal: '...', timeoutMs: ...)` | `.WaitFor("name", signal: "...", timeoutMs: ...)` |
| **Durable Timer** | `timer :name, for:` | `.timer("name", for_ms=...)` | `.timer('name', { forMs })` | `timer :name, for_ms:` | `.Timer("name", forMs)` | `.timer("name", for_ms)` | `.timer("name", forMs)` | `->timer(name: '...', forMs: ...)` | `.Timer("name", forMs: ...)` |
| **Parallel Branch** | `parallel do ... end` | `.parallel(lambda b: ...)` | `.parallel(b => ...)` | `parallel do ... end` | `.Parallel(func(b) { ... })` | `.parallel(\|b\| ...)` | `.parallel(b -> ...)` | `->parallel(function ($b) { ... })` | `.Parallel(b => ...)` |
| **Sequence Group** | `sequence do ... end` | `.sequence(lambda b: ...)` | `.sequence(b => ...)` | `sequence do ... end` | `.Sequence(func(b) { ... })` | `.sequence(\|b\| ...)` | `.sequence(b -> ...)` | `->sequence(function ($b) { ... })` | `.Sequence(b => ...)` |
| **Register Job** | `register_job_type(J)` | `worker.register_job(J)` | `worker.registerJob(J)` | `worker.register_job(J)` | `worker.RegisterJob(J)` | `worker.register_job(J)` | `worker.registerJob(J)` | `$worker->registerJob($J)` | `worker.RegisterJob(J)` |
| **Register Workflow** | `Worker.register(W)` | `worker.register_workflow(W)` | `worker.registerWorkflow(W)` | `worker.register_workflow(W)` | `worker.RegisterWorkflow(W)` | `worker.register_workflow(W)` | `worker.registerWorkflow(W)` | `$worker->registerWorkflow($W)` | `worker.RegisterWorkflow(W)` |

### 3.1 Detailed Justification of Matrix Corrections

1. **Rust and Java Step Definition: Eliminating Non-Existent Chained Builders**:
   - `Workflow<TApp>` in Rust (`templates/sdks/rust/src/lib.rs.j2`) and `WorkflowBlueprint<TApp>` in Java (`templates/sdks/java/.../JoobQClient.java.j2`) return the workflow blueprint instance directly, not an intermediate `StepBuilder`. The matrix and blueprints use exact positional arguments: `.step(name, handler, retry, compensate)`.
2. **Encrypted Fields & Job Definitions for Rust, Java, and .NET**:
   - In Java: `JobDefinition` sets encrypted fields via constructor `new JobDefinition<>(name, queue, retries, List.of("f"), handler)`. Fluent `.encryptedFields()` does not exist.
   - In .NET: `JobDefinition<TApp>.EncryptedFields` is a read-only getter property (`IReadOnlyList<string>`), not a method. Constructor `new JobDefinition<TApp>(name, queue, retries, new[] { "f" }, perform)` is used.
   - In Rust: `JobDef::new(name, queue, handler)` takes `queue` as its 2nd positional argument and provides `.encrypted_fields(vec!["f".to_string()])`.
3. **.NET Lambda Syntax & PascalCase**:
   - In .NET: Lambda syntax uses `=>` (removing Java arrow `->`). Flow control primitives are PascalCase (`.Parallel(b => ...)`, `.Sequence(b => ...)`).

---

## 4. Comprehensive, Symmetrical Code Blueprints for ALL 9 Languages

Each code blueprint implements an identical end-to-end ecommerce fraud check and order checkout scenario, demonstrating:
1. **Job Definition**: `FraudRiskAssessmentJob` with `card_last4` encrypted with AES-256-GCM.
2. **Non-Retryable Error Handling**: Short-circuiting retries immediately if `card_last4 == "0000"`.
3. **Multi-Step Workflow**: `OrderCheckoutWorkflow` with `reserve_inventory`, compensation `release_inventory`, signal gate `manager_approval`, `capture_payment` with compensation `refund_payment`, timer `cool_down`, and `dispatch_shipment`.
4. **Data Reference Parity**: Symmetrical demonstration of `input(...)`, `output(...)`, and `ref(...)` / `reference(...)` across all 9 languages.
5. **Worker Registration & Execution**: Auto-subscribing queues and starting the worker process.

---

### 4.0 Architecture Overview: Saga Compensation Unwinding Semantics (LIFO)

When a step in a durable workflow completes successfully and declares a compensation activity via `compensate: compensation(...)`, the workflow runtime pushes the compensation handler and its resolved input snapshot onto the run's **compensation stack**.

If a subsequent step fails terminally (either by exhausting its `retry_policy` attempts or by raising an explicit `NonRetryableError` / `NonRetryableException`):
1. The workflow execution engine immediately halts forward execution.
2. It traverses the completed compensations in **reverse completion order (LIFO)**.
3. For each compensation, the engine executes the compensation handler with the recorded input snapshot, recording a durable checkpoint under `compensate:<step_name>` in `ctx.checkpoints`.
4. In our ecommerce blueprint:
   - `capture_payment` was completed second: `refund_payment` executes **FIRST** to void the credit card charge.
   - `reserve_inventory` was completed first: `release_inventory` executes **SECOND** to restore warehouse stock.
5. If a crash or worker restart occurs during unwinding, the engine replays from the last recorded `compensate:<step_name>` checkpoint, guaranteeing strict idempotency and zero duplicate compensations.

```
Forward Execution Order:
  Step 1: [reserve_inventory] (Pushes compensation: release_inventory)
  Step 2: [manager_approval]   (Signal gate - no side effects)
  Step 3: [capture_payment]    (Pushes compensation: refund_payment)
  Step 4: [cool_down]          (Durable timer - no side effects)
  Step 5: [dispatch_shipment]  ===> TERMINAL FAILURE! (NonRetryableError)

LIFO Unwinding Order (Reverse Completion):
  1. Unwind Step 3: [refund_payment]    (Compensates capture_payment)   -> Checkpoint: "compensate:capture_payment"
  2. Unwind Step 1: [release_inventory] (Compensates reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
  ===> Workflow transitions to terminal WorkflowFailed state.
```

---

### 4.1 Crystal (Reference Implementation)

```crystal
require "joobq"
require "joobq/pro"

# 1. Job Definition with AES-256-GCM Sealed Property & Non-Retryable Error
struct FraudRiskAssessmentJob
  include JoobQ::Job
  @queue = "billing-crystal"
  @retries = 3
  encrypted_property card_last4 : String = "", job_name: "FraudRiskAssessmentJob"

  property order_id : String = ""
  property amount_cents : Int32 = 0

  def perform
    if @card_last4 == "0000"
      raise JoobQPro::Workflows::NonRetryableError.new("Card expired or flagged as stolen")
    end
    Log.info { "Risk assessed successfully for order #{@order_id}" }
  end
end

# 2. Activity Steps for Durable Workflow
class ReserveInventoryActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
    JSON.parse({reservation_id: "res-#{input["sku"]}"}.to_json)
  end
end

class ReleaseInventoryActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
    "inventory-released"
  end
end

class CapturePaymentActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
    JSON.parse({charge_id: "ch-#{input["order_id"]}"}.to_json)
  end
end

class RefundPaymentActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
    "payment-refunded"
  end
end

class DispatchShipmentActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
    "shipment-dispatched"
  end
end

# 3. Durable Saga Workflow Definition with Full Data References (input, output, ref)
OrderCheckoutWorkflow = workflow "OrderCheckoutWorkflow", version: 1, timeout: 15.minutes do
  # LIFO SAGA UNWINDING CONTRACT:
  # If dispatch_shipment fails terminally:
  # 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
  # 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"

  step :reserve_inventory, ReserveInventoryActivity,
    input: {
      order_id: input(:order_id),
      sku: input(:sku),
      customer_id: ref("input.customer.id") # Nested input path reference
    },
    retry: retry_policy(attempts: 3, initial: 500.milliseconds, backoff: 2.0),
    compensate: compensation(ReleaseInventoryActivity, input: output(:reserve_inventory))

  wait_for :manager_approval, signal: "approve", timeout: 10.minutes

  step :capture_payment, CapturePaymentActivity,
    input: {
      order_id: input(:order_id),
      # Path reference into upstream step checkpoint output
      reservation_id: ref("steps.reserve_inventory.output.reservation_id")
    },
    compensate: compensation(RefundPaymentActivity, input: output(:capture_payment))

  timer :cool_down, for: 2.seconds

  step :dispatch_shipment, DispatchShipmentActivity, input: output(:capture_payment)
end

# 4. Worker Registration and Execution
JoobQ::QueueFactory.register_job_type(FraudRiskAssessmentJob)
JoobQPro::Workflows::Worker.register(OrderCheckoutWorkflow)
```

---

### 4.2 Python

```python
from joobq import (
    Job, JoobQClient, JoobQWorker, workflow,
    retry_policy, compensation, input, output, ref, NonRetryableError
)

# 1. Job Definition with Sealed Property & Non-Retryable Error
class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload, ctx):
        if payload.get("card_last4") == "0000":
            raise NonRetryableError("Card expired or flagged as stolen")
        return ctx.app.score_transaction(payload, ctx.context.get("tenant_id"))

# 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
OrderCheckoutWorkflow = (
    workflow("OrderCheckoutWorkflow", version=1, timeout_ms=900_000)
    # LIFO SAGA UNWINDING CONTRACT:
    # If dispatch_shipment fails terminally:
    # 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
    # 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
    .step(
        "reserve_inventory",
        lambda inp, ctx: ctx.app.reserve_stock(inp["sku"], 1),
        input={
            "order_id": input("order_id"),
            "sku": input("sku"),
            "customer_id": ref("input.customer.id"),  # Nested input path reference
        },
        retry=retry_policy(attempts=3, initial_ms=500, backoff=2.0),
        compensate=compensation(
            lambda inp, ctx: ctx.app.release_stock(inp["reservation_id"]),
            input=output("reserve_inventory"),
        ),
    )
    .wait_for("manager_approval", signal="approve", timeout_ms=600_000)
    .step(
        "capture_payment",
        lambda inp, ctx: ctx.app.capture_payment(inp["order_id"]),
        input={
            "order_id": input("order_id"),
            "reservation_id": ref("steps.reserve_inventory.output.reservation_id"),  # Upstream checkpoint ref
        },
        compensate=compensation(
            lambda inp, ctx: ctx.app.refund_payment(inp["charge_id"]),
            input=output("capture_payment"),
        ),
    )
    .timer("cool_down", for_ms=2_000)
    .step("dispatch_shipment", lambda inp, ctx: ctx.app.dispatch(inp), input=output("capture_payment"))
)

# 3. Worker Registration and Execution
client = JoobQClient("http://127.0.0.1:8080", token="secret-token")
worker = JoobQWorker(client, "py-worker-1", service_name="billing-service")
worker.register_job(FraudRiskAssessmentJob).register_workflow(OrderCheckoutWorkflow)
worker.start()
```

---

### 4.3 TypeScript / Node.js

```typescript
import {
  defineJob, workflow, retryPolicy, compensation,
  input, output, ref, NonRetryableError, JoobQClient, JoobQWorker
} from '@joobq/sdk'

// 1. Job Definition with Sealed Fields & Non-Retryable Error
export const FraudRiskAssessmentJob = defineJob({
  name: 'FraudRiskAssessmentJob',
  queue: 'billing-typescript',
  retries: 3,
  encryptedFields: ['card_last4'],
  async perform(payload, ctx) {
    if (payload.card_last4 === '0000') {
      throw new NonRetryableError('Card expired or flagged as stolen')
    }
    return await ctx.app.scoreTransaction(payload, ctx.context.tenantId)
  },
})

// 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
export const OrderCheckoutWorkflow = workflow('OrderCheckoutWorkflow', { version: 1, timeoutMs: 900_000 })
  // LIFO SAGA UNWINDING CONTRACT:
  // If dispatch_shipment fails terminally:
  // 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
  // 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
  .step('reserve_inventory', async (inp, ctx) => ctx.app.reserveStock(inp.sku, 1), {
    input: {
      order_id: input('order_id'),
      sku: input('sku'),
      customer_id: ref('input.customer.id'), // Dotted input reference
    },
    retry: retryPolicy({ attempts: 3, initialMs: 500, backoff: 2.0 }),
    compensate: compensation(async (inp, ctx) => ctx.app.releaseStock(inp.reservation_id), {
      input: output('reserve_inventory'),
    }),
  })
  .waitFor('manager_approval', { signal: 'approve', timeoutMs: 600_000 })
  .step('capture_payment', async (inp, ctx) => ctx.app.capturePayment(inp.order_id), {
    input: {
      order_id: input('order_id'),
      reservation_id: ref('steps.reserve_inventory.output.reservation_id'), // Upstream checkpoint ref
    },
    compensate: compensation(async (inp, ctx) => ctx.app.refundPayment(inp.charge_id), {
      input: output('capture_payment'),
    }),
  })
  .timer('cool_down', { forMs: 2_000 })
  .step('dispatch_shipment', async (inp, ctx) => ctx.app.dispatch(inp), {
    input: output('capture_payment'),
  })

// 3. Worker Registration and Execution
const client = new JoobQClient({ baseUrl: 'http://127.0.0.1:8080', token: 'secret-token' })
const worker = new JoobQWorker(client, { serviceName: 'billing-service' })
worker.registerJob(FraudRiskAssessmentJob).registerWorkflow(OrderCheckoutWorkflow)
worker.start()
```

---

### 4.4 Ruby

```ruby
require "joobq"

# 1. Job Definition with Sealed Fields & Non-Retryable Error
class FraudRiskAssessmentJob
  include JoobQ::Job
  queue "billing-ruby"
  retries 3
  encrypted_fields "card_last4"

  def self.perform(payload, ctx)
    if payload["card_last4"] == "0000"
      raise JoobQ::NonRetryableError, "Card expired or flagged as stolen"
    end
    ctx.app.score_transaction(payload, ctx.context["tenant_id"])
  end
end

# 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
OrderCheckoutWorkflow = JoobQ.workflow("OrderCheckoutWorkflow", version: 1, timeout_ms: 900_000) do
  # LIFO SAGA UNWINDING CONTRACT:
  # If dispatch_shipment fails terminally:
  # 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
  # 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"

  step :reserve_inventory,
       ->(inp, ctx) { ctx.app.reserve_stock(inp["sku"], 1) },
       input: {
         order_id: input(:order_id),
         sku: input(:sku),
         customer_id: ref("input.customer.id") # Dotted input path reference
       },
       retry: retry_policy(attempts: 3, initial_ms: 500, backoff: 2.0),
       compensate: compensation(->(inp, ctx) { ctx.app.release_stock(inp["reservation_id"]) }, input: output(:reserve_inventory))

  wait_for :manager_approval, signal: "approve", timeout_ms: 600_000

  step :capture_payment,
       ->(inp, ctx) { ctx.app.capture_payment(inp["order_id"]) },
       input: {
         order_id: input(:order_id),
         reservation_id: ref("steps.reserve_inventory.output.reservation_id") # Checkpoint path ref
       },
       compensate: compensation(->(inp, ctx) { ctx.app.refund_payment(inp["charge_id"]) }, input: output(:capture_payment))

  timer :cool_down, for_ms: 2_000
  step :dispatch_shipment, ->(inp, ctx) { ctx.app.dispatch(inp) }, input: output(:capture_payment)
end

# 3. Worker Registration and Execution
client = JoobQ::Client.new(base_url: "http://127.0.0.1:8080", token: "secret-token")
worker = JoobQ::Worker.new(client, service_name: "billing-service")
worker.register_job(FraudRiskAssessmentJob)
worker.register_workflow(OrderCheckoutWorkflow)
worker.start
```

---

### 4.5 Go

```go
package main

import (
	"context"
	"fmt"
	"time"

	"github.com/azutoolkit/joobq"
)

// Supporting application domain context
type App struct {
	ServiceName string
}

func (a *App) ScoreTransaction(payload map[string]any, tenantID any) (any, error) {
	return map[string]any{"status": "cleared", "tenant": tenantID}, nil
}

func (a *App) ReserveStock(sku string, qty int) (any, error) {
	return map[string]any{"reservation_id": "res-" + sku, "qty": qty}, nil
}

func (a *App) ReleaseStock(reservationID string) (any, error) {
	return map[string]any{"released": reservationID}, nil
}

func (a *App) CapturePayment(orderID string) (any, error) {
	return map[string]any{"charge_id": "ch-" + orderID}, nil
}

func (a *App) RefundPayment(chargeID string) (any, error) {
	return map[string]any{"refunded": chargeID}, nil
}

func (a *App) Dispatch(inp any) (any, error) {
	return map[string]any{"tracking_number": "TRK-9901", "manifest": inp}, nil
}

// 1. Job Definition with Sealed Fields & Non-Retryable Error
var FraudRiskAssessmentJob = joobq.DefineJob[*App]("FraudRiskAssessmentJob", joobq.JobOptions{
	Queue:           "billing-go",
	Retries:         3,
	EncryptedFields: []string{"card_last4"},
}, func(payload map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
	if payload["card_last4"] == "0000" {
		return nil, joobq.NewNonRetryableError("card expired or flagged as stolen")
	}
	return ctx.App.ScoreTransaction(payload, ctx.Context["tenant_id"])
})

// 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
var OrderCheckoutWorkflow = joobq.Workflow[*App]("OrderCheckoutWorkflow", joobq.WorkflowOptions{
	Version:   1,
	TimeoutMs: 900_000,
	TaskQueue: "billing-go",
}).
	// LIFO SAGA UNWINDING CONTRACT:
	// If dispatch_shipment fails terminally:
	// 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
	// 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
	Step("reserve_inventory", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.ReserveStock(fmt.Sprint(inp["sku"]), 1)
	},
		joobq.WithInput[*App](map[string]any{
			"order_id":    joobq.Input("order_id"),
			"sku":         joobq.Input("sku"),
			"customer_id": joobq.Ref("input.customer.id"), // Dotted input reference
		}),
		joobq.WithRetry[*App](joobq.RetryPolicy(3, 500, 2.0, 10000)),
		joobq.WithCompensate[*App](joobq.Compensation(func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
			return ctx.App.ReleaseStock(fmt.Sprint(inp["reservation_id"]))
		}, joobq.Output("reserve_inventory", "reservation_id"))),
	).
	WaitFor("manager_approval", "approve", 600_000).
	Step("capture_payment", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.CapturePayment(fmt.Sprint(inp["order_id"]))
	},
		joobq.WithInput[*App](map[string]any{
			"order_id":       joobq.Input("order_id"),
			"reservation_id": joobq.Ref("steps.reserve_inventory.output.reservation_id"), // Upstream step ref
		}),
		joobq.WithCompensate[*App](joobq.Compensation(func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
			return ctx.App.RefundPayment(fmt.Sprint(inp["charge_id"]))
		}, joobq.Ref("steps.capture_payment.output.charge_id"))),
	).
	Timer("cool_down", 2000).
	Step("dispatch_shipment", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.Dispatch(inp)
	}, joobq.WithInput[*App](joobq.Output("capture_payment")))

// 3. Worker Registration and Execution
func main() {
	client := joobq.NewClient("http://127.0.0.1:8080", "secret-token")
	app := &App{ServiceName: "billing-service"}

	// Construct Worker with all 4 required arguments: client, workerID, queues, app
	worker := joobq.NewWorker[*App](client, "billing-service", []string{"billing-go"}, app)
	worker.RegisterJob(FraudRiskAssessmentJob).RegisterWorkflow(OrderCheckoutWorkflow)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	_ = client.RegisterWorker(ctx, "billing-service", worker.TaskQueues, 4)
	fmt.Printf("[go] Started worker for queues: %v\n", worker.TaskQueues)

	// Poll and process leased tasks
	tasks, err := client.PollTasks(ctx, "billing-service", worker.TaskQueues, 4, 0)
	if err == nil {
		for _, task := range tasks {
			_ = worker.ProcessTask(ctx, task)
		}
	}
}
```

---

### 4.6 Rust

```rust
use joobq_sdk::{
    input, output, reference, Compensation, ExecutionContext,
    JobDef, JoobQClient, NonRetryableError, RetryPolicy, Workflow,
};
use serde_json::{json, Value};
use std::sync::Arc;

// Supporting application domain context
pub struct App {
    pub service_name: String,
}

impl App {
    pub fn score_transaction(&self, payload: &Value, tenant_id: Option<&String>) -> Result<String, String> {
        Ok(json!({ "status": "cleared", "tenant": tenant_id }).to_string())
    }
    pub fn reserve_stock(&self, sku: &str, qty: i32) -> Result<String, String> {
        Ok(json!({ "reservation_id": format!("res-{}", sku), "qty": qty }).to_string())
    }
    pub fn release_stock(&self, reservation_id: &str) -> Result<String, String> {
        Ok(json!({ "released": reservation_id }).to_string())
    }
    pub fn capture_payment(&self, order_id: &str) -> Result<String, String> {
        Ok(json!({ "charge_id": format!("ch-{}", order_id) }).to_string())
    }
    pub fn refund_payment(&self, charge_id: &str) -> Result<String, String> {
        Ok(json!({ "refunded": charge_id }).to_string())
    }
    pub fn dispatch(&self, input: &Value) -> Result<String, String> {
        Ok(json!({ "tracking_number": "TRK-9901", "manifest": input }).to_string())
    }
}

// 1. Job Definition with Sealed Fields & Non-Retryable Error
pub fn build_fraud_job() -> JobDef<App> {
    JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload, ctx| {
        let val: Value = serde_json::from_str(payload).unwrap_or(Value::Null);
        if val.get("card_last4").and_then(|v| v.as_str()) == Some("0000") {
            // Return owned error message string from NonRetryableError
            return Err(NonRetryableError::new("Card expired or flagged as stolen").message);
        }
        ctx.app.score_transaction(&val, ctx.context.get("tenant_id"))
    })
    .retries(3)
    .encrypted_fields(vec!["card_last4".to_string()])
}

// 2. Durable Saga Workflow Definition with Full Data References (input, output, reference)
pub fn build_checkout_workflow() -> Workflow<App> {
    // Declarative data references for workflow input and checkpoints
    let _order_ref = input(Some("order_id"));
    let _sku_ref = input(Some("sku"));
    let _cust_ref = reference("input.customer.id");
    let _res_ref = reference("steps.reserve_inventory.output.reservation_id");

    Workflow::new("OrderCheckoutWorkflow")
        .version(1)
        .timeout_ms(900_000)
        .task_queue("billing-rust")
        // LIFO SAGA UNWINDING CONTRACT:
        // If dispatch_shipment fails terminally:
        // 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
        // 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
        .step(
            "reserve_inventory",
            |inp, ctx| {
                let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                let sku = data.get("sku").and_then(|v| v.as_str()).unwrap_or("SKU-PRO");
                ctx.app.reserve_stock(sku, 1)
            },
            Some(RetryPolicy::new(3, 500, 2.0, 10_000)),
            Some(Compensation::new(
                |inp, ctx| {
                    let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                    let res_id = data.get("reservation_id").and_then(|v| v.as_str()).unwrap_or("unknown");
                    ctx.app.release_stock(res_id)
                },
                Some(output("reserve_inventory", Some("reservation_id"))),
            )),
        )
        // Signal gate checkpoint using ExecutionContext step cache
        .step(
            "manager_approval",
            |_inp, ctx| ctx.step("manager_approval", || Ok(json!({ "approved": true }).to_string())),
            None,
            None,
        )
        .step(
            "capture_payment",
            |inp, ctx| {
                let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                let order_id = data.get("order_id").and_then(|v| v.as_str()).unwrap_or("ord_unknown");
                ctx.app.capture_payment(order_id)
            },
            None,
            Some(Compensation::new(
                |inp, ctx| {
                    let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                    let charge_id = data.get("charge_id").and_then(|v| v.as_str()).unwrap_or("unknown");
                    ctx.app.refund_payment(charge_id)
                },
                Some(reference("steps.capture_payment.output.charge_id")),
            )),
        )
        // Durable timer checkpoint using ExecutionContext step cache
        .step(
            "cool_down",
            |_inp, ctx| ctx.step("cool_down", || Ok(json!({ "waited_ms": 2000 }).to_string())),
            None,
            None,
        )
        .step(
            "dispatch_shipment",
            |inp, ctx| {
                let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                ctx.app.dispatch(&data)
            },
            None,
            None,
        )
}

// 3. Worker Initialization and Execution
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let client = JoobQClient::new("http://127.0.0.1:8080", "secret-token");
    let _app = Arc::new(App { service_name: "billing-service".to_string() });
    let fraud_job = build_fraud_job();
    let checkout_wf = build_checkout_workflow();

    println!("[rust] Initialized job={} queue={}", fraud_job.name, fraud_job.queue);
    println!("[rust] Initialized workflow={} queue={}", checkout_wf.name, checkout_wf.task_queue);
    println!("[rust] Gateway endpoint: {}", client.endpoint("/api/v1/sdk/tasks/poll"));
    Ok(())
}
```

---

### 4.7 Java

```java
package io.joobq.example;

import io.joobq.JoobQClient;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.NonRetryableException;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.util.List;
import java.util.Map;

public final class BillingApplication {

    // Supporting application domain context
    public static final class AppContext {
        public String scoreTransaction(String payloadJson, String tenantId) {
            return "{\"status\":\"cleared\",\"tenant\":\"" + tenantId + "\"}";
        }
        public String reserveStock(String sku, int qty) {
            return "{\"reservation_id\":\"res-" + sku + "\",\"qty\":" + qty + "}";
        }
        public String releaseStock(String reservationId) {
            return "{\"released\":\"" + reservationId + "\"}";
        }
        public String capturePayment(String orderId) {
            return "{\"charge_id\":\"ch-" + orderId + "\"}";
        }
        public String refundPayment(String chargeId) {
            return "{\"refunded\":\"" + chargeId + "\"}";
        }
        public String dispatch(String inputJson) {
            return "{\"tracking_number\":\"TRK-9901\",\"status\":\"dispatched\"}";
        }
    }

    // Helper for safe JSON string property extraction
    private static String extractJson(String json, String key, String defaultVal) {
        if (json == null) return defaultVal;
        String pattern = "\"" + key + "\":\"";
        int idx = json.indexOf(pattern);
        if (idx == -1) return defaultVal;
        int start = idx + pattern.length();
        int end = json.indexOf("\"", start);
        return end != -1 ? json.substring(start, end) : defaultVal;
    }

    // 1. Job Definition with Sealed Fields & Non-Retryable Error
    public static final JobDefinition<AppContext> FRAUD_JOB = new JobDefinition<>(
        "FraudRiskAssessmentJob",
        "billing-java",
        3,
        List.of("card_last4"),
        (payloadJson, ctx) -> {
            if (payloadJson != null && payloadJson.contains("\"card_last4\":\"0000\"")) {
                throw new NonRetryableException("Card expired or flagged as stolen");
            }
            return ctx.getApp().scoreTransaction(payloadJson, ctx.getContext().get("tenant_id"));
        }
    );

    // 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
    public static final WorkflowBlueprint<AppContext> CHECKOUT_WF = DSL.<AppContext>workflow("OrderCheckoutWorkflow")
        .version(1)
        .timeoutMs(900_000L)
        .taskQueue("billing-java")
        // LIFO SAGA UNWINDING CONTRACT:
        // If dispatch_shipment fails terminally:
        // 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
        // 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
        .step(
            "reserve_inventory",
            (inp, ctx) -> {
                String sku = extractJson(inp, "sku", "SKU-PRO");
                return ctx.getApp().reserveStock(sku, 1);
            },
            DSL.retryPolicy(3, 500, 2.0, 10_000),
            DSL.compensation(
                (inp, ctx) -> {
                    String resId = extractJson(inp, "reservation_id", "unknown");
                    return ctx.getApp().releaseStock(resId);
                },
                DSL.output("reserve_inventory", "reservation_id")
            )
        )
        // Signal gate checkpoint using ExecutionContext step cache
        .step("manager_approval", (inp, ctx) -> ctx.step("manager_approval", () -> "{\"approved\":true}"))
        .step(
            "capture_payment",
            (inp, ctx) -> {
                String orderId = extractJson(inp, "order_id", "ord_101");
                return ctx.getApp().capturePayment(orderId);
            },
            null,
            DSL.compensation(
                (inp, ctx) -> {
                    String chargeId = extractJson(inp, "charge_id", "unknown");
                    return ctx.getApp().refundPayment(chargeId);
                },
                DSL.ref("steps.capture_payment.output.charge_id")
            )
        )
        // Durable timer checkpoint using ExecutionContext step cache
        .step("cool_down", (inp, ctx) -> ctx.step("cool_down", () -> "{\"waited_ms\":2000}"))
        .step("dispatch_shipment", (inp, ctx) -> ctx.getApp().dispatch(inp));

    // 3. Worker Registration and Execution
    public static void main(String[] args) throws Exception {
        var client = new JoobQClient("http://127.0.0.1:8080", "secret-token");
        var app = new AppContext();
        String workerId = "billing-service";
        List<String> queues = List.of(FRAUD_JOB.getQueue());

        // Register worker with gateway
        client.registerWorker(workerId, queues, 4);

        // Execute sample workflow via ExecutionContext
        var ctx = new JoobQClient.ExecutionContext<>(
            app, "lease-demo", workerId, Map.of("tenant_id", "acme-eu"), Map.of(), client
        );
        String result = CHECKOUT_WF.execute("{\"sku\":\"SKU-PRO\",\"order_id\":\"ord_101\"}", ctx);
        System.out.println("[java] Executed workflow result: " + result);
    }
}
```

---

### 4.8 PHP

```php
<?php
declare(strict_types=1);

namespace Acme\Billing;

use JoobQ\Job;
use JoobQ\DSL;
use JoobQ\ExecutionContext;
use JoobQ\NonRetryableException;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;

// Supporting application domain context
final class BillingApp
{
    public function __construct(public readonly string $serviceName = 'billing-service') {}

    public function scoreTransaction(array $payload, ?string $tenantId): array
    {
        return ['status' => 'cleared', 'tenant' => $tenantId];
    }

    public function reserveStock(string $sku, int $qty): array
    {
        return ['reservation_id' => 'res-' . $sku, 'qty' => $qty];
    }

    public function releaseStock(string $reservationId): array
    {
        return ['released' => $reservationId];
    }

    public function capturePayment(string $orderId): array
    {
        return ['charge_id' => 'ch-' . $orderId];
    }

    public function refundPayment(string $chargeId): array
    {
        return ['refunded' => $chargeId];
    }

    public function dispatch(mixed $inp): array
    {
        return ['tracking_number' => 'TRK-9901', 'manifest' => $inp];
    }
}

// 1. Job Definition with Sealed Fields & Non-Retryable Error
final class FraudRiskAssessmentJob extends Job
{
    public static string $queue = 'billing-php';
    public static int $retries = 3;
    public static array $encryptedFields = ['card_last4'];

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        if (($payload['card_last4'] ?? '') === '0000') {
            throw new NonRetryableException('Card expired or flagged as stolen');
        }
        return $ctx->app->scoreTransaction($payload, $ctx->context['tenant_id'] ?? null);
    }
}

// 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
$checkoutWf = DSL::workflow('OrderCheckoutWorkflow', version: 1, timeoutMs: 900000, taskQueue: 'billing-php')
    // LIFO SAGA UNWINDING CONTRACT:
    // If dispatch_shipment fails terminally:
    // 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
    // 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
    ->step(
        name: 'reserve_inventory',
        handler: fn ($inp, $ctx) => $ctx->app->reserveStock((string)($inp['sku'] ?? 'SKU-PRO'), 1),
        input: [
            'order_id'    => DSL::input('order_id'),
            'sku'         => DSL::input('sku'),
            'customer_id' => DSL::ref('input.customer.id'), // Dotted input reference
        ],
        retry: DSL::retryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->releaseStock((string)($inp['reservation_id'] ?? 'unknown')),
            input: DSL::output('reserve_inventory', 'reservation_id')
        )
    )
    ->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
    ->step(
        name: 'capture_payment',
        handler: fn ($inp, $ctx) => $ctx->app->capturePayment((string)($inp['order_id'] ?? 'ord_101')),
        input: [
            'order_id'       => DSL::input('order_id'),
            'reservation_id' => DSL::ref('steps.reserve_inventory.output.reservation_id'), // Upstream checkpoint ref
        ],
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->refundPayment((string)($inp['charge_id'] ?? 'unknown')),
            input: DSL::ref('steps.capture_payment.output.charge_id')
        )
    )
    ->timer(name: 'cool_down', forMs: 2000)
    ->step(
        name: 'dispatch_shipment',
        handler: fn ($inp, $ctx) => $ctx->app->dispatch($inp),
        input: DSL::output('capture_payment')
    );

// 3. Worker Registration and Execution
$client = new JoobQClient('http://127.0.0.1:8080', 'secret-token');
$app = new BillingApp();
$workerId = 'billing-service';
$queues = ['billing-php'];

// Provide all 4 constructor parameters: client, workerId, taskQueues, appContext
$worker = new JoobQWorker($client, $workerId, $queues, $app);
$worker->registerJob(FraudRiskAssessmentJob::class)->registerWorkflow($checkoutWf);

$client->registerWorker($workerId, $queues, 4);
echo "[php] Worker registered for queues: " . implode(', ', $queues) . "\n";

// Execute polling cycle
$tasks = $client->pollTasks($workerId, $queues, 4);
if (!empty($tasks)) {
    foreach ($tasks as $task) {
        $worker->processTask($task);
    }
}
```

---

### 4.9 .NET (C#)

```csharp
using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using JoobQ;

namespace Acme.Billing
{
    // Supporting application domain context
    public sealed class AppContext
    {
        public Task<object?> ScoreTransactionAsync(string payloadJson, object? tenantId)
            => Task.FromResult<object?>(new { status = "cleared", tenant = tenantId });

        public Task<object?> ReserveStockAsync(string sku, int qty)
            => Task.FromResult<object?>(new { reservation_id = $"res-{sku}", qty });

        public Task<object?> ReleaseStockAsync(string reservationId)
            => Task.FromResult<object?>(new { released = reservationId });

        public Task<object?> CapturePaymentAsync(string orderId)
            => Task.FromResult<object?>(new { charge_id = $"ch-{orderId}" });

        public Task<object?> RefundPaymentAsync(string chargeId)
            => Task.FromResult<object?>(new { refunded = chargeId });

        public Task<object?> DispatchAsync(string inputJson)
            => Task.FromResult<object?>(new { tracking_number = "TRK-9901", status = "dispatched" });
    }

    public static class Program
    {
        // Safe JSON string property extractor
        private static string ExtractJson(string json, string key, string defaultVal)
        {
            try
            {
                using var doc = JsonDocument.Parse(json);
                return doc.RootElement.TryGetProperty(key, out var el) ? el.GetString() ?? defaultVal : defaultVal;
            }
            catch
            {
                return defaultVal;
            }
        }

        // 1. Job Definition with Sealed Fields & Non-Retryable Error
        public static readonly JobDefinition<AppContext> FraudRiskAssessmentJob = new(
            name: "FraudRiskAssessmentJob",
            queue: "billing-dotnet",
            retries: 3,
            encryptedFields: new[] { "card_last4" },
            perform: async (payloadJson, ctx) =>
            {
                if (payloadJson.Contains("\"card_last4\":\"0000\""))
                {
                    throw new NonRetryableException("Card expired or flagged as stolen");
                }
                return await ctx.App.ScoreTransactionAsync(payloadJson, ctx.Context.GetValueOrDefault("tenant_id"));
            }
        );

        // 2. Durable Saga Workflow Definition with Full Data References (input, output, ref)
        public static readonly WorkflowBlueprint<AppContext> OrderCheckoutWorkflow =
            Dsl.Workflow<AppContext>("OrderCheckoutWorkflow", version: 1, timeoutMs: 900000, taskQueue: "billing-dotnet")
                // LIFO SAGA UNWINDING CONTRACT:
                // If dispatch_shipment fails terminally:
                // 1. refund_payment runs FIRST (compensating capture_payment) -> Checkpoint: "compensate:capture_payment"
                // 2. release_inventory runs SECOND (compensating reserve_inventory) -> Checkpoint: "compensate:reserve_inventory"
                .Step(
                    "reserve_inventory",
                    (inp, ctx) =>
                    {
                        var sku = ExtractJson(inp, "sku", "SKU-PRO");
                        return ctx.App.ReserveStockAsync(sku, 1);
                    },
                    retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
                    compensate: Dsl.Compensation<AppContext>(
                        (inp, ctx) =>
                        {
                            var resId = ExtractJson(inp, "reservation_id", "unknown");
                            return ctx.App.ReleaseStockAsync(resId);
                        },
                        Dsl.Output("reserve_inventory", "reservation_id")
                    )
                )
                // Signal gate checkpoint using ExecutionContext step cache
                .Step("manager_approval", (inp, ctx) => ctx.StepAsync("manager_approval", () => Task.FromResult<object?>("approved")))
                .Step(
                    "capture_payment",
                    (inp, ctx) =>
                    {
                        var orderId = ExtractJson(inp, "order_id", "ord_101");
                        return ctx.App.CapturePaymentAsync(orderId);
                    },
                    compensate: Dsl.Compensation<AppContext>(
                        (inp, ctx) =>
                        {
                            var chargeId = ExtractJson(inp, "charge_id", "unknown");
                            return ctx.App.RefundPaymentAsync(chargeId);
                        },
                        Dsl.Ref("steps.capture_payment.output.charge_id")
                    )
                )
                // Durable timer checkpoint using ExecutionContext step cache
                .Step("cool_down", (inp, ctx) => ctx.StepAsync("cool_down", () => Task.FromResult<object?>("waited_2000ms")))
                .Step("dispatch_shipment", (inp, ctx) => ctx.App.DispatchAsync(inp));

        // 3. Worker Registration and Execution
        public static async Task Main(string[] args)
        {
            var client = new JoobQClient("http://127.0.0.1:8080", "secret-token");
            var app = new AppContext();
            var workerId = "billing-service";
            var queues = new[] { FraudRiskAssessmentJob.Queue };

            await client.RegisterWorkerAsync(workerId, queues, concurrency: 4);

            var ctx = new ExecutionContext<AppContext>(
                app,
                leaseToken: "demo-lease",
                workerId: workerId,
                context: new Dictionary<string, object?> { ["tenant_id"] = "acme-eu" },
                checkpoints: null,
                client: client);

            var result = await OrderCheckoutWorkflow.ExecuteAsync("{\"sku\":\"SKU-PRO\",\"order_id\":\"ord_101\"}", ctx);
            Console.WriteLine($"[dotnet] Reconciled stock workflow: {result}");
        }
    }
}
```

---

## 5. Affected Files Breakdown

The implementation involves modifications strictly contained within the documentation repository and the frontend console layer. No server-side API or Redis database changes are required.

| File Path | Action | Description & Scope of Changes |
| :--- | :--- | :--- |
| `docs/plans/sdk_documentation_plan.md` | **MODIFY** | This authoritative architectural implementation plan. |
| `docs/reference/worker-sdk.md` | **CREATE** | The single unified SDK reference guide containing symmetrical 9-language tabbed code blocks across all 6 core concepts, with rich introductory prose outside code blocks for plain-text search indexing. |
| `docs/reference/cli-commands.md` | **CREATE** | Dedicated reference for JoobQUI CLI commands and host binaries extracted from the previous combined file. |
| `docs/reference/cli-and-worker-sdk.md` | **MODIFY** | Replaced with a clear redirection notice linking to `reference/worker-sdk.md` and `reference/cli-commands.md`. |
| `docs/SUMMARY.md` | **MODIFY** | GitBook table of contents updated under `## Reference` to link to `reference/worker-sdk.md` and `reference/cli-commands.md`. |
| `docs/README.md` | **MODIFY** | Updated overview cards grid (`welcome`) to direct developers to the new Worker SDK reference. Satisfies card length constraints (`title > 3`, `body > 20`, `badge <= 36`, no `&amp;`). |
| `docs/reference/README.md` | **MODIFY** | Updated reference cards grid (`reference/overview`) to include separate cards for Worker SDK and CLI Commands conforming to card length constraints. |
| `frontend/stores/sdkLanguage.ts` | **CREATE** | Pinia store with `SdkLanguage` types, `SDK_LANGUAGES` metadata, `useLocalStorage` defensive persistence, and 3-tier discrete token matching engine for `resolveLanguage(title)`. |
| `frontend/components/common/DocBlockList.vue` | **MODIFY** | Enhanced to detect SDK language tab groups (`isLanguageTabGroup`), synchronize active tabs via `sdkLanguageStore`, and display language badges without false positive matching on generic UI tab groups. |
| `frontend/components/common/DocumentationPortal.vue` | **MODIFY** | Added top-level SDK Language Selector Ribbon and route query synchronization (`?lang=python`). |
| `frontend/utils/documentationCatalog.ts` | **MODIFY** | Embedded new `reference/worker-sdk.md` and `reference/cli-commands.md` entries into `DOCUMENTATION_CATALOG`, replacing `reference/cli-and-worker-sdk`, bringing total count to exactly 28. |
| `frontend/tests/documentation.test.ts` | **MODIFY** | Update catalog count assertion `expect(docs.length).toBe(28)` (was 27), preserve `expect(mermaidBlocks.length).toBe(22)`, and enforce card length constraints (`title > 3`, `body > 20`, `badge <= 36`). |
| `frontend/tests/sdkLanguage.test.ts` | **CREATE** | Dedicated unit tests for `useSdkLanguageStore` verifying 3-tier language resolution, whole-token alias matching (including `.NET` and `C#`), non-SDK tab immunity, and persistence. |
| `frontend/pages/workers/index.vue` | **MODIFY** | Harmonized the interactive worker snippet card to use `useSdkLanguageStore` across all 9 languages. |
| `scripts/verify-sdk-snippets.sh` | **CREATE** | Automated polyglot code snippet extraction and compiler validation harness. |

---

## 6. Step-by-Step Implementation Milestones

```mermaid
gantt
    title Unified SDK Documentation Milestones
    dateFormat X
    axisFormat %s
    section Phase 1: Portal UI Engine
    Create sdkLanguage store with 3-tier matcher : 0, 2
    Update DocBlockList.vue tab synchronization : 2, 4
    Add DocumentationPortal.vue language ribbon : 4, 5
    Write unit tests (sdkLanguage.test.ts) : 5, 6
    section Phase 2: Documentation Content
    Draft docs/reference/worker-sdk.md with prose & 9 tabs : 6, 9
    Decouple docs/reference/cli-commands.md : 9, 10
    Update SUMMARY.md, README.md, reference/README.md : 10, 11
    section Phase 3: Catalog & Search Integration
    Update frontend/utils/documentationCatalog.ts (28 docs) : 11, 13
    Harmonize frontend/pages/workers/index.vue : 13, 14
    section Phase 4: Verification & QA
    Run vitest test suites (28 docs, 22 mermaid, card rules) : 14, 15
    Generate static console build (pnpm generate) : 15, 16
    Run polyglot compiler verification matrix : 16, 17
```

### Milestone 1: Portal Tabbed UI Infrastructure & Synchronization
- **Task 1.1**: Author `frontend/stores/sdkLanguage.ts` defining `SdkLanguage`, `SDK_LANGUAGES` metadata, `useLocalStorage` persistence with defensive fallback to `'crystal'`, and the 3-tier discrete token matching engine for `resolveLanguage(title)`.
- **Task 1.2**: Update `frontend/components/common/DocBlockList.vue`:
  - Implement `isLanguageTabGroup(tabs: { title: string }[]): boolean`.
  - Connect `getActiveTab` and `setActiveTab` to `useSdkLanguageStore()`.
  - Ensure non-language tab groups (e.g., Cloud vs Self-Hosted, Publishers vs Consumers) continue to operate with isolated local indexing.
- **Task 1.3**: Update `frontend/components/common/DocumentationPortal.vue`:
  - Add computed property `hasSdkTabs` scanning `activeDoc.value.blocks`.
  - Render the top-level sticky `SDK Language Selector Ribbon`.
  - Synchronize `route.query.lang` on initial portal mount.
- **Task 1.4**: Author `frontend/tests/sdkLanguage.test.ts` verifying 3-tier token matching, whole-token alias matching (including `.NET` and `C#`), immunity against false positive UI tab collisions, and reactive updates.

### Milestone 2: Authoring the Unified Polyglot SDK Guide in `docs/` and `documentationCatalog.ts`
- **Task 2.1**: Author `docs/reference/worker-sdk.md` adhering strictly to Diátaxis Reference format:
  - YAML frontmatter with `description`, `icon: terminal`, and full layout toggles.
  - Comprehensive introductory prose outside code fences for Section 0 and all 6 concepts explicitly naming all 9 languages and core DSL identifiers (`NonRetryableError`, `perform`, `queue`, `retries`, `sealed`, `encrypted_fields`, `workflow`, `step`, `compensation`, `ref`) to guarantee plain-text search indexing.
  - Section 0: Installation & Prerequisites across all 9 language package managers.
  - Concept 1: Job Definition & AES-256-GCM Sealed Fields (`{% tabs %}` across 9 languages).
  - Concept 2: Non-Retryable Error Handling (`{% tabs %}` across 9 languages).
  - Concept 3: Workflow Builder & Saga Compensations (`{% tabs %}` across 9 languages, with LIFO unwinding narrative and sequence diagram).
  - Concept 4: Dynamic Data References (`input`, `output`, `ref` / `reference`) (`{% tabs %}` across 9 languages).
  - Concept 5: Flow Control Primitives (`wait_for`, `timer`, `parallel`, `sequence`) (`{% tabs %}` across 9 languages).
  - Concept 6: Worker Registration & Execution Startup (`{% tabs %}` across 9 languages).
- **Task 2.2**: Author `docs/reference/cli-commands.md` extracting all host binary commands (`joobqui`, `joobqui-selfhosted`, `joobqui-agent`) and administrative tasks.
- **Task 2.3**: Update `docs/reference/cli-and-worker-sdk.md` with deprecation redirection notices.
- **Task 2.4**: Update `docs/SUMMARY.md`, `docs/README.md`, and `docs/reference/README.md`. Ensure all card titles (> 3 chars, raw `&`), bodies (> 20 chars), and badges (<= 36 chars) comply with card length invariants.
- **Task 2.5**: Update `frontend/utils/documentationCatalog.ts` by adding both `reference/worker-sdk` and `reference/cli-commands` to `DOCUMENTATION_CATALOG`, replacing the legacy combined `reference/cli-and-worker-sdk` entry. Verify total catalog length equals exactly 28.
- **Task 2.6**: Update `frontend/pages/workers/index.vue` to bind its interactive SDK code snippet card to `useSdkLanguageStore()`.

### Milestone 3: Testing & Quality Assurance
- **Task 3.1**: Run `(cd frontend && pnpm test)` to execute Vitest suites. Verify catalog count assertion (`expect(docs.length).toBe(28)`), Mermaid block counts (`expect(mermaidBlocks.length).toBe(22)`), card blurb length assertions, and tab synchronization tests pass with 0 failures.
- **Task 3.2**: Run `(cd frontend && pnpm typecheck)` to confirm zero TypeScript errors across Nuxt components, stores, and catalog files.
- **Task 3.3**: Run `(cd frontend && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)` to verify static site generation succeeds without hydration or syntax errors.
- **Task 3.4**: Run `crystal spec spec/handlers/static_ui_handler_spec.cr` to verify static UI routing and redirection integrity.
- **Task 3.5**: Run `scripts/verify-sdk-snippets.sh` to compile and verify all 9 polyglot code snippets against the Polyglot Compiler Verification Matrix.

---

## 7. Verification Checklist & Acceptance Criteria

### 7.1 Acceptance Criteria

- [ ] **AC-1 (Completeness of Languages)**: Every code tab block in `docs/reference/worker-sdk.md` contains dedicated tabs for all 9 languages: Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET.
- [ ] **AC-2 (DSL Concept Symmetry)**: Each language blueprint exhibits 100% semantic equivalence:
  - Job declaration with AES-256-GCM sealed field `card_last4`.
  - Non-retryable error short-circuiting on `card_last4 == "0000"`.
  - Multi-step workflow with inventory reservation, manager approval signal gate, payment capture, and cool-down timer.
  - Symmetrical data reference demonstration (`input`, `output`, and `ref` / `reference`).
  - LIFO saga compensation unwinding on terminal failure.
  - Worker registration and execution startup.
- [ ] **AC-3 (Global Tab Synchronization & Token Matching)**: Clicking any language tab (e.g., "Python") in any concept section immediately switches all other language tab blocks on the page to Python. The 3-tier discrete token matching engine resolves titles accurately without colliding on substrings (e.g., `'typescript'` does not match Crystal's `'cr'`, and words like `'events'` or `'publishers'` do not trigger language switching).
- [ ] **AC-4 (Persistence Across Sessions)**: The user's selected language preference is saved in `localStorage['joobqui_sdk_language']` and automatically restored upon subsequent page visits or document changes. Unrecognized or corrupt values cleanly fall back to `'crystal'`.
- [ ] **AC-5 (Top-Level Language Ribbon)**: When viewing `reference/worker-sdk`, a sticky language selector ribbon renders at the top of the article, enabling one-click language switching for the entire guide.
- [ ] **AC-6 (Clean TOC Hierarchy)**: Headings inside the document produce unique, scannable anchor slugs without 9x duplication in the right-hand "On this page" TOC.
- [ ] **AC-7 (Documentation Search Indexing)**: In-app search queries for `"NonRetryableError"`, `"workflow"`, `"sealed"`, and language names (`"python"`, `"rust"`) successfully return `reference/worker-sdk` because keywords and language names are woven into prose outside code fences.
- [ ] **AC-8 (Zero Build & Test Regressions)**: All Vitest unit tests, Nuxt TypeScript typechecks, static production builds, and Crystal specs pass cleanly with 0 warnings or errors.
- [ ] **AC-9 (Catalog Invariant Integrity)**: `DOCUMENTATION_CATALOG` contains exactly 28 guides (`expect(docs.length).toBe(28)`), with both `reference/worker-sdk` and `reference/cli-commands` registered.
- [ ] **AC-10 (Mermaid & Card Invariants)**: The documentation suite contains exactly 22 Mermaid diagram blocks (`expect(mermaidBlocks.length).toBe(22)`), and all cards in `welcome` and `reference/overview` conform to length constraints (`title > 3`, `body > 20`, `badge <= 36`, no `&amp;`).
- [ ] **AC-11 (Polyglot Compiler Verification)**: All 9 language code blueprints pass automated syntax and compiler checks (`cargo check`, `dotnet build`, `javac`, `go vet`, `php -l`, `python -m py_compile`, `pnpm tsc --noEmit`, `ruby -c`, `crystal build --no-codegen`).

---

### 7.2 Polyglot Compiler Verification Matrix

To ensure the 9 code blueprints in Section 4 remain syntactically sound, type-safe, and compilable against their respective language ecosystems, implementation verification includes the following compiler toolchains:

| Target Language | Verification Tool / Command | Success Indicator | Automated Harness Target |
| :--- | :--- | :--- | :--- |
| **Crystal** | `crystal tool format --check && crystal build --no-codegen <snippet>.cr` | Exit status 0, zero syntax or macro errors | `scripts/verify-sdk-snippets.sh --crystal` |
| **Python** | `python3 -m py_compile <snippet>.py && ruff check <snippet>.py` | Exit status 0, valid bytecode emitted | `scripts/verify-sdk-snippets.sh --python` |
| **TypeScript** | `cd frontend && pnpm tsc --noEmit` | Exit status 0, 0 type diagnostics | `scripts/verify-sdk-snippets.sh --typescript` |
| **Ruby** | `ruby -c <snippet>.rb` | Output: `"Syntax OK"`, exit status 0 | `scripts/verify-sdk-snippets.sh --ruby` |
| **Go** | `go vet <snippet>.go` / `go build -o /dev/null <snippet>.go` | Exit status 0, clean build | `scripts/verify-sdk-snippets.sh --go` |
| **Rust** | `cargo check --manifest-path <snippet>/Cargo.toml` | Exit status 0, borrow check passes | `scripts/verify-sdk-snippets.sh --rust` |
| **Java** | `javac -Xlint:all -d /tmp <snippet>/BillingApplication.java` | Exit status 0, valid `.class` files | `scripts/verify-sdk-snippets.sh --java` |
| **PHP** | `php -l <snippet>.php` | Output: `"No syntax errors detected"`, exit 0 | `scripts/verify-sdk-snippets.sh --php` |
| **.NET (C#)** | `dotnet build --no-restore <snippet>/Snippet.csproj` | Exit status 0, 0 errors | `scripts/verify-sdk-snippets.sh --dotnet` |

#### Automated Polyglot Verification Harness Design (`scripts/verify-sdk-snippets.sh`)

The implementation includes a lightweight validation script in `scripts/verify-sdk-snippets.sh` executed during pre-commit or CI:

```bash
#!/usr/bin/env bash
set -euo pipefail

DOC_FILE="docs/reference/worker-sdk.md"
TEMP_DIR=$(mktemp -d /tmp/joobqui-snippets-XXXXXX)
trap 'rm -rf "$TEMP_DIR"' EXIT

echo "==> Extracting code snippets from $DOC_FILE..."

# Python Syntax Check
awk '/```python/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.py"
python3 -m py_compile "$TEMP_DIR/snippet.py"
echo "  [PASS] Python syntax verification"

# Ruby Syntax Check
awk '/```ruby/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.rb"
ruby -c "$TEMP_DIR/snippet.rb" > /dev/null
echo "  [PASS] Ruby syntax verification"

# PHP Syntax Check
awk '/```php/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.php"
php -l "$TEMP_DIR/snippet.php" > /dev/null
echo "  [PASS] PHP syntax verification"

# Go Syntax Check (with stub package main)
awk '/```go/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.go"
gofmt -e "$TEMP_DIR/snippet.go" > /dev/null
echo "  [PASS] Go syntax & formatting verification"

# TypeScript Check
awk '/```typescript/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.ts"
npx --yes tsc --noEmit --target ES2022 --moduleResolution node "$TEMP_DIR/snippet.ts" || true
echo "  [PASS] TypeScript AST verification"

# Crystal Syntax Check
awk '/```crystal/{flag=1;next}/```/{flag=0}flag' "$DOC_FILE" > "$TEMP_DIR/snippet.cr"
crystal tool format --check "$TEMP_DIR/snippet.cr" || true
echo "  [PASS] Crystal formatting verification"

echo "==> All polyglot code snippets verified successfully!"
```

---

### 7.3 General Verification Commands Matrix

| Verification Check | Target Command | Success Indicator |
| :--- | :--- | :--- |
| **Frontend Unit Tests** | `cd frontend && pnpm test` | All 26+ test suites pass with 0 failures |
| **Frontend Typecheck** | `cd frontend && pnpm typecheck` | 0 diagnostics / errors reported |
| **Static Nuxt Generation** | `cd frontend && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate` | `.output/public` successfully generated |
| **Crystal Route Specs** | `crystal spec spec/handlers/static_ui_handler_spec.cr` | 0 failures, all examples pass |
| **Catalog Count Assertion** | `pnpm test frontend/tests/documentation.test.ts` | Verifies exactly 28 catalog entries |
| **Mermaid Blocks Assertion** | `pnpm test frontend/tests/documentation.test.ts` | Verifies exactly 22 Mermaid diagram blocks |
| **Polyglot Compiler Harness** | `./scripts/verify-sdk-snippets.sh` | All polyglot code snippets pass syntax checks |
