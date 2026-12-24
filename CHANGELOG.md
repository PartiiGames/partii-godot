# Changes

## 0.5.0

**`update_room`, `set_listing` and `update_me` now answer.** `await` them to get `{ok: true, room}` once Partii
took the change, or `{ok: false, reason, message, field}` when it didn't: `field` names what was wrong
(`listing.name`). Before, a refused listing was silent. A game that calls them without `await` and ignores
the answer needs no change, unless its project turns Godot's `missing_await` or `return_value_discarded`
warning into an error (both are off by default): then write `await` or assign the answer.

- **Saves:** on desktop, the new signal `save_failed(slot, reason, message)` names a save Partii didn't store. It
  isn't sent again: keep the progress and save it later. `pending_saves()` at 0 means answered, not stored.
- **Who plays:** `player_changed` carries `player.reason`: `signed_in`, `signed_out`, `sign_in_ended` or
  `player_gone`. On desktop, a sign-in that ended is now told; before, the player quietly became a guest.
- **A game that can't start:** your exported page carries a small script that tells Partii when the first frame is
  on screen, or that the engine broke before it. Nothing to set up; export again.
- **Desktop libraries:** each one signs in, saves, and makes and joins rooms in headless Godot 4.6: Linux x86_64 on
  Ubuntu 24.04 and 20.04, macOS on Apple silicon (macOS 26) and Intel (macOS 15), Windows x86_64 on Windows Server
  2025. The Linux library needs glibc 2.31 or later. The macOS library is signed and notarized.
- **Threads:** the README now says where a threaded web export starts. Leave Thread Support off.

**Updating:** replace the whole `addons/partii/` folder. Desktop games also need the new libraries from the release
zip. With older ones in `addons/partii/bin/` everything goes on as before, but `save_failed` isn't sent and the
three calls can't answer (`unavailable`).
