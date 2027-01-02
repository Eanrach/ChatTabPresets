# 测试摘要

- **运行日期**：2027-01-02
- **运行环境**：Windows / CPython 3.14.8 / lupa 2.9 内置 **Lua 5.1**（离线，位于 `tools/pylibs`）
- **运行命令**：`python tests\run_tests.py`（在 `D:\DSH_workspaces\魔兽世界\ChatTabPresets`）
- **最终结果**：**373 passed / 0 failed / 0 skipped**
  - 模拟器与环境自检（`--area mock`）：77 项
  - 插件行为测试（`--area addon`）：296 项
    - 其中 v1.0 基线：131 项
    - v1.1 新增：**99 项** — `75_addon_v11_ui_spec.lua` 29 项、`90_addon_v11_core_spec.lua` 32 项、`95_addon_v11_apply_spec.lua` 38 项
    - v1.1.1 新增：**26 项** — `98_addon_v111_fixes_spec.lua`
    - v1.2.0 新增：**24 项** — `99_addon_v12_login_flow_spec.lua`
    - v1.3.0 新增：**9 项** — `100_addon_v13_chat_settings_spec.lua`
    - v1.3.1 新增：**1 项** — `100_addon_v13_chat_settings_spec.lua`（`ChatTypeInfo` 代理表回归）
    - v1.4.0 新增：**6 项** — `105_addon_v14_channel_ui_spec.lua`
- **原始输出存档**：`dist/_test_output.txt`（本地测试日志，不进入发布 zip）
- **测试代码**：`tests/`；运行、mock 与 v1.1 控件驱动说明见 `tests/README.md`

> **权威摘要**：v1.4.0 测试基线 **373/373**（mock 77 + addon 296；v1.1 新增 99、v1.1.1 新增 26、v1.2 新增 24、v1.3 新增 9、v1.3.1 新增 1、v1.4 新增 6）。v1.1.1 覆盖实机 `SHOWN 0` 停靠页/数字 `isDocked=1`、读取后自动选中/命名状态、Esc 显式键盘路由；v1.2 覆盖登录聊天使用提示、全部用户文案去除预设版本号、布局一致性比较（含不可用/禁用频道）、一键应用、按角色永久“不应用”选择及旧空预设安全迁移；v1.3 覆盖频道顺序与文字颜色采集、校验/比较、replace_all 与 add_all 恢复、旧预设兼容、登录比较及回滚；v1.3.1 按实机 `ChatFrameSetup.lua` 的代理表/清空原始表语义新增回归，mock 同步修改；v1.4 覆盖真实 UI 的聊天频道列内联色块/勾选、浮动行与光标位移实时拖动、回到原序时恢复未保存状态、取色器/取消、旧预设显示回退与底部关闭按钮位置。未覆盖项见 `tests/README.md` 与下文第 3 节。

> 测试全部在无头（headless）模拟环境中运行，不代表真实游戏登录会话验收。实机验收项见 [IN_GAME_CHECKLIST.md](IN_GAME_CHECKLIST.md)。

## 1. 测试覆盖

### 1.1 环境与模拟器（77 项，`--area mock`）

- Lua 5.1 运行时与从 live 12.1.7 源码生成的 `ChatTypeGroup` / `ChatTypeInfo` 表（5 项）。
- 默认世界：`ChatFrame1..10`、Tab、停靠顺序、保留窗口（7 项）。
- 已加入频道模型、禁用/不可用频道（4 项）。
- **消息组**：`ChatFrameMixin` 方法、`GetChatWindowMessages`、大小写、注册/移除（8 项）。
- **频道**：`AddChannel` / `RemoveChannel` / `ContainsChannel`、`GetChatWindowChannels`、`SetChannelEnabled`（10 项）。
- 窗口信息、重命名、字体（5 项）。
- `FCF_OpenNewWindow`：保留索引后分配、默认消息组、`noDefaultChannels=true`、槽位复用（7 项）。
- `FCF_Close`：隐藏并清空、不把频道合并回综合页（5 项）。
- `FCF_PopInWindow`：会合并回综合页（用于对照证明插件不应使用它）（2 项）。
- 停靠/取消停靠/选中（5 项）。
- 事件帧、EventRegistry（6 项）。
- C_Timer / GetTime：延迟、顺序、取消、ticker、时间推进（5 项）。
- 战斗状态、StaticPopup、无头 Widget 层（8 项）。

### 1.2 插件行为 — v1.0 基线（131 项）

> 条目按功能归组，同一套件可能覆盖多个主题；各条末尾项数用于说明覆盖密度，相加不必等于 131。旧版 UI 冒烟已在 v1.1 中同步更新（仍全部通过）。

- **加载与 TOC**：文件顺序、Interface 120107、SavedVariables、公开 API（6 项；版本断言已更新为 v1.4.0，含新增登录比较/选择 API）。
- **校验与名称规则**：空名称、32 字节上限、非法字符、保留关键词（记录/History/Log 等）、大小写不敏感重名、容量、空预设（12 + 4 项）。
- **数据库与角色状态**：首次/旧版本初始化、`SaveConfig` 版本递增、失败不改 DB、角色 GUID 状态、`prompted` / `appliedRevision`（8 项）。
- **保护规则**：保留关键词、大小写、整词 `log` 不误伤 `Catalogue`/`dialog`/`login`、停靠顺序排序、内置/临时窗口跳过（4 + 5 项）。
- **提取**：综合页 + 可重建标签；跳过保留页/inactive；过长截断；空综合页；重名自动后缀；真实 `chat-cache` 风格布局的可见顺序（9 + 5 + 2 项）。
- **应用计划**：删除/保留/容量/规范化；活动内置 Voice 槽位计入容量；reserved 回退 3（5 + 5 + 2 项）。
- **频道**：优先 `frame.channelList` 基础名、拒绝带城市后缀的 C getter 值；`GetChannelName` 前后检查；未加入频道不调用 AddChannel；AddChannel 返回 0 不误判成功；加入后重试可启用；清理 `lastApplyHadWarnings`（3 + 3 项）。
- **首次引导（A）**：无配置 + 未关闭引导 → 欢迎弹窗；三按钮；稍后行为；重新加载不再弹；空草稿校验；斜杠状态/帮助（6 + 2 项）。
- **就绪状态机（A/readiness）**：等待 `SETTINGS_LOADED` + `UPDATE_CHAT_WINDOWS`；顺序颠倒；`SETTINGS_LOADED` 后静默期兜底；超时兜底；战斗中延迟自动流程；未就绪拒绝提取/应用（5 项）。
- **提取→保存→询问→应用/稍后（B）**：完整引导路径；保存版本；确认正文；稍后不改布局；应用结果（7 项）。
- **应用主流程（C）**：综合页消息/频道替换；记录标签保留（内置 + 自建）；删除其他标签；按配置顺序新建；不自动加默认消息；选回综合页并恢复三个选中全局；字体重置默认；不保留外观/历史符合文档（5 项）。
- **频道跳过（D / D2）**：未加入、禁用、Ghost 频道逐项报告；标题/正文/聊天输出/DB 警告标记；加入后重新应用；干净应用清除标记（6 项）。
- **容量预检（E）**：保留标签占位；预检失败不改变任何标签；边界成功；reserved=3 与 Voice 额外槽位（3 + 5 项）。
- **登录差异提示的前身用例（F，v1.2 语义已更新）**：不一致时提示；一键应用；不应用不改布局且后续不弹；其他角色独立；不重复提示（7 项；v1.2 新增的每次登录检测/迁移/不可用频道测试见 1.5）。
- **战斗延迟（G）**：点击应用只排队，不改变聊天；`PLAYER_REGEN_ENABLED` 自动应用并显示结果；待执行状态（5 项）；新版本保存取消旧排队。
- **回滚（I）**：`FCF_OpenNewWindow` 第 2 个新标签返回 nil；新建标签时 `AddMessageGroup` 抛错；回滚后综合页/原标签内容恢复、保留标签未改、结果/对话框/DB 状态正确；回滚本身失败时如实报告而非假装成功（3 项）。
- **最小化与幽灵槽位**：mock 复现 `FCF_Close` 单独关闭最小化窗口留下 `shown=true`；`CloseChatWindow` 先最大化、关闭并显式 `SetChatWindowShown(false)`，槽位释放、无幽灵标签（4 项）。
- **真实 UI 冒烟（v1.0 部分，已按 v1.1 更新）**：加载真实 `UI.lua`（非 fake），构造配置窗口/对话框；引导→读取全部→应用；配置窗口添加/重命名/勾选/保存/放弃/关闭/上移/删除；验证 `pendingApply` 在新版本保存时取消。
- **斜杠命令**：`/ctp`、`/ctp status`、`/ctp apply` 确认/取消、应用、帮助、未知命令（6 项）。

### 1.3 插件行为 — v1.1 新增（99 项）

#### Core 读取/合并/保存（`90_addon_v11_core_spec.lua`，32 项）

- `GetSelectedChatFrame` 解析路径（6 项）：浮动未停靠页优先、停靠栏当前选中、`SELECTED_CHAT_FRAME` 回退、`CURRENT_CHAT_FRAME_ID` 回退、缺失返回 nil；打开配置不改变选中。
- `MergeAllCurrentTabs`（7 项）：原综合页更新；同名（大小写/首尾空格）原地更新并保留预设名/位置；新名追加；未匹配旧预设保留；内置/记录类跳过；上限时不追加并报告；全空布局拒绝且草稿不变；校验先于就绪错误；写入后不自动保存。
- `MergeSelectedCurrentTab`（11 项）：选中原综合页只更新 General；选中同名用户页原地更新；新名称追加；记录/保留/临时/未激活/缺失分别拒绝且草稿与错误 key 正确；达到上限拒绝；读取不自动保存。
- `ConfigsHaveSameContent`（3 项）：规范化后比较，忽略 `revision`/`updatedAt`；名称 trim 后大小写敏感、内部空格/顺序/载荷/数量生效；空/非法侧返回 false。
- `SaveConfigIfChanged`（5 项）：首次保存 revision 1；同内容不升版且不改 DB/返回现有配置深拷贝；内容变化升版；无效草稿不改 DB 并返回 errors。

#### 四应用模式（`95_addon_v11_apply_spec.lua`，38 项）

- `GetApplyPlan`（8 项）：模式/选中字段形状；`replace_all` 默认兼容；`add_all` 只定新增并跳过现有同名（含 General/记录/内置、忽略大小写和首尾空格）；`replace_selected` 仅目标；`add_selected` 仅目标；未知模式 → `ERR_INVALID_APPLY_MODE`；空/越界选中 → `ERR_NO_PRESET_SELECTED`；容量按模式变化。
- `ApplyConfig` 仅新增（6 项）：`add_all` / `add_selected` 只创建缺失目标、不动 General/现有页、不删、`deleted={}`、`generalUpdated=false`、`skippedExisting` 报告；应用后原选中（旧用户页/General/floating）恢复；无新增直接调用 → ok/created={}。
- `ApplyConfig` 应用选中（删除其他）（4 项）：General 不变、删可删、保留记录/内置、只建选中目标、结束选回 General、结果字段正确。
- 默认 `replace_all`（2 项）：旧结果字段保留 + 新 `mode/generalUpdated/skippedExisting/selected` 字段；`deleted/created/kept` 等不变。
- 仅新增回滚（4 项）：`add_all` 第 2 个创建失败只关本次新建、旧页/General/选中保留；`add_selected` 多选失败只关本次新建；回滚失败时 `rolledBack=false` 且 `rollbackError` 明确、不误关旧页；`replace_selected` 失败走快照恢复旧标签并选回 General。
- `ConfirmDraftApply`（14 项）：确认时 `SaveConfigIfChanged` 升版并 `RequestApply(mode...)`；取消零保存零应用；同内容不升版；仅新增无新增 → `NO_ADDITIONS_*` 不保存不应用；首次确认保存 revision 1；保存失败处理；`selectedKey` 非合法数字/General/越界拒绝；战斗确认排队后按所选模式应用。
- 额外覆盖：add 模式容量边界（8 用户页满槽 `ERR_CAPACITY_ADD_FMT`、replace 可释放、replace_selected 容量、缺省 selectedIndices 预检零改动）；onboarding 首按钮读取全部→保存→询问→替换；跨角色 Apply 仍 replace_all；Save 按钮仍总升版+replace_all 询问。

#### 真实 UI v1.1 冒烟（`75_addon_v11_ui_spec.lua`，29 项）

- **控件与状态**（3 项）：`readAllButton`/`readSelectedButton`/`saveButton`/`discardButton`/`closeButton`/`closeX`；`applyGroupLabel`；`applyButtons[1..4]` 与 `applyModes`/`applyButtonByMode` 顺序与文案；`UISpecialFrames` 登记；General 时选中按钮禁用、选预设启用、无效索引回退 General；禁用按钮 Click 无效；直接 `UI:OnApplyMode` on General 给出 `ERR_NO_PRESET_SELECTED` 且不保存不应用。
- **读取按钮**（7 项）：读取全部合并（General 更新、同名 `trade` 原地覆盖并保留预设名/位置、`KeepMe` 保留、`Raid/Fresh` 追加、History+Combat Log 跳过、`dirty=true`、不自动保存、精确 `transientStatus`、`OnExtract` 别名/幂等）；读取选中 General 只改 `draft.general`、保持其他预设、选中 General、不保存不改聊天；同名用户页更新并选中、启用选中应用；新名称追加并选中；重复读取不重复追加；保护/保留/缺失/空布局 → `READ_FAILED` 且草稿、dirty、聊天、DB 不变。
- **四模式确认与应用**（6 项）：四个按钮分别打开模式标题确认框、正文含模式专属 effects 且不承诺未做的事项；Cancel 零保存零应用；确认后 `replace_all` 升版、删可删、保留 `History`、按顺序创建、选回 General、无关闭确认（对话框序列仅确认+结果）；`add_all` 只加 `KeepMe`、旧页逐字段不变、保原选中、`skipped` 3 个；`replace_selected` 只建 `KeepMe`、General byte-identical、选回 General；`add_selected` 同内容不升版、加 `KeepMe`、保原选中；结果框 `mode/skippedExisting/generalUpdated/selected` 文案；仅新增无可新增时真实点击提示 `NO_ADDITIONS_*` 且 DB/chat 不变。
- **关闭确认**（10 项）：干净 Close/X 直接关闭零对话框；脏草稿 Close/X → `CLOSE_CONFIRM_TITLE/BODY` + `{BTN_SAVE, BTN_DISCARD_CLOSE, BTN_CANCEL}`；Cancel（含确认框 X/onClose）保留编辑器与 dirty；不保存并关闭丢弃草稿且 DB/聊天不变；保存（总升版）→ 应用询问 → Later 留编辑器 / Apply now 走 replace_all；保存失败保持打开、dirty、保留草稿；旧版 `configFrame:Hide()` 触发的 `UISpecialFrames` 回退 → 弹确认并在 `AdvanceTime(0)` 后重新显示配置；Cancel/Discard/保存三路均正确；干净回退直接关闭；`HideConfig`/`ForceHideConfig` 程序性关闭不弹；`RequestCloseConfig` 路径。（v1.1.1 的真实按键盘路由在 98 中另测。）
- **旧流程兼容**（3 项）：保存按钮仍总升版并询问（replace_all）；首次引导首按钮 `BTN_EXTRACT_NOW` 仍读取全部→保存→询问→replace_all；跨角色询问 Apply 仍 replace_all。

### 1.4 插件行为 — v1.1.1 修复回归（`98_addon_v111_fixes_spec.lua`，26 项）

- **读取目标元数据（4 项）**：首次/重复读取的 `targetKey`、`affectedKeys`；没有同名匹配时指向首个新增；只有综合页可读时回退 `"general"` 且旧预设不动。
- **实机形态的停靠页与 FCF 返回值（5 项）**：复现本机 `chat-cache.txt` 的布局（仅综合页 `SHOWN 1`，自建“战利品/剧情/团队”均停靠但 `SHOWN 0`）；mock 精确返回数字 `1`；`IsWindowActive` 按真值接受 `1`；`GetCurrentUserTabs`、`MergeAllCurrentTabs`（导入全部 3 页及各自消息）、`ExtractCurrentLayout`（引导路径）都读到全部；FCF 帮助函数缺失/抛错时的回退仍通过 `isDocked` 识别停靠页（不因 C `SHOWN=false` 漏读）。
- **真实 UI 读取显示与反馈（5 项）**：实机形态下读取追加 3 页并选中首个新增“战利品”；选中无关旧预设且游戏内选中另一标签时仍读全部，然后切到首个刷新预设并显示其勾选数据；已选中被刷新的预适时保持；只有综合页可读回退；新草稿选中首个新增预设。
- **Esc 路由（7 项）**：真实 `UI.lua` 的配置/对话框 `OnKeyDown` 与 `nameBox:OnEscapePressed`，通过 `tests/wow_widget.lua` 的小型键盘模型驱动：干净关闭并释放捕获、非 Esc 不消费、重开可用；未保存时原位弹确认、Esc 取消、再次 Esc 仍会确认、显式“不保存并关闭”；未保存 Esc → 保存 → AskApply 上 Esc 等同 Later，再 Esc 关闭干净编辑器且无第二份未保存确认；读取错误对话框 Esc 只关它、草稿保持 dirty，下一次 Esc 才弹关闭确认；输入框聚焦时一次 Esc 清焦点并路由（未保存弹确认/干净直接关）；同一 `GetTime()` 的内外层重复调用幂等。
- **战斗与回退（3 项）**：战斗中打开 `/ctp` 不调用受保护的 `EnableKeyboard`/`SetPropagateKeyboardInput`，Esc 走 `UISpecialFrames` 干净关闭；脱战前已打开的脏编辑器进战斗后 Esc 回退弹出确认并 `AdvanceTime(0)` 重开、第二次 Esc 取消；战斗中用 X 关闭不报错、脱战后重新同步捕获。
- **配置隐藏后的对话框（2 项）**：应用结果对话框在配置隐藏后接管键盘，Esc 关闭；无配置框时的首次引导对话框同样可 Esc 关闭并走 `onClose`（标记已询问）。

### 1.5 插件行为 — v1.2 登录流程（`99_addon_v12_login_flow_spec.lua`，24 项）

- **登录聊天提示（2 项）**：`PLAYER_ENTERING_WORLD` 输出一次 `CHAT_LOGIN_HINT`（含 `/ctp`）；同会话后续 loading screen 不重复；`Relogin` 重置后再次输出；无预设/有预设/匹配/不一致场景均输出。
- **去除版本号文案（2 项）**：遍历 zhCN/enUS `ns.L`，无 `revision`/`第 %d 版`/`预设版本`；真实 UI 保存询问/状态栏三态（未应用/已应用/已更新）与 `/ctp status` 均无版本数字，保存聊天提示无 revision。
- **布局比较 Core（4 项）**：相同布局匹配（受保护 History 被跳过）；综合页消息/频道、标签消息/频道、名称大小写、标签顺序、额外/缺失标签均判不同；未加入/禁用频道投影移除（否则成功应用带不可用频道后会循环提示），可用频道缺失仍判不同；未就绪返回 `unavailable`，有效预设对全空现状返回 `different`。
- **一键应用流程（4 项）**：不一致弹窗标题/正文/按钮（`一键应用`/`不应用`）无版本号；选择前零改动零记录；确认后 `replace_all` 成功、记录 `autoApplyChoice="apply"`/时间、`autoApplyDeclined=nil`，下次同布局不弹，之后布局漂移再次提示；带不可用频道的一键应用成功后下次登录不重复弹。
- **永久不应用（6 项）**：记录 `do_not_apply` + `autoApplyDeclined=true` + 时间，布局/预设不变；下次登录零弹窗，只输出登录提示与不一致聊天提醒；X/Esc 关闭等同不应用；布局再变也不弹；手动 `/ctp apply` 后只留通用提示且永久选择不清除；按 GUID 隔离，Alt 不受 Tester 影响。
- **迁移与保护（6 项）**：已匹配且无状态不提示；旧 `prompted=true`/`appliedRevision` 不压住新差异检测，会提示；旧 `autoApplyChoice="apply"` 非免打扰；旧版空 tabs（无 `lastSavedByVersion`）且当前有自建页 → 不提供一键应用，改发聊天警告；重新读取/保存写标记后恢复常规检测；v1.2+ 标记的故意零标签预设可正常提示；已拒绝角色对无效预设只发聊天错误不弹窗。

### 1.6 插件行为 — v1.3/v1.3.1 频道顺序与文字颜色（`100_addon_v13_chat_settings_spec.lua`，10 项）

- **采集（2 项）**：`ExtractCurrentLayout` 同时读取全局频道顺序、按标签页 `frame.channelList` 下标顺序读取每个标签页的频道顺序（原综合页与自建页各自保序）、`ChatTypeInfo` 消息类型颜色、按频道名映射的频道颜色及 `ChatAdditionalColors`；`frame.channelList` 存在空洞时仍按数字下标读取剩余项。
- **代理表回归（1 项，v1.3.1）**：模拟实机 `env.ChatTypeInfo` 原始表为空、条目位于 `getmetatable(...).__index`；`pairs()` 无条目时，`CaptureChatSettings` 仍能读取 `SAY` 与 `CHANNEL1` 的颜色，`ns.GetChatTypeInfos()` 能枚举代理条目。
- **校验与比较（2 项）**：旧预设缺省新字段时保持 `nil`（未管理）；`channelOrder` 去空白/去重/保序；颜色四分位舍入、未知类型/`colors` 中的 `CHANNEL<n>`/越界颜色丢弃并产生警告；`ConfigsHaveSameContent` 严格比较新字段（频道名不区分大小写）；`SaveConfigIfChanged` 把新增字段视为变更并升版。
- **应用（4 项）**：replace_all 交换频道槽位并同步 `ChatTypeInfo["CHANNEL<n>"]`，按频道名恢复频道颜色、恢复消息类型与附加颜色，未保存的颜色条目不动，预览列出全局变更；add_all 在无新标签可加时仍可仅恢复全局设置，跳过预设中不存在于当前的频道，当前多出的频道保持相对顺序排在末尾，现有同名标签不被修改；旧预设不重排频道、不改颜色，预览不出现全局设置行，登录比较将未管理字段视为一致；登录比较只检查预设实际保存的颜色键，当前多出的颜色不造成不一致。
- **回滚（1 项）**：`BuildRollbackSnapshot` 保存全局设置；应用后执行 `RestoreBackup` 能把频道顺序、频道颜色、消息类型颜色与附加颜色恢复到快照值。

### 1.7 插件行为 — v1.4 聊天频道列与布局（`105_addon_v14_channel_ui_spec.lua`，6 项）

- **底部布局（1 项）**：底部“关闭”按钮锚定在 `BOTTOMRIGHT`、x=-24、y=30，位于应用按钮行（y=64）下一行；不存在单独的频道视图按钮/页面（`channelSettingsButton`/`channelView` 为 nil）；频道列提示为 `L.CHAN_HINT`；右上角 X 保留。
- **频道列显示（1 项）**：`chanRows` 按预设 `channelOrder` 列出 Trade、General、LocalDefense 并显示序号；`chanRows[i].frame` 为可拖拽 Frame（`__mouseEnabled`、注册 `LeftButton`、带 `OnDragStart/OnDragStop` 脚本），内含 `cb`、`label`、`swatch`；已保存频道色块优先用 `channelColors`，缺失的 LocalDefense 回退到实机 `CHANNEL3` 颜色；当前标签页勾选状态正确。
- **勾选与实时拖动（1 项）**：列内复选框切换 `general.channels` 并更新勾选；切换左侧预设标签后勾选状态刷新；在预设标签上勾选 LocalDefense 不影响 General。通过真实 `row.frame` 的 `OnDragStart`/`OnDragStop` 脚本开始拖动后，浮动预览行显示相同文字/色块、原行变暗（alpha 0.35）、`OnUpdate` 驱动帧显示。测试覆写 `GetChannelDragCursor` 后调用 `OnChannelDragUpdate`：按光标相对按下位置的垂直位移计算，半行（10px）内不换位；越过半行阈值在松手前实时下移/上移；同一位置不振荡。拖动向下再向上后 `draft.channelOrder` 回到 `Trade,General,LocalDefense`，松手隐藏预览/驱动并还原 alpha；`GetChannelList()` 实机顺序保持 `General,Trade,LocalDefense`。
- **取色器（1 项）**：点击 General 色块触发 `ColorPickerFrame:SetupColorPickerAndShow` 且初始颜色为预设色；`swatchFunc` 写回 `draft.channelColors`、置脏并刷新色块；`cancelFunc` 还原打开前的颜色、色块和未保存状态。
- **旧预设回退（1 项）**：无频道顺序/颜色的旧预设列显示当前游戏内三个频道颜色；第一次取色会用当前频道颜色补全 `channelColors` 再写入修改；仅改颜色不创建 `channelOrder`；第一次实时拖动（`OnChannelDragUpdate`）才初始化 `channelOrder`。
- **未改顺序时清除未保存状态（1 项）**：无位移点击式拖动不置脏、`ShouldConfirmClose()` 为 false；拖动一行实时置脏后拖回原位置再松手，恢复拖动前的 `channelOrder` 和脏状态，关闭不提示保存；预览/驱动帧隐藏。

## 2. 测试中发现并修复的问题

### v1.1 新增/回归

| 问题 | 处理 |
| --- | --- |
| `ConfirmDraftApply` 在首次引导前被调用时 DB 未初始化 | 入口先 `EnsureDB()`；首次确认保存正确得到 revision 1 |
| 读取合并前先查就绪导致 nil draft 报错 key 不符 | 先校验 draft（nil → `ERR_GENERAL_MISSING`）再查就绪 |
| `UISpecialFrames` 中对话框名要等首个对话框创建才登记 | `CreateConfigFrame` 时同时登记 `ChatTabPresetsConfigFrame` 与 `ChatTabPresetsDialogFrame`（提前存在、避免重复） |
| 新的显式应用可能被旧的战斗排队应用覆盖 | `RequestApply` 开始新应用时清空旧 `pendingApply`，再由新请求排队或立即执行 |
| `UI:GetSelectedKey` 在 draft 被清空后可能索引 nil | 增加 `not self.draft` 防护，回退 General（选中按钮禁用） |
| 旧 v1.0 UI 冒烟按“提取替换整个草稿/旧按钮名”写死 | 测试更新为 v1.1 语义与控件（`readAllButton`/`readSelectedButton`/`applyButtons`），保留旧流程回归 |
| 版本断言仍为 1.0.0 | 更新为 TOC = `ns.VERSION` = `1.1.0` |
| 读取失败路径的 snapshot 断言把测试自身改选中页算进去 | 测试的 `beforeChat` 移到 `selectGameFrame(...)` 之后；产品读取路径不修改聊天 |
| `BTN_READ_SELECTED` 中文最终定为“读取当前选中标签页” | 测试按 `L.BTN_READ_SELECTED` 常量断言，不写死文案 |

### v1.1.1 修复

| 问题 | 处理 |
| --- | --- |
| 实机“读取全部标签页”只读到当前显示页 | 根因：12.1.7 `FCF_IsChatWindowIndexActive` 对隐藏的停靠页返回 `chatFrame.isDocked` 的原始数字 `1`（`FloatingChatFrame.lua:2261` 赋 `1`；`Shared/FloatingChatFrame.lua:5-13` 直接返回），旧 `IsWindowActive` 用 `== true` 将其判为 false。改为 Lua 真值判断，回退先看 `isDocked`。mock 原先返回布尔 `true` 掩盖了问题，现已改为精确返回值并补实机 `SHOWN 0` 布局测试。 |
| 读取全部后右侧仍停在原综合页/无关预设，看起来只读了一个页 | `MergeAllCurrentTabs` 返回 `targetKey` 与 `affectedKeys`；UI 优先保留已选中的“本次被刷新”预设，否则切到首个同名更新（无则首个新增、仅综合页则 General）；状态栏同时列出更新/新增预设名（超长 UTF-8 安全截断）。 |
| 实机 Esc/关闭体验不符合预期 | 原先仅依赖 `UISpecialFrames` + `OnHide` 隐藏后重开。v1.1.1 为配置框和对话框加显式 `OnKeyDown` 路由，脱战时顶层自有窗口拥有键盘、只消费 Esc 并在下一 tick 恢复传播；未保存确认原位显示，Esc 可逐层取消；输入框 `OnEscapePressed` 接入同一路由并用 `GetTime()` 防同一事件重复处理；关闭时释放捕获；战斗中跳过受保护调用并保留 `UISpecialFrames` 回退。 |
| 模拟器没有真实按键模型，旧测试仅 `configFrame:Hide()` | widget 层增加 `EnableKeyboard`/`SetPropagateKeyboardInput`（战斗中调用即报错）、输入框 `OnEscapePressed`；mock 增加 `PressKey/PressEscape`（焦点输入框 → 键盘接管帧 → `UISpecialFrames` 回退）与 `Harness:PressEscape()`。这仍是简化模型，不代表真实引擎全部分发规则。 |

### v1.2.0 新增功能与测试中发现的问题

| 问题 / 需求 | 处理 |
| --- | --- |
| 用户要求删除预设第几版的提示/文字 | 所有 zhCN/enUS 用户字符串去掉 revision/第 N 版；UI 保存询问、引导提取、聊天、`/ctp status`、斜杠 apply 确认、状态栏均不显示；内部 revision 仅保留用于改动检测/旧 appliedRevision。新增 zhCN/enUS 全表扫描与真实 UI/slash 输出断言。 |
| 登录需要输出插件已加载、`/ctp` 可打开界面的聊天提示 | `PLAYER_ENTERING_WORLD` 时 `chatPrint(CHAT_LOGIN_HINT)`，会话标志 `loginHintPrinted` 防同会话重复；`Relogin`/新登录重新输出。 |
| 登录需自动比对当前标签页与保存预设，不一致则提醒一键应用/不应用 | `CurrentLayoutMatchesSaved` 通过 `ExtractCurrentLayout` 捕获当前布局、规范化保存预设后比较；忽略受保护内置页和当前不可用/禁用频道（投影），防止带 warning 的成功应用下次循环提示。`RunAutoFlow` 改为按差异决定，不再看旧 `prompted`。 |
| 记录选择；选不应用以后不再弹窗，只登录聊天提示 | `RecordAutoApplyChoice` 写入角色 `autoApplyChoice`/`autoApplyChoiceAt`/`autoApplyDeclined`；拒绝（含关闭）后永久跳过自动弹窗，登录只发通用提示，仍不一致时再加聊天提醒；手动操作不受影响。测试覆盖跨登录/跨角色/漂移/手工应用。 |
| 旧版本提示状态会阻止新版检测、且本机旧存档是空 tabs（v1.1.0 漏读遗留） | 旧 `prompted` 不再阻止检测；新增 `lastSavedByVersion` 标记，旧版空 tabs + 活自建页时禁止一键应用，只发聊天安全警告；重新读取保存后写入标记，恢复正常检测。 |
| 空 tabs 旧配置若一键应用会删除用户标签 | 同上迁移保护；测试验证不弹窗、不改布局、无选择记录，之后保存有 tabs 的预设才恢复普通提示。 |

### v1.3.0/v1.3.1 新增功能与测试中发现的问题

| 问题 / 需求 | 处理 |
| --- | --- |
| 需要把“频道排序、颜色设置、勾选的选择”一并保存 | 用户确认勾选（消息类型/已加入频道）已经按标签保存；本次新增全局频道拖动顺序、每个标签页内频道顺序以及聊天文字颜色（消息类型/频道/附加颜色），不保存窗口外观。 |
| 每标签页频道读取顺序不固定 | `GetWindowChannels` 原先用 `pairs(frame.channelList)` 读取；改为按数字下标从 1 到最大下标顺序读取，既保序又容忍 `RemoveChannel` 留下的空洞。 |
| 全局频道顺序与频道颜色槽位绑定 | 颜色按频道名采集，应用时先重排再按名解析当前 `CHANNEL<n>` 槽位；交换槽位时同步交换 `ChatTypeInfo` 的 `CHANNEL<n>` 条目，与官方拖拽实现一致。 |
| 新字段让旧预设每次登录都提示 | 旧预设缺省字段保持 `nil` 并按未管理处理：登录比较用当前值占位、不比较也不应用；读取后才写入新字段。若旧预设字段存在但为空表，则按“已管理且为空”处理。 |
| 当前角色多出的颜色造成应用后继续不匹配 | 登录比较以 `seed` 方式只取预设中保存的键进行对比；频道顺序按应用后的实际结果（预设未列出的当前频道排在末尾）比较。 |
| 仅新增在无新标签但设置不同时被拦住 | `ConfirmDraftApply` 的仅新增空操作判断加入 `plan.globalChanges.any`；确认框与结果框列出全局设置变更/结果。 |
| 全局设置失败时无法回滚 | replace 模式快照包含 `chatSettings`，`RestoreBackup` 一并恢复；仅新增失败路径额外保存并恢复全局设置快照；缺失接口时记录 `warnings` 并在结果框提示。 |
| 实机测试反馈“频道的文字颜色没正确同步” | 读取实机 `SavedVariables` 发现 `channelColors`/`colors` 为空。根因：实机 `ChatFrameSetup.lua:3-12` 给 `ChatTypeInfo` 设置 `__index` 代理表，`ChatFrameUtil.lua:809-833` 的 `ImportAllListsToHash()` 把条目移入代理后 `table.wipe` 原始表，`pairs(ChatTypeInfo)` 为空。v1.3.1 用 `collectChatTypeInfos()` 枚举代理表 + 原始表 + 事件名；mock 改为同样的代理/清空结构，并新增 1 项回归。实机旧 v1.3.0 预设颜色为空，需重新读取并保存。 |
| 用户确认颜色可用后，希望直接在“聊天频道”列拖动排序和改色，并把关闭按钮移到应用行下方 | v1.4.0 先实现了单独的频道页与上移/下移，用户反馈要求不做单独页面后在发布前改为：现有“聊天频道”列每行含复选框、序号/名称、颜色色块、拖动握柄；拖动行只改草稿 `channelOrder`，色块使用游戏 `ColorPickerFrame` 修改草稿、取消还原；旧预设显示当前游戏内值并按首次编辑写入草稿。关闭按钮移动到应用行下方最右侧。 |
| 实机拖动时行不跟随指针，且拖动点击后未改变预设也会提示未保存 | 先改为浮动预览行 + `OnUpdate` 实时换位（原来只在松手排序）；用户仍反馈拖动几次后顺序未变但出现未保存提示，进一步把排序从绝对行中心坐标改为**相对按下位置的光标垂直位移**（一个行高一步、半行阈值），避免坐标/缩放误差；同时记录拖动前的 `channelOrder`/dirty/状态，松手时若最终顺序与按下前相同（含未越过阈值或拖回原位）全部恢复，因此关闭不再误报。色块加入半级 8 位色容差避免取色器浮点漂移置脏。新增 1 项未保存状态恢复测试。 |

### v1.0 基线（保留）

| 问题 | 处理 |
| --- | --- |
| 旧版 `ChatFrame_AddChannel` 已在 12.1.7 移除 | 使用当前 Mixin：`frame:AddMessageGroup` / `AddChannel` / `RemoveAll*` |
| 用 `FCF_Close` 关闭最小化窗口可能留下 `shown=true` 幽灵槽位 | `CloseChatWindow`: `FCF_MaximizeFrame` → `FCF_Close` → `SetChatWindowShown(false)` |
| 2 秒延迟/空消息组不能证明聊天配置就绪 | 事件状态机 + 重试 + 超时；空综合页合法，但全空预设禁止 |
| 预检只算存量标签会超限 | 容量 = `max - reserved - 额外内置槽位 - kept`，删除前预检 |
| 综合页被旧标签频道污染 | 禁用 `FCF_PopInWindow`；仅 `FCF_Close` |
| 提取顺序按窗口编号，与屏幕标签顺序不符 | 读取 `GENERAL_CHAT_DOCK.DOCKED_CHAT_FRAMES` / `FCFDock_GetChatFrames` 排序 |
| 标签重名未校验 | `ValidateDraft` 不区分大小写拒绝；读取时同名合并/重名自动后缀 |
| `AddChannel` 对不可用频道可能返回 0（Lua 中为真） | 调用前后用 `GetChannelName > 0` + `ContainsChannel` 双重判定 |
| 战斗中半应用风险 | 请求应用时排队至 `PLAYER_REGEN_ENABLED` |
| 出错的回滚顺序/外观不能完全还原 | 内容恢复；文档声明停靠顺序可能变化、外观/历史不恢复 |
| 新版本保存后旧的排队应用可能覆盖 | 保存新预设时取消 `pendingApply`；新的显式应用也清空旧排队 |

## 3. 未覆盖 / 需实机确认

自动测试无法替代真实客户端，以下项目由 [IN_GAME_CHECKLIST.md](IN_GAME_CHECKLIST.md) 手工验收；`tests/README.md` 也逐条列出了自动化限制：

- **没有任何真实客户端登录验收**：未启动 `Wow.exe`、未鼠标点击真实窗口。
- `UIPanelScrollFrameTemplate`、`UIPanelCloseButton`、`UIPanelButtonTemplate` 在 12.1.7 实机中的实际外观与交互；900×700 新窗口在真实 UI 缩放/分辨率下的布局、字体溢出与按钮文字完整性。v1.4.0 的频道列内联控件（260px 内容宽、162px 名称、22px 色块、握柄纹理、较长中文频道名）和移动后的底部关闭按钮只按 mock 几何验证，需在真实界面确认不重叠/不裁切。
- 真实客户端对 `EnableKeyboard(true)` / `SetPropagateKeyboardInput(false)`、`OnKeyDown("ESCAPE")`、`OnEscapePressed` 与 `UISpecialFrames` 的实际分发顺序/优先级；自动测试用 `PressEscape()` 简化模型（焦点输入框 → 当前键盘接管帧 → 回退），未启动游戏实测；战斗中的受保护行为也只按已知 API 限制建模。旧 `75` 中直接 `Hide()` 的用例覆盖回退和程序性隐藏，不是真实按键验收。
- v1.1.1 的“全部读取”根因由 12.1.7 源码 + 真实 `chat-cache.txt` 静态核对确认；新版本尚未在登录会话中重新点击（旧 bug 版本的存档 rev4 仍可能含空 `tabs`，需用新版重新读取并保存/应用）。
- v1.2.0 的登录自动差异比较、一键应用入口、永久“不应用”选择与登录聊天提示仅通过无头模拟/fake UI 验证；真实客户端聊天框显示、登录时序、未加入/禁用/社区频道与真实布局差异未重新实机点击。旧版空 tabs 的保护是基于本机观察到的手册安全启发式，不是通用数据修复；旧存档需重新读取/保存。
- v1.3.0 实机测试发现颜色为空：已从实机 `SavedVariables`（`colors`/`channelColors` 为空而 `additionalColors` 有值）结合源码确认根因是 `ChatTypeInfo` 在实机被代理并清空原始表（`pairs()` 为空）。v1.3.1 修复后用户已实机确认颜色读取/应用可用。`C_ChatInfo.SwapChatChannelsByChannelIndex` 的实际排序、`UPDATE_CHAT_COLOR` 事件同步、颜色持久化到 `chat-cache.txt`、`frame.channelList` 重载后的顺序以及登录比较结果仍需继续观察；在游戏内应用后建议 `/reload` 核对。
- v1.4.0 的“聊天频道”列内联拖动/色块与关闭按钮新位置仅通过无头真实 UI 测试与几何/脚本断言验证；`ColorPickerFrame` 用最小 mock 模拟 `SetupColorPickerAndShow`/`GetColorRGB`/`swatchFunc`/`cancelFunc`。实时拖动测试直接调用 `OnChannelDragUpdate` 并覆写 `GetChannelDragCursor` 提供光标 Y（按位移增量计算，不再依赖绝对行中心），未在真实游戏点击取色器，也未验证真实 `ScrollFrame` 滚动、鼠标命中、`InputUtil.GetCursorPosition(UIParent)` 的屏幕坐标与中文频道名截断。实机历史：首个版本仅松手排序 → 第二版浮动预览但绝对行中心坐标未达预期 → 本版按光标位移实时换位并在回到原序时恢复未保存状态，仍建议实机确认手感与关闭行为。
- 真实 `SETTINGS_LOADED` / `UPDATE_CHAT_WINDOWS` 触发顺序与次数；9 秒超时兜底在实机上的表现。
- C API 对 `chat-cache.txt` 的实际落盘时机；应用后立即 `/reload` 的持久性；SavedVariables 文件落盘。
- 12.1.7 对标签名称长度/重名/频道名的真实限制。
- 与 NDui 等聊天皮肤、Edit Mode、TTS、ChatConfigFrame 的视觉/交互联动；与聊天替换类插件的冲突。
- 真实角色数据上的应用（已只读核对本机真实 `chat-cache.txt` 的标签结构与停靠顺序，并用该结构做模拟测试）；真实浮动的未停靠页作为选中页时的 `dock.selected` 副作用未断言。
- **“应用选中”界面为单选**（高亮一个预设）；多选仅底层 API `selectedIndices` 支持并有核心测试，真实 UI 未提供多选交互。
- 中文（zhCN）文案未逐条断言，测试主要按 `L.*` 常量/英文回退验证；实机中文显示需按清单核对。

## 4. 复现

```powershell
cd D:\DSH_workspaces\魔兽世界\ChatTabPresets
python tests\run_tests.py
python tests\run_tests.py -v          # 逐项列出通过用例
python tests\run_tests.py --area mock # 仅模拟器自检（77）
python tests\run_tests.py --area addon # 仅插件行为（296）
python tests\run_tests.py -k "Real UI v1.1"
python tests\run_tests.py -k "v1.1"
```

依赖已随仓库提供（`tools/pylibs/lupa`，来自 `tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl`），运行时不联网。若在其他 Python 版本运行，需要重新构建/替换对应的 lupa 扩展（见 `tests/README.md`）。
