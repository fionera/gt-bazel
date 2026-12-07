#!/usr/bin/env python3
"""Deterministic GregTech Bazel action processor.

Reads input JSON manifests, validates them, and emits deterministic output JSON
manifests containing item/fluid/power metadata, energy/steam usage, byproducts,
and full provenance.
"""

import argparse
import json
import os
import sys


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


def summarize_input(m):
    kind = m.get("kind")
    if kind == "item":
        return {
            "kind": "item",
            "target": m.get("target"),
            "item": m.get("item"),
            "material": m.get("material"),
            "form": m.get("form"),
            "count": m.get("count"),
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


def main():
    parser = argparse.ArgumentParser(description="GregTech Bazel action processor")
    parser.add_argument("--spec", required=True, help="Path to JSON action spec")
    args = parser.parse_args()

    with open(args.spec, "r", encoding="utf-8") as f:
        spec = json.load(f)

    action = spec["action"]
    input_manifests = [load_manifest(p) for p in spec.get("input_manifests", [])]
    fluid_manifests = [load_manifest(p) for p in spec.get("fluid_manifests", [])]
    power_manifest = load_manifest(spec["power_manifest"]) if spec.get("power_manifest") else None

    all_inputs = list(input_manifests) + list(fluid_manifests)
    if power_manifest is not None:
        all_inputs.append(power_manifest)

    provenance = collect_provenance(all_inputs)
    input_summaries = [summarize_input(m) for m in input_manifests]
    fluid_summaries = [summarize_input(m) for m in fluid_manifests]

    if action == "raw_item":
        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": spec["form"],
            "count": spec["count"],
            "recipe": {"type": "raw_extraction"},
            "provenance": [],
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

    if action == "boiler":
        water_ok = any(m.get("kind") == "fluid" and m.get("fluid") == "water" for m in fluid_manifests)
        if not water_ok:
            raise ValueError("Boiler requires a 'water' fluid input manifest.")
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
                "fluids": fluid_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "fluid_extractor":
        energy = spec["energy"]
        duration = spec["duration_ticks"]
        out = {
            "kind": "fluid",
            "target": spec["target"],
            "fluid": spec["fluid"],
            "amount_mb": spec["amount_mb"],
            "temperature_k": spec["temperature_k"],
            "recipe": {
                "type": "fluid_extractor",
                "machine": spec["machine"],
                "duration_ticks": duration,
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
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "machine":
        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": "machine",
            "count": 1,
            "machine": spec["machine"],
            "recipe": {
                "type": "machine_crafting",
                "inputs": input_summaries,
            },
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    if action == "recipe":
        energy = spec.get("energy")
        duration = spec["duration_ticks"]
        recipe_info = {
            "type": spec["recipe_type"],
            "machine": spec.get("machine"),
            "duration_ticks": duration,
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
                "byproduct_of": spec["target"],
                "byproduct_name": bp["name"],
                "chance_pct": bp["chance_pct"],
                "recipe": recipe_info,
                "provenance": provenance,
            }
            write_manifest(bp["output"], bp_manifest)

        out = {
            "kind": "item",
            "target": spec["target"],
            "item": spec["item"],
            "material": spec["material"],
            "form": spec["form"],
            "count": spec["count"],
            "recipe": recipe_info,
            "byproducts": byproduct_summaries,
            "provenance": provenance,
        }
        write_manifest(spec["output"], out)
        return 0

    raise ValueError(f"Unknown GregTech action: {action}")


if __name__ == "__main__":
    sys.exit(main())
