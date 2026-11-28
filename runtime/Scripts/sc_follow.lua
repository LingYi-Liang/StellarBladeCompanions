-- new() creates one state machine per claimed companion. step(observation)
-- returns a status and ordered actions for the current survey. applied(action,
-- success, now) records native outcomes. Positions and velocities are plain vectors.
local Follow = {}
Follow.__index = Follow

local RULE = {
    radius = {near = 220, mid = 300, far = 400},
    slotGap = 70, startGap = 120, requestInterval = 0.3,
    catchUp = 900, slowDown = 500,
    attackHold = 2, regroupDistance = 1500, regroupReturn = 700, battleRoam = 1000,
    combatRegroupDistance = 2800, combatRegroupReturn = 1200, combatRegroupHold = 1.2,
    combatRoam = 2600, combatWarpDistance = 3800,
    floorGap = 400, regroupHold = 6, spawnGrace = 3,
    standDelay = 1, standAngles = {70, -70, 100}, standMinimum = 120, stillSpeed = 30,
    warpDistance = 3000, stallDistance = 1000, stallTime = 4, stallProgress = 100, travelDelay = 1,
    idle = 0, moving = 3, attacking = 5,
}

function Follow.new()
    return setmetatable({lastRequest = -math.huge, actions = {}}, Follow)
end

function Follow.radius(tier, slot)
    return (RULE.radius[tier] or RULE.radius.mid) + slot * RULE.slotGap
end

local function horizontalDistance2(a, b)
    return (a.X - b.X)^2 + (a.Y - b.Y)^2
end

local function horizontalSpeed2(v)
    return v and v.X^2 + v.Y^2
end

local function action(self, name, argument, reason, offscreen)
    local nextAction = {name = name, argument = argument, reason = reason, offscreen = offscreen}
    self.actions[#self.actions + 1] = nextAction
    return nextAction
end

function Follow:isRegrouping()
    return self.regrouping == true
end

function Follow:pauseMotion()
    self.stillSince, self.stood, self.standAttempts, self.standRetryAt = nil, nil, nil, nil
    self.stallSince, self.stallGap, self.stallPosition = nil, nil, nil
end

function Follow:resetMotion(keepTravel)
    self:pauseMotion()
    self.request, self.attackAt, self.regroupMove, self.reached = nil, nil, nil, nil
    if not keepTravel then self.travelAt = nil end
end

function Follow:travelPending()
    return self.travelAt ~= nil
end

function Follow:travel(now)
    self.travelAt = now + RULE.travelDelay
end

function Follow:applied(command, success, now, alreadyAtGoal)
    local name, reason = command.name, command.reason
    if name == "moveToActor" or name == "moveToPoint" then
        -- A refused native move still counts. The supervisor only reports
        -- a point move here when it was sent after navigation projection.
        self.lastRequest = now
        if success then self.request = name end
        if name == "moveToActor" then
            self.regroupMove = nil
            self.reached = alreadyAtGoal and command.offset or nil
            if alreadyAtGoal then self.request = nil end
        elseif success then
            self.reached = nil
        end
    elseif name == "installTree" and success then
        if reason == "enterRegroup" then
            self.regrouping, self.regroupMove, self.request, self.attackAt = true, true, nil, nil
            self.regroupSince = now
            self.regroupCombat = command.combat == true
        elseif reason == "leaveRegroup" then
            self.regrouping, self.regroupMove, self.attackAt, self.regroupCombat = nil, nil, nil, nil
        end
    elseif (name == "warp" or name == "stopMove") and success then
        self:resetMotion()
    end
end

-- An obstructed side slot gets one alternative on the same flank per stop.
function Follow:standRejected(now, deferred)
    if deferred then self.stood = nil; return end
    self.standAttempts = (self.standAttempts or 0) + 1
    self.stood = self.standAttempts >= 2
    self.standRetryAt = now + RULE.standDelay
end

function Follow:projected(point, position)
    return point ~= nil and horizontalDistance2(point, position) >= RULE.standMinimum^2
end

function Follow:step(o)
    local actions, now = self.actions, o.now
    for i = #actions, 1, -1 do actions[i] = nil end
    if o.cinematic then
        if not o.hidden then action(self, "stopMove") end
        return "hidden", actions
    end
    -- A native attack or blink owns its movement until recovery. Menu/cutscene
    -- handling and an actual map/travel discontinuity still take priority.
    local entrance = o.claimedAt and now < o.claimedAt + RULE.spawnGrace
    if not self.travelAt and o.skill == true and (entrance or (o.installed and o.installed ~= "passive")) then
        self:pauseMotion()
        self.request, self.reached = nil, nil
        if not entrance then
            self.attackAt = now
            return o.holding and "holding" or "fighting", actions
        end
        return o.holding and "holding" or "following", actions
    end
    if o.holding then
        local reason = self.regrouping and "leaveRegroup" or nil
        if reason or o.battleMode ~= o.installed then action(self, "installTree", o.battleMode, reason) end
        self.catching = false
        if o.runSpeed and o.originalSpeed ~= nil and o.speed ~= o.runSpeed then
            action(self, "setSpeed", o.runSpeed)
        end
        return "holding", actions
    end

    local settings, pos, eve = o.settings, o.position, o.eve
    if self.lastFollowTier and self.lastFollowTier ~= settings.follow then
        self.stood, self.standAttempts, self.standRetryAt, self.reached = nil, nil, nil, nil
    end
    self.lastFollowTier = settings.follow
    local gap = math.sqrt(horizontalDistance2(pos, eve) + (pos.Z - eve.Z)^2)
    local radius = Follow.radius(settings.follow, o.slot)
    local idle = o.moveStatus == RULE.idle
    if idle then self.request = nil end
    local activeCombat = o.eveBattle == true or o.inCombat == true or o.hasEnemy == true
    local warpDist = activeCombat and RULE.combatWarpDistance or RULE.warpDistance

    if self.travelAt or gap > warpDist then
        if o.installed and o.installed ~= "passive" then action(self, "installTree", "passive") end
        if self.travelAt and now < self.travelAt then return "following", actions end
        action(self, "warp", nil, self.travelAt and "eve_travel" or "out_of_range", not self.travelAt)
        return "regrouping", actions
    end

    local eveSpeed = horizontalSpeed2(o.eveVelocity)
    if eveSpeed and eveSpeed < RULE.stillSpeed^2 then
        self.stillSince = self.stillSince or now
    else
        self.stillSince, self.stood, self.standAttempts, self.standRetryAt = nil, nil, nil, nil
    end

    -- Only a combat tree can fight. IsRunningSkill() is true exactly while a skill plays;
    -- the last move type stays at 5 after a skill or a boss entrance,
    -- so it only counts on its rising edge when the skill query is unavailable.
    -- A boss entrance plays like a skill; ignore fight signals for the first seconds.
    local combatTree = o.installed ~= nil and o.installed ~= "passive"
        and (o.installed ~= "native" or o.battleMode == "native")
        and now >= (o.claimedAt or -math.huge) + RULE.spawnGrace
    if combatTree and not self.regrouping then
        if o.skill == nil and o.moveType == RULE.attacking and self.lastMoveType ~= RULE.attacking then
            self.attackAt = now
        end
    end
    self.lastMoveType = o.moveType
    local fighting = combatTree and o.battleMode ~= "passive" and not self.regrouping
        and ((self.attackAt and now < self.attackAt + RULE.attackHold)
            or (o.moveStatus == RULE.moving and not self.request)
            or (o.hasEnemy == true and o.battleMode == "assist")
            or o.inCombat == true)
    -- A fight that drags a companion too far, or onto another floor, ends: she comes back with a
    -- passive tree and only fights again once near EVE on her level for regroupHold seconds.
    local floorLimit = o.grounded == false and 1400 or RULE.floorGap
    local floorApart = math.abs(pos.Z - eve.Z) > floorLimit
    local armed = (o.battleMode and o.battleMode ~= "passive") or (o.installed and o.installed ~= "passive")
    local regroupDist = activeCombat and RULE.combatRegroupDistance or RULE.regroupDistance
    local returnDist = (self.regroupCombat or activeCombat) and RULE.combatRegroupReturn or RULE.regroupReturn
    local holdTime = (self.regroupCombat or activeCombat) and RULE.combatRegroupHold or RULE.regroupHold
    local enter = not self.regrouping and armed and (floorApart or gap > regroupDist)
    local leave = self.regrouping and gap <= returnDist and not floorApart
        and now >= (self.regroupSince or -math.huge) + holdTime
    -- While EVE fights or a valid target is engaged, companions roam up to combatRoam.
    -- When no enemy is engaged and EVE actively runs away (>= 350 cm/s), resume normal
    -- follow spacing immediately instead of stranding companions up to 26 m behind.
    local eveLeaving = not fighting and o.inCombat ~= true and o.hasEnemy ~= true
        and eveSpeed ~= nil and eveSpeed >= 350^2
        and ((eve.X - pos.X) * o.eveVelocity.X + (eve.Y - pos.Y) * o.eveVelocity.Y) > 0
    local roamRadius = activeCombat and RULE.combatRoam or RULE.battleRoam
    local roam = activeCombat and not eveLeaving and o.battleMode ~= "passive" and not self.regrouping
    local startGap = roam and math.max(roamRadius - radius, RULE.startGap) or RULE.startGap
    -- MoveToActor includes capsule overlap. Respect its AlreadyAtGoal receipt until
    -- the relative position or chosen formation radius actually changes.
    local reached = self.reached
    if reached and (radius ~= reached.radius or (pos.X - eve.X - reached.x)^2
        + (pos.Y - eve.Y - reached.y)^2 + (pos.Z - eve.Z - reached.z)^2 >= (RULE.startGap / 2)^2) then
        self.reached, reached = nil, nil
    end
    local following = (not fighting or enter) and (self.request == "moveToActor" or (not reached and gap > radius + startGap))
    if settings.regroup and following and gap > RULE.stallDistance then
        local moved = self.stallPosition and horizontalDistance2(pos, self.stallPosition) >= RULE.stallProgress^2
        if not self.stallSince or moved or self.stallGap - gap >= RULE.stallProgress then
            self.stallSince, self.stallGap, self.stallPosition = now, gap, {X = pos.X, Y = pos.Y}
        elseif now >= self.stallSince + RULE.stallTime then
            if o.installed and o.installed ~= "passive" then action(self, "installTree", "passive") end
            action(self, "warp", nil, "stalled", true)
            return "regrouping", actions
        end
    else
        self.stallSince, self.stallGap, self.stallPosition = nil, nil, nil
    end

    local tree = (enter or (self.regrouping and not leave)) and "passive" or o.battleMode
    if enter or leave or tree ~= o.installed then
        local act = action(self, "installTree", tree, enter and "enterRegroup" or leave and "leaveRegroup" or nil)
        if enter then act.combat = activeCombat end
    end

    if o.runSpeed and o.catchSpeed and o.originalSpeed ~= nil then
        if not settings.sprint or gap < RULE.slowDown or (fighting and not enter) then
            self.catching = false
        elseif gap > RULE.catchUp then
            self.catching = true
        end
        -- The form's run speed always applies (boss forms default to 150 or a dash);
        -- only the catch-up tier depends on the sprint setting.
        local speed = self.catching and o.catchSpeed or o.runSpeed
        if speed ~= o.speed then action(self, "setSpeed", speed) end
    end

    if fighting and not enter then return "fighting", actions end
    if now >= self.lastRequest + RULE.requestInterval then
        -- A side-step still in progress yields as soon as EVE moves on again.
        local standing = self.request == "moveToPoint" and not self.stillSince
        if enter or (self.regroupMove and not leave)
            or (following and self.request ~= "moveToActor" and (idle or standing)) then
            local move = action(self, "moveToActor", radius)
            move.offset = {x = pos.X - eve.X, y = pos.Y - eve.Y, z = pos.Z - eve.Z, radius = radius}
        elseif not following and idle and not self.stood and o.yaw and self.stillSince and not o.eveBattle
            and o.installed ~= "native" and not o.inCombat
            and now >= self.stillSince + RULE.standDelay and now >= (self.standRetryAt or 0) then
            local flank = o.standAngle or RULE.standAngles[o.slot + 1]
            if self.standAttempts == 1 then flank = flank + (flank > 0 and 35 or -35) end
            local angle = math.rad(o.yaw + flank)
            local point = {X = eve.X + radius * math.cos(angle), Y = eve.Y + radius * math.sin(angle), Z = eve.Z}
            action(self, "moveToPoint", point, "stand")
            self.stood = true
        end
    end
    local moving = o.speed2 and o.speed2 > 0
    return (following or self.request or moving) and "following" or "idle", actions
end

return Follow
