# Startup and motion verification

Compared the local Next.js production build at 45547bf with the optimized login page on Windows Chrome. Measurements cover the login field appearing at 95% cumulative opacity and nonzero width, measured from navigation start. Each profile used three navigations in one fresh page, including a cold first load and two repeat loads. These small samples mix cache states. They measure visibility only, not readiness to submit, input delay or authenticated dashboard startup.

| Simulated profile | Original trials (ms) | New trials (ms) | Median before → after | Idle callbacks before → after |
| --- | --- | --- | --- | --- |
| 360×740, 2 GB, 2 cores, 6× CPU throttle | 4321, 3006, 1489 | 2337, 799, 959 | 3006 → 959 ms | 316 → 0 |
| 390×844, 4 GB, 4 cores, 3× CPU throttle | 1565, 848, 869 | 825, 331, 341 | 869 → 341 ms | 310 → 0 |
| 1440×900, 8 GB, 8 cores, no throttle | 726, 618, 620 | 228, 183, 107 | 620 → 183 ms | 477 → 0 |

Hardware hints were overridden in the browser. Actual RAM and CPUs were not restricted. JavaScript frame callbacks were counted over 1.1 seconds after settling for 2.3 seconds. CSS animation and compositor activity can continue without JavaScript callbacks.

The root motion provider handles all pages. The dashboard no longer waits for an additional timed splash. Frame monitoring runs only during short input samples. Changing visibility stops the sample. The login and signup cards and homepage heading render at full opacity without waiting for entrance animation. Chrome and Playwright WebKit checked the home, login and signup pages at 375 and 1440 pixels, 200 ms after DOMContentLoaded. The mobile setting used reduced motion. No horizontal overflow was observed. One rapid desktop WebKit sequence reported four uncaught errors. Four follow-up runs with error logging did not reproduce them. This needs an actual Safari check.

Flutter now initializes preferences alongside the platform probe and defers cache pruning until after the first frame. The reveal history is capped at 600 keys. The attendance placeholder test measured 29 active frame callbacks before and one after for balanced, high and ultra profiles. Lite and reduced-motion profiles used zero. A widget-test adaptation of the 400-row inbox integration fixture counted 358 row builds over twelve flings. No frame-time claim follows from this result.

On physical devices, profile cold launch to first usable dashboard, tab switches, inbox scrolls, keyboard opening and resume. Run the existing notifications_scroll_perf_test.dart in profile mode. Compare build and raster times separately against 16.7 ms at 60 Hz, 11.1 ms at 90 Hz and 8.3 ms at 120 Hz. No iPhone, Android device, Mac or native Safari was connected for this run.
