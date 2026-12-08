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
    assert recipe["duration_ticks"] == 200, recipe
    assert recipe["wait_seconds"] == 10.0, recipe
    assert recipe["machine"]["tier"] == "LV", recipe
    assert recipe["energy"]["power_kind"] == "eu", recipe
    assert recipe["energy"]["tier"] == "LV", recipe
    assert recipe["energy"]["eut"] == 30, recipe
    assert recipe["energy"]["total_eu"] == 6000, recipe

    input_consumed = {inp["item"]: inp["consumed_count"] for inp in recipe["inputs"]}
    expected_inputs = {
        "coated_circuit_board": 1,
        "vacuum_tube": 2,
        "resistor": 2,
        "insulated_copper_cable": 2,
        "red_alloy_wire": 2,
    }
    assert input_consumed == expected_inputs, f"Expected {expected_inputs}, got {input_consumed}"

    prov = set(c["provenance"])
    for required_target in [
        "//raw:copper_ore",
        "//raw:redstone_ore",
        "//raw:iron_ore",
        "//raw:tin_ore",
        "//raw:coal",
        "//raw:sticky_resin",
        "//raw:water",
        "//steam:small_coal_boiler",
        "//lv:steam_turbine_lv",
        "//lv:molten_rubber",
        "//lv:insulated_copper_cable",
    ]:
        assert (required_target in prov) or ("@@" + required_target in prov), (
            f"Missing {required_target} in provenance: {sorted(prov)}"
        )


def test_byproducts(m):
    crushed = m["crushed_copper"]
    assert crushed["item"] == "crushed_copper", crushed
    bp_names = {bp["name"] for bp in crushed["byproducts"]}
    assert bp_names == {"gold_dust", "cobalt_dust"}, bp_names

    gold_og = m["crushed_copper_gold_og"]
    assert gold_og["item"] == "gold_dust", gold_og
    assert gold_og["material"] == "gold", gold_og
    assert gold_og["form"] == "dust", gold_og
    assert gold_og["byproduct_name"] == "gold_dust", gold_og
    assert gold_og["chance_pct"] == 10, gold_og

    cobalt_og = m["crushed_copper_cobalt_og"]
    assert cobalt_og["item"] == "cobalt_dust", cobalt_og
    assert cobalt_og["material"] == "cobalt", cobalt_og

    gold_bp = m["copper_gold_byproduct"]
    assert gold_bp == gold_og, "gt_byproduct manifest should match OutputGroupInfo manifest"

    cinnabar_bp = m["redstone_cinnabar_byproduct"]
    assert cinnabar_bp["item"] == "cinnabar_dust", cinnabar_bp
    assert cinnabar_bp["material"] == "cinnabar", cinnabar_bp
    assert cinnabar_bp["chance_pct"] == 15, cinnabar_bp


def test_leftovers(m):
    lo_copper = m["leftover_copper"]
    lo_copper_og = m["red_alloy_copper_leftover_og"]
    assert lo_copper == lo_copper_og, "gt_leftover manifest should match OutputGroupInfo manifest"
    assert lo_copper["item"] == "copper_ingot_processed", lo_copper
    assert lo_copper["count"] == 1, lo_copper

    disposal = m["dispose_glass"]
    assert disposal["kind"] == "disposal", disposal
    assert disposal["disposed_item"] == "glass", disposal
    assert disposal["disposed_count"] == 2, disposal


def test_fluid_flows(m):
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

    rubber = m["molten_rubber"]
    assert rubber["kind"] == "fluid" and rubber["fluid"] == "molten_rubber", rubber
    assert rubber["amount_mb"] == 144, rubber
    assert rubber["temperature_k"] == 400, rubber

    cable = m["insulated_copper_cable"]
    assert cable["item"] == "insulated_copper_cable", cable
    assert cable["form"] == "cable", cable
    assert any(f["fluid"] == "molten_rubber" for f in cable["recipe"]["fluids"]), cable




def test_unique_items_and_parallel_load_balancing(m):
    bundle = m["bulk_plates"]
    assert bundle["count"] == 4, bundle
    assert len(set(bundle["item_ids"])) == 4, bundle

    p0, p1, p2, p3 = m["bulk_plate_0"], m["bulk_plate_1"], m["bulk_plate_2"], m["bulk_plate_3"]
    # Round-robin across 2 physical machines
    assert p0["recipe"]["machine"]["target"].endswith(":steam_forge_hammer_bank_0"), p0
    assert p1["recipe"]["machine"]["target"].endswith(":steam_forge_hammer_bank_1"), p1
    assert p2["recipe"]["machine"]["target"].endswith(":steam_forge_hammer_bank_0"), p2
    assert p3["recipe"]["machine"]["target"].endswith(":steam_forge_hammer_bank_1"), p3

    # Per-machine serialization: 0 and 1 run in parallel; 2 waits for 0; 3 waits for 1
    assert p0["recipe"]["serialized_after"] is None, p0
    assert p1["recipe"]["serialized_after"] is None, p1
    assert p2["recipe"]["serialized_after"].endswith(":bulk_iron_plates_0"), p2
    assert p3["recipe"]["serialized_after"].endswith(":bulk_iron_plates_1"), p3


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", action="append", default=[])
    args = parser.parse_args()

    manifests = load_manifests(args.manifest)
    test_lv_electronic_circuit(manifests)
    test_byproducts(manifests)
    test_leftovers(manifests)
    test_fluid_flows(manifests)
    test_unique_items_and_parallel_load_balancing(manifests)
    print("All GregTech manifest, timing, byproduct, leftover, and fluid flow tests passed!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
