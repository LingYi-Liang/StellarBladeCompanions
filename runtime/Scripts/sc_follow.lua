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
    self.actions[#self.actions + 1] = {name = name, argument = argument, reason = reason, offscreen = offscreen}
end

function Follow:isRegrouping()
    return self.regrouping == true
end

function Follow:pauseMotion()
    self.stillSince, self.stood = nil, nil
    self.stallSince, self.stallGap = nil, nil
end

function Follow:resetMotion(keepTravel)
    self:pauseMotion()
    self.request, self.attackAt, self.regroupMove = nil, nil, nil
    if not keepTravel then self.travelAt = nil end
end

function Follow:travelPending()
    return self.travelAt ~= nil
end

function Follow:travel(now)
    self.travelAt = now + RULE.travelDelay
end

function Follow:applied(command, success, now)
    local name, reason = command.name, command.reason
    if name == "moveToActor" or name == "moveToPoint" then
        -- A refused native move still counts. The supervisor only reports
        -- a point move here when it was sent after navigation projection.
        self.lastRequest = now
        if success then self.request = name end
        if name == "moveToActor" then self.regroupMove = nil end
    elseif name == "installTree" and success then
        if reason == "enterRegroup" then
            self.regrouping, self.regroupMove, self.request, self.attackAt = true, true, nil, nil
            self.regroupSince = now
        elseif reason == "leaveRegroup" then
            self.regrouping, self.regroupMove, self.attackAt = nil, nil, nil
        end
    elseif (name == "warp" or name == "stopMove") and success then
        self:resetMotion()
    end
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
    local gap = math.sqrt(horizontalDistance2(pos, eve) + (pos.Z - eve.Z)^2)
    local radius = Follow.radius(settings.follow, o.slot)
    local idle = o.moveStatus == RULE.idle
    if idle then self.request = nil end

    if self.travelAt or gap > RULE.warpDistance then
        if o.installed == "native" then action(self, "installTree", "passive") end
        if self.travelAt and now < self.travelAt then return "following", actions end
        action(self, "warp", nil, self.travelAt and "eve_travel" or "out_of_range", not self.travelAt)
        return "regrouping", actions
    end

    local eveSpeed = horizontalSpeed2(o.eveVelocity)
    if eveSpeed and eveSpeed < RULE.stillSpeed^2 then
        self.stillSince = self.stillSince or now
    else
        self.stillSince, self.stood = nil, nil
    end

    -- Only a combat tree can fight. IsRunningSkill() is true exactly while a skill plays;
    -- the last move type stays at 5 after a skill or a boss entrance,
    -- so it only counts on its rising edge when the skill query is unavailable.
    -- A boss entrance plays like a skill; ignore fight signals for the first seconds.
    local combatTree = o.installed ~= nil and o.installed ~= "passive"
        and (o.installed ~= "native" or o.battleMode == "native")
        and now >= (o.claimedAt or -math.huge) + RULE.spawnGrace
    if combatTree and not self.regrouping then
        if o.skill == true
            or (o.skill == nil and o.moveType == RULE.attacking and self.lastMoveType ~= RULE.attacking) then
            self.attackAt = now
        end
    end
    self.lastMoveType = o.moveType
    local fighting = combatTree and not self.regrouping
        and ((self.attackAt and now < self.attackAt + RULE.attackHold)
            or (o.moveStatus == RULE.moving and not self.request))
    -- A fight that drags a companion too far, or onto another floor, ends: she comes back with a
    -- passive tree and only fights again once near EVE on her level for regroupHold seconds.
    local floorApart = math.abs(pos.Z - eve.Z) > RULE.floorGap
    local enter = fighting and (gap > RULE.regroupDistance or floorApart)
    local leave = self.regrouping and gap <= RULE.regroupReturn and not floorApart
        and now >= (self.regroupSince or -math.huge) + RULE.regroupHold
    -- While EVE fights, companions roam up to battleRoam from her so their own trees can engage.
    local startGap = o.eveBattle and math.max(RULE.battleRoam - radius, RULE.startGap) or RULE.startGap
    local following = (not fighting or enter) and (self.request == "moveToActor" or gap > radius + startGap)
    if settings.regroup and following and gap > RULE.stallDistance then
        if not self.stallSince or self.stallGap - gap >= RULE.stallProgress then
            self.stallSince, self.stallGap = now, gap
        elseif now >= self.stallSince + RULE.stallTime then
            if o.installed == "native" then action(self, "installTree", "passive") end
            action(self, "warp", nil, "stalled", true)
            return "regrouping", actions
        end
    else
        self.stallSince, self.stallGap = nil, nil
    end

    local tree = (enter or (self.regrouping and not leave)) and "passive" or o.battleMode
    if enter or leave or tree ~= o.installed then
        action(self, "installTree", tree, enter and "enterRegroup" or leave and "leaveRegroup" or nil)
    end

    if o.runSpeed and o.catchSpeed and o.originalSpeed ~= nil then
        if not settings.sprint or gap < RULE.slowDown then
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
            action(self, "moveToActor", radius)
        elseif not following and idle and not self.stood and o.yaw and self.stillSince and not o.eveBattle
            and now >= self.stillSince + RULE.standDelay then
            local angle = math.rad(o.yaw + (o.standAngle or RULE.standAngles[o.slot + 1]))
            local point = {X = eve.X + radius * math.cos(angle), Y = eve.Y + radius * math.sin(angle), Z = eve.Z}
            action(self, "moveToPoint", point, "stand")
            self.stood = true
        end
    end
    local moving = o.speed2 and o.speed2 > 0
    return (following or self.request or moving) and "following" or "idle", actions
end

return Follow
