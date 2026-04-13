if not SERVER then
    return
end

CentralizedSquadAI = CentralizedSquadAI or {}

local SquadAI = CentralizedSquadAI
local State = SquadAI.State
local Config = SquadAI.Config
local enabledConVarName = SquadAI.EnabledConVarName or "centralized_squad_ai_enabled"

local Manager = {
    squads = {},
    npcToSquad = {},
    pendingNPCs = {},
    nextSquadId = 1,
    nextBehaviorUpdate = 0,
    nextMaintenanceUpdate = 0,
    nextFallbackScan = 0
}

SquadAI.Manager = Manager

local function isVectorLike(value)
    return value ~= nil and value.x ~= nil and value.y ~= nil and value.z ~= nil
end

local function copyVector(vec)
    if not vec then
        return nil
    end

    return Vector(vec.x, vec.y, vec.z)
end

local function playerIsValid(ply)
    return IsValid(ply) and ply:IsPlayer() and ply:Alive()
end

local function npcIsValid(npc)
    return IsValid(npc) and npc:IsNPC() and npc:Health() > 0
end

local function distToSqr(a, b)
    return a:DistToSqr(b)
end

local function sortedMemberIndices(members)
    local indices = {}

    for entIndex in pairs(members) do
        indices[#indices + 1] = entIndex
    end

    table.sort(indices)

    return indices
end

function Manager:IsSupportedNPC(npc)
    return npcIsValid(npc) and Config.SupportedClasses[npc:GetClass()] == true
end

function Manager:GetSquadForNPC(npc)
    if not npcIsValid(npc) then
        return nil
    end

    local squadId = self.npcToSquad[npc:EntIndex()]

    return squadId and self.squads[squadId] or nil
end

function Manager:SetNPCSquadFlags(npc, squad, isLeader)
    npc.CentralizedSquadAIId = squad and squad.id or nil
    npc.CentralizedSquadAILeader = isLeader == true
end

function Manager:GetValidMembers(squad)
    local members = {}

    for _, entIndex in ipairs(sortedMemberIndices(squad.members)) do
        local npc = squad.members[entIndex]

        if npcIsValid(npc) then
            members[#members + 1] = npc
        end
    end

    return members
end

function Manager:CreateEmptySquad(className)
    local id = self.nextSquadId

    self.nextSquadId = id + 1

    return {
        id = id,
        class = className,
        leader = nil,
        members = {},
        memberData = {},
        memberCount = 0,
        state = State.IDLE,
        enemy = nil,
        lastKnownPos = nil,
        nextMergeCheck = 0,
        mergePriority = 0,
        lastSeenEnemyAt = 0,
        nextTargetScan = 0,
        lastLeaderPush = 0,
        lastLeaderGoal = nil,
        lastLeaderPos = nil,
        stalledSince = nil,
        searchUntil = 0
    }
end

function Manager:AddMemberToSquad(squad, npc)
    local entIndex = npc:EntIndex()

    if squad.members[entIndex] then
        return
    end

    squad.members[entIndex] = npc
    squad.memberData[entIndex] = squad.memberData[entIndex] or {}
    squad.memberCount = squad.memberCount + 1
    self.npcToSquad[entIndex] = squad.id

    self:SetNPCSquadFlags(npc, squad, false)
end

function Manager:ChooseLeader(squad)
    local lowestIndex
    local leader

    for entIndex, npc in pairs(squad.members) do
        if npcIsValid(npc) and (not lowestIndex or entIndex < lowestIndex) then
            lowestIndex = entIndex
            leader = npc
        end
    end

    squad.leader = leader

    for entIndex, npc in pairs(squad.members) do
        if npcIsValid(npc) then
            self:SetNPCSquadFlags(npc, squad, entIndex == lowestIndex)
        end
    end
end

function Manager:RegisterSquad(squad)
    self:ChooseLeader(squad)
    squad.mergePriority = self:GetMergePriority(squad.memberCount)
    squad.nextMergeCheck = CurTime() + self:GetMergeInterval(squad.memberCount)
    self.squads[squad.id] = squad
end

function Manager:CreateSquadFromMembers(className, members)
    local squad = self:CreateEmptySquad(className)

    for _, npc in ipairs(members) do
        self:AddMemberToSquad(squad, npc)
    end

    self:RegisterSquad(squad)

    return squad
end

function Manager:CreateSoloSquad(npc)
    if not self:IsSupportedNPC(npc) then
        return nil
    end

    return self:CreateSquadFromMembers(npc:GetClass(), {npc})
end

function Manager:DeleteSquad(squadId)
    local squad = self.squads[squadId]

    if not squad then
        return
    end

    for entIndex, npc in pairs(squad.members) do
        self.npcToSquad[entIndex] = nil

        if npcIsValid(npc) then
            self:SetNPCSquadFlags(npc, nil, false)
        end
    end

    self.squads[squadId] = nil
end

function Manager:RemoveMemberByIndex(squad, entIndex, npc, keepEntityFlags)
    if not squad.members[entIndex] then
        return
    end

    squad.members[entIndex] = nil
    squad.memberData[entIndex] = nil
    squad.memberCount = math.max(0, squad.memberCount - 1)
    self.npcToSquad[entIndex] = nil

    if not keepEntityFlags and npc and npcIsValid(npc) then
        self:SetNPCSquadFlags(npc, nil, false)
    end
end

function Manager:RemoveMemberFromSquad(squad, npc, keepEntityFlags)
    self:RemoveMemberByIndex(squad, npc:EntIndex(), npc, keepEntityFlags)
end

function Manager:ResetAllSquads()
    for squadId in pairs(self.squads) do
        self:DeleteSquad(squadId)
    end

    self.squads = {}
    self.npcToSquad = {}
    self.pendingNPCs = {}
    self.nextSquadId = 1
end

function Manager:IsEnabled()
    local conVar = GetConVar(enabledConVarName)

    return conVar == nil or conVar:GetBool()
end

function Manager:Disable()
    self:ResetAllSquads()
    self.nextBehaviorUpdate = CurTime() + Config.BehaviorInterval
    self.nextMaintenanceUpdate = CurTime() + Config.MaintenanceInterval
    self.nextFallbackScan = CurTime() + Config.FallbackScanInterval
end

function Manager:Enable()
    self:BuildInitialSquads()
    self.nextBehaviorUpdate = 0
    self.nextMaintenanceUpdate = 0
    self.nextFallbackScan = CurTime() + Config.FallbackScanInterval
end

function Manager:GetAllSupportedNPCs()
    local npcs = {}

    for _, ent in ipairs(ents.GetAll()) do
        if self:IsSupportedNPC(ent) then
            npcs[#npcs + 1] = ent
        end
    end

    table.sort(npcs, function(a, b)
        return a:EntIndex() < b:EntIndex()
    end)

    return npcs
end

function Manager:BuildInitialSquads()
    self:ResetAllSquads()

    local npcs = self:GetAllSupportedNPCs()
    local assigned = {}
    local radiusSqr = Config.SquadRadius * Config.SquadRadius

    for _, seed in ipairs(npcs) do
        local seedIndex = seed:EntIndex()

        if not assigned[seedIndex] then
            local members = {seed}
            local candidates = {}
            local seedPos = seed:GetPos()
            local className = seed:GetClass()

            assigned[seedIndex] = true

            for _, npc in ipairs(npcs) do
                local entIndex = npc:EntIndex()

                if not assigned[entIndex] and npc:GetClass() == className and distToSqr(seedPos, npc:GetPos()) <= radiusSqr then
                    candidates[#candidates + 1] = npc
                end
            end

            table.sort(candidates, function(a, b)
                return distToSqr(seedPos, a:GetPos()) < distToSqr(seedPos, b:GetPos())
            end)

            for _, npc in ipairs(candidates) do
                if #members >= Config.MaxSquadSize then
                    break
                end

                members[#members + 1] = npc
                assigned[npc:EntIndex()] = true
            end

            self:CreateSquadFromMembers(className, members)
        end
    end
end

function Manager:QueueNPC(npc)
    if self:IsSupportedNPC(npc) then
        self.pendingNPCs[npc:EntIndex()] = npc
    end
end

function Manager:ConsumePendingNPCs()
    for entIndex, npc in pairs(self.pendingNPCs) do
        self.pendingNPCs[entIndex] = nil

        if self:IsSupportedNPC(npc) and not self.npcToSquad[entIndex] then
            self:CreateSoloSquad(npc)
        end
    end
end

function Manager:FallbackAssignMissingNPCs()
    for _, npc in ipairs(self:GetAllSupportedNPCs()) do
        local entIndex = npc:EntIndex()

        if not self.npcToSquad[entIndex] then
            self:CreateSoloSquad(npc)
        end
    end
end

function Manager:GetMergePriority(memberCount)
    if memberCount <= 1 then
        return 3
    end

    if memberCount == 2 then
        return 2
    end

    if memberCount == 3 then
        return 1
    end

    return 0
end

function Manager:GetMergeInterval(memberCount)
    if memberCount <= 1 then
        return 1
    end

    if memberCount == 2 then
        return 2.75
    end

    if memberCount == 3 then
        return 4
    end

    return 999999
end

function Manager:StateAllowsMerge(state)
    if state == State.ENGAGE or state == State.REGROUP then
        return false
    end

    if state == State.SEARCH and not Config.SearchMergeEnabled then
        return false
    end

    return state == State.IDLE or state == State.PATROL or state == State.HUNT or (Config.SearchMergeEnabled and state == State.SEARCH)
end

function Manager:TraceLOS(npc, target)
    local trace = util.TraceLine({
        start = npc:WorldSpaceCenter(),
        endpos = target:WorldSpaceCenter(),
        mask = MASK_BLOCKLOS,
        filter = npc
    })

    return not trace.Hit or trace.Entity == target
end

function Manager:IsCombatHandOff(npc, enemy)
    if not npcIsValid(npc) or not playerIsValid(enemy) then
        return false
    end

    if distToSqr(npc:GetPos(), enemy:GetPos()) > (Config.CombatHandoffDistance * Config.CombatHandoffDistance) then
        return false
    end

    return self:TraceLOS(npc, enemy)
end

function Manager:PushNPC(npc, goalPos, enemy)
    if not npcIsValid(npc) or not isVectorLike(goalPos) then
        return
    end

    npc:SetLastPosition(goalPos)

    if playerIsValid(enemy) then
        npc:UpdateEnemyMemory(enemy, goalPos)

        if npc:GetEnemy() ~= enemy then
            npc:SetEnemy(enemy)
        end
    end

    npc:SetSchedule(SCHED_FORCED_GO_RUN)
end

function Manager:LeaderShouldRepush(squad, leader, goalPos, now)
    if not squad.lastLeaderGoal then
        return true
    end

    if now - squad.lastLeaderPush < Config.HuntRepushCooldown then
        return false
    end

    if distToSqr(squad.lastLeaderGoal, goalPos) >= (Config.HuntGoalRefreshDistance * Config.HuntGoalRefreshDistance) then
        return true
    end

    if distToSqr(leader:GetPos(), squad.lastLeaderGoal) <= (Config.GoalReachedDistance * Config.GoalReachedDistance) then
        return true
    end

    if squad.lastLeaderPos then
        if distToSqr(leader:GetPos(), squad.lastLeaderPos) <= (Config.StallCheckDistance * Config.StallCheckDistance) then
            squad.stalledSince = squad.stalledSince or now

            if now - squad.stalledSince >= Config.StallGraceTime then
                return true
            end
        else
            squad.stalledSince = nil
        end
    end

    return false
end

function Manager:GetFormationOffset(index, spacing)
    local ring = {
        Vector(0, spacing, 0),
        Vector(0, -spacing, 0),
        Vector(-spacing, spacing, 0),
        Vector(-spacing, -spacing, 0)
    }

    return ring[index] or Vector(0, 0, 0)
end

function Manager:GetFollowerGoal(squad, memberOrder)
    local leader = squad.leader

    if not npcIsValid(leader) then
        return nil
    end

    local leaderPos = leader:GetPos()
    local facingPos = squad.lastKnownPos or leaderPos + leader:GetForward() * 64
    local forward = (facingPos - leaderPos):GetNormalized()

    if forward:IsZero() then
        forward = leader:GetForward()
    end

    local right = forward:Angle():Right()
    local offset = self:GetFormationOffset(memberOrder, Config.FormationSpacing)

    return leaderPos + right * offset.y + forward * offset.x
end

function Manager:GetObservedEnemyFromSquad(squad, now)
    local observedEnemy
    local anyCombat = false

    for _, npc in ipairs(self:GetValidMembers(squad)) do
        local enemy = npc:GetEnemy()

        if playerIsValid(enemy) then
            observedEnemy = enemy
            squad.lastKnownPos = copyVector(enemy:WorldSpaceCenter())
            squad.lastSeenEnemyAt = now

            if self:IsCombatHandOff(npc, enemy) then
                anyCombat = true
            end
        elseif playerIsValid(squad.enemy) and self:TraceLOS(npc, squad.enemy) then
            observedEnemy = squad.enemy
            squad.lastKnownPos = copyVector(squad.enemy:WorldSpaceCenter())
            squad.lastSeenEnemyAt = now

            if self:IsCombatHandOff(npc, squad.enemy) then
                anyCombat = true
            end
        end
    end

    return observedEnemy, anyCombat
end

function Manager:SquadHasCombatContact(squad, enemy)
    if not playerIsValid(enemy) then
        return false
    end

    for _, npc in ipairs(self:GetValidMembers(squad)) do
        if self:IsCombatHandOff(npc, enemy) then
            return true
        end
    end

    return false
end

function Manager:ScanForLeaderTarget(squad, now)
    local leader = squad.leader

    if not npcIsValid(leader) or now < squad.nextTargetScan then
        return nil
    end

    squad.nextTargetScan = now + Config.TargetScanCooldown

    local awarenessSqr = Config.AwarenessRadius * Config.AwarenessRadius
    local bestPlayer
    local bestDist = math.huge

    for _, ply in ipairs(player.GetHumans()) do
        if playerIsValid(ply) then
            local playerPos = ply:GetPos()
            local distance = distToSqr(leader:GetPos(), playerPos)

            if distance <= awarenessSqr and self:TraceLOS(leader, ply) and distance < bestDist then
                bestPlayer = ply
                bestDist = distance
            end
        end
    end

    if bestPlayer then
        squad.lastKnownPos = copyVector(bestPlayer:WorldSpaceCenter())
        squad.lastSeenEnemyAt = now
    end

    return bestPlayer
end

function Manager:RefreshSquadEnemy(squad, now)
    local observedEnemy, anyCombat = self:GetObservedEnemyFromSquad(squad, now)

    if not observedEnemy then
        observedEnemy = self:ScanForLeaderTarget(squad, now)
    end

    if playerIsValid(observedEnemy) then
        squad.enemy = observedEnemy
        squad.lastKnownPos = copyVector(observedEnemy:WorldSpaceCenter())
        squad.lastSeenEnemyAt = now
        anyCombat = anyCombat or self:SquadHasCombatContact(squad, observedEnemy)
    elseif squad.lastKnownPos and now - squad.lastSeenEnemyAt > Config.SearchHoldTime then
        squad.enemy = nil
    end

    if squad.enemy and not playerIsValid(squad.enemy) then
        squad.enemy = nil
    end

    return anyCombat
end

function Manager:GetLeaderFragmentationState(squad)
    local leader = squad.leader

    if not npcIsValid(leader) then
        return false
    end

    local regroupDistanceSqr = Config.RegroupDistance * Config.RegroupDistance

    for entIndex, npc in pairs(squad.members) do
        if entIndex ~= leader:EntIndex() and npcIsValid(npc) and distToSqr(leader:GetPos(), npc:GetPos()) > regroupDistanceSqr then
            return true
        end
    end

    return false
end

function Manager:DetermineSquadState(squad, now, anyCombat)
    local leader = squad.leader
    local fragmented = self:GetLeaderFragmentationState(squad)

    if anyCombat then
        squad.state = State.ENGAGE
        squad.searchUntil = now + Config.SearchHoldTime
        return
    end

    if squad.lastKnownPos then
        local leaderAtGoal = npcIsValid(leader) and distToSqr(leader:GetPos(), squad.lastKnownPos) <= (Config.GoalReachedDistance * Config.GoalReachedDistance)

        if now - squad.lastSeenEnemyAt <= Config.SearchHoldTime then
            squad.state = leaderAtGoal and State.SEARCH or State.HUNT
            squad.searchUntil = now + Config.SearchHoldTime
            return
        end

        if now <= squad.searchUntil then
            squad.state = State.SEARCH
            return
        end

        squad.lastKnownPos = nil
    end

    if fragmented then
        squad.state = State.REGROUP
        return
    end

    if npcIsValid(leader) and leader:GetVelocity():LengthSqr() > 2500 then
        squad.state = State.PATROL
        return
    end

    squad.state = State.IDLE
end

function Manager:UpdateLeaderHunt(squad, now)
    local leader = squad.leader

    if not npcIsValid(leader) or not squad.lastKnownPos then
        return
    end

    if self:IsCombatHandOff(leader, squad.enemy) then
        return
    end

    local goalPos = squad.lastKnownPos

    if squad.state == State.SEARCH and distToSqr(leader:GetPos(), goalPos) <= (Config.GoalReachedDistance * Config.GoalReachedDistance) then
        return
    end

    if self:LeaderShouldRepush(squad, leader, goalPos, now) then
        self:PushNPC(leader, goalPos, squad.enemy)
        squad.lastLeaderPush = now
        squad.lastLeaderGoal = copyVector(goalPos)
    end

    squad.lastLeaderPos = copyVector(leader:GetPos())
end

function Manager:UpdateFollowers(squad, now)
    local leader = squad.leader

    if not npcIsValid(leader) then
        return
    end

    local sortedIndices = sortedMemberIndices(squad.members)
    local followerOrder = 0

    for _, entIndex in ipairs(sortedIndices) do
        local npc = squad.members[entIndex]

        if npcIsValid(npc) and npc ~= leader then
            followerOrder = followerOrder + 1

            if not self:IsCombatHandOff(npc, squad.enemy) then
                local goalPos = self:GetFollowerGoal(squad, followerOrder)
                local data = squad.memberData[entIndex]
                local catchupDistance = Config.FollowerCatchupDistance

                if squad.state == State.REGROUP then
                    catchupDistance = Config.RegroupDistance * 0.5
                elseif squad.state == State.ENGAGE then
                    catchupDistance = Config.RegroupDistance
                end

                if goalPos and distToSqr(npc:GetPos(), goalPos) >= (catchupDistance * catchupDistance) and (not data.nextFollowPush or now >= data.nextFollowPush) then
                    self:PushNPC(npc, goalPos, squad.enemy)
                    data.nextFollowPush = now + Config.FollowerRepushCooldown
                    data.lastFollowGoal = copyVector(goalPos)
                end
            end
        end
    end
end

function Manager:ValidateSquad(squad)
    local removedLeader = false

    for entIndex, npc in pairs(squad.members) do
        if not npcIsValid(npc) then
            if squad.leader and squad.leader:EntIndex() == entIndex then
                removedLeader = true
            end

            squad.members[entIndex] = nil
            squad.memberData[entIndex] = nil
            squad.memberCount = math.max(0, squad.memberCount - 1)
            self.npcToSquad[entIndex] = nil
        end
    end

    if squad.memberCount <= 0 then
        self:DeleteSquad(squad.id)
        return false
    end

    if removedLeader or not npcIsValid(squad.leader) then
        self:ChooseLeader(squad)
    end

    if not npcIsValid(squad.leader) then
        self:DeleteSquad(squad.id)
        return false
    end

    return true
end

function Manager:UpdateSquad(squad, now)
    if not self:ValidateSquad(squad) then
        return
    end

    local anyCombat = self:RefreshSquadEnemy(squad, now)

    self:DetermineSquadState(squad, now, anyCombat)

    if squad.state == State.HUNT or squad.state == State.SEARCH then
        self:UpdateLeaderHunt(squad, now)
    end

    if squad.state == State.PATROL or squad.state == State.HUNT or squad.state == State.SEARCH or squad.state == State.REGROUP or squad.state == State.ENGAGE then
        self:UpdateFollowers(squad, now)
    end
end

function Manager:FindMergeTarget(sourceSquad)
    local leader = sourceSquad.leader

    if not npcIsValid(leader) then
        return nil
    end

    local bestTarget
    local bestDistance = math.huge

    for squadId, targetSquad in pairs(self.squads) do
        if squadId ~= sourceSquad.id and targetSquad.class == sourceSquad.class and targetSquad.memberCount < Config.MaxSquadSize and self:StateAllowsMerge(targetSquad.state) then
            if targetSquad.memberCount + sourceSquad.memberCount <= Config.MaxSquadSize and npcIsValid(targetSquad.leader) then
                local distance = distToSqr(leader:GetPos(), targetSquad.leader:GetPos())

                if distance <= (Config.JoinRadius * Config.JoinRadius) then
                    if distance < bestDistance or (distance == bestDistance and targetSquad.memberCount > (bestTarget and bestTarget.memberCount or 0)) then
                        bestTarget = targetSquad
                        bestDistance = distance
                    end
                end
            end
        end
    end

    return bestTarget
end

function Manager:MergeSquads(sourceSquad, targetSquad)
    if not sourceSquad or not targetSquad or sourceSquad.id == targetSquad.id then
        return
    end

    local members = self:GetValidMembers(sourceSquad)

    for _, npc in ipairs(members) do
        self:RemoveMemberFromSquad(sourceSquad, npc, true)
        self:AddMemberToSquad(targetSquad, npc)
    end

    if sourceSquad.memberCount <= 0 then
        self:DeleteSquad(sourceSquad.id)
    else
        self:ChooseLeader(sourceSquad)
    end

    self:ChooseLeader(targetSquad)
    targetSquad.mergePriority = self:GetMergePriority(targetSquad.memberCount)
    targetSquad.nextMergeCheck = CurTime() + self:GetMergeInterval(targetSquad.memberCount)
end

function Manager:ProcessBreakaways(squad, now)
    local leader = squad.leader

    if not npcIsValid(leader) then
        return
    end

    local detached = {}
    local maxSeparationSqr = Config.MaxSquadSeparation * Config.MaxSquadSeparation

    for entIndex, npc in pairs(squad.members) do
        if npcIsValid(npc) and npc ~= leader then
            local data = squad.memberData[entIndex]
            local separation = distToSqr(leader:GetPos(), npc:GetPos())
            local allowedSeparation = maxSeparationSqr

            if squad.state == State.ENGAGE then
                allowedSeparation = (Config.MaxSquadSeparation * 1.25) ^ 2
            end

            if separation > allowedSeparation then
                data.separatedSince = data.separatedSince or now

                if now - data.separatedSince >= Config.SeparationGraceTime then
                    detached[#detached + 1] = npc
                end
            else
                data.separatedSince = nil
            end
        end
    end

    for _, npc in ipairs(detached) do
        self:RemoveMemberFromSquad(squad, npc)
        self:CreateSoloSquad(npc)
    end

    if squad.memberCount <= 0 then
        self:DeleteSquad(squad.id)
    else
        self:ChooseLeader(squad)
    end
end

function Manager:RunMaintenance(now)
    self:ConsumePendingNPCs()

    for _, squad in pairs(self.squads) do
        if self:ValidateSquad(squad) then
            squad.mergePriority = self:GetMergePriority(squad.memberCount)
            self:ProcessBreakaways(squad, now)

            if self.squads[squad.id] and squad.memberCount <= 3 and self:StateAllowsMerge(squad.state) and now >= squad.nextMergeCheck then
                squad.nextMergeCheck = now + self:GetMergeInterval(squad.memberCount)

                local targetSquad = self:FindMergeTarget(squad)

                if targetSquad then
                    self:MergeSquads(squad, targetSquad)
                end
            end
        end
    end

    if now >= self.nextFallbackScan then
        self.nextFallbackScan = now + Config.FallbackScanInterval
        self:FallbackAssignMissingNPCs()
    end
end

function Manager:Tick()
    if not self:IsEnabled() then
        if next(self.squads) ~= nil then
            self:Disable()
        end

        return
    end

    local now = CurTime()

    if now >= self.nextBehaviorUpdate then
        self.nextBehaviorUpdate = now + Config.BehaviorInterval

        for _, squad in pairs(self.squads) do
            self:UpdateSquad(squad, now)
        end
    end

    if now >= self.nextMaintenanceUpdate then
        self.nextMaintenanceUpdate = now + Config.MaintenanceInterval
        self:RunMaintenance(now)
    end
end

function Manager:HandleEntityRemoved(ent)
    if not ent.CentralizedSquadAIId then
        return
    end

    local entIndex = ent:EntIndex()
    local squad = self.squads[self.npcToSquad[entIndex] or ent.CentralizedSquadAIId]

    if not squad then
        return
    end

    self:RemoveMemberByIndex(squad, entIndex, ent)

    if squad.memberCount <= 0 then
        self:DeleteSquad(squad.id)
    else
        self:ChooseLeader(squad)
    end
end

function Manager:Initialize()
    if self:IsEnabled() then
        self:Enable()
    else
        self:Disable()
    end
end

hook.Add("InitPostEntity", "CentralizedSquadAI.Init", function()
    Manager:Initialize()
end)

hook.Add("Think", "CentralizedSquadAI.Tick", function()
    Manager:Tick()
end)

hook.Add("OnEntityCreated", "CentralizedSquadAI.QueueNPC", function(ent)
    timer.Simple(0, function()
        if IsValid(ent) then
            Manager:QueueNPC(ent)
        end
    end)
end)

hook.Add("EntityRemoved", "CentralizedSquadAI.RemoveNPC", function(ent)
    Manager:HandleEntityRemoved(ent)
end)

hook.Add("OnNPCKilled", "CentralizedSquadAI.NPCKilled", function(npc)
    if IsValid(npc) then
        Manager:HandleEntityRemoved(npc)
    end
end)

cvars.AddChangeCallback(enabledConVarName, function(_, _, newValue)
    if tonumber(newValue) == 1 then
        Manager:Enable()
        return
    end

    Manager:Disable()
end, "CentralizedSquadAI.EnabledChanged")
