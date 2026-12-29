defmodule HelloKioskBrain.AgendaScreenTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{AgendaScreen, CalendarDemo, LocalAgenda}

  @tag :tmp_dir
  test "日付移動は解析済みの予定を再利用し、ページ移動と月表示復帰を保つ", %{tmp_dir: dir} do
    date = ~D[2028-02-29]
    cal = CalendarDemo.init(date)
    assert CalendarDemo.touch(cal, 755, 30) == {:agenda, date}
    assert CalendarDemo.key(cal, 110) == {:agenda, date}
    path = Path.join(dir, "calendar.ics")
    event = "BEGIN:VEVENT\nDTSTART:20280229\nRRULE:FREQ=DAILY;COUNT=2\nSUMMARY:予定\nEND:VEVENT\n"
    File.write!(path, "BEGIN:VCALENDAR\n" <> String.duplicate(event, 8) <> "END:VCALENDAR\n")
    parent = self()

    s =
      AgendaScreen.start(date, fn ->
        send(parent, :loaded_once)
        LocalAgenda.load(path)
      end)

    assert is_list(AgendaScreen.full(s))
    ref = s.ref
    assert_receive {:agenda_loaded, ^ref, result}, 1000
    s = AgendaScreen.loaded(s, result)
    assert_receive :loaded_once
    assert length(s.pages) == 2
    next_page = AgendaScreen.key(s, 109)
    assert next_page.page == 1
    assert AgendaScreen.key(next_page, 104) == s
    tomorrow = AgendaScreen.touch(s, 400, 430)
    assert tomorrow.date == ~D[2028-03-01]
    assert tomorrow.page == 0
    assert length(tomorrow.pages) == 2
    yesterday = AgendaScreen.key(tomorrow, 105)
    assert yesterday.date == date
    assert yesterday.pages == s.pages
    refute_receive :loaded_once, 30
    assert is_list(AgendaScreen.full(tomorrow))
    assert AgendaScreen.touch(s, 720, 440) == :exit
  end

  test "読込中に戻った場合は処理を止め、次の画面で前の結果を捨てる" do
    alias HelloKioskBrain.Kiosk
    first = AgendaScreen.start(~D[2028-02-28], fn -> Process.sleep(:infinity) end)
    monitor = Process.monitor(first.worker)
    assert :exit == AgendaScreen.touch(first, 720, 440)
    assert :ok = AgendaScreen.stop(first)
    assert_receive {:DOWN, ^monitor, :process, _, :killed}
    assert Process.read_timer(first.timer) == false

    next = AgendaScreen.start(~D[2028-02-29], fn -> {[], 0} end)
    state = %{screen: :agenda, agenda: next, standby: %{mode: :standby}}

    assert {:noreply, ^state} =
             Kiosk.handle_info({:agenda_loaded, first.ref, {{[], 0}, {[{"終日", "前日"}], 0}}}, state)

    ref = next.ref
    assert_receive {:agenda_loaded, ^ref, _} = message
    assert {:noreply, done} = Kiosk.handle_info(message, state)
    assert done.agenda.pages == []
    assert {:noreply, ^done} = Kiosk.handle_info({:agenda_loaded, ref, :timeout}, done)
  end

  test "時間切れの後に応答が届いても上書きしない" do
    alias HelloKioskBrain.Kiosk
    s = AgendaScreen.start(~D[2028-02-29], fn -> Process.sleep(:infinity) end)
    state = %{screen: :agenda, agenda: s, standby: %{mode: :standby}}
    {:noreply, done} = Kiosk.handle_info({:agenda_loaded, s.ref, :timeout}, state)
    assert done.agenda.errors == 1
    assert done.agenda.pages == []

    assert {:noreply, ^done} =
             Kiosk.handle_info({:agenda_loaded, s.ref, {{[], 0}, {[], 0}}}, done)
  end

  @tag :tmp_dir
  test "画面を開き直すと予定ファイルの変更を読み直す", %{tmp_dir: dir} do
    path = Path.join(dir, "calendar.ics")

    write_event = fn title ->
      File.write!(
        path,
        "BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART:20280229\nSUMMARY:#{title}\nEND:VEVENT\nEND:VCALENDAR\n"
      )
    end

    load = fn -> LocalAgenda.load(path) end
    write_event.("最初")
    first = AgendaScreen.start(~D[2028-02-29], load)
    assert_receive {:agenda_loaded, first_ref, first_result}, 1_000
    first = AgendaScreen.loaded(first, first_result)
    assert is_reference(first_ref)
    assert first.pages == [[{"終日", "最初"}]]

    write_event.("更新後")
    second = AgendaScreen.start(~D[2028-02-29], load)
    assert_receive {:agenda_loaded, second_ref, second_result}, 1_000
    second = AgendaScreen.loaded(second, second_result)
    assert is_reference(second_ref)
    assert second.pages == [[{"終日", "更新後"}]]
  end

  test "日別結果を再利用し、保持する日付を31日以内に制限する" do
    source =
      LocalAgenda.parse(
        "BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART:20280101\nRRULE:FREQ=DAILY;COUNT=80\nSUMMARY:日課\nEND:VEVENT\nEND:VCALENDAR"
      )

    timer = Process.send_after(self(), :stale_timer, 60_000)

    first =
      AgendaScreen.loaded(
        %{
          date: ~D[2028-01-01],
          page: 0,
          pages: nil,
          errors: 0,
          ref: make_ref(),
          timer: timer,
          worker: nil,
          source: nil,
          day_cache: %{},
          day_order: []
        },
        {source, LocalAgenda.day(source, ~D[2028-01-01])}
      )

    first_day = first.pages
    after_month = Enum.reduce(1..40, first, fn _, s -> AgendaScreen.shift(s, 1) end)
    assert after_month.date == ~D[2028-02-10]
    assert length(after_month.day_order) == 31
    assert length(Map.keys(after_month.day_cache)) == 31
    refute Map.has_key?(after_month.day_cache, ~D[2028-01-01])

    target = ~D[2028-02-09]
    expected = LocalAgenda.day(source, target)
    assert Map.fetch!(after_month.day_cache, target) == expected

    after_month = %{
      after_month
      | day_cache: Map.put(after_month.day_cache, target, {[{"終日", "cache"}], 42})
    }

    cached = AgendaScreen.shift(after_month, -1)
    assert cached.date == ~D[2028-02-09]
    assert cached.pages == [[{"終日", "cache"}]]
    assert cached.errors == 42
    assert hd(cached.day_order) == target
    assert first_day == [[{"終日", "日課"}]]
    refute_receive :stale_timer
  end
end
