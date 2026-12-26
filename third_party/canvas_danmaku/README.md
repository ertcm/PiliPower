# canvas_danmaku

This directory contains the Flutter renderer used by the mobile player. It is based on [bggRGjQaUbCoE/canvas_danmaku at 23246ac](https://github.com/bggRGjQaUbCoE/canvas_danmaku/tree/23246ac7de8bd6b53426999806dfa80ffd10146c), including [the change discussed in PR 20](https://github.com/bggRGjQaUbCoE/canvas_danmaku/pull/20). It incorporates downstream renderer fixes from [PiliPlus TV](https://github.com/ertcm/PiliPlus/tree/14b91268d07ca23b766e22fc627da03de761022c/third_party/canvas_danmaku).

The Dart package is checked in to keep playback reproducible with this version of PiliPower. Its original [MIT license](LICENSE) is included. Android TV's native overlay is separate from this package.

When updating the renderer, check scrolling and fixed tracks, resizing, clearing and disposal. The host tests in [test/danmaku](../../test/danmaku) also exercise the integration with the playback clock.
