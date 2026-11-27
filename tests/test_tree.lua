package.path = "runtime/Scripts/?.lua;" .. package.path

local Roster = require("sc_roster")

local function fixture(broken)
    package.loaded.sc_tree = nil
    local f = { classes = {}, nodes = {}, events = {}, lookups = 0, starts = 0, unsafe = 0 }
    local serial = 0
    local function object(fields, onWrite)
        serial = serial + 1
        local address = serial
        fields.live = true
        fields.IsValid = function() return fields.live end
        fields.GetAddress = function() return address end
        fields.GetClass = function() return fields.class end
        fields.IsA = function(_, expected) return fields.class == expected end
        return setmetatable({}, {
            __index = function(_, key)
                if not fields.live and key ~= "IsValid" then
                    f.unsafe = f.unsafe + 1
                    error("Read on invalid object")
                end
                return fields[key]
            end,
            __newindex = function(_, key, value)
                if not fields.live and key ~= "live" then
                    f.unsafe = f.unsafe + 1
                    error("Write on invalid object")
                end
                if not onWrite or onWrite(key, value) then fields[key] = value end
            end,
        })
    end

    local function array(write, unavailable)
        local items = {}
        return setmetatable({}, {
            __index = function(_, i)
                if i == "IsValid" then return function() return not unavailable end end
                assert(not unavailable, "Read from invalid array")
                if i == "GetArrayNum" then return function() return #items end end
                assert(type(i) == "number" and i >= 1 and i <= #items, "Invalid array read")
                return items[i]
            end,
            __newindex = function(_, i, value)
                assert(not unavailable, "Write to invalid array")
                assert(i == #items + 1, "Expected one-based append")
                local converted = write(value)
                if converted ~= nil then items[i] = converted end
            end,
        })
    end

    local function name(value)
        return { ToString = function() return value end }
    end
    f.object = object

    local function textArray(field, mode, isFName)
        return array(function(value)
            f.events[#f.events + 1] = field
            if isFName then
                assert(type(value) == "table" and type(value:ToString()) == "string", "Expected FName")
            else
                assert(type(value) == "string", "Expected FString input")
            end
            if broken == mode .. "_count" then return nil end
            if broken == mode .. "_value" then return name("") end
            return isFName and value or name(value)
        end, broken == mode .. "_array")
    end

    FName = name
    StaticFindObject = function(path)
        f.lookups = f.lookups + 1
        if not f.classes[path] then f.classes[path] = object({ path = path }) end
        return f.classes[path]
    end

    f.brain = object({ class = StaticFindObject("/Script/SB.SBBehaviorTreeComponent") })
    f.controller = object({
        class = StaticFindObject("/Script/SB.SBAIController"),
        BrainComponent = object({}),
        RunBehaviorTree = function(self, tree)
            assert(self.BrainComponent == f.brain)
            assert(tree == (f.nativeTree or f.latestTree) and tree.RootNode ~= nil)
            f.events[#f.events + 1] = "RunBehaviorTree"
            f.starts = f.starts + 1
            return broken ~= "run"
        end,
    }, function(key)
        if key == "BrainComponent" then
            f.events[#f.events + 1] = "BrainComponent"
            if broken == "attach" then return false end
        end
        return true
    end)
    f.actor = object({ BrainComponent = f.brain, GetController = function() return f.controller end })
    f.definition = {}
    f.recognized = { "N_TachyNPC_LightAttack01", "N_TachyNPC_LightAttack02", "N_TachyNPC_SlashChain" }
    local lastWrite = function(label) f.events[#f.events + 1] = label end
    StaticConstructObject = function(class, outer, objectName)
        assert(type(objectName) == "table", "Object construction requires FName")
        local label = assert(objectName:ToString())
        assert(label:sub(1, 3) == "SC_")
        assert(class:IsValid() and outer:IsValid())
        local fields = { label = label, class = class, outer = outer }
        if class.path == "/Script/AIModule.BehaviorTree" then
            assert(outer == f.controller)
        else
            assert(outer == f.latestTree)
        end
        if class.path:find("BTComposite_") then
            fields.Children = array(function(value)
                lastWrite("child")
                assert((value.ChildTask == nil) ~= (value.ChildComposite == nil))
                local key = next(value)
                assert(next(value, key) == nil, "Child assignment may contain only the node")
                if broken == "child_count" then return nil end
                local child = {
                    ChildComposite = value.ChildComposite, ChildTask = value.ChildTask,
                    IsMappedToObject = function() return broken ~= "child_mapping" end,
                    Decorators = array(function(decorator)
                        lastWrite("decorator")
                        assert(decorator:IsValid())
                        if broken == "decorator_count" then return nil end
                        if broken == "decorator_value" then return object({}) end
                        return decorator
                    end, broken == "decorator_array"),
                }
                if broken == "child_pointer" then
                    child.ChildTask, child.ChildComposite = nil, nil
                end
                return object(child)
            end, broken == "child_array")
        elseif class.path:find("SbUseSkill") then
            fields.SkillName = textArray("SkillName", "skill")
        elseif class.path:find("SbDetectTarget") then
            fields.NoneEffectAliasArray = textArray("NoneEffectAliasArray", "ignore_effect", true)
        elseif class.path:find("SbUseEffect") then
            fields.EffectAlias = textArray("EffectAlias", "mark_effect")
        end
        if broken == "class" then fields.class = f.brain end
        local node = object(fields, function(key, value)
            lastWrite(key)
            if broken == "scalar" and key == "DistanceOfApproach" then return false end
            if broken == "broken_path" and key == "bCheckBrokenPath" then return false end
            if broken == "root" and key == "RootNode" then return false end
            if key == "KeyName" then
                local text = value:ToString()
                fields[key] = name(broken == "timer_key" and "None" or text)
                return false
            end
            if math.type(value) == "float" then
                fields[key] = string.unpack("f", string.pack("f", value))
                return false
            end
            return true
        end)
        if class.path == "/Script/AIModule.BehaviorTree" then
            f.latestTree = node
        end
        f.nodes[#f.nodes + 1] = node
        return node
    end
    f.tree = require("sc_tree")
    function f.install(stance, skills)
        return f.tree.install(f.actor, f.definition, stance, "tachy-07", skills or f.recognized)
    end
    return f
end

local function checkIdle(child)
    local wait = child.ChildTask
    assert(wait.class.path == "/Script/SB.SBBTTask_SbWait")
    assert(wait.label == "SC_Idle" and wait.WaitTime == 0.25 and wait.bReturnSucceeded == true)
    assert(child.Decorators:GetArrayNum() == 0)
end

local function checkTask(child, class)
    local task = assert(child.ChildTask, "Expected task " .. class)
    assert(task.class.path == "/Script/SB.SBBTTask_" .. class, task.class.path)
    return task
end

local function checkComposite(child, class, count)
    local node = assert(child.ChildComposite, "Expected composite " .. class)
    assert(node.class.path == "/Script/AIModule.BTComposite_" .. class, node.class.path)
    assert(node.Children:GetArrayNum() == count, node.label .. " child count")
    return node.Children
end

local function decorator(child, class, compare)
    for i = 1, child.Decorators:GetArrayNum() do
        local rule = child.Decorators[i]
        if rule.class.path == "/Script/SB.SBBTDecorator_" .. class
            and (compare == nil or rule.CompareOP == compare) then
            return rule
        end
    end
end

local function checkTarget(child, hpCompare)
    local alive = assert(decorator(child, "SbIsAlive"), "Missing target alive guard")
    local stat = assert(decorator(child, "SbCheckActorStat", hpCompare), "Missing MaxHP guard")
    assert(alive.ActorType == 1 and alive.CheckType == 0 and stat.ActorType == 1)
    assert(stat.CheckStat == 2 and stat.CheckValue == 10 and stat.bRateValue == false)
end

local function checkDistance(child, range, compare)
    local distance = assert(decorator(child, "SbDistanceToTarget", compare), "Missing range guard")
    assert(distance.Distance == range and distance.bSubTarget == false)
end

local function checkWait(child, min, max)
    local wait = checkTask(child, "SbWaitTimeRandom")
    assert(math.abs(wait.MinTime - min) < 0.00001 and math.abs(wait.MaxTime - max) < 0.00001
        and wait.bReturnSucceeded == true)
end

local function checkMove(child, approach)
    local move = checkTask(child, "SbMoveToTarget")
    assert(move.MoveState == 2 and move.DistanceOfApproach == approach and move.bSubTarget == false)
    assert(move.bCheckBrokenPath == true and move.bBackgroundTask == false)
    checkTarget(child, 4)
    checkDistance(child, 800, 3)
end

local function checkHit(child, skill, range, postStep)
    local task = checkTask(child, "SbUseSkill")
    assert(task.SkillName:GetArrayNum() == 1 and task.SkillName[1]:ToString() == skill)
    assert(task.bSubTarget == false and task.bUseSkillCommand == true and task.SkillComboType == 1)
    assert(task.bUsePostStep == postStep)
    checkTarget(child, 4)
    checkDistance(child, range, 3)
end

local function checkDash(initChild, dashChild, skill, min, cooldown)
    checkTarget(initChild, 4)
    local sentinel = assert(decorator(initChild, "SbBlackboard", 0))
    assert(sentinel.ActorType == 0 and sentinel.VarType == 0 and sentinel.IntValue == 0)
    assert(sentinel.KeyName:ToString() == "SC_DashInitialized")
    local init = checkComposite(initChild, "Sequence", 2)
    local reset = checkTask(init[1], "SbUseableTimeReset")
    local mark = checkTask(init[2], "SbBlackboard")
    assert(reset.KeyName:ToString() == "SC_Timer_Dash")
    assert(reset.SetInitialTimeValue == 2 and reset.SetCycleTimeValue == cooldown)
    assert(mark.KeyName:ToString() == sentinel.KeyName:ToString())
    assert(mark.VarType == 0 and mark.IntValue == 1 and mark.bReturnSucceeded == true)

    local dash = checkComposite(dashChild, "Sequence", 3)
    checkMove(dash[1], 800)
    checkDistance(dash[1], min, 5)
    checkHit(dash[2], skill, 800, false)
    checkDistance(dash[2], min, 5)
    local timer = assert(decorator(dash[2], "SbUseableTime"), "Missing dash cooldown")
    assert(timer.KeyName:ToString() == reset.KeyName:ToString())
    checkWait(dash[3], 0.2, 0.5)
end

local function checkMelee(child, approach, range, groups, chances, legacy)
    local melee = checkComposite(child, "Sequence", 3)
    checkMove(melee[1], approach)
    local options = checkComposite(melee[2], "Selector", #groups)
    for i, group in ipairs(groups) do
        local option = options[i]
        local random = decorator(option, "SbRandom")
        if chances[i] then
            assert(random and random.RandomRange == 100 and random.CompareOP == 3 and random.CheckValue == chances[i])
        else
            assert(not random)
        end
        if chances[i] and not legacy then
            -- A chosen option absorbs an interrupted sequence before the outer selector can try another one.
            local choice = checkComposite(option, "Selector", 2)
            local stop = checkTask(choice[2], "SbWait")
            assert(stop.WaitTime == 0 and stop.bReturnSucceeded == true)
            option = choice[1]
        end
        local attacks = checkComposite(option, "Sequence", #group)
        for step, skill in ipairs(group) do
            checkHit(attacks[step], skill, range, step < #group)
        end
    end
    checkWait(melee[3], legacy and 0.4 or 0.2, legacy and 0.9 or 0.5)
end

local function checkFight(child, targetCount)
    local fight = checkComposite(child, "Sequence", 2)
    local detect = checkTask(fight[1], "SbDetectTarget")
    assert(detect.bEnemy == true and detect.bAlly == false and detect.bSubTarget == false and detect.FindOP == 0)
    assert(detect.NoneEffectAliasArray:GetArrayNum() == 1)
    assert(detect.NoneEffectAliasArray[1]:ToString() == "NotTargeted_Infinite")
    local target = checkComposite(fight[2], "Selector", targetCount)
    local dummy = checkTask(target[1], "SbUseEffect")
    checkTarget(target[1], 3)
    assert(dummy.bSelfActor == false and dummy.bSubTarget == false and dummy.EffectAlias:GetArrayNum() == 1)
    assert(dummy.EffectAlias[1]:ToString() == detect.NoneEffectAliasArray[1]:ToString())
    return target
end

local function checkLegacyFight(child)
    local target = checkFight(child, 2)
    checkMelee(target[2], 240, 300, {
        {"N_TachyNPC_LightAttack01"}, {"N_TachyNPC_LightAttack02"}, {"N_TachyNPC_SlashChain"},
    }, {33, 50}, true)
end

do
    local f = fixture()
    assert(f.install("passive"))
    local root = f.latestTree.RootNode
    assert(f.starts == 1 and root.Children:GetArrayNum() == 1)
    assert(root.class.path == "/Script/AIModule.BTComposite_Selector")
    assert(f.events[#f.events - 2] == "RootNode" and f.events[#f.events - 1] == "BrainComponent"
        and f.events[#f.events] == "RunBehaviorTree")
    checkIdle(root.Children[1])
    local oldName, lookups = f.latestTree.label, f.lookups
    assert(f.install("assist"))
    root = f.latestTree.RootNode
    assert(f.latestTree.label:match("^SC_Tree_tachy%-07_%d+$") and f.latestTree.label ~= oldName)
    assert(f.starts == 2 and f.lookups == lookups and root.Children:GetArrayNum() == 2)
    checkLegacyFight(root.Children[1])
    checkIdle(root.Children[2])

    assert(f.install("retaliate"))
    root = f.latestTree.RootNode
    assert(root.Children:GetArrayNum() == 2)
    checkLegacyFight(root.Children[1])
    checkIdle(root.Children[2])
    oldName = f.latestTree.label
    package.loaded.sc_tree = nil
    f.tree = require("sc_tree")
    assert(f.install("passive", {}))
    checkIdle(f.latestTree.RootNode.Children[1])
    assert(f.latestTree.label ~= oldName and f.unsafe == 0)
end

for _, form in ipairs({
    {id = "tachy", approach = 240, range = 250, dash = "N_TachyNPC_SlashChain", cooldown = 13, chances = {55},
        groups = {
            {"N_TachyNPC_LightAttack01", "N_TachyNPC_LightAttack02", "N_TachyNPC_LightAttack03", "N_TachyNPC_LightAttack04"},
            {"N_TachyNPC_StrongAttack01", "N_TachyNPC_StrongAttack02", "N_TachyNPC_StrongAttack03"},
        }},
    {id = "raven", approach = 300, range = 300, dash = "M_Raven_ChaseCombo", cooldown = 10, chances = {25, 33, 50},
        groups = {{"M_Raven_SlashCombo"}, {"M_Raven_SlashChainCombo"}, {"M_Raven_BurstSpinCombo"}, {"M_Raven_BurstAreaSlash"}}},
    {id = "scarlet", approach = 320, range = 320, dash = "M_Scarlet_SwingApproach", cooldown = 8, chances = {25, 33, 50},
        groups = {{"M_Scarlet_SwingCombo"}, {"M_Scarlet_SwingTriple"}, {"M_Scarlet_AreaCombo"}, {"M_Scarlet_BlinkCombo"}}},
}) do
    local f = fixture()
    f.definition = assert(Roster.select(form.id))
    local approved = {form.dash}
    for _, group in ipairs(form.groups) do
        for _, skill in ipairs(group) do approved[#approved + 1] = skill end
    end
    assert(f.install("assist", approved))
    local target = checkFight(f.latestTree.RootNode.Children[1], 4)
    checkDash(target[2], target[3], form.dash, form.range, form.cooldown)
    checkMelee(target[4], form.approach, form.range, form.groups, form.chances)
end

do
    local f = fixture()
    f.definition = assert(Roster.select("tachy"))
    -- Reject the dash, the complete heavy sequence, and some of the light steps.
    assert(f.install("assist", {"N_TachyNPC_LightAttack02", "N_TachyNPC_LightAttack04"}))
    local target = checkFight(f.latestTree.RootNode.Children[1], 2)
    checkMelee(target[2], 240, 250, {{"N_TachyNPC_LightAttack02", "N_TachyNPC_LightAttack04"}}, {})

    f.definition = assert(Roster.select("raven"))
    -- No melee group survives. Keep the audited dash timed and the old slash as a single attack.
    assert(f.install("assist", {"M_Raven_Slash", "M_Raven_ChaseCombo"}))
    target = checkFight(f.latestTree.RootNode.Children[1], 4)
    checkDash(target[2], target[3], "M_Raven_ChaseCombo", 300, 10)
    checkMelee(target[4], 300, 300, {{"M_Raven_Slash"}}, {}, true)

    assert(f.install("assist", {"M_Raven_ChaseCombo"}))
    target = checkFight(f.latestTree.RootNode.Children[1], 3)
    checkDash(target[2], target[3], "M_Raven_ChaseCombo", 300, 10)

    f.definition = assert(Roster.select("scarlet"))
    assert(f.install("assist", {"M_Scarlet_Swing"}))
    target = checkFight(f.latestTree.RootNode.Children[1], 2)
    checkMelee(target[2], 320, 320, {{"M_Scarlet_Swing"}}, {}, true)
end

do
    local reasons = {
        class = "class readback", scalar = "DistanceOfApproach readback", skill_count = "SkillName readback",
        skill_value = "SkillName readback", child_count = "Children count readback",
        child_pointer = "ChildTask readback", decorator_count = "Decorators count readback",
        decorator_value = "Decorator readback", root = "RootNode readback", attach = "BrainComponent readback",
        child_mapping = "Child struct has no backing memory", child_array = "Invalid Children array",
        skill_array = "Invalid SkillName array", decorator_array = "Invalid Decorators array",
        ignore_effect_count = "NoneEffectAliasArray readback", ignore_effect_value = "NoneEffectAliasArray readback",
        ignore_effect_array = "Invalid NoneEffectAliasArray array", mark_effect_array = "Invalid EffectAlias array",
        mark_effect_count = "EffectAlias readback", mark_effect_value = "EffectAlias readback",
        broken_path = "bCheckBrokenPath readback", timer_key = "KeyName readback",
    }
    for mode, reason in pairs(reasons) do
        local f = fixture(mode)
        f.definition = assert(Roster.select("tachy"))
        local previous = f.controller.BrainComponent
        local ok, errorMessage = f.install("assist")
        assert(not ok and errorMessage:find(reason, 1, true), tostring(errorMessage))
        assert(f.starts == 0 and f.controller.BrainComponent == previous and f.unsafe == 0)
    end
    local f = fixture("run")
    local ok, reason = f.install("passive")
    assert(not ok and reason:find("RunBehaviorTree failed", 1, true) and f.starts == 1)
end

do
    local f = fixture()
    assert(not f.install("assist", {}))
    assert(not f.install("invalid"))
    assert(not f.install("assist", { FName("N_TachyNPC_LightAttack01") }))
    f.brain.class = f.controller.class
    assert(not f.install("passive") and f.starts == 0)
    f.brain.live = false
    assert(not f.install("passive") and f.starts == 0 and f.unsafe == 0)
    f.actor.live = false
    assert(not f.install("passive") and f.starts == 0 and f.unsafe == 0)
end

do
    for _, mode in ipairs({"ok", "attach", "run", "invalid", "wrong_class"}) do
        local f = fixture(mode)
        local root = f.object({})
        f.nativeTree = f.object({class = mode == "wrong_class" and f.brain.class
            or StaticFindObject("/Script/AIModule.BehaviorTree"), RootNode = root})
        if mode == "invalid" then f.nativeTree.live = false end
        local ok, reason = f.tree.installNative(f.actor, f.nativeTree)
        if mode == "ok" then
            assert(ok and f.controller.BrainComponent == f.brain and f.nativeTree.RootNode == root)
            assert(#f.events == 2 and f.events[1] == "BrainComponent" and f.events[2] == "RunBehaviorTree")
        else
            assert(not ok and type(reason) == "string")
        end
        assert(f.starts == ((mode == "ok" or mode == "run") and 1 or 0))
        assert(f.latestTree == nil and f.unsafe == 0, "native install must not construct, rewrite, or dereference invalid trees")
    end
end

print("sc_tree passed")
