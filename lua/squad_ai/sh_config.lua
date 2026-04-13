CentralizedSquadAI = CentralizedSquadAI or {}

local SquadAI = CentralizedSquadAI

SquadAI.State = {
    IDLE = "IDLE",
    PATROL = "PATROL",
    HUNT = "HUNT",
    ENGAGE = "ENGAGE",
    SEARCH = "SEARCH",
    REGROUP = "REGROUP"
}

SquadAI.Config = SquadAI.Config or {
    SupportedClasses = {
        npc_alyx = true,
        npc_barney = true,
        npc_citizen = true,
        npc_combine_s = true,
        npc_metropolice = true,
        npc_monk = true
    },
    MaxSquadSize = 5,
    SquadRadius = 900,
    JoinRadius = 1250,
    MaxSquadSeparation = 1450,
    SeparationGraceTime = 6,
    BehaviorInterval = 0.25,
    MaintenanceInterval = 1.0,
    FallbackScanInterval = 10,
    AwarenessRadius = 2500,
    CombatHandoffDistance = 950,
    HuntRepushCooldown = 1.1,
    HuntGoalRefreshDistance = 256,
    GoalReachedDistance = 120,
    StallCheckDistance = 48,
    StallGraceTime = 1.5,
    SearchHoldTime = 4,
    FollowerRepushCooldown = 0.8,
    FollowerCatchupDistance = 260,
    RegroupDistance = 500,
    FormationSpacing = 110,
    TargetScanCooldown = 0.5,
    SearchMergeEnabled = false
}
