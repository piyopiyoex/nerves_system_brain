defmodule HelloKioskBrain.AudioTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.Audio

  test "16 bit PCM の各サンプルを左右に複製する" do
    pcm = <<0, 128, 255, 127, 1, 2, 0, 0>>

    assert Audio.mono_to_stereo(pcm) ==
             <<0, 128, 0, 128, 255, 127, 255, 127, 1, 2, 1, 2, 0, 0, 0, 0>>
  end

  @onboard %{card: 0, id: "BrainBU26154", usbid: nil, name: "Onboard"}
  @usb %{card: 1, id: "USB", usbid: "1b3f:2008", name: "USB Audio"}
  @cards [@usb, @onboard]

  test "automatic mode prefers the onboard codec" do
    assert Audio.resolve_current_card(@cards, nil, :auto) == @onboard
  end

  test "USB mode prefers USB audio and falls back to the onboard codec" do
    assert Audio.resolve_current_card(@cards, nil, :usb) == @usb
    assert Audio.resolve_current_card([@onboard], nil, :usb) == @onboard
  end

  test "automatic mode falls back to USB audio when the onboard codec is absent" do
    assert Audio.resolve_current_card([@usb], nil, :auto) == @usb
  end

  test "explicit audio_prefer entries override the selected mode" do
    assert Audio.resolve_current_card(@cards, ["1B3F"], :auto) == @usb
  end

  test "unmatched explicit preferences and empty card lists fall back safely" do
    assert Audio.resolve_current_card(@cards, ["missing"], :usb) == @usb
    assert Audio.resolve_current_card([], nil, :auto) == nil
  end

  test "audio output mode survives settings file parsing" do
    assert HelloKioskBrain.Mixer.parse_settings("%{audio_out: 1}") == %{audio_out: 1}
  end
end
