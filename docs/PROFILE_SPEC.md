# BleForge 配置与通信协议规范 (v1)

BleForge 采用 **“声明式 UI 清单 (JSON) + 沙盒脚本 (Lua 5.4 / JavaScript)”** 的双层驱动架构，确保一份配置即可在不更新 App 的前提下完成任意 BLE 硬件/机器人的调试与控制。

---

## 1. 配置包目录与 `.blepkg` 单文件格式

开发期目录结构（可直接放进硬件固件 Git 仓库）：

```text
my-robot-panel/
├── manifest.json          # 必填：设备过滤、GATT 别名、UI 页面与组件
└── protocol.lua           # 可选（或 protocol.js）：协议编解码与自动化脚本
```

单文件分发格式 **`.blepkg`**（UTI: `eu.w0x7ce.bleforge.profile`）：
- 内容为 UTF-8 JSON（可选经过 RFC 1952 GZIP 压缩，App 与 CLI 自动根据魔数 `0x1F 0x8B` 识别压缩与未压缩包）：
  ```json
  {
    "formatVersion": 1,
    "manifest": { ... },
    "script": "...",
    "revision": "20261225-01",
    "updatedAt": "2026-12-25T14:50:00Z",
    "source": "lan|relay|mqtt|ble_self_describing|file|builtin"
  }
  ```

---

## 2. `manifest.json` 规范

```json
{
  "schemaVersion": 1,
  "id": "eu.w0x7ce.sample.robot",
  "name": "四足/差速机器人调试台",
  "version": "1.0.0",
  "description": "差速底盘控制 + IMU/电池实时波形",
  "runtime": "lua",
  "deviceFilter": {
    "namePrefixes": ["BF-Robot", "ESP32-Bot"],
    "serviceUUIDs": ["BF000100-7CE0-4B1E-8F00-000000000001"]
  },
  "gatt": {
    "tx": {
      "service": "BF000100-7CE0-4B1E-8F00-000000000001",
      "characteristic": "BF000101-7CE0-4B1E-8F00-000000000001",
      "writeType": "withoutResponse"
    },
    "rx": {
      "service": "BF000100-7CE0-4B1E-8F00-000000000001",
      "characteristic": "BF000102-7CE0-4B1E-8F00-000000000001",
      "notify": true
    }
  },
  "pages": [
    {
      "id": "control",
      "title": "控制面板",
      "icon": "gamecontroller.fill",
      "widgets": [ ... ]
    }
  ]
}
```

### 支持的组件 (`type`)
| `type` | 用途 | 关键属性 |
| :--- | :--- | :--- |
| `button` | 触发动作/发送指令 | `action`, `payloadHex`（纯配置免脚本）, `target`, `style` (`primary`/`danger`/`secondary`), `span` (1 或 2) |
| `toggle` | 开关控制 | `action`, `bindKey`, `target` |
| `slider` | 连续参数调节（PWM/速度/PID） | `action`, `bindKey`, `min`, `max`, `step`, `unit`, `target` |
| `dpad` | 方向键/机器人运动控制 | `action`, `target`（回调 `dir`: `up`/`down`/`left`/`right`/`stop`） |
| `value` | 实时数值卡片 | `bindKey`, `unit`, `precision`, `span` |
| `status` | 状态指示灯 | `bindKey`, `trueLabel`, `falseLabel` |
| `chart` | 多通道实时折线图 | `channels` (`[{ key, label, color }]`), `maxPoints`, `unit` |
| `input` | 自定义文本/HEX 输入发送器 | `action`, `target`, `placeholder`, `inputMode` (`utf8`/`hex`) |
| `console` | 收发日志与解析流窗口 | `maxLines` |

---

## 3. 双脚本沙盒 API（Lua 5.4 / JavaScript）

脚本运行在严格沙盒内（Lua 仅开放 `base`, `table`, `string`, `math`, `utf8`, `coroutine`，禁用 `io`, `os`, `package`, `debug`, `dofile`, `loadfile`，并强制指令步数上限防死循环）。

### 内置辅助全局函数 (`bleforge`)
- `bleforge.crc16(bytes)`：CRC-16/MODBUS（返回整数 `0..65535`）
- `bleforge.crc8(bytes)`：CRC-8/MAXIM（返回整数 `0..255`）
- `bleforge.toHex(bytes)`：字节数组转大写 Hex 字符串
- `bleforge.fromHex(str)`：Hex 字符串转字节数组
- `bleforge.log(msg)`：输出调试日志到控制台

### 约定的钩子函数
1. `encode(action, value, state)`：
   - 当用户操作按钮/滑块/开关/方向键/输入框时触发。
   - 返回：
     - 字节数组（Lua 1-based integer array `{0xAA, 0x01, ...}`；JS `Array<number>`），发送至控件默认 `target`；或
     - 对象 `{ target = "tx", bytes = { ... }, log = "..." }`。
2. `decode(alias, bytes, state)`：
   - 当订阅的 BLE 特征值收到数据时触发。
   - 返回键值对对象，例如 `{ battery = 12.4, pitch = 3.2, armed = true }`，自动驱动 UI 的 `value`/`status`/`chart` 更新。

---

## 4. 热加载三通道协议

### 通道 1A：局域网实时热重载 + 双向 WebSocket BLE 透传网关（Bonjour + HTTP/WS）
- Bonjour 服务类型：`_bleforge._tcp`
- 端口默认：`8765`
- `GET /api/v1/health`：返回设备名、当前 Profile ID/Revision、BLE 连接状态、当前在线 WS 客户端数
- `POST /api/v1/reload`：Body 为 `.blepkg`（JSON 或 GZIP JSON），返回 `{ "ok": true, "profileId": "...", "revision": "..." }` 或精准语法错误信息（不中断当前 BLE 连接）
- `WS /api/v1/ws`：**PC ↔ iPhone 双向 BLE 透传接口**：
  - **PC → iPhone 控制指令（JSON）**：
    - `{"type":"ble_write","id":"1","alias":"tx","hex":"AA 01 01 51 E0"}`（支持 `hex`/`base64`/`utf8` 及 `alias` 或 `service`+`characteristic`）
    - `{"type":"action","id":"2","action":"set_speed","value":80}`（调用手机当前 Lua/JS 脚本 `encode()` 发出 BLE 帧）
    - `{"type":"ble_read","alias":"rx"}` / `{"type":"ble_notify","alias":"rx","enabled":true}`
    - `{"type":"scan"}` / `{"type":"connect","deviceId":"..."}` / `{"type":"disconnect"}` / `{"type":"status"}` / `{"type":"reload","packageBase64":"..."}`
  - **iPhone → PC 实时推送事件（JSON）**：
    - `ble_rx`（含 `service`, `characteristic`, `alias`, `hex`, `utf8`, `base64`, `length`, `decoded`）、`ble_tx`、`ble_state`、`devices`、`profile_reloaded`、`ack`、`welcome`

### 通道 1B：Relay 中继服务器（跨网段/公网）
- `POST /api/v1/rooms/{room}/package`：PC 推送 `.blepkg` 到指定房间
- `GET /api/v1/rooms/{room}/package`：拉取房间最新 `.blepkg`
- `WS /api/v1/rooms/{room}/ws`：手机订阅房间，PC 一推即达

### 通道 1C：MQTT 3.1.1 中间服务器
- 手机内置原生 MQTT 3.1.1 客户端，连接任意标准 Broker（Mosquitto / EMQX / 自建），订阅主题（如 `bleforge/profiles/robot-1`）。
- PC 端直接向该 Topic Publish `.blepkg`（支持 Retained 消息，手机连上即可拉到最新版）。

### 通道 2：硬件 BLE 自描述加载（Self-Describing Profile）
约定标准自描述 GATT Service：
- **Service UUID**：`BF000001-7CE0-4B1E-8F00-000000000001`
- **Meta Characteristic (`BF000002-7CE0-4B1E-8F00-000000000001`, Read)**：
  小端二进制头（固定 48 字节）：
  - `0..3`: Magic `"BFP1"` (`0x42 0x46 0x50 0x31`)
  - `4..5`: `uint16` FormatVersion (`1`)
  - `6..7`: `uint16` Flags (`bit0 = gzipped`)
  - `8..11`: `uint32` TotalSize（载荷总字节数）
  - `12..13`: `uint16` ChunkSize（单片字节数，如 `180` 或 `240`）
  - `14..15`: `uint16` TotalChunks（总片数）
  - `16..47`: `32 bytes` SHA-256（载荷完整校验）
- **Control Characteristic (`BF000003-7CE0-4B1E-8F00-000000000001`, Write)**：
  - App 写入 `uint16`（小端）`chunkIndex` 请求对应分片（或写入 `0xFFFF` 启动流式 Notify）。
- **Data Characteristic (`BF000004-7CE0-4B1E-8F00-000000000001`, Read / Notify)**：
  - 返回 `[uint16 chunkIndex (LE)] + [chunkPayload...]`。
  - App 收集完全部分片、校验 SHA-256、按 Flags 解压 GZIP 后直接原子热加载！

### 通道 3：单文件 `.blepkg` + AirDrop / Files / iCloud Drive
- 系统注册 `UTExportedTypeDeclarations` (`eu.w0x7ce.bleforge.profile`, 扩展名 `.blepkg`)
- 支持 AirDrop / 微信 / 文件 App 点击导入、一键分享导出、以及 iCloud Drive 自动同步目录监听。
