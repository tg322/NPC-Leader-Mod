# Centralized NPC Squad AI

This addon builds compact same-class NPC squads with a single leader handling long-range pursuit while followers stay cheap and defer to Garry's Mod's stock combat AI once they have line of sight in combat range.

## Layout

- `lua/autorun/server/squad_ai_init.lua`: server bootstrap
- `lua/squad_ai/sh_config.lua`: supported classes and tuning values
- `lua/squad_ai/sv_manager.lua`: squad lifecycle, leader hunt logic, follower catch-up, merge checks, and breakaway handling

## Behaviour

- Initial squad seeding uses a seed-centered radius, same-class only, nearest-first, deterministic lowest-`EntIndex()` leader selection, and guaranteed solo squads when no neighbours qualify.
- Only squad leaders run long-range target scans and sparse `SetLastPosition(...)` / `UpdateEnemyMemory(...)` / `SCHED_FORCED_GO_RUN` chase pushes.
- Followers inherit squad objective state and only receive lightweight catch-up pushes when they drift too far from the leader or need to regroup.
- Custom chase assistance stops per-NPC when that NPC has line of sight and is within the configured combat handoff distance, allowing vanilla AI to control the attack.
- Weak squads only search for merges on slower intervals; healthy squads remain passive merge targets.
- Members that stay too far from the leader past a grace period break away into fresh solo squads, which can later merge back through normal maintenance.

## Tuning

Edit `CentralizedSquadAI.Config` in `lua/squad_ai/sh_config.lua`.

## Spawn Menu Toggle

The addon adds a normal spawn-menu settings page under `Utilities -> Centralized Squad AI -> Settings`.

This page drives the replicated server convar `centralized_squad_ai_enabled`, so admins can turn the system on or off without removing the addon.

Most important values:

- `SupportedClasses`
- `MaxSquadSize`
- `SquadRadius`
- `JoinRadius`
- `MaxSquadSeparation`
- `CombatHandoffDistance`
- `BehaviorInterval`
- `MaintenanceInterval`
