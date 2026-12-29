# ⚡ LF-Rejoin — Lua API Documentation

คู่มือการเชื่อมต่อสคริปต์ฟาร์มกับโปรแกรม **LF-Rejoin** ผ่าน WebSocket (`ws://127.0.0.1:6979`) สำหรับอัปเดตสถานะ **`ONLINE`**, แสดงข้อความหน้าตาราง (`Description`), ส่งข้อมูล **Sheet**, และสลับสถานะเป็น **`FARMING`** / **`DONE`** อัตโนมัติ

---

## การติดตั้งตัวเชื่อม (Autoexec Loader)

วางโค้ดด้านล่างไว้ในโฟลเดอร์ `autoexec` ของ Executor เพื่อเชื่อมตัวเกมกับ LF-Rejoin อัตโนมัติเมื่อเข้าแมพ:

```lua
getgenv().LF_Rejoin = {
    port = 6979,          -- พอร์ต WebSocket (ตรงกับ WS :6979 บนโปรแกรม)
    fps_cap = 0,          -- 0 = ปิด, ใส่เลขเช่น 30 เพื่อล็อก FPS
    no_render = false,    -- true = ปิดภาพ 3D ช่วยประหยัด GPU/CPU
    anti_afk = true,      -- true = กันเตะ AFK 20 นาทีอัตโนมัติ
    auto_friend = false,  -- true = แอดเพื่อนในเซิร์ฟอัตโนมัติทุก 1 นาที
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/Jetskix2/LF-Rejoin/main/lf_sync.lua"))()
```

> เมื่อโหลดเสร็จแล้ว โปรแกรมจะขึ้นสถานะ **`ONLINE`** พร้อม `JobId` ทันที และเปิดใช้งานฟังก์ชันทั้งหมดผ่าน `getgenv().LFRejoin`

---

## 1. ฟังก์ชัน `LFRejoin.SetNote(text, sheetData)`

ใช้สำหรับอัปเดตข้อความในช่อง **Description** บนหน้าโปรแกรม LF-Rejoin และสามารถส่งข้อมูลเพิ่มเติมสำหรับ **Google Sheets / Snapshot** ไปพร้อมกันได้ *(สามารถเรียกชื่อ `LFRejoin.SetDescription(...)` แทนได้เหมือนกัน)*

### พารามิเตอร์

| พารามิเตอร์ | ประเภท | จำเป็น | คำอธิบาย |
|---|---|---|---|
| `text` | `string` | จำเป็น | ข้อความที่ต้องการให้แสดงในช่อง Description บน LF-Rejoin |
| `sheetData` | `table` หรือ `string` (JSON) | ไม่บังคับ | ข้อมูลสำหรับส่งเข้า Sheet (ส่งเป็น Lua Table ตรงๆ หรือ JSON String ก็ได้) |

### ค่าที่คืนกลับ (Return)

| ค่าที่คืน | ความหมาย |
|---|---|
| `true, nil` | ส่งข้อมูลไปยัง LF-Rejoin สำเร็จ |
| `false, err` | ส่งไม่สำเร็จ พร้อมข้อความสาเหตุ (`err`) |

### ตัวอย่างการใช้งาน

#### แบบที่ 1: ส่งเฉพาะข้อความ Description
```lua
local LF = getgenv().LFRejoin
if LF then
    LF.SetNote("Lv. 2550 | Beli: 12.5M | Frag: 45,000")
end
```

#### แบบที่ 2: ส่งข้อความพร้อมข้อมูล Sheet (ส่งเป็น Lua Table ตรงๆ ได้เลย)
```lua
local LF = getgenv().LFRejoin
if LF then
    local stats = {
        Level = 2550,
        Beli = 12500000,
        Fragments = 45000,
    }
    local ok, err = LF.SetNote("Lv. 2550 | 12.5M Beli", stats)
    if not ok then
        warn("[LF-Rejoin] SetNote failed:", err)
    end
end
```

> **หมายเหตุ:** LF-Rejoin ส่งข้อมูลแบบ JSON ผ่าน WebSocket โดยตรง จึงสามารถใช้สัญลักษณ์ `|`, `;`, อีโมจิ และภาษาไทยในข้อความได้ปกติ

---

## 2. ฟังก์ชัน `LFRejoin.SetFarming(note)`

ใช้เปลี่ยนสถานะไอดีบน LF-Rejoin เป็น **`FARMING`** พร้อมระบุข้อความอธิบายเพิ่มเติมได้ (ไม่บังคับ)

```lua
local LF = getgenv().LFRejoin
if LF then
    LF.SetFarming("Auto Farm Boss — Sea 3")
end
```

---

## 3. ฟังก์ชัน `LFRejoin.SetDone(note)`

ใช้แจ้งโปรแกรม LF-Rejoin ว่าไอดีนี้ **ฟาร์มครบเงื่อนไขแล้ว (`DONE`)** เมื่อส่งสำเร็จ โปรแกรมจะเปลี่ยนสถานะเป็น `DONE` (และปิดจอ / ดึงตัวสำรองมาฟาร์มต่อให้อัตโนมัติหากเปิดโหมด `AUTO` ไว้)

### ตัวอย่างแบบสั้น (ไม่เช็คค่าตอบกลับ)
```lua
local gems = 1000
if gems >= 500 then
    local LF = getgenv().LFRejoin
    if LF then
        LF.SetDone("ครบ 500 เพชรแล้ว")
    end
end
```

### ตัวอย่างแบบตรวจสอบผลลัพธ์ (`ok, err`)
```lua
local gems = 1000
if gems >= 500 then
    local LF = getgenv().LFRejoin
    if LF then
        local ok, err = LF.SetDone("ครบ 500 เพชรแล้ว")
        if ok then
            print("[LF-Rejoin] ส่งสถานะ DONE สำเร็จ")
        else
            warn("[LF-Rejoin] ส่งสถานะ DONE ไม่สำเร็จ:", err)
        end
    end
end
```

### ค่าที่คืนกลับ (Return)

| ค่าที่คืน | ความหมาย |
|---|---|
| `true, nil` | ส่งคำสั่งเปลี่ยนเป็น `DONE` สำเร็จ |
| `false, err` | ส่งคำสั่งไม่สำเร็จ พร้อมข้อความสาเหตุ (`err`) |

---

## 4. ฟังก์ชัน `LFRejoin.SendSheet(dataTable)`

ใช้ส่งข้อมูลตาราง (Sheet Snapshot) แยกต่างหากโดยไม่เปลี่ยนข้อความ Description เดิม

```lua
local LF = getgenv().LFRejoin
if LF then
    LF.SendSheet({
        Level = 2550,
        Diamonds = 1500,
        Status = "Farming",
    })
end
```

---

## 5. ตัวอย่างสคริปต์ดึงข้อมูลในเกมขึ้น Description (วางแยกไฟล์ใน Auto Execute)

สามารถสร้างสคริปต์ดึงค่าในตัวเกม **แยกไว้อีกไฟล์ในโฟลเดอร์ `autoexec`** (คู่กับไฟล์โหลด `lf_sync.lua`) ได้เลย โดยให้รอ `getgenv().LFRejoin` พร้อม แล้ววนส่งข้อมูลขึ้นช่อง **`DESCRIPTION`** ทุก 15 วินาที:

```lua
repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local lp = Players.LocalPlayer
while not lp do
    task.wait(0.2)
    lp = Players.LocalPlayer
end

-- รอตัวเชื่อม LF-Rejoin โหลดเสร็จ (จากไฟล์ lf_sync.lua ใน autoexec)
while not getgenv().LFRejoin do
    task.wait(0.5)
end
local LF = getgenv().LFRejoin

-- ตัวช่วยใส่ลูกน้ำให้ตัวเลข เช่น 1250000 -> 1,250,000
local function fmt(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- ตัวช่วยดึงค่าจาก leaderstats หรือ Attribute (แก้ชื่อตามแมพที่เล่นได้)
local function readStat(keys, defaultVal)
    local stats = lp:FindFirstChild("leaderstats") or lp:FindFirstChild("Data")
    for _, name in ipairs(keys) do
        if stats then
            local obj = stats:FindFirstChild(name)
            if obj and obj.Value ~= nil then
                return obj.Value
            end
        end
        local attr = lp:GetAttribute(name)
        if attr ~= nil then
            return attr
        end
    end
    return defaultVal or 0
end

-- ค่าที่ตั้งเป็นตัวอย่าง (แก้เช็คจากโครงสร้างของแต่ละแมพได้อิสระ)
local UPDATE_INTERVAL = 15
local TARGET_GEMS = 100000 -- 0 = ไม่เช็คเงื่อนไข DONE
local doneSent = false

while task.wait(UPDATE_INTERVAL) do
    local level = readStat({ "Level", "Lv", "Lvl" }, 0)
    local gold  = readStat({ "Gold", "Cash", "Money", "Coins", "Beli" }, 0)
    local gems  = readStat({ "Gems", "Diamonds", "Fragments" }, 0)

    local desc = string.format(
        "⭐ Level: %s ┇ 💰 Gold: %s ┇ 💎 Gems: %s",
        fmt(level), fmt(gold), fmt(gems)
    )

    -- อัปเดตข้อความขึ้นช่อง DESCRIPTION บนหน้า Accounts และ Re-Launch
    LF.SetNote(desc)

    -- ตัวอย่าง: ถ้าครบเป้าหมายแล้วให้ส่งสถานะ DONE อัตโนมัติ (ต้องมี Key Premium)
    if TARGET_GEMS > 0 and not doneSent and (tonumber(gems) or 0) >= TARGET_GEMS then
        local ok = LF.SetDone("✅ ครบ " .. fmt(TARGET_GEMS) .. " เพชรแล้ว")
        if ok then
            doneSent = true
        end
    end
end
```

> **วิธีดูข้อความในโปรแกรม:**
> - **หน้า Accounts:** แสดงในคอลัมน์ **`DESCRIPTION`** โดยตรง และใช้ช่องค้นหา (`Search`) กรองหาชื่อไอเทม/ตัวละครได้
> - **หน้า Re-Launch:** กดคลิกที่หัวคอลัมน์ **`JOBID`** เพื่อสลับมุมมองเป็น **`DESCRIPTION`** ได้ระหว่างบอทกำลังรัน

---

## 6. การใช้งานร่วมกับสคริปต์ Log ภายนอก (Horst / Roblox Account Manager)

`lf_sync.lua` มีตัวเชื่อม (Compatibility Bridge) ในตัว สามารถวางสคริปต์ดึงของในเกม **แยกไว้อีกไฟล์ใน `autoexec`** ร่วมกับ `lf_sync.lua` ได้ทันที โดยไม่ต้องแก้โค้ดสคริปต์ฟาร์ม:

| รูปแบบสคริปต์ภายนอกที่รองรับอัตโนมัติ | ผลลัพธ์บน LF-Rejoin |
|---|---|
| `_G.Horst_SetDescription(text)` | แสดงข้อความในช่อง **Description** ทันที |
| `_G.Horst_AccountChangeDone(note)` | ส่งสถานะ **`DONE`** เข้า LF-Rejoin |
| `_G.Horst_SetFarming(note)` | เปลี่ยนสถานะเป็น **`FARMING`** |
| `RAMAccount.new(name):SetDescription(text)` / `:SetAlias(text)` | แสดงข้อความในช่อง **Description** ทันที |
| HTTP `localhost/SetDescription` / `/SetAlias` (พอร์ต RAM) | ถูกส่งต่อไปพอร์ต **`6979`** โดยอัตโนมัติ *(ไม่ชนกับ Spellex)* |

> **หมายเหตุ:** หากสคริปต์ภายนอกมีการเรียกก่อนที่ WebSocket จะเชื่อมเสร็จ `lf_sync.lua` จะเก็บค่าล่าสุดไว้และส่งเข้า LF-Rejoin ทันทีที่เชื่อมต่อสำเร็จ

---

© 2026 LF-Shop. All Rights Reserved By **Jetx**
