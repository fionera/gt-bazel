# GregTech in Bazel

A zero-dependency Bzlmod Bazel repository modeling **GregTech progression from the Steam Age to the LV Electronic Circuit** using Starlark rules, providers, and hermetic Python actions.

## Quickstart

```bash
# Build the final LV Electronic Circuit milestone
bazel build //circuits:lv_electronic_circuit

# Run all end-to-end, byproduct, fluid, and negative voltage tests
bazel test //...

# Inspect the full progression dependency graph
bazel query --output=graph //circuits:lv_electronic_circuit

# Extract a specific macerator byproduct via OutputGroupInfo
bazel build //steam:crushed_copper --output_groups=gold_dust
```

## Architecture & Mechanics

- **Providers (`//gregtech:providers.bzl`)**:
  - `ItemInfo`: `item`, `material`, `form` (`ore`, `crushed`, `dust`, `ingot`, `plate`, `wire`, `cable`, `component`, `circuit`, `hull`, `machine`), `count`, `manifest`.
  - `FluidInfo`: `fluid`, `amount_mb`, `temperature_k`, `manifest`.
  - `PowerInfo`: `tier` (`STEAM`, `ULV`, `LV`, `MV`, `HV`), `voltage_eu` (`0`, `8`, `32`, `128`, `512`), `amps`, `steam_mb_per_t`, `source`, `manifest`.
  - `MachineInfo`: `machine_type`, `tier`, `max_voltage_eu`, `power_kind` (`"steam"` or `"eu"`).
- **Voltage Tiers & Explosions (`//gregtech:tiers.bzl`)**:
  - Every machine recipe validates power kind (`steam` vs `eu`), minimum recipe voltage tier (under-voltage fails), and machine max voltage (overvoltage fails at analysis time with `BOOM! Overvoltage explosion`).
- **Byproducts (`OutputGroupInfo` + `gt_byproduct`)**:
  - Macerators emit their primary output in `DefaultInfo` + `ItemInfo` and secondary byproducts in `OutputGroupInfo` (buildable with `--output_groups=<name>`) and `ByproductsInfo` (consumable downstream via `gt_byproduct`).
- **Fluids**:
  - `//raw:water` -> `//steam:small_coal_boiler` (`steam` `FluidInfo`) -> `//lv:steam_turbine_lv` (`LV` 32 EU/t `PowerInfo`).
  - `//raw:sticky_resin` -> `//lv:molten_rubber` (`molten_rubber` `FluidInfo`) -> `//lv:insulated_copper_cable`.
- **Hermetic Actions (`//gregtech/tools:process.py`)**:
  - Every rule executes a real Bazel action that validates input manifests and writes deterministic JSON manifests with energy/steam usage, byproducts, and transitive provenance.

## Progression Graph

1. **`//raw/...`**: Raw ores and resources (`iron_ore`, `copper_ore`, `tin_ore`, `redstone_ore`, `coal`, `sticky_resin`, `wood_planks`, `sand`, `water`).
2. **`//steam/...`**: Bronze Age setup (`bronze_ingot`, `bronze_plate`, `small_coal_boiler`, `steam_macerator`, `steam_forge_hammer`, `steam_alloy_smelter`, `steam_extractor`), ore maceration with byproducts (`crushed_copper` + `gold_dust`/`cobalt_dust`, `redstone_dust` + `cinnabar_dust`), `red_alloy_ingot`, `glass_tube`, `vacuum_tube`, `resistor`, `coated_circuit_board`.
3. **`//lv/...`**: Steel & `lv_machine_hull`, `steam_turbine_lv` (32 EU/t), LV machines (`lv_wiremill`, `lv_assembler`, `lv_fluid_extractor`), `copper_wire`, `red_alloy_wire`, `molten_rubber`, `insulated_copper_cable`.
4. **`//circuits:lv_electronic_circuit`**: Assembles the LV Electronic Circuit in `//lv:lv_assembler` powered by `//lv:steam_turbine_lv`.

## Real-Time Execution & Strict Item Accounting

- **Real-time tick waiting**: By default (`--//gregtech:realtime=true`, `--//gregtech:tps=20`), every GregTech action sleeps for `duration_ticks / tps` seconds (e.g., 200 ticks = 10.0s). Pass `--//gregtech:realtime=false` for instant dry-runs/CI.
- **Exact item consumption & leftovers**:
  - Recipes declare exact consumed counts via `inputs = {":target": "<count>"}`.
  - Supplying fewer items than required fails analysis (`Insufficient input`).
  - Leaving excess items unhandled fails analysis (`Unhandled leftover`).
  - To handle leftovers, set `export_leftovers = True` on the recipe and either reuse the leftover downstream with `gt_leftover` or explicitly dispose of it with `gt_trash_can`.
