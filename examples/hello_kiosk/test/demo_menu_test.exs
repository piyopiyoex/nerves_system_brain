defmodule HelloKioskBrain.DemoMenuTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{DemoMenu, Mixer, PapapaDemo}

  test "全項目が画面内に収まり、矢印で選択できる" do
    assert length(DemoMenu.cards()) == 15

    for i <- 0..14 do
      {x, y, w, h} = DemoMenu.rect(i)
      assert x >= 0 and x + w <= 854 and y >= 50 and y + h <= 388
      assert DemoMenu.restore(i) == i
      if i < 12, do: assert(DemoMenu.move(i, 108) == i + 3)
      if rem(i, 3) < 2, do: assert(DemoMenu.move(i, 106) == i + 1)
    end

    assert DemoMenu.move(14, 106) == 15
    assert DemoMenu.move(15, 103) == 14
    assert DemoMenu.restore(15) == 0
    assert DemoMenu.restore(:speaker) == 0
  end

  test "二重唱の補正は 20 ms 刻みで負の値も読み戻せる" do
    assert PapapaDemo.adjust_offset(0, 105) == -20
    assert PapapaDemo.adjust_offset(500, 106) == 500
    assert PapapaDemo.adjust_offset(-500, 105) == -500
    assert PapapaDemo.adjust_offset(200, 28) == 0
    settings = %{papa_off: -20, demo_sel: 14}
    assert Mixer.parse_settings(inspect(settings)) == settings
    assert Mixer.parse_settings("%{papa_off: -501}") == %{}
  end
end
