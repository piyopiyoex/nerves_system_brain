defmodule HelloKioskBrain.Kiosk do
  @moduledoc """
  PW-SH6 KIOSK デモ(LovyanGFX NIF 描画版)。

  画面(下部バーのタップ、または物理キー。上段のキーが左から順にバーのボタンに対応する:
  ホーム=1 / タッチ・キー=15 / デモ=104 / BLEセンサ=109 / 音声デモ=110 / 設定=111):
    ホーム : タイトル、稼働秒数、IP、電池、サブシステム状態
    タッチ : タップで点を描画、最終座標表示
    キー   : 最終キーコード表示
    デモ   : LovyanGFX MovingIcons(NIF 背景スレッド)。タッチ/キーでホームへ

  各画面は `HelloKioskBrain.Draw` でコマンド列を組み立て、`Native.render/1` で
  1 フレームとして描画する(NIF 内でオフスクリーン描画 → fb0 へ一括転送)。
  日本語は efont/IPA ゴシック(jp8〜jp40)。
  """
  use GenServer

  alias HelloKioskBrain.NetMode
  require Logger

  alias HelloKioskBrain.{
    Audio,
    CalendarDemo,
    WordDemo,
    HandwriteDemo,
    AgendaScreen,
    MemoDemo,
    CameraMonitor,
    Charger,
    ChargerPolicy,
    Draw,
    FlightDemo,
    Input,
    LetterSpeaker,
    Mixer,
    Native,
    PapapaDemo,
    PowerButton,
    Pswitch,
    Recorder,
    SelfUpdate,
    TimeSignal,
    TimeSpeaker,
    MidiDemo,
    UsbMode,
    VideoDemo
  }

  @tick_ms 1_000
  @w 854
  @h 480
  # ヘッダ左端の機種名(DTB から自動認識、§model_name/0)の右に置く画面タイトルの開始 x
  @title_x 110
  # DTB の model 文字列("SHARP Brain PW-SH6")が読めないときの表示
  @model_fallback "Brain"
  @tab_h 40
  # 下部バーの全セル。カメラもタッチで開ける。
  #   {label, kind, target, keycode}
  #   kind: :tab(画面切替・選択ハイライトあり) / :spare(未割当のプレースホルダ) /
  #         :power(電源OFF 確認へ)
  #   keycode: 物理キー(evdev コード)。そのキーでこのセルをタップしたのと同じ動作。
  #            nil は割当なし。
  @bar [
    {"ホーム", :tab, :home, 1},
    # タッチとキーを 1 つにまとめた画面。空いた 1 枠は「設定」(時計などの設定)。
    # 物理キーは上段の 6 キー(1/15/104/109/110/111)が左から順にバーの 6 ボタンに対応する(電源は PSWITCH)。
    {"タッチ/キー", :tab, :touch, 15},
    {"デモ", :tab, :demo_menu, 104},
    {"BLEセンサ", :tab, :spare1, 109},
    {"音声デモ", :tab, :spare2, 110},
    {"設定", :tab, :settings, 111},
    {"カメラ", :tab, :camera, nil},
    {"電源を切る", :power, :confirm_off, nil}
  ]
  @bar_cells length(@bar)
  # 「デモ」(index 2)と「BLEセンサ」(index 3)の間にこの幅の隙間(境界)を空ける。
  # ボタン幅は全セル均等(@cell_w)のまま、BLEセンサ以降を右へずらす。
  @bar_gap 10
  @gap_index 3
  @cell_w div(@w - @bar_gap, @bar_cells)

  # 確認画面のボタン(x, y, w, h)
  @confirm_yes {220, 300, 180, 64}
  @confirm_no {460, 300, 180, 64}
  # 電源メニュー(「電源を切る」): 切る / 再起動 / キャンセル。再起動はもう 1 段の確認(@confirm_yes/@confirm_no)
  @off_yes {120, 300, 180, 64}
  @off_reboot {337, 300, 180, 64}
  @off_no {554, 300, 180, 64}
  # ホーム「USB」行のボタン領域(システム情報 8 行目、値の部分)と、USB ダイアログの部品
  @usb_row_btn {196, 384, 300, 36}
  @usb_opt_host {80, 150, 330, 110}
  @usb_opt_ncm {444, 150, 330, 110}
  @usb_go {220, 330, 180, 64}
  @usb_cancel {460, 330, 180, 64}
  # ホーム「オーディオ」状態行のボタン領域と、音量ダイアログの部品(各行: [−] ゲージ [+])
  @vol_row_btn {510, 258, 344, 36}
  # ホームの電源状態行から電池の履歴画面を開く
  @battery_row_btn {510, 360, 344, 36}
  @vol_minus {70, 150, 90, 70}
  @vol_plus {694, 150, 90, 70}
  @mic_minus {70, 270, 90, 70}
  @mic_plus {694, 270, 90, 70}
  @vol_close {327, 390, 200, 60}
  @aout_auto {40, 390, 250, 60}
  @aout_usb {564, 390, 250, 60}
  # ホーム「ディスプレイ」行のボタン(明るさ 5 段階ダイアログ)
  @bl_row_btn {510, 90, 344, 36}
  # 設定画面とタッチ校正の操作領域
  alias HelloKioskBrain.{TouchCal, DeviceReport, SettingsRows}
  @set_visible SettingsRows.visible()
  @set_up {806, 88, 44, 116}
  @set_down {806, 298, 44, 116}
  # タッチパネルの校正の画面の部品(入口の 3 つのボタン、確認の「これで決定」「元に戻す」、確認の秒数)
  @tcal_start {90, 330, 210, 64}
  @tcal_reset {322, 330, 210, 64}
  @tcal_close {554, 330, 210, 64}
  @tcal_ok {227, 250, 400, 90}
  @tcal_undo {327, 370, 200, 56}
  @tcal_secs 10
  @clk_fields [:year, :month, :day, :hour, :minute]
  @clk_cx [120, 270, 410, 570, 710]
  @clk_up_y 130
  @clk_dn_y 290
  @clk_btn_w 100
  @clk_btn_h 64
  @clk_apply {220, 392, 180, 60}
  @clk_cancel {460, 392, 180, 60}
  # 設定画面の「Wi-Fi」行(ボタン)と、Wi-Fi ダイアログの部品(2 つの入力欄 + 画面キーボード 5 行 + ボタン 3 つ)
  # 自動 standby は既存どおり120秒。減光はそれより前の 0 / 30 / 60 秒から選ぶ。
  @dim_steps [0, 30, 60]
  @dim_btn_w 150
  @dim_btn_gap 30
  @dim_btn_y 130
  @dim_btn_h 72
  @stb_lid_toggle {177, 132, 540, 60}
  @stb_touch_toggle {177, 218, 540, 60}
  @update_action_btn {332, 364, 190, 52}
  @update_rollback_btn {584, 364, 220, 52}
  @chg_steps [50, 80, 120, 150, 200]
  @chg_btn_w 130
  @chg_btn_gap 20
  @chg_btn_y 110
  @chg_btn_h 80
  @chg_toggle {277, 300, 300, 60}
  @wf_ssid_box {17, 36, 820, 46}
  @wf_pw_box {17, 88, 820, 46}
  @wf_kb_x 17
  @wf_kb_y 142
  @wf_pitch_x 82
  @wf_pitch_y 54
  @wf_key_h 50
  @wf_show {17, 418, 195, 52}
  @wf_save {222, 418, 195, 52}
  @wf_del {427, 418, 195, 52}
  @wf_cancel {632, 418, 205, 52}
  # Wi-Fi 接続先の一覧画面: 行は縦に並べてタップで編集、下に「追加」「閉じる」
  @wl_y0 52
  @wl_pitch 54
  @wl_row_h 48
  @wl_add {17, 418, 240, 52}
  @wl_close {597, 418, 240, 52}
  @wf_ssid_max 32
  @wf_pw_max 63
  @camera_url_max 512
  # 出力先の切替ボタン(本体コーデックのみ表示): スピーカー / ヘッドフォン
  @route_spk {24, 30, 190, 48}
  @route_hp {640, 30, 190, 48}

  # 配色(RGB888)
  @bg 0x081020
  @panel 0x142038
  @fg 0xEBEBF5
  @dim 0x788CAA
  @accent 0xFFA500
  @ok 0x50DC78
  @warn 0xFF5A5A
  @tab_off 0x283854

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc false
  def endurance_show_battery do
    case Process.whereis(__MODULE__) do
      nil ->
        {:error, :kiosk_unavailable}

      pid ->
        try do
          GenServer.call(pid, :endurance_show_battery, 5_000)
        catch
          :exit, _ -> {:error, :kiosk_unavailable}
        end
    end
  end

  @doc false
  def endurance_sleep(owner, ref, wake_after_s)
      when is_pid(owner) and is_reference(ref) and is_integer(wake_after_s) and wake_after_s > 0 do
    case Process.whereis(__MODULE__) do
      nil ->
        send(owner, {:endurance_str_result, ref, {:error, :kiosk_unavailable}})
        {:error, :kiosk_unavailable}

      pid ->
        monitor = Process.monitor(pid)
        GenServer.cast(pid, {:endurance_sleep, owner, ref, wake_after_s})
        {:ok, monitor}
    end
  end

  @impl true
  def init(_opts) do
    unbind_fbcon()

    case Native.init_display() do
      :ok -> init_screen()
      # restart_kiosk() では同じ VM の描画環境を再利用する。
      {:error, :already_initialized} -> init_screen()
      error -> {:stop, {:display_init, error}}
    end
  end

  defp init_screen do
    HelloKioskBrain.QrReader.subscribe(self())
    SelfUpdate.subscribe(self())

    # 初期センサー同期までは消灯し、保存済み輝度は変更しない。
    standby_enabled = HelloKioskBrain.Backlight.configured?()
    initial_backlight = HelloKioskBrain.Backlight.off()

    devmem = resolve_devmem()
    # 起動前の押下ラッチを掃除(いきなり確認画面が出るのを防ぐ)
    Pswitch.clear(devmem)

    st = %{
      unit_name: DeviceReport.custom_name() || DeviceReport.cpu_serial(),
      set_top: 0,
      tcal: nil,
      ser: nil,
      standby:
        HelloKioskBrain.Standby.new(
          System.monotonic_time(:millisecond),
          Application.get_env(:hello_kiosk_brain, :standby, [])
          |> Keyword.put(:dim_ms, dim_secs() * 1000)
          |> Keyword.put(:lid_standby, stb_lid?())
        ),
      standby_enabled: standby_enabled,
      display_recovery: HelloKioskBrain.DisplayRecovery.new(initial_backlight, :standby),
      startup_display_pending: standby_enabled,
      startup_input_ready: false,
      pswitch_ready: false,
      posture_changed_at: nil,
      str_resumed_ms: nil,
      endurance_request: nil,
      input_monitor: nil,
      swallow_touch: false,
      screen: :home,
      ticks: 0,
      last_touch: nil,
      checks: MapSet.new(),
      responses: false,
      last_key: nil,
      qr_connected: false,
      qr_history: [],
      devmem: devmem,
      # 音声デモ画面: A-Z 読み上げ ON/OFF と直近の発声内容(表示用)
      voice_az: false,
      voice_last: nil,
      rec_busy: false,
      rec_monitor: nil,
      demo_sel: HelloKioskBrain.DemoMenu.restore(Mixer.get_setting(:demo_sel, 0)),
      demo_hint: nil,
      demo_origin: false,
      # USB 役割ダイアログ: 選択中(:host | :ncm)と結果メッセージ
      usb_sel: :host,
      usb_msg: nil,
      # 時計ダイアログ: 編集中の JST 日時 %{year:, month:, day:, hour:, minute:} と、設定画面に出す結果メッセージ
      clock_edit: nil,
      set_msg: nil,
      # Wi-Fi ダイアログ: %{ssid:, pw:, field: :ssid | :pw, shift:, sym:, show:, err:}
      wf: nil,
      # パパパの二重唱デモ: %{tl:, t0:(音の開始時刻、ms)| nil, started:, sig:}
      papa: nil,
      # フライトデモ: %{sim: FlightDemo の状態}
      flight: nil,
      # 動画デモの再生 Port と素材情報
      video: nil,
      bat: HelloKioskBrain.BatteryScreen.default(),
      # 汎用ランナーのデモ: %{mod: モジュール, s: そのデモの状態}
      anim: nil
    }

    {:ok, st, {:continue, :first_render}}
  end

  # 起動チャイム: USB オーディオの enumerate(起動 ~4s)と Kiosk 起動が近接するため、
  # 少し待ってから鳴らし、アダプタ未認識なら @chime_retry_ms おきに最大 @chime_tries 回リトライ。
  @chime_delay_ms 2_000
  @chime_retry_ms 2_000

  # 毎秒の再描画でヘッダだけ描き直す画面と、本体まで全面再描画する間隔(秒)
  @header_only_screens [:home, :touch, :spare2, :settings, :demo_menu, :battery, :fw]
  # 毎秒の再描画をしない画面(入力中の画面を勝手に描き直さない / デモは自前で更新する)
  @no_tick_screens [
    :wifi_dialog,
    :camera_dialog,
    :serial_dialog,
    :tcal,
    :chg_dialog,
    :papapa,
    :credits,
    :calendar,
    :agenda,
    :word,
    :flight,
    :anim,
    :camera,
    :video
  ]
  alias HelloKioskBrain.DemoMenu
  @demo_cards DemoMenu.cards()
  @anim_mods %{
    spectrum: HelloKioskBrain.SpectrumDemo,
    handwrite: HandwriteDemo,
    talk: HelloKioskBrain.TalkDemo,
    world: HelloKioskBrain.WorldDemo,
    stars: HelloKioskBrain.StarDemo,
    memo: HelloKioskBrain.MemoDemo,
    midi: MidiDemo
  }
  # 「デモ」の選択画面の「クレジット」ボタン(歌声 CC BY 3.0 などの表示)
  @credit_btn {664, 388, 168, 40}
  @body_every 5
  @chime_tries 5

  @impl true
  def handle_continue(:first_render, st) do
    case paint(st) do
      {:error, reason} -> exit({:first_render, reason})
      _ -> :ok
    end

    GenServer.cast(HelloKioskBrain.KioskLauncher, {:first_frame, self()})
    HelloKioskBrain.RuntimeHistory.first_frame()
    send(self(), :tick)
    Process.send_after(self(), {:startup_chime, @chime_tries}, @chime_delay_ms)
    {:noreply, st}
  end

  @impl true
  def handle_info({:word_candidates, ref, result}, %{screen: :word} = st),
    do: word_result(st, WordDemo.converted(st.word, ref, result))

  def handle_info({:word_candidates, _, _}, st), do: {:noreply, st}

  def handle_info({:word_draft, ref}, %{screen: :word, word_ref: ref} = st) do
    w = WordDemo.checkpoint(st.word)
    if w == st.word, do: {:noreply, st}, else: repaint(%{st | word: w})
  end

  def handle_info({:word_save, ref}, %{screen: :word, word_ref: ref} = st) do
    word_result(st, WordDemo.save(st.word))
  end

  def handle_info({:word_save, _}, st), do: {:noreply, st}

  def handle_info({:agenda_loaded, ref, result}, %{screen: :agenda, agenda: %{ref: ref}} = st)
      when is_reference(ref) do
    repaint(%{st | agenda: AgendaScreen.loaded(st.agenda, result)})
  end

  def handle_info({:agenda_loaded, _, _}, st), do: {:noreply, st}

  def handle_info(
        {:calendar_ntp, ref, status},
        %{screen: :anim, anim: %{mod: HelloKioskBrain.WorldDemo} = a, ntp_request: ref} = st
      ) do
    {:noreply, %{st | anim: %{a | s: Map.put(a.s, :clock, status)}}}
  end

  def handle_info({:calendar_ntp, ref, status}, %{screen: :calendar, ntp_request: ref} = st) do
    next = Map.put(st, :calendar_ntp, status)
    if next != st, do: paint(next)
    {:noreply, next}
  end

  def handle_info(:tick, st) do
    st = ensure_input_subscription(st)
    st = %{st | ticks: st.ticks + 1}
    PowerButton.ensure_started()
    st = maybe_power_button(st)
    st = display_event(st, :tick)
    st = background_anim_tick(st)

    st =
      if match?(%{screen: :anim, anim: %{mod: HelloKioskBrain.WorldDemo}}, st) and
           rem(st.ticks, 30) == 0, do: check_calendar_clock(st), else: st

    st =
      if st.screen == :calendar and st.standby.mode != :standby do
        st = if rem(st.ticks, 30) == 0, do: check_calendar_clock(st), else: st

        calendar =
          CalendarDemo.refresh(st.calendar, CalendarDemo.today()) |> calendar_marks(st.calendar)

        if calendar != st.calendar, do: paint(%{st | calendar: calendar})
        %{st | calendar: calendar}
      else
        st
      end

    # 時報デモが始まったら 5 Hz で再描画(秒の小数まで表示して音と見比べられるように)
    if st.standby.mode != :standby and Process.get(:demo_ticking) != true and
         HelloKioskBrain.TimeSignal.demo_clock() != nil do
      Process.put(:demo_ticking, true)
      send(self(), :demo_tick)
    end

    # ヘッダの時計を進めるためデモ以外は毎秒更新。全面の再描画は ARM926 で 250〜400 ms かかり、その間タッチの処理が
    # 待たされて「反応が重い」ので、ホーム/タッチ/音声デモは通常ヘッダだけ描き直し、本体は @body_every 秒ごとに全面再描画する。
    cond do
      st.standby.mode == :standby ->
        :ok

      st.screen == :demo ->
        :ok

      st.screen == :camera ->
        case CameraMonitor.status() do
          %{state: :retrying} = status ->
            Native.render([
              Draw.clear(@bg),
              Draw.text(427, 210, :mc, :jp24, @warn, CameraMonitor.retry_label(status)),
              Draw.text(427, 270, :mc, :jp20, @fg, "タッチまたはキーで戻る")
            ])

          _ ->
            :ok
        end

      st.screen in @no_tick_screens ->
        :ok

      # 減光中は秒表示だけを更新し、操作で明るさが戻ったときに全体を描画する。
      st.standby.mode == :dimmed and st.screen in [:home, :demo_menu, :settings, :touch] ->
        paint_header_only(st)

      st.screen == :battery and rem(st.ticks, 60) != 0 ->
        paint_header_only(st)

      st.screen == :demo_menu and rem(st.ticks, @body_every) == 0 ->
        refresh_demo_menu(st)

      st.screen in @header_only_screens and rem(st.ticks, @body_every) != 0 ->
        paint_header_only(st)

      true ->
        paint(st)
    end

    Process.send_after(self(), :tick, @tick_ms)
    {:noreply, st}
  end

  def handle_info(:demo_tick, %{standby: %{mode: :standby}} = st) do
    Process.delete(:demo_ticking)
    {:noreply, st}
  end

  def handle_info(:demo_tick, st) do
    if HelloKioskBrain.TimeSignal.demo_clock() != nil do
      paint(st)
      Process.send_after(self(), :demo_tick, 200)
    else
      Process.put(:demo_ticking, false)
      paint(st)
    end

    {:noreply, st}
  end

  # 表示文言や終了理由によらず、録音プロセス終了時に操作を戻す。
  def handle_info({:rec_state, text}, st) do
    st = %{st | voice_last: text}
    if st.screen == :spare2, do: paint(st)
    {:noreply, st}
  end

  def handle_info({:DOWN, ref, :process, _, reason}, %{rec_monitor: ref} = st)
      when is_reference(ref) do
    text = if reason == :normal, do: st.voice_last, else: "録音を中断しました"
    st = %{st | rec_busy: false, rec_monitor: nil, voice_last: text}
    if st.screen == :spare2, do: paint(st)
    {:noreply, st}
  end

  def handle_info({:qr_status, connected}, st) when is_boolean(connected) do
    st = %{st | qr_connected: connected}
    if st.screen == :touch, do: paint(st)
    {:noreply, st}
  end

  def handle_info({:qr, text}, st) when is_binary(text) do
    Audio.touch()
    st = %{st | qr_history: Enum.take([text | st.qr_history], 4)}
    if st.screen == :touch, do: paint(st)
    {:noreply, st}
  end

  def handle_info({:firmware_update, :changed}, %{screen: screen} = st)
      when screen in [:settings, :fw] do
    paint(st)
    {:noreply, st}
  end

  def handle_info({:pswitch, :short}, st), do: {:noreply, power_button_short(st)}

  def handle_info({:pswitch, :long}, st), do: {:noreply, power_button_long(st)}

  # 時報デモ中のタッチはデモを終了して元の画面に戻る
  def handle_info({:display_switch, event}, st) do
    st = if st.screen == :diagnostics, do: check_input(st, event), else: st
    next = display_event(st, event)

    if next.screen == :diagnostics and st.standby.mode == :active and next.standby.mode == :active,
      do: paint(next)

    {:noreply, next}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{input_monitor: ref} = st)
      when is_reference(ref) do
    st =
      cancel_touch(%{st | input_monitor: nil, startup_input_ready: false}) |> leave_calibration()

    st = display_event(st, {:lid, :unknown})
    {:noreply, display_event(st, {:tablet, :unknown})}
  end

  def handle_info(:startup_input_ready, %{input_monitor: ref} = st) when is_reference(ref) do
    pswitch_ready = Pswitch.clear(st.devmem) == :ok
    pending = st.startup_display_pending

    st = %{
      st
      | startup_input_ready: true,
        startup_display_pending: false,
        pswitch_ready: pswitch_ready
    }

    {:noreply, if(pending, do: display_event(st, :activity), else: st)}
  end

  def handle_info(:touch_disconnected, %{screen: :tcal} = st), do: tcal_cancel(st)

  def handle_info(:touch_disconnected, st) do
    {:noreply, cancel_touch(st)}
  end

  def handle_info({:timed_input, us, event}, st) do
    started = System.monotonic_time(:millisecond)
    HelloKioskBrain.InputLag.begin_event()
    HelloKioskBrain.InputLag.input_now()
    {:noreply, next} = result = handle_info(event, st)

    HelloKioskBrain.InputLag.note(
      elem(event, 0),
      us,
      started,
      {st.screen, next.screen, st.standby.mode}
    )

    result
  end

  def handle_info({:touch_raw, ref, x, y}, %{screen: :tcal, tcal: %{ref: ref} = t} = st) do
    {st, consume} = display_activity(st, :touch)
    if consume, do: {:noreply, st}, else: tcal_sample(st, t, x, y)
  end

  def handle_info({:touch_raw, _, _, _}, st), do: {:noreply, st}

  def handle_info(
        {:tcal_tick, ref},
        %{screen: :tcal, tcal: %{stage: :confirm, ref: ref} = t} = st
      ) do
    left = t.deadline - System.monotonic_time(:millisecond)

    if left <= 0 do
      tcal_cancel(st)
    else
      t = %{t | left: div(left + 999, 1000)}
      Process.send_after(self(), {:tcal_tick, ref}, min(left, 1000))
      Native.render(tcal_countdown(t))
      {:noreply, %{st | tcal: t}}
    end
  end

  def handle_info({:tcal_tick, _}, st), do: {:noreply, st}

  def handle_info({:touch, _, _}, %{startup_input_ready: false} = st), do: {:noreply, st}
  def handle_info({:key, _, _}, %{startup_input_ready: false} = st), do: {:noreply, st}
  def handle_info({:pen, _, _, _}, %{startup_input_ready: false} = st), do: {:noreply, st}

  def handle_info({:touch, x, y}, st) do
    # ペンを離したときの通知で復帰を判定し、復帰に使った操作は画面に渡さない。
    {st, consume} = display_activity(st, :touch)

    if consume or st.swallow_touch,
      do: {:noreply, %{st | swallow_touch: false}},
      else: dispatch_touch(st, x, y)
  end

  def handle_info({:key, code, :up}, %{screen: :anim, anim: %{mod: HandwriteDemo, s: hw}} = st) do
    {:ok, next, _} = HandwriteDemo.key(hw, code, :up)
    {:noreply, %{st | anim: %{mod: HandwriteDemo, s: next}}}
  end

  def handle_info({:key, code, :down}, st) do
    if HelloKioskBrain.Standby.keyboard_blocked?(st.standby) do
      {:noreply, st}
    else
      {st, consume} = display_activity(st, :key)
      if consume, do: {:noreply, st}, else: on_key(st, code)
    end
  end

  def handle_info({:startup_chime, tries_left}, st) do
    # 保存済みの音量を確実に反映してから鳴らす(Audio の初回反映より先にチャイムが来る場合に備える)
    if tries_left == @chime_tries, do: HelloKioskBrain.Mixer.apply_saved()
    res = HelloKioskBrain.Audio.startup()
    chime_log(tries_left, res)

    case res do
      :ok ->
        :ok

      # :unavailable(アダプタ/tinyplay 未検出)/:error(WAV 無し)。残回数があれば再試行。
      _ when tries_left > 1 ->
        Process.send_after(self(), {:startup_chime, tries_left - 1}, @chime_retry_ms)

      _ ->
        :ok
    end

    {:noreply, st}
  end

  # パパパの二重唱: 音の開始(基準時刻)・口パクの更新・曲の終わり
  def handle_info({:audio_file_started, ms}, %{screen: :papapa, papa: p} = st),
    do: {:noreply, %{st | papa: %{p | t0: ms}}}

  def handle_info({:timeout, ref, :papa_tick}, %{screen: :papapa, frame_timer: ref} = st),
    do: {:noreply, papa_tick(st)}

  # 曲が最後まで流れたら、クレジットを見せてから選択画面へ(タッチ/キーで戻る)
  def handle_info({:audio_file_done, _rc}, %{screen: :papapa} = st), do: go(st, :credits)

  # 汎用ランナーのデモ: 描画ループと、音の開始/終了の通知(おしゃべり時計など)
  def handle_info({:timeout, ref, :anim_tick}, %{screen: :anim, frame_timer: ref} = st),
    do: {:noreply, anim_tick(st)}

  def handle_info({tag, _} = msg, %{screen: :anim, anim: %{mod: m, s: s}} = st)
      when tag in [:audio_file_started, :audio_file_done] do
    s = if function_exported?(m, :event, 2), do: m.event(msg, s), else: s
    {:noreply, %{st | anim: %{mod: m, s: s}}}
  end

  def handle_info({tag, _} = msg, %{bg_anim: %{mod: m, s: s}} = st)
      when tag in [:audio_file_started, :audio_file_done] do
    s = if function_exported?(m, :event, 2), do: m.event(msg, s), else: s
    {:noreply, Map.put(st, :bg_anim, %{mod: m, s: s})}
  end

  def handle_info(
        {port, event},
        %{screen: :anim, anim: %{mod: MidiDemo, s: %{stream: port} = s}} = st
      ) do
    {:noreply, put_in(st.anim.s, MidiDemo.stream_event(event, s))}
  end

  def handle_info({port, event}, %{bg_anim: %{mod: MidiDemo, s: %{stream: port} = s}} = st) do
    {:noreply, put_in(st.bg_anim.s, MidiDemo.stream_event(event, s))}
  end

  # 動画: クレジット表示後に Port を起動し、MP4 内の音声 FIFO は既存 Audio に渡す。
  def handle_info({:video_go, ref}, %{screen: :video, video: %{ref: ref, port: nil} = video} = st) do
    case VideoDemo.start(video.base, video.info.fps) do
      nil ->
        go(%{st | demo_hint: "動画を開始できません。ファイルを確認してください"}, :demo_menu)

      port ->
        if video.info.wav, do: Audio.play_file(video.info.wav, self())

        {:noreply,
         %{st | video: %{video | port: port, t0_ms: System.monotonic_time(:millisecond)}}}
    end
  rescue
    error ->
      Logger.warning("video start failed: #{inspect(error)}")
      go(%{st | demo_hint: "動画を開始できません。ファイルを確認してください"}, :demo_menu)
  end

  def handle_info(
        {port, {:data, {:eol, "audio " <> path}}},
        %{screen: :video, video: %{port: port}} = st
      ) do
    Audio.play_file(path, self())
    {:noreply, st}
  end

  def handle_info({port, {:data, {_line_end, line}}}, %{video: %{port: port}} = st) do
    unless String.starts_with?(line, "pxplay "),
      do: VideoDemo.log("#{Path.basename(st.video.base)} #{line}")

    {:noreply, st}
  end

  def handle_info({port, {:exit_status, status}}, %{screen: :video, video: %{port: port}} = st) do
    hint = if status != 0, do: "動画を再生できません（終了コード #{status}）"
    go(%{st | video: %{st.video | port: nil}, demo_hint: hint}, :demo_menu)
  end

  # 手書きの入力(Input の {:pen, ...})を、pen/4 を持つデモへ
  def handle_info({:pen, phase, x, y}, st) do
    HelloKioskBrain.InputLag.input_now()
    {st, consume} = display_activity(st, :pen)

    if consume or st.swallow_touch do
      {:noreply, %{st | swallow_touch: true}}
    else
      dispatch_pen(st, phase, x, y)
    end
  end

  # フライトデモの描画ループ
  def handle_info({:timeout, ref, :flight_tick}, %{screen: :flight, frame_timer: ref} = st),
    do: {:noreply, flight_tick(st)}

  def handle_info(_, st), do: {:noreply, st}

  @impl true
  def handle_cast({:endurance_sleep, owner, ref, wake_after_s}, st) do
    case endurance_sleep_ready?(st, wake_after_s) do
      :ok ->
        on_5v = HelloKioskBrain.Battery.on_5v_now()

        if HelloKioskBrain.Str.allowed?(HelloKioskBrain.Str.enabled?(), on_5v) do
          request = %{owner: owner, ref: ref, wake_after_s: wake_after_s}
          st = %{st | endurance_request: request}
          {:noreply, display_event(st, :power_button)}
        else
          send(owner, {:endurance_str_result, ref, :no_str})
          {:noreply, st}
        end

      {:error, reason} ->
        send(owner, {:endurance_str_result, ref, {:error, reason}})
        {:noreply, st}
    end
  end

  def handle_cast(_, st), do: {:noreply, st}

  @doc false
  def ensure_input_subscription(%{input_monitor: nil} = st) do
    case Process.whereis(Input) do
      nil ->
        st

      pid ->
        ref = Process.monitor(pid)
        Input.subscribe_timed(pid, self())
        %{st | input_monitor: ref, startup_input_ready: false}
    end
  end

  def ensure_input_subscription(st), do: st

  defp cancel_touch(%{screen: :anim, anim: %{mod: m, s: s}} = st) do
    s = if function_exported?(m, :cancel_pen, 1), do: m.cancel_pen(s), else: s
    %{st | swallow_touch: false, anim: %{st.anim | s: s}}
  end

  defp cancel_touch(st), do: %{st | swallow_touch: false}

  defp dispatch_touch(st, x, y) do
    if HelloKioskBrain.TimeSignal.demo_clock() != nil do
      HelloKioskBrain.TimeSignal.demo_stop()
      repaint(st)
    else
      on_touch(st, x, y)
    end
  end

  defp dispatch_pen(%{screen: :anim, anim: %{mod: m, s: s}} = st, phase, x, y) do
    if function_exported?(m, :pen, 4),
      do: {:noreply, %{st | anim: %{mod: m, s: m.pen(s, phase, x, y)}}},
      else: {:noreply, st}
  end

  defp dispatch_pen(st, _, _, _), do: {:noreply, st}

  defp chime_log(tries_left, res) do
    HelloKioskBrain.BootTrace.log(
      "startup chime tries_left=#{tries_left} result=#{inspect(res)} card=#{inspect(HelloKioskBrain.Audio.output_label())}"
    )
  end

  # --- 入力ディスパッチ -------------------------------------------------------

  # 「シリアル」の編集: 画面キーボードで入力、「保存」で /root/unit_name に書く(空なら消して CPU の番号に戻す)
  defp on_touch(%{screen: :serial_dialog} = st, x, y) do
    cond do
      in_rect?(x, y, @wf_show) -> serial_press(st, :clear)
      in_rect?(x, y, @wf_save) -> serial_save(st)
      in_rect?(x, y, @wf_cancel) -> go(Map.put(st, :ser, nil), :settings)
      action = wf_key_at(%{wf: st.ser}, x, y) -> serial_press(st, action)
      true -> {:noreply, st}
    end
  end

  defp on_touch(%{screen: :tcal, tcal: %{stage: :menu}} = st, x, y) do
    cond do
      in_rect?(x, y, @tcal_start) -> tcal_start(st)
      in_rect?(x, y, @tcal_reset) -> tcal_reset(st)
      in_rect?(x, y, @tcal_close) -> go(%{st | tcal: nil}, :settings)
      true -> {:noreply, st}
    end
  end

  defp on_touch(%{screen: :tcal, tcal: %{stage: :fail}} = st, _, _), do: tcal_start(st)
  defp on_touch(%{screen: :tcal} = st, _, _), do: {:noreply, st}

  defp on_touch(%{screen: :word} = st, x, y), do: word_result(st, WordDemo.touch(st.word, x, y))

  defp on_touch(%{screen: :agenda} = st, x, y),
    do: agenda_result(st, AgendaScreen.touch(st.agenda, x, y))

  defp on_touch(%{screen: :calendar} = st, x, y),
    do: calendar_result(st, CalendarDemo.touch(st.calendar, x, y))

  defp on_touch(%{screen: :demo} = st, _x, _y), do: go(st, :demo_menu)
  defp on_touch(%{screen: :video} = st, _x, _y), do: go(st, :demo_menu)
  defp on_touch(%{screen: :camera} = st, _x, _y), do: return_from_device(st)
  # パパパの二重唱: どこをタッチしても止めて選択画面へ
  defp on_touch(%{screen: :papapa} = st, _x, _y), do: go(st, :demo_menu)
  defp on_touch(%{screen: :credits} = st, _x, _y), do: go(st, :demo_menu)
  defp on_touch(%{screen: :flight} = st, _x, _y), do: go(st, :demo_menu)

  # 汎用ランナーのデモ: touch/3 を持つデモ(お絵描きメモ)はタップをデモへ渡す。それ以外はタッチで戻る
  defp on_touch(%{screen: :anim, anim: %{mod: m, s: s}} = st, x, y) do
    if function_exported?(m, :touch, 3) do
      case m.touch(s, x, y) do
        {:ok, s, cmds} ->
          if cmds != [] and st.standby.mode != :standby, do: Native.render(cmds)
          {:noreply, %{st | anim: %{mod: m, s: s}}}

        :exit ->
          go(st, :demo_menu)
      end
    else
      go(st, :demo_menu)
    end
  end

  # 電源断中 / 5V案内画面: タップでホームへ戻れる(キャンセル/エスケープ)
  defp on_touch(%{screen: :powering_off} = st, _x, _y), do: go(st, :home)
  defp on_touch(%{screen: :needs_unplug} = st, _x, _y), do: go(st, :home)

  defp on_touch(%{screen: :confirm_off} = st, x, y) do
    cond do
      in_rect?(x, y, @off_yes) ->
        power_off(st)

      in_rect?(x, y, @off_reboot) ->
        Audio.touch()
        go(st, :confirm_reboot)

      in_rect?(x, y, @off_no) ->
        go(st, :home)

      true ->
        {:noreply, st}
    end
  end

  # 再起動の確認: 「再起動する」で再起動、「キャンセル」でホームへ
  defp on_touch(%{screen: :confirm_reboot} = st, x, y) do
    cond do
      in_rect?(x, y, @confirm_yes) -> reboot(st)
      in_rect?(x, y, @confirm_no) -> go(st, :home)
      true -> {:noreply, st}
    end
  end

  defp on_touch(%{screen: :rebooting} = st, _x, _y), do: {:noreply, st}

  # USB 役割ダイアログ: HOST / NCM の選択 → 「リブート実行」で DTB 差し替え+再起動、「キャンセル」でホームへ
  defp on_touch(%{screen: :usb_dialog} = st, x, y) do
    cond do
      in_rect?(x, y, @usb_opt_host) -> repaint(%{st | usb_sel: :host})
      in_rect?(x, y, @usb_opt_ncm) -> repaint(%{st | usb_sel: :ncm})
      in_rect?(x, y, @usb_cancel) -> go(st, :home)
      in_rect?(x, y, @usb_go) -> usb_switch(st)
      true -> {:noreply, st}
    end
  end

  # 音量ダイアログ: スピーカー/マイクを 10 段階で調整(即反映・保存)。スピーカーは変更時にタッチ音で確認
  defp on_touch(%{screen: :vol_dialog} = st, x, y) do
    cond do
      in_rect?(x, y, @vol_minus) -> vol_step(st, :vol, -1)
      in_rect?(x, y, @vol_plus) -> vol_step(st, :vol, 1)
      in_rect?(x, y, @mic_minus) -> vol_step(st, :mic, -1)
      in_rect?(x, y, @mic_plus) -> vol_step(st, :mic, 1)
      in_rect?(x, y, @vol_close) -> go(st, :home)
      in_rect?(x, y, @route_spk) -> route_set(st, :speaker)
      in_rect?(x, y, @route_hp) -> route_set(st, :headphone)
      in_rect?(x, y, @aout_auto) -> aout_set(st, :auto)
      in_rect?(x, y, @aout_usb) -> aout_set(st, :usb)
      true -> {:noreply, st}
    end
  end

  # 明るさダイアログ: 5 段階(即反映・保存)
  defp on_touch(%{screen: :bl_dialog} = st, x, y) do
    cond do
      in_rect?(x, y, @vol_minus) -> bl_step(st, -1)
      in_rect?(x, y, @vol_plus) -> bl_step(st, 1)
      in_rect?(x, y, @vol_close) -> go(st, :home)
      true -> {:noreply, st}
    end
  end

  defp on_touch(%{screen: :dim_dialog} = st, x, y) do
    step =
      Enum.find(Enum.with_index(@dim_steps), fn {_seconds, index} ->
        in_rect?(x, y, dim_btn_rect(index))
      end)

    cond do
      step != nil -> dim_set(st, elem(step, 0))
      in_rect?(x, y, @vol_close) -> go(st, :settings)
      true -> {:noreply, st}
    end
  end

  defp on_touch(%{screen: :stb_dialog} = st, x, y) do
    cond do
      in_rect?(x, y, @stb_lid_toggle) -> stb_toggle(st, :stb_lid, 1)
      in_rect?(x, y, @stb_touch_toggle) -> stb_toggle(st, :stb_touch, 1)
      in_rect?(x, y, @vol_close) -> go(st, :settings)
      true -> {:noreply, st}
    end
  end

  # 充電電流ダイアログ。PMU を操作できるのは明示的な実験ビルドだけ。
  defp on_touch(%{screen: :chg_dialog} = st, x, y) do
    step =
      Enum.find(Enum.with_index(@chg_steps), fn {_ma, i} -> in_rect?(x, y, chg_btn_rect(i)) end)

    cond do
      step != nil ->
        {ma, _} = step
        safe_charger(fn -> Charger.set_current_ma(ma) end)
        Audio.touch()
        repaint(st)

      in_rect?(x, y, @chg_toggle) ->
        on = match?(%{enabled: true}, chg_status())
        safe_charger(fn -> Charger.set_enabled(not on) end)
        Audio.touch()
        repaint(st)

      in_rect?(x, y, @vol_close) ->
        go(st, :settings)

      true ->
        {:noreply, st}
    end
  end

  # 切替結果画面(エラー時)はタップでホームへ
  # 時計ダイアログ: 年月日時分を [+]/[-] で調整 →「設定する」で適用(Linux 時刻のみ)、「キャンセル」で戻る
  defp on_touch(%{screen: :clock_dialog} = st, x, y) do
    field_hit =
      Enum.find_value(Enum.zip(@clk_fields, @clk_cx), fn {f, cx} ->
        cond do
          in_rect?(x, y, {cx - div(@clk_btn_w, 2), @clk_up_y, @clk_btn_w, @clk_btn_h}) -> {f, 1}
          in_rect?(x, y, {cx - div(@clk_btn_w, 2), @clk_dn_y, @clk_btn_w, @clk_btn_h}) -> {f, -1}
          true -> nil
        end
      end)

    cond do
      field_hit != nil ->
        {f, d} = field_hit
        Audio.touch()
        repaint(%{st | clock_edit: clock_step(st.clock_edit, f, d)})

      in_rect?(x, y, @clk_apply) ->
        clock_apply(st)

      in_rect?(x, y, @clk_cancel) ->
        Audio.touch()
        leave_clock(st, nil)

      true ->
        {:noreply, st}
    end
  end

  # Wi-Fi 接続先の一覧: 行をタップで編集、「追加」で新規、「閉じる」で設定へ
  defp on_touch(%{screen: :wifi_list} = st, x, y) do
    nets = HelloKioskBrain.WifiConfig.list()

    row =
      Enum.find(Enum.with_index(nets), fn {_n, i} ->
        in_rect?(x, y, {17, @wl_y0 + i * @wl_pitch, 820, @wl_row_h})
      end)

    cond do
      row != nil ->
        {n, _} = row
        Audio.touch()
        wifi_open(st, n.idx, n.ssid, n.psk)

      in_rect?(x, y, @wl_add) ->
        Audio.touch()

        if length(nets) >= HelloKioskBrain.WifiConfig.max_networks() do
          repaint(%{
            st
            | set_msg: {:error, "登録は #{HelloKioskBrain.WifiConfig.max_networks()} 件までです"}
          })
        else
          wifi_open(st, nil, "", "")
        end

      in_rect?(x, y, @wl_close) ->
        go(%{st | set_msg: nil}, :settings)

      true ->
        {:noreply, st}
    end
  end

  # Wi-Fi 接続先の削除の確認: 「削除する」で削除、「キャンセル」で編集画面へ戻る(入力内容はそのまま)
  defp on_touch(%{screen: :wifi_del_confirm} = st, x, y) do
    cond do
      in_rect?(x, y, @confirm_yes) -> wifi_delete(st)
      in_rect?(x, y, @confirm_no) -> go(st, :wifi_dialog)
      true -> {:noreply, st}
    end
  end

  # Wi-Fi ダイアログ: 入力欄をタップで選択、画面キーボードで入力、「保存」で適用(つながらなければ自動で元に戻る)
  defp on_touch(%{screen: :wifi_dialog, wf: wf} = st, x, y) do
    cond do
      in_rect?(x, y, @wf_ssid_box) ->
        wf_repaint_fields(%{st | wf: %{wf | field: :ssid}})

      in_rect?(x, y, @wf_pw_box) ->
        wf_repaint_fields(%{st | wf: %{wf | field: :pw}})

      in_rect?(x, y, @wf_show) ->
        wf_repaint_fields(%{st | wf: %{wf | show: not wf.show}}, true)

      in_rect?(x, y, @wf_save) ->
        wifi_save(st)

      wf.idx != nil and in_rect?(x, y, @wf_del) ->
        Audio.touch()
        repaint(%{st | screen: :wifi_del_confirm})

      in_rect?(x, y, @wf_cancel) ->
        go(%{st | wf: nil, set_msg: nil}, :wifi_list)

      action = wf_key_at(st, x, y) ->
        wf_press(st, action)

      true ->
        {:noreply, st}
    end
  end

  # カメラ URL ダイアログ: 画面キーボードで URL を入力し、保存または削除する。
  defp on_touch(%{screen: :camera_dialog, wf: wf} = st, x, y) do
    cond do
      in_rect?(x, y, @wf_ssid_box) or in_rect?(x, y, @wf_pw_box) ->
        wf_repaint_fields(%{st | wf: %{wf | field: :url}})

      in_rect?(x, y, @wf_show) ->
        wf_repaint_fields(%{st | wf: %{wf | url: "", err: nil}})

      in_rect?(x, y, @wf_save) ->
        camera_url_save(st)

      wf.idx != nil and in_rect?(x, y, @wf_del) ->
        camera_url_delete(st)

      in_rect?(x, y, @wf_cancel) ->
        go(%{st | wf: nil, set_msg: nil}, :settings)

      action = wf_key_at(st, x, y) ->
        wf_press(st, action)

      true ->
        {:noreply, st}
    end
  end

  defp on_touch(%{screen: :usb_result} = st, _x, _y), do: go(st, :home)

  defp on_touch(%{screen: :battery} = st, x, y) do
    if y >= @h - @tab_h do
      case bar_index_at(x) do
        nil -> {:noreply, st}
        idx -> bar_action(st, Enum.at(@bar, idx))
      end
    else
      case HelloKioskBrain.BatteryScreen.touch(st.bat, x, y) do
        {:ok, bat} ->
          Audio.touch()
          repaint(%{st | bat: bat})

        :none ->
          {:noreply, st}
      end
    end
  end

  defp on_touch(%{screen: :fw} = st, x, y) do
    if y >= @h - @tab_h do
      case bar_index_at(x) do
        nil -> {:noreply, st}
        idx -> bar_action(st, Enum.at(@bar, idx))
      end
    else
      if in_rect?(x, y, @update_action_btn) do
        Audio.touch()

        case SelfUpdate.status().phase do
          :available ->
            SelfUpdate.download()

          :ready ->
            SelfUpdate.apply_now()

          phase
          when phase in [:checking, :downloading, :verifying, :applying, :rebooting, :interrupted] ->
            :ok

          _ ->
            SelfUpdate.check()
        end

        {:noreply, st}
      else
        status = SelfUpdate.status()

        if status.rollback_available and in_rect?(x, y, @update_rollback_btn) do
          Audio.touch()
          go(st, :fw_rollback_confirm)
        else
          {:noreply, st}
        end
      end
    end
  end

  defp on_touch(%{screen: :fw_rollback_confirm} = st, x, y) do
    cond do
      in_rect?(x, y, @confirm_yes) ->
        Audio.touch()
        SelfUpdate.rollback()
        go(st, :fw)

      in_rect?(x, y, @confirm_no) ->
        Audio.touch()
        go(st, :fw)

      true ->
        {:noreply, st}
    end
  end

  defp on_touch(%{screen: :touch} = st, x, y) when x in 630..820 and y in 90..150 do
    go(%{st | checks: MapSet.new(), responses: false}, :diagnostics)
  end

  defp on_touch(%{screen: :diagnostics, responses: true} = st, x, y)
       when x in 554..743 and y in 400..465 do
    HelloKioskBrain.InputLag.start_measurement()
    go(st, :home)
  end

  defp on_touch(%{screen: :diagnostics} = st, x, y) when x in 110..299 and y in 400..465 do
    repaint(%{st | responses: not st.responses})
  end

  defp on_touch(%{screen: :diagnostics} = st, x, y) do
    if x in 320..534 and y >= 400 do
      go(st, :touch)
    else
      repaint(check_input(st, HelloKioskBrain.DeviceChecks.corner(x, y)))
    end
  end

  defp on_touch(st, x, y) do
    cond do
      st.screen == :settings and y in 42..83 and x >= 350 and Mixer.save_error() != nil ->
        Mixer.retry_save()
        {:noreply, st}

      y >= @h - @tab_h ->
        case bar_index_at(x) do
          nil -> {:noreply, st}
          idx -> bar_action(st, Enum.at(@bar, idx))
        end

      # ホームの「ディスプレイ」行(ボタン)→ 明るさダイアログ
      st.screen == :home and HelloKioskBrain.Backlight.available?() and
          in_rect?(x, y, @bl_row_btn) ->
        Audio.touch()
        repaint(%{st | screen: :bl_dialog})

      # ホームの「オーディオ」行(ボタン)→ 音量ダイアログ
      st.screen == :home and in_rect?(x, y, @vol_row_btn) ->
        Audio.touch()
        repaint(%{st | screen: :vol_dialog})

      st.screen == :home and in_rect?(x, y, @battery_row_btn) ->
        Audio.touch()
        repaint(%{st | screen: :battery})

      # ホームの「USB」行(ボタン)→ 役割切替ダイアログ
      st.screen == :home and in_rect?(x, y, @usb_row_btn) ->
        Audio.touch()
        cur = UsbMode.current()
        sel = if cur in [:host, :ncm], do: cur, else: :host
        repaint(%{st | screen: :usb_dialog, usb_sel: sel, usb_msg: nil})

      # 「デモ」の選択画面: カードをタップでその出し物を開始
      st.screen == :demo_menu and in_rect?(x, y, @credit_btn) ->
        Audio.touch()
        go(st, :credits)

      st.screen == :demo_menu ->
        card =
          @demo_cards
          |> Enum.with_index()
          |> Enum.find(fn {_c, i} -> in_rect?(x, y, DemoMenu.rect(i)) end)

        case card do
          {%{id: _}, i} -> launch_demo(st, i)
          nil -> {:noreply, st}
        end

      # 設定画面の「時計」行(ボタン)→ 日時の設定ダイアログ
      st.screen == :settings ->
        settings_touch(st, x, y)

      # 音声デモ画面のボタン(バー以外のタップ)
      st.screen == :spare2 ->
        voice_touch(%{st | last_touch: {x, y}}, x, y)

      true ->
        st = %{st | last_touch: {x, y}}

        if st.screen == :touch do
          Audio.touch()
          paint(st)
        end

        {:noreply, st}
    end
  end

  defp on_key(%{screen: :settings} = st, 103), do: set_scroll(%{st | last_key: 103}, -1)
  defp on_key(%{screen: :settings} = st, 108), do: set_scroll(%{st | last_key: 108}, 1)

  # 設定画面: T キーでタッチパネルの校正を開く(タッチが大きくずれた機体でも入れるように)
  defp on_key(%{screen: :settings} = st, 20), do: tcal_open(%{st | last_key: 20})

  # タッチパネルの校正のキー。入口: 決定(28)= 始める、削除(14)= 初期値に戻す、ほか = 閉じる。
  # 印の途中・確認の画面: どのキーでも取り消し(元の値に戻す)。確認はタッチでだけ決定できる(新しい値で押せることの確かめ)
  defp on_key(%{screen: :tcal} = st, code) do
    case Map.get(st, :tcal) do
      %{stage: :menu} when code == 28 -> tcal_start(st)
      %{stage: :menu} when code == 14 -> tcal_reset(st)
      %{stage: :menu} -> go(Map.put(st, :tcal, nil), :settings)
      _ -> tcal_cancel(st)
    end
  end

  # 「シリアル」の編集の物理キー: 英字(大文字/小文字は画面の A/a)・数字・「-」「.」・空白・削除(14)・Enter(28)で保存・Esc(1)で取り消し
  defp on_key(%{screen: :serial_dialog} = st, code) do
    e = st.ser

    ch =
      cond do
        (l = LetterSpeaker.letter_for(code)) != nil -> if e.shift, do: l, else: String.downcase(l)
        code in 2..11 -> Enum.at(~w(1 2 3 4 5 6 7 8 9 0), code - 2)
        code == 12 -> "-"
        code == 52 -> "."
        code == 57 -> " "
        true -> nil
      end

    cond do
      ch != nil -> serial_press(st, {:char, ch})
      code == 14 -> serial_press(st, :bs)
      code == 28 -> serial_save(st)
      code == 1 -> go(Map.put(st, :ser, nil), :settings)
      true -> {:noreply, st}
    end
  end

  defp on_key(%{screen: :diagnostics} = st, code) do
    if HelloKioskBrain.DeviceChecks.navigation_key?(code),
      do: repaint(check_input(st, code)),
      else: go(st, :touch)
  end

  defp on_key(%{screen: :word} = st, c) when c not in [29, 114],
    do: word_result(st, WordDemo.key(st.word, c))

  defp on_key(%{screen: :agenda} = st, code) when code not in [29, 114],
    do: agenda_result(st, AgendaScreen.key(st.agenda, code))

  defp on_key(%{screen: :calendar} = st, code) when code not in [29, 114],
    do: calendar_result(st, CalendarDemo.key(st.calendar, code))

  defp on_key(%{screen: :demo} = st, code) do
    case Enum.find(@bar, fn {_l, kind, _t, kc} -> kc == code and kind == :tab end) do
      {_l, :tab, target, _kc} when target != :demo ->
        bar_action(st, Enum.find(@bar, fn {_l, _k, t, _kc} -> t == target end))

      _ ->
        go(st, :demo_menu)
    end
  end

  defp on_key(%{screen: :papapa} = st, code) when code in [105, 106, 28] do
    ms = PapapaDemo.adjust_offset(PapapaDemo.sync_offset_ms(), code)
    Mixer.put_setting(:papa_off, ms)
    Native.render(PapapaDemo.timing(ms))
    {:noreply, st}
  end

  # 補正と音量調整以外のキーで一覧に戻る。
  defp on_key(%{screen: :papapa} = st, code) when code not in [29, 114], do: go(st, :demo_menu)
  # MIDI 中はキー 15 から電池画面へ移り、再生を続ける。
  defp on_key(%{screen: :anim, anim: %{mod: m, s: data}} = st, c)
       when m in [HandwriteDemo, HelloKioskBrain.SpectrumDemo] and c not in [29, 114] do
    case m.key(data, c, :down) do
      :pass ->
        go(st, :demo_menu)

      {:ok, next, cmds} when m == HelloKioskBrain.SpectrumDemo ->
        if cmds != [], do: Native.render(cmds)
        {:noreply, %{st | anim: %{mod: m, s: next}}}

      {:ok, next, _} ->
        repaint(%{st | anim: %{mod: m, s: next}})
    end
  end

  defp on_key(%{screen: :anim, anim: %{mod: MidiDemo, s: s}} = st, code)
       when code in [105, 106] do
    next = MidiDemo.seek(s, if(code == 105, do: -10000, else: 10000))
    repaint(put_in(st.anim.s, next))
  end

  defp on_key(%{screen: :anim, anim: %{mod: MidiDemo}} = st, 15) do
    go(st, :battery)
  end

  defp on_key(%{screen: :video, video: %{port: nil}} = st, code) when code in [105, 106] do
    step = if code == 105, do: -2, else: 0
    demo_start(%{st | video_next: st.video_next + step}, :video)
  end

  defp on_key(%{screen: :video} = st, code) when code not in [29, 114], do: go(st, :demo_menu)
  defp on_key(%{screen: :camera} = st, _code), do: return_from_device(st)
  defp on_key(%{screen: :touch, demo_origin: true} = st, 158), do: return_from_device(st)
  defp on_key(%{screen: :credits} = st, _code), do: go(st, :demo_menu)
  defp on_key(%{screen: :flight} = st, _code), do: go(st, :demo_menu)
  defp on_key(%{screen: :anim} = st, code) when code not in [29, 114], do: go(st, :demo_menu)

  # 「デモ」の選択画面: 上下左右(103/108/105/106)で選択を動かし、決定(Enter=28)で開始、戻る(158)でホームへ。
  # 最後の位置は「クレジット」。
  defp on_key(%{screen: :demo_menu} = st, code) when code in [103, 108, 105, 106, 28, 158] do
    cards = @demo_cards
    n = length(cards)
    i = Map.get(st, :demo_sel, 0) |> min(n)

    case code do
      28 when i < n ->
        launch_demo(st, i)

      28 ->
        Audio.touch()
        go(st, :credits)

      158 ->
        Audio.touch()
        go(st, :home)

      _ ->
        j = DemoMenu.move(i, code)
        if j != i, do: Audio.key()
        next = %{st | demo_sel: j, demo_hint: nil}

        cond do
          st.demo_hint != nil or HelloKioskBrain.TimeSignal.demo_clock() != nil ->
            repaint(next)

          i == j ->
            {:noreply, st}

          true ->
            Native.render([selection_frame(i, @bg), selection_frame(j, @fg)])
            {:noreply, next}
        end
    end
  end

  defp on_key(%{screen: :powering_off} = st, _code), do: go(st, :home)
  # 再起動の確認中のキー = キャンセル(誤操作で再起動しない)
  defp on_key(%{screen: :confirm_reboot} = st, _code), do: go(st, :home)
  defp on_key(%{screen: :rebooting} = st, _code), do: {:noreply, st}
  defp on_key(%{screen: :needs_unplug} = st, _code), do: go(st, :home)
  # USB ダイアログ/結果画面ではキー=キャンセル(誤操作で再起動しない)
  defp on_key(%{screen: :usb_dialog} = st, _code), do: go(st, :home)
  defp on_key(%{screen: :usb_result} = st, _code), do: go(st, :home)

  # 時計ダイアログのキー=キャンセル(設定画面へ戻る。誤操作で時刻を変えない)
  defp on_key(%{screen: :clock_dialog} = st, _code), do: leave_clock(st, nil)

  defp on_key(%{screen: :chg_dialog} = st, code) when code in [29, 114],
    do: chg_step(%{st | last_key: code}, if(code == 29, do: 1, else: -1))

  defp on_key(%{screen: :chg_dialog} = st, _code), do: go(st, :settings)

  # 削除の確認画面のキー=キャンセル(編集画面へ戻る。誤操作で削除しない)
  defp on_key(%{screen: :wifi_del_confirm} = st, _code), do: go(st, :wifi_dialog)

  # Wi-Fi 一覧画面のキー=閉じて設定へ
  defp on_key(%{screen: :wifi_list} = st, _code), do: go(%{st | set_msg: nil}, :settings)

  defp on_key(%{screen: :fw} = st, _code), do: go(st, :settings)
  defp on_key(%{screen: :fw_rollback_confirm} = st, _code), do: go(st, :fw)

  # Wi-Fi / カメラ URL ダイアログの物理キー: 英字・数字・記号・削除(14)・Enter(28)。
  defp on_key(%{screen: screen, wf: wf} = st, code)
       when screen in [:wifi_dialog, :camera_dialog] do
    ch =
      cond do
        (l = LetterSpeaker.letter_for(code)) != nil ->
          if wf.shift, do: l, else: String.downcase(l)

        code in 2..11 ->
          Enum.at(~w(1 2 3 4 5 6 7 8 9 0), code - 2)

        code == 12 ->
          "-"

        code == 52 ->
          "."

        code == 57 ->
          " "

        true ->
          nil
      end

    cond do
      ch != nil ->
        wf_press(st, {:char, ch})

      code == 14 ->
        wf_press(st, :bs)

      code == 28 ->
        next_field =
          case {screen, wf.field} do
            {:wifi_dialog, :ssid} -> :pw
            {:wifi_dialog, :pw} -> :ssid
            _ -> wf.field
          end

        wf_repaint_fields(%{st | wf: %{wf | field: next_field}})

      true ->
        {:noreply, st}
    end
  end

  defp on_key(%{screen: :vol_dialog} = st, code) when code not in [29, 114], do: go(st, :home)
  # 明るさダイアログ: 音量キー(29/114)で 5 段階の増減、他のキーで閉じる
  defp on_key(%{screen: :bl_dialog} = st, code) when code in [29, 114],
    do: bl_step(%{st | last_key: code}, if(code == 29, do: 1, else: -1))

  defp on_key(%{screen: :bl_dialog} = st, _code), do: go(st, :home)

  # 減光ダイアログ: 音量キー(29/114)で選択、他のキーで設定へ戻る。
  defp on_key(%{screen: :dim_dialog} = st, code) when code in [29, 114],
    do: dim_step(%{st | last_key: code}, if(code == 29, do: 1, else: -1))

  defp on_key(%{screen: :dim_dialog} = st, _code), do: go(st, :settings)
  defp on_key(%{screen: :stb_dialog} = st, _code), do: go(st, :settings)

  defp on_key(%{screen: :battery} = st, code) when code in [103, 105, 106, 108] do
    case HelloKioskBrain.BatteryScreen.key(st.bat, code) do
      {:ok, bat} -> repaint(%{st | bat: bat, last_key: code})
      :none -> {:noreply, st}
    end
  end

  # 本体の音量キー: 「音量+」(印字 Page Up)= KEY_LEFTCTRL(29)、「音量−」= KEY_VOLUMEDOWN(114)。
  # 後者は DTB のキーマップに <3 4 KEY_VOLUMEDOWN> を足して初めてイベントが出る(priv/dtb の変種)。
  # どの画面でも 10 段階で増減し、変更後にタッチ音で確認する(「キー」画面ではコード表示のため再描画)。
  # 「戻る」(KEY_BACK=158)と「記号」(KEY_COMPOSE=127)は現時点では機能を割り当てず、コードを返すだけ
  # (画面「キー」で表示。DTB で追加したキー。記号は修飾キーとして記号レイヤも開く)。→ 汎用の on_key で last_key のみ更新。

  # キー 56(KEY_LEFTALT): 音量の聞き比べテスト(アナログ出力段 2 → 13 → 25 で起動チャイムを 3 回、終了後に設定を復元)。
  # 実行中の連打は無視する。「キー」画面ではコード表示のため再描画。
  defp on_key(%{rec_busy: true} = st, 56), do: {:noreply, st}

  defp on_key(st, 56) do
    st = %{st | last_key: 56}

    unless Process.get(:analog_test) && Process.alive?(Process.get(:analog_test)) do
      Process.put(:analog_test, spawn(fn -> Mixer.analog_test() end))
    end

    if st.screen == :touch, do: paint(st)
    {:noreply, st}
  end

  defp on_key(st, code) when code in [29, 114] do
    st = %{st | last_key: code}
    n = Mixer.set(:vol, Mixer.level(:vol) + if(code == 29, do: 1, else: -1))
    if n > 0 and st.screen not in [:papapa, :video, :anim] and not st.rec_busy, do: Audio.touch()
    if st.screen in [:touch, :vol_dialog], do: paint(st)
    {:noreply, st}
  end

  defp on_key(st, code) do
    st = %{st | last_key: code}

    # 音声デモ画面で A-Z 読み上げが ON なら、文字キーは発声に使う(バー割当キーは別コード)。
    letter =
      if st.screen == :spare2 and st.voice_az, do: LetterSpeaker.letter_for(code), else: nil

    if letter do
      LetterSpeaker.speak(letter)
      st = %{st | voice_last: LetterSpeaker.label(letter)}
      paint(st)
      {:noreply, st}
    else
      on_key_bar(st, code)
    end
  end

  defp on_key_bar(st, code) do
    # 物理キー → 下部バーのセルに紐付け(タップと同じ動作)。
    case Enum.find(@bar, fn {_l, _k, _t, kc} -> kc == code end) do
      # 未割当キー、または機能の無い「予備」のキー
      cell when cell == nil or elem(cell, 1) == :spare ->
        # 未割当キー: 「タッチ/キー」画面ならキー音とコード表示(再描画)
        if st.screen == :touch do
          Audio.key()
          paint(st)
        end

        {:noreply, st}

      {_l, :tab, :touch, _kc} when st.screen == :touch ->
        # 今の画面を開くキー(15): 画面遷移せず、キー音とコード表示だけ
        Audio.key()
        paint(st)
        {:noreply, st}

      cell ->
        bar_action(st, cell)
    end
  end

  # 下部バーのセル 1 個に対する動作(タッチ・キー共通)。
  # 有効なボタンは USB オーディオでタッチ音を鳴らす(アダプタ無しなら Audio 側で no-op)。
  defp return_from_device(st),
    do: go(%{st | demo_origin: false}, if(st.demo_origin, do: :demo_menu, else: :home))

  defp bar_action(st, {_label, :tab, scr, _kc}) do
    HelloKioskBrain.Audio.touch()
    go(%{st | demo_origin: false}, scr)
  end

  defp bar_action(st, {_label, :power, scr, _kc}) do
    HelloKioskBrain.Audio.touch()
    go(%{st | demo_origin: false}, scr)
  end

  # 予備セルは未割当。今は無反応(後で機能を割り当てる)。
  defp bar_action(st, _cell), do: {:noreply, st}

  # セル i の左端 x(@gap_index 以降は隙間ぶん右へ)
  defp cell_x(i), do: i * @cell_w + if(i >= @gap_index, do: @bar_gap, else: 0)

  # タップ x 座標 → セル index。隙間(デッドゾーン)に落ちたら nil。
  defp bar_index_at(x) do
    gap_start = @gap_index * @cell_w

    cond do
      x < gap_start -> min(div(x, @cell_w), @gap_index - 1)
      x < gap_start + @bar_gap -> nil
      true -> min(div(x - @bar_gap, @cell_w), @bar_cells - 1)
    end
  end

  # pswatch が停止しているときは、従来の PSWITCH IRQ latch を短押しとして扱う。
  defp maybe_power_button(%{startup_input_ready: false} = st) do
    %{st | pswitch_ready: false}
  end

  defp maybe_power_button(st) do
    cond do
      PowerButton.alive?() ->
        st

      not st.pswitch_ready ->
        %{st | pswitch_ready: Pswitch.clear(st.devmem) == :ok}

      Pswitch.check_and_clear(st.devmem) ->
        power_button_short(st)

      true ->
        st
    end
  end

  defp power_button_short(%{startup_input_ready: false} = st), do: st
  defp power_button_short(%{standby: %{lid: :closed}} = st), do: st

  defp power_button_short(st) do
    now = System.monotonic_time(:millisecond)
    posture_changed_at = Map.get(st, :posture_changed_at)

    cond do
      str_resume_press?(st, now) ->
        st

      is_integer(posture_changed_at) and now - posture_changed_at < 1_500 ->
        st

      st.standby.tablet == true and st.standby.mode != :standby ->
        st

      st.standby_enabled ->
        display_event(st, :power_button)

      true ->
        {st, consume} = display_activity(st)
        if consume or st.screen == :confirm_off, do: st, else: open_confirm_off(st)
    end
  end

  defp power_button_long(st) do
    cond do
      not st.startup_input_ready ->
        st

      st.standby.lid == :closed ->
        st

      str_resume_press?(st, System.monotonic_time(:millisecond)) ->
        st

      st.standby.tablet == true ->
        if st.standby.mode == :standby, do: display_event(st, :activity), else: st

      true ->
        st = display_event(st, :activity)
        if st.screen == :confirm_off, do: st, else: open_confirm_off(st)
    end
  end

  defp str_resume_press?(st, now) do
    case Map.get(st, :str_resumed_ms) do
      resumed when is_integer(resumed) -> now - resumed < 3_000
      _ -> false
    end
  end

  defp display_activity(st, input \\ :key) do
    consume =
      st.standby.mode == :standby or st.standby.lid == :closed or
        (st.standby_enabled and st.display_recovery.applied != st.standby.mode)

    wakes? = HelloKioskBrain.Standby.activity_wakes?(st.standby, input, stb_touch?())
    {if(wakes?, do: display_event(st, {:activity, input}), else: st), consume}
  end

  defp display_event(st, {:lid, _lid} = event) do
    st = Map.put(st, :posture_changed_at, System.monotonic_time(:millisecond))
    apply_display_event(st, event)
  end

  defp display_event(st, event), do: apply_display_event(st, event)

  defp apply_display_event(%{standby_enabled: false} = st, {:tablet, value}),
    do: %{st | standby: %{st.standby | tablet: value}}

  defp apply_display_event(%{standby_enabled: false} = st, {:lid, lid}),
    do: %{st | standby: %{st.standby | lid: lid}}

  defp apply_display_event(%{standby_enabled: false} = st, _), do: st

  defp apply_display_event(st, event) do
    previous_mode = st.standby.mode
    next = HelloKioskBrain.Standby.event(st.standby, event, System.monotonic_time(:millisecond))
    previous = st.display_recovery
    desired = HelloKioskBrain.DisplayRecovery.desired_mode(next.mode, st.startup_display_pending)

    recovery =
      HelloKioskBrain.DisplayRecovery.reconcile(previous, desired, fn
        :active -> HelloKioskBrain.Backlight.on()
        :dimmed -> HelloKioskBrain.Backlight.dim()
        :standby -> HelloKioskBrain.Backlight.off()
      end)

    if recovery.error != nil and previous.error == nil do
      Logger.warning("standby: backlight transition failed; retrying")
    end

    if previous_mode == :standby and next.mode == :active do
      if pid = Process.whereis(HelloKioskBrain.Input), do: send(pid, :verify_posture)
    end

    record_standby_transition(previous_mode, next.mode, event)
    st = %{st | standby: next, display_recovery: recovery}

    st =
      case {next.mode, st.screen} do
        {:standby, :tcal} ->
          leave_calibration(st)

        {:standby, :demo} ->
          Native.stop_moving_icons()
          Audio.demo_mode(false)
          %{st | screen: :demo_menu}

        # 画面が消えている間も動画/音声 Port が走り続けないよう、standby に入ると停止する。
        {:standby, :video} ->
          %{video_stop(st) | screen: :demo_menu}

        {:standby, :anim} ->
          m = st.anim.mod
          if function_exported?(m, :stop, 1), do: m.stop(st.anim.s)
          %{st | screen: :demo_menu, anim: nil}

        {:standby, :papapa} ->
          Audio.stop_file()
          Audio.demo_mode(false)
          %{st | screen: :demo_menu, papa: nil}

        {:standby, :camera} ->
          CameraMonitor.disable()
          %{st | screen: :demo_menu}

        {:standby, :flight} ->
          %{st | screen: :demo_menu, flight: nil}

        {:standby, :battery} ->
          stop_background_anim(st)

        _ ->
          st
      end

    # 無操作で消灯したホームはフレームバッファに残る。本文は通常の周期で更新する。
    if recovery.applied == :active and previous.applied != :active do
      if HelloKioskBrain.DisplayRecovery.header_wake?(st, previous.applied, event),
        do: paint_wake_clock(st),
        else: paint(st)
    end

    if previous_mode != :standby and next.mode == :standby do
      retained =
        event == :tick and st.screen == :home and previous.applied in [:active, :dimmed] and
          recovery.applied == :standby and HelloKioskBrain.TimeSignal.demo_clock() == nil

      maybe_enter_str(Map.put(st, :retained_home, retained))
    else
      if next.mode == :standby, do: st, else: Map.delete(st, :retained_home)
    end
  end

  defp record_standby_transition(previous, :standby, event) when previous != :standby do
    HelloKioskBrain.PowerLog.event("スタンバイ", "入る(#{standby_reason(event)})")
  end

  defp record_standby_transition(:standby, next, event) when next != :standby do
    HelloKioskBrain.PowerLog.event("スタンバイ", "復帰(#{standby_reason(event)})")
  end

  defp record_standby_transition(_previous, _next, _event), do: :ok

  defp standby_reason(:power_button), do: "電源ボタン"
  defp standby_reason(:tick), do: "無操作時間"
  defp standby_reason({:lid, :closed}), do: "蓋を閉じた"
  defp standby_reason({:lid, :open}), do: "蓋を開いた"
  defp standby_reason({:activity, :touch}), do: "タッチ"
  defp standby_reason({:activity, :key}), do: "キー"
  defp standby_reason({:activity, :pen}), do: "ペン"
  defp standby_reason(_), do: "入力"

  defp maybe_enter_str(st) do
    request = st.endurance_request
    on_5v = HelloKioskBrain.Battery.on_5v_now()
    wake_after_s = if request, do: request.wake_after_s, else: 0

    {result, st} =
      cond do
        not HelloKioskBrain.Str.allowed?(HelloKioskBrain.Str.enabled?(), on_5v) ->
          {:no_str, if(request, do: display_event(st, :activity), else: st)}

        true ->
          case HelloKioskBrain.Str.suspend(st.devmem, wake_after_s) do
            {:ok, seconds, clock, wake_source} = result ->
              Logger.info(
                "Str: resumed seconds=#{inspect(seconds)} source=#{wake_source} clock=#{inspect(clock)}"
              )

              resumed = display_event(st, :activity)
              {result, %{resumed | str_resumed_ms: System.monotonic_time(:millisecond)}}

            {:error, reason, seconds, clock, wake_source} = result ->
              Logger.warning(
                "Str: suspend failed reason=#{inspect(reason)} seconds=#{inspect(seconds)} source=#{wake_source} clock=#{inspect(clock)}"
              )

              {result, if(request, do: display_event(st, :activity), else: st)}
          end
      end

    if request, do: send(request.owner, {:endurance_str_result, request.ref, result})
    %{st | endurance_request: nil}
  rescue
    error ->
      Logger.warning("Str: suspend skipped: #{inspect(error)}")

      if st.endurance_request do
        request = st.endurance_request
        send(request.owner, {:endurance_str_result, request.ref, {:error, error}})
      end

      st = if st.endurance_request, do: display_event(st, :activity), else: st
      %{st | endurance_request: nil}
  end

  @doc "P13 の要求状態・適用状態・直近のエラーを取得する。"
  def display_status, do: GenServer.call(__MODULE__, :display_status)

  @impl true
  def handle_call(:endurance_show_battery, _from, st) do
    if endurance_display_ready?(st) do
      st = display_event(st, :activity)
      {:noreply, st} = go(st, :battery)
      {:reply, :ok, st}
    else
      {:reply, {:error, :display_not_ready}, st}
    end
  end

  @impl true
  def handle_call(:display_status, _from, st) do
    {:reply,
     %{
       desired:
         HelloKioskBrain.DisplayRecovery.desired_mode(st.standby.mode, st.startup_display_pending),
       startup_display_pending: st.startup_display_pending,
       enabled: st.standby_enabled,
       recovery: st.display_recovery,
       lid: st.standby.lid,
       tablet: st.standby.tablet,
       startup_input_ready: st.startup_input_ready
     }, st}
  end

  @doc false
  def endurance_display_ready?(st),
    do: st.standby_enabled and st.startup_input_ready and st.standby.lid == :open

  @doc false
  def endurance_sleep_ready?(st, wake_after_s) do
    cond do
      not endurance_display_ready?(st) ->
        {:error, :display_not_ready}

      st.standby.mode == :standby ->
        {:error, :already_standby}

      not is_integer(wake_after_s) or wake_after_s <= 0 or wake_after_s > 86_400 ->
        {:error, :wake_after_s}

      true ->
        :ok
    end
  end

  defp open_confirm_off(%{screen: :tcal} = st), do: open_confirm_off(leave_calibration(st))

  defp open_confirm_off(%{screen: :word} = st) do
    w = WordDemo.save(st.word)

    if w.edit && w.edit.dirty,
      do: elem(repaint(%{st | word: w}), 1),
      else: open_confirm_off(Map.drop(%{st | screen: :home}, [:word, :word_ref]))
  end

  defp open_confirm_off(%{screen: :agenda} = st) do
    AgendaScreen.stop(st.agenda)
    open_confirm_off(Map.delete(%{st | screen: :home}, :agenda))
  end

  defp open_confirm_off(%{screen: :demo} = st) do
    Native.stop_moving_icons()
    open_confirm_off(%{st | screen: :home})
  end

  defp open_confirm_off(%{screen: :papapa} = st) do
    Audio.stop_file()
    Audio.demo_mode(false)
    open_confirm_off(%{st | screen: :home, papa: nil})
  end

  defp open_confirm_off(%{screen: :video} = st), do: open_confirm_off(video_stop(st))

  defp open_confirm_off(%{screen: :flight} = st),
    do: open_confirm_off(%{st | screen: :home, flight: nil})

  defp open_confirm_off(%{screen: :camera} = st) do
    CameraMonitor.disable()
    open_confirm_off(%{st | screen: :home})
  end

  defp open_confirm_off(%{screen: :anim, anim: %{mod: m, s: s}} = st) do
    if function_exported?(m, :stop, 1), do: m.stop(s)
    open_confirm_off(%{st | screen: :home, anim: nil})
  end

  defp open_confirm_off(%{bg_anim: %{mod: m, s: s}} = st) do
    if function_exported?(m, :stop, 1), do: m.stop(s)
    open_confirm_off(Map.put(st, :bg_anim, nil))
  end

  defp open_confirm_off(st) do
    st = %{st | screen: :confirm_off}
    paint(st)
    st
  end

  # devmem ヘルパーのパス解決(Battery と同経路。/root にあれば流用)
  defp resolve_devmem do
    dst = "/root/devmem"
    src = Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "bin", "devmem"])

    cond do
      File.exists?(dst) ->
        dst

      File.exists?(src) ->
        with {:ok, _} <- File.copy(src, dst),
             :ok <- File.chmod(dst, 0o755),
             do: dst,
             else: (_ -> nil)

      true ->
        nil
    end
  rescue
    _ -> nil
  end

  # 「切る」押下時の電源断処理。
  #   - 5V 給電中(USB/充電器): poweroff すると i.MX28 は電源断できず「再起動」になる。
  #     それは望ましくないので poweroff せず、案内画面(戻る付き)を出して切らない。
  #   - 電池駆動(5V 無し): erlinit に終了を通知し、VM を正常終了する。
  defp power_off(st) do
    if on_5v?() do
      go(st, :needs_unplug)
    else
      Logger.info("Kiosk: poweroff")
      st = %{st | screen: :powering_off}
      paint(st)
      Process.sleep(200)
      HelloKioskBrain.BootTrace.log_power(:poweroff, st.devmem)
      Nerves.Runtime.poweroff()
    end
  rescue
    e ->
      Logger.error("poweroff failed: #{inspect(e)}")
      go(st, :home)
  end

  defp reboot(st) do
    Logger.info("Kiosk: reboot")
    st = %{st | screen: :rebooting}
    paint(st)
    Process.sleep(200)
    HelloKioskBrain.BootTrace.log_power(:reboot, st.devmem)
    Nerves.Runtime.reboot()
  rescue
    e ->
      Logger.error("reboot failed: #{inspect(e)}")
      go(st, :home)
  end

  # USB/充電器の 5V(VBUS)が来ているかを USB ガジェット(UDC)の state で判定する。
  # VBUS 無し(電池駆動)なら UDC state = "not attached"、来ていれば configured/attached 等。
  # ※ HW_POWER bit29(VDD5V_GT_VDDIO)は電池 ~3.7V でも VDDIO(3.3V)超で常に 1 になり
  #   使えない。UDC の VBUS 検出は割込駆動で即時・確実。
  # 読めない場合は 5V 無しとみなす(= poweroff を通す。電池駆動で確実に切れるように)。
  defp on_5v? do
    # 5V の有無は Battery(VDD5V の ADC)で判定する。USB ホスト構成(HOST)では UDC が無く、従来の UDC 方式は
    # 常に「5V なし」になり、5V 給電中でも poweroff を実行して再起動になっていた。
    case safe_battery() do
      %{on_5v: on} when is_boolean(on) -> on
      _ -> on_5v_udc?()
    end
  end

  defp on_5v_udc? do
    case Path.wildcard("/sys/class/udc/*/state") do
      [path | _] ->
        case File.read(path) do
          {:ok, s} -> String.trim(s) != "not attached"
          _ -> false
        end

      _ ->
        false
    end
  end

  # 5V 給電中の案内(電源を切らない。戻る or 任意入力でホームへ)。
  defp needs_unplug do
    {x, y, w, h} = {div(@w - 200, 2), 320, 200, 60}

    [
      Draw.text(div(@w, 2), 160, :mc, :jp32, @warn, "USB・充電器を抜いてください"),
      Draw.text(div(@w, 2), 220, :mc, :jp20, @fg, "給電中は電源を切れません(再起動になります)"),
      Draw.text(div(@w, 2), 256, :mc, :jp16, @dim, "抜いて数秒待ってから もう一度「電源を切る」"),
      Draw.rect(x, y, w, h, @tab_off),
      Draw.text(div(@w, 2), y + div(h, 2), :mc, :jp24, @fg, "戻る")
    ]
  end

  # 電池駆動で poweroff 実行中の表示(数秒後に電源が切れる)。
  defp powering_off do
    [Draw.text(div(@w, 2), div(@h, 2), :mc, :jp32, @fg, "電源を切ります…")]
  end

  defp in_rect?(px, py, {x, y, w, h}), do: px >= x and px < x + w and py >= y and py < y + h

  defp go(%{screen: :tcal} = st, scr), do: go(leave_calibration(st), scr)

  defp go(%{screen: :agenda} = st, scr) when scr != :agenda do
    AgendaScreen.stop(st.agenda)
    go(Map.delete(%{st | screen: :calendar}, :agenda), scr)
  end

  defp go(%{screen: :demo} = st, scr) when scr != :demo do
    Native.stop_moving_icons()

    # デモ(NIF が CPU を占有)の間は BT ストリームの先行量を増やしていたので戻す
    Audio.demo_mode(false)
    go(%{st | screen: :home}, scr)
  end

  # パパパの二重唱から出るときは、音を止めて先行量を戻す
  defp go(%{screen: :papapa} = st, scr) when scr != :papapa do
    Audio.stop_file()
    Audio.demo_mode(false)
    go(%{st | screen: :home, papa: nil}, scr)
  end

  # フライトデモから出る(描画ループは :flight_tick が screen を見て止まる)
  defp go(%{screen: :flight} = st, scr) when scr != :flight,
    do: go(%{st | screen: :home, flight: nil}, scr)

  defp go(%{screen: :camera} = st, scr) when scr != :camera do
    CameraMonitor.disable()
    go(%{st | screen: :home}, scr)
  end

  # MIDI の再生位置を保ったまま電池画面へ移る。再生 Port は Kiosk の所有のまま。
  defp go(%{screen: :anim, anim: %{mod: MidiDemo}} = st, :battery) do
    anim = st.anim
    st = st |> Map.put(:anim, nil) |> Map.put(:bg_anim, anim) |> Map.put(:screen, :home)
    go(st, :battery)
  end

  # 電池画面からデモタブへ戻ると、同じ MIDI 表示を再開する。
  defp go(%{screen: :battery, bg_anim: %{mod: m, s: s}} = st, :demo_menu) do
    s = if function_exported?(m, :resume, 1), do: m.resume(s), else: s

    st =
      st |> Map.put(:screen, :anim) |> Map.put(:anim, %{mod: m, s: s}) |> Map.put(:bg_anim, nil)

    paint(st)
    st = schedule_frame(st, :anim_tick, 0)
    {:noreply, st}
  end

  defp go(%{bg_anim: %{mod: _m, s: _s}} = st, scr) when scr != :battery,
    do: go(stop_background_anim(st), scr)

  defp go(%{screen: :anim, anim: %{mod: HandwriteDemo, s: %{embed: true} = hw}} = st, :demo_menu) do
    w = WordDemo.insert(st.word, HandwriteDemo.result(hw))
    next = %{st | screen: :word, anim: nil}
    if w == st.word, do: repaint(next), else: word_result(next, w)
  end

  defp go(%{screen: :anim, anim: %{mod: MemoDemo, s: %{date: date}}} = st, :demo_menu) do
    calendar = st.calendar |> Map.put(:date, date) |> calendar_marks(nil)
    go(%{st | screen: :home, anim: nil, calendar: calendar}, :calendar)
  end

  defp go(%{screen: :anim, anim: %{mod: m, s: s}} = st, scr) when scr != :anim do
    if function_exported?(m, :stop, 1), do: m.stop(s)
    go(%{st | screen: :home, anim: nil}, scr)
  end

  defp go(%{screen: :video} = st, scr) when scr != :video, do: go(video_stop(st), scr)

  defp go(st, :demo) do
    Audio.demo_mode(true)
    Native.start_moving_icons()
    {:noreply, %{st | screen: :demo}}
  end

  defp go(st, :camera) do
    st = %{st | screen: :camera}
    paint(st)
    CameraMonitor.enable()
    {:noreply, st}
  end

  defp go(st, scr) do
    st = %{st | screen: scr}
    paint(st)
    {:noreply, st}
  end

  # 画面全体を 1 コマンド列に組み立てて 1 回で描画
  defp paint(%{standby: %{mode: :standby}}), do: :ok

  defp paint(st) do
    HelloKioskBrain.InputLag.begin_paint()

    try do
      # 時報デモ中(TimeSignal.demo/2)は、どの画面でもずらした時計を大きく表示して、音との同期を見て判断できるようにする
      case HelloKioskBrain.TimeSignal.demo_clock() do
        {:ok, d} -> Native.render([Draw.clear(@bg), demo_clock_screen(d)])
        _ -> paint_screen(st)
      end
    after
      HelloKioskBrain.InputLag.painted()
    end
  end

  # ホームの上段中央だけを更新する。電池とネットワークは次の秒更新で反映する。
  defp paint_wake_clock(st) do
    if HelloKioskBrain.TimeSignal.demo_clock() == nil do
      Native.render([Draw.rect(div(@w, 2) - 100, 0, 200, 20, @panel), header_clock()])
    else
      paint(st)
    end
  end

  defp paint_header_only(st) do
    if HelloKioskBrain.TimeSignal.demo_clock() != nil do
      paint(st)
    else
      title =
        case st.screen do
          :home -> "Nerves on Brain"
          :spare2 -> "音声デモ"
          :touch -> "タッチ/キー"
          :settings -> "設定"
          :fw -> "ファームウェアの更新"
          :demo_menu -> "デモ"
          :battery -> "電池"
        end

      Native.render(header(title))
    end
  end

  defp check_input(st, nil), do: st
  defp check_input(st, event), do: %{st | checks: MapSet.put(st.checks, event)}

  defp paint_screen(%{screen: :diagnostics} = st) do
    Native.render([
      Draw.clear(@bg),
      header("本体診断"),
      HelloKioskBrain.DeviceChecks.draw(st.checks, st.responses)
    ])
  end

  defp paint_screen(st) do
    case st.screen do
      :confirm_off ->
        Native.render([Draw.clear(@bg), confirm_off()])

      :confirm_reboot ->
        Native.render([Draw.clear(@bg), confirm_reboot()])

      :rebooting ->
        Native.render([
          Draw.clear(@bg),
          Draw.text(div(@w, 2), div(@h, 2), :mc, :jp32, @fg, "再起動します…")
        ])

      :fw_rollback_confirm ->
        Native.render([Draw.clear(@bg), firmware_rollback_confirm_screen()])

      :powering_off ->
        Native.render([Draw.clear(@bg), powering_off()])

      :needs_unplug ->
        Native.render([Draw.clear(@bg), needs_unplug()])

      :usb_dialog ->
        Native.render([Draw.clear(@bg), usb_dialog(st)])

      :usb_result ->
        Native.render([Draw.clear(@bg), usb_result(st)])

      :vol_dialog ->
        Native.render([Draw.clear(@bg), vol_dialog()])

      :bl_dialog ->
        Native.render([Draw.clear(@bg), bl_dialog()])

      :dim_dialog ->
        Native.render([Draw.clear(@bg), dim_dialog()])

      :stb_dialog ->
        Native.render([Draw.clear(@bg), stb_dialog()])

      :chg_dialog ->
        Native.render([Draw.clear(@bg), chg_dialog()])

      :clock_dialog ->
        Native.render([Draw.clear(@bg), clock_dialog(st)])

      :wifi_dialog ->
        Native.render([Draw.clear(@bg), wifi_dialog(st)])

      :serial_dialog ->
        Native.render([Draw.clear(@bg), serial_dialog(st)])

      :tcal ->
        Native.render([Draw.clear(@bg), tcal_screen(st)])

      :camera_dialog ->
        Native.render([Draw.clear(@bg), camera_dialog(st)])

      :wifi_list ->
        Native.render([Draw.clear(@bg), wifi_list(st)])

      :wifi_del_confirm ->
        Native.render([Draw.clear(@bg), wifi_del_confirm(st)])

      :papapa ->
        Native.render(PapapaDemo.full(PapapaDemo.idle_parts(), %{nervous: true, wob: 0}))

      :credits ->
        Native.render([Draw.clear(@bg), credits_screen()])

      :flight ->
        Native.render(FlightDemo.full(st.flight.sim))

      :word ->
        Native.render(WordDemo.full(st.word))

      :agenda ->
        Native.render(AgendaScreen.full(st.agenda))

      :calendar ->
        Native.render(CalendarDemo.full(st.calendar, st.calendar_ntp))

      :anim ->
        Native.render(st.anim.mod.full(st.anim.s))

      screen ->
        body =
          case screen do
            :home ->
              home(st)

            :touch ->
              touch(st)

            :demo ->
              []

            :video ->
              []

            :spare1 ->
              sensor_screen()

            :spare2 ->
              voice_screen(st)

            :camera ->
              camera_screen()

            :settings ->
              settings_screen(st)

            :fw ->
              firmware_update_screen()

            :demo_menu ->
              demo_menu(st)

            :battery ->
              [header("電池"), HelloKioskBrain.BatteryScreen.render(st.bat, safe_battery())]
          end

        Native.render([Draw.clear(@bg), body, tabs(st)])
    end
  end

  defp camera_screen do
    {title, instructions} =
      if CameraMonitor.status().snapshot_url do
        {"カメラに接続中…", "タッチまたはキー入力で戻ります"}
      else
        {"カメラが設定されていません", "設定画面から snapshot URL を登録してください"}
      end

    [
      header("ネットワークカメラ"),
      Draw.text(div(@w, 2), 190, :mc, :jp28, @accent, title),
      Draw.text(div(@w, 2), 245, :mc, :jp20, @fg, instructions)
    ]
  end

  defp confirm_off do
    {yx, yy, yw, yh} = @off_yes
    {rx, ry, rw, rh} = @off_reboot
    {nx, ny, nw, nh} = @off_no

    [
      Draw.text(div(@w, 2), 180, :mc, :jp32, @fg, "電源を切りますか?"),
      Draw.text(div(@w, 2), 240, :mc, :jp20, @dim, "「切る」で電源が切れます。「再起動」は確認のあと再起動します"),
      Draw.rect(yx, yy, yw, yh, @warn),
      Draw.text(yx + div(yw, 2), yy + div(yh, 2), :mc, :jp24, @bg, "切る"),
      Draw.rect(rx, ry, rw, rh, @accent),
      Draw.text(rx + div(rw, 2), ry + div(rh, 2), :mc, :jp24, @bg, "再起動"),
      Draw.rect(nx, ny, nw, nh, @tab_off),
      Draw.text(nx + div(nw, 2), ny + div(nh, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  defp confirm_reboot do
    {yx, yy, yw, yh} = @confirm_yes
    {nx, ny, nw, nh} = @confirm_no

    [
      Draw.text(div(@w, 2), 180, :mc, :jp32, @fg, "再起動しますか?"),
      Draw.text(div(@w, 2), 240, :mc, :jp20, @dim, "「再起動する」を押すと再起動します(約 1 分)"),
      Draw.rect(yx, yy, yw, yh, @accent),
      Draw.text(yx + div(yw, 2), yy + div(yh, 2), :mc, :jp24, @bg, "再起動する"),
      Draw.rect(nx, ny, nw, nh, @tab_off),
      Draw.text(nx + div(nw, 2), ny + div(nh, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  defp header(title, power \\ power_state()) do
    {bat, bcol} = battery_label(power)
    m = ip_map()
    wired = m["eth0"] || m["usb0"]
    wifi = m["wlan0"]
    {wifi_txt, wifi_col} = wifi_label(wifi)

    [
      Draw.rect(0, 0, @w, 40, @panel),
      # 左端: 機種名(固定)→ 画面タイトル
      Draw.text(12, 20, :ml, :jp24, @fg, model_name()),
      Draw.text(@title_x, 20, :ml, :jp24, @accent, title),
      # 上段: 時計(中央)・電池(右)
      header_clock(),
      Draw.text(@w - 12, 12, :mr, :jp16, bcol, bat),
      # 下段: 有線 LAN / WiFi の取得 IP(取得済=緑・未取得=グレー)
      Draw.text(@w - 285, 28, :mr, :jp16, net_col(wired), "有線 " <> (wired || "なし")),
      Draw.text(@w - 12, 28, :mr, :jp16, wifi_col, "WiFi " <> wifi_txt)
    ]
  end

  defp wifi_label(nil) do
    case HelloKioskBrain.WifiWatch.display() do
      {:off, _} -> {"無効", @dim}
      {:no_ip, _} -> {"IP取得中…", @warn}
      {:no_link, _} -> {"未接続", @warn}
      {:no_dongle, _} -> {"ドングルなし", @warn}
      {:ok, _} -> {"接続済み", @ok}
    end
  end

  defp wifi_label(ip), do: {wifi_text(ip), @ok}

  defp wifi_text(ip) do
    case wifi_rssi() do
      nil -> ip
      dbm -> "#{ip} (#{dbm}dBm)"
    end
  end

  # /proc/net/wireless: "wlan0: 0000   58.  -52.  -256 ..." → 3 つ目の数値(level)が dBm。
  # 毎秒の再描画で読んでも軽量だが、フォーマット違い・未関連付けでは nil。
  defp wifi_rssi do
    with {:ok, txt} <- File.read("/proc/net/wireless"),
         [line | _] <- txt |> String.split("\n") |> Enum.filter(&String.contains?(&1, "wlan0:")),
         [_, _status, _link, level | _] <- line |> String.split(~r/[\s:]+/, trim: true),
         {v, _} <- level |> String.trim_trailing(".") |> Integer.parse() do
      if v < 0, do: v, else: v - 256
    else
      _ -> nil
    end
  end

  defp net_col(nil), do: @dim
  defp net_col(_), do: @ok

  # --- 機種の自動認識 ---------------------------------------------------------
  # Brain ファームは自機種名の実行ファイル(例 PW-SH6 → edsh6exe.bin)しか起動しない。その中身は
  # U-Boot で `fdt_file=imx28-pwsh6.dtb` を内蔵しているため、Linux が受け取る DTB の model 文字列
  # ("SHARP Brain PW-SH6")は Brain ファーム自身の機種判定の結果になる。→ /proc/device-tree/model で確定できる。
  # 読取結果は persistent_term に保持(ヘッダは毎秒描き直すため)。

  @doc "DTB の model 文字列(例 \"SHARP Brain PW-SH6\")。読めなければ nil。"
  def dt_model do
    case :persistent_term.get({__MODULE__, :dt_model}, :unset) do
      :unset ->
        m =
          case File.read("/proc/device-tree/model") do
            {:ok, s} -> s |> String.trim_trailing(<<0>>) |> String.trim()
            _ -> nil
          end

        m = if m in [nil, ""], do: nil, else: m
        :persistent_term.put({__MODULE__, :dt_model}, m)
        m

      m ->
        m
    end
  end

  @doc "ヘッダ用の短い機種名(例 \"PW-SH6\")。DTB の model から末尾の語を取る。"
  def model_name do
    case dt_model() do
      nil -> @model_fallback
      m -> m |> String.split() |> List.last()
    end
  end

  # JST(UTC+9)の日付・時刻。時計が未設定(1970 年起点など)ならグレー表示。
  defp header_clock do
    {clock, color} = clock_label()
    Draw.text(div(@w, 2), 12, :mc, :jp16, color, clock)
  end

  defp clock_label do
    case HelloKioskBrain.BrainClock.local_time() do
      nil ->
        {"時刻未設定", @dim}

      {date, _} = jst ->
        wd = Enum.at(~w(月 火 水 木 金 土 日), :calendar.day_of_the_week(date) - 1)
        ndt = NaiveDateTime.from_erl!(jst)

        {Calendar.strftime(ndt, "%Y-%m-%d") <> "(#{wd}) " <> Calendar.strftime(ndt, "%H:%M:%S"),
         @fg}
    end
  end

  defp home(st) do
    {mem, up, load} = sys_dynamic()

    # 左: システム情報 / 右: サブシステム状態。ラベルと値を 2 列で整列。
    sysinfo = [
      {"モデル", dt_model() || "SHARP Brain (不明)", @fg},
      soc_row(),
      {"カーネル", kernel_str(), @fg},
      {"ランタイム", "OTP #{:erlang.system_info(:otp_release)} / Elixir #{System.version()}", @fg},
      {"メモリ", mem, @fg},
      {"稼働", up, @fg},
      {"負荷", load, @fg},
      # USB0 の役割(DTB で決まる): HOST=ハブ経由で LAN/WiFi/BT/オーディオ、NCM=母艦と USB ガジェット直結
      usb_role_row()
    ]

    power = power_state()
    {psrc, pval, pcol} = power_status(power)

    status = [
      # 値は明るさの段階(行全体がボタン: 枠は bl_row_button、タップで明るさダイアログ)
      {"ディスプレイ", backlight_label(), @ok},
      {"タッチ", "OK", @ok},
      {"キーボード", "OK", @ok},
      {"ネットワーク", "OK", @ok},
      # オーディオ = USB オーディオ(UAC)の有無で判定。本体スピーカー経路は保留(提案書 20260909)。
      audio_status(),
      # BLE = USB ドングル(hci0)の有無 → スキャン開始済みなら受信センサ数
      ble_status(),
      {psrc, pval, pcol}
    ]

    [
      header("Nerves on Brain", power),
      Draw.text(50, 62, :ml, :jp24, @accent, "システム情報"),
      Draw.text(490, 62, :mr, :jp16, @dim, "機体 " <> Map.get(st, :unit_name, "未設定")),
      Draw.line(50, 84, @w - 50, 84, @panel),
      Draw.text(520, 62, :ml, :jp24, @accent, "状態"),
      sysinfo
      |> Enum.with_index()
      |> Enum.map(fn {{label, value, col}, i} ->
        y = 108 + i * 42

        [
          Draw.text(50, y, :ml, :jp20, @dim, label),
          Draw.text(210, y, :ml, :jp20, col, value)
        ]
      end),
      # 右欄の最下段: ファームのバージョン(アプリ version + ビルド時の Git コミット)。値は長いので小さめの字で
      Draw.text(520, 108 + 7 * 42, :ml, :jp20, @dim, "ファーム"),
      Draw.text(720, 108 + 7 * 42, :ml, :jp16, @fg, HelloKioskBrain.Version.short()),
      # 「USB」行はボタン(タップで役割切替ダイアログ)。値の周りに枠と「▶」
      usb_row_button(),
      # 「オーディオ」行もボタン(タップで音量ダイアログ)
      vol_row_button(),
      # 「ディスプレイ」行もボタン(タップで明るさダイアログ)
      bl_row_button(),
      status
      |> Enum.with_index()
      |> Enum.map(fn {{label, value, col}, i} ->
        y = 108 + i * 42

        [
          Draw.text(520, y, :ml, :jp20, @dim, label),
          Draw.text(720, y, :ml, :jp20, col, value)
        ]
      end),
      # 「電源」行もボタン(タップで電池履歴)。値の描画後に重ねて右端に表示する。
      battery_row_button()
    ]
  end

  defp audio_status do
    cond do
      HelloKioskBrain.BtSpeaker.ready?() -> {"オーディオ", "BT OK", @ok}
      # 本体コーデック(ROHM BU26154)/ USB オーディオを出力先カードの種別で区別して表示
      match?(%{id: "BrainBU26154"}, Audio.current_card()) -> {"オーディオ", "本体 OK", @ok}
      Audio.output_label() -> {"オーディオ", "USB OK", @ok}
      true -> {"オーディオ", "なし", @dim}
    end
  end

  defp ble_status do
    cond do
      # BT スピーカー出力モードの機体: hci0 は bluetoothd 用(SwitchBot 受信はしない)
      HelloKioskBrain.BtSpeaker.configured?() ->
        case HelloKioskBrain.BtSpeaker.status() do
          :connected -> {"BT", "スピーカー接続", @ok}
          :unpaired -> {"BT", "ペアリング中", @warn}
          :disconnected -> {"BT", "スピーカー未接続", @warn}
          _ -> {"BT", "スタック起動待ち", @dim}
        end

      HelloKioskBrain.SwitchBotScanner.scanning?() ->
        s = HelloKioskBrain.SwitchBotScanner.get_sensors()
        n = length(s.meters) + Enum.count([s.pressure, s.contact, s.motion], &(not is_nil(&1)))
        {"BLE", "受信中 #{n}台", @ok}

      File.exists?("/sys/class/bluetooth/hci0") ->
        {"BLE", "初期化中", @warn}

      true ->
        {"BLE", "ドングルなし", @dim}
    end
  end

  # 稼働ごとに変化する情報(/proc から取得)。render 毎(1秒)に読むが軽量。
  defp sys_dynamic do
    {mem_used_mb(), uptime_str(), loadavg_str()}
  end

  # USB0 の動作モードを sysfs から判定して 1 行にする。
  #   HOST: /sys/bus/usb/devices/usb1(ルートハブ)がある → ハブ配下の機器数(ハブ自身を除く)を表示
  #   NCM : /sys/class/udc に UDC がある(peripheral DTB)→ usb0 の IP(ガジェット未リンクなら「リンク待ち」)
  #   両方あれば OTG。どちらも無ければ不明。
  defp usb_role_row do
    host? = File.exists?("/sys/bus/usb/devices/usb1")
    udc? = match?({:ok, [_ | _]}, File.ls("/sys/class/udc"))

    cond do
      host? and not udc? ->
        n = usb_device_count()
        {"USB", "HOST / 機器 #{n}台", if(n > 0, do: @ok, else: @warn)}

      udc? and not host? ->
        case ip_map()["usb0"] do
          nil -> {"USB", "NCM / リンク待ち", @warn}
          ip -> {"USB", "NCM / usb0 #{ip}", @ok}
        end

      host? and udc? ->
        {"USB", "OTG / HOST #{usb_device_count()}台 + NCM", @ok}

      true ->
        {"USB", "不明", @dim}
    end
  end

  # ルートハブ(usb1)配下の機器数。外付けハブ(bDeviceClass 09)は数えない。
  defp usb_device_count do
    Path.wildcard("/sys/bus/usb/devices/1-*/bDeviceClass")
    |> Enum.reject(fn p -> String.contains?(p, ":") end)
    |> Enum.count(fn p -> String.trim(File.read!(p)) != "09" end)
  rescue
    _ -> 0
  end

  # --- USB 役割(HOST / NCM)切替 ------------------------------------------------

  defp usb_row_button do
    {x, y, w, h} = @usb_row_btn

    [
      Draw.rframe(x, y, w, h, 8, @tab_off),
      Draw.text(x + w - 10, y + div(h, 2), :mr, :jp16, @accent, "切替 >")
    ]
  end

  defp bl_row_button do
    {x, y, w, h} = @bl_row_btn
    [Draw.rframe(x, y, w, h, 8, @tab_off)]
  end

  defp battery_row_button do
    {x, y, w, h} = @battery_row_btn

    [
      Draw.rframe(x, y, w, h, 8, @tab_off),
      Draw.text(x + w - 10, y + div(h, 2), :mr, :jp16, @accent, "履歴 >")
    ]
  end

  defp bl_step(st, d) do
    if HelloKioskBrain.Backlight.available?(),
      do: HelloKioskBrain.Backlight.set_level(HelloKioskBrain.Backlight.level() + d)

    Audio.touch()
    repaint(st)
  end

  defp bl_dialog do
    n = HelloKioskBrain.Backlight.level()

    [
      Draw.text(div(@w, 2), 54, :mc, :jp32, @fg, "画面の明るさ"),
      vol_gauge("明るさ", 134, @vol_minus, @vol_plus, n, true, HelloKioskBrain.Backlight.max()),
      Draw.text(div(@w, 2), 280, :mc, :jp16, @dim, "音量キー(+/-)でも調整できます"),
      Draw.rrect(
        elem(@vol_close, 0),
        elem(@vol_close, 1),
        elem(@vol_close, 2),
        elem(@vol_close, 3),
        10,
        @tab_off
      ),
      Draw.text(
        elem(@vol_close, 0) + div(elem(@vol_close, 2), 2),
        elem(@vol_close, 1) + div(elem(@vol_close, 3), 2),
        :mc,
        :jp24,
        @fg,
        "閉じる"
      )
    ]
  end

  defp dim_secs do
    case Mixer.get_setting(:bl_dim, 60) do
      seconds when seconds in @dim_steps -> seconds
      _ -> 60
    end
  end

  defp dim_label(0), do: "しない"
  defp dim_label(seconds), do: "#{seconds}秒"

  defp dim_btn_rect(index) do
    width = length(@dim_steps) * @dim_btn_w + (length(@dim_steps) - 1) * @dim_btn_gap
    x0 = div(@w - width, 2)
    {x0 + index * (@dim_btn_w + @dim_btn_gap), @dim_btn_y, @dim_btn_w, @dim_btn_h}
  end

  defp dim_set(st, seconds) do
    Mixer.put_setting(:bl_dim, seconds)
    standby = HelloKioskBrain.Standby.configure(st.standby, dim_ms: seconds * 1000)
    st = display_event(%{st | standby: standby}, :activity)
    Audio.touch()
    repaint(st)
  end

  defp dim_step(st, direction) do
    index = Enum.find_index(@dim_steps, &(&1 == dim_secs())) || 0
    next = Enum.at(@dim_steps, min(max(index + direction, 0), length(@dim_steps) - 1))
    dim_set(st, next)
  end

  defp dim_dialog do
    current = dim_secs()

    [
      Draw.text(div(@w, 2), 70, :mc, :jp28, @fg, "減光までの時間"),
      Enum.with_index(@dim_steps)
      |> Enum.map(fn {seconds, index} ->
        route_button(dim_btn_rect(index), dim_label(seconds), seconds == current)
      end),
      Draw.text(div(@w, 2), 242, :mc, :jp20, @fg, "操作がないまま選んだ時間がたつと画面を暗くします"),
      Draw.text(div(@w, 2), 280, :mc, :jp16, @dim, "自動 standby は無操作から120秒後です。タッチまたはキーで明るさを戻します"),
      Draw.text(div(@w, 2), 316, :mc, :jp16, @dim, "音量キー(+/-)でも選べます"),
      Draw.rrect(
        elem(@vol_close, 0),
        elem(@vol_close, 1),
        elem(@vol_close, 2),
        elem(@vol_close, 3),
        10,
        @tab_off
      ),
      Draw.text(
        elem(@vol_close, 0) + div(elem(@vol_close, 2), 2),
        elem(@vol_close, 1) + div(elem(@vol_close, 3), 2),
        :mc,
        :jp24,
        @fg,
        "閉じる"
      )
    ]
  end

  defp stb_lid?, do: Mixer.get_setting(:stb_lid, 1) == 1
  defp stb_touch?, do: Mixer.get_setting(:stb_touch, 1) == 1

  defp stb_toggle(st, key, default) do
    value = if Mixer.get_setting(key, default) == 1, do: 0, else: 1
    Mixer.put_setting(key, value)

    st =
      if key == :stb_lid do
        standby = HelloKioskBrain.Standby.configure(st.standby, lid_standby: value == 1)
        %{st | standby: standby}
      else
        st
      end

    st = display_event(st, :activity)
    Audio.touch()
    repaint(st)
  end

  defp stb_dialog do
    lid = stb_lid?()
    touch = stb_touch?()

    [
      Draw.text(div(@w, 2), 58, :mc, :jp28, @fg, "スタンバイ設定"),
      Draw.text(div(@w, 2), 96, :mc, :jp16, @dim, "電源ボタン短押しと無操作120秒で standby に入ります"),
      route_button(
        @stb_lid_toggle,
        "蓋を閉じたら自動で standby#{if(lid, do: "  ON", else: "  OFF")}",
        lid
      ),
      route_button(@stb_touch_toggle, "タッチで復帰#{if(touch, do: "  ON", else: "  OFF")}", touch),
      Draw.text(div(@w, 2), 316, :mc, :jp16, @dim, "蓋が開いている間はキー・電源ボタンで復帰します"),
      Draw.rrect(
        elem(@vol_close, 0),
        elem(@vol_close, 1),
        elem(@vol_close, 2),
        elem(@vol_close, 3),
        10,
        @tab_off
      ),
      Draw.text(
        elem(@vol_close, 0) + div(elem(@vol_close, 2), 2),
        elem(@vol_close, 1) + div(elem(@vol_close, 3), 2),
        :mc,
        :jp24,
        @fg,
        "閉じる"
      )
    ]
  end

  defp vol_row_button do
    {x, y, w, h} = @vol_row_btn
    [Draw.rframe(x, y, w, h, 8, @tab_off)]
  end

  # 出力先の切替(本体コーデックのみ)。切替後にタッチ音を鳴らして新しい出力先で聞こえることを確認できる。
  defp route_set(st, r) do
    if Mixer.controls() |> then(&(&1 != nil and Map.get(&1, :route, false))) do
      Mixer.set_route(r)
      Audio.touch()
    end

    repaint(st)
  end

  # 自動 = 本体優先、USB = USB オーディオ優先。切替後に新しい出力先でタッチ音を鳴らす。
  defp aout_set(st, mode) do
    Audio.set_out_mode(mode)
    Audio.touch()
    repaint(st)
  end

  defp route_button({x, y, w, h}, label, selected) do
    [
      Draw.rrect(x, y, w, h, 10, if(selected, do: @panel, else: @bg)),
      Draw.rframe(x, y, w, h, 10, if(selected, do: @accent, else: @tab_off)),
      Draw.text(
        x + div(w, 2),
        y + div(h, 2),
        :mc,
        :jp20,
        if(selected, do: @accent, else: @dim),
        label
      )
    ]
  end

  defp vol_step(st, kind, d) do
    n = Mixer.set(kind, Mixer.level(kind) + d)

    # 音量・マイク感度の変更時もタッチ音を鳴らす(スピーカー音量は聴感で確認できる。0 のときは鳴らさない)
    if kind == :mic or n > 0, do: Audio.touch()
    repaint(st)
  end

  defp vol_dialog do
    ctl = Mixer.controls()

    output_note =
      cond do
        ctl == nil -> "(音量は BT スピーカー本体で調整)"
        Audio.out_mode() == :usb and Audio.usb_card() == nil -> "(USB オーディオなし)"
        true -> ""
      end

    [
      Draw.text(div(@w, 2), 54, :mc, :jp32, @fg, "音量・マイク"),
      if(ctl != nil and Map.get(ctl, :route, false),
        do: [
          route_button(@route_spk, "スピーカー", Mixer.route() == :speaker),
          route_button(@route_hp, "ヘッドフォン", Mixer.route() == :headphone)
        ],
        else: []
      ),
      Draw.text(
        div(@w, 2),
        100,
        :mc,
        :jp16,
        @dim,
        "出力: #{Audio.output_label() || "なし"}" <> output_note
      ),
      route_button(@aout_auto, "自動(本体優先)", Audio.out_mode() == :auto),
      route_button(@aout_usb, "USB", Audio.out_mode() == :usb),
      vol_gauge("スピーカー", 134, @vol_minus, @vol_plus, Mixer.level(:vol), ctl != nil),
      vol_gauge("マイク", 254, @mic_minus, @mic_plus, Mixer.level(:mic), ctl != nil),
      Draw.rrect(
        elem(@vol_close, 0),
        elem(@vol_close, 1),
        elem(@vol_close, 2),
        elem(@vol_close, 3),
        10,
        @tab_off
      ),
      Draw.text(
        elem(@vol_close, 0) + div(elem(@vol_close, 2), 2),
        elem(@vol_close, 1) + div(elem(@vol_close, 3), 2),
        :mc,
        :jp24,
        @fg,
        "閉じる"
      )
    ]
  end

  # [-] ■■■■■□□□□□ [+] と段階表示
  defp vol_gauge(label, ty, {mx, my, mw, mh}, {px, py, pw, ph}, n, enabled, total \\ 10) do
    col = if enabled, do: @accent, else: @dim
    gx = mx + mw + 24
    gw = px - 24 - gx
    cell = div(gw, total)

    [
      Draw.text(div(@w, 2), ty, :mc, :jp20, @fg, "#{label}  #{n} / #{total}"),
      Draw.rrect(mx, my, mw, mh, 10, @tab_off),
      Draw.text(mx + div(mw, 2), my + div(mh, 2), :mc, :jp32, @fg, "-"),
      Draw.rrect(px, py, pw, ph, 10, @tab_off),
      Draw.text(px + div(pw, 2), py + div(ph, 2), :mc, :jp32, @fg, "+"),
      for i <- 0..(total - 1) do
        Draw.rrect(gx + i * cell, my + 10, cell - 6, mh - 20, 4, if(i < n, do: col, else: @panel))
      end
    ]
  end

  defp repaint(st) do
    paint(st)
    {:noreply, st}
  end

  defp usb_switch(%{usb_sel: sel} = st) do
    Audio.touch()

    case UsbMode.switch_and_reboot(sel) do
      :ok ->
        repaint(%{st | screen: :usb_result, usb_msg: {:ok, sel}})

      {:error, reason} ->
        repaint(%{st | screen: :usb_result, usb_msg: {:error, reason}})
    end
  end

  defp usb_mode_name(:host), do: "HOST"
  defp usb_mode_name(:ncm), do: "NCM"
  defp usb_mode_name(:otg), do: "OTG"
  defp usb_mode_name(_), do: "不明"

  defp usb_dialog(st) do
    cur = UsbMode.current()
    supported = UsbMode.supported?()

    [
      Draw.text(div(@w, 2), 60, :mc, :jp32, @fg, "USB の役割を切り替え"),
      Draw.text(
        div(@w, 2),
        104,
        :mc,
        :jp20,
        @dim,
        "現在: #{usb_mode_name(cur)}  (#{if supported, do: "選んで「リブート実行」", else: "USB モード変更は未対応"})"
      ),
      usb_option(
        @usb_opt_host,
        "HOST",
        "ハブ経由: LAN / WiFi / BLE / 音声",
        st.usb_sel == :host,
        cur == :host
      ),
      usb_option(@usb_opt_ncm, "NCM", "母艦と直結: usb0 10.42.0.2", st.usb_sel == :ncm, cur == :ncm),
      Draw.text(div(@w, 2), 290, :mc, :jp16, @dim, "Nerves System の brain-usb-mode で切り替えて再起動します"),
      usb_button(
        @usb_go,
        "リブート実行",
        if(supported, do: @warn, else: @tab_off),
        if(supported, do: @bg, else: @dim)
      ),
      usb_button(@usb_cancel, "キャンセル", @tab_off, @fg)
    ]
  end

  defp usb_option({x, y, w, h}, title, sub, selected, current) do
    [
      Draw.rrect(x, y, w, h, 12, if(selected, do: @panel, else: @bg)),
      Draw.rframe(x, y, w, h, 12, if(selected, do: @accent, else: @tab_off)),
      Draw.text(
        x + div(w, 2),
        y + 34,
        :mc,
        :jp32,
        if(selected, do: @accent, else: @fg),
        title <> if(current, do: " (現在)", else: "")
      ),
      Draw.text(x + div(w, 2), y + 80, :mc, :jp16, @dim, sub)
    ]
  end

  defp usb_button({x, y, w, h}, label, bg, fg) do
    [
      Draw.rrect(x, y, w, h, 10, bg),
      Draw.text(x + div(w, 2), y + div(h, 2), :mc, :jp24, fg, label)
    ]
  end

  defp usb_result(%{usb_msg: {:ok, sel}}) do
    [
      Draw.text(div(@w, 2), 200, :mc, :jp32, @ok, "#{usb_mode_name(sel)} に切り替えました"),
      Draw.text(div(@w, 2), 250, :mc, :jp20, @fg, "再起動します…")
    ]
  end

  defp usb_result(%{usb_msg: {:error, reason}}) do
    [
      Draw.text(div(@w, 2), 190, :mc, :jp32, @warn, "切り替えに失敗しました"),
      Draw.text(div(@w, 2), 240, :mc, :jp16, @fg, String.slice(inspect(reason), 0, 70)),
      Draw.text(div(@w, 2), 300, :mc, :jp20, @dim, "タップでホームへ戻る(DTB は変更されていません)")
    ]
  end

  defp usb_result(_), do: []

  defp kernel_str do
    case File.read("/proc/version") do
      {:ok, s} ->
        case Regex.run(~r/Linux version (\S+)/, s) do
          [_, v] -> "Linux " <> (v |> String.split("-") |> hd())
          _ -> "Linux"
        end

      _ ->
        "Linux"
    end
  end

  # ホーム画面の「メモリ」表示。書式は "使用量 / 総量 MB"。
  # 左 = MemTotal - MemAvailable(実使用、MemAvailable 基準の空きを差し引いた値)、
  # 右 = MemTotal(カーネル予約後の総 RAM。128MiB 機で約 112MB)。
  # 例: "38 / 112 MB" は「38MB 使用・空き約 74MB」。左は空きではなく使用量。
  defp mem_used_mb do
    with {:ok, s} <- File.read("/proc/meminfo"),
         %{"MemTotal" => total, "MemAvailable" => avail} <- parse_meminfo(s) do
      "#{div(total - avail, 1024)} / #{div(total, 1024)} MB"
    else
      _ -> "N/A"
    end
  end

  defp parse_meminfo(s) do
    for line <- String.split(s, "\n"), into: %{} do
      case Regex.run(~r/^(\w+):\s+(\d+)/, line) do
        [_, k, v] -> {k, String.to_integer(v)}
        _ -> {"", 0}
      end
    end
  end

  defp uptime_str do
    case File.read("/proc/uptime") do
      {:ok, s} ->
        secs = s |> String.split() |> hd() |> String.to_float() |> trunc()
        h = div(secs, 3600)
        m = div(rem(secs, 3600), 60)
        if h > 0, do: "#{h}時間#{m}分", else: "#{m}分#{rem(secs, 60)}秒"

      _ ->
        "N/A"
    end
  end

  defp loadavg_str do
    case File.read("/proc/loadavg") do
      {:ok, s} -> s |> String.split() |> Enum.take(3) |> Enum.join(" ")
      _ -> "N/A"
    end
  end

  # 電源の状態(ホームの「電源」行とヘッダの電池表示で共通):
  #   :battery 電池駆動(5V なし) / :supply 5V 給電あり
  # 5V の有無だけを表示し、充電状態は推定しない。
  defp power_state do
    case safe_battery() do
      %{mv: mv, on_5v: on} when is_integer(mv) ->
        case on do
          true -> {:supply, HelloKioskBrain.Battery.percent_for(mv, :rest)}
          false -> {:battery, HelloKioskBrain.Battery.percent_for(mv, :loaded)}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # SoC の行: チップ名 + CPU(ダイ)温度。80 ℃ 以上は警告色(i.MX28 の動作上限は 85 ℃ 前後)。
  defp backlight_label do
    if HelloKioskBrain.Backlight.available?(),
      do: "明るさ #{HelloKioskBrain.Backlight.level()}/#{HelloKioskBrain.Backlight.max()}",
      else: "調光未対応"
  end

  defp soc_row do
    case HelloKioskBrain.Battery.cpu_temp_c() do
      t when is_float(t) ->
        {"SoC", "i.MX283 (ARMv5)  #{round(t)}℃", if(t >= 80, do: @warn, else: @fg)}

      _ ->
        {"SoC", "i.MX283 (ARMv5)", @fg}
    end
  end

  defp power_status(power) do
    case power do
      {state, p} ->
        text =
          case state do
            :battery -> "電池 約#{p}%"
            :supply -> "給電 約#{p}%"
          end

        {"電源", text, if(state == :battery, do: @fg, else: @ok)}

      _ ->
        {"電源", "N/A", @dim}
    end
  end

  # --- 設定画面と時計ダイアログ ---

  defp layout(st), do: SettingsRows.layout(st.set_top, Charger.control_available?())

  defp set_scroll(st, d) do
    top = SettingsRows.layout(st.set_top + d, Charger.control_available?()).top
    if top == st.set_top, do: {:noreply, st}, else: repaint(%{st | set_top: top, set_msg: nil})
  end

  defp settings_touch(st, x, y) do
    cond do
      in_rect?(x, y, @set_up) ->
        set_scroll(st, -1)

      in_rect?(x, y, @set_down) ->
        set_scroll(st, 1)

      hit = Enum.find(layout(st).rows, fn {_, r} -> in_rect?(x, y, r) end) ->
        Audio.touch()
        open_setting(%{st | set_msg: nil}, elem(hit, 0))

      true ->
        {:noreply, st}
    end
  end

  defp open_setting(st, :clock),
    do: repaint(%{st | screen: :clock_dialog, clock_edit: clock_edit_now()})

  defp open_setting(st, :wifi), do: go(st, :wifi_list)
  defp open_setting(st, :cam), do: camera_url_open(st)
  defp open_setting(st, :chg), do: go(st, :chg_dialog)
  defp open_setting(st, :dim), do: go(st, :dim_dialog)
  defp open_setting(st, :stb), do: go(st, :stb_dialog)
  defp open_setting(st, :fw), do: go(st, :fw)
  defp open_setting(st, :serial), do: serial_open(st)
  defp open_setting(st, :tcal), do: tcal_open(st)

  defp open_setting(st, :net) do
    case NetMode.set(NetMode.next_mode(NetMode.mode())) do
      :ok ->
        repaint(%{st | set_msg: nil})

      {:error, :busy} ->
        repaint(%{st | set_msg: {:error, "接続モードを変更中です"}})

      {:error, reason} ->
        repaint(%{st | set_msg: {:error, "接続モードを変更できません: #{inspect(reason)}"}})
    end
  end

  defp tcal_open(st), do: repaint(%{st | screen: :tcal, tcal: %{stage: :menu}, set_msg: nil})

  defp tcal_start(st) do
    ref = make_ref()
    Input.raw_mode(ref)
    repaint(%{st | tcal: %{stage: :points, ref: ref, i: 0, samples: []}})
  end

  defp tcal_sample(st, %{stage: :points} = t, x, y) do
    samples = t.samples ++ [{x, y}]
    Audio.touch()

    if length(samples) < length(TouchCal.targets()) do
      repaint(%{st | tcal: %{t | samples: samples, i: t.i + 1}})
    else
      case TouchCal.solve(samples) do
        {:ok, cal, error} ->
          ref = make_ref()
          Input.raw_mode(ref)
          Process.send_after(self(), {:tcal_tick, ref}, 1000)

          repaint(%{
            st
            | tcal: %{
                stage: :confirm,
                ref: ref,
                new: cal,
                resid: error,
                left: @tcal_secs,
                deadline: System.monotonic_time(:millisecond) + @tcal_secs * 1000
              }
          })

        {:error, why} ->
          Input.raw_mode(nil)
          msg = if why == :scatter, do: "押した位置のずれが 15 点を超えています", else: "校正値が範囲外です"
          repaint(%{st | tcal: %{stage: :fail, msg: msg}})
      end
    end
  end

  # 確認ボタンの判定にだけ新しい値を使う。期限内に押せた場合だけ永続化する。
  defp tcal_sample(st, %{stage: :confirm} = t, x, y) do
    {px, py} = TouchCal.to_screen(t.new, x, y)

    cond do
      System.monotonic_time(:millisecond) >= t.deadline or in_rect?(px, py, @tcal_undo) ->
        tcal_cancel(st)

      in_rect?(px, py, @tcal_ok) ->
        tcal_save(st, TouchCal.save(t.new, t.resid), t.new, "校正を保存しました（ずれ最大 #{t.resid} 点）")

      true ->
        {:noreply, st}
    end
  end

  defp tcal_reset(st), do: tcal_save(st, TouchCal.reset(), Input.default_cal(), "校正を初期値に戻しました")

  defp tcal_save(st, :ok, cal, msg) do
    Input.set_cal(cal)
    go(%{st | set_msg: {:ok, msg}}, :settings)
  end

  defp tcal_save(st, _, _, _), do: go(%{st | set_msg: {:error, "校正を保存できませんでした"}}, :settings)
  defp tcal_cancel(st), do: go(%{st | set_msg: {:ok, "校正を取り消しました"}}, :settings)

  defp leave_calibration(%{screen: :tcal} = st) do
    Input.raw_mode(nil)
    %{st | screen: :settings, tcal: nil}
  end

  defp leave_calibration(st), do: st

  defp tcal_cal_text({x0, x1, y0, y1}), do: "横 #{x0}〜#{x1} ・ 縦 #{y0}〜#{y1}"

  defp tcal_btn({x, y, w, h}, label, bg, fg, font \\ :jp20) do
    [
      Draw.rrect(x, y, w, h, 10, bg),
      Draw.text(x + div(w, 2), y + div(h, 2), :mc, font, fg, label)
    ]
  end

  defp tcal_countdown(t) do
    [
      Draw.rect(0, 196, @w, 40, @bg),
      Draw.text(div(@w, 2), 216, :mc, :jp20, @accent, "あと #{t.left} 秒で、元の値に戻します")
    ]
  end

  defp tcal_screen(st) do
    case Map.get(st, :tcal) do
      %{stage: :points, i: i} ->
        targets = HelloKioskBrain.TouchCal.targets()
        {x, y} = Enum.at(targets, i)

        [
          Draw.text(
            div(@w, 2),
            190,
            :mc,
            :jp24,
            @fg,
            "#{i + 1} / #{length(targets)}  赤い十字の中心を、押して離してください"
          ),
          Draw.text(div(@w, 2), 226, :mc, :jp16, @dim, "タッチペンで、少し長めに押すと正確です"),
          Draw.text(div(@w, 2), 290, :mc, :jp16, @dim, "やめるときは、どれかキーを押してください(元のまま戻ります)"),
          Draw.line(x - 22, y, x + 22, y, @warn),
          Draw.line(x, y - 22, x, y + 22, @warn),
          Draw.circle(x, y, 10, @warn)
        ]

      %{stage: :fail, msg: msg} ->
        [
          Draw.text(div(@w, 2), 150, :mc, :jp24, @warn, "校正できませんでした"),
          Draw.text(div(@w, 2), 200, :mc, :jp20, @fg, msg),
          Draw.text(div(@w, 2), 250, :mc, :jp20, @fg, "タッチの換算は、元のままです"),
          Draw.text(div(@w, 2), 320, :mc, :jp20, @accent, "画面を押すと、もう一度やり直します ・ キーを押すとやめます")
        ]

      %{stage: :confirm} = t ->
        [
          Draw.text(div(@w, 2), 60, :mc, :jp24, @accent, "校正の確認"),
          Draw.text(
            div(@w, 2),
            110,
            :mc,
            :jp20,
            @fg,
            "新しい値: " <> tcal_cal_text(t.new) <> " ・ ずれ最大 #{t.resid} 点"
          ),
          Draw.text(div(@w, 2), 150, :mc, :jp20, @fg, "下の「これで決定」を押せたら、保存します"),
          tcal_countdown(t),
          tcal_btn(@tcal_ok, "これで決定", @accent, @bg, :jp32),
          tcal_btn(@tcal_undo, "元に戻す", @tab_off, @fg)
        ]

      _ ->
        info = HelloKioskBrain.TouchCal.info()

        [
          Draw.text(div(@w, 2), 54, :mc, :jp32, @fg, "タッチパネルの校正"),
          Draw.text(60, 110, :ml, :jp20, @dim, "いまの値"),
          Draw.text(
            190,
            110,
            :ml,
            :jp20,
            if(info, do: @ok, else: @fg),
            tcal_cal_text(HelloKioskBrain.Input.cal()) <>
              if(info,
                do: "(#{String.slice(to_string(info.at), 0, 10)} に校正、ずれ最大 #{info.resid} 点)",
                else: "(初期値)"
              )
          ),
          Draw.text(60, 144, :ml, :jp20, @dim, "初期値"),
          Draw.text(
            190,
            144,
            :ml,
            :jp20,
            @dim,
            tcal_cal_text(HelloKioskBrain.Input.default_cal())
          ),
          Draw.text(60, 196, :ml, :jp20, @fg, "赤い十字が 5 か所に順に出ます。タッチペンで中心を押して離してください。"),
          Draw.text(60, 228, :ml, :jp20, @fg, "最後に「これで決定」を #{@tcal_secs} 秒以内に押せなければ、元の値に戻ります。"),
          Draw.text(60, 276, :ml, :jp16, @dim, "キー: 決定 = 始める ・ 削除 = 初期値に戻す ・ そのほか = 閉じる"),
          tcal_btn(@tcal_start, "校正を始める", @accent, @bg),
          tcal_btn(@tcal_reset, "初期値に戻す", @tab_off, if(info, do: @warn, else: @dim)),
          tcal_btn(@tcal_close, "閉じる", @tab_off, @fg)
        ]
    end
  end

  defp settings_screen(st) do
    %{rows: rows, top: top, count: n} = layout(st)

    [
      header("設定"),
      Draw.text(50, 62, :ml, :jp24, @accent, "設定"),
      Draw.line(50, 84, @w - 50, 84, @panel),
      if(Mixer.save_error(),
        do: Draw.text(825, 62, :mr, :jp20, @warn, "設定は一時反映のみ ・ タップで保存を再試行"),
        else:
          Draw.text(
            804,
            62,
            :mr,
            :jp16,
            @dim,
            "#{top + 1}〜#{top + @set_visible} / #{n} 行 ・ 右のボタンか上下の矢印キーで送る"
          )
      ),
      Enum.map(rows, fn {id, r} -> set_row(id, r, st) end),
      set_scroll_buttons(top, n),
      settings_msgs(st)
    ]
  end

  defp set_row(id, r, st) do
    {label, text, col, hint} =
      case id do
        :clock ->
          {"時計", elem(clock_label(), 0), @ok, "設定 >"}

        :wifi ->
          {"Wi-Fi", wifi_row_text(), @ok, "設定 >"}

        :net ->
          {"接続モード", NetMode.row_text(), @ok, "切替 >"}

        :chg ->
          {text, color} = chg_row_text()
          {"充電", text, color, "設定 >"}

        :dim ->
          seconds = dim_secs()

          {"減光", if(seconds == 0, do: "減光しない", else: "#{dim_label(seconds)} 後に減光"),
           if(seconds == 0, do: @dim, else: @ok), "設定 >"}

        :stb ->
          lid = if stb_lid?(), do: "蓋で standby", else: "蓋連動なし"
          touch = if stb_touch?(), do: "タッチ復帰 ON", else: "タッチ復帰 OFF"
          {"スタンバイ", "#{lid} ・ #{touch}", @ok, "設定 >"}

        :cam ->
          if is_binary(CameraMonitor.status().snapshot_url),
            do: {"カメラ", "snapshot URL 設定済み", @ok, "設定 >"},
            else: {"カメラ", "snapshot URL 未設定", @dim, "設定 >"}

        :fw ->
          {"ファームウェア", firmware_update_row_text(), @ok, "確認 >"}

        :serial ->
          {"シリアル", st.unit_name, @ok, "編集 >"}

        :tcal ->
          case TouchCal.info() do
            nil -> {"タッチ", "初期値（T キーでも開けます）", @dim, "校正 >"}
            info -> {"タッチ", "校正済み（#{info.at}、ずれ最大 #{info.resid} 点）", @ok, "校正 >"}
          end
      end

    set_line(label, text, col, hint, r)
  end

  defp set_line(label, text, col, hint, {x, y, w, h}) do
    [
      Draw.text(50, y + div(h, 2), :ml, :jp20, @dim, label),
      Draw.rframe(x, y, w, h, 8, @tab_off),
      Draw.text(x + 14, y + div(h, 2), :ml, :jp20, col, text),
      Draw.text(x + w - 10, y + div(h, 2), :mr, :jp16, @accent, hint)
    ]
  end

  defp set_scroll_buttons(_top, n) when n <= @set_visible, do: []

  defp set_scroll_buttons(top, n) do
    {ux, uy, uw, uh} = @set_up
    {dx, dy, dw, dh} = @set_down
    max_top = n - @set_visible
    up = top > 0
    down = top < max_top
    ty = uy + uh + 6
    th = dy - 6 - ty
    kh = max(div(th * @set_visible, n), 12)
    ky = ty + div((th - kh) * top, max_top)
    cx = ux + div(uw, 2)

    [
      Draw.rframe(ux, uy, uw, uh, 8, if(up, do: @accent, else: @tab_off)),
      Draw.tri(
        cx,
        uy + div(uh, 2) - 12,
        cx - 12,
        uy + div(uh, 2) + 10,
        cx + 12,
        uy + div(uh, 2) + 10,
        if(up, do: @accent, else: @tab_off)
      ),
      Draw.rframe(dx, dy, dw, dh, 8, if(down, do: @accent, else: @tab_off)),
      Draw.tri(
        cx,
        dy + div(dh, 2) + 12,
        cx - 12,
        dy + div(dh, 2) - 10,
        cx + 12,
        dy + div(dh, 2) - 10,
        if(down, do: @accent, else: @tab_off)
      ),
      Draw.rect(cx - 2, ty, 4, th, @panel),
      Draw.rect(cx - 4, ky, 8, kh, @dim)
    ]
  end

  @ser_max 24

  # いまの呼び名から始める(ファイルが無ければ空から)。本体のラベルは大文字が多いので、大文字で始める
  defp serial_open(st) do
    text = DeviceReport.custom_name() || ""

    repaint(
      Map.put(%{st | screen: :serial_dialog, set_msg: nil}, :ser, %{
        text: text,
        shift: true,
        sym: false,
        err: nil
      })
    )
  end

  # 大文字/小文字(A/a)は押すたびに切り替わり、そのまま続く(Wi-Fi の画面は 1 文字だけ)
  defp serial_press(st, action) do
    e = st.ser
    Audio.key()

    e =
      case action do
        {:char, c} ->
          if String.length(e.text) >= @ser_max,
            do: %{e | err: "#{@ser_max} 文字までです"},
            else: %{e | text: e.text <> c, err: nil}

        :bs ->
          %{e | text: String.slice(e.text, 0, max(String.length(e.text) - 1, 0)), err: nil}

        :clear ->
          %{e | text: "", err: nil}

        :shift ->
          if e.sym, do: e, else: %{e | shift: not e.shift}

        :mode ->
          %{e | sym: not e.sym}
      end

    st = Map.put(st, :ser, e)

    if action in [:shift, :mode] do
      repaint(st)
    else
      # 入力欄だけを描き直す(キーを押すたびに全面を描くと重い)
      Native.render(serial_top(e))
      {:noreply, st}
    end
  end

  # 保存: 前後の空白を取って /root/unit_name に 1 行で書く。空なら、ファイルを消して CPU の番号の表示に戻す

  defp serial_save(st) do
    case DeviceReport.save_name(st.ser.text) do
      :ok ->
        go(
          %{
            st
            | unit_name: DeviceReport.custom_name() || DeviceReport.cpu_serial(),
              ser: nil,
              set_msg: {:ok, "機体の呼び名を更新しました"}
          },
          :settings
        )

      {:error, reason} ->
        msg =
          if reason == :invalid,
            do: "文字・数字・空白と _ . - が使えます",
            else: "保存できませんでした（#{inspect(reason)}）"

        repaint(%{st | ser: %{st.ser | err: msg}})
    end
  end

  defp serial_top(e) do
    {x, y, w, h} = @wf_ssid_box
    {_, hy, _, hh} = @wf_pw_box

    [
      Draw.rect(0, 0, @w, hy + hh + 4, @bg),
      Draw.text(17, 17, :ml, :jp20, @accent, "シリアル(機体の呼び名)の編集"),
      Draw.text(@w - 17, 17, :mr, :jp16, @dim, "#{String.length(e.text)} / #{@ser_max} 文字"),
      wf_field({x, y, w, h}, "呼び名", e.text, true),
      if(e.err,
        do: Draw.text(17, hy + div(hh, 2), :ml, :jp16, @warn, e.err),
        else:
          Draw.text(
            17,
            hy + div(hh, 2),
            :ml,
            :jp16,
            @dim,
            "本体のラベルの番号など。空で保存すると CPU の番号(#{DeviceReport.cpu_serial()})に戻ります"
          )
      )
    ]
  end

  defp serial_dialog(st) do
    e = st.ser

    keys = keyboard(%{wf: e})
    {sx, sy, sw, sh} = @wf_show
    {ax, ay, aw, ah} = @wf_save
    {cx, cy, cw, ch} = @wf_cancel

    [
      serial_top(e),
      keys,
      Draw.rrect(sx, sy, sw, sh, 10, @tab_off),
      Draw.text(sx + div(sw, 2), sy + div(sh, 2), :mc, :jp16, @fg, "全部消す"),
      Draw.rrect(ax, ay, aw, ah, 10, @accent),
      Draw.text(ax + div(aw, 2), ay + div(ah, 2), :mc, :jp24, @bg, "保存"),
      Draw.rrect(cx, cy, cw, ch, 10, @tab_off),
      Draw.text(cx + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  defp chg_row_text do
    case chg_status() do
      nil -> {"不明(充電制御が動いていません)", @dim}
      %{enabled: false} -> {"OFF(充電しません)", @dim}
      %{ma: ma} = status -> {"#{ma} mA ・ " <> chg_state_text(status), @ok}
    end
  end

  defp chg_state_text(%{charging: true}), do: "充電回路ON(実電流未測定)"

  defp chg_state_text(_status) do
    case safe_battery() do
      %{mv: mv, on_5v: true} when is_integer(mv) ->
        if mv >= ChargerPolicy.stop_mv(),
          do: "満充電判定(電圧)",
          else: "待機(#{Float.round(ChargerPolicy.start_mv() / 1000, 2)} V 以下で開始)"

      %{on_5v: true} ->
        "待機(#{Float.round(ChargerPolicy.start_mv() / 1000, 2)} V 以下で開始)"

      _ ->
        "待機(5V なし)"
    end
  end

  defp chg_status, do: safe_charger(fn -> Charger.status() end)

  defp safe_charger(fun) do
    fun.()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  defp chg_btn_rect(i) do
    n = length(@chg_steps)
    x0 = div(@w - (n * @chg_btn_w + (n - 1) * @chg_btn_gap), 2)
    {x0 + i * (@chg_btn_w + @chg_btn_gap), @chg_btn_y, @chg_btn_w, @chg_btn_h}
  end

  defp chg_step(st, dir) do
    current =
      case chg_status(),
        do: (
          %{ma: ma} -> ma
          _ -> 80
        )

    index = Enum.find_index(@chg_steps, &(&1 >= current)) || length(@chg_steps) - 1
    index = if dir > 0 and Enum.at(@chg_steps, index) > current, do: index - 1, else: index
    current_ma = Enum.at(@chg_steps, max(0, min(length(@chg_steps) - 1, index + dir)))
    safe_charger(fn -> Charger.set_current_ma(current_ma) end)
    Audio.touch()
    repaint(st)
  end

  defp chg_dialog do
    status = chg_status()
    current = if status, do: status.ma, else: nil
    {tx, ty, tw, th} = @chg_toggle
    {cx, cy, cw, ch} = @vol_close
    enabled = match?(%{enabled: true}, status)

    [
      Draw.text(div(@w, 2), 54, :mc, :jp32, @fg, "充電電流"),
      Enum.with_index(@chg_steps)
      |> Enum.map(fn {ma, index} ->
        {x, y, w, h} = chg_btn_rect(index)
        selected = ma == current

        [
          Draw.rrect(x, y, w, h, 10, if(selected, do: @accent, else: @tab_off)),
          Draw.text(
            x + div(w, 2),
            y + div(h, 2) - 10,
            :mc,
            :jp32,
            if(selected, do: @bg, else: @fg),
            "#{ma}"
          ),
          Draw.text(
            x + div(w, 2),
            y + div(h, 2) + 22,
            :mc,
            :jp16,
            if(selected, do: @bg, else: @dim),
            "mA"
          )
        ]
      end),
      Draw.text(div(@w, 2), 224, :mc, :jp20, @fg, chg_dialog_info(status)),
      Draw.text(div(@w, 2), 258, :mc, :jp16, @warn, "電池温度と実充電電流は監視しません。実験ビルドでのみ使用してください。"),
      Draw.rrect(tx, ty, tw, th, 10, if(enabled, do: @ok, else: @tab_off)),
      Draw.text(
        tx + div(tw, 2),
        ty + div(th, 2),
        :mc,
        :jp24,
        if(enabled, do: @bg, else: @fg),
        "充電制御: " <> if(enabled, do: "ON", else: "OFF")
      ),
      Draw.rrect(cx, cy, cw, ch, 10, @tab_off),
      Draw.text(cx + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "閉じる")
    ]
  end

  defp chg_dialog_info(nil), do: "充電制御の状態を読めません"

  defp chg_dialog_info(status) do
    voltage =
      case safe_battery() do
        %{mv: mv} when is_integer(mv) -> "電池 #{Float.round(mv / 1000, 2)} V ・ "
        _ -> ""
      end

    state = if status.enabled, do: chg_state_text(status), else: "OFF"
    voltage <> state
  end

  defp firmware_update_row_text do
    status = SelfUpdate.status()

    case status.phase do
      :checking -> "更新を確認中…"
      :available -> "新しい版 #{status.manifest["seq"]} を確認済み"
      :downloading -> "firmware を取得中…"
      :verifying -> "firmware を検証中…"
      :ready -> "版 #{status.manifest["seq"]} を適用できます"
      :applying -> "inactive slot に書き込み中…"
      :interrupted -> "書き込み結果が不明です。再起動してください"
      :rebooting -> "再起動中…"
      :error -> "確認できません: #{String.slice(status.msg || "", 0, 28)}"
      _ -> if(is_binary(status.url), do: "更新を確認", else: "配信先未設定")
    end
  end

  defp firmware_update_screen do
    status = SelfUpdate.status()
    current = status.current || %{slot: "?", version: "不明"}

    [
      header("ファームウェアの更新"),
      Draw.text(50, 66, :ml, :jp24, @accent, "ファームウェアの更新"),
      Draw.line(50, 88, @w - 50, 88, @panel),
      Draw.text(50, 124, :ml, :jp20, @dim, "現在"),
      Draw.text(196, 124, :ml, :jp20, @fg, "#{current.version}  slot #{current.slot}"),
      Draw.text(50, 168, :ml, :jp20, @dim, "状態"),
      update_status_text(status),
      update_manifest_text(status),
      update_progress(status),
      update_action_button(status),
      update_rollback_button(status),
      Draw.text(50, 312, :ml, :jp16, @dim, "署名と機種を確認してから inactive slot に書き込みます。"),
      Draw.text(50, 334, :ml, :jp16, @dim, "適用後は再起動し、起動確認が通った firmware を確定します。")
    ]
  end

  defp update_status_text(%{phase: :checking}),
    do: Draw.text(196, 168, :ml, :jp20, @accent, "更新を確認しています…")

  defp update_status_text(%{phase: :downloading}),
    do: Draw.text(196, 168, :ml, :jp20, @accent, "firmware を取得しています…")

  defp update_status_text(%{phase: :verifying}),
    do: Draw.text(196, 168, :ml, :jp20, @accent, "署名済み firmware を検証しています…")

  defp update_status_text(%{phase: :applying}),
    do: Draw.text(196, 168, :ml, :jp20, @accent, "inactive slot に書き込んでいます…")

  defp update_status_text(%{phase: :rebooting}),
    do: Draw.text(196, 168, :ml, :jp20, @ok, "再起動します…")

  defp update_status_text(%{phase: :latest}),
    do: Draw.text(196, 168, :ml, :jp20, @ok, "最新の firmware です")

  defp update_status_text(%{phase: :ready}),
    do: Draw.text(196, 168, :ml, :jp20, @ok, "更新内容を確認し、適用できます")

  defp update_status_text(%{phase: :available} = status) do
    Draw.text(196, 168, :ml, :jp20, @ok, "新しい版 #{status.manifest["seq"]} を確認しました")
  end

  defp update_status_text(%{phase: phase, msg: message}) when phase in [:error, :interrupted],
    do: Draw.text(196, 168, :ml, :jp16, @warn, String.slice(message || "更新を確認できません", 0, 60))

  defp update_status_text(_), do: Draw.text(196, 168, :ml, :jp20, @dim, "確認ボタンを押してください")

  defp update_manifest_text(%{manifest: %{"firmware" => firmware} = manifest}) do
    [
      Draw.text(
        50,
        218,
        :ml,
        :jp16,
        @dim,
        "配信版 #{firmware["version"]}  /  #{firmware["platform"]}-#{firmware["architecture"]}"
      ),
      Draw.text(50, 246, :ml, :jp16, @fg, String.slice(manifest["notes"] || "", 0, 86))
    ]
  end

  defp update_manifest_text(_), do: []

  defp update_progress(%{progress: %{percent: percent}}) when is_integer(percent) do
    [
      Draw.rframe(50, 280, 754, 20, 6, @tab_off),
      Draw.rect(54, 284, div(746 * min(max(percent, 0), 100), 100), 12, @accent),
      Draw.text(824, 290, :mr, :jp16, @fg, "#{percent}%")
    ]
  end

  defp update_progress(%{progress: %{waiting: left}}),
    do: Draw.text(50, 286, :ml, :jp16, @accent, "ネットワークを待っています: あと約 #{left} 秒")

  defp update_progress(_), do: []

  defp update_action_button(%{phase: :interrupted}), do: update_button("再起動が必要です", false)

  defp update_action_button(%{phase: phase})
       when phase in [:checking, :downloading, :verifying, :applying, :rebooting] do
    update_button("処理中…", false)
  end

  defp update_action_button(%{phase: :available}), do: update_button("ダウンロード", true)
  defp update_action_button(%{phase: :ready}), do: update_button("更新して再起動", true)
  defp update_action_button(_), do: update_button("更新を確認", true)

  defp update_rollback_button(%{rollback_available: true}),
    do: update_button(@update_rollback_btn, "前の版へ戻す", true)

  defp update_rollback_button(_), do: []

  defp update_button(label, enabled) do
    {x, y, w, h} = @update_action_btn

    update_button({x, y, w, h}, label, enabled)
  end

  defp update_button({x, y, w, h}, label, enabled) do
    [
      Draw.rect(x, y, w, h, if(enabled, do: @tab_off, else: @panel)),
      Draw.text(x + div(w, 2), y + div(h, 2), :mc, :jp20, if(enabled, do: @fg, else: @dim), label)
    ]
  end

  defp firmware_rollback_confirm_screen do
    [
      header("ファームウェアの更新"),
      Draw.text(div(@w, 2), 132, :mc, :jp28, @warn, "前の firmware に戻しますか?"),
      Draw.text(div(@w, 2), 188, :mc, :jp20, @fg, "inactive slot を選択して再起動します。"),
      Draw.rect(
        elem(@confirm_yes, 0),
        elem(@confirm_yes, 1),
        elem(@confirm_yes, 2),
        elem(@confirm_yes, 3),
        @warn
      ),
      Draw.text(
        elem(@confirm_yes, 0) + div(elem(@confirm_yes, 2), 2),
        elem(@confirm_yes, 1) + div(elem(@confirm_yes, 3), 2),
        :mc,
        :jp24,
        @bg,
        "戻して再起動"
      ),
      Draw.rect(
        elem(@confirm_no, 0),
        elem(@confirm_no, 1),
        elem(@confirm_no, 2),
        elem(@confirm_no, 3),
        @tab_off
      ),
      Draw.text(
        elem(@confirm_no, 0) + div(elem(@confirm_no, 2), 2),
        elem(@confirm_no, 1) + div(elem(@confirm_no, 3), 2),
        :mc,
        :jp24,
        @fg,
        "キャンセル"
      )
    ]
  end

  defp wifi_row_text do
    case HelloKioskBrain.WifiConfig.list() do
      [] -> "未設定"
      nets -> "登録 #{length(nets)} 件: " <> Enum.map_join(nets, " / ", & &1.ssid)
    end
  end

  # 設定画面の下部に出す結果(時計の設定結果、Wi-Fi の保存・接続確認の結果)
  defp settings_msgs(st) do
    set_result =
      case st.set_msg do
        {:ok, text} -> {text, @ok}
        {:error, text} -> {text, @warn}
        _ -> nil
      end

    wifi_result =
      case HelloKioskBrain.WifiConfig.result() do
        {:ok, text} -> {text, @ok}
        {:pending, text} -> {text, @accent}
        {:error, text} -> {text, @warn}
        _ -> nil
      end

    results = Enum.reject([set_result, wifi_result], &is_nil/1)

    case results do
      [] ->
        []

      [{_first_text, first_color} | _] ->
        text = results |> Enum.map(&elem(&1, 0)) |> Enum.join(" ・ ")
        text = if String.length(text) > 35, do: String.slice(text, 0, 34) <> "…", else: text
        color = if Enum.any?(results, &(elem(&1, 1) == @warn)), do: @warn, else: first_color
        Draw.text(50, 428, :ml, :jp16, color, text)
    end
  end

  # --- Wi-Fi ダイアログ(画面キーボード) ---

  # キー定義 {開始列, 列数, 行, 動作, ラベル}。0 行目=数字、1〜3 行目=英字(Shift で大文字)または記号、4 行目=モード・空白・「.-_」
  defp wf_keys(%{wf: wf}) do
    [r1, r2, r3] =
      cond do
        wf.sym -> ["!@#$%^&*()", "=+[]{}\\;:", "',?~|<>`/"]
        wf.shift -> ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM@/"]
        true -> ["qwertyuiop", "asdfghjkl", "zxcvbnm@/"]
      end

    chars = fn str, row, col0 ->
      for {c, i} <- Enum.with_index(String.graphemes(str)), do: {col0 + i, 1, row, {:char, c}, c}
    end

    chars.("1234567890", 0, 0) ++
      chars.(r1, 1, 0) ++
      chars.(r2, 2, 0) ++
      [{9, 1, 2, :bs, "削除"}, {0, 1, 3, :shift, "A/a"}] ++
      chars.(r3, 3, 1) ++
      [
        {0, 2, 4, :mode, if(wf.sym, do: "ABC", else: "記号")},
        {2, 5, 4, {:char, " "}, "空白"},
        {7, 1, 4, {:char, "."}, "."},
        {8, 1, 4, {:char, "-"}, "-"},
        {9, 1, 4, {:char, "_"}, "下線"}
      ]
  end

  defp wf_key_rect(col, n, row),
    do:
      {@wf_kb_x + col * @wf_pitch_x, @wf_kb_y + row * @wf_pitch_y, n * @wf_pitch_x - 4, @wf_key_h}

  defp wf_key_at(st, x, y) do
    Enum.find_value(wf_keys(st), fn {col, n, row, action, _l} ->
      if in_rect?(x, y, wf_key_rect(col, n, row)), do: action
    end)
  end

  defp wf_press(%{wf: wf} = st, action) do
    Audio.key()

    case action do
      {:char, c} ->
        wf = wf_append(wf, c)

        # 大文字(Shift)は 1 文字だけ有効。キーの表示が変わるので全面を描き直す
        if wf.shift,
          do: repaint(%{st | wf: %{wf | shift: false}}),
          else: wf_repaint_fields(%{st | wf: wf})

      :bs ->
        v = wf_value(wf)

        wf_repaint_fields(%{
          st
          | wf: wf_put(wf, String.slice(v, 0, max(String.length(v) - 1, 0)))
        })

      :shift ->
        if wf.sym, do: {:noreply, st}, else: repaint(%{st | wf: %{wf | shift: not wf.shift}})

      :mode ->
        repaint(%{st | wf: %{wf | sym: not wf.sym, shift: false}})
    end
  end

  defp wf_value(%{field: :ssid, ssid: v}), do: v
  defp wf_value(%{field: :url, url: v}), do: v
  defp wf_value(%{pw: v}), do: v
  defp wf_put(%{field: :ssid} = wf, v), do: %{wf | ssid: v, err: nil}
  defp wf_put(%{field: :url} = wf, v), do: %{wf | url: v, err: nil}
  defp wf_put(wf, v), do: %{wf | pw: v, err: nil}

  defp wf_append(wf, c) do
    max =
      case wf.field do
        :ssid -> @wf_ssid_max
        :url -> @camera_url_max
        _ -> @wf_pw_max
      end

    v = wf_value(wf)
    if String.length(v) >= max, do: wf, else: wf_put(wf, v <> c)
  end

  # 入力欄だけを描き直す(キーを押すたびに画面全体を描くと重いので)。`full`=true なら全面
  defp wf_repaint_fields(st, full \\ false) do
    if full do
      repaint(st)
    else
      Native.render([wf_top(st), wf_fields(st)])
      {:noreply, st}
    end
  end

  # 下部バーのタブの選択表示。「デモ」は、選択画面・Moving Icons・パパパのどれでも選択中
  defp tab_on?(:demo_menu, screen),
    do: screen in [:demo_menu, :demo, :papapa, :flight, :anim, :video]

  defp tab_on?(target, screen), do: target == screen

  # --- 「デモ」の選択画面 ---

  defp launch_demo(st, i) do
    id = Enum.at(@demo_cards, i).id
    st = %{st | demo_sel: i, demo_hint: nil}

    cond do
      st.rec_busy and id in [:spectrum, :talk, :midi, :papapa, :video] ->
        repaint(%{st | demo_hint: "録音・再生の終了後にもう一度お試しください"})

      not demo_available?(id) ->
        repaint(%{st | demo_hint: demo_help(id)})

      true ->
        if Mixer.get_setting(:demo_sel, 0) != i, do: Mixer.put_setting(:demo_sel, i)
        demo_start(st, id)
    end
  end

  defp demo_help(:camera), do: "設定でカメラの接続先を登録してください"
  defp demo_help(:spectrum), do: "音声画面でマイクの接続を確認してください"
  defp demo_help(:handwrite), do: "手書き認識用のプログラムとモデルが必要です"

  defp demo_help(:video),
    do: if(video_demo_enabled?(), do: "/root/video に対応動画を置いてください", else: "動画対応の firmware が必要です")

  defp demo_help(:midi), do: "MIDI 素材を含む firmware が必要です"
  defp demo_help(:papapa), do: "二重唱の音声とタイムラインが必要です"

  # 全面描画と差分描画で同じ枠を使い、矢印操作では他のカードを描き直さない。
  defp selection_frame(i, color) when i == length(@demo_cards) do
    {x, y, w, h} = @credit_btn
    Draw.rframe(x - 4, y - 4, w + 8, h + 8, 10, color)
  end

  defp selection_frame(i, color) do
    {x, y, w, h} = DemoMenu.rect(i)

    [
      Draw.rframe(x - 4, y - 4, w + 8, h + 8, 14, color),
      Draw.rframe(x - 3, y - 3, w + 6, h + 6, 13, color)
    ]
  end

  # 前回描いた表示と比較する。起動の可否は決定時にも改めて確認する。
  defp demo_labels do
    for card <- @demo_cards, into: %{} do
      {card.id, unless(demo_available?(card.id), do: unavailable_label(card.id))}
    end
  end

  defp refresh_demo_menu(st) do
    labels = demo_labels()

    if labels == Process.get(:drawn_demo_labels) do
      paint_header_only(st)
    else
      paint(Map.put(st, :demo_labels, labels))
    end
  end

  defp demo_menu(st) do
    labels = Map.get_lazy(st, :demo_labels, &demo_labels/0)
    Process.put(:drawn_demo_labels, labels)
    sel = Map.get(st, :demo_sel, 0)

    cards =
      for {c, i} <- Enum.with_index(@demo_cards) do
        {x, y, w, h} = DemoMenu.rect(i)
        ok = is_nil(labels[c.id])

        [
          Draw.rrect(x, y, w, h, 12, @panel),
          Draw.rframe(x, y, w, h, 12, if(ok, do: c.color, else: @tab_off)),
          Draw.text(x + 16, y + 20, :ml, :jp24, if(ok, do: c.color, else: @dim), c.title),
          for {line, j} <- Enum.with_index(c.desc) do
            Draw.text(x + 16, y + 46 + j * 20, :ml, :jp16, if(ok, do: @fg, else: @dim), line)
          end,
          if(ok,
            do: Draw.text(x + w - 12, y + h - 14, :mr, :jp16, @accent, ">"),
            else: Draw.text(x + w - 12, y + h - 14, :mr, :jp12, @warn, labels[c.id])
          )
        ]
      end

    [
      header("デモ"),
      cards,
      Draw.text(
        330,
        410,
        :mc,
        :jp16,
        @dim,
        st.demo_hint || "矢印キーで選択 ・ 決定で開始 ・ 戻るでホーム"
      ),
      selection_frame(sel, @fg),
      Draw.rrect(
        elem(@credit_btn, 0),
        elem(@credit_btn, 1),
        elem(@credit_btn, 2),
        elem(@credit_btn, 3),
        8,
        @tab_off
      ),
      Draw.text(
        elem(@credit_btn, 0) + div(elem(@credit_btn, 2), 2),
        elem(@credit_btn, 1) + div(elem(@credit_btn, 3), 2),
        :mc,
        :jp16,
        @fg,
        "クレジット"
      )
    ]
  end

  defp unavailable_label(:camera), do: "要設定"
  defp unavailable_label(:video), do: if(video_demo_enabled?(), do: "動画なし", else: "無効")
  defp unavailable_label(:spectrum), do: "マイクなし"
  defp unavailable_label(:handwrite), do: "認識未設定"
  defp unavailable_label(_), do: "素材なし"

  # クレジット(CC BY 3.0 の表示を含む。内容は NOTICE と同じ)
  defp audio_credits do
    if PapapaDemo.reference?() do
      [
        {:l, "歌・伴奏: 原典の楽譜(Simrock 版 c.1814、パブリックドメイン)から採譜し、ピアノ用に縮めて合成"},
        {:l, "歌声(パパゲーノ): HTS Voice \"NIT ATR503 M001\""},
        {:s, "  © 2003-2012 Nagoya Institute of Technology  /  CC BY 3.0"},
        {:l, "歌声(パパゲーナ): MMDAgent Example「Mei」(mei_normal)"},
        {:s, "  © Nagoya Institute of Technology  /  CC BY 3.0"},
        {:l, "音声合成: Open JTalk(Modified BSD)"},
        {:s, "  CC BY 3.0: https://creativecommons.org/licenses/by/3.0/"}
      ]
    else
      [
        {:l, "生成版: The Royal Edition の譜面から採譜し、伴奏と二重唱を合成"},
        {:l, "読み上げ: HTS Voice \"NIT ATR503 M001\" (Open JTalk)"},
        {:s,
         "  © 2003–2012 Nagoya Institute of Technology  /  © 2003–2008 Tokyo Institute of Technology"},
        {:s, "  CC BY 3.0: https://creativecommons.org/licenses/by/3.0/"}
      ]
    end
  end

  defp credits_screen do
    lines = [
      {:h, "パパパの二重唱"},
      {:l, "曲: W. A. モーツァルト《魔笛》K.620 より「パ・パ・パ」(パブリックドメイン)"},
      audio_credits(),
      {:h, "そのほか"},
      {:l, "描画: LovyanGFX / キャラクター: オリジナル(スタックチャン風)"}
    ]

    {rows, _} =
      Enum.map_reduce(List.flatten(lines), 78, fn
        {:h, t}, y -> {Draw.text(30, y, :ml, :jp24, @accent, t), y + 36}
        {:l, t}, y -> {Draw.text(30, y, :ml, :jp16, @fg, t), y + 26}
        {:s, t}, y -> {Draw.text(30, y, :ml, :jp12, @dim, t), y + 26}
      end)

    [
      Draw.text(div(@w, 2), 30, :mc, :jp32, @fg, "クレジット"),
      Draw.line(30, 52, @w - 30, 52, @panel),
      rows,
      Draw.text(div(@w, 2), @h - 22, :mc, :jp16, @dim, "タッチ/キーで戻ります")
    ]
  end

  defp demo_available?(:camera), do: is_binary(CameraMonitor.status().snapshot_url)
  defp demo_available?(:handwrite), do: HelloKioskBrain.Handwrite.available?()
  defp demo_available?(:spectrum), do: HelloKioskBrain.SpectrumDemo.available?()
  defp demo_available?(:papapa), do: PapapaDemo.available?()
  defp demo_available?(:video), do: video_demo_enabled?() and VideoDemo.available?()
  defp demo_available?(:midi), do: midi_demo_enabled?() and MidiDemo.available?()
  defp demo_available?(_), do: true

  defp calendar_marks(%{date: %{year: y, month: m}} = s, %{
         date: %{year: y, month: m},
         marks: marks
       }),
       do: Map.put(s, :marks, marks)

  defp calendar_marks(s, _), do: Map.put(s, :marks, CalendarDemo.marked_days(s.date))

  defp agenda_result(st, :exit), do: go(st, :calendar)
  defp agenda_result(%{agenda: s} = st, s), do: {:noreply, st}
  defp agenda_result(st, s), do: repaint(%{st | agenda: s})

  defp calendar_result(st, :clock) do
    repaint(
      Map.merge(st, %{
        screen: :clock_dialog,
        clock_edit: clock_edit_now(),
        clock_return: :calendar,
        set_msg: nil
      })
    )
  end

  defp calendar_result(st, {:agenda, date}) do
    go(Map.put(st, :agenda, AgendaScreen.start(date)), :agenda)
  end

  defp calendar_result(st, {:memo, date}) do
    st = schedule_frame(st, :anim_tick, 0)
    go(%{st | anim: %{mod: MemoDemo, s: MemoDemo.dated(date)}}, :anim)
  end

  defp calendar_result(st, :exit), do: go(st, :demo_menu)
  defp calendar_result(%{calendar: s} = st, s), do: {:noreply, st}
  defp calendar_result(st, s), do: repaint(%{st | calendar: calendar_marks(s, st.calendar)})

  defp check_calendar_clock(st) do
    parent = self()
    ref = make_ref()

    Task.start(fn ->
      send(parent, {:calendar_ntp, ref, HelloKioskBrain.BrainClock.calendar_status()})
    end)

    Map.put(st, :ntp_request, ref)
  end

  defp word_result(st, {:convert, reading, w}) do
    parent = self()
    ref = make_ref()

    Task.start(fn ->
      send(parent, {:word_candidates, ref, HelloKioskBrain.Kkc.convert(reading)})
    end)

    word_result(st, %{w | conversion: %{ref: ref, reading: reading}, message: "変換中"})
  end

  defp word_result(st, {:handwrite, w}) do
    if w.edit.dirty do
      repaint(%{st | word: w})
    else
      hw = HandwriteDemo.init(0) |> Map.put(:embed, true)
      st = schedule_frame(st, :anim_tick, 0)
      go(%{st | word: w, anim: %{mod: HandwriteDemo, s: hw}}, :anim)
    end
  end

  defp word_result(st, :exit), do: go(Map.drop(st, [:word, :word_ref]), :demo_menu)
  defp word_result(%{word: w} = st, w), do: {:noreply, st}

  defp word_result(st, w) do
    ref = make_ref()

    if w.edit && w.edit.dirty do
      Process.send_after(self(), {:word_draft, ref}, 1500)
      Process.send_after(self(), {:word_save, ref}, 20000)
    end

    repaint(%{st | word: w, word_ref: ref})
  end

  defp demo_start(st, :word),
    do:
      go(
        Map.merge(st, %{word: Map.get_lazy(st, :word, &WordDemo.init/0), word_ref: make_ref()}),
        :word
      )

  defp demo_start(st, :calendar) do
    st =
      st
      |> Map.put(:calendar, calendar_marks(CalendarDemo.init(), nil))
      |> Map.put(:calendar_ntp, :unknown)
      |> check_calendar_clock()

    go(st, :calendar)
  end

  defp demo_start(st, :moving_icons) do
    Audio.touch()
    go(st, :demo)
  end

  defp demo_start(st, :papapa) do
    if PapapaDemo.available?() and PapapaDemo.timeline() != nil do
      papa_start(st)
    else
      {:noreply, st}
    end
  end

  defp demo_start(st, :video) do
    videos = VideoDemo.playable()

    if video_demo_enabled?() and videos != [] do
      index = Integer.mod(Map.get(st, :video_next, 0), length(videos))
      base = Enum.at(videos, index)
      info = VideoDemo.info(base)
      Native.render([Draw.clear(0x000000), video_credit(info, index, length(videos))])
      ref = make_ref()
      Process.send_after(self(), {:video_go, ref}, 3_000)

      {:noreply,
       st
       |> Map.put(:video_next, index + 1)
       |> Map.put(:video, %{base: base, info: info, ref: ref, port: nil, t0_ms: nil})
       |> Map.put(:screen, :video)}
    else
      {:noreply, st}
    end
  end

  defp demo_start(st, :midi) do
    if midi_demo_enabled?() and MidiDemo.available?() do
      Audio.touch()
      m = MidiDemo
      Code.ensure_loaded(m)
      st = %{st | screen: :anim, anim: %{mod: m, s: m.init(System.monotonic_time(:millisecond))}}
      paint(st)
      st = schedule_frame(st, :anim_tick, 0)
      {:noreply, st}
    else
      {:noreply, st}
    end
  end

  # フライトデモ: 描画ループ(:flight_tick)は 1 コマ描いたらすぐ次を予約する(送る先はメールボックスの末尾なので、
  # タッチなど先に届いたメッセージは 1 コマごとに処理される)
  defp demo_start(st, :flight) do
    Audio.touch()

    st = %{
      st
      | screen: :flight,
        flight: %{sim: FlightDemo.new(System.monotonic_time(:millisecond))}
    }

    paint(st)
    st = schedule_frame(st, :flight_tick, 0)
    {:noreply, st}
  end

  defp demo_start(st, id) when id in [:camera, :touch], do: go(%{st | demo_origin: true}, id)

  defp demo_start(st, id) when id in [:spectrum, :handwrite] do
    if demo_available?(id), do: start_animation(st, id), else: repaint(st)
  end

  defp demo_start(st, id) when is_map_key(@anim_mods, id), do: start_animation(st, id)
  defp demo_start(st, _), do: {:noreply, st}

  defp start_animation(st, id) do
    if id != :spectrum, do: Audio.touch()
    st = if id == :world, do: check_calendar_clock(st), else: st
    m = Map.fetch!(@anim_mods, id)
    Code.ensure_loaded(m)
    st = %{st | screen: :anim, anim: %{mod: m, s: m.init(System.monotonic_time(:millisecond))}}
    paint(st)
    st = schedule_frame(st, :anim_tick, 0)
    {:noreply, st}
  end

  defp video_demo_enabled?, do: Application.get_env(:hello_kiosk_brain, :video_demo, false)
  defp midi_demo_enabled?, do: Application.get_env(:hello_kiosk_brain, :midi_demo, false)

  defp video_credit(info, index, count) do
    credits =
      for {line, index} <- Enum.with_index(info.credit) do
        Draw.text(div(@w, 2), 230 + index * 30, :mc, :jp20, 0xC0C0C0, line)
      end

    [
      Draw.text(div(@w, 2), 170, :mc, :jp32, @fg, info.title),
      credits,
      Draw.text(
        div(@w, 2),
        380,
        :mc,
        :jp20,
        @accent,
        "#{index + 1} / #{count}   左右で選択 ・ 3 秒後に再生"
      ),
      Draw.text(div(@w, 2), 420, :mc, :jp16, @dim, "タッチかキーで終了")
    ]
  end

  defp video_stop(st) do
    case st.video do
      %{port: port} when is_port(port) -> VideoDemo.stop(port)
      _ -> :ok
    end

    Audio.stop_file()
    %{st | video: nil, screen: :home}
  end

  # 汎用ランナーの 1 コマ: デモが返した描画と、次のコマまでの待ち(ms)
  # 前のデモから遅れて届いたタイマーは参照が一致しないので描画しない。
  defp schedule_frame(st, tag, delay) do
    Map.put(st, :frame_timer, :erlang.start_timer(delay, self(), tag))
  end

  defp anim_tick(%{anim: %{mod: m, s: s}} = st) do
    {cmds, s, delay} = m.frame(s, System.monotonic_time(:millisecond))
    if cmds != [] and st.standby.mode != :standby, do: Native.render(cmds)

    delay = if st.standby.mode == :standby, do: max(delay, 250), else: delay

    schedule_frame(%{st | anim: %{mod: m, s: s}}, :anim_tick, delay)
  end

  defp background_anim_tick(%{bg_anim: %{mod: m, s: s}} = st) do
    if function_exported?(m, :bg, 2) do
      Map.put(st, :bg_anim, %{mod: m, s: m.bg(s, System.monotonic_time(:millisecond))})
    else
      st
    end
  end

  defp background_anim_tick(st), do: st

  defp stop_background_anim(%{bg_anim: %{mod: m, s: s}} = st) do
    if function_exported?(m, :stop, 1), do: m.stop(s)
    Map.put(st, :bg_anim, nil)
  end

  defp stop_background_anim(st), do: st

  defp flight_tick(%{flight: %{sim: sim}} = st) do
    now = System.monotonic_time(:millisecond)
    sim = sim |> FlightDemo.step(now) |> FlightDemo.tick_frame(now)

    {cmds, sim} =
      if FlightDemo.instruments_due?(sim, now),
        do: {[FlightDemo.attitude(sim), FlightDemo.instruments(sim)], %{sim | inst_at: now}},
        else: {FlightDemo.attitude(sim), sim}

    if st.standby.mode != :standby, do: Native.render(cmds)
    schedule_frame(%{st | flight: %{sim: sim}}, :flight_tick, 0)
  end

  # パパパの二重唱を始める。音は別プロセスで鳴らし(Audio.play_file)、起動の通知 `:audio_file_started` の時刻を
  # 基準に、口パク・字幕を :papa_tick で更新する(状態が変わったときだけ部分描画)。
  defp papa_start(st) do
    tl = PapapaDemo.timeline()
    Audio.demo_mode(true)

    st = %{
      st
      | screen: :papapa,
        papa: %{tl: tl, t0: nil, started: System.monotonic_time(:millisecond), sig: nil}
    }

    paint(st)

    case safe_play_file() do
      :ok ->
        {:noreply, schedule_frame(st, :papa_tick, 30)}

      _ ->
        # 出力先が無い(音が出せない)ときは始めない
        Audio.demo_mode(false)
        go(%{st | papa: nil}, :demo_menu)
    end
  end

  defp safe_play_file do
    Audio.play_file(PapapaDemo.wav_path(), self())
  catch
    :exit, _ -> :error
  end

  defp papa_tick(%{papa: p} = st) do
    now = System.monotonic_time(:millisecond)
    t = if p.t0, do: now - p.t0 - PapapaDemo.sync_offset_ms(), else: 0
    nervous = p.t0 == nil or PapapaDemo.nervous?(p.tl, t)
    parts = if p.t0, do: PapapaDemo.at(p.tl, t), else: PapapaDemo.idle_parts()
    wob = PapapaDemo.wob(now - p.started)
    sig = PapapaDemo.sig(parts, nervous, wob)

    if sig != p.sig and st.standby.mode != :standby,
      do: Native.render(PapapaDemo.update(parts, %{nervous: nervous, wob: wob}))

    schedule_frame(%{st | papa: %{p | sig: sig}}, :papa_tick, 20)
  end

  defp wifi_del_confirm(%{wf: wf}) do
    {yx, yy, yw, yh} = @confirm_yes
    {nx, ny, nw, nh} = @confirm_no

    message =
      case HelloKioskBrain.WifiConfig.list() do
        [%{idx: idx}] when idx == wf.idx ->
          "最後の接続先です。削除すると Wi-Fi が切断されます。"

        _ ->
          "削除後、残りの接続先で接続し直します(つながらなければ元に戻ります)"
      end

    [
      Draw.text(div(@w, 2), 150, :mc, :jp32, @fg, "この接続先を削除しますか?"),
      Draw.text(div(@w, 2), 210, :mc, :jp24, @accent, wf.ssid),
      Draw.text(div(@w, 2), 256, :mc, :jp16, @dim, message),
      Draw.rect(yx, yy, yw, yh, @warn),
      Draw.text(yx + div(yw, 2), yy + div(yh, 2), :mc, :jp24, @bg, "削除する"),
      Draw.rect(nx, ny, nw, nh, @tab_off),
      Draw.text(nx + div(nw, 2), ny + div(nh, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  defp wifi_open(st, idx, ssid, pw) do
    wf = %{
      idx: idx,
      ssid: ssid,
      pw: pw,
      field: if(idx == nil, do: :ssid, else: :pw),
      shift: false,
      sym: false,
      show: false,
      err: nil
    }

    repaint(%{st | screen: :wifi_dialog, wf: wf, set_msg: nil})
  end

  defp wifi_save(%{wf: wf} = st) do
    case HelloKioskBrain.WifiConfig.save_and_apply(wf.idx, wf.ssid, wf.pw) do
      :ok ->
        Audio.touch()

        # 経過と結果は WifiConfig.result/0(一覧画面に表示)が持つので、ここでは別のメッセージを出さない
        go(%{st | wf: nil, set_msg: nil}, :wifi_list)

      {:error, reason} ->
        repaint(%{st | wf: %{wf | err: wifi_error(reason)}})
    end
  end

  defp wifi_delete(%{wf: wf} = st) do
    case HelloKioskBrain.WifiConfig.delete_and_apply(wf.idx) do
      :ok ->
        Audio.touch()
        go(%{st | wf: nil, set_msg: nil}, :wifi_list)

      {:error, reason} ->
        repaint(%{st | screen: :wifi_dialog, wf: %{wf | err: wifi_error(reason)}})
    end
  end

  defp camera_url_open(st) do
    url = CameraMonitor.status().snapshot_url || ""

    wf = %{
      idx: if(url == "", do: nil, else: :configured),
      ssid: "",
      pw: "",
      url: url,
      field: :url,
      shift: false,
      sym: false,
      show: false,
      err: nil
    }

    repaint(%{st | screen: :camera_dialog, wf: wf, set_msg: nil})
  end

  defp camera_url_save(%{wf: wf} = st) do
    url = String.trim(wf.url)

    result =
      if url == "",
        do: CameraMonitor.clear_snapshot_url(),
        else: CameraMonitor.set_snapshot_url(url)

    case result do
      :ok ->
        Audio.touch()
        message = if url == "", do: "カメラ URL を削除しました", else: "カメラ URL を保存しました"
        go(%{st | wf: nil, set_msg: {:ok, message}}, :settings)

      {:error, reason} ->
        repaint(%{st | wf: %{wf | err: camera_url_error(reason)}})
    end
  end

  defp camera_url_delete(st) do
    case CameraMonitor.clear_snapshot_url() do
      :ok ->
        Audio.touch()
        go(%{st | wf: nil, set_msg: {:ok, "カメラ URL を削除しました"}}, :settings)

      {:error, reason} ->
        repaint(%{st | wf: %{st.wf | err: camera_url_error(reason)}})
    end
  end

  defp camera_url_error(:https_not_supported), do: "HTTPS URL は未対応です。HTTP URL を入力してください"
  defp camera_url_error(:camera_url_too_long), do: "URL は512 byte以内で入力してください"
  defp camera_url_error(:invalid_camera_url), do: "http:// から始まる URL を入力してください"
  defp camera_url_error(reason), do: "保存できませんでした: #{inspect(reason)}"

  defp wifi_error(reason) do
    case reason do
      :ssid -> "SSID は 1〜32 文字で入力してください"
      :pw -> "パスワードは 8〜63 文字で入力してください"
      :chars -> "使えない文字があります(英数字と記号。「\"」は不可)"
      {:delete_failed, message} -> message
      :full -> "登録は #{HelloKioskBrain.WifiConfig.max_networks()} 件までです"
      other -> "保存できませんでした: #{inspect(other)}"
    end
  end

  # 登録済みの接続先の一覧(行をタップで編集)。接続中の SSID は緑で「接続中」。保存・削除の経過と結果も出す。
  defp wifi_list(st) do
    nets = HelloKioskBrain.WifiConfig.list()
    conn = HelloKioskBrain.WifiConfig.connected_ssid()
    {ax, ay, aw, ah} = @wl_add
    {cx, cy, cw, ch} = @wl_close

    rows =
      for {n, i} <- Enum.with_index(nets) do
        y = @wl_y0 + i * @wl_pitch
        on = n.ssid == conn

        [
          Draw.rrect(17, y, 820, @wl_row_h, 8, @panel),
          Draw.rframe(17, y, 820, @wl_row_h, 8, if(on, do: @ok, else: @tab_off)),
          Draw.text(31, y + div(@wl_row_h, 2), :ml, :jp24, if(on, do: @ok, else: @fg), n.ssid),
          Draw.text(
            820,
            y + div(@wl_row_h, 2),
            :mr,
            :jp16,
            if(on, do: @ok, else: @dim),
            if(on, do: "接続中 ・ 編集 >", else: "編集 >")
          )
        ]
      end

    [
      Draw.text(17, 28, :ml, :jp24, @accent, "Wi-Fi の接続先"),
      Draw.text(
        @w - 17,
        28,
        :mr,
        :jp16,
        @dim,
        "登録 #{length(nets)} / #{HelloKioskBrain.WifiConfig.max_networks()} 件(タップで編集)"
      ),
      rows,
      case st.set_msg do
        {:error, text} -> Draw.text(17, 392, :ml, :jp20, @warn, text)
        _ -> []
      end,
      case HelloKioskBrain.WifiConfig.result() do
        {:ok, text} -> Draw.text(17, 392, :ml, :jp20, @ok, text)
        {:pending, text} -> Draw.text(17, 392, :ml, :jp20, @accent, text)
        {:error, text} -> Draw.text(17, 392, :ml, :jp20, @warn, text)
        _ -> []
      end,
      Draw.rrect(ax, ay, aw, ah, 10, @tab_off),
      Draw.text(ax + div(aw, 2), ay + div(ah, 2), :mc, :jp24, @fg, "追加"),
      Draw.rrect(cx, cy, cw, ch, 10, @tab_off),
      Draw.text(cx + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "閉じる")
    ]
  end

  defp wf_top(%{wf: wf}) do
    title =
      case wf do
        %{url: _} -> "ネットワークカメラ URL"
        %{idx: nil} -> "Wi-Fi の追加"
        _ -> "Wi-Fi の編集"
      end

    [
      Draw.rect(0, 0, @w, 34, @bg),
      Draw.text(
        17,
        17,
        :ml,
        :jp20,
        @accent,
        title
      ),
      if(wf.err, do: Draw.text(@w - 17, 17, :mr, :jp16, @warn, wf.err), else: [])
    ]
  end

  defp wf_fields(%{screen: :camera_dialog, wf: wf}) do
    value = wf.url
    shown = if String.length(value) > 58, do: "…" <> String.slice(value, -57, 57), else: value

    [
      wf_field(@wf_ssid_box, "URL", shown, true),
      wf_field(@wf_pw_box, "形式", "http://host/path (最大 #{@camera_url_max} 文字)", false)
    ]
  end

  defp wf_fields(%{wf: wf}) do
    pw = if wf.show, do: wf.pw, else: String.duplicate("*", String.length(wf.pw))

    [
      wf_field(@wf_ssid_box, "SSID", wf.ssid, wf.field == :ssid),
      wf_field(@wf_pw_box, "パスワード", pw, wf.field == :pw)
    ]
  end

  defp wf_field({x, y, w, h}, label, value, selected) do
    [
      Draw.rrect(x, y, w, h, 8, @panel),
      Draw.rframe(x, y, w, h, 8, if(selected, do: @accent, else: @tab_off)),
      Draw.text(x + 12, y + div(h, 2), :ml, :jp16, @dim, label),
      Draw.text(x + 130, y + div(h, 2), :ml, :jp20, @fg, value <> if(selected, do: "|", else: ""))
    ]
  end

  defp keyboard(%{wf: wf} = st) do
    for {col, n, row, action, label} <- wf_keys(st) do
      {x, y, w, h} = wf_key_rect(col, n, row)
      on = (action == :shift and wf.shift and not wf.sym) or (action == :mode and wf.sym)
      dim = action == :shift and wf.sym

      [
        Draw.rrect(x, y, w, h, 8, if(on, do: @accent, else: @tab_off)),
        Draw.text(
          x + div(w, 2),
          y + div(h, 2),
          :mc,
          :jp20,
          cond do
            on -> @bg
            dim -> @dim
            true -> @fg
          end,
          label
        )
      ]
    end
  end

  defp wifi_dialog(%{wf: wf} = st) do
    keys = keyboard(st)
    {sx, sy, sw, sh} = @wf_show
    {ax, ay, aw, ah} = @wf_save
    {dx, dy, dw, dh} = @wf_del
    {cx, cy, cw, ch} = @wf_cancel

    [
      wf_top(st),
      wf_fields(st),
      keys,
      Draw.rrect(sx, sy, sw, sh, 10, @tab_off),
      Draw.text(
        sx + div(sw, 2),
        sy + div(sh, 2),
        :mc,
        :jp16,
        @fg,
        if(wf.show, do: "パスワードを隠す", else: "パスワードを表示")
      ),
      Draw.rrect(ax, ay, aw, ah, 10, @accent),
      Draw.text(ax + div(aw, 2), ay + div(ah, 2), :mc, :jp24, @bg, "保存"),
      if(wf.idx != nil,
        do: [
          Draw.rrect(dx, dy, dw, dh, 10, @tab_off),
          Draw.text(dx + div(dw, 2), dy + div(dh, 2), :mc, :jp24, @warn, "削除")
        ],
        else: []
      ),
      Draw.rrect(cx, cy, cw, ch, 10, @tab_off),
      Draw.text(cx + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  defp camera_dialog(st) do
    keys = keyboard(st)
    {sx, sy, sw, sh} = @wf_show
    {ax, ay, aw, ah} = @wf_save
    {dx, dy, dw, dh} = @wf_del
    {cx, cy, cw, ch} = @wf_cancel

    [
      wf_top(st),
      wf_fields(st),
      keys,
      Draw.rrect(sx, sy, sw, sh, 10, @tab_off),
      Draw.text(sx + div(sw, 2), sy + div(sh, 2), :mc, :jp20, @fg, "入力を消す"),
      Draw.rrect(ax, ay, aw, ah, 10, @accent),
      Draw.text(ax + div(aw, 2), ay + div(ah, 2), :mc, :jp24, @bg, "保存"),
      if(st.wf.idx != nil,
        do: [
          Draw.rrect(dx, dy, dw, dh, 10, @tab_off),
          Draw.text(dx + div(dw, 2), dy + div(dh, 2), :mc, :jp20, @warn, "設定を削除")
        ],
        else: []
      ),
      Draw.rrect(cx, cy, cw, ch, 10, @tab_off),
      Draw.text(cx + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  # 現在の日本時間(JST)から編集の初期値を作る。時刻が未設定(2024 年より前)なら 2026-01-01 09:00。
  defp leave_clock(st, msg) do
    {dest, st} = Map.pop(st, :clock_return, :settings)
    st = %{st | clock_edit: nil, set_msg: msg}

    if dest == :calendar and not match?({:error, _}, msg) do
      calendar =
        CalendarDemo.refresh(st.calendar, CalendarDemo.today()) |> calendar_marks(st.calendar)

      go(check_calendar_clock(%{st | calendar: calendar}), :calendar)
    else
      go(st, :settings)
    end
  end

  defp clock_edit_now do
    case HelloKioskBrain.BrainClock.local_time() do
      nil -> %{year: 2026, month: 1, day: 1, hour: 9, minute: 0}
      {{y, mo, d}, {h, mi, _}} -> %{year: y, month: mo, day: d, hour: h, minute: mi}
    end
  end

  # 欄を 1 つ増減する。月・日・時・分は端で回り込み(日はその月の日数)、年は 2024〜2037 で止める。
  # 年/月を変えて日が月末を超えたら月末に丸める。
  defp clock_step(e, field, d) do
    e =
      case field do
        :year -> %{e | year: min(max(e.year + d, 2024), 2037)}
        :month -> %{e | month: rem(e.month - 1 + d + 12, 12) + 1}
        :day -> %{e | day: rem(e.day - 1 + d + days_in(e), days_in(e)) + 1}
        :hour -> %{e | hour: rem(e.hour + d + 24, 24)}
        :minute -> %{e | minute: rem(e.minute + d + 60, 60)}
      end

    %{e | day: min(e.day, days_in(e))}
  end

  defp days_in(%{year: y, month: m}), do: :calendar.last_day_of_the_month(y, m)

  # 編集した日本時間を UTC の UNIX 秒に直して適用する。結果は設定画面に出す。
  defp clock_apply(st) do
    e = st.clock_edit

    epoch =
      :calendar.datetime_to_gregorian_seconds({{e.year, e.month, e.day}, {e.hour, e.minute, 0}}) -
        62_167_219_200 - 9 * 3600

    stamp =
      :io_lib.format("~4..0w-~2..0w-~2..0w ~2..0w:~2..0w", [
        e.year,
        e.month,
        e.day,
        e.hour,
        e.minute
      ])
      |> IO.iodata_to_binary()

    msg =
      case HelloKioskBrain.BrainClock.set_time(epoch) do
        :ok ->
          destination =
            if HelloKioskBrain.BrainClock.rtc_writes_enabled?(), do: "Linux と RTC", else: "Linux"

          {:ok, "#{destination} の時計を #{stamp} に設定しました"}

        {:error, {:rtc, _reason}} ->
          {:error, "Linux の時計は設定済みです。RTC に保存できませんでした"}

        {:error, reason} ->
          {:error, "設定できませんでした: #{inspect(reason)}"}
      end

    Audio.touch()
    leave_clock(st, msg)
  end

  defp clock_dialog(st) do
    e = st.clock_edit
    {ax, ay, aw, ah} = @clk_apply
    {cx0, cy, cw, ch} = @clk_cancel
    labels = %{year: "年", month: "月", day: "日", hour: "時", minute: "分"}

    fields =
      for {f, cx} <- Enum.zip(@clk_fields, @clk_cx) do
        v = Map.fetch!(e, f)

        txt =
          if f == :year,
            do: Integer.to_string(v),
            else: v |> Integer.to_string() |> String.pad_leading(2, "0")

        [
          Draw.text(cx, 112, :mc, :jp16, @dim, labels[f]),
          Draw.rrect(cx - div(@clk_btn_w, 2), @clk_up_y, @clk_btn_w, @clk_btn_h, 10, @tab_off),
          Draw.text(cx, @clk_up_y + div(@clk_btn_h, 2), :mc, :jp32, @fg, "+"),
          Draw.text(cx, 254, :mc, :jp40, @accent, txt),
          Draw.rrect(cx - div(@clk_btn_w, 2), @clk_dn_y, @clk_btn_w, @clk_btn_h, 10, @tab_off),
          Draw.text(cx, @clk_dn_y + div(@clk_btn_h, 2), :mc, :jp32, @fg, "-")
        ]
      end

    [
      Draw.text(div(@w, 2), 54, :mc, :jp32, @fg, "日付・時刻の設定(日本時間)"),
      fields,
      Draw.text(div(@w, 2), 372, :mc, :jp16, @dim, "「設定する」を押すと秒は 0 から始まります"),
      Draw.rrect(ax, ay, aw, ah, 10, @accent),
      Draw.text(ax + div(aw, 2), ay + div(ah, 2), :mc, :jp24, @bg, "設定する"),
      Draw.rrect(cx0, cy, cw, ch, 10, @tab_off),
      Draw.text(cx0 + div(cw, 2), cy + div(ch, 2), :mc, :jp24, @fg, "キャンセル")
    ]
  end

  # 音声デモ(旧 予備2): 「音声時計」(タップで現在時刻)「読み上げ A-Z」「録音 5秒」「時報発声」(毎正時の時報トグル)+ 直近の発声 + 出力先。
  # 音声は USB オーディオ(Audio の直列キュー)。出力先が無いときはボタンをグレー表示し no-op。
  @vbtn_time {40, 84, 360, 110}
  @vbtn_az {454, 84, 360, 110}
  @vbtn_rec {40, 208, 360, 110}
  @vbtn_clock {454, 208, 360, 110}

  defp demo_clock_screen(%{time: t, hour: h, round: r, total: n}) do
    [
      Draw.text(div(@w, 2), 70, :mc, :jp24, @accent, "時報デモ(時計をずらしています)"),
      Draw.text(div(@w, 2), 190, :mc, :jp40, @fg, t),
      Draw.text(div(@w, 2), 280, :mc, :jp24, @dim, "#{h}:00:00.0 にチャイムの立ち上がり"),
      Draw.text(div(@w, 2), 340, :mc, :jp24, @dim, "#{r} / #{n} 回目"),
      Draw.text(div(@w, 2), 420, :mc, :jp16, @dim, "タッチで終了")
    ]
  end

  defp voice_screen(st) do
    out = Audio.output_label()
    enabled = out != nil
    {ocol, otxt} = if enabled, do: {@ok, "出力: " <> out}, else: {@warn, "出力先なし(USB オーディオ未接続)"}

    az_sub = if st.voice_az, do: "ON: キーを押すと発声", else: "OFF: タップで ON"
    clock_on = TimeSignal.enabled?()
    clock_sub = if clock_on, do: "ON: 毎正時にお知らせ", else: "OFF: タップで ON"

    [
      header("音声デモ"),
      Draw.text(40, 62, :ml, :jp24, @accent, "音声発声デモ"),
      Draw.text(@w - 40, 62, :mr, :jp16, ocol, otxt),
      voice_button(@vbtn_time, "音声時計", "「ただいま N時 M分です」", enabled, false),
      voice_button(@vbtn_az, "読み上げ A-Z", az_sub, enabled, st.voice_az),
      voice_button(@vbtn_rec, "録音 5秒", "ビープ後に話す → 再生", Recorder.available?(), st.rec_busy),
      voice_button(@vbtn_clock, "時報発声", clock_sub, enabled, clock_on),
      Draw.text(40, 350, :ml, :jp20, @dim, "最終:"),
      Draw.text(120, 350, :ml, :jp24, @fg, st.voice_last || "--"),
      Draw.text(40, 392, :ml, :jp16, @dim, "音声時計はタップで現在時刻、時報発声は ON で毎正時に「只今より N時をお知らせします」。"),
      Draw.text(40, 416, :ml, :jp16, @dim, "音声は Open JTalk で事前生成し、実機で再生します。")
    ]
  end

  defp voice_button({x, y, w, h}, title, sub, enabled, active) do
    bg = if enabled, do: @panel, else: @tab_off

    frame =
      cond do
        not enabled -> @dim
        active -> @ok
        true -> @tab_off
      end

    tcol = if enabled, do: @accent, else: @dim

    [
      Draw.rrect(x, y, w, h, 12, bg),
      Draw.rframe(x, y, w, h, 12, frame),
      Draw.text(x + div(w, 2), y + div(h * 36, 100), :mc, :jp32, tcol, title),
      Draw.text(x + div(w, 2), y + div(h * 76, 100), :mc, :jp16, @dim, sub)
    ]
  end

  defp voice_touch(st, x, y) do
    cond do
      in_rect?(x, y, @vbtn_time) ->
        last =
          case TimeSpeaker.speak_now() do
            {:ok, hm} -> "音声時計 " <> TimeSpeaker.label(hm)
            {:error, :clock_unset} -> "時刻未設定(NTP 未同期)"
            {:error, :unavailable} -> "出力先なし"
            {:error, other} -> "再生不可 #{inspect(other)}"
          end

        st = %{st | voice_last: last}
        paint(st)
        {:noreply, st}

      # 音声時計: 毎正時の時報の ON/OFF トグル(読み上げはしない。ON/OFF はタッチ音で確認)
      in_rect?(x, y, @vbtn_clock) ->
        on? = TimeSignal.toggle()
        Audio.touch()
        st = %{st | voice_last: if(on?, do: "時報発声 ON(毎正時にお知らせ)", else: "時報発声 OFF")}
        paint(st)
        {:noreply, st}

      in_rect?(x, y, @vbtn_rec) ->
        if Recorder.available?() and not st.rec_busy do
          {_, monitor} = Recorder.start(self())
          st = %{st | rec_monitor: monitor, rec_busy: true, voice_last: "録音の準備…"}
          paint(st)
          {:noreply, st}
        else
          st = %{st | voice_last: if(st.rec_busy, do: "録音中です", else: "録音デバイスなし")}
          paint(st)
          {:noreply, st}
        end

      in_rect?(x, y, @vbtn_az) ->
        st = %{st | voice_az: not st.voice_az}
        paint(st)
        {:noreply, st}

      true ->
        {:noreply, st}
    end
  end

  # 予備1: SwitchBot BLE センサと有線 ENV センサを4列×2行で表示する。
  # 未受信の枠も固定して「--」を表示し、毎秒再描画で更新する。
  @sw_cardw 198
  @sw_cardh 175
  @sw_cols [16, 224, 432, 640]

  defp sensor_screen do
    s = HelloKioskBrain.SwitchBotScanner.get_sensors()

    {stxt, scol} =
      if HelloKioskBrain.SwitchBotScanner.scanning?(),
        do: {"BLE受信 ON", @ok},
        else: {"BLE初期化待ち", @warn}

    m = fn i -> Enum.at(s.meters, i) end

    body = [
      meter_card(col(0), 78, m.(0), "温湿度計1"),
      meter_card(col(1), 78, m.(1), "温湿度計2"),
      meter_card(col(2), 78, m.(2), "温湿度計3"),
      env4_card(col(3), 78, HelloKioskBrain.Env4.get()),
      pressure_card(col(0), 260, s.pressure),
      contact_card(col(1), 260, s.contact),
      motion_card(col(2), 260, s.motion)
    ]

    [
      header("BLEセンサ"),
      Draw.text(40, 60, :ml, :jp24, @accent, "SwitchBot センサ"),
      Draw.text(@w - 40, 60, :mr, :jp20, scol, stxt),
      body
    ]
  end

  defp col(i), do: Enum.at(@sw_cols, i)

  defp card_base(x, y, title) do
    [
      Draw.rrect(x, y, @sw_cardw, @sw_cardh, 10, @panel),
      Draw.rframe(x, y, @sw_cardw, @sw_cardh, 10, @tab_off),
      Draw.text(x + 14, y + 22, :ml, :jp20, @accent, title)
    ]
  end

  defp empty_card(x, y, title),
    do: [
      card_base(x, y, title),
      Draw.text(x + div(@sw_cardw, 2), y + 105, :mc, :jp32, @dim, "--")
    ]

  defp meter_card(x, y, nil, title), do: empty_card(x, y, title)

  defp meter_card(x, y, d, title) do
    [
      card_base(x, y, title),
      Draw.text(x + @sw_cardw - 14, y + 22, :mr, :jp12, @dim, d.label),
      Draw.text(x + 14, y + 74, :ml, :jp32, @fg, "#{fmt(d.temperature)} 度"),
      Draw.text(x + 14, y + 116, :ml, :jp24, @ok, "湿度 #{fmt(d.humidity)} %"),
      Draw.text(x + 14, y + 154, :ml, :jp12, @dim, "電池 #{fmt(d.battery)}%  RSSI #{fmt(d.rssi)}")
    ]
  end

  defp env4_card(x, y, nil), do: empty_card(x, y, "有線 ENV")

  defp env4_card(x, y, d) do
    [
      card_base(x, y, "有線 #{Map.get(d, :model, "ENV")}"),
      Draw.text(x + @sw_cardw - 14, y + 22, :mr, :jp12, @dim, "USB-I2C"),
      Draw.text(x + 14, y + 74, :ml, :jp32, @fg, "#{fmt(d.temperature)} 度"),
      Draw.text(x + 14, y + 116, :ml, :jp24, @ok, "湿度 #{fmt(d.humidity)} %"),
      Draw.text(x + 14, y + 154, :ml, :jp20, @accent, "#{fmt(d.pressure)} hPa")
    ]
  end

  defp pressure_card(x, y, nil), do: empty_card(x, y, "気圧 piyo2")

  defp pressure_card(x, y, d) do
    [
      card_base(x, y, "気圧 piyo2"),
      Draw.text(x + 14, y + 66, :ml, :jp20, @fg, "#{fmt(d.temperature)}度 #{fmt(d.humidity)}%"),
      Draw.text(x + 14, y + 108, :ml, :jp28, @accent, "#{fmt(d.pressure)} hPa"),
      Draw.text(x + 14, y + 154, :ml, :jp12, @dim, "電池 #{fmt(d.battery)}%  RSSI #{fmt(d.rssi)}")
    ]
  end

  defp contact_card(x, y, nil), do: empty_card(x, y, "開閉センサ")

  defp contact_card(x, y, d) do
    {c, txt} = if d.sw, do: {@warn, "開"}, else: {@ok, "閉"}

    [
      card_base(x, y, "開閉センサ"),
      Draw.text(x + 20, y + 88, :ml, :jp40, c, txt),
      Draw.text(x + 96, y + 80, :ml, :jp20, @fg, "人感 #{onoff(d.pir)}"),
      Draw.text(x + 14, y + 154, :ml, :jp12, @dim, "電池 #{fmt(d.battery)}%  RSSI #{fmt(d.rssi)}")
    ]
  end

  defp motion_card(x, y, nil), do: empty_card(x, y, "人感センサ")

  defp motion_card(x, y, d) do
    {c, txt} = if d.pir, do: {@accent, "検知"}, else: {@dim, "静止"}

    [
      card_base(x, y, "人感センサ"),
      Draw.text(x + 20, y + 88, :ml, :jp40, c, txt),
      Draw.text(x + 120, y + 80, :ml, :jp20, @fg, "明るさ #{light(d.illuminance)}"),
      Draw.text(x + 14, y + 154, :ml, :jp12, @dim, "電池 #{fmt(d.battery)}%  RSSI #{fmt(d.rssi)}")
    ]
  end

  defp onoff(true), do: "あり"
  defp onoff(_), do: "なし"

  defp light(1), do: "明"
  defp light(0), do: "暗"
  defp light(_), do: "--"

  defp fmt(nil), do: "--"
  defp fmt(v) when is_float(v), do: :erlang.float_to_binary(v, decimals: 1)
  defp fmt(v), do: to_string(v)

  # タッチとキーを合わせたデモ画面: タップでタッチ音、キーでキー音(いずれも最終位置/コードを表示)。
  defp touch(st) do
    t =
      case st.last_touch do
        {x, y} -> "最終タッチ X:#{x} Y:#{y}"
        nil -> "最終タッチ なし"
      end

    k =
      case st.last_key do
        nil -> "最終キー なし"
        c -> "最終キー コード #{c}"
      end

    qr_status = if st.qr_connected, do: "接続", else: "未接続"

    qr_history =
      st.qr_history
      |> Enum.with_index()
      |> Enum.map(fn {text, index} ->
        Draw.text(40, 278 + index * 28, :ml, :jp16, @fg, String.slice(text, 0, 52))
      end)

    [
      header("タッチ/キー"),
      Draw.rrect(630, 90, 190, 60, 8, @tab_off),
      Draw.text(725, 120, :mc, :jp20, @accent, "本体診断 >"),
      Draw.text(40, 70, :ml, :jp20, @dim, "どこでもタップ(タッチ音)/ キーを押す(キー音)"),
      Draw.text(40, 118, :ml, :jp24, @accent, t),
      Draw.text(40, 168, :ml, :jp24, @fg, k),
      Draw.text(40, 222, :ml, :jp16, @dim, "USB QR reader: #{qr_status}"),
      Draw.text(40, 250, :ml, :jp16, @dim, "読み取り履歴:"),
      qr_history,
      Draw.text(40, 398, :ml, :jp16, @dim, "上段キー: ホーム1 / タッチ15 / デモ104 / BLE109 / 音声110 / 設定111"),
      case st.last_touch do
        {x, y} -> Draw.fcircle(x, y, 6, @accent)
        nil -> []
      end
    ]
  end

  defp tabs(st) do
    y = @h - @tab_h
    last = @bar_cells - 1

    @bar
    |> Enum.with_index()
    |> Enum.map(fn {{label, kind, target, _kc}, i} ->
      x = cell_x(i)
      # 端セルは端数ぶん右まで塗る(合計幅が @w にぴったり合わないため)
      cw = if i == last, do: @w - x, else: @cell_w - 2
      on = kind == :tab and tab_on?(target, st.screen)

      bg = if on, do: @accent, else: @tab_off

      fg =
        cond do
          on -> @bg
          kind == :power -> @warn
          kind == :spare -> @dim
          true -> @fg
        end

      [
        Draw.rect(x, y, cw, @tab_h, bg),
        Draw.text(x + div(@cell_w, 2), y + div(@tab_h, 2), :mc, :jp16, fg, label)
      ]
    end)
  end

  # ヘッダの電池表示(状態は power_state/0 で電源行と共通)。電池駆動で 15% 以下は警告色。
  defp battery_label(power) do
    case power do
      {:battery, p} -> {"電池 約#{p}%", if(p <= 15, do: @warn, else: @fg)}
      {:supply, p} -> {"給電 約#{p}%", @ok}
      _ -> {"電池 N/A", @dim}
    end
  end

  defp safe_battery do
    HelloKioskBrain.Battery.status()
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  defp unbind_fbcon do
    for dir <- Path.wildcard("/sys/class/vtconsole/vtcon*"),
        File.read!(dir <> "/name") =~ "frame buffer" do
      File.write!(dir <> "/bind", "0")
    end
  rescue
    _ -> :ok
  end

  @doc "Return the first non-loopback IPv4 address for each interface."
  def ip_map do
    case :inet.getifaddrs() do
      {:ok, ifs} ->
        for {name, props} <- ifs, name != ~c"lo", into: %{} do
          v4 =
            props
            |> Keyword.get_values(:addr)
            |> Enum.find(&match?({a, _, _, _} when a != 127, &1))

          {List.to_string(name), v4 && v4 |> :inet.ntoa() |> List.to_string()}
        end
        |> Enum.reject(fn {_k, v} -> is_nil(v) end)
        |> Map.new()

      _ ->
        %{}
    end
  end
end
