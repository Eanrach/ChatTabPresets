# tools/ — 测试运行时与生成器

测试本身不联网、不安装依赖。这里存放离线 Lua 5.1 运行时和 live 数据生成器。

| 路径 | 用途 |
|---|---|
| `pylibs/lupa/` | 已解压的 lupa 2.9（含 `lua51` 扩展；CPython 3.14 win_amd64）。`tests/run_tests.py` 通过 `sys.path` 使用它。 |
| `vendor/lupa-2.9-cp314-cp314-win_amd64.whl` | 上述 wheel 的原始副本（离线重装/换机用）。 |
| `verify_lua_env.py` | 运行时自检：`python tools/verify_lua_env.py` |
| `gen_chat_types.py` | 从 live 12.1.7 UI 源码生成 `tests/generated/live_chat_types.lua`（`--source <wow-ui-source>`）。测试默认不调用。 |
| `make_demo_gifs.py` | 可选：用 Pillow 重新渲染 `assets/screenshots/` 的中英文演示 GIF 与静态首帧；不是测试依赖。 |

## 离线恢复 Lua 5.1（必要时）

```powershell
# 重新解压 vendored wheel 到 tools/pylibs（不需要网络）
python -c "import zipfile; zipfile.ZipFile('tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl').extractall('tools/pylibs')"
python tools/verify_lua_env.py
python tests/run_tests.py --area mock
```

`lupa` 的 `lua51` 模块随 wheel 提供；**不要**用 `lupa.LuaRuntime()` 的默认版本（Lua 5.5），
runner 明确用 `lupa.lua51.LuaRuntime()`。

## 生成 live 聊天类型表

```powershell
python tools/gen_chat_types.py
# 默认源码：..\addon-research\wow-ui-source（可用 --source 覆盖）
```

脚本执行 `Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua` 与
`Mainline/ChatTypeInfoConstantsOverride.lua`，将 `ChatTypeGroup` / `ChatTypeInfo` 按名称排序后
写成静态 Lua 表（事件数组保持 live 顺序）。生成结果已提交；测试不依赖源码克隆。

运行时/模拟器/测试写法详见 [tests/README.md](../tests/README.md)。

> `tools/_tmp/` 是引导 lupa wheel 时 pip 创建的空临时目录（7 个，带受限 ACL，本沙箱会话
> 内无法删除：`PermissionError`/Access denied）。它不参与测试、不包含项目文件，可在普通
> 终端里手动 `Remove-Item -Recurse -Force tools\_tmp` 清理。

## 界面演示 GIF（可选）

GIF 是按 `UI.lua` 的实际布局/配色与 `Locales.lua` 中英文文案离线绘制的预览，**不是游戏客户端录屏**；
输出的首帧同时也是静态 PNG。需要 Python 的 Pillow 以及 Windows 自带的 `msyh.ttc` / `msyhbd.ttc` 字体。
重新生成：`python tools/make_demo_gifs.py`。游戏内真实截图/录屏应在实机验收时另行补充。
