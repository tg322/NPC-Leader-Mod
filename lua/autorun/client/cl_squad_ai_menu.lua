if not CLIENT then
    return
end

CentralizedSquadAI = CentralizedSquadAI or {}

local SquadAI = CentralizedSquadAI

local function getEnabledConVar()
    return GetConVar(SquadAI.EnabledConVarName or "centralized_squad_ai_enabled")
end

local function canEditSetting()
    return game.SinglePlayer() or (IsValid(LocalPlayer()) and LocalPlayer():IsAdmin())
end

hook.Add("PopulateToolMenu", "CentralizedSquadAI.PopulateToolMenu", function()
    spawnmenu.AddToolCategory("Utilities", "CentralizedSquadAI", "Centralized Squad AI")

    spawnmenu.AddToolMenuOption("Utilities", "CentralizedSquadAI", "CentralizedSquadAISettings", "Settings", "", "", function(panel)
        panel:ClearControls()
        panel:Help("Enable or disable the server-side centralized squad AI manager.")
        panel:Help("In multiplayer, only admins can change this setting.")

        local checkbox = vgui.Create("DCheckBoxLabel")
        checkbox:SetText("Enable Centralized Squad AI")
        checkbox:SetValue(getEnabledConVar() and getEnabledConVar():GetBool() and 1 or 0)
        checkbox:SizeToContents()
        checkbox.pendingValue = nil
        checkbox.pendingUntil = 0

        function checkbox:OnChange(checked)
            if self.isSyncing then
                return
            end

            if not canEditSetting() then
                self.isSyncing = true
                self:SetValue(getEnabledConVar() and getEnabledConVar():GetBool() and 1 or 0)
                self.isSyncing = false
                return
            end

            self.pendingValue = checked
            self.pendingUntil = CurTime() + 1
            RunConsoleCommand(SquadAI.SetEnabledCommand or "centralized_squad_ai_set_enabled", checked and "1" or "0")
        end

        function checkbox:Think()
            local conVar = getEnabledConVar()

            if not conVar then
                return
            end

            local currentValue = conVar:GetBool()
            local desired = currentValue and 1 or 0

            if self.pendingValue ~= nil then
                if currentValue == self.pendingValue then
                    self.pendingValue = nil
                    self.pendingUntil = 0
                elseif CurTime() < self.pendingUntil then
                    self:SetEnabled(canEditSetting())
                    return
                else
                    self.pendingValue = nil
                    self.pendingUntil = 0
                end
            end

            if self:GetChecked() ~= currentValue then
                self.isSyncing = true
                self:SetValue(desired)
                self.isSyncing = false
            end

            self:SetEnabled(canEditSetting())
        end

        panel:AddItem(checkbox)
    end)
end)
