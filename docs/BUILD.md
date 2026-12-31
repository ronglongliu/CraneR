# BUILD — 构建说明

## 工具链

- clang（支持 arm64e target，带 PAC，不要 `-fno-ptrauth` 全关）
- Apple ld64（lld 链不了 arm64e ObjC 的 auth 重定位，会报 INVALID relocation；用 theos 工具链或 cctools-port 的 ld64）
- ldid 或 rcodesign 签名
- iOS SDK（15.6+ 即可，minos 15.0；目标设备 iOS 16 rootless）
- dpkg-deb 打包

NAS/服务器上有现成 iOS 编译 MCP 时也可走它编 arm64 切片，但 arm64e 切片必须确认是真 arm64e：subtype `0x80000002`、含 `__auth_stubs/__auth_got`、LC_DYLD_CHAINED_FIXUPS、PAC 指令。**绝不改 cpusubtype 冒充 arm64e，绝不复制切片伪装。**

## 包结构

```
com.minis.craneroute
└── var/jb/Library/MobileSubstrate/DynamicLibraries/
    ├── ZZCraneRuleMenu.dylib   (filter: com.apple.springboard)
    ├── ZZCraneRuleMenu.plist
    ├── CraneRoutePrefs.dylib   (filter: com.apple.Preferences)
    └── CraneRoutePrefs.plist
```

control：`Architecture: iphoneos-arm64`，`Depends: firmware (>= 16.0), com.opa334.crane (= 1.3.18-2), mobilesubstrate`。Crane 版本精确锁定是有意的：hook 调用点只对该版本有效。

## 验收清单（交包前逐项）

1. 两 dylib 均为 arm64 + 真 arm64e 双切片，subtype 正确
2. 四切片都有 LC_CODE_SIGNATURE（漏签 arm64e 会被 dyld 拒绝，插件静默不存在）
3. filter plist 为 binary plist，权限 **644**（640 时 ElleKit 在 mobile 身份下读不到，静默不注入——实测坑），目录 755，dylib 755
4. install_name 为 `/var/jb/...` 路径；依赖仅系统库；无开发机绝对路径残留
5. dpkg-deb 解析干净；无 maintainer scripts 副作用
6. 静态通过 ≠ 真机加载：装机后看 craneroute.log 有「dylib 已加载 / 守卫通过」才算数

## 源码

`src/Menu.m`（SpringBoard 菜单/闸门）、`src/Prefs.m`（设置页）、`src/Policy.h`（绑定存储）、`src/Options.h`（分级菜单+动态选项）、`src/MenuText.h`。
