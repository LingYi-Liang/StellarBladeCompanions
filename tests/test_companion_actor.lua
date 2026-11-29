package.path = "runtime/Scripts/?.lua;" .. package.path
local Actor = require("sc_companion_actor")

local function object(fields)
    rawset(fields, "IsValid", function(self) return not self.invalid end)
    return fields
end

local goal = object({})
local nativeCalls = 0
local controller = object({
    MoveToActor = function(self, ...)
        assert(self:IsValid() and select("#", ...) == 7)
        local target, radius, overlap, pathfind, strafe, filter, project = ...
        assert(target == goal and radius == 370)
        assert(overlap == true and pathfind == true and strafe == true and filter == nil and project == true)
        nativeCalls = nativeCalls + 1
        return 2
    end,
    GetMoveStatus = function(self) return self.status or 3 end,
    StopMovement = function(self) self.status = 0 end,
})
local controllerReads = 0
local movement = object({MaxRunSpeedOverride = 150})
local actor = object({
    CharacterMovement = movement,
    GetController = function()
        controllerReads = controllerReads + 1
        return controller
    end,
})
local point = {X = 1, Y = 2, Z = 3}
local pointCalls, lookups = 0, 0
local helper = object({SimpleMoveToLocation = function(self, ctrl, target)
    assert(self:IsValid() and ctrl == controller)
    assert(target.X == point.X and target.Y == point.Y and target.Z == point.Z)
    pointCalls = pointCalls + 1
end})
local adapter = Actor.new({StaticFindObject = function(path)
    assert(path == "/Script/AIModule.Default__AIBlueprintHelperLibrary")
    lookups = lookups + 1
    return helper
end})

assert(Actor.moveToActor(actor, goal, 370) == 2 and nativeCalls == 1)
assert(Actor.moveStatus(actor) == 3 and Actor.stopMove(actor) and Actor.moveStatus(actor) == 0)
assert(adapter:moveToPoint(actor, point) and adapter:moveToPoint(actor, point))
assert(controllerReads == 1 and pointCalls == 2 and lookups == 1)

local value, reason, component = Actor.runSpeed(actor)
assert(value == 150 and reason == nil and component == movement)
assert(Actor.setRunSpeed(actor, 560) == 560 and movement.MaxRunSpeedOverride == 560)
assert(Actor.setRunSpeed(actor, value) == 150 and movement.MaxRunSpeedOverride == 150)

local readonly = object(setmetatable({}, {
    __index = {MaxRunSpeedOverride = 150},
    __newindex = function() end,
}))
local _, mismatch = Actor.setRunSpeed(object({CharacterMovement = readonly}), 560)
assert(mismatch == "run_speed_readback_mismatch")

goal.invalid, helper.invalid, movement.invalid = true, true, true
local function fails(result, failure)
    assert(result == nil and type(failure) == "string")
end
fails(Actor.moveToActor(actor, goal, 370))
fails(adapter:moveToPoint(actor, point))
fails(Actor.runSpeed(actor))
fails(Actor.setRunSpeed(actor, 560))
assert(nativeCalls == 1 and pointCalls == 2 and lookups == 1)

controller.invalid = true
fails(Actor.moveStatus(actor))
fails(Actor.stopMove(actor))
actor.invalid = true
fails(Actor.moveStatus(actor))
fails(Actor.runSpeed(actor))
Actor.forgetController(actor)


do
    -- Placement stays on EVE's floor and needs a full, short path to her.
    local floorOf, partial = {}, {}
    local function obj(fields) fields.IsValid = function(self) return not self.invalid end; return fields end
    local nav = obj({
        K2_ProjectPointToNavigation = function(_, pawn, probe, out, _, _, extent)
            local key = math.floor(probe.X) .. "," .. math.floor(probe.Y)
            out.ProjectedLocation = {X = probe.X, Y = probe.Y, Z = extent.Z == 200 and 0 or (floorOf[key] or 0)}
            return true
        end,
        FindPathToLocationSynchronously = function(_, pawn, from, to)
            local key = math.floor(from.X) .. "," .. math.floor(from.Y)
            local length = math.sqrt((from.X - to.X)^2 + (from.Y - to.Y)^2)
            return obj({IsPartial = function() return partial[key] == true end, GetPathLength = function() return length end})
        end,
    })
    local roster = {order = {"a", "b"}, a = {id = "a", slotAngle = 180, slotRadius = 300},
        b = {id = "b", slotAngle = 90, slotRadius = 300}}
    local placer = Actor.new({StaticFindObject = function() return nav end}, roster)
    placer:resolveNavigation()
    local pawn = obj({K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 90} end,
        K2_GetActorRotation = function() return {Yaw = 0} end})
    local ctx = {pawn = pawn, controller = obj({})}
    -- The first slot (behind EVE) lands one floor down; the second (to her side) is fine.
    floorOf["-300,0"] = -400
    local spot = assert(placer:placement(roster.a, ctx, false))
    assert(math.abs(spot.X) < 1 and math.abs(spot.Y - 300) < 1 and spot.Z == 90, "a point on another floor is skipped")
    -- A partial path disqualifies a point even on the same floor.
    floorOf["-300,0"] = nil
    partial["-300,0"] = true
    spot = assert(placer:placement(roster.a, ctx, false))
    assert(math.abs(spot.Y - 300) < 1, "a partial path is skipped")
end

do
    -- A content mount can make a previous miss available without reloading the mod.
    local loads = 0
    local env = {StaticFindObject = function() return nil end, LoadAsset = function() loads = loads + 1 end}
    local finder = Actor.new(env, {order = {}})
    local def = {classPath = "/Game/Missing/CH_X.CH_X_C"}
    assert(finder:resolveClass(def, true) == nil and loads == 2)
    env.StaticFindObject = function() return object({}) end
    assert(finder:resolveClass(def, true) and loads == 2, "retry must discover the mounted class")
end

do
    local roster = require("sc_roster")
    local lookups, loads, classes = {}, {}, {}
    local env = {
        StaticFindObject = function(path)
            lookups[path] = (lookups[path] or 0) + 1
            return classes[path]
        end,
        LoadAsset = function(path)
            loads[path] = (loads[path] or 0) + 1
            classes[path] = object({})
        end,
    }
    local finder = Actor.new(env, roster)
    local forms = {roster.select("scarlet"), roster.select("tachy", "infected"), roster.select("raven", "beast")}
    for _, def in ipairs(forms) do
        local path = def.classPath
        assert(finder:resolveClass(def, false) == nil)
        assert(finder:resolveClass(def, true) and loads[path] == 1 and lookups[path] == 3)
        classes[path].invalid = true -- Availability survives collection of the class wrapper.
        assert(finder:resolveClass(def, true) and loads[path] == 1 and lookups[path] == 3)
    end
    local reloaded = Actor.new(env, roster, nil, finder.classes)
    for _, def in ipairs(forms) do
        assert(reloaded:resolveClass(def, true) and loads[def.classPath] == 1 and lookups[def.classPath] == 3)
    end
end

do
    local callbacks, registrations = {}, 0
    local env = {NotifyOnNewObject = function(path, callback)
        assert(not callbacks[path], "Duplicate notification registration")
        callbacks[path], registrations = callback, registrations + 1
    end}
    local watcher = Actor.new(env)
    local raven = {classPath = "/Game/Raven.Raven_C"}
    local beast = {classPath = "/Game/Beast.Beast_C"}
    local constructed = setmetatable({}, {__index = function() error("Object not yet initialized") end})
    local first = watcher:watchSpawn(raven)
    callbacks[raven.classPath](constructed)
    assert(#first == 1 and first[1] == constructed and registrations == 1)

    local reloaded = Actor.new(env, nil, watcher.spawnWatchers)
    callbacks[raven.classPath](constructed)
    assert(#first == 2, "A pending spawn keeps its notification buffer on soft reload")
    reloaded:finishSpawn(raven, first)
    callbacks[raven.classPath](constructed)
    assert(#first == 2, "Unowned construction events are ignored")

    local second = reloaded:watchSpawn(raven)
    local other = reloaded:watchSpawn(beast)
    reloaded:finishSpawn(raven, first)
    callbacks[raven.classPath](constructed)
    assert(registrations == 2 and #second == 1 and second[1] == constructed and #other == 0)
    callbacks[beast.classPath](constructed)
    assert(#other == 1 and other[1] == constructed)

    local unsupported = Actor.new({})
    local absent = unsupported:watchSpawn(raven)
    unsupported:finishSpawn(raven, absent)
    assert(absent == nil, "unobservable spawns must never issue a native create request")
end

print("companion actor adapters passed")

do
    local Actor, Roster = require("sc_companion_actor"), require("sc_roster")
    local function valid(fields)
        fields.IsValid = function() return true end
        return fields
    end
    local paths = 0
    local nav = valid{
        K2_ProjectPointToNavigation = function(_, _, point, out)
            out.ProjectedLocation = {X = point.X, Y = point.Y, Z = 0}
            return true
        end,
        FindPathToLocationSynchronously = function()
            paths = paths + 1
            return valid{IsPartial = function() return true end}
        end,
    }
    local adapter = Actor.new({StaticFindObject = function() return nav end}, Roster)
    adapter:resolveNavigation()
    local camera = valid{
        GetCameraLocation = function() return {X = -250, Y = 0, Z = 150} end,
        GetCameraRotation = function() return {Yaw = 0, Pitch = 0} end,
    }
    local ctx = {
        controller = valid{PlayerCameraManager = camera},
        pawn = valid{
            K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 90} end,
            K2_GetActorRotation = function() return {Yaw = 0} end,
        },
    }
    local units = {Roster.tachy, Roster.raven, Roster.scarlet, {id = "guest", slotAngle = 140, slotRadius = 400}}
    local done = {}
    for _ = 1, 24 do
        adapter:beginNavigationPump("world")
        local before = paths
        for _, unit in ipairs(units) do
            if not done[unit.id] then
                local spot, _, _, reason = adapter:placement(unit, ctx, true)
                assert(not spot)
                done[unit.id] = reason == "no_ground"
            end
        end
        assert(paths - before <= 2, "squad-wide limit for synchronous path queries")
    end
    assert(paths == 37 and done.guest and done.raven and done.tachy and done.scarlet)
end

-- Read only a real lock on our actor. A cosmetic gaze and EVE's lock are not substitutes.
do
    local world = object({GetAddress = function() return 42 end})
    local function unit(id, z)
        return object({
            GetAddress = function() return id end, GetWorld = function() return world end, Tags = {},
            bottom = {X = 0, Y = 20, Z = z},
            GetActorBottomLocation = function(self) return self.bottom end,
        })
    end
    local member, foe, eve = unit(20, 0), unit(30, 0), unit(40, 0)
    local observed, visible, closed = foe, true, false
    local traces = 0
    local ctrl = object({LineOfSightTo = function(_, target)
        traces = traces + 1
        assert(target == foe)
        return visible
    end})
    local nav = object({NavigationRaycast = function() return closed end})
    local adapter = Actor.new({StaticFindObject = function() return nav end})
    adapter:resolveNavigation()
    local ctx, entry = {pawn = eve, worldKey = "42"}, {actor = member}
    member.GetController = function() return ctrl end
    member.GetLockOnTargetCharacter = function() return observed end
    member.GetLookAtTargetCharacter = function() error("gaze is not an attack lock") end
    local function check(now)
        adapter:beginNavigationPump(ctx.worldKey)
        return adapter:lockBarrier(entry, ctx, now)
    end
    assert(not check(0))
    visible, closed = false, true
    assert(not check(0.5))
    assert(check(1) == "obstructed", "two actual blocked sight and navigation observations")
    closed = false
    assert(not check(1.5), "a clear navigation corridor should not be rejected for cover alone")
    foe.bottom.Z = 500
    assert(check(2) == "floor", "compare feet, not a tall enemy's capsule center")
    observed = eve
    assert(check(2.5) == "friendly")
    observed = nil
    assert(check(3) == "friendly" and not check(3.5), "lost lock is held briefly to avoid rapid rearming")
    assert(traces == 4)
end

-- Stellar Blade adds a second boolean to AActor::SetActorEnableCollision.
do
    local pawn = object({
        bHidden = false, collision = true,
        SetActorHiddenInGame = function(self, hidden) self.bHidden = hidden end,
        SetActorEnableCollision = function(self, enabled, ...)
            assert(select("#", ...) == 1 and (...) == false)
            self.collision = enabled
        end,
        GetActorEnableCollision = function(self) return self.collision end,
    })
    assert(Actor.visibility(pawn, true) and pawn.bHidden and not pawn.collision)
    assert(Actor.visibility(pawn, false) and not pawn.bHidden and pawn.collision)
    pawn.SetActorEnableCollision = function() end
    local ok, reason = Actor.visibility(pawn, true)
    assert(not ok and reason == "collision_failed", "a void call alone does not confirm collision")
end

-- Non-story CDO tags (PhotoModeSubjectTag_*, Boss tags) must not block claiming, while story tags do.
-- Pass-through configures and restores extra collision capsules, ASBCharacter push flags, and player channels.
-- Lock barrier enforces EVE-centered combat leash (14m idle / 18m in battle).
do
    local function tag(name) return {ToString = function() return name end} end
    assert(not Actor.hasStoryTag(object({Tags = {tag("PhotoModeSubjectTag_Adam"), tag("Boss_Raven")}})))
    assert(Actor.hasStoryTag(object({Tags = {tag("N_Tachy")}})))
    assert(Actor.hasStoryTag(object({Tags = {tag("Plot")}})))
    assert(Actor.hasStoryTag(object({Tags = {tag("StoryTakeover")}})))

    local ignored, chanResp = {}, {2, 2}
    local function prim(idx, chan)
        return object({
            GetCollisionObjectType = function() return chan end,
            GetCollisionResponseToChannel = function(_, c) assert(c == 5); return chanResp[idx] end,
            SetCollisionResponseToChannel = function(_, c, v) assert(c == 5); chanResp[idx] = v end,
            IgnoreActorWhenMoving = function(_, target, on) ignored[idx] = {target = target, on = on} end,
        })
    end
    local rootComp, bodyComp = prim(1, 3), prim(2, 3)
    local eveRoot = prim(3, 5)
    local compActor = object({
        bIgnoreCharacterCollision = false, bDisableLocationFromOverlapCollision = false, bDisableMoveCollisionOverlap = false,
        OverlapBodyCollision = bodyComp,
        K2_GetRootComponent = function() return rootComp end,
    })
    local eveActor = object({K2_GetRootComponent = function() return eveRoot end})
    local state = {}
    assert(Actor.passThrough(compActor, eveActor, true, state))
    assert(compActor.bIgnoreCharacterCollision and compActor.bDisableLocationFromOverlapCollision and compActor.bDisableMoveCollisionOverlap)
    assert(ignored[1].on and ignored[2].on and ignored[3].on and chanResp[1] == 0 and chanResp[2] == 0)
    -- Combat solid mode restores global character collision flags against enemies while keeping EVE ignores active.
    assert(Actor.passThrough(compActor, eveActor, true, state, true))
    assert(not compActor.bIgnoreCharacterCollision and not compActor.bDisableLocationFromOverlapCollision and not compActor.bDisableMoveCollisionOverlap)
    assert(ignored[1].on and ignored[2].on and ignored[3].on and chanResp[1] == 0 and chanResp[2] == 0)
    assert(Actor.passThrough(compActor, eveActor, true, state, false))
    assert(compActor.bIgnoreCharacterCollision and compActor.bDisableLocationFromOverlapCollision and compActor.bDisableMoveCollisionOverlap)
    assert(Actor.passThrough(compActor, eveActor, false, state))
    assert(not compActor.bIgnoreCharacterCollision and not compActor.bDisableLocationFromOverlapCollision and not compActor.bDisableMoveCollisionOverlap)
    assert(not ignored[1].on and not ignored[2].on and not ignored[3].on and chanResp[1] == 2 and chanResp[2] == 2)

    -- Releasing pass-through after the old EVE pawn is already invalid still restores the companion's own flags/channels.
    local deadEveState = {}
    assert(Actor.passThrough(compActor, eveActor, true, deadEveState))
    assert(compActor.bIgnoreCharacterCollision and chanResp[1] == 0 and chanResp[2] == 0)
    eveRoot.invalid = true
    assert(Actor.passThrough(compActor, eveActor, false, deadEveState))
    assert(not compActor.bIgnoreCharacterCollision and not compActor.bDisableLocationFromOverlapCollision
        and not compActor.bDisableMoveCollisionOverlap and chanResp[1] == 2 and chanResp[2] == 2)

    -- Unloaded Squad Blueprint class paths never hook /Script/SB.SBCharacter on FAsyncLoadingThread;
    -- they use an unhooked game-thread buffer first and promote to a class-specific hook once loaded.
    local watchHooks, classLoaded = {}, false
    local unloadedEnv = {
        StaticFindObject = function(path) return classLoaded and object({}) or nil end,
        FindAllOf = function() return {} end,
        NotifyOnNewObject = function(path, fn) watchHooks[path] = fn end,
    }
    local unloadedWatcher = Actor.new(unloadedEnv)
    local unloadedDef = {classPath = "/Game/Unloaded/CH_Unloaded.CH_Unloaded_C", className = "CH_Unloaded_C"}
    local fallbackBuf = assert(unloadedWatcher:watchSpawn(unloadedDef, {X = 0, Y = 0, Z = 0}))
    assert(fallbackBuf.unhooked and not watchHooks[unloadedDef.classPath] and not watchHooks["/Script/SB.SBCharacter"])
    classLoaded = true
    local closePooled = object({GetAddress = function() return 999 end, K2_GetActorLocation = function() return {X = 10, Y = 0, Z = 0} end})
    unloadedWatcher:rememberSpawn(fallbackBuf, closePooled)
    assert(watchHooks[unloadedDef.classPath] and not watchHooks["/Script/SB.SBCharacter"] and not fallbackBuf.unhooked)
    unloadedWatcher:finishSpawn(unloadedDef, fallbackBuf)
    local nextBuf = assert(unloadedWatcher:watchSpawn(unloadedDef, {X = 0, Y = 0, Z = 0}))
    assert(not nextBuf.unhooked and #nextBuf == 1 and nextBuf[1] == closePooled)
    unloadedWatcher:finishSpawn(unloadedDef, nextBuf)

    local world = object({GetAddress = function() return 77 end})
    local eve = object({GetAddress = function() return 1 end, GetWorld = function() return world end,
        GetActorBottomLocation = function() return {X = 0, Y = 0, Z = 0} end})
    local foe = object({GetAddress = function() return 2 end, GetWorld = function() return world end, Tags = {},
        pos = {X = 1900, Y = 0, Z = 0}, GetActorBottomLocation = function(self) return self.pos end})
    local ally = object({GetAddress = function() return 3 end, GetWorld = function() return world end,
        GetActorBottomLocation = function() return {X = 200, Y = 0, Z = 0} end,
        GetController = function() return object({LineOfSightTo = function() return true end}) end,
        GetLockOnTargetCharacter = function() return foe end})
    local checker = Actor.new({StaticFindObject = function() return object({NavigationRaycast = function() return false end}) end})
    checker:resolveNavigation()
    local entry, ctx = {actor = ally}, {pawn = eve, worldKey = "77"}
    checker:beginNavigationPump("77")
    local barrier, hasEnemy = checker:lockBarrier(entry, ctx, 1, false)
    assert(barrier == "leash" and not hasEnemy, "19m target outside combat exceeds 18m leash")
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 2, true)
    assert(barrier == nil and hasEnemy == true, "19m target in combat is within 30m leash")
    foe.pos = {X = 3100, Y = 0, Z = 0}
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 3, true)
    assert(barrier == "leash" and not hasEnemy, "31m target in combat exceeds 30m leash")

    -- An airborne Boss companion executing an aerial leap (6m up) must not veto a grounded foe on EVE's floor as 'floor'.
    foe.pos = {X = 400, Y = 0, Z = 0}
    ally.CharacterMovement = object({IsMovingOnGround = function() return false end})
    ally.GetActorBottomLocation = function() return {X = 200, Y = 0, Z = 650} end
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 4, true)
    assert(barrier == nil and hasEnemy == true, "airborne Boss leap must not trigger false floor veto")

    -- A newly acquired distant or hidden target is evaluated immediately without waiting out the 0.5 s same-target throttle.
    local distantFoe = object({GetAddress = function() return 99 end, GetWorld = function() return world end, Tags = {},
        pos = {X = 4500, Y = 0, Z = 0}, GetActorBottomLocation = function(self) return self.pos end})
    ally.GetLockOnTargetCharacter = function() return distantFoe end
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 4.1, false)
    assert(barrier == "leash" and not hasEnemy, "new distant target must be vetoed on the very first survey")
    distantFoe.pos = {X = 400, Y = 0, Z = 0}
    distantFoe.bHidden = true
    local hiddenFoe = object({GetAddress = function() return 100 end, GetWorld = function() return world end, Tags = {},
        bHidden = true, GetActorBottomLocation = function() return {X = 400, Y = 0, Z = 0} end})
    ally.GetLockOnTargetCharacter = function() return hiddenFoe end
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 4.2, false)
    assert(barrier == "hidden" and not hasEnemy, "pooled hidden targets must never count as valid combat locks")

    -- Companion-to-foe distance > 4600 triggers "leash" even when EVE is within 3000 so Follow and SC_Tree (4800) never enter a chase dead-zone.
    local flankFoe = object({GetAddress = function() return 101 end, GetWorld = function() return world end, Tags = {},
        pos = {X = 2800, Y = 0, Z = 0}, GetActorBottomLocation = function(self) return self.pos end})
    ally.GetActorBottomLocation = function() return {X = -2000, Y = 0, Z = 0} end
    ally.GetLockOnTargetCharacter = function() return flankFoe end
    checker:beginNavigationPump("77")
    barrier, hasEnemy = checker:lockBarrier(entry, ctx, 4.3, true)
    assert(barrier == "leash" and not hasEnemy, "48m companion-to-foe gap must veto as leash so Follow closes distance")

    -- cleanScarletVisuals clamps elevated EmissiveBright (> 3.0) back to Scarlet's stock 3.0 baseline
    -- (supporting callable userdata FName), restores transient ScarletMAT_Trans MIDs via Parent & MeshInfoList,
    -- and hides/destroys lingering RimLight/Blink decals via K2_GetComponentsByClass.
    local scalars, setMats, hiddenDecals, destroyedDecals = {}, {}, {}, 0
    local origMat = object({GetFName = function() return "MI_Scarlet_Cloth" end})
    local transParent = object({GetFName = function() return "MI_D_ScarletMAT_Trans_01" end})
    local transMid = object({GetFName = function() return "MaterialInstanceDynamic_2147480001" end, Parent = transParent})
    local rimParent = object({GetFName = function() return "MI_F_ObjDecal_RimLight_01" end})
    local rimMid = object({GetFName = function() return "MaterialInstanceDynamic_2147480002" end, Parent = rimParent})
    local pinkDecal = object({
        GetFName = function() return "DecalComponent_0" end,
        GetDecalMaterial = function() return rimMid end,
        SetVisibility = function(_, v) hiddenDecals[#hiddenDecals + 1] = v end,
        K2_DestroyComponent = function() destroyedDecals = destroyedDecals + 1 end,
    })
    local safeDecal = object({
        GetFName = function() return "BloodDecal" end,
        GetDecalMaterial = function() return origMat end,
        SetVisibility = function() error("must not hide non-glow decal") end,
    })
    local scarletMesh = object({
        SetScalarParameterValueOnMaterials = function(_, param, val) scalars[param:ToString()] = val end,
        GetNumMaterials = function() return 2 end,
        GetMaterial = function(_, idx) return idx == 1 and transMid or origMat end,
        SetMaterial = function(_, idx, mat) setMats[idx] = mat end,
    })
    local currentGlobalEmissive = 8.5
    local decalClassObj = object({})
    local scarletPawn = object({
        Mesh = scarletMesh,
        GetGlobalMaterialScalarParameterValue = function() return currentGlobalEmissive end,
        SetGlobalMaterialScalarParameterValue = function(_, _, v) currentGlobalEmissive = v end,
        K2_GetComponentsByClass = function(_, cls)
            assert(cls == decalClassObj)
            return {GetArrayNum = function() return 2 end, [1] = pinkDecal, [2] = safeDecal}
        end,
        MeshInfoList = {GetArrayNum = function() return 1 end, [1] = {
            MeshComponent = scarletMesh,
            OriginMaterials = {GetArrayNum = function() return 2 end, [1] = origMat, [2] = origMat},
        }},
    })
    local callableUserdataFName = setmetatable({}, {__call = function(_, s) return {ToString = function() return s end} end})
    assert(Actor.cleanScarletVisuals(scarletPawn, {
        FName = callableUserdataFName,
        StaticFindObject = function(p) return p == "/Script/Engine.DecalComponent" and decalClassObj or nil end,
    }))
    assert(currentGlobalEmissive == 3.0 and scalars.EmissiveBright == 3.0 and setMats[1] == origMat
        and setMats[0] == nil and #hiddenDecals == 1 and hiddenDecals[1] == false and destroyedDecals == 1)

    -- setUntargetableFlag snapshots and restores bDisableLockonTarget cleanly.
    local lockActor = object({bDisableLockonTarget = false})
    local lockState = {}
    assert(Actor.setUntargetableFlag(lockActor, true, lockState) and lockActor.bDisableLockonTarget == true)
    assert(Actor.setUntargetableFlag(lockActor, false, lockState) and lockActor.bDisableLockonTarget == false)

    -- Actor.destroy releases WorldSettings-owned attached Niagara/Audio components and attached child prop actors
    -- while never touching attached Pawns (e.g. synced animations) or self-owned skeletal meshes.
    local destroyTarget
    local worldSettingsOwner = object({GetAddress = function() return 5000 end, IsA = function(_, cls) return cls and cls.name == "WorldSettings" end})
    local otherPawnOwner = object({GetAddress = function() return 6000 end, IsA = function(_, cls) return cls and cls.name == "Pawn" end})
    local fxEvents, propDestroyed = {}, false
    local attachedProp = object({
        GetAddress = function() return 7000 end,
        IsA = function() return false end,
        GetAttachParentActor = function() return destroyTarget end,
        SetActorHiddenInGame = function() end,
        K2_DestroyActor = function() propDestroyed = true; return true end,
    })
    local worldAuraFx
    worldAuraFx = object({
        GetOwner = function() return worldSettingsOwner end,
        Deactivate = function() fxEvents.deactivated = true end,
        SetRenderingEnabled = function(_, v) fxEvents.render = v end,
        SetVisibility = function(_, v) fxEvents.vis = v end,
        ReleaseToPool = function() fxEvents.pooled = true end,
        IsVisible = function() return true end,
        K2_DestroyComponent = function(_, arg) fxEvents.destroyedWithSelf = (arg == worldAuraFx) end,
    })
    local pawnChildComp = object({
        GetOwner = function() return otherPawnOwner end,
        Deactivate = function() error("must never deactivate another Pawn's component") end,
    })
    local propRootComp = object({
        GetOwner = function() return attachedProp end,
        Deactivate = function() fxEvents.propCompDeactivated = true end,
        IsVisible = function() return false end,
        IsActive = function() return false end,
    })
    local selfMeshComp = object({
        GetOwner = function() return destroyTarget end,
        Deactivate = function() error("must not deactivate self-owned mesh before K2_DestroyActor") end,
        GetNumChildrenComponents = function() return 3 end,
        GetChildComponent = function(_, idx)
            if idx == 0 then return worldAuraFx end
            if idx == 1 then return pawnChildComp end
            return propRootComp
        end,
    })
    local rootCapsule = object({
        GetOwner = function() return destroyTarget end,
        GetNumChildrenComponents = function() return 1 end,
        GetChildComponent = function() return selfMeshComp end,
    })
    local actorDestroyed = false
    destroyTarget = object({
        GetAddress = function() return 4000 end,
        K2_GetRootComponent = function() return rootCapsule end,
        K2_DestroyActor = function() actorDestroyed = true; return true end,
    })
    assert(Actor.destroy(destroyTarget, {
        StaticFindObject = function(p)
            if p == "/Script/Engine.Pawn" then return object({name = "Pawn"}) end
            if p == "/Script/Engine.WorldSettings" then return object({name = "WorldSettings"}) end
        end,
    }))
    -- Fix IsA mock check with real class objects:
    assert(actorDestroyed and fxEvents.deactivated and fxEvents.render == false and fxEvents.vis == false
        and fxEvents.pooled and fxEvents.destroyedWithSelf and propDestroyed)
end
