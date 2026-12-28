# LyricsAlign 1.1.2

Sets the side of Apple Music lyric lines from `<left>` and `<right>` tags. A tag applies until the next one. Tags can appear on their own lines or inline. Version 1.1.2 preserves the chosen sides if Music reads the cleaned lyrics again.

    <right>
    [00:00.01]Love <00:00.07> Me<00:00.80>
    <left>
    [00:04.00]Next

The final timestamp ends both the last sung word and the line. Here “Me” runs from 0.070 to 0.800 seconds, even though the next line starts at 4.000 seconds. This works without side tags too. Interior timestamps still start words. If the line has no explicit end, LyricsAlign leaves its timing alone.

GitHub Actions runs the lyric transformation tests with GNUstep on Linux, builds the rootless package, and checks the actual arm64 and arm64e USR00 headers inside the .deb before uploading it. Install the .deb and fully quit and reopen Music. The separate ELRCEndFix tweak is unnecessary for explicit end times. Disable it while testing to avoid two tweaks adjusting the same lyrics.

For an on-device check, use the example above with your eLRC converter. Verify that the first line is on the right, the fill finishes at 0.800 seconds and the next line starts on the left at 4.000 seconds.

Run the Foundation regression tests separately on macOS with Xcode installed.

```sh
xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation \
  LyricsTransform.m tests/LyricsTransformTests.m -o /tmp/lyrics-tests
/tmp/lyrics-tests
```
