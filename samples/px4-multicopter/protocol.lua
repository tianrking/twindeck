-- PX4 MAVLink v2 (STX=0xFD, X.25 CRC16 with CRC_EXTRA) Lua 5.4 Script
local seq = 0
local rcState = { x = 0, y = 0, z = 0, r = 0 }

local function str_to_bytes(s)
    local t = {}
    for i = 1, #s do t[i] = string.byte(s, i) end
    return t
end

local function build_mavlink_v2(msgid, crc_extra, payload_str)
    local plen = #payload_str
    seq = (seq + 1) & 0xFF
    local hdr = string.pack("<BBBBBBB", plen, 0, 0, seq, 255, 190, msgid & 0xFF)
        .. string.pack("<BB", (msgid >> 8) & 0xFF, (msgid >> 16) & 0xFF)
    local crc = bleforge.crc16Mavlink(str_to_bytes(hdr .. payload_str), crc_extra)
    return str_to_bytes(string.char(0xFD) .. hdr .. payload_str .. string.pack("<H", crc))
end

local function build_command_long(cmd, p1, p2, p3, p4, p5, p6, p7)
    local payload = string.pack("<fffffffHBBB", p1 or 0, p2 or 0, p3 or 0, p4 or 0, p5 or 0, p6 or 0, p7 or 0, cmd, 1, 1, 0)
    return build_mavlink_v2(76, 152, payload)
end

local function build_manual_control()
    local x = math.max(-1000, math.min(1000, math.floor(rcState.x * 1000)))
    local y = math.max(-1000, math.min(1000, math.floor(rcState.y * 1000)))
    local z = math.max(0, math.min(1000, math.floor((rcState.z + 1.0) * 500)))
    local r = math.max(-1000, math.min(1000, math.floor(rcState.r * 1000)))
    return build_mavlink_v2(69, 243, string.pack("<hhhhHB", x, y, z, r, 0, 1))
end

local px4MainMode = { MANUAL=1, ALTCTL=2, POSCTL=3, MISSION=4, HOLD=4, RTL=4, OFFBOARD=6, STABILIZED=7 }
local px4SubMode  = { HOLD=3, MISSION=4, RTL=5 }

function encode(action, value, state)
    if action == "px4_arm" then
        bleforge.log("PX4 ARM")
        return { target = "tx", bytes = build_command_long(400, 1, 0) }
    elseif action == "px4_disarm" then
        bleforge.log("PX4 DISARM")
        return { target = "tx", bytes = build_command_long(400, 0, 0) }
    elseif action == "px4_takeoff" then
        bleforge.log("PX4 TAKEOFF 5m")
        return { target = "tx", bytes = build_command_long(22, 0, 0, 0, 0, 0, 0, 5.0) }
    elseif action == "px4_land" then
        bleforge.log("PX4 LAND")
        return { target = "tx", bytes = build_command_long(21) }
    elseif action == "px4_mode" then
        local m = tostring(value)
        bleforge.log("PX4 MODE -> " .. m)
        return { target = "tx", bytes = build_command_long(176, 1, px4MainMode[m] or 1, px4SubMode[m] or 0) }
    elseif action == "rc_left" and type(value) == "table" then
        rcState.r = tonumber(value.x) or 0
        rcState.z = tonumber(value.y) or -1
        return { target = "tx", bytes = build_manual_control() }
    elseif action == "rc_right" and type(value) == "table" then
        rcState.y = tonumber(value.x) or 0
        rcState.x = tonumber(value.y) or 0
        return { target = "tx", bytes = build_manual_control() }
    end
    return nil
end

function decode(alias, bytes, state)
    if #bytes < 12 or bytes[1] ~= 0xFD then return nil end
    local plen = bytes[2]
    if #bytes < 10 + plen + 2 then return nil end
    local msgid = bytes[8] | (bytes[9] << 8) | (bytes[10] << 16)
    local chars = {}
    for i = 1, plen do chars[i] = string.char(bytes[10 + i]) end
    local payload = table.concat(chars)

    if msgid == 0 and plen >= 9 then
        local custom, _, _, baseMode = string.unpack("<IBBB", payload)
        local mainM = (custom >> 16) & 0xFF
        local subM = (custom >> 24) & 0xFF
        local modeName = "MANUAL"
        if mainM == 2 then modeName = "ALTCTL"
        elseif mainM == 3 then modeName = "POSCTL"
        elseif mainM == 6 then modeName = "OFFBOARD"
        elseif mainM == 4 then modeName = (subM == 5 and "RTL" or (subM == 4 and "MISSION" or "HOLD")) end
        return { armed = (baseMode & 0x80) ~= 0, flightMode = modeName }
    elseif msgid == 30 and plen >= 16 then
        local _, r, p, y = string.unpack("<Ifff", payload)
        local k = 180.0 / math.pi
        return { roll = r * k, pitch = p * k, yaw = y * k }
    elseif msgid == 1 and plen >= 16 then
        return { battery = string.unpack("<H", payload, 15) / 1000.0 }
    elseif msgid == 74 and plen >= 16 then
        local _, gs, alt = string.unpack("<fff", payload)
        return { groundspeed = gs, altitude = alt }
    end
    return nil
end
