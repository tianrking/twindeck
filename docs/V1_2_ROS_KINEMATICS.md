# TwinDeck v1.2.0 — Mobile ROS / MoveIt / RViz Kinematics & Direct Transports

This guide covers the features implemented on branch `feat/v1.2-ros-kinematics` (branched from `main` at `be1dad2`). Both **offline iPhone/iPad 3D simulation** (no PC required) and **direct real-robot control** over BLE, Wi-Fi UDP/TCP, and ROS 2 `rosbridge_suite` WebSocket are supported.

## Modules Added

| Area | File | Highlights |
| --- | --- | --- |
| **6-DOF Numerical IK** | `BleForge/Core/Kinematics/JacobianIKSolver.swift` | Pure Swift + `simd` + `Accelerate` (`vDSP_mmulD`), 6-DOF pose & 3-DOF position-only DLS/LM IK, adaptive singularity damping, exact symmetric eigendecomposition (`manipulability` `w`), strict soft limits & `isLocked` invariance, 7-DOF null-space posture optimization, arbitrary dynamic URDF/`CustomRigSpec` chains (revolute + prismatic), CCD fallback |
| **Analytical 6-DOF IK** | `BleForge/Core/Kinematics/AnalyticalArmIK.swift` | Closed-form multi-branch solvers for UR10e/UR5e and generic spherical-wrist 6-DOF arms (Pieper's 8 branches: shoulder L/R × elbow Up/Down × wrist Flip/NoFlip), closest-branch selection & branch cycling |
| **3D Interactive Marker Gizmo** | `BleForge/UI/Scene3D/InteractiveMarkerGizmo.swift` | RViz/MoveIt-style RGB X/Y/Z translation arrows, RGB Roll/Pitch/Yaw orientation rings, World/Local frame toggle, exact 3D camera-ray line/plane constraint math |
| **Trajectory Planner** | `BleForge/Core/Kinematics/TrajectoryPlanner.swift` | Record/reorder/delete/jump waypoints, C² quintic polynomial & trapezoidal velocity interpolation with dwell holds, live 30 Hz `TrajectoryPlaybackController` driving 3D + hardware |
| **Collision Checker** | `BleForge/Core/Kinematics/CollisionChecker.swift` | Exact segment-to-segment capsule self-collision & floor-plane collision detection, automatic URDF link primitive generation, real-time red link highlighting in SceneKit |
| **Wi-Fi Direct Transports** | `BleForge/Core/Transport/` | `MAVLinkUDPTransport` (PX4 MAVLink v2 UDP `14550` with built-in frame parser), `RawSocketTransport` (ESP32/STM32/Jetson TCP/UDP), `ROSBridgeWebSocketTransport` (`rosbridge_suite` WS `9090` with `/joint_states` subscribe + `JointState`/`JointTrajectory`/`Twist` publish) |
| **Workbench & Devices UI** | `Interactive3DViewportView.swift`, `Robot3DSceneBuilder.swift`, `DevicesAndChannelsView.swift`, `AppCoordinator.swift` | Bilingual EN/ZH UI controls for solver selection, Gizmo frame toggle, analytical branch cycling, 7-DOF null-space gain, trajectory panel, collision alerts, and Wi-Fi Direct connection controls |
| **Tests & CI** | `BleForgeTests/JacobianIKAndPlannerTests.swift`, `.github/workflows/ios-ci.yml`, `project.yml` | 14 new unit tests covering IK convergence, singularity stability, locks, null-space, analytical FK==IK, quintic/trapezoidal continuity, collisions, MAVLink v2, and ROSBridge v2; `macos-latest` XcodeGen + `xcodebuild test` + `go test ./...` CI |

## Connecting Real Hardware

### 1. ROS 2 / ROS 1 (`rosbridge_suite`)
On your robot/PC running ROS 2:
```bash
ros2 launch rosbridge_server rosbridge_websocket_launch.xml port:=9090
```
In TwinDeck → **Devices** → **Wi-Fi Direct Hardware**:
- Protocol: **ROSBridge WS**
- Host: Robot/PC LAN IP (e.g., `192.168.1.100`)
- Port: `9090`
- Topics: `/joint_states` (subscribe → live 3D twin), `/joint_commands` (JointState publish), `/joint_trajectory` (1-tap `ROS2` trajectory publish), `/cmd_vel` (Twist joystick publish)

### 2. PX4 / ArduPilot MAVLink v2 UDP
- Protocol: **PX4 MAVLink UDP**
- Host: Drone/SITL IP, Port: `14550`
- Decodes `HEARTBEAT`, `SYS_STATUS`, `ATTITUDE`, `GLOBAL_POSITION_INT`, and `VFR_HUD` live into the 3D viewport and charts.

### 3. Raw TCP / UDP (ESP32 / STM32 / Jetson / Raspberry Pi)
- Protocol: **Raw TCP Socket** or **Raw UDP Socket**
- Port: `9000` (configurable)
- Sends encoded bytes from Lua/JS profiles directly over LAN with TCP `noDelay` enabled; auto-decodes incoming JSON telemetry frames.

### 4. CoreBluetooth BLE & Bidirectional WebSocket Bridge
- Existing CoreBluetooth BLE + Lua 5.4.7 `encode`/`decode` and local WebSocket Bridge (`/api/v1/ws`) remain fully intact and work seamlessly alongside Wi-Fi Direct.

## Local macOS Verification

```bash
git fetch origin
git checkout feat/v1.2-ros-kinematics
xcodegen generate
xcodebuild test \
  -project BleForge.xcodeproj \
  -scheme BleForge \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  CODE_SIGNING_ALLOWED=NO
(cd tools/bleforge-cli && go test -v ./...)
```

> Bundle ID `eu.w0x7ce.twindeck` and version `1.1.0` are preserved for full App Store readiness test compatibility.
