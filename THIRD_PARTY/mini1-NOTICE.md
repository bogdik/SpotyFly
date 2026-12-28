# Mini 1 runtime libraries

The installer copies these files only onto Mini 1. They are
needed because that firmware has no glib/pcre, its patched libasound aborts
inside apulse, and Soloist playback needs the math shim and the ALSA
samplerate plugin.

| File | Origin | License |
|---|---|---|
| `solo/mini1/libglib-2.0.so.0.6200.4` | GLib | LGPL-2.1, see `LGPL-2.1` |
| `solo/mini1/libpcre.so.3.13.3` | PCRE | BSD, see `BSD` |
| `solo/mini1/libasound.so.2.0.0` | alsa-lib | LGPL-2.1, see `LGPL-2.1` |
| `solo/mini1/alsa-lib/libasound_module_rate_samplerate.so` | alsa-plugins rate plugin | LGPL-2.1, see `LGPL-2.1` |
| `solo/mini1/libspotiya-math-shim.so` | spotiya math shim | no separate source in this tree; shipped because Mini 1 playback needs it |

Corresponding sources are the upstream projects named above. This repository
does not include Soloist, the speaker firmware, or the speaker configs.
