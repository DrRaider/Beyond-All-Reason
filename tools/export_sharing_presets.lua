-- Export the sharing mode presets (modes/sharing/*.lua) to JSON so the SPADS
-- ModeCommand plugin can expand a bare `!mode <category> <key>` into the mode's
-- full option set. Each mode is emitted as the complete sharing namespace: the
-- modoptions.lua defaults overlaid with the mode's values, so applying a mode
-- also resets whatever a previous mode changed. Single source of truth = the Lua
-- presets + modoptions defaults; regenerate after editing either:
--   lua-5.1 tools/export_sharing_presets.lua > sharing_presets.json
--
-- Run from the game root (where modes/ and modoptions.lua live).

VFS = VFS or { Include = function(p) return assert(loadfile(p))() end }

local MODES = { "enabled", "disabled", "easy_tax", "customize", "tech_core" }
local SELECTOR = "sharing_mode" -- the <category>_mode selector; plugin sets it separately

local function jsonEscape(s)
	return (tostring(s):gsub('[%z\1-\31\\"]', function(c)
		local m = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
		return m[c] or string.format('\\u%04x', c:byte())
	end))
end

local function toModOptionValue(v)
	if type(v) == "boolean" then return v and "1" or "0" end
	return tostring(v)
end

-- Reset base: every sharing modoption (minus the selector) at its default.
local defaults = {}
for _, o in ipairs(VFS.Include("modoptions.lua")) do
	if o.section == "sharing" and o.key and o.key ~= SELECTOR
		and o.type ~= "subheader" and o.type ~= "separator" and o.def ~= nil then
		defaults[o.key] = toModOptionValue(o.def)
	end
end

local byCategory = {}
for _, modeFile in ipairs(MODES) do
	local preset = VFS.Include("modes/sharing/" .. modeFile .. ".lua")
	local category = preset.category or "sharing"
	local modeKey = preset.key or modeFile
	byCategory[category] = byCategory[category] or {}

	local effective = {}
	for k, v in pairs(defaults) do effective[k] = v end
	for k, rule in pairs(preset.modOptions or {}) do
		if k ~= SELECTOR and rule.value ~= nil then effective[k] = toModOptionValue(rule.value) end
	end

	local keys = {}
	for k in pairs(effective) do keys[#keys + 1] = k end
	table.sort(keys)

	local kvs = {}
	for _, k in ipairs(keys) do
		kvs[#kvs + 1] = string.format('      "%s": "%s"', jsonEscape(k), jsonEscape(effective[k]))
	end
	byCategory[category][modeKey] = table.concat(kvs, ",\n")
end

local catChunks = {}
local catNames = {}
for c in pairs(byCategory) do catNames[#catNames + 1] = c end
table.sort(catNames)
for _, c in ipairs(catNames) do
	local modeNames = {}
	for m in pairs(byCategory[c]) do modeNames[#modeNames + 1] = m end
	table.sort(modeNames)
	local modeChunks = {}
	for _, m in ipairs(modeNames) do
		modeChunks[#modeChunks + 1] = string.format('    "%s": {\n%s\n    }', jsonEscape(m), byCategory[c][m])
	end
	catChunks[#catChunks + 1] = string.format('  "%s": {\n%s\n  }', jsonEscape(c), table.concat(modeChunks, ",\n"))
end

io.write("{\n" .. table.concat(catChunks, ",\n") .. "\n}\n")
