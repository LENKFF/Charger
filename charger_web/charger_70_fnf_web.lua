--@name Dodge Charger 70 F&F (web)
--@author
--@shared

-- Drivable 1970 Dodge Charger (LoneWolfie, Fast & Furious edition) for StarfallEx.
-- NO ADDON NEEDED: the mesh, textures and engine sounds are loaded from URLs.
--
-- 1) Upload the files from this folder (charger_body.obj, charger_wheel.obj,
--    textures/*.png, sounds/*.ogg) to a host Starfall allows (GitHub works well).
-- 2) Set BASE_URL below to the folder that contains them (must end with "/").
-- 3) Place the chip. Press E near the driver's seat.
--
-- W / S    throttle / brake -> reverse      A / D   steer
-- SPACE    handbrake (drift)                SHIFT   nitro

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
local BASE_URL = "https://raw.githubusercontent.com/YOURNAME/YOURREPO/main/charger_web/"
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<

local BODY_COLOR = Color(18, 18, 20)   -- paint (the original used a shared texture that isn't in the zip)

local SEAT_MODEL = "models/nova/airboat_seat.mdl"   -- stock GMod model

-- ============================ TUNING ============================
local MASS         = 1800
local WHEEL_R      = 18
local SUSP_LEN     = 14
local ENGINE_FORCE = 400000  -- per rear wheel
local TOP_SPEED    = 2000    -- units/s (~114 mph)
local REVERSE_TOP  = 600
local NITRO_FORCE  = 1.6
local NITRO_TOP    = 1.25
local GRIP         = 1.2
local STEER_LOW    = 32      -- deg at standstill
local STEER_HIGH   = 7       -- deg at high speed

-- Wheel hubs in model space (+X right, +Y front, +Z up) - exact values from the model
local WHEELS = {
    { pos = Vector(-38.4,  82.1, 17.4), front = true,  side =  1, scale = 1    },
    { pos = Vector( 38.4,  82.1, 17.4), front = true,  side = -1, scale = 1    },
    { pos = Vector(-38.0, -65.7, 18.1), front = false, side =  1, scale = 1.04 },
    { pos = Vector( 38.0, -65.7, 18.1), front = false, side = -1, scale = 1.04 },
}

local SEATS = {
    { pos = Vector(-19.4, -2, 22), ang = Angle(0, 0, 0) },   -- driver (left-hand drive)
    { pos = Vector( 19.4, -2, 22), ang = Angle(0, 0, 0) },   -- passenger
}

-- Invisible collision shape (two convex boxes: lower body + cabin)
local function box(x1, x2, y1, y2, z1, z2)
    return {
        Vector(x1, y1, z1), Vector(x2, y1, z1), Vector(x2, y2, z1), Vector(x1, y2, z1),
        Vector(x1, y1, z2), Vector(x2, y1, z2), Vector(x2, y2, z2), Vector(x1, y2, z2),
    }
end
local HULLS = {
    box(-46, 46, -128, 126, 12, 42),
    box(-38, 38,  -70,  44, 42, 66),
}

-- Visual flip switches, in case something looks mirrored/inside-out on your setup
local SHOW_COLLISION_BODY = false  -- true = show the invisible physics shape (for debugging)
local SPIN_SIGN = 1      -- set to -1 if the wheels turn backwards
-- ================================================================

local GRAV = 600

-- ####################################################################
if SERVER then
    local body
    local seats = {}
    local steer = 0

    local dt       = game.getTickInterval()
    local mCorner  = MASS / 4
    local restLoad = MASS * GRAV / 4
    local SPRING   = restLoad / (SUSP_LEN * 0.5)
    local DAMP     = 1.2 * math.sqrt(SPRING * mCorner)
    local RAY_LEN  = WHEEL_R + SUSP_LEN

    local function rotAxis(v, axis, deg)
        -- Rodrigues rotation of v around a unit axis
        local r = math.rad(deg)
        local c, sn = math.cos(r), math.sin(r)
        return v * c + axis:cross(v) * sn + axis * (axis:dot(v) * (1 - c))
    end

    local function sendRefs(ply)
        if not isValid(body) or not isValid(seats[1]) then return end
        net.start("charger_refs")
        net.writeUInt(body:entIndex(), 16)
        net.writeUInt(seats[1]:entIndex(), 16)
        net.send(ply)
    end

    local function spawn()
        if not prop.canSpawn() then
            print("Charger: can't spawn props right now (quota / spawn limit).")
            return
        end

        local pos = chip():getPos() + Vector(0, 0, 60)
        local ang = Angle(0, chip():getAngles().y, 0)

        body = prop.createCustom(pos, ang, HULLS, false)
        body:setMass(MASS)
        if not SHOW_COLLISION_BODY then
            body:setNoDraw(true)   -- clients draw the real car mesh instead
        end

        for i, s in ipairs(SEATS) do
            local seat = prop.createSeat(body:localToWorld(s.pos),
                                         body:localToWorldAngles(s.ang),
                                         SEAT_MODEL, true)
            seat:setParent(body)
            seat:setNoDraw(true)
            seats[i] = seat
        end

        print("Charger: physics body spawned (entity " .. body:entIndex() .. ", " ..
              #seats .. " seats)")
        timer.simple(1, function() sendRefs(nil) end)
    end

    hook.add("ClientInitialized", "charger_sync", function(ply) sendRefs(ply) end)

    -- steering state for the client (wheel visuals)
    timer.create("charger_state", 0.05, 0, function()
        if not isValid(body) then return end
        net.start("charger_state")
        net.writeFloat(steer)
        net.send(nil, true)
    end)

    local function physicsStep()
        if not isValid(body) then return end

        local driver = isValid(seats[1]) and seats[1]:getDriver() or nil
        local inF, inB, inL, inR, handbrake, nitro = 0, 0, 0, 0, false, false
        if isValid(driver) then
            inF = driver:keyDown(IN_KEY.FORWARD) and 1 or 0
            inB = driver:keyDown(IN_KEY.BACK) and 1 or 0
            inL = driver:keyDown(IN_KEY.MOVELEFT) and 1 or 0
            inR = driver:keyDown(IN_KEY.MOVERIGHT) and 1 or 0
            handbrake = driver:keyDown(IN_KEY.JUMP)
            nitro = driver:keyDown(IN_KEY.SPEED)
        end
        local input = inF - inB

        local pos      = body:getPos()
        local fwdWorld = (body:localToWorld(Vector(0, 1, 0)) - pos):getNormalized()
        local upWorld  = (body:localToWorld(Vector(0, 0, 1)) - pos):getNormalized()
        local vel      = body:getVelocity()
        local longSpeed = vel:dot(fwdWorld)
        local speed     = vel:getLength()
        local comWorld  = body:localToWorld(body:getMassCenter())

        local target = inR - inL
        local rate = (target == 0) and 7 or 5
        steer = steer + math.clamp(target - steer, -rate * dt, rate * dt)
        local maxSteer = STEER_LOW + (STEER_HIGH - STEER_LOW) * math.clamp(speed / 1500, 0, 1)

        local topSpeed = TOP_SPEED * (nitro and NITRO_TOP or 1)
        local braking = (input < 0 and longSpeed > 20) or (input > 0 and longSpeed < -20)

        for _, w in ipairs(WHEELS) do
            local mount = body:localToWorld(w.pos + Vector(0, 0, SUSP_LEN * 0.5))
            -- velocity of this wheel mount: how far it moved since last tick
            local vPoint = vel
            if w.prevMount then vPoint = (mount - w.prevMount) / dt end
            w.prevMount = mount

            local tr = trace.line(mount, mount - upWorld * RAY_LEN, { body, seats[1], seats[2] })

            if tr.Hit then
                local n = tr.HitNormal
                local comp = math.clamp(RAY_LEN - tr.Fraction * RAY_LEN, 0, SUSP_LEN)
                local v = vPoint

                -- suspension
                local load = math.max(SPRING * comp - DAMP * v:dot(n), 0)
                body:applyForceOffset(n * load * dt, mount)

                -- tire frame
                local a = w.front and (-steer * maxSteer) or 0
                local wf = rotAxis(fwdWorld, upWorld, a)
                wf = (wf - n * wf:dot(n)):getNormalized()
                local wr = wf:cross(n)

                local vLong = v:dot(wf)
                local vLat  = v:dot(wr)

                local fp = mount + upWorld * (comWorld - mount):dot(upWorld)
                local maxF = load * GRIP * dt

                -- lateral grip
                local latGrip = (handbrake and not w.front) and 0.2 or 1
                local latImp = math.clamp(-vLat * mCorner * 0.9, -maxF * latGrip, maxF * latGrip)
                body:applyForceOffset(wr * latImp, fp)

                -- longitudinal
                local longImp = 0
                if handbrake and not w.front then
                    longImp = math.clamp(-vLong * mCorner, -maxF, maxF)
                elseif braking then
                    longImp = math.clamp(-vLong * mCorner, -maxF, maxF)
                elseif input ~= 0 then
                    if not w.front then
                        local lim = (input > 0) and topSpeed or REVERSE_TOP
                        local fall = math.clamp(1 - math.abs(longSpeed) / lim, 0, 1)
                        local f = input * ENGINE_FORCE * fall * (nitro and NITRO_FORCE or 1)
                        longImp = math.clamp(f * dt, -maxF, maxF)
                    end
                else
                    local k = (math.abs(vLong) < 30) and 0.5 or 0.01
                    longImp = math.clamp(-vLong * mCorner * k, -maxF, maxF)
                end
                body:applyForceOffset(wf * longImp, fp)
            end
        end
    end

    local errored = false
    hook.add("tick", "charger_physics", function()
        if errored then return end
        local ok, err = pcall(physicsStep)
        if not ok then
            errored = true
            print("Charger physics error: " .. tostring(err))
        end
    end)

    spawn()

-- ####################################################################
else -- CLIENT: draws the car from URLs, plays the engine sound
    local body, seat

    pcall(setupPermissionRequest, { "material.urlcreate", "bass.loadURL" },
          "Load the Charger's textures and engine sounds from URLs", true)
    local steerNet = 0
    local bodyHolos, wheelHolos = nil, nil

    -- ---------------------------------------------------------------
    -- Materials
    -- ---------------------------------------------------------------
    local mats = {}

    local function solid(name, col, env, alpha)
        local m = material.create("VertexLitGeneric")
        m:setTexture("$basetexture", "color/white")
        m:setVector("$color2", Vector(col.r, col.g, col.b) / 255)
        m:setInt("$model", 1)
        if env then
            m:setString("$envmap", "env_cubemap")
            m:setVector("$envmaptint", Vector(env, env, env))
        end
        if alpha then
            m:setInt("$translucent", 1)
            m:setFloat("$alpha", alpha)
        end
        mats[name] = m
    end

    -- opts: tint (0-255, same as the original .vmt colorfix), alphatest, translucent, env
    local function textured(name, file, opts)
        opts = opts or {}
        local m = material.create("VertexLitGeneric")
        m:setInt("$model", 1)
        local t = (opts.tint or 255) / 255
        m:setVector("$color2", Vector(t, t, t))
        if opts.alphatest then
            m:setInt("$alphatest", 1)
            m:setFloat("$alphatestreference", 0.5)
        end
        if opts.translucent then
            m:setInt("$translucent", 1)
            m:setFloat("$alpha", opts.alpha or 0.8)
        end
        if opts.env then
            m:setString("$envmap", "env_cubemap")
            m:setVector("$envmaptint", Vector(opts.env, opts.env, opts.env))
        end
        local ok, err = pcall(function()
            m:setTextureURL("$basetexture", BASE_URL .. "textures/" .. file)
        end)
        if not ok then print("Charger: texture " .. file .. " failed: " .. tostring(err)) end
        mats[name] = m
    end

    -- Materials that had no textures in the zip (shared content pack) -> flat colors
    solid("skin",             BODY_COLOR, 0.15)
    solid("blackwithphong",   Color(10, 10, 10), 0.05)
    solid("undercarrage",     Color(15, 15, 15))
    solid("carbonfiber",      Color(25, 25, 28), 0.1)
    solid("chrome",           Color(200, 200, 200), 0.6)
    solid("chrome2",          Color(190, 190, 190), 0.5)
    solid("glass",            Color(30, 40, 45), 0.4, 0.35)
    solid("Tire",             Color(14, 14, 14))
    solid("pastic",           Color(30, 30, 30))
    solid("leather_seats",    Color(40, 40, 40))

    -- Materials with textures from the zip
    textured("rim",           "rim.png",           { tint = 80,  alphatest = true, env = 0.4 })
    textured("rim2",          "rim2.png",          { tint = 110, env = 0.2 })
    textured("int",           "int.png",           {})
    textured("int_metal",     "int.png",           { tint = 190, env = 0.4 })
    textured("int_trans",     "int_a.png",         { alphatest = true })
    textured("lights",        "lights.png",        { env = 0.4 })
    textured("lights_trans",  "lights.png",        { tint = 195, translucent = true, alpha = 0.85 })
    textured("nodamage",      "nodamage.png",      { tint = 215, alphatest = true })
    textured("grill_1_alpha", "grill_1_alpha.png", { tint = 80,  alphatest = true })
    textured("grill_2_alpha", "grill_2_alpha.png", { tint = 150, alphatest = true })

    local function matFor(objName)
        local base = objName:match("^(.-)__%d+$") or objName
        return mats[base] or mats["blackwithphong"]
    end

    -- ---------------------------------------------------------------
    -- Download the OBJ files, then build them (threaded) and wrap them in holograms
    -- ---------------------------------------------------------------
    -- Starfall limits how many mesh triangles each player may build. Pick the most
    -- detailed version that fits that player's remaining budget.
    local TIERS = {
        { name = "full", body = "charger_body.obj",      bodyTris = 98407, wheel = "charger_wheel.obj",      wheelTris = 8691 },
        { name = "med",  body = "charger_body_med.obj",  bodyTris = 50450, wheel = "charger_wheel.obj",      wheelTris = 8691 },
        { name = "lite", body = "charger_body_lite.obj", bodyTris = 24263, wheel = "charger_wheel.obj",      wheelTris = 8691 },
        { name = "mini", body = "charger_body_mini.obj", bodyTris = 16860, wheel = "charger_wheel_lite.obj", wheelTris = 3366 },
    }
    local FORCE_TIER = nil   -- set to 1-4 (full/med/lite/mini) to skip the automatic choice

    local budget = mesh.trianglesLeft()
    local tier = TIERS[#TIERS]
    if FORCE_TIER then
        tier = TIERS[FORCE_TIER]
    else
        for _, t in ipairs(TIERS) do
            if t.bodyTris + t.wheelTris <= budget * 0.95 then tier = t break end
        end
    end
    print("Charger: mesh triangle budget = " .. tostring(budget) .. ", using '" .. tier.name .. "' detail")
    if tier.bodyTris + tier.wheelTris > budget then
        print("Charger: WARNING - even the lowest detail may not fit your triangle budget")
    end

    local queue = {
        { file = tier.body,  label = "body"  },
        { file = tier.wheel, label = "wheel" },
    }
    local qi, busy = 1, false

    local function errText(err)
        if type(err) == "table" then return tostring(err.message) end
        return tostring(err)
    end

    local function makeHolo(name, mesh_, scale, bounds)
        local h = hologram.create(chip():getPos(), Angle(),
                                  "models/Combine_Helicopter/helicopter_bomb01.mdl")
        h:setMesh(mesh_)
        h:setMeshMaterial(matFor(name))
        h:setRenderBounds(Vector(-bounds), Vector(bounds))
        if scale and scale ~= 1 then h:setScale(Vector(scale, scale, scale)) end
        return h
    end

    local function buildHolograms()
        try(function()
            if queue[1].meshes then
                bodyHolos = {}
                for name, m in pairs(queue[1].meshes) do
                    bodyHolos[#bodyHolos + 1] = makeHolo(name, m, 1, 250)
                end
            end
            if queue[2].meshes then
                wheelHolos = {}
                for i, w in ipairs(WHEELS) do
                    wheelHolos[i] = {}
                    for name, m in pairs(queue[2].meshes) do
                        wheelHolos[i][#wheelHolos[i] + 1] = makeHolo(name, m, w.scale, 60)
                    end
                end
            end
            print("Charger: holograms ready")
        end, function(err)
            print("Charger: hologram creation failed: " .. errText(err))
        end)
    end

    -- runs inside coroutine.wrap; mesh.createFromObj(..., true) yields internally
    local buildThread = coroutine.wrap(function()
        for _, item in ipairs(queue) do
            if item.data then
                local before = mesh.trianglesLeft()
                try(function()
                    item.meshes = mesh.createFromObj(item.data, true)
                    print("Charger: " .. item.label .. " mesh built (" ..
                          (before - mesh.trianglesLeft()) .. " triangles, " ..
                          mesh.trianglesLeft() .. " left in your budget)")
                end, function(err)
                    print("Charger: failed to build " .. item.label .. " mesh: " .. errText(err))
                end)
                item.data = nil
            end
        end
        return true
    end)

    local function startBuild()
        print("Charger: building meshes ...")
        hook.add("think", "charger_build", function()
            while chip():getQuotaAverage() < chip():getQuotaMax() / 4 do
                if buildThread() then
                    hook.remove("think", "charger_build")
                    buildHolograms()
                    return
                end
            end
        end)
    end

    timer.create("charger_download", 0.5, 0, function()
        if busy then return end
        local item = queue[qi]
        if not item then
            timer.remove("charger_download")
            startBuild()
            return
        end
        if not http.canRequest() then return end
        busy = true
        print("Charger: downloading " .. item.file .. " ...")
        http.get(BASE_URL .. item.file, function(data)
            local c = data:sub(1, 1)
            if c == "<" or c == "{" then
                print("Charger: " .. item.file .. " did not return an OBJ - check BASE_URL")
            else
                item.data = data
                print("Charger: downloaded " .. item.file .. " (" .. math.round(#data / 1048576, 2) .. " MB)")
            end
            qi = qi + 1
            busy = false
        end, function(err)
            print("Charger: download failed for " .. item.file .. ": " .. errText(err))
            qi = qi + 1
            busy = false
        end)
    end)

    -- ---------------------------------------------------------------
    -- Sounds (BASS from URL)
    -- ---------------------------------------------------------------
    local sounds, last = {}, {}
    local GEARS = {
        { name = "first",         lo = 0,    hi = 500  },
        { name = "second",        lo = 400,  hi = 950  },
        { name = "third",         lo = 850,  hi = 1450 },
        { name = "fourth_cruise", lo = 1300, hi = 2300 },
    }
    local SOUND_FILES = { "idle", "first", "second", "third", "fourth_cruise" }

    local function setSnd(name, vol, pitch)
        local s = sounds[name]
        if not s then return end
        local l = last[name]
        if not l or math.abs(l.vol - vol) > 0.02 or math.abs(l.pitch - pitch) > 0.01 then
            s:setVolume(vol)
            s:setPitch(pitch)
            last[name] = { vol = vol, pitch = pitch }
        end
    end

    local function loadSounds()
        for _, name in ipairs(SOUND_FILES) do
            try(function()
                bass.loadURL(BASE_URL .. "sounds/" .. name .. ".ogg", "3d noplay", function(snd, err, errName)
                    if not snd then
                        print("Charger: sound '" .. name .. "' failed: " .. tostring(errName))
                        return
                    end
                    snd:setLooping(true)
                    snd:setFade(250, 3000)
                    snd:setVolume(0)
                    snd:play()
                    sounds[name] = snd
                end)
            end, function(err)
                print("Charger: sound '" .. name .. "' error: " .. errText(err))
            end)
        end
    end

    local function updateSound()
        if not isValid(body) or not isValid(seat) then return end
        local on = isValid(seat:getDriver())
        local speed = body:getVelocity():getLength()
        local p = body:getPos()
        for _, s in pairs(sounds) do s:setPos(p) end

        if not on then
            for name in pairs(sounds) do setSnd(name, 0, 1) end
            return
        end

        local g = #GEARS
        for i, gr in ipairs(GEARS) do
            if speed < gr.hi - 50 then g = i break end
        end
        for i, gr in ipairs(GEARS) do
            local ratio = math.clamp((speed - gr.lo) / (gr.hi - gr.lo), 0, 1)
            setSnd(gr.name, (i == g and speed > 60) and 1 or 0, 0.7 + ratio * 0.75)
        end
        setSnd("idle", speed < 200 and 1 or 0, 1)
    end

    -- ---------------------------------------------------------------
    -- Per-frame: move the holograms with the invisible physics prop
    -- ---------------------------------------------------------------
    local wstate = {}
    for i = 1, #WHEELS do wstate[i] = { spin = 0, dz = 0 } end
    local lastT = timer.curtime()

    local function updateVisuals()
        if not isValid(body) then return end
        local now = timer.curtime()
        local dt = math.clamp(now - lastT, 0, 0.1)
        lastT = now

        local pos, ang = body:getPos(), body:getAngles()

        if bodyHolos then
            for _, h in ipairs(bodyHolos) do
                if isValid(h) then h:setPos(pos) h:setAngles(ang) end
            end
        end

        if wheelHolos then
            local vel = body:getVelocity()
            local fwd = (body:localToWorld(Vector(0, 1, 0)) - pos):getNormalized()
            local up  = (body:localToWorld(Vector(0, 0, 1)) - pos):getNormalized()
            local longSpeed = vel:dot(fwd)
            local maxSteer = STEER_LOW + (STEER_HIGH - STEER_LOW) * math.clamp(vel:getLength() / 1500, 0, 1)
            local rayLen = WHEEL_R + SUSP_LEN

            for i, w in ipairs(WHEELS) do
                local st = wstate[i]

                -- visual suspension
                local mount = body:localToWorld(w.pos + Vector(0, 0, SUSP_LEN * 0.5))
                local tr = trace.line(mount, mount - up * rayLen, { body })
                local targetDz = -SUSP_LEN * 0.5
                if tr.Hit then
                    local comp = rayLen - tr.Fraction * rayLen
                    targetDz = math.clamp(comp - SUSP_LEN * 0.5, -SUSP_LEN * 0.5, SUSP_LEN * 0.5)
                end
                st.dz = st.dz + (targetDz - st.dz) * math.min(dt * 18, 1)

                st.spin = (st.spin + longSpeed * dt / (WHEEL_R * w.scale)) % (math.pi * 2)

                local yaw = (w.side == -1) and 180 or 0
                if w.front then yaw = yaw - steerNet * maxSteer end
                local roll = -math.deg(st.spin) * w.side * SPIN_SIGN

                local p = body:localToWorld(w.pos + Vector(0, 0, st.dz))
                local a = body:localToWorldAngles(Angle(0, yaw, roll))
                for _, h in ipairs(wheelHolos[i]) do
                    if isValid(h) then h:setPos(p) h:setAngles(a) end
                end
            end
        end
    end

    hook.add("think", "charger_update", function()
        updateVisuals()
        updateSound()
    end)

    -- ---------------------------------------------------------------
    -- Server -> client
    -- ---------------------------------------------------------------
    net.receive("charger_refs", function()
        local b, s = net.readUInt(16), net.readUInt(16)
        timer.create("charger_wait", 0.1, 0, function()
            local eb, es = entity(b), entity(s)
            if isValid(eb) and isValid(es) then
                timer.remove("charger_wait")
                body, seat = eb, es
                print("Charger: linked to the car entity")
                loadSounds()
            end
        end)
    end)

    timer.simple(20, function()
        if not isValid(body) then
            print("Charger: still no car entity from the server - the physics body may not have spawned (see server messages)")
        end
    end)

    net.receive("charger_state", function()
        steerNet = net.readFloat()
    end)

    hook.add("removed", "charger_cleanup", function()
        for _, s in pairs(sounds) do s:stop() end
    end)
end
