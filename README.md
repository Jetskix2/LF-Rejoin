# ⚡ LF-Rejoin — Lua API Documentation

คู่มือเชื่อมสคริปต์กับโปรแกรม **LF-Rejoin** ผ่านพอร์ต `6979` สำหรับขึ้นสถานะ **`ONLINE`**, แสดงข้อมูลหน้าตาราง (**Description**), และตัดสถานะ **`FARMING`** / **`DONE`**

---

## 1. การติดตั้ง (Auto Execute)

วางโค้ดนี้ไว้ในโฟลเดอร์ `autoexec` ของ Executor:

```lua
getgenv().LF_Rejoin = {
    port = 6979,          -- พอร์ตที่ตรงกับโปรแกรม
    fps_cap = 0,          -- 0 = ปิด, ใส่เลข เช่น 30 เพื่อล็อก FPS
    no_render = false,    -- true = ปิดภาพ 3D ลดสเปค
    anti_afk = true,      -- true = กันหลุด AFK 20 นาที
    auto_friend = false,  -- true = แอดเพื่อนในเซิร์ฟอัตโนมัติ
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua"))()
```

---

## 2. คำสั่งหลัก (`getgenv().LFRejoin`)

| คำสั่ง | หน้าที่ |
|---|---|
| `LFRejoin.SetNote(text)` | แสดง/อัปเดตข้อความในช่อง **Description** (รองรับอีโมจิและภาษาไทย) |
| `LFRejoin.SetFarming(note)` | เปลี่ยนสถานะเป็น **`FARMING`** (ใส่ข้อความเพิ่มได้) |
| `LFRejoin.SetDone(note)` | แจ้งฟาร์มครบแล้ว **`DONE`** *(คืนค่า `true, nil` เมื่อส่งสำเร็จ)* |

```lua
local LF = getgenv().LFRejoin
if LF then
    LF.SetNote("⭐ Level: 2550 | 💰 Beli: 12.5M | 💎 Frag: 45,000")
    LF.SetFarming("Auto Farm — Sea 3")

    local gems = 1000
    if gems >= 500 then
        local ok, err = LF.SetDone("ครบ 500 เพชรแล้ว")
        if not ok then
            warn("[LF-Rejoin]", err)
        end
    end
end
```

---

## 3. ตัวอย่างสคริปต์ดึงของในเกมขึ้น Description (แยกไฟล์ใน Auto Execute)

สร้างอีกไฟล์ใน `autoexec` เพื่อดึงค่าในเกมส่งขึ้นช่อง **Description** อัตโนมัติ:

```lua
repeat task.wait() until game:IsLoaded()
local lp = game:GetService("Players").LocalPlayer
while not lp do task.wait(0.2); lp = game:GetService("Players").LocalPlayer end
while not getgenv().LFRejoin do task.wait(0.5) end

local LF = getgenv().LFRejoin
local function fmt(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local TARGET_GEMS = 100000
local doneSent = false

while task.wait(15) do
    local stats = lp:FindFirstChild("leaderstats")
    local level = (stats and stats:FindFirstChild("Level") and stats.Level.Value) or lp:GetAttribute("Level") or 0
    local gold  = (stats and stats:FindFirstChild("Gold")  and stats.Gold.Value)  or lp:GetAttribute("Gold")  or 0
    local gems  = (stats and stats:FindFirstChild("Gems")  and stats.Gems.Value)  or lp:GetAttribute("Gems")  or 0

    LF.SetNote(string.format("⭐ Level: %s | 💰 Gold: %s | 💎 Gems: %s", fmt(level), fmt(gold), fmt(gems)))

    if TARGET_GEMS > 0 and not doneSent and (tonumber(gems) or 0) >= TARGET_GEMS then
        if LF.SetDone("ครบ " .. fmt(TARGET_GEMS) .. " เพชรแล้ว") then
            doneSent = true
        end
    end
end
```

---

© 2026 LF-Shop. All Rights Reserved By **Jetx**
