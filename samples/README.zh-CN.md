# TwinDeck 示例工程：3D 网格（STL / OBJ / URDF）与 Lua 5.4.7 实战指南

[English](README.md) &nbsp;|&nbsp; **简体中文**

本目录提供 **5 套可直接运行的完整配置包示例**，支持直接通过 `twindeck watch` 局域网毫秒级热推送到 iPhone / iPad，或使用 `twindeck pack` 打包为 `.tdpkg` 单文件分享，亦可通过 `twindeck firmware-header` 一键转为 ESP32 / STM32 通道 2 自描述头文件。

---

## 示例项目总览

| 示例目录 | 3D 模型 / 网格类型 | 脚本引擎 | 核心演示内容 |
| :--- | :--- | :--- | :--- |
| [`custom-urdf-robot/`](custom-urdf-robot/) | `robot.urdf` + `meshes/base_plate.stl`（Binary STL + URDF 几何体） | **Lua 5.4.7** | 极简 3 轴桌面机械臂：自定义 URDF、`ik_tip` 末端 IK、自定义 STL 热加载与 `set_joint` 编码 |
| [`arm-6dof-lua/`](arm-6dof-lua/) | 内置 6 轴机械臂 (`arm6dof`) | **Lua 5.4.7** | 6 关节联动、力矩/夹爪/预设姿态指令、有符号 `int16` 解析与 `bleforge.crc16`（MODBUS）校验 |
| [`px4-multicopter/`](px4-multicopter/) | 内置 PX4 多旋翼 (`px4Multicopter`) | **Lua 5.4.7** | 完整 **MAVLink v2（`0xFD`）** 真实组包解包，演示 Lua 5.4 原生 `string.pack` / `string.unpack` 与 `bleforge.crc16Mavlink` |
| [`robot-chassis-lua/`](robot-chassis-lua/) | 内置差速底盘 (`chassis`) | **Lua 5.4.7** | 方向键控制、速度滑块、解锁开关、IMU 姿态与电池遥测 + CRC-16 校验 |
| [`sensor-hub-js/`](sensor-hub-js/) | 传感器遥测仪表盘 | **JavaScript** | 演示 JavaScriptCore 可选脚本引擎（`protocol.js`）实现传感器采集与校准 |

---

## 一、支持的 3D 网格格式（STL / OBJ / URDF）详解

TwinDeck 内置零外部依赖的 `STLMeshLoader` 与 `URDFParser`，支持以下 3D 格式直接热加载：

1. **Binary STL（二进制 `.stl`）— 强烈推荐**
   - 标准格式：80 字节文件头 + 4 字节小端 `uint32` 三角面片数 + `N × 50` 字节面片数据（`12B 法线 + 3×12B IEEE-754 float32 顶点 + 2B 属性字节`）。
   - 解析器会严格校验 `文件总字节数 == 84 + triCount * 50`，体积最小、加载最快。
   - 真实二进制样例见 [`custom-urdf-robot/meshes/base_plate.stl`](custom-urdf-robot/meshes/base_plate.stl)。
2. **ASCII STL（文本 `.stl`）**
   - 标准 UTF-8 文本 `solid ... facet normal ... vertex x y z ... endsolid`。
   - 当不满足二进制 STL 头校验时自动回退至 ASCII STL 解析。
3. **Wavefront OBJ（`.obj`）**
   - 支持标准 `v x y z` 顶点与 `f` 面片定义（自动扇形三角化三角形、四边形及凸多边形，兼容 `v`、`v/vt`、`v//vn`、`v/vt/vn` 与负索引）。
   - 不加载外部 `.mtl` 贴图文件——颜色与质感请通过 URDF `<material><color rgba="r g b a"/>` 或 `manifest.customRig` 的 `colorHex` / `metalness` / `roughness` 指定。
4. **URDF 基础几何体**
   - 原生支持 `<box size="x y z"/>`、`<cylinder radius="r" length="l"/>`（自动完成 URDF Z 轴到 SceneKit Y 轴旋转对齐）、`<sphere radius="r"/>`。
5. **暂不直接支持的格式**：`.dae`（COLLADA）、`.usd`/`.usdc`（OpenUSD）、`.glb`/`.gltf`、`.fbx`。请先使用 Blender / MeshLab / `assimp` 转为 **Binary `.stl`** 或 **`.obj`**。（在线模型广场遇到 `.dae` 时会自动尝试匹配同仓库同名 `.stl`/`.obj`。）

### 制作与导入 STL / OBJ 的关键注意事项
- **推荐单位（米）**：严格遵循 ROS URDF 规范（`1.0 = 1 米`）。若 SolidWorks / Fusion 360 默认按毫米导出，请在 URDF 中加 `scale="0.001 0.001 0.001"`。
- **自动重算法线，无黑面问题**：TwinDeck 会对所有三角面通过 `(v1 - v0) × (v2 - v0)` 重新计算干净法线并启用双面 PBR 渲染，彻底规避 CAD 导出 STL 常见的法线反转/阴影黑块。
- **文件存放与路径匹配规则**：
  - 将 `.stl` 或 `.obj` 放在配置根目录或 `meshes/` 子目录下；
  - `twindeck watch` / `pack` / `push` 会自动扫描并打包根目录的 `robot.urdf`（或任意 `*.urdf`）以及根目录和 `meshes/` 下全部 `.stl`、`.obj` 文件；
  - URDF 中无论是相对路径 `filename="meshes/base_plate.stl"` 还是 ROS 路径 `filename="package://my_bot/meshes/base_plate.stl"`，App 都会按「完整路径 → 文件名 basename → 去后缀名 stem → 内置 66 个官方 STL」自动命中！
- **建议面数**：整机总三角面数控制在 **50,000 面以内**（高精度 CAD 建议先抽稀简化），即可保证局域网毫秒级热重载与手机端 60fps 丝滑逆运动学拖拽。

### URDF + STL 快速示例（`custom-urdf-robot/robot.urdf`）

```xml
<?xml version="1.0"?>
<robot name="custom_desktop_arm_urdf" ik_tip="tip_link">
  <material name="steel"><color rgba="0.72 0.78 0.85 1.0"/></material>
  <material name="cyan"><color rgba="0.14 0.68 0.95 1.0"/></material>

  <link name="base_link">
    <visual>
      <origin xyz="0 0 0" rpy="0 0 0"/>
      <!-- 自动匹配 meshes/base_plate.stl（支持 Binary STL / ASCII STL / Wavefront OBJ） -->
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

  <!-- 旋转关节：URDF 限位为弧度，App 自动转为角度示教滑块并纳入末端 CCD IK -->
  <joint name="j1_yaw" label="底座偏航" type="revolute">
    <parent link="base_link"/>
    <child link="link1"/>
    <origin xyz="0 0 0.05" rpy="0 0 0"/>
    <axis xyz="0 0 1"/>
    <limit lower="-3.14" upper="3.14"/>
  </joint>
</robot>
```

---

## 二、Lua 运行时版本、安全沙盒与协议编写实战

### 版本与沙盒规范
- **精确版本**：官方 **Lua 5.4.7**（`LUA_VERSION = "Lua 5.4"`, `LUA_RELEASE = "Lua 5.4.7"`, `LUA_VERSION_NUM = 504`，源码位于 `ThirdParty/CLua/`，纯 C 内嵌编译）。
- **已开放标准库与 Lua 5.4 特性**：
  - `base`（沙盒精简版）、`table`、`string`（含二进制打包神器 **`string.pack` / `string.unpack`**）、`math`、`utf8`、`coroutine`；
  - 完整支持 Lua 5.4 原生 64 位整数与位运算符（`&`、`|`、`~`、`<<`、`>>`、`//`）。
- **已移除/禁用（严格安全沙盒）**：`os`、`io`、`package`、`debug`，以及全局 `dofile`、`loadfile`、`load`、`require`、`collectgarbage`；且禁止加载预编译字节码（仅允许文本源码）。
- **防死循环指令上限**：脚本初始化上限 **200,000** 条 VM 指令，单次 `encode()` / `decode()` 调用上限 **250,000** 条 VM 指令，超时安全中断并报错。
- **内置宿主函数（`bleforge.*`）**（字节参数同时兼容 1-based Lua 数组 `{0xAA, 0x01}` 与 `string.pack` 返回的二进制字符串）：
  - `bleforge.crc16(bytesOrStr)` → CRC-16/MODBUS（`0..65535`）
  - `bleforge.crc16Mavlink(bytesOrStr [, crcExtra])` → MAVLink X.25 CRC-16
  - `bleforge.crc8(bytesOrStr)` → CRC-8/MAXIM（`0..255`）
  - `bleforge.toHex(bytesOrStr)` / `bleforge.fromHex(hexStr)` → 字节与 Hex 互转
  - `bleforge.log(...)` / `print(...)` → 输出调试日志到 App 监控控制台

### 实战示例 A：Lua 5.4 `string.pack` 二进制组包 + 3D 关节双向同步

```lua
-- 使用 Lua 5.4.7 原生 string.pack / string.unpack + bleforge.crc16
local jointMap = { j1_yaw = 1, j2_pitch = 2, j3_elbow = 3 }

function encode(action, value, state)
  -- 拖动任意 3D 关节或示教滑块时自动触发 action == "set_joint"
  if action == "set_joint" and type(value) == "table" then
    local idx = jointMap[tostring(value.joint)] or 1
    local deg10 = math.floor((tonumber(value.value) or 0) * 10)
    -- 小端打包：uint8 帧头, uint8 命令字, uint8 关节号, int16 角度×10
    local body = string.pack("<BBBh", 0xAA, 0x40, idx, deg10)
    local crc  = bleforge.crc16(body)
    return {
      target = "tx",
      bytes  = body .. string.pack("<H", crc),
      log    = string.format("发送关节 #%d = %.1f°", idx, deg10 / 10.0)
    }
  elseif action == "home_all" then
    return { target = "tx", bytes = bleforge.fromHex("AA 41 00 00") }
  end
  return nil
end

function decode(alias, bytes, state)
  -- 下位机回报帧：[0x55][int16 j1*10][int16 j2*10][int16 j3*10][uint16 crc16]
  if #bytes < 9 or bytes[1] ~= 0x55 then return nil end
  local raw = string.char(table.unpack(bytes))
  local _, j1, j2, j3, gotCrc = string.unpack("<BhhhH", raw)
  if bleforge.crc16(raw:sub(1, 7)) ~= gotCrc then return nil end

  -- 返回的键名与 URDF 关节名一致时，App 自动驱动 3D 模型实时同步动作！
  return {
    j1_yaw   = j1 / 10.0,
    j2_pitch = j2 / 10.0,
    j3_elbow = j3 / 10.0
  }
end
```

### 实战示例 B：真实 PX4 MAVLink v2（`0xFD`）飞控协议

完整代码见 [`px4-multicopter/protocol.lua`](px4-multicopter/protocol.lua)，演示如何使用 `string.pack("<fffffffHBBB", ...)` 封装 `COMMAND_LONG`、`string.pack("<hhhhHB", ...)` 封装 `MANUAL_CONTROL` 以及 `bleforge.crc16Mavlink(payload, crc_extra)` 计算 X.25 CRC，同时实时解码 `HEARTBEAT`、`ATTITUDE`、`SYS_STATUS` 与 `VFR_HUD` 遥测帧。

---

## 三、快速把任意示例推送到手机

```bash
# 编译零依赖 Go PC CLI
cd tools/bleforge-cli && go build -o twindeck . && cd ../..

# 1. 保存即热重载（修改 manifest.json / robot.urdf / *.stl / *.obj / protocol.lua 实时生效）
./tools/bleforge-cli/twindeck watch ./samples/custom-urdf-robot --target http://<手机IP>:8765

# 2. 打包为单文件 .tdpkg，通过 AirDrop / 文件 App / iCloud 分发
./tools/bleforge-cli/twindeck pack ./samples/custom-urdf-robot -o custom-arm.tdpkg

# 3. 一键生成 ESP32 / STM32 通道 2 硬件自描述 C 头文件
./tools/bleforge-cli/twindeck firmware-header ./samples/robot-chassis-lua -o bleforge_profile.h
```

更多完整 Schema、通道 2 二进制帧头与 WebSocket BLE 透传协议详见 [docs/PROFILE_SPEC.md](../docs/PROFILE_SPEC.md)。
