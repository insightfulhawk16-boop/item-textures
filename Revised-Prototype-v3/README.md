# Revised Prototype v3

## Upgrade from v2

1. Let active jobs finish or cancel them and let returns settle. Back up the controller, including its JSON files, recipe chunks and any recipe disks.
2. Replace **only the controller's `startup.lua`** with the file in `controller/` and reboot that computer. Keep your existing data in place. The controller still runs as one Lua file.
3. Open the existing Config tab. `machinePollInterval` is the time in seconds between machine observations. It defaults to `1` on both new and existing networks. The minimum setting is `0.05`. Actual timing depends on server ticks and peripheral latency.

The terminal, scanner, turtle, commands and installer are unchanged from the uploaded v2 archive. Use the command set you already have. The tests run on a desktop and do not need to be installed. Existing patterns retain their IDs, input ratios, protected slots, co-products and selectors. Re-teach a pattern if the old scan recorded the wrong quantities or slots. To go back, finish or cancel work and restore the previous controller file and its matching backup.

## Machine behavior

- The planner groups equivalent processing patterns so separately taught, compatible machines can share an order. Exact selectors remain specific. A type selector can match multiple wired devices. The controller rotates the first choice and polls independent providers concurrently.
- The controller fits whole recipe multiples into live inventory space. It prefers compatible partial stacks and learned routing, respects item and slot limits, and excludes protected cells and dedicated output slots. Four **input** slots of 64 fit 21 batches of a 3, 2, 5 pattern. The third ingredient occupies 64 and 41. Three such input slots fit 12 batches.
- Every transfer returns a count. If a machine accepts only part of an offer, the controller keeps the remaining balance and retries that portion before authorizing a larger offer. A downstream machine may begin after a complete set of intermediate ingredients has arrived. Shared orders receive separate credit, oldest supplied order first.
- Machine output collection is limited to increases above the observed baseline, the encoded products, and the number of complete input sets delivered. The controller leaves unrelated contents alone. It can collect partial results and refill in the same cycle.
- A missing result or lack of room can keep a processing job waiting indefinitely. Cancel it from Tasks. The old machine, idle and order timeouts do not expire a waiting provider. Explicit request deadlines, peripheral timeouts, worker timeouts, client leases and crafting-grid checks still apply. A waiting job keeps its reservations and uses an active queue.
- Confirmed, accessible inputs are returned to their original slots or tanks on failure or cancellation. The controller cannot undo consumption. Blocked extraction or uncertain writes may still require inspection and quarantine. Check the affected machine, buffer, storage and `latest.log` before clearing recovery state. Do not restart a controller with work in flight to cancel a job.

## Teaching

Use the middle 3×3 of the shared TBOX as before. Put in one sample and wait for the items to leave the box before preparing another sample. Each selector list describes interchangeable providers for that one demonstration. Separate scan commands can wait for results on different machines concurrently. The TBOX transfers are serialized. Teaching still uses the existing separate training mode. Finish or cancel production before teaching, then confirm or discard the scans before starting production again.

For a mixer, copy its actual wired name from Network. For example, if your device is named `modern_industrialization:steel_mixer_7`, the type command is `scan {modern_industrialization:steel_mixer}`. The command set from `install-commands.lua` also supports `scan {modern_industrialization:steel_mixer} {[minecraft:water]=1000}`. The loose v2 commands have their original, simpler syntax. You can also supply fluid amounts through the scanner UI.

The scanner records baseline items and fluids, pushes the sample and waits for new output. It confirms a stable result on a second observation, refunds unused inputs, and merges compatible products into spare TBOX stacks before using empty slots or storage. A measurable drop in an existing input fluid is counted in the learned ratio. Check the displayed quantities before saving. Existing tank contents stay in place apart from what the machine consumes. A fluid product needs an eligible network tank. If an automatic hybrid scan cannot read its optional tank, an item-only demonstration can still run. Use explicit fluid endpoints for a recipe requiring that tank.

## In-game checks

| Check | Expected result |
| --- | --- |
| Teach coal on two ovens using separate samples | Matching coke stacks together. The second result increases the stack by the new quantity. |
| Teach a mixer containing fluid or a previous result | Only new output and consumed amounts appear in the recipe. Check any fluid input in mB. |
| Order 15 units of a one-for-one pattern with two identical idle machines | Both start. With enough room, one takes eight and the other seven. |
| Temporarily stop a machine, then cancel before it consumes the input | Accessible staged inputs go back to their original sources. |
| Test a known vanilla recipe with an empty shared buffer | All connected grids use one shared rising edge per round and the relay returns low. Check the relay selected by the controller and the physical wiring if no output appears. |

## What was verified

Run `lua tests/regression.lua` from the extracted project root on a desktop with Lua 5.3 or 5.4. The suite exercises the controller with simulated CC peripherals, network traffic, storage and time. It stubs recipe disk chunking. The 50 tests include 400 allocator cases checked against exhaustive search. No Minecraft instance, real server wiring, mod-specific slot filters or actual recipe disks were available for live verification.

CC:Tweaked does not provide an atomic multi-slot insert or a general simulated insert. A partial wave can therefore be visible to the machine. A tank with no readable capacity accepts one recipe offer per observation unless you provide a known capacity in the existing `cap` configuration in mB. Slot placement uses a direct calculation for uniform slots and bounded search for uneven or filtered slots. Very complex layouts can underfill. External pipes or players changing the same resources during observation can make counts ambiguous. Use dedicated input and output endpoints when possible.

## Implementation references

- AE2 [PatternProviderLogic](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/helpers/patternprovider/PatternProviderLogic.java) and [PatternProviderTarget](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/helpers/patternprovider/PatternProviderTarget.java) informed provider rotation, admission and outstanding transfers.
- AE2 [AEProcessingPattern](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/crafting/pattern/AEProcessingPattern.java), [CraftingTreeProcess](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/crafting/CraftingTreeProcess.java), [CraftingCpuHelper](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/crafting/execution/CraftingCpuHelper.java) and [CraftingCpuLogic](https://github.com/AppliedEnergistics/Applied-Energistics-2/blob/main/src/main/java/appeng/crafting/execution/CraftingCpuLogic.java) informed input grouping, expected outputs, dependencies and returning unused materials.
- The [Aegis README](https://github.com/egor-oleg/aegis-autocraft/blob/main/README.md) covers TBOX teaching, compatible machine pools, fluid hatches and extraction restrictions.
- The [CC inventory](https://tweaked.cc/generic_peripheral/inventory.html), [fluid storage](https://tweaked.cc/generic_peripheral/fluid_storage.html) and [redstone relay](https://tweaked.cc/peripheral/redstone_relay.html) APIs determine what the Lua controller can observe and move. Live capacity calculation, polling, sample comparison and relay verification are adaptations for this prototype.
