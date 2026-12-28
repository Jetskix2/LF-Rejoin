--[[
    LF-Rejoin Client Sync (`lf_sync.lua`)
    Official Repo: https://github.com/Jetskix2/LF-Rejoin
    Raw URL: https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua
    Compatible with: Volt, Spellex, Wave, Potassium, Synapse/UNC WebSocket executors
]]

if not game:IsLoaded() then
    pcall(function()
        game.Loaded:Wait()
    end)
end

local env = (getgenv and getgenv()) or _G

-- Generation counter allows safe re-execution (cancels any stale previous loop)
local MY_GEN = (tonumber(env._LF_SYNC_GEN) or 0) + 1
env._LF_SYNC_GEN = MY_GEN
env._LF_SYNC_ACTIVE = true

local opt = type(env.LF_Rejoin) == "table" and env.LF_Rejoin or {}

local WS_PORT = tonumber(opt.port or env.LF_REJOIN_PORT) or 6979
local FPS_CAP = tonumber(opt.fps_cap) or 0
local NO_RENDER = opt.no_render == true
local ANTI_AFK = opt.anti_afk ~= false
local AUTO_FRIEND = opt.auto_friend == true
local DEBUG_LOG = opt.debug ~= false

local HEARTBEAT_SEC = 5
local RETRY_SEC = 3

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")

local me = Players.LocalPlayer
while not me and env._LF_SYNC_GEN == MY_GEN do
    task.wait(0.2)
    me = Players.LocalPlayer
end
if not me or env._LF_SYNC_GEN ~= MY_GEN then
    return
end
local accountName = me.Name

local function logInfo(msg)
    if DEBUG_LOG then
        pcall(print, "[LF-Rejoin] " .. tostring(msg))
    end
end

local function logWarn(msg)
    pcall(warn, "[LF-Rejoin] " .. tostring(msg))
end

-- FPS limiter (0 = disabled)
if FPS_CAP > 0 then
    local fpsFn = setfpscap or set_fps_cap or env.setfpscap or env.set_fps_cap
    if type(fpsFn) == "function" then
        pcall(fpsFn, math.max(5, math.floor(FPS_CAP)))
    end
end

-- Disable 3D rendering when no_render is enabled
if NO_RENDER then
    pcall(function()
        RunService:Set3dRenderingEnabled(false)
    end)
end

-- Prevent 20-minute idle disconnect
if ANTI_AFK then
    pcall(function()
        local vu = game:GetService("VirtualUser")
        me.Idled:Connect(function()
            if env._LF_SYNC_GEN ~= MY_GEN then
                return
            end
            pcall(function()
                vu:CaptureController()
                vu:ClickButton2(Vector2.new())
            end)
        end)
    end)
end

-- Optional server auto-friend loop
if AUTO_FRIEND then
    task.spawn(function()
        local requested = {}
        while env._LF_SYNC_GEN == MY_GEN and task.wait(60) do
            for _, other in ipairs(Players:GetPlayers()) do
                if other ~= me and not requested[other.UserId] then
                    local ok, isFriend = pcall(function()
                        return me:IsFriendsWith(other.UserId)
                    end)
                    requested[other.UserId] = true
                    if ok and not isFriend then
                        pcall(function()
                            me:RequestFriendship(other)
                        end)
                        task.wait(1.5)
                    end
                end
            end
        end
    end)
end

-- Locate executor WebSocket connector safely (NO sparse table ipairs!)
local function resolveWs()
    local function pick(tbl, key)
        if type(tbl) == "table" or type(tbl) == "userdata" then
            local ok, fn = pcall(function()
                return tbl[key]
            end)
            if ok and type(fn) == "function" then
                return fn
            end
        end
        return nil
    end

    local fn
    -- Global & getgenv() WebSocket (Volt / UNC standard)
    fn = pick(WebSocket, "connect") or pick(WebSocket, "Connect") or pick(WebSocket, "new")
    if fn then return fn, "WebSocket" end

    fn = pick(env.WebSocket, "connect") or pick(env.WebSocket, "Connect") or pick(env.WebSocket, "new")
    if fn then return fn, "env.WebSocket" end

    fn = pick(websocket, "connect") or pick(websocket, "Connect")
    if fn then return fn, "websocket" end

    fn = pick(env.websocket, "connect") or pick(env.websocket, "Connect")
    if fn then return fn, "env.websocket" end

    if type(syn) == "table" then
        fn = pick(syn.websocket, "connect") or pick(syn.websocket, "Connect")
        if fn then return fn, "syn.websocket" end
    end
    if type(fluxus) == "table" then
        fn = pick(fluxus.websocket, "connect") or pick(fluxus.websocket, "Connect")
        if fn then return fn, "fluxus.websocket" end
    end
    if type(Krnl) == "table" then
        fn = pick(Krnl.WebSocket, "connect") or pick(Krnl.WebSocket, "Connect")
        if fn then return fn, "Krnl.WebSocket" end
    end
    return nil, nil
end

local connectWs, wsSource = resolveWs()
if not connectWs then
    logWarn("WebSocket API unavailable in this executor (WebSocket.connect not found)")
    env._LF_SYNC_ACTIVE = false
    return
end

local socket = nil
local connected = false
local shuttingDown = false

local function isSocketClosed(ws)
    if not ws then
        return true
    end
    local ok, closed = pcall(function()
        return ws.IsClosed
    end)
    if ok and closed == true then
        return true
    end
    return false
end

local function wsSendRaw(ws, raw)
    local ok, err = pcall(function()
        ws:Send(raw)
    end)
    if ok then
        return true, nil
    end
    -- Fallback for executors exposing dot-call ws.Send(raw) or lowercase ws:send(raw)
    local ok2, err2 = pcall(function()
        if type(ws.Send) == "function" then
            ws.Send(raw)
        elseif type(ws.send) == "function" then
            ws:send(raw)
        else
            error(err)
        end
    end)
    if ok2 then
        return true, nil
    end
    return false, tostring(err2 or err or "send failed")
end

local function wsCloseSafe(ws)
    if not ws then
        return
    end
    local ok = pcall(function()
        ws:Close()
    end)
    if not ok then
        pcall(function()
            if type(ws.Close) == "function" then
                ws.Close()
            elseif type(ws.close) == "function" then
                ws:close()
            end
        end)
    end
end

local function pushFrame(frame)
    if not connected or not socket or isSocketClosed(socket) then
        connected = false
        return false, "not connected to LF-Rejoin"
    end
    frame.username = accountName
    local okJson, raw = pcall(HttpService.JSONEncode, HttpService, frame)
    if not okJson then
        return false, "json encode failed"
    end
    local okSend, sendErr = wsSendRaw(socket, raw)
    if not okSend then
        connected = false
        return false, sendErr
    end
    return true, nil
end

local function normalizeSheetData(raw)
    if raw == nil then
        return nil, nil
    end
    if type(raw) == "table" then
        return raw, nil
    end
    if type(raw) == "string" then
        local okDec, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
        if okDec and type(decoded) == "table" then
            return decoded, nil
        end
        return nil, "invalid sheet json string"
    end
    return nil, "sheet data must be a table or JSON string"
end

local function sendSheetSnapshot(sheetData)
    local parsed, err = normalizeSheetData(sheetData)
    if err then
        return false, err
    end
    if parsed == nil then
        return false, "empty sheet data"
    end
    local frame = { type = "sheet_data" }
    frame["pay" .. "load"] = parsed
    return pushFrame(frame)
end

-- Script hooks exposed for farming scripts
local function setNoteImpl(text, sheetData)
    local okDesc, errDesc = pushFrame({
        command = "desc",
        description = tostring(text or ""),
    })
    if not okDesc then
        return false, errDesc
    end
    if sheetData ~= nil then
        local okSheet, errSheet = sendSheetSnapshot(sheetData)
        if not okSheet then
            return false, errSheet
        end
    end
    return true, nil
end

local hooks = {
    Send = pushFrame,
    SetNote = setNoteImpl,
    SetDescription = setNoteImpl,
    SendSheet = sendSheetSnapshot,
    SetFarming = function(note)
        local body = {
            status = "FARMING",
            serverid = tostring(game.JobId or ""),
        }
        if note ~= nil then
            body.description = tostring(note)
        end
        return pushFrame(body)
    end,
    SetDone = function(note)
        local body = {
            status = "DONE",
            serverid = tostring(game.JobId or ""),
        }
        if note ~= nil then
            body.description = tostring(note)
        end
        return pushFrame(body)
    end,
}
env.LFRejoin = hooks

-- Notify server-hop teleport (guarded so executor signal quirks never abort startup)
pcall(function()
    me.OnTeleport:Connect(function(state)
        if env._LF_SYNC_GEN ~= MY_GEN then
            return
        end
        if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress then
            pushFrame({
                command = "diag",
                event = "teleport",
            })
        end
    end)
end)

-- Notify Roblox error prompts immediately
pcall(function()
    GuiService.ErrorMessageChanged:Connect(function()
        if env._LF_SYNC_GEN ~= MY_GEN then
            return
        end
        local okCode, errEnum = pcall(function()
            return GuiService:GetErrorCode()
        end)
        local code = (okCode and errEnum and errEnum.Value) or 0
        if code == 0 then
            return
        end
        local name = (okCode and errEnum and errEnum.Name) or "Unknown"
        local okMsg, msg = pcall(function()
            return GuiService:GetErrorMessage()
        end)
        pushFrame({
            command = "diag",
            event = "disconnect",
            code = code,
            name = tostring(name),
            message = okMsg and tostring(msg or "") or "",
        })
    end)
end)

-- Notify clean client leave
pcall(function()
    Players.PlayerRemoving:Connect(function(plr)
        if env._LF_SYNC_GEN ~= MY_GEN then
            return
        end
        if plr == me then
            shuttingDown = true
            pushFrame({
                command = "diag",
                event = "offline",
                code = 285,
                name = "DisconnectClientRequest",
            })
            wsCloseSafe(socket)
        end
    end)
end)

-- Try both bare and trailing-slash loopback endpoints (handles strict Rust/C++ WS parsers like Volt)
local WS_ENDPOINTS = {
    string.format("ws://127.0.0.1:%d/", WS_PORT),
    string.format("ws://127.0.0.1:%d", WS_PORT),
    string.format("ws://localhost:%d/", WS_PORT),
    string.format("ws://localhost:%d", WS_PORT),
}

local function connectAnyEndpoint()
    local lastErr = "no endpoint responded"
    for _, url in ipairs(WS_ENDPOINTS) do
        local ok, wsOrErr = pcall(connectWs, url)
        if ok and wsOrErr then
            return wsOrErr, url, nil
        end
        lastErr = tostring(wsOrErr or "connect returned nil")
    end
    return nil, WS_ENDPOINTS[1], lastErr
end

-- WebSocket session & heartbeat worker
task.spawn(function()
    local lastWarnAt = 0
    while not shuttingDown and env._LF_SYNC_GEN == MY_GEN do
        local ws, usedUrl, connErr = connectAnyEndpoint()
        if ws then
            socket = ws
            connected = true
            logInfo(string.format("Connected (%s -> %s) as %s", tostring(wsSource), tostring(usedUrl), accountName))

            pcall(function()
                if ws.OnMessage then
                    ws.OnMessage:Connect(function(raw)
                        local okDec, msg = pcall(HttpService.JSONDecode, HttpService, raw)
                        if okDec and type(msg) == "table" and msg.command == "done_ack" then
                            env._LF_DONE_ACK = true
                        end
                    end)
                end
            end)

            pcall(function()
                if ws.OnClose then
                    ws.OnClose:Connect(function()
                        if socket == ws then
                            connected = false
                        end
                    end)
                end
            end)

            local okOnline, errOnline = pushFrame({
                command = "online",
                serverid = tostring(game.JobId or ""),
            })
            if not okOnline then
                logWarn("Failed to send online frame: " .. tostring(errOnline))
            end

            while connected and not shuttingDown and env._LF_SYNC_GEN == MY_GEN do
                task.wait(HEARTBEAT_SEC)
                if not connected or shuttingDown or env._LF_SYNC_GEN ~= MY_GEN or isSocketClosed(ws) then
                    break
                end
                local okPing, errPing = pushFrame({
                    command = "ping",
                    serverid = tostring(game.JobId or ""),
                })
                if not okPing then
                    logWarn("Heartbeat send failed: " .. tostring(errPing))
                    break
                end
            end

            if socket == ws then
                connected = false
                socket = nil
            end
            wsCloseSafe(ws)
        else
            local now = os.clock()
            if (now - lastWarnAt) >= 15 then
                lastWarnAt = now
                logWarn(string.format("WS connect failed (port %d via %s): %s", WS_PORT, tostring(wsSource), tostring(connErr)))
            end
        end

        if not shuttingDown and env._LF_SYNC_GEN == MY_GEN then
            task.wait(RETRY_SEC)
        end
    end
end)
