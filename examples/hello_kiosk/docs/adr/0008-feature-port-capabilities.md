# 0008: 実験機能は利用可能なハードウェアに応じて提示する

## 状態

採用（移植後の実機確認は未完了）

## 背景

元の実験では PWM 調光、BU26154、RTC、充電の調査が進んだが、現行 community firmware の kernel/DTB は同じではない。

## 決定

Kiosk の機能追加と hardware の有効化を分離する。調光と RTC 書き込みは明示的に有効化する。
既定の時計編集は Linux 時刻を変更し、充電は 5V 給電と電池残量を表示する。
Wi-Fi は VintageNet、USB mode は System helper、描画は LovyanGFX を利用する。音声素材の欠損は正常な構成として扱う。

## 理由

既存の [バックライト ADR](0003-バックライト制御線_調査結論.md) と [音声 ADR](0006-USBオーディオを採用する.md) を、未検証のコード追加だけで置き換えないため。

## 影響

実験元と全機能が同等になるまでには System の変更と実機検証が必要。詳細は [System ADR 0013](../../../../docs/adr/0013-feature-port-boundaries.md)。

## 再評価条件

新 kernel/DTB で個別 hardware が動作し、既存機能に回帰がないことを実機確認したとき。
