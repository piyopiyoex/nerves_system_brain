# 0015: physical provisioning の fwup を root 管理領域に固定する

## 状態

採用

## 背景

`just provision-sd` は `sudo` で実行される。開発者の PATH にだけ存在する mise または Nerves Buildroot の `fwup` は、sudo の secure_path から見えない。また、ユーザーの PATH を root に引き継ぐ方法は、root 権限で実行するバイナリの選択を暗黙に広げる。

## 決定

物理 provisioning は `/usr/local/libexec/nerves-system-brain/fwup` のみを使用する。導入時に開発者が信頼する fwup 1.16.0 を明示し、root 所有・group/world non-writable のファイルとしてコピーする。特権スクリプトは所有者、権限、実行可能性、version を書き込み前に検証する。

通常ユーザーの PATH や `sudo -E` は使用しない。オフライン image 生成・検証は従来どおりユーザー環境の fwup を利用できる。

## 理由

物理書き込み時の fwup を明示的かつ安定した場所に固定し、root がユーザー書き込み可能な実行ファイルを直接起動することを避ける。現行の実機実験では、既に検証した 1.16.0 を維持して version 差を新たな変数にしない。

## 影響

初回のみ `just install-provisioning-fwup /path/to/fwup` を実行する。物理 provisioning report に fwup version と固定パスを記録する。1.16.0 以外への更新は ADR と実機検証を伴う。

## 再評価条件

fwup の更新、専用 system package の導入、または特権処理を別の小さな helper に分離するときに再評価する。
