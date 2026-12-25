local jointIndex = { j1=1, j2=2, j3=3, j4=4, j5=5, j6=6 }
local function frame_crc16(f)
    local crc = bleforge.crc16(f)
    table.insert(f, crc & 0xFF)
    table.insert(f, (crc >> 8) & 0xFF)
    return f
end
local function to_int16(hi, lo)
    local v = (hi << 8) | lo
    return v >= 32768 and v - 65536 or v
end

function encode(action, value, state)
    if action == "set_torque" then
        return { target = "tx", bytes = frame_crc16({ 0xAB, 0x01, value and 1 or 0 }) }
    elseif action == "set_joint" and type(value) == "table" then
        local idx = jointIndex[tostring(value.joint)] or 1
        local deg10 = math.floor((tonumber(value.value) or 0) * 10)
        if deg10 < 0 then deg10 = deg10 + 65536 end
        return { target = "tx", bytes = frame_crc16({ 0xAB, 0x02, idx, (deg10 >> 8) & 0xFF, deg10 & 0xFF }) }
    elseif action == "set_gripper" then
        return { target = "tx", bytes = frame_crc16({ 0xAB, 0x03, math.max(0, math.min(100, math.floor(tonumber(value) or 0))) }) }
    elseif action == "goto_pose" then
        local pmap = { home=0, ready=1, pick=2, estop=255 }
        return { target = "tx", bytes = frame_crc16({ 0xAB, 0x04, pmap[tostring(value)] or 0 }) }
    end
    return nil
end

function decode(alias, bytes, state)
    if #bytes < 19 or bytes[1] ~= 0xBA then return nil end
    local body = {}
    for i = 1, 17 do body[i] = bytes[i] end
    if bleforge.crc16(body) ~= (bytes[18] | (bytes[19] << 8)) then return nil end
    return {
        torqueOn = (bytes[2] == 1),
        busCurrent = ((bytes[3] << 8) | bytes[4]) / 100.0,
        j1 = to_int16(bytes[5], bytes[6]) / 10.0,
        j2 = to_int16(bytes[7], bytes[8]) / 10.0,
        j3 = to_int16(bytes[9], bytes[10]) / 10.0,
        j4 = to_int16(bytes[11], bytes[12]) / 10.0,
        j5 = to_int16(bytes[13], bytes[14]) / 10.0,
        j6 = to_int16(bytes[15], bytes[16]) / 10.0,
        gripper = bytes[17]
    }
end
