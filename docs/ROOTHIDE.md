# ROOTHIDE — RootHide 版说明（0.6.0）

与 rootless 版同源码基线（`v060/src/`，已去 Crane 版本绑定），RootHide 改动在
`v060-roothide/src/`（`Policy.h` + `Menu.m` 两处路径逻辑，其余文件未改），
构建脚本 `v060-roothide/build.sh`，签名 entitlements `v060-roothide/entitlements.plist`。
产物：`CraneRoute-0.6.0-roothide.deb`，与 `CraneRoute-0.6.0-rootless.deb` 一并交付，
同包名 `com.minis.craneroute`、同版本 `0.6.0-1`，靠 Architecture 区分，仓库可并存。

> 无 RootHide 真机：架构串与包结构用 RootHide 标准值（见下），未在设备上读实际值核对。
> 加载 / Hook / 生效均未实测，见「未真机验证」。

## 与 rootless 版的差异

| 项 | rootless | RootHide |
|---|---|---|
| `Architecture` | `iphoneos-arm64` | `iphoneos-arm64e`（RootHide 标准值；写错会被 dpkg/Sileo 拒装） |
| payload 路径 | `var/jb/Library/MobileSubstrate/DynamicLibraries/` | `Library/MobileSubstrate/DynamicLibraries/`（无 `var/jb` 前缀） |
| install_name | `/var/jb/Library/MobileSubstrate/DynamicLibraries/<name>.dylib` | `/Library/MobileSubstrate/DynamicLibraries/<name>.dylib` |
| 绑定目录 / 日志路径 | 硬编码 `/var/jb/var/mobile/Library/CraneRule[/craneroute.log]` | 运行时动态解析 jbroot（见下），二进制内无 `/var/jb` 字符串 |
| 签名 | `ldid -S`（无 entitlements） | 逐切片 `ldid -S<entitlements.plist>`：仅 `platform-application` + `com.apple.private.security.no-sandbox`，不多给 |
| Filter plist | binary plist，仅 `Bundles` | binary plist，`Bundles` + `Executables`（`SpringBoard` / `Preferences`），权限同为 644 |
| 切片 | arm64 + 真 arm64e 双切片 fat | 同左（RootHide 系统进程是 arm64e，靠 arm64e 切片加载；arm64 切片保留与 rootless 一致，无害） |
| Depends | `firmware (>= 16.0), com.opa334.crane, mobilesubstrate` | 同左，未放宽（见「未真机验证」） |
| 加载日志标记 | `dylib 已加载 0.6.0` | `dylib 已加载 0.6.0-roothide`，便于真机区分装的是哪版 |

功能逻辑（菜单闸门、绑定存储格式、选项、桥接协议）与 rootless 版完全一致，未改。

## jbroot 路径处理（源码级，非二进制字符串替换）

RootHide 的 jailbreak 根是随机化的 `.jbroot-XXXX` 容器，不能硬编码。`Policy.h` 新增：

- `crJbroot()`：用 `dladdr` 取本 dylib 的实际加载路径，剥掉
  `/Library/MobileSubstrate/DynamicLibraries/` 后缀得到 jbroot——即源码级等价于
  `jbroot()`。加载器若报虚拟路径（`/Library/...` 或 `/usr/lib/TweakInject/...`），
  根为空，回退到 fakefs 视图 `/var/mobile/...`，RootHide 会把它重定向进同一个
  jbroot。两种情况 SpringBoard 与 Preferences 都落到同一物理目录。
- `crBasePath()`：`<jbroot>/var/mobile/Library/CraneRule`，替代原 `CR_BASE` 宏；
  绑定文件读写与 `craneroute.log` 都走它。
- `crEnsureBaseDir()`：只在 jbroot 以下逐级 `mkdir 0700`（与原有目录
  uid 501 / 权限检查一致）。日志写入前也先建目录，修复「全新安装、还没写过绑定时
  日志目录不存在、日志静默丢失」的问题（rootless 版同样存在此问题，本版顺带修）。

依赖方面无改动：两 dylib 只链系统库（libSystem / libobjc / Foundation / UIKit /
CoreFoundation），不链 CydiaSubstrate/ellekit，无符号链接依赖在 RootHide 沙盒里
解析失败的问题。

## 安装

1. 设备需为 RootHide（Dopamine RootHide）环境，已装 Crane 与注入器（ellekit，
   提供 `mobilesubstrate` 虚拟包）。
2. 用 Sileo/Zebra 或 `dpkg -i CraneRoute-0.6.0-roothide.deb` 安装；不要在
   rootless 设备上装本包（架构不匹配会被拒，属正常），反之亦然。
3. 重启 SpringBoard（respring）后，在设置里打开 Crane 容器详情应能看到
   「Loon 线路标识」行；桌面长按菜单启动绑定容器应先切 Loon 再启动。
4. 日志在 `<jbroot>/var/mobile/Library/CraneRule/craneroute.log`（fakefs 视图下
   即 `/var/mobile/Library/CraneRule/craneroute.log`），首行应有
   `dylib 已加载 0.6.0-roothide`。无日志先查：Choicy 是否对 SpringBoard /
   Preferences 关了注入、Filter 是否被改、包是否装进了当前 bootstrap。
5. 绑定数据不从 rootless 版迁移（不同 bootstrap / 通常不同设备）；相对路径相同
   （`var/mobile/Library/CraneRule/`），需要时可手动拷贝绑定文件。
6. 卸载：包管理器卸载即可；绑定目录与日志不随包删除，需手动清理。

## 静态验证（已做）

- 两 dylib 均为 arm64 + arm64e 双切片；arm64e 切片为真切片：
  `cpusubtype 0x80000002`（`.o` 阶段即为该值，非改 subtype 冒充）、
  `LC_DYLD_CHAINED_FIXUPS`、`__auth_stubs`/`__auth_got`、PAC 指令
  （Menu：braa×81/blraa×2/pacia×41；Prefs：braa×64/pacia×11）。
- 四切片均有 `LC_CODE_SIGNATURE`（逐切片签名后 lipo 合并，fat 内复查通过），
  entitlements 回读仅上述两项。
- install_name 为 `/Library/...`；依赖仅系统库；二进制内无 `/var/jb`、
  无构建机绝对路径残留。
- Filter plist 为 binary plist，644；目录 755，dylib 755；无 maintainer scripts；
  `dpkg-deb -I/-c` 解析干净，payload 为 `Library/...`。

## 未真机验证（边界）

- **无 RootHide 设备**：安装（dpkg/Sileo 是否接受 `iphoneos-arm64e` + 本包结构）、
  ElleKit 加载、SpringBoard/Preferences 注入、Hook 生效、绑定读写、日志落盘，
  全部未实测。静态三件套通过不等于能注入系统进程。
- `Architecture: iphoneos-arm64e` 与 `Library/` payload 是 RootHide 标准值，
  未在目标设备上以 `dpkg --print-architecture` / 现有插件包结构核对；
  若目标 bootstrap 的实际值不同，以设备为准改 control 后重打。
- `Depends` 沿用 rootless 版：`firmware (>= 16.0)` 未放宽到 iOS 15
  （二进制 minos 为 15.0，但未在 iOS 15 上测过，不宣称支持）；
  `com.opa334.crane`、`mobilesubstrate` 在 RootHide 源中的包名/虚拟提供关系
  未核对，若源里命名不同需改 Depends。
- jbroot 动态解析的三种加载路径形态（真实容器路径 / 虚拟 `/Library` 路径 /
  TweakInject 路径）只做了逻辑推演，未在设备上确认 ElleKit 实际报的
  `dli_fname` 形态；回退路径依赖 fakefs 对 `/var/mobile` 的重定向语义。
- Crane 本体在 RootHide 上的类名/方法签名与 rootless 版是否一致未核对；
  0.6.0 的运行时特征匹配设计上可降级，但降级到什么程度未实测。
