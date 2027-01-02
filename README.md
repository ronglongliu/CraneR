# CraneR — CraneRoute

把 Crane 容器绑定到 Loon 策略组：启动容器前先切换策略，拿到 Loon 脚本的确认回执才放行启动；切换失败或超时则弹窗且不启动容器（fail-closed）。

> 把本仓库链接发给 Muse（或任何能操作手机 Loon MCP / SSH 的 AI），按 [DEPLOY.md](DEPLOY.md) 即可一键部署。

## 它解决什么问题

Crane 可以给一个 App 建多个数据容器（多账号），但所有容器共用同一条网络线路。CraneR 让每个容器绑定自己的线路：

- 容器 A 绑日本、容器 B 绑美国，点哪个容器，Loon 先切到对应地区再打开 App，第一个请求就是对的线路
- 按规则分流：`google-a` 表示 Google 规则走日本；配置档 `ai_us` 表示 AI/OpenAI/Google 多组联动切美国
- 未绑定容器自动跟随当前默认状态并补绑（当前 CR-OUT 是哪个地区就绑哪个）
- 切换没确认就不启动，绝不「以为切了其实没切」

## 架构

```
点容器（长按菜单 / 启动询问 / 新增容器）
  → CraneRoute 插件（SpringBoard 内）查容器绑定
  → HTTPS 请求 https://cr-switch.loon/?route=<绑定值>&nonce=<随机号>
  → Loon Request Script CR-Bridge.js 拦截（请求不出手机）
  → $config.setSelectPolicy 切组 + 读回确认
  → 伪造 JSON 回执 {ok, nonce, selected}
  → 插件校验 ok+nonce → 放行原启动流程；失败弹窗不启动
```

不用令牌、不用 MCP、不用外部服务器：桥接请求全程在本机 Loon 内闭环，前提是 Loon 开着 MITM 解密（脚本需要拦截该域名）。

## Loon 配置

### 1. 策略组

- 地区策略组（已有即可）：`日本策略 / 美国策略 / 香港策略 / 台湾策略 / 韩国策略 / 新国策略`，建议成员为对应地区节点筛选（select + 节点筛选），固定走选中节点，保证出口确定性，不用时延优选/故障转移
- 全局组 `CR-OUT = select,日本策略,美国策略,香港策略,台湾策略,韩国策略,新国策略,全球手动,DIRECT`
- 按规则组：`CR-<已有订阅规则名>`，如 `CR-Google`、`CR-OpenAI`、`CR-TikTok`、`CR-Twitter`、`CR-Telegram`、`CR-GitHub`、`CR-Netflix`、`CR-Youtube`、`CR-Disney`、`CR-Facebook`、`CR-Instagram`、`CR-Spotify`、`CR-OneDrive`、`CR-AppStore`、`CR-AI-meta-ai`，成员与 CR-OUT 相同
- 把对应订阅规则的 `policy=` 改指向各自 CR 组；重复订阅的同一规则（如两份 Google）指向同一 CR 组
- 要跟随容器切换的流量，规则指向 CR-OUT 或对应 CR 组即可

### 2. 桥接脚本

把 `loon/CR-Bridge.js` 放进 Loon 的 iCloud 脚本目录（`Documents/Scripts/`，与其它本地脚本同级，持久存放；不要用 MCP script_add 写，会丢文件），配置里加：

```
[Script]
request if ${url} ~= /^https:\/\/cr-switch\.loon\//i then script("CR-Bridge.js") with tag="CR-Bridge", timeout=5

[Rule]
DOMAIN,cr-switch.loon,DIRECT

[Mitm]
hostname = cr-switch.loon
```

注意兜底规则必须是 DIRECT 不是 REJECT：REJECT 会在脚本拦截前杀掉连接。脚本拦截发生在连接建立前并伪造响应，请求不会真的出网；万一没拦住，假域名解析不到地址自然失败。

### 3. 标识与代号

地区字母：`a=日本 b=美国 c=香港 d=台湾 e=韩国 f=新国 g=全球手动 h=DIRECT`

绑定值格式：

| 格式 | 含义 |
|---|---|
| `a`–`h` | 只切 CR-OUT |
| `<代号>-<字母>` | 切 CR-<规则名> 组 + CR-OUT（连带开关关时只切该组），如 `google-a`、`openai-b` |
| `<代号>-<字母><序号>` | 该组同地区第 N 个组员，如 `ai-b2`；无地区关键词的自定义组员为 `<代号>-x<位置>` |
| 配置档 ID | 多组联动，如 `ai_us`、`media_sg`，在脚本 profiles 里定义 |

代号表：ai→CR-AI-meta-ai，twitter→CR-Twitter，appstore→CR-AppStore，openai→CR-OpenAI，tiktok→CR-TikTok，google→CR-Google，telegram→CR-Telegram，github→CR-GitHub，netflix→CR-Netflix，youtube→CR-Youtube，disney→CR-Disney，facebook→CR-Facebook，instagram→CR-Instagram，spotify→CR-Spotify，onedrive→CR-OneDrive，out→CR-OUT。

选项查询：`https://cr-switch.loon/?list=1` 返回分级选项 JSON，插件菜单打开时拉取——改脚本代号/配置档，插件选项自动更新，不用更新 deb。当前状态查询：`?current=1` 返回 CR-OUT 当前选中对应的标识，未绑定容器自动补绑用。

## Crane 插件适配

插件包 `com.minis.craneroute`，rootless，两个 dylib：

- `ZZCraneRuleMenu.dylib` 注入 SpringBoard：菜单 badge 显示绑定、handler 闸门、ask-on-launch 选择器、新增容器弹窗策略选择
- `CraneRoutePrefs.dylib` 注入 Preferences：容器详情页分级选择菜单绑定

关键设计：

- **精确守卫**：只对 Crane 1.3.18-2 的确切调用点（caller PC + block invoke 双匹配 + 镜像 UUID）动作，其它调用原样透传，不误伤系统菜单（分享菜单等）
- **闸门在原 handler 之前**：切组确认后才执行原启动流程，生物识别等原流程不受影响；失败/超时弹窗且不启动
- **分级选择菜单**：一级类型（不绑定/全局地区/按规则/配置档）→ 二级代号 → 三级地区，设置页与新增容器弹窗共用，选项动态拉取自桥接脚本，拉不到用内置列表兜底，无手动输入
- **未绑定自动补绑**：未绑定容器启动时读当前 CR-OUT 状态，自动绑为当前地区标识并走闸门
- **弹窗独立窗口**呈现，不劫持 SpringBoard 呈现链（旧版曾与系统分享菜单冲突）；日志异步写、1MB 截断；闸门看门狗防锁死
- **日志**：`/var/jb/var/mobile/Library/CraneRule/craneroute.log`，记录加载、守卫、点击、桥接、放行/阻止
- 绑定文件存 `/var/jb/var/mobile/Library/CraneRule/`，0600，文件名是 app+容器 ID 的哈希

## 构建

见 [docs/BUILD.md](docs/BUILD.md)。要点：真 arm64e（带 PAC、Apple ld64 链接，lld 链不了 arm64e 的 auth 重定位）、逐切片签名、filter plist 权限 644（640 会让 ElleKit 读不到而静默不注入）、目录 755。

## 限制

- Loon iOS 按域名分流不按 App 分流：CR 组靠规则域名命中，覆盖不全的流量走 CR-OUT 兜底，所以按规则绑定同时切 CR-OUT
- CR-OUT 是全局单选；容器不能同时运行，所以不冲突，但多个 App 同时在线时以最后启动的容器为准（按规则组可部分隔离）
- 已建立的旧连接不重新路由；容器切换需重开 App，实际影响小
- 只适配 Crane 1.3.18-2 + iOS 16 rootless（ElleKit）；Crane 升级需重新定位调用点
- 依赖 Loon MITM 开启且信任其 CA

## 安全边界

- 桥接域名是假域名，请求不出手机；标识只是约定标签，不是凭据
- 本仓库不含任何订阅链接、节点凭据、令牌、完整 Loon 配置；部署时只加增量片段
- 改 Loon 配置前先备份；禁用/删除插件或规则前先分析影响

## 0.6.3 变更

- 地区字母动态组员发现：桥接每次切换用 `$config.getSubPolicies` 读各 CR 组真实成员，按地区关键词匹配。把组员「日本策略」换成「日本故障转移」后，绑定 `a`/`ai-a` 自动切到新组员，各组可不一致，无需改脚本。
- 组里没有对应地区组员时桥接明确报错（组名+地区+现有组员），插件弹窗说明并 fail-closed，不再无声阻止启动。
- 插件解析桥接错误回执并显示在弹窗里；弹窗可替换旧弹窗，不再被残留弹窗吞掉。
- 装包前先覆盖 Loon 脚本目录的 CR-Bridge.js 并重载 Loon 配置。

## 0.6.4 变更

- 滚轮选项按组真实成员：`?list=1` 读全部 CR 组真实成员，`codes[].members` 是该组实际组员（如 CR-AI-meta-ai 的「日本故障转移」「美国故障转移」），`regions` 是 CR-OUT 实际组员；插件每次打开设置/滚轮都重新拉取（带防缓存参数），不复用旧缓存。0.6.3 只按 CR-OUT 成员生成地区名，某组单独换组员时滚轮看不到。
- 绑定兼容：旧 `a`–`h` / `<代号>-<字母>` 不变；同地区多组员用 `<代号>-<字母><序号>`（如 `ai-b2`），自定义组员用 `<代号>-x<位置>`，选中后桥接精确切到该组员，CR-OUT 连带切对应地区字母。
- 新增设置开关「连带切换 CR-OUT」（容器详情页，默认开，保持旧行为）：开时按规则绑定同时切对应 CR 组 + CR-OUT；关时只切对应 CR 组。纯地区绑定、配置档、未绑定恢复默认表、退出回退不受影响，fail-closed 不变。插件以 `&outlink=0/1` 传给桥接。
- 各规则组默认状态与退出回退的选项同样按真实组员/CR-OUT 成员动态显示。
- 装包前先覆盖 Loon 脚本目录的 CR-Bridge.js 并重载 Loon 配置，再装 0.6.4 deb。
