#!/bin/sh
# Read-only input and backlight diagnostics for PW-SH6.
for event in /sys/class/input/event*; do
    [ -d "$event" ] || continue
    printf '\n%s\n' "$event"
    for attr in name capabilities/sw capabilities/key; do
        [ -r "$event/device/$attr" ] || continue
        printf '%s: ' "$attr"
        cat "$event/device/$attr"
    done
done
for light in /sys/class/backlight/*; do
    [ -d "$light" ] || continue
    printf '\n%s\n' "$light"
    for attr in brightness actual_brightness max_brightness bl_power; do
        [ -r "$light/$attr" ] || continue
        printf '%s: ' "$attr"
        cat "$light/$attr"
    done
done
