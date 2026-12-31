# CraneRoute 去 Crane 版本绑定：原理、适配程度与边界

> 适用版本：CraneRoute 0.6.0 起。本文只讨论与 Crane 本体的耦合方式；
> 线路绑定、桥接协议、闸门语义（切换确认后才启动、失败不启动）不变。

## 结论先行

**不能做到数学意义上的“全版本适配”，能做到的是：不再把任何单一 Crane
版本的二进制细节当作前提；每个入口用该版本自己暴露的官方 API 或行为
特征来识别，识别不了就单独降级该入口，绝不崩 SpringBoard、绝不误伤
系统菜单。** 原因是 CraneRoute 的核心动作——“在容器启动前拦下这次
启动、切换线路、确认后放行”——在 libCrane 官方 API 里没有对应物：
官方 API 只能查询/设置活动容器、观察设置变化（事后通知），不能否决
一次启动。所以“启动前闸门”本质上必须挂在 Crane 私有的菜单/选择器
构建路径上，这部分只能特征匹配 + 降级；其余入口可以做到与 Crane
版本无关。

`control` 因此改为 `Depends: com.opa334.crane`（无版本）：

- 精确锁定 `(= 1.3.18-2)` 把“已验证版本”误写成了“唯一可运行版本”，
  Crane 一更新包管理器就拒绝安装，而代码其实可以自适应；
- 写 `(>= 1.3.0)` 同样没有证据支撑——没有逐版本验证过下限，写一个
  猜的下限只是把锁定换个方向；
- 无版本 + 运行时逐功能自检才是与实现一致的声明：装得上，哪个入口
  识别不了就降级哪个，并在日志里写明。

## 0.5.0 的版本特定点盘点

| # | 版本特定点 | 位置 | 0.6.0 处理 |
|---|---|---|---|
| 1 | CraneSB / libcrane / CranePrefs 三个镜像的 arm64+arm64e UUID 精确匹配，不符则全部 hook 不绑定 | Menu.m / Prefs.m 绑定守卫 | UUID 不再作门禁。CraneSB 已知 UUID 只用于启用 exact 快速路径（见下）；libcrane/CranePrefs UUID 守卫删除，改类名+镜像路径+签名校验 |
| 2 | caller PC 偏移（菜单上下文、UIAction、badge、启动选择器、新增容器加字段/创建动作） | Menu.m | 特征路径改为“caller PC 落在 CraneSB 镜像地址范围内”（dyld 段表算范围，无偏移）；exact 偏移保留为已知 UUID 时的快速路径 |
| 3 | block invoke 偏移（选择器 handler、创建 handler） | Menu.m | 同上：invoke 落在 CraneSB 镜像内 + 捕获语义校验；exact 偏移保留为快速路径 |
| 4 | block 捕获布局（选择器 +0x20 容器 ID / +0x30 应用 ID；创建 +0x20 弹窗 / +0x28 条目） | Menu.m | 特征路径按 block descriptor 的 size  bounded 扫描全部捕获，逐个校验“是已注册 ObjC 类的实例”后再看语义；exact 布局保留为快速路径 |
| 5 | 动态类名 `CRBadgeAction`、`CRNewContainerAlert`、`CRPContainerConfigurationListController` | Menu.m / Prefs.m | 保留动态查找（类名是行为特征的一部分），但每个都有降级：badge 类消失只降级长按菜单 badge 行；设置页类改名时按镜像扫描唯一候选兜底；`CRNewContainerAlert` 仅在它确实是 `UIAlertController` 子类时才作判据 |
| 6 | 方法 type encoding 精确字符串（含帧偏移，如 `@64@0:8@16...`） | Menu.m / Prefs.m | 改为只校验返回/参数**类型**（`method_copyArgumentType` 不带偏移），帧偏移随 iOS/架构变化不再误杀 |
| 7 | 设置字典结构 `Containers[].identifier` | Menu.m | 保留但容错（数组元素可为字典或字符串）；成员校验优先走官方 `containerIdentifiersOfApplicationWithIdentifier:`，字典只作兜底 |
| 8 | 条目对象 `applicationID` 私有 getter | Menu.m 创建路径 | 保留为特征之一，但必须与“捕获里有带线路选择字段的弹窗”同时成立才包装；单独出现不动作 |
| 9 | dyld add-image 按 UUID 触发绑定 | Menu.m / Prefs.m | 改为任意镜像加载后尝试绑定（绑定幂等、逐功能），另加 2s/10s 延迟重试覆盖 sharedManager 未就绪 |

## 每入口的适配程度

### 1. 长按菜单 badge 行 —— 版本无关（语义级）

`CRBadgeAction` 是 Crane 自己的类，它的工厂方法本身就是信号，不需要
caller PC。包装条件：`(associatedApplicationIdentifier, identifier)`
经官方 API 验证确实是该应用的一个容器（DEFAULT 在官方列表只有非默认
容器时按“应用受 Crane 支持”判定）。Crane 若改类名或改参数语义，
成员校验会失败 → 该行不包装、不改标题，原生菜单照常工作。

### 2. 长按菜单普通行（UIAction）—— 特征匹配

`UIAction` 工厂是系统全局的，必须区分 Crane 的调用。判据叠加：
caller 在 CraneSB 镜像内 **且** identifier 是 1 秒内
`applicationSettingsForApplicationWithIdentifier:`（官方 API）给出的
该应用容器集合成员。系统菜单两条都不满足。残余风险：未来 Crane 若
不用 UIAction 构建菜单、或 identifier 不再是容器 ID，此入口降级为
不包装（badge 行与补切兜底仍在）。

### 3. handler 闸门本身 —— 版本无关

闸门只依赖 `(app, containerID)` 和桥接协议，与 Crane 版本无关；
版本耦合只在“如何拿到这次点击的 app/cid 并包住 handler”，即入口
1/2/4。

### 4. ask-on-launch 启动选择器 —— 特征匹配（最脆弱）

官方 API 没有“启动前询问”的挂钩点。判据：`UIAlertAction` 工厂的
caller 或 handler block invoke 在 CraneSB 镜像内，**且** block 捕获
中存在一对经官方 API 验证属于同一应用的 `(containerID, applicationID)`
字符串。Crane 其它弹窗（删除确认、密码等）捕获里没有这种成对关系，
不会被误包。残余风险：未来 Crane 若把选择器换成 SwiftUI/自定义视图、
或 handler 不再捕获这两个字符串，此入口降级；此时容器仍会启动，
由补切兜底事后切线（见下），但失去 fail-closed 保证——这是原理性
边界，不是实现疏漏。

### 5. 新增容器弹窗线路选择 —— 特征匹配

加字段判据：caller 在 CraneSB 内、弹窗已有恰好一个文本框、该框为空
且非 secure（名称框；重命名框有预填、密码框是 secure），
`CRNewContainerAlert` 若为弹窗子类则还须是其实例。创建动作判据：
捕获中有带线路字段的弹窗 + 带 `applicationID` 的条目。绑定写入挂在
官方 `createNewContainerWithName:forApplicationWithIdentifier:` 的
返回值上（版本无关）。最坏情况是给某个 Crane 文本弹窗多加一个选择
框（外观问题），或选择框没加上（退回设置页手动绑定）；不会误写绑定，
因为写入要求 pending 状态与官方创建返回值同时成立。

### 6. 设置页容器详情行 —— 基本版本无关

`PSSpecifier` 是公开 Preferences 框架；Crane 侧只依赖容器详情页
控制器暴露 `applicationIdentifier` / `containerIdentifier` /
`reloadSpecifier:animated:` 且自有 `specifiers`。已知类名优先；
类改名时扫描 CranePrefs 镜像内的类，唯一候选才绑定，多候选/零候选
降级为不加行。行本身只读写 CraneRoute 自己的绑定文件，不碰 Crane
数据。

### 7. 补切兜底（0.6.0 新增）—— 版本无关，但只是事后补救

官方 `setActiveContainerIdentifier:...`（含生物识别变体）hook +
`CraneManagerObserver` 的 `didChangeSettingsForApplicationWithIdentifier:`
通知：任何未被闸门包住的激活路径（Activator、快捷方式、未来 Crane
新 UI、特征匹配漏检）都会在激活后把 CR-OUT 补切到该容器绑定线路。
约束与边界：

- **不能否决启动**：应用可能已经在旧线路上发出了请求，补切只修正
  之后的流量。它是安全网，不是闸门替代品；
未绑定容器跟随每个 CR 规则组自己的默认状态（默认表在插件设置里逐组设置，桥接维护），不按 CR-OUT 当前选中统一绑定。
  变成改设置的副作用）；
- 与最近一次闸门确认的线路相同且在 120 秒内则跳过，避免重复切换；
  闸门成功会清掉排队的补切（闸门是最新用户意图）；
- 绑定后 15 秒宽限期内只记录不切换，防止 SpringBoard 启动时重放的
  激活状态劫持 CR-OUT；期间真实启动仍由闸门覆盖；
- 在 Crane 设置里手动切换活动容器也会触发补切——这是有意行为
  （下次启动前线路已对齐），但若另一应用正在运行，它的后续流量会
  跟着变，这与从菜单启动该容器时的效果一致；
- `didChangeSettings...` 是否在 setActive 时触发未经真机验证，
  两条路径都接了，靠去重防双切。

## 降级策略（统一原则）

1. **逐功能绑定**：settings 上下文、menu-badge、menu-action、
   picker/create 弹窗、新增容器字段、create 绑定、补切安全网，
   七个功能各自绑定/降级，日志逐条写 `feature X 已绑定/降级：原因`。
   前提缺失（类/镜像未加载）是“稍后重试”，签名不符是“永久降级”，
   两者日志可区分。
2. **识别不了就不动**：所有 hook 在判据不成立时原样调用原实现；
   标题不改、handler 不包、字段不加。系统菜单/弹窗的 caller 不在
   CraneSB 内，永远不进入特征路径。
3. **捕获扫描的安全边界**：扫描范围由 block descriptor 的 size 限定
   （40–8192 字节）；候选字先过“像堆指针 + 类已注册”检查才当对象
   用，标量/浮点/C 指针被过滤。理论残余风险：捕获中恰好有一个指向
   已映射内存、首字恰好是已注册类指针的非对象值——之后还要通过
   字符串语义 + 官方成员校验才会动作，误包概率可忽略；读取本身
   不写内存。exact 快速路径在已知版本上优先，扫描只在 exact 不
   成立时运行。
4. **不崩**：hook 主体全部 `@try` 包裹；绑定在主线程、幂等；
   原 IMP 若已是自己的函数则拒绝重复绑定（防自递归）。

## 仍未验证（需真机）

- 0.6.0 在当前 Crane 1.3.18-2 上 exact 快速路径与 0.5.0 行为一致
  （日志应出现 `mode=exact+feature` 及七个 `feature ... 已绑定`）；
- 人为制造特征路径的方法：无。特征路径只能在 Crane 更新后由日志
  `mode=feature` + 各入口实际表现验证；在那之前它属于“已实现、
  未实测”，不应宣称已适配未来版本；
- observer 在 setActive 时是否触发、补切宽限期与去重窗口是否合适；
- 只有 DEFAULT 容器的应用在特征路径下 badge 行包装（官方支持判定）。

## 一句话边界

官方 API 能覆盖的（查容器、查/设活动容器、创建容器、观察变化）已
全部改走官方 API，与版本无关；官方 API 覆盖不了的（启动前拦截、
菜单/选择器构建）只能靠行为特征识别，Crane 大改 UI 时对应入口会
降级为“不拦截 + 事后补切”，而不是崩溃或误伤——这就是“全版本
适配”能诚实承诺的上限。
