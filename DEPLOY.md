# DEPLOY — 给 AI 的一键部署指令

把本文件连同仓库链接发给 Muse（或同类 AI 助手），它应按以下步骤完成部署并验证。人类用户只需在标注「需用户」处操作。

## 前置条件（先逐项确认，缺一停下报告）

1. iPhone 已越狱 rootless（iOS 16，ElleKit），已装 Crane 1.3.18-2（版本不对不要硬装，守卫会拒绝 hook）
2. Loon 已安装、隧道运行、MITM 解密开启且 CA 已信任
3. AI 有操作通道：Loon MCP（配置读写）或手机 SSH（root，局域网）；没有通道时只生成增量文件并告诉用户手动步骤
4. 已有地区策略组（日本策略等）或可新建；订阅规则清单可读

## 安全边界（全程遵守）

- 不上传、不展示完整 Loon 配置、订阅链接、节点凭据、令牌、cookie、真实 IP；网络测试只报代号
- 改配置前只读确认现状并备份原配置与选择；增量合并，不整表覆盖；同名冲突先报告不覆盖
- 禁用/删除任何插件、规则、组前先分析影响并告知用户
- 桥接脚本文件必须写进 Loon iCloud 脚本目录 `Documents/Scripts/` 持久存放，不要用 MCP script_add（重载会丢）
- 不改 FINAL、DNS、订阅本身；不装/改 Crane 本体

## 步骤

### 1. Loon 策略组

- 确认地区策略组存在，成员改为 select + 地区节点筛选（固定节点，确定性出口）
- 新建 `CR-OUT`（成员：六地区策略+全球手动+DIRECT），初始选日本策略
- 按已有订阅规则名新建 `CR-<规则名>` 组（清单见 README 代号表），成员同 CR-OUT，初始选中按原规则 policy 的地区映射
- 把对应远程规则 policy 改指向 CR 组；DIRECT 类规则（LAN/China 等）不动

### 2. 桥接脚本

- 把仓库 `loon/CR-Bridge.js` 写入手机 Loon iCloud 脚本目录，校验哈希一致
- 配置增量：Request Script 行、规则 `DOMAIN,cr-switch.loon,DIRECT`（不是 REJECT）、MITM hostname 加 `cr-switch.loon`
- 验证：Safari 打开 `https://cr-switch.loon/?route=b&nonce=test` 返回 ok:true 且 CR-OUT 切到美国策略，再 `?route=a` 切回

### 3. 插件

- 构建或取仓库对应版本 deb（构建见 docs/BUILD.md；逐切片验签名、plist 644）
- 安装后需用户重启 SpringBoard
- 验证日志 `/var/jb/var/mobile/Library/CraneRule/craneroute.log` 出现 dylib 已加载、守卫通过

### 4. 绑定与验收（顺序执行，任一失败停下报告）

1. 设置 → Crane → 容器详情，线路标识分级菜单可选、选项与脚本一致
2. 长按图标菜单显示绑定 badge；新增容器弹窗有策略选择
3. 绑 a 的容器启动：先切日本再打开；绑 c 的容器：先切香港再打开（只报代号）
4. 未绑定容器启动：各 CR 规则组恢复到默认表状态并启动，日志有记录；设置里逐组改默认后再次启动验证生效
5. fail-closed：关 Loon 隧道后点绑定容器，应弹窗且不启动；恢复隧道后正常
6. 系统分享菜单（隔空投送）能正常弹出
7. 出口验证：规则指向 CR-OUT 的域名，A→B→A 三轮出口代号符合预期（不报真实 IP）

## 完成报告格式

- Loon：建了哪些 CR 组、改了哪些规则指向、脚本哈希
- 插件：版本、deb 哈希、日志关键行
- 验收：上表 7 项逐项通过/失败/未验证
- 未完成项与需用户手动的步骤
