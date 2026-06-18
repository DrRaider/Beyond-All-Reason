---@class UnitScriptTable
---@field CallAsUnit fun(unitID: integer, fn: function, ...: any): any
---@field WaitForMove fun(pieceNum: integer, axis: integer)
---@field WaitForTurn fun(pieceNum: integer, axis: integer)
---@field WaitForScale fun(pieceNum: integer)
---@field GetUnitCOBValue fun(unitID: integer, cobVal: integer, ...: any): integer
---@field SetUnitCOBValue fun(unitID: integer, cobVal: integer, param: integer|boolean): nil
---@field Sleep fun(ms: number)
---@field StartThread fun(fn: function, ...: any)
---@field SetSignalMask fun(mask: integer)
---@field Signal fun(mask: integer)
---@field Hide fun(pieceNum: integer)
---@field Show fun(pieceNum: integer)
---@field GetScriptEnv fun(unitID: integer): table
---@field GetLongestReloadTime fun(unitID: integer): number

-- Engine types (temporary -- will move to recoil-lua-library when eco branch merges)
---@class ResourceData
---@field resourceType ResourceName
---@field current number Engine-owned snapshot; read-only to Lua
---@field storage number Engine-owned snapshot; read-only to Lua
---@field pull number Engine-owned snapshot; read-only to Lua
---@field income number Engine-owned snapshot; read-only to Lua
---@field expense number Engine-owned snapshot; read-only to Lua
---@field shareSlider number Engine stores, Lua interprets
---@field sent number
---@field received number
---@field excess number In ProcessEconomy input: accumulated overflow pool to redistribute (engine zeroes it after the callin). In GetTeamResourceData: last tick's wasted amount

---@class TeamResourceData
---@field allyTeam number
---@field isDead boolean
---@field metal ResourceData
---@field energy ResourceData

---@class TeamData
---@field id number
---@field name string
---@field leader number
---@field isDead boolean
---@field isAI boolean
---@field side string
---@field allyTeam number

---@class PlayerData
---@field id number
---@field name string
---@field active boolean
---@field spectator boolean
---@field pingTime number
---@field cpuUsage number
---@field country string
---@field rank number
---@field hasSkirmishAIsInTeam boolean
---@field playerOpts table
---@field desynced boolean

---@class UnitWrapper
---@field unitDefId string
---@field unitDef table?
---@field [string] any

--- BAR extends engine `ObjectRenderingTable` in `luarules/Utilities/unitrendering.lua`.
---@class ObjectRenderingTable
---@field ActivateMaterial fun(objectID: integer, lod: integer)
---@field DeactivateMaterial fun(objectID: integer, lod: integer)

---@class GameEconomyController
--- ProcessEconomy applies its results itself during the call (via Spring.SetTeamResource and
--- Spring.AddTeamResourceStats) and returns nothing; the engine does not read a return value.
---@field ProcessEconomy fun(frame: number, teams: table<number, TeamResourceData>)

---@class GameUnitTransferController
---@field AllowUnitTransfer fun(unitID: number, unitDefID: number, fromTeamID: number, toTeamID: number, capture: boolean): boolean
---@field TeamShare fun(srcTeamID: number, dstTeamID: number)

--- Solver output. The controller applies these itself: pools via Spring.SetTeamResource
--- (the solver also writes the clamped post-share total back into the snapshot's `current`),
--- sharing flows via Spring.AddTeamResourceStats.
---@class EconomyTeamResult
---@field teamId number
---@field resourceType ResourceName
---@field delta number Net change vs the snapshot (informational; conservation/tests)
---@field sent number
---@field received number
---@field excess number Wasted overflow this tick

