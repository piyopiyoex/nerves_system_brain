# 0015: System build の出力を checkout 内に限定する

## 状態

採用（実ビルド検証待ち）

## 背景

Issue #64 の新規 SD 起動失敗の調査では、共有 Buildroot output の再利用が検証条件を曖昧にする。
原因と断定はできない。ARMv5 toolchain は現在 Buildroot の host output に依存している。

## 決定

ADR 0013 の共有出力先の判断を置き換え、`o/brain` に固定する。Just、System adapter、toolchain adapter、CI で同じ場所を使用する。
外部の共有 output は削除しない。Nerves 2 と boot/storage 設定は維持する。

## 理由

checkout 間の成果物の混在を避け、独立した clean build を可能にする。

## 影響

初回は checkout 内で再ビルドが必要。既存の artifact adapter は暫定的に維持する。

## 再評価条件

独立した ARMv5 toolchain artifact と ext4 firmware adapter の標準 Nerves artifact 経路を確認できた時点で、独自 artifact assembly の廃止を検討する。
