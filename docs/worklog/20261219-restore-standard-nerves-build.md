# 2026-12-19 System build の分離

## 目的

Issue #64 の調査に向け、共有 Buildroot output を使わないビルド経路にする。

## 確認済みの実機情報（既存 SD）

- PW-SH6、Linux `6.1.70-ga9f534c7f53e`、OTP 29 / ERTS 17.0.5、Elixir 1.20.2。
- A/B とも validated、active A、rootfs ext4 ro、p4 ext4 rw、state ready。
- firmware UUID `950fb7e5-914c-52bb-cd5b-e305529f0e9e`。VCS identifier は空。
- partition start / size (512 byte sectors): p1 2048 / 131072、p2 133120 / 524288、p3 657408 / 524288、p4 1181696 / 30025728。

## 変更

Just、System adapter、toolchain adapter、CI の出力先を `o/brain` に固定した。
独立 toolchain artifact が未確認のため、既存 adapter は維持する。標準 artifact lifecycle への完全移行は未完了。
boot asset、fwup、partition、依存バージョンは変更しない。

## 検証予定

既存の正常 SD は変更しない。予備 SD 1 は旧 main の control、予備 SD 2 は変更後の実験に使う。
clean build、firmware 生成、書き込み前後の検証、実機起動を順に行う。
現時点で Mix / Buildroot / 実機の検証は未実施。
