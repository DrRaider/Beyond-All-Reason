---
name: economy-boundary-contract
description: The Recoil<>BAR gameEconomy boundary - field ownership, delta results, determinism rules. Read before touching the waterfill solver, game_resource_transfer_controller, ProcessEconomy handling, or any Spring.*TeamResource* call in synced code.
---

# Economy boundary contract

Under `gameEconomy` the engine is the data plane, synced Lua is the control plane. The contract has exactly one write path from policy to state.

## Field ownership

| Field | Owner | Notes |
|---|---|---|
| `current` | **Engine, always** | Weapon fire checks and builder dispatch read+mutate it per-frame; Lua can never own it between ticks |
| `storage` | Engine | Unit storage contributions; scalar `Spring.SetTeamResource("ms"/"es")` for scripted overrides |
| `pull`, `income`, `expense` | Engine | Measured accumulators; snapshot-only inputs, read-only to Lua |
| `shareSlider` | Engine stores, Lua interprets | Player preference via NETMSG_SETSHARE |
| Policy, taxes, ledgers, cumulative-sent | **Lua** | Solver caches + team rules params |

## The one write path

`ProcessEconomy(frame, teams)` returns `{teamId, resourceType, delta, sent, received, excess}` entries. The engine applies `res = clamp(res + delta, 0, storage)`. Results are **deltas, never absolutes** — that is what lets ad-hoc mutations compose.

- Ad-hoc mutations (`GG.AddTeamResource`, quick-start deductions, refunds) stay **immediate** via the scalar Spring API. Never buffer resource state Lua-side: a deferred deduction is a double-spend exploit window.
- Stats are the one thing that may defer: manual shares record into `manual_share_ledger.lua` and fold into the next tick's `sent`/`received`.
- The controller must not call resource mutators during `ProcessEconomy` itself — the engine warns when a delta lands outside `[0, storage]`.

## Three meanings of "excess"

- ProcessEconomy **input** `excess`: accumulated overflow pool to redistribute (engine zeroes it after the callin).
- Result **output** `excess`: wasted this tick (over storage after flows); engine adds it to team stats and `resPrevExcess`.
- `GetTeamResourceData().excess`: last tick's wasted amount (`resPrevExcess`).

## Determinism

The solver runs in synced Lua and is part of sim state.

- No iteration whose order affects outcomes may use `pairs()` over cross-boundary tables; iterate arrays or sorted keys.
- Nothing per-client (wall clock, springsettings, log config) may influence synced control flow.

## Verification

`spec/common/luaUtilities/economy/bar_economy_waterfill_solver_spec.lua` carries the conservation cases (sum of deltas + wasted = injected excess; neutral retention; no phantom sends). Touch the solver or the result shape -> extend those first, then `just bar::units` from BAR-Devtools.
