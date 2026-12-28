# LyricsAlign 1.1.0
Sets the side of Apple Music lyric lines from tags in the lyrics. A tag applies until the next one.

    <left>
    [00:00.00] Hey
    <right>
    [00:00.10] Yo

Build with GitHub Actions only (Xcode makes the correct arm64e binary), then install the .deb and force close Music.

Not tested on a device. Logs are tagged [LyricsAlign]: "tags read" then "parser: N lines, matched N".
