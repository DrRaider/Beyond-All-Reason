local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name    = 'Share Policy Forwarding',
		desc    = 'Forwards SharePolicyChanged events from synced (team_transfer controllers) to LuaUI widgets.',
		author  = 'Attean',
		date    = 'June 2026',
		license = 'GNU GPL, v2 or later',
		layer   = 0,
		enabled = true
	}
end

if gadgetHandler:IsSyncedCode() then
	return false
end

local function sharePolicyChanged(_, teamId, domain)
	if Script.LuaUI("SharePolicyChanged") then
		Script.LuaUI.SharePolicyChanged(tonumber(teamId), domain)
	end
end

function gadget:Initialize()
	gadgetHandler:AddSyncAction("SharePolicyChanged", sharePolicyChanged)
end

function gadget:ShutDown()
	gadgetHandler:RemoveSyncAction("SharePolicyChanged")
end
