local TransferEnums = VFS.Include("common/luaUtilities/team_transfer/transfer_enums.lua")
local PolicyShared = VFS.Include("common/luaUtilities/team_transfer/team_transfer_serialization_helpers.lua")
local Comms = VFS.Include("common/luaUtilities/team_transfer/resource_transfer_comms.lua")

local Shared = Comms

local FieldTypes = PolicyShared.FieldTypes

Shared.ResourcePolicyFields = {
  resourceType = FieldTypes.string,
  canShare = FieldTypes.boolean,
  amountSendable = FieldTypes.number,
  amountReceivable = FieldTypes.number,
  taxedPortion = FieldTypes.number,
  taxRate = FieldTypes.number,
}

---Generate base key for policy caching
---@param receiverId number
---@param resourceType ResourceName
---@return string
function Shared.MakeBaseKey(receiverId, resourceType)
  local transferCategory = resourceType == TransferEnums.ResourceType.METAL and TransferEnums.TransferCategory.MetalTransfer or
  TransferEnums.TransferCategory.EnergyTransfer
  return PolicyShared.MakeBaseKey(receiverId, transferCategory)
end

---Serialize ResourcePolicyResult to string for efficient storage
---@param policyResult table
---@return string
function Shared.SerializeResourcePolicyResult(policyResult)
  return PolicyShared.Serialize(Shared.ResourcePolicyFields, policyResult)
end

---Deserialize ResourcePolicyResult from string
---@param serialized string
---@param senderTeamId number
---@param receiverTeamId number
---@return ResourcePolicyResult
function Shared.DeserializePolicyResult(serialized, senderTeamId, receiverTeamId)
  return PolicyShared.Deserialize(Shared.ResourcePolicyFields, serialized, {
    senderTeamId = senderTeamId,
    receiverTeamId = receiverTeamId,
  })
end

---@param senderTeamId number
---@param receiverTeamId number
---@param resourceType ResourceName
---@param springApi SpringSynced?
---@return ResourcePolicyResult
function Shared.CreateDenyPolicy(senderTeamId, receiverTeamId, resourceType, springApi)
  ---@type ResourcePolicyResult
  local result = {
    senderTeamId = senderTeamId,
    receiverTeamId = receiverTeamId,
    canShare = false,
    amountSendable = 0,
    amountReceivable = 0,
    taxedPortion = 0,
    taxRate = 0,
    resourceType = resourceType,
  }
  return result
end

---@param policyResult ResourcePolicyResult
---@param desired number
---@return number received, number sent
function Shared.CalculateSenderTaxedAmount(policyResult, desired)
  if desired <= 0 then
    return 0, 0
  end
  local r = policyResult.taxRate
  if r >= 1.0 then
    -- 100% tax means the resource cannot be sent (infinite cost)
    return 0, 0
  end
  local sent = desired / (1 - r)
  return desired, sent
end

---@param senderId number
---@param receiverId number
---@param resourceType ResourceName
---@param springApi SpringSynced?
---@return ResourcePolicyResult
function Shared.GetCachedPolicyResult(senderId, receiverId, resourceType, springApi)
  local spring = springApi or Spring
  local baseKey = Shared.MakeBaseKey(receiverId, resourceType)
  local serialized = spring.GetTeamRulesParam(senderId, baseKey)
  if serialized == nil then
    return Shared.CreateDenyPolicy(senderId, receiverId, resourceType, springApi)
  end
  return Shared.DeserializePolicyResult(serialized, senderId, receiverId)
end

return Shared
