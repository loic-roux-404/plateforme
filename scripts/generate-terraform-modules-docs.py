#!/usr/bin/env python3
"""Generate the Terraform module architecture and exhaustive input reference."""

import argparse
from collections import Counter
import html
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

REPO_ROOT = Path(__file__).resolve().parents[1]
OUTPUT = REPO_ROOT / "docs/10-terraform-modules.md"
CATEGORIES = {
    "tf-modules-cloud": "cloud",
    "tf-modules-k8s": "paas",
    "tf-modules-nix": "network",
    "tf-modules-services": "apps",
    "tf-modules-github": "paas",
    "tf-modules-monitoring": "paas",
}
ROOT_LAYERS = {
    "tf-root-network": "network",
    "tf-root-paas": "paas",
    "tf-root-apps": "apps",
}
LAYERS = (
    ("cloud", "Layer 1 - cloud"),
    ("network", "Layer 2 - network"),
    ("paas", "Layer 3 - paas"),
    ("apps", "Layer 4 - apps"),
)
VARIABLE_RE = re.compile(r'^[ \t]*variable[ \t]+"([^"]+)"[ \t]*\{', re.MULTILINE)
VARIABLE_BLOCK_RE = re.compile(
    r'^[ \t]*variable[ \t]+"([^"]+)"[ \t]*\{(.*?)^\}', re.MULTILINE | re.DOTALL
)
SENSITIVE_RE = re.compile(r'^[ \t]*sensitive[ \t]*=[ \t]*true[ \t]*(?:#.*)?$', re.MULTILINE)
MODULE_HEADER_RE = re.compile(r'^[ \t]*module[ \t]+"([^"]+)"[ \t]*\{', re.MULTILINE)
MODULE_BLOCK_RE = re.compile(
    r'^[ \t]*module[ \t]+"([^"]+)"[ \t]*\{(.*?)^\}', re.MULTILINE | re.DOTALL
)
SOURCE_RE = re.compile(r'^[ \t]*source[ \t]*=[ \t]*"([^"]+)"', re.MULTILINE)


def relative(path):
    return path.relative_to(REPO_ROOT).as_posix()


def nested_module_dirs(path):
    for directory, dirnames, filenames in os.walk(path):
        dirnames[:] = sorted(name for name in dirnames if not name.startswith("."))
        if any(name.endswith(".tf") for name in filenames):
            yield Path(directory)


def discover_modules():
    modules = []
    placeholders = []
    for category in CATEGORIES:
        category_path = REPO_ROOT / category
        for child in sorted(path for path in category_path.iterdir() if path.is_dir()):
            found = list(nested_module_dirs(child))
            if not found:
                placeholders.append(child)
            for path in found:
                if any(file.stat().st_size > 0 for file in path.glob("*.tf")):
                    modules.append(path)
                else:
                    placeholders.append(path)
    roots = [REPO_ROOT / name for name in ROOT_LAYERS]
    return sorted(modules), sorted(placeholders), roots


def source_variables(path):
    names = []
    sensitive = {}
    for file in sorted(path.glob("*.tf")):
        text = file.read_text(encoding="utf-8")
        names.extend(VARIABLE_RE.findall(text))
        for match in VARIABLE_BLOCK_RE.finditer(text):
            sensitive[match.group(1)] = bool(SENSITIVE_RE.search(match.group(2)))
    if Counter(names) != Counter(sensitive.keys()):
        raise ValueError(f"Could not account for every variable block in {relative(path)}")
    return Counter(names), sensitive


def source_module_calls(path):
    headers = []
    calls = []
    for file in sorted(path.glob("*.tf")):
        text = file.read_text(encoding="utf-8")
        headers.extend(MODULE_HEADER_RE.findall(text))
        for match in MODULE_BLOCK_RE.finditer(text):
            source = SOURCE_RE.search(match.group(2))
            if source:
                calls.append((match.group(1), source.group(1)))
    if Counter(headers) != Counter(name for name, _ in calls):
        raise ValueError(f"Could not account for every module block in {relative(path)}")
    return Counter(calls)


def load_module(path):
    result = subprocess.run(
        [
            "terraform-docs",
            "json",
            "--show",
            "inputs",
            "--show",
            "modules",
            str(path),
        ],
        cwd=REPO_ROOT,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode:
        raise RuntimeError(f"terraform-docs failed for {relative(path)}:\n{result.stderr.strip()}")
    data = json.loads(result.stdout)
    inputs = sorted(data.get("inputs", []), key=lambda item: item["name"])
    calls = sorted(data.get("modules", []), key=lambda item: (item["name"], item["source"]))

    source_inputs, sensitive_inputs = source_variables(path)
    documented_inputs = Counter(item["name"] for item in inputs)
    if source_inputs != documented_inputs:
        raise ValueError(
            f"Input coverage mismatch in {relative(path)}: "
            f"source={dict(source_inputs)}, terraform-docs={dict(documented_inputs)}"
        )
    for item in inputs:
        item["sensitive"] = sensitive_inputs[item["name"]]

    source_calls = source_module_calls(path)
    documented_calls = Counter((item["name"], item["source"]) for item in calls)
    if source_calls != documented_calls:
        raise ValueError(
            f"Module-call coverage mismatch in {relative(path)}: "
            f"source={dict(source_calls)}, terraform-docs={dict(documented_calls)}"
        )

    return {"path": path, "inputs": inputs, "calls": calls}


def markdown_cell(value):
    if value is None or not str(value).strip():
        return "_No description provided._"
    escaped = html.escape(str(value).strip(), quote=False)
    return escaped.replace("|", "&#124;").replace("\r\n", "\n").replace("\r", "\n").replace("\n", "<br>")


def code_cell(value):
    escaped = html.escape(str(value), quote=False).replace("|", "&#124;")
    return "<code>" + escaped.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "<br>") + "</code>"


def anchor(module_name, variable_name):
    value = re.sub(r"[^a-zA-Z0-9_-]+", "-", f"{module_name}-{variable_name}-default")
    return value.lower()


def json_text(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True)


def fenced(text, language="json"):
    longest = max((len(match.group(0)) for match in re.finditer(r"`+", text)), default=0)
    fence = "`" * max(3, longest + 1)
    return f"{fence}{language}\n{text}\n{fence}"


def render_default(module_name, item):
    if item.get("required", False):
        return "&mdash;", None
    value = item.get("default")
    inline = json_text(value)
    structured = isinstance(value, (dict, list)) and bool(value)
    multiline = isinstance(value, str) and ("\n" in value or "\r" in value)
    if structured or multiline or len(inline) > 100:
        target = anchor(module_name, item["name"])
        pretty = json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2)
        return f"[Structured value](#{target})", (target, item["name"], pretty)
    return code_cell(inline), None


def render_module(module):
    name = relative(module["path"])
    inputs = module["inputs"]
    lines = [f"### `{name}`", "", f"Declared inputs: **{len(inputs)}**.", ""]
    if not inputs:
        lines.extend(["_No inputs declared._", ""])
        return lines

    lines.extend([
        "| Name | Description | Type | Required | Default | Sensitive |",
        "|---|---|---|---|---|---|",
    ])
    details = []
    for item in inputs:
        default, detail = render_default(name, item)
        if detail:
            details.append(detail)
        lines.append(
            "| "
            + " | ".join(
                [
                    code_cell(item["name"]),
                    markdown_cell(item.get("description")),
                    code_cell(item["type"]),
                    "Yes" if item.get("required", False) else "No",
                    default,
                    "Yes" if item.get("sensitive", False) else "No",
                ]
            )
            + " |"
        )
    lines.append("")

    if details:
        lines.extend(["#### Structured and multiline defaults", ""])
        for target, variable_name, value in details:
            lines.extend([
                f'<a id="{target}"></a>',
                "",
                f"**`{variable_name}`**",
                "",
                fenced(value),
                "",
            ])
    return lines


def module_layer(path):
    name = relative(path)
    if name in ROOT_LAYERS:
        return ROOT_LAYERS[name]
    return CATEGORIES[name.split("/", 1)[0]]


def render_architecture(modules_data, roots_data):
    # One diagram per layer, placed under that layer's section: a single
    # flowchart lays the four layer subgraphs side by side and is unreadable.
    modules = [item["path"] for item in modules_data]
    all_paths = sorted(
        modules + [item["path"] for item in roots_data],
        key=lambda path: (module_layer(path), relative(path)),
    )
    node_ids = {path: f"n{index}" for index, path in enumerate(all_paths)}
    module_paths = set(modules)
    diagrams = {}
    edge_count = 0
    for layer, _ in LAYERS:
        edges = []
        external = set()
        for parent in modules_data + roots_data:
            if module_layer(parent["path"]) != layer:
                continue
            for call in parent["calls"]:
                target = (parent["path"] / call["source"]).resolve()
                if target not in module_paths:
                    raise ValueError(
                        f"Module source {relative(parent['path'])} -> {call['source']} is not a discovered non-empty module"
                    )
                edges.append(f"  {node_ids[parent['path']]} -->|{call['name']}| {node_ids[target]}")
                if module_layer(target) != layer:
                    external.add(target)
        edge_count += len(edges)
        if not edges:
            continue
        # LR: a composition root fans out to many targets; TD would lay them
        # all in one horizontal row, LR stacks them in a readable column.
        lines = ["```mermaid", "flowchart LR"]
        for path in all_paths:
            if module_layer(path) == layer or path in external:
                lines.append(f'  {node_ids[path]}["{relative(path)}"]')
        lines.extend(edges)
        lines.extend(["```", ""])
        diagrams[layer] = lines
    return diagrams, edge_count


def render_placeholder(path):
    files = sorted(path.glob("*.tf"))
    if not files:
        reason = "No Terraform files; no inputs declared."
    elif all(file.stat().st_size == 0 for file in files):
        reason = "Only zero-byte Terraform files; no inputs declared."
    else:
        reason = "No non-empty Terraform module; no inputs declared."
    return f"| {code_cell(relative(path))} | {reason} |"


def build_document(modules_data, placeholders, roots_data):
    diagrams, edge_count = render_architecture(modules_data, roots_data)
    total_inputs = sum(len(item["inputs"]) for item in modules_data + roots_data)
    lines = [
        "<!-- GENERATED BY scripts/generate-terraform-modules-docs.py; DO NOT EDIT. -->",
        "# Terraform modules",
        "",
        "Generated from Terraform source with `terraform-docs json`. Inputs are sorted by name;",
        "defaults are JSON values. Structured and multiline defaults follow their module table in full.",
        "Sensitive flags come directly from the validated source `variable` blocks.",
        "",
        "Regenerate or check from the repository root:",
        "",
        "```sh",
        "nix shell nixpkgs#terraform-docs nixpkgs#python3 -c python3 scripts/generate-terraform-modules-docs.py",
        "nix shell nixpkgs#terraform-docs nixpkgs#python3 -c python3 scripts/generate-terraform-modules-docs.py --check",
        "```",
        "",
        "Each layer section starts with its dependency diagram. Arrows are actual `module` block",
        "`source` references in composition roots and leaf modules; a module owned by another",
        "layer appears as a plain node.",
        "",
        "## Empty placeholder modules",
        "",
        "These directories contain no non-empty Terraform module. They have no options to document.",
        "",
        "| Module | Status |",
        "|---|---|",
        *(render_placeholder(path) for path in placeholders),
        "",
    ]
    for layer, title in LAYERS:
        lines.extend([f"## {title}", ""])
        if layer == "cloud":
            lines.extend([
                "The cloud layer has no `tf-root-cloud`: Terragrunt instantiates its modules directly.",
                "",
            ])
        lines.extend(diagrams.get(layer, []))
        members = sorted(
            (item for item in modules_data + roots_data if module_layer(item["path"]) == layer),
            key=lambda item: relative(item["path"]),
        )
        for module in members:
            lines.extend(render_module(module))

    lines.extend([
        "## Generation coverage",
        "",
        f"- Non-empty leaf modules: **{len(modules_data)}**.",
        f"- Composition roots: **{len(roots_data)}**.",
        f"- Empty placeholders: **{len(placeholders)}**.",
        f"- Documented inputs: **{total_inputs}**.",
        f"- Local module source edges: **{edge_count}**.",
        "",
        "The generator compares source `variable` and local `module` declarations with",
        "`terraform-docs` before writing. It fails on missing, duplicate, or unresolved entries.",
        "",
    ])
    return "\n".join(lines), total_inputs, edge_count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check without rewriting the documentation")
    args = parser.parse_args()
    if not shutil.which("terraform-docs"):
        parser.error("terraform-docs is required; run with: nix shell nixpkgs#terraform-docs nixpkgs#python3")

    module_paths, placeholders, root_paths = discover_modules()
    modules_data = [load_module(path) for path in module_paths]
    roots = [load_module(path) for path in root_paths]
    document, total_inputs, edge_count = build_document(modules_data, placeholders, roots)
    summary = (
        f"{len(module_paths)} leaf modules, {len(roots)} roots, {len(placeholders)} placeholders, "
        f"{total_inputs} inputs, {edge_count} source edges"
    )
    if args.check:
        if not OUTPUT.exists() or OUTPUT.read_text(encoding="utf-8") != document:
            print(f"{relative(OUTPUT)} is stale; run scripts/generate-terraform-modules-docs.py", file=sys.stderr)
            return 1
        print(f"{relative(OUTPUT)} is up to date: {summary}")
        return 0

    OUTPUT.write_text(document, encoding="utf-8")
    print(f"Generated {relative(OUTPUT)}: {summary}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
