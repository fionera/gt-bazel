"""GregTech voltage tiers, item forms, and power validation helpers."""

VALID_FORMS = [
    "ore",
    "crushed",
    "dust",
    "ingot",
    "plate",
    "wire",
    "cable",
    "component",
    "circuit",
    "hull",
    "machine",
]

TIER_VOLTAGE = {
    "STEAM": 0,
    "ULV": 8,
    "LV": 32,
    "MV": 128,
    "HV": 512,
}

TIER_ORDER = {
    "STEAM": 0,
    "ULV": 1,
    "LV": 2,
    "MV": 3,
    "HV": 4,
}

def validate_tier(tier):
    if tier not in TIER_VOLTAGE:
        fail("Unknown GregTech tier '{}'. Valid tiers: {}".format(tier, ", ".join(TIER_VOLTAGE.keys())))

def validate_form(form):
    if form not in VALID_FORMS:
        fail("Unknown GregTech item form '{}'. Valid forms: {}".format(form, ", ".join(VALID_FORMS)))

def validate_machine_and_power(
        machine_info,
        power_target,
        required_machine_type,
        min_tier,
        eut,
        steam_mb_per_t,
        power_info_provider,
        fluid_info_provider):
    """Validates machine type, power kind (steam vs EU), overvoltage, and under-voltage.

    Returns a dict describing the validated energy parameters for the action.
    """
    validate_tier(min_tier)

    if required_machine_type and machine_info.machine_type != required_machine_type:
        fail("Machine type mismatch: recipe requires '{}', but machine is '{}' ({}).".format(
            required_machine_type,
            machine_info.machine_type,
            machine_info.tier,
        ))

    has_power = power_info_provider in power_target
    has_fluid = fluid_info_provider in power_target

    if machine_info.power_kind == "steam":
        if has_power:
            p = power_target[power_info_provider]
            if p.tier != "STEAM":
                fail(
                    "BOOM! Overvoltage explosion: attempted to feed {} ({} EU/t) electric power into a STEAM {} machine!".format(
                        p.tier,
                        p.voltage_eu,
                        machine_info.machine_type,
                    ),
                )
            supplied_steam = p.steam_mb_per_t
            power_manifest = p.manifest
            power_source = p.source
        elif has_fluid:
            f = power_target[fluid_info_provider]
            if f.fluid != "steam":
                fail("Power kind mismatch: STEAM machine '{}' requires 'steam' fluid, got '{}'.".format(
                    machine_info.machine_type,
                    f.fluid,
                ))
            supplied_steam = f.amount_mb
            power_manifest = f.manifest
            power_source = str(power_target.label)
        else:
            fail("STEAM machine '{}' requires a PowerInfo(STEAM) or FluidInfo(steam) power source.".format(
                machine_info.machine_type,
            ))

        if min_tier != "STEAM":
            fail("Under-voltage error: recipe requires at least {} ({} EU/t), but machine '{}' is STEAM.".format(
                min_tier,
                TIER_VOLTAGE[min_tier],
                machine_info.machine_type,
            ))

        req_steam = steam_mb_per_t if steam_mb_per_t > 0 else 100
        if supplied_steam < req_steam:
            fail("Insufficient steam pressure: recipe requires {} mB/t steam, but only {} mB/t supplied.".format(
                req_steam,
                supplied_steam,
            ))

        return {
            "power_kind": "steam",
            "tier": "STEAM",
            "voltage_eu": 0,
            "eut": 0,
            "steam_mb_per_t": req_steam,
            "power_source": power_source,
            "power_manifest": power_manifest,
        }

    # Electric (EU) machine
    if not has_power:
        if has_fluid:
            fail("Power kind mismatch: electric {} machine '{}' requires EU PowerInfo, got FluidInfo('{}').".format(
                machine_info.tier,
                machine_info.machine_type,
                power_target[fluid_info_provider].fluid,
            ))
        fail("Electric {} machine '{}' requires a PowerInfo provider.".format(
            machine_info.tier,
            machine_info.machine_type,
        ))

    p = power_target[power_info_provider]
    if p.tier == "STEAM":
        fail("Power kind mismatch: electric {} machine '{}' cannot run on STEAM power.".format(
            machine_info.tier,
            machine_info.machine_type,
        ))

    # Overvoltage check: BOOM!
    if p.voltage_eu > machine_info.max_voltage_eu:
        fail(
            "BOOM! Overvoltage explosion: supplied {} ({} EU/t) into {} machine '{}' (max {} EU/t)!".format(
                p.tier,
                p.voltage_eu,
                machine_info.tier,
                machine_info.machine_type,
                machine_info.max_voltage_eu,
            ),
        )

    # Under-voltage check against recipe minimum tier
    min_v = TIER_VOLTAGE[min_tier]
    if p.voltage_eu < min_v:
        fail(
            "Under-voltage error: recipe requires at least {} ({} EU/t), but power supply is {} ({} EU/t).".format(
                min_tier,
                min_v,
                p.tier,
                p.voltage_eu,
            ),
        )

    # Under-voltage check against recipe EU/t
    if eut > p.voltage_eu:
        fail(
            "Under-voltage error: recipe requires {} EU/t, but power supply is {} ({} EU/t).".format(
                eut,
                p.tier,
                p.voltage_eu,
            ),
        )

    # Machine tier check against recipe minimum tier
    if machine_info.max_voltage_eu < min_v:
        fail(
            "Under-voltage error: recipe requires at least {} ({} EU/t), but machine '{}' is {} (max {} EU/t).".format(
                min_tier,
                min_v,
                machine_info.machine_type,
                machine_info.tier,
                machine_info.max_voltage_eu,
            ),
        )

    return {
        "power_kind": "eu",
        "tier": p.tier,
        "voltage_eu": p.voltage_eu,
        "eut": eut if eut > 0 else min_v,
        "steam_mb_per_t": 0,
        "power_source": p.source,
        "power_manifest": p.manifest,
    }
