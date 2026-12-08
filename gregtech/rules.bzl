"""Starlark rules for GregTech in Bazel (Steam Age -> LV Electronic Circuit)."""

load(
    "//gregtech:providers.bzl",
    "ByproductsInfo",
    "FluidInfo",
    "ItemInfo",
    "LeftoversInfo",
    "MachineInfo",
    "PowerInfo",
)
load("//gregtech:settings.bzl", "RealtimeInfo", "TpsInfo")
load(
    "//gregtech:tiers.bzl",
    "TIER_VOLTAGE",
    "validate_form",
    "validate_machine_and_power",
    "validate_tier",
)

_PROCESSOR_ATTR = attr.label(
    default = Label("//gregtech/tools:process.py"),
    allow_single_file = True,
    executable = True,
    cfg = "exec",
)

_TIMING_ATTRS = {
    "_realtime": attr.label(default = Label("//gregtech:realtime")),
    "_tps": attr.label(default = Label("//gregtech:tps")),
}

def _timing_fields(ctx):
    return {
        "realtime": ctx.attr._realtime[RealtimeInfo].value,
        "tps": ctx.attr._tps[TpsInfo].value,
    }

def _run_processor(ctx, spec, inputs, outputs, mnemonic, progress_message):
    spec_file = ctx.actions.declare_file(ctx.label.name + ".spec.json")
    ctx.actions.write(
        output = spec_file,
        content = json.encode_indent(spec, indent = "  ") + "\n",
    )
    ctx.actions.run(
        executable = ctx.executable._processor,
        arguments = ["--spec", spec_file.path],
        inputs = [spec_file] + inputs,
        outputs = outputs,
        mnemonic = mnemonic,
        progress_message = progress_message,
    )

def _validate_inputs_and_leftovers(ctx, inputs_dict, export_leftovers):
    """Validates exact item consumption counts and enforces leftover handling.

    Returns:
        (input_files, input_consumed_counts, leftover_specs, leftover_infos, leftover_output_groups, extra_outputs)
    """
    input_files = []
    input_consumed_counts = []
    leftover_specs = []
    leftover_infos = {}
    leftover_output_groups = {}
    extra_outputs = []

    for dep, need_str in inputs_dict.items():
        need = int(need_str)
        if need <= 0:
            fail("Recipe '{}' must consume a positive count of '{}', got {}.".format(
                ctx.label,
                dep.label,
                need,
            ))
        info = dep[ItemInfo]
        if info.count < need:
            fail("Insufficient input: recipe '{}' requires {}x '{}', but {} only provides {}x.".format(
                ctx.label,
                need,
                info.item,
                dep.label,
                info.count,
            ))
        input_files.append(info.manifest)
        input_consumed_counts.append(need)

        leftover = info.count - need
        if leftover > 0:
            if not export_leftovers:
                fail(
                    "Unhandled leftover: {} provides {}x '{}', recipe '{}' consumes {}x, leaving {}x unhandled! " +
                    "Set export_leftovers = True and route the leftover via gt_leftover or gt_trash_can, or supply exact counts.".format(
                        dep.label,
                        info.count,
                        info.item,
                        ctx.label,
                        need,
                        leftover,
                    ),
                )
            lo_file = ctx.actions.declare_file("{}.leftover.{}.gt.json".format(ctx.label.name, info.item))
            extra_outputs.append(lo_file)
            leftover_specs.append({
                "item": info.item,
                "material": info.material,
                "form": info.form,
                "count": leftover,
                "output": lo_file.path,
            })
            leftover_infos[info.item] = ItemInfo(
                item = info.item,
                material = info.material,
                form = info.form,
                count = leftover,
                manifest = lo_file,
            )
            leftover_output_groups["leftover_" + info.item] = depset([lo_file])

    return (
        input_files,
        input_consumed_counts,
        leftover_specs,
        leftover_infos,
        leftover_output_groups,
        extra_outputs,
    )

# ---------------------------------------------------------------------------
# gt_raw_item
# ---------------------------------------------------------------------------

def _gt_raw_item_impl(ctx):
    validate_form(ctx.attr.form)
    out = ctx.actions.declare_file(ctx.label.name + ".gt.json")
    item_name = ctx.attr.item or ctx.label.name
    spec = {
        "action": "raw_item",
        "target": str(ctx.label),
        "item": item_name,
        "material": ctx.attr.material,
        "form": ctx.attr.form,
        "count": ctx.attr.count,
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = [],
        outputs = [out],
        mnemonic = "GTRawItem",
        progress_message = "Extracting raw GregTech resource %s (x%d)" % (item_name, ctx.attr.count),
    )
    return [
        DefaultInfo(files = depset([out])),
        ItemInfo(
            item = item_name,
            material = ctx.attr.material,
            form = ctx.attr.form,
            count = ctx.attr.count,
            manifest = out,
        ),
    ]

gt_raw_item = rule(
    implementation = _gt_raw_item_impl,
    attrs = {
        "item": attr.string(default = ""),
        "material": attr.string(mandatory = True),
        "form": attr.string(mandatory = True),
        "count": attr.int(default = 1),
        "_processor": _PROCESSOR_ATTR,
    },
)

# ---------------------------------------------------------------------------
# gt_fluid_source
# ---------------------------------------------------------------------------

def _gt_fluid_source_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".fluid.json")
    fluid_name = ctx.attr.fluid or ctx.label.name
    spec = {
        "action": "fluid_source",
        "target": str(ctx.label),
        "fluid": fluid_name,
        "amount_mb": ctx.attr.amount_mb,
        "temperature_k": ctx.attr.temperature_k,
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = [],
        outputs = [out],
        mnemonic = "GTFluidSource",
        progress_message = "Pumping GregTech fluid %s (%d mB)" % (fluid_name, ctx.attr.amount_mb),
    )
    return [
        DefaultInfo(files = depset([out])),
        FluidInfo(
            fluid = fluid_name,
            amount_mb = ctx.attr.amount_mb,
            temperature_k = ctx.attr.temperature_k,
            manifest = out,
        ),
    ]

gt_fluid_source = rule(
    implementation = _gt_fluid_source_impl,
    attrs = {
        "fluid": attr.string(default = ""),
        "amount_mb": attr.int(default = 1000),
        "temperature_k": attr.int(default = 300),
        "_processor": _PROCESSOR_ATTR,
    },
)

# ---------------------------------------------------------------------------
# gt_power_source (standalone EU/Steam power provider, useful for tests/buses)
# ---------------------------------------------------------------------------

def _gt_power_source_impl(ctx):
    validate_tier(ctx.attr.tier)
    voltage = TIER_VOLTAGE[ctx.attr.tier]
    return [
        PowerInfo(
            tier = ctx.attr.tier,
            voltage_eu = voltage,
            amps = ctx.attr.amps,
            steam_mb_per_t = ctx.attr.steam_mb_per_t,
            source = ctx.attr.source or str(ctx.label),
            manifest = None,
        ),
    ]

gt_power_source = rule(
    implementation = _gt_power_source_impl,
    attrs = {
        "tier": attr.string(mandatory = True),
        "amps": attr.int(default = 1),
        "steam_mb_per_t": attr.int(default = 0),
        "source": attr.string(default = ""),
    },
)

# ---------------------------------------------------------------------------
# gt_machine
# ---------------------------------------------------------------------------

def _gt_machine_impl(ctx):
    validate_tier(ctx.attr.tier)
    power_kind = "steam" if ctx.attr.tier == "STEAM" else "eu"
    max_v = TIER_VOLTAGE[ctx.attr.tier]
    out = ctx.actions.declare_file(ctx.label.name + ".machine.json")

    input_files = [dep[ItemInfo].manifest for dep in ctx.attr.components]
    timing = _timing_fields(ctx)

    spec = {
        "action": "machine",
        "target": str(ctx.label),
        "item": ctx.label.name,
        "material": ctx.attr.material,
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "machine": {
            "machine_type": ctx.attr.machine_type,
            "tier": ctx.attr.tier,
            "max_voltage_eu": max_v,
            "power_kind": power_kind,
        },
        "input_manifests": [f.path for f in input_files],
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = input_files,
        outputs = [out],
        mnemonic = "GTMachine",
        progress_message = "Assembling %s %s (%s)" % (ctx.attr.tier, ctx.attr.machine_type, ctx.label.name),
    )
    return [
        DefaultInfo(files = depset([out])),
        ItemInfo(
            item = ctx.label.name,
            material = ctx.attr.material,
            form = "machine",
            count = 1,
            manifest = out,
        ),
        MachineInfo(
            machine_type = ctx.attr.machine_type,
            tier = ctx.attr.tier,
            max_voltage_eu = max_v,
            power_kind = power_kind,
        ),
    ]

gt_machine = rule(
    implementation = _gt_machine_impl,
    attrs = dict({
        "machine_type": attr.string(mandatory = True),
        "tier": attr.string(mandatory = True),
        "material": attr.string(default = "bronze"),
        "components": attr.label_list(providers = [ItemInfo], default = []),
        "duration_ticks": attr.int(default = 0),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

# ---------------------------------------------------------------------------
# gt_boiler (fuel + water -> steam FluidInfo + STEAM PowerInfo)
# ---------------------------------------------------------------------------

def _gt_boiler_impl(ctx):
    water_info = ctx.attr.water[FluidInfo]
    if water_info.fluid != "water":
        fail("Boiler '{}' requires 'water' fluid, got '{}'.".format(ctx.label.name, water_info.fluid))

    input_files = [ctx.attr.fuel[ItemInfo].manifest]
    for dep in ctx.attr.components:
        input_files.append(dep[ItemInfo].manifest)
    fluid_files = [water_info.manifest]
    timing = _timing_fields(ctx)

    out = ctx.actions.declare_file(ctx.label.name + ".steam.json")
    spec = {
        "action": "boiler",
        "target": str(ctx.label),
        "tier": "STEAM",
        "fluid": "steam",
        "amount_mb": ctx.attr.steam_mb,
        "temperature_k": 373,
        "steam_mb_per_t": ctx.attr.steam_mb_per_t,
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "input_manifests": [f.path for f in input_files],
        "fluid_manifests": [f.path for f in fluid_files],
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = input_files + fluid_files,
        outputs = [out],
        mnemonic = "GTBoiler",
        progress_message = "Boiling water into steam (%d mB/t, %dt) in %s" % (
            ctx.attr.steam_mb_per_t,
            ctx.attr.duration_ticks,
            ctx.label.name,
        ),
    )
    return [
        DefaultInfo(files = depset([out])),
        FluidInfo(
            fluid = "steam",
            amount_mb = ctx.attr.steam_mb,
            temperature_k = 373,
            manifest = out,
        ),
        PowerInfo(
            tier = "STEAM",
            voltage_eu = 0,
            amps = 0,
            steam_mb_per_t = ctx.attr.steam_mb_per_t,
            source = str(ctx.label),
            manifest = out,
        ),
    ]

gt_boiler = rule(
    implementation = _gt_boiler_impl,
    attrs = dict({
        "fuel": attr.label(providers = [ItemInfo], mandatory = True),
        "water": attr.label(providers = [FluidInfo], mandatory = True),
        "components": attr.label_list(providers = [ItemInfo], default = []),
        "steam_mb": attr.int(default = 16000),
        "steam_mb_per_t": attr.int(default = 120),
        "duration_ticks": attr.int(default = 20),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

# ---------------------------------------------------------------------------
# gt_steam_turbine (steam FluidInfo -> LV PowerInfo)
# ---------------------------------------------------------------------------

def _gt_steam_turbine_impl(ctx):
    validate_tier(ctx.attr.tier)
    if ctx.attr.tier == "STEAM":
        fail("Steam turbine must output an electric tier (e.g. LV), not STEAM.")
    steam_info = ctx.attr.steam[FluidInfo]
    if steam_info.fluid != "steam":
        fail("Steam turbine '{}' requires 'steam' fluid, got '{}'.".format(ctx.label.name, steam_info.fluid))

    voltage = TIER_VOLTAGE[ctx.attr.tier]
    input_files = [dep[ItemInfo].manifest for dep in ctx.attr.components]
    fluid_files = [steam_info.manifest]
    timing = _timing_fields(ctx)

    out = ctx.actions.declare_file(ctx.label.name + ".power.json")
    spec = {
        "action": "steam_turbine",
        "target": str(ctx.label),
        "tier": ctx.attr.tier,
        "voltage_eu": voltage,
        "amps": ctx.attr.amps,
        "steam_mb_per_t": ctx.attr.steam_mb_per_t,
        "source": str(ctx.label),
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "input_manifests": [f.path for f in input_files],
        "fluid_manifests": [f.path for f in fluid_files],
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = input_files + fluid_files,
        outputs = [out],
        mnemonic = "GTSteamTurbine",
        progress_message = "Generating %s power (%d EU/t) in %s" % (ctx.attr.tier, voltage, ctx.label.name),
    )
    return [
        DefaultInfo(files = depset([out])),
        PowerInfo(
            tier = ctx.attr.tier,
            voltage_eu = voltage,
            amps = ctx.attr.amps,
            steam_mb_per_t = ctx.attr.steam_mb_per_t,
            source = str(ctx.label),
            manifest = out,
        ),
    ]

gt_steam_turbine = rule(
    implementation = _gt_steam_turbine_impl,
    attrs = dict({
        "steam": attr.label(providers = [FluidInfo], mandatory = True),
        "components": attr.label_list(providers = [ItemInfo], default = []),
        "tier": attr.string(default = "LV"),
        "amps": attr.int(default = 1),
        "steam_mb_per_t": attr.int(default = 64),
        "duration_ticks": attr.int(default = 10),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

# ---------------------------------------------------------------------------
# gt_fluid_extractor (item -> FluidInfo using machine + power)
# ---------------------------------------------------------------------------

def _gt_fluid_extractor_impl(ctx):
    machine_info = ctx.attr.machine[MachineInfo]
    energy = validate_machine_and_power(
        machine_info = machine_info,
        power_target = ctx.attr.power,
        required_machine_type = "fluid_extractor",
        min_tier = ctx.attr.min_tier,
        eut = ctx.attr.eut,
        steam_mb_per_t = ctx.attr.steam_mb_per_t,
        power_info_provider = PowerInfo,
        fluid_info_provider = FluidInfo,
    )

    (
        input_files,
        input_consumed_counts,
        leftover_specs,
        leftover_infos,
        leftover_output_groups,
        extra_outputs,
    ) = _validate_inputs_and_leftovers(ctx, ctx.attr.inputs, ctx.attr.export_leftovers)

    action_inputs = list(input_files)
    power_manifest_path = None
    if energy["power_manifest"] != None:
        action_inputs.append(energy["power_manifest"])
        power_manifest_path = energy["power_manifest"].path

    out = ctx.actions.declare_file(ctx.label.name + ".fluid.json")
    fluid_name = ctx.attr.fluid or ctx.label.name
    timing = _timing_fields(ctx)

    spec = {
        "action": "fluid_extractor",
        "target": str(ctx.label),
        "fluid": fluid_name,
        "amount_mb": ctx.attr.amount_mb,
        "temperature_k": ctx.attr.temperature_k,
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "machine": {
            "machine_type": machine_info.machine_type,
            "tier": machine_info.tier,
            "max_voltage_eu": machine_info.max_voltage_eu,
            "power_kind": machine_info.power_kind,
        },
        "energy": {
            "power_kind": energy["power_kind"],
            "tier": energy["tier"],
            "eut": energy["eut"],
            "steam_mb_per_t": energy["steam_mb_per_t"],
            "power_source": energy["power_source"],
        },
        "input_manifests": [f.path for f in input_files],
        "input_consumed_counts": input_consumed_counts,
        "leftovers": leftover_specs,
        "power_manifest": power_manifest_path,
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = action_inputs,
        outputs = [out] + extra_outputs,
        mnemonic = "GTFluidExtractor",
        progress_message = "Extracting fluid %s (%d mB, %dt)" % (
            fluid_name,
            ctx.attr.amount_mb,
            ctx.attr.duration_ticks,
        ),
    )

    providers = [
        DefaultInfo(files = depset([out])),
        FluidInfo(
            fluid = fluid_name,
            amount_mb = ctx.attr.amount_mb,
            temperature_k = ctx.attr.temperature_k,
            manifest = out,
        ),
    ]
    if leftover_infos:
        providers.append(LeftoversInfo(leftovers = leftover_infos))
        providers.append(OutputGroupInfo(**leftover_output_groups))
    return providers

gt_fluid_extractor = rule(
    implementation = _gt_fluid_extractor_impl,
    attrs = dict({
        "inputs": attr.label_keyed_string_dict(providers = [ItemInfo], mandatory = True),
        "export_leftovers": attr.bool(default = False),
        "machine": attr.label(providers = [MachineInfo], mandatory = True),
        "power": attr.label(mandatory = True),
        "fluid": attr.string(default = ""),
        "amount_mb": attr.int(default = 144),
        "temperature_k": attr.int(default = 400),
        "min_tier": attr.string(default = "LV"),
        "eut": attr.int(default = 16),
        "steam_mb_per_t": attr.int(default = 0),
        "duration_ticks": attr.int(default = 40),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

# ---------------------------------------------------------------------------
# gt_craft (primitive crafting / furnace / bricked blast furnace)
# ---------------------------------------------------------------------------

def _gt_craft_impl(ctx):
    validate_form(ctx.attr.form)
    (
        input_files,
        input_consumed_counts,
        leftover_specs,
        leftover_infos,
        leftover_output_groups,
        extra_outputs,
    ) = _validate_inputs_and_leftovers(ctx, ctx.attr.inputs, ctx.attr.export_leftovers)
    fluid_files = [dep[FluidInfo].manifest for dep in ctx.attr.fluids]

    out = ctx.actions.declare_file(ctx.label.name + ".gt.json")
    item_name = ctx.attr.item or ctx.label.name
    timing = _timing_fields(ctx)

    spec = {
        "action": "recipe",
        "recipe_type": ctx.attr.recipe_type,
        "target": str(ctx.label),
        "item": item_name,
        "material": ctx.attr.material,
        "form": ctx.attr.form,
        "count": ctx.attr.count,
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "input_manifests": [f.path for f in input_files],
        "input_consumed_counts": input_consumed_counts,
        "fluid_manifests": [f.path for f in fluid_files],
        "leftovers": leftover_specs,
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = input_files + fluid_files,
        outputs = [out] + extra_outputs,
        mnemonic = "GTCraft",
        progress_message = "Crafting %s (%s, %dt)" % (
            item_name,
            ctx.attr.recipe_type,
            ctx.attr.duration_ticks,
        ),
    )

    providers = [
        DefaultInfo(files = depset([out])),
        ItemInfo(
            item = item_name,
            material = ctx.attr.material,
            form = ctx.attr.form,
            count = ctx.attr.count,
            manifest = out,
        ),
    ]
    if leftover_infos:
        providers.append(LeftoversInfo(leftovers = leftover_infos))
        providers.append(OutputGroupInfo(**leftover_output_groups))
    return providers

gt_craft = rule(
    implementation = _gt_craft_impl,
    attrs = dict({
        "inputs": attr.label_keyed_string_dict(providers = [ItemInfo], mandatory = True),
        "export_leftovers": attr.bool(default = False),
        "fluids": attr.label_list(providers = [FluidInfo], default = []),
        "item": attr.string(default = ""),
        "material": attr.string(mandatory = True),
        "form": attr.string(mandatory = True),
        "count": attr.int(default = 1),
        "recipe_type": attr.string(default = "crafting"),
        "duration_ticks": attr.int(default = 20),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

# ---------------------------------------------------------------------------
# gt_recipe (machine recipe with voltage validation, fluids, byproducts, leftovers)
# ---------------------------------------------------------------------------

def _parse_byproduct_spec(name, raw):
    """Parses 'item:material:form:count:chance_pct'."""
    parts = raw.split(":")
    if len(parts) != 5:
        fail("Byproduct '{}' must have format 'item:material:form:count:chance_pct', got '{}'.".format(name, raw))
    item, material, form, count_s, chance_s = parts
    validate_form(form)
    return {
        "name": name,
        "item": item,
        "material": material,
        "form": form,
        "count": int(count_s),
        "chance_pct": int(chance_s),
    }

def _gt_recipe_impl(ctx):
    validate_form(ctx.attr.form)
    machine_info = ctx.attr.machine[MachineInfo]
    energy = validate_machine_and_power(
        machine_info = machine_info,
        power_target = ctx.attr.power,
        required_machine_type = ctx.attr.required_machine_type,
        min_tier = ctx.attr.min_tier,
        eut = ctx.attr.eut,
        steam_mb_per_t = ctx.attr.steam_mb_per_t,
        power_info_provider = PowerInfo,
        fluid_info_provider = FluidInfo,
    )

    (
        input_files,
        input_consumed_counts,
        leftover_specs,
        leftover_infos,
        leftover_output_groups,
        extra_outputs,
    ) = _validate_inputs_and_leftovers(ctx, ctx.attr.inputs, ctx.attr.export_leftovers)

    fluid_files = [dep[FluidInfo].manifest for dep in ctx.attr.fluids]
    action_inputs = list(input_files) + list(fluid_files)
    power_manifest_path = None
    if energy["power_manifest"] != None:
        action_inputs.append(energy["power_manifest"])
        power_manifest_path = energy["power_manifest"].path

    out = ctx.actions.declare_file(ctx.label.name + ".gt.json")
    outputs = [out] + extra_outputs

    byproducts_spec = []
    byproduct_infos = {}
    output_groups = dict(leftover_output_groups)
    for bp_name, raw_spec in ctx.attr.byproducts.items():
        parsed = _parse_byproduct_spec(bp_name, raw_spec)
        bp_file = ctx.actions.declare_file("{}.byproduct.{}.gt.json".format(ctx.label.name, bp_name))
        outputs.append(bp_file)
        parsed["output"] = bp_file.path
        byproducts_spec.append(parsed)
        byproduct_infos[bp_name] = ItemInfo(
            item = parsed["item"],
            material = parsed["material"],
            form = parsed["form"],
            count = parsed["count"],
            manifest = bp_file,
        )
        output_groups[bp_name] = depset([bp_file])

    item_name = ctx.attr.item or ctx.label.name
    timing = _timing_fields(ctx)

    spec = {
        "action": "recipe",
        "recipe_type": ctx.attr.required_machine_type or machine_info.machine_type,
        "target": str(ctx.label),
        "item": item_name,
        "material": ctx.attr.material,
        "form": ctx.attr.form,
        "count": ctx.attr.count,
        "duration_ticks": ctx.attr.duration_ticks,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "machine": {
            "machine_type": machine_info.machine_type,
            "tier": machine_info.tier,
            "max_voltage_eu": machine_info.max_voltage_eu,
            "power_kind": machine_info.power_kind,
        },
        "energy": {
            "power_kind": energy["power_kind"],
            "tier": energy["tier"],
            "eut": energy["eut"],
            "steam_mb_per_t": energy["steam_mb_per_t"],
            "power_source": energy["power_source"],
        },
        "input_manifests": [f.path for f in input_files],
        "input_consumed_counts": input_consumed_counts,
        "fluid_manifests": [f.path for f in fluid_files],
        "power_manifest": power_manifest_path,
        "byproducts": byproducts_spec,
        "leftovers": leftover_specs,
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = action_inputs,
        outputs = outputs,
        mnemonic = "GTRecipe",
        progress_message = "Running %s (%s, %dt) -> %s" % (
            machine_info.machine_type,
            energy["tier"],
            ctx.attr.duration_ticks,
            item_name,
        ),
    )

    providers = [
        DefaultInfo(files = depset([out])),
        ItemInfo(
            item = item_name,
            material = ctx.attr.material,
            form = ctx.attr.form,
            count = ctx.attr.count,
            manifest = out,
        ),
    ]
    if byproduct_infos:
        providers.append(ByproductsInfo(byproducts = byproduct_infos))
    if leftover_infos:
        providers.append(LeftoversInfo(leftovers = leftover_infos))
    if output_groups:
        providers.append(OutputGroupInfo(**output_groups))
    return providers

gt_recipe = rule(
    implementation = _gt_recipe_impl,
    attrs = dict({
        "inputs": attr.label_keyed_string_dict(providers = [ItemInfo], mandatory = True),
        "export_leftovers": attr.bool(default = False),
        "fluids": attr.label_list(providers = [FluidInfo], default = []),
        "machine": attr.label(providers = [MachineInfo], mandatory = True),
        "power": attr.label(mandatory = True),
        "required_machine_type": attr.string(default = ""),
        "item": attr.string(default = ""),
        "material": attr.string(mandatory = True),
        "form": attr.string(mandatory = True),
        "count": attr.int(default = 1),
        "min_tier": attr.string(default = "STEAM"),
        "eut": attr.int(default = 0),
        "steam_mb_per_t": attr.int(default = 0),
        "duration_ticks": attr.int(default = 100),
        "byproducts": attr.string_dict(default = {}),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)

def gt_macerator(name, **kwargs):
    """Convenience wrapper around gt_recipe for macerator recipes with byproducts."""
    kwargs["required_machine_type"] = "macerator"
    gt_recipe(name = name, **kwargs)

# ---------------------------------------------------------------------------
# gt_byproduct (extracts a named byproduct as a first-class ItemInfo target)
# ---------------------------------------------------------------------------

def _gt_byproduct_impl(ctx):
    bp_map = ctx.attr.src[ByproductsInfo].byproducts
    bp_name = ctx.attr.byproduct
    if bp_name not in bp_map:
        fail("Byproduct '{}' not found on target '{}'. Available byproducts: {}".format(
            bp_name,
            ctx.attr.src.label,
            ", ".join(sorted(bp_map.keys())),
        ))
    info = bp_map[bp_name]
    return [
        DefaultInfo(files = depset([info.manifest])),
        info,
    ]

gt_byproduct = rule(
    implementation = _gt_byproduct_impl,
    attrs = {
        "src": attr.label(providers = [ByproductsInfo], mandatory = True),
        "byproduct": attr.string(mandatory = True),
    },
)

# ---------------------------------------------------------------------------
# gt_leftover (extracts a named leftover as a first-class ItemInfo target)
# ---------------------------------------------------------------------------

def _gt_leftover_impl(ctx):
    lo_map = ctx.attr.src[LeftoversInfo].leftovers
    item_name = ctx.attr.item
    if item_name not in lo_map:
        fail("Leftover '{}' not found on target '{}'. Available leftovers: {}".format(
            item_name,
            ctx.attr.src.label,
            ", ".join(sorted(lo_map.keys())),
        ))
    info = lo_map[item_name]
    return [
        DefaultInfo(files = depset([info.manifest])),
        info,
    ]

gt_leftover = rule(
    implementation = _gt_leftover_impl,
    attrs = {
        "src": attr.label(providers = [LeftoversInfo], mandatory = True),
        "item": attr.string(mandatory = True),
    },
)

# ---------------------------------------------------------------------------
# gt_trash_can (explicitly voids/disposes of a named leftover)
# ---------------------------------------------------------------------------

def _gt_trash_can_impl(ctx):
    lo_map = ctx.attr.src[LeftoversInfo].leftovers
    item_name = ctx.attr.item
    if item_name not in lo_map:
        fail("Leftover '{}' not found on target '{}'. Available leftovers: {}".format(
            item_name,
            ctx.attr.src.label,
            ", ".join(sorted(lo_map.keys())),
        ))
    info = lo_map[item_name]
    out = ctx.actions.declare_file(ctx.label.name + ".disposal.json")
    timing = _timing_fields(ctx)
    spec = {
        "action": "trash_can",
        "target": str(ctx.label),
        "item": info.item,
        "count": info.count,
        "duration_ticks": 1,
        "realtime": timing["realtime"],
        "tps": timing["tps"],
        "input_manifests": [info.manifest.path],
        "input_consumed_counts": [info.count],
        "output": out.path,
    }
    _run_processor(
        ctx,
        spec = spec,
        inputs = [info.manifest],
        outputs = [out],
        mnemonic = "GTTrashCan",
        progress_message = "Disposing of leftover %dx %s" % (info.count, info.item),
    )
    return [
        DefaultInfo(files = depset([out])),
    ]

gt_trash_can = rule(
    implementation = _gt_trash_can_impl,
    attrs = dict({
        "src": attr.label(providers = [LeftoversInfo], mandatory = True),
        "item": attr.string(mandatory = True),
        "_processor": _PROCESSOR_ATTR,
    }, **_TIMING_ATTRS),
)
