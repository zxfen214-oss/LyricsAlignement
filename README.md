# LyricsAlign 1.1.1

Sets the side of Apple Music lyric lines from `<left>` and `<right>` tags. A tag applies until the next one.

    <right>
    [00:00.01]Love <00:00.07> Me<00:00.80>
    <left>
    [00:04.00]Next

The final timestamp ends both the last sung word and the line. Here “Me” runs from 0.070 to 0.800 seconds, even though the next line starts at 4.000 seconds. This works without side tags too. Interior timestamps still start words. If the line has no explicit end, LyricsAlign leaves its timing alone.

Build with GitHub Actions (Xcode makes the correct arm64e binary). The workflow tests the Foundation transformation on macOS, builds the rootless package and checks the arm64e ABI. Install the .deb and fully quit and reopen Music. The separate ELRCEndFix tweak is unnecessary for explicit end times. Disable it while testing to avoid two tweaks adjusting the same lyrics.

For an on-device check, use the example above with your eLRC converter. Verify that the first line is on the right, the fill finishes at 0.800 seconds and the next line starts on the left at 4.000 seconds.
