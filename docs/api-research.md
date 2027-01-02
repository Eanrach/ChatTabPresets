# ChatTabPresets — WoW 12.1.7 聊天标签 API 核查报告

- **核查对象**：`D:\DSH_workspaces\魔兽世界\addon-research\wow-ui-source`，commit `1b7e710`，`12.1.7 (71586)`，`2026-12-18`，`Interface 120107`（live 分支）。
- **方法**：只读源码（`read`/`grep`/PowerShell 读取）。没有联网查旧教程，没有实机运行。
- **路径约定**：下文所有源码路径均**相对于上述源码根目录**。
- **检出范围限制（重要）**：这个克隆只有 `Interface/AddOns`，**没有** FrameXML 基础模板定义、C API 实现、API 文档、`chat-cache` 文件格式。因此：
  - Lua 层行为（函数做什么、调用了哪个 C API、事件如何处理）可证；
  - C API 的**返回值细节、落盘时机、战斗中是否被硬阻止、基础 UI 模板是否存在**不能从本检出 100% 证明，文中会单独标注「需实机确认」。

---

## 0. 结论先行：对现有 7 条算法的审查意见

| # | 现有算法 | 结论 | 必须改 / 必须补的点 |
|---|---|---|---|
| 1 | 只处理 `> GetNumReservedChatWindows()` 且 `<= MaxChatWindows` 的 ChatFrameN，永不碰 ChatFrame1/2 | **方向正确，需加固** | 不要写死「保留 2 个」。12.1.7 mainline 的 `VOICE_WINDOW_ID = 3`，ChatFrame3 被 `IsBuiltinChatWindow` 无条件视为内置。应运行时读 `C_ChatInfo.GetNumReservedChatWindows()`，并额外跳过 `IsBuiltinChatWindow(frame)` 与 `frame.isTemporary`。API 不存在时兜底：reserved 取 3、max 取 10。 |
| 2 | 删除用户标签用 `FCF_Close(frame)`，不用 `FCF_PopInWindow` | **正确，必须坚持** | `FCF_PopInWindow` 会把消息组/频道合并进综合页。补：`FCF_Close` 后**显式** `SetChatWindowShown(frame:GetID(), false)`；关闭前若 `frame.minimized` 先 `FCF_MaximizeFrame(frame)`；不要用 `FCF_GetCurrentChatFrame()` 来选要关闭的 frame，先快照索引/引用再循环。 |
| 3 | 先清空 DEFAULT_CHAT_FRAME 的消息组/频道，再逐个 `AddMessageGroup` / `AddChannel`（channel 用 `frame.channelList` 名称） | **正确，但数据丢失风险最高** | 必须先做**非空/结构校验、容量预检、全量备份、异常回滚**；否则提取为空或中途报错会清空综合页。只 `AddChannel` 当前**已加入**的频道，不要自动 `/join`；用返回值判定成功。组名先用 `ChatTypeGroup` 校验。 |
| 4 | `FCF_OpenNewWindow(name, true)` → `FCF_SetWindowName` → `AddMessageGroup` / `AddChannel` → `FCF_SelectDockFrame(DEFAULT_CHAT_FRAME)` | **基本正确，需补边界** | `FCF_OpenNewWindow` 已调用 `FCF_SetWindowName(name)` 并持久化，重复调用可以但非必需；**绝不要传第三个参数 `true`**（不保存名字）。检查返回 `nil`（满 10 个窗口时会发生）。容量必须在删除前预检。结束时除 `FCF_SelectDockFrame` 外，还要显式恢复 `SELECTED_CHAT_FRAME` 和 `CURRENT_CHAT_FRAME_ID`（`FCF_SelectDockFrame` 不设置它们）。 |
| 5 | 保留索引窗口 + 名称含 记录/History/Log/歷史/記錄 的用户标签；提取时也跳过 | **索引保护正确；关键词只能算启发式** | 真正的安全边界只有「索引 + `IsBuiltinChatWindow`」。关键词 `log` 是子串匹配，会命中 `dialog`、`catalog`、`login` 等；中文「记录」也会命中普通名字。关键词表必须提取/应用**共用同一谓词**；提取和应用的判定要一致。保留的 tab 不被删改，但会占容量并影响最终 tab 顺序（新建 tab 总是追加在末尾）。 |
| 6 | 请求应用时 `InCombatLockdown()` 则延迟到 `PLAYER_REGEN_ENABLED` | **建议保留，并强烈建议实现** | 12.1.7 源码中**没有**证据表明这些 Lua API 在战斗中被硬阻止（聊天代码里没有 `InCombatLockdown` 检查、ChatFrame 模板未标 protected）；secret values 也不直接涉及标签配置。但也没有任何证据保证战斗中可以安全做整套 dock/tab 重建。延迟成本极低，可以避免 half-applied 状态。 |
| 7 | `PLAYER_ENTERING_WORLD` 后约 2s 弹提示；`GetChatWindowMessages(1)` 为空或 `FCF_GetNumActiveChatFrames()==0` 时等待 | **必须改** | 2s 只能当 UX 延迟。`GetChatWindowMessages(1)` 为空**可能是合法配置**（所有消息组都能被用户取消勾选）；`FCF_GetNumActiveChatFrames()==0` **在 ChatFrameBase 加载后永远不成立**（ChatFrame1 始终 docked/active），而函数未加载时直接调用会报错。改成事件状态机（`PLAYER_ENTERING_WORLD` + `SETTINGS_LOADED` + 观察 `UPDATE_CHAT_WINDOWS` + 超时兜底），并且**禁止自动应用空预设**。 |

---

## 0.1 v1.1.1 补充核查：`FCF_IsChatWindowIndexActive` 返回数字 `1`

v1.1.0 实机反馈“读取全部标签页仍只读取当前选中页”后，只读核对了本机真实客户端缓存
`_retail_\WTF\Account\<账号>\燃烧之刃\枫荷\chat-cache.txt`（2026-12-20 10:18 写入）。其中
`WINDOW 1`（综合）`SHOWN 1`，自建 `WINDOW 4/5/6`（战利品/剧情/团队）虽然不是当前显示页，
但 `DOCKED 3/4/5`、`SHOWN 0`。同时 `ChatTabPresets.lua` 中当时保存的配置 `tabs = {}`。

源码对应关系：

- `Mainline/FloatingChatFrame.lua:2245-2273` `FCFDock_AddChatFrame` 设置
  **`chatFrame.isDocked = 1`**（数字 1，不是布尔 true）。
- `Mainline/FloatingChatFrame.lua:118-124` `FloatingChatFrameMixin:OnHide`：非当前显示、非最小化
  的停靠帧被 `FCFDock_UpdateTabs`（`:2374-2380`）隐藏时调用 `SetChatWindowShown(id, false)`，
  所以 `FCF_GetChatWindowInfo` 的 `shown` 为 false。
- `Shared/FloatingChatFrame.lua:5-13`：
  ```lua
  function FCF_IsChatWindowIndexActive(chatWindowIndex)
      local shown = select(7, FCF_GetChatWindowInfo(chatWindowIndex));
      if shown then return true; end
      local chatFrame = FCF_GetChatFrameByID(chatWindowIndex);
      return (chatFrame and chatFrame.isDocked);
  end
  ```
  因而：当前显示的页返回布尔 `true`；**其余停靠页返回数字 `1`**。
- `addon/ChatTabPresets/Core.lua` v1.1.0 的 `IsWindowActive` 使用
  `return active == true`。Lua 中 `1 == true` 为假，于是只保留当前显示页，非当前停靠页都被当作
  未激活；同一函数也被 `GetCurrentUserTabs`（全部读取/引导提取/选中读取）和容量计算使用。
  v1.1.1 改为按 Lua 真值判断，并在 `FCF_IsChatWindowIndexActive` 不可用/报错时先检查
  `frame.isDocked`，再看 `FCF_GetChatWindowInfo` 的 shown。

验证：`tests/cases/98_addon_v111_fixes_spec.lua` 用上述真实布局（`SHOWN 0`、docked 自建页）和
mock 返回的数字 `1` 建立回归；修正 mock 后旧测试中所有 `assertFalse(FCF_IsChatWindowIndexActive(...))`
与 `assertTrue(...docked)` 的严格布尔断言按真实契约调整。未启动游戏，因此未做修复后的实机点击验收。

---

## 0.2 v1.2 登录比对使用的读取/可用性接口

- 当前布局仍由 `ExtractCurrentLayout()` 读取：原综合页用 `CaptureFrameSpec(1)`，自建页按
  `GetCurrentUserTabs()`（`FCF_IsChatWindowIndexActive` 真值分类，含非当前显示的停靠页）与
  `CaptureFrameSpec(id)` 读取。受保护/内置页不参与比较（应用模式也不会改它们）。
- 保存的预设先经 `ValidateDraft()` 规范化，再与当前布局一起经
  `ProjectConfigToAvailableChannels()` 投影：对每个频道用 `GetChannelListEntries()`
  （`GetChannelList` 的 `id, name, disabled` 三元组）识别已加入/禁用，并用 `GetChannelName(name)`
  再核对本地频道 ID；未加入或禁用频道从两侧移除。依据是 `Apply.lua` 的 `SetFrameSpec`：
  `GetChannelName<=0` 或 `AddChannel` 失败的频道本来就不会启用（并列入 unavailable），
  所以不能把“应用后不可用频道仍缺”当作每登录必来的真正差异。频道稍后变成可用但仍未启用时，
  两侧投影都会保留它，从而正确判为不一致。
- 比较用 `ConfigsHaveSameContent()`（名称/顺序/消息组/频道顺序均需一致），只忽略内部
  `revision`/`updatedAt`/`savedByVersion` 等元数据。真实客户端中若用户手动改了标签顺序/名称/
  消息/频道，下次登录应判定不一致；社区频道/本地化频道名仍应在实机验收里确认。
- v1.2 的选择状态写在账号 SavedVariables 的 `characters[UnitGUID].autoApplyChoice`
  (`"apply"` / `"do_not_apply"`)、`autoApplyChoiceAt` 与粘性的 `autoApplyDeclined` 上；
  旧版 `prompted` 不再参与是否提示。`lastSavedByVersion` 为 v1.2 保存的迁移安全标记。

---

## 1. 12.1.7 里「聊天窗口配置」到底存在哪、怎么读

### 1.1 每个 ChatFrame 的 Lua 状态

`ChatFrameMixin:OnLoad`（`Interface/AddOns/Blizzard_ChatFrameBase/Mainline/ChatFrameOverrides.lua:30-32`）初始化：

```lua
self.channelList = {};
self.zoneChannelList = {};
self.messageTypeList = {};
```

`UPDATE_CHAT_WINDOWS` 到来时（`ChatFrameOverrides.lua:118-130`）会**整体重置**并从 DB 重读：

```lua
self:UnregisterAllMessageGroups();
self:RegisterForMessages(GetChatWindowMessages(self:GetID()));
self:RegisterForChannels(GetChatWindowChannels(self:GetID()));
```

所以可靠的数据源是：

- `frame.messageTypeList`：消息组名称数组（如 `"SAY"`, `"PARTY"`, `"CHANNEL"`…）。
- `frame.channelList`：**基础频道名**数组（如 `"General"`, `"Trade"`, 自定义频道名）。
- `frame.zoneChannelList`：与 `channelList` 同下标的**当前 zone 的频道数字 ID**（不是名字，不要持久化）。
- `frame.name`：tab 名称（`FloatingChatFrame.lua:1041` 设置）。
- `FCF_GetChatWindowInfo(id)`（`Mainline/FloatingChatFrame.lua:466-487`）：返回 `name, fontSize, r, g, b, a, isShown, isLocked, isDocked, isUninteractable`。注意它先判断 `id > MaxChatWindows`（临时窗口，466-477），我们只处理 `<= MaxChatWindows`，不受临时窗口影响。

`GetChatWindowMessages` / `GetChatWindowChannels` 是 C 全局函数（Lua 中没有定义，只在 `ChatFrameOverrides.lua:129-130` 使用）。`GetChatWindowChannels` 的返回是成对的：`RegisterForChannels` 的写法是 `for i = 1, select("#", ...), 2 do self.channelList[index], self.zoneChannelList[index] = select(i, ...) end`（`Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatFrame.lua:61-67`）。因此每对是 `(基础频道名, zoneChannelID)`，**第一项才是可持久化名称**。

### 1.2 旧全局函数确实已移除

在整个 `Interface/AddOns` 中搜索 `ChatFrame_AddChannel` / `ChatFrame_AddMessageGroup` / `ChatFrame_RemoveMessageGroup` / `ChatFrame_RemoveChannel`，**没有任何定义或调用**，只在一条注释里出现旧名（`ChatFrameOverrides.lua:56-57`）。

12.1.7 官方 UI 用的是 mixin 方法：

- `ChatConfigFrame.lua:1336-1343`：`ToggleChatMessageGroup` → `chatFrame:AddMessageGroup(group)` / `:RemoveMessageGroup(group)`。
- `ChatConfigFrame.lua:1742-1744`：频道勾选 → `FCF_GetCurrentChatFrame():SetChannelEnabled(channelName, checked)`。
- `ChatFrameUtil.lua:740-770` `ChatFrameUtil.PopOutChat`：`FCF_OpenNewWindow` → `RemoveAllMessageGroups` / `RemoveAllChannels` → `AddMessageGroup` / `AddChannel`。**这是与我们的算法最接近的官方范例**。

### 1.3 合法消息组

`ChatTypeGroup` 定义在 `Shared/ChatTypeInfoConstants.lua:95-301`，mainline 额外补了 `SYSTEM`、`GUILD_ACHIEVEMENT`、`PING`（`Mainline/ChatTypeInfoConstantsOverride.lua:4-21`）。当前合法组包括但不限于：`SYSTEM, SAY, EMOTE, YELL, WHISPER, PARTY, PARTY_LEADER, RAID, RAID_LEADER, RAID_WARNING, INSTANCE_CHAT, INSTANCE_CHAT_LEADER, GUILD, OFFICER, GUILD_DISCORD, MONSTER_*, ERRORS, AFK, DND, IGNORED, BG_HORDE, BG_ALLIANCE, BG_NEUTRAL, COMBAT_XP_GAIN, COMBAT_HONOR_GAIN, COMBAT_FACTION_CHANGE, SKILL, LOOT, MONEY, CURRENCY, OPENING, TRADESKILLS, PET_INFO, COMBAT_MISC_INFO, ACHIEVEMENT, GUILD_ACHIEVEMENT, CHANNEL, COMMUNITIES_CHANNEL, TARGETICONS, BN_WHISPER, BN_INLINE_TOAST_ALERT, PET_BATTLE_COMBAT_LOG, PET_BATTLE_INFO, VOICE_TEXT, COLLECTED_APPEARANCE, PING`。

两个要点：

- `AddMessageGroup` 对未知组**静默跳过**（`Shared/ChatFrame.lua:69-77`，`if info then ... end`），不会报错也不会持久化。预设加载时应先校验，避免「看起来保存了，实际没生效」。
- `"CHANNEL"` 组管的是 `CHANNEL_JOIN/LEAVE/NOTICE/NOTICE_USER/LIST`（`ChatTypeInfoConstants.lua:258-264`），**不是**真正的频道聊天内容。频道聊天由 `CHANNEL` 事件 + `channelList` 动态匹配（`ChatFrameOverrides.lua:338-358`），而 `CHAT_MSG_CHANNEL` 是每个 ChatFrame 无条件注册的（`ChatFrameOverrides.lua:12`）。所以「频道列表」和「CHANNEL 消息组」是两个独立维度，都要按用户原样保存/恢复。

**建议的提取结构**（在就绪后）：

```lua
{
  version = 1,
  default = {
    messageGroups = copy(frame.messageTypeList),   -- 去重、过滤 unknown
    channels      = copy(frame.channelList),       -- 只要基础名，去重
  },
  tabs = {
    { name = frame.name, messageGroups = {...}, channels = {...} },
    ...
  },
}
```

优先从 `frame.messageTypeList` / `frame.channelList` 取，因为它们代表「用户当前真正生效的配置」；`GetChatWindowMessages` 原始 DB 可能包含已被过滤的未知项。提取前必须已通过 §7 的就绪检查。

---

## 2. 修改 API：是否可用、持久化、要不要额外保存

### 2.1 结论

- **可用**。mixin 方法都是当前 12.1.7 源码的一部分，且 Blizzard 自己的设置界面和 PopOutChat 就在用。
- **消息组 / 频道不需要 `FCF_SaveDock` 或 `SetChatWindowShown` 才能持久化**。`AddMessageGroup` → `AddChatWindowMessages(id, group)`（`Shared/ChatFrame.lua:69-78`）；`AddChannel` → `AddChatWindowChannel(id, channel)`（`Shared/ChatFrame.lua:149-169`）。这两个 C API 就是 chat 窗口配置的写入口。
- `FCF_SaveDock` **只保存 docking 顺序**：它只是对 `GENERAL_CHAT_DOCK` 当前帧循环 `SetChatWindowDocked(id, index)`（`Mainline/FloatingChatFrame.lua:1777-1781`）。它由 `FCF_DockFrame`（1669）、`FCF_UnDockFrame`（1705）自动调用，**不需要我们手动调**。
- `SetChatWindowShown` 管的是「窗口/槽位是否 active」的 DB 显示标志，**不参与组/频道持久化**；但关闭窗口后需要它来确保槽位释放（见 §4.3）。

### 2.2 写操作逐项对照

| 调用 | 源码位置 | 作用 | 持久化方式 |
|---|---|---|---|
| `frame:AddMessageGroup(group)` | `Shared/ChatFrame.lua:69-78` | 加入 `messageTypeList`、注册事件、调用 C API；返回 nil | `AddChatWindowMessages(frame:GetID(), group)` |
| `frame:RemoveMessageGroup(group)` | `Shared/ChatFrame.lua:105-118` | 从 `messageTypeList` 清空匹配项、注销事件、C API | `RemoveChatWindowMessages` |
| `frame:RemoveAllMessageGroups()` | `Shared/ChatFrame.lua:130-137` | 对列表中每个组调 `RemoveChatWindowMessages`，再清空列表 | 同上 |
| `frame:AddChannel(channelName)` | `Shared/ChatFrame.lua:149-169` | `AddChatWindowChannel(id, name)`；仅在返回值 truthy 时写入 `channelList/zoneChannelList` 并返回 `GetChannelName(name)` | `AddChatWindowChannel` |
| `frame:RemoveChannel(channelName)` | `Shared/ChatFrame.lua:179-190` | 大小写不敏感从两个列表删掉所有匹配项，调 `RemoveChatWindowChannel`，返回 `GetChannelName` | `RemoveChatWindowChannel` |
| `frame:RemoveAllChannels()` | `Shared/ChatFrame.lua:192-198` | 对 `channelList` 每个值调 C API，然后两个列表置空表 | `RemoveChatWindowChannel` |
| `frame:SetChannelEnabled(name, enabled)` | `Shared/ChatFrame.lua:171-177` | 纯分发：`enabled` → `AddChannel`，否则 `RemoveChannel` | 间接 |
| `FCF_SetWindowName(frame, name[, doNotSave])` | `Mainline/FloatingChatFrame.lua:1020-1060` | 设 `frame.name`、tab 文字；`doNotSave` 为真时**不写 DB** | 默认 `SetChatWindowName(id, name)`（1043-1045） |

**关于 chat-cache**：Lua 源码里没有任何 `chat-cache` 字符串或文件读写，落盘完全由 C API 实现。能从源码证明的是「这些 C API 是官方 UI 修改窗口配置的唯一入口，并且官方 UI 依赖它们持久化」；**无法从本检出证明落盘时序**（尤其 `/reload` 前是否需要等待）。验收时必须在实机做：应用 → 立即 `/reload` → 检查名称/组/频道是否保留。不要把内存状态当唯一事实，应用后一帧可重读 `GetChatWindowMessages(1)` / `frame.messageTypeList` 验证。

另外，`UPDATE_CHAT_WINDOWS` 会把 `messageTypeList` / `channelList` 从 DB 整体重置（§1.1）。因此：

- **不要直接改** `frame.messageTypeList` / `frame.channelList`，必须走方法。
- 应用过程中不要监听并重入自己的 `UPDATE_CHAT_WINDOWS` 处理逻辑（加 `isApplying` 守卫）。
- 应用完成后最好等一帧重读验证。

### 2.3 窗口显示/关闭状态（`shown`）的真相

- `FloatingChatFrameTemplate` 的 `<OnShow>`：`SetChatWindowShown(self:GetID(), true)`（`Mainline/FloatingChatFrame.xml:576-579`）。
- `FloatingChatFrameMixin:OnHide`：只有在 `not minimized` 时 `SetChatWindowShown(id, false)`（`Mainline/FloatingChatFrame.lua:118-127`）。**最小化的窗口被 Hide 不会清 shown**。
- `FCF_OpenNewWindow` 显式 `SetChatWindowShown(index, true)`（`FloatingChatFrame.lua:776`）。
- `FCF_Close` **没有**直接调用 `SetChatWindowShown(id, false)`（`1800-1832`）；它靠 `FCF_UnDockFrame` / `HideUIPanel` 触发的隐藏路径来清。对最小化窗口或原本已隐藏但 `shown` 仍为 true 的窗口，这个路径可能不触发。
- `FCF_IsChatWindowIndexActive(i)` 的定义是：`select(7, FCF_GetChatWindowInfo(i))`（DB `shown`）**或** `FCF_GetChatFrameByID(i).isDocked`（`Shared/FloatingChatFrame.lua:5-13`）。它**不看** `frame:IsShown()` / tab 是否可见。

Blizzard 自己在 `VoiceChatTranscriptionFrame.lua:30-31` 就是显式 `SetChatWindowShown(id, false)`，说明这是受支持的正常操作，不是 hack。

**建议**：关闭每个用户 tab 后总是 `SetChatWindowShown(frame:GetID(), false)`（幂等）。这样槽位立即释放，并避免后续 `UPDATE_CHAT_WINDOWS` 把已关窗口“复活”（见 §4.3）。

---

## 3. 频道语义与跨角色稳定性

### 3.1 `AddChannel` 的返回值

`Shared/ChatFrame.lua:149-169`：

```lua
function ChatFrameMixin:AddChannel(channel)
    if ( not AddChatWindowChannel ) then return nil; end
    local channelIndex = nil;
    local zoneChannel = AddChatWindowChannel(self:GetID(), channel);
    if ( zoneChannel ) then
        ... -- 追加到 channelList / zoneChannelList
        local localId = GetChannelName(channel);
        channelIndex = localId;
    end
    return channelIndex;
end
```

可证事实：

- `AddChatWindowChannel` 不存在 → 返回 nil（防御分支）。
- `AddChatWindowChannel` 返回 falsy → **不修改列表**，返回 nil。
- 返回 truthy → 返回 `GetChannelName(channel)` 的本地频道 ID。
- `GetChannelName(name)` 在「当前角色未加入该频道」时返回 **0**（用法见 `ChatFrame.lua:252-260` 和 `ChatConfigFrame.lua:2693-2697` 的 `if GetChannelName(channelName) == 0`）。Lua 里 0 是 truthy，所以**不能写 `if frame:AddChannel(name) then` 就算成功**；应判断 `local id = frame:AddChannel(name); if id and id > 0 then ...`，或者调用前先 `GetChannelName(name) > 0`。

**无法从 Lua 源码证明的部分**：对「未加入/不可用频道」，C API `AddChatWindowChannel` 具体返回 nil、false 还是 0。稳妥做法是双重确认：调用前用 `GetChannelName(name) > 0` 判断已加入；调用后检查返回 ID > 0，失败就记录到「未应用频道」并提示用户。

### 3.2 `channelList` 名称 vs `zoneChannelList` 数字 ID

- `RegisterForChannels`（`ChatFrame.lua:61-67`）从 `GetChatWindowChannels` 成对读取：`channelList` 存名字，`zoneChannelList` 存第二个值。
- 频道消息匹配时：`(arg7 > 0 and self.zoneChannelList[index] == arg7) or (strupper(value) == strupper(arg9))`（`ChatFrameOverrides.lua:347-358`）。`arg7` 是本地频道 ID（数字），`arg9` 是频道名。因此 `zoneChannelList` 是**当前 zone 的数字 ID**；`GetChannelName` 风格的 ID 随 zone / 角色重新登录会变。
- `ChatFrameUtilOverrides.lua:153-159` 把 `zoneChannelList` 的值直接传给 `C_ChatInfo.GetChannelRulesetForChannelID(channelID)`，也证明它是数字 ID。
- `ChatFrameUtil.lua:917` 的注释说明显示名可能带 zone 后缀（如 `"General - Ironforge"` → gsub 回 `"General"`）。但**保存进 `channelList` 的是基础名**；`ChatConfigFrame.lua:1736-1743` 也是用 `GetChannelList()` 返回的基础名和 `channelList` 做比较，再交给 `SetChannelEnabled`。

**所以：预设只保存 `frame.channelList` 的名称；绝不要保存 `zoneChannelList` 的数字 ID，也不要用带 ` - <城市>` 后缀的显示名。**

### 3.3 跨角色/跨阵营稳定性

- 基础频道名是**本地化字符串**（客户端语言变化则名字变化）。`"General"` / `"Trade"` 等中文客户端会是「综合」「交易」等；预设跨语言不可移植。
- 频道是否可用取决于：当前 zone（`Trade` 只在主城等）、阵营、区域服务是否可用（`C_ChatInfo.IsRegionalServiceAvailable()`，`ChatConfigFrame.lua:1715-1722` 还检查 `C_ChatInfo.IsChannelRegional(channelID)`）；某些频道在副本里不存在。
- 自定义频道只有在**该角色已加入**时才存在；跨角色不一定加入。
- 官方 UI 的「可用频道」列表只对 `GetChannelName(channelName) == 0` 的频道显示「加入」按钮（`ChatConfigFrame.lua:2689-2712`），说明「启用」只对已加入频道有意义。

**建议**：应用时只处理当前角色已加入的频道（`GetChannelName(name) > 0`）；不要把未加入频道默默丢掉，汇总到结果里提示「未加入/不可用，已跳过」。**不要自动 `SlashCmdList["JOIN"]` / `JoinPermanentChannel`**：可能弹密码、跨区失败、改变账号频道状态，超出「标签预设」的副作用边界。

### 3.4 `SetChannelEnabled` 语义

`Shared/ChatFrame.lua:171-177`：`enabled == true` → `AddChannel`；否则 `RemoveChannel`。它只是**这个窗口是否接收该频道**的开关，不加入/退出频道本身，也不影响其他窗口。频道的加入/退出走 `JoinPermanentChannel` / `LeaveChannel`（见 `SlashCommands.lua:920-952`）。

### 3.5 `"CHANNEL"` 组

见 §1.3。恢复时要把 `frame.messageTypeList` 原样保存（包括是否含 `"CHANNEL"`），不要自己推断。

---

## 4. 窗口生命周期：`FCF_OpenNewWindow` / `FCF_Close` / `FCF_PopInWindow`

### 4.1 `FCF_OpenNewWindow(name, noDefaultChannels)` 逐步行为

`Mainline/FloatingChatFrame.lua:733-783`：

1. `FCF_GetNextOpenChatWindowIndex()`；`nil` 直接 `return`（无返回值 → 调用方拿到 nil，**必须检查**）。
2. 取 `ChatFrame<index>`、`ChatFrame<index>Tab`；`name` 为空则 `format(CHAT_NAME_TEMPLATE, index)`。
3. `FCF_SetWindowName(chatFrame, name)`：**写 DB（`SetChatWindowName`）**。
4. 颜色/透明度重置默认，`SetChatWindowLocked(index, false)`。
5. `chatFrame:Clear()` 清历史消息。
6. `RemoveAllMessageGroups()`、`RemoveAllChannels()`、`ReceiveAllPrivateMessages()`。
7. `noDefaultChannels` 为假时加 8 个默认组；**传 `true` 就跳过**（我们传 `true`，再自己加）。
8. `editBox:ClearHistory()`。
9. `FCF_CheckShowChatFrame(chatFrame)`、tab；`SetChatWindowShown(index, true)`。
10. `FCF_DockFrame(chatFrame, #DOCKED + 1, true)`：追加到末尾并选中；内部 `FCF_SaveDock()` + `FCF_DockUpdate()`。
11. `FCF_FadeInChatFrame`、`ChatFrameUtil.SetLastActiveWindow`。
12. 返回 `chatFrame, chatFrameIndex`。

**不会做 / 会丢失的配置**（重要，见 §9）：

- 不重置 `chatFrame.minimized`（若槽位之前是最小化状态被关闭，状态会残留）。
- 不重置字体大小（`FCF_SetChatWindowFontSize` 才写 `SetChatWindowSize`，1120-1139）；复用槽位可能继承旧字体。
- 不保存/恢复历史消息（`Clear()` 直接清掉）。
- 不恢复颜色/透明度/锁定（重置为默认）；不恢复窗口位置/尺寸/是否浮动（强制 dock）；`FCF_CopyChatSettings`（489-500）能复制颜色、透明度、非 docked 时的锁定、uninteractable、字体大小，但**不复制名称/位置/docked/shown**，且要在 OpenNewWindow 后调用。
- 不设置 `CURRENT_CHAT_FRAME_ID` / `SELECTED_CHAT_FRAME`（只通过 dock 选中）。

### 4.2 `FCF_Close` 逐步行为与残留

`Mainline/FloatingChatFrame.lua:1800-1832`：

1. 若 `fallback` 给了，则**关闭的是 fallback**（非我们要的语义，不要传第二个参数）。
2. `FCF_UnDockFrame(frame)`（1697-1710）：若 frame 不是 DEFAULT 且已 docked，则 `SetChatWindowDocked(id, nil)` → `FCFDock_RemoveChatFrame` → `FCF_SaveDock()`。
3. `HideUIPanel(frame)`。
4. 隐藏 tab：`_G[frame:GetName().."Tab"]:Hide()`。
5. `FCF_FlagMinimizedPositionReset(frame)`；隐藏 `minFrame`（如果显示）。
6. 临时窗口：注销 dedicated frame。
7. `RemoveAllMessageGroups()`、`RemoveAllChannels()`、`ReceiveAllPrivateMessages()`。

`FCFDock_RemoveChatFrame`（2298-2332）会：

- 从 `DOCKED_CHAT_FRAMES` 删除；`frame.isDocked = nil; frame.dock = nil`。
- 如果删掉的是当前 dock 选中窗口：`FCFDock_SelectWindow(dock, dock.DOCKED_CHAT_FRAMES[1])`（2316-2320）——**dock 的 selected 不会停在已关闭 frame 上**。
- `FCFDock_UpdateTabs(dock)`（2328）。

**残留风险：**

- **正常路径**：没有残留 tab；tab 被 Hide、从 dock 列表移除。tab 旧文字/`frame.name` 不清，但 `FCF_OpenNewWindow` 会重设名字。
- **`shown` 标志残留**：`FCF_Close` 没有直接 `SetChatWindowShown(false)`。
  - 正常可见窗口：`HideUIPanel` → OnHide → shown=false。
  - **最小化窗口**：`OnHide` 因 `minimized` 跳过设 false（118-124）；`FCF_Close` 隐藏的是 `minFrame`，frame 早已 Hide。结果 `shown` 仍为 true。下一次 `UPDATE_CHAT_WINDOWS` 时 `FloatingChatFrame_Update` 看到 `shown` → `FCF_CheckShowChatFrame` 把 frame 和 tab 又 Show 出来（528-537），**留下一个不在 dock 里的幽灵 tab**；同时 `FCF_GetNextOpenChatWindowIndex` 因为这个槽位 `shown==true` 而跳过它（Shared/FloatingChatFrame.lua:5-13, 26-34）。
  - 还有 `minimized=true` 残留：`FCF_OpenNewWindow` 不重置它；新窗口被复用时 `minimized` 仍为 true，会导致后续隐藏不清 shown、选中逻辑异常。
- **修复**：关闭前 `if frame.minimized and frame.minFrame then FCF_MaximizeFrame(frame) end`；关闭后无条件 `SetChatWindowShown(frame:GetID(), false)`。
- **旧名字**：`FCF_Close` 不清 `frame.name` / tab 文本。但只要我们随后用 `FCF_OpenNewWindow(name, true)`，它会在 746 行写新名字并更新 tab 文本（1043-1048）。**不要手写 tab:SetText 或绕开 `FCF_OpenNewWindow`**，否则旧名字会留。名字可能被复用同一索引，因此不要维护「索引 → 名字」的长期映射；用返回的 frame / 重新读取 `frame.name`。
- **旧索引**：`FCF_GetNextOpenChatWindowIndex` 返回**最小** inactive 索引（reserved+1 起），所以关闭后**本来就会复用旧索引**——这是设计行为，不是 bug。关键是 `shown` 和 `isDocked` 都清掉。

### 4.3 关闭后的额外调用：都不需要

- `FCF_SetTabPosition`：只用于非 docked tab 相对 frame 的初始定位（1771-1775）。docked tab 由 `FCFDock_UpdateTabs` 统一定位（2328、2382-2410）。
- `FCF_DockUpdate`：`FCFDock_RemoveChatFrame` 与 `FCFDock_AddChatFrame` 内部都调了 `FCFDock_UpdateTabs`；`FCF_DockFrame`/`FCF_SelectDockFrame` 也会调用。
- `FCF_SaveDock`：`FCF_UnDockFrame`（关闭时）与 `FCF_DockFrame`（新建时）内部自动调用。

**手动调也不会修复**「最小化残留 shown」问题；必须显式 `SetChatWindowShown(false)`。如果为了保险想调 `FCF_DockUpdate()`，代价很小，但不是必须。

### 4.4 连续关闭多个 tab 与 selected window

- dock 内部 `dock.selected` 是安全的：关闭当前选中时切到 `DOCKED_CHAT_FRAMES[1]`（2316-2320），并立即 `FCFDock_UpdateTabs`。关闭非选中时不变。
- **但全局变量可能悬空**：
  - `SELECTED_DOCK_FRAME`：只在 `FCF_SelectDockFrame`（1713）和加载时（372）写入；`FCFDock_RemoveChatFrame` / `FCFDock_SelectWindow` 都不更新它。关闭选中 tab 后它会指向已关闭 frame。
  - `SELECTED_CHAT_FRAME`：只在 `FCF_Tab_OnClick`（1760）、`FocusGamepad`（179）、加载时（371、1900）写入；关闭流程不更新。
  - `CURRENT_CHAT_FRAME_ID`：只在右键 tab（1736）、gamepad 菜单（254）、ChatConfigFrame（2449）和加载时写；关闭流程不更新。`FCF_GetCurrentChatFrame()` 就是按它取 frame（1103-1107）。
- **修复**：应用结束后：
  ```lua
  FCF_SelectDockFrame(DEFAULT_CHAT_FRAME);
  SELECTED_CHAT_FRAME = DEFAULT_CHAT_FRAME;
  CURRENT_CHAT_FRAME_ID = DEFAULT_CHAT_FRAME:GetID();
  ```
  `FCF_SelectDockFrame` 会设置 `SELECTED_DOCK_FRAME`，修 tab 闪烁状态，并 `FCFDock_SelectWindow` / `FCF_DockUpdate`。
- 循环时先快照要关闭的 frame（按 `reserved+1..max` 收集 `frame`），不要边遍历边依赖 `FCFDock_GetChatFrames` 的实时下标；也不要用 `FCF_GetCurrentChatFrame()` 作为「当前要删的 tab」。

### 4.5 容量、保留索引与语音/TTS 窗口

- `C_ChatInfo.GetNumReservedChatWindows()` 是 C API。Lua 中只有两处使用：`Shared/FloatingChatFrame.lua:2`、`:27`。**具体数值不在检出中**，必须运行时查询，不能写死 2。
- 但 12.1.7 mainline 的独立证据：
  - `Blizzard_ChatFrame/Shared/VoiceChatTranscriptionFrame.lua:205-208`：`local VoiceTranscriptionFrame = ChatFrame3; VOICE_WINDOW_ID = VoiceTranscriptionFrame:GetID();` → `VOICE_WINDOW_ID = 3`。
  - `ChatConfigFrame.lua:2424-2433` 的 tab 生成逻辑会把 `VOICE_WINDOW_ID` 当成保留的 TTS tab 跳过；注释明确「assumes TTS tab is the last of the reserved tabs」（2426）。
  - `FloatingChatFrame.lua:1947-1949`：`IsBuiltinChatWindow(frame)` 无条件把 `ChatFrame3` 当内置语音窗口，`ChatFrame2` 在 `Blizzard_CombatLog` 已加载时也是内置；`ChatFrame1` 是 DEFAULT。
  - `FCF_ResetChatWindows`（1905-1908）只在 `(speechToText and IsTranscribing()) or IsSpeakForMeActive()` 时重置 ChatFrame3 为 VOICE，但 `IsBuiltinChatWindow` 不依赖这个条件。
- **结论**：mainline 12.1.7 至少有 3 个保留位（1 综合、2 战斗记录、3 语音/TTS），用户 tab 从 `reserved+1` 开始（通常 4..10，共 7 个）。`FCF_GetNextOpenChatWindowIndex` 从 `reserved+1` 扫到 `Constants.ChatFrameConstants.MaxChatWindows`；若超过容量返回 nil，`FCF_OpenNewWindow` 直接 return。**所以 `for i = 3, 10` 这种写死起点是错的**；必须 `reserved+1`，并额外跳过 `IsBuiltinChatWindow(frame)`。
- 建议兜底：`local reserved = (C_ChatInfo and C_ChatInfo.GetNumReservedChatWindows and C_ChatInfo.GetNumReservedChatWindows()) or 3`；`local max = (Constants and Constants.ChatFrameConstants and Constants.ChatFrameConstants.MaxChatWindows) or 10`。注意 `Constants` 是引擎表，源码里 `Constants.ChatFrameConstants.MaxChatWindows` 的使用见 `Shared/FloatingChatFrame.lua:16,27`、`Mainline/FloatingChatFrame.lua:467`。
- **容量预检**：`#preserved + #newTabs <= max - reserved`。保留的 tab 仍然 active，占槽位。不要删完再发现放不下。
- `FCF_GetNumActiveChatFrames()` 统计的是 **1..max 所有 active 窗口**，包含保留窗口（`FCF_IterateActiveChatWindows`，`Shared/FloatingChatFrame.lua:15-24`；`Mainline/FloatingChatFrame.lua:723-731`），不是「用户 tab 数」。计算用户 tab 数要自己用 `reserved+1..max` 过滤。
- **语音/TTS**：永远不要 `FCF_Close`/`FCF_OpenNewWindow` 到 ChatFrame3，也不要在 `FCF_GetNextOpenChatWindowIndex` 之外假设槽位。不要动 `VOICE_WINDOW_ID` 对应的配置。TTS 激活与否不改变它作为保留位的事实。

---

## 5. 「记录标签」保留策略审查

### 5.1 正确的部分

- **保留索引窗口（ChatFrame1/2/3）** 必须靠索引和 `IsBuiltinChatWindow`，不能靠名字（名字本地化、可重命名）。`IsBuiltinChatWindow` 在 `Mainline/FloatingChatFrame.lua:1947-1949`，`FCF_IsChatWindowIndexReserved` 在 `Shared/FloatingChatFrame.lua:1-3`。
- 对用户自建 tab 做「名称像记录/历史 → 保留」是产品层策略，可用于保留用户自建的历史标签；但它**不能替代**索引保护。

### 5.2 关键词匹配的风险（必须明确）

- `"log"` 做子串匹配会误伤：`dialog`（含 log）、`catalog`、`login`、`Loot Log` 之外的各种名字。`"history"` 会命中 `Loot History` 等。中文「记录」会命中「伤害记录」「聊天记录」「记录用」等。
- 反向漏判：`History` / `Log` 的不同大小写/翻译、全角/半角、带颜色或图标转义（如 `|cff...`、`|T...|t`）的名字，可能匹配不到。
- 若提取时跳过、应用时只删「不保留」的 tab，两边必须用**同一个谓词**，否则会出现：
  - 预设里带了关键词名字的 tab，但应用时因当前没有同名保留 tab 而被跳过（或反之），导致配置无法迁移；
  - 当前存在的记录类 tab 被删，而预设里的同名 tab 又被过滤 → 直接丢失。
- 建议统一函数（示例，仅示意）：

  ```lua
  local PRESERVE_KEYWORDS = { "记录", "記錄", "历史", "歷史", "history", "log" }
  local function IsPreservedTabName(name)
      if type(name) ~= "string" then return false end
      local lower = strlower(name)
      for _, kw in ipairs(PRESERVE_KEYWORDS) do
          if string.find(lower, kw, 1, true) then return true end
      end
      return false
  end
  ```

  若要减少 `log` 误伤，对拉丁词用词边界匹配（例如 `%f[%a]log%f[%A]`），或把规则限定为完整词/已知本地化名称。无论怎么改，都要在 UI/README 中写明「哪些 tab 不会被预设管理」。
- 更安全的替代方案（可选）：**提取所有用户 tab**，在预设条目里带 `preserve = true/false` 标志；应用时只跳过 `preserve` 条目对应的当前 tab。这样不会因为关键词误判而让预设缺项，也不依赖本地化名字。若坚持「提取时也跳过」，至少把关键词表集中定义并两端共用。

### 5.3 保留 tab 对顺序与容量的影响（容易忽略）

- 保留的 tab 留在原槽位、原 dock 位置，**不会被删除也不会被修改**（消息组/频道保持现状）。
- 新建 tab 由 `FCF_DockFrame` 追加到 dock 末尾（`FCF_OpenNewWindow` 第 779 行），所以最终顺序是：现存保留 tab（按原 dock 顺序）→ 新 tab（按预设创建顺序）。中间的空槽会被 `FCF_GetNextOpenChatWindowIndex` 先用；**不要假设 `ChatFrame4 == 预设第 1 个 tab`**，要用 `FCF_OpenNewWindow` 的返回值。
- 容量：`max - reserved - #preserved`。保留 tab 存在时，预设可创建的 tab 数变少，必须在删除前计算并拒绝超限预设。
- 保留 tab 的名字可能和预设中某条目的一样；若它在提取时被跳过、预设中不存在，不会冲突；如果预设来自旧版本/手动编辑，应用时应显式跳过并报告，避免重复。

---

## 6. 战斗限制与 12.x secret values

### 6.1 源码能证明什么

- 在 `Blizzard_ChatFrameBase` 和 `Blizzard_ChatFrame` 的聊天窗口管理代码中，**没有任何 `InCombatLockdown()` 调用**（grep 无结果）。`FCF_OpenNewWindow`、`FCF_Close`、`FCF_SelectDockFrame`、`FCF_DockFrame`、`AddMessageGroup`、`AddChannel` 等都没有战斗检查。
- `FloatingChatFrame.xml:445` 的 `FloatingChatFrameTemplate` 没有 `protected="true"`；`ChatTabTemplate`（324）和 `ChatFrame1`（705）也没有。聊天窗口不是典型 protected 控件。
- secret values 在 12.1.7 聊天代码中的使用集中于：
  - `ChatFrameFilters.lua:30-42`、`112-119`：用 `canaccessvalue(...)` 保护聊天消息/装饰名过滤回调；这是消息内容路径。
  - `FloatingChatFrame.lua:72-82`：`FCF_HasSecretName(frame)` 只对 `chatTarget` 存在且 `chatType == "WHISPER"/"BN_WHISPER"` 的**临时 whisper 标签**使用固定宽度，避免 secret 文本传播。
  - `FCF_GetChatWindowInfo` 对 `id > MaxChatWindows` 的临时窗口从 `tab:GetText()` 读名字（466-475）——我们的索引范围 `<= MaxChatWindows` 不会走到。
- 我们的数据（普通 tab 的 `frame.name`、`messageTypeList`、`channelList`）不是 secret：普通用户 tab 的名字是用户输入/保存的；消息组和频道名是配置枚举/字符串，不来自战斗中的受保护数据。临时 whisper 窗口的 `frame.name` 才可能是 secret，而它们 ID > MaxChatWindows，被排除。
- 因此：**没有源码证据表明 secret values 会阻止这些 API，或需要我们读取 secret 值**。避免 `frameTab:GetText()`、避免临时 whisper 窗口、避免读取消息内容即可。

### 6.2 是否仍应延迟？—— 是

- 上面只能说明「没有找到硬阻止的证据」，**不能证明** `SetChatWindowDocked` / `SetChatWindowShown` / `FCF_OpenNewWindow` 这些涉及 dock/tab 布局的操作在战斗中一定安全。它们可能受更底层的 protected frame / 安全执行环境规则约束；而 `FCF_Close` 已无 `InCombatLockdown` 检查，不代表 C API 不会拒绝或产生 taint。
- 更实际的风险是**半完成状态**：在战斗中执行整套「删 tab → 清空综合页 → 重建」时，若任一 C 调用报错或被限制，用户会处于丢配置状态；战斗中补发提示/确认 UI 也会与战斗 UI 冲突。
- 因此**保留 `InCombatLockdown()` 延迟**，建议实现：

  ```lua
  local pendingApply = false
  local function RequestApply(preset)
      if InCombatLockdown() then
          pendingApply = preset
          -- 确保已注册 PLAYER_REGEN_ENABLED；提示「战斗结束后应用」
          return
      end
      ApplyPresetSafely(preset)
  end

  function OnEvent(event)
      if event == "PLAYER_REGEN_ENABLED" and pendingApply and not InCombatLockdown() then
          local p = pendingApply; pendingApply = false
          ApplyPresetSafely(p)
      end
  end
  ```

- 应用过程本身应是**同一个同步调用栈**（不要 `C_Timer.After` 夹在删除和创建之间），入口检查一次 `InCombatLockdown()`；`PLAYER_REGEN_ENABLED` 回调里再检查一次。若中途进入战斗不会打断同步 Lua（但 UI 更新的连锁事件可能跨帧；至少不要主动 yield）。
- 打开 Settings/独立窗口本身不等于应用；真正执行删除/创建时再检查。战斗中用户点「应用」时，应提示排队，而不是尝试后报错。

---

## 7. 登录/重载就绪时序（重点：避免空配置提取）

### 7.1 事件与源码事实

- 每个 ChatFrame 的 `OnLoad` 注册 `PLAYER_ENTERING_WORLD`、`SETTINGS_LOADED`、`UPDATE_CHAT_WINDOWS` 等（`ChatFrameOverrides.lua:8-11`）。
- `SETTINGS_LOADED` **不在任何 Lua 文件里派发**；它的唯一线索是：
  - `ChatFrameOverrides.lua:105-106`：收到 `SETTINGS_LOADED` → `ChatFrameUtil.UpdateChatFrames()`（933-940，只做 editbox 激活/停用）。
  - `Blizzard_Settings.lua:685` 注释：`Settings.CallWhenRegistered` 是「Alternative to listening for the SETTINGS_LOADED event」。
  - `Blizzard_SettingsRegistrar.lua:5-24`：`OnLoad` 用 `EventUtil.ContinueAfterAllEvents(Callback, "VARIABLES_LOADED", "PLAYER_ENTERING_WORLD")`；等这两个事件都发生后才调用所有注册函数，最后 `C_SettingsUtil.NotifySettingsLoaded()`。
  - **按调用链推断**：`SETTINGS_LOADED` 由 `NotifySettingsLoaded` 触发，设计上在 **`VARIABLES_LOADED` 与 `PLAYER_ENTERING_WORLD` 之后**派发，而不是 `PLAYER_LOGIN` 之前或 PEW 后固定 2 秒内。C 实现不在检出里，无法 100% 证明「一定只触发一次、一定在 PEW 后」，但至少不能假设它在 PEW 前。
- `UPDATE_CHAT_WINDOWS` 的时机**不可靠**：`ChatFrameOverrides.lua:127` 明确注释：

  > `-- UPDATE_CHAT_WINDOWS can be received before settings have been downloaded, so reset current state.`

  也就是说它可能先来一次「空/旧」状态，之后再来正确的状态；每次到来都会按 DB 重新注册（128-130）。因此：
  - 不能把第一次 `UPDATE_CHAT_WINDOWS` 当成就绪；
  - 也不能把 `PLAYER_ENTERING_WORLD` 本身当成就绪（PEW 可能早于/同时于设置下载）；
  - 固定 2s 延迟同理，只能当 UX 缓冲，不能当数据保证。

### 7.2 为什么现有两个判断条件不成立

- **`FCF_GetNumActiveChatFrames() == 0`**：
  - `ChatFrame1` 在 ChatFrameBase 加载时就 `FCFDock_SetPrimary` → `FCFDock_AddChatFrame` 设置 `isDocked = 1`（`Mainline/FloatingChatFrame.lua:360-390`、`2202-2216`、`2261`）；`FCF_IsChatWindowIndexActive(1)` 因 `isDocked` 返回 true（`Shared/FloatingChatFrame.lua:5-13`）。所以 **从一开始 `FCF_GetNumActiveChatFrames() >= 1`**，永远不会是 0。
  - 在 ChatFrameBase 未加载时，`FCF_GetNumActiveChatFrames` 本身是 `nil`，调用会报错。这个判断既没用又会引入错误。
- **`GetChatWindowMessages(1)` 为空**：
  - 用户可以在聊天设置里把 ChatFrame1 的所有消息组都取消勾选。`ChatConfigFrame.lua:1336-1343` 的 `ToggleChatMessageGroup` 没有任何「至少保留一个」限制，`CHAT_CONFIG_CHAT_LEFT` 各项也是独立 checkbox（从 `ChatConfigFrame.lua:16` 起）。频道也可能全部未启用。
  - 因此 `GetChatWindowMessages(1)` 为空**可能是合法配置**。把它当「未就绪」会无限等待，或让用户永远无法保存这种配置。
  - 可以把「完全空且没有任何用户 tab」当作**可疑**信号（不自动保存/不自动应用，提示重试），但不能当作确定结论。

### 7.3 建议的可靠就绪判断

采用「事件状态机 + 超时兜底」，并把 `PLAYER_ENTERING_WORLD` 与数据就绪分开：

```lua
local state = {
    sawPEW = false, pewAt = 0, firstLogin = false, isReload = false,
    sawSettings = false, settingsAt = 0,
    sawUpdate = false, lastUpdateAt = 0, updateAfterSettings = false,
}
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("SETTINGS_LOADED")
ev:RegisterEvent("UPDATE_CHAT_WINDOWS")
ev:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "PLAYER_ENTERING_WORLD" then
        state.sawPEW, state.pewAt = true, GetTime()
        state.firstLogin, state.isReload = a1, a2
        -- 注意：PEW 每次过图都会来，不是只来一次
    elseif event == "SETTINGS_LOADED" then
        state.sawSettings, state.settingsAt = true, GetTime()
    elseif event == "UPDATE_CHAT_WINDOWS" then
        state.sawUpdate, state.lastUpdateAt = true, GetTime()
        if state.sawSettings then state.updateAfterSettings = true end
    end
end)

local function ApiReady()
    return ChatFrame1 ~= nil
        and FCF_GetChatWindowInfo ~= nil and FCF_OpenNewWindow ~= nil
        and FCF_Close ~= nil and FCF_SelectDockFrame ~= nil
        and FCF_IsChatWindowIndexActive ~= nil and FCF_GetNextOpenChatWindowIndex ~= nil
        and GetChatWindowMessages ~= nil and GetChatWindowChannels ~= nil
        and ChatTypeGroup ~= nil
end

local function ChatConfigReady()
    if not ApiReady() or not state.sawPEW then return false end
    if not state.sawSettings then
        -- 兜底：极少数等不到 SETTINGS_LOADED 的情况（例如加载顺序异常）
        return (GetTime() - state.pewAt) >= 10
    end
    if state.updateAfterSettings then
        -- 给已排队的 UPDATE 留处理时间，避免在它重置 messageTypeList 的瞬间读取
        return (GetTime() - state.lastUpdateAt) >= 0.5
    end
    -- 兜底：SETTINGS_LOADED 后没有新的 UPDATE_CHAT_WINDOWS 时，等一段静默期
    return (GetTime() - math.max(state.settingsAt, state.lastUpdateAt)) >= 3
end
```

使用建议：

- **首次登录弹窗**：在 `PLAYER_ENTERING_WORLD` 且 `state.firstLogin == true` 时开始计时；等 `ChatConfigReady()` 后再至少延迟 2 秒展示（例如 `showAt = math.max(pewAt + 2, readyAt + 0.5)`）；如果 2 秒到了还没 ready，**不要把空配置弹出来**，继续等/超时后提示「聊天设置仍在加载」。在 `isInitialLogin == false` / `isReloadingUi == true` 时不要重复弹首次提示；用 SavedVariables 标志保证每个角色/账号只弹一次。
  - `isInitialLogin`, `isUIReload` 参数用法可参考 `ChatFrameOverrides.lua:99-102`。
  - `PLAYER_ENTERING_WORLD` 每次过图都会触发；只有 `isInitialLogin` 或 SavedVariables 首次标记才处理。
- **用户主动点「保存预设/应用」时**：大部分情况下早已就绪；仍执行 `ChatConfigReady()` 检查，若不 ready 就提示「配置尚未加载完成，请稍候」并禁用按钮，不要拿空列表覆盖已有预设。
- **空配置保护**：即使 ready，如果提取结果中 `default.messageGroups` 和 `default.channels` 都为空、且没有用户 tab，先把它当异常，提示「未检测到有效聊天配置，可能仍在加载」并提供「仍要保存」显式按钮；**绝不自动用空预设执行应用**（应用空预设会清空综合页并删光用户 tab）。
- 若插件是 LoadOnDemand 加载（会错过早期事件），不要依赖上面的 `sawPEW/sawSettings`；改用「`ApiReady()` + 延迟/用户确认」，或不要设 LoadOnDemand。
- 需要实机确认的点：`SETTINGS_LOADED` 的实际派发次数/时机、`UPDATE_CHAT_WINDOWS` 在 12.1.7 首次登录的精确顺序。上面的状态机对两种顺序（先 UPDATE 或先 SETTINGS）都兼容，并有超时兜底。

---

## 8. UI 模板与 Settings canvas 注册

### 8.1 模板在 12.1.7 的证据强度

检出只有 `Interface/AddOns`，基础模板的**定义**（FrameXML）不在里面，所以只能从「谁 inherit 了它」来判断是否被 12.1.7 代码使用：

| 模板 | 12.1.7 检出中的状态 | 证据 |
|---|---|---|
| `UIPanelButtonTemplate` | **已证实被使用** | `Blizzard_ChatFrame/Mainline/ChatConfigFrame.xml:57, 653, 664, 675, 1427, 1542, 1551, 1595, 1607` |
| `InputBoxTemplate` | **已证实被使用** | `ChatConfigFrame.xml:1402` |
| `TooltipBackdropTemplate` / `TooltipBorderBackdropTemplate` | **已证实被使用**（可替代 `BackdropTemplate`） | `ChatConfigFrame.xml:29, 34`；`Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.xml:127`；`Blizzard_SettingsDefinitions_Shared/Mainline/QuestTextPreview.xml:3` |
| `BackdropTemplate` | **检出中无直接引用，无法证明**（基础 FrameXML 定义不在检出；按 WoW 现代 API 应存在，但本报告不把它当已证事实） | grep 无 `inherits="BackdropTemplate"` |
| `UIPanelScrollFrameTemplate` | **检出中 0 次引用，无法证明** | grep 无结果 |
| `ScrollFrameTemplate` | **已证实被使用** | `ChatConfigFrame.xml:560, 583`（`ScrollFrame` 继承；带 scrollBar 相关 KeyValues） |
| `BackdropTemplate` 的替代：`ChatConfigBoxTemplate`（定义在 `ChatConfigFrame.xml:29-38`，但它是该文件的局部 virtual 模板，不一定可被外部继承） | 仅聊天设置内部使用，不建议外部依赖 | — |

**建议**：
- 若想零模板风险，独立窗口用普通 `CreateFrame("Frame", ..., UIParent)` + 自绘 `Texture` 背景；按钮用 `UIPanelButtonTemplate`、输入框用 `InputBoxTemplate`、滚动用 `ScrollFrameTemplate`（这三类有 12.1.7 直接使用证据，但模板实现仍在基础 FrameXML 中）。
- 想用 `BackdropTemplate` 的 `SetBackdrop` 风格，请先实机验证一次；或改用 `TooltipBackdropTemplate`（已证实在用，但注意其默认是 tooltip 风格 backdrop）。
- `UIPanelScrollFrameTemplate` 在检出里没有任何引用；若要用滚动列表，优先 `ScrollFrameTemplate`（已证实在用）或 Settings 的 ScrollBox 体系。**不要因为旧教程写 `UIPanelScrollFrameTemplate` 就直接假设 12.1.7 可用**。

### 8.2 Settings canvas 注册：可行，但建议作为可选入口

**可以**在 `PLAYER_LOGIN` 时做：

```lua
local category, layout = Settings.RegisterCanvasLayoutCategory(frame, "ChatTabPresets")
Settings.RegisterAddOnCategory(category)
```

源码依据：

- `Settings.RegisterCanvasLayoutCategory(frame, name)` → `SettingsInbound.RegisterCanvasLayoutCategory` → `AttributeDelegate:SetAttribute("register-canvas-layout-category", { frame, name })` → 回调里 `CreateAndInitFromMixin(PrivateSettingsCategoryMixin, name)` + `CreateCanvasLayout(frame)` + `SettingsPanel:AssignLayoutToCategory(category, layout)`（`Blizzard_SettingsInbound.lua:94-97, 189-194`）。
- `Settings.RegisterAddOnCategory(category)` → `SettingsInbound.RegisterCategory(category, group, addon)` → `SettingsPanel:RegisterCategory` → `SettingsCategoryListMixin:AddCategoryInternal`（`Blizzard_Settings.lua:129-138`；`Blizzard_CategoryList.lua:316-344`）。`AddCategoryInternal` 没有登录阶段限制，插入后会 `CreateCategories()` 重建列表；所以 `PLAYER_LOGIN` 调用没有源码级障碍。
- Blizzard 自己的 readme（`Blizzard_ImplementationReadme.lua:9-43`）就是这样用：先 `RegisterCanvasLayoutCategory(myFrame, "My Addon")`，再 `RegisterAddOnCategory(category)`；推荐时机是 addon 加载阶段（示例 57-98 用 `EventUtil.ContinueOnAddOnLoaded`）。**更保守的做法是 `ADDON_LOADED` 时注册一次**，而不是等到 `PLAYER_LOGIN`；两者按源码都应工作，但 `PLAYER_LOGIN` 没有实机验证过。
- `Blizzard_Settings_Shared` 是 `Blizzard_ChatFrameBase` 的依赖（`Blizzard_ChatFrameBase.toc:3`），所以在 `PLAYER_LOGIN` 时 `Settings` / `SettingsPanel` 已存在。`Blizzard_Settings` 本身是 LoadOnDemand（`Blizzard_Settings.toc:3`），只设置 `SettingsAddonLoaded = true`（`Blizzard_Settings.lua:1-2`）；`SettingsPanel:Open()` 会自动 `C_AddOns.LoadAddOn("Blizzard_Settings")`（`Blizzard_SettingsPanel.lua:303-309`）。因此**注册不依赖** `Blizzard_Settings` 已加载。

**parent 问题：应使用 `UIParent`（不是 `Settings`）**

- `Settings` 是普通 Lua 表，不是 Frame（`Blizzard_Settings.lua:6-9`），不能当 parent。
- 选中 canvas 时，Settings 会把 frame **重新 parent 到 `SettingsCanvas`** 并 `ClearAllPoints`；如果没加自定义 anchors，就 `SetAllPoints(settingsCanvas)`，然后 `Show()`（`Blizzard_SettingsPanel.lua:946-960`）。
- 离开该分类时，`ClearCurrentCategoryCanvas` 会 `frame:SetParent(nil); frame:ClearAllPoints(); frame:Hide()`（916-928）。
- 所以：创建时用 `UIParent`（或任意合适帧），初始 `frame:Hide()`；用 `layout:AddAnchorPoint("TOPLEFT", x, y)` / `AddAnchorPoint("BOTTOMRIGHT", x, y)` 指定内边距（`Blizzard_SettingsLayouts.lua:61-82`）；不要自己永久 anchor 到 UIParent / Settings。

**最小安全示例（伪代码，需实机验证模板）**：

```lua
local frame = CreateFrame("Frame", "ChatTabPresetsSettingsFrame", UIParent)
frame:Hide()
frame:SetSize(720, 520)

-- 如需背景：可实机验证 BackdropTemplate 后 SetBackdrop；否则自绘 Texture 或测试 TooltipBackdropTemplate
-- 子控件：UIPanelButtonTemplate / InputBoxTemplate / ScrollFrameTemplate（见 8.1 证据）

function frame:OnRefresh()
    -- 每次 Settings 打开该分类时调用（SettingsPanel.lua:604-607、962）
    RefreshUI()
end
function frame:OnCommit()
    -- 点 Apply 时调用（SettingsPanel.lua:590-596）
    SaveSettings()
end
function frame:OnDefault()
    -- 点默认时调用（SettingsPanel.lua:529-538、598-602）
end

local ok, category, layout = pcall(Settings.RegisterCanvasLayoutCategory, frame, "ChatTabPresets")
if ok and category then
    layout:AddAnchorPoint("TOPLEFT", 24, -24)
    layout:AddAnchorPoint("BOTTOMRIGHT", -24, 24)
    Settings.RegisterAddOnCategory(category)
end
```

**风险与建议**：

- Settings canvas 生命周期受 Settings 面板控制（reparent / ClearAllPoints / SetParent(nil)），里面的浮动提示、tooltip owner、ScrollBox 若依赖固定 parent 可能出问题；`SetParent(nil)` 后自定义 `OnShow/OnHide` 也要考虑。
- `RegisterCanvasLayoutCategory` 走的 `AttributeDelegate:SetAttribute` 是安全属性通道；frame 的 `OnRefresh` / `OnCommit` / `OnDefault` 会被 `securecallfunction` / `xpcall` 调用（SettingsPanel 529-538、565-607）。这是设计内用法，但意味着回调抛错不会让整个 Settings 崩掉，只会进错误处理——调试时留意。
- 重复注册没有去重保护：`AddCategoryInternal` 直接 `table.insert`（CategoryList 328-344）。**务必只注册一次**（用 SavedVariables 标志或代码路径保证），否则会出现重复分类。
- **最终建议**：**核心交互做成独立窗口**（`/ctp` 或聊天框按钮打开，一个普通 frame），保证即使 Settings canvas 模板/时序在 12.1.7 有变化，功能仍可用；把 Settings 注册作为 **可选 best-effort 入口**，用 `pcall` 和 `if Settings and Settings.RegisterCanvasLayoutCategory then` 守卫。UI 皮肤尽量只用 §8.1 已证模板；`BackdropTemplate` / `UIPanelScrollFrameTemplate` 在实机验证前不要作为唯一方案。

---

## 9. 修正后的「应用顺序」伪代码

```lua
local MAX_FALLBACK = 10
local RESERVED_FALLBACK = 3   -- 12.1.7 mainline: ChatFrame1/2/3；运行时以 API 为准

local function GetBounds()
    local reserved = (C_ChatInfo and C_ChatInfo.GetNumReservedChatWindows
        and C_ChatInfo.GetNumReservedChatWindows()) or RESERVED_FALLBACK
    local max = (Constants and Constants.ChatFrameConstants
        and Constants.ChatFrameConstants.MaxChatWindows) or MAX_FALLBACK
    return reserved, max
end

local function IsUserTabActive(frame)
    if not frame or frame.isTemporary then return false end
    if IsBuiltinChatWindow and IsBuiltinChatWindow(frame) then return false end
    return FCF_IsChatWindowIndexActive(frame:GetID()) == true
end

-- 仅当预设结构合法、非空、组名/频道名合法、容量足够时才允许进入 Apply
local function ValidatePreset(preset, reserved, max)
    if type(preset) ~= "table" then return false, "bad preset" end
    ...
    -- 去重、非空 name、ChatTypeGroup[g] 存在；频道为字符串
    -- 返回规范化后的 preset
end

local function ApplyPreset(preset)
    if InCombatLockdown() then
        pendingPreset = preset
        -- 注册 PLAYER_REGEN_ENABLED；提示“战斗结束后应用”
        return false
    end
    if not ChatConfigReady() then return false, "not ready" end

    local reserved, max = GetBounds()
    local ok, norm = ValidatePreset(preset, reserved, max)
    if not ok then return false, norm end

    -- 1) 快照当前完整状态，写 SavedVariables 备份（在任何删除前！）
    --    default: groups/channels/name；每个 user tab: name/groups/channels/
    --    可选：fontSize/color/alpha/dock 状态等——取决于预设支持的字段
    local backup = SnapshotAll(reserved, max)   -- 也写一份到 SavedVariables
    local isApplying = true

    local ok2, err = xpcall(function()
        -- 2) 分类：先收集现存用户 tab（frame 引用）与保留 tab
        local doomed, preserved = {}, {}
        for i = reserved + 1, max do
            local f = FCF_GetChatFrameByID(i)
            if IsUserTabActive(f) then
                if IsPreservedTabName(f.name) then
                    preserved[#preserved + 1] = f
                else
                    doomed[#doomed + 1] = f
                end
            end
        end

        -- 3) 规范化预设：与提取共用 IsPreservedTabName；过滤保留名条目
        local newTabs = {}
        for _, t in ipairs(norm.tabs) do
            if not IsPreservedTabName(t.name) then
                newTabs[#newTabs + 1] = t
            end
        end

        -- 4) 容量预检（必须在任何删除之前）
        local capacity = max - reserved
        if #preserved + #newTabs > capacity then
            error(("tab capacity exceeded: %d preserved + %d new > %d")
                :format(#preserved, #newTabs, capacity))
        end

        -- 5) 删除可删 tab（按快照循环；不要用 GetCurrentChatFrame）
        for _, f in ipairs(doomed) do
            if f.minimized and f.minFrame then
                FCF_MaximizeFrame(f)          -- 清 minimized，保证 Hide 路径正确
            end
            FCF_Close(f)                      -- 绝不用 FCF_PopInWindow
            SetChatWindowShown(f:GetID(), false) -- 显式释放槽位 / 清除残留 shown
        end

        -- 6) 重建 DEFAULT_CHAT_FRAME（ChatFrame1，永不关闭/重命名）
        local default = DEFAULT_CHAT_FRAME
        default:RemoveAllMessageGroups()
        default:RemoveAllChannels()
        for _, g in ipairs(norm.default.messageGroups) do
            if ChatTypeGroup[g] then default:AddMessageGroup(g) end
        end
        for _, ch in ipairs(norm.default.channels) do
            if GetChannelName(ch) > 0 then
                local id = default:AddChannel(ch)
                if not id or id == 0 then
                    -- 记录到 result.missingChannels；不当作成功
                end
            else
                -- 记录到 result.missingChannels（未加入/不可用，跳过）
            end
        end

        -- 7) 按预设顺序创建新 tab
        for _, t in ipairs(newTabs) do
            local f, index = FCF_OpenNewWindow(t.name, true)  -- true = 不加默认组
            if not f then
                error("FCF_OpenNewWindow returned nil (out of slots?)")
            end
            -- 名称已由 FCF_OpenNewWindow 通过 FCF_SetWindowName(t.name) 持久化；
            -- 若确实要再设一次：FCF_SetWindowName(f, t.name)（不要传第 3 个参数 true）
            for _, g in ipairs(t.messageGroups) do
                if ChatTypeGroup[g] then f:AddMessageGroup(g) end
            end
            for _, ch in ipairs(t.channels) do
                if GetChannelName(ch) > 0 then
                    local id = f:AddChannel(ch)
                    -- id == 0 / nil → record missing
                else
                    -- record missing
                end
            end
            -- 可选：恢复字体/颜色/透明度（FCF_CopyChatSettings 或单个 setter）
            -- FCF_SetChatWindowFontSize(nil, f, t.fontSize)
            -- FCF_SetWindowColor(f, r, g, b); FCF_SetWindowAlpha(f, a)
        end

        -- 8) 恢复全局选中状态（FCF_SelectDockFrame 不设置下面两个全局）
        FCF_SelectDockFrame(DEFAULT_CHAT_FRAME)
        SELECTED_CHAT_FRAME = DEFAULT_CHAT_FRAME
        CURRENT_CHAT_FRAME_ID = DEFAULT_CHAT_FRAME:GetID()

        -- 9) 建议：等一帧后重新读取 GetChatWindowMessages / GetChatWindowChannels /
        --    frame.messageTypeList、frame.channelList 与预设比对；不一致则 report（或重试一次）
        --    不要在这一帧里立刻继续修改，避免 SETTINGS 初始化尚未完成。
    end, debug.traceback)

    isApplying = false
    if not ok2 then
        -- 10) 回滚：关闭已新建 tab，按 backup 还原 default 与 doomed 的
        --     名称/组/频道；保留 tab 未被动过。回滚也失败时保留 SavedVariables 备份并提示。
        RollbackBestEffort(backup, reserved, max)
        return false, err
    end
    return true
end
```

**顺序上的关键点：**

- **先校验/备份/容量预检，再删**。现有计划只描述了「删→清空→重建」，缺少失败保护。
- 先 `FCF_Close` 所有可删 tab，再清空 DEFAULT_CHAT_FRAME 再创建新 tab；这与现有计划一致。也可先改 DEFAULT 再删 tab，但必须先完成备份和容量校验。
- `FCF_OpenNewWindow(name, true)` 内部已经会清空该槽位的组/频道并设置名称；我们随后追加自己的组/频道，不要重复 `RemoveAll*` 后再加（重复无必要，但不清空也不影响）。
- 若保留 tab 存在，新建 tab 的索引可能填洞/在保留 tab 之后；用返回值，不按索引猜测。
- 结束时恢复 `FCF_SelectDockFrame` + 显式全局；否则 `SELECTED_CHAT_FRAME` / `CURRENT_CHAT_FRAME_ID` 可能还指向已关闭 tab。

---

## 10. 其他会导致报错 / 丢配置的坑

1. **删除了不可恢复的聊天历史**：`FCF_Close` 不保存被关 tab 的消息；`FCF_OpenNewWindow` 的 `chatFrame:Clear()` 清空消息（752）。这是不可恢复的数据丢失（除非用户有聊天记录插件）。应用前必须确认/警告；保留类 tab 走「不关闭」才保得住历史。
2. **每窗口外观被重置**：`FCF_OpenNewWindow` 只重置颜色/透明度/锁定为默认并强制 dock；不会复制原窗口的字体/颜色/透明度/位置/docked 状态。若预设只存 `name + messageGroups + channels`，用户应用后会失去这些自定义。至少要在文档/UI明确；最好扩展预设字段：fontSize、颜色、alpha、是否锁定、是否 docked（docked 状态与顺序的恢复复杂度更高，可先不支持但告知）。`FCF_CopyChatSettings`（489-500）可在同一会话中从旧窗口复制部分外观，但旧窗口已被关闭后无法再读？可以在关闭前把 `FCF_GetChatWindowInfo` 返回的 fontSize/r/g/b/a/locked/uninteractable 存下来，创建后再设。
3. **复用槽位导致字体/位置继承旧配置**：`FCF_OpenNewWindow` 不重置字体大小、不重置 saved position/dimensions。建议创建后显式设置字体（如默认 `CHAT_FRAME_DEFAULT_FONT_SIZE = 18`，`FloatingChatFrame.lua:31`），或自预设中恢复。
4. **满槽位**：`reserved=3` 时用户最多 7 个 tab；`FCF_OpenNewWindow` 满时返回 nil（733-737）。必须在删除前预检并报错，不要删完才发现创建失败。
5. **`FCF_OpenNewWindow` 传空名字**：会使用默认 `CHAT_NAME_TEMPLATE`（741-743）；预设名称应非空、合理长度（客户端 UI 对名字长度可能有限制，需实机确认）。名字重复是否允许需实机确认；建议去重/提示。
6. **`ChatTypeGroup` 校验**：`AddMessageGroup` 对未知组静默无操作；跨版本/跨语言预设可能包含无效组。提取时过滤，应用前再校验；未知组返回给用户。
7. **频道**：
   - 只保存 `channelList` 基础名，不保存 `zoneChannelList` 数字 ID / 带城市后缀的显示名。
   - 只对 `GetChannelName(name) > 0` 的频道调用 `AddChannel`；失败/未加入要报告；不要自动 join。
   - 自定义频道/跨角色/跨阵营/跨区域服务不可用 → 跳过并报告；不要因为缺失频道而中止整个应用。
   - `AddChannel` 返回 0 是 truthy；用 `id > 0` 判断。
   - 不要用 `ChatFrame_AddChannel` 等旧全局（已不存在，仅注释提及）。
8. **`UPDATE_CHAT_WINDOWS` 重入/重置**：不要在应用中途让事件处理器重入 Apply；不要在 `UPDATE_CHAT_WINDOWS` 刚触发时立刻读取并假设已稳定（给 0.5 秒或等下一帧）；不要在 DB 尚未下载时（早期 UPDATE）提取。
9. **全局状态泄漏**：`SELECTED_DOCK_FRAME` / `SELECTED_CHAT_FRAME` / `CURRENT_CHAT_FRAME_ID` 在关闭后可能指向已关 frame（§4.4）；结束时显式恢复。
10. **临时窗口**：`ChatFrameN`（N>MaxChatWindows，如临时 whisper 窗口）不参与我们的循环；`FCF_GetChatWindowInfo` 对它们从 tab 文本取名字，可能含 secret 值。别把扫描范围扩大到 `> MaxChatWindows`。
11. **`SetChatWindowShown`/`FCF_Close` 的幂等性**：对已经关闭的窗口再次调用应无副作用；但仍要避免对 ChatFrame1/2/3 调用 `FCF_Close`（1807 仅保护 DEFAULT，ChatFrame2/3 不保护，误调会删内置窗口配置！）。循环范围与 `IsBuiltinChatWindow` 双重保护。
12. **`FCF_Close` 的 `fallback` 参数**：传第二个参数会关闭 fallback 而不是你传的 frame（1801-1803）；只传一个参数。
13. **`FCF_PopInWindow`**：永远不要用于「删除用户标签」。它先 `FCF_RestoreChatsToFrame(DEFAULT_CHAT_FRAME, frame)`（1795），会把该 tab 的组/频道加到综合页；随后才 `FCF_Close`。这正是会污染综合页的来源。
14. **UI fail-safe**：应用/保存按钮在 `ChatConfigReady()` 为 false 时禁用；应用失败时显示具体失败阶段与已回滚/未回滚信息；保留 `SavedVariables` 备份（上次应用前快照）以便手工恢复。
15. **插件依赖**：`Blizzard_ChatFrameBase` 是必须存在的（FCF_*、ChatFrame1、ChatTypeGroup 等均来自它）。可在 TOC 声明依赖或在使用前检查 `FCF_OpenNewWindow` 等全局；若 `FCF_GetNextOpenChatWindowIndex` 等不存在，说明加载不完整，应直接禁用功能而不是报 Lua 错。

---

## 11. 建议的实机验收清单

1. 全新角色（无 chat-cache/无聊天自定义）：登录后提示出现时，不应把空配置保存成预设；`GetChatWindowMessages(1)` 为空但 ChatFrame1 正常显示时，也要能正常保存（验证空配置合法路径）。
2. 有 3 个用户 tab（含一个最小化、一个名字叫「战斗记录/History」的自定义 tab）的角色：应用预设后：
   - 最小化 tab 不残留幽灵 tab；
   - 记录类 tab 保留、其内容/组/频道未变；
   - 其他用户 tab 被正确替换；
   - 新建 tab 的消息组/频道与预设一致；
   - 最终选中的是 ChatFrame1，右键菜单/设置页面仍正常。
3. `/reload` 后再次检查：名称、消息组、频道、tab 顺序、shown/docked 状态是否保留；是否还多出已关闭 tab。
4. 连续应用同一预设两次：结果应幂等，无重复组/频道、无 tab 数量增长。
5. 满容量：7 个用户 tab（reserved=3, max=10）时应用 8 个 tab 的预设 → 在删除前报错，现状不变；应用 7 个 → 成功。
6. 战斗中请求应用：不立即改 UI；`PLAYER_REGEN_ENABLED` 后应用一次；期间不重复排队/不重复应用。
7. 频道：预设含已加入频道、未加入的自定义频道、当前区域不可用的频道 → 已加入的成功；其余跳过并报告；不自动加入频道。
8. TTS / 战斗记录：开启语音转文字（ChatFrame3 出现）后应用/删除用户 tab，不触碰 ChatFrame3、不改变 ChatFrame2。
9. 跨角色/跨阵营/不同主城：基础频道名已加入的可恢复；缺失的跳过。
10. 预设应用过程中人为报错（或注入无效组/超容量）→ 有备份、可回滚/可恢复；不留下半删状态。
11. 首次登录慢加载（模拟设置延迟）：2 秒后不显示空列表/不自动保存空预设；就绪后才允许保存/应用。
12. 设置分类（如果启用）：打开 Settings → AddOns → ChatTabPresets 正常显示；切换其他分类再回来无报错；`/reload` 后不重复分类；不出现 parent/anchor 错误。

---

## 12. 本检出无法证明、需要实机确认的点

- `C_ChatInfo.GetNumReservedChatWindows()` 在 12.1.7 的**实际返回值**（源码只证明调用方式；`VOICE_WINDOW_ID=3` 强烈提示至少 3 个保留位，但以运行时为准）。
- `AddChatWindowChannel` 对未加入/不可用频道的**确切返回值**（nil/false/0）；`AddChannel` 的返回值语义只能按源码条件分支推断。
- `AddChatWindowMessages` / `AddChatWindowChannel` / `SetChatWindowShown` 的**落盘时机**（是否立刻写 `chat-cache`、`/reload` 前是否安全）；以及是否能被 `/run` 直接观察。
- `SETTINGS_LOADED` 的**实际派发时机与次数**（`NotifySettingsLoaded` → 事件是推断）；`UPDATE_CHAT_WINDOWS` 首次登录的精确顺序（源码注释只说「可能早于设置下载」）。
- 这些 FCF / C API 在**战斗内**是否被引擎保护限制（源码无检查 ≠ 一定安全）。
- 基础模板 `BackdropTemplate`、`UIPanelScrollFrameTemplate` 的存在与行为；本检出只证实 `UIPanelButtonTemplate`、`InputBoxTemplate`、`ScrollFrameTemplate`、`TooltipBackdropTemplate` 被 12.1.7 AddOn 使用。
- `Settings.RegisterCanvasLayoutCategory` 在 `PLAYER_LOGIN`（而非 addon 加载时）注册的实机表现；源码没有时序守卫，但 Blizzard readme 的推荐时机是 addon 加载阶段。
- 12.1.7 客户端对聊天窗口名称长度、重名、频道名的具体限制。
- 窗口重命名/删除时其他 Blizzard 模块（Edit Mode、ChatConfigFrame、TTS）是否有额外联动副作用；本报告只覆盖直接调用链。

---

## 13. 关键源码索引（速查）

**聊天帧数据 / 修改**

- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatFrame.lua:61-67` — `RegisterForChannels`（channelList / zoneChannelList 成对）
- 同上 `69-78` — `AddMessageGroup`（`AddChatWindowMessages`）
- 同上 `105-137` — `RemoveMessageGroup` / `UnregisterAllMessageGroups` / `RemoveAllMessageGroups`
- 同上 `149-169` — `AddChannel`（`AddChatWindowChannel`、返回 `GetChannelName`）
- 同上 `171-198` — `SetChannelEnabled` / `RemoveChannel` / `RemoveAllChannels`
- `Interface/AddOns/Blizzard_ChatFrameBase/Mainline/ChatFrameOverrides.lua:30-32, 87-141` — 初始字段、`UPDATE_CHAT_WINDOWS` 重读/重注册
- 同上 `338-358` — 频道消息按 `zoneChannelList` 数字 ID 或 `channelList` 名字匹配
- `Interface/AddOns/Blizzard_ChatFrameBase/Mainline/ChatTypeInfoConstantsOverride.lua:4-21` — mainline 额外消息组
- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua:95-301` — `ChatTypeGroup`

**窗口 / dock / 关闭 / 选择**

- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/FloatingChatFrame.lua:1-38` — reserved/active/next index/CanOpen
- `Interface/AddOns/Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.lua:118-127` — `OnHide` → `SetChatWindowShown(false)`（minimized 例外）
- 同上 `466-487` — `FCF_GetChatWindowInfo`（临时窗口分支）
- 同上 `489-500` — `FCF_CopyChatSettings`
- 同上 `733-783` — `FCF_OpenNewWindow`
- 同上 `1020-1060` — `FCF_SetWindowName`
- 同上 `1660-1725` — `FCF_DockFrame` / `FCF_UnDockFrame` / `FCF_SelectDockFrame`
- 同上 `1771-1781` — `FCF_SetTabPosition` / `FCF_SaveDock`
- 同上 `1783-1853` — `FCF_PopInWindow` / `FCF_Close` / `FCF_RestoreChatsToFrame`
- 同上 `1905-1936` — `FCF_ResetChatWindows`（Voice/CombatLog 初始化与保留）
- 同上 `1947-1949` — `IsBuiltinChatWindow`
- 同上 `2298-2332` — `FCFDock_RemoveChatFrame`（选中修复、更新 tabs）
- 同上 `2338-2356` — `FCFDock_SelectWindow` / `GetSelectedWindow`
- 同上 `2362-2381` — `FCFDock_UpdateTabs`（隐藏非选中 frame）
- `Interface/AddOns/Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.xml:445` — `FloatingChatFrameTemplate`；`:576-579` — `<OnShow>` SetChatWindowShown(true)
- `Interface/AddOns/Blizzard_ChatFrame/Shared/VoiceChatTranscriptionFrame.lua:5-45, 205-208` — TTS 预留 / `VOICE_WINDOW_ID = 3`、显式 `SetChatWindowShown(false)`
- `Interface/AddOns/Blizzard_ChatFrame/Mainline/ChatConfigFrame.lua:2410-2445` — TTS tab 的保留偏移逻辑

**官方范例 / 频道**

- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatFrameUtil.lua:740-770` — `PopOutChat`：OpenNewWindow → RemoveAll → AddMessageGroup/AddChannel
- `Interface/AddOns/Blizzard_ChatFrame/Mainline/ChatConfigFrame.lua:1336-1343` — `ToggleChatMessageGroup`
- 同上 `1688-1747` — 频道列表与 `SetChannelEnabled`
- 同上 `2689-2712` — 仅未加入频道显示「加入」按钮
- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/SlashCommands.lua:920-952` — join/leave 频道

**事件 / 设置 / 模板**

- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_SettingsRegistrar.lua:5-24` — `ContinueAfterAllEvents(VARIABLES_LOADED, PLAYER_ENTERING_WORLD)` → `NotifySettingsLoaded()`
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_Settings.lua:685-700` — `CallWhenRegistered` / SETTINGS_LOADED 注释
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_ImplementationReadme.lua:11-43, 57-98` — Canvas/Vertical 注册指引与 addon 加载时机
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_SettingsInbound.lua:94-102, 189-194` — Canvas 注册实际执行
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_SettingsPanel.lua:303-309` — Open/加载 Blizzard_Settings；`:590-607` — OnCommit/OnRefresh 调用；`:916-967` — canvas reparent/clear/display
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_CategoryList.lua:316-344` — AddCategoryInternal
- `Interface/AddOns/Blizzard_Settings_Shared/Blizzard_SettingsLayouts.lua:61-82` — `CreateCanvasLayout` / anchors
- `Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatFrameFilters.lua:30-42, 112-119` — secret 值保护（消息过滤）
- 模板使用证据：`Blizzard_ChatFrame/Mainline/ChatConfigFrame.xml:29,34,57,560,583,1402`；`Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.xml:127`

---

**一句话总结**：现有算法的主干（索引保护、`FCF_Close`、mixin 组/频道 API、`FCF_OpenNewWindow(name, true)`、最后选回综合页）与 12.1.7 源码相符，**没有需要推翻的大方向**；但必须补上 `SetChatWindowShown(false)` / minimized 清理、容量预检、备份回滚、已加入频道校验，并**替换掉两个不可靠的就绪判断**（空消息组、active 计数为 0），否则最可能的事故是「登录慢加载/空配置把综合页清空并删光用户标签」。

---

## 14. v1.3/v1.3.1 追加核查：频道排序、文字颜色与勾选项

用户要求预设同时保存“频道排序、颜色设置、勾选的选择”。对 12.1.7 源码（commit `1b7e710`）只读核对结果如下。

### 14.1 勾选项对应关系

- 聊天设置“玩家消息”勾选项：`ChatConfigFrame.lua:16-121` 的 `CHAT_CONFIG_CHAT_LEFT`，`checked` 调用 `IsListeningForMessageType(type)`；后者（`:1454-1462`）遍历当前帧的 `messageTypeList`。本插件按标签保存 `frame.messageTypeList` 中的消息组（读取时优先 `GetChatWindowMessages`），等价于这些勾选状态。
- “其他”消息类型勾选项：`ChatConfigFrame.lua:183-316` 的 `CHAT_CONFIG_OTHER_COMBAT` / `_PVP` / `_SYSTEM` / `_CREATURE_LEFT`，同样对应 `messageTypeList` 中的消息组。
- “频道”勾选项：`ChatConfigFrame.lua:1707-1747` 的 `CreateChatChannelList`，`checked = IsChannelNameChecked(frame.channelList, channel)`，`func` 调用 `frame:SetChannelEnabled(name, checked)`。本插件保存的 `channels` 即 `frame.channelList` 的基础频道名，因此勾选选择已经覆盖。
- `frame.channelList` 由 `ChatFrame.lua:61-67` 的 `RegisterForChannels` 成对填充；`AddChannel`（`:149-169`）按调用顺序追加；`RemoveChannel`（`:179-190`）把中间项置 `nil`，会留下空洞。读取必须按数字下标顺序遍历，不能依赖 `pairs`。

### 14.2 全局频道顺序

- 聊天设置“频道”页的显示与拖动排序基于 `GetChannelList()` 返回的 `(channelID, name, disabled)` 三元组（`CreateChatChannelList`，`ChatConfigFrame.lua:1707-1747`）；`channelID` 同时用作 `CHANNEL<channelID>` 颜色槽位。
- 拖动交换由 `ChatConfigChannelSettings_SwapChannelsByIndex`（`ChatConfigFrame.lua:2280-2288`）实现：先交换 `ChatTypeInfo["CHANNEL"..a]` 与 `ChatTypeInfo["CHANNEL"..b]`，再调用 `C_ChatInfo.SwapChatChannelsByChannelIndex(a, b)`，随后刷新复选框。`MoveChannelUp/Down`（`:2291-2305`）复用同一函数。
- 因此本插件采用同一顺序：`SwapChatChannelsByChannelIndex` 成功后同步交换 `ChatTypeInfo` 条目。本检出中无法看到 C 侧函数实现；它是否返回 `false`、是否同步更新 `GetChannelList`、是否落盘，均需实机确认。本插件对返回 `false` 或抛错中止重排并记录警告。

### 14.3 聊天文字颜色

- 消息类型与频道色块点击后由色块打开 `ColorPickerFrame`；确认回调调用 `ChangeChatColor(type, r, g, b)`（`ChatConfigFrame.lua:1511-1544`），频道色块的 `type` 为 `CHANNEL<channelID>`（`:1738`）。附加颜色色块（`DISCORD_PLAYER_NAME`）同样调用 `ChangeChatColor`（`:1535-1538`），由事件处理写入 `ChatAdditionalColors`（`ChatFrameOverrides.lua:144-170`）。
- `ChangeChatColor` / `SetChatColorNameByClass` 本身是 C 全局函数（UI 源码中没有 Lua 实现）。事件 `UPDATE_CHAT_COLOR` 把 `ChatTypeInfo[type].r/g/b` 更新为广播值，`WHISPER` 同步 `REPLY`（`ChatFrameOverrides.lua:145-171`）；`UPDATE_CHAT_COLOR_NAME_BY_CLASS` 更新 `colorNameByClass`（`:172-183`）。
- `ChatTypeInfo` 与 `ChatAdditionalColors` 的初始占位色在 `Blizzard_ChatFrameBase/Shared/ChatTypeInfoColors.lua:1-22` 定义；实际颜色在聊天设置加载后由 C 侧填充。
- **代理表陷阱（v1.3.0 实机 bug 根因）**：`Blizzard_ChatFrameBase/Shared/ChatFrameSetup.lua:3-12` 用 `setmetatable(ChatTypeInfo, { __index = {} })` 包装 `ChatTypeInfo`；同一文件随后调用 `ChatFrameUtil.ImportAllListsToHash()`，其 `ImportListToHash`（`Shared/ChatFrameUtil.lua:809-833`）逐个把原始条目移入 `getmetatable(ChatTypeInfo).__index`，最后 `securecallfunction(tWipe, list)` 清空原始表。因此实机 `ChatTypeInfo[key]` 索引仍正常，但 `pairs(ChatTypeInfo)` 为空；v1.3.0 用 `pairs()` 枚举导致实机 `colors`/`channelColors` 采集为空，而未被代理包装的 `ChatAdditionalColors` 正常。v1.3.1 改为读取代理表、原始表（含本插件交换产生的 raw 覆盖）以及 `ChatTypeGroup` 事件名回退。`ChatTypeInfoColors.lua` 已写入的 `r/g/b` 值是普通数值，因此枚举到条目后即可取得颜色。
- 官方 UI 的 `GetChatWindowInfo` 系列（`FloatingChatFrame.lua:466-500`）返回的是窗口背景 `r,g,b,a`、字号、锁定、docked、uninteractable，与聊天文字颜色是两套设置；标签标题颜色在 12.1.7 UI 源码中未找到独立接口（未找到 `FCF_SetTabColor` 等）。

### 14.4 本版取舍与未覆盖

- 预设新增字段：`channelOrder`、`channelColors`（按频道名）、`colors`、`additionalColors`。由于它们属于角色级聊天设置，不按标签页拆分，四种应用模式都会恢复。
- 颜色捕获通过代理表枚举 `ChatTypeInfo` 中所有带数值 `r/g/b` 的非 `CHANNEL<n>` 条目，并读取 `ChatAdditionalColors`；`CHANNEL<n>` 条目只对应当前 `GetChannelList` 可见频道，按频道名保存。应用时按当前槽位解析，频道重排后仍能落到正确频道。
- 不保存窗口背景色/透明度/字体/锁定/位置、`colorNameByClass` 开关、战斗记录筛选器颜色。`ChatConfigFrame.lua` 的战斗记录颜色在 `CHATCONFIG_SELECTED_FILTER.colors` 中，属于另一套筛选器配置，未纳入本次范围。
- 实机验证记录：v1.3.0 在真实客户端读取后，`ChatTabPresets.lua` 中 `channelOrder` 与 `additionalColors` 正常而 `colors`/`channelColors` 为空，结合上述代理表源码定位到根因；v1.3.1 修复后用户已在实机确认频道文字颜色的读取与应用可用。另待实机确认：`ChangeChatColor` 的可用类型范围与调用后的同步/落盘时机；`SwapChatChannelsByChannelIndex` 对禁用/区域频道的行为；重载后 `frame.channelList` 的实际顺序是否保持；颜色 4 位小数舍入与 SavedVariables 序列化后的相等性；登录比较在真实登录时序下是否稳定。

---

## 15. v1.4 聊天频道列内联拖拽/改色与底部布局

- 不新增独立页面或入口按钮；频道顺序与颜色直接集成在 `/ctp` 页签编辑器右侧的“聊天频道”列。数据来自预设的 `channelOrder` / `channelColors`，缺失时回退读取当前角色 `GetChannelList()` 与 `ChatTypeInfo["CHANNEL<n>"]`（经 14.3 的代理表枚举）。
- 频道行结构参考官方 `MovableChatConfigWideCheckboxWithSwatchTemplate` / `ChatConfigWideCheckboxMixin`（`ChatConfigFrame.lua:209-241, 2624-2626`）：普通 Frame 作为可拖拽行，内部放 CheckButton（当前预设标签页的频道勾选）、序号/频道名 FontString、颜色色块 Button、右侧三条短横线握柄。勾选框与色块是子按钮，会先接收点击；其余行区域由外层 Frame 接收拖动。
- 拖动时创建跟随 `InputUtil.GetCursorPosition(UIParent)` 的浮动预览 Frame（`UIParent` 子帧，`DIALOG` 层级），原行降低 alpha 占位；由配置窗口内的 `OnUpdate` 驱动帧每帧更新。排序只使用指针相对按下位置的垂直位移：以一行高度为一个步长、半行高度为触发阈值，`targetIndex = initialIndex - round(deltaY / rowHeight)` 并夹在 1..N；不使用 `row.frame:GetCenter()/GetBottom()` 的绝对坐标，因此不受 UI 缩放与滚动偏移影响。相比官方 `ChatConfigWideCheckboxManagerMixin:OnUpdate`（`:2496-2558`，每帧比较占位行中心并实时交换），本实现同样是 `OnUpdate` 实时换位，但以相对位移替代绝对坐标比较，且每帧最多移动一档。
- 松手时若最终显示顺序与按下前完全相同（只点了一下、未超过半行阈值、拖出又拖回原位），恢复拖动前的 `draft.channelOrder`（旧预设为 nil）以及 `dirty`/`transientStatus`，关闭窗口不会误报未保存；只有最终顺序确实变化才保留 `channelOrder` 与未保存状态。色块颜色比较容忍半个 8 位色阶（0.002），避免取色器浮点漂移导致仅打开/关闭色块就置脏。
- 色块点击调用官方同款 `ColorPickerFrame:SetupColorPickerAndShow(info)`（`ChatConfigFrame.lua:1583-1594`）；`swatchFunc`/`cancelFunc` 与 `GetColorRGB()` 的用法与官方 `MessageTypeColor_OpenColorPicker`（`:1511-1544`）一致。本插件在预览时只改草稿 `channelColors`；取消恢复打开前的颜色与未保存状态。
- 列内编辑只修改草稿，不直接调用 `ChangeChatColor`、`SwapChatChannelsByChannelIndex` 或 `AddChannel`；只有保存后应用预设才会写入游戏内设置。消息列从 320 改为 300、频道列从 260 改为 280，频道列内容宽 260，容纳勾选框、序号/名称、色块和握柄。
- 底部“关闭”按钮从第一行移到应用按钮下一行最右侧；右上角 `UIPanelCloseButton`（`closeX`）保留。状态文本宽度从 852 改为 760，避免与右下方“关闭”重叠。
