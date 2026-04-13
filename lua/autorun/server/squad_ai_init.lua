if not SERVER then
    return
end

AddCSLuaFile("squad_ai/sh_config.lua")

include("squad_ai/sh_config.lua")
include("squad_ai/sv_manager.lua")
