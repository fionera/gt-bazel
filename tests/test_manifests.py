#!/usr/bin/env python3
"""End-to-end verification tests for GregTech in Bazel manifests."""

import argparse
import json
import sys


def load_manifests(pairs):
    result = {}
    for pair in pairs:
        key, path = pair.split("=", 1)
        with open(path, "r", encoding="utf-8") as f:
            result[key] = json.load(f)
    return result


def test_lv_electronic_circuit(m):
    c = m["circuit"]
    assert c["kind"] == "item", c
    assert c["item"] == "lv_electronic_circuit", c
    assert c["material"] == "electronic", c
    assert c["form"] == "circuit", c
    assert c["count"] == 1, c

    recipe = c["recipe"]
    assert recipe["type"] == "assembler", recipe
    assert recipe["machine"]["tier"] == "LV", recipe
    assert recipe["energy"]["power_kind"] == "eu", recipe
    assert recipe["energy"]["tier"] == "LV", recipe
    assert recipe["energy"]["eut"] == 30, recipe
    assert recipe["energy"]["total_eu"] == 6000, recipe

    input_items = {inp["item"] for inp in recipe["inputs"]}
    expected_inputs = {
        "coated_circuit_board",
        "vacuum_tube",
        "resistor",
        "insulated_copper_cable",
        "red_alloy_wire",
    }
    assert input_items == expected_inputs, f"Expected {expected_inputs}, got {input_items}"

    prov = set(c["provenance"])
    for required_target in [
        "@@//raw:copper_ore",
        "@@//raw:redstone_ore",
        "@@//raw:iron_ore",
        "@@//raw:tin_ore",
        "@@//raw:coal",
        "@@//raw:sticky_resin",
        "@@//raw:water",
        "@@//steam:small_coal_boiler",
        "@@//lv:steam_turbine_lv",
        "@@//lv:molten_rubber",
        "@@//lv:insulated_copper_cable",
    ]:
        # Bazel 8 may format canonical labels as @@//pkg:name or //pkg:name
        bare = required_target.replace("@@", "")
        assert (required_target in prov) or (bare in prov), (
            f"Missing {bare} in provenance: {sorted(prov)}"
        )


def test_byproducts(m):
    crushed = m["crushed_copper"]
    assert crushed["item"] == "crushed_copper", crushed
    bp_names = {bp["name"] for bp in crushed["byproducts"]}
    assert bp_names == {"gold_dust", "cobalt_dust"}, bp_names

    # OutputGroupInfo manifests
    gold_og = m["crushed_copper_gold_og"]
    assert gold_og["item"] == "gold_dust", gold_og
    assert gold_og["material"] == "gold", gold_og
    assert gold_og["form"] == "dust", gold_og
    assert gold_og["byproduct_name"] == "gold_dust", gold_og
    assert gold_og["chance_pct"] == 10, gold_og

    cobalt_og = m["crushed_copper_cobalt_og"]
    assert cobalt_og["item"] == "cobalt_dust", cobalt_og
    assert cobalt_og["material"] == "cobalt", cobalt_og
    assert cobalt_og["byproduct_name"] == "cobalt_dust", cobalt_og

    # Downstream gt_byproduct targets
    gold_bp = m["copper_gold_byproduct"]
    assert gold_bp == gold_og, "gt_byproduct manifest should match OutputGroupInfo manifest"

    cinnabar_bp = m["redstone_cinnabar_byproduct"]
    assert cinnabar_bp["item"] == "cinnabar_dust", cinnabar_bp
    assert cinnabar_bp["material"] == "cinnabar", cinnabar_bp
    assert cinnabar_bp["chance_pct"] == 15, cinnabar_bp


def test_fluid_flows(m):
    # Water -> Steam -> LV Power
    water = m["water"]
    assert water["kind"] == "fluid" and water["fluid"] == "water", water

    steam = m["steam"]
    assert steam["kind"] == "fluid" and steam["fluid"] == "steam", steam
    assert steam["temperature_k"] == 373, steam
    assert any(f["fluid"] == "water" for f in steam["recipe"]["fluids"]), steam

    turbine = m["turbine"]
    assert turbine["kind"] == "power", turbine
    assert turbine["tier"] == "LV", turbine
    assert turbine["voltage_eu"] == 32, turbine
    assert any(f["fluid"] == "steam" for f in turbine["recipe"]["fluids"]), turbine

    # Sticky Resin -> Molten Rubber -> Insulated Copper Cable
    rubber = m["molten_rubber"]
    assert rubber["kind"] == "fluid" and rubber["fluid"] == "molten_rubber", rubber
    assert rubber["amount_mb"] == 144, rubber
    assert rubber["temperature_k"] == 400, rubber

    cable = m["insulated_copper_cable"]
    assert cable["item"] == "insulated_copper_cable", cable
    assert cable["form"] == "cable", cable
    assert any(f["fluid"] == "molten_rubber" for f in cable["recipe"]["fluids"]), cable


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", action="append", default=[])
    args = parser.parse_args()

    manifests = load_manifests(args.manifest)
    test_lv_electronic_circuit(manifests)
    test_byproducts(manifests)
    test_fluid_flows(manifests)
    print("All GregTech manifest, byproduct, and fluid flow tests passed!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
