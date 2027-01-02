# Releases

- `CraneRoute-0.6.0-rootless.deb` — rootless (iOS 16, ElleKit), SHA256 7e3ed563690972823dea3e76b7e3108b23899eb1054b00dbceb6636b699d10bb
- `CraneRoute-0.6.0-roothide.deb` — RootHide 版，SHA256 c8f8d61ab29b1bbc89a53f94f8aa488f7de9cd66f63303cfd8f95ce3cbe9474a，未经 RootHide 真机验证，见 docs/ROOTHIDE.md

0.6.0 去掉 Crane 本体版本锁定，原理与边界见 docs/VERSION-AGNOSTIC.md。
装 deb 前先更新 Loon 脚本目录里的 CR-Bridge.js（未绑定自动补绑依赖 ?current=1）。

- `CraneRoute-0.6.4-rootless.deb` — rootless, SHA256 f6b7ff33c3679562c13c9fb4854a4837ca1e48f04e27e57565ebbcfd9d9859ab
- `CraneRoute-0.6.4-roothide.deb` — RootHide 版，SHA256 881d15f446c67e0d6b971bbd283aff09861d8e11fbf429db9028e686598019ef，未经 RootHide 真机验证

0.6.4：滚轮选项按各 CR 组真实成员动态生成（每次打开重新拉取）；新增「连带切换 CR-OUT」开关（默认开）。装包前先覆盖 Loon 脚本目录 CR-Bridge.js 并重载配置。
