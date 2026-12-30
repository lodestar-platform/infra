#!/usr/bin/env python3
"""Check the registry of projects (registry/README.md).

Usage: registry_check.py [DIR]     (DIR defaults to registry/projects; make registry-check)

Each entry against registry/project.schema.json, then what one schema can't say: the file is named after the entry, no
two entries share a repository or a namespace of one cluster, and no file holds an identifier. A finding never repeats
the identifier it found, because CI logs are public. Needs PyYAML and jsonschema: make runs it with the Python of the
pinned checkov. No network.

Exit codes: 0 no problem; 1 problems, one line each on stderr; 2 misuse.
"""

import json
import re
import sys
from pathlib import Path

import jsonschema
import yaml

REGISTRY = Path(__file__).resolve().parents[1] / "registry"
DIGEST = re.compile(r"sha256:[0-9a-f]{64}")
# The registries an entry may name are not identifiers.
REGISTRIES = re.compile(r"\b(docker\.io|ghcr\.io|quay\.io|gcr\.io|registry\.k8s\.io)/")
IDENTIFIERS = (
    ("an e-mail address", r"[^\s@]+@[^\s@]+\.[A-Za-z]{2,}"),
    ("a domain", r"(?i)\b[a-z0-9-]+\.(com|net|org|io|dev|app|cloud|de|ir|eu|co|info|ai|me|xyz)\b"),
    ("an IP address", r"\b(\d{1,3}\.){3}\d{1,3}\b"),
    ("a billing account", r"\b[0-9A-Z]{6}-[0-9A-Z]{6}-[0-9A-Z]{6}\b"),
    ("a long number (an account or project number)", r"\d{6,}"),
)


class Loader(yaml.SafeLoader):
    """PyYAML keeps the last of two equal keys without a word."""

    def construct_mapping(self, node, deep=False):
        keys = [key.value for key, _ in node.value]
        if len(set(keys)) != len(keys):
            raise KeyError
        return super().construct_mapping(node, deep)


def explain(error):
    where = ".".join(str(part) for part in error.absolute_path) or "top level"
    if error.validator == "additionalProperties":
        unknown = ", ".join(sorted(set(error.instance) - set(error.schema["properties"])))
        return f"{'' if where == 'top level' else where + ': '}unknown field {unknown}"
    if error.validator == "required":
        return f"{where}: {error.message}"
    # Not error.message: it repeats the value.
    return f"{where}: does not match the schema ({error.validator}); see registry/README.md"


def check_entry(entry, validator):
    """The problems of one entry on its own."""
    found = [explain(error) for error in validator.iter_errors(entry)]
    if found:
        return found
    watch = entry["mode"] == "watch"
    for name, environment in entry["environments"].items():
        for field in ("image_rules", "secret_store"):
            if watch and field in environment:
                found.append(f"environments.{name}: a watch entry has no {field}")
            if not watch and field not in environment:
                found.append(f"environments.{name}: '{field}' is a required property")
    if entry.get("accept_own_signer") and "prod" in entry["environments"]:
        found.append("environments: accept_own_signer is for dev and qa only, not for prod")
    return found


def check_together(entries):
    """What no entry can say alone."""
    found, repositories, namespaces = [], {}, {}
    for file, entry in entries.items():
        other = repositories.setdefault(entry["repository"].lower(), file)
        if other != file:
            found.append(f"{file}: the repository is already in {other}")
        for environment in entry["environments"].values():
            for namespace in environment["namespaces"]:
                cluster = environment["cluster"]
                if (cluster, namespace) in namespaces:
                    first = namespaces[cluster, namespace]
                    found.append(f"{file}: namespace {namespace} of cluster {cluster} is already in {first}")
                namespaces[cluster, namespace] = file
    for file, entry in entries.items():
        for repository, other in repositories.items():
            below = re.compile(rf"ghcr\.io/[^/]+/{re.escape(repository)}[/:@]")
            if other != file and any(below.match(image) for image in entry.get("allow_images", [])):
                found.append(f"{file}: allow_images lists an image below the repository of {other}")
    return found


def check(directory):
    """(number of entries, problems)."""
    schema = json.loads((REGISTRY / "project.schema.json").read_text(encoding="utf-8"))
    validator = jsonschema.Draft202012Validator(schema)
    found, entries = [], {}
    files = sorted(path for path in directory.iterdir() if path.name != ".gitkeep")
    for path in files:
        if path.suffix != ".yaml" or not path.is_file():
            found.append(f"{path.name}: only <name>.yaml files belong here")
            continue
        text = path.read_text(encoding="utf-8")
        for number, line in enumerate(text.splitlines(), 1):
            line = REGISTRIES.sub("", DIGEST.sub("", line))
            found += [f"{path.name}:{number}: {what}" for what, pattern in IDENTIFIERS if re.search(pattern, line)]
        try:
            entry = yaml.load(text, Loader)  # noqa: S506 (a SafeLoader)
        except KeyError:
            found.append(f"{path.name}: a key stands twice")
            continue
        except yaml.YAMLError:
            found.append(f"{path.name}: not YAML")
            continue
        problems = check_entry(entry, validator)
        found += [f"{path.name}: {problem}" for problem in problems]
        if not problems:
            if entry["name"] != path.stem:
                found.append(f"{path.name}: the file is not named after the entry")
            entries[path.name] = entry
    if not files:
        found.append(f"no entry in {directory.name}")
    return len(files), found + check_together(entries)


def main(argv):
    directory = Path(argv[0]) if argv else REGISTRY / "projects"
    if len(argv) > 1 or not directory.is_dir():
        print("usage: registry_check.py [DIR], a folder of entries", file=sys.stderr)
        return 2
    count, problems = check(directory)
    for problem in problems:
        print(f"registry: {problem}", file=sys.stderr)
    if problems:
        return 1
    print(f"registry: {count} entries, no problem")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
