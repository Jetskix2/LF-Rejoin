--[[
    LF-Rejoin Client Sync (`lf_sync.lua`)
    Official Repo: https://github.com/Jetskix2/LF-Rejoin
    Raw URL: https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua
]]

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local env = (getgenv and getgenv()) or _G
if env._LF_SYNC_ACTIVE then
    return
end
env._LF_SYNC_ACTIVE = true

local opt = type(env.LF_Rejoin) == "table" and env.LF_Rejoin or {}

local WS_PORT = tonumber(opt.port or env.LF_REJOIN_PORT) or 6979
local WS_ENDPOINT = string.format("ws://127.0.0.1:%d", WS_PORT)
local FPS_CAP = tonumber(opt.fps_cap) or 0
local NO_RENDER = opt.no_render == true
local ANTI_AFK = opt.anti_afk ~= false
local AUTO_FRIEND = opt.auto_friend == true

local HEARTBEAT_SEC = 5
local RETRY_SEC = 3

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")

local me = Players.LocalPlayer
while not me do
    task.wait(0.2)
    me = Players.LocalPlayer
end
local accountName = me.Name

-- FPS limiter (0 = disabled)
if FPS_CAP > 0 and type(setfpscap) == "function" then
    pcall(setfpscap, math.max(5, math.floor(FPS_CAP)))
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
        while task.wait(60) do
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

-- Locate executor WebSocket connector
local function resolveWs()
    local candidates = {
        WebSocket and WebSocket.connect,
        WebSocket and WebSocket.Connect,
        websocket and websocket.connect,
        syn and syn.websocket and syn.websocket.connect,
        fluxus and fluxus.websocket and fluxus.websocket.connect,
        Krnl and Krnl.WebSocket and Krnl.WebSocket.connect,
    }
    for _, fn in ipairs(candidates) do
        if type(fn) == "function" then
            return fn
        end
    end
    return nil
end

local connectWs = resolveWs()
if not connectWs then
    warn("[LF-Rejoin] WebSocket API unavailable in this executor")
    env._LF_SYNC_ACTIVE = false
    return
end

local socket = nil
local connected = false
local shuttingDown = false

local function pushFrame(frame)
    if not connected or not socket then
        return false, "not connected to LF-Rejoin"
    end
    frame.username = accountName
    local okJson, raw = pcall(HttpService.JSONEncode, HttpService, frame)
    if not okJson then
        return false, "json encode failed"
    end
    local okSend, sendErr = pcall(function()
        socket:Send(raw)
    end)
    if not okSend then
        connected = false
        return false, tostring(sendErr or "send failed")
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

-- Notify server-hop teleport
me.OnTeleport:Connect(function(state)
    if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress then
        pushFrame({
            command = "diag",
            event = "teleport",
        })
    end
end)

-- Notify Roblox error prompts immediately
GuiService.ErrorMessageChanged:Connect(function()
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

-- Notify clean client leave
Players.PlayerRemoving:Connect(function(plr)
    if plr == me then
        shuttingDown = true
        pushFrame({
            command = "diag",
            event = "offline",
            code = 285,
            name = "DisconnectClientRequest",
        })
        if socket then
            pcall(function()
                socket:Close()
            end)
        end
    end
end)

-- WebSocket session & heartbeat worker
task.spawn(function()
    while not shuttingDown do
        local ok, ws = pcall(connectWs, WS_ENDPOINT)
        if ok and ws then
            socket = ws
            connected = true

            if ws.OnMessage then
                pcall(function()
                    ws.OnMessage:Connect(function(raw)
                        local okDec, msg = pcall(HttpService.JSONDecode, HttpService, raw)
                        if okDec and type(msg) == "table" and msg.command == "done_ack" then
                            env._LF_DONE_ACK = true
                        end
                    end)
                end)
            end

            if ws.OnClose then
                pcall(function()
                    ws.OnClose:Connect(function()
                        if socket == ws then
                            connected = false
                        end
                    end)
                end)
            end

            pushFrame({
                command = "online",
                serverid = tostring(game.JobId or ""),
            })

            while connected and not shuttingDown do
                task.wait(HEARTBEAT_SEC)
                if not connected or shuttingDown then
                    break
                end
                if not pushFrame({ command = "ping", serverid = tostring(game.JobId or "") }) then
                    break
                end
            end

            if socket == ws then
                connected = false
                socket = nil
            end
            pcall(function()
                ws:Close()
            end)
        end

        if not shuttingDown then
            task.wait(RETRY_SEC)
        end
    end
end)
