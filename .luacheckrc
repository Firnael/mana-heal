-- luacheck: WoW runs Lua 5.1 and hands addons its API as globals, so every one the addon reads is
-- listed below; a name that isn't (a typo, an API that doesn't exist) is reported. Add a global
-- here when the code starts using a new one.
std = "lua51"
max_line_length = false

-- Globals the addon writes: its saved data and its slash command.
globals = { "ManaHealDB", "SLASH_MANAHEAL1", "SlashCmdList" }

-- The game's API and UI, read only.
read_globals = {
    "C_CurveUtil", "C_Secrets", "C_Spell", "C_Texture", "C_Timer", "C_UnitAuras",
    "CompactPartyFrameMember1", "CompactRaidFrame1", "CreateFrame", "CurveConstants", "Enum",
    "GetTime", "IsInInstance", "PartyMemberFrame1", "UIParent", "UnitClass", "UnitExists",
    "UnitGroupRolesAssigned", "UnitName", "UnitPower", "UnitPowerMax", "UnitPowerPercent",
    "UnitPowerType", "issecretvalue", "wipe",
}
