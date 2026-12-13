# Read-only NodeSeek sticker captures

Captured by the earlier authorized, read-only audit on 2026-12-12 from the official
NodeSeek static/image/sticker catalogue. These are test resources,
not a replacement for the production loader. No cookies, credentials, user content,
or account identifiers are included. Keep this folder in AnodeTests only.

| File | Official relative path | Observed bytes |
| --- | --- | --- |
| xhj-001.png | xhj/001.png | PNG |
| xhj-013.gif | xhj/013.gif | PNG despite the GIF name |
| ac-01.png | ac/01.png | PNG |
| yct-001.gif | yct/001.gif | Animated GIF |
| emoji-00.png | emoji/00.png | PNG fallback for Fluent MOV/WebM |

The offline visual test injects an isolated URLProtocol into ForumTransport. It
serves only known captured catalogue assets; MOV and unknown requests fail and
exercise the real loader's static fallback. Network tests use URLProtocol fixtures
and do not contact the domains in their fixture HTML. A real third-party metadata
probe and installed-app Universal Links still require separate online acceptance.
