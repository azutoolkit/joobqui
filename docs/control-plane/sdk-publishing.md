---
description: >-
  Maintainer runbook for publishing the generated SDKs to npm, PyPI, crates.io,
  RubyGems, Maven Central and NuGet, and to the public repositories Go and
  Packagist read.
icon: box
---

# Publishing the SDKs to package registries

> **Audience:** maintainers. Customers read `docs/site/develop/` (which says the SDKs are not on a registry yet: change
> it, and `website/src/data/sdks.ts`, only once a package is really published).

The nine SDKs in `sdks/<language>` are generated from `templates/sdks/<language>` by
`joobqui-selfhosted sdk:generate`, package metadata included. Every package carries one version, `JoobQUI::VERSION`
(`src/joobqui.cr`). The SDK conformance workflow (Actions > SDK conformance > Run workflow) fails when `sdks/` differs from what the
templates generate; it is run on request, so run it before publishing.

| Language | Package | Registry | Built with |
|---|---|---|---|
| TypeScript | `joobq` | npm | `npm pack` (compiles `src/` to `dist/` with `tsc` on `prepack`) |
| Python | `joobq` | PyPI | `python -m build` (setuptools) |
| Ruby | `joobq` | RubyGems | `gem build joobq.gemspec` |
| Rust | `joobq` | crates.io | `cargo package` |
| .NET | `JoobQ` | NuGet | `dotnet pack` (`JoobQ.csproj`) |
| Java | `io.joobq:joobq` | Maven Central | `mvn package`; `mvn -P release deploy` signs and uploads |
| Elixir | `joobq_ex` | Hex | `mix hex.build` (`sdks/elixir`) |
| PHP | `azutoolkit/joobq` | Packagist | `composer.json` in `sdks/php`, read from the public repository `azutoolkit/joobq-sdk-php` |
| Go | `github.com/azutoolkit/joobq-sdk-go` | the Go module proxy | `go.mod` in `sdks/go`, read from the public repository of that name |

On 2026-11-09 none of the names was taken (each registry's API answered 404 for it).

## The workflow

`.github/workflows/sdks-publish.yml` publishes them. CI calls it after every green master build (`publish-sdks` in
`ci.yml`): a registry that already has this version is skipped, so only a build that raised `JoobQUI::VERSION`
publishes. It can also be run by hand (Actions > Publish SDKs > Run workflow, optionally
naming the registries) or by pushing a tag `sdk-vX.Y.Z` equal to the SDKs' version. The publish jobs use the
environment `sdk-publish`: give it required reviewers if a publish should wait for approval. Its first job checks that every package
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
| Hex (Elixir) | `HEX_API_KEY` | hex.pm > Dashboard > Keys, permission `API` (write); after the first release replace it with a key scoped to the package (`mix hex.user key generate --permission package:joobq_ex`). Never put it in a variable or a file |
| Maven Central | `MAVEN_CENTRAL_USERNAME`, `MAVEN_CENTRAL_PASSWORD`, `MAVEN_GPG_PRIVATE_KEY`, `MAVEN_GPG_PASSPHRASE` | central.sonatype.com: verify the namespace `io.joobq` (a DNS TXT record on joobq.io), then Account > Generate User Token (username and password). A GPG key for signing: `gpg --quick-gen-key`, publish its public key (`gpg --keyserver keys.openpgp.org --send-keys <id>`), and store `gpg --armor --export-secret-keys <id>` and its passphrase |

## Hex (Elixir): staged, then approved on hex.pm

`joobq_ex` (`sdks/elixir`) goes out with the other registries: `all` and the master build include it, and so does a run
that names it (`registries: hex`). The `hex-check` job builds the package and its docs first (`mix hex.build`, `mix docs`,
no secret); the `hex` job then runs `mix hex.publish --yes` with `HEX_API_KEY` after `sdk-publish` approval (only when that environment has
required reviewers: give it reviewers and limit its deployment branches to `master`, or a modified workflow on another branch
could use the key). With the repository's key Hex does not publish at once: it stages the release and its docs for approval
(the run prints `staged for approval at https://hex.pm/dashboard/staged-releases/...`, and the staging expires after seven days).
A maintainer with two-factor authentication approves it on that page; only then is the version live. After approval a Hex release can
be reverted only within an hour (a new package: a day), so look at the staged package before approving. A version that is only staged
is not "published" to the workflow's check, so a later master build stages it again until it is approved.

## The public source repository

This repository is private, so every SDK manifest names `azutoolkit/joobq-sdks` for its source and its issues, and
the docs send Java, .NET and Elixir users there until Maven Central, NuGet and Hex carry those packages. The workflow's
`source` job copies all of `sdks/` to it, one folder per language, on branch `main`, and tags `vX.Y.Z`; it runs with a
release (a registry that lacks the version) or when a person runs the workflow, and does nothing without its key.

Once: create the public repository `azutoolkit/joobq-sdks`, empty, with issues on; add a deploy key with write
access as in steps 2 to 4 below, under the secret `SDKS_DEPLOY_KEY` (variable `SDKS_REPOSITORY` to use another
repository); then run the workflow by hand once so the current version is there. Until then the links in the
published packages and the Elixir git dependency in the docs do not resolve.

## Go and PHP: a public repository each

Neither has a registry to upload to: the Go module proxy and Packagist read a **public** Git repository and its tags.
The workflow's `go` and `php` jobs copy `sdks/go` (or `sdks/php`) to the root of that repository, commit and tag
`vX.Y.Z`; a tag that already exists is left alone. This repository stays private.

| Language | Repository (default) | Secret | Variable to use another repository |
|---|---|---|---|
| Go | `azutoolkit/joobq-sdk-go` (it is the module path: do not rename it) | `GO_SDK_DEPLOY_KEY` | `GO_SDK_REPOSITORY` |
| PHP | `azutoolkit/joobq-sdk-php` | `PHP_SDK_DEPLOY_KEY` | `PHP_SDK_REPOSITORY` |

Once, for each:

1. Create the public repository, empty (no README, no licence: the SDK brings its own).
2. Make a key pair: `ssh-keygen -t ed25519 -N "" -C joobq-sdk-mirror -f sdk_mirror`.
3. In the new repository: Settings > Deploy keys > Add deploy key, paste `sdk_mirror.pub`, tick **Allow write access**.
4. In `azutoolkit/joobqui`: Settings > Secrets and variables > Actions, add the private file `sdk_mirror` as the secret
   in the table. Delete both files afterwards.
5. PHP only, after the first tag exists: packagist.org > Submit, the repository's URL. Packagist then follows new tags
   by itself (its GitHub hook).

## Before publishing: the packaging check

`script/sdk-package-check` builds every SDK as its registry receives it, installs the result into an empty directory
and loads it from there (`--languages` to pick some; a missing toolchain is skipped unless `--require-all`). CI runs it
with `--require-all` in the SDK conformance workflow, so a package that only works from the repository path never
reaches a registry. It found the PHP package's autoload wrong (PSR-4 over a one-file SDK) before the first release.

## After the first publish

Change the customer docs in the same change: the install table in `docs/site/develop/index.md`, the snippets in
`docs/snippets.yml` and `website/src/data/sdks.ts` (which forbids registry commands until a package is really
published), naming only the registries that have it.
