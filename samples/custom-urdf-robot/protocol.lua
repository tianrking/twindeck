function encode(action, value, state)
  if action == "set_joint" and type(value) == "table" then
    local v = math.floor((value.value or 0) * 10)
    return { target = "tx", bytes = { 0xAA, 0x40, (v >> 8) & 0xFF, v & 0xFF } }
  end
  if action == "home_all" then
    return { target = "tx", bytes = { 0xAA, 0x41, 0x00, 0x00 } }
  end
  return nil
end

function decode(alias, bytes, state)
  return {}
end
