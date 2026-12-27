<p align="center">
  <img src="docs/twindeck-logo.png" width="132" height="132" alt="TwinDeck Logo" />
</p>

<h1 align="center">TwinDeck</h1>

<p align="center">
  <strong>Programmable 3D Digital-Twin Robotics, PX4 &amp; Hot-Reloadable BLE Workbench for iOS</strong>
</p>

<p align="center">
  <strong>English</strong> &nbsp;|&nbsp; <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2017%2B%20%7C%20iPadOS-0EA5E9?style=flat-square&logo=apple" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/Swift-5.10%20%7C%20SwiftUI%20%7C%20SceneKit-F05138?style=flat-square&logo=swift" alt="Swift 5.10" />
  <img src="https://img.shields.io/badge/Sandbox-Lua%205.4.7%20%2B%20JS-6366F1?style=flat-square&logo=lua" alt="Lua 5.4 + JS" />
  <img src="https://img.shields.io/badge/3D%20Engine-URDF%20%2B%20STL%20%2B%20OBJ%20%2B%20DAE-84CC16?style=flat-square" alt="URDF STL OBJ DAE" />
  <img src="https://img.shields.io/badge/CLI-Go%20Zero--Deps-00ADD8?style=flat-square&logo=go" alt="Go CLI" />
  <img src="https://img.shields.io/badge/i18n-8%20Languages-10B981?style=flat-square" alt="8 Languages" />
  <img src="https://img.shields.io/badge/License-Non--Commercial%20Only-orange?style=flat-square" alt="Non-Commercial License" />
</p>

---

## Overview

Building embedded hardware, robots, or PX4 vehicles shouldn't require rebuilding and re-shipping an iOS app every time you change a BLE protocol packet, add a joint, or iterate on a mechanical frame.

**TwinDeck** (`eu.w0x7ce.twindeck`) decouples your iOS hardware controller into a **native 3D SceneKit & CoreBluetooth kernel + hot-reloadable configuration packages**:

- Store your declarative UI (`manifest.json`), protocol codec (**Lua 5.4** or **JavaScript**), and **any robot's `robot.urdf` + `.stl`/`.obj`/`.dae` meshes** right inside your firmware repository.
- Run `twindeck watch ./my_robot` on your PC — every save hot-reloads UI, protocol codecs, and 3D kinematics on your iPhone in milliseconds **without dropping the BLE connection**.
- Stream real BLE traffic bidirectionally to your PC via the built-in **WebSocket BLE Bridge** (`twindeck bridge`) for interactive terminal debugging or Python/CI hardware-in-the-loop automation.

---

## Real App Screenshots & Feature Walkthrough

<table>
  <tr>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/01-workbench-3d-arm.png" width="250" alt="3D Digital Twin Workbench" /><br/>
      <strong>1. 3D Digital Twin &amp; Teach Pendant</strong><br/>
      <sub>Tap any 3D joint for 60fps zero-latency sliders, step buttons, soft-limit/offset tuning, single-axis locking 🔒, and constrained Cartesian End-Effector CCD IK.</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/02-px4-vtol-3d.png" width="250" alt="PX4 3D Vehicle Control" /><br/>
      <strong>2. PX4 3D Vehicle Control &amp; MAVLink v2</strong><br/>
      <sub>Direct 3D drag attitude/heading control, live Pitch/Roll/Yaw/Altitude sliders, VTOL tilt-pod MC↔FW (0°/90°) transitions, artificial horizon PFD, and real MAVLink v2 (<code>0xFD</code>) Lua codec.</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/03-model-hub-online.png" width="250" alt="Unified Model Library & 120+ Online Hub" /><br/>
      <strong>3. Unified Model Library &amp; 120+ Hub</strong><br/>
      <sub>Offline-map-style robot manager: 18 built-in models + 36 NVIDIA Isaac / PhysicalAI + 102 pinned <code>robot-descriptions</code> URDFs + live HuggingFace &amp; GitHub search + custom sources.</sub>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/04-packet-monitor.png" width="250" alt="BLE & WebSocket Packet Monitor" /><br/>
      <strong>4. Live BLE &amp; WebSocket Sniffer</strong><br/>
      <sub>Inspect raw HEX, ASCII, and Lua/JS decoded telemetry frames in real time. Filter RX/TX/WS traffic, send quick HEX/UTF-8 frames, and export JSONL captures.</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/05-devices-channels.png" width="250" alt="Devices, GATT & 3-Channel Hot-Reload" /><br/>
      <strong>5. Devices, GATT &amp; 3-Channel Hub</strong><br/>
      <sub>Configure LAN HTTP/Bonjour, WebSocket BLE Bridge, Relay rooms, and MQTT 3.1.1. Switch between CoreBluetooth and built-in hardware simulators, browse GATT services, or fetch Channel 2 BLE self-describing panels directly from MCU flash.</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/06-twindeck-pro.png" width="250" alt="TwinDeck Pro StoreKit 2 Paywall" /><br/>
      <strong>6. Native StoreKit 2 &amp; Global Settings</strong><br/>
      <sub>Transparent Free vs Pro comparison, 7-day free trial, Family Sharing, restore/manage subscriptions, plus 8-language live i18n, theme, haptics, wake-lock, 3D grid, and BLE TX cadence controls.</sub>
    </td>
  </tr>
</table>

---

## Key Capabilities

### 1. Universal Dynamic URDF + STL / OBJ / DAE 3D Engine
- **Zero-code structural hot-reload**: Native Foundation XML `URDFParser` and declarative `customRig` JSON support `revolute`, `continuous`, `prismatic` (linear translation), and `fixed` joints plus `rotor`, `wheel`, `tilt_pod`, and `vehicle` roles.
- **3D mesh loader**: Zero-dependency binary/ASCII **`.stl`**, Wavefront **`.obj`** and static COLLADA **`.dae`** parsers with geometric normal recomputation, double-sided industrial PBR materials, shadow-free 360° studio lighting, and automatic bounding-box grounding & framing.
- **Real-time kinematics**:
  - **Generic Tree CCD IK** for any serial arm or custom URDF chain (strictly honoring locked 🔒 joints);
  - **12-DOF Analytical Quadruped Leg IK** (body height & pitch linked with grounded feet) and **Humanoid Closed-Chain Squat Kinematics**;
  - **Direct 3D Vehicle Dragging** for all 7 PX4 classic airframes (Multicopter, Fixed-Wing, Tiltrotor VTOL, Helicopter, Rover, USV Boat, BlueROV2 UUV) with offline digital-twin joystick mirroring.

### 2. Unified Models & Hub (18 Built-in + 120+ Downloadable + Infinite Community Search)
- **18 Ready-to-Run Built-in Templates** (66 bundled official open-source STLs):
  - **NVIDIA Open-Source Robots (6)**: Franka Emika Panda / FR3, UR10e, Unitree G1 / GR00T Humanoid, Unitree Go2 Quadruped, Allegro Hand, Clearpath Husky AMR;
  - **PX4 Classic Vehicles (7)**: Multicopter, Fixed-Wing, VTOL, Helicopter, Rover, USV Boat, BlueROV2 UUV (with authentic MAVLink v2 `0xFD` + X.25 CRC16 Lua script);
  - **Dynamic URDF Showcases (2)**: 18-DOF ROS URDF Hexapod Spider & Mobile Manipulator (Husky STL + 4-DOF IK Arm + Prismatic Gripper);
  - **Generic Hardware (3)**: Robot Chassis, Sensor Hub (JS), Generic UART.
- **Offline-Map-Style Online Hub** (multi-mirror CDN failover across `jsDelivr`, `GitHub Raw`, `huggingface.co`, and `hf-mirror.com`):
  - **Featured direct sources**: LeRobot SO-101 / SO-100, AgileX Piper, Booster T1, Unitree H1/B2/B2-W/Go2-W/A1/Go1/Aliengo/Laikago, Kinova Gen3 6/7-DOF, Google DeepMind Barkour, ANYmal C, NVIDIA DD100;
  - **NVIDIA Isaac / PhysicalAI Zone (36)**: `nvidia/PhysicalAI-Robotics-*`, `nvidia/GR00T-N1.6/N1.7`, and Isaac Lab benchmark URDF twins;
  - **100+ Official URDF Registry (102)**: Extracted from `robot-descriptions` with pinned commit SHAs (ABB YuMi, KUKA iiwa7/14, Baxter, Atlas, Agility Cassie, Fourier GR-1/N1, TALOS, TIAGo, Fetch, PR2, Stretch, Ability/LEAP/Aero Hands, Crazyflie 2.0, Skydio X2, and more);
  - **Live HuggingFace & GitHub Search + Custom Sources**: Add any custom GitHub repo, HuggingFace model/dataset, direct `.urdf`/`.tdpkg` URL, or team JSON catalog feed.

### 3. Three Hot-Reload Channels + Bidirectional WebSocket BLE Bridge
| Channel | Best For | Mechanism |
| :--- | :--- | :--- |
| **Channel 1A · LAN Watch** | Rapid firmware iteration | Embedded `NWListener` HTTP server + Bonjour (`_twindeck._tcp`), instant push via `twindeck watch` |
| **Channel 1B / 1C · Relay & MQTT** | Cross-subnet & team sync | Lightweight HTTP+WS rooms (`twindeck relay`) + native Swift MQTT 3.1.1 client (TLS / Retained) |
| **Channel 2 · BLE Self-Describing** | Zero-setup hardware delivery | 48-byte `BFP1` header + GZIP profile stored in MCU flash; auto-fetched over GATT with missing-chunk retry & SHA-256 verification |
| **Channel 3 · `.tdpkg` File & iCloud** | Offline sharing & archiving | Custom UTType (`eu.w0x7ce.twindeck.profile`), AirDrop, Files app, and iCloud Drive `NSMetadataQuery` sync |
| **WebSocket BLE Bridge** | PC/CI closed-loop testing | `/api/v1/ws` streams real BLE RX frames to PC and forwards PC raw bytes / widget actions to BLE hardware |

### 4. Safe Dual-Script Sandbox, 8-Language i18n, StoreKit 2 & Global Settings
- **Sandboxed Scripting**: Stripped **Lua 5.4.7** (`os`/`io`/`loadfile`/`dofile` removed, instruction-count loop guard, built-in `crc16`, `crc8`, `crc16_mavlink`) + native **JavaScriptCore** with atomic hot-swap rollback on syntax error.
- **8 Native Languages**: Full `.lproj` (`Localizable.strings` + `InfoPlist.strings`) supporting **English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, Español**, switchable live inside Settings.
- **StoreKit 2 & Global Preferences**: `eu.w0x7ce.twindeck.pro.yearly` / `.monthly` / `.lifetime` with local `TwinDeck.storekit` sandbox config; persistent appearance theme, haptics toggle, screen wake-lock, 3D floor grid toggle, configurable BLE TX cadence (10/20/30 Hz), mirror policy, and offline cache cleanup.

---

## Supported 3D Mesh Formats & Lua 5.4.7 Examples

### 3D Mesh & Kinematics Formats (`STLMeshLoader` + `URDFParser`)
| Format | Support | Key Details |
| :--- | :--- | :--- |
| **Binary `.stl`** *(Recommended)* | Full | Standard 80-byte header + `uint32` LE count + `N × 50B` facets (`size == 84 + 50*N`). Fastest load & smallest `.tdpkg`. |
| **ASCII `.stl`** | Full | Standard UTF-8 `solid ... vertex x y z ... endsolid` automatic fallback. |
| **Wavefront `.obj`** | Full | Parses `v` & `f` (triangles, quads, convex n-gons; `v/vt/vn` & negative indices). Colors set via URDF `<material>` / `customRig` (`.mtl` ignored). |
| **ROS `robot.urdf` & `customRig` JSON** | Full | `revolute`, `continuous`, `prismatic`, `fixed` joints + `<box>`, `<cylinder>`, `<sphere>`. Units in **meters** (Z-up, `rpy` in radians); auto geometric normal recomputation + double-sided PBR. |
| **COLLADA `.dae`** | Static meshes | Triangles, convex `polylist`, units, up axis and nested node transforms. Uses URDF materials. No external textures, skinning or animation. |
| **`.usd` / `.glb` / `.fbx`** | Convert first | Export to Binary `.stl` or `.obj` in Blender/MeshLab (`twindeck watch`/`pack` auto-bundles `*.urdf`, `*.stl`, `*.obj` and `*.dae` from the project root and nested `meshes/` or `assets/` directories). |

### Embedded Lua 5.4.7 Runtime & Examples
- **Exact Version**: Official **Lua 5.4.7** (`LUA_VERSION_NUM = 504`, C runtime embedded in `ThirdParty/CLua/`) with full `string.pack` / `string.unpack` binary struct support and 64-bit bitwise operators (`& | ~ << >> //`).
- **Sandbox**: `base` (stripped), `table`, `string`, `math`, `utf8`, `coroutine` enabled; `os`, `io`, `package`, `debug`, `load`, `dofile`, `loadfile`, `require`, and bytecode loading disabled; 200k load / 250k per-call instruction guard.
- **Host Helpers (`bleforge.*`)**: `crc16` (MODBUS), `crc16Mavlink(bytes, crcExtra)`, `crc8` (MAXIM), `toHex`, `fromHex`, `log` / `print` (accept both 1-based byte tables and `string.pack` binary strings).

```lua
-- Minimal Lua 5.4.7 codec: encode 3D joint drag -> BLE frame, decode -> animate 3D twin
function encode(action, value, state)
  if action == "set_joint" and type(value) == "table" then
    local body = string.pack("<BBh", 0xAA, 0x40, math.floor((tonumber(value.value) or 0) * 10))
    return { target = "tx", bytes = body .. string.pack("<H", bleforge.crc16(body)) }
  end
end

function decode(alias, bytes, state)
  if #bytes < 5 or bytes[1] ~= 0x55 then return nil end
  local raw = string.char(table.unpack(bytes))
  local _, deg10, crc = string.unpack("<BhH", raw)
  if bleforge.crc16(raw:sub(1, 3)) ~= crc then return nil end
  return { j1_yaw = deg10 / 10.0 }
end
```

👉 **5 complete runnable samples** (Custom URDF + STL, 6-DOF Arm, PX4 MAVLink v2, Robot Chassis, JS Sensor Hub): see **[samples/README.md](samples/README.md)** and **[docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)**.

---

## System Architecture

```mermaid
flowchart LR
  subgraph PC["PC Engineering Side (Go CLI / Firmware Repo)"]
    REPO["manifest.json + protocol.lua/js<br/>+ robot.urdf + meshes/*.stl/.obj/.dae"]
    CLI["twindeck CLI<br/>watch / push / bridge / relay / pack"]
    REPO --> CLI
  end

  subgraph IOS["TwinDeck iOS App (eu.w0x7ce.twindeck)"]
    HUB["Models & Online Hub<br/>NVIDIA / 102 URDFs / HF / GitHub"]
    CHAN["3-Channel Hot-Reload Engine<br/>LAN HTTP · Relay · MQTT · BLE Self-Desc"]
    SANDBOX["Atomic Hot-Swap Sandbox<br/>Lua 5.4.7 / JavaScriptCore"]
    UI3D["3D Digital Twin & Kinematics<br/>SceneKit · URDF · Generic CCD IK"]
    DASH["Declarative SwiftUI Dashboard & Packet Sniffer"]
    BLE["CoreBluetooth / Hardware Simulator Transport"]

    CHAN --> SANDBOX
    HUB --> SANDBOX
    SANDBOX --> UI3D
    SANDBOX --> DASH
    UI3D <--> BLE
    DASH <--> BLE
  end

  HW["Physical BLE Hardware / Robots / PX4 Flight Controllers<br/>(Optional Channel 2 Flash Self-Describing GATT)"]

  CLI -- "HTTP Hot-Reload / Relay / MQTT" --> CHAN
  CLI <-- "WebSocket /api/v1/ws Bidirectional BLE Bridge" --> BLE
  BLE <-- "CoreBluetooth GATT (MTU Chunking / Notify)" --> HW
```

---

## Quick Start

### 1. Build & Test the iOS App
Requirements: macOS + Xcode 16+ + [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/tianrking/twindeck.git
cd twindeck
xcodegen generate
open BleForge.xcodeproj
```

Run the full **40-test iOS unit test suite**:
```bash
xcodebuild test -project BleForge.xcodeproj -scheme BleForge \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO
```

### 2. Build the Zero-Dependency Go PC CLI
```bash
cd tools/bleforge-cli
go test -v ./...
go build -o twindeck .
```

### 3. Common Development Workflows

```bash
# 1. Auto-discover iPhone via Bonjour & hot-reload URDF + STL + Lua on save
./tools/bleforge-cli/twindeck discover
./tools/bleforge-cli/twindeck watch ./samples/custom-urdf-robot --target http://<iPhone-IP>:8765

# 2. Bidirectional WebSocket BLE Bridge (interactive terminal or JSONL CI mode)
./tools/bleforge-cli/twindeck bridge --target ws://<iPhone-IP>:8765/api/v1/ws
./tools/bleforge-cli/twindeck bridge --json --target ws://<iPhone-IP>:8765/api/v1/ws

# 3. Cross-subnet Relay room or MQTT 3.1.1 push
./tools/bleforge-cli/twindeck relay --addr :8787 --token mysecret
./tools/bleforge-cli/twindeck mqtt-push ./samples/robot-chassis-lua --broker 127.0.0.1:1883 --topic bleforge/profiles/lab-1 --retain

# 4. Generate Channel 2 self-describing C header for ESP32 / STM32 flash
./tools/bleforge-cli/twindeck firmware-header ./samples/robot-chassis-lua -o ./firmware/esp32_self_describing_demo/bleforge_profile.h

# 5. Pack a portable single-file .tdpkg (AirDrop / Files / iCloud)
./tools/bleforge-cli/twindeck pack ./samples/custom-urdf-robot -o my_robot.tdpkg
```

---

## Repository Layout

```text
.
├── project.yml                         # XcodeGen project specification (eu.w0x7ce.twindeck)
├── BleForge/
│   ├── App/                            # Entry point, Info.plist, AppCoordinator
│   ├── Core/
│   │   ├── BLE/                        # CoreBluetooth, Hardware Simulators, Channel 2 Loader
│   │   ├── Channels/                   # LAN HTTP/WS Server, Relay Client, Native MQTT 3.1.1
│   │   ├── Hub/                        # 120+ Model Hub (NVIDIA / 102 URDFs / HF / GitHub)
│   │   ├── Kinematics/                 # Arm CCD IK, Quadruped Analytical IK, Humanoid Squat
│   │   ├── Localization/               # 8-language live LocalizationManager
│   │   ├── Models/                     # Manifest, .tdpkg/GZIP, DynamicRigSpec + ROS URDFParser
│   │   ├── Monetization/               # StoreKit 2 StoreManager
│   │   ├── Script/                     # Lua 5.4.7 sandbox & JavaScriptCore atomic container
│   │   ├── Settings/                   # Persistent global AppPreferences
│   │   └── Storage/                    # 18 built-in templates, ProfileStore & iCloud sync
│   ├── UI/                             # 4 core tabs, SceneKit 3D engine, Pro paywall & Settings
│   └── Resources/                      # 66 official STLs, 102 URDF catalog, 8 .lproj, AppIcon, StoreKit
├── BleForgeTests/                      # 40 automated iOS unit & live-hub integration tests
├── ThirdParty/CLua/                    # Sandboxed Lua 5.4.7 C runtime
├── tools/bleforge-cli/                 # Zero-dependency Go PC CLI & unit tests
├── samples/                            # 5 end-to-end sample projects + STL/URDF & Lua 5.4.7 guide
├── firmware/esp32_self_describing_demo/# ESP32 Channel 2 reference firmware
└── docs/                               # PROFILE_SPEC.md, logo, and real App Store screenshots
```

---

## Get TwinDeck & Buy Me a Coffee

You have **two ways** to use TwinDeck:

1. **Build It Yourself (Free for Personal Use)**: Full source code is open in this repository — clone, compile with Xcode, and customize it freely for your **own personal non-commercial use** (see [License](#documentation--licensing) below).
2. **Buy Me a Coffee → Get TestFlight / App Store Build**: Don't want to manage Xcode signing, or want to support ongoing indie maintenance? Buy me a coffee and I'll send you a **TestFlight** invite — or grab the signed build directly from the App Store!

<table>
  <tr>
    <td align="center" width="180">
      <a href="https://apps.apple.com/app/id6852052174">
        <img src="docs/appstore-qr.png" width="150" alt="Scan to get TwinDeck on App Store" />
      </a><br/>
      <sub><strong>Scan for App Store</strong><br/>(<a href="https://apps.apple.com/app/id6852052174">App ID: 6852052174</a>)</sub>
    </td>
    <td valign="middle">
      <strong>☕ Buy Me a Coffee → Get TestFlight Access</strong>
      <ul>
        <li>Support indie development with a cup of coffee and leave your Apple ID email (or reach out via <a href="https://github.com/tianrking/twindeck/issues">GitHub Issues</a> / <code>tienjuiwong@gmail.com</code>) — I'll send you a <strong>TestFlight</strong> invite right away!</li>
        <li>Or scan the QR code on the left to install directly from the <strong>App Store</strong> (available in 174 countries/regions).</li>
        <li>Prefer DIY? Clone this repo and build it with Xcode for free personal use.</li>
      </ul>
    </td>
  </tr>
</table>

---

## Documentation & Licensing

- Full manifest schema, STL/OBJ/URDF mesh spec, Lua 5.4.7 API, Channel 2 binary spec & WebSocket protocol: [docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)
- 5 runnable sample projects & STL/Lua tutorials: [samples/README.md](samples/README.md)
- Third-party open-source STL mesh attributions: [BleForge/Resources/Meshes/LICENSES.md](BleForge/Resources/Meshes/LICENSES.md)
- **License (Non-Commercial Only)**: Licensed under the **[TwinDeck Source-Available Non-Commercial License](LICENSE)**.
  - ✅ **Allowed**: Building from source, learning, and modifying/extending TwinDeck strictly for **your own personal, non-commercial use**.
  - ❌ **Not Allowed**: Any commercial use, commercial hardware bundling, paid services, or republishing compiled/modified builds to the App Store or third-party stores without prior written authorization. For commercial licensing, please open an issue or contact `tienjuiwong@gmail.com`.
