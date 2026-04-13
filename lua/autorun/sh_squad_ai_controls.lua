CentralizedSquadAI = CentralizedSquadAI or {}

local SquadAI = CentralizedSquadAI

SquadAI.EnabledConVarName = "centralized_squad_ai_enabled"
SquadAI.SetEnabledCommand = "centralized_squad_ai_set_enabled"

if SERVER then
    AddCSLuaFile("autorun/client/cl_squad_ai_menu.lua")

    CreateConVar(
        SquadAI.EnabledConVarName,
        "1",
        {FCVAR_ARCHIVE, FCVAR_NOTIFY, FCVAR_REPLICATED},
        "Enable or disable the Centralized NPC Squad AI addon."
    )

    concommand.Add(SquadAI.SetEnabledCommand, function(ply, _, args)
        if IsValid(ply) and not ply:IsAdmin() then
            return
        end

        local enabled = tonumber(args[1] or "1") == 1 and "1" or "0"
        RunConsoleCommand(SquadAI.EnabledConVarName, enabled)
    end)
end
