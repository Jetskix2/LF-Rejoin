# ⚡ LF-Rejoin — Lua API Documentation

คู่มือเชื่อมสคริปต์ฟาร์มกับโปรแกรม **LF-Rejoin** ผ่านพอร์ต `6979` สำหรับรายงานสถานะ **`ONLINE`**, แสดงรายละเอียดของในเกมในช่อง **`DESCRIPTION`**, และแจ้งจบงาน **`DONE`** แบบอัตโนมัติ

---

## 1. การติดตั้งตัวเชื่อม (Auto Execute)

สร้างไฟล์ใหม่ (เช่น `lf_sync.luau`) ไว้ในโฟลเดอร์ **`autoexec`** ของ Executor (รองรับ Volt, Spellex, Wave และ Executor ที่รองรับ WebSocket/HTTP ทั่วไป) เพื่อให้ตัวเกมเชื่อมต่อกับโปรแกรมทุกครั้งที่เปิดเกม:

```lua
getgenv().LF_Rejoin = {
    port = 6979,          -- พอร์ต WebSocket (ต้องตรงกับหน้า Settings -> Connections บนโปรแกรม)
    fps_cap = 0,          -- จำกัด FPS (0 = ไม่จำกัด, แนะนำ 15-30 หรือตามหน้า Performance)
    no_render = false,    -- true = ปิดการเรนเดอร์ภาพ 3D ช่วยลดกินสเปค GPU/CPU
    anti_afk = true,      -- true = กันโดนเตะเมื่อยืนนิ่งเกิน 20 นาที
    auto_friend = false,  -- true = แอดเพื่อนในเซิร์ฟเวอร์อัตโนมัติทุก 1 นาที
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua"))()
```

### คำอธิบายการตั้งค่า

| ตัวแปร | ค่าเริ่มต้น | ความหมาย |
|---|---|---|
| `port` | `6979` | เลขพอร์ตที่ใช้ส่งข้อมูลเข้าโปรแกรม LF-Rejoin |
| `fps_cap` | `0` | ใส่ตัวเลขเพื่อจำกัด FPS ในเกม (`0` คือไม่ล็อก) |
| `no_render` | `false` | ตั้ง `true` เพื่อปิดภาพ 3D ในหน้าต่างเกม ลดภาระเครื่องเวลาเปิดหลายจอ |
| `anti_afk` | `true` | ป้องกันเกมตัดการเชื่อมต่อจากระบบ Idle 20 นาที |
| `auto_friend` | `false` | ส่งคำขอเป็นเพื่อนกับผู้เล่นในเซิร์ฟอัตโนมัติทุก 60 วินาที |

> **ทำงานอัตโนมัติ:** เมื่อเข้าเกมและตัวเชื่อมโหลดเสร็จ โปรแกรมจะเปลี่ยนสถานะไอดีเป็น **`ONLINE` / `FARMING`** ให้เอง พร้อมสร้างชุดคำสั่ง `getgenv().LFRejoin` ไว้ให้สคริปต์ฟาร์มเรียกใช้ต่อ

---

## 2. คำสั่งหลัก (`getgenv().LFRejoin`)

### 2.1 `LFRejoin.SetNote(text, sheetData)`
ส่งข้อความไปแสดงในคอลัมน์ **`DESCRIPTION`** บนหน้าโปรแกรม (เรียกซ้ำเมื่อค่าในเกมเปลี่ยนได้ตลอด รองรับภาษาไทย, อีโมจิ, และสัญลักษณ์คั่นอย่าง `|` หรือ `┇`)

- `text` *(string, จำเป็น)*: ข้อความที่จะแสดงในช่อง **Description**
- `sheetData` *(table, ไม่บังคับ)*: ตารางข้อมูลเสริมสำหรับ Snapshot/Sheet
- **ค่าตอบกลับ:** คืนค่า `true, nil` เมื่อส่งสำเร็จ หรือ `false, "สาเหตุ"` เมื่อส่งไม่สำเร็จ *(หากเรียกก่อนเชื่อมเสร็จ ระบบจะจำค่าล่าสุดไว้แล้วส่งตามให้ทันทีที่เชื่อมสำเร็จ)*

```lua
local LF = getgenv().LFRejoin
if LF then
    -- แบบส่งเฉพาะข้อความ Description
    LF.SetNote("⭐ Lv. 2550 | 💰 Beli: 12.5M | 💎 Frag: 45,000")

    -- แบบส่งข้อความพร้อมแนบตารางข้อมูลเสริม
    local ok, err = LF.SetNote("⭐ Lv. 2550 | 💰 12.5M", { Level = 2550, Beli = 12500000 })
    if not ok then
        warn("[LF-Rejoin] SetNote ผิดพลาด:", err)
    end
end
```

### 2.2 `LFRejoin.SetDone(note)`
แจ้งโปรแกรมว่าไอดีนี้ **ฟาร์มครบเป้าหมายแล้ว (`DONE`)** เมื่อส่งคำสั่งสำเร็จ สถานะบัญชีจะเปลี่ยนเป็น **`DONE`** ทันที (และถ้าเปิดสลับไอดีอัตโนมัติไว้ โปรแกรมจะปิดหน้าต่างนี้แล้วเปิดไอดีสำรองขึ้นมาฟาร์มต่อให้ *ต้องเปิดใช้งาน Premium Key*)

- `note` *(string, ไม่บังคับ)*: ข้อความสรุปท้ายที่จะอัปเดตลงช่อง **Description** พร้อมกัน
- **ค่าตอบกลับ:** คืนค่า `true, nil` เมื่อส่งสำเร็จ หรือ `false, "สาเหตุ"` เมื่อส่งไม่สำเร็จ

```lua
local gems = 1000
if gems >= 500 then
    local LF = getgenv().LFRejoin
    if LF then
        local ok, err = LF.SetDone("✅ ครบ 500 เพชรแล้ว")
        if ok then
            print("[LF-Rejoin] แจ้ง DONE สำเร็จ")
        else
            warn("[LF-Rejoin] แจ้ง DONE ไม่สำเร็จ:", err)
        end
    end
end
```

---

## 3. ตัวอย่างสคริปต์ดึงของในเกมขึ้น Description (วางแยกไฟล์ใน Auto Execute)

แนะนำให้ **สร้างแยกเป็นอีกไฟล์** (เช่น `my_log.luau`) ไว้ในโฟลเดอร์ `autoexec` คู่กับไฟล์ในข้อ 1 เพื่อให้สคริปต์คอยดึงค่าในเกมส่งเข้า **LF-Rejoin** เป็นระยะโดยไม่ต้องแก้ไขไฟล์ตัวเชื่อม:

```lua
repeat task.wait() until game:IsLoaded()

-- 1) รอ LocalPlayer และรอให้ตัวเชื่อม LFRejoin พร้อมใช้งาน
local Players = game:GetService("Players")
local lp = Players.LocalPlayer
while not lp do
    task.wait(0.2)
    lp = Players.LocalPlayer
end

while not getgenv().LFRejoin do
    task.wait(0.5)
end
local LF = getgenv().LFRejoin

-- 2) ตัวช่วยจัดตัวเลขใส่ลูกน้ำ (เช่น 1250000 -> 1,250,000)
local function fmt(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- 3) ตัวช่วยดึงค่าจาก leaderstats / Data / Attribute (ปรับแก้ให้ตรงกับแมพที่เล่นได้)
local function readStat(names, fallback)
    local ok, val = pcall(function()
        local stats = lp:FindFirstChild("leaderstats") or lp:FindFirstChild("Data")
        for _, key in ipairs(names) do
            if stats then
                local obj = stats:FindFirstChild(key)
                if obj and obj.Value ~= nil then
                    return obj.Value
                end
            end
            local attr = lp:GetAttribute(key)
            if attr ~= nil then
                return attr
            end
        end
        return nil
    end)
    return (ok and val ~= nil) and val or (fallback or 0)
end

-- 4) ตั้งค่ารอบอัปเดตและส่งข้อความขึ้น Description
local UPDATE_EVERY_SEC = 15   -- อัปเดตทุก 15 วินาที (แนะนำ 10-30 วิ)

while task.wait(UPDATE_EVERY_SEC) do
    local level = readStat({ "Level", "Lv", "Lvl" }, 0)
    local gold  = readStat({ "Gold", "Cash", "Money", "Coins", "Beli" }, 0)
    local gems  = readStat({ "Gems", "Diamonds", "Fragments" }, 0)

    -- จัดรูปแบบข้อความตามต้องการ แล้วส่งเข้า LF.SetNote
    local text = string.format(
        "⭐ Level: %s ┇ 💰 Gold: %s ┇ 💎 Gems: %s",
        fmt(level), fmt(gold), fmt(gems)
    )
    LF.SetNote(text)
end
```

> **วิธีปรับให้ตรงกับแมพอื่น:** แต่ละแมพเก็บข้อมูลไอเทม/เงินไว้คนละจุด (เช่นใน `ReplicatedStorage`, โฟลเดอร์ `Inventory` ของผู้เล่น, หรือหน้า GUI) สามารถนำโค้ดอ่านค่าของแมพนั้นมาใส่แทนฟังก์ชัน `readStat(...)` แล้วประกอบเป็นข้อความส่งผ่าน `LF.SetNote(text)` ได้เลย

---

## 4. ตัวอย่างสคริปต์เช็กเงื่อนไข DONE (แยกไฟล์ต่างหาก)

ถ้าต้องการให้ไอดีตัดเป็น **`DONE`** อัตโนมัติเมื่อฟาร์มครบเป้าหมาย สามารถเขียนแยกเป็นอีกไฟล์ใน `autoexec` (หรือเรียกในสคริปต์ฟาร์ม) โดยไม่ปนกับสคริปต์แสดง Description:

```lua
repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local lp = Players.LocalPlayer
while not lp do
    task.wait(0.2)
    lp = Players.LocalPlayer
end

while not getgenv().LFRejoin do
    task.wait(0.5)
end
local LF = getgenv().LFRejoin

-- ตั้งเป้าหมายที่ต้องการให้ส่งสถานะ DONE
local TARGET_GEMS = 100000
local CHECK_EVERY_SEC = 15
local doneSent = false

while not doneSent and task.wait(CHECK_EVERY_SEC) do
    local gems = 0
    pcall(function()
        local stats = lp:FindFirstChild("leaderstats") or lp:FindFirstChild("Data")
        local obj = stats and (stats:FindFirstChild("Gems") or stats:FindFirstChild("Diamonds"))
        gems = tonumber((obj and obj.Value) or lp:GetAttribute("Gems") or 0) or 0
    end)

    if gems >= TARGET_GEMS then
        local ok = LF.SetDone("✅ ฟาร์มครบตามเป้าหมายแล้ว")
        if ok then
            doneSent = true
            break
        end
    end
end
```

---

## 5. วิธีดูข้อมูลและแก้ปัญหาเบื้องต้น

- **ดูในหน้า Accounts:** ข้อความจะแสดงในคอลัมน์ **`DESCRIPTION`** และพิมพ์ชื่อไอเทม/ค่าต่างๆ ลงในช่องค้นหา (`Search accounts...`) เพื่อกรองหาไอดีที่ต้องการได้
- **ดูในหน้า Re-Launch:** กดคลิกที่หัวคอลัมน์ **`JOBID`** เพื่อสลับมุมมองเป็น **`DESCRIPTION`** ระหว่างเปิดจอฟาร์มได้
- **สถานะไม่ขึ้น `ONLINE` หรือข้อความไม่เข้า:**
  1. ตรวจสอบว่า `port` ในไฟล์ `autoexec` ตรงกับพอร์ตของโปรแกรม (ค่าเริ่มต้น `6979`)
  2. เช็กที่มุมขวาบน/แถบสถานะว่า WebSocket แสดง `WS :6979` และไม่มีโปรแกรมอื่นใช้พอร์ตเดียวกัน
  3. อย่าตั้งเวลาอัปเดตถี่เกินไป (แนะนำทุก `10–30` วินาทีต่อ 1 รอบ) เพื่อประหยัด CPU เมื่อเปิดหลายจอ

---

© 2026 LF-Shop. All Rights Reserved By **Jetx**
