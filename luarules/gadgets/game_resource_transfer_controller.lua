local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	if Game.gameEconomy ~= true then
		Spring.Echo("ERROR: Resource Transfer Controller requires engine gameEconomy support; economy GG API unavailable")
	end
	return {
		name      = "Resource Transfer Controller",
		desc      = "Controls resource transfers via Water-Fill algorithm (ProcessEconomy path)",
		author    = "Antigravity",
		date      = "2024",
		license   = "GPL-v2",
		layer     = -200,
		enabled   = Game.gameEconomy == true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

-- GG API defined before module imports so it survives module failure

GG = GG or {}

local TeamResourceData = VFS.Include("common/luaUtilities/team_transfer/team_resource_data.lua")

function GG.GetTeamResourceData(teamID, resource)
	return TeamResourceData.Get(Spring, teamID, resource)
end

function GG.GetTeamResources(teamID, resource)
	return Spring.GetTeamResources(teamID, resource)
end

function GG.AddTeamResource(teamID, resource, amount)
	local current = Spring.GetTeamResources(teamID, resource)
	return Spring.SetTeamResource(teamID, resource, current + amount)
end

local ModeEnums = VFS.Include("modes/sharing_mode_enums.lua")
local ResourceTypes = VFS.Include("gamedata/resource_types.lua")
local ContextFactoryModule = VFS.Include("common/luaUtilities/team_transfer/context_factory.lua")
local ResourceTransfer = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_synced.lua")
local Shared = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_shared.lua")
local Comms = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_comms.lua")
local TechBlockingShared = VFS.Include("common/luaUtilities/team_transfer/tech_blocking_shared.lua")
local LuaRulesMsg = VFS.Include("common/luaUtilities/lua_rules_msg.lua")
local ManualShareLedger = VFS.Include("common/luaUtilities/economy/manual_share_ledger.lua")

local WaterfillSolver = VFS.Include("common/luaUtilities/economy/economy_waterfill_solver.lua")

local tracyAvailable = tracy and tracy.ZoneBeginN and tracy.ZoneEnd

local modOptions = Spring.GetModOptions()

local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitTeam = Spring.GetUnitTeam
local spGetTeamResources = Spring.GetTeamResources
local spUseUnitResource = Spring.UseUnitResource
local spGetFeatureResources = Spring.GetFeatureResources
local spGetFeatureResurrect = Spring.GetFeatureResurrect
local spAreTeamsAllied = Spring.AreTeamsAllied

local springRepo = Spring
local contextFactory = ContextFactoryModule.create(springRepo)
local lastPolicyUpdate = 0
local POLICY_UPDATE_RATE = 30 -- Update every SlowUpdate (1 second at 30fps)


---@param teamID number Sender team ID
---@param targetTeamID number Receiver team ID  
---@param resource string|ResourceName Resource type
---@param amount number Desired amount to transfer
---@return ResourceTransferResult
function GG.ShareTeamResource(teamID, targetTeamID, resource, amount)
	local policyResult = Shared.GetCachedPolicyResult(teamID, targetTeamID, resource, springRepo)
	local ctx = contextFactory.resourceTransfer(teamID, targetTeamID, resource, amount, policyResult)
	local transferResult = ResourceTransfer.ResourceTransfer(ctx)
	
	if transferResult.success then
		ManualShareLedger.Record(teamID, targetTeamID, transferResult.policyResult.resourceType,
			transferResult.sent, transferResult.received)
		Comms.SendTransferChatMessages(transferResult, transferResult.policyResult)
	end
	
	return transferResult
end

---@param teamID number
---@param resource string|ResourceName
---@param level number
function GG.SetTeamShareLevel(teamID, resource, level)
	Spring.SetTeamShareLevel(teamID, resource, level)
	lastPolicyUpdate = 0
end

---@param teamID number
---@param resource string|ResourceName
---@return number?
function GG.GetTeamShareLevel(teamID, resource)
	local _, _, _, _, _, share = Spring.GetTeamResources(teamID, resource)
	return share
end

local function InitializeNewTeam(teamId)
	-- Factors are per-team and independent, so a new/changed team only needs its own
	-- record rewritten; GetCachedPolicyResult pairs it against every other team on read.
	contextFactory.clearResourceCache()
	local ctx = contextFactory.policy(teamId, teamId)
	ResourceTransfer.CacheTeamFactor(Spring, teamId, ResourceTypes.METAL, ctx)
	ResourceTransfer.CacheTeamFactor(Spring, teamId, ResourceTypes.ENERGY, ctx)
end

function gadget:PlayerAdded(playerID)
	local _, _, _, teamID = Spring.GetPlayerInfo(playerID, false)
	if teamID then
		InitializeNewTeam(teamID)
	end
end

local pendingPolicyUpdate = false
local pendingPolicyFrame = 0

---@param frame number
---@param teams table<number, TeamResourceData>
local function ProcessEconomy(frame, teams)
	if tracyAvailable then tracy.ZoneBeginN("PE_Lua") end

	local results = ManualShareLedger.FoldInto(WaterfillSolver.SolveToResults(springRepo, teams))

	-- The call-in is fire-and-forget; the solver already wrote each team's clamped post-share
	-- total into the snapshot. AddTeamResourceStats keeps sharing off the produced/used counters.
	for i = 1, #results do
		local r = results[i]
		local team = teams[r.teamId]
		local resData = team and team[r.resourceType]
		if resData then
			springRepo.SetTeamResource(r.teamId, r.resourceType, resData.current)
			springRepo.AddTeamResourceStats(r.teamId, r.resourceType, r)
		end
	end

	pendingPolicyUpdate = true
	pendingPolicyFrame = frame

	if tracyAvailable then tracy.ZoneEnd() end
end

local function DeferredPolicyUpdate()
	if not pendingPolicyUpdate then return end
	pendingPolicyUpdate = false
	
	if tracyAvailable then tracy.ZoneBeginN("PE_PolicyCache_Deferred") end
	lastPolicyUpdate = ResourceTransfer.UpdatePolicyCache(
		Spring, pendingPolicyFrame, lastPolicyUpdate, POLICY_UPDATE_RATE, contextFactory
	)
	if tracyAvailable then tracy.ZoneEnd() end
end

function gadget:RecvLuaMsg(msg, playerID)
	local params = LuaRulesMsg.ParseResourceShare(msg)
	if params then
		GG.ShareTeamResource(params.senderTeamID, params.targetTeamID, params.resourceType, params.amount)
		return true
	end
	return false
end

function gadget:Initialize()
	local teamList = Spring.GetTeamList()
	for _, senderTeamId in ipairs(teamList) do
		InitializeNewTeam(senderTeamId)
	end
	lastPolicyUpdate = Spring.GetGameFrame()
	
	---@type GameEconomyController
	local controller = { ProcessEconomy = ProcessEconomy }
	Spring.SetEconomyController(controller)
end

function gadget:GameFrame(frame)
	DeferredPolicyUpdate()
	-- Baseline refresh so the policy cache tracks tech-level (tier tax / unit
	-- sharing) changes even when ProcessEconomy isn't driving updates. Rate-limited
	-- internally via lastPolicyUpdate, so it no-ops when DeferredPolicyUpdate just ran.
	lastPolicyUpdate = ResourceTransfer.UpdatePolicyCache(
		Spring, frame, lastPolicyUpdate, POLICY_UPDATE_RATE, contextFactory
	)
end

if TechBlockingShared.AnyTaxConfigured(modOptions) then

function gadget:AllowUnitBuildStep(builderID, builderTeam, unitID, unitDefID, part)
	if part <= 0 then -- reclaiming
		return true
	end

	local beingBuilt = spGetUnitIsBeingBuilt(unitID)
	if not beingBuilt then -- repair, not construction
		return true
	end

	local unitTeam = spGetUnitTeam(unitID)
	if not unitTeam or builderTeam == unitTeam then
		return true -- own unit, no tax
	end

	if not spAreTeamsAllied(builderTeam, unitTeam) then
		return true -- enemy, not taxable
	end

	local unitDef = UnitDefs[unitDefID]
	if not unitDef then
		return true
	end

	local taxRate = TechBlockingShared.GetTaxRate(builderTeam, modOptions)
	if taxRate <= 0 then
		return true -- no tax at this team's tech level
	end

	local metalCost = unitDef.metalCost
	local energyCost = unitDef.energyCost
	local metalTax = metalCost * part * taxRate
	local energyTax = energyCost * part * taxRate
	local currentMetal = spGetTeamResources(builderTeam, "metal")
	local currentEnergy = spGetTeamResources(builderTeam, "energy")

	if currentMetal < (metalTax + metalCost * part) or currentEnergy < (energyTax + energyCost * part) then
		return false -- can't afford tax
	end

	spUseUnitResource(builderID, "metal", metalTax)
	spUseUnitResource(builderID, "energy", energyTax)
	return true
end

function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, part)
	if part < 0 then -- reclaiming
		return true
	end

	local resurrectUnitName = spGetFeatureResurrect(featureID)
	if not resurrectUnitName or resurrectUnitName == "" then
		return true -- not a resurrectable wreck
	end

	-- Only tax during metal insertion phase (phase 1)
	local featureMetal, featureMaxMetal = spGetFeatureResources(featureID)
	if not featureMetal or featureMaxMetal <= 0 or featureMetal >= featureMaxMetal then
		return true -- phase 2 (actual resurrection), no metal cost
	end

	local taxRate = TechBlockingShared.GetTaxRate(builderTeam, modOptions)
	if taxRate <= 0 then
		return true -- no tax at this team's tech level
	end

	local metalTax = featureMaxMetal * part * taxRate
	local teamMetal = spGetTeamResources(builderTeam, "metal")

	if teamMetal < (metalTax + featureMaxMetal * part) then
		return false -- can't afford tax
	end

	spUseUnitResource(builderID, "metal", metalTax)
	return true
end

end -- if AnyTaxConfigured
