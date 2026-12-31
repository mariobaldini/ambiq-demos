# Doodle guesser on Zephyr: decided not to do

Each entry has the finding, who decided and when, the reason, and what would open it again.

<a id="t-zdoodle-009"></a>

- **T-ZDOODLE-009 — The graphics processor paints the screen.** The maintainer decided against it on 2026-12-31. The processor paints the
  longest part of the screen in 6 ms, and the graphics processor needs 1.3 MB of RAM. Open it again when a screen update is seen to lag.

<a id="t-zdoodle-002"></a>

- **T-ZDOODLE-002 — The guess time without the data cache.** The maintainer dropped it on 2026-12-31. The app keeps the cache on and has no
  use for the number. Open it again when the screen shows old pixels.
