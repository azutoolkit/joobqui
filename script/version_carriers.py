"""The version carriers: the one list script/version-check reads and script/bump rewrites (hand-written ones only).
A carrier is a file and a one-group pattern (a JSON file: a key path)."""
import json, re
from pathlib import Path

TAG_PIN = r'tag: "v([^"\n]+)"'
HEX_PIN = r'\{:joobq_ex, "~> (\d[^"\n]*)"\}'
CARRIERS = [
    ("sdks/python/pyproject.toml", r'^version = "([^"\n]+)"'),
    ("sdks/python/joobq/__init__.py", r'^SDK_VERSION = "([^"\n]+)"'),
    ("sdks/typescript/package.json", ["version"]),
    ("sdks/typescript/src/index.ts", r"SDK_VERSION = '([^'\n]+)'"),
    ("sdks/ruby/joobq.gemspec", r'spec\.version\s*=\s*"([^"\n]+)"'),
    ("sdks/ruby/lib/joobq.rb", r'SDK_VERSION = "([^"\n]+)"'),
    ("sdks/rust/Cargo.toml", r'^version = "([^"\n]+)"'),
    ("sdks/rust/src/lib.rs", r'SDK_VERSION: &str = "([^"\n]+)"'),
    ("sdks/java/pom.xml", r"<artifactId>joobq</artifactId>\s*<version>([^<\n]+)</version>"),
    ("sdks/java/src/main/java/io/joobq/JoobQClient.java", r'SDK_VERSION = "([^"\n]+)"'),
    ("sdks/dotnet/JoobQ.csproj", r"<Version>([^<\n]+)</Version>"),
    ("sdks/dotnet/JoobQClient.cs", r'const string Version = "([^"\n]+)"'),
    ("sdks/elixir/mix.exs", r'^\s*@version "([^"\n]+)"'),
    ("sdks/elixir/lib/joobq.ex", r'@sdk_version "([^"\n]+)"'),
    ("sdks/go/joobq.go", r'const SDKVersion = "([^"\n]+)"'),
    ("sdks/php/src/JoobQClient.php", r"const SDK_VERSION = '([^'\n]+)'"),
    ("openapi/joobq-sdk.openapi.json", ["info", "version"]),
    ("frontend/package.json", ["version"]),
    ("examples/quickstart/elixir/worker.exs", TAG_PIN),
    ("docs/site/develop/index.md", TAG_PIN),
    ("docs/site/develop/index.md", HEX_PIN),
    ("docs/site/develop/elixir.md", TAG_PIN),
    ("docs/site/develop/elixir.md", HEX_PIN),
    ("docs/site/develop/elixir.md", r"\(the SDK is (\d[^)\n]*)\)"),
    ("docs/site/develop/elixir-and-oban.md", r"Young: (\d[^,\n]*),"),
    # website/**: no carrier. The site reads shard.yml and shard.lock at build time (website/src/lib/versions.mjs) and its
    # own test fails when a version literal is typed under website/src.
]


def found(path: Path, where) -> list[str]:
    try:
        text = path.read_text()
        if isinstance(where, str):
            return re.findall(where, text, re.M)
        value = json.loads(text)
    except (UnicodeDecodeError, json.JSONDecodeError):
        return []  # unreadable counts as "no version found", named in the report
    for key in where:
        value = value.get(key) if isinstance(value, dict) else None
    return [] if value is None else [str(value)]


def problems(root: Path, expected: str) -> list[str]:
    out = []
    for name, where in CARRIERS:
        path = root / name
        values = found(path, where) if path.is_file() else []
        if not values:
            out.append(f"{name}: no version found")
        out += [f"{name}: {v} (expected {expected})" for v in values if v != expected]
    return out


def generated(name: str) -> bool:
    return name.startswith(("sdks/", "openapi/"))  # written by sdk:generate / sdk:openapi, never by hand


def shard_version(root: Path) -> str | None:
    shard = root / "shard.yml"
    match = re.search(r"^version:\s*(\S+)", shard.read_text(), re.M) if shard.is_file() else None
    return match.group(1) if match else None


def rewrite(text: str, where, new: str) -> tuple[str, int]:
    """Replace the capture group of a carrier's pattern by `new`, touching nothing else; returns the text and the
    number of replacements. A one-key JSON path rewrites the first `"key": "value"` pair in the file, wherever it is
    (formatting kept); version-check reads the real key, so a file where that pair is not it shows up as drift."""
    if isinstance(where, str):
        pattern, count = where, 0
    elif len(where) == 1:
        pattern, count = rf'"{re.escape(where[0])}"\s*:\s*"([^"\n]*)"', 1
    else:
        raise ValueError(f"cannot rewrite the nested key {'.'.join(where)}: it is generated")

    def swap(match: re.Match) -> str:
        start = match.start()
        return match.group(0)[: match.start(1) - start] + new + match.group(0)[match.end(1) - start :]

    return re.subn(pattern, swap, text, count=count, flags=re.M)
