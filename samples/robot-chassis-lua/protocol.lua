-- BleForge Sample: Robot Chassis Lua 5.4 Protocol
local function with_crc16(frame)
    local crc = bleforge.crc16(frame)
    table.insert(frame, crc & 0xFF)
    table.insert(frame, (crc >> 8) & 0xFF)
    return frame
end

local function to_int16(hi, lo)
    local v = (hi << 8) | lo
    if v >= 32768 then v = v - 65536 end
    return v
end

function encode(action, value, state)
    if action == "set_armed" then
        return { target = "tx", bytes = with_crc16({ 0xAA, 0x01, value and 1 or 0 }) }
    elseif action == "set_speed" then
        local spd = math.floor(tonumber(value) or 0)
        return { target = "tx", bytes = with_crc16({ 0xAA, 0x02, (spd >> 8) & 0xFF, spd & 0xFF }) }
    elseif action == "drive" then
        local map = { stop = 0, up = 1, down = 2, left = 3, right = 4 }
        return { target = "tx", bytes = with_crc16({ 0xAA, 0x03, map[tostring(value)] or 0 }) }
    elseif action == "calibrate_imu" then
        bleforge.log("PC 热推版本: 发送 IMU 零点校准")
        return { target = "tx", bytes = with_crc16({ 0xAA, 0x04, 0x01 }) }
    elseif action == "estop" then
        bleforge.log("紧急急停已触发")
        return { target = "tx", bytes = with_crc16({ 0xAA, 0xFF, 0x00 }) }
    end
    return nil
end

function decode(alias, bytes, state)
    if #bytes < 12 or bytes[1] ~= 0x55 then return nil end
    local body = {}
    for i = 1, 10 do body[i] = bytes[i] end
    local expected = bleforge.crc16(body)
    local got = bytes[11] | (bytes[12] << 8)
    if expected ~= got then return nil end

    return {
        armed = (bytes[2] == 1),
        battery = ((bytes[3] << 8) | bytes[4]) / 100.0,
        pitch = to_int16(bytes[5], bytes[6]) / 100.0,
        roll = to_int16(bytes[7], bytes[8]) / 100.0,
        targetSpeed = (bytes[9] << 8) | bytes[10]
    }
end
