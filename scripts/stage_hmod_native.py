#!/usr/bin/env python3
"""Convert supported Horizon .hmod native mixins/modules to the iOS staging bundle format."""
from __future__ import annotations
import argparse
import json
import re
import shutil
import sys
import tomllib
from pathlib import Path


def toml_value(value):
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(toml_value(item) for item in value) + "]"
    if isinstance(value, dict):
        fields = []
        for key, item in value.items():
            if not re.fullmatch(r"[A-Za-z0-9_-]+", key):
                raise ValueError(f"unsupported TOML inline-table key: {key!r}")
            fields.append(f"{key} = {toml_value(item)}")
        return "{ " + ", ".join(fields) + " }"
    raise ValueError(f"unsupported TOML value: {value!r}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("package", type=Path)
    ap.add_argument("bundle", type=Path)
    ap.add_argument("--mixins-revision", required=True)
    args = ap.parse_args()
    package = args.package.resolve()
    manifest_path = package / "horizon-mod.toml"
    if not manifest_path.is_file():
        raise SystemExit(f"{manifest_path}: missing horizon-mod.toml")
    manifest = tomllib.loads(manifest_path.read_text(encoding="utf-8"))
    native = manifest.get("native")
    if not isinstance(native, dict):
        raise SystemExit("package is not a native mod")
    unsupported = set(native) - {"game", "horizon", "mixins", "module", "mixin"}
    if unsupported:
        raise SystemExit(f"unsupported native source tables: {', '.join(sorted(unsupported))}")
    if native.get("mixins") != args.mixins_revision:
        raise SystemExit(f"mod pins horizon-mixins {native.get('mixins')}, build provides {args.mixins_revision}")
    modules = native.get("module", [])
    mixins = native.get("mixin", [])
    if not modules and not mixins:
        raise SystemExit("native mod has no source modules or mixins to stage")
    mod_id, version = manifest.get("id"), manifest.get("version")
    if not isinstance(mod_id, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_]{0,63}", mod_id):
        raise SystemExit(f"invalid mod id: {mod_id!r}")
    if not isinstance(version, str):
        raise SystemExit("mod version is missing")
    if args.bundle.exists():
        shutil.rmtree(args.bundle)
    args.bundle.mkdir(parents=True)
    for path in package.rglob("*"):
        if path.is_symlink():
            raise SystemExit(f"refusing symlink in package: {path}")
        if path.is_file():
            target = args.bundle / path.relative_to(package)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)

    lines = ["[mod]", f"id = {toml_value(mod_id)}", f"version = {toml_value(version)}", "priority = 100", "",
             "[compatibility]", f"horizon_revision = {toml_value(native.get('horizon', ''))}", ""]
    for row in modules:
        required = {"id", "file", "name", "source"}
        if not isinstance(row, dict) or not required.issubset(row):
            raise SystemExit(f"malformed native.module row: {row!r}")
        source = package / row["source"]
        if not source.is_file():
            raise SystemExit(f"native.module source missing: {row['source']}")
        lines.append("[[module]]")
        lines.extend(f"{key} = {toml_value(value)}" for key, value in row.items())
        lines.append("")
    for row in mixins:
        required = {"id", "target", "kind", "helper"}
        if not isinstance(row, dict) or not required.issubset(row):
            raise SystemExit(f"malformed native.mixin row: {row!r}")
        helper = package / row["helper"]
        if not helper.is_file():
            raise SystemExit(f"native.mixin helper missing: {row['helper']}")
        lines.append("[[injection]]")
        lines.extend(f"{key} = {toml_value(value)}" for key, value in row.items())
        lines.append("")
    (args.bundle / "horizon-mixin.toml").write_text("\n".join(lines), encoding="utf-8")
    print(f"Staged {mod_id}@{version}: {len(modules)} support module(s), {len(mixins)} mixin(s)")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, tomllib.TOMLDecodeError) as exc:
        print(f"stage_hmod_native: {exc}", file=sys.stderr)
        raise SystemExit(1)
