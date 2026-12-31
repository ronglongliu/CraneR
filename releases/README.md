# Releases

- `CraneRoute-0.6.0-rootless.deb` — rootless (iOS 16, ElleKit), SHA256 7e3ed563690972823dea3e76b7e3108b23899eb1054b00dbceb6636b699d10bb
- `CraneRoute-0.6.0-roothide.deb` — RootHide 版，SHA256 c8f8d61ab29b1bbc89a53f94f8aa488f7de9cd66f63303cfd8f95ce3cbe9474a，未经 RootHide 真机验证，见 docs/ROOTHIDE.md

0.6.0 去掉 Crane 本体版本锁定，原理与边界见 docs/VERSION-AGNOSTIC.md。
装 deb 前先更新 Loon 脚本目录里的 CR-Bridge.js（0.6.1 未绑定跟随各组默认与退出回退依赖 defaults 接口）。

## 0.6.1

- CraneRoute-0.6.1-rootless.deb / CraneRoute-0.6.1-roothide.deb：退出回退设置项、各组默认表逐组设置、未绑定跟随各组默认。装前先更新 CR-Bridge.js。
