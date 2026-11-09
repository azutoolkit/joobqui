---
description: >-
  Maintainer runbook for publishing the generated SDKs to npm, PyPI, crates.io,
  RubyGems, Maven Central and NuGet, plus the Go and Packagist steps.
icon: box
---

# Publishing the SDKs to package registries

> **Audience:** maintainers. Customers read `docs/site/develop/` (which says the SDKs are not on a registry yet: change
> it, and `website/src/data/sdks.ts`, only once a package is really published).

The eight SDKs in `sdks/<language>` are generated from `templates/sdks/<language>` by
`joobqui-selfhosted sdk:generate`, package metadata included. Every package carries one version, `JoobQUI::VERSION`
(`src/joobqui.cr`). CI's `sdk-conformance` job fails when `sdks/` differs from what the templates generate.

| Language | Package | Registry | Built with |
|---|---|---|---|
| TypeScript | `joobq` | npm | `npm pack` (compiles `src/` to `dist/` with `tsc` on `prepack`) |
| Python | `joobq` | PyPI | `python -m build` (setuptools) |
| Ruby | `joobq` | RubyGems | `gem build joobq.gemspec` |
| Rust | `joobq` | crates.io | `cargo package` |
| .NET | `JoobQ` | NuGet | `dotnet pack` (`JoobQ.csproj`) |
| Java | `io.joobq:joobq` | Maven Central | `mvn package`; `mvn -P release deploy` signs and uploads |
| PHP | `azutoolkit/joobq` | Packagist | `composer.json` in `sdks/php`, read from Git |
| Go | `github.com/azutoolkit/joobq-sdk-go` | the Go module proxy | `go.mod` in `sdks/go`, read from Git |

On 2026-11-09 none of the names was taken (each registry's API answered 404 for it).

## The workflow

`.github/workflows/sdks-publish.yml` publishes them: run it by hand (Actions > Publish SDKs > Run workflow, optionally
naming the registries) or push a tag `sdk-vX.Y.Z` equal to the SDKs' version. Its first job checks that every package
carries the same version (and that the tag names it), then each registry's job runs only when its credential is set;
a missing one is a warning, not a failure. A registry refuses a version it already has, so a new release needs a new
`JoobQUI::VERSION` and `sdk:generate` first.

## Credentials (repository secrets)

| Registry | Secret | How to get it |
|---|---|---|
| npm | `NPM_TOKEN` | npmjs.com > Access Tokens > a granular token with publish rights on `joobq` (for the first publish: on all packages, then narrow it). Provenance is attached automatically once the repository is public |
| PyPI | `PYPI_TOKEN`, or the variable `PYPI_TRUSTED_PUBLISHING=true` | An API token (scope it to the project after the first upload), or a trusted publisher on pypi.org: owner `azutoolkit`, repository `joobqui`, workflow `sdks-publish.yml` (no secret then) |
| crates.io | `CARGO_REGISTRY_TOKEN` | crates.io > Account Settings > API Tokens, scopes `publish-new` and `publish-update` |
| RubyGems | `RUBYGEMS_API_KEY` | rubygems.org > Settings > API keys, scope "Push rubygem" |
| NuGet | `NUGET_API_KEY` | nuget.org > API Keys, "Push new packages and package versions", glob `JoobQ` |
| Maven Central | `MAVEN_CENTRAL_USERNAME`, `MAVEN_CENTRAL_PASSWORD`, `MAVEN_GPG_PRIVATE_KEY`, `MAVEN_GPG_PASSPHRASE` | central.sonatype.com: verify the namespace `io.joobq` (a DNS TXT record on joobq.io), then Account > Generate User Token (username and password). A GPG key for signing: `gpg --quick-gen-key`, publish its public key (`gpg --keyserver keys.openpgp.org --send-keys <id>`), and store `gpg --armor --export-secret-keys <id>` and its passphrase |

## Without a workflow job

- **Go.** The module path `github.com/azutoolkit/joobq-sdk-go` names its own repository, which does not exist yet. Either
  create that public repository, copy `sdks/go` to its root on each release and tag it `vX.Y.Z` (the proxy then serves
  it), or change the module path to `github.com/azutoolkit/joobqui/sdks/go` (templates, `examples/**/go.mod`, the docs)
  and tag this repository `sdks/go/vX.Y.Z`, which works only once this repository is public.
- **PHP.** Packagist reads `composer.json` from the root of a public Git repository: publish `sdks/php` as its own
  public repository (or a subtree split), submit it on packagist.org once, and let its GitHub hook pick up each tag.

## After the first publish

Change the customer docs in the same change: the install table in `docs/site/develop/index.md`, the snippets in
`docs/snippets.yml` and `website/src/data/sdks.ts` (which forbids registry commands until a package is really
published), naming only the registries that have it.
