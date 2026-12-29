# アーキテクチャ決定記録

番号は既存の参照を保つため欠番を詰めない。旧 0005・0006 と、番号が重複していた Just・出力先の判断は 0010 に統合した。

| 番号 | 問い | 現在の判断 |
|---|---|---|
| [0001](0001-brain-hackersの起動基盤を流用する.md) | Nerves より下の起動基盤をどうするか | brain-hackers の実績ある U-Boot / kernel / DT を流用する |
| [0002](0002-bootlin-armv5ツールチェーンを採用する.md) | ARMv5 用ソフトウェアを何でビルドするか | Bootlin ARMv5 glibc toolchain を使う |
| [0003](0003-rootfsにext4を採用する.md) | rootfs をどう構成するか | ext4 を採用。旧 read-write 判断は置換済み |
| [0004](0004-usb-ncmを開発用通信経路とする.md) | 開発時にどう通信するか | USB-NCM を標準の開発経路とする |
| [0007](0007-blank-sd-provisioningとa-b-updateを分離する.md) | blank SD provisioning と安全な更新をどう進めるか | fixed boot bundle で初回作成を完結し、A/B update は別設計にする |
| [0008](0008-networkingをvintagenetへ移行する.md) | network interface を誰が管理するか | hardware setup は System、IP/DHCP/WiFi は VintageNet / NervesPack が管理する |
| [0009](0009-host側のusbモード切り替えにfwup-taskを使う.md) | Linux PC から USB モードをどう選ぶか | `fwup` task を `mix burn --task` から適用する |
| [0010](0010-legacy-deployment-pathを廃止する.md) | System とアプリをどう構築するか | System は checkout ごとにビルドし、アプリは Nerves 標準手順で配布する |
| [0011](0011-mix-uploadにはa-b-rootfsとuenv-selectorを使う.md) | `mix upload` をどう安全に実現するか | p2/p3 A/B rootfs、p4 persistent data、p1 `uEnv.txt` selector を使う |
| [0012](0012-one-shot-boot-stateでautomatic-rollbackを行う.md) | 更新後の起動失敗からどう戻すか | one-shot boot state と Nerves Runtime StartupGuard で旧 slot へ戻す |
| [0013](0013-feature-port-boundaries.md) | 実験成果をどう統合するか | System と example の責務を分け、段階的に検証する |
| [0014](0014-rootfsを読み取り専用にしてp4初期化を保護する.md) | rootfs と p4 の電源断リスクをどう抑えるか | rootfs を `ro` にし、明示的 provisioning state がある場合だけ p4 を format する |
| [0015](0015-shallow-standby.md) | 蓋と表示をどう連動させるか | Kiosk で減光・消灯・復帰を管理し、STR と分ける |
| [0016](0016-charge-controlは明示opt-inにする.md) | 充電制御をいつ有効にするか | 通常 build は読み取り専用とし、PMU 書き込みは明示 opt-in にする |
| [0017](0017-strは明示opt-inと専用boot-assetsを要求する.md) | STR の kernel と電源条件をどう守るか | pinned kernel module、実機 flag、電池駆動確認を要求する |

## 記録の方針

新しい判断には未使用の連番を付け、状態、背景、決定、理由、影響、再評価条件を書く。判断を変更するときは新しい ADR で置き換える範囲を明記する。操作手順は[ガイド](../README.md)、検証条件と結果は[作業記録](../worklog/README.md)に残す。
