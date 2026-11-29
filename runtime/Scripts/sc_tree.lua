-- install(actor, definition, stance, uid, skills) builds and starts a
-- verified native tree in the current game-thread callback. Returns true or
-- nil and a reason. Pass only audited skills and the effective stance.
-- installNative(actor, tree) starts an already resolved game tree as-is.

local Roster = require("sc_roster")
local Tree = {}
local SERIAL_KEY = "__StellarCompanionsTreeSerial"
local TARGET = 1
local HP = 1
local MAX_HP = 2
local DUMMY_HP = 10
local BOSS_FINISHER_MAX_HP = 25000
local BOSS_FINISHER_HP_RATE = 2.5
local NOT_TARGETED = "NotTargeted_Infinite"
local NOT_TARGETED_DISPEL = "NotTargeted_Dispel"
local NO_DAMAGE_NO_HIT = "NoDamageNoHitImmuneAbnormal_Infinite"
local NO_DAMAGE_NO_HIT_DISPEL = "NoDamageNoHitImmuneAbnormal_Dispel"
local TARGET_POLICY_TOKEN_KEY = "SC_TargetPolicyToken"
local NOT_EQUAL = 1
local AT_MOST, ABOVE, AT_LEAST = 3, 4, 5
local CHASE_RANGE = 4800
local HEAVY_SKILLS = {
    M_Raven_BurstAreaSlash = true,
    M_Scarlet_KickStamp = true,
    M_Scarlet_JumpStampSlash = true,
    M_Scarlet_BlinkCut = true,
    M_Tachy_FlyStamp = true,
}
local DASH_TIMER = "SC_Timer_Dash"
local DASH_INITIALIZED = "SC_DashInitialized"
local paths = {
    tree = "/Script/AIModule.BehaviorTree",
    selector = "/Script/AIModule.BTComposite_Selector",
    sequence = "/Script/AIModule.BTComposite_Sequence",
    controller = "/Script/SB.SBAIController",
    brain = "/Script/SB.SBBehaviorTreeComponent",
    detect = "/Script/SB.SBBTTask_SbDetectTarget",
    move = "/Script/SB.SBBTTask_SbMoveToTarget",
    skill = "/Script/SB.SBBTTask_SbUseSkill",
    wait = "/Script/SB.SBBTTask_SbWait",
    waitRandom = "/Script/SB.SBBTTask_SbWaitTimeRandom",
    alive = "/Script/SB.SBBTDecorator_SbIsAlive",
    distance = "/Script/SB.SBBTDecorator_SbDistanceToTarget",
    random = "/Script/SB.SBBTDecorator_SbRandom",
    stat = "/Script/SB.SBBTDecorator_SbCheckActorStat",
    effect = "/Script/SB.SBBTTask_SbUseEffect",
    relation = "/Script/SB.SBBTDecorator_SbCheckTarget",
    timer = "/Script/SB.SBBTDecorator_SbUseableTime",
    resetTimer = "/Script/SB.SBBTTask_SbUseableTimeReset",
    blackboardCheck = "/Script/SB.SBBTDecorator_SbBlackboard",
    blackboardSet = "/Script/SB.SBBTTask_SbBlackboard",
}
local CLASS_CACHE_KEY = "__StellarCompanionsTreeClasses"
local classes
local ownedTrees = setmetatable({}, {__mode = "k"})

local function valid(object)
    return object ~= nil and object:IsValid() == true
end

local function checkObject(object, label)
    assert(valid(object), "Invalid " .. label)
    return object
end

local function sameObject(actual, expected)
    if not valid(actual) or not valid(expected) then return false end
    local address = actual:GetAddress()
    return address ~= nil and address ~= 0 and address == expected:GetAddress()
end

local function text(value)
    if type(value) == "string" then return value end
    if value ~= nil then return value:ToString() end
end

local function nativeClass(kind)
    if not classes then
        local shared = rawget(_G, CLASS_CACHE_KEY)
        if type(shared) == "table" and shared.finder == StaticFindObject and type(shared.classes) == "table" then
            classes = shared.classes
            for key, path in pairs(paths) do
                if not valid(classes[key]) then
                    local ok, value = pcall(StaticFindObject, path)
                    classes[key] = ok and value or nil
                end
            end
        else
            -- These are native classes in the already loaded AI and SB packages.
            -- Warm both branches on the initial install, including passive trees.
            classes = {}
            for key, path in pairs(paths) do
                local ok, value = pcall(StaticFindObject, path)
                if ok then classes[key] = value end
            end
            rawset(_G, CLASS_CACHE_KEY, {finder = StaticFindObject, classes = classes})
        end
    end
    return checkObject(classes[kind], paths[kind])
end

local function construct(kind, outer, name, fields)
    local class = nativeClass(kind)
    checkObject(outer, name .. " outer")
    local object = checkObject(StaticConstructObject(class, outer, FName(name)), name)
    assert(sameObject(object:GetClass(), class), name .. " class readback mismatch")
    for key, value in pairs(fields or {}) do
        checkObject(object, name)[key] = key == "KeyName" and FName(value) or value
        local readback = checkObject(object, name)[key]
        if key == "KeyName" then readback = text(readback) end
        -- The UE float fields round to single precision.
        local approximate = math.type(value) == "float" and type(readback) == "number"
            and math.abs(readback - value) < 0.00001
        assert(readback == value or approximate, name .. "." .. key .. " readback mismatch")
    end
    return object
end

local function appendChild(parent, index, field, node, decorators)
    local children = checkObject(checkObject(parent, "composite").Children, "Children array")
    children[index] = { [field] = checkObject(node, "child node") }
    children = checkObject(checkObject(parent, "composite").Children, "Children array")
    assert(children:GetArrayNum() == index, "Children count readback mismatch")
    local child = checkObject(children[index], "child struct")
    assert(child:IsMappedToObject(), "Child struct has no backing memory")
    assert(sameObject(child[field], node), field .. " readback mismatch")
    local array = checkObject(child.Decorators, "Decorators array")
    assert(array:GetArrayNum() == 0, "Initial Decorators count readback mismatch")
    for slot, decorator in ipairs(decorators or {}) do
        -- UE4SS ignores Decorators supplied in the child table. Write each
        -- slot through the mapped child struct after inserting the child.
        checkObject(array, "Decorators array")[slot] = checkObject(decorator, "decorator")
        array = checkObject(checkObject(child, "child struct").Decorators, "Decorators array")
        assert(array:GetArrayNum() == slot, "Decorators count readback mismatch")
        assert(sameObject(array[slot], decorator), "Decorator readback mismatch")
    end
end

local function setSingleName(node, field, value, asFName)
    local names = checkObject(checkObject(node, field .. " node")[field], field .. " array")
    names[1] = asFName and FName(value) or value
    names = checkObject(checkObject(node, field .. " node")[field], field .. " array")
    assert(names:GetArrayNum() == 1 and text(names[1]) == value, field .. " readback mismatch: " .. value)
end

local function targetGuards(tree, name, hpComparison, maxRange, minRange)
    local guards = {
        -- Stock M_Skulling_AI and M_Antlion_AI use this decorator with Enemy (2).
        construct("relation", tree, name .. "Enemy", {TargetRelation = 2}),
        construct("alive", tree, name .. "Alive", { ActorType = TARGET, CheckType = 0 }),
        construct("stat", tree, name .. "MaxHP", {
            ActorType = TARGET, CheckStat = MAX_HP, CheckValue = DUMMY_HP,
            CompareOP = hpComparison, bRateValue = false,
        }),
    }
    if maxRange then
        guards[#guards + 1] = construct("distance", tree, name .. "Near", {
            Distance = maxRange, CompareOP = AT_MOST, bSubTarget = false,
        })
    end
    if minRange then
        guards[#guards + 1] = construct("distance", tree, name .. "Far", {
            Distance = minRange, CompareOP = AT_LEAST, bSubTarget = false,
        })
    end
    return guards
end

local function moveToTarget(tree, name, approach)
    return construct("move", tree, name, {
        MoveState = 2, DistanceOfApproach = approach, bSubTarget = false,
        bIgnoreDistanceOfApproachWhenBlocking = true, bCheckBrokenPath = false, bBackgroundTask = false,
    })
end

local function useSkill(tree, name, skill, postStep)
    local hit = construct("skill", tree, name, {
        bUseSkillCommand = true, SkillComboType = 1, bSubTarget = false, bAutoTarget = false, bUsePostStep = postStep,
    })
    setSingleName(hit, "SkillName", skill)
    return hit
end

local function waitAfterAttack(tree, name, fallback, definition, reduceImpact)
    local minTime, maxTime
    if reduceImpact == true then
        local boss = definition and definition.boss == true
        minTime = boss and 0.85 or 0.45
        maxTime = boss and 1.55 or 0.90
    else
        minTime = fallback and 0.15 or 0.08
        maxTime = fallback and 0.35 or 0.2
    end
    return construct("waitRandom", tree, name, {
        MinTime = minTime, MaxTime = maxTime, bReturnSucceeded = true,
    })
end

local function approvedGroups(definition, skills, reduceImpact)
    local approved = {}
    for _, skill in ipairs(skills) do
        assert(type(skill) == "string" and skill ~= "", "Invalid audited skill name")
        approved[skill] = true
    end

    local combat = definition.combat
    local groups = {}
    if combat then
        for _, group in ipairs(combat.groups) do
            local names = {}
            for _, skill in ipairs(group.skills) do
                if not approved[skill] then break end
                names[#names + 1] = skill
            end
            if #names > 0 then
                local weight = group.weight
                if reduceImpact == true and #names == 1 and HEAVY_SKILLS[names[1]] then
                    weight = math.max(2, math.floor(weight / 2))
                end
                groups[#groups + 1] = { skills = names, range = group.range, weight = weight }
            end
        end
    end
    local dash = combat and combat.dash
    local fallback = #groups == 0
    if fallback then
        local range = math.max(580, (combat and combat.approach or 200) + 380)
        for _, skill in ipairs(definition.skills or skills) do
            if approved[skill] and (not dash or skill ~= dash.skill) then
                groups[#groups + 1] = { skills = {skill}, range = range, weight = 1 }
            end
        end
    end
    return groups, dash and approved[dash.skill] and dash, fallback
end

local function buildMelee(tree, approach, groups, fallback, holding, definition, reduceImpact)
    local melee = construct("sequence", tree, "SC_Melee")
    local first = 1
    if not holding then
        appendChild(melee, first, "ChildTask", moveToTarget(tree, "SC_MoveEnemy", approach),
            targetGuards(tree, "SC_MoveEnemy", ABOVE, CHASE_RANGE))
        first = first + 1
    end

    local selector = construct("selector", tree, "SC_Skills")
    local remainingWeight = 0
    for _, group in ipairs(groups) do remainingWeight = remainingWeight + group.weight end
    for i, group in ipairs(groups) do
        local name = "SC_Combo_" .. i
        local sequence = construct("sequence", tree, name)
        for j, skill in ipairs(group.skills) do
            local hitName = name .. "_" .. j
            local hit = useSkill(tree, hitName, skill, j < #group.skills)
            appendChild(sequence, j, "ChildTask", hit, targetGuards(tree, hitName, ABOVE, group.range))
        end
        local option, guards = sequence, nil
        if i < #groups then
            -- Weight this choice relative to the branches the selector can still try.
            local chance = math.floor(100 * group.weight / remainingWeight + 0.5)
            guards = { construct("random", tree, name .. "Random", {
                RandomRange = 100, CheckValue = chance, CompareOP = AT_MOST,
            }) }
            if not fallback then
                -- Once selected, an interrupted combo ends the round instead of starting another.
                option = construct("selector", tree, name .. "Choice")
                appendChild(option, 1, "ChildComposite", sequence)
                appendChild(option, 2, "ChildTask", construct("wait", tree, name .. "End", {
                    WaitTime = 0, bReturnSucceeded = true,
                }))
            end
        end
        appendChild(selector, i, "ChildComposite", option, guards)
        remainingWeight = remainingWeight - group.weight
    end
    appendChild(melee, first, "ChildComposite", selector)
    appendChild(melee, first + 1, "ChildTask", waitAfterAttack(tree, "SC_MeleeWait", fallback, definition, reduceImpact))
    return melee
end

local function appendDash(tree, targets, dash, firstSlot, definition, reduceImpact, dashToken)
    -- The stock Tachy tree seeds the timer once and lets the availability
    -- decorator use the cycle value on later visits. Use a per-uid token with
    -- NotEqual (1) so pooled Blackboard reuse re-seeds the timer cleanly.
    local token = dashToken or 1
    local setup = construct("sequence", tree, "SC_DashSetup")
    appendChild(setup, 1, "ChildTask", construct("resetTimer", tree, "SC_DashReset", {
        KeyName = DASH_TIMER, SetInitialTimeValue = dash.first_delay, SetCycleTimeValue = dash.cooldown,
    }))
    appendChild(setup, 2, "ChildTask", construct("blackboardSet", tree, "SC_DashSetInitialized", {
        KeyName = DASH_INITIALIZED, VarType = 0, IntValue = token, bAdditive = false, bReturnSucceeded = true,
    }))
    local setupGuards = targetGuards(tree, "SC_DashSetup", ABOVE, CHASE_RANGE)
    setupGuards[#setupGuards + 1] = construct("blackboardCheck", tree, "SC_DashCheckInitialized", {
        KeyName = DASH_INITIALIZED, ActorType = 0, CompareOP = NOT_EQUAL, VarType = 0, IntValue = token,
    })
    appendChild(targets, firstSlot, "ChildComposite", setup, setupGuards)

    local sequence = construct("sequence", tree, "SC_Dash")
    -- Stop well inside dash.max_range so AcceptanceRadius + capsule radii never leave
    -- the companion outside the SC_DashHit <= dash.max_range decorator.
    local approach = math.min(dash.max_range - 180, dash.min_range + 80)
    appendChild(sequence, 1, "ChildTask", moveToTarget(tree, "SC_MoveForDash", approach),
        targetGuards(tree, "SC_MoveForDash", ABOVE, CHASE_RANGE, dash.min_range))
    local guards = targetGuards(tree, "SC_DashHit", ABOVE, dash.max_range, dash.min_range)
    appendChild(sequence, 2, "ChildTask", useSkill(tree, "SC_DashHit", dash.skill, false), guards)
    appendChild(sequence, 3, "ChildTask", waitAfterAttack(tree, "SC_DashWait", false, definition, reduceImpact))
    local gate = targetGuards(tree, "SC_DashGate", ABOVE, CHASE_RANGE, dash.min_range)
    gate[#gate + 1] = construct("timer", tree, "SC_DashCanApproach", { KeyName = DASH_TIMER })
    appendChild(targets, firstSlot + 1, "ChildComposite", sequence, gate)
end

local function detectEnemy(tree, name, order)
    local node = construct("detect", tree, name, {
        bEnemy = true, bAlly = false, bDead = false, bComa = false,
        bSubTarget = false, FindOP = order, TargetCancel = 0,
    })
    setSingleName(node, "NoneEffectAliasArray", NOT_TARGETED, true)
    return node
end

local function buildFight(tree, definition, skills, holding, reduceImpact, dashToken)
    local groups, dash, fallback = approvedGroups(definition, skills, reduceImpact)
    if holding then dash = nil end
    if #groups == 0 and not dash then return nil end
    local fight = construct("sequence", tree, "SC_Fight")
    appendChild(fight, 1, "ChildTask", detectEnemy(tree, "SC_DetectEnemy", 0))

    -- Invisible level helper dummies (MaxHP <= 10) receive NotTargeted_Infinite
    -- so the nearest-enemy detector skips them on the next round; include a 0.25s wait
    -- so an effect-immune helper dummy can never spin the tree in 0.0s.
    local targets = construct("selector", tree, "SC_Targets")
    local ignoreSeq = construct("sequence", tree, "SC_IgnoreDummySeq")
    local ignore = construct("effect", tree, "SC_IgnoreDummy", { bSelfActor = false, bSubTarget = false })
    setSingleName(ignore, "EffectAlias", NOT_TARGETED)
    appendChild(ignoreSeq, 1, "ChildTask", ignore)
    appendChild(ignoreSeq, 2, "ChildTask", construct("wait", tree, "SC_IgnoreDummyWait", {
        WaitTime = 0.25, bReturnSucceeded = true,
    }))
    appendChild(targets, 1, "ChildComposite", ignoreSeq, targetGuards(tree, "SC_IgnoreDummy", AT_MOST))

    -- Yield the final sliver on Bosses (MaxHP >= 25000, HP <= 2.5%) so companions never
    -- hit-stun or interrupt MinimumHP / Immortal / FinishReady QTE finishers (such as
    -- Desert Stalker in Boss Challenge / Rematch).
    local yieldFinisher = construct("wait", tree, "SC_YieldFinisher", {
        WaitTime = 0.25, bReturnSucceeded = true,
    })
    appendChild(targets, 2, "ChildTask", yieldFinisher, {
        construct("relation", tree, "SC_YieldFinisherEnemy", {TargetRelation = 2}),
        construct("alive", tree, "SC_YieldFinisherAlive", {ActorType = TARGET, CheckType = 0}),
        construct("stat", tree, "SC_YieldFinisherBossHP", {
            ActorType = TARGET, CheckStat = MAX_HP, CheckValue = BOSS_FINISHER_MAX_HP,
            CompareOP = AT_LEAST, bRateValue = false,
        }),
        construct("stat", tree, "SC_YieldFinisherLowHP", {
            ActorType = TARGET, CheckStat = HP, CheckValue = BOSS_FINISHER_HP_RATE,
            CompareOP = AT_MOST, bRateValue = true,
        }),
    })
    local nextSlot = 3
    if dash then
        appendDash(tree, targets, dash, nextSlot, definition, reduceImpact, dashToken)
        nextSlot = nextSlot + 2
    end
    if #groups > 0 then
        local approach = definition.combat and definition.combat.approach or 200
        local meleeGuards
        if holding then
            local maxRange = 0
            for _, g in ipairs(groups) do
                if g.range > maxRange then maxRange = g.range end
            end
            meleeGuards = targetGuards(tree, "SC_MeleeHold", ABOVE, maxRange)
        end
        appendChild(targets, nextSlot, "ChildComposite",
            buildMelee(tree, approach, groups, fallback, holding, definition, reduceImpact), meleeGuards)
    end
    appendChild(fight, 2, "ChildComposite", targets)
    return fight
end

local function companionBrain(actor)
    local controller = checkObject(checkObject(actor, "companion"):GetController(), "companion controller")
    assert(controller:IsA(nativeClass("controller")), "Expected an SBAIController")
    local brain = checkObject(checkObject(actor, "companion").BrainComponent, "companion brain")
    assert(brain:IsA(nativeClass("brain")), "Expected the companion's SBBehaviorTreeComponent")
    return controller, brain
end

local function start(controller, brain, tree)
    checkObject(controller, "companion controller").BrainComponent = checkObject(brain, "companion brain")
    assert(sameObject(checkObject(controller, "companion controller").BrainComponent, brain),
        "BrainComponent readback mismatch")
    assert(checkObject(controller, "companion controller"):RunBehaviorTree(checkObject(tree, "tree")) == true,
        "RunBehaviorTree failed")
    return true
end

local function appendSelfEffect(tree, sequence, slot, name, effectAlias)
    local try = construct("selector", tree, name .. "Try")
    local selfEffect = construct("effect", tree, name, { bSelfActor = true, bSubTarget = false })
    setSingleName(selfEffect, "EffectAlias", effectAlias)
    appendChild(try, 1, "ChildTask", selfEffect)
    appendChild(try, 2, "ChildTask", construct("wait", tree, name .. "Done", {
        WaitTime = 0, bReturnSucceeded = true,
    }))
    appendChild(sequence, slot, "ChildComposite", try)
end

local function appendTargetPolicy(tree, root, slot, untargetable, policyToken)
    local token = policyToken or (untargetable and 1 or 2)
    local damageAlias = untargetable and NO_DAMAGE_NO_HIT or NO_DAMAGE_NO_HIT_DISPEL
    local targetAlias = untargetable and NOT_TARGETED or NOT_TARGETED_DISPEL
    local sequence = construct("sequence", tree, "SC_TargetPolicy")
    appendSelfEffect(tree, sequence, 1, "SC_SelfDamagePolicy", damageAlias)
    appendSelfEffect(tree, sequence, 2, "SC_SelfTargetEffect", targetAlias)
    appendChild(sequence, 3, "ChildTask", construct("blackboardSet", tree, "SC_SetTargetPolicy", {
        KeyName = TARGET_POLICY_TOKEN_KEY, VarType = 0, IntValue = token, bAdditive = false, bReturnSucceeded = true,
    }))
    appendChild(root, slot, "ChildComposite", sequence, {
        construct("blackboardCheck", tree, "SC_CheckTargetPolicy", {
            KeyName = TARGET_POLICY_TOKEN_KEY, ActorType = 0, CompareOP = NOT_EQUAL, VarType = 0, IntValue = token,
        }),
    })
end

local function nextSerial()
    local serial = ((rawget(_G, SERIAL_KEY) or 0) % 100000000) + 1
    rawset(_G, SERIAL_KEY, serial)
    return serial
end

local function install(actor, definition, stance, uid, skills, untargetable, reduceImpact)
    local holding = stance == "guard"
    local combat = holding or stance == "assist" or stance == "retaliate"
    assert(combat or stance == "passive", "Invalid tree stance")
    assert(not combat or type(skills) == "table" and #skills > 0, "Combat tree needs audited skills")
    assert(type(uid) == "string" and uid ~= "" or type(uid) == "number", "Invalid companion uid")
    assert(untargetable == nil or type(untargetable) == "boolean", "Invalid untargetable flag")
    assert(reduceImpact == nil or type(reduceImpact) == "boolean", "Invalid reduceImpact flag")

    local controller, brain = companionBrain(actor)
    local cache = ownedTrees[actor] or {}
    ownedTrees[actor] = cache
    local sensing = not combat and definition and definition.canSense == true
    local kind = holding and "guard" or combat and "combat" or sensing and "sense" or "passive"
    if not sameObject(cache.controller, controller) or cache.uid ~= uid
        or cache.skills ~= skills or cache.untargetable ~= untargetable or cache.reduceImpact ~= reduceImpact then
        local uidOrCtrlChanged = not sameObject(cache.controller, controller) or cache.uid ~= uid
        local policyChanged = uidOrCtrlChanged or cache.untargetable ~= untargetable
        cache.passive, cache.sense, cache.combat, cache.guard, cache.current = nil, nil, nil, nil, nil
        cache.controller, cache.uid, cache.skills = controller, uid, skills
        cache.untargetable, cache.reduceImpact = untargetable, reduceImpact
        if uidOrCtrlChanged or not cache.dashToken then cache.dashToken = nextSerial() end
        if policyChanged or not cache.policyToken then cache.policyToken = nextSerial() end
    end
    local previous = cache[kind]
    if valid(previous) then
        if cache.current == kind and sameObject(cache.brain, brain) and brain.IsRunning and brain:IsRunning() then return true end
        local restarted = start(controller, brain, previous)
        cache.current, cache.brain = kind, brain
        return restarted
    end
    local serial = nextSerial()
    local tree = construct("tree", controller, "SC_Tree_" .. tostring(uid) .. "_" .. serial)
    local root = construct("selector", tree, "SC_Root")
    local idleIndex = 1
    if untargetable ~= nil then
        appendTargetPolicy(tree, root, idleIndex, untargetable, cache.policyToken)
        idleIndex = idleIndex + 1
    end
    if combat then
        local fight = buildFight(tree, definition, Roster.playableSkills(definition, skills), holding, reduceImpact, cache.dashToken)
        assert(fight or holding, "No complete audited attack can start from this stance")
        if fight then
            appendChild(root, idleIndex, "ChildComposite", fight)
            idleIndex = idleIndex + 1
        end
    elseif sensing then
        local sense = construct("sequence", tree, "SC_Sense")
        appendChild(sense, 1, "ChildTask", detectEnemy(tree, "SC_SenseEnemy", 0))
        appendChild(sense, 2, "ChildTask", construct("wait", tree, "SC_SenseWait", {
            WaitTime = 0.25, bReturnSucceeded = true,
        }))
        appendChild(root, idleIndex, "ChildComposite", sense)
        idleIndex = idleIndex + 1
    end
    appendChild(root, idleIndex, "ChildTask", construct("wait", tree, "SC_Idle", {
        WaitTime = 0.1, bReturnSucceeded = true,
    }))
    checkObject(tree, "tree").RootNode = checkObject(root, "root node")
    assert(sameObject(checkObject(tree, "tree").RootNode, root), "RootNode readback mismatch")

    -- No graph writes follow attachment. Starting within this callback keeps
    -- the native behavior tree manager from losing the new tree to GC.
    start(controller, brain, tree)
    cache[kind], cache.current, cache.brain = tree, kind, brain
    return true
end

function Tree.install(actor, definition, stance, uid, skills, untargetable, reduceImpact)
    local ok, result = pcall(install, actor, definition, stance, uid, skills, untargetable, reduceImpact)
    if ok then return result end
    return nil, tostring(result)
end

function Tree.installNative(actor, tree)
    if ownedTrees[actor] then ownedTrees[actor].current = nil end
    local ok, result = pcall(function()
        assert(checkObject(tree, "native tree"):IsA(nativeClass("tree")), "Expected a BehaviorTree")
        local controller, brain = companionBrain(actor)
        return start(controller, brain, tree)
    end)
    if ok then return result end
    return nil, tostring(result)
end

return Tree
