#!/usr/bin/env python3
"""Deterministic GregTech Bazel action processor.

Reads input JSON manifests, validates them (including physical item_id
uniqueness), optionally waits for the real Minecraft tick duration
(duration_ticks / tps), and emits deterministic output JSON manifests.
"""

import argparse
import json
import os
import sys
import time


def load_manifest(path):
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict) or "kind" not in data:
        raise ValueError(f"Invalid GregTech manifest: {path}")
    return data


def write_manifest(path, data):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, sort_keys=True)
        f.write("\n")


def wait_for_ticks(spec):
    duration = int(spec.get("duration_ticks", 0))
    realtime = bool(spec.get("realtime", True))
    tps = int(spec.get("tps", 20))
    if duration <= 0 or tps <= 0:
        return 0.0
    wait_seconds = duration / float(tps)
    if realtime:
        time.sleep(wait_seconds)
    return round(wait_seconds, 4)


def verify_unique_item_ids(input_manifests, input_consumed):
    """Ensures no physical item_id is duplicated/reused within a single craft or bundle."""
    seen = set()
    for m, consumed in zip(input_manifests, input_consumed):
        if m.get("kind") != "item":
            continue
        ids = m.get("item_ids", [])
        take = consumed if consumed is not None else len(ids)
        for item_id in ids[:take]:
            if item_id in seen:
                raise ValueError(
                    f"Duplicate physical item_id '{item_id}'! Each item in a craft must be uniquely produced."
                )
            seen.add(item_id)


def summarize_input(m, consumed_count=None):
    kind = m.get("kind")
    if kind == "item":
        available = m.get("count", 1)
        consumed = consumed_count if consumed_count is not None else available
        ids = m.get("item_ids", [])
        return {
            "kind": "item",
            "target": m.get("target"),
            "item": m.get("item"),
            "material": m.get("material"),
            "form": m.get("form"),
            "available_count": available,
            "consumed_count": consumed,
            "leftover_count": available - consumed,
            "consumed_item_ids": ids[:consumed],
        }
    if kind == "fluid":
        return {
            "kind": "fluid",
            "target": m.get("target"),
            "fluid": m.get("fluid"),
            "amount_mb": m.get("amount_mb"),
            "temperature_k": m.get("temperature_k"),
        }
    if kind == "power":
        return {
            "kind": "power",
            "target": m.get("target"),
            "tier": m.get("tier"),
            "voltage_eu": m.get("voltage_eu"),
            "amps": m.get("amps"),
            "source": m.get("source"),
        }
    return {"kind": kind, "target": m.get("target")}


def collect_provenance(manifests):
    """Collects transitive target provenance in deterministic sorted order."""
    seen = set()
    for m in manifests:
        t = m.get("target")
        if t:
            seen.add(t)
        for p in m.get("provenance", []):
            seen.add(p)
    return sorted(seen)


def emit_leftovers(spec, recipe_info, provenance):
    leftover_summaries = []
    for lo in spec.get("leftovers", []):
        leftover_summaries.append({
            "item": lo["item"],
            "material": lo["material"],
            "form": lo["form"],
            "count": lo["count"],
            "item_ids": lo["item_ids"],
        })
        lo_manifest = {
            "kind": "item",
            "target": f"{spec['target']}[leftover:{lo['item']}]",
            "item": lo["item"],
            "material": lo["material"],
            "form": lo["form"],
            "count": lo["count"],
            "item_ids": lo["item_ids"],
            "leftover_of": spec["target"],
            "recipe": recipe_info,
            "provenance": provenance,
        }
        write_manifest(lo["output"], lo_manifest)
    return leftover_summaries


def main():
    parser = argparse.ArgumentParser(description="GregTech Bazel action processor")
    parser.add_argument("--spec", required=True, help="Path to JSON action spec")
    args = parser.parse_args()

    with open(args.spec, "r", encoding="utf-8") as f:
        spec = json.load(f)

    action = spec["action"]
    input_paths = spec.get("input_manifests", [])
    input_consumed = spec.get("input_consumed_counts", [None] * len(input_paths))
    input_manifests = [load_manifest(p) for p in input_paths]
    fluid_manifests = [load_manifest(p) for p in spec.get("fluid_manifests", [])]
    power_manifest = load_manifest(spec["power_manifest"]) if spec.get("power_manifest") else None
    prev_manifest = load_manifest(spec["prev_on_machine_manifest"]) if spec.get("prev_on_machine_manifest") else None

    verify_unique_item_ids(input_manifests, input_consumed)

    all_inputs = list(input_manifests) + list(fluid_manifests)
    if power_manifest is not None:
        all_inputs.append(power_manifest)

    provenance = collect_provenance(all_inputs)
    input_summaries = [
        summarize_input(m, c) for m, c in zip(input_manifests, input_consumed)
    ]
    fluid_summaries = [summarize_input(m) for m in fluid_manifests]

    if action == "raw_item":
        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": spec["form"],
            "count": spec["count"],
            "item_ids": spec["item_ids"],
            "recipe": {"type": "raw_extraction"},
            "provenance": [],
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "bundle":
        all_ids = []
        for m in input_manifests:
            all_ids.extend(m.get("item_ids", []))
        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": spec["form"],
            "count": len(all_ids),
            "item_ids": all_ids,
            "recipe": {
                "type": "unique_bundle",
                "inputs": input_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "machine_pool":
        out = {
            "kind": "machine_pool",
            "target": spec["target"],
            "machine_type": spec["machine_type"],
            "tier": spec["tier"],
            "max_voltage_eu": spec["max_voltage_eu"],
            "power_kind": spec["power_kind"],
            "size": spec["size"],
            "machines": spec["machines"],
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "fluid_source":
        out = {
            "kind": "fluid",
            "target": spec["target"],
            "fluid": spec["fluid"],
            "amount_mb": spec["amount_mb"],
            "temperature_k": spec["temperature_k"],
            "recipe": {"type": "fluid_source"},
            "provenance": [],
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "trash_can":
        wait_seconds = wait_for_ticks(spec)
        out = {
            "kind": "disposal",
            "target": spec["target"],
            "disposed_item": spec["item"],
            "disposed_count": spec["count"],
            "disposed_item_ids": spec.get("item_ids", []),
            "wait_seconds": wait_seconds,
            "inputs": input_summaries,
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "boiler":
        water_ok = any(m.get("kind") == "fluid" and m.get("fluid") == "water" for m in fluid_manifests)
        if not water_ok:
            raise ValueError("Boiler requires a 'water' fluid input manifest.")
        wait_seconds = wait_for_ticks(spec)
        out = {
            "kind": "fluid",
            "target": spec["target"],
            "fluid": spec["fluid"],
            "amount_mb": spec["amount_mb"],
            "temperature_k": spec["temperature_k"],
            "recipe": {
                "type": "boiler",
                "boiler_tier": spec["tier"],
                "steam_mb_per_t": spec["steam_mb_per_t"],
                "duration_ticks": spec.get("duration_ticks", 0),
                "wait_seconds": wait_seconds,
                "inputs": input_summaries,
                "fluids": fluid_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "steam_turbine":
        steam_ok = any(m.get("kind") == "fluid" and m.get("fluid") == "steam" for m in fluid_manifests)
        if not steam_ok:
            raise ValueError("Steam turbine requires a 'steam' fluid input manifest.")
        wait_seconds = wait_for_ticks(spec)
        out = {
            "kind": "power",
            "target": spec["target"],
            "tier": spec["tier"],
            "voltage_eu": spec["voltage_eu"],
            "amps": spec["amps"],
            "steam_mb_per_t": spec["steam_mb_per_t"],
            "source": spec["source"],
            "recipe": {
                "type": "steam_turbine",
                "duration_ticks": spec.get("duration_ticks", 0),
                "wait_seconds": wait_seconds,
                "fluids": fluid_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "fluid_extractor":
        wait_seconds = wait_for_ticks(spec)
        energy = spec["energy"]
        duration = spec["duration_ticks"]
        recipe_info = {
            "type": "fluid_extractor",
            "machine": spec["machine"],
            "duration_ticks": duration,
            "wait_seconds": wait_seconds,
            "energy": {
                "power_kind": energy["power_kind"],
                "tier": energy["tier"],
                "eut": energy["eut"],
                "total_eu": energy["eut"] * duration,
                "steam_mb_per_t": energy["steam_mb_per_t"],
                "total_steam_mb": energy["steam_mb_per_t"] * duration,
                "power_source": energy["power_source"],
            },
            "inputs": input_summaries,
        }
        leftover_summaries = emit_leftovers(spec, recipe_info, provenance)
        out = {
            "kind": "fluid",
            "target": spec["target"],
            "fluid": spec["fluid"],
            "amount_mb": spec["amount_mb"],
            "temperature_k": spec["temperature_k"],
            "recipe": recipe_info,
            "leftovers": leftover_summaries,
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "machine":
        wait_seconds = wait_for_ticks(spec)
        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": "machine",
            "count": 1,
            "item_ids": spec["item_ids"],
            "machine": spec["machine"],
            "recipe": {
                "type": "machine_crafting",
                "duration_ticks": spec.get("duration_ticks", 0),
                "wait_seconds": wait_seconds,
                "inputs": input_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "recipe":
        wait_seconds = wait_for_ticks(spec)
        energy = spec.get("energy")
        duration = spec["duration_ticks"]
        recipe_info = {
            "type": spec["recipe_type"],
            "machine": spec.get("machine"),
            "duration_ticks": duration,
            "wait_seconds": wait_seconds,
            "serialized_after": prev_manifest.get("target") if prev_manifest else None,
            "inputs": input_summaries,
            "fluids": fluid_summaries,
        }
        if energy is not None:
            recipe_info["energy"] = {
                "power_kind": energy["power_kind"],
                "tier": energy["tier"],
                "eut": energy["eut"],
                "total_eu": energy["eut"] * duration,
                "steam_mb_per_t": energy["steam_mb_per_t"],
                "total_steam_mb": energy["steam_mb_per_t"] * duration,
                "power_source": energy["power_source"],
            }

        byproducts_spec = spec.get("byproducts", [])
        byproduct_summaries = []
        for bp in byproducts_spec:
            byproduct_summaries.append({
                "name": bp["name"],
                "item": bp["item"],
                "material": bp["material"],
                "form": bp["form"],
                "count": bp["count"],
                "chance_pct": bp["chance_pct"],
            })
            bp_manifest = {
                "kind": "item",
                "target": f"{spec['target']}[byproduct:{bp['name']}]",
                "item": bp["item"],
                "material": bp["material"],
                "form": bp["form"],
                "count": bp["count"],
                "item_ids": bp["item_ids"],
                "byproduct_of": spec["target"],
                "byproduct_name": bp["name"],
                "chance_pct": bp["chance_pct"],
                "recipe": recipe_info,
                "provenance": provenance,
            }
            write_manifest(bp["output"], bp_manifest)

        leftover_summaries = emit_leftovers(spec, recipe_info, provenance)

        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": spec["form"],
            "count": spec["count"],
            "item_ids": spec["item_ids"],
            "recipe": recipe_info,
            "byproducts": byproduct_summaries,
            "leftovers": leftover_summaries,
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    raise ValueError(f"Unknown GregTech action: {action}")


if __name__ == "__main__":
    sys.exit(main())
