# TwinDeck Examples: 3D STL / OBJ / URDF & Lua 5.4.7 Scripts

**English** &nbsp;|&nbsp; [简体中文](README.zh-CN.md)

This directory contains **5 ready-to-run configuration packages** that you can hot-reload directly onto your iPhone/iPad with `twindeck watch`, pack into `.tdpkg` bundles, or flash into an MCU via Channel 2 (`twindeck firmware-header`).

---

## Included Sample Projects

| Directory | 3D Model / Mesh | Script Runtime | Highlights |
| :--- | :--- | :--- | :--- |
| [`custom-urdf-robot/`](custom-urdf-robot/) | `robot.urdf` + `meshes/base_plate.stl` (Binary STL + URDF primitives) | **Lua 5.4.7** | Minimal 3-DOF desktop arm showing custom URDF, `ik_tip`, custom STL mesh hot-loading, and `set_joint` encoding |
| [`arm-6dof-lua/`](arm-6dof-lua/) | Built-in 6-DOF Arm (`arm6dof`) | **Lua 5.4.7** | 6-axis joint array, torque/gripper/pose commands, signed `int16` decoding, and `bleforge.crc16` (MODBUS) |
| [`px4-multicopter/`](px4-multicopter/) | Built-in PX4 Multicopter (`px4Multicopter`) | **Lua 5.4.7** | Authentic **MAVLink v2 (`0xFD`)** framing using Lua 5.4 native `string.pack` / `string.unpack` and `bleforge.crc16Mavlink` |
| [`robot-chassis-lua/`](robot-chassis-lua/) | Built-in Robot Chassis (`chassis`) | **Lua 5.4.7** | Differential-drive D-pad, speed slider, armed toggle, IMU attitude + battery telemetry with CRC-16 validation |
| [`sensor-hub-js/`](sensor-hub-js/) | Telemetry dashboard | **JavaScript** | Demonstrates JavaScriptCore alternative runtime (`protocol.js`) for sensor telemetry & calibration |

---

## 1. Supported 3D Mesh Formats (STL / OBJ / URDF)

TwinDeck includes a zero-dependency native parser (`STLMeshLoader` + `URDFParser`) supporting:

1. **Binary STL (`.stl`) — Recommended**
   - Standard 80-byte header + 4-byte little-endian `uint32` triangle count + `N × 50` bytes per facet (`12B normal + 3×12B float32 vertices + 2B attribute`).
   - Exact size validation (`bytes == 84 + triCount * 50`).
   - Example bundled in [`custom-urdf-robot/meshes/base_plate.stl`](custom-urdf-robot/meshes/base_plate.stl).
2. **ASCII STL (`.stl`)**
   - Standard UTF-8 `solid ... facet normal ... vertex x y z ... endsolid`.
   - Automatically used whenever a `.stl` file is not Binary STL.
3. **Wavefront OBJ (`.obj`)**
   - Standard `v x y z` vertices and `f` faces (triangles, quads, and convex n-gons auto-triangulated; supports `v`, `v/vt`, `v//vn`, `v/vt/vn`, and negative indices).
   - External `.mtl` texture maps are ignored — define colors via URDF `<material><color rgba="r g b a"/>` or `manifest.customRig` `colorHex`.
4. **URDF Geometric Primitives**
   - `<box size="x y z"/>`, `<cylinder radius="r" length="l"/>`, and `<sphere radius="r"/>`.
5. **Not Supported Directly**: `.dae` (COLLADA), `.usd`/`.usdc`, `.glb`/`.gltf`, `.fbx`. Convert these to **Binary `.stl`** or **`.obj`** in Blender / MeshLab first.

### Important Mesh Guidelines
- **Units**: Use **meters** (`1.0 = 1 m`) per ROS URDF convention. If exported from CAD in millimeters, add `scale="0.001 0.001 0.001"` on `<mesh>` in `robot.urdf`.
- **Normals & Lighting**: TwinDeck automatically recomputes clean geometric triangle normals `(v1 - v0) × (v2 - v0)` and renders double-sided PBR materials — you do not need to worry about flipped CAD normals causing black shadows.
- **Mesh Placement & Path Matching**:
  - Put `.stl` or `.obj` files in the project root or `meshes/` folder.
  - `twindeck watch` / `pack` / `push` automatically bundles `robot.urdf` (or any `*.urdf`) and all `.stl` / `.obj` files inside root and `meshes/`.
  - In `robot.urdf`, both relative paths (`filename="meshes/base_plate.stl"`) and ROS URIs (`filename="package://my_bot/meshes/base_plate.stl"`) automatically resolve by filename/stem!
- **Recommended Polygon Budget**: Aim for **< 50,000 triangles** total per robot for instant LAN hot-reload and smooth 60fps mobile IK.

### Quick URDF + STL Example (`custom-urdf-robot/robot.urdf`)

```xml
<?xml version="1.0"?>
<robot name="custom_desktop_arm_urdf" ik_tip="tip_link">
  <material name="steel"><color rgba="0.72 0.78 0.85 1.0"/></material>
  <material name="cyan"><color rgba="0.14 0.68 0.95 1.0"/></material>

  <link name="base_link">
    <visual>
      <origin xyz="0 0 0" rpy="0 0 0"/>
      <!-- Matches meshes/base_plate.stl (Binary STL, ASCII STL, or Wavefront OBJ) -->
      <geometry><mesh filename="meshes/base_plate.stl" scale="1 1 1"/></geometry>
      <material name="steel"/>
    </visual>
  </link>

  <link name="link1">
    <visual>
      <origin xyz="0 0 0.14" rpy="0 0 0"/>
      <geometry><cylinder radius="0.032" length="0.28"/></geometry>
      <material name="cyan"/>
    </visual>
  </link>

  <!-- Revolute joint: limits in radians, auto-generates teach-pendant slider + IK axis -->
  <joint name="j1_yaw" label="Base Yaw" type="revolute">
    <parent link="base_link"/>
    <child link="link1"/>
    <origin xyz="0 0 0.05" rpy="0 0 0"/>
    <axis xyz="0 0 1"/>
    <limit lower="-3.14" upper="3.14"/>
  </joint>
</robot>
```

---

## 2. Lua Runtime Version, Sandbox & Coding Examples

### Runtime & Sandbox Specification
- **Version**: **Lua 5.4.7** (`LUA_VERSION_NUM = 504`, native C runtime embedded in the app).
- **Available Standard Libraries**: `base` (sandboxed), `table`, `string` (including **`string.pack` / `string.unpack`**), `math`, `utf8`, `coroutine`, plus Lua 5.4 **bitwise operators** (`&`, `|`, `~`, `<<`, `>>`, `//`).
- **Disabled for Security**: `os`, `io`, `package`, `debug`, `dofile`, `loadfile`, `load`, `require`, `collectgarbage`, and precompiled bytecode loading.
- **Execution Guard**: 200,000 VM instructions on script load; 250,000 VM instructions per `encode()` / `decode()` call.
- **Built-in Host Helpers (`bleforge.*`)**:
  - `bleforge.crc16(bytesOrStr)` — CRC-16/MODBUS (`0..65535`)
  - `bleforge.crc16Mavlink(bytesOrStr [, crcExtra])` — MAVLink X.25 CRC-16
  - `bleforge.crc8(bytesOrStr)` — CRC-8/MAXIM (`0..255`)
  - `bleforge.toHex(bytesOrStr)` / `bleforge.fromHex(hexStr)`
  - `bleforge.log(...)` / `print(...)` — writes to TwinDeck's Monitor console

### Example A: Binary Struct Packing with Lua 5.4 `string.pack` + 3D Joint Sync

```lua
-- Demonstrates Lua 5.4.7 string.pack/unpack + bleforge.crc16
local jointMap = { j1_yaw = 1, j2_pitch = 2, j3_elbow = 3 }

function encode(action, value, state)
  -- Fired automatically when dragging any 3D joint or teach-pendant slider
  if action == "set_joint" and type(value) == "table" then
    local idx = jointMap[tostring(value.joint)] or 1
    local deg10 = math.floor((tonumber(value.value) or 0) * 10)
    -- Little-endian: uint8 header, uint8 cmd, uint8 jointIdx, int16 deg*10
    local body = string.pack("<BBBh", 0xAA, 0x40, idx, deg10)
    local crc  = bleforge.crc16(body)
    return {
      target = "tx",
      bytes  = body .. string.pack("<H", crc),
      log    = string.format("TX Joint #%d = %.1f°", idx, deg10 / 10.0)
    }
  elseif action == "home_all" then
    return { target = "tx", bytes = bleforge.fromHex("AA 41 00 00") }
  end
  return nil
end

function decode(alias, bytes, state)
  -- Inbound frame: [0x55][int16 j1*10][int16 j2*10][int16 j3*10][uint16 crc16]
  if #bytes < 9 or bytes[1] ~= 0x55 then return nil end
  local raw = string.char(table.unpack(bytes))
  local _, j1, j2, j3, gotCrc = string.unpack("<BhhhH", raw)
  if bleforge.crc16(raw:sub(1, 7)) ~= gotCrc then return nil end

  -- Returned keys matching URDF joint names immediately animate the 3D robot!
  return {
    j1_yaw   = j1 / 10.0,
    j2_pitch = j2 / 10.0,
    j3_elbow = j3 / 10.0
  }
end
```

### Example B: Real MAVLink v2 (`0xFD`) Framing (`px4-multicopter/protocol.lua`)

See [`px4-multicopter/protocol.lua`](px4-multicopter/protocol.lua) for a full working MAVLink v2 implementation using `string.pack("<fffffffHBBB", ...)` (`COMMAND_LONG`), `string.pack("<hhhhHB", ...)` (`MANUAL_CONTROL`), and `bleforge.crc16Mavlink(payload, crc_extra)` to encode ARM/TAKEOFF/LAND/RC commands and decode `HEARTBEAT`, `ATTITUDE`, `SYS_STATUS`, and `VFR_HUD`.

---

## 3. Running Any Sample on Your iPhone

```bash
# Build the zero-dependency Go CLI
cd tools/bleforge-cli && go build -o twindeck . && cd ../..

# 1. Hot-reload on every file save (edit manifest.json, robot.urdf, *.stl/*.obj, or protocol.lua)
./tools/bleforge-cli/twindeck watch ./samples/custom-urdf-robot --target http://<iPhone-IP>:8765

# 2. Pack into a standalone .tdpkg file for AirDrop / Files / iCloud sharing
./tools/bleforge-cli/twindeck pack ./samples/custom-urdf-robot -o custom-arm.tdpkg

# 3. Generate an ESP32/STM32 Channel 2 self-describing C header
./tools/bleforge-cli/twindeck firmware-header ./samples/robot-chassis-lua -o bleforge_profile.h
```

For the complete schema, Channel 2 binary spec, and WebSocket BLE Bridge protocol, see [docs/PROFILE_SPEC.md](../docs/PROFILE_SPEC.md).
