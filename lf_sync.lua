--[[
    LF-Rejoin Client Sync (`lf_sync.lua`)
    Official Repo: https://github.com/Jetskix2/LF-Rejoin
    Raw URL: https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua
    Compatible with: Volt, Spellex, Wave, Potassium, Synapse/UNC executors
    Transport: Native WebSocket (primary) + automatic HTTP Heartbeat fallback on same port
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
local COMPAT_HORST = opt.compat_horst ~= false
local COMPAT_RAM = opt.compat_ram ~= false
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

-- Locate executor HTTP request function for automatic fallback
local function resolveHttpRequest()
    if type(request) == "function" then return request, "request" end
    if type(env.request) == "function" then return env.request, "env.request" end
    if type(http_request) == "function" then return http_request, "http_request" end
    if type(env.http_request) == "function" then return env.http_request, "env.http_request" end
    if type(http) == "table" and type(http.request) == "function" then return http.request, "http.request" end
    if type(env.http) == "table" and type(env.http.request) == "function" then return env.http.request, "env.http.request" end
    if type(syn) == "table" and type(syn.request) == "function" then return syn.request, "syn.request" end
    if type(fluxus) == "table" and type(fluxus.request) == "function" then return fluxus.request, "fluxus.request" end
    return nil, nil
end

local connectWs, wsSource = resolveWs()
local detectedHttpFn, httpSource = resolveHttpRequest()
if detectedHttpFn and not env._LF_RAW_HTTP_REQ then
    env._LF_RAW_HTTP_REQ = detectedHttpFn
end
local httpReqFn = env._LF_RAW_HTTP_REQ or detectedHttpFn

local socket = nil
local connected = false
local transportMode = nil -- "ws" or "http"
local activeHttpBase = nil
local shuttingDown = false
local pendingDesc = nil
local hasPendingDesc = false
local pendingSheet = nil
local pendingStatusFrame = nil
local lastSyncedDesc = nil

local function urlEncode(str)
    local ok, res = pcall(HttpService.UrlEncode, HttpService, tostring(str or ""))
    if ok and type(res) == "string" then
        return res
    end
    return tostring(str or ""):gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end)
end

local HTTP_BASES = {
    string.format("http://127.0.0.1:%d/lf-hb", WS_PORT),
    string.format("http://localhost:%d/lf-hb", WS_PORT),
}

local function httpGetRaw(url)
    if httpReqFn then
        local ok, res = pcall(httpReqFn, { Url = url, Method = "GET" })
        if ok and type(res) == "table" then
            local code = tonumber(res.StatusCode or res.status_code or res.Status or 0) or 0
            if code >= 200 and code < 300 then
                return true, tostring(res.Body or res.body or "")
            end
            return false, "http " .. tostring(code)
        elseif ok and type(res) == "string" then
            return true, res
        end
    end
    local okGet, bodyOrErr = pcall(function()
        return game:HttpGet(url)
    end)
    if okGet and type(bodyOrErr) == "string" then
        return true, bodyOrErr
    end
    return false, tostring(bodyOrErr or "http failed")
end

local function httpSendFrame(frame, baseOverride)
    local base = baseOverride or activeHttpBase
    if not base then
        return false, "no http endpoint"
    end
    local cmd = tostring(frame.command or "")
    if cmd == "" then
        if frame.type == "sheet_data" then
            cmd = "sheet"
        elseif frame.status ~= nil then
            cmd = "status"
        else
            cmd = "ping"
        end
    end
    local parts = {
        "cmd=" .. urlEncode(cmd),
        "u=" .. urlEncode(accountName),
    }
    if frame.serverid ~= nil and tostring(frame.serverid) ~= "" then
        table.insert(parts, "job=" .. urlEncode(frame.serverid))
    end
    if frame.status ~= nil then
        table.insert(parts, "st=" .. urlEncode(frame.status))
    end
    if frame.description ~= nil then
        table.insert(parts, "desc=" .. urlEncode(frame.description))
    end
    if frame.event ~= nil then
        table.insert(parts, "event=" .. urlEncode(frame.event))
    end
    if frame.code ~= nil then
        table.insert(parts, "code=" .. urlEncode(tostring(frame.code)))
    end
    if frame.name ~= nil then
        table.insert(parts, "name=" .. urlEncode(frame.name))
    end
    if frame.message ~= nil then
        table.insert(parts, "msg=" .. urlEncode(frame.message))
    end
    local sheetPayload = frame["pay" .. "load"]
    if sheetPayload ~= nil then
        local okEnc, enc = pcall(HttpService.JSONEncode, HttpService, sheetPayload)
        if okEnc and type(enc) == "string" then
            table.insert(parts, "sheet=" .. urlEncode(enc))
        end
    end
    local url = base .. "?" .. table.concat(parts, "&")
    local ok, body = httpGetRaw(url)
    if not ok then
        return false, body
    end
    if type(body) == "string" and body:find('"ok":true', 1, true) then
        return true, nil
    end
    return false, "unexpected response"
end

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
    if not connected then
        return false, "not connected to LF-Rejoin"
    end
    if transportMode == "http" then
        local okHttp, errHttp = httpSendFrame(frame)
        if not okHttp then
            connected = false
            return false, errHttp
        end
        return true, nil
    end
    if not socket or isSocketClosed(socket) then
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
    if not connected then
        pendingSheet = parsed
        return true, nil
    end
    local frame = { type = "sheet_data" }
    frame["pay" .. "load"] = parsed
    local ok, sendErr = pushFrame(frame)
    if not ok then
        pendingSheet = parsed
        return true, nil
    end
    pendingSheet = nil
    return true, sendErr
end

-- Script hooks exposed for farming scripts (queues safely if called before initial connect)
local function setNoteImpl(text, sheetData)
    local noteText = tostring(text or "")
    lastSyncedDesc = noteText
    local okSent = false
    if connected then
        okSent = pushFrame({
            command = "desc",
            description = noteText,
        })
    end
    if okSent then
        hasPendingDesc = false
        pendingDesc = nil
    else
        pendingDesc = noteText
        hasPendingDesc = true
    end
    if sheetData ~= nil then
        local okSheet, errSheet = sendSheetSnapshot(sheetData)
        if not okSheet then
            return false, errSheet
        end
    end
    return true, nil
end

local function sendStatusImpl(statusName, note)
    local body = {
        status = tostring(statusName or "FARMING"),
        serverid = tostring(game.JobId or ""),
    }
    if note ~= nil then
        local noteStr = tostring(note)
        lastSyncedDesc = noteStr
        body.description = noteStr
    end
    if connected then
        local ok, _ = pushFrame(body)
        if ok then
            pendingStatusFrame = nil
            return true, nil
        end
    end
    pendingStatusFrame = body
    return true, nil
end

local function flushPendingOnConnect()
    if env._LF_SYNC_GEN ~= MY_GEN or not connected then
        return
    end
    local descToSync = hasPendingDesc and pendingDesc or lastSyncedDesc
    if descToSync ~= nil then
        local ok = pushFrame({
            command = "desc",
            description = tostring(descToSync),
        })
        if ok then
            hasPendingDesc = false
            pendingDesc = nil
        end
    end
    if pendingSheet ~= nil then
        local frame = { type = "sheet_data" }
        frame["pay" .. "load"] = pendingSheet
        if pushFrame(frame) then
            pendingSheet = nil
        end
    end
    if pendingStatusFrame ~= nil then
        if pushFrame(pendingStatusFrame) then
            pendingStatusFrame = nil
        end
    end
end

local hooks = {
    Send = pushFrame,
    SetNote = setNoteImpl,
    SetDescription = setNoteImpl,
    SendSheet = sendSheetSnapshot,
    SetFarming = function(note)
        return sendStatusImpl("FARMING", note)
    end,
    SetDone = function(note)
        return sendStatusImpl("DONE", note)
    end,
}
env.LFRejoin = hooks

-- Shared script-compatibility bridge for standalone log scripts in Auto Execute
local function setSharedGlobal(name, val)
    pcall(function() env[name] = val end)
    pcall(function() _G[name] = val end)
end

if COMPAT_HORST then
    local function bridgeSetDesc(text, sheetData)
        if type(text) == "table" and type(sheetData) == "string" then
            return setNoteImpl(sheetData, text)
        end
        return setNoteImpl(text, sheetData)
    end
    setSharedGlobal("Horst_SetDescription", bridgeSetDesc)
    setSharedGlobal("Horst_SetFarming", hooks.SetFarming)
    setSharedGlobal("Horst_AccountChangeDone", hooks.SetDone)
end

if COMPAT_RAM then
    local function matchesLocalAccount(acc)
        if acc == nil or acc == "" then
            return true
        end
        return tostring(acc):lower() == accountName:lower()
    end

    local ramMeta = {}
    ramMeta.__index = ramMeta
    function ramMeta:SetDescription(desc)
        if matchesLocalAccount(self._account) then
            return setNoteImpl(desc)
        end
        return true
    end
    function ramMeta:GetDescription()
        return tostring(lastSyncedDesc or "")
    end
    function ramMeta:SetAlias(alias)
        if matchesLocalAccount(self._account) then
            return setNoteImpl(alias)
        end
        return true
    end
    function ramMeta:GetAlias()
        return tostring(lastSyncedDesc or "")
    end
    function ramMeta:SetServer(_jobId)
        return true
    end
    function ramMeta:IsOnline()
        return true
    end

    local ramClass = {
        new = function(accName, _pwd)
            return setmetatable({ _account = tostring(accName or accountName) }, ramMeta)
        end,
    }
    setSharedGlobal("RAMAccount", ramClass)
    setSharedGlobal("RAM_SetDescription", function(desc) return setNoteImpl(desc) end)
    if type(env.SetDescription) ~= "function" and type(_G.SetDescription) ~= "function" then
        setSharedGlobal("SetDescription", function(desc) return setNoteImpl(desc) end)
    end

    -- Intercept local RAM WebServer calls (e.g. localhost:7963/SetDescription) without affecting Spellex / other URLs
    local function urlDecode(str)
        local s = tostring(str or ""):gsub("+", " ")
        return (s:gsub("%%(%x%x)", function(hex)
            return string.char(tonumber(hex, 16))
        end))
    end

    local function parseQueryParams(q)
        local map = {}
        for pair in tostring(q or ""):gmatch("[^&]+") do
            local k, v = pair:match("^([^=]+)=?(.*)$")
            if k then
                map[urlDecode(k):lower()] = urlDecode(v)
            end
        end
        return map
    end

    local function tryHandleRamHttp(reqTbl)
        if env._LF_SYNC_GEN ~= MY_GEN or type(reqTbl) ~= "table" then
            return nil
        end
        local url = tostring(reqTbl.Url or reqTbl.url or "")
        local pathAndQuery = url:match("^https?://127%.0%.0%.1:?%d*(/.*)$")
            or url:match("^https?://localhost:?%d*(/.*)$")
        if not pathAndQuery then
            return nil
        end
        local pathOnly, queryStr = pathAndQuery:match("^([^?]+)%??(.*)$")
        local route = tostring(pathOnly or ""):lower()
        if route ~= "/setdescription" and route ~= "/setalias" and route ~= "/getdescription" then
            return nil
        end
        local q = parseQueryParams(queryStr)
        if not matchesLocalAccount(q.account or q.username or q.user) then
            return nil
        end
        if route == "/getdescription" then
            return {
                Success = true,
                StatusCode = 200,
                StatusMessage = "OK",
                Body = tostring(lastSyncedDesc or ""),
                Headers = {},
            }
        end
        local val = reqTbl.Body or reqTbl.body
        if val == nil or tostring(val) == "" then
            val = q.description or q.desc or q.alias or q.value or ""
        end
        setNoteImpl(val)
        return {
            Success = true,
            StatusCode = 200,
            StatusMessage = "OK",
            Body = "OK",
            Headers = {},
        }
    end

    local baseReq = env._LF_RAW_HTTP_REQ
    if type(baseReq) == "function" then
        local wrappedReq = function(reqTbl)
            local intercepted = tryHandleRamHttp(reqTbl)
            if intercepted then
                return intercepted
            end
            return baseReq(reqTbl)
        end
        pcall(function() if type(env.request) == "function" or env.request == nil then env.request = wrappedReq end end)
        pcall(function() if type(env.http_request) == "function" then env.http_request = wrappedReq end end)
        pcall(function() if type(_G.request) == "function" then _G.request = wrappedReq end end)
        pcall(function() if type(_G.http_request) == "function" then _G.http_request = wrappedReq end end)
        pcall(function()
            if type(http) == "table" and type(http.request) == "function" then
                http.request = wrappedReq
            end
        end)
        pcall(function()
            if type(syn) == "table" and type(syn.request) == "function" then
                syn.request = wrappedReq
            end
        end)
    end
end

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

-- Notify Roblox error prompts immediately (WS primary + HTTP fallback even before WS connects)
local lastReportedErrAt = 0
local lastReportedErrKey = ""
local function reportGuiErrorIfAny()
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
    local msgStr = okMsg and tostring(msg or "") or ""
    local errKey = tostring(code) .. "|" .. tostring(name)
    local nowClock = os.clock()
    if errKey == lastReportedErrKey and (nowClock - lastReportedErrAt) < 3 then
        return
    end
    lastReportedErrKey = errKey
    lastReportedErrAt = nowClock
    local frame = {
        command = "diag",
        event = "disconnect",
        code = code,
        name = tostring(name),
        message = msgStr,
    }
    local sent = pushFrame(frame)
    if not sent then
        for _, base in ipairs(HTTP_BASES) do
            local okH = httpSendFrame(frame, base)
            if okH then
                break
            end
        end
    end
end

pcall(function()
    GuiService.ErrorMessageChanged:Connect(function()
        if env._LF_SYNC_GEN ~= MY_GEN then
            return
        end
        reportGuiErrorIfAny()
    end)
    task.defer(function()
        if env._LF_SYNC_GEN == MY_GEN then
            reportGuiErrorIfAny()
        end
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
            if transportMode == "http" then
                pcall(httpSendFrame, { command = "offline" })
            else
                pushFrame({
                    command = "diag",
                    event = "offline",
                    code = 285,
                    name = "DisconnectClientRequest",
                })
                wsCloseSafe(socket)
            end
        end
    end)
end)

local WS_ENDPOINTS = {
    string.format("ws://127.0.0.1:%d/", WS_PORT),
    string.format("ws://127.0.0.1:%d", WS_PORT),
    string.format("ws://localhost:%d/", WS_PORT),
    string.format("ws://localhost:%d", WS_PORT),
}

local function connectAnyWsEndpoint()
    if not connectWs then
        return nil, WS_ENDPOINTS[1], "WebSocket API unavailable"
    end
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

local function connectAnyHttpEndpoint()
    local lastErr = "http heartbeat unavailable"
    for _, base in ipairs(HTTP_BASES) do
        local ok, err = httpSendFrame({
            command = "online",
            serverid = tostring(game.JobId or ""),
        }, base)
        if ok then
            return base, nil
        end
        lastErr = tostring(err or "http failed")
    end
    return nil, lastErr
end

-- Session & heartbeat worker (WebSocket first, automatic HTTP fallback if WS blocked)
task.spawn(function()
    local lastWarnAt = 0
    while not shuttingDown and env._LF_SYNC_GEN == MY_GEN do
        local ws, usedUrl, wsErr = connectAnyWsEndpoint()
        if ws then
            socket = ws
            transportMode = "ws"
            activeHttpBase = nil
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
            flushPendingOnConnect()
            reportGuiErrorIfAny()

            while connected and not shuttingDown and env._LF_SYNC_GEN == MY_GEN do
                task.wait(HEARTBEAT_SEC)
                if not connected or shuttingDown or env._LF_SYNC_GEN ~= MY_GEN or isSocketClosed(ws) then
                    break
                end
                reportGuiErrorIfAny()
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
                transportMode = nil
            end
            wsCloseSafe(ws)
        else
            -- Automatic HTTP heartbeat fallback on the same LF-Rejoin port
            local httpBase, httpErr = connectAnyHttpEndpoint()
            if httpBase then
                socket = nil
                transportMode = "http"
                activeHttpBase = httpBase
                connected = true
                logInfo(string.format("Connected (HTTP %s -> %s) as %s", tostring(httpSource or "HttpGet"), httpBase, accountName))

                local fails = 0
                flushPendingOnConnect()
                reportGuiErrorIfAny()
                while connected and not shuttingDown and env._LF_SYNC_GEN == MY_GEN do
                    task.wait(HEARTBEAT_SEC)
                    if not connected or shuttingDown or env._LF_SYNC_GEN ~= MY_GEN then
                        break
                    end
                    reportGuiErrorIfAny()
                    local okPing, errPing = httpSendFrame({
                        command = "ping",
                        serverid = tostring(game.JobId or ""),
                    })
                    if okPing then
                        fails = 0
                    else
                        fails = fails + 1
                        if fails >= 3 then
                            logWarn("HTTP heartbeat lost: " .. tostring(errPing))
                            break
                        end
                    end
                end
                connected = false
                transportMode = nil
                activeHttpBase = nil
            else
                local now = os.clock()
                if (now - lastWarnAt) >= 15 then
                    lastWarnAt = now
                    logWarn(string.format("Connect failed (port %d | WS=%s | HTTP=%s)", WS_PORT, tostring(wsErr), tostring(httpErr)))
                end
            end
        end

        if not shuttingDown and env._LF_SYNC_GEN == MY_GEN then
            task.wait(RETRY_SEC)
        end
    end
end)
