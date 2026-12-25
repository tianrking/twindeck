function encode(action, value, state) {
    if (action === "set_led") {
        const frame = [0xA5, 0x01, value ? 1 : 0];
        frame.push(bleforge.crc8(frame));
        bleforge.log("JS 热推: 设置 LED=" + (value ? 1 : 0));
        return { target: "tx", bytes: frame };
    }
    return null;
}

function decode(alias, bytes, state) {
    if (bytes.length < 7 || bytes[0] !== 0x5A) return null;
    if (bleforge.crc8(bytes.slice(0, 6)) !== bytes[6]) return null;
    return {
        temp: ((bytes[1] << 8) | bytes[2]) / 10.0,
        humidity: ((bytes[3] << 8) | bytes[4]) / 10.0,
        led: bytes[5] === 1
    };
}
