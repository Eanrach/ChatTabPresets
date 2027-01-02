# Changelog

## 1.4.0 — 2027-01-02

Inline channel order/color editing in the existing channel column plus footer layout adjustments.

### Added

- **Inline channel editing in the existing “聊天频道” column** (the column
  next to message types, inside the normal tab editor; no separate page or
  extra button):
  - channel rows are now frames with a checkbox for the currently selected
    preset tab, the positional number and channel name, a text color swatch,
    and a three-line drag grip at the right edge;
  - the checkbox edits the selected preset tab's `channels` list exactly like
    before; switching the left preset tab refreshes the checks;
  - swatch colors come from `channelColors` when saved, otherwise from the
    character's current `CHANNEL<n>` color. Clicking a swatch opens the game
    `ColorPickerFrame` and edits the draft only; cancel restores the previous
    colors and dirty state. Floating-point drift below half an 8-bit color
    step is ignored so opening/closing a swatch without a visible change does
    not mark the draft dirty. The first edit on a preset without channel colors
    seeds `channelColors` with all current channel colors;
  - dragging a row (its label, blank area, or grip — not the checkbox or
    swatch) shows a floating row preview that follows the cursor while the
    dragged row dims as a placeholder. A frame `OnUpdate` driver uses only
    the cursor's vertical delta from drag start (one row height per step,
    half-row threshold) to compute the target index, so it does not depend on
    absolute screen/frame coordinate scaling. The list and floating row update
    live before release; releasing finalizes the order and the drag also stops
    automatically if the mouse button is no longer down. If the final order
    equals the order at drag start (a click, a drag that never crossed the
    threshold, or a drag moved back to its starting position), the previous
    `channelOrder` and dirty/transient-status state are restored so closing
    does not falsely prompt about unsaved changes. Only the draft's
    `channelOrder` changes — the live channel order is untouched until the
    preset is applied. A legacy preset's `channelOrder` is written only when
    the final order actually differs;
  - the channel list starts with the preset's saved `channelOrder`, then live
    joined channels not listed there, then selected-but-not-joined channels
    (marked with the existing unavailable/not-joined suffixes);
  - legacy presets without saved order/colors show current live values; merely
    viewing them does not mark those fields as managed.
- Core helpers `GetCurrentChannelColors()` and `GetChatTypeInfos()` to read
  live channel colors through the `ChatTypeInfo` proxy table.

### Changed

- The footer **Close** button moved from the first button row to the line
  below the four apply buttons, at the far right. The top-right window X is
  unchanged.
- The message column was narrowed slightly (320 → 300 px) and the channel
  column widened (260 → 280 px) to fit the inline swatch and drag grip.
- Footer status text width reduced to make room for the Close row.

### Tests

- New `105_addon_v14_channel_ui_spec.lua` (6 tests): Close-button geometry and
  absence of a separate channel page; inline order/color/check/drag wiring;
  live drag through the real row scripts with a shown proxy, dimmed
  placeholder, cursor-delta live upward/downward swaps and release cleanup
  without changing live order; no dirty prompt when a click/drag ends at the
  original order; ColorPickerFrame apply/cancel; legacy live fallback and
  first-edit seeding with live drag.
- Mock additions: minimal `ColorPickerFrame`. Full suite: **373 passed / 0
  failed**.

## 1.3.1 — 2027-01-02

Hotfix for chat text color capture in the live 12.1.7 client.

### Fixed

- **Chat text colors were not captured**: v1.3.0 enumerated `ChatTypeInfo`
  with `pairs()`. In the live client `ChatFrameSetup.lua` wraps
  `ChatTypeInfo` with a proxy table and `ImportAllListsToHash()` moves every
  entry into `getmetatable(ChatTypeInfo).__index`, then wipes the raw table.
  `ChatTypeInfo[key]` still works, but `pairs(ChatTypeInfo)` returns nothing,
  so `CaptureChatSettings()` produced empty `colors` and `channelColors`.
  The new `collectChatTypeInfos()` helper reads entries from the proxy table,
  raw overrides and ChatTypeGroup event names; capture now records message
  type colors and channel colors as intended. The mock now mirrors the live
  proxy/wiped-table layout so the regression is covered.

### Upgrade notes

- Presets saved by v1.3.0 may have empty `colors` / `channelColors` tables.
  After installing v1.3.1, open `/ctp`, click either read button (for example
  “读取全部标签页”), and save the preset again to capture the current colors.

## 1.3.0 — 2027-01-02

Global channel order, per-tab channel order and chat text colors added to presets.

### Added

- **Global channel order**: captures the order returned by `GetChannelList()`
  (the drag order in Chat Settings > Channels). Applying reorders the joined
  channel slots with `C_ChatInfo.SwapChatChannelsByChannelIndex` and swaps the
  matching `ChatTypeInfo["CHANNEL<n>"]` entries, matching the official
  `ChatConfigChannelSettings_SwapChannelsByIndex` helper. Saved channels that
  are not joined here are ignored; live channels absent from the preset keep
  their relative order at the end.
- **Per-tab channel order**: `GetWindowChannels` now walks `frame.channelList`
  by numeric index instead of `pairs`, preserving the order in which channels
  were added (and surviving holes left by a live `RemoveChannel`). Applying
  already calls `AddChannel` in preset order, so the saved order is restored.
- **Chat text colors**: captures `ChatTypeInfo` colors for message types
  (`colors`), channel colors keyed by channel name (`channelColors`, resolving
  the current `CHANNEL<n>` slot after reordering) and `ChatAdditionalColors`
  such as `DISCORD_PLAYER_NAME` (`additionalColors`). Applying writes only
  entries whose value differs via `ChangeChatColor(chatType, r, g, b)`.
- The new fields live on the preset and are captured by both read buttons,
  the onboarding extraction and the manual initial draft (when chat settings
  are ready). All four apply modes restore them; colour and order differences
  are included in login mismatch detection.
- “Only add” can be confirmed when no new tabs are needed but global chat
  settings still differ from the preset; the confirmation lists the settings
  changes.
- Colour components are validated (`0..1`), rounded to 4 decimals, and unknown
  or invalid entries are dropped with warnings. Channel colors compare
  case-insensitively by name.
- Rollback snapshots now include global chat settings. Replace-mode rollback
  and add-only failure rollback restore the previous channel order and colors.

### Compatibility

- Presets saved by v1.2.0 and earlier have none of the new fields. They remain
  valid: login comparison ignores unmanaged settings and applying them does
  not change channel order or text colors. Clicking either read button writes
  the new fields into the draft; saving makes them part of the preset.
- Login comparison checks only the colour entries stored in the preset, so a
  character's extra message-type or channel colors do not cause a repeated
  mismatch after applying.
- Window appearance (tab title color, background color, opacity, font, size,
  docked/floating position, lock state), class-color name flags and combat-log
  filter colors are still not stored.

### Tests

- Mock additions: `ChangeChatColor`, `ChatAdditionalColors` and
  `C_ChatInfo.SwapChatChannelsByChannelIndex`.
- New `100_addon_v13_chat_settings_spec.lua` (9 tests) covers capture,
  validation/comparison, replace-all and add-only restoration, legacy presets,
  login comparison and rollback. Full suite: **366 passed / 0 failed**.

## 1.2.0 — 2026-12-20

Login detection and version-free interface requested after v1.1.1.

### Added

- **Login chat usage hint**: on entering the world the addon prints once per
  session: “ChatTabPresets 已加载。输入 /ctp 可打开聊天标签预设配置界面，
  输入 /ctp help 查看命令。” (English equivalent on non-zhCN clients). Later
  loading screens in the same session do not repeat it; a `/reload` or new
  login does.
- **Automatic login mismatch check**: after chat settings are ready, the
  character's live layout is compared with the saved preset. The comparison
  covers General and preset-eligible custom tabs (name, order, message groups,
  channels) and ignores protected/built-in tabs. Channels the character has not
  joined or that are disabled are ignored on both sides, because applying skips
  them; otherwise a successful apply with “some channels unavailable” would
  prompt again on every login.
- **One-click login prompt**: when the layout differs, a dialog explains that
  the current tabs differ from the saved preset and offers:
  - **一键应用 / Apply now** — applies the saved preset with `replace_all`;
  - **不应用 / Don't apply** — leaves every chat tab unchanged.
  Closing the dialog (X / Esc) also counts as “不应用”.
- **Persisted per-character choice**:
  - `autoApplyChoice = "apply"` (with `autoApplyChoiceAt`) is recorded when the
    prompt's Apply button succeeds or is queued in combat; applying is not a
    permanent opt-out, so a later layout drift prompts again.
  - `autoApplyChoice = "do_not_apply"` plus sticky `autoApplyDeclined = true`
    (with `autoApplyChoiceAt`) is recorded when the player declines. This
    character then never gets automatic popups again — even if the layout or
    the preset changes later or a preset becomes invalid — while manual
    `/ctp` editing, saving and applying remain available.
  - Future logins for a declined character print the usage hint and, if the
    layout still differs, a second chat reminder that they chose not to apply
    and can use `/ctp`; the mismatch reminder is omitted when the layout
    happens to match.
- `/ctp status` now reports whether the current tab settings match the saved
  preset, plus the recorded automatic-apply opt-out when present.
- Core helpers: `IsChannelAvailableForPreset`,
  `ProjectConfigToAvailableChannels`, `CurrentLayoutMatchesSaved`,
  `RecordAutoApplyChoice`.

### Changed

- **Removed preset save-version/revision wording from every user-facing
  surface**: save/ask-apply dialogs, onboarding extraction intro, login
  mismatch prompt, chat notices, `/ctp status`, `/ctp apply` confirmation and
  the configuration footer no longer show “第 N 版 / revision N”. Internal
  `revision` fields remain only for change detection and legacy
  `appliedRevision` bookkeeping; they are not displayed.
- Login auto-prompting no longer depends on the old one-time `prompted` flag.
  Characters that were already prompted by v1.0–v1.1 are checked again on
  login and are prompted if their layout differs, unless they have the new
  sticky `autoApplyDeclined` choice. `prompted` is still maintained for
  compatibility.
- Onboarding's “Later” and the save/apply-ask “Later” are not the sticky
  “不应用” choice: they keep their existing meaning and a later login mismatch
  can still prompt.
- Save button / manual apply prompts are unchanged in purpose: they still ask
  whether to apply when the user explicitly saves or applies. The opt-out only
  stops automatic login popups.

### Migration safety

- Saved presets get an internal `lastSavedByVersion` marker on save. A saved
  preset without that marker (from an older version) that has **zero custom
  tabs while the character still has removable live tabs** is not offered for
  one-click apply. This is the shape left by the v1.1.0 read-all bug and
  applying it would delete those live tabs. Instead login prints a chat
  warning asking the player to open `/ctp`, click “读取全部标签页”, and save
  again. Once saved by v1.2+, normal detection resumes (including an
  intentionally General-only preset).

### Tests / docs

- Added an original addon icon (`assets/logo.png`) and four animated UI previews
  (zhCN/enUS configuration read-all and login opt-out demos) with static PNG
  posters under `assets/screenshots/`, generated by `tools/make_demo_gifs.py`.
  These are clearly labelled rendered UI previews, not in-game recordings.
- Added `tests/cases/99_addon_v12_login_flow_spec.lua` (24 tests) covering the
  login hint, removal of revision text in zhCN/enUS and real UI/slash output,
  layout comparison (name/order/payload/channels/protected/unavailable),
  one-click apply, sticky per-character decline, legacy-state migration,
  unavailable-channel no-loop, and the legacy empty-tabs safety guard.
- Full headless suite: **357 passed / 0 failed / 0 skipped** (mock 77 + addon
  280).
- Live observation while preparing this build: the already-installed v1.1.1
  had been exercised in a real session. `ChatTabPresets.lua` now contains a
  saved revision 6 with three tabs (战利品 / 剧情 / 团队) and a character
  `appliedRevision = 6`; the corresponding `chat-cache.txt` has the same three
  tabs docked as non-selected pages. This confirms the numeric-isDocked read
  fix worked on the real client (the v1.2 login prompt itself is still
  awaiting real-session validation; existing non-empty saved configs will not
  hit the empty-legacy guard).

## 1.1.1 — 2026-12-20

Follow-up fixes for the two v1.1.0 field reports. Root cause of the read bug
was confirmed from the local 12.1.7 UI source plus the reporting character's
`chat-cache.txt` (custom tabs docked but `SHOWN 0` because they are not the
active page).

### Fixed

- **“读取全部标签页” only read the active tab on a real client.** `IsWindowActive`
  required `FCF_IsChatWindowIndexActive(id) == true`. The live helper returns
  boolean `true` only for a shown tab; for every other docked tab it returns
  `chatFrame.isDocked` as-is, and `FCFDock_AddChatFrame` stores that field as
  the **number `1`**. `1 == true` is false in Lua, so all non-selected docked
  tabs were discarded and only the currently displayed tab was imported.
  `IsWindowActive` now treats the return value with Lua truthiness, and its
  fallback also checks the frame's `isDocked` before relying on the C `SHOWN`
  flag. This fixes read-all, read-selected on a docked non-active tab, and the
  onboarding extract path, which all use the same activity classification.
- **Read-all gave the appearance that only one tab was read.** After a
  successful merge the editor stayed on General (the default selection) or an
  unrelated old preset. It now selects a preset that actually received live
  data: the first same-name updated preset, otherwise the first newly appended
  one, otherwise General. If the user already had a refreshed preset selected,
  it stays selected. The status line also lists the updated/added preset names
  (truncated safely for very long lists), not just counts.
- **Escape support for `/ctp`.** The config and dialog frames now have an
  explicit `OnKeyDown` route. Out of combat the topmost of the two frames owns
  keyboard capture (`EnableKeyboard` / `SetPropagateKeyboardInput`), consumes
  only Escape, and restores normal propagation afterwards. Clean Escape closes;
  dirty Escape opens the in-place Save / Don't save and close / Cancel prompt
  without hiding the editor first; Escape on that prompt is Cancel; Escape on a
  read-error or apply prompt dismisses only that prompt; Escape in the focused
  name field clears focus and takes the same route. Capture is released when
  the UI closes (also after combat ends). Keyboard APIs are never called in
  combat (they are protected there); in combat / if capture is unavailable the
  existing `UISpecialFrames` hide path remains as fallback.

### Tests / documentation

- Corrected the mock `FCF_IsChatWindowIndexActive` to return the live numeric
  `isDocked` value and added a live-shaped layout (`SHOWN 0`, docked custom
  tabs). Added 26 regression tests for the numeric result, multi-tab merge,
  onboarding extraction, visible target selection/named status, and Escape
  routing (clean/dirty/name box/error dialog/apply result/combat).
- Full headless suite: **333 passed / 0 failed** (mock 77 + addon 256).
- Live re-validation after installing this build is still pending. The
  existing saved preset on this machine (revision 4, empty `tabs`) was written
  by the buggy build; re-read the live tabs after updating before saving or
  applying again.

## 1.1.0 — 2026-12-20

Second iteration requested after reviewing the first build.

### Added

- **Two read buttons in the configuration window**:
  - **Read all tabs** reads every preset-eligible tab of the current character and **merges by name** into the draft: same-name presets have their messages/channels updated in place (name and position preserved), new names are appended, unmatched presets are kept, and reserved/record tabs are skipped.
  - **Read selected tab** reads the currently selected in-game chat tab with the same merge rules. Selecting the original General tab updates only the General preset; built-in, temporary and record-named tabs are rejected with a clear message.
- **Four apply buttons in the configuration window**:
  - Apply all (delete others) — v1.0 full apply: update General, replace removable user tabs, create all preset tabs.
  - Apply all (add only) — add missing same-name-filtered preset tabs; never delete or modify existing tabs or General.
  - Apply selected (delete others) — keep General and record tabs, delete all removable user tabs, create the selected preset tab.
  - Apply selected (add only) — add only the selected preset tab when its name is not present; never delete or modify anything else.
- Apply-button confirmation dialog that previews the exact mode effects, saves the draft on confirm only when content changed (no revision bump for unchanged content), applies in combat via the existing queue, and cancels without saving.
- No-additions notice for add-only modes (message + no save/apply when every target name already exists).
- Close confirmation when closing the configuration window with unsaved edits (X, footer close or Escape): **Save preset / Don't save and close / Cancel**.
- Add-mode rollback: a failure only closes tabs created by that attempt; existing tabs and General are untouched. Replace modes keep the snapshot-based best-effort rollback.
- Selection preservation for add-only modes (including a selected floating tab); replace modes still end on General.
- `ns.GetSelectedChatFrame`, `ns.MergeAllCurrentTabs`, `ns.MergeSelectedCurrentTab`, `ns.ConfigsHaveSameContent`, `ns.SaveConfigIfChanged`, `ns.ConfirmDraftApply`, `ns.GetApplyPlan(config, {mode, selectedIndices})`.
- New result fields: `mode`, `generalUpdated`, `skippedExisting`, `selected`; old `replace_all` fields remain compatible.
- New localisation (zhCN/enUS) for buttons, tooltips, confirmations, close prompt, read status and mode-specific results.

### Changed

- Config window redesigned to 900×700 with a three-row footer: read/save/discard/close row, four apply buttons row, wide status line.
- Onboarding primary button is now **Read all tabs** (same behaviour: read all, auto-save and ask to apply with `replace_all`).
- Reader no longer replaces the whole draft; it merges by trimmed, case-insensitive tab name.
- Capacity preflight is mode-aware (replace uses kept + targets; add-only uses existing user tabs + additions).
- `UI:OnExtract` remains as a compatibility alias for the new merge-based read-all; `UI:HideConfig` is a programmatic force-close that bypasses the unsaved-changes prompt.
- Esc-close on a dirty config is intercepted via the `OnHide` handler: the close confirmation is shown and the config window is re-shown behind it.

### Known limitations

- "Apply selected" in the UI acts on the single highlighted preset tab (the API accepts an array of selected indices for future multi-select UI). It does not apply the General tab; use "Apply all (delete others)" for General updates.
- "Add only" modes skip same-name existing tabs rather than overwriting them, and never modify General.
- Rollback remains best-effort for replace modes (dock order may change when kept tabs are present; inactive slots may retain old names). Appearance, position and in-window chat history are not restored.
- Live in-game click-through validation is still pending; see `docs/IN_GAME_CHECKLIST.md`.

## 1.0.0 — 2026-12-20

First public release for World of Warcraft retail **12.1.7** (Interface **120107**, build 71586).

### Added

- First-account-load onboarding: extract current chat tabs, set up manually, or dismiss with “稍后再说”.
- Standalone configuration window (`/ctp`) with:
  - original General tab message/channel editor;
  - preset tab list with add, delete, reorder and rename;
  - message-type checkboxes driven by the live `ChatTypeGroup` (including `SYSTEM`, `PING`, `GUILD_ACHIEVEMENT`);
  - channel checkboxes from `GetChannelList` (zone, custom and community channels), with unavailable/unjoined markers;
  - extract-current-layout into the draft;
  - validation, revisioning and save-then-ask-apply flow;
  - status footer showing saved revision vs. applied revision.
- Shared account-wide preset with per-character first-load prompt using `UnitGUID` keys.
- Apply semantics:
  - updates the original General tab’s message groups and channels;
  - preserves reserved windows (General, Combat Log, Voice/TTS) and record-named user tabs;
  - closes other user tabs with `FCF_Close` + `SetChatWindowShown(false)` (never `FCF_PopInWindow`);
  - recreates preset tabs in order with `FCF_OpenNewWindow(name, true)`, resetting font to the client default;
  - reselects General and restores legacy selection globals;
  - reports deleted, kept, created and unavailable-channel details.
- Safety:
  - capacity preflight including protected tabs and extra built-in slots;
  - in-memory snapshot and best-effort rollback on Lua errors;
  - combat deferral to `PLAYER_REGEN_ENABLED`;
  - readiness state machine using `SETTINGS_LOADED`, a following `UPDATE_CHAT_WINDOWS`, and bounded timeout fallback;
  - explicit `SetChatWindowShown(false)` and maximize-before-close for minimized windows to prevent ghost tabs;
  - rejection of empty presets, duplicate (case-insensitive) names, overlong names, reserved keywords and invalid characters.
- `/ctp`, `/ctp status`, `/ctp apply`, `/ctp help`.
- Simplified Chinese and English localisation.
- Offline Lua 5.1 test harness, chat-window mock, scenario tests and static checks.
- API research report with source-line references in `docs/api-research.md`.

### Known limitations

- Presets store name, order, message groups and channels only; appearance, positions, sizes and in-window chat history are not preserved.
- Channels are not auto-joined; unavailable channels are skipped and reported.
- No Blizzard Settings category; use `/ctp` or the onboarding prompt.
- Chat-replacement addons that do not use Blizzard’s `ChatFrame1..10` may conflict.
- Live in-game click-through validation was not performed in this environment; see `docs/IN_GAME_CHECKLIST.md`.
