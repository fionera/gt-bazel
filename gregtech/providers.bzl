"""Core GregTech providers for items, fluids, power, machines, and byproducts."""

ItemInfo = provider(
    doc = "Represents a GregTech item artifact and its provenance manifest.",
    fields = {
        "item": "String: canonical item identifier (e.g. 'lv_electronic_circuit').",
        "material": "String: material name (e.g. 'copper', 'bronze', 'steel', 'electronic').",
        "form": "String: item form (ore, crushed, dust, ingot, plate, wire, cable, component, circuit, hull, machine).",
        "count": "Int: item stack count produced.",
        "manifest": "File: deterministic JSON manifest describing this item and its provenance.",
    },
)

FluidInfo = provider(
    doc = "Represents a GregTech fluid artifact and its provenance manifest.",
    fields = {
        "fluid": "String: fluid identifier (e.g. 'water', 'steam', 'molten_rubber').",
        "amount_mb": "Int: fluid volume in millibuckets (mB).",
        "temperature_k": "Int: fluid temperature in Kelvin.",
        "manifest": "File: deterministic JSON manifest describing this fluid and its provenance.",
    },
)

PowerInfo = provider(
    doc = "Represents a GregTech power supply (Steam or EU voltage tier).",
    fields = {
        "tier": "String: power tier ('STEAM', 'ULV', 'LV', 'MV', 'HV').",
        "voltage_eu": "Int: EU/t per amp (0 for STEAM, 8 for ULV, 32 for LV, 128 for MV, 512 for HV).",
        "amps": "Int: amperage supplied.",
        "steam_mb_per_t": "Int: steam flow rate in mB/t (non-zero for STEAM power).",
        "source": "String: label or description of the power source.",
        "manifest": "File or None: optional JSON manifest for generated power (e.g. steam turbine).",
    },
)

MachineInfo = provider(
    doc = "Represents a GregTech machine capable of running recipes.",
    fields = {
        "machine_type": "String: machine type (e.g. 'macerator', 'forge_hammer', 'alloy_smelter', 'wiremill', 'assembler', 'fluid_extractor').",
        "tier": "String: machine tier ('STEAM', 'ULV', 'LV', 'MV', 'HV').",
        "max_voltage_eu": "Int: maximum safe EU/t (0 for steam machines, 8/32/128/512 for electric).",
        "power_kind": "String: 'steam' or 'eu'.",
    },
)

ByproductsInfo = provider(
    doc = "Maps byproduct names to their ItemInfo providers for downstream gt_byproduct consumption.",
    fields = {
        "byproducts": "Dict[str, ItemInfo]: named secondary outputs produced by a processing recipe.",
    },
)

LeftoversInfo = provider(
    doc = "Maps leftover item names to their ItemInfo providers for downstream gt_leftover or gt_trash_can handling.",
    fields = {
        "leftovers": "Dict[str, ItemInfo]: named leftover item stacks from a craft or recipe.",
    },
)
