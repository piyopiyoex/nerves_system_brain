defmodule HelloKioskBrain.DemoLifecycleTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{Kiosk, VideoDemo}

  test "切り替え前のタイマーは次のデモを描画しない" do
    for {screen, tag} <- [anim: :anim_tick, flight: :flight_tick, papapa: :papa_tick] do
      st = %{screen: screen, frame_timer: make_ref()}
      assert {:noreply, ^st} = Kiosk.handle_info({:timeout, make_ref(), tag}, st)
    end
  end

  test "録音がタイムアウトしてもボタンを再度使える" do
    ref = make_ref()
    st = %{screen: :home, rec_monitor: ref, rec_busy: true, voice_last: nil}
    {:noreply, busy} = Kiosk.handle_info({:rec_state, "マイクから音が届きません"}, st)
    assert busy.rec_busy
    {:noreply, done} = Kiosk.handle_info({:DOWN, ref, :process, self(), :normal}, busy)
    refute done.rec_busy
    assert done.voice_last == busy.voice_last
  end

  @tag :tmp_dir
  test "同じサイズと時刻でも起動した版の実行ファイルだけを使う", %{tmp_dir: dir} do
    for slot <- ["a", "b"] do
      path = Path.join([dir, slot, "vplay"])
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, slot)
      File.touch!(path, 0)
      assert VideoDemo.executable(Path.dirname(path), "vplay") == nil
      File.chmod!(path, 0o755)
    end

    for slot <- ["b", "a"] do
      path = VideoDemo.executable(Path.join(dir, slot), "vplay")
      assert File.read!(path) == slot
    end
  end
end
