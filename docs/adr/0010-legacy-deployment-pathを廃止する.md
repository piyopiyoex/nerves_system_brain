# 0010 Nerves の標準手順でアプリを配布する

## 状態

採用。旧 0005・0006、ビルド手順を扱った旧 0013・0015 の経緯をここに集約した。

## 背景と理由

当初は PW-SH6 で起動実績のある構成を保つため、`nerves_system_br` を単独で使い、アプリの配布も独自に行った。別のアプリから System を再利用するときに、SD 作成やリリースの処理を二重に保守する必要があった。起動資産とストレージ構成を System に残すことでアプリの配布手順を共通化できた。

## 決定

- アプリは `nerves_system_brain` を System 依存として使い、`mix firmware` で firmware を生成する。初回は [SD 作成](0007-blank-sd-provisioningとa-b-updateを分離する.md)、既存端末は [A/B 更新](0011-mix-uploadにはa-b-rootfsとuenv-selectorを使う.md)に従う。`mix burn` は永続領域も作り直すため、通常の更新には使わない。
- System を変更するときは `just local-build` から、固定した `nerves_system_br` と作業ツリーを使う。別 checkout の成果物が混ざると再現条件を特定しにくいため、共有出力を廃止し、出力を checkout 内の `o/brain` に限定した。初回は再ビルドが必要になる。
- Nerves 2 の `NERVES_SYSTEM` と `NERVES_TOOLCHAIN` からローカル成果物を参照する。詳細は[ローカル System 開発](../local-build.md)を参照。

## 再評価条件

独立した ARMv5 toolchain と、起動資産を含む System artifact から ext4 firmware を再現できれば、ローカルの adapter を廃止できるか検討する。[新規 SD の起動調査](../worklog/20261220-nerves-artifact-build.md)では、出力の共有が起動失敗の原因とは確認されていない。
