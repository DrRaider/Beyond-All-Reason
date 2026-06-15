local SharedConfig = VFS.Include("common/luaUtilities/economy/shared_config.lua")
local TransferEnums = VFS.Include("common/luaUtilities/team_transfer/transfer_enums.lua")
local Comms = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_comms.lua")
local Shared = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_shared.lua")
local WaterfillSolver = VFS.Include("common/luaUtilities/economy/economy_waterfill_solver.lua")

local ResourceType = TransferEnums.ResourceType

local Gadgets = {
  SendTransferChatMessages = Comms.SendTransferChatMessages,
}

local function isNonPlayerTeam(springRepo, teamId)
  if teamId == springRepo.GetGaiaTeamID() then
    return true
  end
  local _name, _active, _spec, isAiTeam = springRepo.GetTeamInfo(teamId, false)
  if isAiTeam then
    return true
  end
  local luaAI = springRepo.GetTeamLuaAI and springRepo.GetTeamLuaAI(teamId)
  return luaAI ~= nil
end

-- Encapsulate legacy AllowResourceTransfer gate rules
---@param ctx PolicyContext
---@param resourceType ResourceName
---@return ResourcePolicyResult|nil
local function TryDenyPolicy(ctx, resourceType)
  if not SharedConfig.isResourceSharingEnabled(ctx.springRepo) then
    return Shared.CreateDenyPolicy(ctx.senderTeamId, ctx.receiverTeamId, resourceType, ctx.springRepo)
  end

  if ctx.isCheatingEnabled then
    return nil
  end

  if not ctx.areAlliedTeams and not isNonPlayerTeam(ctx.springRepo, ctx.senderTeamId) then
    return Shared.CreateDenyPolicy(ctx.senderTeamId, ctx.receiverTeamId, resourceType, ctx.springRepo)
  end

  local numActivePlayers = ctx.springRepo.GetTeamRulesParam(ctx.receiverTeamId, "numActivePlayers")
  if numActivePlayers ~= nil and tonumber(numActivePlayers) == 0 then
    return Shared.CreateDenyPolicy(ctx.senderTeamId, ctx.receiverTeamId, resourceType, ctx.springRepo)
  end
  return nil
end

--- Execute a resource transfer using received-unit desiredAmount capped by policy limits
---@param ctx ResourceTransferContext
---@return ResourceTransferResult
function Gadgets.ResourceTransfer(ctx)
  local policyResult = ctx.policyResult
  local desiredAmount = ctx.desiredAmount
  if (not policyResult or not policyResult.canShare) or (not desiredAmount or desiredAmount <= 0) then
    ---@type ResourceTransferResult
    return {
      success = false,
      sent = 0,
      received = 0,
      senderTeamId = ctx.senderTeamId,
      receiverTeamId = ctx.receiverTeamId,
      policyResult = policyResult,
    }
  end

  local received, sent = Shared.CalculateSenderTaxedAmount(policyResult, desiredAmount)

  local springRepo = ctx.springRepo
  local resourceType = policyResult.resourceType
  -- deduct via SetTeamResource; AddTeamResource clamps its amount to >= 0
  local senderCurrent = springRepo.GetTeamResources(ctx.senderTeamId, resourceType)
  springRepo.SetTeamResource(ctx.senderTeamId, resourceType, math.max(0, senderCurrent - sent))
  springRepo.AddTeamResource(ctx.receiverTeamId, resourceType, received)

  ---@type ResourceTransferResult
  local result = {
    success = true,
    sent = sent,
    received = received,
    senderTeamId = ctx.senderTeamId,
    receiverTeamId = ctx.receiverTeamId,
    policyResult = policyResult
  }

  return result
end

local policyResultPool = {}

---@param ctx PolicyContext
---@param resourceType ResourceName
---@return ResourcePolicyResult
function Gadgets.CalcResourcePolicy(ctx, resourceType)
  local rejected = TryDenyPolicy(ctx, resourceType)
  if rejected then return rejected end

  local baseTax = SharedConfig.getTaxConfig(ctx.springRepo)

  local taxRate = ctx.taxRate or baseTax
  if taxRate < 0 then taxRate = 0 end
  if taxRate > 1 then taxRate = 1 end

  local senderData, receiverData
  if resourceType == TransferEnums.ResourceType.METAL then
    senderData = ctx.sender.metal
    receiverData = ctx.receiver.metal
  else
    senderData = ctx.sender.energy
    receiverData = ctx.receiver.energy
  end

  local receiverCapacity = receiverData.storage - receiverData.current
  local senderBudget = math.max(0, senderData.current)

  local effectiveRate = (taxRate < 1) and taxRate or 1
  local taxedSendable = senderBudget * (1 - effectiveRate)
  local taxedPortion = math.min(taxedSendable, receiverCapacity)
  local amountSendable = taxedPortion

  local result = policyResultPool[resourceType]
  if not result then
    result = {}
    policyResultPool[resourceType] = result
  end

  result.senderTeamId = ctx.senderTeamId
  result.receiverTeamId = ctx.receiverTeamId
  result.canShare = receiverCapacity > 0 and amountSendable > 0
  result.amountSendable = amountSendable
  result.amountReceivable = receiverCapacity
  result.taxedPortion = taxedPortion
  result.taxRate = effectiveRate
  result.resourceType = resourceType
  result.techBlocking = ctx.ext and ctx.ext.techBlocking or nil

  return result
end

local allyGroupUpdateState = {
  allyGroups = {},       -- allyTeamId -> {teamId, teamId, ...}
  allyTeamIds = {},      -- ordered list of allyTeamIds
  nextGroupIndex = 1,
  initialized = false,
}

local function rebuildAllyGroups(springRepo)
  local state = allyGroupUpdateState
  state.allyGroups = {}
  state.allyTeamIds = {}
  
  local allTeams = springRepo.GetTeamList()
  for _, teamId in ipairs(allTeams) do
    local allyTeamId = springRepo.GetTeamAllyTeamID(teamId)
    if not state.allyGroups[allyTeamId] then
      state.allyGroups[allyTeamId] = {}
      state.allyTeamIds[#state.allyTeamIds + 1] = allyTeamId
    end
    local group = state.allyGroups[allyTeamId]
    group[#group + 1] = teamId
  end
  
  state.initialized = true
  state.nextGroupIndex = 1
end

---@param springRepo SpringSynced
---@param frame number
---@param lastUpdate number
---@param updateRate number
---@param contextFactory table
---@return number lastUpdate New last update frame
function Gadgets.UpdatePolicyCache(springRepo, frame, lastUpdate, updateRate, contextFactory)
  if frame < lastUpdate + updateRate then
    return lastUpdate
  end

  contextFactory.clearResourceCache()

  local state = allyGroupUpdateState
  if not state.initialized then
    rebuildAllyGroups(springRepo)
  end
  
  local numGroups = #state.allyTeamIds
  if numGroups == 0 then
    return frame
  end
  
  local groupsPerFrame = math.max(1, math.floor(numGroups / 2))
  local groupsProcessed = 0
  
  while groupsProcessed < groupsPerFrame do
    local allyTeamId = state.allyTeamIds[state.nextGroupIndex]
    local allyGroup = state.allyGroups[allyTeamId]
    
    for _, senderID in ipairs(allyGroup) do
      for _, receiverID in ipairs(allyGroup) do
        local ctx = contextFactory.policy(senderID, receiverID)
        
        local metalPolicy = Gadgets.CalcResourcePolicy(ctx, ResourceType.METAL)
        Gadgets.CachePolicyResult(springRepo, senderID, receiverID, ResourceType.METAL, metalPolicy)
        
        local energyPolicy = Gadgets.CalcResourcePolicy(ctx, ResourceType.ENERGY)
        Gadgets.CachePolicyResult(springRepo, senderID, receiverID, ResourceType.ENERGY, energyPolicy)
      end
      
      -- Cross-alliance: cache deny policies (cheap, no context building needed)
      for _, otherAllyTeamId in ipairs(state.allyTeamIds) do
        if otherAllyTeamId ~= allyTeamId then
          local enemyGroup = state.allyGroups[otherAllyTeamId]
          for _, receiverID in ipairs(enemyGroup) do
            local metalDeny = Shared.CreateDenyPolicy(senderID, receiverID, ResourceType.METAL, springRepo)
            Gadgets.CachePolicyResult(springRepo, senderID, receiverID, ResourceType.METAL, metalDeny)
            
            local energyDeny = Shared.CreateDenyPolicy(senderID, receiverID, ResourceType.ENERGY, springRepo)
            Gadgets.CachePolicyResult(springRepo, senderID, receiverID, ResourceType.ENERGY, energyDeny)
          end
        end
      end
    end
    
    state.nextGroupIndex = (state.nextGroupIndex % numGroups) + 1
    groupsProcessed = groupsProcessed + 1
  end
  
  return frame
end

function Gadgets.InvalidateAllyGroupCache()
  allyGroupUpdateState.initialized = false
end

---@param springRepo SpringSynced
---@param teamsList TeamResourceData[]
function Gadgets.WaterfillSolve(springRepo, teamsList)
  return WaterfillSolver.Solve(springRepo, teamsList)
end

---@param springRepo SpringSynced
---@param senderId number
---@param receiverId number
---@param resourceType ResourceName
---@param policyResult ResourcePolicyResult
function Gadgets.CachePolicyResult(springRepo, senderId, receiverId, resourceType, policyResult)
  local baseKey = Shared.MakeBaseKey(receiverId, resourceType)
  local serialized = Shared.SerializeResourcePolicyResult(policyResult)
  springRepo.SetTeamRulesParam(senderId, baseKey, serialized)
end

return Gadgets
