# ChatTabPresets 测试套件

离线、无头（headless）的自动化测试：**真实 Lua 5.1** 加载真实插件源码，在模拟的
WoW 12.1.7 (Interface 120107) 聊天 API 上运行；不需要 WoW 客户端、不需要网络。
测试断言的是**实际聊天窗口状态**（窗口配置、`messageTypeList`、`channelList` 及顺序、
`GetChannelList` 全局频道顺序、`ChatTypeInfo` / `ChatAdditionalColors` 文字颜色、
tab 名称、dock 顺序、字体、选中状态、DB），不只是提示文案。

当前基线（v1.4.0）：**373 passed / 0 failed**（mock 自检 77 + 插件行为 296；v1.1.1 的 `98_addon_v111_fixes_spec.lua` 26 项，v1.2.0 新增 `99_addon_v12_login_flow_spec.lua` 24 项，v1.3.0/v1.3.1 的 `100_addon_v13_chat_settings_spec.lua` 10 项，v1.4.0 新增 `105_addon_v14_channel_ui_spec.lua` 6 项）。

---

## 1. 快速开始

在仓库根目录（`D:\DSH_workspaces\魔兽世界\ChatTabPresets`）运行：

```powershell
python tests/run_tests.py                 # 全部 373 个用例
python tests/run_tests.py -v              # 同时打印每个通过的用例名
python tests/run_tests.py -k "Scenario"   # 子串过滤（不区分大小写，匹配 "suite :: test"）
python tests/run_tests.py --area mock     # 只跑模拟器自检（不依赖 addon/）
python tests/run_tests.py --area addon    # 只跑插件行为测试
python tests/run_tests.py --list          # 只列出用例名，不执行
```

- 退出码：`0` 全部通过；`1` 有失败用例；`2` 运行器/环境错误。
- 输出为 UTF-8（`run_tests.py` 会 `reconfigure` stdout，GBK 控制台也不会因中文崩溃）。
- 失败时打印期望/实际值（表格 pretty-print）与完整堆栈；末尾汇总 `TOTAL / PASSED / FAILED`。
- 用例彼此独立：每个用例自行创建全新 world / addon 实例（独立 Lua 环境），可任意顺序运行。

### Lua 运行时（离线）

| 项 | 值 |
|---|---|
| 解释器 | **lupa 2.9** 的 `lupa.lua51` 扩展模块（内嵌 Lua **5.1**，`_VERSION == "Lua 5.1"`） |
| Python | CPython **3.14.8**（win_amd64）；`python` 在 PATH 上 |
| 模块路径 | `tools/pylibs/lupa/lua51.cp314-win_amd64.pyd`（已解压，随仓库提交） |
| 离线 wheel | `tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl` |
| 依赖安装 | 测试时**不安装任何东西、不联网**；`tests/run_tests.py` 只把 `tools/pylibs` 加进 `sys.path` |
| 系统 Lua | 本机没有 `lua.exe`/`luajit`/编译器；不需要 |

`tools/verify_lua_env.py` 可单独自检运行时；`tools/gen_chat_types.py` 可从 live 源码
重新生成静态 `ChatTypeGroup`/`ChatTypeInfo`（见 §6）。若换机器/换 Python 版本导致
`lupa.lua51` 无法导入，重新解压或安装对应 wheel 到 `tools/pylibs` 即可：

```powershell
python -c "import zipfile; zipfile.ZipFile('tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl').extractall('tools/pylibs')"
```

> 注意：`lupa.LuaRuntime()` 默认是 Lua 5.5；runner 明确使用 `lupa.lua51.LuaRuntime()`。
> 自检用例 `runs on a real Lua 5.1 interpreter` 会防止误用其它版本。

---

## 2. 目录结构

```
tests/
  run_tests.py                  # Python 入口：加载 lupa.lua51、收集 cases、调用 run_tests.lua
  run_tests.lua                 # Lua 侧 runner：注册用例、xpcall、报告
  wow_mock.lua                  # WoW 12.1.7 聊天 API 模拟器（核心）
  wow_widget.lua                # 无头 Widget 层（帧/文字/贴图/按钮/脚本/事件/滚动条）
  addon_harness.lua             # 按 TOC 加载真实插件、注入 fake UI、驱动登录/事件/角色切换
  generated/live_chat_types.lua # 从 live 源码生成的 ChatTypeGroup / ChatTypeInfo（静态）
  support/testkit.lua           # describe/it + 断言 + 失败 diff
  support/fake_ui.lua           # ns.UI 的 headless fake（记录对话框/按钮/消息）
  support/fixtures.lua          # 测试数据：config / DB / 角色
  cases/
    00_environment_spec.lua     # Lua 5.1、生成表、默认 world
    10_chat_api_spec.lua        # 消息组/频道/窗口信息/改名/字号
    20_fcf_spec.lua             # FCF_*：分配、关闭、PopIn、dock、选择
    30_events_timers_ui_spec.lua# 事件、EventRegistry、C_Timer、战斗、StaticPopup、widget、快照
    40_addon_core_spec.lua      # 加载/API、校验(H)、DB/SaveConfig、保护名、提取、ApplyPlan
    45_addon_layout_spec.lua    # 真实缓存布局(dock 顺序≠窗口号)、城市后缀频道、重名提取
    50_addon_flow_spec.lua      # A 首次弹窗、就绪重试、B 提取→询问→应用、F 跨角色、G 战斗延迟
    60_addon_apply_spec.lua     # C 应用、D/D2 频道不可用与守卫、E 容量、Voice 槽、空预设、I 回滚、CloseChatWindow
    70_addon_ui_smoke_spec.lua  # 真实 UI.lua 无头冒烟（真实对话框/配置框）与 pendingApply 取消
    75_addon_v11_ui_spec.lua    # v1.1 真实 UI：读取按钮合并、四个应用按钮确认/取消、仅新增/选中、
                                #   关闭确认(Close/X/Esc/保存-不保存-取消)、程序性隐藏、save-ask 仍 replace_all
    80_addon_slash_spec.lua     # /ctp 命令、ConfirmApplySaved、保留窗口兜底=3
    90_addon_v11_core_spec.lua  # v1.1 Core：GetSelectedChatFrame、MergeAll/Selected、ConfigsHaveSameContent、SaveConfigIfChanged
    95_addon_v11_apply_spec.lua # v1.1 四模式：GetApplyPlan/ApplyConfig(add_all/add_selected/replace_selected/replace_all)、
                                #   skippedExisting/generalUpdated/selected、add 容量、选中保持、add-mode 回滚、ConfirmDraftApply
tools/
  pylibs/lupa/...               # 已解压的 lupa 2.9（含 lua51）
  vendor/lupa-2.9-cp314-cp314-win_amd64.whl
  gen_chat_types.py             # 生成 tests/generated/live_chat_types.lua
  verify_lua_env.py             # 运行时自检
```

`tests/` 下没有临时调试脚本；开发期的 `tools/_debug_*.py` / `_check_*.py` 已清理，`tools/` 只保留运行时、生成器与发布脚本。

---

## 3. 测试怎么写（Harness + fake UI）

```lua
local F = require("support.fixtures")

Test.describe("my feature", function()
    Test.it("does the thing", function(t)
        -- 1) 一个全新 world + 真实插件（默认：假 UI、标准登录事件、2s 后不自动推进）
        local h = t.NewAddon({
            world = { reservedWindows = 2, channels = { "General", "Trade" }, windows = { [3] = {...} } },
            db = F.db(F.config({ revision = 3 })),   -- 省略则模拟全新账号
            advance = 2,                               -- 登录后推进 C_Timer 队列 2s
        })
        assertEqual(h:OpenDialogTitle(), h.ns.L.CROSS_PROMPT_TITLE)
        local before = h:Snapshot()
        h:ClickDialog(1)                            -- 按 fake 对话框第 1 个按钮
        assertTrue(h.ns.lastResult.ok)
        assertListEqual(h:Snapshot().frames[1].messages, { "SAY", "GUILD", "LOOT" })
    end)
end)
```

常用入口（`ctx` = 测试函数参数 `t`）：

| 调用 | 说明 |
|---|---|
| `t.NewWorld(opts)` | 直接创建 `WoWChatMock` world（只测模拟器时用） |
| `t.NewAddon(opts)` | 新建 world + 按 TOC 加载真实插件 + 默认登录（可 `login=false` / `advance=0`） |
| `t.Harness.ReadTOC(path)` | 解析 .toc → metadata, files |
| `t.runtime` | `{ lua="_VERSION", python=..., lupa=... }` |

`Harness` 常用方法（`h`）：

| 方法/字段 | 说明 |
|---|---|
| `h.ns` | 插件命名空间（`env.ChatTabPresets`），即公开 API |
| `h.env` | 该 world 的 WoW 全局环境（`ChatFrame1..10`、`C_*`、`C_Timer`…） |
| `h.world` | 模拟器世界对象（`state`、`FireEvent`、`AdvanceTime`、`Snapshot`…） |
| `h:FireEvent(name, ...)` | 触发游戏事件（走 `RegisterEvent` 的帧 + EventRegistry + observers） |
| `h:AdvanceTime(sec)` | 推进 mock 时钟并执行到期的 `C_Timer` 回调（`time()` 同步前进） |
| `h:SetCombat(true/false)` | 切换 `InCombatLockdown()`，并在切换时触发 `PLAYER_REGEN_DISABLED/ENABLED` |
| `h:Snapshot()` | 断言用快照：`active`、`dock`、`frames[i]`、`windows[i]`、`selectedDock/selectedChat/currentChatFrameId`、`combat`、`nextOpenIndex`… |
| `h:GetDB()` / `h:GetSavedVariables()` | 读取（深拷贝）`ChatTabPresetsDB` / 所有 SavedVariables |
| `h:NextCharacter({ character=..., advance=..., windows=... })` | 同账号另一角色：沿用当前 DB，并默认复制当前账号级聊天窗口布局作为其“上一角色留下的聊天配置” |
| `h:ExportWindows()` | 导出当前窗口配置（可用于 seed 下一角色） |
| `h:Dialog()` / `h:OpenDialogTitle()` / `h:DialogTitles()` | fake UI 当前/全部对话框 |
| `h:ClickDialog(i)` / `h:CloseDialog()` / `h:AckDialog()` | 按第 i 个按钮（真实 UI 语义：先关框、不触发 onClose）；关闭（触发 onClose）；按 OK |
| `h:LastMessage()` / `h:LastResult()` | 最近一条 fake `ShowMessage` / 最近 `ns.ShowApplyResult` 的结果 |

`Harness.new` 的关键选项：`world`（传给 `WoWChatMock.new` 的选项；`channels`、`reservedWindows`、
`generalMessages`、`generalChannels`、`voiceTabActive`、`windows`、`locale` 等也可直接放顶层）、
`db`、`savedVariables`、`character = "Name"|{name,realm,guid}`、`login = true|false`、
`loginEvents = {{"ADDON_LOADED","ChatTabPresets",false}, ...}`、`advance = <秒>`、
`fakeUI = true|false`、`loadAddon = true|false`。

### 默认登录事件顺序

```
ADDON_LOADED("ChatTabPresets") -> PLAYER_LOGIN -> SETTINGS_LOADED -> UPDATE_CHAT_WINDOWS
-> PLAYER_ENTERING_WORLD(true, false)
```

这是按插件的就绪设计选定的：`UPDATE_CHAT_WINDOWS` 只有在 `SETTINGS_LOADED` **之后**才算就绪。
需要别的顺序时传 `loginEvents`（例如 `noSettingsLogin()` 只发 `ADDON_LOADED/PLAYER_LOGIN/
PLAYER_ENTERING_WORLD` 来测就绪门槛与重试/超时）。

### 不替换 UI（真实 UI.lua 冒烟）

`t.NewAddon({ fakeUI = false, ... })` 时 `ns.UI` 是真实 `UI.lua`；测试直接读/点真实控件：
`h.ns.UI.dialogFrame:IsShown()`、`dialogTitle:GetText()`、`dialogBody:GetText()`、
`dialogButtons[i]:Click()`、`ns.UI:OpenConfig()`、`OnExtract()`（= `OnReadAll` 别名）、`OnAddTab()`、
`OnNameChanged()`、`OnSave()`、`OnDeleteTab()`、`OnMoveTab()`、`OnDiscard()`。见 `70_addon_ui_smoke_spec.lua`。

**v1.1 真实 UI 控件与驱动方式**（见 `75_addon_v11_ui_spec.lua`）：

- 读取按钮：`UI.readAllButton`（`L.BTN_READ_ALL`）/ `UI.readSelectedButton`（`L.BTN_READ_SELECTED`），
  点击进入 `UI:OnReadAll()` / `UI:OnReadSelected()`（合并进 `UI.draft`，置 `dirty=true`，不保存）；
  `UI.transientStatus` 为 `FormatReadAllStatus/FormatReadSelectedStatus` 文案。
- 四个应用按钮：`UI.applyButtons[1..4]` 与 `UI.applyButtonByMode["replace_all"|"add_all"|
  "replace_selected"|"add_selected"]`；`UI.applyModes` 为模式顺序；`UI:OnApplyMode(mode)` 走
  `ns.ConfirmDraftApply`。选中 `"general"` 时 `[3]/[4]` 由 `UI:UpdateApplyButtons()` `SetEnabled(false)`
  （mock 的 `Button:Click()` 遵守 disabled 状态，不会触发 OnClick；直接调 `UI:OnApplyMode` 仍会被拒绝并弹
  `CANNOT_APPLY_TITLE` + `ERR_NO_PRESET_SELECTED`）。
- 对话框仍是 `UI:ShowDialog`（确认/结果/错误/关闭确认都是它）；`ns.ConfirmDraftApply(draft, mode,
  selectedKey, opts)` 返回 `plan` 或 `nil`。测试里可包一层 `UI.ShowDialog` 记录所有
  `title`（`75` 的 `trackDialogs(h)`）来断言“没有多余的关闭确认”，因为后一个对话框会替换前一个。
- 关闭：`UI.closeButton`（底部 Close）、`UI.closeX`（右上角 X）→ `UI:RequestCloseConfig()`；
  脏草稿弹 `CLOSE_CONFIRM_TITLE`，按钮顺序 = `{BTN_SAVE, BTN_DISCARD_CLOSE, BTN_CANCEL}`；
  `UI:HideConfig()` / `UI:ForceHideConfig()` = 程序性强制关闭（不弹，`UI:OnSave` 旧路径/`RequestApply` 用）。
- **Esc 回退 / UISpecialFrames（旧 `75`）**：`ChatTabPresetsConfigFrame` 仍在 `UISpecialFrames` 中；直接
  `h.ns.UI.configFrame:Hide()` 模拟内置回退关闭：脏草稿 → `OnHide` 弹 `CLOSE_CONFIRM_TITLE` 并置
  `closeConfirmPending=true`，再用 `C_Timer.After(0, reopen)` 重新显示 config；因此随后要
  `h:AdvanceTime(0)` 才会看到 `configFrame:IsShown()` 恢复。干净草稿的 Esc 直接 `OnConfigHidden()`。
  `UI:ShouldConfirmClose()` 仅在 `draft ~= nil and dirty == true` 时为真。
- **真实 Esc 键盘路由（v1.1.1 `98`）**：`h:PressEscape()`（`world:PressKey("ESCAPE")`）走小型键盘模型：
  焦点输入框先收到 `OnEscapePressed`；否则由 `EnableKeyboard(true)` 且显示的帧收到 `OnKeyDown(key)`；
  若该帧把 `SetPropagateKeyboardInput` 设为 `false`，本次 Esc 被消费，否则回退到隐藏 `UISpecialFrames`
  中最后显示的一帧。`EnableKeyboard` / `SetPropagateKeyboardInput` 在 mock 战斗中调用会抛错。
  脱战时 `UI.keyboardOwner` 应为显示中的 `dialogFrame` 或 `configFrame`；关闭后应为 nil 且两帧
  `__keyboardEnabled` 不再为 true。输入框聚焦时一次 Esc 清焦点并进入同一路由。
- 「读取选中标签页」依赖游戏内选中页：`selectGameFrame(env, frame)`（= `FCF_SelectDockFrame` +
  `SELECTED_CHAT_FRAME` + `CURRENT_CHAT_FRAME_ID`）。`ns.GetSelectedChatFrame()` 的解析优先级：
  未停靠且 shown 的 `SELECTED_CHAT_FRAME` → `FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK)` /
  `dock.selected` → `SELECTED_CHAT_FRAME` → `FCF_GetCurrentChatFrameID()`/`CURRENT_CHAT_FRAME_ID` → nil。

真实 UI 只依赖 `wow_widget.lua` 提供的无头控件层；不做像素/模板/视觉断言。

---

## 4. 模拟器（`tests/wow_mock.lua`）覆盖的 API

按 live 12.1.7 FrameXML（`addon-research/wow-ui-source`，commit `1b7e710`，版本 12.1.7.71586）建模：

- **聊天帧**：`ChatFrame1..10`、`ChatFrame1Tab..ChatFrame10Tab`（+`TabFlash`/`Background`/`EditBox`）、
  `DEFAULT_CHAT_FRAME`、`GENERAL_CHAT_DOCK`、`CHAT_FRAMES`、`UISpecialFrames` 等。
  字段：`messageTypeList`、`channelList`、`zoneChannelList`、`isDocked`、`dock`、`isInitialized`、
  `id`、`name`、`isTemporary`、`isLocked`、`minimized`、`minFrame`、`editBox`、`privateMessageList`…
  方法：`AddMessageGroup`、`RemoveMessageGroup`、`ContainsMessageGroup`、`RemoveAllMessageGroups`、
  `UnregisterAllMessageGroups`、`RegisterForMessages`、`AddSingleMessageType`、`AddChannel`、
  `RemoveChannel`、`ContainsChannel`、`RemoveAllChannels`、`SetChannelEnabled`、`RegisterForChannels`、
  `Clear`、`AddMessage`、`GetFont/SetFont`、`GetID/GetName` 等。
- **窗口配置（C 侧）**：`GetChatWindowInfo`（10 值 tuple）、`GetChatWindowMessages/Channels`、
  `AddChatWindowMessages`、`RemoveChatWindowMessages`、`AddChatWindowChannel`、
  `RemoveChatWindowChannel`、`SetChatWindowName`、`GetChatWindowName`、`SetChatWindowShown`、
  `SetChatWindowLocked`、`SetChatWindowDocked`、`SetChatWindowSize/Color/Alpha/Uninteractable`。
- **FCF_***：`FCF_GetNextOpenChatWindowIndex`、`FCF_IsChatWindowIndexActive/Reserved`、
  `FCF_CanOpenNewWindow`、`FCF_OpenNewWindow(name,noDefaultChannels)`、`FCF_Close`、`FCF_PopInWindow`、
  `FCF_RestoreChatsToFrame`、`FCF_DockFrame/UnDockFrame/SaveDock`、`FCF_SelectDockFrame`、
  `FCF_SetWindowName/Color/Alpha`、`FCF_SetChatWindowFontSize`、`FCF_SetLocked/Uninteractable`、
  `FCF_GetChatWindowInfo`、`FCF_GetNumActiveChatFrames`、`FCF_IterateActiveChatWindows`、
  `FCF_GetChatFrameByID`、`FCF_GetCurrentChatFrame(ID)`、`FCFDock_*`、`FCF_MinimizeFrame`、
  `FCF_MaximizeFrame`、`FCF_CheckShowChatFrame`、`FCF_DockUpdate`、`FCF_NewChatWindow`、
  `FCF_ResetChatWindows`、`FCF_Tab_GetChatTabByID`、`IsBuiltinChatWindow`、`IsCombatLog`、
  `IsVoiceTranscription`、`ChatFrameUtil` 子集。
  **`FCF_IsChatWindowIndexActive` 精确返回值**：显示中的页返回布尔 `true`；隐藏但停靠的页返回
  `chatFrame.isDocked`，即 **数字 `1`**（不是布尔真值）。这是 v1.1.0 实机漏读非当前页的根因，mock
  不可再把它简化为布尔值；`98` 有实机 `chat-cache` 形态（`SHOWN 0`、docked 自定义页）回归。
- **频道**：`GetChannelList()` → `id, name, disabled` 三元组；`GetChannelName(ref)` → `id, name`（未加入 `0, nil`）；
  `GetNumDisplayChannels`/`GetChannelDisplayInfo`；`C_ChatInfo.GetChannelList` 同源；
  `AddChatWindowChannel` 仅在频道已加入且未被禁用时成功（返回 localID），否则 `nil` 并记录到
  `world.state.channelFailures`（`not_joined`/`disabled`）。`GetChannelName` 支持名字、`"1. General"`
  短名、数字 ID。
- **C_ChatInfo**：`GetNumReservedChatWindows()`（默认 mock `reservedWindows=2`，可设 3；还会
  覆盖 `GetChannelList`、`GetChannelShortcut*`、`GetGeneralChannelID`、`IsChannelRegional*` 等）。
- **聊天类型**：`ChatTypeGroup`/`ChatTypeInfo`/`ChatTypeGroupInverted` 来自 live 文件生成；
  `Constants.ChatFrameConstants.MaxChatWindows = 10`、`CHAT_FRAME_DEFAULT_FONT_SIZE = 18`、
  `CHAT_NAME_TEMPLATE = "Chat %d"`、`GENERAL`/`COMBAT_LOG`/`VOICE` 等。
- **事件/定时器/战斗**：`CreateFrame`（`SetScript/HookScript/RegisterEvent/UnregisterEvent/TriggerEvent`）、
  `EventRegistry`（`RegisterCallback/UnregisterCallback/UnregisterAllCallbacks/TriggerEvent/
  RegisterFrameEventAndCallback`）、`C_Timer.After/NewTimer/NewTicker`（队列，手动推进）、
  `GetTime()`、`InCombatLockdown()`、`UnitAffectingCombat`、`PLAYER_REGEN_DISABLED/ENABLED`。
- **StaticPopup**：`StaticPopupDialogs`、`StaticPopup_Show/Hide/Visible`；`world:AcceptPopup/CancelPopup/
  GetActivePopup/GetPopupHistory`（`Show` 不格式化文本、不调 `OnShow`；`Accept/Cancel` 调对应回调）。
- **角色/DB 辅助**：`UnitGUID/UnitName/UnitFullName/GetRealmName`、`GetLocale`(默认 `enUS`)、
  `GetBuildInfo`、`CVar`、`print`（写入 `world:GetChatMessages()`）、`DEFAULT_CHAT_FRAME:AddMessage`。
- **Widget 层**：`CreateFrame` + 常用 Frame/Button/EditBox/ScrollFrame/CheckButton/Texture/FontString
  方法；未知的 PascalCase 方法为 no-op（记录在 `world.state.unknownWidgetCalls`）；小写数据字段
  缺失时返回 `nil`（不会把 `frame.isDocked` 误当函数）。聊天帧是严格的：缺失字段一律 `nil`。

### 控制/观察 API（world）

```lua
local w = t.NewWorld({ reservedWindows = 2 })          -- 或通过 Harness: h.world
w:SeedWindow(4, { name="Trade", shown=true, docked=4, messages={"SAY"}, channels={"Trade"} })
w:ResetWindows(); w:ResetWindow(4)                     -- 回到初始 seed
w:SetJoinedChannels({ "General", { name="Trade", disabled=true } }); w:JoinChannel("Trade"); w:LeaveChannel("Trade")
w:SetCombat(true)                                      -- 触发 PLAYER_REGEN_DISABLED；false 触发 ENABLED
w:AdvanceTime(2.5); w:FlushTimers(); w:GetTime()
w:FireEvent("UPDATE_CHAT_WINDOWS"); w:OnEvent("X", fn)
w:Snapshot(); w:GetChatMessages("chat"|"print"|nil); w:GetAllMessageText(); w:ResetMessages()
w:SetReservedWindows(3, { activateVoice = true })
w:SetPlayer({ name="Alt", realm="TestRealm" })
```

`world:Snapshot()` 返回：
`{ reserved, maxWindows, nextOpenIndex, active={ids}, dock={ids}, selectedDock, selectedDockGlobal,
selectedChat, currentChatFrameId, combat, joinedChannels={names}, frames[id]={id,name,tab,shown,docked,
dockPosition,isInitialized,locked,messages,channels,zoneChannels,font}, windows[id]={name,shown,locked,
docked,dockIndex,messages,channels,font} }`。

断言辅助（`tests/support/testkit.lua`，测试里为全局）：
`assertTrue/assertFalse/assertNil/assertNotNil/assertEqual/assertNotEqual/assertDeepEqual/
assertNotDeepEqual/assertListEqual(顺序)/assertSameSet(无序)/assertContains/assertNotContains/
assertMatches(Lua pattern)/assertTextContains(纯文本)/assertNotMatches/assertRaises/eqPath/fail`。
`Test.describe(name, fn)` + `Test.it(name, fn)`；`-k` 匹配 `"suite :: test"`。

### 与 live 的刻意简化 / 保真说明

- `messageTypeList`/`channelList` 是**紧凑有序集合**：live 的 `AddMessageGroup` 可能留下重复项、
  `RemoveMessageGroup` 可能留 nil 洞；mock 去重/压缩（预设只关心有序集合，测试比较稳定）。
- `AddChatWindowChannel` 把频道名归一为已加入频道的规范名；`frame:AddChannel` 也存规范名。
- `FCF_OpenNewWindow` 按 live：只分配 `reserved+1..MaxChatWindows` 的最小空闲位；`noDefaultChannels`
  为假时加入 `SAY,YELL,GUILD,WHISPER,BN_WHISPER,PARTY,PARTY_LEADER,CHANNEL`；**不重置字体**
  （addon 显式调 `FCF_SetChatWindowFontSize` 重置）；不重置 `minimized`（addon 的 `CloseChatWindow` 处理）。
- `FCF_Close` 不清窗口名，也不把消息/频道并回 General；它依赖 `frame:Hide()` 的 `OnHide` 把
  `shown=false`（live `FloatingChatFrameMixin:OnHide`）；`minimized` 帧已隐藏，`Hide()` 不触发
  `OnHide` → 留下 `shown=true` 的“幽灵槽位”。`FCF_MaximizeFrame` 恢复可见；`ns.CloseChatWindow`
  先 Maximize 再 Close + `SetChatWindowShown(id,false)`。`FCF_Close` 对 `ChatFrame1` 是 no-op。
- `FCF_PopInWindow` 会先 `FCF_RestoreChatsToFrame(General, frame)` 合并，再 `FCF_Close`。
- `FCF_DockFrame` 不更新 `SELECTED_DOCK_FRAME`；`FCF_SelectDockFrame` 只更新
  `SELECTED_DOCK_FRAME` + `dock.selected`；`SELECTED_CHAT_FRAME`/`CURRENT_CHAT_FRAME_ID` 由 addon
  的 `selectGeneral` 显式恢复（测试断言四者 = 1）。`CURRENT_CHAT_FRAME_ID` 初始为 `nil`。
- `OnShow/OnHide` 仅在可见性真正变化时触发；`Hide`/`Show` 对已隐藏/已显示的帧不重复触发。
- 时间：`GetTime()` 与 `time()` 都跟随 mock 时钟（`time()` = 固定纪元 + `state.now` 秒），
  所以 addon 基于 `time()` 的 `startupSettled`/9s 超时可用 `AdvanceTime` 确定性测试。
- `IsBuiltinChatWindow(frame)`：默认 mock `reservedWindows=2`、无语音时仅 `ChatFrame1/2` 为内置；
  `ChatFrame3` 只有在 `reservedWindows>=3` 或 `voiceTabActive=true` 时才是内置 Voice（对应 lead
  确认的选项 B；真实 12.1.7 `GetNumReservedChatWindows()` 为 3，相关用例显式传 `reservedWindows=3`）。
  `ns.DEFAULT_RESERVED_WINDOWS=3` 兜底在 C_ChatInfo 返回 0/nil/缺失时生效（`80_*`）。
- `GetChatWindowChannels` 正常返回 `(name, localID)` 对；`zoneChannelList` 对未加入频道为 0。
  测试“城市后缀显示名”时用 `env.GetChatWindowChannels` 覆盖来模拟 C getter 返回 `"Trade - TestRealm"`。
- `ChatTypeInfo` 的颜色/`id` 是近似值（live 由客户端填充）；`ChatTypeGroup` 来自 live 源码生成。`ChatAdditionalColors` 含 `DISCORD_PLAYER_NAME`。为复现实机行为，`env.ChatTypeInfo` 是原始表为空、条目放在 `getmetatable(...).__index` 的代理表（对应 `ChatFrameSetup.lua` + `ImportAllListsToHash()` 的 `table.wipe`）；测试中读取全部条目需遍历 `getmetatable(env.ChatTypeInfo).__index`。
- `ChangeChatColor(type,r,g,b)` 会原位更新 `ChatTypeInfo`/`ChatAdditionalColors` 并模拟 `WHISPER` 同步 `REPLY`；`C_ChatInfo.SwapChatChannelsByChannelIndex(a,b)` 交换 `GetChannelList` 中两个槽位的频道名/禁用标记（槽位 `id` 不变），与官方 `ChatConfigChannelSettings_SwapChannelsByIndex` 的调用方式对应。未模拟 `UPDATE_CHAT_COLOR` 事件延迟或失败。
- `ColorPickerFrame` 为 v1.4 聊天频道列的色块提供最小 mock：`SetupColorPickerAndShow(info)` 记录 `info` 与初始颜色，`GetColorRGB()` 返回测试设置的 `_r/_g/_b`；测试直接调用 `info.swatchFunc()` / `info.cancelFunc()` 模拟取色与取消，不模拟真实颜色选择器界面。
- 未模拟：临时窗口（id > MaxChatWindows）、完整 `FCF_OnUpdate`/Tab 布局/Edit Mode/Settings、
  secret values、真实网络/区域/社区频道、SavedVariables 文件序列化（用深拷贝模拟重载）。

---

## 5. 覆盖范围（对应产品需求与 lead 的场景 A–I）

| 需求/场景 | 主要用例文件 |
|---|---|
| 环境/模拟器自检（Lua 5.1、ChatTypeGroup、FCF 语义、事件/计时器/Popup/widget） | `00`–`30`（77） |
| A 首次账号加载：2s 后弹窗、3 按钮顺序=提取/手动/稍后；稍后/关闭=onboardingDismissed；手动开配置；不重复弹 | `50`（A 6 + 就绪 5） |
| 就绪门槛：未就绪拒绝提取/应用且不写 prompted；`SETTINGS_LOADED→UPDATE_CHAT_WINDOWS` 才算就绪；0.5s 重试；9s 超时；settle 2s 兜底 | `50` |
| B 首次提取：General + 移除类标签（按 dock 顺序）；跳过保留/内置；保存 rev1 + 询问；应用/Later/关闭；空布局报错不保存；仅保护页无法保存空预设 | `50`、`45`、`60` |
| C 应用：General 精确覆盖（旧组/频道清除）；只删可删标签；保留标签内容不变；按配置顺序新建；空 General+有 tabs 允许；新标签字体重置 18；General 选中 + 三个全局恢复 | `60`、`45` |
| F 其他角色首次加载：询问应用/暂不/关闭；应用后记录 appliedRevision；暂不/关闭不修改；同角色不再问；Alt 独立；无效配置显式报错 | `50` |
| G 战斗：`RequestApply` 返回 deferred 且零改动；脱战后 `PLAYER_REGEN_ENABLED` 应用；无关事件不触发；`allowCombat`；启动自动流程在战斗中等待 | `50` |
| H 校验：空/纯空白/过长(32 字节、UTF-8 边界)/保留关键词(多语言)/`|` 与控制字符/重名(精确、trim、大小写不敏感)/过多标签/未知组降级警告/空预设非法 | `40`、`60` |
| 保存/DB：schema 初始化与迁移；revision 自增；失败不覆盖；深拷贝；GUID 键；prompted/appliedRevision/lastApplyHadWarnings；改名不丢状态 | `40` |
| 保护/提取：`IsProtectedTabName` 关键词与 word-boundary；`GetCurrentUserTabs` 只扫 active 且排除内置、按 dock 排序；最小化幽灵仍 active；提取截断/空名 fallback/未知组丢弃/全空拒绝 | `40`、`45`、`60` |
| 真实 12.1.7 缓存布局：窗4/5/6 docked=4/3/5 → 提取顺序 剧情、战利品、团队；应用后 dock=General,2,剧情,战利品,团队；窗2“记录”、窗3“语音”完全未改 | `45` |
| 频道基础名：`GetWindowChannels` 优先 `frame.channelList`（C getter 返回带城市后缀仍用基础名）；空时 fallback；提取后可回写 | `45` |
| 重名实机标签提取：全部保留并加 “ 2”/“ 3” 后缀；draft 可校验/保存 | `45` |
| D 频道不可用：未加入/禁用安全跳过；`unavailable` 顺序/内容；结果弹窗为警告标题并列出；`lastApplyHadWarnings`；仍算成功不触发回滚；加入后可用；干净应用清标志 | `60`（D、D2） |
| D2 频道守卫：未加入不调用 AddChannel；`GetChannelName>0` 但 AddChannel 返回 0 且未写入 → unavailable；加入后中途消失（post GetChannelName≤0）→ unavailable | `60` |
| E 容量/预检：保留标签占位、Voice 额外槽扣减、`max-reserved-builtinExtraSlots-kept`；超限 preflight 零改动且无回滚；恰好上限成功填满；9/8 个标签 limit；空预设 preflight | `60`、`40`、`45` |
| 内置保护：`IsBuiltinWindow`；`CountBuiltinExtraSlots`（reserved=2+活动 Voice=3 →1）；活动内置不删/不提取；r=3 最多 7 个预设标签；r=2 无语音时 index3 “Voice” 是普通用户标签 | `60`、`80` |
| I 回滚：FCF_OpenNewWindow 第 2 个失败 → 回滚成功（General+旧标签内容/名称恢复，`rolledBack=true`，错误非静默）；AddMessageGroup 抛错 → 回滚；回滚本身失败 → `rolledBack=false` + `rollbackError` + UI 明确提示；无 DB/状态误记 | `60` |
| `CloseChatWindow`/最小化幽灵：mock 的 minimize/close ghost 语义；Maximize；CloseChatWindow 释放槽位；应用时关闭最小化旧标签并复用槽位 | `60` |
| 真实 UI 冒烟：真实 onboarding 对话框/3 按钮；真实 Extract→Apply→OK；手动→真实配置框；Later；OnExtract/OnAddTab/OnNameChanged/OnSave/OnDeleteTab/OnMoveTab/OnDiscard；非法保存对话框；标签上限对话框；`pendingApply` 被 UI:OnSave 清除（Later 不应用旧版；Apply now 排队新版） | `70` |
| `/ctp`：注册；config/options/open；help/未知；status（无配置/已保存/已应用/计划）；apply 确认→应用；无配置错误；SlashCmdList 分发 | `80` |
| 兜底：`DEFAULT_RESERVED_WINDOWS=3`、C_ChatInfo 返回 0/nil/缺失/clamp | `80` |

### v1.1（第二版交互）新增覆盖

| 需求/场景 | 主要用例文件 |
|---|---|
| 读取 API：`GetSelectedChatFrame` 全部分辨路径（floating 优先、dock selected、全局回退、ID 回退、无选中=nil）；`MergeAllCurrentTabs`（General 更新、同名 trim/小写覆盖且保留预设名/位置、新名追加、未匹配保留、保护/内置跳过、skippedBuiltinCount/Count、幂等、预设上限 skippedLimit、空布局错误、未就绪/坏 draft、空 draft 表容忍）；`MergeSelectedCurrentTab`（General 只改 general、同名/新名、记录/保留/临时/inactive/无选中/上限/未就绪，错误不改 draft）；`ConfigsHaveSameContent`（忽略 rev/updatedAt、两侧规范化、顺序/名称大小写/载荷/数量差异、无效侧=false）；`SaveConfigIfChanged`（首存 rev1、同内容不升版且返回深拷贝、改内容升版、无效不改 DB/不建 config） | `90`（32） |
| 四模式计划 `GetApplyPlan(config,{mode,selectedIndices})`：plan 字段 `mode/tabs/targetTabs/selectedTabs/selectedIndices/skippedExisting/deletable/currentDeletable/kept/updateGeneral/deleteRemovable/currentUserCount/available/remaining`；`selectedIndices` 排序去重、`selectedIndex` 单数、空/越界/非数字/“general” → `ERR_NO_PRESET_SELECTED`、未知 mode → `ERR_INVALID_APPLY_MODE`；add 容量 `当前用户页(deletable+kept)+待新增≤available`（`ERR_CAPACITY_ADD_FMT`，含 3 kept+5 removable 的满槽场景）；replace_selected 容量；无效/空预设先失败 | `95`（8） |
| 四模式应用 `ApplyConfig`：**add_all** 不改 General/现有页、只加缺失名、trim+小写比所有 active 窗口（含 General；inactive 旧名不算）、`skippedExisting`、保持原选中（General/用户页/floating）；**add_selected** 单/多选、同名跳过、无新增仍 ok/created={}；**replace_selected** 不改 General、删可删、保留记录/内置、只建选中（多选按配置顺序）、选回 General、General 内容 byte-identical；**replace_all 默认** 旧字段 + `mode/generalUpdated/skippedExisting/selected`；`ApplyAndRecord` 记 appliedRevision | `95`（6+4+2） |
| 仅新增容量：add_all 满槽（8 用户页）→ preflight 不删任何旧页；replace_all 仍可释放；add_selected 选中容量；仅新增无可新增 → `ApplyConfig` ok/created={}（UI `ConfirmDraftApply` 才提示 NO_ADDITIONS） | `95`、`75` |
| add 模式回滚：只关闭本次 `createdIds`（add_all 第 2 个失败、add_selected 多选失败），General/所有旧标签/保留页/选中保持、旧标签不被删；回滚失败非静默；replace_selected 失败走快照恢复旧标签并选回 General | `95`（4） |
| `ConfirmDraftApply`：模式标题 `CONFIRM_APPLY_TITLE_FMT` / `CONFIRM_APPLY_INTRO` / Apply-Cancel；取消/onClose 不保存不应用不改 draft；确认时 `SaveConfigIfChanged`（改内容 rev+1 / 同内容不升 / 首存 rev1）→ `RequestApply(saved,{mode,selectedIndices})`；add 无可新增 → `NO_ADDITIONS_TITLE` 不保存不应用；selected 非数字/General/0/99 → `ERR_NO_PRESET_SELECTED`；无效草稿 `SAVE_FAILED`；战斗确认排队后按模式应用；未就绪拒绝；add 确认文案（will add / skipped / untouched） | `95`（14） |
| 真实 UI 读取：两个按钮文案；Read all 合并（General/同名/新名/未匹配/保护/内置跳过、`dirty=true`、不自动保存、`transientStatus`、`OnExtract` 别名+幂等、新草稿合并）；Read selected（General 只改 general、同名改并选中、新名追加、protected/reserved/none → READ_FAILED 不改 draft/dirty）；空布局 READ_FAILED | `75`（3+7） |
| 真实 UI 应用按钮：`applyButtons[1..4]` 文案/映射；General 选中时 selected 按钮禁用（Click 不触发）、`OnApplyMode` 直接调用弹 `CANNOT_APPLY_TITLE`+`ERR_NO_PRESET_SELECTED`；四个按钮确认框标题/正文/取消零保存零应用；四个模式确认→应用（replace_all 换全部/升版；add_all 只加 KeepMe、保原选中；replace_selected 只建 KeepMe、General 不动；add_selected 同内容不升版）；add 无新增提示；结果弹窗 `mode/generalUpdated/skippedExisting` 文案 | `75`（3+6） |
| 真实 UI 关闭确认：干净 Close/X 直关无对话框；脏草稿 Close/X → `CLOSE_CONFIRM_TITLE` + 3 按钮 `{BTN_SAVE, BTN_DISCARD_CLOSE, BTN_CANCEL}`；Cancel（含对话框 X/onClose）留编辑器；Don't save 关框丢草稿且 DB/chat 不变；Save（总升版）→ AskApply(Later 留编辑器/Apply now replace_all)；Save 非法 → SAVE_FAILED 保持打开+dirty；Esc = `configFrame:Hide()` → 确认 + `AdvanceTime(0)` 后 config 重新出现（Cancel/Discard/保存）；干净 Esc 直关；`HideConfig`/`ForceHideConfig` 程序性不弹；`RequestCloseConfig`；应用确认后程序性隐藏不追加关闭确认（trackDialogs 断言对话框序列） | `75`（10） |
| 真实 UI 回归：Save 按钮仍 `SaveConfig` 总升版 + AskApply(replace_all)；onboarding 首按钮文案 `BTN_EXTRACT_NOW="Read all tabs"` → 读取全部+保存+询问+Apply(replace_all)；跨角色提示 Apply 仍 replace_all；`pendingApply` 取消旧用例保持 | `75`（3）、`70` |

### v1.1.1（实机反馈修复）新增覆盖

| 需求/场景 | 主要用例文件 |
|---|---|
| `MergeAllCurrentTabs` 新元数据：`targetKey` 首个同名更新/首个新增/`"general"` 回退；`affectedKeys` 只标记真实更新或追加的预设 | `98`（4） |
| 实机 `chat-cache` 形态：仅综合页 `SHOWN 1`，自建“战利品/剧情/团队”停靠但 `SHOWN 0`；mock `FCF_IsChatWindowIndexActive` 返回数字 `1`；`IsWindowActive` 按真值接受；`GetCurrentUserTabs`/`MergeAllCurrentTabs`/`ExtractCurrentLayout` 都导入全部 3 页及各自载荷；FCF 函数缺失/抛错时回退仍看 `isDocked` | `98`（5） |
| 真实 UI 读取：实机形态追加 3 页并选中首个新增“战利品”；选中无关旧预设且游戏内选中另一页时仍读全部并切到首个刷新预设、右侧消息勾选与名称一致；当前已选刷新预设保持不变；仅综合页可读时回退 General 且应用选中禁用；新草稿选中首个新增；状态栏包含更新/新增名称 | `98`（5） |
| Esc 显式路由：干净关闭并释放捕获/非 Esc 透传/重开可用；未保存原位弹确认、Esc 取消、再次 Esc 仍确认、显式不保存关闭；未保存 Esc→保存→AskApply 的 Esc=Later→再 Esc 关闭且无第二次未保存确认；读取错误对话框 Esc 只关它且草稿仍 dirty；名称框聚焦一次 Esc 清焦点并路由（脏/干净）；同 `GetTime()` 重复调用幂等 | `98`（7） |
| 战斗与回退：战斗中开 `/ctp` 不调用受保护 API、Esc 走 `UISpecialFrames`；脱战前已打开脏编辑器进战斗后 Esc 回退弹确认并重开、Esc 取消；战斗中 X 关闭不报错；脱战后重新同步/释放捕获 | `98`（3） |
| 配置隐藏后的对话框：应用结果对话框接管键盘并可 Esc 关闭；无配置框的 onboarding 对话框可 Esc 关闭并走 `onClose` 标记已询问 | `98`（2） |

### v1.2（登录提示 / 自动差异检测 / 免打扰）新增覆盖

| 需求/场景 | 主要用例文件 |
|---|---|
| 登录聊天框使用提示：进入世界输出一次 `/ctp` 提示；同会话后续 `PLAYER_ENTERING_WORLD`（切换加载界面）不重复；`Relogin` 新会话再输出一次；无预设/有预设/匹配/不匹配场景都会输出 | `99`（2） |
| 去除预设保存版本号文案：遍历 zhCN 与 enUS 的 `ns.L`，不得含 `revision`、`第 %d 版`、`预设版本`；真实 UI 保存/应用询问/状态栏及 `/ctp status` 输出均无版本数字 | `99`（2） |
| 布局一致性比较：完全一致（跳过受保护 History）→ `true,"same"`；综合页/标签页消息或频道、名称大小写、顺序、多页/少页 → `false,"different"`；未就绪/空现状的 reason；未加入或禁用频道在两侧投影后忽略（应用后不反复提示）；可用但缺失的频道仍是差异 | `99`（4） |
| 登录不一致弹窗：标题/正文/两按钮（`一键应用`/`不应用`）无版本号；选择前不改布局、不记选择、不应用；一键应用按 `replace_all` 应用成功并记 `autoApplyChoice="apply"`、`autoApplyChoiceAt`，无 `autoApplyDeclined`；下一登录同布局不再弹；之后布局再次偏离会重新提示；包含不可用频道的一键应用成功后因投影比较不会反复提示 | `99`（4） |
| “不应用”持久选择：记录 `autoApplyChoice="do_not_apply"`、`autoApplyDeclined=true`、`autoApplyChoiceAt`，布局与 DB 预设不变，聊天确认；下次登录无任何弹窗，仅登录使用提示 + 不一致聊天提醒；关闭弹窗也算不应用；布局继续变化仍不弹；手动应用后布局匹配只剩通用登录提示，且 `autoApplyDeclined` 不被清除；按 GUID 隔离（Tester 拒绝不妨碍 Alt 收提示，Alt 应用只写 Alt 状态） | `99`（6） |
| 旧数据与迁移：布局已匹配且无 prompted/applied 状态不提示；旧版 `prompted=true`/`appliedRevision` 不再阻止检测，会提示；旧 `autoApplyChoice="apply"` 无 declined 时仍提示；旧版空 `tabs` 且无 `lastSavedByVersion` + 当前有可删除自建页 → 不弹一键应用，仅聊天警告；重新读取并保存后写入标记、恢复普通比较/提示；v1.2+ 标记过的故意零标签预设可正常提示（预览删除现有页）；已拒绝角色遇到非法保存预设时只发聊天错误不弹窗 | `99`（6） |

### v1.3（频道顺序 / 聊天文字颜色）新增覆盖

| 需求/场景 | 主要用例文件 |
|---|---|
| 采集：`ExtractCurrentLayout` 读取 `channelOrder`（`GetChannelList` 顺序）、`channelColors`（按频道名的 `CHANNEL<n>` 颜色）、`colors`（消息类型）、`additionalColors`；原综合页与自建页各自保持 `frame.channelList` 顺序；`channelList` 出现空洞仍按数字下标读剩余项 | `100`（2） |
| v1.3.1 实机回归：`env.ChatTypeInfo` 原始表为空（`pairs()` 无条目），通过 `getmetatable(...).__index` 仍能采集 `SAY` 与 `CHANNEL1` 颜色；`ns.GetChatTypeInfos()` 能枚举 `SAY`/`CHANNEL1` | `100`（1） |
| 校验/比较：旧预设新字段为 `nil`；`channelOrder` 去空白、去重、保序；颜色四舍五入与越界/未知类型/混入 `CHANNEL<n>` 的丢弃警告；`channelColors` 键去空白；`ConfigsHaveSameContent` 严格比较新字段（频道颜色键不区分大小写）；`SaveConfigIfChanged` 把旧预设新增字段视为变更并升版 | `100`（2） |
| 应用：replace_all 恢复全局频道顺序（交换槽位与 `ChatTypeInfo`）、频道颜色、消息类型颜色、附加颜色，保留预设未保存的条目；预览列出全局变更；add_all 在无新标签可加时仅应用设置，跳过当前不存在的预设频道、当前多出的频道保持相对顺序排在末尾，并保持现有同名标签不变；设置不同的仅新增确认框/结果框出现 `APPLY_GLOBAL_*` / `RESULT_GLOBAL_*` 文案 | `100`（2） |
| 兼容与比较：旧预设应用不改频道顺序与颜色，预览不出现全局设置行；登录比较对未管理字段用当前值占位；登录比较只检查预设保存的颜色键，当前多出的颜色不造成不一致 | `100`（2） |
| 回滚：`BuildRollbackSnapshot` 包含 `chatSettings`；`ApplyChatSettings` 后调用 `RestoreBackup(snapshot)` 恢复频道顺序、`CHANNEL1` 颜色、`SAY` 颜色与附加颜色，未改动的颜色保持原值 | `100`（1） |

### v1.4（聊天频道列拖动/色块 / 底部布局）新增覆盖

| 需求/场景 | 主要用例文件 |
|---|---|
| 底部布局：`closeButton` 锚定 `BOTTOMRIGHT`、x=-24、y=30（应用按钮行 y=64 的下一行）；不存在 `channelSettingsButton`/`channelView`（无单独频道页）；`chanHint` 文案；`closeX` 保留 | `105`（1） |
| 频道列显示：`chanRows` 按预设 `channelOrder` 列出序号/频道名/色块/勾选；`row.frame` 鼠标启用、注册 `LeftButton` 拖动并带 `OnDragStart`/`OnDragStop` 脚本；保存的 `channelColors` 优先、缺失时回退实时 `CHANNEL<n>` 颜色 | `105`（1） |
| 交互：列内复选框切换当前选中标签页的 `channels`（General 与预设标签互不影响）；通过 `row.frame` 的真实拖动脚本触发 `OnDragStart`/`OnDragStop`，测试覆写 `GetChannelDragCursor` 后调用 `OnChannelDragUpdate`，按相对按下位置的光标垂直位移计算：浮动预览行显示、原行 alpha 0.35、半行（10px）内不换位、越过阈值在松手前实时下移/上移、同一位置不振荡、松手隐藏预览/驱动并还原 alpha；最终草稿 `channelOrder` 回到 Trade/General/LocalDefense，`GetChannelList` 实机顺序不变 | `105`（1） |
| 未保存状态：无位移点击式拖动不置脏且 `ShouldConfirmClose()` 为 false；拖动一行置脏后拖回原位再松手，恢复拖动前 `channelOrder` 与脏状态，关闭不提示保存 | `105`（1） |
| 取色器：点击色块调用 `ColorPickerFrame:SetupColorPickerAndShow`；`swatchFunc` 写入草稿颜色、置脏并刷新色块；`cancelFunc` 还原打开前颜色、色块与脏状态 | `105`（1） |
| 旧预设：无频道顺序/颜色的旧预设列显示实时频道颜色；改一个颜色会用当前频道颜色补全 `channelColors`，不创建 `channelOrder`；首次调用实时拖动更新（`OnChannelDragUpdate`）才初始化 `channelOrder` | `105`（1） |

### 已知限制（测试没有断言/模拟不到的部分）

- **没有真实 WoW 客户端**：12.1.7 的 C API 返回值细节、secret values、secure/protected 帧、
  真实 UI 模板/布局/像素、区域/社区频道、realm-specific 频道可用性均未在实机验证。
- **战斗**：只验证 addon 的 `InCombatLockdown()` 延迟逻辑；没有模拟 C 侧对 `FCF_*` 的硬阻止
  （12.1.7 源码未显示这些聊天 Lua API 被硬阻止）。
- **回滚的已知 best-effort 限制**（测试显式记录、不断言绝对 dock 顺序）：重建的原用户标签由
  `FCF_OpenNewWindow` 追加到仍停靠的保留标签之后，所以 dock 顺序可能从 `[1,2,3,4,5]` 变为
  `[1,2,5,3,4]`；失败尝试用过的 inactive 槽位会保留旧窗口名（如 “Second”），下次
  `FCF_OpenNewWindow` 会覆盖，不影响可见状态；回滚失败时旧用户标签可能无法恢复（已明确报错）。
- **真实 UI 冒烟**仅验证“无头构造 + 动作不报错 + 关键文案/状态”，不验证实际显示效果、滚动/焦点/
  Edit Mode/Settings 集成。
- **locale**：测试在默认 `enUS` 下断言文案；`zhCN` 未逐条断言（`L` 表由 `GetLocale()` 切换）。
- **SavedVariables 序列化**用深拷贝模拟；不验证真实文件格式/跨会话持久化。
- 性能/压力（大量标签切换、并发）未覆盖。
- FCF 临时窗口（id > 10）、完整 `FCF_OnUpdate`、Tab 拖拽布局算法未模拟；`FCF_ResetChatWindows`
  为近似实现（仅 mock 自检不涉及）。
- **v1.1 补充限制**：
  - `ConfirmDraftApply(draft, mode, selectedKey, opts)` 的 `selectedKey` 只接受单个预设数字索引
    （UI 当前单选）；多选仅通过 API `opts.selectedIndices={i,...}` 覆盖（`95` 有 `replace_selected`
    多选与 `add_selected` 多选用例）。
  - 关闭确认只在真实 `UI.lua` 层；FakeUI 没有配置框，`75` 用 `fakeUI=false` 测关闭/Esc；FakeUI
    仅覆盖 `ShowDialog/ShowMessage/OpenConfig/HideConfig` 的流程。
  - 旧 `75` 的 Esc 是 `configFrame:Hide()` 的 `UISpecialFrames` 回退/程序性隐藏路径；v1.1.1 `98`
    用 `PressEscape()` 简化模型验证真实 `UI.lua` 的 `OnKeyDown`/`OnEscapePressed` 路由与
    `UI:UpdateEscapeCapture`，但**不是**真实客户端键位引擎：未验证暴雪内建窗口/输入法/其他键盘
    接管框的优先级、`SetPropagateKeyboardInput` 的确切生效时机、不同输入法下 Esc 是否送达、以及
    所有 12.1.7 版本中受保护 API 的边界。战斗中受保护调用按已安装插件注释/源码保守禁止；真实
    战斗中 Esc 仍走回退，不保证一定关闭。`C_Timer.After(0, ...)` 用 `AdvanceTime(0)` 驱动。
  - 选中页解析基于 mock 的 `FCF_SelectDockFrame`/`SELECTED_CHAT_FRAME`/`CURRENT_CHAT_FRAME_ID` 全局；
    真实客户端选中未 docked floating frame 时的 dock 选中副作用未实机验证。
  - `ConfigsHaveSameContent` 按契约：名称 trim 后**大小写敏感**、内部空格敏感、消息/频道/标签顺序
    敏感；未知组/重复/首尾空白先规范化。`add_*` 同名匹配是 trim+小写、只统计 active 窗口
    （inactive 残留旧名不算，见 `95`）。
  - `Save` 按钮仍是 `SaveConfig`（总升版）；只有四个应用按钮确认时走 `SaveConfigIfChanged`。
  - 读取合并的滚动位置/实际屏幕像素高亮/长名称状态栏换行不做真实视觉断言；只断言 `selected`、编辑区
    `nameBox`/`editorTitle`/消息勾选行、状态文案与按钮状态。
- **v1.2 补充限制**：
  - 登录聊天提示只按 `PLAYER_ENTERING_WORLD` 事件 + `loginHintPrinted` 会话标志断言；未模拟聊天框被玩家改写/隐藏、其他插件拦截聊天消息、语言切换或真实字体宽度。
  - 自动差异比较基于无头布局/频道 API；真实客户端中未加入/禁用的频道、社区频道、临时窗口、隐藏停靠页（v1.1.1 已按真实源码与 chat-cache 建模）仍需按清单实测。比较是登录就绪后的时间点快照，不持续监听聊天标签即时变化。
  - “一键应用”在真实客户端会走既有 `replace_all` 引擎/回滚路径；本版只新增登录入口与选择状态，应用本身仍依赖 v1.0–v1.1.1 的测试覆盖及实机验收。
  - 选择“不应用”是永久记录（无 UI 重新开启）；仅 `/ctp` 手动编辑/保存/应用可用。测试没有模拟删除 SavedVariables 或跨版本降级后重新选择。
  - `lastSavedByVersion` 是 v1.2 起新加的迁移标记；旧数据库没有该字段时，对“空 tabs + 当前有用户页”的保护性跳过是保守启发式，之后由重新保存解除。真实旧数据仅在本机读到 rev4 空 tabs，未实机登录点击。
- **v1.3 补充限制**：
  - `GetChannelList`/`SwapChatChannelsByChannelIndex`/`ChangeChatColor` 为 mock 模型：未模拟真实 C 侧事件（`UPDATE_CHAT_COLOR`）异步时序、接口返回失败或受保护状态；`SwapChatChannelsByChannelIndex` 在 mock 中交换槽位名称并保留槽位 `id`，真实客户端需实机核对。
  - `channelOrder` 仅在当前 `GetChannelList` 可见频道上重排；跨角色/跨阵营的频道可见性、城市/区域频道推导、禁用频道拖拽在 mock 中只做了存在/禁用标记的近似。
  - 未模拟 `ChatAdditionalColors` 之外未来新增的附加颜色；未测试 `ChatTypeInfo` 之外的 `colorNameByClass` 等开关（不属于本次保存范围）。
  - SavedVariables 用深拷贝模拟：颜色按 4 位小数规范化后的跨会话持久化、`chat-cache.txt` 实际写入顺序未在真实客户端验证。
- **v1.4 补充限制**：
  - “聊天频道”列内联拖拽的视觉/命中区域未在真实客户端验证：鼠标按住行/空白/握柄拖动时浮动行是否紧跟指针、`OnUpdate` 实际帧回调、`InputUtil.GetCursorPosition(UIParent)` 的光标 Y 位移与行高单位是否一致、半行阈值的手感、长频道名裁切、色块边框、`ColorPickerFrame` 实际打开/确认/取消均只按 mock 断言；测试直接调用 `OnChannelDragUpdate` 并覆写光标函数，未真正模拟鼠标移动与引擎 OnUpdate。实机历史：初版只有松手排序；第二版浮动预览+绝对行中心坐标仍不符合预期；本版改为相对光标位移+未改顺序恢复脏状态。
  - 测试用 `rawget(widget, "__points")` 读取 mock 的单点锚定；只断言 x/y 数值关系，不等同于真实屏幕像素或窗口缩放下的布局验收。
  - 频道列把 `channelOrder` 的已保存频道与当前实机频道取并集；跨角色时未保存但当前加入的频道会附加在末尾。这个顺序选择在 mock 中覆盖，真实跨角色/社区频道场景未实测。


### 测试期间发现并已修复的产品问题

- **重名未校验**（v1.0 已修复）：早期 `ValidateDraft` 允许 `{"Trade","Trade"}`（以及 trim/大小写重复）
  保存成功。已报告 lead；现 `ERR_NAME_DUPLICATE_FMT`（大小写不敏感，trim 后），`SaveConfig`
  拒绝且不改 DB；三条失败用例保留为回归测试（`40_addon_core_spec.lua`、`60_*`）。
- **v1.1 期间测试暴露并修复**：
  - `ConfirmDraftApply` 首次保存时 `ns.db` 尚未初始化（`login=false`/无 `ADDON_LOADED` 的直调路径），
    现入口 `ns.EnsureDB()`；`95` 的 “first-ever save via confirm assigns revision 1” 覆盖。
  - `ChatTabPresetsDialogFrame` 的 `UISpecialFrames` 登记时机提前到创建配置框时（`UI:CreateConfigFrame`
    同时登记 ConfigFrame 与 DialogFrame）；`75` 在首个确认框断言。
  - 旧 `70` 的 OnExtract 断言更新为 v1.1 合并语义；`BTN_READ_SELECTED` 中文文案改为
    “读取当前选中标签页”（断言使用 `L` 常量，不受影响）。
- **v1.1.1 实机反馈修复**：
  - 真实 `chat-cache.txt` 的非当前停靠页为 `SHOWN 0`，12.1.7 `FCF_IsChatWindowIndexActive` 对这些页
    返回数字 `1`；旧 Core 的 `active == true` 把它们全部过滤，导致“读取全部”只导入当前显示页。
    旧 mock 返回布尔 `true` 掩盖了此差异。已修正 mock 精确返回值、Core 真值判断及回退，并补实机
    形态的端到端读取测试。
  - 读取成功后停留在 General/无关预设造成“只读了一个”的观感；已增加目标选择与命名状态，并同步
    更新旧断言（`70`/`75` 在读取后明确选中 General 时先 `OnSelect("general")`）。
  - Esc 从旧 `OnHide` 回补方案改为显式键盘路由，并补焦点输入框、确认框取消、错误对话框、应用结果、
    战斗回退和释放捕获测试。
- 其他 lead 按测试/审阅反馈落地的加固（均已有用例）：就绪门槛/重试/超时；空布局/空预设拒绝；
  保护 builtin/Voice 槽位与 `CountBuiltinExtraSlots` 容量；`CloseChatWindow` 处理 minimized 幽灵；
  dock 顺序排序提取；`GetWindowChannels` 优先 `channelList`；新标签字体重置；`GetChannelName`
  预/后置校验；`pendingApply` 在 `UI:OnSave` 时清除；选择全局恢复。

---

## 6. 重新生成 live 聊天类型表（可选）

`tests/generated/live_chat_types.lua` 已提交，测试**不需要** live 源码或网络。需要刷新时：

```powershell
python tools/gen_chat_types.py
# 或指定源码目录
python tools/gen_chat_types.py --source D:/DSH_workspaces/魔兽世界/addon-research/wow-ui-source
```

脚本用同一个 `lupa.lua51` 执行 live 的
`Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua` 与
`Mainline/ChatTypeInfoConstantsOverride.lua`（build 12.1.7.71586），把 `ChatTypeGroup` /
`ChatTypeInfo` 确定性序列化（组/字段按名称排序、事件保持 live 数组顺序）。

---

## 7. 故障排查

- `could not import lupa.lua51`：确认 `tools/pylibs/lupa/lua51.cp314-win_amd64.pyd` 存在，且
  Python 是 CPython 3.14 win_amd64（`python --version`）。
- 某个用例报 `attempt to call a nil value (global '...')`：mock 缺少该 WoW API；通常是插件新用了
  未模拟的 API——在 `wow_mock.lua` 里补上（或先确认是否应改走 `ns.UI`/无头分支）。
- 报 `... wowerror`/`C_Timer` 之类：先看 `tools/verify_lua_env.py`，再跑 `--area mock` 排除 mock 回归。
- `tests/README.md` 的计数随用例增加可能过期：以 `python tests/run_tests.py` 末尾 `TOTAL` 为准。
