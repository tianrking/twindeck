# TwinDeck Configuration, 3D Mesh (STL / OBJ / DAE / URDF) & Lua 5.4.7 Protocol Specification (v1)

TwinDeck (`eu.w0x7ce.twindeck`) uses a **Declarative UI Manifest (JSON) + Sandboxed Codec Script (Lua 5.4.7 / JavaScript) + Dynamic 3D Kinematics (URDF / customRig + STL / OBJ / DAE)** architecture so you can control and debug any BLE hardware or robot without recompiling the iOS app.

---

## 1. Project Directory Layout & `.tdpkg` / `.blepkg` Bundle Format

Development directory layout (commit directly alongside your embedded firmware):

```text
my-robot-panel/
├── manifest.json          # Required: device filter, GATT aliases, UI pages & widgets
├── protocol.lua           # Optional (or protocol.js): BLE packet encode/decode script
├── robot.urdf             # Optional (or any *.urdf): standard ROS URDF kinematic tree
└── meshes/                # Optional: Binary STL, ASCII STL, Wavefront OBJ, or static COLLADA meshes
    ├── base_link.stl
    └── arm_link1.obj
```

Single-file portable bundle format **`.tdpkg`** (legacy `.blepkg` also supported; UTType: `eu.w0x7ce.twindeck.profile`):
- UTF-8 JSON (optionally RFC 1952 GZIP compressed; both the iOS app and Go CLI auto-detect compression via magic bytes `0x1F 0x8B`):
  ```json
  {
    "formatVersion": 1,
    "manifest": { ... },
    "script": "...",
    "urdf": "<?xml version=\"1.0\"?><robot ...>...</robot>",
    "assets": {
      "base_link.stl": "<base64-encoded-binary-or-ascii-stl>",
      "arm_link1.obj": "<base64-encoded-wavefront-obj>"
    },
    "revision": "20261225-184500",
    "updatedAt": "2026-12-25T18:45:00Z",
    "source": "lan|relay|mqtt|ble_self_describing|file|icloud|builtin"
  }
  ```

---

## 2. Supported 3D Mesh Formats (STL / OBJ / DAE) & Dynamic URDF Specification

TwinDeck's native `STLMeshLoader` and `URDFParser` have **zero external dependencies** and parse meshes directly from in-memory bundle `assets` (or built-in official STLs).

### 2.1 Supported & Unsupported 3D Formats

| Format | Extension | Support | Notes |
| :--- | :--- | :--- | :--- |
| **Binary STL** *(Recommended)* | `.stl` | Full | Standard 80-byte header + `uint32` little-endian triangle count + `count × 50` bytes (`12B normal + 3×12B float32 vertices + 2B attribute`). Strict size check: `fileSize == 84 + triCount * 50`. Smallest size & fastest load. |
| **ASCII STL** | `.stl` | Full | UTF-8 `solid ... facet normal ... vertex x y z ... endsolid`. Automatically falls back to ASCII parsing when Binary header check does not match. |
| **Wavefront OBJ** | `.obj` | Full | Parses `v x y z` vertices and `f` faces (triangles, quads, convex n-gons via fan triangulation; supports positive/negative indices and `v/vt/vn` syntax). External `.mtl` texture maps are not loaded — set colors in URDF `<material>` or `customRig`. |
| **URDF Geometric Primitives** | XML / JSON | Full | `<box size="x y z"/>`, `<cylinder radius="r" length="l"/>` (auto-aligned from URDF Z-axis to SceneKit Y-axis), `<sphere radius="r"/>`. |
| **COLLADA** | `.dae` | Static | Triangles, convex polylist, nested transforms, units and up axis. Use URDF colors. Export animated or skinned assets to a static mesh first. |
| **USD / glTF / FBX** | `.usd`, `.glb`, `.fbx` | Unsupported | Convert to binary STL or OBJ before packaging. |

### 2.2 Rendering, Units, Coordinates & Asset Path Resolution

- **Automatic Geometric Normal Recomputation**: Every triangle normal is recomputed via `(v1 - v0) × (v2 - v0)` to prevent dark/inverted faces commonly found in CAD-exported STL files, and materials render double-sided with 360° shadow-free PBR lighting.
- **Units**: Standard ROS URDF **meters** (`1.0 = 1 m`). If your CAD software exported in millimeters, apply `<mesh filename="meshes/part.stl" scale="0.001 0.001 0.001"/>` in URDF or `"scale": [0.001, 0.001, 0.001]` in `customRig`.
- **Coordinate Convention**:
  - URDF defaults to **Z-up** (`upAxis: "z"`). Orientation `rpy="r p y"` (in **radians**) follows standard URDF extrinsic ZYX / intrinsic XYZ: `Rz(yaw) * Ry(pitch) * Rx(roll)`.
  - In `manifest.customRig` JSON, you may set `"upAxis": "y"` for SceneKit native Y-up coordinates.
- **Mesh Filename Lookup Order** (case-insensitive):
  1. Exact path string in `package.assets` (e.g. `meshes/base_plate.stl`)
  2. Basename only in `package.assets` (e.g. `base_plate.stl` — so ROS `package://my_bot/meshes/base_plate.stl` works seamlessly!)
  3. Stem without extension in `package.assets` (e.g. `base_plate`)
  4. Built-in 66 bundled official robot STLs inside the app
  5. Fallback chamfered indicator box if missing
- **CLI Auto-Packaging**: `twindeck watch`, `push`, and `pack` automatically pick up `robot.urdf` (or the first `*.urdf` in the folder) and all `.stl` / `.obj` / `.dae` files in the project root and recursively under `meshes/` and `assets/`.
- **Performance Tip**: Keep total robot mesh complexity under ~50,000 triangles (decimate high-poly CAD meshes in Blender/MeshLab) for instant LAN/BLE hot-reload and silky 60fps IK on mobile.

### 2.3 Dynamic Kinematics (`robot.urdf` or `manifest.customRig`)

Supported joint types (`<joint type="...">`):
- `revolute` — bounded rotational joint (`<limit lower="..." upper="..."/>` in radians in URDF; converted to degrees in the UI)
- `continuous` — unbounded rotational joint (`-180°..180°` default range, or passive wheel/rotor when tagged with `role`)
- `prismatic` — linear sliding joint (e.g. parallel gripper jaws, limit in meters)
- `fixed` — rigid structural attachment

Optional TwinDeck URDF extension attributes:
- `<robot name="..." ik_tip="tip_link" vehicle_control="true">` — explicitly selects the end-effector link for generic multi-axis CCD IK, or enables direct 3D vehicle dragging.
- `<joint ... label="Base Yaw" role="rotor|wheel|tilt_pod|gripper_left|gripper_right">` — custom display label and automated animation/control behavior.

---

## 3. `manifest.json` Schema

```json
{
  "schemaVersion": 1,
  "id": "eu.w0x7ce.sample.robot",
  "name": "Custom URDF Robot Workbench",
  "version": "1.0.0",
  "category": "Dynamic URDF / Custom",
  "model3D": "custom",
  "description": "Differential chassis + 3D URDF arm + IMU telemetry",
  "runtime": "lua",
  "deviceFilter": {
    "namePrefixes": ["TD-Robot", "ESP32-Bot"],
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
      "title": "Control Panel",
      "icon": "gamecontroller.fill",
      "widgets": [ ... ]
    }
  ]
}
```

### Supported Widgets (`type`)
| `type` | Purpose | Key Properties |
| :--- | :--- | :--- |
| `button` | Trigger action / send frame | `action`, `payloadHex` (no-code hex), `target`, `style` (`primary`/`danger`/`secondary`), `span` (1 or 2) |
| `toggle` | Boolean switch | `action`, `bindKey`, `target` |
| `slider` | Continuous numeric control | `action`, `bindKey`, `min`, `max`, `step`, `unit`, `target` |
| `joystick` | Dual-axis stick (`{ x, y }` in `[-1, 1]`) | `action`, `target`, `selfCenter` |
| `dpad` | Directional pad | `action`, `target` (`up`/`down`/`left`/`right`/`stop`) |
| `joint_group` | Multi-joint slider panel | `joints` (`[{ id, label, min, max, unit, bindKey }]`), `action`, `target` |
| `attitude` | Artificial horizon PFD | `rollKey`, `pitchKey`, `yawKey`, `altitudeKey` |
| `value` | Live metric card | `bindKey`, `unit`, `precision`, `span` |
| `status` | Live status indicator | `bindKey`, `trueLabel`, `falseLabel` |
| `chart` | Multi-channel real-time plot | `channels` (`[{ key, label, color }]`), `maxPoints`, `unit` |
| `input` | Custom UTF-8 / HEX frame sender | `action`, `target`, `placeholder`, `inputMode` (`utf8`/`hex`) |
| `console` | Live TX/RX/script log view | `maxLines` |

---

## 4. Sandboxed Scripting Runtime: Lua 5.4.7 & JavaScript

### 4.1 Exact Lua Version & Sandbox Security

- **Embedded Engine**: Official **Lua 5.4.7** (`LUA_VERSION = "Lua 5.4"`, `LUA_RELEASE = "Lua 5.4.7"`, `LUA_VERSION_NUM = 504`, compiled directly from C in `ThirdParty/CLua/`).
- **Lua 5.4 Language Features Available**:
  - Native binary struct packing/unpacking: `string.pack(fmt, ...)` & `string.unpack(fmt, s [, pos])` (ideal for little-endian `float32`, `int16`, `uint32`, MAVLink v2, CAN frames);
  - Native 64-bit integer arithmetic & bitwise operators: `&`, `|`, `~`, `<<`, `>>`, `//`.
- **Enabled Standard Libraries**: `base` (sandboxed), `table`, `string`, `math`, `utf8`, `coroutine`.
- **Blocked / Removed for Safety**: `os`, `io`, `package`, `debug`, plus global functions `dofile`, `loadfile`, `load`, `require`, `collectgarbage`. Only text source chunks (`mode = "t"`) are accepted (no precompiled bytecode).
- **Infinite-Loop Guard**:
  - Script top-level initialization limit: **200,000** VM instructions.
  - Per-call `encode()` / `decode()` limit: **250,000** VM instructions.
- **Atomic Hot-Swap**: Syntax or runtime load errors reject the incoming script cleanly while preserving the currently running script and active BLE connection.

### 4.2 Host Helper API (`bleforge` & `print`)

All byte-accepting helpers accept **either** a 1-based Lua byte table (`{ 0xAA, 0x01 }`) **or** a raw binary Lua string (e.g. from `string.pack(...)`).

| Function | Signature | Description |
| :--- | :--- | :--- |
| `bleforge.crc16` | `(bytesOrStr) -> integer` | CRC-16/MODBUS (`0..65535`, poly `0xA001`, init `0xFFFF`) |
| `bleforge.crc16Mavlink` | `(bytesOrStr [, crcExtra]) -> integer` | MAVLink v1/v2 X.25 CRC-16 with optional `crcExtra` byte (`0..255`) |
| `bleforge.crc8` | `(bytesOrStr) -> integer` | CRC-8/MAXIM (`0..255`) |
| `bleforge.toHex` | `(bytesOrStr) -> string` | Converts bytes to uppercase space-separated hex string |
| `bleforge.fromHex` | `(hexStr) -> table` | Parses hex string (with or without spaces) into a 1-based byte array `{ ... }` |
| `bleforge.log` / `print` | `(...any) -> nil` | Appends formatted message to the TwinDeck Monitor / Console log |

### 4.3 Required / Optional Callback Hooks

#### 1. `encode(action, value, state)`
Invoked when the user interacts with a widget, drags a 3D joint (`action == "set_joint"`, `value == { joint = "<joint_id>", value = <number> }`), or sends a WebSocket `action` command.

Valid return values:
1. **`nil`** — do not send any BLE packet.
2. **1-based byte array**: `{ 0xAA, 0x01, 0xFF }` — sent to the widget's default `target` GATT alias.
3. **Raw binary string**: `string.pack("<BBh", 0xAA, 0x01, -450)` — sent directly as raw bytes!
4. **Structured table**:
   ```lua
   return {
     target = "tx",               -- optional GATT alias override
     bytes  = { 0xAA, 0x01 },     -- 1-based byte table OR binary string from string.pack()
     log    = "Sent joint frame"  -- optional log line appended to console
   }
   ```

#### 2. `decode(alias, bytes, state)`
Invoked whenever a subscribed BLE characteristic receives a notification or read response.
- `alias`: string GATT alias from `manifest.gatt` (e.g. `"rx"`).
- `bytes`: 1-based Lua integer array (`bytes[1]` is the first byte, `#bytes` is length).
- `state`: table containing the current telemetry key-value state.
- **Return**: a key-value table (e.g. `{ battery = 12.4, pitch = 3.2, j1 = 18.0, armed = true }`) or `nil`. Returned keys automatically update matching `value`, `status`, `chart`, `attitude`, and **3D joint angles** (`bindKey` or `<joint id>`).

### 4.4 Minimal Lua 5.4.7 Example (`string.pack` + 3D Joint Sync)

```lua
-- Lua 5.4.7 codec using native string.pack/unpack + CRC16
local function pack_joint_deg(joint_id, deg)
  -- Map joint name to 1-byte index
  local map = { j1_yaw = 1, j2_pitch = 2, j3_elbow = 3 }
  local idx = map[joint_id] or 1
  local body = string.pack("<BBBh", 0xAA, 0x10, idx, math.floor(deg * 10))
  local crc = bleforge.crc16(body)
  return body .. string.pack("<H", crc)
end

function encode(action, value, state)
  if action == "set_joint" and type(value) == "table" then
    return {
      target = "tx",
      bytes  = pack_joint_deg(tostring(value.joint), tonumber(value.value) or 0),
      log    = string.format("Joint %s -> %.1f°", tostring(value.joint), tonumber(value.value) or 0)
    }
  elseif action == "home_all" then
    return { target = "tx", bytes = bleforge.fromHex("AA 11 00 00") }
  end
  return nil
end

function decode(alias, bytes, state)
  if #bytes < 9 or bytes[1] ~= 0x55 then return nil end
  local raw = string.char(table.unpack(bytes))
  local _, j1, j2, j3, crc = string.unpack("<BhhhH", raw)
  if bleforge.crc16(raw:sub(1, 7)) ~= crc then return nil end
  return {
    j1_yaw   = j1 / 10.0,
    j2_pitch = j2 / 10.0,
    j3_elbow = j3 / 10.0
  }
end
```

See [samples/README.md](../samples/README.md) ([简体中文](../samples/README.zh-CN.md)) for 5 complete end-to-end projects covering URDF + STL, 6-DOF robot arm, PX4 MAVLink v2, differential chassis, and JavaScript sensor hub.

---

## 5. Three Hot-Reload Channels & Bidirectional WebSocket BLE Bridge

### Channel 1A: LAN Hot-Reload + WebSocket BLE Bridge (Bonjour + HTTP/WS)
- Bonjour service type: `_twindeck._tcp` (also compatible with `_bleforge._tcp`)
- Default port: `8765`
- `GET /api/v1/health`: returns device name, active Profile ID/Revision, BLE connection status, and connected WS client count.
- `POST /api/v1/reload`: body is a `.tdpkg`/`.blepkg` (JSON or GZIP JSON); returns `{ "ok": true, "profileId": "...", "revision": "..." }` or exact syntax error without dropping BLE.
- `WS /api/v1/ws`: **PC ↔ iPhone bidirectional BLE bridge**:
  - **PC → iPhone commands (JSON)**:
    - `{"type":"ble_write","id":"1","alias":"tx","hex":"AA 01 01 51 E0"}` (supports `hex`/`base64`/`utf8`, plus `alias` or `service`+`characteristic`)
    - `{"type":"action","id":"2","action":"set_speed","value":80}` (invokes active Lua/JS `encode()` and transmits over BLE)
    - `{"type":"ble_read","alias":"rx"}` / `{"type":"ble_notify","alias":"rx","enabled":true}`
    - `{"type":"scan"}` / `{"type":"connect","deviceId":"..."}` / `{"type":"disconnect"}` / `{"type":"status"}` / `{"type":"reload","packageBase64":"..."}`
  - **iPhone → PC live events (JSON)**:
    - `ble_rx` (`service`, `characteristic`, `alias`, `hex`, `utf8`, `base64`, `length`, `decoded`), `ble_tx`, `ble_state`, `devices`, `profile_reloaded`, `ack`, `welcome`.

### Channel 1B: Relay Server (Cross-Subnet / WAN)
- `POST /api/v1/rooms/{room}/package`: PC pushes `.tdpkg` to room
- `GET /api/v1/rooms/{room}/package`: fetches latest `.tdpkg`
- `WS /api/v1/rooms/{room}/ws`: iPhone subscribes to live room updates

### Channel 1C: MQTT 3.1.1 Broker
- Native Swift MQTT 3.1.1 client connects to any standard broker (Mosquitto / EMQX / custom, supports TLS & Retained messages) and subscribes to your profile topic (e.g. `bleforge/profiles/robot-1`).

### Channel 2: Hardware BLE Self-Describing Profile
Standard GATT Service exposed by MCU flash:
- **Service UUID**: `BF000001-7CE0-4B1E-8F00-000000000001`
- **Meta Characteristic (`BF000002-7CE0-4B1E-8F00-000000000001`, Read)**: fixed 48-byte little-endian header:
  - `0..3`: Magic `"BFP1"` (`0x42 0x46 0x50 0x31`)
  - `4..5`: `uint16` FormatVersion (`1`)
  - `6..7`: `uint16` Flags (`bit0 = gzipped`)
  - `8..11`: `uint32` TotalSize
  - `12..13`: `uint16` ChunkSize (e.g. `180` or `240`)
  - `14..15`: `uint16` TotalChunks
  - `16..47`: `32 bytes` SHA-256 checksum
- **Control Characteristic (`BF000003-7CE0-4B1E-8F00-000000000001`, Write)**: write `uint16` LE `chunkIndex` (or `0xFFFF` for streaming notify).
- **Data Characteristic (`BF000004-7CE0-4B1E-8F00-000000000001`, Read / Notify)**: returns `[uint16 chunkIndex (LE)] + [chunkPayload...]`.

### Channel 3: Portable `.tdpkg` / `.blepkg` + AirDrop / Files / iCloud Drive
- Registered UTType `eu.w0x7ce.twindeck.profile` for AirDrop, Files app import/export, and automatic iCloud Drive sync.
